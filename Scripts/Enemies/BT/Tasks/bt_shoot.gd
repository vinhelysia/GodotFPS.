extends BTAction

## Shoot the target. Delegates aim-in tightening and body-part selection to C#
## BotTacticsController, reads live 3PV weapon muzzle via HostileNPC, peaks out
## of LOW_COVER during bursts, and preserves all P1 reaction/burst/ammo contracts.

@export var shoot_sound: AudioStream
@export var muzzle_flash_scene: PackedScene
@export var debug_shoot: bool = false

var _fire_timer: float = 0.0
var _reaction_timer: float = 0.0
var _has_reacted: bool = false
var _los_lost_timer: float = 0.0
var _rounds_left_in_burst: int = 0
var _burst_pause_timer: float = 0.0
var _move_while_shooting: bool = false
var _strafe_dir_sign: float = 1.0
var _strafe_flip_timer: float = 0.0

## Layers 1|2|5 — Environment + Interactables (doors/props) + Player.
const SHOT_MASK: int = (1 << 0) | (1 << 1) | (1 << 4)


func _enter() -> void:
	var npc := agent as HostileNPC
	var profile: AIProfile = npc.ai_profile if npc else null
	var now_enter := Time.get_ticks_msec() / 1000.0
	var ready_at: float = float(blackboard.get_var(&"next_shot_ready_at", -999.0, false))
	_fire_timer = maxf((npc.effective_fire_cooldown() if npc else 0.8) * 0.5, ready_at - now_enter)
	_los_lost_timer = 0.0
	_has_reacted = blackboard.get_var(&"combat_reacted", false)
	if not _has_reacted:
		_reaction_timer = blackboard.get_var(&"reaction_remaining", profile.reaction_delay if profile else 0.3)
	_rounds_left_in_burst = 0
	_burst_pause_timer = 0.0
	var has_cover: bool = blackboard.get_var(&"has_cover", false)
	var move_chance: float = profile.move_while_shooting_chance if profile else 0.65
	_move_while_shooting = (not has_cover) and (npc == null or not npc.is_crouching()) and randf() < move_chance
	_strafe_dir_sign = 1.0 if randf() < 0.5 else -1.0
	_strafe_flip_timer = randf_range(1.3, 2.2)
	if npc:
		npc.set_sprinting(false)


func _exit() -> void:
	var npc := agent as HostileNPC
	if npc:
		npc.set_sprinting(false)


func _tick(delta: float) -> Status:
	var target: Variant = blackboard.get_var(&"target", null)
	if not is_instance_valid(target) or not target is Node3D:
		if agent is HostileNPC:
			(agent as HostileNPC).set_aiming(false)
		return FAILURE

	var npc := agent as HostileNPC
	if npc == null:
		return FAILURE
	var profile: AIProfile = npc.ai_profile

	var obs_pos: Vector3 = npc.observed_target_position()
	npc.face_direction(obs_pos)

	var engage_range: float = profile.preferred_engage_range if profile else 18.0
	var range_margin: float = profile.range_margin if profile else 2.0
	var dist: float = npc.global_position.distance_to(obs_pos)
	if dist > engage_range + range_margin:
		npc.set_aiming(false)
		return FAILURE

	var ammo: int = blackboard.get_var(&"ammo", npc.magazine_size())
	if ammo <= 0:
		npc.set_aiming(false)
		return FAILURE

	if not blackboard.get_var(&"can_shoot", false):
		npc.set_aiming(false)
		return FAILURE

	var in_low_cover: bool = blackboard.get_var(&"has_cover", false) and int(blackboard.get_var(&"cover_stance", 0)) == HostileNPC.Stance.CROUCH
	var want_ads: bool = true
	if is_instance_valid(npc.tactics) and npc.tactics.has_method(&"ShouldUseAds"):
		want_ads = bool(npc.tactics.call(&"ShouldUseAds", dist, false, false, profile)) or in_low_cover
	npc.set_sprinting(false)
	npc.set_aiming(want_ads)

	# Peek standing to clear low cover when firing; duck during reaction or burst pause.
	_has_reacted = blackboard.get_var(&"combat_reacted", false)
	if in_low_cover:
		_move_while_shooting = false
		if not _has_reacted or _burst_pause_timer > 0.0:
			npc.set_stance(HostileNPC.Stance.CROUCH)
		else:
			npc.set_stance(HostileNPC.Stance.STAND)

	if _move_while_shooting and _has_reacted and _burst_pause_timer <= 0.0 and not npc.is_crouching():
		_move_and_strafe(npc, obs_pos, dist, engage_range, want_ads, profile, delta)
	else:
		_brake(npc, delta)

	var muzzle_pos := _get_muzzle_pos(npc)
	var aim_pos := _get_aim_pos(target as Node3D, npc)
	var los_grace: float = profile.los_grace if profile else 0.4
	if not _result_hits_target(_cast_ray(npc, muzzle_pos, aim_pos), target as Node3D):
		_los_lost_timer += delta
		if _los_lost_timer >= los_grace:
			npc.set_aiming(false)
			if in_low_cover:
				npc.set_stance(HostileNPC.Stance.CROUCH)
			return FAILURE
		return RUNNING
	_los_lost_timer = 0.0

	if not _has_reacted:
		_reaction_timer = blackboard.get_var(&"reaction_remaining", _reaction_timer) - delta
		blackboard.set_var(&"reaction_remaining", maxf(_reaction_timer, 0.0))
		if _reaction_timer <= 0.0:
			_has_reacted = true
			blackboard.set_var(&"combat_reacted", true)
		return RUNNING

	if _burst_pause_timer > 0.0:
		_burst_pause_timer -= delta
		return RUNNING

	_fire_timer -= delta
	if _fire_timer <= 0.0:
		var cd := npc.effective_fire_cooldown()
		_fire_timer = cd
		if _rounds_left_in_burst <= 0:
			_rounds_left_in_burst = _roll_burst_rounds(npc)
		if not _shoot(npc, target as Node3D, muzzle_pos, dist):
			return FAILURE
		blackboard.set_var(&"next_shot_ready_at", (Time.get_ticks_msec() / 1000.0) + cd)
		npc.notify_weapon_fired()
		ammo -= 1
		blackboard.set_var(&"ammo", ammo)
		var shots: int = blackboard.get_var(&"shots_fired_since_strafe", 0, false)
		blackboard.set_var(&"shots_fired_since_strafe", shots + 1)
		_rounds_left_in_burst -= 1
		if _rounds_left_in_burst <= 0:
			_burst_pause_timer = _roll_burst_pause(npc)
		if ammo <= 0:
			return FAILURE

	return RUNNING


