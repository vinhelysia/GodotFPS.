using System;
using System.Collections.Generic;
using Godot;

namespace Cogito.Player;

/// <summary>
/// True world-space procedural rung-locking 4-limb IK climb animator for BlankTarkovBase:
/// - Anchors Left/Right Hands (Hands_1PV) and Left/Right Boots (Pants) directly onto the
///   actual 3D world coordinates of detected ladder rungs (zero mid-air floating, zero camera parallax drift!).
/// - Guarantees at least one hand and one boot remain 100% welded to a physical rung at all times
///   while the opposite limb releases, opens fingers, arcs clear, and clasps the next world rung.
/// </summary>
public sealed class PlayerLadderClimbAnimator
{
    private const float HandStepDuration = 0.17f;
    private const float FootStepDuration = 0.18f;

    private readonly record struct DigitBone(int Index, int FingerNum, Quaternion RestLocal);

    private sealed class LimbStepper
    {
        public int RungIndex;
        public bool IsStepping;
        public float Elapsed;
        public Vector3 StepFromWorld;
        public Vector3 CurrentBarWorld;
    }

    private sealed class ArmChain
    {
        public int CollarIdx = -1;
        public int UpperIdx = -1;
        public int ForeIdx = -1;
        public int PalmIdx = -1;
        public int KnuckleIdx = -1;
        public Basis CollarRestG = Basis.Identity;
        public Basis UpperRestG = Basis.Identity;
        public Basis ForeRestG = Basis.Identity;
        public Quaternion PalmRestLocal = Quaternion.Identity;
        public float LenUpper = 0.296f;
        public float LenFore = 0.251f;
        public float PalmToKnuckleLen = 0.085f;
        public Vector3 UpperRestDir = Vector3.Forward;
        public Vector3 ForeRestDir = Vector3.Forward;
        public readonly List<DigitBone> Digits = new(15);
    }

    private sealed class LegChain
    {
        public int Thigh1Idx = -1;
        public int CalfIdx = -1;
        public int FootIdx = -1;
        public Basis Thigh1RestG = Basis.Identity;
        public Basis CalfRestG = Basis.Identity;
        public Quaternion FootRestLocal = Quaternion.Identity;
        public float LenThigh = 0.42f;
        public float LenCalf = 0.41f;
        public Vector3 ThighRestDir = Vector3.Down;
        public Vector3 CalfRestDir = Vector3.Down;
    }

    private readonly Skeleton3D _skeleton;
    private readonly int _pelvisIdx;
    private readonly int _spine1Idx;
    private readonly int _spine2Idx;
    private readonly int _spine3Idx;
    private readonly int _neckIdx;
    private readonly int _headIdx;

    private readonly Basis _pelvisRestG;
    private readonly Vector3 _pelvisRestPos;
    private readonly Basis _spine1RestG;
    private readonly Basis _spine2RestG;
    private readonly Basis _spine3RestG;
    private readonly Basis _neckRestG;
    private readonly Basis _headRestG;

    private readonly ArmChain _leftArm;
    private readonly ArmChain _rightArm;
    private readonly LegChain _leftLeg;
    private readonly LegChain _rightLeg;

    private readonly LimbStepper _leftHandStep = new();
    private readonly LimbStepper _rightHandStep = new();
    private readonly LimbStepper _leftFootStep = new();
    private readonly LimbStepper _rightFootStep = new();

    private float _lastShoulderWorldY = float.NaN;
    private bool _initialized;

    public PlayerLadderClimbAnimator(Skeleton3D skeleton)
    {
        _skeleton = skeleton;
        _pelvisIdx = skeleton.FindBone("Base HumanPelvis");
        _spine1Idx = skeleton.FindBone("Base HumanSpine1");
        _spine2Idx = skeleton.FindBone("Base HumanSpine2");
        _spine3Idx = skeleton.FindBone("Base HumanSpine3");
        _neckIdx = skeleton.FindBone("Base HumanNeck");
        _headIdx = skeleton.FindBone("Base HumanHead");

        _pelvisRestG = GetGlobalRestBasis(skeleton, _pelvisIdx);
        _pelvisRestPos = _pelvisIdx >= 0 ? skeleton.GetBoneRest(_pelvisIdx).Origin : new Vector3(0.0f, 0.90f, 0.0f);
        _spine1RestG = GetGlobalRestBasis(skeleton, _spine1Idx);
        _spine2RestG = GetGlobalRestBasis(skeleton, _spine2Idx);
        _spine3RestG = GetGlobalRestBasis(skeleton, _spine3Idx);
        _neckRestG = GetGlobalRestBasis(skeleton, _neckIdx);
        _headRestG = GetGlobalRestBasis(skeleton, _headIdx);

        _leftArm = BuildArmChain(skeleton, "L");
        _rightArm = BuildArmChain(skeleton, "R");
        _leftLeg = BuildLegChain(skeleton, "L");
        _rightLeg = BuildLegChain(skeleton, "R");
    }

