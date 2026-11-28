extends Node3D

const PLAYER_SCENE := preload("res://Scene/Player/cogito_player.tscn")
const MOVEMENT_SCRIPT_PATH := "res://Scripts/Player/PlayerMovement.cs"
const DELTA := 1.0 / 60.0

var _checks := 0
var _failures: Array[String] = []


func _ready() -> void:
	_run.call_deferred()


func _run() -> void:
	var floor_body := _add_box("Floor", Vector3(0, -0.5, 0), Vector3(40, 1, 40))
	var player := PLAYER_SCENE.instantiate() as CogitoPlayer
	player.position = Vector3(0, 0.82, 0)
	add_child(player)
	player.set_physics_process(false)
	player.set_process_input(false)
	player.player_interaction_component.set_process_input(false)
	player.is_movement_paused = false
	player.is_dead = false
	player.is_sitting = false
	player.on_ladder = false
	if player.stamina_attribute:
		player.stamina_attribute.set_process(false)
	await _ticks(player, 6)

	# 1. Production player loads PlayerMovement.cs
	var pm := player.get_node_or_null("PlayerMovement")
	var pm_path := (pm.get_script() as Script).resource_path if pm and pm.get_script() else ""
	_check(pm_path == MOVEMENT_SCRIPT_PATH, "Production player loads PlayerMovement.cs")
	if pm_path != MOVEMENT_SCRIPT_PATH:
		_finish(player, floor_body)
		return

	# 2. Single-owner property forwarding between cogito_player and PlayerMovement.cs
	player.main_velocity = Vector3(1.5, -2.0, 3.25)
	player.current_speed = 6.5
	player.try_crouch = true
	_check(
		pm.get(&"MainVelocity").is_equal_approx(Vector3(1.5, -2.0, 3.25))
		and is_equal_approx(float(pm.get(&"CurrentSpeed")), 6.5)
		and bool(pm.get(&"TryCrouch")),
		"Writing movement properties on player updates PlayerMovement state"
	)
	pm.set(&"IsCrouching", true)
	pm.set(&"IsSprinting", true)
	_check(
		player.is_crouching and player.is_sprinting,
		"Reading movement properties on player reflects PlayerMovement state"
	)
	player.is_crouching = false
	player.is_sprinting = false
	player.try_crouch = false
	player.main_velocity = Vector3.ZERO
	player.current_speed = player.WALKING_SPEED

	# 3. Toggle crouch switches stance on press and restores on second press
	player.TOGGLE_CROUCH = true
	await _press_action_tick(player, &"crouch")
	await _ticks(player, 20)
	_check(
		player.is_crouching and player.standing_collision_shape.disabled and not player.crouching_collision_shape.disabled,
		"Toggle crouch enters crouched stance on single press"
	)
	await _press_action_tick(player, &"crouch")
	await _ticks(player, 30)
	_check(
		not player.is_crouching and not player.standing_collision_shape.disabled and player.crouching_collision_shape.disabled,
		"Toggle crouch stands and restores tall collider on second press"
	)
	player.TOGGLE_CROUCH = false

	# 4. Bunnyhop acceleration across sprint jumps and floor reset when not jumping
	await _reset(player, Vector3(0, 0.82, 0))
	player.CAN_BUNNYHOP = true
	player.bunny_hop_speed = player.SPRINTING_SPEED
	Input.action_press("forward")
	Input.action_press("sprint")
	await _ticks(player, 15)
	var bhop_before: float = player.bunny_hop_speed
	player.jump_timer.stop()
	Input.action_press("jump")
	await _ticks(player, 1)
	Input.action_release("jump")
	var bhop_after_first: float = player.bunny_hop_speed
	_check(
		player._bunny_hop_airborne and is_equal_approx(bhop_after_first - bhop_before, player.BUNNY_HOP_ACCELERATION),
		"Sprint jump enables bunnyhop airborne flag and increments bunny_hop_speed"
	)
	await _ticks(player, 65)
	# Holding sprint while grounded without pressing jump resets bunny_hop_speed to SPRINTING_SPEED
	await _ticks(player, 5)
	_check(
		is_equal_approx(player.bunny_hop_speed, player.SPRINTING_SPEED),
		"Sprinting on ground without jump resets bunny_hop_speed to SPRINTING_SPEED"
	)
	# Clamp at MAX_SPEED
	player.bunny_hop_speed = player.MAX_SPEED - 0.02
	player.jump_timer.stop()
	Input.action_press("jump")
	await _ticks(player, 1)
	Input.action_release("jump")
	_check(
		is_equal_approx(player.bunny_hop_speed, player.MAX_SPEED),
		"Bunnyhop acceleration clamps at MAX_SPEED"
	)
	Input.action_release("sprint")
	Input.action_release("forward")
	await _reset(player, Vector3(0, 0.82, 0))

	# 5. ADS headbob damping
	player.eyes.position = Vector3.ZERO
	player.wiggle_index = 1.2
	player.wiggle_current_intensity = 0.05
	pm.call(&"UpdateHeadbob", DELTA, Vector2.UP, false)
	var hipfire_bob: float = player.eyes.position.length()
	player.eyes.position = Vector3.ZERO
	pm.call(&"UpdateHeadbob", DELTA, Vector2.UP, true)
	var ads_bob: float = player.eyes.position.length()
	_check(
		hipfire_bob > 0.001 and ads_bob < hipfire_bob and is_equal_approx(ads_bob / hipfire_bob, player.ads_headbob_multiplier),
		"ADS headbob scales eyes offset by ads_headbob_multiplier"
	)
	player.eyes.position = Vector3.ZERO

	# 6. Landing contact interpolation, roll vs landing animation, and fall damage
	player.was_in_air = true
	player.last_velocity = Vector3(0, -5.0, 0)
	player.main_velocity = Vector3.ZERO
	player.is_crouching = false
	player.disable_roll_anim = false
	player.is_showing_ui = false
	player.animationPlayer.stop()
	var health: CogitoAttribute = player.player_attributes["health"]
	health.set_attribute(100, 100)
	pm.call(&"UpdateLandingContact")
	_check(
		is_equal_approx(player.LandingVolume, -20.0) and is_equal_approx(player.LandingPitch, 0.75),
		"Landing contact interpolates volume and pitch from impact speed"
	)
	_check(
		not player.was_in_air
		and health.value_current == 100 - player.fall_damage
		and player.animationPlayer.is_playing()
		and player.animationPlayer.current_animation == &"landing",
		"Moderate impact applies fall damage once and plays landing animation"
	)

	player.animationPlayer.stop()
	player.was_in_air = true
	player.last_velocity = Vector3(0, -player.roll_impact_speed - 0.5, 0)
	pm.call(&"UpdateLandingContact")
	_check(
		player.animationPlayer.is_playing() and player.animationPlayer.current_animation == &"roll",
		"Hard impact above roll_impact_speed plays roll animation"
	)

	player.animationPlayer.stop()
	player.disable_roll_anim = true
	player.was_in_air = true
	player.last_velocity = Vector3(0, -player.roll_impact_speed - 0.5, 0)
	pm.call(&"UpdateLandingContact")
	_check(
		player.animationPlayer.is_playing() and player.animationPlayer.current_animation == &"landing",
		"Disabled roll animation falls back to landing animation on hard impact"
	)
	player.disable_roll_anim = false
	player.animationPlayer.stop()

	# 7. Free-fall state when airborne below -free_fall_speed
	player.position = Vector3(0, 5.0, 0)
	await _ticks(player, 2)
	player.main_velocity = Vector3(0, -player.free_fall_speed - 0.5, 0)
	pm.call(&"UpdateFreeFallState")
	_check(player.is_free_falling and player.is_traversal_input_blocked(), "High downward velocity in air triggers free-fall state")
	await _reset(player, Vector3(0, 0.82, 0))
	pm.call(&"UpdateFreeFallState")
	_check(not player.is_free_falling, "Grounded state clears free-fall")

	# 8. External force & gravity override
	var pos_before_force := player.position
	player.apply_external_force(Vector3(12.0, 0.0, 0.0))
	_check(player.position.x > pos_before_force.x + 0.05, "apply_external_force displaces player cleanly")

	player.override_gravity(3.5, Vector3.UP)
	_check(
		is_equal_approx(player.gravity, 3.5) and player.gravity_vector.is_equal_approx(Vector3.UP),
		"override_gravity updates gravity magnitude and vector"
	)

	_finish(player, floor_body)


