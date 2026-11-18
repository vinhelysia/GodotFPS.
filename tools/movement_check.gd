extends Node3D
## Fixed scripted input drives the real production player in a native physics world.
const SCENARIO_REVISION := 3
const ORIGINAL_OWNER_HASH := "7730724ec6322416967449bd82cdf1996bcbe12c24a4767fec06ee4adb232d92"
const DELTA := 1.0 / 60.0
const BASELINE := "user://r4-core-movement-baseline-20261109.json"
var player: CogitoPlayer
var check_result: Dictionary = {}
var trace: Array = []
var _checks := 0
var _failures: Array[String] = []
var _footstep_gate_frames := 0
var _emitted_steps := 0
var _moving_platform: AnimatableBody3D
var _platform_active := false

func _ready() -> void:
	_box(Vector3(0, -0.5, 0), Vector3(70, 1, 70))
	for step in 4:
		_box(Vector3(10, (step + 1) * 0.1, -2.0 - step), Vector3(4, (step + 1) * 0.2, 1))
	_box(Vector3(-10, 1.4, -3), Vector3(4, 0.2, 5))
	var pushed := RigidBody3D.new()
	pushed.mass = 1.0
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(1, 1, 1)
	shape.shape = box
	pushed.add_child(shape)
	pushed.position = Vector3(20, 0.5, -1.5)
	add_child(pushed)
	player = load("res://Scene/Player/cogito_player.tscn").instantiate()
	player.position = Vector3(0, 0.82, 0)
	add_child(player)
	player.TOGGLE_CROUCH = false
	# User options can disable crouch-jump; exercise the supported branch explicitly.
	player.CAN_CROUCH_JUMP = true
	get_node("/root/SoundEvents").sound_emitted.connect(func(_pos, _loudness, kind, emitter):
		if kind == &"footstep" and emitter == player:
			_emitted_steps += 1)
	player.set_physics_process(false)
	player.set_process_input(false)
	player.player_interaction_component.set_process_input(false)
	CogitoSceneManager._current_scene_root_node = self
	await _ticks(12)
	var origin := player.position
	Input.action_press("forward")
	await _ticks(40)
	_record("walk")
	_check(player.position.z < origin.z - 1.0 and player.is_on_floor(), "Production walk advances on floor")
	var walk_speed := player.current_speed
	Input.action_press("sprint")
	await _ticks(30)
	_record("sprint")
	_check(player.current_speed > walk_speed and player.is_sprinting, "Sprint raises speed and state")
	Input.action_release("sprint")
	Input.action_release("forward")
	await _reset(Vector3(0, 0.82, 10))
	Input.action_press("crouch")
	await _ticks(20)
	_record("crouch")
	_check(player.is_crouching and player.standing_collision_shape.disabled and not player.crouching_collision_shape.disabled, "Crouch selects short collider")
	Input.action_release("crouch")
	await _ticks(35)
	_check(not player.is_crouching and not player.standing_collision_shape.disabled, "Stand restores tall collider")
	Input.action_press("jump")
	await _ticks(1)
	Input.action_release("jump")
	await _ticks(8)
	_record("jump")
	_check(player.position.y > 1.0 and not player.is_on_floor(), "Jump gains height with real collision")
	await _ticks(70)
	player.is_movement_paused = true
	var paused_origin := player.position
	Input.action_press("forward")
	await _ticks(25)
	Input.action_release("forward")
	_record("paused")
	_check(player.position.distance_to(paused_origin) < 0.01, "Paused input does not translate resting player")
	player.is_movement_paused = false
	var axis := InputEventJoypadMotion.new()
	axis.axis_value = 0.7
	player.joystick_h_event = axis
	player.joystick_v_event = axis
	await _ticks(6)
	_record("gamepad")
	_check(absf(player.head.rotation.x) > 0.01 and absf(player.neck.rotation.y) < 0.001, "Injected gamepad look updates head; free-look exit transfers neck")
	var pitch := player.head.rotation.x
	player.is_movement_paused = true
	await _ticks(3)
	_check(is_equal_approx(player.head.rotation.x, pitch), "Paused gamepad look does not change pitch")
	player.is_movement_paused = false
	player.head.rotation.x = deg_to_rad(89)
	player.INVERT_Y_AXIS = true
	await _ticks(2)
	_check(player.head.rotation.x <= deg_to_rad(89) + 0.00001, "Injected gamepad pitch remains clamped")
	player.joystick_h_event = null
	player.joystick_v_event = null
	Input.action_press("free_look")
	player.neck.rotation.y = 0.3
	await _ticks(1)
	_record("freelook")
	_check(player.is_free_looking and absf(player.eyes.rotation.z) > 0.001, "Free-look branch applies neck tilt")
	Input.action_release("free_look")
	Input.action_press("forward")
	Input.action_press("sprint")
	await _ticks(10)
	Input.action_press("crouch")
	await _ticks(1)
	_record("slide_tilt")
	_check(player.is_free_looking, "Slide branch keeps free-look active")
	Input.action_press("jump")
	await _ticks(1)
	Input.action_release("jump")
	await _ticks(2)
	_record("slide_jump")
	_check(player.jumped_from_slide and not player.is_on_floor() and player.main_velocity.y > 0, "Slide-jump retains actual upward impulse and branch state")
	player.sliding_timer.stop()
	Input.action_release("forward")
	Input.action_release("sprint")
	Input.action_release("crouch")
	await _reset(Vector3(0, 0.82, -15))
	player.jump_timer.stop()
	Input.action_press("crouch")
	await _ticks(15)
	Input.action_press("jump")
	await _ticks(1)
	Input.action_release("jump")
	await _ticks(5)
	_record("crouch_jump")
	_check(player.is_crouching and not player.is_on_floor() and player.position.y > 1.0, "Crouch jump keeps crouched airborne state")
	Input.action_release("crouch")
	await _ticks(70)
	await _reset(Vector3(10, 0.82, 0))
	Input.action_press("forward")
	await _ticks(70)
	Input.action_release("forward")
	_record("stairs")
	_check(player.position.z < -3.0 and player.position.y > 1.0, "Production step solver climbs authored steps")
	var top_height := player.position.y
	Input.action_press("back")
	await _ticks(80)
	Input.action_release("back")
	_record("stairs_down")
	_check(player.position.z > -1.0 and player.position.y < top_height - 0.4 and player.is_on_floor(), "Production stair descent returns to floor")
	await _reset(Vector3(-10, 0.82, 0))
	Input.action_press("crouch")
	Input.action_press("forward")
	await _ticks(65)
	Input.action_release("forward")
	Input.action_release("crouch")
	await _ticks(5)
	_record("ceiling")
	_check(player.is_crouching and not player.crouching_collision_shape.disabled, "Low ceiling retains crouch after release")
	await _reset(Vector3(20, 0.82, 0))
	Input.action_press("forward")
	await _ticks(40)
	Input.action_release("forward")
	_check(pushed.position.z < -1.6, "Real collided rigidbody receives movement push")
	var health: CogitoAttribute = player.player_attributes["health"]
	health.set_attribute(100, 100)
	await _reset(Vector3(0, 8, 20))
	await _ticks(130)
	var landed_health := health.value_current
	await _ticks(20)
	_record("fall")
	_check(landed_health == 100 - player.fall_damage and health.value_current == landed_health, "Fall damage applies once on airborne-ground transition")
	_check(_emitted_steps > 0, "Production footsteps emit SoundEvents owned by player")
	await _check_special_movement_routes()
	for action in ["forward", "sprint", "jump", "crouch", "free_look"]:
		Input.action_release(action)
	if FileAccess.file_exists(BASELINE):
		var baseline: Variant = JSON.parse_string(FileAccess.get_file_as_string(BASELINE))
		var metadata_valid: bool = baseline is Dictionary and baseline.get("revision") == SCENARIO_REVISION and baseline.get("owner_hash") == ORIGINAL_OWNER_HASH
		_check(metadata_valid, "Baseline owner and scenario revision match accepted capture")
		var max_difference := _trace_difference(baseline.get("trace", []) if metadata_valid else [], trace)
		_check(max_difference < 0.0001, "Fixed-input core traces match pre-refactor baseline")
		check_result["max_trace_difference"] = max_difference
	elif _failures.is_empty() and FileAccess.get_sha256("res://Scripts/Player/cogito_player.gd") == ORIGINAL_OWNER_HASH:
		var file := FileAccess.open(BASELINE, FileAccess.WRITE)
		file.store_string(JSON.stringify({"revision": SCENARIO_REVISION, "owner_hash": ORIGINAL_OWNER_HASH, "trace": trace}))
		check_result["baseline_captured"] = true
	else:
		check_result["comparison_skipped"] = "No accepted original-owner trace cache; independent checks only."
	check_result.merge({"checks": _checks, "failures": _failures, "passed": _failures.is_empty(), "trace": trace})
	print("Movement check: " + JSON.stringify(check_result))

