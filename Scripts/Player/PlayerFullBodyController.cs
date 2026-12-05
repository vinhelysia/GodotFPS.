using System;
using Cogito.Enemies.Visuals;
using Godot;

namespace Cogito.Player;

/// <summary>
/// Drives the EFT-style true first-person full-body BlankTarkovBase mannequin on CogitoPlayer:
/// splits Head/Torso/Torso_1PV/Pants/Hands_1PV shadow &amp; visibility, runs native EFT 42-clip
/// locomotion + crouch + sprint + jump/fall/land + turn-in-place hysteresis + additive ADS,
/// and applies upper-body yaw twist, Tarkov lean roll, and freelook shadow rotation.
/// </summary>
[GlobalClass]
public partial class PlayerFullBodyController : Node3D
{
    private const string Torso1PvMeshPath = "res://Assets/Characters/BlankTarkovBase/player_1pv_torso_mesh.res";
    private const string Torso1PvNodeName = "Torso_1PV";

    [ExportGroup("Placement & Offsets")]
    [Export] public float FloorY { get; set; } = -0.80f;
    [Export] public float StandBackOffsetZ { get; set; } = 0.14f;
    [Export] public float CrouchBackOffsetZ { get; set; } = 0.26f;
    [Export] public float CrouchVerticalOffsetY { get; set; } = -0.14f;
    [Export] public float ExtraCullMarginMeters { get; set; } = 1.60f;

    [ExportGroup("Turn-In-Place & Lean")]
    [Export] public float TurnDeadzoneDeg { get; set; } = 40.0f;
    [Export] public float TurnAlignSpeedRad { get; set; } = 7.5f;
    [Export] public float MoveAlignSpeedRad { get; set; } = 12.0f;
    [Export] public float LeanMaxRollDeg { get; set; } = 18.0f;
    [Export] public float LeanLateralOffset { get; set; } = 0.10f;
    [Export] public bool SuppressViewmodelShadows { get; set; } = true;

    private CogitoPlayer? _player;
    private Node3D? _body;
    private Node3D? _neck;
    private Node3D? _head;
    private Node3D? _wieldables;
    private PlayerLean? _playerLean;
    private Node? _interactionComponent;
    private ulong _lastEquippedId;

    private Node3D? _operator;
    private Skeleton3D? _skeleton;
    private MeshInstance3D? _headMesh;
    private MeshInstance3D? _torsoMesh;
    private MeshInstance3D? _torso1PvMesh;
    private MeshInstance3D? _pantsMesh;
    private MeshInstance3D? _hands1PvMesh;

    private NpcLocomotionAnimator? _locomotion;
    private PlayerLadderClimbAnimator? _ladderAnimator;
    private PlayerBodySpineModifier? _spineModifier;

    private float _legYaw;
    private bool _turningInPlace;
    private float _torsoYawRad;
    private bool _wasOnLadder;

    public override void _Ready()
    {
        _player = GetParent() as CogitoPlayer;
        if (_player is not null)
        {
            _body = _player.GetNodeOrNull<Node3D>("Body");
            _neck = _player.GetNodeOrNull<Node3D>("Body/Neck");
            _head = _player.GetNodeOrNull<Node3D>("Body/Neck/Head");
            _wieldables = _player.GetNodeOrNull<Node3D>("Body/Neck/Head/Wieldables");
            _playerLean = _player.GetNodeOrNull<PlayerLean>("PlayerLean");
            _interactionComponent = _player.GetNodeOrNull("PlayerInteractionComponent");
        }

        _operator = GetNodeOrNull<Node3D>("Operator");
        if (_operator is null)
        {
            GD.PushWarning("PlayerFullBodyController: Operator child not found.");
            return;
        }

        _skeleton = _operator.FindChild("Skeleton3D", true, false) as Skeleton3D;
        if (_skeleton is null)
        {
            GD.PushWarning("PlayerFullBodyController: Skeleton3D not found under Operator.");
            return;
        }

        SetupPartVisibilityAndTorso1Pv();

        _locomotion = new NpcLocomotionAnimator(_skeleton);
        _ladderAnimator = new PlayerLadderClimbAnimator(_skeleton);
        _spineModifier = new PlayerBodySpineModifier
        {
            Name = "PlayerBodySpine",
            LeanMaxRollRad = Mathf.DegToRad(LeanMaxRollDeg),
        };
        _skeleton.AddChild(_spineModifier);

        _legYaw = _body?.Rotation.Y ?? 0.0f;
        Position = new Vector3(0.0f, FloorY, 0.0f);
        Rotation = new Vector3(0.0f, _legYaw, 0.0f);
        UpdateOperatorPlacement(0.0f, 0.0f);

        if (_locomotion.IsReady)
            _locomotion.UpdateWithAir(0.0f, Vector2.Zero, false, false, false, false, 0.0f, false, 0.0f);

        if (_wieldables is not null && SuppressViewmodelShadows)
        {
            SuppressShadowsRecursive(_wieldables);
            _wieldables.ChildEnteredTree += OnWieldableChildEnteredTree;
        }
    }

