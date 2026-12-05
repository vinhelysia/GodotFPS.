using Godot;

namespace Cogito.Player;

/// <summary>
/// Distributes 1PV player upper-body yaw twist, Tarkov lean roll, subtle chest pitch,
/// and freelook head/neck shadow yaw across BlankTarkovBase spine bones in skeleton space
/// (+Z forward, +Y up, +X left).
/// </summary>
[Tool]
[GlobalClass]
public partial class PlayerBodySpineModifier : SkeletonModifier3D
{
    private readonly record struct WeightedBoneSpec(string Name, float Weight);
    private readonly record struct ResolvedBone(int Index, float Weight);

    private static readonly WeightedBoneSpec[] TorsoBoneSpecs =
    [
        new("Base HumanSpine1", 0.20f),
        new("Base HumanSpine2", 0.30f),
        new("Base HumanSpine3", 0.30f),
        new("Base HumanRibcage", 0.20f),
    ];

    private static readonly WeightedBoneSpec[] PitchBoneSpecs =
    [
        new("Base HumanSpine2", 0.25f),
        new("Base HumanSpine3", 0.35f),
        new("Base HumanRibcage", 0.40f),
    ];

    private static readonly WeightedBoneSpec[] HeadBoneSpecs =
    [
        new("Base HumanNeck", 0.45f),
        new("Base HumanHead", 0.55f),
    ];

    public const float MaxTorsoYawRad = 0.85f;
    public const float MaxPitchOffsetRad = 0.22f;
    public const float MaxFreeLookYawRad = 1.60f;
    public const float DefaultLeanMaxRollRad = 0.314159f; // ~18 deg

    public float TorsoYawRad { get; set; }
    public float LeanAmount { get; set; }
    public float LeanMaxRollRad { get; set; } = DefaultLeanMaxRollRad;
    public float LookPitchRad { get; set; }
    public float FreeLookYawRad { get; set; }

    private ResolvedBone[] _torsoBones = [];
    private ResolvedBone[] _pitchBones = [];
    private ResolvedBone[] _headBones = [];
    private bool _bonesResolved;

    public override void _ProcessModificationWithDelta(double _delta)
    {
        Skeleton3D? skeleton = GetSkeleton();
        if (skeleton is null)
            return;

        if (!_bonesResolved)
            ResolveBones(skeleton);

        float torsoYaw = Mathf.Clamp(TorsoYawRad, -MaxTorsoYawRad, MaxTorsoYawRad);
        float leanRoll = Mathf.Clamp(LeanAmount, -1.0f, 1.0f) * LeanMaxRollRad;
        float pitch = Mathf.Clamp(-LookPitchRad * 0.12f, -MaxPitchOffsetRad, MaxPitchOffsetRad);
        float headYaw = Mathf.Clamp(FreeLookYawRad, -MaxFreeLookYawRad, MaxFreeLookYawRad);

        foreach (ResolvedBone entry in _torsoBones)
        {
            float y = torsoYaw * entry.Weight;
            float z = leanRoll * entry.Weight;
            if (Mathf.Abs(y) > 0.0001f || Mathf.Abs(z) > 0.0001f)
                ApplySkeletonSpaceRotation(skeleton, entry.Index, Basis.FromEuler(new Vector3(0.0f, y, z)));
        }

        if (Mathf.Abs(pitch) > 0.0001f)
        {
            foreach (ResolvedBone entry in _pitchBones)
                ApplySkeletonSpaceRotation(skeleton, entry.Index, Basis.FromEuler(new Vector3(pitch * entry.Weight, 0.0f, 0.0f)));
        }

        if (Mathf.Abs(headYaw) > 0.0001f)
        {
            foreach (ResolvedBone entry in _headBones)
                ApplySkeletonSpaceRotation(skeleton, entry.Index, Basis.FromEuler(new Vector3(0.0f, headYaw * entry.Weight, 0.0f)));
        }
    }

    private void ResolveBones(Skeleton3D skeleton)
    {
        _bonesResolved = true;
        _torsoBones = ResolveList(skeleton, TorsoBoneSpecs);
        _pitchBones = ResolveList(skeleton, PitchBoneSpecs);
        _headBones = ResolveList(skeleton, HeadBoneSpecs);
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
