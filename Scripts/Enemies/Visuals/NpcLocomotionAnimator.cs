using System;
using Godot;

namespace Cogito.Enemies.Visuals;

/// <summary>
/// Evaluates EFT Base Layer transitions (`Idle`, `Move`, `Sprint`,
/// `SprintToIdle`, `TurnLeft`, `TurnRight`) + `Additive_ISaim` (`NoAim`,
/// `AimIn`, `AimOut`) on BlankTarkovBase using native EFT clip curves and
/// verified transition durations from FastAnimatorSystem.
/// </summary>
public sealed class NpcLocomotionAnimator
{
    public enum BaseState
    {
        Idle,
        Move,
        Sprint,
        SprintToIdle,
        TurnLeft,
        TurnRight,
        Jump,
        Fall,
        Land,
    }

    public enum AdsState
    {
        NoAim,
        AimIn,
        AimOut,
    }

    private const float IdleMoveBlendSec = 0.15f;
    private const float IdleToSprintSec = 0.133f;
    private const float MoveToSprintSec = 0.201f;
    private const float SprintToMoveSec = 0.330f;
    private const float SprintToStopSec = 0.05f;
    private const float StopToIdleSec = 0.08f;
    private const float StopToMoveSec = 0.25f;
    private const float IdleToTurnSec = 0.05f;
    private const float TurnToIdleSec = 0.08f;
    private const float TurnRateThresholdRad = 1.15f;
    private const float AdsDurationFallback = 0.4667f;
    private const float AdsReleaseGraceSec = 0.22f;

    private static readonly string[] WalkClips =
    [
        "walk_aim_0", "walk_aim_45", "walk_aim_90", "walk_aim_135",
        "walk_aim_180", "walk_aim_225", "walk_aim_270", "walk_aim_315",
    ];

    private static readonly string[] RunClips =
    [
        "run_aim_0", "run_aim_45", "run_aim_90", "run_aim_135",
        "run_aim_180", "run_aim_225", "run_aim_270", "run_aim_315",
    ];

    private static readonly string[] CrouchClips =
    [
        "crouch_aim_0", "crouch_aim_45", "crouch_aim_90", "crouch_aim_135",
        "crouch_aim_180", "crouch_aim_225", "crouch_aim_270", "crouch_aim_315",
    ];

    private readonly NpcClipLibrary? _lib;
    private readonly Skeleton3D _skeleton;
    private readonly int[] _boneMap;

    private readonly NpcClipLibrary.BoneTransform[] _currentPose;
    private readonly NpcClipLibrary.BoneTransform[] _fromPose;
    private readonly NpcClipLibrary.BoneTransform[] _standDir0;
    private readonly NpcClipLibrary.BoneTransform[] _standDir1;
    private readonly NpcClipLibrary.BoneTransform[] _runTemp;
    private readonly NpcClipLibrary.BoneTransform[] _crouchDir0;
    private readonly NpcClipLibrary.BoneTransform[] _crouchDir1;

    private BaseState _state = BaseState.Idle;
    private float _stateTime;
    private float _movePhase;
    private float _sprintTime;

    private bool _inTransition;
    private float _transitionElapsed;
    private float _transitionDuration;

    private AdsState _adsState = AdsState.NoAim;
    private float _adsClipTime;
    private float _adsWeight;
    private float _adsReleaseTimer;

    private float _crouchBlend;
    private float _sprintBlend;
    private float _runBlend;
    private Vector2 _smoothedVelXz = Vector2.Zero;
    private bool _wasInAir;
    private float _lastAirVerticalVel;
    private bool _landHard;

