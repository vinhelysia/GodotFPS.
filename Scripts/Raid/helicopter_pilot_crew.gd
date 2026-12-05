@tool
extends Node3D
class_name HelicopterPilotCrew
## Two seated pilots and their linked, marker-driven UH-60A controls.
## The legacy mfd_button task operates the analog panel lamp test.

@export var pilot_operator: Node3D
@export var copilot_operator: Node3D
@export var rotor_lod: HelicopterRotorLod

# Timeline schedule entries: [task_name, duration_sec, gaze_mode]
const PILOT_SCHEDULE := [
	[&"controls_scan", 3.4, &"outboard_window"],
	[&"overhead_switch", 2.8, &"panel_target"],
	[&"controls_scan", 3.0, &"airspace_sweep"],
	[&"mfd_button", 2.6, &"panel_target"],
	[&"controls_scan", 2.4, &"crew_check"],
	[&"center_console", 3.0, &"panel_target"],
	[&"controls_scan", 2.8, &"instruments"],
]

const COPILOT_SCHEDULE := [
	[&"mfd_button", 2.7, &"panel_target"],
	[&"controls_scan", 3.5, &"outboard_window"],
	[&"center_console", 2.9, &"panel_target"],
	[&"controls_scan", 3.1, &"airspace_sweep"],
	[&"overhead_switch", 2.8, &"panel_target"],
	[&"controls_scan", 2.5, &"instruments"],
	[&"controls_scan", 2.5, &"crew_check"],
]

var _pilot_rig: Dictionary = {}
var _copilot_rig: Dictionary = {}
var _anim_time: float = 0.0
var _pilot_task: StringName = &"controls_scan"
var _copilot_task: StringName = &"controls_scan"
var _pilot_gaze: StringName = &"outboard_window"
var _copilot_gaze: StringName = &"outboard_window"


var _previous_position: Vector3
var _knots := 0.0
var _ground_blend := 1.0
var _gaze_weight := 1.0


func _ready() -> void:
	_pilot_rig = _build_crew_rig(pilot_operator, false)
	_copilot_rig = _build_crew_rig(copilot_operator, true)
	_previous_position = global_position
	_evaluate_crew(0.0)
	set_process(not Engine.is_editor_hint())


func _process(delta: float) -> void:
	var travel := global_position.distance_to(_previous_position)
	_previous_position = global_position
	if not is_visible_in_tree():
		_knots = 0.0
		_ground_blend = 0.0
		return
	# Ignore teleporting to the start of the inbound path.
	var speed := travel / maxf(delta, 0.001)
	var indicated := minf(200.0, speed * 1.94384) if speed < 120.0 else 0.0
	_knots = lerpf(_knots, indicated, 1.0 - exp(-delta * 3.5))
	_ground_blend = move_toward(_ground_blend, 0.0 if speed > 0.16 else 1.0, delta * 2.0)
	_gaze_weight = 1.0 - exp(-delta * 11.0)
	_anim_time += delta
	_evaluate_crew(_anim_time)


## Public deterministic evaluator used by automated tests and runtime _process.
func force_pose_evaluation(sim_time: float) -> void:
	_gaze_weight = 1.0
	_ground_blend = 1.0
	_anim_time = sim_time
	_evaluate_crew(_anim_time)


func get_pilot_task_name() -> StringName:
	return _pilot_task


func get_copilot_task_name() -> StringName:
	return _copilot_task


func get_pilot_gaze_name() -> StringName:
	return _pilot_gaze


func get_copilot_gaze_name() -> StringName:
	return _copilot_gaze


func _evaluate_crew(t: float) -> void:
	var rpm: float = rotor_lod.rpm_ratio if rotor_lod != null else 1.0
	var player_heli_pos: Variant = _sample_nearby_player_in_heli_space()

	if not _pilot_rig.is_empty():
		var st_p := _sample_schedule(PILOT_SCHEDULE, t)
		_pilot_task = st_p["task"]
		_pilot_gaze = _animate_member(_pilot_rig, false, t, st_p, rpm, player_heli_pos)

	if not _copilot_rig.is_empty():
		var st_c := _sample_schedule(COPILOT_SCHEDULE, t + 1.35)
		_copilot_task = st_c["task"]
		_copilot_gaze = _animate_member(_copilot_rig, true, t + 1.35, st_c, rpm, player_heli_pos)