    public Vector3 LeftHandTargetBarWorld => _leftHandStep.CurrentBarWorld;
    public Vector3 RightHandTargetBarWorld => _rightHandStep.CurrentBarWorld;

    public void ResetCycle(float playerWorldY)
    {
        _initialized = false;
        _lastShoulderWorldY = playerWorldY + 0.62f;
    }

    public void UpdateClimbPose(
        float delta,
        Vector3 playerWorldPos,
        float climbVelocityY,
        ReadOnlySpan<float> rungYs,
        Vector3 rungFaceWorldXz,
        Vector3 outwardDir,
        float rungHalfWidth,
        float rungBarRadius = 0.03f)
    {
        if (rungYs.Length == 0)
            return;

        float barRadius = Mathf.Clamp(rungBarRadius, 0.015f, 0.06f);
        float dt = MathF.Max(delta, 0.0001f);
        Vector3 flatOut = new Vector3(outwardDir.X, 0.0f, outwardDir.Z);
        flatOut = flatOut.LengthSquared() > 0.0001f ? flatOut.Normalized() : Vector3.Back;
        Vector3 climberRight = Vector3.Up.Cross(flatOut).Normalized();

        float handSpread = Mathf.Min(0.19f, rungHalfWidth * 0.48f);
        float footSpread = Mathf.Min(0.14f, rungHalfWidth * 0.36f);

        float shoulderWorldY = playerWorldPos.Y + 0.62f;
        float footWorldY = playerWorldPos.Y - 0.78f;

        // Snap immediately on first frame or if external code teleported the player > 0.45 m
        if (!_initialized || float.IsNaN(_lastShoulderWorldY) || MathF.Abs(shoulderWorldY - _lastShoulderWorldY) > 0.45f)
        {
            SnapLimbsToDetectedRungs(rungYs, rungFaceWorldXz, climberRight, handSpread, footSpread, shoulderWorldY, footWorldY);
            _initialized = true;
        }
        _lastShoulderWorldY = shoulderWorldY;

        // Advance active hand & foot transitions
        TickStepper(_leftHandStep, dt, HandStepDuration);
        TickStepper(_rightHandStep, dt, HandStepDuration);
        TickStepper(_leftFootStep, dt, FootStepDuration);
        TickStepper(_rightFootStep, dt, FootStepDuration);

        // Trigger procedural hand-over-hand / hand-under-hand rung steps (strictly 1 hand at a time!)
        if (!_leftHandStep.IsStepping && !_rightHandStep.IsStepping && rungYs.Length >= 2)
        {
            EvaluateHandStepTrigger(rungYs, rungFaceWorldXz, climberRight, handSpread, shoulderWorldY, climbVelocityY);
        }

        // Trigger procedural boot-over-boot rung steps (strictly 1 boot at a time!)
        if (!_leftFootStep.IsStepping && !_rightFootStep.IsStepping && rungYs.Length >= 2)
        {
            EvaluateFootStepTrigger(rungYs, rungFaceWorldXz, climberRight, footSpread, footWorldY, climbVelocityY);
        }

        // Compute live world bar positions for all 4 limbs
        Vector3 leftBarGoal = BuildBarPoint(rungFaceWorldXz, climberRight, -handSpread, rungYs[Math.Clamp(_leftHandStep.RungIndex, 0, rungYs.Length - 1)]);
        Vector3 rightBarGoal = BuildBarPoint(rungFaceWorldXz, climberRight, handSpread, rungYs[Math.Clamp(_rightHandStep.RungIndex, 0, rungYs.Length - 1)]);
        Vector3 leftFootGoal = BuildBarPoint(rungFaceWorldXz, climberRight, -footSpread, rungYs[Math.Clamp(_leftFootStep.RungIndex, 0, rungYs.Length - 1)]);
        Vector3 rightFootGoal = BuildBarPoint(rungFaceWorldXz, climberRight, footSpread, rungYs[Math.Clamp(_rightFootStep.RungIndex, 0, rungYs.Length - 1)]);

        _leftHandStep.CurrentBarWorld = SampleHandWorld(_leftHandStep, leftBarGoal, flatOut, out float leftCurlDeg);
        _rightHandStep.CurrentBarWorld = SampleHandWorld(_rightHandStep, rightBarGoal, flatOut, out float rightCurlDeg);
        _leftFootStep.CurrentBarWorld = SampleFootWorld(_leftFootStep, leftFootGoal, flatOut);
        _rightFootStep.CurrentBarWorld = SampleFootWorld(_rightFootStep, rightFootGoal, flatOut);

        _skeleton.ResetBonePoses();

        // Subtle hip weight shift toward whichever hand is higher
        float handDiff = Mathf.Clamp(_rightHandStep.CurrentBarWorld.Y - _leftHandStep.CurrentBarWorld.Y, -0.4f, 0.4f);
        float hipRoll = handDiff * 7.5f;
        if (_pelvisIdx >= 0)
        {
            _skeleton.SetBonePosePosition(_pelvisIdx, _pelvisRestPos + new Vector3(handDiff * 0.035f, 0.0f, 0.0f));
            ApplyCharacterEuler(_pelvisIdx, _pelvisRestG, new Vector3(-2.0f, 0.0f, hipRoll));
        }

        ApplyCharacterEuler(_spine1Idx, _spine1RestG, new Vector3(2.0f, 0.0f, -hipRoll * 0.35f));
        ApplyCharacterEuler(_spine2Idx, _spine2RestG, new Vector3(3.0f, 0.0f, -hipRoll * 0.35f));
        ApplyCharacterEuler(_spine3Idx, _spine3RestG, new Vector3(4.0f, 0.0f, 0.0f));
        ApplyCharacterEuler(_neckIdx, _neckRestG, new Vector3(-4.0f, 0.0f, 0.0f));
        ApplyCharacterEuler(_headIdx, _headRestG, Vector3.Zero);

        Transform3D skWorldInv = _skeleton.GlobalTransform.AffineInverse();

        SolveLegWorldIk(_leftLeg, isLeft: true, skWorldInv, _leftFootStep.CurrentBarWorld, flatOut, barRadius);
        SolveLegWorldIk(_rightLeg, isLeft: false, skWorldInv, _rightFootStep.CurrentBarWorld, flatOut, barRadius);

        SolveHandWorldIk(_leftArm, isLeft: true, skWorldInv, _leftHandStep.CurrentBarWorld, flatOut, barRadius, leftCurlDeg);
        SolveHandWorldIk(_rightArm, isLeft: false, skWorldInv, _rightHandStep.CurrentBarWorld, flatOut, barRadius, rightCurlDeg);
    }

