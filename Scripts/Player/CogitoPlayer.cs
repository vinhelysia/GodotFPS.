using Cogito.Core;
using Godot;

namespace Cogito.Player;

// Player root coordinator: owns exported tuning, Inspector/child component wiring,
// attributes/currencies, input routing hooks, pause/options, and save-facing state.
[GlobalClass, Icon("res://Assets/UI/Graphics/Editor/Icon_CogitoPlayer.svg")]
public partial class CogitoPlayer : CharacterBody3D
{
    public const float LADDER_JUMP_SCALE = 0.5f;
    public const float WALL_MARGIN = 0.001f;
    public const float STEP_DOWN_MARGIN = 0.01f;
    public const int STEP_CHECK_COUNT = 2;
    public const float SPEED_CLAMP_AFTER_JUMP_COEFFICIENT = 0.3f;

    private const int ValueTypeCurrent = 0;
    private const int ValueTypeMax = 1;

    private static readonly StringName ActionMenu = new("menu");
    private static readonly StringName ActionInventory = new("inventory");
    private static readonly StringName ActionFreeCursor = new("free_cursor");
    private static readonly StringName ActionLeft = new("left");
    private static readonly StringName ActionRight = new("right");
    private static readonly StringName ActionForward = new("forward");
    private static readonly StringName ActionBack = new("back");
    private static readonly StringName ActionJump = new("jump");
    private static readonly StringName ActionFreeLook = new("free_look");

    [Signal]
    public delegate void menu_pressedEventHandler(Node playerInteractionComponent);

    [Signal]
    public delegate void toggle_inventory_interfaceEventHandler();

    [Signal]
    public delegate void player_state_loadedEventHandler();

    [Signal]
    public delegate void toggled_interfaceEventHandler(bool isShowingUi);

    [Signal]
    public delegate void mouse_movementEventHandler(Vector2 relativeMouseMovement);

    // Inspector Exports
    [Export] public NodePath pause_menu { get; set; } = new();
    [Export] public NodePath player_hud { get; set; } = new();
    public bool is_showing_ui { get; set; }
    [Export] public bool is_logging { get; set; }

    [Export] public ShapeCast3D? item_drop_shapecast { get; set; }

    [Export] public int fall_damage { get; set; }
    [Export] public float fall_damage_threshold { get; set; } = -5.0f;

    [Export] public Resource? inventory_data { get; set; }
    [Export] public Resource? equipment { get; set; }

    [ExportGroup("Audio")]
    [Export] public AudioStream? jump_sound { get; set; }
    [Export] public AudioStream? slide_sound { get; set; }

    [ExportSubgroup("Footstep Audio")]
    [Export] public float walk_volume_db { get; set; } = -38.0f;
    [Export] public float sprint_volume_db { get; set; } = -30.0f;
    [Export] public float crouch_volume_db { get; set; } = -60.0f;
    [Export] public float walk_footstep_interval { get; set; } = 0.6f;
    [Export] public float sprint_footstep_interval { get; set; } = 0.3f;
    [Export] public float footstep_interval_change_velocity { get; set; } = 5.2f;

    [ExportSubgroup("Landing Audio")]
    [Export] public float landing_threshold { get; set; } = -2.0f;
    [Export] public float max_landing_velocity { get; set; } = -8.0f;
    [Export] public float min_landing_velocity { get; set; } = -2.0f;
    [Export] public float max_volume_db { get; set; }
    [Export] public float min_volume_db { get; set; } = -40.0f;
    [Export] public float max_pitch { get; set; } = 0.8f;
    [Export] public float min_pitch { get; set; } = 0.7f;

    [ExportGroup("Movement Properties")]
    [Export] public float JUMP_VELOCITY { get; set; } = 4.5f;
    [Export] public float CROUCH_JUMP_VELOCITY { get; set; } = 3.0f;
    [Export] public float WALKING_SPEED { get; set; } = 5.0f;
    [Export] public float SPRINTING_SPEED { get; set; } = 8.0f;
    [Export(PropertyHint.Range, "0.0,20.0,0.1")] public float MIN_SPEED { get; set; } = 0.5f;
    [Export(PropertyHint.Range, "0.1,30.0,0.1")] public float MAX_SPEED { get; set; } = 12.0f;
    [Export] public float CROUCHING_SPEED { get; set; } = 3.0f;
    [Export] public float CROUCHING_DEPTH { get; set; } = -0.9f;
    [Export] public bool CAN_CROUCH_JUMP { get; set; } = true;
    [Export] public float MOUSE_SENS { get; set; } = 0.25f;
    [Export] public float LERP_SPEED { get; set; } = 10.0f;
    [Export] public float AIR_LERP_SPEED { get; set; } = 6.0f;
    [Export] public float FREE_LOOK_TILT_AMOUNT { get; set; } = 5.0f;
    [Export] public float SLIDING_SPEED { get; set; } = 5.0f;
    [Export] public float SLIDE_JUMP_MOD { get; set; } = 1.5f;
    [Export] public bool disable_roll_anim { get; set; }
    [Export] public float roll_impact_speed { get; set; } = 7.5f;
    [Export] public float free_fall_speed { get; set; } = 15.0f;
    [Export] public bool CAN_BUNNYHOP { get; set; } = true;
    [Export] public float BUNNY_HOP_ACCELERATION { get; set; } = 0.1f;
    [Export] public bool INVERT_Y_AXIS { get; set; } = true;
    [Export] public bool TOGGLE_CROUCH { get; set; }
    [Export] public float PLAYER_PUSH_FORCE { get; set; } = 1.3f;

    [ExportGroup("Headbob Properties")]
    [Export(PropertyHint.Enum, "Minimal:0.1,Average:0.7,Full:1")] public int HEADBOBBLE { get; set; }
    [Export] public float WIGGLE_ON_WALKING_INTENSITY { get; set; } = 0.03f;
    [Export] public float WIGGLE_ON_WALKING_SPEED { get; set; } = 12.0f;
    [Export] public float WIGGLE_ON_SPRINTING_INTENSITY { get; set; } = 0.05f;
    [Export] public float WIGGLE_ON_SPRINTING_SPEED { get; set; } = 16.0f;
    [Export] public float WIGGLE_ON_CROUCHING_INTENSITY { get; set; } = 0.08f;
    [Export] public float WIGGLE_ON_CROUCHING_SPEED { get; set; } = 8.0f;
    [Export(PropertyHint.Range, "0.0,1.0,0.01")] public float ads_headbob_multiplier { get; set; } = 0.2f;

