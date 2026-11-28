extends Node3D

const PLAYER_SCENE := preload("res://Scene/Player/cogito_player.tscn")
const LEAN_SCRIPT_PATH := "res://Scripts/Player/PlayerLean.cs"
const LOOK_SCRIPT_PATH := "res://Scripts/Player/PlayerLook.cs"

var _checks := 0
var _failures: Array[String] = []
var _mouse_signals: Array[Vector2] = []


func _ready() -> void:
	_run.call_deferred()


func _run() -> void:
	var floor_body := _add_box("Floor", Vector3(0, -0.5, 0), Vector3(30, 1, 30))
	var player := PLAYER_SCENE.instantiate() as CogitoPlayer
	player.position = Vector3(0, 0.82, 0)
	add_child(player)
	player.set_physics_process(false)
	player.is_movement_paused = false
	player.is_dead = false
	player.is_sitting = false
	player.is_free_looking = false
	player.is_sprinting = false
	player.is_crouching = false
	player.mouse_movement.connect(func(delta: Vector2): _mouse_signals.append(delta))
	await _ticks(3)

	var lean := player.get_node_or_null("PlayerLean")
	var look := player.get_node_or_null("PlayerLook")
	var lean_path := (lean.get_script() as Script).resource_path if lean and lean.get_script() else ""
	var look_path := (look.get_script() as Script).resource_path if look and look.get_script() else ""
	_check(lean_path == LEAN_SCRIPT_PATH and look_path == LOOK_SCRIPT_PATH,
		"Production player loads PlayerLean.cs and PlayerLook.cs")
	if lean_path != LEAN_SCRIPT_PATH or look_path != LOOK_SCRIPT_PATH:
		_finish(player, floor_body)
		return

	# 1. Asymmetric right vs left lean and crouch scaling
	_action(&"lean_right", true)
	await _lean_ticks(lean, 45)
	_action(&"lean_right", false)
	var right_x: float = player.head.position.x
	var right_rz: float = player.head.rotation.z
	var right_coll: float = player.standing_collision_shape.position.x
	_check(right_x > 0.35 and right_rz < -0.1 and right_coll > 0.1,
		"Right lean moves head right, rolls right, and offsets collision")

	lean.call(&"Reset")
	_action(&"lean_left", true)
	await _lean_ticks(lean, 45)
	_action(&"lean_left", false)
	var left_x: float = player.head.position.x
	var left_rz: float = player.head.rotation.z
	var left_coll: float = player.standing_collision_shape.position.x
	_check(left_x < -0.3 and left_rz > 0.1 and left_coll < -0.1,
		"Left lean moves head left, rolls left, and offsets collision")
	_check(absf(right_x) > absf(left_x) and absf(right_rz) < absf(left_rz) and absf(right_coll) < absf(left_coll),
		"Right lean peeks further laterally with less roll and smaller collision fraction")

	lean.call(&"Reset")
	player.is_crouching = true
	_action(&"lean_right", true)
	await _lean_ticks(lean, 45)
	_action(&"lean_right", false)
	var crouch_x: float = player.head.position.x
	_check(crouch_x < right_x and is_equal_approx(crouch_x / right_x, 0.85),
		"Crouch lean scales by CrouchLeanScale")
	player.is_crouching = false
	lean.call(&"Reset")

	# 2. Wall clearance clamps lean and eases back once wall is removed
	var wall := _add_box("LeanWall", Vector3(0.55, 1.5, 0), Vector3(0.2, 2.0, 2.0))
	await _ticks(3)
	_action(&"lean_right", true)
	await _lean_ticks(lean, 45)
	var blocked_x: float = player.head.position.x
	_check(blocked_x < right_x * 0.65, "Wall clearance clamps lean before camera clips into nearby wall")
	wall.queue_free()
	await _ticks(3)
	await _lean_ticks(lean, 45)
	_action(&"lean_right", false)
	_check(player.head.position.x > blocked_x + 0.12,
		"Removing the wall lets held lean ease back out")

	# 3. Additive head ownership preserves peer offsets through lean and Reset()
	lean.call(&"Reset")
	player.head.position.x = 0.07
	player.head.rotation.z = 0.05
	_action(&"lean_right", true)
	await _lean_ticks(lean, 15)
	_action(&"lean_right", false)
	_check(player.head.position.x > 0.25 and player.head.rotation.z < 0.0,
		"Additive lean applies on top of peer Head offsets")
	lean.call(&"Reset")
	_check(is_equal_approx(player.head.position.x, 0.07) and is_equal_approx(player.head.rotation.z, 0.05)
		and is_zero_approx(float(lean.get(&"LeanAmount"))),
		"Reset removes only lean deltas and preserves peer Head offsets")
	player.head.position.x = 0.0
	player.head.rotation.z = 0.0

	# 4. Save captures neutral head without mutating live pose; load resets lean & handles legacy saves
	_action(&"lean_right", true)
	await _lean_ticks(lean, 25)
	_action(&"lean_right", false)
	var live_x_before_save: float = player.head.position.x
	var state := CogitoPlayerState.new()
	state.save_node_transforms(player)
	_check(state.head_lean_neutralized and is_zero_approx(state.head_transform.origin.x)
		and is_equal_approx(player.head.position.x, live_x_before_save),
		"Save captures neutral head transform without mutating live lean")
	state.load_node_transforms(player)
	_check(is_zero_approx(float(lean.get(&"LeanAmount"))) and is_zero_approx(player.head.position.x),
		"Load resets LeanAmount and restores neutral head")

	var legacy_state := CogitoPlayerState.new()
	legacy_state.body_transform = player.body.transform
	legacy_state.neck_transform = player.neck.transform
	legacy_state.eyes_transform = player.eyes.transform
	legacy_state.camera_transform = player.camera.transform
	legacy_state.head_lean_neutralized = false
	var legacy_basis := Basis.from_euler(Vector3(0.25, 0.0, -0.18), player.head.rotation_order)
	legacy_state.head_transform = Transform3D(legacy_basis, Vector3(0.4, -0.35, 0.0))
	legacy_state.load_node_transforms(player)
	_check(is_zero_approx(player.head.position.x) and is_zero_approx(player.head.rotation.z)
		and is_equal_approx(player.head.rotation.x, 0.25) and is_equal_approx(player.head.position.y, -0.35),
		"Legacy save restores authored lean rest while preserving pitch and crouch height")
	player.head.position = Vector3.ZERO
	player.head.rotation = Vector3.ZERO

	# 5. Blocking states return lean toward neutral
	_action(&"lean_right", true)
	await _lean_ticks(lean, 25)
	var active_lean: float = float(lean.get(&"LeanAmount"))
	player.is_sprinting = true
	await _lean_ticks(lean, 10)
	_check(float(lean.get(&"LeanAmount")) < active_lean * 0.5, "Sprinting returns lean toward neutral")
	player.is_sprinting = false
	lean.call(&"Reset")

	_action(&"lean_left", true)
	await _lean_ticks(lean, 25)
	_action(&"lean_right", true)
	await _lean_ticks(lean, 25)
	_check(absf(float(lean.get(&"LeanAmount"))) < 0.25, "Opposing lean inputs cancel toward neutral")
	_action(&"lean_left", false)
	_action(&"lean_right", false)
	lean.call(&"Reset")

	# 6. PlayerLook mouse look, pitch clamp, invert Y, free-look, and gamepad deadzone
	_mouse_signals.clear()
	player.body.rotation = Vector3.ZERO
	player.neck.rotation = Vector3.ZERO
	player.head.rotation = Vector3.ZERO
	player.eyes.rotation = Vector3.ZERO
	player.INVERT_Y_AXIS = false
	if Input.mouse_mode != Input.MOUSE_MODE_CAPTURED:
		var uncaptured := InputEventMouseMotion.new()
		uncaptured.relative = Vector2(20.0, 10.0)
		player._route_gameplay_input(uncaptured)
		_check(is_zero_approx(player.body.rotation.y) and _mouse_signals.is_empty(),
			"Uncaptured mouse motion does not rotate player")

	player._apply_mouse_look(Vector2(20.0, 10.0))
	_check(player.body.rotation.y < -0.05 and player.head.rotation.x < -0.02
		and _mouse_signals.size() == 1 and _mouse_signals[0].is_equal_approx(Vector2(-20.0, 10.0)),
		"Mouse look rotates body yaw, head pitch, and emits mouse_movement")

	player._apply_mouse_look(Vector2(0.0, -5000.0))
	_check(is_equal_approx(player.head.rotation.x, deg_to_rad(89.0)),
		"Mouse look clamps pitch to 89 degrees")

	player.INVERT_Y_AXIS = true
	player.head.rotation.x = 0.0
	player._apply_mouse_look(Vector2(0.0, 10.0))
	_check(player.head.rotation.x > 0.02, "INVERT_Y_AXIS reverses mouse pitch sign")

	# Free-look rotates neck, tilts eyes, and transfers yaw back to body on exit
	player.body.rotation = Vector3.ZERO
	player.neck.rotation = Vector3.ZERO
	player.head.rotation = Vector3.ZERO
	player.eyes.rotation = Vector3.ZERO
	var body_yaw_before: float = player.body.rotation.y
	_action(&"free_look", true)
	player._update_free_look(1.0 / 60.0)
	player._apply_mouse_look(Vector2(-200.0, 0.0))
	player._update_free_look(1.0 / 60.0)
	var neck_yaw_active: float = player.neck.rotation.y
	_check(player.is_free_looking and is_equal_approx(player.body.rotation.y, body_yaw_before)
		and neck_yaw_active > 0.1 and player.eyes.rotation.z < -0.01,
		"Free-look turns neck instead of body and tilts eyes")
	_action(&"free_look", false)
	player._update_free_look(1.0 / 60.0)
	_check(not player.is_free_looking and is_zero_approx(player.neck.rotation.y)
		and is_equal_approx(player.body.rotation.y, body_yaw_before + neck_yaw_active),
		"Exiting free-look transfers neck yaw to body and resets neck")

	# Gamepad look obeys deadzone
	player.head.rotation = Vector3.ZERO
	player.neck.rotation = Vector3.ZERO
	var sub_deadzone := InputEventJoypadMotion.new()
	sub_deadzone.axis_value = 0.1
	player.joystick_h_event = sub_deadzone
	player.joystick_v_event = sub_deadzone
	player._update_gamepad_look()
	_check(is_zero_approx(player.head.rotation.x) and is_zero_approx(player.neck.rotation.y),
		"Gamepad look ignores stick values inside deadzone")

	var active_stick := InputEventJoypadMotion.new()
	active_stick.axis_value = 0.7
	player.joystick_h_event = active_stick
	player.joystick_v_event = active_stick
	player._update_gamepad_look()
	_check(absf(player.head.rotation.x) > 0.01 and absf(player.neck.rotation.y) > 0.01,
		"Gamepad look applies pitch and neck yaw above deadzone")

	_finish(player, floor_body)


