@tool
extends Node3D
## Keeps the arm rig's IK targets on the weapon's authored wrist markers.

@export var right_hand: Node3D
@export var left_hand: Node3D
@export var left_grip_reference: Node3D
@export var right_grip_reference: Node3D
@export var blend_weapon_grips: bool = false
@export_range(0.001, 1.0, 0.001, "suffix:m") var grip_blend_distance: float = 0.1

@onready var skeleton: Skeleton3D = $Model/FirstPersonArms/Skeleton3D
@onready var right_target: Node3D = $RightTarget
@onready var left_target: Node3D = $LeftTarget
@onready var _ik: TwoBoneIK3D = $Model/FirstPersonArms/Skeleton3D/ArmsIK
@onready var _wrist_rotation: CopyTransformModifier3D = $Model/FirstPersonArms/Skeleton3D/WristRotation


func _process(_delta: float) -> void:
	var bound := is_instance_valid(right_hand) and is_instance_valid(left_hand)
	_ik.active = bound
	_wrist_rotation.active = bound
	if not bound:
		return
	right_target.global_transform = right_hand.global_transform.orthonormalized()
	left_target.global_transform = left_hand.global_transform.orthonormalized()
	if blend_weapon_grips:
		_blend_grip(left_target, left_hand, left_grip_reference, "LeftHandPoser")
		_blend_grip(right_target, right_hand, right_grip_reference, "RightHandPoser")


func _blend_grip(target: Node3D, marker: Node3D, reference: Node3D, poser_name: String) -> void:
	if not is_instance_valid(reference):
		return
	var weight := clampf(1.0 - marker.global_position.distance_to(reference.global_position) / maxf(grip_blend_distance, 0.001), 0.0, 1.0)
	var poser := skeleton.get_node_or_null(poser_name)
	if poser != null:
		poser.set("grip_weight", weight)
	target.global_transform = reference.global_transform.orthonormalized().interpolate_with(
		marker.global_transform.orthonormalized(), 1.0 - weight)


func reset_grips() -> void:
	for child in skeleton.get_children():
		if child.has_method("reset_pose"):
			child.reset_pose()