    [ExportGroup("Stair Handling")]
    [Export] public float step_height_camera_lerp { get; set; } = 2.5f;
    [Export] public Vector3 STEP_HEIGHT_DEFAULT { get; set; } = new Vector3(0.0f, 0.5f, 0.0f);
    [Export] public float STEP_MAX_SLOPE_DEGREE { get; set; }

    [ExportGroup("Ladder Handling")]
    [Export] public bool CAN_SPRINT_ON_LADDER { get; set; }
    [Export] public float LADDER_SPEED { get; set; } = 2.0f;
    [Export] public float LADDER_SPRINT_SPEED { get; set; } = 3.3f;
    [Export] public float LADDER_COOLDOWN { get; set; } = 0.5f;

    [ExportGroup("Gamepad Properties")]
    [Export] public float JOY_DEADZONE { get; set; } = 0.25f;
    [Export] public float JOY_V_SENS { get; set; } = 2.0f;
    [Export] public float JOY_H_SENS { get; set; } = 2.0f;

    // Fallback backing fields for bare CogitoPlayer.new() without scene tree children
    private float _landingPitch = 1.0f;
    private float _landingVolume = 0.8f;
    private Vector3 _gravityVec = Vector3.Zero;
    private Vector3 _headOffset = Vector3.Zero;
    private bool _isEnabledStairSteppingInAir = true;
    private bool _isJumping;
    private bool _isInAir;
    private float _currentSpeed = 5.0f;
    private float _gravity = 9.8f;
    private Vector3 _gravityVector = Vector3.Down;
    private Vector3 _mainVelocity = Vector3.Zero;
    private Vector3 _direction = Vector3.Zero;
    private bool _isWalking;
    private bool _isSprinting;
    private bool _isCrouching;
    private bool _tryCrouch;
    private Vector2 _slideVector = Vector2.Zero;
    private Vector2 _wiggleVector = Vector2.Zero;
    private float _wiggleIndex;
    private float _wiggleCurrentIntensity;
    private bool _canPlayFootstep = true;
    private float _bunnyHopSpeed = 8.0f;
    private Vector3 _lastVelocity = Vector3.Zero;
    private bool _isFreeFalling;
    private bool _bunnyHopAirborneBacking;
    private bool _jumpedFromSlide;
    private bool _wasInAir;
    private bool _onLadder;
    private bool _ladderOnCooldown;
    private Transform3D _originalPosition = Transform3D.Identity;
    private Vector3 _displacementPosition = Vector3.Zero;
    private bool _isSitting;
    private Vector3 _sittableLookMarker = Vector3.Zero;
    private float _sittableLookAngle;
    private bool _movingSeat;
    private Basis _originalNeckBasis = Basis.Identity;
    private bool _isEjected;
    private bool _currentlyTweening;

    // Delegating properties to single-owner components
    public float LandingPitch
    {
        get => GetMovement()?.LandingPitch ?? _landingPitch;
        set { if (GetMovement() is { } pm) pm.LandingPitch = value; else _landingPitch = value; }
    }

    public float LandingVolume
    {
        get => GetMovement()?.LandingVolume ?? _landingVolume;
        set { if (GetMovement() is { } pm) pm.LandingVolume = value; else _landingVolume = value; }
    }

    public Vector3 gravity_vec
    {
        get => GetMovement()?.GravityVec ?? _gravityVec;
        set { if (GetMovement() is { } pm) pm.GravityVec = value; else _gravityVec = value; }
    }

    public Vector3 head_offset
    {
        get => GetStairStep()?.HeadOffset ?? _headOffset;
        set { if (GetStairStep() is { } ps) ps.HeadOffset = value; else _headOffset = value; }
    }

    public bool is_enabled_stair_stepping_in_air
    {
        get => GetStairStep()?.IsEnabledStairSteppingInAir ?? _isEnabledStairSteppingInAir;
        set { if (GetStairStep() is { } ps) ps.IsEnabledStairSteppingInAir = value; else _isEnabledStairSteppingInAir = value; }
    }

    public bool is_jumping
    {
        get => GetMovement()?.IsJumping ?? _isJumping;
        set { if (GetMovement() is { } pm) pm.IsJumping = value; else _isJumping = value; }
    }

    public bool is_in_air
    {
        get => GetMovement()?.IsInAir ?? _isInAir;
        set { if (GetMovement() is { } pm) pm.IsInAir = value; else _isInAir = value; }
    }

    public float current_speed
    {
        get => GetMovement()?.CurrentSpeed ?? _currentSpeed;
        set { if (GetMovement() is { } pm) pm.CurrentSpeed = value; else _currentSpeed = value; }
    }

    public float gravity
    {
        get => GetMovement()?.Gravity ?? _gravity;
        set { if (GetMovement() is { } pm) pm.Gravity = value; else _gravity = value; }
    }

    public Vector3 gravity_vector
    {
        get => GetMovement()?.GravityVector ?? _gravityVector;
        set { if (GetMovement() is { } pm) pm.GravityVector = value; else _gravityVector = value; }
    }

    public Vector3 main_velocity
    {
        get => GetMovement()?.MainVelocity ?? _mainVelocity;
        set { if (GetMovement() is { } pm) pm.MainVelocity = value; else _mainVelocity = value; }
    }

    public Vector3 direction
    {
        get => GetMovement()?.Direction ?? _direction;
        set { if (GetMovement() is { } pm) pm.Direction = value; else _direction = value; }
    }

    public bool is_walking
    {
        get => GetMovement()?.IsWalking ?? _isWalking;
        set { if (GetMovement() is { } pm) pm.IsWalking = value; else _isWalking = value; }
    }

    public bool is_sprinting
    {
        get => GetMovement()?.IsSprinting ?? _isSprinting;
        set { if (GetMovement() is { } pm) pm.IsSprinting = value; else _isSprinting = value; }
    }