    public override void _ExitTree()
    {
        if (_wieldables is not null && IsInstanceValid(_wieldables))
            _wieldables.ChildEnteredTree -= OnWieldableChildEnteredTree;
    }

    public override void _PhysicsProcess(double delta)
    {
        if (_player is null || _skeleton is null || _operator is null || _locomotion is null)
            return;

        if (_player.is_dead)
            return;

        float dt = Math.Max((float)delta, 0.0f);
        float bodyYaw = _body?.Rotation.Y ?? 0.0f;

        if (_player.on_ladder && _ladderAnimator is not null)
        {
            if (!_wasOnLadder)
            {
                _wasOnLadder = true;
                _ladderAnimator.ResetCycle(_player.GlobalPosition.Y);
                if (_hands1PvMesh is not null)
                    _hands1PvMesh.Visible = true;
                if (_wieldables is not null && IsInstanceValid(_wieldables))
                    _wieldables.Visible = false;
                if (_spineModifier is not null && IsInstanceValid(_spineModifier))
                    _spineModifier.Active = false;
            }

            float ladderYaw = bodyYaw;
            Vector3 outwardDir = new Vector3(Mathf.Sin(bodyYaw), 0.0f, Mathf.Cos(bodyYaw));
            Vector3 rungFaceXz = _player.GlobalPosition - outwardDir * 0.30f;
            float rungHalfWidth = 0.44f;
            float rungBarRadius = 0.03f;
            float climbSpeed = _player.Velocity.Y;
            ReadOnlySpan<float> rungYs = default;

            if (_player.player_ladder is { } pl)
            {
                outwardDir = pl.ActiveLadderOutwardDir;
                ladderYaw = Mathf.Atan2(outwardDir.X, outwardDir.Z);
                rungFaceXz = pl.RungFaceWorldXz;
                rungHalfWidth = pl.RungHalfWidth;
                rungBarRadius = pl.RungBarRadius;
                climbSpeed = pl.ClimbVerticalSpeed;
                rungYs = pl.DetectedRungYs;
            }

            _legYaw = bodyYaw;
            _turningInPlace = false;
            _torsoYawRad = 0.0f;
            GlobalRotation = new Vector3(0.0f, ladderYaw, 0.0f);
            _operator.Position = new Vector3(0.0f, -0.05f, 0.11f);
            _ladderAnimator.UpdateClimbPose(dt, _player.GlobalPosition, climbSpeed, rungYs, rungFaceXz, outwardDir, rungHalfWidth, rungBarRadius);
            return;
        }

        if (_wasOnLadder)
        {
            _wasOnLadder = false;
            if (_hands1PvMesh is not null)
                _hands1PvMesh.Visible = false;
            if (_wieldables is not null && IsInstanceValid(_wieldables))
                _wieldables.Visible = true;
            if (_spineModifier is not null && IsInstanceValid(_spineModifier))
                _spineModifier.Active = true;
            _legYaw = bodyYaw;
        }

        Vector3 horizVel = new Vector3(_player.Velocity.X, 0.0f, _player.Velocity.Z);
        float horizSpeed = horizVel.Length();

        bool isCrouching = _player.is_crouching;
        bool isSitting = _player.is_sitting;
        bool isSprinting = _player.is_sprinting && !isSitting;
        bool isInAir = !_player.IsOnFloor() && !isSitting;
        float leanAmount = _playerLean?.LeanAmount ?? 0.0f;
        float freeLookYaw = _neck?.Rotation.Y ?? 0.0f;
        float lookPitch = _head?.Rotation.X ?? 0.0f;

        QueryWieldableState(out bool isAiming, out bool isReloading);

        float prevLegYaw = _legYaw;
        float yawDelta = AngleDiff(_legYaw, bodyYaw);
        float deadzoneRad = Mathf.DegToRad(TurnDeadzoneDeg);

        if (isSitting || horizSpeed > 0.15f)
        {
            _turningInPlace = false;
            float maxStep = MoveAlignSpeedRad * dt;
            _legYaw = MoveAngleToward(_legYaw, bodyYaw, maxStep);
        }
        else
        {
            if (Mathf.Abs(yawDelta) > deadzoneRad)
                _turningInPlace = true;

            if (_turningInPlace)
            {
                float maxStep = TurnAlignSpeedRad * dt;
                _legYaw = MoveAngleToward(_legYaw, bodyYaw, maxStep);
                if (Mathf.Abs(AngleDiff(_legYaw, bodyYaw)) < 0.04f)
                {
                    _legYaw = bodyYaw;
                    _turningInPlace = false;
                }
            }
        }

        float yawRateRad = 0.0f;
        if (_turningInPlace && dt > 0.0001f)
            yawRateRad = AngleDiff(prevLegYaw, _legYaw) / dt;

        Rotation = new Vector3(0.0f, _legYaw, 0.0f);
        _torsoYawRad = AngleDiff(_legYaw, bodyYaw);

        Vector3 relVel = GlobalBasis.Inverse() * horizVel;
        float normDenom = isSprinting
            ? Math.Max(_player.SPRINTING_SPEED, 0.01f)
            : Math.Max(_player.WALKING_SPEED, 0.01f);
        Vector2 localVelXz = isSitting
            ? Vector2.Zero
            : new Vector2(relVel.X / normDenom, -relVel.Z / normDenom);

        _locomotion.UpdateWithAir(
            dt,
            localVelXz,
            isCrouching || isSitting,
            isSprinting,
            isAiming && !isSitting,
            isReloading,
            yawRateRad,
            isInAir,
            _player.Velocity.Y);

        float headCrouchT = 0.0f;
        if (_head is not null && Mathf.Abs(_player.CROUCHING_DEPTH) > 0.05f)
            headCrouchT = Mathf.Clamp(-_head.Position.Y / Mathf.Abs(_player.CROUCHING_DEPTH), 0.0f, 1.0f);
        float crouchT = Mathf.Max(_locomotion.CrouchBlend, headCrouchT);

        UpdateOperatorPlacement(crouchT, leanAmount);

        if (_spineModifier is not null && IsInstanceValid(_spineModifier))
        {
            _spineModifier.TorsoYawRad = _torsoYawRad;
            _spineModifier.LeanAmount = leanAmount;
            _spineModifier.LeanMaxRollRad = Mathf.DegToRad(LeanMaxRollDeg);
            _spineModifier.LookPitchRad = lookPitch;
            _spineModifier.FreeLookYawRad = freeLookYaw;
        }
    }