func _sample_nearby_player_in_heli_space() -> Variant:
	if Engine.is_editor_hint() or not is_inside_tree():
		return null
	var tree := get_tree()
	if tree == null:
		return null
	var p := tree.get_first_node_in_group(&"Player") as Node3D
	if p == null or not p.is_inside_tree():
		return null
	var heli_root := get_parent() as Node3D
	if heli_root == null:
		return null
	var p_eye := p.global_position + Vector3.UP * 1.45
	if heli_root.global_position.distance_squared_to(p_eye) > 196.0: # 14 m radius
		return null
	var local_p := heli_root.global_transform.affine_inverse() * p_eye
	# Only glance at players in front or alongside the cockpit windows (z < -0.6 m)
	if local_p.z > -0.6:
		return null
	return local_p


static func _sample_schedule(sched: Array, t: float) -> Dictionary:
	var total := 0.0
	for item in sched:
		total += float(item[1])
	var wrapped := fposmod(t, maxf(total, 0.001))
	var acc := 0.0
	for i in sched.size():
		var entry: Array = sched[i]
		var dur := float(entry[1])
		if wrapped <= acc + dur or i == sched.size() - 1:
			var next_entry: Array = sched[(i + 1) % sched.size()]
			var elapsed := wrapped - acc
			return {
				"task": entry[0] as StringName,
				"gaze": entry[2] as StringName,
				"elapsed": elapsed,
				"duration": dur,
				"phase": clampf(elapsed / maxf(dur, 0.001), 0.0, 1.0),
				"next_task": next_entry[0] as StringName,
				"next_gaze": next_entry[2] as StringName,
			}
		acc += dur
	return {"task": &"controls_scan", "gaze": &"windshield", "elapsed": 0.0, "duration": 3.0, "phase": 0.0, "next_task": &"controls_scan", "next_gaze": &"windshield"}


func _animate_member(rig: Dictionary, is_copilot: bool, t: float, sched_state: Dictionary, rpm: float, player_heli_pos: Variant) -> StringName:
	var sk: Skeleton3D = rig["sk"]
	if sk == null:
		return &"none"

	var task: StringName = sched_state["task"]
	var gaze_mode: StringName = sched_state["gaze"]
	var elapsed: float = sched_state["elapsed"]
	var dur: float = sched_state["duration"]
	var next_task: StringName = sched_state["next_task"]

	# Smooth reach envelope: 0.48s reach-in, active dwell with button taps/knob turns, 0.48s return-home.
	var reach_w := 0.0
	var active_t := 0.0
	if task != &"controls_scan":
		var in_w := smoothstep(0.0, 0.48, elapsed)
		var out_w := smoothstep(0.0, 0.48, dur - elapsed)
		reach_w = in_w * out_w
		active_t = maxf(0.0, elapsed - 0.42)

	# Gaze-first anticipation: look toward the next panel target 0.30s BEFORE reaching it!
	var effective_gaze := gaze_mode
	var preview_task := task
	if task == &"controls_scan" and next_task != &"controls_scan" and (dur - elapsed) <= 0.32:
		effective_gaze = &"panel_target"
		preview_task = next_task

	# The flying pilot keeps both hands on the controls during approach.
	if not is_copilot:
		reach_w *= _ground_blend
		if _ground_blend < 0.5 and effective_gaze == &"panel_target":
			effective_gaze = &"windshield"

	var side := -1.0 if is_copilot else 1.0
	var lean := Vector3(-4.0, 0.0, 0.0)
	match task:
		&"overhead_switch":
			lean = lean.lerp(Vector3(-2.0, 7.0 * side, 0.0), reach_w)
		&"mfd_button":
			lean = lean.lerp(Vector3(11.0, 5.0 * side, 0.0), reach_w)
		&"center_console":
			lean = lean.lerp(Vector3(11.0, 10.0 * side, 0.0), reach_w)
	_apply_spine3_euler(rig, lean)
	var look := _compute_gaze_angles(effective_gaze, preview_task, is_copilot, t, elapsed, player_heli_pos)
	if effective_gaze == &"outboard_window" and player_heli_pos is Vector3:
		if side * player_heli_pos.x > -0.15:
			effective_gaze = &"player_watch"
	_apply_head_neck_look(rig, look.x, look.y, look.z)
	_follow_bone(rig, "Helmet", rig.head_idx, Vector3.ZERO)
	_follow_bone(rig, "Harness", rig.spine3_idx, rig.harness_offset)

	# Change the hardware only during contact, after the hand has arrived.
	var pulse := smoothstep(0.05, 0.38, active_t) * (1.0 - smoothstep(0.91, 1.28, active_t))
	pulse *= smoothstep(0.97, 1.0, reach_w)
	var press := pulse if task == &"mfd_button" else 0.0
	var flick := pulse if task == &"overhead_switch" else 0.0
	var turn := pulse if task == &"center_console" else 0.0
	_move_part(rig, "TestKey", Basis.IDENTITY, Vector3.FORWARD * (0.012 * press))
	(rig.parts["TestLamp"] as Node3D).visible = press > 0.56
	_move_part(rig, "Switch", Basis(Vector3.RIGHT, lerpf(-0.34, 0.34, flick)))
	_move_part(rig, "Radio", Basis(Vector3.UP, side * turn * 0.75))

	# The two sets of flight controls are linked. Both use the same aircraft clock.
	var pitch := sin(_anim_time * 1.73) * 0.025 * rpm
	var bank := sin(_anim_time * 1.27) * 0.028 * rpm
	_move_part(rig, "Cyclic", Basis.from_euler(Vector3(pitch, 0.0, bank)))
	_move_part(rig, "Collective", Basis(Vector3.RIGHT, sin(_anim_time * 1.07) * 0.026 * rpm))
	_move_part(rig, "SpeedNeedle", Basis(Vector3.FORWARD, deg_to_rad(lerpf(-143, 143, _knots / 200.0))))
	if not is_copilot:
		_move_part(rig, "RotorNeedle", Basis(Vector3.FORWARD, deg_to_rad(lerpf(-143, 143, rpm / 1.2))))

	var control := "Switch"
	var frame := Basis.looking_at(Vector3(-side * 0.13, 0.85, -0.51), Vector3.UP)
	match task:
		&"mfd_button":
			control = "TestKey"
			frame = Basis.looking_at(Vector3(-side * 0.06, 0.04, -1.0), Vector3.UP)
		&"center_console":
			control = "Radio"
			frame = Basis.looking_at(Vector3(-side * 0.40, -0.67, -0.53), Vector3.UP)
			frame = frame * Basis(Vector3.BACK, side * (0.35 + turn * 0.46))
	var contact := _contact(rig, control)
	_place_hand(rig, true, contact, frame, reach_w if not is_copilot else 0.0)
	_place_hand(rig, false, contact, frame, reach_w if is_copilot else 0.0)
	return effective_gaze


