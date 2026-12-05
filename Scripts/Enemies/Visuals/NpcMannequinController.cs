using System.Collections.Generic;
using System.Text.Json;
using Godot;

namespace Cogito.Enemies.Visuals;

/// <summary>
/// Drives the Tarkov BlankTarkovBase 3PV mannequin on AI actors:
/// hides 1PV-only hands, blends EFT stand/crouch mocap poses plus procedural
/// lower-body stride, manages the SkeletonModifier3D stack, and performs
/// distance/frustum LOD culling on expensive IK/finger modifiers.
/// </summary>
public partial class NpcMannequinController : Node3D
{
    private const string PosesJsonPath = "res://Assets/Characters/BlankTarkovBase/eft_mannequin_poses.json";
    private const float LodMaxIkDistance = 45.0f;

    private readonly record struct BonePoseEntry(bool HasPos, Vector3 Pos, bool HasQuat, Quaternion Quat);

    private static Dictionary<string, Dictionary<string, BonePoseEntry>>? _cachedJsonPoses;

    private Node3D? _operator;
    private VisibleOnScreenNotifier3D? _visibilityNotifier;
    private NpcWeaponRig? _weaponRig;
    private Skeleton3D? _skeleton;

    private NpcSpineAimModifier? _spineAim;
    private TwoBoneIK3D? _armsIk;
    private NpcHandPoserModifier? _leftPoser;
    private NpcHandPoserModifier? _rightPoser;
    private CopyTransformModifier3D? _wristRotation;
    private NpcForearmTwistModifier? _forearmTwist;

    private Marker3D? _rightElbowPole;
    private Marker3D? _leftElbowPole;

    private float _crouchBlend;
    private float _walkPhase;
    private float _strideWeight;
    private float _smoothedAimPitch;
    private NpcLocomotionAnimator? _locomotion;

    private readonly Dictionary<int, BonePoseEntry> _standPose = new();
    private readonly Dictionary<int, BonePoseEntry> _crouchPose = new();
    private Vector3 _standPelvisPos = new(0.044f, 0.861f, -0.053f);
    private Vector3 _crouchPelvisPos = new(0.044f, 0.420f, -0.143f);
    private readonly Godot.Collections.Array<string> _modifierNames = new();

    public override void _Ready()
    {
        _operator = GetNodeOrNull<Node3D>("Operator");
        _visibilityNotifier = GetNodeOrNull<VisibleOnScreenNotifier3D>("VisibilityNotifier");
        _weaponRig = GetNodeOrNull<NpcWeaponRig>("WeaponRig");

        LoadPosesOnce();
        SetupOperatorVisibility();

        if (_operator is null)
            return;

        _skeleton = _operator.FindChild("Skeleton3D", true, false) as Skeleton3D;
        if (_skeleton is null)
        {
            GD.PushWarning("NpcMannequinController: Skeleton3D not found under Operator.");
            return;
        }

        BuildBoneMap("stand_idle_aim", _standPose, ref _standPelvisPos);
        BuildBoneMap("crouch_idle_aim", _crouchPose, ref _crouchPelvisPos);
        _locomotion = new NpcLocomotionAnimator(_skeleton);

        CreateElbowPoles();
        BuildModifierStack();
        if (_locomotion.IsReady)
            _locomotion.Update(0.0f, Vector2.Zero, false, false, false, false, 0.0f);
        else
            ApplyBlendedPose(0.0f, Vector2.Zero, 0.0f);
    }

    public Skeleton3D? GetSkeleton() => _skeleton;

    public NpcWeaponRig? GetWeaponRig() => _weaponRig;

    public Godot.Collections.Array<string> GetModifierStackNames() => _modifierNames.Duplicate();

    public float GetFlinchMagnitude() => _spineAim?.GetFlinchMagnitude() ?? 0.0f;

    public int GetLoadedClipCount() => _locomotion?.LoadedClipCount ?? 0;