func _ticks(count: int) -> void:
	for tick in count:
		await get_tree().physics_frame
		if _platform_active:
			_moving_platform.position.x += 0.02
		player._physics_process(DELTA)
		if not player.can_play_footstep:
			_footstep_gate_frames += 1

func _reset(pos: Vector3) -> void:
	player.position = pos
	player.main_velocity = Vector3.ZERO
	player.velocity = Vector3.ZERO
	player.direction = Vector3.ZERO
	player.head.position.y = 0
	player.body.rotation = Vector3.ZERO
	player.neck.rotation = Vector3.ZERO
	player.head.rotation = Vector3.ZERO
	player.try_crouch = false
	player.is_crouching = false
	player.is_sprinting = false
	player.jumped_from_slide = false
	player.stand_after_roll = false
	player.sliding_timer.stop()
	player.current_speed = player.WALKING_SPEED
	await _ticks(8)

func _record(label: String) -> void:
	trace.append({"case": label, "values": [player.position.x, player.position.y, player.position.z,
		player.main_velocity.x, player.main_velocity.y, player.main_velocity.z, player.current_speed,
		float(player.is_crouching), float(player.is_sprinting), float(player.standing_collision_shape.disabled),
		player.head.rotation.x, player.body.rotation.y, player.neck.rotation.y, player.eyes.rotation.z]})