    public Vector3 GetHandPositionInPlayerSpace(bool isLeft, Node3D playerNode)
    {
        ArmChain arm = isLeft ? _leftArm : _rightArm;
        if (arm.PalmIdx < 0)
            return Vector3.Zero;
        Vector3 worldPos = _skeleton.GlobalTransform * _skeleton.GetBoneGlobalPose(arm.PalmIdx).Origin;
        return playerNode.GlobalTransform.AffineInverse() * worldPos;
    }

    public Vector3 GetKneePositionInPlayerSpace(bool isLeft, Node3D playerNode)
    {
        LegChain leg = isLeft ? _leftLeg : _rightLeg;
        if (leg.CalfIdx < 0)
            return Vector3.Zero;
        Vector3 worldPos = _skeleton.GlobalTransform * _skeleton.GetBoneGlobalPose(leg.CalfIdx).Origin;
        return playerNode.GlobalTransform.AffineInverse() * worldPos;
    }

    private void SnapLimbsToDetectedRungs(
        ReadOnlySpan<float> rungYs,
        Vector3 rungFaceXz,
        Vector3 climberRight,
        float handSpread,
        float footSpread,
        float shoulderWorldY,
        float footWorldY)
    {
        int lowerHandIdx = FindClosestIndex(rungYs, shoulderWorldY - 0.10f);
        int upperHandIdx = Math.Min(lowerHandIdx + 1, rungYs.Length - 1);
        if (upperHandIdx == lowerHandIdx && lowerHandIdx > 0)
            lowerHandIdx = upperHandIdx - 1;

        _leftHandStep.RungIndex = lowerHandIdx;
        _leftHandStep.IsStepping = false;
        _leftHandStep.CurrentBarWorld = BuildBarPoint(rungFaceXz, climberRight, -handSpread, rungYs[lowerHandIdx]);

        _rightHandStep.RungIndex = upperHandIdx;
        _rightHandStep.IsStepping = false;
        _rightHandStep.CurrentBarWorld = BuildBarPoint(rungFaceXz, climberRight, handSpread, rungYs[upperHandIdx]);

        int lowerFootIdx = FindClosestIndex(rungYs, footWorldY + 0.05f);
        int upperFootIdx = Math.Min(lowerFootIdx + 1, rungYs.Length - 1);

        _rightFootStep.RungIndex = lowerFootIdx;
        _rightFootStep.IsStepping = false;
        _rightFootStep.CurrentBarWorld = BuildBarPoint(rungFaceXz, climberRight, footSpread, rungYs[lowerFootIdx]);

        _leftFootStep.RungIndex = upperFootIdx;
        _leftFootStep.IsStepping = false;
        _leftFootStep.CurrentBarWorld = BuildBarPoint(rungFaceXz, climberRight, -footSpread, rungYs[upperFootIdx]);
    }

