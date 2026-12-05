extends BTAction

## Heading-aware sector sweep at the investigation point:
## - Orients first along the target's last observed escape heading (`last_seen_dir`)
## - Probes `predicted_target_pos` and a lateral flank offset on the navmesh when available
## - Sweeps four tactical angles (0°, +52°, -52°, +115°) before clearing `has_last_known`
## Preemption by a higher-priority COMBAT guard is handled by the reactive root BTSelector.

@export var look_time: float = 4.0

const SWEEP_ANGLES := [0.0, 52.0, -52.0, 115.0]

var _timer: float = 0.0
var _phase_timer: float = 0.0
var _angle_idx: int = 0
var _base_dir: Vector3 = Vector3.FORWARD
var _sector_waypoints: Array[Vector3] = []
var _waypoint_idx: int = 0


func _enter() -> void:
	_timer = look_time
	_phase_timer = maxf(look_time / float(SWEEP_ANGLES.size()), 0.75)
	_angle_idx = 0
	_sector_waypoints.clear()
	_waypoint_idx = 0

	var npc := agent as CogitoNPC
	if npc == null:
		return

	var seen_dir: Vector3 = blackboard.get_var(&"last_seen_dir", Vector3.ZERO, false)
	seen_dir.y = 0.0
	if seen_dir.length_squared() > 0.01:
		_base_dir = seen_dir.normalized()
	else:
		var fwd := -npc.global_transform.basis.z
		fwd.y = 0.0
		_base_dir = fwd.normalized() if fwd.length_squared() > 0.0001 else Vector3.FORWARD

	if npc is HostileNPC and npc.navigation_agent_3d != null:
		var hnpc := npc as HostileNPC
		var max_pts: int = hnpc.ai_profile.search_sweep_points if hnpc.ai_profile else 2
		var nav_map: RID = hnpc.navigation_agent_3d.get_navigation_map()
		if max_pts > 0 and nav_map.is_valid() and NavigationServer3D.map_get_iteration_id(nav_map) > 0:
			var pred: Variant = blackboard.get_var(&"predicted_target_pos", null, false)
			if pred is Vector3 and (pred as Vector3).is_finite():
				var pvec := pred as Vector3
				var d := hnpc.global_position.distance_to(pvec)
				if d > 1.1 and d <= 7.5:
					var snap_pred := NavigationServer3D.map_get_closest_point(nav_map, pvec)
					if snap_pred.distance_to(pvec) <= 1.6 and absf(snap_pred.y - hnpc.global_position.y) <= 1.2:
						_sector_waypoints.append(snap_pred)
			if _sector_waypoints.size() < max_pts:
				var uncert: float = float(blackboard.get_var(&"memory_uncertainty", 0.0, false))
				var probe_dist := clampf(maxf(uncert, 2.0), 1.8, 3.4)
				var flank_candidate := hnpc.global_position + _base_dir.rotated(Vector3.UP, deg_to_rad(38.0)) * probe_dist
				var snap_flank := NavigationServer3D.map_get_closest_point(nav_map, flank_candidate)
				if snap_flank.distance_to(flank_candidate) <= 1.5 and absf(snap_flank.y - hnpc.global_position.y) <= 1.2:
					_sector_waypoints.append(snap_flank)


func _exit() -> void:
	if agent is HostileNPC:
		(agent as HostileNPC).set_sprinting(false)


func _tick(delta: float) -> Status:
	var npc: CogitoNPC = agent as CogitoNPC
	if npc == null:
		return FAILURE

	_timer -= delta
	if _timer <= 0.0:
		blackboard.set_var(&"has_last_known", false)
		npc.velocity.x = 0.0
		npc.velocity.z = 0.0
		return SUCCESS

	_phase_timer -= delta
	if _phase_timer <= 0.0:
		_phase_timer = maxf(look_time / float(SWEEP_ANGLES.size()), 0.75)
		_angle_idx = (_angle_idx + 1) % SWEEP_ANGLES.size()

	var moved_sector := false
	if _waypoint_idx < _sector_waypoints.size() and npc.navigation_agent_3d != null:
		var wp := _sector_waypoints[_waypoint_idx]
		if Vector2(npc.global_position.x - wp.x, npc.global_position.z - wp.z).length() <= 0.85:
			_waypoint_idx += 1
		else:
			var nav := npc.navigation_agent_3d
			nav.target_position = wp
			if nav.is_target_reachable():
				var next_pos := nav.get_next_path_position()
				var dir := next_pos - npc.global_position
				dir.y = 0.0
				if dir.length_squared() > 0.001:
					dir = dir.normalized()
					var spd: float = npc.walk_speed * 0.75
					npc.velocity.x = dir.x * spd
					npc.velocity.z = dir.z * spd
					moved_sector = true
			else:
				_waypoint_idx += 1

	var angle: float = SWEEP_ANGLES[_angle_idx]
	var look_target := npc.global_position + _base_dir.rotated(Vector3.UP, deg_to_rad(angle)).normalized() * 5.0
	npc.face_direction(look_target)

	if not moved_sector:
		var rate: float = delta * npc.sprint_speed * 6.0
		npc.velocity.x = move_toward(npc.velocity.x, 0.0, rate)
		npc.velocity.z = move_toward(npc.velocity.z, 0.0, rate)
	if not npc.is_on_floor():
		npc.velocity += npc.get_gravity() * delta
	npc.move_and_slide()
	npc.update_animations(delta)
	return RUNNING