    public string GetLocomotionStateName() => _locomotion?.CurrentState.ToString() ?? "Fallback";

    public float GetAdsWeight() => _locomotion?.AdsWeight ?? 0.0f;

    public float GetSprintBlend() => _locomotion?.SprintBlend ?? 0.0f;

    public void TriggerHitFlinch(Vector3 worldHitDir)
    {
        if (_spineAim is null || !IsInsideTree())
            return;
        Vector3 localDir = GlobalBasis.Inverse() * worldHitDir;
        _spineAim.ApplyHitFlinch(localDir, 1.0f);
    }

    public void UpdateLocomotion(
        float delta,
        Vector2 localVelXz,
        bool isCrouching,
        int alertLevel,
        bool isReloading,
        Vector3 aimTargetWorld,
        bool hasAimTarget)
    {
        UpdateLocomotionEx(delta, localVelXz, isCrouching, alertLevel, isReloading, aimTargetWorld, hasAimTarget, false, false, 0.0f);
    }

    public void UpdateLocomotionEx(
        float delta,
        Vector2 localVelXz,
        bool isCrouching,
        int alertLevel,
        bool isReloading,
        Vector3 aimTargetWorld,
        bool hasAimTarget,
        bool isSprinting,
        bool isAiming,
        float yawRateRad)
    {
        if (_skeleton is null || !IsInstanceValid(_skeleton))
            return;

        float targetCrouch = isCrouching ? 1.0f : 0.0f;
        _crouchBlend = Mathf.MoveToward(_crouchBlend, targetCrouch, delta * 8.0f);

        float horizSpeed = localVelXz.Length();
        float targetStride = Mathf.Clamp(horizSpeed / 2.2f, 0.0f, 1.0f);
        _strideWeight = Mathf.MoveToward(_strideWeight, targetStride, delta * 8.0f);
        _walkPhase = horizSpeed > 0.12f
            ? Mathf.PosMod(_walkPhase + delta * Mathf.Clamp(horizSpeed * 2.3f, 4.0f, 11.0f), Mathf.Tau)
            : 0.0f;

        float adsWeight = 0.0f;
        float sprintBlend = 0.0f;
        float crouchForRig = _crouchBlend;

        if (_locomotion is not null && _locomotion.IsReady)
        {
            _locomotion.Update(delta, localVelXz, isCrouching, isSprinting, isAiming, isReloading, yawRateRad);
            adsWeight = _locomotion.AdsWeight;
            sprintBlend = _locomotion.SprintBlend;
            crouchForRig = _locomotion.CrouchBlend;
        }
        else
        {
            ApplyBlendedPose(_crouchBlend, localVelXz, _strideWeight);
        }

        UpdateElbowPoles(crouchForRig, adsWeight, sprintBlend);

        float targetAimPitch = 0.0f;
        if (hasAimTarget && alertLevel >= 1 && IsInsideTree())
        {
            Vector3 chestWorld = GlobalPosition + Vector3.Up * Mathf.Lerp(1.38f, 0.88f, crouchForRig);
            Vector3 toTarget = aimTargetWorld - chestWorld;
            float horiz = new Vector2(toTarget.X, toTarget.Z).Length();
            targetAimPitch = Mathf.Clamp(Mathf.Atan2(toTarget.Y, Mathf.Max(horiz, 0.85f)), -0.65f, 0.65f);
        }

        _smoothedAimPitch = Mathf.Lerp(_smoothedAimPitch, targetAimPitch, Mathf.Clamp(delta * 10.0f, 0.0f, 1.0f));
        float effectivePitch = _smoothedAimPitch * (1.0f - sprintBlend);
        if (_spineAim is not null && IsInstanceValid(_spineAim))
        {
            _spineAim.StepFlinch(delta);
            _spineAim.SetAimAngles(alertLevel >= 1 ? effectivePitch : 0.0f, 0.0f);
            _weaponRig?.ApplyTorsoCounterRotation(_spineAim.GetFlinchEuler());
        }

        _weaponRig?.UpdateHoldStateEx(delta, alertLevel, isReloading, isCrouching, effectivePitch, sprintBlend, adsWeight);
        UpdateLodCulling();
    }