    public int GetLoadedClipCount() => _locomotion?.LoadedClipCount ?? 0;

    public string GetLocomotionStateName() => _wasOnLadder ? "LadderClimb" : (_locomotion?.CurrentState.ToString() ?? "Uninitialized");

    public bool IsLadderClimbVisualActive() => _wasOnLadder && (_hands1PvMesh?.Visible ?? false) && !(_wieldables?.Visible ?? true);

    public Vector3 GetLadderHandPlayerPos(bool isLeft) => _player is not null && _ladderAnimator is not null ? _ladderAnimator.GetHandPositionInPlayerSpace(isLeft, _player) : Vector3.Zero;

    public Vector3 GetLadderKneePlayerPos(bool isLeft) => _player is not null && _ladderAnimator is not null ? _ladderAnimator.GetKneePositionInPlayerSpace(isLeft, _player) : Vector3.Zero;

    public Vector3 GetLadderHandTargetBarWorld(bool isLeft) => _ladderAnimator is not null ? (isLeft ? _ladderAnimator.LeftHandTargetBarWorld : _ladderAnimator.RightHandTargetBarWorld) : Vector3.Zero;

    public float GetCrouchBlend() => _locomotion?.CrouchBlend ?? 0.0f;

    public float GetLegYawDeltaDeg() => Mathf.RadToDeg(_torsoYawRad);

