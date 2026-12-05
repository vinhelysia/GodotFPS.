extends BTAction

## Navigate the NPC to a position stored in the Blackboard.
## Stands while advancing, releases stale cover, and enforces search_timeout
## when investigating a SUSPICIOUS last_known_pos.

@export var position_var: StringName = &"last_known_pos"
@export var speed_var: StringName = &""
@export var tolerance: float = 1.0

const STUCK_TIMEOUT := 2.5
const PROGRESS_EPSILON := 0.15

var _last_progress_pos: Vector3 = Vector3.INF
var _last_dest: Vector3 = Vector3.INF
var _stuck_time: float = 0.0


func _enter() -> void:
	_stuck_time = 0.0
	_last_dest = Vector3.INF
	_last_progress_pos = Vector3.INF

	var npc := agent as HostileNPC
	if npc:
		npc.set_stance(HostileNPC.Stance.STAND)
		npc.set_aiming(false)
		npc.set_sprinting(false)
		blackboard.set_var(&"has_cover", false)
		if is_instance_valid(npc.tactics):
			npc.tactics.call(&"ReleaseCover")
		if int(blackboard.get_var(&"alert", 0, false)) == ScavPerception.Alert.SUSPICIOUS:
			blackboard.set_var(&"search_started_at", Time.get_ticks_msec() / 1000.0)


func _exit() -> void:
	if agent is HostileNPC:
		(agent as HostileNPC).set_sprinting(false)
		(agent as HostileNPC).set_aiming(false)


func _tick(delta: float) -> Status:
	var dest: Variant = blackboard.get_var(position_var, null)
	if not dest is Vector3:
		return FAILURE

	var npc: CogitoNPC = agent as CogitoNPC
	if npc == null:
		return FAILURE

	if npc is HostileNPC and int(blackboard.get_var(&"alert", 0, false)) == ScavPerception.Alert.SUSPICIOUS:
		var started: float = blackboard.get_var(&"search_started_at", -999.0, false)
		var timeout: float = npc.ai_profile.search_timeout if npc.ai_profile else 10.0
		if started > 0.0 and (Time.get_ticks_msec() / 1000.0 - started) >= timeout:
			blackboard.set_var(&"has_last_known", false)
			npc.velocity = Vector3.ZERO
			return FAILURE

	var nav_agent: NavigationAgent3D = npc.navigation_agent_3d
	nav_agent.target_position = dest

	if not nav_agent.is_target_reachable():
		var nav_map := nav_agent.get_navigation_map()
		if nav_map.is_valid() and NavigationServer3D.map_get_iteration_id(nav_map) > 0:
			var snapped_dest := NavigationServer3D.map_get_closest_point(nav_map, dest)
			if snapped_dest.distance_to(dest) <= 4.0:
				dest = snapped_dest
				nav_agent.target_position = dest

	if nav_agent.is_navigation_finished() or npc.global_position.distance_to(dest) <= tolerance:
		npc.velocity = Vector3.ZERO
		npc.update_animations(delta)
		return SUCCESS

	if not nav_agent.is_target_reachable():
		npc.velocity = Vector3.ZERO
		npc.update_animations(delta)
		return FAILURE

	if dest != _last_dest:
		_last_dest = dest
		_last_progress_pos = npc.global_position
		_stuck_time = 0.0
	elif npc.global_position.distance_to(_last_progress_pos) >= PROGRESS_EPSILON:
		_last_progress_pos = npc.global_position
		_stuck_time = 0.0
	else:
		_stuck_time += delta
		if _stuck_time >= STUCK_TIMEOUT:
			npc.velocity = Vector3.ZERO
			npc.update_animations(delta)
			_stuck_time = 0.0
			return FAILURE

	var next_position := nav_agent.get_next_path_position()
	if not npc.is_on_floor():
		npc.velocity += npc.get_gravity() * delta

	var direction := npc.global_position.direction_to(next_position)
	var face_dir := Vector3(
		npc.global_position.x + npc.velocity.x,
		npc.global_position.y,
		npc.global_position.z + npc.velocity.z,
	)

	var speed: float = npc.move_speed
	if speed_var != &"":
		speed = blackboard.get_var(speed_var, npc.move_speed)
	elif npc is HostileNPC:
		var alert_lvl: int = int(blackboard.get_var(&"alert", 0, false))
		var conf: float = float(blackboard.get_var(&"memory_confidence", 0.0, false))
		if alert_lvl >= ScavPerception.Alert.COMBAT:
			speed = lerpf(npc.walk_speed, npc.sprint_speed, 0.80)
		elif conf >= 0.70:
			speed = lerpf(npc.walk_speed, npc.sprint_speed, 0.45)

	if npc is HostileNPC:
		(npc as HostileNPC).set_aiming(false)
		(npc as HostileNPC).set_sprinting(speed >= npc.sprint_speed * 0.9)

	if direction:
		npc.face_direction(face_dir)
		npc.velocity.x = direction.x * speed
		npc.velocity.z = direction.z * speed
	else:
		npc.velocity.x = move_toward(npc.velocity.x, 0.0, speed)
		npc.velocity.z = move_toward(npc.velocity.z, 0.0, speed)

	npc.move_and_slide()
	npc.update_animations(delta)
	return RUNNING
