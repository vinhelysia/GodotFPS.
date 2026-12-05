extends BTAction

## Retreat to cover or safe distance when mag AND reserve ammo are both empty.
## Delegates cover/retreat math to C# BotTacticsController.

@export var arrival_tolerance: float = 0.7

var _skip: bool = false
var _dest: Vector3 = Vector3.ZERO
var _has_cover_dest: bool = false
var _timeout: float = 4.0


func _enter() -> void:
	_skip = false
	_has_cover_dest = false
	_timeout = 4.0

	var npc := agent as HostileNPC
	if npc == null:
		_skip = true
		return

	var ammo: int = blackboard.get_var(&"ammo", 0)
	var no_reserve: bool = blackboard.get_var(&"no_reserve_ammo", false)
	if ammo > 0 or not no_reserve:
		_skip = true
		return

	var threat_pos := npc.observed_target_position()
	var profile: AIProfile = npc.ai_profile
	var radius: float = profile.cover_search_radius if profile else 12.0
	var engage_range: float = profile.preferred_engage_range if profile else 15.0

	if is_instance_valid(npc.tactics):
		var res: Dictionary = npc.tactics.call(&"FindCover", threat_pos, radius, 0.0, engage_range, true)
		if res.get("found", false):
			_dest = res["pos"]
			_has_cover_dest = true
			npc.tactics.call(&"ReserveCover", _dest, 8.0)
			blackboard.set_var(&"cover_pos", _dest)
			blackboard.set_var(&"has_cover", true)
			blackboard.set_var(&"cover_stance", HostileNPC.Stance.CROUCH)
		else:
			_dest = npc.tactics.call(&"ComputeRetreatPoint", threat_pos, engage_range + 6.0)
	else:
		_dest = npc.global_position + (npc.global_position - threat_pos).normalized() * 8.0

	npc.set_stance(HostileNPC.Stance.STAND)
	npc.set_aiming(false)
	npc.set_sprinting(true)


func _exit() -> void:
	if agent is HostileNPC:
		(agent as HostileNPC).set_sprinting(false)


func _tick(delta: float) -> Status:
	if _skip:
		return FAILURE

	var npc := agent as HostileNPC
	if npc == null:
		return FAILURE

	var ammo: int = blackboard.get_var(&"ammo", 0)
	var no_reserve: bool = blackboard.get_var(&"no_reserve_ammo", false)
	if ammo > 0 or not no_reserve:
		npc.set_sprinting(false)
		return FAILURE

	var threat_pos := npc.observed_target_position()
	_timeout -= delta

	var dist := npc.global_position.distance_to(_dest)
	if dist <= arrival_tolerance or _timeout <= 0.0:
		npc.velocity.x = 0.0
		npc.velocity.z = 0.0
		if not npc.is_on_floor():
			npc.velocity += npc.get_gravity() * delta
		npc.move_and_slide()
		npc.set_sprinting(false)
		npc.set_stance(HostileNPC.Stance.CROUCH)
		npc.face_direction(threat_pos)
		return RUNNING

	var nav: NavigationAgent3D = npc.navigation_agent_3d
	nav.target_position = _dest
	var next_pos: Vector3 = nav.get_next_path_position() if nav.is_target_reachable() else _dest
	var dir := next_pos - npc.global_position
	dir.y = 0.0
	if dir.length_squared() > 0.0001:
		dir = dir.normalized()
	else:
		dir = (_dest - npc.global_position)
		dir.y = 0.0
		dir = dir.normalized() if dir.length_squared() > 0.0001 else Vector3.ZERO

	npc.set_stance(HostileNPC.Stance.STAND)
	npc.set_sprinting(true)
	npc.face_direction(npc.global_position + dir if dir != Vector3.ZERO else threat_pos)
	if not npc.is_on_floor():
		npc.velocity += npc.get_gravity() * delta
	npc.velocity.x = dir.x * npc.sprint_speed
	npc.velocity.z = dir.z * npc.sprint_speed
	npc.move_and_slide()
	return RUNNING
