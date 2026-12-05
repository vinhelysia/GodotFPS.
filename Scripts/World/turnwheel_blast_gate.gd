extends Node3D
class_name TurnwheelBlastGate
## Raises and lowers an armored AnimatableBody3D shutter driven by a CogitoTurnwheel HoldInteraction,
## emitting an acoustic event on SoundEvents so nearby AI hear the mechanical gate cycling.

signal gate_state_changed(is_open: bool)

@export var turnwheel: Node3D
@export var gate_body: AnimatableBody3D
@export var open_offset: Vector3 = Vector3(0.0, 2.32, 0.0)
@export_range(0.1, 5.0, 0.05) var move_duration: float = 1.25
@export var gate_sound: AudioStream
@export_range(10.0, 200.0, 5.0) var sound_event_loudness: float = 75.0

var is_open: bool = false
var _closed_pos: Vector3
var _tween: Tween


func _ready() -> void:
	if gate_body != null:
		_closed_pos = gate_body.position
	if turnwheel != null and turnwheel.has_signal("turned"):
		if not turnwheel.is_connected("turned", _on_wheel_turned):
			turnwheel.connect("turned", _on_wheel_turned)


func _on_wheel_turned(opened: bool) -> void:
	set_gate_open(opened, false)


func set_gate_open(open_now: bool, immediate: bool = false) -> void:
	is_open = open_now
	if gate_body == null:
		gate_state_changed.emit(is_open)
		return

	var target_pos := _closed_pos + open_offset if is_open else _closed_pos
	if _tween != null and _tween.is_valid():
		_tween.kill()

	if immediate or move_duration <= 0.05:
		gate_body.position = target_pos
	else:
		_tween = create_tween()
		_tween.set_process_mode(Tween.TWEEN_PROCESS_PHYSICS)
		_tween.set_trans(Tween.TRANS_SINE)
		_tween.set_ease(Tween.EASE_IN_OUT)
		_tween.tween_property(gate_body, "position", target_pos, move_duration)

	var asp := get_node_or_null("AudioStreamPlayer3D") as AudioStreamPlayer3D
	if asp != null and gate_sound != null:
		asp.stream = gate_sound
		asp.play()

	var se := get_node_or_null("/root/SoundEvents")
	if se != null:
		se.sound_emitted.emit(global_position, sound_event_loudness, &"mechanism", self)

	gate_state_changed.emit(is_open)
