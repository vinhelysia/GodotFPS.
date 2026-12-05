## Tarkov-authentic weapon obstruction system (EFT 1.3.0.1.48558 TurnAwayEffector + OverlapLn).
## Measures dynamic WeaponLn from GunBase through %Bullet_Point + fitted muzzle/suppressor,
## runs Tarkov's two-stage physics probe (barrel sweep + anti-thin-wall Head->GunBase ray),
## and evaluates TurnAwayPose (Shift / PistolShift / ProneShift), elbow IK shifts, and CameraShift.
class_name WeaponObstruction
extends RefCounted

const _TurnAwayPose = preload("res://Scripts/Weapons/Helpers/eft_turn_away_pose.gd")

## Layer 1 (Environment + live CharacterBody3D NPCs). Excludes Interactables pickups, Corpse, Player.
const ENV_MASK: int = 1 << 0
## Ignore nearly-horizontal surfaces (floors/ramps) when aiming downward.
const FLOOR_NORMAL_DOT: float = 0.65
## Thin swept face depth on the barrel ShapeCast3D.
const BOX_DEPTH: float = 0.02
## Distance behind %Grip_Point to the receiver/shoulder GunBaseTransform origin (stays inside player body).
const GUN_BASE_BEHIND_GRIP_M: float = 0.08
## Max vertical offset between %Grip_Point and %Bullet_Point treated as pistol-grip drop below bore.
const MAX_GRIP_DROP_BELOW_BORE_M: float = 0.14
## Default EFT STOP_AIMING_AT overlap depth in meters (~0.25 * 0.42 m).
const DEFAULT_STOP_AIMING_DEPTH_M: float = 0.10

# Legacy-compatible outputs read by wieldables_sway.gd and snap_trace_collector.gd:
var pos_offset: Vector3 = Vector3.ZERO
var rot_offset_deg: Vector3 = Vector3.ZERO
var grip_local: Vector3 = Vector3.ZERO
var strength: float = 0.0

# Tarkov TurnAwayEffector & FirearmController state:
var rot_basis: Basis = Basis.IDENTITY
var weapon_ln: float = 0.0
var overlap_depth: float = 0.0
var overlap_value: float = 0.0
var stage2_blend: float = 0.0
var overlaps_with_player: bool = false
var allows_blindfire: bool = true
var camera_z_shift: float = 0.0
var left_elbow_shift: Vector3 = Vector3.ZERO
var right_elbow_shift: Vector3 = Vector3.ZERO
var preset_used: int = _TurnAwayPose.Preset.RIFLE


func reset() -> void:
	pos_offset = Vector3.ZERO
	rot_offset_deg = Vector3.ZERO
	rot_basis = Basis.IDENTITY
	grip_local = Vector3.ZERO
	strength = 0.0
	weapon_ln = 0.0
	overlap_depth = 0.0
	overlap_value = 0.0
	stage2_blend = 0.0
	overlaps_with_player = false
	allows_blindfire = true
	camera_z_shift = 0.0
	left_elbow_shift = Vector3.ZERO
	right_elbow_shift = Vector3.ZERO


