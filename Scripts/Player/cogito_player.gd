@icon("res://Assets/UI/Graphics/Editor/Icon_CogitoPlayer.svg")
## The player class controls movement from input from the mouse, keyboard, and gamepad, as well as behavior parameters like stair and ladder handling.
class_name CogitoPlayer
extends CharacterBody3D

## Emits when ESC/Menu input map action is pressed. Can be used to exit out other interfaces, etc.
signal menu_pressed(player_interaction_component: PlayerInteractionComponent)
signal toggle_inventory_interface()
signal player_state_loaded()
## Used to hide UI elements like the crosshair when another interface is active (like a container or readable)
signal toggled_interface(is_showing_ui:bool) 

signal mouse_movement(relative_mouse_movement:Vector2)


#region Variables
## Reference to Pause menu node
@export var pause_menu : NodePath
## Refereence to Player HUD node
@export var player_hud : NodePath
# Used for handling input when UI is open/displayed
var is_showing_ui : bool
## Toggle printing debug messages or not. Works with the CogitoSceneManager
@export var is_logging : bool

## Item Drop Shapecast
@export var item_drop_shapecast : ShapeCast3D

## Damage the player takes if falling from great height. Leave at 0 if you don't want to use this.
@export var fall_damage : int
## Fall velocity at which fall damage is triggered. This is negative y-Axis. -5 is a good starting point but might be a bit too sensitive.
@export var fall_damage_threshold : float = -5

## Inventory resource that stores the player inventory.
@export var inventory_data : CogitoInventory
@export var equipment: CogitoEquipment

@export_group("Audio")
## AudioStream that gets played when the player jumps.
@export var jump_sound : AudioStream
## AudioStream that gets played when the player slides (sprint + crouch).
@export var slide_sound : AudioStream
@export_subgroup ("Footstep Audio")
@export var walk_volume_db : float = -38.0
@export var sprint_volume_db : float = -30.0
@export var crouch_volume_db : float = -60.0
## the time between footstep sounds when walking
@export var walk_footstep_interval : float = 0.6
## the time between footstep sounds when sprinting
@export var sprint_footstep_interval : float = 0.3
## the speed at which the player must be moving before the footsteps change from walk to sprint.
@export var footstep_interval_change_velocity : float = 5.2

@export_subgroup ("Landing Audio")
## Threshold for triggering landing sound
@export var landing_threshold = -2.0  
## Defines Maximum velocity (in negative) for the hardest landing sound
@export var max_landing_velocity = -8
## Defines Minimum velocity (in negative) for the softest landing sound
@export var min_landing_velocity = -2
## Max volume in dB for the landing sound
@export var max_volume_db = 0
## Min volume in dB for the landing sound
@export var min_volume_db = -40
## Highest pitch for lightest landing sound
@export var max_pitch = 0.8
## Lowest pitch for hardest landing sound
@export var min_pitch = 0.7
#Setup Dynamic Pitch & Volume for Landing Audio, used to store velocity based results
var LandingPitch: float = 1.0:
	get:
		var pm := _get_player_movement()
		return pm.get(&"LandingPitch") if pm else LandingPitch
	set(value):
		var pm := _get_player_movement()
		if pm:
			pm.set(&"LandingPitch", value)
		else:
			LandingPitch = value

var LandingVolume: float = 0.8:
	get:
		var pm := _get_player_movement()
		return pm.get(&"LandingVolume") if pm else LandingVolume
	set(value):
		var pm := _get_player_movement()
		if pm:
			pm.set(&"LandingVolume", value)
		else:
			LandingVolume = value

@export_group("Movement Properties")
@export var JUMP_VELOCITY : float= 4.5
@export var CROUCH_JUMP_VELOCITY : float = 3.0
@export var WALKING_SPEED : float = 5.0
@export var SPRINTING_SPEED : float = 8.0
@export_range(0.0, 20.0, 0.1) var MIN_SPEED: float = 0.5
@export_range(0.1, 30.0, 0.1) var MAX_SPEED: float = 12.0
@export var CROUCHING_SPEED : float = 3.0
@export var CROUCHING_DEPTH : float = -0.9
@export var CAN_CROUCH_JUMP = true
@export var MOUSE_SENS : float = 0.25
@export var LERP_SPEED : float = 10.0
@export var AIR_LERP_SPEED : float = 6.0
@export var FREE_LOOK_TILT_AMOUNT : float = 5.0
@export var SLIDING_SPEED : float = 5.0
@export var SLIDE_JUMP_MOD : float = 1.5
@export var disable_roll_anim : bool = false
@export var roll_impact_speed: float = 7.5
@export var free_fall_speed: float = 15.0
@export var CAN_BUNNYHOP : bool = true
@export var BUNNY_HOP_ACCELERATION : float = 0.1
@export var INVERT_Y_AXIS : bool = true
## Controled by the game config. If false, player has to hold the crouch key to stay crouched.
@export var TOGGLE_CROUCH : bool = false
## How much strength the player has to push RigidBody3D objects.
@export var PLAYER_PUSH_FORCE : float = 1.3

