using Godot;

namespace Cogito.Enemies.Visuals;

/// <summary>
/// Distributes aim pitch/yaw and critically-damped hit flinch impulses across
/// the EFT upper-body spine chain in skeleton space so bone-local rest axis
/// differences never twist on an unintended axis.
/// </summary>
[Tool]
[GlobalClass]
public partial class NpcSpineAimModifier : SkeletonModifier3D
{
    private readonly record struct WeightedBoneSpec(string Name, float Weight);
    private readonly record struct ResolvedBone(int Index, float Weight);

    private static readonly WeightedBoneSpec[] AimBoneSpecs =
    [
        new("Base HumanSpine2", 0.18f),
        new("Base HumanSpine3", 0.22f),
        new("Base HumanRibcage", 0.25f),
        new("Base HumanNeck", 0.15f),
        new("Base HumanHead", 0.20f),
    ];

    private static readonly WeightedBoneSpec[] FlinchBoneSpecs =
    [
        new("Base HumanSpine3", 0.35f),
        new("Base HumanRibcage", 0.45f),
        new("Base HumanHead", 0.20f),
    ];

    public const float MaxAimPitchRad = 0.85f;
    public const float MaxAimYawRad = 0.55f;
    public const float MaxFlinchRad = 0.35f;

    private float _aimPitchRad;
    private float _aimYawRad;
    private Vector3 _flinchEuler = Vector3.Zero;
    private Vector3 _flinchVelocity = Vector3.Zero;

    private ResolvedBone[] _aimBones = [];
    private ResolvedBone[] _flinchBones = [];
    private bool _bonesResolved;

    public void SetAimAngles(float pitchRad, float yawRad = 0.0f)
    {
        _aimPitchRad = Mathf.Clamp(pitchRad, -MaxAimPitchRad, MaxAimPitchRad);
        _aimYawRad = Mathf.Clamp(yawRad, -MaxAimYawRad, MaxAimYawRad);
    }

    public void ApplyHitFlinch(Vector3 localHitDir, float strength = 1.0f)
    {
        Vector3 dir = localHitDir.LengthSquared() > 0.0001f
            ? localHitDir.Normalized()
            : new Vector3(0.0f, 0.0f, -1.0f);

        float pitchKick = -dir.Z * 0.22f * strength;
        float yawKick = -dir.X * 0.12f * strength;
        float rollKick = dir.X * 0.18f * strength;

        _flinchEuler = new Vector3(
            Mathf.Clamp(_flinchEuler.X + pitchKick, -MaxFlinchRad, MaxFlinchRad),
            Mathf.Clamp(_flinchEuler.Y + yawKick, -MaxFlinchRad, MaxFlinchRad),
            Mathf.Clamp(_flinchEuler.Z + rollKick, -MaxFlinchRad, MaxFlinchRad)
        );
    }

    public void StepFlinch(float delta)
    {
        if (delta <= 0.0f)
            return;

        if (_flinchEuler.LengthSquared() < 0.000001f && _flinchVelocity.LengthSquared() < 0.000001f)
        {
            _flinchEuler = Vector3.Zero;
            _flinchVelocity = Vector3.Zero;
            return;
        }

        const float Stiffness = 65.0f;
        const float Damping = 14.0f;
        Vector3 accel = (-Stiffness * _flinchEuler) - (Damping * _flinchVelocity);
        _flinchVelocity += accel * delta;
        _flinchEuler += _flinchVelocity * delta;
        _flinchEuler = new Vector3(
            Mathf.Clamp(_flinchEuler.X, -MaxFlinchRad, MaxFlinchRad),
            Mathf.Clamp(_flinchEuler.Y, -MaxFlinchRad, MaxFlinchRad),
            Mathf.Clamp(_flinchEuler.Z, -MaxFlinchRad, MaxFlinchRad)
        );
    }

    public Vector3 GetFlinchEuler() => _flinchEuler;

    public float GetFlinchMagnitude() => _flinchEuler.Length();

    public override void _ProcessModificationWithDelta(double _delta)
    {
        Skeleton3D? skeleton = GetSkeleton();
        if (skeleton is null)
            return;

        if (!_bonesResolved)
            ResolveBones(skeleton);

        // In +Z-forward / +Y-up / +X-left mannequin space, pitching up rotates negatively around +X.
        foreach (ResolvedBone entry in _aimBones)
        {
            float p = -_aimPitchRad * entry.Weight;
            float y = _aimYawRad * entry.Weight;
            if (Mathf.Abs(p) > 0.0001f || Mathf.Abs(y) > 0.0001f)
                ApplySkeletonSpaceRotation(skeleton, entry.Index, Basis.FromEuler(new Vector3(p, y, 0.0f)));
        }

        if (_flinchEuler.LengthSquared() > 0.000001f)
        {
            foreach (ResolvedBone entry in _flinchBones)
                ApplySkeletonSpaceRotation(skeleton, entry.Index, Basis.FromEuler(_flinchEuler * entry.Weight));
        }
    }

    private void ResolveBones(Skeleton3D skeleton)
    {
        _bonesResolved = true;
        _aimBones = ResolveList(skeleton, AimBoneSpecs);
        _flinchBones = ResolveList(skeleton, FlinchBoneSpecs);
    }

    private static ResolvedBone[] ResolveList(Skeleton3D skeleton, WeightedBoneSpec[] specs)
    {
        var list = new System.Collections.Generic.List<ResolvedBone>(specs.Length);
        foreach (WeightedBoneSpec spec in specs)
        {
            int idx = skeleton.FindBone(spec.Name);
            if (idx >= 0)
                list.Add(new ResolvedBone(idx, spec.Weight));
        }
        return list.ToArray();
    }

    private static void ApplySkeletonSpaceRotation(Skeleton3D skeleton, int boneIdx, Basis deltaBasis)
    {
        Basis boneBasis = skeleton.GetBoneGlobalPose(boneIdx).Basis;
        Basis rotatedGlobal = deltaBasis * boneBasis;
        int parentIdx = skeleton.GetBoneParent(boneIdx);
        Basis parentBasis = parentIdx < 0
            ? Basis.Identity
            : skeleton.GetBoneGlobalPose(parentIdx).Basis;
        Quaternion localRot = (parentBasis.Inverse() * rotatedGlobal).Orthonormalized().GetRotationQuaternion();
        skeleton.SetBonePoseRotation(boneIdx, localRot);
    }
}