    public float GetLeanAmount() => _spineModifier?.LeanAmount ?? 0.0f;

    public bool IsTorso1PvReady() => _torso1PvMesh is not null && _torso1PvMesh.Mesh is not null && _torso1PvMesh.Visible;

    public Vector3 GetOperatorLocalPosition() => _operator?.Position ?? Vector3.Zero;

    public int CountShadowCastingViewmodelMeshes()
    {
        if (_wieldables is null || !IsInstanceValid(_wieldables))
            return 0;
        return CountShadowCastersRecursive(_wieldables);
    }

    public Godot.Collections.Dictionary<string, string> GetPartVisibilityReport()
    {
        return new Godot.Collections.Dictionary<string, string>
        {
            ["Head"] = FormatPartState(_headMesh),
            ["Torso"] = FormatPartState(_torsoMesh),
            ["Torso_1PV"] = FormatPartState(_torso1PvMesh),
            ["Pants"] = FormatPartState(_pantsMesh),
            ["Hands_1PV"] = FormatPartState(_hands1PvMesh),
        };
    }

    private void SetupPartVisibilityAndTorso1Pv()
    {
        if (_operator is null || _skeleton is null)
            return;

        _headMesh = _operator.FindChild("Head", true, false) as MeshInstance3D;
        _torsoMesh = _operator.FindChild("Torso", true, false) as MeshInstance3D;
        _pantsMesh = _operator.FindChild("Pants", true, false) as MeshInstance3D;
        _hands1PvMesh = _operator.FindChild("Hands_1PV", true, false) as MeshInstance3D;

        ConfigurePart(_headMesh, visible: true, GeometryInstance3D.ShadowCastingSetting.ShadowsOnly);
        ConfigurePart(_torsoMesh, visible: true, GeometryInstance3D.ShadowCastingSetting.ShadowsOnly);
        ConfigurePart(_pantsMesh, visible: true, GeometryInstance3D.ShadowCastingSetting.On);
        ConfigurePart(_hands1PvMesh, visible: false, GeometryInstance3D.ShadowCastingSetting.Off);
        if (_hands1PvMesh is not null)
            _hands1PvMesh.ExtraCullMargin = 2.0f;

        _torso1PvMesh = _skeleton.GetNodeOrNull<MeshInstance3D>(Torso1PvNodeName);
        if (_torso1PvMesh is null)
        {
            _torso1PvMesh = new MeshInstance3D { Name = Torso1PvNodeName };
            _skeleton.AddChild(_torso1PvMesh);
        }

        if (ResourceLoader.Exists(Torso1PvMeshPath))
            _torso1PvMesh.Mesh = GD.Load<Mesh>(Torso1PvMeshPath);
        if (_torsoMesh?.Skin is not null)
            _torso1PvMesh.Skin = _torsoMesh.Skin;

        ConfigurePart(_torso1PvMesh, visible: true, GeometryInstance3D.ShadowCastingSetting.Off);
    }

