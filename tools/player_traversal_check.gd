extends Node3D

const PLAYER_SCENE := preload("res://Scene/Player/cogito_player.tscn")
const STAIRS_SCRIPT_PATH := "res://Scripts/Player/PlayerStairStep.cs"
const LADDER_SCRIPT_PATH := "res://Scripts/Player/PlayerLadder.cs"
const SEAT_SCRIPT_PATH := "res://Scripts/Player/PlayerSeat.cs"
const DELTA := 1.0 / 60.0

var _checks := 0
var _failures: Array[String] = []


func _ready() -> void:
	_run.call_deferred()


func _run() -> void:
	var floor_body := _add_box("Floor", Vector3(0, -0.5, 0), Vector3(80, 1, 80))
	for step in 4:
		_add_box("Stair%d" % step, Vector3(0, (step + 1) * 0.1, -2.0 - step), Vector3(4, (step + 1) * 0.2, 1))
	_add_box("TallWall", Vector3(8, 0.4, -2.0), Vector3(2, 0.8, 1))

	var player := PLAYER_SCENE.instantiate() as CogitoPlayer
	player.position = Vector3(0, 0.82, 0)
	add_child(player)
	player.set_physics_process(false)
	player.set_process_input(false)
	player.player_interaction_component.set_process_input(false)
	player.is_movement_paused = false
	player.is_dead = false
	if player.stamina_attribute:
		player.stamina_attribute.set_process(false)
	CogitoSceneManager._current_scene_root_node = self
	await _ticks(player, 6)

	# 1. Production player loads PlayerStairStep.cs, PlayerLadder.cs, and PlayerSeat.cs
	var stairs := player.get_node_or_null("PlayerStairStep")
	var ladder := player.get_node_or_null("PlayerLadder")
	var seat_comp := player.get_node_or_null("PlayerSeat")
	var stairs_path := (stairs.get_script() as Script).resource_path if stairs and stairs.get_script() else ""
	var ladder_path := (ladder.get_script() as Script).resource_path if ladder and ladder.get_script() else ""
	var seat_path := (seat_comp.get_script() as Script).resource_path if seat_comp and seat_comp.get_script() else ""
	_check(
		stairs_path == STAIRS_SCRIPT_PATH and ladder_path == LADDER_SCRIPT_PATH and seat_path == SEAT_SCRIPT_PATH,
		"Production player loads PlayerStairStep.cs, PlayerLadder.cs, and PlayerSeat.cs"
	)
	if stairs_path != STAIRS_SCRIPT_PATH or ladder_path != LADDER_SCRIPT_PATH or seat_path != SEAT_SCRIPT_PATH:
		_finish(player, floor_body)
		return

	# 2. Property forwarding to single C# owners
	player.head_offset = Vector3(0, 0.25, 0)
	player.on_ladder = true
	player.ladder_on_cooldown = true
	player.is_sitting = true
	player.currently_tweening = true
	player.sittable_look_marker = Vector3(1, 2, 3)
	player.sittable_look_angle = 95.0
	_check(
		stairs.get(&"HeadOffset").is_equal_approx(Vector3(0, 0.25, 0))
		and bool(ladder.get(&"OnLadder"))
		and bool(ladder.get(&"LadderOnCooldown"))
		and bool(seat_comp.get(&"IsSitting"))
		and bool(seat_comp.get(&"CurrentlyTweening"))
		and seat_comp.get(&"SittableLookMarker").is_equal_approx(Vector3(1, 2, 3))
		and is_equal_approx(float(seat_comp.get(&"SittableLookAngle")), 95.0),
		"Writing traversal properties on CogitoPlayer updates C# components"
	)
	player.head_offset = Vector3.ZERO
	player.on_ladder = false
	player.ladder_on_cooldown = false
	player.is_sitting = false
	player.currently_tweening = false
	player.sittable_look_marker = Vector3.ZERO
	player.sittable_look_angle = 0.0

	# 3. Stairs climb up, climb down, and reject walls taller than STEP_HEIGHT_DEFAULT
	await _reset(player, Vector3(0, 0.82, 0))
	Input.action_press("forward")
	await _ticks(player, 70)
	Input.action_release("forward")
	_check(player.position.z < -3.0 and player.position.y > 1.0, "Stair step climbs authored steps")
	var top_y := player.position.y
	Input.action_press("back")
	await _ticks(80_0 / 1000 if false else player, 80)
	Input.action_release("back")
	_check(player.position.z > -1.0 and player.position.y < top_y - 0.4 and player.is_on_floor(), "Stair step descends back to floor")

	await _reset(player, Vector3(8, 0.82, 0))
	Input.action_press("forward")
	await _ticks(player, 40)
	Input.action_release("forward")
	_check(player.position.y < 1.1 and player.position.z > -1.8, "Stair step does not climb walls above STEP_HEIGHT_DEFAULT")

	# 4. Ladder entry intent, climb, look-down inversion, sprint boost, and floor exit
	var ladder_body := StaticBody3D.new()
	ladder_body.collision_layer = 0
	var ladder_shape := CollisionShape3D.new()
	ladder_shape.shape = BoxShape3D.new()
	ladder_body.add_child(ladder_shape)
	ladder_body.position = Vector3(16, 2.0, -5.0)
	add_child(ladder_body)

	await _reset(player, Vector3(16, 1.5, -5.0))
	player.enter_ladder(ladder_shape, Vector3.FORWARD)
	_check(not player.on_ladder, "Ladder entry rejects player looking away from ladder direction")

	player.enter_ladder(ladder_shape, Vector3.BACK)
	_check(player.on_ladder and player.ladder_on_cooldown, "Aligned ladder entry sets on_ladder and cooldown")
	var climb_start := player.position.y
	Input.action_press("forward")
	await _ticks(player, 20)
	Input.action_release("forward")
	var walk_climb_gain := player.position.y - climb_start
	_check(walk_climb_gain > 0.3, "Ladder climbs upward on forward input")

	var sprint_start := player.position.y
	player.CAN_SPRINT_ON_LADDER = true
	Input.action_press("forward")
	Input.action_press("sprint")
	await _ticks(player, 20)
	Input.action_release("sprint")
	Input.action_release("forward")
	var sprint_climb_gain := player.position.y - sprint_start
	_check(sprint_climb_gain > walk_climb_gain * 1.25, "Ladder sprint climbs faster than walk speed")
	player.CAN_SPRINT_ON_LADDER = false

	# Looking straight down inverts ladder vertical direction: back moves up, forward moves down
	player.head.rotation.x = deg_to_rad(-80.0)
	var look_down_start := player.position.y
	Input.action_press("forward")
	await _ticks(player, 15)
	Input.action_release("forward")
	_check(player.position.y < look_down_start - 0.1, "Looking down on ladder descends on forward input")

	player.head.rotation.x = 0.0
	player.ladder_on_cooldown = false
	player.position = Vector3(16, 0.9, -5.0)
	Input.action_press("back")
	await _ticks(player, 15)
	Input.action_release("back")
	_check(not player.on_ladder, "Touching floor after ladder cooldown exits ladder")
	player.on_ladder = false
	player.ladder_on_cooldown = false

	# 5. Seats: ORIGINAL round-trip + save/load, TRANSFORM exit, DISPLACEMENT exit, seat move, and eject_on_fall
	await _reset(player, Vector3(25, 0.82, 10))
	var seat_a := _make_seat("SeatA", Vector3(25, 0.5, 12), Vector3(25, 1.0, 12), Vector3(25, 1.0, 8), Vector3(27, 0.82, 10))
	seat_a.placement_on_leave = CogitoSittable.PlacementOnLeave.ORIGINAL
	var start_pos := player.position
	seat_a.interact(player.player_interaction_component)
	await get_tree().create_timer(0.18).timeout
	player.set_physics_process(false)
	_check(player.is_sitting and seat_a.is_occupied and player.standing_collision_shape.disabled, "Player enters ORIGINAL seat and disables standing collider")

	var pstate := CogitoPlayerState.new()
	pstate.save_sitting_state(player)
	var pstate2 := CogitoPlayerState.new()
	pstate2.is_sitting = pstate.is_sitting
	pstate2.sittable_look_marker = pstate.sittable_look_marker
	pstate2.sittable_look_angle = pstate.sittable_look_angle
	pstate2.original_position = pstate.original_position
	pstate2.displacement_position = pstate.displacement_position
	pstate2.original_neck_basis = pstate.original_neck_basis
	pstate2.currently_tweening = pstate.currently_tweening
	pstate2.current_sittable_path = pstate.current_sittable_path
	pstate2.load_sitting_state(player)
	_check(player.is_sitting and CogitoSceneManager._current_sittable_node == seat_a, "Sitting state saves and restores through CogitoPlayerState")

	# Seat-to-seat transfer keeps original_position from first sit
	var seat_b := _make_seat("SeatB", Vector3(28, 0.5, 12), Vector3(28, 1.0, 12), Vector3(28, 1.0, 8), Vector3(29, 0.82, 12))
	seat_b.placement_on_leave = CogitoSittable.PlacementOnLeave.TRANSFORM
	seat_b.interact(player.player_interaction_component)
	await get_tree().create_timer(0.18).timeout
	player.set_physics_process(false)
	_check(
		player.is_sitting and seat_b.is_occupied and not seat_a.is_occupied
		and player.original_position.origin.is_equal_approx(start_pos),
		"Seat-to-seat move transfers active seat while preserving original_position"
	)

	# Stand up from SeatB using PlacementOnLeave.TRANSFORM -> Leave marker at (29, 0.82, 12)
	seat_b.interact(player.player_interaction_component)
	await get_tree().create_timer(0.18).timeout
	player.set_physics_process(false)
	_check(
		not player.is_sitting and not seat_b.is_occupied and not player.standing_collision_shape.disabled
		and player.global_position.distance_to(Vector3(29, 0.82, 12)) < 0.15,
		"TRANSFORM leave places player at Leave marker and restores collider"
	)

	# PlacementOnLeave.DISPLACEMENT follows moved seat
	await _reset(player, Vector3(32, 0.82, 10))
	var seat_c := _make_seat("SeatC", Vector3(32, 0.5, 12), Vector3(32, 1.0, 12), Vector3(32, 1.0, 8), Vector3(32, 0.82, 10))
	seat_c.placement_on_leave = CogitoSittable.PlacementOnLeave.DISPLACEMENT
	seat_c.interact(player.player_interaction_component)
	await get_tree().create_timer(0.18).timeout
	player.set_physics_process(false)
	seat_c.global_position += Vector3(2.0, 0.0, 0.0)
	seat_c.interact(player.player_interaction_component)
	await get_tree().create_timer(0.18).timeout
	player.set_physics_process(false)
	_check(
		not player.is_sitting and player.global_position.distance_to(Vector3(34, 0.82, 10)) < 0.15,
		"DISPLACEMENT leave tracks shifted seat origin"
	)

	# Ejection when tilted beyond eject_angle
	await _reset(player, Vector3(36, 0.82, 10))
	var seat_eject := _make_seat("SeatEject", Vector3(36, 0.5, 12), Vector3(36, 1.0, 12), Vector3(36, 1.0, 8), Vector3(36, 0.82, 10))
	seat_eject.eject_on_fall = true
	seat_eject.eject_angle = 30.0
	seat_eject.interact(player.player_interaction_component)
	await get_tree().create_timer(0.18).timeout
	player.set_physics_process(false)
	seat_eject.rotation_degrees.z = 50.0
	await _ticks(player, 2)
	await get_tree().create_timer(0.18).timeout
	player.set_physics_process(false)
	_check(
		player.is_ejected and not player.is_sitting and not seat_eject.is_occupied,
		"Tilted seat past eject_angle triggers ejection and stands player up"
	)

	CogitoSceneManager._current_sittable_node = null
	_finish(player, floor_body)


