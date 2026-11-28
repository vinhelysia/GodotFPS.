extends Node3D
## Interactive Tarkov Clothing-Free Mannequin Prototype (Rest vs Stand vs Crouch/Prone Mocap).
##
## Uses Mannequin_head_LOD0 + Mannequin_body_LOD0 + Mannequin_legs_LOD0 + sliced bare Hands_1PV
## bound to the unified 121-bone PlayerSuperior Skeleton3D (Root_Joint) with pure empty Rig/Backpack.
##
## Controls:
##   1 / V -> Toggle 3PV Trio Showcase <-> 1PV True-FPS View (ShadowCastingSetting split)
##   2 / P -> Cycle Operator_Active Pose (Crouch Idle -> Stand Idle -> Prone Idle -> Rest)

const POSES_JSON_PATH := "res://Assets/Characters/BlankTarkovBase/eft_mannequin_poses.json"

const PART_HEAD := "Head"
const PART_TORSO := "Torso"
const PART_PANTS := "Pants"
const PART_HANDS_1PV := "Hands_1PV"

const POSE_KEYS := [
	"crouch_idle_aim",
	"stand_idle_aim",
	"prone_idle_aim",
	"rest",
]

const POSE_LABELS := [
	"EFT Mocap: Crouch Idle Aim (idle_aim crouch)",
	"EFT Mocap: Stand Idle Aim (idle_aim stand)",
	"EFT Mocap: Prone Idle Aim (Prone_Idle_Aim)",
	"Bind Rest Pose (Tarkov PlayerSuperior)",
]

@onready var operator_rest: Node3D = $Operators/Operator_Rest
@onready var operator_stand: Node3D = $Operators/Operator_Stand
@onready var operator_active: Node3D = $Operators/Operator_Active
@onready var camera_3pv: Camera3D = $Camera3PV
@onready var camera_1pv: Camera3D = $Camera1PV
@onready var status_label: Label = $HUD/Panel/StatusLabel

var _poses_data: Dictionary = {}
var _is_first_person: bool = false
var _pose_index: int = 0


func _ready() -> void:
	_load_eft_poses()

	_apply_part_visibility(operator_rest, false)
	_apply_named_pose(operator_rest, "rest")

	_apply_part_visibility(operator_stand, false)
	_apply_named_pose(operator_stand, "stand_idle_aim")

	# Default interactive showcase: Rest | Stand Idle Aim | Crouch Idle Aim
	set_view_and_pose(false, 0)


func _unhandled_input(event: InputEvent) -> void:
	if not (event is InputEventKey):
		return
	var key_event := event as InputEventKey
	if not key_event.pressed or key_event.echo:
		return

	match key_event.keycode:
		KEY_1, KEY_V:
			toggle_view_mode()
		KEY_2, KEY_P:
			cycle_pose_mode()


## Switch between 3PV Trio Showcase and 1PV True-FPS camera inside Operator_Active.
func toggle_view_mode() -> void:
	set_view_and_pose(not _is_first_person, _pose_index)


## Cycle Operator_Active through Crouch -> Stand -> Prone -> Rest.
func cycle_pose_mode() -> void:
	var next_idx := (_pose_index + 1) % POSE_KEYS.size()
	set_view_and_pose(_is_first_person, next_idx)


## Apply EFT 1PV/3PV ShadowCastingSetting visibility and target pose index.
func set_view_and_pose(first_person: bool, pose_index: int) -> void:
	_is_first_person = first_person
	_pose_index = clampi(pose_index, 0, POSE_KEYS.size() - 1)

	_apply_part_visibility(operator_active, _is_first_person)
	var pose_key: String = str(POSE_KEYS[_pose_index])
	_apply_named_pose(operator_active, pose_key)

	if _is_first_person:
		_position_1pv_camera(operator_active)
		camera_1pv.current = true
		camera_3pv.current = false
	else:
		camera_3pv.current = true
		camera_1pv.current = false

	_update_hud()


func _load_eft_poses() -> void:
	var txt := FileAccess.get_file_as_string(POSES_JSON_PATH)
	if txt.is_empty():
		return
	var parsed: Variant = JSON.parse_string(txt)
	if parsed is Dictionary:
		_poses_data = parsed as Dictionary


