extends SkeletonModifier3D

var captured_pose: Dictionary = {}
var restored_pose: Dictionary = {}


func _process_modification_with_delta(_delta: float) -> void:
	var skeleton := get_skeleton()
	if restored_pose.is_empty():
		for index in skeleton.get_bone_count():
			captured_pose[skeleton.get_bone_name(index)] = skeleton.get_bone_global_pose(index)
		return
	for index in skeleton.get_bone_count():
		var pose: Variant = restored_pose.get(skeleton.get_bone_name(index))
		if pose is Transform3D and pose.is_finite():
			skeleton.set_bone_global_pose(index, pose)