    private void EvaluateHandStepTrigger(
        ReadOnlySpan<float> rungYs,
        Vector3 rungFaceXz,
        Vector3 climberRight,
        float handSpread,
        float shoulderWorldY,
        float climbVelY)
    {
        int lastIdx = rungYs.Length - 1;
        bool leftIsLower = _leftHandStep.RungIndex <= _rightHandStep.RungIndex;
        LimbStepper lowHand = leftIsLower ? _leftHandStep : _rightHandStep;
        LimbStepper highHand = leftIsLower ? _rightHandStep : _leftHandStep;
        float lowSign = leftIsLower ? -1.0f : 1.0f;
        float highSign = -lowSign;

        float lowY = rungYs[Math.Clamp(lowHand.RungIndex, 0, lastIdx)];
        float highY = rungYs[Math.Clamp(highHand.RungIndex, 0, lastIdx)];

        // Climbing up (or shoulder rose above comfortable chest grip): lower hand reaches OVER upper hand onto highIdx + 1
        if (climbVelY >= -0.05f && lowY < shoulderWorldY - 0.16f && highHand.RungIndex < lastIdx)
        {
            int nextIdx = Math.Min(highHand.RungIndex + 1, lastIdx);
            int chosenIdx = rungYs[nextIdx] <= shoulderWorldY + 0.45f
                ? nextIdx
                : (lowY < shoulderWorldY - 0.40f ? highHand.RungIndex : -1);
            if (chosenIdx >= 0 && chosenIdx != lowHand.RungIndex)
            {
                lowHand.StepFromWorld = BuildBarPoint(rungFaceXz, climberRight, handSpread * lowSign, lowY);
                lowHand.RungIndex = chosenIdx;
                lowHand.Elapsed = 0.0f;
                lowHand.IsStepping = true;
                return;
            }
        }

        // Climbing down (or shoulder dropped below upper grip): upper hand reaches UNDER lower hand onto lowIdx - 1
        if (climbVelY <= 0.05f && highY > shoulderWorldY + 0.30f && lowHand.RungIndex > 0)
        {
            int prevIdx = Math.Max(lowHand.RungIndex - 1, 0);
            int chosenIdx = rungYs[prevIdx] >= shoulderWorldY - 0.43f
                ? prevIdx
                : (highY > shoulderWorldY + 0.42f ? lowHand.RungIndex : -1);
            if (chosenIdx >= 0 && chosenIdx != highHand.RungIndex)
            {
                highHand.StepFromWorld = BuildBarPoint(rungFaceXz, climberRight, handSpread * highSign, highY);
                highHand.RungIndex = chosenIdx;
                highHand.Elapsed = 0.0f;
                highHand.IsStepping = true;
            }
        }
    }

    private void EvaluateFootStepTrigger(
        ReadOnlySpan<float> rungYs,
        Vector3 rungFaceXz,
        Vector3 climberRight,
        float footSpread,
        float footWorldY,
        float climbVelY)
    {
        int lastIdx = rungYs.Length - 1;
        bool leftIsLower = _leftFootStep.RungIndex <= _rightFootStep.RungIndex;
        LimbStepper lowFoot = leftIsLower ? _leftFootStep : _rightFootStep;
        LimbStepper highFoot = leftIsLower ? _rightFootStep : _leftFootStep;
        float lowSign = leftIsLower ? -1.0f : 1.0f;
        float highSign = -lowSign;

        float lowY = rungYs[Math.Clamp(lowFoot.RungIndex, 0, lastIdx)];
        float highY = rungYs[Math.Clamp(highFoot.RungIndex, 0, lastIdx)];

        if (climbVelY >= -0.05f && lowY < footWorldY - 0.08f && highFoot.RungIndex < lastIdx)
        {
            int nextIdx = Math.Min(highFoot.RungIndex + 1, lastIdx);
            if (rungYs[nextIdx] <= footWorldY + 0.56f)
            {
                lowFoot.StepFromWorld = BuildBarPoint(rungFaceXz, climberRight, footSpread * lowSign, lowY);
                lowFoot.RungIndex = nextIdx;
                lowFoot.Elapsed = 0.0f;
                lowFoot.IsStepping = true;
                return;
            }
        }

        if (climbVelY <= 0.05f && highY > footWorldY + 0.44f && lowFoot.RungIndex > 0)
        {
            int prevIdx = Math.Max(lowFoot.RungIndex - 1, 0);
            highFoot.StepFromWorld = BuildBarPoint(rungFaceXz, climberRight, footSpread * highSign, highY);
            highFoot.RungIndex = prevIdx;
            highFoot.Elapsed = 0.0f;
            highFoot.IsStepping = true;
        }
    }

