extends BTAction

## Reloads weapon while seeking nearby cover (or retreating via
## _move_while_reloading when no cover exists). Preserves _move_while_reloading
## signature for ai_check.gd and finite-ammo reserve semantics.

@export var reload_sound: AudioStream

var _timer: float = 0.0
var _skip: bool = false
var _cover_dest: Vector3 = Vector3.ZERO
var _has_cover_dest: bool = false


func _enter() -> void:
	var npc := agent as HostileNPC
	var mag_size: int = npc.magazine_size() if npc else 5
	var ammo: int = blackboard.get_var(&"ammo", mag_size)
	var reloading: bool = blackboard.get_var(&"reloading", false)
	if ammo > 0 and not reloading:
		_skip = true
		return

	if npc and npc.pockets != null and not npc.has_reserve_ammo():
		blackboard.set_var(&"no_reserve_ammo", true)
		_skip = true
		return

	_skip = false
	_has_cover_dest = false
	blackboard.set_var(&"reloading", true)
	if npc:
		npc.set_aiming(false)
		npc.set_sprinting(false)
	_timer = npc.ai_profile.reload_time if npc and npc.ai_profile else 2.5

	if npc and is_instance_valid(npc.tactics):
		var threat := npc.observed_target_position()
		var kind: int = npc.tactics.call(&"IsPositionInCover", npc.global_position, threat)
		if kind != 0:
			_cover_dest = npc.global_position
			_has_cover_dest = true
		else:
			var radius: float = npc.ai_profile.cover_search_radius if npc.ai_profile else 12.0
			var engage_range: float = npc.ai_profile.preferred_engage_range if npc.ai_profile else 15.0
			var res: Dictionary = npc.tactics.call(&"FindCover", threat, radius, 0.0, engage_range, true)
			if res.get("found", false):
				_cover_dest = res["pos"]
				_has_cover_dest = true
				npc.tactics.call(&"ReserveCover", _cover_dest, _timer + 3.0)
				blackboard.set_var(&"cover_pos", _cover_dest)
				blackboard.set_var(&"has_cover", true)
				blackboard.set_var(&"cover_stance", HostileNPC.Stance.CROUCH)

	if npc and npc.has_method(&"play_weapon_reload_audio"):
		npc.play_weapon_reload_audio(_timer, reload_sound)
	elif npc and reload_sound and is_instance_valid(Audio):
		var asp := Audio.play_sound_3d(reload_sound, true)
		if is_instance_valid(asp):
			asp.global_position = npc.global_position


func _exit() -> void:
	var npc := agent as HostileNPC
	if npc and not _skip and _timer > 0.0 and npc.has_method(&"cancel_weapon_reload_audio"):
		npc.cancel_weapon_reload_audio()


func _tick(delta: float) -> Status:
	if _skip:
		return FAILURE

	var npc: HostileNPC = agent as HostileNPC

	_timer -= delta
	if _timer <= 0.0:
		var mag_size: int = npc.magazine_size() if npc else 5
		if npc and npc.pockets != null:
			var refill: int = npc.take_reserve_ammo(mag_size)
			blackboard.set_var(&"ammo", refill)
			blackboard.set_var(&"no_reserve_ammo", refill <= 0)
		else:
			blackboard.set_var(&"ammo", mag_size)
			blackboard.set_var(&"no_reserve_ammo", false)
		blackboard.set_var(&"reloading", false)
		return SUCCESS

	if npc:
		if _has_cover_dest:
			_move_to_cover_while_reloading(npc, delta)
		else:
			_move_while_reloading(npc, delta)

	return RUNNING


func _move_to_cover_while_reloading(npc: HostileNPC, delta: float) -> void:
	npc.face_direction(npc.observed_target_position())
	if not npc.is_on_floor():
		npc.velocity += npc.get_gravity() * delta

	var flat_dist := Vector2(npc.global_position.x - _cover_dest.x, npc.global_position.z - _cover_dest.z).length()
	if flat_dist <= 0.65:
		var rate: float = delta * npc.sprint_speed * 6.0
		npc.velocity.x = move_toward(npc.velocity.x, 0.0, rate)
		npc.velocity.z = move_toward(npc.velocity.z, 0.0, rate)
		npc.set_stance(HostileNPC.Stance.CROUCH)
	else:
		npc.set_stance(HostileNPC.Stance.STAND)
		var nav: NavigationAgent3D = npc.navigation_agent_3d
		nav.target_position = _cover_dest
		var next_pos: Vector3 = nav.get_next_path_position() if nav.is_target_reachable() else _cover_dest
		var dir := next_pos - npc.global_position
		dir.y = 0.0
		dir = dir.normalized() if dir.length_squared() > 0.0001 else (_cover_dest - npc.global_position).normalized()
		npc.velocity.x = dir.x * npc.sprint_speed
		npc.velocity.z = dir.z * npc.sprint_speed

	npc.move_and_slide()
	npc.update_animations(delta)


func _move_while_reloading(npc: HostileNPC, delta: float) -> void:
	var target: Variant = blackboard.get_var(&"target", null, false)
	var move_dir := Vector3.ZERO
	if is_instance_valid(target) and target is Node3D:
		move_dir = npc.global_position - npc.observed_target_position()
		move_dir.y = 0.0
		if move_dir.length_squared() > 0.0001:
			move_dir = move_dir.normalized()
		else:
			move_dir = Vector3.ZERO
		npc.face_direction(npc.observed_target_position())

	if not npc.is_on_floor():
		npc.velocity += npc.get_gravity() * delta

	if move_dir != Vector3.ZERO:
		npc.velocity.x = move_dir.x * npc.walk_speed
		npc.velocity.z = move_dir.z * npc.walk_speed
	else:
		var rate: float = delta * npc.sprint_speed * 6.0
		npc.velocity.x = move_toward(npc.velocity.x, 0.0, rate)
		npc.velocity.z = move_toward(npc.velocity.z, 0.0, rate)

	npc.move_and_slide()
	npc.update_animations(delta)