@export_group("Headbob Properties")
## Head bob strength. Currently controlled/overridden by the in-game options.
@export_enum("Minimal:0.1", "Average:0.7", "Full:1") var HEADBOBBLE : int
@export var WIGGLE_ON_WALKING_INTENSITY : float = 0.03
@export var WIGGLE_ON_WALKING_SPEED : float = 12.0
@export var WIGGLE_ON_SPRINTING_INTENSITY : float = 0.05
@export var WIGGLE_ON_SPRINTING_SPEED : float = 16.0
@export var WIGGLE_ON_CROUCHING_INTENSITY : float = 0.08
@export var WIGGLE_ON_CROUCHING_SPEED : float = 8.0
## Fraction of the walking or crouching camera bob retained while aiming.
@export_range(0.0, 1.0, 0.01) var ads_headbob_multiplier: float = 0.2

@export_group("Stair Handling")
## This sets the camera smoothing when going up/down stairs as the player snaps to each stair step.
@export var step_height_camera_lerp : float = 2.5
## This sets the height of what is still considered a step (instead of a wall/edge)
@export var STEP_HEIGHT_DEFAULT : Vector3 = Vector3(0, 0.5, 0)
## This sets the step slope degree check. When set to 0, tiny edges etc might stop the player in it's tracks. 1 seems to work fine.
@export var STEP_MAX_SLOPE_DEGREE : float = 0.0

@export_group("Ladder Handling")
var on_ladder : bool = false:
	get:
		var pl := _get_player_ladder()
		return pl.get(&"OnLadder") if pl else on_ladder
	set(value):
		var pl := _get_player_ladder()
		if pl:
			pl.set(&"OnLadder", value)
		else:
			on_ladder = value

@export var CAN_SPRINT_ON_LADDER : bool = false
@export var LADDER_SPEED : float = 2.0
@export var LADDER_SPRINT_SPEED : float = 3.3
@export var LADDER_COOLDOWN : float = 0.5
const LADDER_JUMP_SCALE : float = 0.5
var ladder_on_cooldown : bool = false:
	get:
		var pl := _get_player_ladder()
		return pl.get(&"LadderOnCooldown") if pl else ladder_on_cooldown
	set(value):
		var pl := _get_player_ladder()
		if pl:
			pl.set(&"LadderOnCooldown", value)
		else:
			ladder_on_cooldown = value

@export_group("Gamepad Properties")
@export var JOY_DEADZONE : float = 0.25
@export var JOY_V_SENS : float = 2
@export var JOY_H_SENS : float = 2

### WIGGLE MODIFIERS
var WIGGLE_INTENSITY_MODIFIER = 1

### NEW PLAYER ATTRIBUTE SYSTEM:
var player_attributes : Dictionary
var stamina_attribute : CogitoAttribute = null
var visibility_attribute : CogitoAttribute

### CURRENCIES
var player_currencies: Dictionary

## STAIR HANDLING STUFF
const WALL_MARGIN : float = 0.001
const STEP_DOWN_MARGIN : float = 0.01
const STEP_CHECK_COUNT : int = 2
const SPEED_CLAMP_AFTER_JUMP_COEFFICIENT : float = 0.3
var STEP_HEIGHT_IN_AIR_DEFAULT : Vector3 = STEP_HEIGHT_DEFAULT
var is_enabled_stair_stepping_in_air : bool = true:
	get:
		var ps := _get_player_stair_step()
		return ps.get(&"IsEnabledStairSteppingInAir") if ps else is_enabled_stair_stepping_in_air
	set(value):
		var ps := _get_player_stair_step()
		if ps:
			ps.set(&"IsEnabledStairSteppingInAir", value)
		else:
			is_enabled_stair_stepping_in_air = value

var step_check_height : Vector3 = STEP_HEIGHT_DEFAULT / STEP_CHECK_COUNT
var gravity_vec : Vector3 = Vector3.ZERO:
	get:
		var pm := _get_player_movement()
		return pm.get(&"GravityVec") if pm else gravity_vec
	set(value):
		var pm := _get_player_movement()
		if pm:
			pm.set(&"GravityVec", value)
		else:
			gravity_vec = value

var head_offset : Vector3 = Vector3.ZERO:
	get:
		var ps := _get_player_stair_step()
		return ps.get(&"HeadOffset") if ps else head_offset
	set(value):
		var ps := _get_player_stair_step()
		if ps:
			ps.set(&"HeadOffset", value)
		else:
			head_offset = value
var is_jumping : bool = false:
	get:
		var pm := _get_player_movement()
		return pm.get(&"IsJumping") if pm else is_jumping
	set(value):
		var pm := _get_player_movement()
		if pm:
			pm.set(&"IsJumping", value)
		else:
			is_jumping = value

var is_in_air : bool = false:
	get:
		var pm := _get_player_movement()
		return pm.get(&"IsInAir") if pm else is_in_air
	set(value):
		var pm := _get_player_movement()
		if pm:
			pm.set(&"IsInAir", value)
		else:
			is_in_air = value

var joystick_h_event
var joystick_v_event
 
var initial_carryable_height #DEPRECATED Used to change carryable position based if player is standing or crouching

var config = ConfigFile.new()

var current_speed : float = 5.0:
	get:
		var pm := _get_player_movement()
		return pm.get(&"CurrentSpeed") if pm else current_speed
	set(value):
		var pm := _get_player_movement()
		if pm:
			pm.set(&"CurrentSpeed", value)
		else:
			current_speed = value