    public NpcLocomotionAnimator(Skeleton3D skeleton)
    {
        _skeleton = skeleton;
        _lib = NpcClipLibrary.GetShared();
        int boneCount = Math.Max(skeleton.GetBoneCount(), 1);
        _boneMap = _lib is not null ? _lib.BindBoneIndices(skeleton) : Array.Empty<int>();

        _currentPose = new NpcClipLibrary.BoneTransform[boneCount];
        _fromPose = new NpcClipLibrary.BoneTransform[boneCount];
        _standDir0 = new NpcClipLibrary.BoneTransform[boneCount];
        _standDir1 = new NpcClipLibrary.BoneTransform[boneCount];
        _runTemp = new NpcClipLibrary.BoneTransform[boneCount];
        _crouchDir0 = new NpcClipLibrary.BoneTransform[boneCount];
        _crouchDir1 = new NpcClipLibrary.BoneTransform[boneCount];
    }

    public bool IsReady => _lib is not null && _lib.ClipCount > 0;
    public int LoadedClipCount => _lib?.ClipCount ?? 0;
    public BaseState CurrentState => _state;
    public AdsState CurrentAdsState => _adsState;
    public float CrouchBlend => _crouchBlend;
    public float SprintBlend => _sprintBlend;
    public float AdsWeight => _adsWeight;

    public void Update(
        float delta,
        Vector2 localVelXz,
        bool isCrouching,
        bool isSprinting,
        bool isAiming,
        bool isReloading,
        float yawRateRad)
    {
        UpdateWithAir(delta, localVelXz, isCrouching, isSprinting, isAiming, isReloading, yawRateRad, false, 0.0f);
    }

    public void UpdateWithAir(
        float delta,
        Vector2 localVelXz,
        bool isCrouching,
        bool isSprinting,
        bool isAiming,
        bool isReloading,
        float yawRateRad,
        bool isInAir,
        float verticalVel)
    {
        if (!IsReady || _lib is null)
            return;

        float dt = Math.Max(delta, 0.0f);
        _crouchBlend = Mathf.MoveToward(_crouchBlend, isCrouching ? 1.0f : 0.0f, dt * 6.5f);

        float rawHoriz = localVelXz.Length();
        float smoothRate = Mathf.Clamp(dt * 14.0f, 0.0f, 1.0f);
        _smoothedVelXz = _smoothedVelXz.Lerp(localVelXz, smoothRate);
        float horizNorm = _smoothedVelXz.Length();
        bool moving = rawHoriz > 0.08f;

        bool effectiveSprint = isSprinting && !isCrouching && !isReloading && Math.Max(rawHoriz, horizNorm) > 0.35f;
        bool effectiveAds = isAiming && !effectiveSprint && !isReloading;

        _sprintBlend = Mathf.MoveToward(_sprintBlend, effectiveSprint ? 1.0f : 0.0f, dt * 6.5f);
        _runBlend = Mathf.MoveToward(_runBlend, Mathf.Clamp((horizNorm - 0.50f) / 0.35f, 0.0f, 1.0f), dt * 6.0f);

        StepBaseStateMachine(dt, horizNorm, moving, effectiveSprint, yawRateRad, isInAir, verticalVel);
        bool immediateAdsCancel = effectiveSprint || isReloading;
        StepAdsStateMachine(dt, effectiveAds, immediateAdsCancel);

        EvaluateCurrentBasePose(_currentPose);

        if (_inTransition)
        {
            _transitionElapsed += dt;
            if (_transitionElapsed >= _transitionDuration || _transitionDuration <= 0.001f)
            {
                _inTransition = false;
            }
            else
            {
                float u = Mathf.Clamp(_transitionElapsed / _transitionDuration, 0.0f, 1.0f);
                float smooth = u * u * (3.0f - 2.0f * u);
                // Blend _fromPose -> _currentPose into _runTemp then copy back so _fromPose stays crisp.
                NpcClipLibrary.CopyPose(_fromPose, _runTemp);
                NpcClipLibrary.BlendPoses(_runTemp, _currentPose, smooth);
                NpcClipLibrary.CopyPose(_runTemp, _currentPose);
            }
        }

        if (_adsWeight > 0.001f)
        {
            if (_adsState == AdsState.AimOut && _lib.TryGetClip("idle_aim_AimOut", out var aimOut) && aimOut is not null)
            {
                NpcClipLibrary.ApplyAdditiveOverlay(aimOut, _adsClipTime, aimOut.FrameCount - 1, 1.0f, _boneMap, _currentPose);
            }
            else if (_lib.TryGetClip("idle_aim_AimIn", out var aimIn) && aimIn is not null)
            {
                float sampleT = _adsState == AdsState.AimIn ? _adsClipTime : aimIn.Duration;
                NpcClipLibrary.ApplyAdditiveOverlay(aimIn, sampleT, 0, 1.0f, _boneMap, _currentPose);
            }
        }

        ApplyToSkeleton(_currentPose);
    }