    public bool is_crouching
    {
        get => GetMovement()?.IsCrouching ?? _isCrouching;
        set { if (GetMovement() is { } pm) pm.IsCrouching = value; else _isCrouching = value; }
    }

    public bool try_crouch
    {
        get => GetMovement()?.TryCrouch ?? _tryCrouch;
        set { if (GetMovement() is { } pm) pm.TryCrouch = value; else _tryCrouch = value; }
    }

    public Vector2 slide_vector
    {
        get => GetMovement()?.SlideVector ?? _slideVector;
        set { if (GetMovement() is { } pm) pm.SlideVector = value; else _slideVector = value; }
    }

    public Vector2 wiggle_vector
    {
        get => GetMovement()?.WiggleVector ?? _wiggleVector;
        set { if (GetMovement() is { } pm) pm.WiggleVector = value; else _wiggleVector = value; }
    }

    public float wiggle_index
    {
        get => GetMovement()?.WiggleIndex ?? _wiggleIndex;
        set { if (GetMovement() is { } pm) pm.WiggleIndex = value; else _wiggleIndex = value; }
    }

    public float wiggle_current_intensity
    {
        get => GetMovement()?.WiggleCurrentIntensity ?? _wiggleCurrentIntensity;
        set { if (GetMovement() is { } pm) pm.WiggleCurrentIntensity = value; else _wiggleCurrentIntensity = value; }
    }

    public bool can_play_footstep
    {
        get => GetMovement()?.CanPlayFootstep ?? _canPlayFootstep;
        set { if (GetMovement() is { } pm) pm.CanPlayFootstep = value; else _canPlayFootstep = value; }
    }

    public float bunny_hop_speed
    {
        get => GetMovement()?.BunnyHopSpeed ?? _bunnyHopSpeed;
        set { if (GetMovement() is { } pm) pm.BunnyHopSpeed = value; else _bunnyHopSpeed = value; }
    }

    public Vector3 last_velocity
    {
        get => GetMovement()?.LastVelocity ?? _lastVelocity;
        set { if (GetMovement() is { } pm) pm.LastVelocity = value; else _lastVelocity = value; }
    }

    public bool is_free_falling
    {
        get => GetMovement()?.IsFreeFalling ?? _isFreeFalling;
        set { if (GetMovement() is { } pm) pm.IsFreeFalling = value; else _isFreeFalling = value; }
    }

    public bool _bunny_hop_airborne
    {
        get => GetMovement()?.BunnyHopAirborne ?? _bunnyHopAirborneBacking;
        set { if (GetMovement() is { } pm) pm.BunnyHopAirborne = value; else _bunnyHopAirborneBacking = value; }
    }

    public bool jumped_from_slide
    {
        get => GetMovement()?.JumpedFromSlide ?? _jumpedFromSlide;
        set { if (GetMovement() is { } pm) pm.JumpedFromSlide = value; else _jumpedFromSlide = value; }
    }

    public bool was_in_air
    {
        get => GetMovement()?.WasInAir ?? _wasInAir;
        set { if (GetMovement() is { } pm) pm.WasInAir = value; else _wasInAir = value; }
    }

    public bool on_ladder
    {
        get => GetLadder()?.OnLadder ?? _onLadder;
        set { if (GetLadder() is { } pl) pl.OnLadder = value; else _onLadder = value; }
    }

    public bool ladder_on_cooldown
    {
        get => GetLadder()?.LadderOnCooldown ?? _ladderOnCooldown;
        set { if (GetLadder() is { } pl) pl.LadderOnCooldown = value; else _ladderOnCooldown = value; }
    }

    public Transform3D original_position
    {
        get => GetSeat()?.OriginalPosition ?? _originalPosition;
        set { if (GetSeat() is { } ps) ps.OriginalPosition = value; else _originalPosition = value; }
    }

    public Vector3 displacement_position
    {
        get => GetSeat()?.DisplacementPosition ?? _displacementPosition;
        set { if (GetSeat() is { } ps) ps.DisplacementPosition = value; else _displacementPosition = value; }
    }

    public bool is_sitting
    {
        get => GetSeat()?.IsSitting ?? _isSitting;
        set { if (GetSeat() is { } ps) ps.IsSitting = value; else _isSitting = value; }
    }

    public Vector3 sittable_look_marker
    {
        get => GetSeat()?.SittableLookMarker ?? _sittableLookMarker;
        set { if (GetSeat() is { } ps) ps.SittableLookMarker = value; else _sittableLookMarker = value; }
    }

    public float sittable_look_angle
    {
        get => GetSeat()?.SittableLookAngle ?? _sittableLookAngle;
        set { if (GetSeat() is { } ps) ps.SittableLookAngle = value; else _sittableLookAngle = value; }
    }

    public bool moving_seat
    {
        get => GetSeat()?.MovingSeat ?? _movingSeat;
        set { if (GetSeat() is { } ps) ps.MovingSeat = value; else _movingSeat = value; }
    }

    public Basis original_neck_basis
    {
        get => GetSeat()?.OriginalNeckBasis ?? _originalNeckBasis;
        set { if (GetSeat() is { } ps) ps.OriginalNeckBasis = value; else _originalNeckBasis = value; }
    }

    public bool is_ejected
    {
        get => GetSeat()?.IsEjected ?? _isEjected;
        set { if (GetSeat() is { } ps) ps.IsEjected = value; else _isEjected = value; }
    }

    public bool currently_tweening
    {
        get => GetSeat()?.CurrentlyTweening ?? _currentlyTweening;
        set { if (GetSeat() is { } ps) ps.CurrentlyTweening = value; else _currentlyTweening = value; }
    }

    // Root runtime fields & node references
    public int WIGGLE_INTENSITY_MODIFIER { get; set; } = 1;
    public Godot.Collections.Dictionary player_attributes { get; set; } = new();
    public Node? stamina_attribute { get; set; }
    public Node? visibility_attribute { get; set; }
    public Godot.Collections.Dictionary player_currencies { get; set; } = new();

