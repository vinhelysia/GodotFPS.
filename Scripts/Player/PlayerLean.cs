using Godot;

namespace Cogito.Player;

// Tarkov-style hold-to-lean. Asymmetric: right lean peeks further with less body exposure.
//
// Transform ownership: only applies *deltas* of our own contribution on Head
// (Position.X / Rotation.Z). Recoil/trauma shake on the same Head node use the
// same subtract-previous / add-current pattern — absolute writes would erase them.
public partial class PlayerLean : Node
{
    private const float WallQueryMask = 3;
    private const float NeutralEpsilon = 0.0001f;
    private const float ApplyEpsilon = 0.0000001f;

    private static readonly StringName LeanLeftAction = new("lean_left");
    private static readonly StringName LeanRightAction = new("lean_right");
    private static readonly StringName PropIsMovementPaused = new("is_movement_paused");
    private static readonly StringName PropIsDead = new("is_dead");
    private static readonly StringName PropIsSitting = new("is_sitting");
    private static readonly StringName PropIsFreeLooking = new("is_free_looking");
    private static readonly StringName PropIsSprinting = new("is_sprinting");
    private static readonly StringName PropIsCrouching = new("is_crouching");
    private static readonly StringName PropSlidingTimer = new("sliding_timer");

    [Export] public bool Enabled { get; set; } = true;

    [ExportGroup("Motion")]
    [Export] public float LateralAmount { get; set; } = 0.38f;
    [Export] public float RollDegrees { get; set; } = 12.0f;
    [Export] public float SmoothSpeed { get; set; } = 12.0f;
    [Export] public float CrouchLeanScale { get; set; } = 0.85f;

    [ExportGroup("Wall Clearance")]
    // Probe radius for the lean wall check. Must stay comfortably above the camera's near plane
    // (0.05) — the probe is what stops the lean, so anything smaller lets the near plane into the
    // wall before the lean is cut.
    [Export] public float WallProbeRadius { get; set; } = 0.25f;

    [ExportGroup("Asymmetry (right advantage)")]
    [Export] public float RightLateralScale { get; set; } = 1.2f;
    [Export] public float LeftLateralScale { get; set; } = 1.0f;
    [Export] public float RightCollisionFraction { get; set; } = 0.38f;
    [Export] public float LeftCollisionFraction { get; set; } = 0.55f;
    [Export] public float RightRollScale { get; set; } = 0.85f;
    [Export] public float LeftRollScale { get; set; } = 1.0f;

    // Smoothed lean amount in [-1, 1]. +1 = full right.
    public float LeanAmount { get; private set; }

    private float _appliedPosX;
    private float _appliedRotZ;
    private float _appliedCollX;
    private float _authoredHeadX;
    private float _authoredHeadRoll;

    private CharacterBody3D? _player;
    private Node3D? _head;
    private CollisionShape3D? _standCol;
    private CollisionShape3D? _crouchCol;
    private float _standBaseX;
    private float _crouchBaseX;

    private PhysicsShapeQueryParameters3D? _probe;
    private Godot.Collections.Array<Rid>? _excludePlayer;

    public override void _Ready()
    {
        _player = GetParent() as CharacterBody3D;
        if (_player is null)
        {
            GD.PushWarning("PlayerLean: parent is not CharacterBody3D");
            SetPhysicsProcess(false);
            return;
        }

        _head = _player.GetNodeOrNull<Node3D>("Body/Neck/Head");
        _standCol = _player.GetNodeOrNull<CollisionShape3D>("StandingCollisionShape");
        _crouchCol = _player.GetNodeOrNull<CollisionShape3D>("CrouchingCollisionShape");
        if (_head is null)
        {
            GD.PushWarning("PlayerLean: Head not found");
            SetPhysicsProcess(false);
            return;
        }

        _authoredHeadX = _head.Position.X;
        _authoredHeadRoll = _head.Rotation.Z;
        if (_standCol is not null)
            _standBaseX = _standCol.Position.X;
        if (_crouchCol is not null)
            _crouchBaseX = _crouchCol.Position.X;

        var sphere = new SphereShape3D { Radius = WallProbeRadius };
        _excludePlayer = new Godot.Collections.Array<Rid> { _player.GetRid() };
        _probe = new PhysicsShapeQueryParameters3D
        {
            Shape = sphere,
            CollisionMask = (uint)WallQueryMask,
            CollideWithAreas = false,
            Exclude = _excludePlayer,
        };
    }

    public override void _ExitTree()
    {
        ClearApplied();
    }

    // Save the neutral pose without changing the live lean or other Head contributions.
    public Transform3D GetNeutralHeadTransform()
    {
        if (_head is null || !IsInstanceValid(_head))
            return Transform3D.Identity;

        var pose = _head.Transform;
        pose.Origin.X -= _appliedPosX;
        if (!Mathf.IsZeroApprox(_appliedRotZ))
        {
            var neutralRotation = _head.Rotation;
            neutralRotation.Z -= _appliedRotZ;
            pose.Basis = Basis.FromEuler(neutralRotation, _head.RotationOrder).ScaledLocal(_head.Scale);
        }

        return pose;
    }

    // Old saves lack lean ownership metadata. Restore only the lean channels to authored rest.
    // Preserve saved pitch, crouch height, depth and scale; never clamp the live pose each frame.
    public Transform3D GetLegacyNeutralHeadTransform(Transform3D savedPose)
    {
        if (_head is null || !IsInstanceValid(_head))
            return savedPose;

        var pose = savedPose;
        pose.Origin.X = _authoredHeadX;
        var rotation = pose.Basis.Orthonormalized().GetEuler(_head.RotationOrder);
        rotation.Z = _authoredHeadRoll;
        pose.Basis = Basis.FromEuler(rotation, _head.RotationOrder).ScaledLocal(pose.Basis.Scale);
        return pose;
    }