# The hardware and marker offsets come from the Blender file. Work entirely in
# helicopter space so translating or banking the aircraft cannot separate a hand
# from its grip. Never move the airframe AnimationPlayer off its door/rotor clip.
static func _move_part(rig: Dictionary, key: String, turn: Basis, offset := Vector3.ZERO) -> void:
	var node: Node3D = rig.parts[key]
	var rest: Transform3D = rig.part_rest[key]
	var frame := Transform3D(turn * rest.basis, rest.origin + offset)
	node.transform = rig.into_model * frame


static func _contact(rig: Dictionary, key: String) -> Vector3:
	var node: Node3D = rig.parts[key]
	return rig.into_heli * (node.transform * rig.contacts[key])


static func _follow_bone(rig: Dictionary, key: String, index: int, offset: Vector3) -> void:
	var sk: Skeleton3D = rig.sk
	var pose: Transform3D = rig.sk_in_heli * sk.get_bone_global_pose(index)
	var delta: Basis = pose.basis * rig.rest_inverse[key]
	var mesh_node: Node3D = rig.parts[key]
	var rest: Transform3D = rig.part_rest[key]
	mesh_node.transform = rig.into_model * Transform3D(delta * rest.basis, pose.origin + delta * offset)


static func _place_hand(rig: Dictionary, left: bool, contact: Vector3, pointing: Basis, weight: float) -> void:
	var key := "L" if left else "R"
	var grip := _contact(rig, "Collective" if left else "Cyclic")
	var hold := Basis.looking_at(Vector3(0.0, -0.85, -0.52), Vector3.UP) if left else Basis.IDENTITY
	var frame := hold.slerp(pointing, weight)
	var grip_offset: Vector3 = rig[key + "_grip_offset"]
	var fingertip: Vector3 = rig[key + "_tip_offset"]
	var wrist := (grip - hold * grip_offset).lerp(contact - pointing * fingertip, weight)
	wrist.y += 0.085 * sin(weight * PI)
	_solve_arm_ik(rig, left, wrist, frame, weight)