var gravity = ProjectSettings.get_setting("physics/3d/default_gravity"):
	get:
		var pm := _get_player_movement()
		return pm.get(&"Gravity") if pm else gravity
	set(value):
		var pm := _get_player_movement()
		if pm:
			pm.set(&"Gravity", value)
		else:
			gravity = value

var gravity_vector = ProjectSettings.get_setting("physics/3d/default_gravity_vector"):
	get:
		var pm := _get_player_movement()
		return pm.get(&"GravityVector") if pm else gravity_vector
	set(value):
		var pm := _get_player_movement()
		if pm:
			pm.set(&"GravityVector", value)
		else:
			gravity_vector = value

var main_velocity : Vector3 = Vector3.ZERO:
	get:
		var pm := _get_player_movement()
		return pm.get(&"MainVelocity") if pm else main_velocity
	set(value):
		var pm := _get_player_movement()
		if pm:
			pm.set(&"MainVelocity", value)
		else:
			main_velocity = value

var direction : Vector3 = Vector3.ZERO:
	get:
		var pm := _get_player_movement()
		return pm.get(&"Direction") if pm else direction
	set(value):
		var pm := _get_player_movement()
		if pm:
			pm.set(&"Direction", value)
		else:
			direction = value

var is_walking : bool = false:
	get:
		var pm := _get_player_movement()
		return pm.get(&"IsWalking") if pm else is_walking
	set(value):
		var pm := _get_player_movement()
		if pm:
			pm.set(&"IsWalking", value)
		else:
			is_walking = value

var is_sprinting : bool = false:
	get:
		var pm := _get_player_movement()
		return pm.get(&"IsSprinting") if pm else is_sprinting
	set(value):
		var pm := _get_player_movement()
		if pm:
			pm.set(&"IsSprinting", value)
		else:
			is_sprinting = value

var is_crouching : bool = false:
	get:
		var pm := _get_player_movement()
		return pm.get(&"IsCrouching") if pm else is_crouching
	set(value):
		var pm := _get_player_movement()
		if pm:
			pm.set(&"IsCrouching", value)
		else:
			is_crouching = value

var is_free_looking : bool  = false
var try_crouch : bool:
	get:
		var pm := _get_player_movement()
		return pm.get(&"TryCrouch") if pm else try_crouch
	set(value):
		var pm := _get_player_movement()
		if pm:
			pm.set(&"TryCrouch", value)
		else:
			try_crouch = value

var slide_vector : Vector2 = Vector2.ZERO:
	get:
		var pm := _get_player_movement()
		return pm.get(&"SlideVector") if pm else slide_vector
	set(value):
		var pm := _get_player_movement()
		if pm:
			pm.set(&"SlideVector", value)
		else:
			slide_vector = value

var wiggle_vector : Vector2 = Vector2.ZERO:
	get:
		var pm := _get_player_movement()
		return pm.get(&"WiggleVector") if pm else wiggle_vector
	set(value):
		var pm := _get_player_movement()
		if pm:
			pm.set(&"WiggleVector", value)
		else:
			wiggle_vector = value

var wiggle_index : float = 0.0:
	get:
		var pm := _get_player_movement()
		return pm.get(&"WiggleIndex") if pm else wiggle_index
	set(value):
		var pm := _get_player_movement()
		if pm:
			pm.set(&"WiggleIndex", value)
		else:
			wiggle_index = value

var wiggle_current_intensity : float = 0.0:
	get:
		var pm := _get_player_movement()
		return pm.get(&"WiggleCurrentIntensity") if pm else wiggle_current_intensity
	set(value):
		var pm := _get_player_movement()
		if pm:
			pm.set(&"WiggleCurrentIntensity", value)
		else:
			wiggle_current_intensity = value

var can_play_footstep : bool = true:
	get:
		var pm := _get_player_movement()
		return pm.get(&"CanPlayFootstep") if pm else can_play_footstep
	set(value):
		var pm := _get_player_movement()
		if pm:
			pm.set(&"CanPlayFootstep", value)
		else:
			can_play_footstep = value

var bunny_hop_speed : float = SPRINTING_SPEED:
	get:
		var pm := _get_player_movement()
		return pm.get(&"BunnyHopSpeed") if pm else bunny_hop_speed
	set(value):
		var pm := _get_player_movement()
		if pm:
			pm.set(&"BunnyHopSpeed", value)
		else:
			bunny_hop_speed = value

var last_velocity : Vector3= Vector3.ZERO:
	get:
		var pm := _get_player_movement()
		return pm.get(&"LastVelocity") if pm else last_velocity
	set(value):
		var pm := _get_player_movement()
		if pm:
			pm.set(&"LastVelocity", value)
		else:
			last_velocity = value

var is_free_falling: bool = false:
	get:
		var pm := _get_player_movement()
		return pm.get(&"IsFreeFalling") if pm else is_free_falling
	set(value):
		var pm := _get_player_movement()
		if pm:
			pm.set(&"IsFreeFalling", value)
		else:
			is_free_falling = value