func _finish(player: Node, floor_body: Node) -> void:
	for act in [&"lean_left", &"lean_right", &"free_look"]:
		_action(act, false)
	player.queue_free()
	floor_body.queue_free()
	print("Player look/lean check: " + JSON.stringify({
		"checks": _checks,
		"failures": _failures,
		"passed": _failures.is_empty(),
		"user_directory": OS.get_user_data_dir(),
	}))
	if DisplayServer.get_name() == "headless":
		get_tree().quit(0 if _failures.is_empty() else 1)


func _lean_ticks(lean: Node, count: int) -> void:
	for i in count:
		lean.call(&"_PhysicsProcess", 1.0 / 60.0)
		await get_tree().physics_frame


func _ticks(count: int) -> void:
	for i in count:
		await get_tree().physics_frame


func _action(act: StringName, pressed: bool) -> void:
	if pressed:
		Input.action_press(act)
	else:
		Input.action_release(act)


func _add_box(body_name: String, pos: Vector3, size: Vector3) -> StaticBody3D:
	var body := StaticBody3D.new()
	body.name = body_name
	body.position = pos
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = size
	shape.shape = box
	body.add_child(shape)
	add_child(body)
	return body


func _check(passed: bool, description: String) -> void:
	_checks += 1
	if not passed:
		_failures.append(description)