    public Vector3 STEP_HEIGHT_IN_AIR_DEFAULT { get; set; } = new Vector3(0.0f, 0.5f, 0.0f);
    public Vector3 step_check_height { get; set; } = new Vector3(0.0f, 0.25f, 0.0f);

    public InputEventJoypadMotion? joystick_h_event { get; set; }
    public InputEventJoypadMotion? joystick_v_event { get; set; }
    public ConfigFile config { get; set; } = new();

    public bool is_free_looking { get; set; }
    public bool is_movement_paused { get; set; }
    public bool is_dead { get; set; }
    public AudioStreamPlayer3D? slide_audio_player { get; set; }
    public float radius { get; set; }
    public float footstep_interval_change_velocity_square { get; set; }

    public PlayerLedgeClimb? ledge_climb { get; set; }
    public PlayerLook? player_look { get; set; }
    public PlayerMovement? player_movement { get; set; }
    public PlayerStairStep? player_stair_step { get; set; }
    public PlayerLadder? player_ladder { get; set; }
    public PlayerSeat? player_seat { get; set; }
    public Node3D? player_interaction_component { get; set; }

    public Node3D? body { get; set; }
    public Node3D? neck { get; set; }
    public Node3D? head { get; set; }
    public Node3D? eyes { get; set; }
    public Camera3D? camera { get; set; }
    public AnimationPlayer? animationPlayer { get; set; }

    public CollisionShape3D? standing_collision_shape { get; set; }
    public CollisionShape3D? crouching_collision_shape { get; set; }
    public RayCast3D? crouch_raycast { get; set; }
    public Timer? sliding_timer { get; set; }
    public Timer? jump_timer { get; set; }

    public AudioStreamPlayer3D? footstep_player { get; set; }
    public AudioStreamPlayer3D? footstep_surface_detector { get; set; }
    public NavigationAgent3D? navigation_agent { get; set; }
    public Node3D? wieldables { get; set; }

    private readonly PhysicsTestMotionParameters3D _params = new();
    private readonly PhysicsTestMotionResult3D _testMotionResult = new();
    private Rid _selfRid;

    public CogitoPlayer()
    {
        _gravity = VariantToFloat(ProjectSettings.GetSetting("physics/3d/default_gravity"), 9.8f);
        Variant gv = ProjectSettings.GetSetting("physics/3d/default_gravity_vector");
        _gravityVector = gv.VariantType == Variant.Type.Vector3 ? gv.AsVector3() : Vector3.Down;
        _bunnyHopSpeed = SPRINTING_SPEED;
    }

    public override void _Ready()
    {
        ResolveNodes();
        STEP_HEIGHT_IN_AIR_DEFAULT = STEP_HEIGHT_DEFAULT;
        step_check_height = STEP_HEIGHT_DEFAULT / STEP_CHECK_COUNT;
        footstep_interval_change_velocity_square = footstep_interval_change_velocity * footstep_interval_change_velocity;
        _selfRid = GetRid();

        InputRouter? inputRouter = GetNodeOrNull<InputRouter>("/root/InputRouter");
        if (inputRouter is not null && player_interaction_component is not null)
        {
            inputRouter.Push(
                new Callable(this, MethodName._route_gameplay_input),
                new Callable(player_interaction_component, "route_unhandled_input"));
            inputRouter.Connect(InputRouter.SignalName.InputObserved, new Callable(this, MethodName._cache_look_input));
        }

        Node? sceneManager = GetNodeOrNull("/root/CogitoSceneManager");
        sceneManager?.Set("_current_player_node", this);

        if (equipment is null)
        {
            GDScript? equipScript = GD.Load<GDScript>("res://Scripts/Inventory/cogito_equipment.gd");
            equipment = equipScript?.Call("new").AsGodotObject() as Resource;
        }
        if (equipment is not null)
            equipment.Connect("changed_slot", new Callable(this, MethodName._on_equipment_slot_changed));

        if (inventory_data is not null)
            inventory_data.Set("owner", this);

        player_interaction_component?.Call("exclude_player", GetRid());
        GD.Randomize();
        radius = _calculate_player_radius();

        if (camera is not null)
            camera.Current = true;
        if (GetNodeOrNull<Control>("GUI") is { } gui)
            gui.Visible = true;
        Input.MouseMode = Input.MouseModeEnum.Captured;

        foreach (Node child in GetChildren())
        {
            if (IsScriptClass(child, "CogitoAttribute"))
            {
                Variant attrName = child.Get("attribute_name");
                player_attributes[attrName] = child;
                DebugLog("Cogito Attribute found: " + attrName.AsString());
            }
            else if (IsScriptClass(child, "CogitoCurrency"))
            {
                Variant currName = child.Get("currency_name");
                player_currencies[currName] = child;
                DebugLog("Cogito Currency found: " + currName.AsString());
            }
        }

        if (player_attributes.TryGetValue("health", out Variant healthVar)
            && healthVar.AsGodotObject() is Node healthAttr)
        {
            healthAttr.Connect("death", new Callable(this, MethodName._on_death));
        }

        stamina_attribute = player_attributes.TryGetValue("stamina", out Variant stamVar)
            ? stamVar.AsGodotObject() as Node
            : null;
        visibility_attribute = player_attributes.TryGetValue("visibility", out Variant visVar)
            ? visVar.AsGodotObject() as Node
            : null;

        Node? sanityAttr = player_attributes.TryGetValue("sanity", out Variant sanVar)
            ? sanVar.AsGodotObject() as Node
            : null;
        if (sanityAttr is not null && visibility_attribute is not null)
        {
            visibility_attribute.Connect("attribute_changed", new Callable(sanityAttr, "on_visibility_changed"));
            visibility_attribute.Call("check_current_visibility");
        }

        if (!pause_menu.IsEmpty)
        {
            if (GetNodeOrNull(pause_menu) is { } pauseMenuNode)
            {
                pauseMenuNode.Connect("resume", new Callable(this, MethodName._on_pause_menu_resume));
                pauseMenuNode.Call("close_pause_menu");
            }
        }
        else
        {
            GD.PrintErr("Player has no reference to pause menu.");
        }

        if (sceneManager is not null)
        {
            sceneManager.Connect("sit_requested", new Callable(this, MethodName._on_sit_requested));
            sceneManager.Connect("stand_requested", new Callable(this, MethodName._on_stand_requested));
            sceneManager.Connect("seat_move_requested", new Callable(this, MethodName._on_seat_move_requested));
        }

        DebugLog("Player has no reference to pause menu.");
        CallDeferred(MethodName.slide_audio_init);
    }