func tick(
		delta: float,
		cast: ShapeCast3D,
		wieldables: Node3D,
		firearm: Node,
		player: Node3D,
		container_z_shift: float = 0.0
) -> bool:
	var enabled: Variant = firearm.get("enable_obstruction") if firearm != null else null
	if cast == null or wieldables == null or firearm == null or enabled != true:
		_decay(delta, firearm)
		return false

	var geom := _measure_weapon_geometry(wieldables, firearm)
	if geom.is_empty():
		_decay(delta, firearm)
		return false

	weapon_ln = float(geom["weapon_ln"])
	grip_local = geom["grip_local"] as Vector3

	var exclude := _build_exclude(player, cast.get_tree())
	var probe_res := _probe_overlap_ln(
		cast,
		geom["gun_base"] as Vector3,
		geom["dir"] as Vector3,
		weapon_ln,
		geom["box_size"] as Vector2,
		exclude
	)
	var raw_depth := float(probe_res["depth"])
	var hit_player := bool(probe_res["overlaps_with_player"])

	# Tarkov WeaponOverlapping (0x1807a49c0): prevent hip <-> ADS doorframe oscillation
	# by also checking the alternate stance origin while aiming or while ADS is overlap-interrupted.
	var alt_shift := _compute_alternate_ads_hip_shift(firearm)
	if alt_shift.length_squared() > 0.0001:
		var alt_res := _probe_overlap_ln(
			cast,
			(geom["gun_base"] as Vector3) + alt_shift,
			geom["dir"] as Vector3,
			weapon_ln,
			geom["box_size"] as Vector2,
			exclude
		)
		if float(alt_res["depth"]) > raw_depth:
			raw_depth = float(alt_res["depth"])
			hit_player = bool(alt_res["overlaps_with_player"])

	overlap_depth = raw_depth
	overlaps_with_player = hit_player
	allows_blindfire = overlap_depth < _TurnAwayPose.OVERLAP_DEADZONE_M

	# WeaponOverlapView (0x1807a7000): sub-2cm grazes stay in deadzone for pose driving.
	var effective_depth := 0.0 if allows_blindfire else overlap_depth
	var origin_z_shift := 0.0 if allows_blindfire else maxf(0.0, container_z_shift)

	var threshold: float = _TurnAwayPose.PLAYER_OVERLAP_THRESHOLD \
		if overlaps_with_player \
		else _TurnAwayPose.TURN_AWAY_THRESHOLD
	var raw_target := effective_depth / maxf(threshold, 0.001)

	var speed_scale := _smooth_scale(firearm)
	var rate: float = (_TurnAwayPose.IN_SMOOTH_SPEED if raw_target > overlap_value else _TurnAwayPose.OUT_SMOOTH_SPEED) * speed_scale
	overlap_value += (raw_target - overlap_value) * clampf(delta * rate, 0.0, 1.0)

	var fov_deg := _resolve_camera_fov(wieldables, player)
	var fov_scale: float = _TurnAwayPose.compute_fov_scale(fov_deg)
	var normal_fov_scale: float = _TurnAwayPose.compute_normal_fov_scale(fov_scale)

	if overlap_value <= 0.001 and raw_target <= 0.001:
		overlap_value = 0.0
		stage2_blend = 0.0
		strength = 0.0
		pos_offset = Vector3.ZERO
		rot_basis = Basis.IDENTITY
		rot_offset_deg = Vector3.ZERO
		left_elbow_shift = Vector3.ZERO
		right_elbow_shift = Vector3.ZERO
		camera_z_shift = lerpf(camera_z_shift, 0.0, clampf(delta * _TurnAwayPose.BLEND_SPEED, 0.0, 1.0))
		if absf(camera_z_shift) < 0.0002:
			camera_z_shift = 0.0
		return false

	var blend_target := 1.0 if overlap_value > 1.0 else 0.0
	stage2_blend += (blend_target - stage2_blend) * clampf(delta * _TurnAwayPose.BLEND_SPEED * speed_scale, 0.0, 1.0)

	preset_used = _select_preset(firearm, player)
	var pose: Dictionary = _TurnAwayPose.evaluate_wieldables_pose(
		preset_used,
		overlap_value,
		stage2_blend,
		fov_scale,
		origin_z_shift
	)
	pos_offset = pose["pos_offset"] as Vector3
	rot_basis = pose["rot_basis"] as Basis
	rot_offset_deg = pose["rot_offset_deg"] as Vector3
	left_elbow_shift = pose["left_elbow_shift"] as Vector3
	right_elbow_shift = pose["right_elbow_shift"] as Vector3
	strength = overlap_value

	var cam_target: float = _TurnAwayPose.evaluate_camera_z_target(overlap_value, normal_fov_scale)
	camera_z_shift += (cam_target - camera_z_shift) * clampf(delta * _TurnAwayPose.BLEND_SPEED * speed_scale, 0.0, 1.0)
	if absf(camera_z_shift) < 0.0002 and cam_target == 0.0:
		camera_z_shift = 0.0

	var bt_var: Variant = firearm.get("obstruction_ads_break_threshold")
	var break_threshold: float = float(bt_var) if (bt_var is float or bt_var is int) else 0.85
	if break_threshold >= 1.0:
		return false
	var stop_aim_depth := _stop_aiming_depth(firearm)
	# Interrupt active ADS when physical overlap exceeds STOP_AIMING_AT, and gate new ADS
	# entry whenever TurnAway.OverlapValue > READY_TO_AIM_OVERLAP (0.25) per IsHandsReadyToAim.
	return overlap_depth > stop_aim_depth or overlap_value > _TurnAwayPose.READY_TO_AIM_OVERLAP


