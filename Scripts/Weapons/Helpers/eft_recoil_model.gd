class_name EftRecoilModel
extends RefCounted
## Native shot dynamics, fixed project clock and interpolated render pose.

const WEAPON_AXES := Basis(Vector3.RIGHT, Vector3.BACK, Vector3.UP)
const CAMERA_SHAKE_LIMIT_DEGREES := Vector3(0.70, 0.30, 0.25)
const CAMERA_SHAKE_REST_THRESHOLD_SQUARED := 0.01 * 0.01
var profile: EftRecoilProfile
var rotation := EftRotationRecoilProcess.new()
var position := EftRecoilProcess.new()
var camera := EftRecoilProcess.new()
var rng := RandomNumberGenerator.new()
var shot_count := 0
var _accumulator := 0.0
var _previous_rotation := Vector3.ZERO
var _previous_position := Vector3.ZERO
var _previous_camera := Vector3.ZERO
var _camera_shake: EftRecoilProcess
var _previous_camera_shake := Vector3.ZERO


func _init(settings: EftRecoilProfile) -> void:
	assert(settings != null and settings.is_valid(), "Native recoil requires valid coefficients")
	profile = settings
	rng.randomize()
	rotation.profile = profile
	rotation.rng = rng
	for pair: Array in [[rotation, profile.hand_rotation], [position, profile.hand_position], [camera, profile.camera_rotation]]:
		var process: EftRecoilProcess = pair[0]
		var coefficients: Vector3 = pair[1]
		process.return_speed = coefficients.x
		process.damping = coefficients.y
		process.intensity = coefficients.z
	rotation.reset()


func fire(is_aiming: bool, attachment_multiplier: float) -> void:
	if not is_finite(attachment_multiplier) or attachment_multiplier < 0.0:
		return
	shot_count += 1
	if shot_count == profile.stable_shot and not rotation.stable:
		rotation.stable_current = rotation.current
		rotation.stable = true
	rotation.shot_multiplier = 1.0
	if profile.progress_power and shot_count >= profile.progress_power_shot:
		rotation.shot_multiplier = float(clampi(shot_count, 1, profile.stable_shot)) / profile.stable_shot
	var up_range := profile.rotation_strength
	var back_range := profile.position_strength
	var angle_range := profile.angle_degrees
	for group: EftRecoilShotGroup in profile.shot_groups:
		if group != null and group.start_shot <= shot_count and shot_count <= group.end_shot:
			up_range += group.rotation_strength
			back_range += group.position_strength
			angle_range += group.angle_degrees
	var strength := attachment_multiplier * (profile.ads_multiplier if is_aiming else 1.0)
	var up := rng.randf_range(up_range.x, up_range.y) * strength
	var back := rng.randf_range(back_range.x, back_range.y) * strength
	if rotation.stable:
		rotation.current_angle = clampf(rotation.current_angle + profile.stable_angle_step,
			profile.stable_angle_range.x, profile.stable_angle_range.y)
		angle_range += Vector2(-rotation.current_angle, rotation.current_angle)
	var angle := deg_to_rad(rng.randf_range(angle_range.x, angle_range.y))
	var direction := Vector3(-sin(angle) * up, cos(angle) * up, back) * position.intensity
	# RecoilShotVal native routing: rotation X/Z, translation Y, camera X/Y.
	rotation.add_acceleration(0, direction.x * 0.15)
	rotation.add_acceleration(2, direction.y * 0.15)
	position.add_acceleration(1, direction.z * 0.0007)
	var camera_force := Vector2(direction.x, direction.y) * profile.camera_multipliers
	camera.add_acceleration(0, camera_force.x)
	camera.add_acceleration(1, camera_force.y)
	if profile.camera_shake_gain > 0.0:
		if _camera_shake == null:
			_camera_shake = EftRecoilProcess.new()
			_camera_shake.return_speed = 0.24
			_camera_shake.damping = 0.62
		var shake_force := Vector3(-camera_force.x, camera_force.y, 0.65 * camera_force.y) * profile.camera_shake_gain
		for axis in 3:
			_camera_shake.add_acceleration(axis, shake_force[axis])


