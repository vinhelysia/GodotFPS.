@tool
extends SkeletonModifier3D
## Ports the observed HandPoser quaternion blends onto the first-person skeleton.

@export_enum("Left", "Right") var hand: int = 0:
	set(value):
		hand = value
		_bones.clear()
@export var grip_pose: FirearmGripPose
@export var second_grip_pose: FirearmGripPose
@export_range(0.0, 1.0, 0.01) var grip_blend: float = 0.0
@export_range(0.0, 1.0, 0.01) var grip_weight: float = 0.0
@export_range(0.0, 1.0, 0.01) var poser_weight: float = 1.0
@export var ignore_index_finger: bool = false
@export var only_palm: bool = false

@export_group("IK Grip")
@export var ik_pose: FirearmGripPose
@export var ik_target: Node3D
@export_range(0.011, 1.0, 0.001, "suffix:m") var ik_threshold_distance: float = 0.15

var _bones: Array[int] = []
var _default_weight: float
var _default_blend: float
var _default_ik_pose: FirearmGripPose


func _ready() -> void:
	_default_weight = grip_weight
	_default_blend = grip_blend
	_default_ik_pose = ik_pose


func reset_pose() -> void:
	grip_weight = _default_weight
	grip_blend = _default_blend
	ik_pose = _default_ik_pose


func _process_modification() -> void:
	var skeleton := get_skeleton()
	if skeleton == null or poser_weight <= 0.001:
		return
	if _bones.is_empty() and not _map_bones(skeleton):
		return

	var has_grip := grip_pose != null and grip_pose.is_valid()
	var has_second := second_grip_pose != null and second_grip_pose.is_valid()
	var has_ik := is_instance_valid(ik_target) and ik_pose != null and ik_pose.is_valid()
	var ik_weight := 0.0
	if has_ik:
		var palm := skeleton.to_global(skeleton.get_bone_global_pose(_bones[0]).origin)
		ik_weight = get_ik_weight(palm.distance_to(ik_target.global_position))

	var count := 2 if only_palm else _bones.size()
	for index in count:
		var source := skeleton.get_bone_pose_rotation(_bones[index])
		var target := source
		if has_grip and not (ignore_index_finger and (index == 5 or index == 6)):
			target = grip_pose.rotations[index].normalized()
			if has_second:
				target = normalized_lerp(target, second_grip_pose.rotations[index].normalized(), grip_blend)
			target = normalized_lerp(source, target, grip_weight)
		if has_ik:
			target = normalized_lerp(target, ik_pose.rotations[index].normalized(), ik_weight)
		skeleton.set_bone_pose_rotation(_bones[index], normalized_lerp(source, target, poser_weight))


func _map_bones(skeleton: Skeleton3D) -> bool:
	var prefix := "Base HumanL" if hand == 0 else "Base HumanR"
	var names := PackedStringArray([prefix + "Palm"])
	for digit in range(1, 6):
		for joint in range(1, 4):
			names.append(prefix + "Digit" + str(digit) + str(joint))
	for bone_name in names:
		var bone := skeleton.find_bone(bone_name)
		if bone < 0:
			_bones.clear()
			return false
		_bones.append(bone)
	return true


func get_ik_weight(distance: float) -> float:
	var threshold := maxf(ik_threshold_distance, 0.0101)
	return clampf((distance - threshold) / (0.01 - threshold), 0.0, 1.0)


static func normalized_lerp(start: Quaternion, finish: Quaternion, amount: float) -> Quaternion:
	var t := clampf(amount, 0.0, 1.0)
	var direction := -1.0 if start.dot(finish) < 0.0 else 1.0
	return Quaternion(
		lerpf(start.x, finish.x * direction, t),
		lerpf(start.y, finish.y * direction, t),
		lerpf(start.z, finish.z * direction, t),
		lerpf(start.w, finish.w * direction, t)).normalized()
