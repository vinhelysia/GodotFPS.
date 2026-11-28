extends Node3D
## Interactive Black Division Squad Prototype (BD1..BD4) demonstrating EFT's 1PV vs 3PV
## per-part GeometryInstance3D.ShadowCastingSetting visibility architecture.
##
## Controls:
##   1..4  -> Select operator (BD1 Team Leader, BD2, BD3, BD4)
##   5 / V -> Toggle 3PV Squad Lineup <-> 1PV True-FPS View

const PART_HEAD := "Head"
const PART_TORSO := "Torso"
const PART_PANTS := "Pants"
const PART_RIG := "Rig"
const PART_BACKPACK := "Backpack"
const PART_HANDS_1PV := "Hands_1PV"

const OPERATOR_LABELS := [
	"BD1 - Team Leader (USEC Head 6 | Spiritus Rig | TT Modular Pack 45)",
	"BD2 - Operator (USEC Head Eric | Ferro Rig | MR 2-Day Pack)",
	"BD3 - Operator (USEC Head 4 | BD3 Spiritus Rig | MR Nice Load Sling)",
	"BD4 - Operator (USEC Head 5 | FirstSpear Rig | TT Modular Pack 45)",
]

@onready var operators_root: Node3D = $Operators
@onready var camera_3pv: Camera3D = $Camera3PV
@onready var camera_1pv: Camera3D = $Camera1PV
@onready var status_label: Label = $HUD/Panel/StatusLabel

var _operator_nodes: Array[Node3D] = []
var _active_index: int = 0
var _is_first_person: bool = false


func _ready() -> void:
	for child in operators_root.get_children():
		if child is Node3D:
			_operator_nodes.append(child)

	# Initialize every operator into clean 3PV squad lineup defaults.
	set_view_mode(false, 0)


func _unhandled_input(event: InputEvent) -> void:
	if not (event is InputEventKey):
		return
	var key_event := event as InputEventKey
	if not key_event.pressed or key_event.echo:
		return

	match key_event.keycode:
		KEY_1:
			set_active_operator(0)
		KEY_2:
			set_active_operator(1)
		KEY_3:
			set_active_operator(2)
		KEY_4:
			set_active_operator(3)
		KEY_5, KEY_V:
			toggle_view_mode()


## Switch between 3PV squad lineup and 1PV true-FPS view.
func toggle_view_mode() -> void:
	set_view_mode(not _is_first_person, _active_index)


## Select which operator (0..3) is active for 1PV view and HUD telemetry.
func set_active_operator(index: int) -> void:
	if _operator_nodes.is_empty():
		return
	var clamped := clampi(index, 0, _operator_nodes.size() - 1)
	set_view_mode(_is_first_person, clamped)


## Apply EFT-style ShadowCastingSetting rules across all 4 operators and update cameras.
func set_view_mode(first_person: bool, active_index: int = -1) -> void:
	_is_first_person = first_person
	if active_index >= 0 and not _operator_nodes.is_empty():
		_active_index = clampi(active_index, 0, _operator_nodes.size() - 1)

	for i in range(_operator_nodes.size()):
		var op_root := _operator_nodes[i]
		var use_1pv_for_op := _is_first_person and (i == _active_index)
		_apply_operator_part_visibility(op_root, use_1pv_for_op)
		if use_1pv_for_op:
			_apply_demo_1pv_arm_pose(op_root)
		else:
			_reset_skeleton_pose(op_root)

	if _is_first_person and not _operator_nodes.is_empty():
		_position_1pv_camera(_operator_nodes[_active_index])
		camera_1pv.current = true
		camera_3pv.current = false
	else:
		camera_3pv.current = true
		camera_1pv.current = false

	_update_hud()


func _find_part_mesh(op_root: Node3D, part_name: String) -> MeshInstance3D:
	return op_root.find_child(part_name, true, false) as MeshInstance3D


func _apply_operator_part_visibility(op_root: Node3D, is_1pv: bool) -> void:
	var head := _find_part_mesh(op_root, PART_HEAD)
	var torso := _find_part_mesh(op_root, PART_TORSO)
	var pants := _find_part_mesh(op_root, PART_PANTS)
	var rig := _find_part_mesh(op_root, PART_RIG)
	var backpack := _find_part_mesh(op_root, PART_BACKPACK)
	var hands_1pv := _find_part_mesh(op_root, PART_HANDS_1PV)

	if is_1pv:
		# EFT 1PV pattern: Head & Backpack remain in shadow pass only, Torso yields to 1PV sleeves,
		# Rig + Pants stay visible for true-FPS look-down chest/legs, Hands_1PV renders cleanly without self-shadowing.
		_set_part_state(head, true, GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY)
		_set_part_state(backpack, true, GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY)
		_set_part_state(torso, false, GeometryInstance3D.SHADOW_CASTING_SETTING_OFF)
		_set_part_state(pants, true, GeometryInstance3D.SHADOW_CASTING_SETTING_ON)
		_set_part_state(rig, true, GeometryInstance3D.SHADOW_CASTING_SETTING_ON)
		_set_part_state(hands_1pv, true, GeometryInstance3D.SHADOW_CASTING_SETTING_OFF)
	else:
		_set_part_state(head, true, GeometryInstance3D.SHADOW_CASTING_SETTING_ON)
		_set_part_state(backpack, true, GeometryInstance3D.SHADOW_CASTING_SETTING_ON)
		_set_part_state(torso, true, GeometryInstance3D.SHADOW_CASTING_SETTING_ON)
		_set_part_state(pants, true, GeometryInstance3D.SHADOW_CASTING_SETTING_ON)
		_set_part_state(rig, true, GeometryInstance3D.SHADOW_CASTING_SETTING_ON)
		_set_part_state(hands_1pv, false, GeometryInstance3D.SHADOW_CASTING_SETTING_OFF)