    public override void _ExitTree()
    {
        InputRouter? inputRouter = GetNodeOrNull<InputRouter>("/root/InputRouter");
        if (inputRouter is null)
            return;

        inputRouter.Remove(new Callable(this, MethodName._route_gameplay_input));
        Callable cacheLook = new(this, MethodName._cache_look_input);
        if (inputRouter.IsConnected(InputRouter.SignalName.InputObserved, cacheLook))
            inputRouter.Disconnect(InputRouter.SignalName.InputObserved, cacheLook);
    }

    public override void _Notification(int what)
    {
        if (what == NotificationUnpaused)
        {
            if (joystick_h_event is not null && joystick_h_event.Duplicate() is InputEventJoypadMotion dupH)
            {
                dupH.AxisValue = Input.GetJoyAxis(dupH.Device, dupH.Axis);
                joystick_h_event = dupH;
            }
            if (joystick_v_event is not null && joystick_v_event.Duplicate() is InputEventJoypadMotion dupV)
            {
                dupV.AxisValue = Input.GetJoyAxis(dupV.Device, dupV.Axis);
                joystick_v_event = dupV;
            }
        }
    }

    public override void _PhysicsProcess(double delta)
    {
        ResolveNodes();
        if (player_movement is null || player_stair_step is null || player_ladder is null || player_seat is null)
            return;

        if (is_sitting)
        {
            player_movement.ClearAirborneTraversalState();
            ledge_climb?.Cancel();
            player_seat.ProcessOnSittable(delta);
            return;
        }

        last_velocity = main_velocity;
        player_movement.UpdateLandingContact();

        if (on_ladder)
        {
            player_movement.ClearAirborneTraversalState();
            ledge_climb?.Cancel();
            player_ladder.ProcessOnLadder(delta);
            return;
        }

        player_movement.UpdateFreeFallState();
        if (_advance_ledge_climb((float)delta))
            return;

        if (IsOnFloor())
            _bunny_hop_airborne = false;

        Vector2 inputDir = !is_movement_paused
            ? Input.GetVector(ActionLeft, ActionRight, ActionForward, ActionBack)
            : Vector2.Zero;

        _update_gamepad_look();
        player_movement.UpdateStanceAndSpeed(delta, inputDir);
        _update_free_look(delta);
        player_movement.UpdateGroundedGravity(delta);
        _update_headbob(delta, inputDir);
        player_movement.HandleJumpInput();
        player_movement.UpdateHorizontalVelocity(delta, inputDir);

        last_velocity = main_velocity;
        player_stair_step.MoveWithStairStep(delta);
        player_movement.PushCollidingRigidBodies();
        player_movement.UpdateMovementFootsteps(slide_audio_player);
    }

    public void slide_audio_init()
    {
        Node? audio = GetNodeOrNull("/root/Audio");
        if (audio is null || slide_sound is null)
            return;

        if (audio.Call("play_sound_3d", slide_sound, false).AsGodotObject() is AudioStreamPlayer3D player3d)
        {
            slide_audio_player = player3d;
            slide_audio_player.Reparent(this, false);
        }
    }

    public bool increase_attribute(string attribute_name, float value, int value_type)
    {
        if (!player_attributes.TryGetValue(attribute_name, out Variant attrVar)
            || attrVar.AsGodotObject() is not GodotObject attribute)
        {
            DebugLog("Increase attribute: Attribute not found");
            return false;
        }

        if (value_type == ValueTypeCurrent)
        {
            if (Mathf.IsEqualApprox(VariantToFloat(attribute.Get("value_current"), 0.0f), VariantToFloat(attribute.Get("value_max"), 0.0f)))
                return false;
            attribute.Call("add", value);
            return true;
        }
        if (value_type == ValueTypeMax)
        {
            float maxVal = VariantToFloat(attribute.Get("value_max"), 0.0f);
            attribute.Set("value_max", maxVal + value);
            attribute.Call("add", value);
            return true;
        }

        return false;
    }

    public void decrease_attribute(string attribute_name, float value)
    {
        if (!player_attributes.TryGetValue(attribute_name, out Variant attrVar)
            || attrVar.AsGodotObject() is not GodotObject attribute)
        {
            DebugLog("Decrease attribute: " + attribute_name + " - Attribute not found");
            return;
        }

        attribute.Call("subtract", value);
    }

    public bool increase_currency(string currency_name, float value)
    {
        if (!player_currencies.TryGetValue(currency_name, out Variant currVar)
            || currVar.AsGodotObject() is not GodotObject currency)
        {
            DebugLog("Increase currency: Currency not found");
            return false;
        }

        currency.Call("add", value);
        return true;
    }

    public void decrease_currency(string currency_name, float value)
    {
        if (!player_currencies.TryGetValue(currency_name, out Variant currVar)
            || currVar.AsGodotObject() is not GodotObject currency)
        {
            DebugLog("Decrease currency: " + currency_name + " - Currency not found");
            return;
        }

        currency.Call("subtract", value);
    }

    public void _on_death()
    {
        player_interaction_component?.Call("on_death");
        is_dead = true;
    }

    public void take_damage(float amount)
    {
        decrease_attribute("health", amount);
    }

    public void _on_pause_movement()
    {
        if (!is_movement_paused)
        {
            is_movement_paused = true;
            Node? inputHelper = GetNodeOrNull("/root/InputHelper");
            int deviceIndex = inputHelper is not null ? VariantToInt(inputHelper.Get("device_index"), -1) : -1;
            if (deviceIndex == -1)
                Input.MouseMode = Input.MouseModeEnum.Visible;
        }
    }

    public void _on_resume_movement()
    {
        if (is_movement_paused)
        {
            is_movement_paused = false;
            Input.MouseMode = Input.MouseModeEnum.Captured;
        }
    }