    private void StepBaseStateMachine(float dt, float horizNorm, bool moving, bool effectiveSprint, float yawRateRad, bool isInAir, float verticalVel)
    {
        _stateTime += dt;

        if (isInAir)
        {
            _lastAirVerticalVel = Math.Min(_lastAirVerticalVel, verticalVel);
            if (!_wasInAir && verticalVel > 0.5f)
            {
                BeginTransition(BaseState.Jump, 0.08f);
            }
            else if (_state == BaseState.Jump)
            {
                float jumpDur = _lib!.TryGetClip("Jump", out var jc) && jc is not null ? jc.Duration : 0.85f;
                if (_stateTime >= jumpDur * 0.55f || verticalVel < -0.5f)
                    BeginTransition(BaseState.Fall, 0.12f);
            }
            else if (_state != BaseState.Jump && _state != BaseState.Fall)
            {
                BeginTransition(BaseState.Fall, 0.10f);
            }

            _wasInAir = true;
            return;
        }

        if (_wasInAir)
        {
            _landHard = _lastAirVerticalVel < -4.5f;
            _lastAirVerticalVel = 0.0f;
            _wasInAir = false;
            BeginTransition(BaseState.Land, 0.06f);
            return;
        }

        switch (_state)
        {
            case BaseState.Idle:
                if (effectiveSprint)
                {
                    BeginTransition(BaseState.Sprint, IdleToSprintSec);
                    break;
                }
                if (moving)
                {
                    BeginTransition(BaseState.Move, IdleMoveBlendSec);
                    break;
                }
                if (Mathf.Abs(yawRateRad) > TurnRateThresholdRad && !_inTransition && _adsWeight <= 0.25f)
                {
                    BeginTransition(yawRateRad > 0.0f ? BaseState.TurnLeft : BaseState.TurnRight, IdleToTurnSec);
                }
                break;

            case BaseState.TurnLeft:
            case BaseState.TurnRight:
                if (effectiveSprint)
                {
                    BeginTransition(BaseState.Sprint, IdleToSprintSec);
                    break;
                }
                if (moving)
                {
                    BeginTransition(BaseState.Move, IdleMoveBlendSec);
                    break;
                }
                string turnName = GetTurnClipName(_state == BaseState.TurnLeft);
                float turnDur = _lib!.TryGetClip(turnName, out var tc) && tc is not null ? tc.Duration : 0.833f;
                if (_stateTime >= turnDur * 0.95f)
                    BeginTransition(BaseState.Idle, TurnToIdleSec);
                break;

            case BaseState.Move:
                _movePhase = Mathf.PosMod(_movePhase + dt * Mathf.Clamp(0.65f + horizNorm * 0.95f, 0.55f, 1.45f), 1.0f);
                if (effectiveSprint)
                    BeginTransition(BaseState.Sprint, MoveToSprintSec);
                else if (!moving)
                    BeginTransition(BaseState.Idle, IdleMoveBlendSec);
                break;

            case BaseState.Sprint:
                _sprintTime += dt;
                if (!effectiveSprint)
                {
                    if (moving)
                        BeginTransition(BaseState.Move, SprintToMoveSec);
                    else
                        BeginTransition(BaseState.SprintToIdle, SprintToStopSec);
                }
                break;

            case BaseState.SprintToIdle:
                if (effectiveSprint)
                {
                    BeginTransition(BaseState.Sprint, IdleToSprintSec);
                    break;
                }
                if (moving)
                {
                    BeginTransition(BaseState.Move, StopToMoveSec);
                    break;
                }
                float stopDur = _lib!.TryGetClip("Transition_Sprint_To_Idle", out var sc) && sc is not null ? sc.Duration : 0.7667f;
                if (_stateTime >= stopDur)
                    BeginTransition(BaseState.Idle, StopToIdleSec);
                break;

            case BaseState.Jump:
            case BaseState.Fall:
                BeginTransition(BaseState.Land, 0.06f);
                break;

            case BaseState.Land:
                if (_stateTime >= 0.12f)
                {
                    if (effectiveSprint)
                    {
                        BeginTransition(BaseState.Sprint, 0.14f);
                        break;
                    }
                    if (moving)
                    {
                        BeginTransition(BaseState.Move, 0.14f);
                        break;
                    }
                }
                string landName = _landHard ? "Fall_End" : "Jump_end";
                float landDur = _lib!.TryGetClip(landName, out var lc) && lc is not null ? lc.Duration : 0.35f;
                if (_stateTime >= landDur * 0.9f)
                    BeginTransition(BaseState.Idle, 0.12f);
                break;
        }
    }