func _set_part_state(part: MeshInstance3D, should_show: bool, shadow_mode: GeometryInstance3D.ShadowCastingSetting) -> void:
	if part == null:
		return
	part.visible = should_show
	part.cast_shadow = shadow_mode


func _reset_skeleton_pose(op_root: Node3D) -> void:
	var skel := op_root.find_child("Skeleton3D", true, false) as Skeleton3D
	if skel != null:
		skel.reset_bone_poses()


## Pose upper arms/forearms into a realistic separated low-ready 1PV stance so both gloves,
## sleeve tattoos, the Garmin Tactix watch, chest rig, legs, and full-body shadow stay visible.
func _apply_demo_1pv_arm_pose(op_root: Node3D) -> void:
	var skel := op_root.find_child("Skeleton3D", true, false) as Skeleton3D
	if skel == null:
		return
	skel.reset_bone_poses()

	_rotate_bone_in_skeleton_space(skel, "Base HumanLUpperarm", Vector3(0.32, -0.18, 0.08))
	_rotate_bone_in_skeleton_space(skel, "Base HumanLForearm1", Vector3(-0.62, -0.12, 0.0))
	_rotate_bone_in_skeleton_space(skel, "Base HumanRUpperarm", Vector3(0.32, 0.18, -0.08))
	_rotate_bone_in_skeleton_space(skel, "Base HumanRForearm1", Vector3(-0.62, 0.12, 0.0))


func _rotate_bone_in_skeleton_space(skel: Skeleton3D, bone_name: String, euler_xyz: Vector3) -> void:
	var bone_idx := skel.find_bone(bone_name)
	if bone_idx < 0:
		return
	var parent_idx := skel.get_bone_parent(bone_idx)
	var parent_global := skel.get_bone_global_pose(parent_idx).basis if parent_idx >= 0 else Basis.IDENTITY
	var bone_global := skel.get_bone_global_pose(bone_idx).basis
	var delta_skel := Basis.from_euler(euler_xyz)
	var target_local := (parent_global.inverse() * (delta_skel * bone_global)).orthonormalized()
	skel.set_bone_pose_rotation(bone_idx, target_local.get_rotation_quaternion())


func _position_1pv_camera(op_root: Node3D) -> void:
	var skel := op_root.find_child("Skeleton3D", true, false) as Skeleton3D
	var eye_pos := op_root.global_position + Vector3(0.0, 1.65, 0.08)
	if skel != null:
		var head_idx := skel.find_bone("Base HumanHead")
		if head_idx >= 0:
			var head_world := skel.global_transform * skel.get_bone_global_pose(head_idx).origin
			eye_pos = head_world + Vector3(0.0, 0.04, 0.09)

	# Pitch downward enough to verify chest Rig, Pants legs, Hands_1PV, and full ground shadow together.
	var look_target := eye_pos + Vector3(0.18, -0.72, 0.85)
	camera_1pv.global_position = eye_pos
	camera_1pv.look_at(look_target, Vector3.UP)


func _update_hud() -> void:
	if status_label == null:
		return
	var op_desc: String = str(OPERATOR_LABELS[_active_index]) if _active_index < OPERATOR_LABELS.size() else "Unknown"
	var mode_str := "1PV TRUE-FPS VIEW" if _is_first_person else "3PV SQUAD LINEUP (BD1 - BD4)"
	var shadow_info := (
		"Parts: Head/Backpack=SHADOWS_ONLY | Torso=HIDDEN | Rig/Pants=ON | Hands_1PV=ON (No Shadow)"
		if _is_first_person
		else "Parts: Head/Torso/Pants/Rig/Backpack=ON | Hands_1PV=HIDDEN"
	)
	status_label.text = "%s\nActive [%d/4]: %s\n%s\nKeys: [1-4] Select Operator | [5 / V] Toggle 1PV/3PV" % [
		mode_str,
		_active_index + 1,
		op_desc,
		shadow_info,
	]