func _measure_weapon_geometry(wieldables: Node3D, firearm: Node) -> Dictionary:
	var grip_n := firearm.get("grip_point") as Node3D
	var muzzle_n := firearm.get("bullet_point") as Node3D
	if grip_n == null or muzzle_n == null:
		return {}

	var w_inv := wieldables.global_transform.affine_inverse()
	var grip: Vector3 = w_inv * grip_n.global_position
	var muzzle: Vector3 = w_inv * muzzle_n.global_position

	# Align bore rear vertically with the barrel when %Grip_Point sits down on the pistol grip,
	# so short pistols do not angle their probe 20 deg skyward from bottom-of-grip to slide.
	var bore_rear := grip
	if absf(muzzle.z - grip.z) > 0.05 and absf(muzzle.y - grip.y) <= MAX_GRIP_DROP_BELOW_BORE_M:
		bore_rear.y = muzzle.y

	var axis := muzzle - bore_rear
	var axis_len := axis.length()
	if axis_len < 0.04:
		axis = muzzle - grip
		axis_len = axis.length()
		if axis_len < 0.04:
			return {}
		bore_rear = grip

	var dir := axis / axis_len
	var muzzle_ext := 0.0
	if firearm.has_method("get_obstruction_muzzle_extension"):
		muzzle_ext = maxf(0.0, float(firearm.call("get_obstruction_muzzle_extension")))

	var gun_base := bore_rear - dir * GUN_BASE_BEHIND_GRIP_M
	var raw_ln := (muzzle - gun_base).length() + muzzle_ext
	var computed_ln := maxf(_TurnAwayPose.MIN_WEAPON_LN, raw_ln)
	var bs_var: Variant = firearm.get("obstruction_box_size")
	var box_size: Vector2 = bs_var as Vector2 if bs_var is Vector2 else Vector2(0.14, 0.10)

	return {
		"grip_local": _grip_in_wieldables_space(firearm),
		"gun_base": gun_base,
		"dir": dir,
		"weapon_ln": computed_ln,
		"box_size": box_size,
	}


