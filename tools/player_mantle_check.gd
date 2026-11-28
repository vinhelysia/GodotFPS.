extends Node3D

@onready var _player: CogitoPlayer = $Player
@onready var _stamina := _player.stamina_attribute as CogitoStaminaAttribute

var _checks := 0
var _failures: Array[String] = []


func _ready() -> void:
	_run.call_deferred()


func _run() -> void:
	# Use the live player, normal Input events, and real physics shapes.
	# Disable stamina regeneration so the test can measure each charge.
	_stamina.set_process(false)
	_add_box(Vector3(10, -0.5, 0), Vector3(32, 1, 12))
	for lane in [0.0, 10.0, 20.0]:
		_add_box(Vector3(lane, 0.5, -1.5), Vector3(2, 1, 2))
	_add_box(Vector3(10, 2.2, -1.2), Vector3(2, 0.2, 2))

	await _reset_player(0.0)
	_check(_player.is_on_floor(), "Player starts grounded before the ledge")
	var starting_stamina := _stamina.value_current
	await _press_mantle_input()
	_check(_player.is_ledge_climbing(), "Forward and jump start mantling an open ledge")
	await _wait_physics_frames(60)
	_check(not _player.is_ledge_climbing() and _player.is_on_floor()
		and _player.global_position.y > 1.7 and _player.global_position.z < -0.6,
		"Player finishes on the ledge")
	_check(is_equal_approx(starting_stamina - _stamina.value_current, _stamina.jump_exhaustion),
		"Completing the mantle charges stamina once")

	await _reset_player(10.0)
	await _press_mantle_input()
	_check(not _player.is_ledge_climbing(), "Low headroom rejects a mantle")

	await _reset_player(20.0)
	starting_stamina = _stamina.value_current
	await _press_mantle_input()
	_check(_player.is_ledge_climbing(), "The interruption lane starts a mantle before it is blocked")
	_add_box(Vector3(20, 2.13, 0.12), Vector3(1.5, 0.2, 1.2))
	await _wait_physics_frames(12)
	_check(not _player.is_ledge_climbing() and _player.global_position.z > -0.35,
		"A collision added mid-mantle clears the route before the player crosses")
	_check(is_equal_approx(starting_stamina - _stamina.value_current, _stamina.jump_exhaustion),
		"An interrupted mantle also charges stamina once")

	print("Player mantle check: " + JSON.stringify({
		"checks": _checks,
		"failures": _failures,
		"passed": _failures.is_empty(),
	}))
	if DisplayServer.get_name() == "headless":
		get_tree().quit(0 if _failures.is_empty() else 1)


func _reset_player(lane: float) -> void:
	_player.global_position = Vector3(lane, 0.83, 0)
	_player.velocity = Vector3.ZERO
	_player.main_velocity = Vector3.ZERO
	_player.direction = Vector3.ZERO
	_player.jump_timer.stop()
	await _wait_physics_frames(12)


func _press_mantle_input() -> void:
	await get_tree().process_frame
	_send_action(&"forward", true)
	_send_action(&"jump", true)
	await _wait_physics_frames(2)
	_send_action(&"jump", false)
	_send_action(&"forward", false)


func _send_action(action: StringName, pressed: bool) -> void:
	var event := InputEventAction.new()
	event.action = action
	event.pressed = pressed
	event.strength = 1.0 if pressed else 0.0
	Input.parse_input_event(event)
	Input.flush_buffered_events()


func _wait_physics_frames(count: int) -> void:
	for frame in count:
		await get_tree().physics_frame


func _add_box(center: Vector3, size: Vector3) -> void:
	var body := StaticBody3D.new()
	body.position = center
	var shape := BoxShape3D.new()
	shape.size = size
	var collision := CollisionShape3D.new()
	collision.shape = shape
	body.add_child(collision)
	add_child(body)


func _check(passed: bool, description: String) -> void:
	_checks += 1
	if not passed:
		_failures.append(description)
