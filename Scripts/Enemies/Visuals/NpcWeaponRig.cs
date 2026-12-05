using System;
using Godot;

namespace Cogito.Enemies.Visuals;

/// <summary>
/// Mounts WieldableItemPD.world_model onto the Tarkov 3PV skeleton at 1:1 scale,
/// locks both hands to each weapon's authored Tarkov 1PV palm markers converted
/// to the 3PV BlankTarkovBase frame, pivots aiming/recoil around the right palm,
/// fits muzzle attachments, detaches the support hand to chest pouch during reload,
/// and applies EFT 3PV softened recoil + torso counter-rotation.
/// </summary>
public partial class NpcWeaponRig : Node3D
{
    public const float RecoilSoftenFactor = 0.4f;
    public const float MaxRecoilBackMeters = 0.028f;
    public const float MaxRecoilUpMeters = 0.015f;
    public const float MaxRecoilPitchRad = 0.075f;

    private const string GripDir = "res://Assets/Weapons/FirstPersonArms/Grips/";
    private const int AttachmentSlotMuzzle = 1; // AttachmentItemPD.AttachmentSlot.MUZZLE

    // Target right-palm anchor in WeaponHoldAnchor (+Z forward, +Y up) space,
    // derived from EFT stand_idle_aim: Base HumanRPalm - Weapon_root_3rd_anim.
    private static readonly Vector3 RifleRightPalmAnchor = new(-0.027f, -0.103f, 0.151f);
    private static readonly Vector3 PistolRightPalmAnchor = new(-0.015f, -0.075f, 0.300f);

    private readonly record struct WeaponProfile(
        string Match,
        string RightGrip,
        string LeftGrip,
        Vector3 TargetRightPalmAnchor,
        Vector3 RightPalmPos,
        Basis RightPalmBasis,
        Vector3 LeftPalmPos,
        Basis LeftPalmBasis,
        bool IsPistol
    );

    private static readonly WeaponProfile DefaultRifleProfile = new(
        string.Empty,
        GripDir + "akm_right_grip.tres",
        GripDir + "akm_left_support.tres",
        RifleRightPalmAnchor,
        new Vector3(-0.0317f, -0.0931f, -0.2484f),
        new Basis(
            new Vector3(-0.0015f, 0.2076f, 0.9782f),
            new Vector3(-1.0000f, 0.0004f, -0.0016f),
            new Vector3(-0.0008f, -0.9782f, 0.2076f)
        ).Orthonormalized(),
        new Vector3(0.0442f, -0.0665f, 0.0889f),
        new Basis(
            new Vector3(-0.5473f, 0.3079f, 0.7783f),
            new Vector3(0.0157f, -0.9260f, 0.3773f),
            new Vector3(0.8368f, 0.2187f, 0.5019f)
        ).Orthonormalized(),
        false
    );