func _make_seat(seat_name: String, seat_pos: Vector3, sit_world: Vector3, look_world: Vector3, leave_world: Vector3) -> CogitoSittable:
	var seat := CogitoSittable.new()
	seat.name = seat_name
	seat.position = seat_pos
	seat.disable_carry = false
	seat.sit_marker_displacement = 0.0
	seat.tween_duration = 0.05
	seat.rotation_tween_duration = 0.05
	seat.interact_cooldown_duration = 0.0
	seat.sit_position_node_path = NodePath("Sit")
	seat.look_marker_node_path = NodePath("Look")
	seat.leave_node_path = NodePath("Leave")
	seat.animation_player_node_path = NodePath("AnimationPlayer")

	var audio := AudioStreamPlayer3D.new()
	audio.name = "AudioStreamPlayer3D"
	seat.add_child(audio)

	var basic: Node = load("res://Scene/Components/Interactions/BasicInteraction.tscn").instantiate()
	basic.name = "BasicInteraction"
	seat.add_child(basic)

	var sit := Marker3D.new()
	sit.name = "Sit"
	sit.position = sit_world - seat_pos
	seat.add_child(sit)

	var look := Marker3D.new()
	look.name = "Look"
	look.position = look_world - seat_pos
	seat.add_child(look)

	var leave := Marker3D.new()
	leave.name = "Leave"
	leave.position = leave_world - seat_pos
	seat.add_child(leave)

	var anim := AnimationPlayer.new()
	anim.name = "AnimationPlayer"
	seat.add_child(anim)

	add_child(seat)
	seat.animation_player = null
	return seat


func _finish(player: Node, floor_body: Node) -> void:
	for action in ["forward", "back", "sprint", "jump", "crouch", "free_look"]:
		Input.action_release(action)
	if is_instance_valid(player):
		player.queue_free()
	if is_instance_valid(floor_body):
		floor_body.queue_free()
	print("Player traversal check: " + JSON.stringify({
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


func _reset(player: CogitoPlayer, pos: Vector3) -> void:
	player.position = pos
	player.main_velocity = Vector3.ZERO
	player.velocity = Vector3.ZERO
	player.direction = Vector3.ZERO
	player.head.position = Vector3.ZERO
	player.body.rotation = Vector3.ZERO
	player.neck.rotation = Vector3.ZERO
	player.head.rotation = Vector3.ZERO
	player.eyes.rotation = Vector3.ZERO
	player.try_crouch = false
	player.is_crouching = false
	player.is_sprinting = false
	player.jumped_from_slide = false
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