    private static void LoadPosesOnce()
    {
        if (_cachedJsonPoses is not null)
            return;

        _cachedJsonPoses = new Dictionary<string, Dictionary<string, BonePoseEntry>>();
        if (!FileAccess.FileExists(PosesJsonPath))
            return;

        string jsonText = FileAccess.GetFileAsString(PosesJsonPath);
        if (string.IsNullOrEmpty(jsonText))
            return;

        using JsonDocument doc = JsonDocument.Parse(jsonText);
        foreach (JsonProperty poseProp in doc.RootElement.EnumerateObject())
        {
            if (!poseProp.Value.TryGetProperty("bones", out JsonElement bonesEl) ||
                bonesEl.ValueKind != JsonValueKind.Object)
                continue;

            var boneMap = new Dictionary<string, BonePoseEntry>(128);
            foreach (JsonProperty boneProp in bonesEl.EnumerateObject())
            {
                bool hasPos = false;
                Vector3 pos = Vector3.Zero;
                bool hasQuat = false;
                Quaternion quat = Quaternion.Identity;

                if (boneProp.Value.TryGetProperty("pos", out JsonElement posEl) && posEl.GetArrayLength() == 3)
                {
                    hasPos = true;
                    pos = new Vector3(
                        posEl[0].GetSingle(),
                        posEl[1].GetSingle(),
                        posEl[2].GetSingle()
                    );
                }

                if (boneProp.Value.TryGetProperty("quat", out JsonElement quatEl) && quatEl.GetArrayLength() == 4)
                {
                    hasQuat = true;
                    quat = new Quaternion(
                        quatEl[0].GetSingle(),
                        quatEl[1].GetSingle(),
                        quatEl[2].GetSingle(),
                        quatEl[3].GetSingle()
                    ).Normalized();
                }

                boneMap[boneProp.Name] = new BonePoseEntry(hasPos, pos, hasQuat, quat);
            }

            _cachedJsonPoses[poseProp.Name] = boneMap;
        }
    }

    private void BuildBoneMap(string poseKey, Dictionary<int, BonePoseEntry> outMap, ref Vector3 pelvisPos)
    {
        outMap.Clear();
        if (_skeleton is null || _cachedJsonPoses is null || !_cachedJsonPoses.TryGetValue(poseKey, out var poseBones))
            return;

        foreach (KeyValuePair<string, BonePoseEntry> kvp in poseBones)
        {
            int idx = _skeleton.FindBone(kvp.Key);
            if (idx < 0)
                continue;
            outMap[idx] = kvp.Value;
            if (kvp.Key == "Base HumanPelvis" && kvp.Value.HasPos)
                pelvisPos = kvp.Value.Pos;
        }
    }

    private void SetupOperatorVisibility()
    {
        if (_operator is null)
            return;

        foreach (string part in new[] { "Head", "Torso", "Pants" })
        {
            if (_operator.FindChild(part, true, false) is MeshInstance3D mesh)
            {
                mesh.Visible = true;
                mesh.CastShadow = GeometryInstance3D.ShadowCastingSetting.On;
            }
        }

        if (_operator.FindChild("Hands_1PV", true, false) is MeshInstance3D hands1pv)
        {
            hands1pv.Visible = false;
            hands1pv.CastShadow = GeometryInstance3D.ShadowCastingSetting.Off;
        }
    }

    private void CreateElbowPoles()
    {
        _rightElbowPole = new Marker3D { Name = "RightElbowPole" };
        AddChild(_rightElbowPole);

        _leftElbowPole = new Marker3D { Name = "LeftElbowPole" };
        AddChild(_leftElbowPole);

        UpdateElbowPoles(0.0f);
    }