    private static void TickStepper(LimbStepper stepper, float dt, float duration)
    {
        if (!stepper.IsStepping)
            return;
        stepper.Elapsed += dt;
        if (stepper.Elapsed >= duration)
        {
            stepper.Elapsed = duration;
            stepper.IsStepping = false;
        }
    }

    private static Vector3 BuildBarPoint(Vector3 rungFaceXz, Vector3 climberRight, float lateralOffset, float rungWorldY)
    {
        return new Vector3(
            rungFaceXz.X + climberRight.X * lateralOffset,
            rungWorldY,
            rungFaceXz.Z + climberRight.Z * lateralOffset);
    }

    private static Vector3 SampleHandWorld(LimbStepper stepper, Vector3 goalBarWorld, Vector3 flatOut, out float curlDeg)
    {
        if (!stepper.IsStepping)
        {
            curlDeg = -68.0f; // Tight C-hook clasp wrapped around the rung bar
            return goalBarWorld;
        }

        float t = Mathf.Clamp(stepper.Elapsed / HandStepDuration, 0.0f, 1.0f);
        float smooth = t * t * (3.0f - 2.0f * t);
        float arc = Mathf.Sin(t * Mathf.Pi);
        curlDeg = Mathf.Lerp(-68.0f, -14.0f, arc);
        return stepper.StepFromWorld.Lerp(goalBarWorld, smooth) + flatOut * (arc * 0.095f);
    }

    private static Vector3 SampleFootWorld(LimbStepper stepper, Vector3 goalBarWorld, Vector3 flatOut)
    {
        if (!stepper.IsStepping)
            return goalBarWorld;

        float t = Mathf.Clamp(stepper.Elapsed / FootStepDuration, 0.0f, 1.0f);
        float smooth = t * t * (3.0f - 2.0f * t);
        float arc = Mathf.Sin(t * Mathf.Pi);
        return stepper.StepFromWorld.Lerp(goalBarWorld, smooth) + flatOut * (arc * 0.11f) + Vector3.Up * (arc * 0.04f);
    }