    private static readonly WeaponProfile[] WeaponProfiles =
    [
        new("usp", GripDir + "usp_right_grip.tres", GripDir + "usp_left_support.tres",
            PistolRightPalmAnchor,
            new Vector3(-0.0073f, -0.0536f, -0.1613f),
            new Basis(
                new Vector3(-0.2083f, 0.2762f, 0.9382f),
                new Vector3(-0.9631f, 0.1090f, -0.2459f),
                new Vector3(-0.1702f, -0.9549f, 0.2434f)
            ).Orthonormalized(),
            new Vector3(0.0558f, -0.0604f, -0.1270f),
            new Basis(
                new Vector3(-0.0940f, 0.0418f, 0.9947f),
                new Vector3(0.9630f, -0.2496f, 0.1015f),
                new Vector3(0.2525f, 0.9674f, -0.0168f)
            ).Orthonormalized(),
            true),
        new("ak", GripDir + "akm_right_grip.tres", GripDir + "akm_left_support.tres",
            RifleRightPalmAnchor,
            new Vector3(-0.0317f, -0.0931f, -0.2484f),
            new Basis(
                new Vector3(-0.0015f, 0.2076f, 0.9782f),
                new Vector3(-1.0000f, 0.0004f, -0.0016f),
                new Vector3(-0.0008f, -0.9782f, 0.2076f)
            ).Orthonormalized(),
            new Vector3(0.0442f, -0.0665f, 0.0889f),
            new Basis(
                new Vector3(-0.5473f, 0.3079f, 0.7783f),
                new Vector3(0.0157f, -0.9260f, 0.3773f),
                new Vector3(0.8368f, 0.2187f, 0.5019f)
            ).Orthonormalized(),
            false),
        new("sks", GripDir + "sks_right_grip.tres", GripDir + "sks_left_support.tres",
            RifleRightPalmAnchor,
            new Vector3(-0.0389f, -0.0374f, -0.3181f),
            new Basis(
                new Vector3(0.1195f, -0.1565f, 0.9804f),
                new Vector3(-0.9855f, 0.1012f, 0.1363f),
                new Vector3(-0.1206f, -0.9825f, -0.1421f)
            ).Orthonormalized(),
            new Vector3(0.0502f, -0.0503f, 0.0716f),
            new Basis(
                new Vector3(-0.4601f, 0.0710f, 0.8850f),
                new Vector3(0.5846f, -0.7260f, 0.3622f),
                new Vector3(0.6682f, 0.6840f, 0.2925f)
            ).Orthonormalized(),
            false),
        new("m700", GripDir + "m700_right_grip.tres", GripDir + "m700_left_support.tres",
            RifleRightPalmAnchor,
            new Vector3(-0.0663f, -0.0424f, -0.2668f),
            new Basis(
                new Vector3(0.2721f, -0.0597f, 0.9604f),
                new Vector3(-0.9543f, -0.1450f, 0.2614f),
                new Vector3(0.1237f, -0.9876f, -0.0964f)
            ).Orthonormalized(),
            new Vector3(0.0582f, -0.0254f, 0.0914f),
            new Basis(
                new Vector3(-0.5609f, 0.1185f, 0.8194f),
                new Vector3(0.2854f, -0.9014f, 0.3257f),
                new Vector3(0.7772f, 0.4165f, 0.4718f)
            ).Orthonormalized(),
            false),
        new("mp", GripDir + "mp153_right_grip.tres", GripDir + "mp153_left_support.tres",
            RifleRightPalmAnchor,
            new Vector3(-0.0473f, 0.0001f, -0.4461f),
            new Basis(
                new Vector3(0.2151f, -0.2544f, 0.9429f),
                new Vector3(-0.9739f, 0.0165f, 0.2266f),
                new Vector3(-0.0732f, -0.9670f, -0.2442f)
            ).Orthonormalized(),
            new Vector3(0.0388f, -0.0418f, -0.0267f),
            new Basis(
                new Vector3(-0.5477f, 0.1683f, 0.8196f),
                new Vector3(0.0023f, -0.9793f, 0.2026f),
                new Vector3(0.8367f, 0.1129f, 0.5359f)
            ).Orthonormalized(),
            false),
        new("val", GripDir + "val_right_grip.tres", GripDir + "val_left_support.tres",
            RifleRightPalmAnchor,
            new Vector3(-0.0195f, -0.1024f, -0.2267f),
            new Basis(
                new Vector3(-0.1091f, 0.2745f, 0.9554f),
                new Vector3(-0.9926f, 0.0223f, -0.1198f),
                new Vector3(-0.0542f, -0.9613f, 0.2700f)
            ).Orthonormalized(),
            new Vector3(0.0479f, -0.0393f, 0.0266f),
            new Basis(
                new Vector3(-0.2666f, -0.0083f, 0.9638f),
                new Vector3(0.7251f, -0.6605f, 0.1949f),
                new Vector3(0.6350f, 0.7507f, 0.1821f)
            ).Orthonormalized(),
            false),
        new("spear", GripDir + "spear_right_grip.tres", GripDir + "spear_left_support.tres",
            RifleRightPalmAnchor,
            new Vector3(-0.0315f, -0.0954f, -0.1754f),
            new Basis(
                new Vector3(-0.0773f, 0.6557f, 0.7511f),
                new Vector3(-0.9919f, -0.1268f, 0.0086f),
                new Vector3(0.1008f, -0.7443f, 0.6602f)
            ).Orthonormalized(),
            new Vector3(0.0526f, -0.0353f, 0.1257f),
            new Basis(
                new Vector3(-0.4360f, 0.0544f, 0.8983f),
                new Vector3(0.6157f, -0.7099f, 0.3419f),
                new Vector3(0.6563f, 0.7022f, 0.2760f)
            ).Orthonormalized(),
            false),
    ];