func _finish(player: Node, floor_body: Node) -> void:
	for action in ["forward", "sprint", "jump", "crouch"]:
		Input.action_release(action)
	if is_instance_valid(player):
		player.queue_free()
	if is_instance_valid(floor_body):
		floor_body.queue_free()
	print("Player movement check: " + JSON.stringify({
		"checks": _checks,
		"failures": _failures,
		"passed": _failures.is_empty(),
	}))
	if DisplayServer.get_name() == "headless":
		get_tree().quit(0 if _failures.is_empty() else 1)


func _ticks(player: CogitoPlayer, count: int) -> void:
	for _i in count:
		await get_tree().physics_frame
		player._physics_process(DELTA)


func _press_action_tick(player: CogitoPlayer, action: StringName) -> void:
	var ev := InputEventAction.new()
	ev.action = action
	ev.pressed = true
	ev.strength = 1.0
	Input.parse_input_event(ev)
	Input.flush_buffered_events()
	await _ticks(player, 1)
	var up := InputEventAction.new()
	up.action = action
	up.pressed = false
	up.strength = 0.0
	Input.parse_input_event(up)
	Input.flush_buffered_events()


func _reset(player: CogitoPlayer, pos: Vector3) -> void:
	player.position = pos
	player.main_velocity = Vector3.ZERO
	player.velocity = Vector3.ZERO
	player.direction = Vector3.ZERO
	player.head.position.y = 0.0
	player.eyes.position = Vector3.ZERO
	player.try_crouch = false
	player.is_crouching = false
	player.is_sprinting = false
	player.jumped_from_slide = false
	player.was_in_air = false
	player.sliding_timer.stop()
	player.current_speed = player.WALKING_SPEED
	await _ticks(player, 8)


func _add_box(box_name: String, center: Vector3, size: Vector3) -> StaticBody3D:
	var body := StaticBody3D.new()
	body.name = box_name
	body.position = center
	var shape := BoxShape3D.new()
	shape.size = size
	var collision := CollisionShape3D.new()
	collision.shape = shape
	body.add_child(collision)
	add_child(body)
	return body


func _check(condition: bool, label: String) -> void:
	_checks += 1
	if not condition:
		_failures.append(label)