static func _compute_gaze_angles(gaze: StringName, target_task: StringName, is_copilot: bool, t: float, elapsed: float, player_heli_pos: Variant) -> Vector3:
	# Character-space conventions on BlankTarkovBase:
	# - yaw_deg > 0 turns head to character Left (+X); < 0 turns to character Right (-X).
	#   * Commander (+X seat): +yaw = Inboard (center/copilot), -yaw = Outboard (starboard window).
	#   * Co-Pilot (-X seat):  +yaw = Outboard (port window),  -yaw = Inboard (center/commander).
	# - pitch_deg > 0 pitches head DOWN; < 0 pitches head UP.
	var inb := -1.0 if is_copilot else 1.0
	var outb := -inb

	match gaze:
		&"panel_target":
			match target_task:
				&"overhead_switch":
					return Vector3(20.0 * inb + sin(t * 2.2) * 3.0, -21.0, 3.0 * inb)
				&"mfd_button":
					return Vector3(6.0 * inb + sin(t * 2.6) * 2.5, 13.0, 0.0)
				&"center_console":
					return Vector3(26.0 * inb, 22.0 + sin(t * 2.0) * 2.0, 4.0 * inb)
				_:
					return Vector3(0.0, 2.0, 0.0)
		&"outboard_window":
			if player_heli_pos is Vector3:
				var pv := player_heli_pos as Vector3
				var same_side := (pv.x < 0.15) if is_copilot else (pv.x > -0.15)
				if same_side:
					var seat_eye := Vector3(-0.555 if is_copilot else 0.555, 1.84, -2.63)
					var dir_h := (pv - seat_eye).normalized()
					# Convert heli vector (forward = -Z, char_left = -X) to character (+Z fwd, +X left)
					var char_dir := Vector3(-dir_h.x, dir_h.y, -dir_h.z)
					var yaw_p := clampf(rad_to_deg(atan2(char_dir.x, maxf(char_dir.z, 0.15))), -46.0, 46.0)
					var pitch_p := clampf(rad_to_deg(-asin(clampf(char_dir.y, -0.8, 0.8))), -16.0, 22.0)
					return Vector3(yaw_p, pitch_p, yaw_p * 0.08)
			var scan_wave := sin(elapsed * 1.45) * 8.0
			return Vector3((38.0 + scan_wave) * outb, 5.5 + cos(elapsed * 1.1) * 3.5, 4.5 * outb)
		&"airspace_sweep":
			var sweep := sin(elapsed * 1.35 - 1.1) * 28.0
			var up_look := -7.5 + cos(elapsed * 1.9) * 4.5
			return Vector3(sweep, up_look, sweep * 0.10)
		&"instruments":
			var gauge_scan := sin(elapsed * 2.4) * 12.0
			return Vector3(gauge_scan + 6.0 * inb, 15.5 + cos(elapsed * 1.8) * 2.5, 0.0)
		&"crew_check":
			var nod := sin(elapsed * 5.2) * 3.5 if elapsed > 0.6 and elapsed < 1.8 else 0.0
			return Vector3(33.0 * inb, 3.0 + nod, 3.5 * inb)
		_:
			return Vector3(sin(t * 0.8) * 12.0, cos(t * 0.6) * 3.5, 0.0)


static func _apply_spine3_euler(rig: Dictionary, deg_xyz: Vector3) -> void:
	var sk: Skeleton3D = rig["sk"]
	var idx: int = rig["spine3_idx"]
	if idx < 0:
		return
	var p_idx := sk.get_bone_parent(idx)
	var p_cur_g := sk.get_bone_global_pose(p_idx).basis if p_idx >= 0 else Basis.IDENTITY
	var p_rest_g := sk.get_bone_global_rest(p_idx).basis if p_idx >= 0 else Basis.IDENTITY
	var spine3_rest_g: Basis = rig["spine3_rest_g"]
	var inh := p_cur_g * p_rest_g.inverse()
	var rj := Basis.from_euler(Vector3(deg_to_rad(deg_xyz.x), deg_to_rad(deg_xyz.y), deg_to_rad(deg_xyz.z)), EULER_ORDER_YXZ)
	var cur_g := (rj * inh * spine3_rest_g).orthonormalized()
	sk.set_bone_pose_rotation(idx, (p_cur_g.inverse() * cur_g).orthonormalized().get_rotation_quaternion())


