## Accumulates procedural root recoil; mechanical fire-part tweens keep their own timing.
class_name ShootMotionController
extends RefCounted

var _owner: Node3D  # The weapon node (cogito_weapon)
var _fire_part_tween: Tween = null
var _shoot_state_tween: Tween = null
var is_active: bool = false
var position_spring := RecoilSpring.new()
var rotation_spring := RecoilSpring.new() # Radians, relative to the base pose.
var intensity_multiplier: float = 1.0
var native_model: EftRecoilModel = null
var base_position: Vector3:
	set(value):
		base_position = value
		_owner.position = value + _position_offset()
var base_rotation_degrees := Vector3.ZERO
var _has_recoil: bool = false

# Config (set from weapon exports via sync)
var hip_shot_position_offset: Vector3
var hip_shot_rotation_deg: Vector3
var ads_shot_position_offset: Vector3
var ads_shot_rotation_deg: Vector3
var shoot_kick_out_time: float
var shoot_return_time: float

# Fire part config
var fire_part: Node3D = null
var fire_part_rest_position: Vector3
var fire_part_position_offset: Vector3
var fire_part_out_time: float
var fire_part_return_time: float
var fire_part_locked: bool = false

signal shoot_visual_finished


func _init(owner: Node3D) -> void:
	_owner = owner
	base_position = owner.position
	base_rotation_degrees = owner.rotation_degrees


func play(_rest_position: Vector3, rest_rotation: Vector3, is_aiming: bool) -> void:
	if not _has_recoil:
		base_position = _owner.position
		base_rotation_degrees = _owner.rotation_degrees if native_model else rest_rotation
	_has_recoil = true
	is_active = true
	var pos_offset := ads_shot_position_offset if is_aiming else hip_shot_position_offset
	var rot_offset := ads_shot_rotation_deg if is_aiming else hip_shot_rotation_deg
	if native_model == null:
		position_spring.kick(pos_offset * intensity_multiplier, _response_rate(), _return_rate())
		rotation_spring.kick(rot_offset * (PI / 180.0) * intensity_multiplier, _response_rate(), _return_rate())

	if _fire_part_tween:
		_fire_part_tween.kill()
	if fire_part and fire_part_position_offset.length() > 0.0:
		_fire_part_tween = _owner.create_tween()
		_fire_part_tween.tween_property(fire_part, "position", fire_part_rest_position + fire_part_position_offset, fire_part_out_time)\
			.set_ease(Tween.EASE_OUT).set_trans(Tween.TRANS_CUBIC)
		if not fire_part_locked:
			_fire_part_tween.tween_property(fire_part, "position", fire_part_rest_position, fire_part_return_time)\
				.set_ease(Tween.EASE_OUT).set_trans(Tween.TRANS_CUBIC)

	if _shoot_state_tween:
		_shoot_state_tween.kill()
	_shoot_state_tween = _owner.create_tween()
	_shoot_state_tween.tween_interval(get_duration())
	_shoot_state_tween.finished.connect(_on_finished)


func advance(delta: float) -> void:
	if not _has_recoil:
		return
	if native_model != null:
		var base := Basis.from_euler(base_rotation_degrees * (PI / 180.0), _owner.rotation_order)
		_owner.quaternion = (native_model.get_rotation_basis(true) * base).get_rotation_quaternion()
		_owner.position = base_position + _position_offset()
		return
	position_spring.advance(delta, _response_rate(), _return_rate())
	rotation_spring.advance(delta, _response_rate(), _return_rate())
	_owner.position = base_position + position_spring.current
	_owner.rotation_degrees = base_rotation_degrees + rotation_spring.current * (180.0 / PI)
	_has_recoil = position_spring.current != Vector3.ZERO or rotation_spring.current != Vector3.ZERO \
		or position_spring.velocity != Vector3.ZERO or rotation_spring.velocity != Vector3.ZERO


## Only the gun's residual rotation; Head/camera gameplay recoil is already in the aim ray.
func get_world_recoil_basis() -> Basis:
	if native_model != null:
		var parent := _owner.get_parent_node_3d().global_basis.orthonormalized()
		return parent * native_model.get_rotation_basis(true) * parent.inverse()
	var base := Basis.from_euler(base_rotation_degrees * (PI / 180.0), _owner.rotation_order)
	var kicked := Basis.from_euler(base_rotation_degrees * (PI / 180.0) + rotation_spring.current, _owner.rotation_order)
	var parent_basis := _owner.get_parent_node_3d().global_basis.orthonormalized()
	return parent_basis * kicked * base.inverse() * parent_basis.inverse()


func reset_recoil() -> void:
	if _has_recoil:
		_owner.position = base_position
		_owner.rotation_degrees = base_rotation_degrees
	position_spring.reset()
	rotation_spring.reset()
	if native_model != null:
		native_model.reset()
	_has_recoil = false


func _position_offset() -> Vector3:
	if native_model == null:
		return position_spring.current
	var base := Basis.from_euler(base_rotation_degrees * (PI / 180.0), _owner.rotation_order)
	var pivot: Vector3 = base * (_owner.get_grip_local_position() * _owner.scale)
	return native_model.get_position(true) + pivot - native_model.get_rotation_basis(true) * pivot


func _response_rate() -> float:
	return 1.0 / maxf(shoot_kick_out_time, 0.001)


func _return_rate() -> float:
	return 4.0 / maxf(shoot_return_time, 0.001)


func get_duration() -> float:
	var root_dur := maxf(0.0, shoot_kick_out_time) + maxf(0.0, shoot_return_time)
	var part_dur := 0.0
	if fire_part and fire_part_position_offset.length() > 0.0:
		part_dur = maxf(0.0, fire_part_out_time) + maxf(0.0, fire_part_return_time)
	return maxf(root_dur, part_dur)


func cancel(_restore_rest: bool) -> void:
	reset_recoil()
	if _fire_part_tween:
		_fire_part_tween.kill()
		_fire_part_tween = null
	if _shoot_state_tween:
		_shoot_state_tween.kill()
		_shoot_state_tween = null
	is_active = false


func release_fire_part_lock() -> void:
	if not fire_part_locked or fire_part == null:
		return
	fire_part_locked = false
	if _fire_part_tween:
		_fire_part_tween.kill()
		_fire_part_tween = null
	_fire_part_tween = _owner.create_tween()
	_fire_part_tween.tween_property(fire_part, "position", fire_part_rest_position, fire_part_return_time)\
		.set_ease(Tween.EASE_OUT).set_trans(Tween.TRANS_CUBIC)
	_fire_part_tween.finished.connect(func(): _fire_part_tween = null)


func _on_finished() -> void:
	is_active = false
	_shoot_state_tween = null
	shoot_visual_finished.emit()