    private void StepAdsStateMachine(float dt, bool effectiveAds, bool immediateCancel)
    {
        float inDur = _lib!.TryGetClip("idle_aim_AimIn", out var inClip) && inClip is not null ? inClip.Duration : AdsDurationFallback;
        float outDur = _lib.TryGetClip("idle_aim_AimOut", out var outClip) && outClip is not null ? outClip.Duration : AdsDurationFallback;

        switch (_adsState)
        {
            case AdsState.NoAim:
                _adsWeight = 0.0f;
                _adsReleaseTimer = 0.0f;
                if (effectiveAds)
                {
                    _adsState = AdsState.AimIn;
                    _adsClipTime = 0.0f;
                }
                break;

            case AdsState.AimIn:
                if (effectiveAds)
                {
                    _adsReleaseTimer = 0.0f;
                    _adsClipTime = Math.Min(_adsClipTime + dt, inDur);
                    _adsWeight = inDur > 0.001f ? Mathf.Clamp(_adsClipTime / inDur, 0.0f, 1.0f) : 1.0f;
                    break;
                }

                _adsReleaseTimer = immediateCancel ? AdsReleaseGraceSec : _adsReleaseTimer + dt;
                if (_adsReleaseTimer < AdsReleaseGraceSec)
                    break;

                float frac = inDur > 0.001f ? Mathf.Clamp(_adsClipTime / inDur, 0.0f, 1.0f) : 0.0f;
                _adsState = AdsState.AimOut;
                _adsClipTime = outDur * (1.0f - frac);
                break;

            case AdsState.AimOut:
                _adsReleaseTimer = 0.0f;
                if (effectiveAds)
                {
                    float fracOut = outDur > 0.001f ? Mathf.Clamp(_adsClipTime / outDur, 0.0f, 1.0f) : 1.0f;
                    _adsState = AdsState.AimIn;
                    _adsClipTime = inDur * (1.0f - fracOut);
                    break;
                }
                _adsClipTime += dt;
                if (_adsClipTime >= outDur)
                {
                    _adsState = AdsState.NoAim;
                    _adsClipTime = 0.0f;
                    _adsWeight = 0.0f;
                }
                else
                {
                    _adsWeight = outDur > 0.001f ? Mathf.Clamp(1.0f - (_adsClipTime / outDur), 0.0f, 1.0f) : 0.0f;
                }
                break;
        }
    }

    private void BeginTransition(BaseState nextState, float duration)
    {
        if (_state == nextState)
            return;
        NpcClipLibrary.CopyPose(_currentPose, _fromPose);
        _state = nextState;
        _stateTime = 0.0f;
        _transitionElapsed = 0.0f;
        _transitionDuration = duration;
        _inTransition = duration > 0.001f;
        if (nextState == BaseState.Sprint)
            _sprintTime = 0.0f;
    }