func _apply_head_neck_look(rig: Dictionary, target_yaw_deg: float, target_pitch_deg: float, target_roll_deg: float) -> void:
	var sk: Skeleton3D = rig["sk"]
	var neck_idx: int = rig["neck_idx"]
	var head_idx: int = rig["head_idx"]
	if neck_idx < 0 or head_idx < 0:
		return

	# Smooth angular exponential damping for natural head inertia
	var cur_angles: Vector3 = rig.get("smoothed_head_deg", Vector3(target_yaw_deg, target_pitch_deg, target_roll_deg))
	var desired := Vector3(target_yaw_deg, target_pitch_deg, target_roll_deg)
	cur_angles = cur_angles.lerp(desired, _gaze_weight)
	rig["smoothed_head_deg"] = cur_angles

	var neck_p_idx := sk.get_bone_parent(neck_idx)
	var neck_p_cur_g := sk.get_bone_global_pose(neck_p_idx).basis if neck_p_idx >= 0 else Basis.IDENTITY
	var neck_p_rest_g := sk.get_bone_global_rest(neck_p_idx).basis if neck_p_idx >= 0 else Basis.IDENTITY
	var neck_rest_g: Basis = rig["neck_rest_g"]
	var head_rest_g: Basis = rig["head_rest_g"]

	# Split 38% onto Neck, 62% onto Head in character space (pitch = X, yaw = Y, roll = Z)
	var neck_rj := Basis.from_euler(Vector3(
		deg_to_rad(cur_angles.y * 0.38),
		deg_to_rad(cur_angles.x * 0.38),
		deg_to_rad(cur_angles.z * 0.35)
	), EULER_ORDER_YXZ)
	var neck_inh := neck_p_cur_g * neck_p_rest_g.inverse()
	var neck_cur_g := (neck_rj * neck_inh * neck_rest_g).orthonormalized()
	sk.set_bone_pose_rotation(neck_idx, (neck_p_cur_g.inverse() * neck_cur_g).orthonormalized().get_rotation_quaternion())

	var head_p_idx := sk.get_bone_parent(head_idx)
	var head_p_cur_g := sk.get_bone_global_pose(head_p_idx).basis if head_p_idx >= 0 else neck_cur_g
	var head_p_rest_g := sk.get_bone_global_rest(head_p_idx).basis if head_p_idx >= 0 else neck_rest_g
	var head_rj := Basis.from_euler(Vector3(
		deg_to_rad(cur_angles.y * 0.62),
		deg_to_rad(cur_angles.x * 0.62),
		deg_to_rad(cur_angles.z * 0.65)
	), EULER_ORDER_YXZ)
	var head_inh := head_p_cur_g * head_p_rest_g.inverse()
	var head_cur_g := (head_rj * head_inh * head_rest_g).orthonormalized()
	sk.set_bone_pose_rotation(head_idx, (head_p_cur_g.inverse() * head_cur_g).orthonormalized().get_rotation_quaternion())