    private Skeleton3D? _skeleton;
    private NpcHandPoserModifier? _leftPoser;
    private NpcHandPoserModifier? _rightPoser;

    private BoneAttachment3D? _rootAttachment;
    private Node3D? _holdAnchor;
    private Node3D? _motionPivot;
    private Node3D? _modelHolder;
    private Node3D? _weaponVisual;
    private Node3D? _bulletPoint;

    public Marker3D? RightHandTarget { get; private set; }
    public Marker3D? LeftHandTarget { get; private set; }
    public Marker3D? LeftHandGripAnchor { get; private set; }
    public Marker3D? ReloadPouchTarget { get; private set; }

    private WeaponProfile _activeProfile = DefaultRifleProfile;
    private float _readyBlend;
    private float _reloadBlend;
    private float _reloadPhase;
    private float _adsWeight;
    private Vector3 _recoilOffset = Vector3.Zero;
    private float _recoilPitchRad;
    private Vector3 _counterRotEuler = Vector3.Zero;

    public void Setup(Skeleton3D skeleton, NpcHandPoserModifier? leftPoser, NpcHandPoserModifier? rightPoser)
    {
        _skeleton = skeleton;
        _leftPoser = leftPoser;
        _rightPoser = rightPoser;
        EnsureHierarchy();
    }

    public void SetHandPosers(NpcHandPoserModifier? leftPoser, NpcHandPoserModifier? rightPoser)
    {
        _leftPoser = leftPoser;
        _rightPoser = rightPoser;
    }

    public void EquipWeapon(Resource? wieldable, Resource? _weaponData = null)
    {
        EnsureHierarchy();
        ClearWeapon();
        if (wieldable is null || _modelHolder is null)
            return;

        PackedScene? worldModel = wieldable.Get("world_model").As<PackedScene>();
        if (worldModel is null)
            return;

        _activeProfile = ResolveWeaponProfile(wieldable);
        ApplyHandGrips(_activeProfile);

        // Pivot aiming and low-ready around TargetRightPalmAnchor so the trigger
        // hand stays anchored near the shoulder while tilting the weapon.
        if (_motionPivot is not null && IsInstanceValid(_motionPivot))
            _motionPivot.Position = _activeProfile.TargetRightPalmAnchor;

        if (RightHandTarget is not null && IsInstanceValid(RightHandTarget))
        {
            RightHandTarget.Position = Vector3.Zero;
            RightHandTarget.Basis = _activeProfile.RightPalmBasis;
        }

        Vector3 leftRel = _activeProfile.LeftPalmPos - _activeProfile.RightPalmPos;
        if (LeftHandGripAnchor is not null && IsInstanceValid(LeftHandGripAnchor))
        {
            LeftHandGripAnchor.Position = leftRel;
            LeftHandGripAnchor.Basis = _activeProfile.LeftPalmBasis;
        }
        if (LeftHandTarget is not null && IsInstanceValid(LeftHandTarget))
        {
            LeftHandTarget.Position = leftRel;
            LeftHandTarget.Basis = _activeProfile.LeftPalmBasis;
        }

        Node3D? visual = worldModel.Instantiate() as Node3D;
        if (visual is null)
            return;

        var wrapper = new Node3D { Name = "AlignedWorldModel" };
        _modelHolder.AddChild(wrapper);
        wrapper.AddChild(visual);

        AlignWorldModelForward(wrapper, visual, -_activeProfile.RightPalmPos);
        FitMuzzleAttachments(visual, wieldable);
        DisablePickupCollisions(wrapper);

        _weaponVisual = wrapper;
        _bulletPoint = visual.FindChild("Bullet_Point", true, false) as Node3D
            ?? wrapper.FindChild("Muzzle", true, false) as Node3D;
    }

    public void ClearWeapon()
    {
        _bulletPoint = null;
        if (_weaponVisual is not null && IsInstanceValid(_weaponVisual))
        {
            _weaponVisual.QueueFree();
        }
        _weaponVisual = null;
    }

