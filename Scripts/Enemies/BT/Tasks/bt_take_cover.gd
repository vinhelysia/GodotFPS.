extends BTAction

## Seeks tactical cover via C# BotTacticsController when under fire and exposed.
## Returns FAILURE immediately if already in cover or if no cover exists in the
## area so open-ground combat never stalls.

@export var arrival_tolerance: float = 0.65

var _active: bool = false
var _cover_pos: Vector3 = Vector3.ZERO
var _cover_stance: int = 0
var _timeout: float = 3.5


func _enter() -> void:
	_active = false
	_timeout = 3.5

	var npc := agent as HostileNPC
	if npc == null or not is_instance_valid(npc.tactics):
		return

	var now := Time.get_ticks_msec() / 1000.0
	var under_fire_until: float = blackboard.get_var(&"under_fire_until", -999.0)
	if now > under_fire_until:
		return

	var threat := npc.observed_target_position()
	var current_kind: int = npc.tactics.call(&"IsPositionInCover", npc.global_position, threat)
	if current_kind != 0:
		blackboard.set_var(&"has_cover", true)
		blackboard.set_var(&"cover_pos", npc.global_position)
		if current_kind == 1 and (npc.ai_profile == null or npc.ai_profile.crouch_in_cover):
			npc.set_stance(HostileNPC.Stance.CROUCH)
			blackboard.set_var(&"cover_stance", HostileNPC.Stance.CROUCH)
		blackboard.set_var(&"under_fire_until", -999.0)
		return

	var profile: AIProfile = npc.ai_profile
	var radius: float = profile.cover_search_radius if profile else 12.0
	var engage_range: float = profile.preferred_engage_range if profile else 15.0
	var flank_sign: float = npc.tactics.call(&"GetFlankSign")
	var res: Dictionary = npc.tactics.call(&"FindCover", threat, radius, flank_sign, engage_range, false)
	if not res.get("found", false):
		# Open area with no cover: clear under-fire flag so CombatActions proceeds to shoot.
		blackboard.set_var(&"under_fire_until", -999.0)
		return

	_cover_pos = res["pos"]
	_cover_stance = HostileNPC.Stance.CROUCH if (int(res.get("kind", 0)) == 1 and (profile == null or profile.crouch_in_cover)) else int(res.get("stance", 0))
	npc.tactics.call(&"ReserveCover", _cover_pos, 8.0)
	_active = true
	npc.set_stance(HostileNPC.Stance.STAND)
	npc.set_aiming(false)
	npc.set_sprinting(true)


func _exit() -> void:
	if agent is HostileNPC:
		(agent as HostileNPC).set_sprinting(false)


func _tick(delta: float) -> Status:
	if not _active:
		return FAILURE

	var npc := agent as HostileNPC
	if npc == null:
		return FAILURE

	_timeout -= delta
	var flat_dist := Vector2(npc.global_position.x - _cover_pos.x, npc.global_position.z - _cover_pos.z).length()
	if flat_dist <= arrival_tolerance or _timeout <= 0.0:
		npc.velocity.x = 0.0
		npc.velocity.z = 0.0
		if not npc.is_on_floor():
			npc.velocity += npc.get_gravity() * delta
		npc.move_and_slide()
		blackboard.set_var(&"has_cover", true)
		blackboard.set_var(&"cover_pos", _cover_pos)
		blackboard.set_var(&"cover_stance", _cover_stance)
		blackboard.set_var(&"under_fire_until", -999.0)
		npc.set_sprinting(false)
		npc.set_stance(_cover_stance)
		return SUCCESS

	var nav: NavigationAgent3D = npc.navigation_agent_3d
	nav.target_position = _cover_pos
	var next_pos: Vector3 = nav.get_next_path_position() if nav.is_target_reachable() else _cover_pos
	var dir := next_pos - npc.global_position
	dir.y = 0.0
	dir = dir.normalized() if dir.length_squared() > 0.0001 else (_cover_pos - npc.global_position).normalized()

	npc.set_sprinting(true)
	npc.face_direction(npc.global_position + dir)
	if not npc.is_on_floor():
		npc.velocity += npc.get_gravity() * delta
	npc.velocity.x = dir.x * npc.sprint_speed
	npc.velocity.z = dir.z * npc.sprint_speed
	npc.move_and_slide()
	return RUNNING