func _apply_named_pose(op_root: Node3D, pose_key: String) -> void:
	var skel := op_root.find_child("Skeleton3D", true, false) as Skeleton3D
	if skel == null:
		return
	skel.reset_bone_poses()
	if pose_key == "rest" or not _poses_data.has(pose_key):
		return

	var pose_entry := _poses_data[pose_key] as Dictionary
	var bones_dict := pose_entry.get("bones", {}) as Dictionary
	for bname_var in bones_dict.keys():
		var bname := str(bname_var)
		var bi := skel.find_bone(bname)
		if bi < 0:
			continue
		var bone_tr := bones_dict[bname] as Dictionary
		if bone_tr.has("pos"):
			var p := bone_tr["pos"] as Array
			skel.set_bone_pose_position(bi, Vector3(float(p[0]), float(p[1]), float(p[2])))
		if bone_tr.has("quat"):
			var q := bone_tr["quat"] as Array
			skel.set_bone_pose_rotation(bi, Quaternion(float(q[0]), float(q[1]), float(q[2]), float(q[3])).normalized())


func _apply_part_visibility(op_root: Node3D, is_1pv: bool) -> void:
	var head := op_root.find_child(PART_HEAD, true, false) as MeshInstance3D
	var torso := op_root.find_child(PART_TORSO, true, false) as MeshInstance3D
	var pants := op_root.find_child(PART_PANTS, true, false) as MeshInstance3D
	var hands_1pv := op_root.find_child(PART_HANDS_1PV, true, false) as MeshInstance3D

	if is_1pv:
		_set_part_state(head, true, GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY)
		_set_part_state(torso, false, GeometryInstance3D.SHADOW_CASTING_SETTING_OFF)
		_set_part_state(pants, true, GeometryInstance3D.SHADOW_CASTING_SETTING_ON)
		_set_part_state(hands_1pv, true, GeometryInstance3D.SHADOW_CASTING_SETTING_OFF)
	else:
		_set_part_state(head, true, GeometryInstance3D.SHADOW_CASTING_SETTING_ON)
		_set_part_state(torso, true, GeometryInstance3D.SHADOW_CASTING_SETTING_ON)
		_set_part_state(pants, true, GeometryInstance3D.SHADOW_CASTING_SETTING_ON)
		_set_part_state(hands_1pv, false, GeometryInstance3D.SHADOW_CASTING_SETTING_OFF)


func _set_part_state(part: MeshInstance3D, should_show: bool, shadow_mode: GeometryInstance3D.ShadowCastingSetting) -> void:
	if part == null:
		return
	part.visible = should_show
	part.cast_shadow = shadow_mode


func _position_1pv_camera(op_root: Node3D) -> void:
	var skel := op_root.find_child("Skeleton3D", true, false) as Skeleton3D
	var eye_pos := op_root.global_position + Vector3(0.0, 1.56, 0.08)
	var look_target := eye_pos + Vector3(0.0, -0.35, 0.80)

	if skel != null:
		var head_idx := skel.find_bone("Base HumanHead")
		var l_palm_idx := skel.find_bone("Base HumanLPalm")
		var r_palm_idx := skel.find_bone("Base HumanRPalm")
		if head_idx >= 0:
			var head_world := skel.global_transform * skel.get_bone_global_pose(head_idx).origin
			var hands_mid := head_world + Vector3(0.0, -0.25, 0.55)
			if l_palm_idx >= 0 and r_palm_idx >= 0:
				var lp := skel.global_transform * skel.get_bone_global_pose(l_palm_idx).origin
				var rp := skel.global_transform * skel.get_bone_global_pose(r_palm_idx).origin
				hands_mid = (lp + rp) * 0.5
			var fwd_horiz := Vector3(hands_mid.x - head_world.x, 0.0, hands_mid.z - head_world.z)
			if fwd_horiz.length() > 0.05:
				fwd_horiz = fwd_horiz.normalized()
			else:
				fwd_horiz = Vector3(0.0, 0.0, 1.0)
			eye_pos = head_world + Vector3(0.0, 0.07, 0.0) + fwd_horiz * 0.09
			look_target = eye_pos + fwd_horiz * 0.90 + Vector3(0.0, -0.45, 0.0)

	camera_1pv.global_position = eye_pos
	camera_1pv.look_at(look_target, Vector3.UP)


func _update_hud() -> void:
	if status_label == null:
		return
	var view_str := "1PV TRUE-FPS VIEW (Operator_Active)" if _is_first_person else "3PV TRIO (Rest | Stand Idle | Crouch/Active)"
	var pose_str: String = str(POSE_LABELS[_pose_index])
	var part_str := (
		"Bare Mannequin Parts: Head=SHADOWS_ONLY | Torso=HIDDEN | Pants=ON | Hands_1PV=ON (No Shadow)"
		if _is_first_person
		else "Bare Mannequin Parts: Head/Torso/Pants=ON | Hands_1PV=HIDDEN | Rig & Backpack=Empty"
	)
	status_label.text = "%s\nActive Pose: %s\n%s\nKeys: [1 / V] Toggle 1PV/3PV | [2 / P] Cycle Pose (Crouch/Stand/Prone/Rest)" % [
		view_str,
		pose_str,
		part_str,
	]