var _bunny_hop_airborne: bool = false:
	get:
		var pm := _get_player_movement()
		return pm.get(&"BunnyHopAirborne") if pm else _bunny_hop_airborne
	set(value):
		var pm := _get_player_movement()
		if pm:
			pm.set(&"BunnyHopAirborne", value)
		else:
			_bunny_hop_airborne = value

var is_movement_paused : bool = false
var is_dead : bool = false
var slide_audio_player : AudioStreamPlayer3D
var radius : float

#var external_gravity_force : Vector3 = Vector3.ZERO

# Node caching
@onready var ledge_climb := get_node_or_null("PlayerLedgeClimb")
@onready var player_look: Node = $PlayerLook
@onready var player_movement: Node = $PlayerMovement
@onready var player_stair_step: Node = $PlayerStairStep
@onready var player_ladder: Node = $PlayerLadder
@onready var player_seat: Node = $PlayerSeat
@onready var player_interaction_component: PlayerInteractionComponent = $PlayerInteractionComponent
@onready var body: Node3D = $Body
@onready var neck: Node3D = $Body/Neck
@onready var head: Node3D = $Body/Neck/Head
@onready var eyes: Node3D = $Body/Neck/Head/Eyes
@onready var camera: Camera3D = $Body/Neck/Head/Eyes/Camera
@onready var animationPlayer: AnimationPlayer = $Body/Neck/Head/Eyes/AnimationPlayer

@onready var standing_collision_shape: CollisionShape3D = $StandingCollisionShape
@onready var crouching_collision_shape: CollisionShape3D = $CrouchingCollisionShape
@onready var crouch_raycast: RayCast3D = $CrouchRayCast
@onready var sliding_timer: Timer = $SlidingTimer
@onready var jump_timer: Timer = $JumpCooldownTimer

# Adding carryable position for item control.
@onready var footstep_player = $FootstepPlayer
@onready var footstep_surface_detector : FootstepSurfaceDetector = $FootstepPlayer

#Navigation agent for Player auto seat exit handling
@onready var navigation_agent = $NavigationAgent3D

## performance saving variable
@onready var footstep_interval_change_velocity_square : float = footstep_interval_change_velocity * footstep_interval_change_velocity

# Cache allocation of test motion parameters.
@onready var _params: PhysicsTestMotionParameters3D = PhysicsTestMotionParameters3D.new()

@onready var self_rid: RID = self.get_rid()
@onready var test_motion_result: PhysicsTestMotionResult3D = PhysicsTestMotionResult3D.new()

@onready var wieldables = %Wieldables
#endregion

func _ready():
	InputRouter.Push(_route_gameplay_input, player_interaction_component.route_unhandled_input)
	InputRouter.connect(&"InputObserved", _cache_look_input)
	#Some Setup steps
	CogitoSceneManager._current_player_node = self
	if equipment == null:
		equipment = CogitoEquipment.new()
	equipment.changed_slot.connect(_on_equipment_slot_changed)
	if inventory_data:
		inventory_data.owner = self
	player_interaction_component.exclude_player(get_rid())

	randomize()

	radius = _calculate_player_radius()

	camera.current = true
	$GUI.visible = true
	Input.set_mouse_mode(Input.MOUSE_MODE_CAPTURED)

	### NEW PLAYER ATTRIBUTE SETUP:
	# Grabs all attached player attributes
	for attribute in find_children("","CogitoAttribute",false):
		player_attributes[attribute.attribute_name] = attribute
		CogitoGlobals.debug_log(is_logging, "cogito_player.gd", "Cogito Attribute found: " + attribute.attribute_name)

	# If found, hookup health attribute signal to detect player death
	var health_attribute = player_attributes.get("health")
	if health_attribute:
		health_attribute.death.connect(_on_death)
	# Save reference to stamina attribute for movements that require stamina checks (null if not found)
	stamina_attribute = player_attributes.get("stamina")
	# Save reference to visibilty attribute for that require visibility checks (null if not found)
	visibility_attribute = player_attributes.get("visibility")
	# Hookup sanity attribute to visibility attribute
	var sanity_attribute = player_attributes.get("sanity")
	if sanity_attribute and visibility_attribute:
		visibility_attribute.attribute_changed.connect(sanity_attribute.on_visibility_changed)
		visibility_attribute.check_current_visibility()

	### CURRENCY SETUP
	for currency in find_children("", "CogitoCurrency", false):
		player_currencies[currency.currency_name] = currency
		CogitoGlobals.debug_log(is_logging, "cogito_player.gd", "Cogito Currency found: " + currency.currency_name)


	# Pause Menu setup
	if pause_menu:
		var pause_menu_node = get_node(pause_menu)
		pause_menu_node.resume.connect(_on_pause_menu_resume) # Hookup resume signal from Pause Menu
		pause_menu_node.close_pause_menu() # Making sure pause menu is closed on player scene load
	else:
		printerr("Player has no reference to pause menu.")
	
	#Sittable Signals setup
	CogitoSceneManager.connect("sit_requested", Callable(self, "_on_sit_requested"))
	CogitoSceneManager.connect("stand_requested", Callable(self, "_on_stand_requested"))
	CogitoSceneManager.connect("seat_move_requested", Callable(self, "_on_seat_move_requested"))
	
	CogitoGlobals.debug_log(is_logging, "cogito_player.gd", "Player has no reference to pause menu.")

	call_deferred("slide_audio_init")