    private void UpdateElbowPoles(float crouchT, float adsWeight = 0.0f, float sprintBlend = 0.0f)
    {
        float drop = -0.44f * crouchT;
        Vector3 rightOffset = new Vector3(0.08f, -0.05f, 0.02f) * adsWeight
            + new Vector3(-0.04f, -0.08f, -0.04f) * sprintBlend;
        Vector3 leftOffset = new Vector3(-0.03f, 0.02f, 0.0f) * adsWeight
            + new Vector3(0.06f, -0.06f, -0.08f) * sprintBlend;

        if (_rightElbowPole is not null && IsInstanceValid(_rightElbowPole))
            _rightElbowPole.Position = new Vector3(-0.48f, 1.02f + drop, -0.04f) + rightOffset;
        if (_leftElbowPole is not null && IsInstanceValid(_leftElbowPole))
            _leftElbowPole.Position = new Vector3(0.30f, 1.02f + drop, 0.42f) + leftOffset;
    }

    private void BuildModifierStack()
    {
        if (_skeleton is null || _weaponRig is null)
            return;

        _modifierNames.Clear();
        _weaponRig.Setup(_skeleton, null, null);

        // 1. SpineAim (aim pitch + hit flinch)
        _spineAim = new NpcSpineAimModifier { Name = "SpineAim" };
        _skeleton.AddChild(_spineAim);
        _modifierNames.Add(_spineAim.Name);

        // 2. ArmsIK (TwoBoneIK3D on Right & Left arms -> WeaponRig hand targets)
        // SecondaryDirection.MinusY (4) matches 1PV MinusZ (6) under BlankTarkovBase's Rx(-90°) bone frame.
        const int elbowPoleDir = (int)SkeletonModifier3D.SecondaryDirection.MinusY;
        _armsIk = new TwoBoneIK3D { Name = "ArmsIK", SettingCount = 2 };
        _skeleton.AddChild(_armsIk);
        ConfigureIkBranch(0, "Base HumanRUpperarm", "Base HumanRForearm1", "Base HumanRPalm", elbowPoleDir, _weaponRig.RightHandTarget, _rightElbowPole);
        ConfigureIkBranch(1, "Base HumanLUpperarm", "Base HumanLForearm1", "Base HumanLPalm", elbowPoleDir, _weaponRig.LeftHandTarget, _leftElbowPole);
        _modifierNames.Add(_armsIk.Name);

        // 3. LeftHandPoser
        _leftPoser = new NpcHandPoserModifier
        {
            Name = "LeftHandPoser",
            Hand = 0,
            GripWeight = 1.0f,
            PoserWeight = 1.0f,
        };
        _skeleton.AddChild(_leftPoser);
        _modifierNames.Add(_leftPoser.Name);

        // 4. RightHandPoser
        _rightPoser = new NpcHandPoserModifier
        {
            Name = "RightHandPoser",
            Hand = 1,
            GripWeight = 1.0f,
            PoserWeight = 1.0f,
        };
        _skeleton.AddChild(_rightPoser);
        _modifierNames.Add(_rightPoser.Name);

        // 5. WristRotation
        _wristRotation = new CopyTransformModifier3D { Name = "WristRotation", SettingCount = 2 };
        _skeleton.AddChild(_wristRotation);
        ConfigureWristCopy(0, "Base HumanRPalm", _weaponRig.RightHandTarget);
        ConfigureWristCopy(1, "Base HumanLPalm", _weaponRig.LeftHandTarget);
        _modifierNames.Add(_wristRotation.Name);

        // 6. ForearmTwist
        _forearmTwist = new NpcForearmTwistModifier { Name = "ForearmTwist" };
        _skeleton.AddChild(_forearmTwist);
        _modifierNames.Add(_forearmTwist.Name);

        _weaponRig.SetHandPosers(_leftPoser, _rightPoser);
    }

