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

    private static readonly StringName PropIsMovementPaused = new("is_movement_paused");
    private static readonly StringName PropCanSprintOnLadder = new("CAN_SPRINT_ON_LADDER");
    private static readonly StringName PropLadderSpeed = new("LADDER_SPEED");
    private static readonly StringName PropLadderSprintSpeed = new("LADDER_SPRINT_SPEED");
    private static readonly StringName PropLadderCooldown = new("LADDER_COOLDOWN");
    private static readonly StringName PropJumpVelocity = new("JUMP_VELOCITY");
    private static readonly StringName PropStaminaAttribute = new("stamina_attribute");
    private static readonly StringName PropValueCurrent = new("value_current");
    private static readonly StringName PropJoystickHEvent = new("joystick_h_event");
    private static readonly StringName PropJoystickVEvent = new("joystick_v_event");
    private static readonly StringName PropJoyDeadzone = new("JOY_DEADZONE");
    private static readonly StringName PropJoyHSens = new("JOY_H_SENS");
    private static readonly StringName PropJoyVSens = new("JOY_V_SENS");
    private static readonly StringName PropInvertYAxis = new("INVERT_Y_AXIS");

    [Export] public Node3D? BodyNode { get; set; }
    [Export] public Camera3D? CameraNode { get; set; }
    [Export] public PlayerLook? LookNode { get; set; }
    [Export] public PlayerMovement? MovementNode { get; set; }

    public bool OnLadder { get; set; }
    public bool LadderOnCooldown { get; set; }

    private CharacterBody3D? _player;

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

        Basis lookVector = CameraNode.GetCameraTransform().Basis;
        bool lookingAway = lookVector.Z.Dot(ladderDir) < 0.33f;
        bool lookingDown = lookVector.Z.Dot(Vector3.Up) > 0.5f;
        if (lookingDown || !lookingAway)
        {
            Vector3 offset = _player.GlobalPosition - ladder.GlobalPosition;
            if (offset.Dot(ladderDir) < -0.1f)
                _player.GlobalTranslate(ladderDir * offset.Length() / 4.0f);

            SceneTreeTimer timer = GetTree().CreateTimer(GetPlayerFloat(PropLadderCooldown, 0.5f));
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

        bool isMovementPaused = GetPlayerBool(PropIsMovementPaused, false);
        Vector2 inputDir = !isMovementPaused
            ? Input.GetVector(ActionLeft, ActionRight, ActionForward, ActionBack)
            : Vector2.Zero;

        float ladderSpeed = GetPlayerFloat(PropLadderSpeed, 2.0f);
        bool canSprintOnLadder = GetPlayerBool(PropCanSprintOnLadder, false);
        if (canSprintOnLadder && Input.IsActionPressed(ActionSprint) && inputDir.LengthSquared() > 0.1f)
        {
            MovementNode.IsSprinting = true;
            GodotObject? staminaAttr = _player.Get(PropStaminaAttribute).AsGodotObject();
            if (staminaAttr is not null && VariantToFloat(staminaAttr.Get(PropValueCurrent), 0.0f) > 0.0f)
                ladderSpeed = GetPlayerFloat(PropLadderSprintSpeed, 3.3f);
        }
        else
        {
            MovementNode.IsSprinting = false;
        }

        bool jump = Input.IsActionPressed(ActionJump);

        if (!isMovementPaused && LookNode is not null)
        {
            LookNode.ApplyGamepadLook(
                _player.Get(PropJoystickHEvent).AsGodotObject() as InputEventJoypadMotion,
                _player.Get(PropJoystickVEvent).AsGodotObject() as InputEventJoypadMotion,
                GetPlayerFloat(PropJoyDeadzone, 0.25f),
                GetPlayerFloat(PropJoyHSens, 2.0f),
                GetPlayerFloat(PropJoyVSens, 2.0f),
                GetPlayerBool(PropInvertYAxis, true));
        }

        Basis lookVector = CameraNode.GetCameraTransform().Basis;
        bool lookingDown = lookVector.Z.Dot(Vector3.Up) > 0.5f;
        float yDir = lookingDown ? 1.0f : -1.0f;

        MovementNode.Direction = (BodyNode.GlobalTransform.Basis * new Vector3(inputDir.X, inputDir.Y * yDir, 0.0f)).Normalized();
        MovementNode.MainVelocity = MovementNode.Direction * ladderSpeed;

        if (jump)
        {
            float jumpVel = GetPlayerFloat(PropJumpVelocity, 4.5f) * LadderJumpScale;
            MovementNode.MainVelocity += lookVector * new Vector3(jumpVel, jumpVel, jumpVel);
        }

        _player.Velocity = MovementNode.MainVelocity;
        _player.MoveAndSlide();

        if (_player.IsOnFloor() && !LadderOnCooldown)
            OnLadder = false;
    }

    private float GetPlayerFloat(StringName prop, float fallback)
    {
        if (_player is null)
            return fallback;
        return VariantToFloat(_player.Get(prop), fallback);
    }

    private bool GetPlayerBool(StringName prop, bool fallback)
    {
        if (_player is null)
            return fallback;
        Variant value = _player.Get(prop);
        return value.VariantType == Variant.Type.Bool ? value.AsBool() : fallback;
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
        _player ??= GetParent() as CharacterBody3D;
        if (_player is null)
            return;

        BodyNode ??= _player.GetNodeOrNull<Node3D>("Body");
        CameraNode ??= _player.GetNodeOrNull<Camera3D>("Body/Neck/Head/Eyes/Camera");
        LookNode ??= _player.GetNodeOrNull<PlayerLook>("PlayerLook");
        MovementNode ??= _player.GetNodeOrNull<PlayerMovement>("PlayerMovement");
    }
}
