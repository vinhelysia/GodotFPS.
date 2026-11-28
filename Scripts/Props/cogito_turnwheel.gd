extends CogitoButton

signal turned(is_open: bool)

@export var wheel: Node3D
@export var rotation_axis: Vector3 = Vector3.RIGHT
@export var turn_degrees: float = 120.0
@export var open_prompt: String = "Open valve"
@export var close_prompt: String = "Close valve"

var has_been_turned := false
var _rest_basis: Basis


func _ready() -> void:
	super._ready()
	if wheel != null:
		_rest_basis = wheel.basis
	for interaction in interaction_nodes:
		if interaction is HoldInteraction:
			interaction.is_being_held.connect(_preview_turn.bind(interaction))
			interaction.holding_stopped.connect(_finish_preview)
	set_state()


func _preview_turn(remaining: float, interaction: HoldInteraction) -> void:
	var progress := 1.0 - clampf(remaining / maxf(interaction.hold_time, 0.01), 0.0, 1.0)
	_set_rotation(1.0 - progress if has_been_turned else progress)


func _finish_preview() -> void:
	_set_rotation(float(has_been_turned))


func interact(_interactor: PlayerInteractionComponent) -> void:
	has_been_turned = not has_been_turned
	set_state()
	turned.emit(has_been_turned)


func _set_rotation(progress: float) -> void:
	if wheel != null and not rotation_axis.is_zero_approx():
		wheel.basis = _rest_basis * Basis(rotation_axis.normalized(), deg_to_rad(turn_degrees) * progress)


func set_state() -> void:
	_finish_preview()
	interaction_text = close_prompt if has_been_turned else open_prompt
	object_state_updated.emit(interaction_text)


func save() -> Dictionary:
	var state := super.save() as Dictionary
	state.erase("has_been_used")
	state["has_been_turned"] = has_been_turned
	return state