    private void EvaluateCurrentBasePose(Span<NpcClipLibrary.BoneTransform> outPose)
    {
        NpcClipLibrary.ClearPose(outPose);

        switch (_state)
        {
            case BaseState.Idle:
                EvaluateIdlePose(outPose);
                break;

            case BaseState.Move:
                EvaluateMovePose(outPose);
                break;

            case BaseState.Sprint:
                EvaluateSprintPose(outPose);
                break;

            case BaseState.SprintToIdle:
            {
                string clipName = _crouchBlend > 0.5f ? "Transition_Sprint_To_Idle_Low" : "Transition_Sprint_To_Idle";
                if (_lib!.TryGetClip(clipName, out var c) && c is not null)
                    NpcClipLibrary.SampleClip(c, _stateTime, _boneMap, outPose);
                else
                    EvaluateIdlePose(outPose);
                break;
            }

            case BaseState.TurnLeft:
            case BaseState.TurnRight:
            {
                string clipName = GetTurnClipName(_state == BaseState.TurnLeft);
                if (_lib!.TryGetClip(clipName, out var c) && c is not null)
                    NpcClipLibrary.SampleClip(c, _stateTime, _boneMap, outPose);
                else
                    EvaluateIdlePose(outPose);
                break;
            }

            case BaseState.Jump:
            {
                if (_lib!.TryGetClip("Jump", out var jc) && jc is not null)
                    NpcClipLibrary.SampleClip(jc, _stateTime, _boneMap, outPose);
                else if (_lib.TryGetClip("Fall", out var fc) && fc is not null)
                    NpcClipLibrary.SampleClip(fc, _stateTime, _boneMap, outPose);
                else
                    EvaluateIdlePose(outPose);
                break;
            }

            case BaseState.Fall:
            {
                if (_lib!.TryGetClip("Fall", out var fc) && fc is not null)
                    NpcClipLibrary.SampleClip(fc, _stateTime, _boneMap, outPose);
                else
                    EvaluateIdlePose(outPose);
                break;
            }

            case BaseState.Land:
            {
                string clipName = _landHard ? "Fall_End" : "Jump_end";
                if (_lib!.TryGetClip(clipName, out var lc) && lc is not null)
                    NpcClipLibrary.SampleClip(lc, _stateTime, _boneMap, outPose);
                else
                    EvaluateIdlePose(outPose);
                break;
            }
        }
    }

    private string GetTurnClipName(bool isLeft)
    {
        if (_crouchBlend > 0.5f)
        {
            string lowName = isLeft ? "idle_Turn_L_Low" : "Idle_Turn_R_Low";
            if (_lib is not null && _lib.TryGetClip(lowName, out var lc) && lc is not null)
                return lowName;
        }
        return isLeft ? "idle_Turn_L" : "Idle_Turn_R";
    }

    private void EvaluateIdlePose(Span<NpcClipLibrary.BoneTransform> outPose)
    {
        if (_lib!.TryGetClip("idle_aim", out var standClip) && standClip is not null)
            NpcClipLibrary.SampleClip(standClip, _stateTime, _boneMap, outPose);

        if (_crouchBlend > 0.001f && _lib.TryGetClip("idle_aim_low", out var lowClip) && lowClip is not null)
        {
            NpcClipLibrary.ClearPose(_runTemp);
            NpcClipLibrary.SampleClip(lowClip, _stateTime, _boneMap, _runTemp);
            NpcClipLibrary.BlendPoses(outPose, _runTemp, _crouchBlend);
        }
    }