    public void _reload_options()
    {
        Error err = config.Load("user://options.cfg");
        if (err == Error.Ok)
        {
            DebugLog("Options reloaded.");
            HEADBOBBLE = VariantToInt(config.GetValue("Options", "head_bobble", 1), 1);
            MOUSE_SENS = VariantToFloat(config.GetValue("Options", "mouse_sens", 0.25f), 0.25f);
            INVERT_Y_AXIS = config.GetValue("Options", "invert_vertical_axis", true).AsBool();
            TOGGLE_CROUCH = config.GetValue("Options", "toggle_crouching", true).AsBool();
            JOY_H_SENS = VariantToFloat(config.GetValue("Options", "gp_looksens", 2.0f), 2.0f);
            JOY_V_SENS = VariantToFloat(config.GetValue("Options", "gp_looksens", 2.0f), 2.0f);
        }
    }

    public void _on_pause_menu_resume()
    {
        _reload_options();
        _on_resume_movement();
    }

    public void _route_gameplay_input(InputEvent @event)
    {
        if (@event.IsActionPressed(ActionFreeCursor) && !is_dead && !is_movement_paused)
            Input.MouseMode = Input.MouseModeEnum.Visible;
        else if (@event.IsActionReleased(ActionFreeCursor) && !is_dead && !is_movement_paused)
            Input.MouseMode = Input.MouseModeEnum.Captured;

        if (@event is InputEventMouseMotion mouseMotion && !is_movement_paused && Input.MouseMode == Input.MouseModeEnum.Captured)
            _apply_mouse_look(mouseMotion.Relative);

        handle_interface_input(@event);
        Viewport? viewport = GetViewport();
        if (viewport is not null && !viewport.IsInputHandled())
            player_interaction_component?.Call("route_action_input", @event);
    }

    public void _cache_look_input(InputEvent @event)
    {
        if (!CanProcess() || @event is not InputEventJoypadMotion joyEvent)
            return;

        if ((int)joyEvent.Axis == 2)
            joystick_v_event = joyEvent;
        if ((int)joyEvent.Axis == 3)
            joystick_h_event = joyEvent;
    }

    public void handle_interface_input(InputEvent @event)
    {
        Viewport? viewport = GetViewport();
        if (is_traversal_input_blocked() && !is_showing_ui)
        {
            if (@event.IsActionPressed(ActionMenu) || @event.IsActionPressed(ActionInventory))
                viewport?.SetInputAsHandled();
            return;
        }

        if (@event.IsActionPressed(ActionMenu))
        {
            if (player_interaction_component is not null
                && VariantToBool(player_interaction_component.Call("is_consumable_action_active"), false))
            {
                player_interaction_component.Call("cancel_consumable_action");
                viewport?.SetInputAsHandled();
                return;
            }

            Node? sceneManager = GetNodeOrNull("/root/CogitoSceneManager");
            if (sceneManager is not null && VariantToBool(sceneManager.Get("is_currently_loading"), false))
                return;

            if (is_showing_ui)
            {
                viewport?.SetInputAsHandled();
                if (player_interaction_component is not null)
                    EmitSignal(SignalName.menu_pressed, player_interaction_component);
                Node? hud = GetNodeOrNull(player_hud);
                GodotObject? invUi = hud?.Get("inventory_interface").AsGodotObject();
                if (invUi is not null && VariantToBool(invUi.Get("is_inventory_open"), false))
                    EmitSignal(SignalName.toggle_inventory_interface);
            }
            else if (!is_movement_paused && !is_dead)
            {
                viewport?.SetInputAsHandled();
                if (!currently_tweening)
                {
                    _on_pause_movement();
                    GetNodeOrNull(pause_menu)?.Call("open_pause_menu");
                }
                else
                {
                    player_interaction_component?.Call("send_hint", default, "Wait until I’m seated or standing");
                }
            }
        }

        if (@event.IsActionPressed(ActionInventory) && !is_dead)
        {
            if (!is_showing_ui)
            {
                viewport?.SetInputAsHandled();
                EmitSignal(SignalName.toggle_inventory_interface);
            }
            else
            {
                Node? hud = GetNodeOrNull(player_hud);
                GodotObject? invUi = hud?.Get("inventory_interface").AsGodotObject();
                if (invUi is not null && VariantToBool(invUi.Get("is_inventory_open"), false))
                {
                    viewport?.SetInputAsHandled();
                    EmitSignal(SignalName.toggle_inventory_interface);
                }
            }
        }
    }

    public bool is_traversal_input_blocked()
    {
        return is_free_falling || _is_landing_roll_active() || is_ledge_climbing();
    }

    public bool is_ledge_climbing()
    {
        ResolveNodes();
        return ledge_climb is not null && ledge_climb.IsActive();
    }

    public bool _is_landing_roll_active()
    {
        if (GetMovement() is { } pm)
            return pm.IsLandingRollActive();
        return animationPlayer is not null && animationPlayer.IsPlaying() && animationPlayer.CurrentAnimation == "roll";
    }

    public Variant get_params(Transform3D transform3d, Vector3 motion)
    {
        _params.From = transform3d;
        _params.Motion = motion;
        _params.RecoveryAsCollision = true;
        return _params;
    }

    public bool test_motion(Transform3D transform3d, Vector3 motion)
    {
        PhysicsTestMotionParameters3D parameters = get_params(transform3d, motion).As<PhysicsTestMotionParameters3D>();
        return PhysicsServer3D.BodyTestMotion(_selfRid, parameters, _testMotionResult);
    }

    public void toggle_sitting() => GetSeat()?.ToggleSitting();
    public void _on_sit_requested(Node? sittable) => GetSeat()?.OnSitRequested(sittable);
    public void _on_stand_requested() => GetSeat()?.OnStandRequested();
    public void _on_seat_move_requested(Node? sittable) => GetSeat()?.OnSeatMoveRequested(sittable);
    public void _sit_down() => GetSeat()?.SitDown();
    public void _stand_up() => GetSeat()?.StandUp();
    public void _process_on_sittable(double delta) => GetSeat()?.ProcessOnSittable(delta);