    private void SolveHandWorldIk(
        ArmChain arm,
        bool isLeft,
        Transform3D skWorldInv,
        Vector3 barWorldPos,
        Vector3 flatOut,
        float barRadius,
        float fingerCurlDeg)
    {
        if (arm.UpperIdx < 0 || arm.ForeIdx < 0 || arm.PalmIdx < 0)
            return;

        // Place wrist (LPalm/RPalm) snug against the front-top of the rung bar so the palm underside
        // presses flush onto the +barRadius surface (zero daylight gap) and fingers wrap around the back!
        Vector3 wristWorld = barWorldPos + flatOut * (barRadius + 0.052f) + Vector3.Up * (barRadius - 0.006f);
        Vector3 targetSk = skWorldInv * wristWorld;

        if (arm.CollarIdx >= 0)
        {
            float shrug = Mathf.Clamp((targetSk.Y - 1.44f) * 22.0f, -4.0f, 11.0f) * (isLeft ? 1.0f : -1.0f);
            ApplyCharacterEuler(arm.CollarIdx, arm.CollarRestG, new Vector3(0.0f, 0.0f, shrug));
        }

        Vector3 shoulderPos = _skeleton.GetBoneGlobalPose(arm.UpperIdx).Origin;
        Vector3 toTarget = targetSk - shoulderPos;
        float rawDist = toTarget.Length();
        float maxReach = (arm.LenUpper + arm.LenFore) * 0.992f;
        float dist = Mathf.Clamp(rawDist, 0.08f, maxReach);
        Vector3 dir = toTarget / MathF.Max(rawDist, 0.0001f);

        Vector3 pole = new Vector3(isLeft ? 0.62f : -0.62f, -0.72f, -0.30f).Normalized();
        Vector3 planeNormal = dir.Cross(pole);
        if (planeNormal.LengthSquared() < 0.0001f)
            planeNormal = dir.Cross(Vector3.Up);
        planeNormal = planeNormal.Normalized();
        Vector3 bendPerp = planeNormal.Cross(dir).Normalized();

        float cosA = Mathf.Clamp((arm.LenUpper * arm.LenUpper + dist * dist - arm.LenFore * arm.LenFore) / MathF.Max(2.0f * arm.LenUpper * dist, 0.0001f), -1.0f, 1.0f);
        float sinA = MathF.Sqrt(MathF.Max(0.0f, 1.0f - cosA * cosA));
        Vector3 elbowPos = shoulderPos + (dir * cosA + bendPerp * sinA) * arm.LenUpper;

        Vector3 uCurDir = (elbowPos - shoulderPos).Normalized();
        Vector3 fCurDir = ((shoulderPos + dir * dist) - elbowPos).Normalized();

        Quaternion qUpper = new Quaternion(arm.UpperRestDir, uCurDir);
        Basis upperCurG = (new Basis(qUpper) * arm.UpperRestG).Orthonormalized();
        int upParentIdx = _skeleton.GetBoneParent(arm.UpperIdx);
        Basis upParentG = upParentIdx >= 0 ? _skeleton.GetBoneGlobalPose(upParentIdx).Basis : Basis.Identity;
        _skeleton.SetBonePoseRotation(arm.UpperIdx, (upParentG.Inverse() * upperCurG).Orthonormalized().GetRotationQuaternion());

        Vector3 fInhDir = (new Basis(qUpper) * arm.ForeRestDir).Normalized();
        Quaternion qFore = new Quaternion(fInhDir, fCurDir);
        Basis foreCurG = (new Basis(qFore) * new Basis(qUpper) * arm.ForeRestG).Orthonormalized();
        int foreParentIdx = _skeleton.GetBoneParent(arm.ForeIdx);
        Basis foreParentG = foreParentIdx >= 0 ? _skeleton.GetBoneGlobalPose(foreParentIdx).Basis : upperCurG;
        _skeleton.SetBonePoseRotation(arm.ForeIdx, (foreParentG.Inverse() * foreCurG).Orthonormalized().GetRotationQuaternion());

        // Compensate for static bend across intermediate twist segments (Forearm2/Forearm3) so Palm hits wristWorld to <1 mm
        Vector3 actualPalmSk = _skeleton.GetBoneGlobalPose(arm.PalmIdx).Origin;
        Vector3 actualForeVec = actualPalmSk - elbowPos;
        Vector3 desiredForeVec = (shoulderPos + dir * dist) - elbowPos;
        if (actualForeVec.LengthSquared() > 0.0001f && desiredForeVec.LengthSquared() > 0.0001f)
        {
            Quaternion qFix = new Quaternion(actualForeVec.Normalized(), desiredForeVec.Normalized());
            foreCurG = (new Basis(qFix) * foreCurG).Orthonormalized();
            _skeleton.SetBonePoseRotation(arm.ForeIdx, (foreParentG.Inverse() * foreCurG).Orthonormalized().GetRotationQuaternion());
        }

        // Orient Palm in Skeleton3D space (+X = climber Left, -X = climber Right, +Y = up, +Z = into ladder):
        // Measured BlankTarkovBase rest convention on BOTH LPalm & RPalm:
        //   Local +X = wrist-to-knuckles (10.75 cm), Local +Y = dorsal back-of-hand, Local -Y = palmar finger-curl side,
        //   Local +Z = X cross Y (Thumb/inward -X on LPalm; Pinky/outboard -X on RPalm — both det = +1!).
        Vector3 palmForwardSk = new Vector3(0.0f, -0.14f, 0.99f).Normalized();
        float signL = isLeft ? 1.0f : -1.0f;
        Vector3 rawDorsalUp = new Vector3(0.22f * signL, 0.96f, 0.14f).Normalized();
        Vector3 desiredBz = palmForwardSk.Cross(rawDorsalUp).Normalized();
        Vector3 desiredBy = desiredBz.Cross(palmForwardSk).Normalized();
        Basis desiredPalmG = new Basis(palmForwardSk, desiredBy, desiredBz).Orthonormalized();

        int palmParentIdx = _skeleton.GetBoneParent(arm.PalmIdx);
        Basis palmParentG = palmParentIdx >= 0 ? _skeleton.GetBoneGlobalPose(palmParentIdx).Basis : foreCurG;
        _skeleton.SetBonePoseRotation(arm.PalmIdx, (palmParentG.Inverse() * desiredPalmG).Orthonormalized().GetRotationQuaternion());

        foreach (DigitBone db in arm.Digits)
        {
            float cDeg = db.FingerNum == 1 ? fingerCurlDeg * 0.42f : fingerCurlDeg;
            Quaternion curlQ = new Quaternion(new Vector3(0.0f, 0.0f, 1.0f), Mathf.DegToRad(cDeg));
            _skeleton.SetBonePoseRotation(db.Index, db.RestLocal * curlQ);
        }
    }