func slide_audio_init():
	#setup sound effect for sliding
	slide_audio_player = Audio.play_sound_3d(slide_sound, false)
	slide_audio_player.reparent(self, false)


# Use these functions to manipulate player attributes.
func increase_attribute(attribute_name: String, value: float, value_type: ConsumableItemPD.ValueType) -> bool:
	var attribute = player_attributes.get(attribute_name)
	if not attribute:
		CogitoGlobals.debug_log(is_logging, "cogito_player.gd", "Increase attribute: Attribute not found")
		return false
	if value_type == ConsumableItemPD.ValueType.CURRENT:
		if attribute.value_current == attribute.value_max:
			return false
		attribute.add(value)
		return true
	elif value_type == ConsumableItemPD.ValueType.MAX:
		attribute.value_max += value
		attribute.add(value)
		return true
	return false


func decrease_attribute(attribute_name: String, value: float):
	var attribute = player_attributes.get(attribute_name)
	if not attribute:
		CogitoGlobals.debug_log(is_logging, "cogito_player.gd", "Decrease attribute: " + attribute_name + " - Attribute not found")
		return
	attribute.subtract(value)


# Use these functions to manipulate player currencies.
func increase_currency(currency_name: String, value: float) -> bool:
	var currency = player_currencies.get(currency_name)
	if not currency:
		CogitoGlobals.debug_log(is_logging, "cogito_player.gd", "Increase currency: Currency not found")
		return false
	else:
		currency.add(value)
		return true


func decrease_currency(currency_name: String, value: float):
	var currency = player_currencies.get(currency_name)
	if not currency:
		CogitoGlobals.debug_log(is_logging, "cogito_player.gd", "Decrease currency: " + currency_name + " - Currency not found")
		return
	currency.subtract(value)



func _on_death():
	player_interaction_component.on_death()
	is_dead = true


func take_damage(amount: float) -> void:
	decrease_attribute("health", amount)


# Methods to pause input (for Menu or Dialogues etc)
func _on_pause_movement():
	if !is_movement_paused:
		is_movement_paused = true
		# Only show mouse cursor if input device is KBM
		if InputHelper.device_index == -1:
			Input.set_mouse_mode(Input.MOUSE_MODE_VISIBLE)


func _on_resume_movement():
	if is_movement_paused:
		is_movement_paused = false
		Input.set_mouse_mode(Input.MOUSE_MODE_CAPTURED)


# reload options user may have changed while paused.
func _reload_options():
	var err = config.load(OptionsConstants.config_file_name)
	if err == 0:
		CogitoGlobals.debug_log(is_logging, "cogito_player.gd", "Options reloaded.")
		
		HEADBOBBLE = config.get_value(OptionsConstants.section_name, OptionsConstants.head_bobble_key, 1)
		MOUSE_SENS = config.get_value(OptionsConstants.section_name, OptionsConstants.mouse_sens_key, 0.25)
		INVERT_Y_AXIS = config.get_value(OptionsConstants.section_name, OptionsConstants.invert_vertical_axis_key, true)
		TOGGLE_CROUCH = config.get_value(OptionsConstants.section_name, OptionsConstants.toggle_crouching_key, true)
		JOY_H_SENS = config.get_value(OptionsConstants.section_name, OptionsConstants.gp_looksens_key, 2)
		JOY_V_SENS = config.get_value(OptionsConstants.section_name, OptionsConstants.gp_looksens_key, 2)


# Signal from Pause Menu
func _on_pause_menu_resume():
	_reload_options()
	_on_resume_movement()


func _notification(what: int) -> void:
	if what == NOTIFICATION_UNPAUSED:
		# Tree pause blocks _input, but Input still tracks the controller's current axes.
		if joystick_h_event:
			joystick_h_event = joystick_h_event.duplicate()
			joystick_h_event.axis_value = Input.get_joy_axis(joystick_h_event.device, joystick_h_event.axis)
		if joystick_v_event:
			joystick_v_event = joystick_v_event.duplicate()
			joystick_v_event.axis_value = Input.get_joy_axis(joystick_v_event.device, joystick_v_event.axis)


func _exit_tree() -> void:
	InputRouter.Remove(_route_gameplay_input)
	InputRouter.disconnect(&"InputObserved", _cache_look_input)


func _route_gameplay_input(event: InputEvent) -> void:
	# Hold Alt to free the cursor without opening a menu (useful after alt-tab).
	# Only toggles when alive and no UI/menu is already controlling the mouse.
	if event.is_action_pressed("free_cursor") and not is_dead and not is_movement_paused:
		Input.set_mouse_mode(Input.MOUSE_MODE_VISIBLE)
	elif event.is_action_released("free_cursor") and not is_dead and not is_movement_paused:
		Input.set_mouse_mode(Input.MOUSE_MODE_CAPTURED)
	if event is InputEventMouseMotion and !is_movement_paused and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
		_apply_mouse_look(event.relative)

		
	handle_interface_input(event)
	if not get_viewport().is_input_handled():
		player_interaction_component.route_action_input(event)


func _cache_look_input(event: InputEvent) -> void:
	# Keep receiving stick updates while inventory owns routed input.
	if not can_process() or not event is InputEventJoypadMotion:
		return
	if event.axis == 2:
		joystick_v_event = event
	if event.axis == 3:
		joystick_h_event = event


