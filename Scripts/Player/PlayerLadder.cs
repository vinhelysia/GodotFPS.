using Godot;

namespace Cogito.Player;

// Handles ladder entry intent detection, vertical/lateral ladder climbing, jump-off impulse, and ground exit.
public partial class PlayerLadder : Node
{
    private const float LadderJumpScale = 0.5f;

    private static readonly StringName ActionLeft = new("left");
    private static readonly StringName ActionRight = new("right");
    private static readonly StringName ActionForward = new("forward");
    private static readonly StringName ActionBack = new("back");
    private static readonly StringName ActionSprint = new("sprint");
    private static readonly StringName ActionJump = new("jump");

    private static readonly StringName PropValueCurrent = new("value_current");

    [Export] public Node3D? BodyNode { get; set; }
    [Export] public Camera3D? CameraNode { get; set; }
    [Export] public PlayerLook? LookNode { get; set; }
    [Export] public PlayerMovement? MovementNode { get; set; }

    public bool OnLadder { get; set; }
    public bool LadderOnCooldown { get; set; }

    private CogitoPlayer? _player;
    private Node3D? _aimAnchor;

    public override void _Ready()
    {
        ResolveNodes();
    }

    public void ClearCooldown()
    {
        LadderOnCooldown = false;
    }

    public void EnterLadder(CollisionShape3D? ladder, Vector3 ladderDir)
    {
        ResolveNodes();
        if (_player is null || ladder is null || CameraNode is null)
            return;

        Basis lookVector = _aimAnchor?.GlobalBasis.Orthonormalized() ?? CameraNode.GetCameraTransform().Basis;
        bool lookingAway = lookVector.Z.Dot(ladderDir) < 0.33f;
        bool lookingDown = lookVector.Z.Dot(Vector3.Up) > 0.5f;
        if (lookingDown || !lookingAway)
        {
            Vector3 offset = _player.GlobalPosition - ladder.GlobalPosition;
            if (offset.Dot(ladderDir) < -0.1f)
                _player.GlobalTranslate(ladderDir * offset.Length() / 4.0f);

            SceneTreeTimer timer = GetTree().CreateTimer(_player.LADDER_COOLDOWN);
            timer.Timeout += ClearCooldown;
            LadderOnCooldown = true;
            OnLadder = true;
        }
    }

    public void ProcessOnLadder(double _delta)
    {
        ResolveNodes();
        if (_player is null || BodyNode is null || CameraNode is null || MovementNode is null)
            return;

        bool isMovementPaused = _player.is_movement_paused;
        Vector2 inputDir = !isMovementPaused
            ? Input.GetVector(ActionLeft, ActionRight, ActionForward, ActionBack)
            : Vector2.Zero;

        float ladderSpeed = _player.LADDER_SPEED;
        bool canSprintOnLadder = _player.CAN_SPRINT_ON_LADDER;
        if (canSprintOnLadder && Input.IsActionPressed(ActionSprint) && inputDir.LengthSquared() > 0.1f)
        {
            MovementNode.IsSprinting = true;
            GodotObject? staminaAttr = _player.stamina_attribute;
            if (staminaAttr is not null && VariantToFloat(staminaAttr.Get(PropValueCurrent), 0.0f) > 0.0f)
                ladderSpeed = _player.LADDER_SPRINT_SPEED;
        }
        else
        {
            MovementNode.IsSprinting = false;
        }

        bool jump = Input.IsActionPressed(ActionJump);

        if (!isMovementPaused && LookNode is not null)
        {
            LookNode.ApplyGamepadLook(
                _player.joystick_h_event,
                _player.joystick_v_event,
                _player.JOY_DEADZONE,
                _player.JOY_H_SENS,
                _player.JOY_V_SENS,
                _player.INVERT_Y_AXIS);
        }

        Basis lookVector = _aimAnchor?.GlobalBasis.Orthonormalized() ?? CameraNode.GetCameraTransform().Basis;
        bool lookingDown = lookVector.Z.Dot(Vector3.Up) > 0.5f;
        float yDir = lookingDown ? 1.0f : -1.0f;

        MovementNode.Direction = (BodyNode.GlobalTransform.Basis * new Vector3(inputDir.X, inputDir.Y * yDir, 0.0f)).Normalized();
        MovementNode.MainVelocity = MovementNode.Direction * ladderSpeed;

        if (jump)
        {
            float jumpVel = _player.JUMP_VELOCITY * LadderJumpScale;
            MovementNode.MainVelocity += lookVector * new Vector3(jumpVel, jumpVel, jumpVel);
        }

        _player.Velocity = MovementNode.MainVelocity;
        _player.MoveAndSlide();

        if (_player.IsOnFloor() && !LadderOnCooldown)
            OnLadder = false;
    }

    private static float VariantToFloat(Variant value, float fallback)
    {
        return value.VariantType switch
        {
            Variant.Type.Float => (float)value.AsDouble(),
            Variant.Type.Int => (float)value.AsInt64(),
            _ => fallback,
        };
    }

    private void ResolveNodes()
    {
        _player ??= GetParent() as CogitoPlayer;
        if (_player is null)
            return;

        BodyNode ??= _player.GetNodeOrNull<Node3D>("Body");
        CameraNode ??= _player.GetNodeOrNull<Camera3D>("Body/Neck/Head/Eyes/Camera");
        _aimAnchor ??= _player.GetNodeOrNull<Node3D>("Body/Neck/Head/Eyes/AimAnchor");
        LookNode ??= _player.GetNodeOrNull<PlayerLook>("PlayerLook");
        MovementNode ??= _player.GetNodeOrNull<PlayerMovement>("PlayerMovement");
    }
}