    private void SolveLegWorldIk(
        LegChain leg,
        bool isLeft,
        Transform3D skWorldInv,
        Vector3 barWorldPos,
        Vector3 flatOut,
        float barRadius)
    {
        if (leg.Thigh1Idx < 0 || leg.CalfIdx < 0 || leg.FootIdx < 0)
            return;

        // Place ankle (Foot bone) above and slightly toward climber so the boot arch rests squarely on top of the rung!
        Vector3 ankleWorld = barWorldPos + Vector3.Up * (barRadius + 0.065f) + flatOut * (barRadius + 0.03f);
        Vector3 targetSk = skWorldInv * ankleWorld;

        Vector3 hipPos = _skeleton.GetBoneGlobalPose(leg.Thigh1Idx).Origin;
        Vector3 toTarget = targetSk - hipPos;
        float rawDist = toTarget.Length();
        float maxReach = (leg.LenThigh + leg.LenCalf) * 0.985f;
        float dist = Mathf.Clamp(rawDist, 0.12f, maxReach);
        Vector3 dir = toTarget / MathF.Max(rawDist, 0.0001f);

        // Knees bend forward (+Z toward ladder) and slightly outward (±X)
        Vector3 kneePole = new Vector3(isLeft ? 0.24f : -0.24f, 0.30f, 0.92f).Normalized();
        Vector3 planeNormal = dir.Cross(kneePole);
        if (planeNormal.LengthSquared() < 0.0001f)
            planeNormal = dir.Cross(Vector3.Forward);
        planeNormal = planeNormal.Normalized();
        Vector3 bendPerp = planeNormal.Cross(dir).Normalized();

        float cosA = Mathf.Clamp((leg.LenThigh * leg.LenThigh + dist * dist - leg.LenCalf * leg.LenCalf) / MathF.Max(2.0f * leg.LenThigh * dist, 0.0001f), -1.0f, 1.0f);
        float sinA = MathF.Sqrt(MathF.Max(0.0f, 1.0f - cosA * cosA));
        Vector3 kneePos = hipPos + (dir * cosA + bendPerp * sinA) * leg.LenThigh;

        Vector3 tCurDir = (kneePos - hipPos).Normalized();
        Vector3 cCurDir = ((hipPos + dir * dist) - kneePos).Normalized();

        Quaternion qThigh = new Quaternion(leg.ThighRestDir, tCurDir);
        Basis thighCurG = (new Basis(qThigh) * leg.Thigh1RestG).Orthonormalized();
        int tpIdx = _skeleton.GetBoneParent(leg.Thigh1Idx);
        Basis tpG = tpIdx >= 0 ? _skeleton.GetBoneGlobalPose(tpIdx).Basis : Basis.Identity;
        _skeleton.SetBonePoseRotation(leg.Thigh1Idx, (tpG.Inverse() * thighCurG).Orthonormalized().GetRotationQuaternion());

        Vector3 cInhDir = (new Basis(qThigh) * leg.CalfRestDir).Normalized();
        Quaternion qCalf = new Quaternion(cInhDir, cCurDir);
        Basis calfCurG = (new Basis(qCalf) * new Basis(qThigh) * leg.CalfRestG).Orthonormalized();
        int cpIdx = _skeleton.GetBoneParent(leg.CalfIdx);
        Basis cpG = cpIdx >= 0 ? _skeleton.GetBoneGlobalPose(cpIdx).Basis : thighCurG;
        _skeleton.SetBonePoseRotation(leg.CalfIdx, (cpG.Inverse() * calfCurG).Orthonormalized().GetRotationQuaternion());

        _skeleton.SetBonePoseRotation(leg.FootIdx, leg.FootRestLocal);
    }

    private void ApplyCharacterEuler(int boneIdx, Basis boneRestG, Vector3 degXyz)
    {
        if (boneIdx < 0)
            return;
        int parentIdx = _skeleton.GetBoneParent(boneIdx);
        Basis parentCurG = parentIdx >= 0 ? _skeleton.GetBoneGlobalPose(parentIdx).Basis : Basis.Identity;
        Basis parentRestG = parentIdx >= 0 ? _skeleton.GetBoneGlobalRest(parentIdx).Basis : Basis.Identity;
        Basis inherited = parentCurG * parentRestG.Inverse();
        Basis rJoint = Basis.FromEuler(
            new Vector3(Mathf.DegToRad(degXyz.X), Mathf.DegToRad(degXyz.Y), Mathf.DegToRad(degXyz.Z)),
            EulerOrder.Yxz);
        Basis curG = (rJoint * inherited * boneRestG).Orthonormalized();
        _skeleton.SetBonePoseRotation(boneIdx, (parentCurG.Inverse() * curG).Orthonormalized().GetRotationQuaternion());
    }