    private void ConfigureIkBranch(
        int idx,
        string rootBone,
        string midBone,
        string endBone,
        int poleDir,
        Node3D? targetNode,
        Node3D? poleNode)
    {
        if (_armsIk is null || _skeleton is null)
            return;

        _armsIk.Set($"settings/{idx}/root_bone_name", rootBone);
        _armsIk.Set($"settings/{idx}/root_bone", _skeleton.FindBone(rootBone));
        _armsIk.Set($"settings/{idx}/middle_bone_name", midBone);
        _armsIk.Set($"settings/{idx}/middle_bone", _skeleton.FindBone(midBone));
        _armsIk.Set($"settings/{idx}/end_bone_name", endBone);
        _armsIk.Set($"settings/{idx}/end_bone", _skeleton.FindBone(endBone));
        _armsIk.Set($"settings/{idx}/use_virtual_end", false);
        _armsIk.Set($"settings/{idx}/extend_end_bone", false);
        _armsIk.Set($"settings/{idx}/pole_direction", poleDir);
        if (targetNode is not null && IsInstanceValid(targetNode) && targetNode.IsInsideTree())
            _armsIk.Set($"settings/{idx}/target_node", _armsIk.GetPathTo(targetNode));
        if (poleNode is not null && IsInstanceValid(poleNode) && poleNode.IsInsideTree())
            _armsIk.Set($"settings/{idx}/pole_node", _armsIk.GetPathTo(poleNode));
    }

    private void ConfigureWristCopy(int idx, string palmBone, Node3D? targetNode)
    {
        if (_wristRotation is null || _skeleton is null)
            return;

        _wristRotation.Set($"settings/{idx}/amount", 1.0f);
        _wristRotation.Set($"settings/{idx}/apply_bone_name", palmBone);
        _wristRotation.Set($"settings/{idx}/apply_bone", _skeleton.FindBone(palmBone));
        _wristRotation.Set($"settings/{idx}/reference_type", 1);
        _wristRotation.Set($"settings/{idx}/copy", 2);
        _wristRotation.Set($"settings/{idx}/axes", 7);
        _wristRotation.Set($"settings/{idx}/invert", 0);
        _wristRotation.Set($"settings/{idx}/additive", false);
        if (targetNode is not null && IsInstanceValid(targetNode) && targetNode.IsInsideTree())
            _wristRotation.Set($"settings/{idx}/reference_node", _wristRotation.GetPathTo(targetNode));
    }

    private void ApplyBlendedPose(float crouchT, Vector2 localVelXz, float strideW)
    {
        if (_skeleton is null)
            return;

        foreach (KeyValuePair<int, BonePoseEntry> kvp in _standPose)
        {
            int bi = kvp.Key;
            BonePoseEntry st = kvp.Value;
            BonePoseEntry cr = _crouchPose.TryGetValue(bi, out BonePoseEntry c) ? c : st;
            if (st.HasPos && cr.HasPos)
                _skeleton.SetBonePosePosition(bi, st.Pos.Lerp(cr.Pos, crouchT));
            if (st.HasQuat && cr.HasQuat)
                _skeleton.SetBonePoseRotation(bi, Nlerp(st.Quat, cr.Quat, crouchT));
        }

        if (strideW <= 0.001f)
            return;

        float strideAmp = Mathf.Lerp(0.38f, 0.24f, crouchT) * strideW;
        float forwardDir = Mathf.Clamp(localVelXz.Y, -1.0f, 1.0f);
        float strafeDir = Mathf.Clamp(localVelXz.X, -1.0f, 1.0f);
        float lSwing = Mathf.Sin(_walkPhase) * strideAmp;
        float rSwing = Mathf.Sin(_walkPhase + Mathf.Pi) * strideAmp;

        int pelvisIdx = _skeleton.FindBone("Base HumanPelvis");
        if (pelvisIdx >= 0)
        {
            Vector3 basePelvis = _standPelvisPos.Lerp(_crouchPelvisPos, crouchT);
            float bob = Mathf.Abs(Mathf.Sin(_walkPhase)) * 0.032f * strideW;
            _skeleton.SetBonePosePosition(pelvisIdx, basePelvis + new Vector3(0.0f, bob, 0.0f));
        }

        ApplyLegSwing("Base HumanLThigh1", "Base HumanLCalf", lSwing, forwardDir, strafeDir);
        ApplyLegSwing("Base HumanRThigh1", "Base HumanRCalf", rSwing, forwardDir, strafeDir);
    }

