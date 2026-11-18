@tool
extends SkeletonModifier3D
## FinalIK-style TwistRelax, calibrated to this mesh's authored ready pose.

var _bindings: Array[Dictionary] = []


func _process_modification() -> void:
	var skeleton := get_skeleton()
	if skeleton == null:
		return
	if _bindings.is_empty():
		for side: String in ["L", "R"]:
			var prefix := "Base Human" + side
			var parent := skeleton.find_bone(prefix + "Forearm1")
			var palm := skeleton.find_bone(prefix + "Palm")
			if parent < 0 or palm < 0:
				_bindings.clear()
				return
			for segment in [2, 3]:
				var bone := skeleton.find_bone(prefix + "Forearm" + str(segment))
				if bone < 0:
					_bindings.clear()
					return
				var axis := skeleton.get_bone_global_pose(bone).basis.y.normalized()
				_bindings.append({"bone":bone, "parent":parent, "palm":palm,
					"parent_axis":skeleton.get_bone_global_pose(parent).basis.inverse() * axis,
					"palm_axis":skeleton.get_bone_global_pose(palm).basis.inverse() * axis,
					"crossfade":0.2 if segment == 2 else 0.4})
	for binding: Dictionary in _bindings:
		var palm: Transform3D = skeleton.get_bone_global_pose(binding.palm)
		var pose: Transform3D = skeleton.get_bone_global_pose(binding.bone)
		var parent_axis: Vector3 = skeleton.get_bone_global_pose(binding.parent).basis * binding.parent_axis
		var child_axis: Vector3 = palm.basis * binding.palm_axis
		var target := parent_axis.normalized().slerp(child_axis.normalized(), binding.crossfade)
		var axis := pose.basis.x.normalized()
		target = target - axis * target.dot(axis)
		if target.length_squared() < 0.000001:
			continue
		var angle := pose.basis.y.normalized().signed_angle_to(target.normalized(), axis)
		var rotated := Basis(axis, angle) * pose.basis
		var parent_pose := skeleton.get_bone_global_pose(skeleton.get_bone_parent(binding.bone))
		skeleton.set_bone_pose_rotation(binding.bone,
			(parent_pose.basis.inverse() * rotated).orthonormalized().get_rotation_quaternion())
		var palm_parent := skeleton.get_bone_global_pose(skeleton.get_bone_parent(binding.palm))
		skeleton.set_bone_pose_rotation(binding.palm,
			(palm_parent.basis.inverse() * palm.basis).orthonormalized().get_rotation_quaternion())