    private static int FindClosestIndex(ReadOnlySpan<float> values, float target)
    {
        if (values.Length == 0)
            return 0;
        int best = 0;
        float bestDiff = MathF.Abs(values[0] - target);
        for (int i = 1; i < values.Length; i++)
        {
            float d = MathF.Abs(values[i] - target);
            if (d < bestDiff)
            {
                bestDiff = d;
                best = i;
            }
        }
        return best;
    }

    private static ArmChain BuildArmChain(Skeleton3D sk, string side)
    {
        var arm = new ArmChain
        {
            CollarIdx = sk.FindBone($"Base Human{side}Collarbone"),
            UpperIdx = sk.FindBone($"Base Human{side}Upperarm"),
            ForeIdx = sk.FindBone($"Base Human{side}Forearm1"),
            PalmIdx = sk.FindBone($"Base Human{side}Palm"),
            KnuckleIdx = sk.FindBone($"Base Human{side}Digit21"),
        };

        arm.CollarRestG = GetGlobalRestBasis(sk, arm.CollarIdx);
        if (arm.UpperIdx >= 0 && arm.ForeIdx >= 0 && arm.PalmIdx >= 0)
        {
            Transform3D uRest = sk.GetBoneGlobalRest(arm.UpperIdx);
            Transform3D fRest = sk.GetBoneGlobalRest(arm.ForeIdx);
            Transform3D pRest = sk.GetBoneGlobalRest(arm.PalmIdx);
            arm.UpperRestG = uRest.Basis;
            arm.ForeRestG = fRest.Basis;
            arm.PalmRestLocal = sk.GetBoneRest(arm.PalmIdx).Basis.GetRotationQuaternion();
            arm.LenUpper = uRest.Origin.DistanceTo(fRest.Origin);
            arm.LenFore = fRest.Origin.DistanceTo(pRest.Origin);
            arm.UpperRestDir = (fRest.Origin - uRest.Origin).Normalized();
            arm.ForeRestDir = (pRest.Origin - fRest.Origin).Normalized();
            if (arm.KnuckleIdx >= 0)
                arm.PalmToKnuckleLen = pRest.Origin.DistanceTo(sk.GetBoneGlobalRest(arm.KnuckleIdx).Origin);
        }

        for (int d = 1; d <= 5; d++)
        {
            for (int seg = 1; seg <= 3; seg++)
            {
                int di = sk.FindBone($"Base Human{side}Digit{d}{seg}");
                if (di >= 0)
                    arm.Digits.Add(new DigitBone(di, d, sk.GetBoneRest(di).Basis.GetRotationQuaternion()));
            }
        }

        return arm;
    }

    private static LegChain BuildLegChain(Skeleton3D sk, string side)
    {
        var leg = new LegChain
        {
            Thigh1Idx = sk.FindBone($"Base Human{side}Thigh1"),
            CalfIdx = sk.FindBone($"Base Human{side}Calf"),
            FootIdx = sk.FindBone($"Base Human{side}Foot"),
        };
        if (leg.Thigh1Idx >= 0 && leg.CalfIdx >= 0 && leg.FootIdx >= 0)
        {
            Transform3D tRest = sk.GetBoneGlobalRest(leg.Thigh1Idx);
            Transform3D cRest = sk.GetBoneGlobalRest(leg.CalfIdx);
            Transform3D fRest = sk.GetBoneGlobalRest(leg.FootIdx);
            leg.Thigh1RestG = tRest.Basis;
            leg.CalfRestG = cRest.Basis;
            leg.FootRestLocal = sk.GetBoneRest(leg.FootIdx).Basis.GetRotationQuaternion();
            leg.LenThigh = tRest.Origin.DistanceTo(cRest.Origin);
            leg.LenCalf = cRest.Origin.DistanceTo(fRest.Origin);
            leg.ThighRestDir = (cRest.Origin - tRest.Origin).Normalized();
            leg.CalfRestDir = (fRest.Origin - cRest.Origin).Normalized();
        }
        return leg;
    }

    private static Basis GetGlobalRestBasis(Skeleton3D sk, int idx)
    {
        return idx >= 0 ? sk.GetBoneGlobalRest(idx).Basis : Basis.Identity;
    }
}