static func _solve_arm_ik(rig: Dictionary, is_left: bool, target_heli: Vector3, hand_frame: Basis, point_blend: float) -> void:
	var sk: Skeleton3D = rig["sk"]
	var side_key := "L" if is_left else "R"
	var collar_idx: int = rig[side_key + "_collar_idx"]
	var upper_idx: int = rig[side_key + "_upper_idx"]
	var fore_idx: int = rig[side_key + "_fore_idx"]
	var palm_idx: int = rig[side_key + "_palm_idx"]
	if upper_idx < 0 or fore_idx < 0 or palm_idx < 0:
		return

	var sk_to_heli: Transform3D = rig["sk_in_heli"]
	var target_sk: Vector3 = sk_to_heli.affine_inverse() * target_heli

	# Update Collarbone from its actual parent (Base HumanRibcage) with subtle shrug on high overhead reaches
	if collar_idx >= 0:
		var cp_idx := sk.get_bone_parent(collar_idx)
		var cp_cur_g := sk.get_bone_global_pose(cp_idx).basis if cp_idx >= 0 else Basis.IDENTITY
		var cp_rest_g := sk.get_bone_global_rest(cp_idx).basis if cp_idx >= 0 else Basis.IDENTITY
		var collar_rest_g: Basis = rig[side_key + "_collar_rest_g"]
		var shrug_z := clampf((target_heli.y - 1.45) * 22.0, 0.0, 10.0) * (1.0 if is_left else -1.0)
		var collar_rj := Basis.from_euler(Vector3(0.0, 0.0, deg_to_rad(shrug_z)), EULER_ORDER_YXZ)
		var collar_cur_g := (collar_rj * (cp_cur_g * cp_rest_g.inverse()) * collar_rest_g).orthonormalized()
		sk.set_bone_pose_rotation(collar_idx, (cp_cur_g.inverse() * collar_cur_g).orthonormalized().get_rotation_quaternion())

	# Exact current shoulder origin in Skeleton3D space
	var shoulder_pos := sk.get_bone_global_pose(upper_idx).origin
	var l1: float = rig[side_key + "_len_upper"]
	var l2: float = rig[side_key + "_len_fore"]
	var to_target := target_sk - shoulder_pos
	var raw_dist := to_target.length()
	var dist := clampf(raw_dist, 0.08, (l1 + l2) * 0.985)
	var dir := to_target / maxf(raw_dist, 0.0001)

	# Outward-down-back elbow pole in Skeleton3D space (+X = char Left, +Y = Up, +Z = Forward)
	var pole := Vector3(0.68 if is_left else -0.68, -0.62, -0.38).normalized()
	var plane_n := dir.cross(pole)
	if plane_n.length_squared() < 0.0001:
		plane_n = dir.cross(Vector3.UP)
	plane_n = plane_n.normalized()
	var bend_perp := plane_n.cross(dir).normalized()

	var cos_a := clampf((l1 * l1 + dist * dist - l2 * l2) / maxf(2.0 * l1 * dist, 0.0001), -1.0, 1.0)
	var sin_a := sqrt(maxf(0.0, 1.0 - cos_a * cos_a))
	var elbow_pos := shoulder_pos + (dir * cos_a + bend_perp * sin_a) * l1

	var u_cur_dir := (elbow_pos - shoulder_pos).normalized()
	var f_cur_dir := ((shoulder_pos + dir * dist) - elbow_pos).normalized()

	var u_rest_dir: Vector3 = rig[side_key + "_u_rest_dir"]
	var f_rest_dir: Vector3 = rig[side_key + "_f_rest_dir"]
	var upper_rest_g: Basis = rig[side_key + "_upper_rest_g"]
	var fore_rest_g: Basis = rig[side_key + "_fore_rest_g"]

	var q_u := Quaternion(u_rest_dir, u_cur_dir)
	var upper_cur_g := (Basis(q_u) * upper_rest_g).orthonormalized()
	var up_idx := sk.get_bone_parent(upper_idx)
	var parent_u_g := sk.get_bone_global_pose(up_idx).basis if up_idx >= 0 else Basis.IDENTITY
	sk.set_bone_pose_rotation(upper_idx, (parent_u_g.inverse() * upper_cur_g).orthonormalized().get_rotation_quaternion())

	var f_inh_dir := (Basis(q_u) * f_rest_dir).normalized()
	var q_f := Quaternion(f_inh_dir, f_cur_dir)
	var fore_cur_g := (Basis(q_f) * Basis(q_u) * fore_rest_g).orthonormalized()
	var fp_idx := sk.get_bone_parent(fore_idx)
	var parent_f_g := sk.get_bone_global_pose(fp_idx).basis if fp_idx >= 0 else upper_cur_g
	sk.set_bone_pose_rotation(fore_idx, (parent_f_g.inverse() * fore_cur_g).orthonormalized().get_rotation_quaternion())

	var hand_pose: Basis = sk_to_heli.basis.inverse() * hand_frame * rig[side_key + "_alignment"]
	var parent_pose := sk.get_bone_global_pose(sk.get_bone_parent(palm_idx)).basis
	var palm := (parent_pose.inverse() * hand_pose).orthonormalized()
	sk.set_bone_pose_rotation(palm_idx, palm.get_rotation_quaternion())
	for entry in rig[side_key + "_digits"]:
		var curl := lerpf(-46.0, 0.0 if entry[1] == 2 else -57.0, point_blend)
		sk.set_bone_pose_rotation(entry[0], entry[2] * Quaternion(Vector3.BACK, deg_to_rad(curl)))


