@tool
extends SkeletonModifier3D
## Applies the weapon's existing mechanical controls to its fitted Tarkov bones.

@export var magazine: Node3D
@export var charging_handle: Node3D
@export var bolt: Node3D
@export var trigger: Node3D

const BONES := ["mod_magazine", "weapon_charge", "weapon_bolt", "mod_trigger"]
var _bindings: Array[Dictionary] = []


func _process_modification() -> void:
	var skeleton := get_skeleton()
	var controls: Array[Node3D] = [magazine, charging_handle, bolt, trigger]
	if skeleton == null or controls.any(func(control: Node3D) -> bool: return not is_instance_valid(control)):
		return
	if _bindings.is_empty():
		_bind_controls(skeleton, controls)
	if _bindings.size() != BONES.size():
		return

	for index in controls.size():
		var binding: Dictionary = _bindings[index]
		var bone: int = binding.bone
		var parent_pose := skeleton.get_bone_global_pose(skeleton.get_bone_parent(bone))
		if controls[index] == trigger:
			# The trigger is a local actuator; the other controls already include the clip's root motion.
			parent_pose = binding.parent_pose
		skeleton.set_bone_pose_position(bone, parent_pose.affine_inverse() * skeleton.to_local(controls[index].global_position))
		var control_basis := skeleton.global_basis.inverse() * controls[index].global_basis
		var rotation_delta := control_basis * (binding.control_basis as Basis).inverse()
		var local_basis := parent_pose.basis.inverse() * rotation_delta * (binding.bone_basis as Basis)
		skeleton.set_bone_pose_rotation(bone,
			local_basis.orthonormalized().get_rotation_quaternion())


func _bind_controls(skeleton: Skeleton3D, controls: Array[Node3D]) -> void:
	for index in controls.size():
		var bone := skeleton.find_bone(BONES[index])
		if bone < 0:
			_bindings.clear()
			return
		_bindings.append({
			"bone": bone,
			"bone_basis": skeleton.get_bone_global_pose(bone).basis,
			"parent_pose": skeleton.get_bone_global_pose(skeleton.get_bone_parent(bone)),
			"control_basis": skeleton.global_basis.inverse() * controls[index].global_basis,
		})
