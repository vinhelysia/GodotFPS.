extends Control

signal finished(result: Result)
enum Result { UNLOCKED, BROKEN, CANCELLED }

@export_range(2.0, 25.0, 0.5) var tolerance: float = 7.0

var _sweet_spot: float
var _finished := false
@onready var _angle: HSlider = %Angle
@onready var _feedback: ProgressBar = %Feedback


func _ready() -> void:
	_sweet_spot = randf_range(12.0, 88.0)
	_angle.value_changed.connect(_update_feedback)
	%TryButton.pressed.connect(_try_lock)
	%CancelButton.pressed.connect(cancel)
	_update_feedback(_angle.value)
	_angle.grab_focus.call_deferred()
	InputRouter.Push(_route_input, Callable())


func _exit_tree() -> void:
	InputRouter.Remove(_route_input)


func _route_input(event: InputEvent) -> void:
	if event.is_action_pressed("menu") or event.is_action_pressed("ui_cancel"):
		get_viewport().set_input_as_handled()
		cancel()
	elif event.is_action_pressed("ui_accept") and _angle.has_focus():
		get_viewport().set_input_as_handled()
		_try_lock()


func _update_feedback(value: float) -> void:
	_feedback.value = 100.0 - clampf(absf(value - _sweet_spot) * 2.5, 0.0, 100.0)


func _try_lock() -> void:
	_finish(Result.UNLOCKED if absf(_angle.value - _sweet_spot) <= tolerance else Result.BROKEN)


func cancel() -> void:
	_finish(Result.CANCELLED)


func _finish(result: Result) -> void:
	if _finished:
		return
	_finished = true
	InputRouter.Remove(_route_input)
	hide()
	finished.emit(result)