func _build_crew_rig(op_node: Node3D, is_copilot: bool) -> Dictionary:
	var sk := _setup_and_pose_mannequin(op_node, is_copilot)
	if sk == null:
		return {}

	# Compute Skeleton3D transform in UH-60A local space (parent of CockpitPilotCrew)
	var sk_in_heli := Transform3D.IDENTITY
	var heli_root := get_parent()
	var cur: Node = sk
	while cur != null and cur != heli_root:
		if cur is Node3D:
			sk_in_heli = (cur as Node3D).transform * sk_in_heli
		cur = cur.get_parent()

	var spine2_idx := sk.find_bone("Base HumanSpine2")
	var spine3_idx := sk.find_bone("Base HumanSpine3")
	var neck_idx := sk.find_bone("Base HumanNeck")
	var head_idx := sk.find_bone("Base HumanHead")

	var rig := {
		"sk": sk,
		"sk_in_heli": sk_in_heli,
		"spine2_idx": spine2_idx,
		"spine3_idx": spine3_idx,
		"neck_idx": neck_idx,
		"head_idx": head_idx,
		"spine2_rest_g": sk.get_bone_global_rest(spine2_idx).basis if spine2_idx >= 0 else Basis.IDENTITY,
		"spine2_cur_g": sk.get_bone_global_pose(spine2_idx).basis if spine2_idx >= 0 else Basis.IDENTITY,
		"spine3_rest_g": sk.get_bone_global_rest(spine3_idx).basis if spine3_idx >= 0 else Basis.IDENTITY,
		"spine3_cur_g": sk.get_bone_global_pose(spine3_idx).basis if spine3_idx >= 0 else Basis.IDENTITY,
		"neck_rest_g": sk.get_bone_global_rest(neck_idx).basis if neck_idx >= 0 else Basis.IDENTITY,
		"head_rest_g": sk.get_bone_global_rest(head_idx).basis if head_idx >= 0 else Basis.IDENTITY,
	}

	for side in ["L", "R"]:
		var c_idx := sk.find_bone("Base Human%sCollarbone" % side)
		var u_idx := sk.find_bone("Base Human%sUpperarm" % side)
		var f_idx := sk.find_bone("Base Human%sForearm1" % side)
		var p_idx := sk.find_bone("Base Human%sPalm" % side)

		var u_rest := sk.get_bone_global_rest(u_idx)
		var f_rest := sk.get_bone_global_rest(f_idx)
		var p_rest := sk.get_bone_global_rest(p_idx)

		rig[side + "_collar_idx"] = c_idx
		rig[side + "_upper_idx"] = u_idx
		rig[side + "_fore_idx"] = f_idx
		rig[side + "_palm_idx"] = p_idx
		rig[side + "_collar_rest_g"] = sk.get_bone_global_rest(c_idx).basis if c_idx >= 0 else Basis.IDENTITY
		rig[side + "_upper_rest_g"] = u_rest.basis
		rig[side + "_fore_rest_g"] = f_rest.basis
		rig[side + "_palm_rest_g"] = p_rest.basis
		rig[side + "_palm_rest_local"] = sk.get_bone_rest(p_idx).basis.get_rotation_quaternion() if p_idx >= 0 else Quaternion.IDENTITY
		rig[side + "_len_upper"] = u_rest.origin.distance_to(f_rest.origin)
		rig[side + "_len_fore"] = f_rest.origin.distance_to(p_rest.origin)
		rig[side + "_u_rest_dir"] = (f_rest.origin - u_rest.origin).normalized()
		rig[side + "_f_rest_dir"] = (p_rest.origin - f_rest.origin).normalized()

		var digit_list: Array = []
		for d in range(2, 6):
			for seg in range(1, 4):
				var di := sk.find_bone("Base Human%sDigit%d%d" % [side, d, seg])
				if di >= 0:
					digit_list.append([di, d, sk.get_bone_rest(di).basis.get_rotation_quaternion()])
		rig[side + "_digits"] = digit_list

		# Align the palm from the actual index and little finger rest positions.
		# Measure from the wrist to the fingertip and the center of a curled grip.
		var tip := sk.get_bone_global_rest(sk.find_bone("Base Human%sDigit23" % side)).origin
		var base := sk.get_bone_global_rest(sk.find_bone("Base Human%sDigit21" % side)).origin
		var pinky := sk.get_bone_global_rest(sk.find_bone("Base Human%sDigit51" % side)).origin
		var ray := (tip - base).normalized()
		var frame := Basis.looking_at(ray, (base - pinky).normalized()).inverse()
		rig[side + "_alignment"] = frame * p_rest.basis
		# Offset from the last index joint to the contact vertex on the operator glove.
		var tip_pad := Vector3(-0.01265 if side == "L" else 0.01482, -0.01141, 0.00918)
		rig[side + "_tip_offset"] = frame * (tip + tip_pad - p_rest.origin)
		var grip_center := Vector3.ZERO
		for finger in digit_list:
			var bone: int = finger[0]
			sk.set_bone_pose_rotation(bone, finger[2] * Quaternion(Vector3.BACK, deg_to_rad(-46.0)))
		for joint in ["31", "33", "41", "43"]:
			var index := sk.find_bone("Base Human%sDigit%s" % [side, joint])
			grip_center += sk.get_bone_global_pose(index).origin * 0.25
		var grip_local := sk.get_bone_global_pose(p_idx).affine_inverse() * grip_center
		rig[side + "_grip_offset"] = frame * p_rest.basis * grip_local

	var model := get_node_or_null("../UH60A_Model") as Node3D
	if model == null:
		return {}
	var suffix := "L" if is_copilot else "R"
	rig.parts = {}
	rig.part_rest = {}
	rig.contacts = {}
	rig.rest_inverse = {}
	for key in ["Cyclic", "Collective", "TestKey", "TestLamp", "Switch", "Radio", "SpeedNeedle", "RotorNeedle", "Harness", "Helmet"]:
		var label: String = key if key == "RotorNeedle" else key + suffix
		var part := model.find_child(label, true, false) as Node3D
		if part == null:
			push_warning("Missing flight deck part: " + label)
			return {}
		# All cockpit pivots sit directly under the imported airframe datum.
		var datum := part.get_parent() as Node3D
		var to_heli := model.transform * datum.transform
		rig.into_heli = to_heli
		rig.into_model = to_heli.affine_inverse()
		rig.parts[key] = part
		rig.part_rest[key] = to_heli * part.transform
		if key in ["TestKey", "Switch", "Radio", "Cyclic", "Collective"]:
			var marker := part.get_node(label + "Contact") as Node3D
			rig.contacts[key] = marker.position
	rig.rest_inverse["Helmet"] = (sk_in_heli * sk.get_bone_global_rest(head_idx)).basis.inverse()
	rig.rest_inverse["Harness"] = (sk_in_heli * sk.get_bone_global_rest(spine3_idx)).basis.inverse()
	var harness: Transform3D = rig.part_rest["Harness"]
	rig.harness_offset = harness.origin - (sk_in_heli * sk.get_bone_global_pose(spine3_idx)).origin
	return rig