    private void ApplyLegSwing(string thighName, string calfName, float swing, float fwdSign, float strafeSign)
    {
        if (_skeleton is null)
            return;
        int thighIdx = _skeleton.FindBone(thighName);
        int calfIdx = _skeleton.FindBone(calfName);
        if (thighIdx >= 0)
        {
            float pitch = -swing * (Mathf.Abs(fwdSign) >= 0.2f ? 0.75f * fwdSign : 0.45f);
            float roll = swing * 0.35f * strafeSign;
            ApplySkeletonRot(thighIdx, Basis.FromEuler(new Vector3(pitch, 0.0f, roll)));
        }
        if (calfIdx >= 0)
        {
            float kneeBend = Mathf.Max(0.0f, swing) * 0.55f;
            ApplySkeletonRot(calfIdx, Basis.FromEuler(new Vector3(kneeBend, 0.0f, 0.0f)));
        }
    }

    private void ApplySkeletonRot(int boneIdx, Basis deltaBasis)
    {
        if (_skeleton is null)
            return;
        Basis boneBasis = _skeleton.GetBoneGlobalPose(boneIdx).Basis;
        int parentIdx = _skeleton.GetBoneParent(boneIdx);
        Basis parentBasis = parentIdx < 0 ? Basis.Identity : _skeleton.GetBoneGlobalPose(parentIdx).Basis;
        Quaternion localRot = (parentBasis.Inverse() * (deltaBasis * boneBasis)).Orthonormalized().GetRotationQuaternion();
        _skeleton.SetBonePoseRotation(boneIdx, localRot);
    }

    private void UpdateLodCulling()
    {
        Viewport? vp = GetViewport();
        Camera3D? cam = vp?.GetCamera3D();
        if (cam is null)
        {
            SetDetailIkActive(true);
            return;
        }
        float dist = cam.GlobalPosition.DistanceTo(GlobalPosition);
        bool onScreen = _visibilityNotifier is null || _visibilityNotifier.IsOnScreen();
        SetDetailIkActive(onScreen && dist <= LodMaxIkDistance);
    }

    private void SetDetailIkActive(bool enabled)
    {
        if (_armsIk is not null && IsInstanceValid(_armsIk)) _armsIk.Active = enabled;
        if (_leftPoser is not null && IsInstanceValid(_leftPoser)) _leftPoser.Active = enabled;
        if (_rightPoser is not null && IsInstanceValid(_rightPoser)) _rightPoser.Active = enabled;
        if (_wristRotation is not null && IsInstanceValid(_wristRotation)) _wristRotation.Active = enabled;
        if (_forearmTwist is not null && IsInstanceValid(_forearmTwist)) _forearmTwist.Active = enabled;
    }

    private static Quaternion Nlerp(Quaternion a, Quaternion b, float t)
    {
        float sign = a.Dot(b) < 0.0f ? -1.0f : 1.0f;
        return new Quaternion(
            Mathf.Lerp(a.X, b.X * sign, t),
            Mathf.Lerp(a.Y, b.Y * sign, t),
            Mathf.Lerp(a.Z, b.Z * sign, t),
            Mathf.Lerp(a.W, b.W * sign, t)
        ).Normalized();
    }
}