func handle_interface_input(event: InputEvent) -> void:
	if is_traversal_input_blocked() and not is_showing_ui:
		if event.is_action_pressed("menu") or event.is_action_pressed("inventory"):
			get_viewport().set_input_as_handled()
		return
	# Opens Pause Menu if Menu button is proessed.
	if event.is_action_pressed("menu"):
		if player_interaction_component.is_consumable_action_active():
			player_interaction_component.cancel_consumable_action()
			get_viewport().set_input_as_handled()
			return
		if CogitoSceneManager.is_currently_loading:
			return
		if is_showing_ui: #Behaviour when pressing ESC/menu while external UI is open (Readables, Keypad, etc)
			get_viewport().set_input_as_handled()
			menu_pressed.emit(player_interaction_component)
			if get_node(player_hud).inventory_interface.is_inventory_open: #Behaviour when pressing ESC/menu while Inventory is open
				toggle_inventory_interface.emit()
		elif !is_movement_paused and !is_dead:
			get_viewport().set_input_as_handled()
			if !currently_tweening:
				_on_pause_movement()
				get_node(pause_menu).open_pause_menu()
			else:
				player_interaction_component.send_hint(null, "Wait until I’m seated or standing")

	# Open/closes Inventory if Inventory button is pressed
	if event.is_action_pressed("inventory") and !is_dead:
		if !is_showing_ui: #Making sure now external UI is open.
			get_viewport().set_input_as_handled()
			toggle_inventory_interface.emit()
		elif is_showing_ui and get_node(player_hud).inventory_interface.is_inventory_open: #Making sure Inventory is open, and if yes, close it.
			get_viewport().set_input_as_handled()
			toggle_inventory_interface.emit()


func is_traversal_input_blocked() -> bool:
	return is_free_falling or _is_landing_roll_active() or is_ledge_climbing()


func is_ledge_climbing() -> bool:
	return ledge_climb != null and ledge_climb.call(&"IsActive")


func _get_player_movement() -> Node:
	if player_movement != null:
		return player_movement
	player_movement = get_node_or_null("PlayerMovement")
	return player_movement


func _get_player_stair_step() -> Node:
	if player_stair_step != null:
		return player_stair_step
	player_stair_step = get_node_or_null("PlayerStairStep")
	return player_stair_step


func _get_player_ladder() -> Node:
	if player_ladder != null:
		return player_ladder
	player_ladder = get_node_or_null("PlayerLadder")
	return player_ladder


func _get_player_seat() -> Node:
	if player_seat != null:
		return player_seat
	player_seat = get_node_or_null("PlayerSeat")
	return player_seat


func _is_landing_roll_active() -> bool:
	var pm := _get_player_movement()
	if pm != null:
		return pm.call(&"IsLandingRollActive")
	return animationPlayer.is_playing() and animationPlayer.current_animation == &"roll"


func get_params(transform3d, motion):
	var params : PhysicsTestMotionParameters3D = _params
	params.from = transform3d
	params.motion = motion
	params.recovery_as_collision = true
	return params


#region Sittable Interaction Handling

#Sittable Vars
var original_position: Transform3D:
	get:
		var ps := _get_player_seat()
		return ps.get(&"OriginalPosition") if ps else original_position
	set(value):
		var ps := _get_player_seat()
		if ps:
			ps.set(&"OriginalPosition", value)
		else:
			original_position = value

var displacement_position: Vector3:
	get:
		var ps := _get_player_seat()
		return ps.get(&"DisplacementPosition") if ps else displacement_position
	set(value):
		var ps := _get_player_seat()
		if ps:
			ps.set(&"DisplacementPosition", value)
		else:
			displacement_position = value

var is_sitting: bool = false:
	get:
		var ps := _get_player_seat()
		return ps.get(&"IsSitting") if ps else is_sitting
	set(value):
		var ps := _get_player_seat()
		if ps:
			ps.set(&"IsSitting", value)
		else:
			is_sitting = value

var sittable_look_marker: Vector3:
	get:
		var ps := _get_player_seat()
		return ps.get(&"SittableLookMarker") if ps else sittable_look_marker
	set(value):
		var ps := _get_player_seat()
		if ps:
			ps.set(&"SittableLookMarker", value)
		else:
			sittable_look_marker = value

var sittable_look_angle: float:
	get:
		var ps := _get_player_seat()
		return ps.get(&"SittableLookAngle") if ps else sittable_look_angle
	set(value):
		var ps := _get_player_seat()
		if ps:
			ps.set(&"SittableLookAngle", value)
		else:
			sittable_look_angle = value

var moving_seat: bool = false:
	get:
		var ps := _get_player_seat()
		return ps.get(&"MovingSeat") if ps else moving_seat
	set(value):
		var ps := _get_player_seat()
		if ps:
			ps.set(&"MovingSeat", value)
		else:
			moving_seat = value

var original_neck_basis: Basis = Basis():
	get:
		var ps := _get_player_seat()
		return ps.get(&"OriginalNeckBasis") if ps else original_neck_basis
	set(value):
		var ps := _get_player_seat()
		if ps:
			ps.set(&"OriginalNeckBasis", value)
		else:
			original_neck_basis = value

