using Godot;

namespace Cogito.Enemies.Visuals;

/// <summary>
/// C# 3PV port of Tarkov's HandPoser.SimpleGrip: converts authored 1PV
/// FirearmGripPose finger rotations into the BlankTarkovBase 3PV bone frame
/// (Rx(-90°) conjugation) and blends finger phalanges [1..15] without touching
/// the IK/CopyTransform-driven palm bone [0].
/// </summary>
public partial class NpcHandPoserModifier : SkeletonModifier3D
{
    private int[]? _bones;
    private Quaternion[]? _convertedRotations;

    public int Hand { get; set; }
    public float GripWeight { get; set; } = 1.0f;
    public float PoserWeight { get; set; } = 1.0f;
    public bool IgnoreIndexFinger { get; set; }

    public void SetGripPose(Resource? gripResource)
    {
        if (gripResource is null)
        {
            _convertedRotations = null;
            return;
        }

        Variant rotVar = gripResource.Get("rotations");
        if (rotVar.VariantType != Variant.Type.Array)
        {
            _convertedRotations = null;
            return;
        }

        Godot.Collections.Array raw = rotVar.AsGodotArray();
        if (raw.Count < 16)
        {
            _convertedRotations = null;
            return;
        }

        var converted = new Quaternion[16];
        for (int i = 0; i < 16; i++)
        {
            Quaternion q = raw[i].AsQuaternion();
            // BlankTarkovBase local bone frames are rotated by Rx(-90°) relative to
            // tarkov_spear_arms.tscn; conjugating q_3pv = Rx(-90°) * q_1pv * Rx(+90°)
            // maps (x, y, z, w) -> (x, z, -y, w).
            converted[i] = new Quaternion(q.X, q.Z, -q.Y, q.W).Normalized();
        }
        _convertedRotations = converted;
    }

    public override void _ProcessModificationWithDelta(double _delta)
    {
        Skeleton3D? skeleton = GetSkeleton();
        if (skeleton is null || _convertedRotations is null)
            return;

        float blend = Mathf.Clamp(GripWeight, 0.0f, 1.0f) * Mathf.Clamp(PoserWeight, 0.0f, 1.0f);
        if (blend <= 0.001f)
            return;

        if (_bones is null && !MapBones(skeleton))
            return;

        // Index 0 is Palm (driven by TwoBoneIK3D + WristRotation); indices 1..15 are Digit11..53.
        for (int i = 1; i < 16; i++)
        {
            if (IgnoreIndexFinger && (i == 5 || i == 6))
                continue;

            int boneIdx = _bones![i];
            Quaternion source = skeleton.GetBonePoseRotation(boneIdx);
            Quaternion target = _convertedRotations[i];
            skeleton.SetBonePoseRotation(boneIdx, Nlerp(source, target, blend));
        }
    }

    private bool MapBones(Skeleton3D skeleton)
    {
        string prefix = Hand == 0 ? "Base HumanL" : "Base HumanR";
        var bones = new int[16];

        bones[0] = skeleton.FindBone(prefix + "Palm");
        if (bones[0] < 0)
            return false;

        int slot = 1;
        for (int digit = 1; digit <= 5; digit++)
        {
            for (int joint = 1; joint <= 3; joint++)
            {
                int idx = skeleton.FindBone($"{prefix}Digit{digit}{joint}");
                if (idx < 0)
                    return false;
                bones[slot++] = idx;
            }
        }

        _bones = bones;
        return true;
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
