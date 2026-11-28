extends Node3D

const PoseModifier := preload("res://Scripts/Enemies/cogito_ragdoll_skeleton_modifier.gd")

@onready var _skeleton: Skeleton3D = $Rig/SkeletonRagdoll
@onready var simulator: PhysicalBoneSimulator3D = $Rig/SkeletonRagdoll/PhysicalBoneSimulator3D
var _modifier: SkeletonModifier3D
var _restored_bodies: Dictionary = {}
var _restored := false


func _ready() -> void:
	_modifier = PoseModifier.new()
	_skeleton.add_child(_modifier)
	await get_tree().create_timer(0.05, false).timeout
	if _restored or is_queued_for_deletion():
		return
	simulator.physical_bones_start_simulation()
	var actors := get_tree().get_nodes_in_group(&"hostile_npc")
	var player := get_tree().get_first_node_in_group(&"Player")
	if player != null:
		actors.append(player)
	for child in simulator.get_children():
		if child is PhysicalBone3D:
			for actor in actors:
				if actor is CollisionObject3D:
					child.add_collision_exception_with(actor)


func capture_pose() -> Dictionary:
	var bones: Dictionary = _modifier.restored_pose if _restored else _modifier.captured_pose
	if bones.is_empty() or (not _restored and not simulator.is_simulating_physics()):
		return {}
	var bodies := {}
	for child in simulator.get_children():
		if child is PhysicalBone3D:
			bodies[child.bone_name] = to_local(bone_position(child))
	return {"root": transform, "skeleton": bones.duplicate(), "bodies": bodies}


func restore_pose(snapshot: Dictionary) -> void:
	var bones: Variant = snapshot.get("skeleton")
	var bodies: Variant = snapshot.get("bodies")
	var saved_transform: Variant = snapshot.get("root")
	if not bones is Dictionary or bones.is_empty() or not bodies is Dictionary:
		return
	if saved_transform is Transform3D and saved_transform.is_finite():
		transform = saved_transform
	_restored = true
	_restored_bodies = bodies
	simulator.physical_bones_stop_simulation()
	simulator.active = false
	_modifier.restored_pose = bones


func bone_position(bone: PhysicalBone3D) -> Vector3:
	var saved: Variant = _restored_bodies.get(bone.bone_name)
	if saved is Vector3 and saved.is_finite():
		return to_global(saved)
	return bone.global_position
