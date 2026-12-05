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
@onready var right_elbow: Node3D = find_child("RightElbow", true, false) as Node3D
@onready var left_elbow: Node3D = find_child("LeftElbow", true, false) as Node3D
@onready var _ik: TwoBoneIK3D = $Model/FirstPersonArms/Skeleton3D/ArmsIK
@onready var _wrist_rotation: CopyTransformModifier3D = $Model/FirstPersonArms/Skeleton3D/WristRotation

var _elbows_cached: bool = false
var _left_elbow_rest_pos: Vector3 = Vector3.ZERO
var _right_elbow_rest_pos: Vector3 = Vector3.ZERO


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


## Applies Tarkov Player.AdjustElbows (0x18074e560) IK pole shifts in player view space.
func set_obstruction_elbow_shifts(view_basis: Basis, left_shift: Vector3, right_shift: Vector3) -> void:
	if Engine.is_editor_hint():
		return
	if not _elbows_cached:
		if is_instance_valid(left_elbow):
			_left_elbow_rest_pos = left_elbow.position
		if is_instance_valid(right_elbow):
			_right_elbow_rest_pos = right_elbow.position
		_elbows_cached = true

	if left_shift.length_squared() <= 0.000001 and right_shift.length_squared() <= 0.000001:
		if is_instance_valid(left_elbow):
			left_elbow.position = _left_elbow_rest_pos
		if is_instance_valid(right_elbow):
			right_elbow.position = _right_elbow_rest_pos
		return

	var view_ortho := view_basis.orthonormalized()
	if is_instance_valid(left_elbow):
		var lp := left_elbow.get_parent_node_3d()
		var l_inv := lp.global_transform.basis.orthonormalized().inverse() if lp != null else global_transform.basis.orthonormalized().inverse()
		left_elbow.position = _left_elbow_rest_pos + l_inv * (view_ortho * left_shift)
	if is_instance_valid(right_elbow):
		var rp := right_elbow.get_parent_node_3d()
		var r_inv := rp.global_transform.basis.orthonormalized().inverse() if rp != null else global_transform.basis.orthonormalized().inverse()
		right_elbow.position = _right_elbow_rest_pos + r_inv * (view_ortho * right_shift)


func clear_obstruction_elbow_shifts() -> void:
	if not _elbows_cached or Engine.is_editor_hint():
		return
	if is_instance_valid(left_elbow):
		left_elbow.position = _left_elbow_rest_pos
	if is_instance_valid(right_elbow):
		right_elbow.position = _right_elbow_rest_pos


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