    public void ladder_buffer_finished() => GetLadder()?.ClearCooldown();
    public void enter_ladder(CollisionShape3D? ladder, Vector3 ladderDir) => GetLadder()?.EnterLadder(ladder, ladderDir);
    public void _process_on_ladder(double delta) => GetLadder()?.ProcessOnLadder(delta);

    public void _apply_mouse_look(Vector2 relative)
    {
        ResolveNodes();
        if (player_look is null)
            return;

        Vector2 lookMovement = Vector2.Zero;
        Node? sittable = GetNodeOrNull("/root/CogitoSceneManager")?.Get("_current_sittable_node").AsGodotObject() as Node;
        if (is_sitting && sittable is not null && sittable.Get("look_marker_node").AsGodotObject() is not null)
        {
            float verticalLimit = VariantToFloat(sittable.Get("vertical_look_angle"), 90.0f);
            player_look.ApplySittingMouseLook(relative, sittable_look_marker, sittable_look_angle, verticalLimit, MOUSE_SENS, INVERT_Y_AXIS);
        }
        else
        {
            lookMovement = player_look.ApplyMouseLook(relative, is_free_looking, MOUSE_SENS, INVERT_Y_AXIS);
        }

        EmitSignal(SignalName.mouse_movement, lookMovement);
    }

    public void handle_sitting_look(InputEventMouseMotion @event)
    {
        ResolveNodes();
        if (player_look is null)
            return;

        Node? sittable = GetNodeOrNull("/root/CogitoSceneManager")?.Get("_current_sittable_node").AsGodotObject() as Node;
        float verticalLimit = sittable is not null ? VariantToFloat(sittable.Get("vertical_look_angle"), 90.0f) : 90.0f;
        player_look.ApplySittingMouseLook(@event.Relative, sittable_look_marker, sittable_look_angle, verticalLimit, MOUSE_SENS, INVERT_Y_AXIS);
    }

    public bool _advance_ledge_climb(float delta)
    {
        ResolveNodes();
        if (ledge_climb is null)
            return false;

        if (is_dead || is_movement_paused || is_showing_ui)
        {
            ledge_climb.Cancel();
            return false;
        }

        if (!is_ledge_climbing())
        {
            bool standingDisabled = standing_collision_shape is not null && standing_collision_shape.Disabled;
            bool slidingActive = sliding_timer is not null && !sliding_timer.IsStopped();
            bool carrying = player_interaction_component is not null
                && VariantToBool(player_interaction_component.Get("is_carrying"), false);
            bool consuming = player_interaction_component is not null
                && VariantToBool(player_interaction_component.Call("is_consumable_action_active"), false);
            if (is_free_falling || _is_landing_roll_active() || standingDisabled || slidingActive || carrying || consuming)
                return false;

            if (!Input.IsActionJustPressed(ActionJump) || !Input.IsActionPressed(ActionForward))
                return false;

            if (stamina_attribute is not null
                && VariantToFloat(stamina_attribute.Get("value_current"), 0.0f) < VariantToFloat(stamina_attribute.Get("jump_exhaustion"), 0.0f))
            {
                return false;
            }

            Vector3 forward = body is not null ? -body.GlobalBasis.Z : Vector3.Forward;
            forward.Y = 0.0f;
            if (!ledge_climb.TryStart(forward.Normalized()))
                return false;

            if (stamina_attribute is not null)
                decrease_attribute("stamina", VariantToFloat(stamina_attribute.Get("jump_exhaustion"), 0.0f));

            GetMovement()?.ResetForMantle();
            if (player_interaction_component is not null
                && player_interaction_component.Get("equipped_wieldable_node").AsGodotObject() is GodotObject wieldable
                && IsInstanceValid(wieldable))
            {
                player_interaction_component.Call("attempt_action_primary", true);
                player_interaction_component.Call("attempt_action_secondary", true);
            }
        }

        ledge_climb.Advance(delta);
        was_in_air = false;
        return true;
    }

    public void _update_stance_and_speed(double delta, Vector2 inputDir) => GetMovement()?.UpdateStanceAndSpeed(delta, inputDir);
    public void _update_grounded_gravity(double delta) => GetMovement()?.UpdateGroundedGravity(delta);

    public void _update_headbob(double delta, Vector2 inputDir)
    {
        GodotObject? weapon = player_interaction_component?.Get("equipped_wieldable_node").AsGodotObject();
        bool isAdsActive = IsScriptClass(weapon, "CogitoFirearm")
            && weapon is not null
            && VariantToBool(weapon.Call("is_ads_active"), false);
        GetMovement()?.UpdateHeadbob(delta, inputDir, isAdsActive);
    }

    public void _handle_jump_input() => GetMovement()?.HandleJumpInput();
    public void _update_horizontal_velocity(double delta, Vector2 inputDir) => GetMovement()?.UpdateHorizontalVelocity(delta, inputDir);
    public void _move_with_stair_step(double delta) => GetStairStep()?.MoveWithStairStep(delta);
    public void _update_landing_contact() => GetMovement()?.UpdateLandingContact();

    public void _update_gamepad_look()
    {
        if (!is_movement_paused)
            GetLook()?.ApplyGamepadLook(joystick_h_event, joystick_v_event, JOY_DEADZONE, JOY_H_SENS, JOY_V_SENS, INVERT_Y_AXIS);
    }

    public void _update_free_look(double delta)
    {
        if (GetLook() is not { } look)
            return;
        bool isSliding = sliding_timer is not null && !sliding_timer.IsStopped();
        is_free_looking = look.UpdateFreeLook(
            delta,
            Input.IsActionPressed(ActionFreeLook),
            isSliding,
            is_movement_paused,
            FREE_LOOK_TILT_AMOUNT,
            LERP_SPEED);
    }

    public void _push_colliding_rigid_bodies() => GetMovement()?.PushCollidingRigidBodies();
    public void _update_movement_footsteps() => GetMovement()?.UpdateMovementFootsteps(slide_audio_player);
    public void _on_sliding_timer_timeout() => is_free_looking = false;
    public void apply_external_force(Vector3 forceVector) => GetMovement()?.ApplyExternalForce(forceVector);
    public void override_gravity(float externalGravityForce, Vector3 externalGravityVector) => GetMovement()?.OverrideGravity(externalGravityForce, externalGravityVector);

