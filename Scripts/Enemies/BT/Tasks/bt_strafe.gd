extends BTAction

## Tactical flank & cover-to-cover reposition using C# BotTacticsController.
## Moves toward flanking cover when available, else uses a lateral flank arc
## perpendicular to the threat instead of random 360-degree wandering.

@export var min_distance: float = 3.0
@export var max_distance: float = 5.5
@export var tolerance: float = 0.6
@export var shoot_sound: AudioStream

const SHOT_MASK: int = (1 << 0) | (1 << 1) | (1 << 4)

var _target_pos: Vector3
var _reached: bool = false
var _timeout: float = 2.5
var _target_cover_stance: int = 0
var _moving_to_cover: bool = false
var _flank_fire_timer: float = 0.35


func _enter() -> void:
	_reached = false
	_moving_to_cover = false
	_target_cover_stance = HostileNPC.Stance.STAND
	_timeout = 2.5
	_flank_fire_timer = 0.35

	var npc := agent as HostileNPC
	if npc == null:
		_reached = true
		return

	var threat_pos := npc.observed_target_position()
	var profile: AIProfile = npc.ai_profile
	var radius: float = profile.cover_search_radius if profile else 12.0
	var engage_range: float = profile.preferred_engage_range if profile else 15.0

	if is_instance_valid(npc.tactics):
		var flank_sign: float = npc.tactics.call(&"GetFlankSign")
		var res: Dictionary = npc.tactics.call(&"FindCover", threat_pos, radius, flank_sign, engage_range, false)
		if res.get("found", false) and npc.global_position.distance_to(res["pos"]) >= 1.8:
			_target_pos = res["pos"]
			_moving_to_cover = true
			_target_cover_stance = HostileNPC.Stance.CROUCH if (int(res.get("kind", 0)) == 1 and (profile == null or profile.crouch_in_cover)) else int(res.get("stance", 0))
			npc.tactics.call(&"ReserveCover", _target_pos, 8.0)
			npc.set_stance(HostileNPC.Stance.STAND)
			npc.set_sprinting(true)
			npc.set_aiming(false)
			return

		var flank_pt: Vector3 = npc.tactics.call(&"ComputeFlankPoint", threat_pos, min_distance, max_distance, flank_sign)
		npc.navigation_agent_3d.target_position = flank_pt
		if npc.navigation_agent_3d.is_target_reachable():
			_target_pos = flank_pt
			npc.set_stance(HostileNPC.Stance.STAND)
			npc.set_sprinting(false)
			return

	_target_pos = npc.global_position
	_reached = true


func _exit() -> void:
	var npc := agent as HostileNPC
	if npc:
		npc.set_sprinting(false)
		if _moving_to_cover:
			npc.set_aiming(false)


func _tick(delta: float) -> Status:
	if _reached:
		return _finish()

	var npc := agent as HostileNPC
	if npc == null:
		return FAILURE

	_timeout -= delta
	if _timeout <= 0.0:
		npc.velocity = Vector3.ZERO
		return _finish()

	var nav_agent: NavigationAgent3D = npc.navigation_agent_3d
	nav_agent.target_position = _target_pos

	if nav_agent.is_navigation_finished() or npc.global_position.distance_to(_target_pos) <= tolerance:
		npc.velocity = Vector3.ZERO
		if _moving_to_cover:
			blackboard.set_var(&"has_cover", true)
			blackboard.set_var(&"cover_pos", _target_pos)
			blackboard.set_var(&"cover_stance", _target_cover_stance)
			npc.set_stance(_target_cover_stance)
		npc.update_animations(delta)
		return _finish()

	var next_position := nav_agent.get_next_path_position()
	if not npc.is_on_floor():
		npc.velocity += npc.get_gravity() * delta

	var direction := npc.global_position.direction_to(next_position)
	var obs_pos := npc.observed_target_position()
	if _moving_to_cover and direction.length_squared() > 0.001:
		npc.face_direction(npc.global_position + direction)
		npc.set_sprinting(true)
		npc.set_aiming(false)
	else:
		npc.face_direction(obs_pos)
		npc.set_sprinting(false)
		var threat_dist := npc.global_position.distance_to(obs_pos)
		var want_ads := is_instance_valid(npc.tactics) and npc.tactics.has_method(&"ShouldUseAds") and bool(npc.tactics.call(&"ShouldUseAds", threat_dist, false, false, npc.ai_profile))
		npc.set_aiming(want_ads)
		_try_opportunistic_fire(npc, delta)

	var move_spd := npc.sprint_speed if _moving_to_cover else npc.effective_move_speed(npc.walk_speed * 1.25)
	if direction:
		npc.velocity.x = direction.x * move_spd
		npc.velocity.z = direction.z * move_spd
	else:
		npc.velocity.x = move_toward(npc.velocity.x, 0.0, move_spd)
		npc.velocity.z = move_toward(npc.velocity.z, 0.0, move_spd)

	npc.move_and_slide()
	npc.update_animations(delta)
	return RUNNING