    private void EvaluateMovePose(Span<NpcClipLibrary.BoneTransform> outPose)
    {
        // Angle in [0, 360): +Y forward = 0 deg, +X right = 90 deg, -Y back = 180 deg, -X left = 270 deg.
        float deg = Mathf.RadToDeg(Mathf.Atan2(_smoothedVelXz.X, _smoothedVelXz.Y));
        deg = Mathf.PosMod(deg, 360.0f);
        float sectorF = deg / 45.0f;
        int s0 = ((int)Mathf.Floor(sectorF)) % 8;
        int s1 = (s0 + 1) % 8;
        float angT = sectorF - Mathf.Floor(sectorF);

        if (_crouchBlend < 0.999f)
        {
            SampleStandMoveSector(s0, _standDir0);
            if (angT > 0.001f && s1 != s0)
            {
                SampleStandMoveSector(s1, _standDir1);
                NpcClipLibrary.BlendPoses(_standDir0, _standDir1, angT);
            }
            NpcClipLibrary.CopyPose(_standDir0, outPose);
        }

        if (_crouchBlend > 0.001f)
        {
            SampleCrouchSector(s0, _crouchDir0);
            if (angT > 0.001f && s1 != s0)
            {
                SampleCrouchSector(s1, _crouchDir1);
                NpcClipLibrary.BlendPoses(_crouchDir0, _crouchDir1, angT);
            }

            if (_crouchBlend >= 0.999f)
                NpcClipLibrary.CopyPose(_crouchDir0, outPose);
            else
                NpcClipLibrary.BlendPoses(outPose, _crouchDir0, _crouchBlend);
        }
    }

    private void SampleStandMoveSector(int sectorIdx, Span<NpcClipLibrary.BoneTransform> dst)
    {
        NpcClipLibrary.ClearPose(dst);
        if (_lib!.TryGetClip(WalkClips[sectorIdx], out var wc) && wc is not null)
            NpcClipLibrary.SampleClip(wc, _movePhase * wc.Duration, _boneMap, dst);

        if (_runBlend > 0.001f && _lib.TryGetClip(RunClips[sectorIdx], out var rc) && rc is not null)
        {
            NpcClipLibrary.ClearPose(_runTemp);
            NpcClipLibrary.SampleClip(rc, _movePhase * rc.Duration, _boneMap, _runTemp);
            NpcClipLibrary.BlendPoses(dst, _runTemp, _runBlend);
        }
    }

    private void SampleCrouchSector(int sectorIdx, Span<NpcClipLibrary.BoneTransform> dst)
    {
        NpcClipLibrary.ClearPose(dst);
        if (_lib!.TryGetClip(CrouchClips[sectorIdx], out var cc) && cc is not null)
            NpcClipLibrary.SampleClip(cc, _movePhase * cc.Duration, _boneMap, dst);
    }

    private void EvaluateSprintPose(Span<NpcClipLibrary.BoneTransform> outPose)
    {
        if (!_lib!.TryGetClip("sprint_slow_0", out var center) || center is null)
        {
            EvaluateIdlePose(outPose);
            return;
        }

        NpcClipLibrary.SampleClip(center, _sprintTime, _boneMap, outPose);

        float directX = Mathf.Clamp(_smoothedVelXz.X, -1.0f, 1.0f);
        if (Mathf.Abs(directX) > 0.05f)
        {
            string sideName = directX < 0.0f ? "sprint_slow_340" : "sprint_slow_20";
            if (_lib.TryGetClip(sideName, out var sideClip) && sideClip is not null)
            {
                NpcClipLibrary.ClearPose(_runTemp);
                NpcClipLibrary.SampleClip(sideClip, _sprintTime, _boneMap, _runTemp);
                NpcClipLibrary.BlendPoses(outPose, _runTemp, Mathf.Abs(directX));
            }
        }
    }

    private void ApplyToSkeleton(ReadOnlySpan<NpcClipLibrary.BoneTransform> pose)
    {
        int count = Math.Min(pose.Length, _skeleton.GetBoneCount());
        for (int bi = 0; bi < count; bi++)
        {
            ref readonly NpcClipLibrary.BoneTransform bt = ref pose[bi];
            if (bt.HasPos)
                _skeleton.SetBonePosePosition(bi, bt.Pos);
            if (bt.HasRot)
                _skeleton.SetBonePoseRotation(bi, bt.Rot);
        }
    }
}
