extends BTAction

## Fires short suppression bursts at a recently vacated last_known_pos when direct
## LOS is lost within suppress_window. Delegates clearance validation to C# BotTacticsController.

@export var shoot_sound: AudioStream

const SHOT_MASK: int = (1 << 0) | (1 << 1) | (1 << 4)

var _skip: bool = false
var _rounds_left: int = 0
var _fire_timer: float = 0.0


func _enter() -> void:
	_skip = true
	var npc := agent as HostileNPC
	if npc == null or npc.equipped_weapon_data == null or not is_instance_valid(npc.tactics):
		return
	if npc.has_method(&"is_bolt_action_weapon") and npc.is_bolt_action_weapon():
		return
	if blackboard.get_var(&"can_shoot", false, false):
		return
	if not blackboard.get_var(&"has_last_known", false, false):
		return

	var ammo: int = blackboard.get_var(&"ammo", 0)
	if ammo <= 2:
		return

	var now := Time.get_ticks_msec() / 1000.0
	if now < blackboard.get_var(&"suppress_until", -999.0):
		return

	var profile: AIProfile = npc.ai_profile
	var window: float = profile.suppress_window if profile else 3.0
	var last_seen: float = blackboard.get_var(&"last_seen_time", -999.0)
	if (now - last_seen) > window:
		return

	var engage_range: float = profile.preferred_engage_range if profile else 15.0
	var range_margin: float = profile.range_margin if profile else 2.0
	var lk_pos: Vector3 = blackboard.get_var(&"last_known_pos", Vector3.ZERO)
	var muzzle_pos: Vector3 = npc.get_muzzle_position()
	if not npc.tactics.call(&"CanSuppressPosition", muzzle_pos, lk_pos, engage_range, range_margin):
		return

	_skip = false
	_rounds_left = mini(randi_range(2, 3), ammo - 1)
	_fire_timer = 0.05


func _tick(delta: float) -> Status:
	if _skip:
		return FAILURE
	if blackboard.get_var(&"can_shoot", false, false):
		return FAILURE

	var npc := agent as HostileNPC
	if npc == null or npc.equipped_weapon_data == null:
		return FAILURE

	var lk_pos: Vector3 = blackboard.get_var(&"last_known_pos", npc.global_position)
	npc.face_direction(lk_pos)

	var rate := delta * npc.sprint_speed * 6.0
	npc.velocity.x = move_toward(npc.velocity.x, 0.0, rate)
	npc.velocity.z = move_toward(npc.velocity.z, 0.0, rate)
	if not npc.is_on_floor():
		npc.velocity += npc.get_gravity() * delta
	npc.move_and_slide()

	_fire_timer -= delta
	if _fire_timer <= 0.0 and _rounds_left > 0:
		_fire_timer = npc.effective_fire_cooldown()
		if _fire_suppression_round(npc, lk_pos):
			_rounds_left -= 1
			var ammo: int = blackboard.get_var(&"ammo", 0)
			blackboard.set_var(&"ammo", maxi(ammo - 1, 0))
			npc.notify_weapon_fired()
		else:
			return FAILURE

	if _rounds_left <= 0:
		var now := Time.get_ticks_msec() / 1000.0
		blackboard.set_var(&"suppress_until", now + 1.5)
		return SUCCESS

	return RUNNING


func _fire_suppression_round(npc: HostileNPC, lk_pos: Vector3) -> bool:
	if npc.equipped_wieldable != null and not npc.equipped_wieldable.parts_allow_fire():
		return false
	var muzzle_pos := npc.get_muzzle_position()
	var aim_pos := lk_pos + Vector3.UP * 1.1
	var aim_dir := (aim_pos - muzzle_pos).normalized()
	var base_spread: float = npc.ai_profile.spread() if npc.ai_profile else 0.4
	var spread_mag := maxf(base_spread * 1.35, 0.10)
	var right := aim_dir.cross(Vector3.UP).normalized()
	var up := right.cross(aim_dir).normalized()
	var fire_dir := (aim_dir + right * randf_range(-spread_mag, spread_mag) + up * randf_range(-spread_mag * 0.4, spread_mag * 0.4)).normalized()

	var shot_range: float = npc.equipped_wieldable.get_effective_range() if npc.equipped_wieldable else 50.0
	var proj := npc.equipped_weapon_data.spawn_projectile(
		npc.get_tree(), muzzle_pos, fire_dir, npc.weapon_damage(), npc.get_rid(), shot_range, SHOT_MASK, 1.0, npc.equipped_wieldable)
	if proj == null:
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
	return true