    public void UpdateHoldState(float delta, int alertLevel, bool isReloading, bool isCrouching, float aimPitchRad)
    {
        UpdateHoldStateEx(delta, alertLevel, isReloading, isCrouching, aimPitchRad, 0.0f, 0.0f);
    }

    public void UpdateHoldStateEx(
        float delta,
        int alertLevel,
        bool isReloading,
        bool _isCrouching,
        float aimPitchRad,
        float sprintBlend,
        float adsWeight)
    {
        EnsureHierarchy();
        if (_holdAnchor is null || !IsInstanceValid(_holdAnchor) || _motionPivot is null || !IsInstanceValid(_motionPivot))
            return;

        _holdAnchor.Rotation = _rootAttachment is not null && _rootAttachment.BoneName == "Weapon_root_3rd_anim"
            ? new Vector3(Mathf.Pi * 0.5f, 0.0f, 0.0f)
            : Vector3.Zero;

        bool sprinting = sprintBlend > 0.35f;
        _adsWeight = (sprinting || isReloading) ? 0.0f : Mathf.Clamp(adsWeight, 0.0f, 1.0f);

        float targetReady = (!sprinting && (alertLevel >= 1 || _adsWeight > 0.05f)) ? 1.0f : 0.0f;
        _readyBlend = Mathf.MoveToward(_readyBlend, targetReady, delta * 6.0f);

        float decayT = Mathf.Clamp(delta * 16.0f, 0.0f, 1.0f);
        _recoilOffset = _recoilOffset.Lerp(Vector3.Zero, decayT);
        _recoilPitchRad = Mathf.Lerp(_recoilPitchRad, 0.0f, decayT);

        var lowReadyEuler = new Vector3(0.36f, 0.28f, 0.08f);
        Vector3 postureEuler = lowReadyEuler.Lerp(Vector3.Zero, _readyBlend);
        float sBlend = Mathf.Clamp(sprintBlend, 0.0f, 1.0f);
        // Clear buttstock cleanly past the right forearm during EFT sprint carry.
        var sprintEuler = new Vector3(-0.08f, 0.10f, 0.0f);
        postureEuler = postureEuler.Lerp(sprintEuler, sBlend);
        // NpcSpineAimModifier already applies 65% of aimPitch onto Base HumanRibcage; add remaining 35% here for 1.0x total pitch.
        var aimEuler = new Vector3(-aimPitchRad * 0.35f * _readyBlend * (1.0f - sBlend) - _recoilPitchRad, 0.0f, 0.0f);

        Vector3 adsShoulderTuck = new Vector3(0.012f, 0.018f, -0.022f) * _adsWeight;
        Vector3 sprintCarryOffset = new Vector3(-0.025f, -0.02f, 0.06f) * sBlend;
        _motionPivot.Position = _activeProfile.TargetRightPalmAnchor + adsShoulderTuck + sprintCarryOffset + _recoilOffset;
        _motionPivot.Rotation = postureEuler + aimEuler + _counterRotEuler;

        float targetReload = isReloading ? 1.0f : 0.0f;
        _reloadBlend = Mathf.MoveToward(_reloadBlend, targetReload, delta * 7.0f);
        _reloadPhase = isReloading ? _reloadPhase + delta * 5.0f : 0.0f;

        if (LeftHandTarget is not null && LeftHandGripAnchor is not null && ReloadPouchTarget is not null)
        {
            Vector3 pouchLocal = _motionPivot.ToLocal(ReloadPouchTarget.GlobalPosition);
            if (isReloading)
                pouchLocal += new Vector3(0.0f, Mathf.Sin(_reloadPhase) * 0.04f, Mathf.Cos(_reloadPhase) * 0.03f);

            LeftHandTarget.Position = LeftHandGripAnchor.Position.Lerp(pouchLocal, _reloadBlend);
            LeftHandTarget.Basis = LeftHandGripAnchor.Basis.Slerp(ReloadPouchTarget.Basis, _reloadBlend).Orthonormalized();
        }
    }