func _roll_burst_rounds(npc: HostileNPC) -> int:
	if npc != null and npc.has_method(&"is_bolt_action_weapon") and npc.is_bolt_action_weapon():
		return 1
	var profile: AIProfile = npc.ai_profile
	var lo: int = profile.burst_rounds_min if profile else 2
	var hi: int = profile.burst_rounds_max if profile else 4
	return randi_range(mini(lo, hi), maxi(lo, hi))


func _roll_burst_pause(npc: HostileNPC) -> float:
	var profile: AIProfile = npc.ai_profile
	var lo: float = profile.burst_pause_min if profile else 0.3
	var hi: float = profile.burst_pause_max if profile else 0.8
	return randf_range(minf(lo, hi), maxf(lo, hi))


func _brake(npc: HostileNPC, delta: float) -> void:
	var rate: float = delta * npc.sprint_speed * 6.0
	npc.velocity.x = move_toward(npc.velocity.x, 0.0, rate)
	npc.velocity.z = move_toward(npc.velocity.z, 0.0, rate)
	if not npc.is_on_floor():
		npc.velocity += npc.get_gravity() * delta
	npc.move_and_slide()


func _move_and_strafe(npc: HostileNPC, threat_pos: Vector3, dist: float, engage_range: float, in_ads: bool, profile: AIProfile, delta: float) -> void:
	_strafe_flip_timer -= delta
	if _strafe_flip_timer <= 0.0:
		_strafe_dir_sign *= -1.0
		_strafe_flip_timer = randf_range(1.3, 2.2)

	var to_threat := threat_pos - npc.global_position
	to_threat.y = 0.0
	if to_threat.length_squared() < 0.001:
		_brake(npc, delta)
		return
	var fwd := to_threat.normalized()
	var right := fwd.cross(Vector3.UP).normalized()

	var radial := 0.0
	if dist < minf(engage_range * 0.45, 5.5):
		radial = -0.35
	elif dist > engage_range * 0.85:
		radial = 0.25

	var move_dir := (right * _strafe_dir_sign + fwd * radial).normalized()
	var ads_mult: float = (profile.ads_move_speed_mult if profile else 0.55) if in_ads else 1.0
	var spd: float = npc.effective_move_speed(npc.walk_speed) * ads_mult

	if not npc.is_on_floor():
		npc.velocity += npc.get_gravity() * delta
	npc.velocity.x = move_toward(npc.velocity.x, move_dir.x * spd, delta * npc.sprint_speed * 4.5)
	npc.velocity.z = move_toward(npc.velocity.z, move_dir.z * spd, delta * npc.sprint_speed * 4.5)
	npc.move_and_slide()


func _get_muzzle_pos(npc: HostileNPC) -> Vector3:
	if npc.has_method(&"get_muzzle_position"):
		return npc.get_muzzle_position()
	var muzzle: Node3D = npc.get_node_or_null("Muzzle")
	if is_instance_valid(muzzle):
		return muzzle.global_position
	return npc.global_position + Vector3(0.0, 1.4, 0.0)