    private void ConfigurePart(MeshInstance3D? mesh, bool visible, GeometryInstance3D.ShadowCastingSetting shadowMode)
    {
        if (mesh is null)
            return;
        mesh.Visible = visible;
        mesh.CastShadow = shadowMode;
        mesh.ExtraCullMargin = ExtraCullMarginMeters;
    }

    private void UpdateOperatorPlacement(float crouchT, float leanAmount)
    {
        if (_operator is null)
            return;

        float backZ = Mathf.Lerp(StandBackOffsetZ, CrouchBackOffsetZ, crouchT);
        float dropY = Mathf.Lerp(0.0f, CrouchVerticalOffsetY, crouchT);
        float leanX = leanAmount * LeanLateralOffset;
        _operator.Position = new Vector3(leanX, dropY, backZ);
    }

    private void QueryWieldableState(out bool isAiming, out bool isReloading)
    {
        isAiming = false;
        isReloading = false;
        if (_interactionComponent is null)
            return;

        GodotObject? wieldable = _interactionComponent.Get("equipped_wieldable_node").AsGodotObject();
        if (wieldable is null || !IsInstanceValid(wieldable))
        {
            _lastEquippedId = 0;
            return;
        }

        if (wieldable is Node wNode && SuppressViewmodelShadows)
        {
            ulong wid = wNode.GetInstanceId();
            if (wid != _lastEquippedId)
            {
                _lastEquippedId = wid;
                SuppressShadowsRecursive(wNode);
                if (_wieldables is not null && IsInstanceValid(_wieldables))
                    SuppressShadowsRecursive(_wieldables);
                CallDeferred(MethodName.SuppressShadowsOnNode, wNode);
            }
        }

        if (wieldable.HasMethod("is_ads_active"))
            isAiming = wieldable.Call("is_ads_active").AsBool();
        if (wieldable.HasMethod("is_reloading"))
            isReloading = wieldable.Call("is_reloading").AsBool();
        else if (HasProperty(wieldable, "_is_reloading"))
            isReloading = wieldable.Get("_is_reloading").AsBool();
    }

    private void OnWieldableChildEnteredTree(Node child)
    {
        if (SuppressViewmodelShadows && IsInstanceValid(child))
            CallDeferred(MethodName.SuppressShadowsOnNode, child);
    }

    private void SuppressShadowsOnNode(Node node)
    {
        if (SuppressViewmodelShadows && IsInstanceValid(node))
            SuppressShadowsRecursive(node);
    }

    private static void SuppressShadowsRecursive(Node root)
    {
        if (root is GeometryInstance3D geom && geom.CastShadow != GeometryInstance3D.ShadowCastingSetting.Off)
            geom.CastShadow = GeometryInstance3D.ShadowCastingSetting.Off;

        foreach (Node child in root.GetChildren())
            SuppressShadowsRecursive(child);
    }

    private static int CountShadowCastersRecursive(Node root)
    {
        int count = 0;
        if (root is GeometryInstance3D geom && geom.Visible && geom.CastShadow != GeometryInstance3D.ShadowCastingSetting.Off)
            count++;

        foreach (Node child in root.GetChildren())
            count += CountShadowCastersRecursive(child);
        return count;
    }

    private static bool HasProperty(GodotObject obj, string propName)
    {
        foreach (var dict in obj.GetPropertyList())
        {
            if (dict.TryGetValue("name", out Variant n) && n.AsString() == propName)
                return true;
        }
        return false;
    }

    private static string FormatPartState(MeshInstance3D? m)
    {
        if (m is null)
            return "missing";
        return $"{(m.Visible ? "vis" : "hid")}:{m.CastShadow}";
    }

    private static float AngleDiff(float fromAngle, float toAngle)
    {
        return Mathf.PosMod(toAngle - fromAngle + Mathf.Pi, Mathf.Tau) - Mathf.Pi;
    }

    private static float MoveAngleToward(float current, float target, float maxDelta)
    {
        float diff = AngleDiff(current, target);
        if (Mathf.Abs(diff) <= maxDelta)
            return target;
        return current + Mathf.Sign(diff) * maxDelta;
    }
}
