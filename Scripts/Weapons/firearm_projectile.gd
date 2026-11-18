extends RigidBody3D
class_name FirearmProjectile
## Finite-speed firearm round. Ray sweeps own collision; the body is only the scene root.

@export_range(0.0, 30.0, 0.01) var gravity_acceleration: float = 9.81
## Quadratic drag coefficient in 1/metres; designer tuning, not an extracted EFT BC.
## shortcut: constant drag coefficient; use measured drag curves when adding per-ammo ballistics.
@export_range(0.0, 0.02, 0.00001) var drag_per_meter: float = 0.0005
@export_range(0.1, 30.0, 0.1) var max_lifetime: float = 5.0

const MAX_STEP_SECONDS: float = 1.0 / 240.0

var flight_velocity: Vector3 = Vector3.ZERO
var _damage: float = 0.0
var _range: float = 0.0
var _distance_travelled: float = 0.0
var _age: float = 0.0
var _active: bool = false
var _attacker: WeakRef
var _query := PhysicsRayQueryParameters3D.new()
var _rust_stepper: RustBallisticStepper = RustBallisticStepper.new()


func _ready() -> void:
	# Avoid a second movement/collision authority in the rigid-body solver.
	freeze = true
	collision_layer = 0
	collision_mask = 0
	set_physics_process(false)


## Call after adding to the scene and setting the world-space muzzle position.
func launch(initial_velocity: Vector3, damage: float, shooter_rid: RID,
		shot_range: float, damage_mask: int) -> void:
	if not initial_velocity.is_finite() or not is_finite(initial_velocity.length()) or initial_velocity.is_zero_approx() \
			or not global_position.is_finite() \
			or not is_finite(damage) or damage < 0.0 \
			or not is_finite(shot_range) or shot_range <= 0.0 \
			or not is_finite(gravity_acceleration) or gravity_acceleration < 0.0 \
			or not is_finite(drag_per_meter) or drag_per_meter < 0.0 \
			or not is_finite(max_lifetime) or max_lifetime <= 0.0 \
			or damage_mask <= 0:
		push_warning("FirearmProjectile: invalid launch or flight settings.")
		_finish()
		return
	var shooter_id := PhysicsServer3D.body_get_object_instance_id(shooter_rid) if shooter_rid.is_valid() else 0
	var shooter := instance_from_id(shooter_id) if shooter_id != 0 else null
	_attacker = weakref(shooter) if is_instance_valid(shooter) else null
	flight_velocity = initial_velocity
	_damage = damage
	_range = shot_range
	_distance_travelled = 0.0
	_age = 0.0
	_query.collision_mask = damage_mask
	_query.hit_from_inside = true
	_query.exclude = [shooter_rid] if shooter_rid.is_valid() else []
	_active = true
	set_physics_process(true)


func _physics_process(delta: float) -> void:
	_advance_flight(delta)


func _advance_flight(delta: float) -> void:
	if not _active or not is_finite(delta) or delta <= 0.0:
		return
	var expires := delta >= max_lifetime - _age
	var remaining_time := minf(delta, max_lifetime - _age)
	var gravity := Vector3.DOWN * gravity_acceleration
	while remaining_time > 0.0 and _active:
		var step := minf(remaining_time, MAX_STEP_SECONDS)
		var previous_velocity := flight_velocity
		var displacement := Vector3.ZERO
		var distance := 0.0
		var remaining_range := _range - _distance_travelled
		if _rust_stepper != null:
			var sub := _rust_stepper.compute_substep(
				previous_velocity,
				gravity_acceleration,
				drag_per_meter,
				step,
				remaining_range
			)
			flight_velocity = sub["velocity"]
			displacement = sub["displacement"]
			distance = sub["distance"]
		else:
			# Split gravity around exact quadratic drag so drag cannot reverse velocity.
			var half_velocity := previous_velocity + gravity * (step * 0.5)
			flight_velocity = half_velocity / (1.0 + drag_per_meter * half_velocity.length() * step) \
					+ gravity * (step * 0.5)
			displacement = (previous_velocity + flight_velocity) * (step * 0.5)
			distance = displacement.length()
			if distance > remaining_range:
				displacement *= remaining_range / distance
				distance = remaining_range
		if distance > 0.0:
			_query.from = global_position
			_query.to = global_position + displacement
			var hit := get_world_3d().direct_space_state.intersect_ray(_query)
			if not hit.is_empty():
				global_position = hit.position
				_apply_damage(hit.collider, flight_velocity.normalized(), hit.position)
				_finish()
				return
			global_position += displacement
		_distance_travelled += distance
		_age += step
		remaining_time -= step
		if _distance_travelled >= _range or _age >= max_lifetime:
			_finish()
	if _active and expires:
		_finish()


func _apply_damage(collider: Node, direction: Vector3, hit_position: Vector3) -> void:
	if collider.has_method("receive_projectile_damage"):
		collider.receive_projectile_damage(_damage, direction, hit_position, _attacker.get_ref() if _attacker else null)
		return
	if collider.has_method("take_damage"):
		collider.take_damage(_damage)
		return
	for signal_info in collider.get_signal_list():
		if signal_info.name != &"damage_received":
			continue
		match signal_info.args.size():
			1: collider.emit_signal("damage_received", _damage)
			3: collider.emit_signal("damage_received", _damage, direction, hit_position)
		return


func _finish() -> void:
	_active = false
	set_physics_process(false)
	queue_free()