func _probe_overlap_ln(
		cast: ShapeCast3D,
		origin_head_local: Vector3,
		dir_head_local: Vector3,
		length_m: float,
		box_size: Vector2,
		exclude: Array
) -> Dictionary:
	var box := cast.shape as BoxShape3D
	if box == null:
		return {"depth": 0.0, "overlaps_with_player": false}

	box.size = Vector3(maxf(box_size.x, 0.01), maxf(box_size.y, 0.01), BOX_DEPTH)
	var up := Vector3.UP if absf(dir_head_local.dot(Vector3.UP)) < 0.99 else Vector3.BACK
	cast.position = origin_head_local
	cast.basis = Basis.looking_at(dir_head_local, up)
	cast.target_position = Vector3(0.0, 0.0, -length_m)
	cast.collision_mask = ENV_MASK
	cast.collide_with_areas = false

	cast.clear_exceptions()
	for rid: RID in exclude:
		cast.add_exception_rid(rid)
	cast.force_shapecast_update()

	var best_depth := 0.0
	var hit_live_actor := false

	if cast.is_colliding():
		var valid_wall_hit := false
		for i in cast.get_collision_count():
			var n: Vector3 = cast.get_collision_normal(i)
			if n.length_squared() <= 0.0001 or n.normalized().dot(Vector3.UP) <= FLOOR_NORMAL_DOT:
				valid_wall_hit = true
				if _is_live_character_collider(cast.get_collider(i)):
					hit_live_actor = true
				break
		if valid_wall_hit:
			var safe_frac := clampf(cast.get_closest_collision_safe_fraction(), 0.0, 1.0)
			best_depth = maxf(0.0, length_m * (1.0 - safe_frac))

	# Tarkov OverlapLn Probe 2 (0x1807a23f0 lines 211-370): Head centerline -> GunBase raycast.
	# Prevents leaning (Q/E) or corner peeks from pushing GunBase past a thin doorframe/partition.
	var head := cast.get_parent_node_3d()
	var world := cast.get_world_3d()
	if best_depth <= 0.0 and head != null and world != null:
		var head_axis_local := Vector3(0.0, origin_head_local.y, 0.0)
		var from_world := head.to_global(head_axis_local)
		var to_world := head.to_global(origin_head_local)
		var seg_len := from_world.distance_to(to_world)
		if seg_len > 0.01:
			var query := PhysicsRayQueryParameters3D.create(from_world, to_world, ENV_MASK, exclude)
			query.collide_with_areas = false
			query.hit_from_inside = true
			var hit := world.direct_space_state.intersect_ray(query)
			if not hit.is_empty():
				var normal: Vector3 = hit.get("normal", Vector3.ZERO)
				if normal.length_squared() <= 0.0001 or normal.normalized().dot(Vector3.UP) <= FLOOR_NORMAL_DOT:
					var hit_pos: Vector3 = hit["position"]
					var hit_dist := from_world.distance_to(hit_pos)
					best_depth = length_m + maxf(0.0, seg_len - hit_dist)
					hit_live_actor = _is_live_character_collider(hit.get("collider"))

	return {
		"depth": best_depth,
		"overlaps_with_player": hit_live_actor,
	}


func _compute_alternate_ads_hip_shift(firearm: Node) -> Vector3:
	if not (firearm is Node3D):
		return Vector3.ZERO
	var f_node := firearm as Node3D
	var is_aiming: bool = firearm.has_method("is_ads_active") and (firearm.call("is_ads_active") == true)
	var interrupted: bool = (firearm.get("_aiming_interrupted_by_overlap") == true)
	if is_aiming:
		var def_pos: Variant = firearm.get("default_position")
		if def_pos is Vector3:
			return (def_pos as Vector3) - f_node.position
	elif interrupted:
		var ads_pos: Variant = firearm.get("_eff_ads_position")
		if ads_pos is Vector3:
			return (ads_pos as Vector3) - f_node.position
	return Vector3.ZERO


func _select_preset(firearm: Node, player: Node3D) -> int:
	if player != null and (player.get("is_prone") == true):
		return _TurnAwayPose.Preset.PRONE
	if firearm != null:
		var wd: Variant = firearm.get("weapon_data")
		if wd is Resource:
			var scr: Script = (wd as Resource).get_script() as Script
			if scr != null and scr.get_global_name() == &"Pistol_Resource":
				return _TurnAwayPose.Preset.PISTOL
	return _TurnAwayPose.Preset.RIFLE


func _resolve_camera_fov(wieldables: Node3D, player: Node3D) -> float:
	if player != null:
		var cam := player.get_node_or_null("Body/Neck/Head/Eyes/Camera") as Camera3D
		if cam != null:
			return cam.fov
	if wieldables != null and wieldables.get_viewport() != null:
		var vp_cam := wieldables.get_viewport().get_camera_3d()
		if vp_cam != null:
			return vp_cam.fov
	return _TurnAwayPose.FOV_MAX_DEG