func _try_opportunistic_fire(npc: HostileNPC, delta: float) -> void:
	if not blackboard.get_var(&"can_shoot", false):
		return
	var ammo: int = blackboard.get_var(&"ammo", 0)
	if ammo <= 0 or npc.equipped_weapon_data == null:
		return
	var target: Variant = blackboard.get_var(&"target", null)
	if not is_instance_valid(target) or not target is Node3D:
		return
	_flank_fire_timer -= delta
	if _flank_fire_timer > 0.0:
		return
	_flank_fire_timer = npc.effective_fire_cooldown() * 1.65

	var muzzle := npc.get_muzzle_position()
	var aim_pos := (target as Node3D).global_position + Vector3(0.0, 1.0, 0.0)
	if is_instance_valid(npc.tactics) and npc.tactics.has_method(&"SelectAimPosition"):
		var rec_parts: int = blackboard.get_var(&"recognized_parts", 0)
		aim_pos = npc.tactics.call(&"SelectAimPosition", target, rec_parts)
	var space := npc.get_world_3d().direct_space_state
	var hit := space.intersect_ray(PhysicsRayQueryParameters3D.create(muzzle, aim_pos, SHOT_MASK, [npc.get_rid()]))
	if hit.is_empty():
		return
	var col: Object = hit["collider"]
	if col != target and not (col is Node and (target as Node).is_ancestor_of(col as Node)):
		return

	var base_dir := (aim_pos - muzzle).normalized()
	var right := base_dir.cross(Vector3.UP).normalized()
	var up := right.cross(base_dir).normalized()
	var sp: float = (npc.ai_profile.spread() if npc.ai_profile else 0.45) * 1.25
	var fire_dir := (base_dir + right * randf_range(-sp, sp) + up * randf_range(-sp * 0.5, sp * 0.5)).normalized()
	var shot_range: float = npc.equipped_wieldable.get_effective_range() if npc.equipped_wieldable else 50.0
	var proj := npc.equipped_weapon_data.spawn_projectile(npc.get_tree(), muzzle, fire_dir,
		npc.weapon_damage(), npc.get_rid(), shot_range, SHOT_MASK, 1.0, npc.equipped_wieldable)
	if proj == null:
		return
	npc.notify_weapon_fired()
	blackboard.set_var(&"ammo", ammo - 1)
	if shoot_sound and is_instance_valid(Audio):
		Audio.play_sound_3d(shoot_sound, false).global_position = muzzle


func _finish() -> Status:
	if agent is HostileNPC:
		(agent as HostileNPC).set_sprinting(false)
		if _moving_to_cover:
			(agent as HostileNPC).set_aiming(false)
	blackboard.set_var(&"shots_fired_since_strafe", 0)
	return SUCCESS
