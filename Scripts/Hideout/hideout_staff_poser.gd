@tool
extends Node3D
class_name HideoutStaffPoser
## Poses BlankTarkovBase mannequins as non-combat Hideout bunker crew:
## mode 0 = Standing Quartermaster (relaxed arms-at-counter posture + subtle head scan)
## mode 1 = Seated Intel Fence Handler (seated behind desk + subtle head/typing motion)

@export_enum("Standing Quartermaster:0", "Seated Intel Fence:1") var pose_mode: int = 0
@export var operator_node: Node3D
@export var phase_offset: float = 0.0

var _skel: Skeleton3D = null
var _head_idx: int = -1
var _head_base: Quaternion = Quaternion.IDENTITY
var _t: float = 0.0


func _ready() -> void:
	if operator_node == null:
		operator_node = get_node_or_null("Operator") as Node3D
	_skel = apply_staff_pose(operator_node, pose_mode)
	if _skel != null:
		_head_idx = _skel.find_bone("Base HumanHead")
		if _head_idx >= 0:
			_head_base = _skel.get_bone_pose_rotation(_head_idx)
	if Engine.is_editor_hint():
		set_process(false)


func _process(delta: float) -> void:
	if _skel == null or _head_idx < 0:
		return
	_t += delta
	var yaw := deg_to_rad(sin(_t * 0.65 + phase_offset) * 9.0)
	var pitch := deg_to_rad(cos(_t * 0.48 + phase_offset) * 3.0)
	var dq := Quaternion(Vector3(1.0, 0.0, 0.0), yaw) * Quaternion(Vector3(0.0, 0.0, 1.0), pitch)
	_skel.set_bone_pose_rotation(_head_idx, _head_base * dq)


static func apply_staff_pose(op_node: Node3D, mode: int) -> Skeleton3D:
	if op_node == null:
		return null
	for part_name in ["Head", "Torso", "Pants"]:
		var mi := op_node.find_child(part_name, true, false) as MeshInstance3D
		if mi != null:
			mi.visible = true
			mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var hands_1pv := op_node.find_child("Hands_1PV", true, false) as MeshInstance3D
	if hands_1pv != null:
		hands_1pv.visible = false
		hands_1pv.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF

	var sk := op_node.find_child("Skeleton3D", true, false) as Skeleton3D
	if sk == null:
		return null
	sk.reset_bone_poses()

	var desired_global_basis: Dictionary = {}
	var pose_steps: Array = []

	if mode == 0:
		# Standing Quartermaster: natural relaxed stance, arms lowered from T/A-pose onto belt/counter
		pose_steps = [
			["Base HumanSpine1", Vector3(2.0, 0.0, 0.0)],
			["Base HumanSpine2", Vector3(-2.0, 0.0, 0.0)],
			["Base HumanSpine3", Vector3(-2.0, 0.0, 0.0)],
			["Base HumanHead", Vector3(2.0, -4.0, 0.0)],
			["Base HumanLThigh1", Vector3(-3.0, 4.0, 2.0)],
			["Base HumanLCalf", Vector3(5.0, 0.0, 0.0)],
			["Base HumanRThigh1", Vector3(-3.0, -4.0, -2.0)],
			["Base HumanRCalf", Vector3(5.0, 0.0, 0.0)],
			["Base HumanLUpperarm", Vector3(44.0, -8.0, -28.0)],
			["Base HumanLForearm1", Vector3(22.0, -22.0, 0.0)],
			["Base HumanRUpperarm", Vector3(44.0, 8.0, 28.0)],
			["Base HumanRForearm1", Vector3(22.0, 22.0, 0.0)],
		]
	else:
		# Seated Intel Fence Handler behind desk
		pose_steps = [
			["Base HumanPelvis", Vector3(4.0, 0.0, 0.0)],
			["Base HumanSpine2", Vector3(-3.0, 0.0, 0.0)],
			["Base HumanSpine3", Vector3(-4.0, 0.0, 0.0)],
			["Base HumanHead", Vector3(6.0, 5.0, 0.0)],
			["Base HumanLThigh1", Vector3(-82.0, 5.0, 2.0)],
			["Base HumanLCalf", Vector3(80.0, 0.0, 0.0)],
			["Base HumanRThigh1", Vector3(-82.0, -5.0, -2.0)],
			["Base HumanRCalf", Vector3(80.0, 0.0, 0.0)],
			["Base HumanLUpperarm", Vector3(28.0, -14.0, -20.0)],
			["Base HumanLForearm1", Vector3(12.0, -26.0, 0.0)],
			["Base HumanRUpperarm", Vector3(28.0, 14.0, 20.0)],
			["Base HumanRForearm1", Vector3(12.0, 26.0, 0.0)],
		]

	for step in pose_steps:
		var b_name: String = step[0]
		var deg_xyz: Vector3 = step[1]
		var idx := sk.find_bone(b_name)
		if idx < 0:
			continue
		var p_idx := sk.get_bone_parent(idx)
		var p_rest_g := sk.get_bone_global_rest(p_idx).basis if p_idx >= 0 else Basis.IDENTITY
		var p_cur_g: Basis = desired_global_basis.get(p_idx, p_rest_g)
		var inherited_delta := p_cur_g * p_rest_g.inverse()
		var r_joint := Basis.from_euler(Vector3(deg_to_rad(deg_xyz.x), deg_to_rad(deg_xyz.y), deg_to_rad(deg_xyz.z)), EULER_ORDER_YXZ)
		var b_rest_g := sk.get_bone_global_rest(idx).basis
		var b_cur_g := (r_joint * inherited_delta * b_rest_g).orthonormalized()
		desired_global_basis[idx] = b_cur_g
		var local_b := (p_cur_g.inverse() * b_cur_g).orthonormalized()
		sk.set_bone_pose_rotation(idx, local_b.get_rotation_quaternion())
		_propagate_descendants(sk, idx, b_rest_g, b_cur_g, desired_global_basis)

	if mode == 1:
		var pelvis_idx := sk.find_bone("Base HumanPelvis")
		if pelvis_idx >= 0:
			sk.set_bone_pose_position(pelvis_idx, Vector3(0.0, 0.66, -0.02))

	return sk


static func _propagate_descendants(sk: Skeleton3D, parent_idx: int, parent_rest_g: Basis, parent_cur_g: Basis, table: Dictionary) -> void:
	var delta := parent_cur_g * parent_rest_g.inverse()
	for bi in sk.get_bone_count():
		if sk.get_bone_parent(bi) == parent_idx:
			var c_rest_g := sk.get_bone_global_rest(bi).basis
			var c_cur_g := (delta * c_rest_g).orthonormalized()
			table[bi] = c_cur_g
			_propagate_descendants(sk, bi, c_rest_g, c_cur_g, table)