var is_ejected: bool = false:
	get:
		var ps := _get_player_seat()
		return ps.get(&"IsEjected") if ps else is_ejected
	set(value):
		var ps := _get_player_seat()
		if ps:
			ps.set(&"IsEjected", value)
		else:
			is_ejected = value

var currently_tweening: bool = false:
	get:
		var ps := _get_player_seat()
		return ps.get(&"CurrentlyTweening") if ps else currently_tweening
	set(value):
		var ps := _get_player_seat()
		if ps:
			ps.set(&"CurrentlyTweening", value)
		else:
			currently_tweening = value


func toggle_sitting():
	_get_player_seat().call(&"ToggleSitting")


func _on_sit_requested(sittable: Node):
	_get_player_seat().call(&"OnSitRequested", sittable)


func _on_stand_requested():
	_get_player_seat().call(&"OnStandRequested")


func _on_seat_move_requested(sittable: Node):
	_get_player_seat().call(&"OnSeatMoveRequested", sittable)


func _apply_mouse_look(relative: Vector2) -> void:
	var look_movement: Vector2 = Vector2.ZERO
	# If players sitting & look marker is present, use sittable look handling
	if is_sitting and CogitoSceneManager._current_sittable_node.look_marker_node:
		var sittable = CogitoSceneManager._current_sittable_node
		player_look.call(&"ApplySittingMouseLook", relative, sittable_look_marker, sittable_look_angle, sittable.vertical_look_angle, MOUSE_SENS, INVERT_Y_AXIS)
	else:
		look_movement = player_look.call(&"ApplyMouseLook", relative, is_free_looking, MOUSE_SENS, INVERT_Y_AXIS)
	mouse_movement.emit(look_movement)


func handle_sitting_look(event):
	#TODO - Fix for vehicles by handling dynamic look marker, Fix for controller support
	var sittable = CogitoSceneManager._current_sittable_node
	player_look.call(&"ApplySittingMouseLook", event.relative, sittable_look_marker, sittable_look_angle, sittable.vertical_look_angle, MOUSE_SENS, INVERT_Y_AXIS)


func _sit_down():
	_get_player_seat().call(&"SitDown")


func _stand_up():
	_get_player_seat().call(&"StandUp")

#endregion

func test_motion(transform3d: Transform3D, motion: Vector3) -> bool:
	return PhysicsServer3D.body_test_motion(self_rid, get_params(transform3d, motion), test_motion_result)	


func ladder_buffer_finished():
	_get_player_ladder().call(&"ClearCooldown")


func enter_ladder(ladder: CollisionShape3D, ladderDir: Vector3):
	_get_player_ladder().call(&"EnterLadder", ladder, ladderDir)


### LADDER MOVEMENT
func _process_on_ladder(_delta):
	_get_player_ladder().call(&"ProcessOnLadder", _delta)

var jumped_from_slide: bool = false:
	get:
		var pm := _get_player_movement()
		return pm.get(&"JumpedFromSlide") if pm else jumped_from_slide
	set(value):
		var pm := _get_player_movement()
		if pm:
			pm.set(&"JumpedFromSlide", value)
		else:
			jumped_from_slide = value

var was_in_air: bool = false:
	get:
		var pm := _get_player_movement()
		return pm.get(&"WasInAir") if pm else was_in_air
	set(value):
		var pm := _get_player_movement()
		if pm:
			pm.set(&"WasInAir", value)
		else:
			was_in_air = value


##Sittables Process
func _process_on_sittable(delta):
	_get_player_seat().call(&"ProcessOnSittable", delta)


func _physics_process(delta):
	var pm := _get_player_movement()
	if is_sitting:
		pm.call(&"ClearAirborneTraversalState")
		if ledge_climb != null:
			ledge_climb.call(&"Cancel")
		_process_on_sittable(delta)
		return
		
	# Store current velocity for the next frame
	last_velocity = main_velocity
	
	_update_landing_contact()

	if on_ladder:
		pm.call(&"ClearAirborneTraversalState")
		if ledge_climb != null:
			ledge_climb.call(&"Cancel")
		_process_on_ladder(delta)
		return

	pm.call(&"UpdateFreeFallState")
	if _advance_ledge_climb(delta):
		return
	if is_on_floor():
		_bunny_hop_airborne = false
	
	# Getting input direction
	var input_dir
	if !is_movement_paused:
		input_dir = Input.get_vector("left", "right", "forward", "back")
	else:
		input_dir = Vector2.ZERO
	
	_update_gamepad_look()

	_update_stance_and_speed(delta, input_dir)

	_update_free_look(delta)

	_update_grounded_gravity(delta)

	_update_headbob(delta, input_dir)

	_handle_jump_input()

	_update_horizontal_velocity(delta, input_dir)

	last_velocity = main_velocity

	_move_with_stair_step(delta)

	_push_colliding_rigid_bodies()

	_update_movement_footsteps()