    // Absolute save restoration replaces Head; discard our old deltas first.
    public void Reset()
    {
        ClearApplied();
        LeanAmount = 0.0f;
    }

    public override void _PhysicsProcess(double delta)
    {
        if (!Enabled || _player is null || _head is null)
            return;

        float target = ComputeTarget();
        float k = 1.0f - Mathf.Exp(-SmoothSpeed * (float)delta);
        LeanAmount = Mathf.Lerp(LeanAmount, target, k);
        // Safety applies to the pose used this frame, including while releasing lean.
        // Store the limited amount so clearing a wall still eases back toward full lean.
        if (!Mathf.IsZeroApprox(LeanAmount))
            LeanAmount *= WallClearance(DesiredOffsets(LeanAmount).X);
        ApplyPose(LeanAmount);
    }

    // Sweep the real geometry from the UNLEANED head so the result never depends on the lean it clamps.
    private float WallClearance(float wantX)
    {
        if (_probe is null || _player is null || _head is null || Mathf.IsZeroApprox(wantX))
            return 1.0f;

        if (_head.GetParent() is not Node3D neck)
            return 1.0f;

        var world = _player.GetWorld3D();
        var space = world?.DirectSpaceState;
        if (space is null)
            return 1.0f;

        var neutral = _head.Position;
        neutral.X -= _appliedPosX;
        _probe.Transform = new Transform3D(Basis.Identity, neck.GlobalTransform * neutral);
        _probe.Motion = neck.GlobalBasis.X.Normalized() * wantX;

        var hit = space.CastMotion(_probe);
        if (hit.Length != 2)
            return 1.0f;

        return Mathf.Clamp(hit[0], 0.0f, 1.0f);
    }

    private float ComputeTarget()
    {
        if (_player is null)
            return 0.0f;

        if (GetPlayerBool(PropIsMovementPaused)
            || GetPlayerBool(PropIsDead)
            || GetPlayerBool(PropIsSitting)
            || GetPlayerBool(PropIsFreeLooking)
            || GetPlayerBool(PropIsSprinting))
        {
            return 0.0f;
        }

        if (_player.Get(PropSlidingTimer).AsGodotObject() is Timer sliding && !sliding.IsStopped())
            return 0.0f;

        bool left = Input.IsActionPressed(LeanLeftAction);
        bool right = Input.IsActionPressed(LeanRightAction);
        if (left && right)
            return 0.0f;
        if (left)
            return -1.0f;
        if (right)
            return 1.0f;
        return 0.0f;
    }

    private Vector3 DesiredOffsets(float amount)
    {
        // Returns Vector3(cam_x, rot_z_rad, coll_x).
        if (Mathf.Abs(amount) < NeutralEpsilon)
            return Vector3.Zero;

        bool isRight = amount > 0.0f;
        float latScale = isRight ? RightLateralScale : LeftLateralScale;
        float collFrac = isRight ? RightCollisionFraction : LeftCollisionFraction;
        float rollScale = isRight ? RightRollScale : LeftRollScale;

        float crouchMul = GetPlayerBool(PropIsCrouching) ? CrouchLeanScale : 1.0f;

        float camX = amount * LateralAmount * latScale * crouchMul;
        float roll = -amount * Mathf.DegToRad(RollDegrees) * rollScale * crouchMul;
        float collX = amount * LateralAmount * latScale * collFrac * crouchMul;
        return new Vector3(camX, roll, collX);
    }

    private void ApplyPose(float amount)
    {
        if (_head is null)
            return;

        var desired = DesiredOffsets(amount);
        float wantX = desired.X;
        float wantRz = desired.Y;
        float wantColl = desired.Z;

        // Additive: only move by the change in *our* contribution.
        float dx = wantX - _appliedPosX;
        float drz = wantRz - _appliedRotZ;
        if (Mathf.Abs(dx) > ApplyEpsilon)
        {
            var pos = _head.Position;
            pos.X += dx;
            _head.Position = pos;
        }

        if (Mathf.Abs(drz) > ApplyEpsilon)
        {
            var rot = _head.Rotation;
            rot.Z += drz;
            _head.Rotation = rot;
        }

        _appliedPosX = wantX;
        _appliedRotZ = wantRz;
        _appliedCollX = wantColl;
        SetCollisionX(wantColl);
    }

    private void ClearApplied()
    {
        if (_head is not null && IsInstanceValid(_head))
        {
            var pos = _head.Position;
            pos.X -= _appliedPosX;
            _head.Position = pos;

            var rot = _head.Rotation;
            rot.Z -= _appliedRotZ;
            _head.Rotation = rot;
        }

        _appliedPosX = 0.0f;
        _appliedRotZ = 0.0f;
        _appliedCollX = 0.0f;
        SetCollisionX(0.0f);
    }

    private void SetCollisionX(float offsetX)
    {
        // Collision is owned solely by lean (recoil does not touch it) — absolute is fine.
        if (_standCol is not null && IsInstanceValid(_standCol))
        {
            var pos = _standCol.Position;
            pos.X = _standBaseX + offsetX;
            _standCol.Position = pos;
        }

        if (_crouchCol is not null && IsInstanceValid(_crouchCol))
        {
            var pos = _crouchCol.Position;
            pos.X = _crouchBaseX + offsetX;
            _crouchCol.Position = pos;
        }
    }

    private bool GetPlayerBool(StringName property)
    {
        if (_player is null)
            return false;
        var value = _player.Get(property);
        return value.VariantType == Variant.Type.Bool && value.AsBool();
    }
}
