using System.Collections.Generic;
using Godot;

namespace Cogito.Enemies.Visuals;

/// <summary>
/// C# 3PV port of Tarkov's TwistRelax (StoreValues from skeleton REST poses +
/// Relax on Forearm2 [0.2] and Forearm3 [0.4], preserving Palm world orientation).
/// </summary>
public partial class NpcForearmTwistModifier : SkeletonModifier3D
{
    private readonly record struct TwistBinding(
        int BoneIdx,
        int ParentIdx,
        int PalmIdx,
        Vector3 ParentRestAxis,
        Vector3 PalmRestAxis,
        float Crossfade
    );

    private List<TwistBinding>? _bindings;

    public override void _ProcessModificationWithDelta(double _delta)
    {
        Skeleton3D? skeleton = GetSkeleton();
        if (skeleton is null)
            return;

        if (_bindings is null && !BuildBindings(skeleton))
            return;

        foreach (TwistBinding b in _bindings!)
        {
            Transform3D palmPose = skeleton.GetBoneGlobalPose(b.PalmIdx);
            Transform3D bonePose = skeleton.GetBoneGlobalPose(b.BoneIdx);

            Vector3 parentWorld = (skeleton.GetBoneGlobalPose(b.ParentIdx).Basis * b.ParentRestAxis).Normalized();
            Vector3 childWorld = (palmPose.Basis * b.PalmRestAxis).Normalized();
            Vector3 target = parentWorld.Slerp(childWorld, b.Crossfade);

            Vector3 twistAxis = bonePose.Basis.X.Normalized();
            target -= twistAxis * target.Dot(twistAxis);
            if (target.LengthSquared() < 0.000001f)
                continue;

            float angle = bonePose.Basis.Y.Normalized().SignedAngleTo(target.Normalized(), twistAxis);
            Basis rotated = new Basis(twistAxis, angle) * bonePose.Basis;

            int parentOfBone = skeleton.GetBoneParent(b.BoneIdx);
            Basis parentBoneBasis = parentOfBone >= 0 ? skeleton.GetBoneGlobalPose(parentOfBone).Basis : Basis.Identity;
            skeleton.SetBonePoseRotation(
                b.BoneIdx,
                (parentBoneBasis.Inverse() * rotated).Orthonormalized().GetRotationQuaternion()
            );

            int palmParent = skeleton.GetBoneParent(b.PalmIdx);
            Basis palmParentBasis = palmParent >= 0 ? skeleton.GetBoneGlobalPose(palmParent).Basis : Basis.Identity;
            skeleton.SetBonePoseRotation(
                b.PalmIdx,
                (palmParentBasis.Inverse() * palmPose.Basis).Orthonormalized().GetRotationQuaternion()
            );
        }
    }

    private bool BuildBindings(Skeleton3D skeleton)
    {
        var list = new List<TwistBinding>(4);
        foreach (string side in new[] { "L", "R" })
        {
            string prefix = "Base Human" + side;
            int parent = skeleton.FindBone(prefix + "Forearm1");
            int palm = skeleton.FindBone(prefix + "Palm");
            if (parent < 0 || palm < 0)
                return false;

            Basis parentRestBasis = ComputeRestGlobalBasis(skeleton, parent);
            Basis palmRestBasis = ComputeRestGlobalBasis(skeleton, palm);

            foreach (int segment in new[] { 2, 3 })
            {
                int bone = skeleton.FindBone(prefix + "Forearm" + segment);
                if (bone < 0)
                    return false;

                Vector3 restAxis = ComputeRestGlobalBasis(skeleton, bone).Y.Normalized();
                float crossfade = segment == 2 ? 0.2f : 0.4f;
                list.Add(new TwistBinding(
                    bone,
                    parent,
                    palm,
                    parentRestBasis.Inverse() * restAxis,
                    palmRestBasis.Inverse() * restAxis,
                    crossfade
                ));
            }
        }

        _bindings = list;
        return true;
    }

    private static Basis ComputeRestGlobalBasis(Skeleton3D skeleton, int boneIdx)
    {
        var chain = new Stack<int>();
        int cur = boneIdx;
        while (cur >= 0)
        {
            chain.Push(cur);
            cur = skeleton.GetBoneParent(cur);
        }

        Basis basis = Basis.Identity;
        while (chain.Count > 0)
        {
            basis = (basis * skeleton.GetBoneRest(chain.Pop()).Basis).Orthonormalized();
        }
        return basis;
    }
}
