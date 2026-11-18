class_name EftRotationRecoilProcess
extends EftRecoilProcess
## Unmounted NewRotationRecoilProcess: 0x180f089f0 and 0x180f09450.

var profile: EftRecoilProfile
var rng: RandomNumberGenerator
var stable := false
var auto_fire := false
var shot_multiplier := 1.0
var current_angle := 0.0
var previous_current := Vector3.ZERO
var stable_current := Vector3.ZERO
var next_current := Vector3.ZERO
var curve_time := 0.0
var auto_fire_speed := 0.0
var after_position := Vector2.ZERO
var offset_lerp := 0.0
var return_impulse := 0.01
var return_start_x := 0.01
var return_trajectory := false
var return_side := 0


func add_acceleration(axis: int, amount: float) -> void:
	if axis < 0 or axis > 2 or not is_finite(amount):
		return
	if stable:
		velocity = Vector3.ZERO
	return_trajectory = true
	super.add_acceleration(axis, amount * profile.category_multiplier * shot_multiplier)


func set_auto_fire(enabled: bool) -> void:
	if auto_fire and not enabled:
		curve_time = minf(curve_time, current.length_squared())
	auto_fire = enabled
	if not enabled:
		stable = false
		current_angle = 0.0


func step(delta: float) -> void:
	if needs_update:
		velocity += force * intensity
		force = Vector3.ZERO
		curve_time = minf(curve_time, current.length_squared())
		if stable:
			var distance := rng.randf_range(profile.next_point_distance.x, profile.next_point_distance.y)
			next_current = stable_current + velocity * distance
			var direction := next_current - current
			if direction.length() > profile.next_point_distance_limit:
				# Native code scales the direction; it does not normalize it first.
				next_current = current + direction * profile.next_point_distance_limit
	if not auto_fire:
		var curve_value := profile.return_speed_curve.sample(curve_time) if profile.return_speed_curve else 0.008
		auto_fire_speed = return_speed * curve_value
	if needs_update and auto_fire and not stable:
		auto_fire_speed *= shot_multiplier
	velocity *= damping
	curve_time += delta
	if stable:
		current = current.lerp(next_current, profile.next_point_lerp)
	else:
		velocity -= current * auto_fire_speed
		current += velocity
	_apply_return_trajectory()
	if not auto_fire and return_start_x != 0.0:
		var value := clampf(current.x, return_start_x, -0.01)
		offset_lerp = clampf(1.0 - absf(value / return_start_x), 0.01, 1.0) * 0.01
		current.x = lerpf(current.x, after_position.x, offset_lerp)
		current.z = lerpf(current.z, after_position.y, offset_lerp)
	previous_current = current
	needs_update = false


func _apply_return_trajectory() -> void:
	var sign_value := 1.0 if return_side == 1 else -1.0
	if previous_current.x > current.x and return_trajectory:
		after_position.x = rng.randf_range(profile.after_recoil_vertical.x, profile.after_recoil_vertical.y)
		if return_side == 1:
			after_position.y = rng.randf_range(current.z, profile.after_recoil_horizontal.y)
		elif return_side == 0:
			after_position.y = rng.randf_range(profile.after_recoil_horizontal.x, current.z)
		return_start_x = current.x
		return_impulse = absf(current.x * return_speed) * profile.return_trajectory_offset
		return_side = 1 if current.z > 0.0 or (current.z == 0.0 and rng.randf_range(-1.0, 1.0) >= 0.0) else 0
	elif not auto_fire and return_trajectory:
		return_impulse *= profile.return_trajectory_damping
		if return_impulse >= 0.001:
			velocity.z += return_impulse * sign_value
		elif profile.reset_after_shot:
			reset()
		else:
			return_trajectory = false


func reset() -> void:
	super.reset()
	offset = Vector3.ZERO
	previous_current = Vector3.ZERO
	stable_current = Vector3.ZERO
	next_current = Vector3.ZERO
	curve_time = 0.0
	auto_fire_speed = 0.0
	after_position = Vector2.ZERO
	offset_lerp = 0.0
	return_trajectory = false
	return_impulse = 0.01
	return_start_x = 0.01
	stable = false
	auto_fire = false
	current_angle = 0.0