func _trace_difference(before: Variant, after: Array) -> float:
	if not before is Array or before.size() != after.size():
		return INF
	var difference := 0.0
	for index in after.size():
		if before[index]["case"] != after[index]["case"]:
			return INF
		for field in after[index].values.size():
			difference = maxf(difference, absf(float(before[index].values[field]) - float(after[index].values[field])))
	return difference

func _box(pos: Vector3, size: Vector3) -> void:
	var body := StaticBody3D.new()
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = size
	shape.shape = box
	body.position = pos
	body.add_child(shape)
	add_child(body)

func _check(condition: bool, label: String) -> void:
	_checks += 1
	if not condition:
		_failures.append(label)


func _check_special_movement_routes() -> void:
	# No ladder-area scene survives in this checkout; exercise the production entry API
	# with an actual fixture collision shape, then native ladder motion.
	var ladder_body := StaticBody3D.new()
	ladder_body.collision_layer = 0
	var ladder_shape := CollisionShape3D.new()
	ladder_shape.shape = BoxShape3D.new()
	ladder_body.add_child(ladder_shape)
	ladder_body.position = Vector3(25, 2, -10)
	add_child(ladder_body)
	await _reset(Vector3(25, 1.5, -10))
	player.enter_ladder(ladder_shape, Vector3.BACK)
	_check(player.on_ladder, "Production ladder entry API accepts aligned approach")
	var ladder_start := player.position.y
	Input.action_press("forward")
	await _ticks(25)
	Input.action_release("forward")
	_record("ladder")
	_check(player.on_ladder and player.position.y > ladder_start + 0.5, "Native ladder route climbs while core ground movement is bypassed")
	player.on_ladder = false
	player.ladder_on_cooldown = false
	await _reset(Vector3(25, 0.82, 10))
	var seat := CogitoSittable.new()
	seat.name = "MovementFixtureSeat"
	seat.disable_carry = false
	seat.sit_marker_displacement = 0
	seat.tween_duration = 0.05
	seat.rotation_tween_duration = 0.05
	seat.interact_cooldown_duration = 0
	seat.sit_position_node_path = NodePath("Sit")
	seat.look_marker_node_path = NodePath("Look")
	seat.animation_player_node_path = NodePath("AnimationPlayer")
	seat.add_child(AudioStreamPlayer3D.new())
	seat.get_child(0).name = "AudioStreamPlayer3D"
	var basic: Node = load("res://Scene/Components/Interactions/BasicInteraction.tscn").instantiate()
	basic.name = "BasicInteraction"
	seat.add_child(basic)
	var sit := Marker3D.new()
	sit.name = "Sit"
	sit.position = Vector3(25, 1.0, 12)
	seat.add_child(sit)
	var look := Marker3D.new()
	look.name = "Look"
	look.position = Vector3(25, 1.0, 8)
	seat.add_child(look)
	var animations := AnimationPlayer.new()
	animations.name = "AnimationPlayer"
	seat.add_child(animations)
	add_child(seat)
	seat.animation_player = null
	seat.interact(player.player_interaction_component)
	await get_tree().create_timer(0.2).timeout
	player.set_physics_process(false)
	_check(seat.is_occupied and player.is_sitting, "Real CogitoSittable interaction enters seat through project signals")
	player.last_velocity = Vector3(3, 4, 5)
	player.main_velocity = Vector3.ZERO
	var before_last := player.last_velocity
	await _ticks(3)
	_check(player.global_position.is_equal_approx(sit.global_position) and player.last_velocity == before_last,
		"Seated tick follows authored marker and exits before last_velocity write")
	_record("sitting")
	seat.interact(player.player_interaction_component)
	await get_tree().create_timer(0.2).timeout
	player.set_physics_process(false)
	_check(not player.is_sitting and not seat.is_occupied and not player.standing_collision_shape.disabled,
		"Real seat exit restores standing collision")
	CogitoSceneManager._current_sittable_node = null
	seat.queue_free()
	_moving_platform = AnimatableBody3D.new()
	_moving_platform.sync_to_physics = false
	var platform_shape := CollisionShape3D.new()
	var platform_box := BoxShape3D.new()
	platform_box.size = Vector3(5, 1, 5)
	platform_shape.shape = platform_box
	_moving_platform.add_child(platform_shape)
	_moving_platform.position = Vector3(25, 0.5, 20)
	add_child(_moving_platform)
	await _reset(Vector3(25, 1.82, 20))
	_platform_active = true
	var platform_start := player.position.x
	await _ticks(40)
	_record("platform")
	_check(player.is_on_floor() and player.position.x > platform_start + 0.2 and player.get_platform_velocity().x > 0.1,
		"Native AnimatableBody3D platform carries standing player")
	_platform_active = false