func _advance_ledge_climb(delta: float) -> bool:
	if ledge_climb == null:
		return false
	if is_dead or is_movement_paused or is_showing_ui:
		ledge_climb.call(&"Cancel")
		return false
	if not is_ledge_climbing():
		if (is_free_falling or _is_landing_roll_active() or standing_collision_shape.disabled
				or not sliding_timer.is_stopped() or player_interaction_component.is_carrying
				or player_interaction_component.is_consumable_action_active()):
			return false
		if not Input.is_action_just_pressed("jump") or not Input.is_action_pressed("forward"):
			return false
		if stamina_attribute and stamina_attribute.value_current < stamina_attribute.jump_exhaustion:
			return false
		var forward := -body.global_basis.z
		forward.y = 0.0
		if not ledge_climb.call(&"TryStart", forward.normalized()):
			return false
		if stamina_attribute:
			decrease_attribute("stamina", stamina_attribute.jump_exhaustion)
		_get_player_movement().call(&"ResetForMantle")
		if is_instance_valid(player_interaction_component.equipped_wieldable_node):
			player_interaction_component.attempt_action_primary(true)
			player_interaction_component.attempt_action_secondary(true)
	ledge_climb.call(&"Advance", delta)
	was_in_air = false
	return true


func _update_stance_and_speed(delta, input_dir) -> void:
	_get_player_movement().call(&"UpdateStanceAndSpeed", delta, input_dir)


## Ground flags and vertical gravity are established before headbob and jump input.
func _update_grounded_gravity(delta) -> void:
	_get_player_movement().call(&"UpdateGroundedGravity", delta)


func _update_headbob(delta, input_dir) -> void:
	var firearm := player_interaction_component.equipped_wieldable_node as CogitoFirearm
	var is_ads_active := firearm != null and firearm.is_ads_active()
	_get_player_movement().call(&"UpdateHeadbob", delta, input_dir, is_ads_active)


## Keep jump eligibility, stamina, slide impulse and platform carry exactly as before.
func _handle_jump_input() -> void:
	_get_player_movement().call(&"HandleJumpInput")


## Direction smoothing and speed clamp precede the second last_velocity snapshot.
func _update_horizontal_velocity(delta, input_dir) -> void:
	_get_player_movement().call(&"UpdateHorizontalVelocity", delta, input_dir)


## StepResult and is_step stay local across the one move_and_slide and post-move adjustments.
func _move_with_stair_step(delta) -> void:
	_get_player_stair_step().call(&"MoveWithStairStep", delta)

## Landing runs after the first last_velocity snapshot and before the ladder early exit.
func _update_landing_contact() -> void:
	_get_player_movement().call(&"UpdateLandingContact")


## Preserve input polling and head/neck writes before stance handling.
func _update_gamepad_look() -> void:
	# Processing analog stick mouselook
	if !is_movement_paused:
		player_look.call(&"ApplyGamepadLook", joystick_h_event, joystick_v_event, JOY_DEADZONE, JOY_H_SENS, JOY_V_SENS, INVERT_Y_AXIS)


## Stance has already updated slide state; preserve the existing free-look precedence.
func _update_free_look(delta) -> void:
	is_free_looking = player_look.call(
		&"UpdateFreeLook",
		delta,
		Input.is_action_pressed("free_look"),
		not sliding_timer.is_stopped(),
		is_movement_paused,
		FREE_LOOK_TILT_AMOUNT,
		LERP_SPEED
	)


## Push only collisions reported by the existing move_and_slide call.
func _push_colliding_rigid_bodies() -> void:
	_get_player_movement().call(&"PushCollidingRigidBodies")


## Audio follows collision push, using the original floor/motion gates.
func _update_movement_footsteps() -> void:
	_get_player_movement().call(&"UpdateMovementFootsteps", slide_audio_player)


func _on_sliding_timer_timeout():
	is_free_looking = false


func apply_external_force(force_vector: Vector3):
	_get_player_movement().call(&"ApplyExternalForce", force_vector)


func override_gravity(_external_gravity_force : float, _external_gravity_vector: Vector3):
	_get_player_movement().call(&"OverrideGravity", _external_gravity_force, _external_gravity_vector)


func _calculate_player_radius():
	var radius : float = 0.0
	for child in find_children("*", "CollisionShape3D", false, false):
		if child.shape is BoxShape3D:
			var edge = max(child.shape.size.x, child.shape.size.z)
			var r = sqrt(2 * pow(edge / 2, 2))
			radius = max(r, radius)
		elif child.shape is CylinderShape3D or child.shape is CapsuleShape3D:
			radius = max(child.shape.radius, radius)
	
	return radius
	

func _on_equipment_slot_changed(slot_id: StringName):
	# A bag worn by the player uses the player as its game context, no matter
	# which inventory/UI drag path put it there.
	if equipment != null:
		var equipped := equipment.get_equipped(slot_id)
		if equipped != null and equipped.contents != null:
			equipped.bind_contents_owner(self)


func _on_player_state_loaded():
	# CSM replaces equipment/inventory resources on load — reconnect equipment and rebind contents.
	if equipment == null:
		equipment = CogitoEquipment.new()
	if equipment.changed_slot.is_connected(_on_equipment_slot_changed):
		equipment.changed_slot.disconnect(_on_equipment_slot_changed)
	equipment.changed_slot.connect(_on_equipment_slot_changed)
	if inventory_data:
		inventory_data.owner = self
		CogitoSceneManager.bind_inventory_contents(inventory_data, self)
	if equipment:
		CogitoSceneManager.bind_equipment_contents(equipment, self)