static func _setup_and_pose_mannequin(op_node: Node3D, is_copilot: bool) -> Skeleton3D:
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
	var pose_steps := [
		["Base HumanPelvis", Vector3(5.0, 0.0, 0.0)],
		["Base HumanSpine1", Vector3(2.0, 0.0, 0.0)],
		["Base HumanSpine2", Vector3(-3.0, 0.0, 0.0)],
		["Base HumanSpine3", Vector3(-5.0, 0.0, 0.0)],
		["Base HumanNeck", Vector3(3.0, 0.0, 0.0)],
		["Base HumanHead", Vector3(2.0, -5.0 if is_copilot else 4.0, 0.0)],

		# Seated hips & boots resting on rudder pedals
		["Base HumanLThigh1", Vector3(-82.0, -1.0, -2.0)],
		["Base HumanLThigh2", Vector3(0.0, 0.0, 0.0)],
		["Base HumanLCalf", Vector3(55.5, 0.0, 0.0)],
		["Base HumanLFoot", Vector3(-1.0, 0.0, 0.0)],

		["Base HumanRThigh1", Vector3(-82.0, 1.0, 2.0)],
		["Base HumanRThigh2", Vector3(0.0, 0.0, 0.0)],
		["Base HumanRCalf", Vector3(55.5, 0.0, 0.0)],
		["Base HumanRFoot", Vector3(-1.0, 0.0, 0.0)],

		["Base HumanRCollarbone", Vector3(0.0, -5.0, -6.0)],
		["Base HumanRUpperarm", Vector3(38.0, 26.0, 24.0)],
		["Base HumanRForearm1", Vector3(16.0, 38.0, 0.0)],
		["Base HumanRPalm", Vector3(0.0, 12.0, -28.0)],

		["Base HumanLCollarbone", Vector3(0.0, 4.0, 5.0)],
		["Base HumanLUpperarm", Vector3(42.0, -6.0, -24.0)],
		["Base HumanLForearm1", Vector3(24.0, -10.0, 0.0)],
		["Base HumanLPalm", Vector3(8.0, -6.0, 18.0)],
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
		_propagate_unlisted_descendants(sk, idx, b_rest_g, b_cur_g, desired_global_basis)

	for side in ["L", "R"]:
		for d in range(2, 6):
			for seg in range(1, 4):
				var f_idx := sk.find_bone("Base Human%sDigit%d%d" % [side, d, seg])
				if f_idx >= 0:
					var f_rest := sk.get_bone_rest(f_idx).basis.get_rotation_quaternion()
					var curl := Quaternion(Vector3(0.0, 0.0, 1.0), deg_to_rad(-38.0 if side == "R" else -32.0))
					sk.set_bone_pose_rotation(f_idx, f_rest * curl)

	var pelvis_idx := sk.find_bone("Base HumanPelvis")
	if pelvis_idx >= 0:
		sk.set_bone_pose_position(pelvis_idx, Vector3(0.0, 0.25, -0.02))

	return sk


static func _propagate_unlisted_descendants(sk: Skeleton3D, parent_idx: int, parent_rest_g: Basis, parent_cur_g: Basis, table: Dictionary) -> void:
	var delta := parent_cur_g * parent_rest_g.inverse()
	for bi in sk.get_bone_count():
		if sk.get_bone_parent(bi) == parent_idx:
			var c_rest_g := sk.get_bone_global_rest(bi).basis
			var c_cur_g := (delta * c_rest_g).orthonormalized()
			table[bi] = c_cur_g
			_propagate_unlisted_descendants(sk, bi, c_rest_g, c_cur_g, table)