func _decay(delta: float, firearm: Node) -> void:
	var scale := _smooth_scale(firearm)
	var w := clampf(delta * _TurnAwayPose.OUT_SMOOTH_SPEED * scale, 0.0, 1.0)
	overlap_depth = 0.0
	overlaps_with_player = false
	allows_blindfire = true
	overlap_value = lerpf(overlap_value, 0.0, w)
	stage2_blend = lerpf(stage2_blend, 0.0, clampf(delta * _TurnAwayPose.BLEND_SPEED * scale, 0.0, 1.0))
	camera_z_shift = lerpf(camera_z_shift, 0.0, clampf(delta * _TurnAwayPose.BLEND_SPEED * scale, 0.0, 1.0))
	if overlap_value <= 0.001 and absf(camera_z_shift) <= 0.0002:
		reset()
		return
	strength = overlap_value
	pos_offset = pos_offset.lerp(Vector3.ZERO, w)
	rot_basis = rot_basis.slerp(Basis.IDENTITY, w).orthonormalized()
	rot_offset_deg = rot_basis.get_euler(EULER_ORDER_YXZ) * (180.0 / PI)
	left_elbow_shift = left_elbow_shift.lerp(Vector3.ZERO, w)
	right_elbow_shift = right_elbow_shift.lerp(Vector3.ZERO, w)


func _is_live_character_collider(collider: Variant) -> bool:
	if not (collider is Node):
		return false
	var cur := collider as Node
	while cur != null:
		if cur.is_in_group("corpse_ragdoll"):
			return false
		if cur.is_in_group("hostile_npc"):
			return cur.process_mode != Node.PROCESS_MODE_DISABLED
		cur = cur.get_parent()
	return false


func _build_exclude(player: Node3D, tree: SceneTree) -> Array:
	var exclude: Array = []
	if player:
		exclude.append(player.get_rid())
		for n in player.find_children("*", "CollisionObject3D", true, false):
			if n is CollisionObject3D:
				exclude.append((n as CollisionObject3D).get_rid())

	if tree == null:
		return exclude

	for ragdoll in tree.get_nodes_in_group("corpse_ragdoll"):
		_exclude_collision_tree(ragdoll, exclude)
	for node in tree.get_nodes_in_group("hostile_npc"):
		if node is CollisionObject3D:
			var co := node as CollisionObject3D
			if co.collision_layer == 0 and co.collision_mask == 0:
				_exclude_collision_tree(node, exclude)
			elif (node as Node).process_mode == Node.PROCESS_MODE_DISABLED:
				_exclude_collision_tree(node, exclude)

	return exclude


func _exclude_collision_tree(root: Node, exclude: Array) -> void:
	if root is CollisionObject3D:
		exclude.append((root as CollisionObject3D).get_rid())
	for n in root.find_children("*", "CollisionObject3D", true, false):
		if n is CollisionObject3D:
			exclude.append((n as CollisionObject3D).get_rid())


func _grip_in_wieldables_space(firearm: Node) -> Vector3:
	var grip_in_gun := Vector3(0.0, -0.06, 0.05)
	if firearm.has_method("get_grip_local_position"):
		grip_in_gun = firearm.get_grip_local_position()
	elif firearm.get("grip_point") is Node3D:
		grip_in_gun = (firearm.get("grip_point") as Node3D).position
	if firearm is Node3D:
		return (firearm as Node3D).transform * grip_in_gun
	return grip_in_gun


func _stop_aiming_depth(firearm: Node) -> float:
	if firearm != null:
		var custom_depth: Variant = firearm.get("obstruction_stop_aiming_depth")
		if custom_depth is float or custom_depth is int:
			return maxf(0.01, float(custom_depth))
	return DEFAULT_STOP_AIMING_DEPTH_M


func _smooth_scale(firearm: Node) -> float:
	if firearm == null:
		return 1.0
	var spd_var: Variant = firearm.get("obstruction_smooth_speed")
	var spd: float = float(spd_var) if (spd_var is float or spd_var is int) else 12.0
	if spd <= 0.0:
		return 1.0
	return clampf(spd / 12.0, 0.5, 3.5)