    public float _calculate_player_radius()
    {
        float maxRadius = 0.0f;
        foreach (Node child in FindChildren("*", "CollisionShape3D", false, false))
        {
            if (child is not CollisionShape3D shapeNode)
                continue;
            if (shapeNode.Shape is BoxShape3D box)
            {
                float edge = Mathf.Max(box.Size.X, box.Size.Z);
                float r = Mathf.Sqrt(2.0f * Mathf.Pow(edge / 2.0f, 2.0f));
                maxRadius = Mathf.Max(r, maxRadius);
            }
            else if (shapeNode.Shape is CylinderShape3D cyl)
            {
                maxRadius = Mathf.Max(cyl.Radius, maxRadius);
            }
            else if (shapeNode.Shape is CapsuleShape3D cap)
            {
                maxRadius = Mathf.Max(cap.Radius, maxRadius);
            }
        }
        return maxRadius;
    }

    public void _on_equipment_slot_changed(StringName slotId)
    {
        if (equipment is null)
            return;

        GodotObject? equipped = equipment.Call("get_equipped", slotId).AsGodotObject();
        if (equipped is not null && equipped.Get("contents").AsGodotObject() is not null)
            equipped.Call("bind_contents_owner", this);
    }

    public void _on_player_state_loaded()
    {
        if (equipment is null)
        {
            GDScript? equipScript = GD.Load<GDScript>("res://Scripts/Inventory/cogito_equipment.gd");
            equipment = equipScript?.Call("new").AsGodotObject() as Resource;
        }
        if (equipment is not null)
        {
            Callable slotCallable = new(this, MethodName._on_equipment_slot_changed);
            if (equipment.IsConnected("changed_slot", slotCallable))
                equipment.Disconnect("changed_slot", slotCallable);
            equipment.Connect("changed_slot", slotCallable);
        }

        Node? sceneManager = GetNodeOrNull("/root/CogitoSceneManager");
        if (inventory_data is not null)
        {
            inventory_data.Set("owner", this);
            sceneManager?.Call("bind_inventory_contents", inventory_data, this);
        }
        if (equipment is not null)
            sceneManager?.Call("bind_equipment_contents", equipment, this);
    }

    private PlayerLook? GetLook() => player_look ??= GetNodeOrNull<PlayerLook>("PlayerLook");
    private PlayerMovement? GetMovement() => player_movement ??= GetNodeOrNull<PlayerMovement>("PlayerMovement");
    private PlayerStairStep? GetStairStep() => player_stair_step ??= GetNodeOrNull<PlayerStairStep>("PlayerStairStep");
    private PlayerLadder? GetLadder() => player_ladder ??= GetNodeOrNull<PlayerLadder>("PlayerLadder");
    private PlayerSeat? GetSeat() => player_seat ??= GetNodeOrNull<PlayerSeat>("PlayerSeat");

    private void ResolveNodes()
    {
        ledge_climb ??= GetNodeOrNull<PlayerLedgeClimb>("PlayerLedgeClimb");
        player_look ??= GetNodeOrNull<PlayerLook>("PlayerLook");
        player_movement ??= GetNodeOrNull<PlayerMovement>("PlayerMovement");
        player_stair_step ??= GetNodeOrNull<PlayerStairStep>("PlayerStairStep");
        player_ladder ??= GetNodeOrNull<PlayerLadder>("PlayerLadder");
        player_seat ??= GetNodeOrNull<PlayerSeat>("PlayerSeat");
        player_interaction_component ??= GetNodeOrNull<Node3D>("PlayerInteractionComponent");

        body ??= GetNodeOrNull<Node3D>("Body");
        neck ??= GetNodeOrNull<Node3D>("Body/Neck");
        head ??= GetNodeOrNull<Node3D>("Body/Neck/Head");
        eyes ??= GetNodeOrNull<Node3D>("Body/Neck/Head/Eyes");
        camera ??= GetNodeOrNull<Camera3D>("Body/Neck/Head/Eyes/Camera");
        animationPlayer ??= GetNodeOrNull<AnimationPlayer>("Body/Neck/Head/Eyes/AnimationPlayer");

        standing_collision_shape ??= GetNodeOrNull<CollisionShape3D>("StandingCollisionShape");
        crouching_collision_shape ??= GetNodeOrNull<CollisionShape3D>("CrouchingCollisionShape");
        crouch_raycast ??= GetNodeOrNull<RayCast3D>("CrouchRayCast");
        sliding_timer ??= GetNodeOrNull<Timer>("SlidingTimer");
        jump_timer ??= GetNodeOrNull<Timer>("JumpCooldownTimer");

        footstep_player ??= GetNodeOrNull<AudioStreamPlayer3D>("FootstepPlayer");
        footstep_surface_detector ??= footstep_player;
        navigation_agent ??= GetNodeOrNull<NavigationAgent3D>("NavigationAgent3D");
        wieldables ??= GetNodeOrNull<Node3D>("Body/Neck/Head/Wieldables");
    }

    private void DebugLog(string message)
    {
        if (!is_logging)
            return;
        GetNodeOrNull("/root/CogitoGlobals")?.Call("debug_log", true, "cogito_player.gd", message);
    }

    private static bool IsScriptClass(GodotObject? obj, StringName targetName)
    {
        if (obj is null || !IsInstanceValid(obj))
            return false;

        Script? script = obj.GetScript().AsGodotObject() as Script;
        while (script is not null)
        {
            if (script.GetGlobalName() == targetName)
                return true;
            script = script.GetBaseScript();
        }
        return false;
    }

    private static bool VariantToBool(Variant value, bool fallback)
    {
        return value.VariantType == Variant.Type.Bool ? value.AsBool() : fallback;
    }

    private static int VariantToInt(Variant value, int fallback)
    {
        return value.VariantType switch
        {
            Variant.Type.Int => (int)value.AsInt64(),
            Variant.Type.Float => (int)value.AsDouble(),
            _ => fallback,
        };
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
}