func _get_aim_pos(target: Node3D, npc: HostileNPC = null) -> Vector3:
	if npc and is_instance_valid(npc.tactics) and npc.tactics.has_method(&"SelectAimPosition"):
		var rec_parts: int = blackboard.get_var(&"recognized_parts", 0) if blackboard else 0
		return npc.tactics.call(&"SelectAimPosition", target, rec_parts)
	if target is CogitoPlayer and not target.crouching_collision_shape.disabled:
		return target.crouching_collision_shape.global_position
	return target.global_position + Vector3(0.0, 0.5, 0.0)


func _cast_ray(npc: HostileNPC, from: Vector3, to: Vector3) -> Dictionary:
	var space: PhysicsDirectSpaceState3D = npc.get_world_3d().direct_space_state
	var params := PhysicsRayQueryParameters3D.create(from, to)
	params.exclude = [npc.get_rid()]
	params.collision_mask = SHOT_MASK
	return space.intersect_ray(params)


func _result_hits_target(result: Dictionary, target: Node3D) -> bool:
	if result.is_empty():
		return false
	var hit: Object = result["collider"]
	return hit == target or (hit is Node and target.is_ancestor_of(hit as Node))


func _spread_magnitude(npc: HostileNPC, target: Node3D, aim_dir: Vector3, dist: float) -> float:
	var profile: AIProfile = npc.ai_profile
	var base: float = profile.spread() if profile else 0.5
	var engage_range: float = profile.preferred_engage_range if profile else 18.0

	var dist_t: float = clampf(dist / maxf(engage_range, 0.01), 0.0, 1.0)
	var dist_mult: float = lerpf(1.0, 1.5, dist_t)

	var shooter_speed: float = Vector3(npc.velocity.x, 0.0, npc.velocity.z).length()
	var shooter_mult: float = clampf(1.0 + shooter_speed / 6.0, 1.0, 1.8)

	var target_velocity := Vector3.ZERO
	if "main_velocity" in target:
		target_velocity = target.main_velocity
	elif "velocity" in target:
		target_velocity = target.velocity
	var right := aim_dir.cross(Vector3.UP)
	var lateral_speed: float = 0.0
	if right.length_squared() > 0.0001:
		lateral_speed = absf(Vector3(target_velocity.x, 0.0, target_velocity.z).dot(right.normalized()))
	var target_mult: float = clampf(1.0 + lateral_speed / 4.0, 1.0, 2.0)

	var weapon_mult: float = 1.0
	if npc.equipped_wieldable:
		weapon_mult = npc.equipped_wieldable.get_recoil_multiplier()

	var aim_mult: float = 1.0
	if is_instance_valid(npc.tactics) and npc.tactics.has_method(&"GetAimSpreadMultiplier"):
		aim_mult = npc.tactics.call(&"GetAimSpreadMultiplier", profile)

	return base * dist_mult * shooter_mult * target_mult * weapon_mult * aim_mult


func _shoot(npc: HostileNPC, target: Node3D, muzzle_pos: Vector3, dist: float) -> bool:
	if npc.equipped_wieldable != null and not npc.equipped_wieldable.parts_allow_fire():
		return false
	var aim_pos := _get_aim_pos(target, npc)
	var aim_dir := (aim_pos - muzzle_pos).normalized()
	var spread_magnitude: float = _spread_magnitude(npc, target, aim_dir, dist)
	var damage: float = npc.weapon_damage()

	var right := aim_dir.cross(Vector3.UP).normalized()
	var up := right.cross(aim_dir).normalized()
	var spread := right * randf_range(-spread_magnitude, spread_magnitude) \
				+ up * randf_range(-spread_magnitude * 0.5, spread_magnitude * 0.5)
	var fire_dir := (aim_dir + spread).normalized()

	if npc.equipped_weapon_data == null:
		push_warning("Scav cannot fire without equipped weapon data.")
		return false
	var shot_range: float = npc.equipped_wieldable.get_effective_range() if npc.equipped_wieldable else 50.0
	var projectile := npc.equipped_weapon_data.spawn_projectile(npc.get_tree(), muzzle_pos, fire_dir,
		damage, npc.get_rid(), shot_range, SHOT_MASK, 1.0, npc.equipped_wieldable)
	if projectile == null:
		return false

	if npc.has_method(&"play_weapon_fire_audio"):
		npc.play_weapon_fire_audio(muzzle_pos, shoot_sound)
	elif shoot_sound and is_instance_valid(Audio):
		var asp := Audio.play_sound_3d(shoot_sound, true)
		if is_instance_valid(asp):
			asp.global_position = muzzle_pos

	var se := npc.get_node_or_null("/root/SoundEvents")
	if se:
		se.sound_emitted.emit(muzzle_pos, npc.gunshot_loudness(), &"gunshot", npc)

	if muzzle_flash_scene:
		var flash := muzzle_flash_scene.instantiate() as Node3D
		npc.get_tree().current_scene.add_child(flash)
		flash.global_position = muzzle_pos
		if fire_dir != Vector3.ZERO:
			flash.look_at(muzzle_pos + fire_dir)

	return true
