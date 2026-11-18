## Tweens the trigger and optional finger joints relative to their authored poses.
## Extracted from cogito_weapon.gd to isolate trigger animation lifecycle.
class_name TriggerAnimator
extends RefCounted

const TWEEN_DURATION: float = 0.06

var _owner: Node3D
var _trigger_mesh: Node3D = null
var _rest_rotation: Vector3 = Vector3.ZERO
var _rotation_property: NodePath
var _axis: int
var _tween: Tween = null
var press_time: float = -1.0
var _finger_skeleton: Skeleton3D
var _finger_bones: Array[int] = []
var _finger_rest_rotations: Array[Quaternion] = []
var _finger_axis: Vector3
var _finger_pull_angles: Vector3
var _finger_weight: float = 0.0


func _init(owner: Node3D, axis: int) -> void:
	_owner = owner
	_trigger_mesh = owner.get_node_or_null("trigger") as Node3D
	_axis = clampi(axis, 0, 2)
	_rotation_property = NodePath("rotation_degrees:" + ["x", "y", "z"][_axis])
	if _trigger_mesh != null:
		_rest_rotation = _trigger_mesh.rotation_degrees


func bind_finger(skeleton: Skeleton3D, bone_names: PackedStringArray, axis: int, pull_angles: Vector3) -> void:
	if skeleton == null:
		return
	if bone_names.size() != 3:
		push_warning("Trigger finger requires three joint names")
		return
	var bones: Array[int] = []
	for bone_name in bone_names:
		var bone := skeleton.find_bone(bone_name)
		if bone < 0:
			push_warning("Trigger finger bone not found: " + bone_name)
			return
		bones.append(bone)
	_finger_skeleton = skeleton
	_finger_bones = bones
	_finger_rest_rotations.clear()
	for bone in bones:
		_finger_rest_rotations.append(skeleton.get_bone_pose_rotation(bone))
	_finger_axis = Vector3.ZERO
	_finger_axis[clampi(axis, 0, 2)] = 1.0
	_finger_pull_angles = pull_angles


func has_trigger() -> bool:
	return _trigger_mesh != null


func pull(offset_degrees: float) -> void:
	_tween_rotation(_rest_rotation[_axis] + offset_degrees, 0.0, 1.0)


func release_delayed(delay: float) -> void:
	_tween_rotation(_rest_rotation[_axis], delay, 0.0)


func _tween_rotation(target_degrees: float, delay: float, finger_weight: float) -> void:
	if _trigger_mesh == null:
		return
	_kill_tween()
	_tween = _owner.create_tween()
	if delay > 0.0:
		_tween.tween_interval(delay)
	_tween.tween_property(_trigger_mesh, _rotation_property, target_degrees, TWEEN_DURATION)\
		.set_ease(Tween.EASE_OUT).set_trans(Tween.TRANS_CUBIC)
	if is_instance_valid(_finger_skeleton):
		_tween.parallel().tween_method(_set_finger_weight, _finger_weight, finger_weight, TWEEN_DURATION)\
			.set_ease(Tween.EASE_OUT).set_trans(Tween.TRANS_CUBIC)


func _set_finger_weight(weight: float) -> void:
	_finger_weight = weight
	if is_instance_valid(_finger_skeleton):
		for joint in range(_finger_bones.size()):
			var offset := Quaternion(_finger_axis, deg_to_rad(_finger_pull_angles[joint] * weight))
			_finger_skeleton.set_bone_pose_rotation(_finger_bones[joint], _finger_rest_rotations[joint] * offset)


func _kill_tween() -> void:
	if _tween and _tween.is_running():
		_tween.kill()
	_tween = null