    public void ApplyShotRecoil(float kickScale = 1.0f)
    {
        float adsSoften = Mathf.Lerp(1.0f, 0.65f, _adsWeight);
        float scaled = kickScale * adsSoften;
        // SoftenObservedWeaponPositionalRecoil: 0.4x kick clamped <= 0.028 m backward.
        float back = Mathf.Clamp(0.045f * RecoilSoftenFactor * scaled, 0.0f, MaxRecoilBackMeters);
        float up = Mathf.Clamp(0.015f * RecoilSoftenFactor * scaled, 0.0f, MaxRecoilUpMeters);
        _recoilOffset = new Vector3(
            _recoilOffset.X,
            Mathf.Clamp(_recoilOffset.Y + up, 0.0f, MaxRecoilUpMeters),
            Mathf.Clamp(_recoilOffset.Z - back, -MaxRecoilBackMeters, 0.0f)
        );
        _recoilPitchRad = Mathf.Clamp(_recoilPitchRad + 0.04f * scaled, 0.0f, MaxRecoilPitchRad);
    }

    public float GetAdsWeight() => _adsWeight;

    public void ApplyTorsoCounterRotation(Vector3 flinchEuler)
    {
        // ApplyTorsoReactionWeaponCounterRotation
        _counterRotEuler = -flinchEuler * 0.35f;
    }

    public Vector3 GetMuzzleGlobalPosition(Vector3 fallbackPos)
    {
        if (_bulletPoint is not null && IsInstanceValid(_bulletPoint) && _bulletPoint.IsInsideTree())
            return _bulletPoint.GlobalPosition;
        return fallbackPos;
    }

    public Vector3 GetMuzzleForwardGlobal()
    {
        if (_bulletPoint is null || !IsInstanceValid(_bulletPoint) || _motionPivot is null || !IsInstanceValid(_motionPivot))
            return Vector3.Zero;
        Vector3 dir = _bulletPoint.GlobalPosition - _motionPivot.GlobalPosition;
        return dir.LengthSquared() > 0.0001f ? dir.Normalized() : Vector3.Zero;
    }

    public bool HasWeaponVisual() =>
        _weaponVisual is not null && IsInstanceValid(_weaponVisual) && !_weaponVisual.IsQueuedForDeletion();

    public Vector3 GetCurrentRecoilOffset() => _recoilOffset;

    public float GetReloadBlend() => _reloadBlend;

    public float GetLeftHandDistanceFromGrip()
    {
        if (LeftHandTarget is null || LeftHandGripAnchor is null)
            return 0.0f;
        return LeftHandTarget.Position.DistanceTo(LeftHandGripAnchor.Position);
    }

    private void EnsureHierarchy()
    {
        if (_skeleton is null || (_rootAttachment is not null && IsInstanceValid(_rootAttachment)))
            return;

        string boneName = "Weapon_root_3rd_anim";
        if (_skeleton.FindBone(boneName) < 0)
            boneName = "Base HumanRibcage";
        if (_skeleton.FindBone(boneName) < 0)
            return;

        _rootAttachment = new BoneAttachment3D { Name = "WeaponRootAttachment" };
        _skeleton.AddChild(_rootAttachment);
        _rootAttachment.BoneName = boneName;

        _holdAnchor = new Node3D
        {
            Name = "WeaponHoldAnchor",
            Rotation = boneName == "Weapon_root_3rd_anim"
                ? new Vector3(Mathf.Pi * 0.5f, 0.0f, 0.0f)
                : Vector3.Zero,
        };
        _rootAttachment.AddChild(_holdAnchor);

        _motionPivot = new Node3D
        {
            Name = "WeaponMotionPivot",
            Position = DefaultRifleProfile.TargetRightPalmAnchor,
        };
        _holdAnchor.AddChild(_motionPivot);

        _modelHolder = new Node3D { Name = "WeaponModelHolder" };
        _motionPivot.AddChild(_modelHolder);

        RightHandTarget = new Marker3D
        {
            Name = "RightHandTarget",
            Basis = DefaultRifleProfile.RightPalmBasis,
            Position = Vector3.Zero,
        };
        _motionPivot.AddChild(RightHandTarget);

        Vector3 defaultLeftRel = DefaultRifleProfile.LeftPalmPos - DefaultRifleProfile.RightPalmPos;
        LeftHandGripAnchor = new Marker3D
        {
            Name = "LeftHandGripAnchor",
            Basis = DefaultRifleProfile.LeftPalmBasis,
            Position = defaultLeftRel,
        };
        _motionPivot.AddChild(LeftHandGripAnchor);

        LeftHandTarget = new Marker3D
        {
            Name = "LeftHandTarget",
            Basis = DefaultRifleProfile.LeftPalmBasis,
            Position = defaultLeftRel,
        };
        _motionPivot.AddChild(LeftHandTarget);

        ReloadPouchTarget = new Marker3D
        {
            Name = "ReloadPouchTarget",
            Position = new Vector3(0.08f, -0.24f, 0.18f),
            Basis = DefaultRifleProfile.LeftPalmBasis,
        };
        _holdAnchor.AddChild(ReloadPouchTarget);
    }