func advance(delta: float, auto_firing: bool) -> void:
	if not is_finite(delta) or delta <= 0.0:
		return
	rotation.set_auto_fire(auto_firing)
	if not auto_firing:
		shot_count = 0
	# Native coefficients are per update; a fixed project clock avoids render-FPS drift.
	_accumulator += minf(delta, 1.0)
	var step := 1.0 / profile.simulation_hz
	while _accumulator + 1e-9 >= step:
		_previous_rotation = rotation.current
		_previous_position = position.current
		_previous_camera = camera.current
		position.step(step)
		camera.step(step)
		rotation.step(step)
		if _camera_shake != null:
			_advance_camera_shake(step)
		_accumulator -= step


func _advance_camera_shake(step: float) -> void:
	_previous_camera_shake = _camera_shake.current
	if not _camera_shake.needs_update and _camera_shake.current == Vector3.ZERO \
			and _camera_shake.velocity == Vector3.ZERO:
		return
	_camera_shake.step(step)
	var limits := CAMERA_SHAKE_LIMIT_DEGREES
	_camera_shake.current = _camera_shake.current.clamp(-limits, limits)
	for axis in 3:
		var angle := _camera_shake.current[axis]
		if absf(angle) >= limits[axis] and angle * _camera_shake.velocity[axis] > 0.0:
			_camera_shake.velocity[axis] = 0.0
	if _camera_shake.current.length_squared() < CAMERA_SHAKE_REST_THRESHOLD_SQUARED \
			and _camera_shake.velocity.length_squared() < CAMERA_SHAKE_REST_THRESHOLD_SQUARED:
		_camera_shake.reset()


func get_position(interpolated: bool = false) -> Vector3:
	var value := _previous_position.lerp(position.current, _render_fraction()) if interpolated else position.current
	return WEAPON_AXES * value


func get_rotation_basis(interpolated: bool = false) -> Basis:
	var native_basis := Basis.from_euler(rotation.current * (PI / 180.0), EULER_ORDER_YXZ)
	if interpolated:
		var previous := Basis.from_euler(_previous_rotation * (PI / 180.0), EULER_ORDER_YXZ)
		native_basis = previous.slerp(native_basis, _render_fraction())
	return WEAPON_AXES * native_basis * WEAPON_AXES.transposed()


func get_camera_rotation(interpolated: bool = false) -> Vector3:
	# The existing player owns gameplay pitch/yaw; preserve mouse compensation there.
	var value := _previous_camera.lerp(camera.current, _render_fraction()) if interpolated else camera.current
	return Vector3(-value.x, value.y, -value.z) * (PI / 180.0)


func get_camera_shake_rotation(interpolated: bool = true) -> Vector3:
	if _camera_shake == null:
		return Vector3.ZERO
	var current := _camera_shake.current
	return (_previous_camera_shake.lerp(current, _render_fraction()) if interpolated else current) * (PI / 180.0)


func reset_camera_shake() -> void:
	if _camera_shake != null:
		_camera_shake.reset()
	_previous_camera_shake = Vector3.ZERO


func accept_camera_pitch(pitch: float) -> void:
	# Shift both samples so interpolation cannot reintroduce pitch blocked by the player.
	var correction := -rad_to_deg(pitch - get_camera_rotation(true).x)
	camera.current.x += correction
	_previous_camera.x += correction
	camera.velocity.x = 0.0


func _render_fraction() -> float:
	# shortcut: one tick of presentation latency; revisit when EFT's full pose clock is recovered.
	return clampf(_accumulator * profile.simulation_hz, 0.0, 1.0)


func reset() -> void:
	rotation.reset()
	position.reset()
	camera.reset()
	reset_camera_shake()
	shot_count = 0
	_accumulator = 0.0
	_previous_rotation = Vector3.ZERO
	_previous_position = Vector3.ZERO
	_previous_camera = Vector3.ZERO
