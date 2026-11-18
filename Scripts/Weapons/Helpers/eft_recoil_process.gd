class_name EftRecoilProcess
extends RefCounted
## RecoilProcessBase equations recovered from EFT 1.3.0.1.48558 (0x180f0acc0).

var current := Vector3.ZERO
var velocity := Vector3.ZERO
var force := Vector3.ZERO
var return_speed := 0.08
var damping := 0.5
var intensity := 1.0
var offset := Vector3.ZERO
var use_offset := false
var needs_update := false
var _rust_solver: RustEftRecoilSolver = RustEftRecoilSolver.new()


func add_acceleration(axis: int, amount: float) -> void:
	if axis < 0 or axis > 2 or not is_finite(amount):
		return
	force[axis] += amount
	needs_update = true


func step(_delta: float) -> void:
	if _rust_solver != null:
		var stepped := _rust_solver.step_base(
			current,
			velocity,
			force,
			offset,
			return_speed,
			damping,
			intensity,
			use_offset,
			needs_update
		)
		current = stepped["current"]
		velocity = stepped["velocity"]
		force = Vector3.ZERO
		needs_update = false
		return
	if needs_update:
		velocity += force * intensity
		force = Vector3.ZERO
		needs_update = false
	var target := offset if use_offset else Vector3.ZERO
	velocity = (velocity - (current - target) * return_speed) * damping
	current += velocity


func reset() -> void:
	current = Vector3.ZERO
	velocity = Vector3.ZERO
	force = Vector3.ZERO
	needs_update = false