    private static WeaponProfile ResolveWeaponProfile(Resource wieldable)
    {
        string weaponName = wieldable.Get("name").AsString().ToLowerInvariant();
        foreach (WeaponProfile profile in WeaponProfiles)
        {
            if (weaponName.Contains(profile.Match, StringComparison.Ordinal))
                return profile;
        }
        return DefaultRifleProfile;
    }

    private void ApplyHandGrips(WeaponProfile profile)
    {
        Resource? rightRes = ResourceLoader.Load<Resource>(profile.RightGrip);
        Resource? leftRes = ResourceLoader.Load<Resource>(profile.LeftGrip);
        if (_rightPoser is not null && IsInstanceValid(_rightPoser))
        {
            _rightPoser.SetGripPose(rightRes);
            _rightPoser.GripWeight = rightRes is not null ? 1.0f : 0.0f;
            _rightPoser.IgnoreIndexFinger = false;
        }
        if (_leftPoser is not null && IsInstanceValid(_leftPoser))
        {
            _leftPoser.SetGripPose(leftRes);
            _leftPoser.GripWeight = leftRes is not null ? 1.0f : 0.0f;
        }
    }

    private static void AlignWorldModelForward(Node3D wrapper, Node3D visual, Vector3 pivotOffset)
    {
        var bp = visual.FindChild("Bullet_Point", true, false) as Node3D;
        if (bp is null)
        {
            wrapper.Position = pivotOffset;
            return;
        }

        Vector3 bpRel = TransformRelativeToRoot(visual, bp) - visual.Position;
        Vector3 horiz = new Vector3(bpRel.X, 0.0f, bpRel.Z);
        if (horiz.LengthSquared() < 0.0001f)
        {
            wrapper.Position = pivotOffset;
            return;
        }

        float angleY = horiz.Normalized().SignedAngleTo(new Vector3(0.0f, 0.0f, 1.0f), Vector3.Up);
        wrapper.Rotation = new Vector3(0.0f, angleY, 0.0f);

        Vector3 shiftedOrigin = wrapper.Basis * visual.Position;
        wrapper.Position = -shiftedOrigin + pivotOffset;
    }

    private static Vector3 TransformRelativeToRoot(Node3D root, Node3D target)
    {
        Transform3D xform = Transform3D.Identity;
        Node? cur = target;
        while (cur is Node3D n3d)
        {
            xform = n3d.Transform * xform;
            if (cur == root)
                break;
            cur = cur.GetParent();
        }
        return xform.Origin;
    }

    private static void FitMuzzleAttachments(Node3D visual, Resource wieldable)
    {
        var bulletPoint = visual.FindChild("Bullet_Point", true, false) as Node3D;
        if (bulletPoint is null || !wieldable.HasMethod("get_attached_items"))
            return;

        Godot.Collections.Array attached = wieldable.Call("get_attached_items").AsGodotArray();
        foreach (Variant itemVar in attached)
        {
            Resource? item = itemVar.As<Resource>();
            if (item is null)
                continue;
            if (item.Get("attachment_slot").AsInt32() != AttachmentSlotMuzzle)
                continue;
            PackedScene? mountScene = item.Get("mount_scene").As<PackedScene>();
            if (mountScene is null)
                continue;
            if (mountScene.Instantiate() is Node3D mountNode)
            {
                bulletPoint.AddChild(mountNode);
                mountNode.Transform = Transform3D.Identity;
            }
        }
    }

    private static void DisablePickupCollisions(Node3D root)
    {
        foreach (Node child in root.FindChildren("*", "CollisionObject3D", true, false))
        {
            if (child is CollisionObject3D co)
            {
                co.CollisionLayer = 0;
                co.CollisionMask = 0;
            }
        }
    }
}
