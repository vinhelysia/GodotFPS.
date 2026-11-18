extends Node3D
class_name ScavPerception

## SENSOR ONLY — writes blackboard, never calls goto or moves the agent.
## Alert is a time-latch: after verified sight or an attributed hit, COMBAT holds for
## ai_profile.combat_hold seconds after the last contact. Brief
## FOV/LOS flicker cannot drop alert to PATROL because the latch is time-based.
##
## Vision/hearing/alert TUNING lives on the host's `ai_profile` (AIProfile
## Resource) so different factions feel different without touching this script.

@export_group("Targeting")
@export_flags_3d_physics var los_mask: int = 3
@export var target_group: StringName = &"Player"

# Tag only glass-only StaticBody3D colliders; excluding a RID skips all its shapes.
const AI_VISION_TRANSPARENT_GROUP: StringName = &"ai_vision_transparent"
const MAX_TRANSPARENT_PANES: int = 4
const VISION_SAMPLE_HEIGHTS: Array[float] = [1.6, 1.0, 0.4]

@export_group("Debug")
@export var debug_perception: bool = false

enum Alert { RELAXED = 0, SUSPICIOUS = 1, COMBAT = 2 }

# Fallback tuning used only if ai_profile is left unassigned (e.g. mid-setup).
const _DEFAULT_FOV_DEGREES: float = 110.0
const _DEFAULT_SIGHT_RANGE: float = 25.0
const _DEFAULT_EYE_HEIGHT: float = 1.6
const _DEFAULT_HEAR_K: float = 0.6
const _DEFAULT_COMBAT_HEARING_LOUDNESS: float = 30.0
const _DEFAULT_COMBAT_HOLD: float = 4.0
const _DEFAULT_CALLOUT_LOUDNESS: float = 35.0
const _DEFAULT_TIME_TO_DETECT_CLOSE: float = 0.2
const _DEFAULT_TIME_TO_DETECT_FAR: float = 2.0
const _DEFAULT_DETECT_DECAY_PER_SEC: float = 0.5

## Player HUD awareness, 0..1, from the strongest body sample or a recent hit.
var _detection: float = 0.0

var _host: HostileNPC
var _bb: Blackboard
var _prev_alert: int = -1
## Sequence avoids merging hits with the same millisecond timestamp.
var _last_processed_hit: int = 0
## Runtime-only observations, keyed by instance ID; weak refs permit corpse cleanup.
var enemy_memory: Dictionary = {}
@export var target_switch_margin: float = 0.2


func _ready() -> void:
	_host = get_parent() as HostileNPC
	if _host == null:
		push_error("ScavPerception must be a child of a HostileNPC.")
		set_physics_process(false)
		return

	# So the player's detection HUD can poll every active sensor in one group.
	add_to_group(&"npc_perception")

	var bt := _host.get_node_or_null("BTPlayer")
	if bt:
		_bb = bt.blackboard

	var se := get_node_or_null("/root/SoundEvents")
	if se:
		se.sound_emitted.connect(_on_sound_emitted)

## Stops all external lifecycle hooks before the dead HostileNPC is freed.
func shutdown() -> void:
	set_process(false)
	set_physics_process(false)
	remove_from_group(&"npc_perception")
	var se := get_node_or_null("/root/SoundEvents")
	if se and se.sound_emitted.is_connected(_on_sound_emitted):
		se.sound_emitted.disconnect(_on_sound_emitted)

func _physics_process(delta: float) -> void:
	if _bb == null:
		var bt := _host.get_node_or_null("BTPlayer")
		if bt == null:
			return
		_bb = bt.blackboard

	_check_hit_reaction()
	var now: float = Time.get_ticks_msec() / 1000.0
	var selected: Variant = _bb.get_var(&"target", null)
	# Investigation completion consumes stale observations; only new sight restores them.
	if not _bb.get_var(&"has_last_known", false) and _prev_alert == Alert.SUSPICIOUS:
		if is_instance_valid(selected) and enemy_memory.has(selected.get_instance_id()):
			enemy_memory[selected.get_instance_id()].investigated = true
	_update_observations(delta, now)
	var t := _select_target(selected, now)
	var can_see_target := false
	var can_shoot_target := false
	_detection = 0.0
	for record: Dictionary in enemy_memory.values():
		var actor: Node = record.actor.get_ref()
		if is_instance_valid(actor) and actor.is_in_group(&"Player"):
			_detection = maxf(_detection, record.detection)
	if t != null:
		var record: Dictionary = enemy_memory[t.get_instance_id()]
		can_see_target = record.visible
		can_shoot_target = record.can_shoot
		if selected != t:
			_bb.set_var(&"combat_reacted", false)
			_bb.set_var(&"reaction_remaining", _host.ai_profile.reaction_delay if _host.ai_profile else 0.3)
			_bb.set_var(&"shots_fired_since_strafe", 0)
		_bb.set_var(&"target", t)
		# Legacy blackboard key is the combat contact latch; record.last_seen is vision only.
		_bb.set_var(&"last_seen_time", record.last_contact)
		if not record.investigated:
			_bb.set_var(&"has_last_known", true)
			_bb.set_var(&"last_known_pos", record.position)
	else:
		_bb.set_var(&"target", null)
		_bb.set_var(&"last_seen_time", -999.0)
	_bb.set_var(&"target_visible", can_see_target)
	_bb.set_var(&"can_shoot", can_shoot_target)
	_bb.set_var(&"detection_level", _detection)

	# --- Alert (time-latch — immune to brief LOS flicker) ---
	var last_seen: float = _bb.get_var(&"last_seen_time", -999.0)
	var has_lk: bool = _bb.get_var(&"has_last_known", false)

	var alert: int
	if (now - last_seen) <= _combat_hold():
		alert = Alert.COMBAT
	elif has_lk:
		alert = Alert.SUSPICIOUS
	else:
		alert = Alert.RELAXED
		_bb.set_var(&"target", null)
		_bb.set_var(&"has_last_known", false)
		_bb.set_var(&"combat_reacted", false)
		_bb.set_var(&"shots_fired_since_strafe", 0)

	_bb.set_var(&"alert", alert)

	# Squad callout — shouted once, on the RELAXED/SUSPICIOUS -> COMBAT rising
	# edge only (never every tick while already in COMBAT).
	if alert == Alert.COMBAT and _prev_alert != Alert.COMBAT:
		_emit_squad_callout()

	if debug_perception and alert != _prev_alert:
		var names: PackedStringArray = ["RELAXED", "SUSPICIOUS", "COMBAT"]
		print("[%s] %s  visible=%s  det=%.2f  has_lk=%s  dt_seen=%.1fs" % [
			_host.name, names[alert], can_see_target, _detection, has_lk,
			now - last_seen if last_seen > -999.0 else INF,
		])
	_prev_alert = alert


func _check_hit_reaction() -> void:
	if _host.hit_sequence == _last_processed_hit:
		return
	_last_processed_hit = _host.hit_sequence
	var attacker: Node = _host.last_attacker.get_ref() if _host.last_attacker else null
	if not is_instance_valid(attacker) or not attacker is Node3D or attacker == _host:
		return
	if not attacker is HostileNPC and not attacker.is_in_group(&"Player"):
		return
	# Friendly fire does not rewrite faction allegiance. Neutral actors may retaliate.
	var other_faction: Faction = attacker.faction if attacker is HostileNPC else _host.player_faction
	if _host.faction != null and _host.faction.get_disposition_towards(other_faction) == Faction.Disposition.FRIENDLY:
		return
	var record := _memory_for(attacker)
	record.retaliating = true
	record.hit_detection = 1.0
	record.last_contact = Time.get_ticks_msec() / 1000.0
	record.observed_at = record.last_contact
	record.source = &"hit"
	record.position = attacker.global_position + Vector3(randf_range(-3.0, 3.0), 0, randf_range(-3.0, 3.0))
	record.investigated = false


func _memory_for(actor: Node3D) -> Dictionary:
	var id := actor.get_instance_id()
	if not enemy_memory.has(id):
		var levels := PackedFloat64Array()
		levels.resize(VISION_SAMPLE_HEIGHTS.size())
		enemy_memory[id] = {"actor": weakref(actor), "detection": 0.0, "hit_detection": 0.0, "visible": false,
			"part_levels": levels, "recognized_parts": 0, "can_shoot": false,
			"last_seen": -999.0, "last_contact": -999.0, "observed_at": -999.0, "source": &"none", "position": Vector3.ZERO, "retaliating": false, "investigated": true}
	return enemy_memory[id]


func _update_observations(delta: float, now: float) -> void:
	var candidates := get_tree().get_nodes_in_group(target_group)
	candidates.append_array(get_tree().get_nodes_in_group(&"hostile_npc"))
	for candidate in candidates:
		if candidate is Node3D and _host.is_hostile_to_actor(candidate):
			_memory_for(candidate)
	for id: int in enemy_memory.keys():
		var record: Dictionary = enemy_memory[id]
		var actor: Node3D = record.actor.get_ref() as Node3D
		if not is_instance_valid(actor) or actor.is_queued_for_deletion() or (not record.retaliating and not _host.is_hostile_to_actor(actor)):
			enemy_memory.erase(id)
			continue
		_update_sight(record, actor, _sample_visible_parts(actor), delta, now)


func _update_sight(record: Dictionary, actor: Node3D, clear_parts: int, delta: float, now: float) -> void:
	var levels: PackedFloat64Array = record.part_levels
	# Each bit stays set from full recognition until its own sample decays to zero.
	var recognized: int = record.recognized_parts
	var gain := _detection_gain_rate(actor, global_position.distance_to(actor.global_position)) * delta if clear_parts else 0.0
	var decay := maxf(0.0, _detect_decay_per_sec()) * delta
	var clear_level := 0.0
	var strongest_level := 0.0
	for index in VISION_SAMPLE_HEIGHTS.size():
		var part := 1 << index
		if clear_parts & part:
			levels[index] = minf(1.0, levels[index] + gain)
			clear_level = maxf(clear_level, levels[index])
			if levels[index] == 1.0:
				recognized |= part
		else:
			levels[index] = maxf(0.0, levels[index] - decay)
			if levels[index] == 0.0:
				recognized &= ~part
		strongest_level = maxf(strongest_level, levels[index])
	record.part_levels = levels
	record.recognized_parts = recognized
	record.hit_detection = maxf(0.0, record.hit_detection - decay)
	record.detection = maxf(strongest_level, record.hit_detection)
	record.visible = clear_parts != 0
	record.can_shoot = (clear_parts & recognized) != 0
	if record.can_shoot or clear_level >= 0.4:
		record.position = actor.global_position
		record.source = &"vision"
		record.observed_at = now
		record.investigated = false
	if record.can_shoot:
		record.last_seen = now
		record.last_contact = now


func _target_score(record: Dictionary, now: float) -> float:
	if record.investigated:
		return -1.0
	var score: float = record.detection + (1.0 if now - record.last_contact <= _combat_hold() else 0.0)
	score += 0.5 if record.visible else 0.0
	score += 0.5 if record.retaliating else 0.0
	return score + 1.0 / (1.0 + global_position.distance_to(record.position))


func _select_target(current: Variant, now: float) -> Node3D:
	var best: Node3D = null
	var best_score := -1.0
	if is_instance_valid(current) and current is Node3D and enemy_memory.has(current.get_instance_id()):
		var record: Dictionary = enemy_memory[current.get_instance_id()]
		best_score = _target_score(record, now)
		if best_score >= 0.0:
			best = current
	for record: Dictionary in enemy_memory.values():
		var score := _target_score(record, now)
		if score > best_score + (target_switch_margin if best != null else 0.0):
			best = record.actor.get_ref() as Node3D
			best_score = score
	return best


## Detection gain per second while actively visible. Scales from
## time_to_detect_close (near) to time_to_detect_far (at sight_range), then
## sped up further if the target is moving fast (e.g. sprinting).
func _detection_gain_rate(target: Node3D, dist: float) -> float:
	var t: float = clampf(dist / maxf(_sight_range(), 0.01), 0.0, 1.0)
	var base_time: float = lerpf(_time_to_detect_close(), _time_to_detect_far(), t)

	var target_speed: float = 0.0
	if "main_velocity" in target:
		target_speed = (target.main_velocity as Vector3).length()
	elif "velocity" in target:
		target_speed = (target.velocity as Vector3).length()
	# Sprinting (~6 m/s in this project) roughly halves the time needed.
	var movement_mult: float = clampf(1.0 + target_speed / 6.0, 1.0, 2.5)

	var effective_time: float = maxf(base_time / movement_mult, 0.01)
	return 1.0 / effective_time


## Shouts "contact!" the moment this NPC enters COMBAT. Only same-faction
## listeners react to it (see _on_voice_callout) — other factions don't
## understand/care about someone else's callout.
func _emit_squad_callout() -> void:
	var se := get_node_or_null("/root/SoundEvents")
	if se:
		se.sound_emitted.emit(global_position, _callout_loudness(), &"voice", _host)


func _can_see(target: Node3D) -> bool:
	return _sample_visible_parts(target) != 0


func _sample_visible_parts(target: Node3D) -> int:
	var eye := global_position + Vector3.UP * _eye_height()
	var to_t := target.global_position - eye
	if to_t.length() > _sight_range():
		return 0

	var forward := -_host.global_transform.basis.z
	var flat := Vector3(to_t.x, 0.0, to_t.z)
	if flat.length_squared() > 0.0001:
		if rad_to_deg(forward.angle_to(flat.normalized())) > _fov_degrees() * 0.5:
			return 0

	var clear_parts := 0
	for index in VISION_SAMPLE_HEIGHTS.size():
		if _los_clear(eye, _aim_point(target, VISION_SAMPLE_HEIGHTS[index]), target):
			clear_parts |= 1 << index
	return clear_parts


func _aim_point(target: Node3D, height: float) -> Vector3:
	if height >= 1.5:
		var h: Variant = target.get("head")
		if h is Node3D and is_instance_valid(h):
			return (h as Node3D).global_position
	return target.global_position + Vector3.UP * height


func _los_clear(from: Vector3, to: Vector3, target: Node3D) -> bool:
	var space := get_world_3d().direct_space_state
	var params := PhysicsRayQueryParameters3D.create(from, to)
	params.collision_mask = los_mask
	params.exclude = [_host.get_rid()]
	for pane_count in range(MAX_TRANSPARENT_PANES + 1):
		var hit := space.intersect_ray(params)
		if hit.is_empty():
			return true
		var c: Object = hit["collider"]
		# Preserve target and hitbox-child acceptance after each skipped pane.
		if c == target:
			return true
		if c is Node:
			var cn := c as Node
			if target.is_ancestor_of(cn):
				return true
		if c is StaticBody3D and c.is_in_group(AI_VISION_TRANSPARENT_GROUP):
			if pane_count == MAX_TRANSPARENT_PANES:
				return false
			var excluded := params.exclude
			excluded.append(hit["rid"])
			params.exclude = excluded
			continue
		return false
	return false


func _on_sound_emitted(pos: Vector3, loudness: float, kind: StringName, emitter: Node) -> void:
	if emitter == _host or (emitter != null and _host.is_ancestor_of(emitter)):
		return
	if _bb == null:
		return
	if kind == &"voice":
		_on_voice_callout(pos, emitter)
		return

	if is_instance_valid(emitter) and (emitter is HostileNPC or emitter.is_in_group(&"Player")):
		var record: Dictionary = enemy_memory.get(emitter.get_instance_id(), {})
		if not _host.is_hostile_to_actor(emitter) and not record.get("retaliating", false):
			return
	var alert: int = _bb.get_var(&"alert", Alert.RELAXED)
	if alert == Alert.COMBAT and loudness < _combat_hearing_loudness():
		return

	var hear_k: float = _hear_k()
	var dist: float = global_position.distance_to(pos)
	if dist > loudness * hear_k:
		return

	var now: float = Time.get_ticks_msec() / 1000.0
	if emitter is Node3D and (emitter is HostileNPC or emitter.is_in_group(&"Player")):
		var record := _memory_for(emitter)
		# Hearing is an observation, never a visibility or combat-latch refresh.
		if alert != Alert.COMBAT:
			record.position = pos
			record.observed_at = now
			record.source = &"hearing"
			record.investigated = false
	_bb.set_var(&"heard_pos", pos)
	_bb.set_var(&"heard_time", now)
	_bb.set_var(&"has_last_known", true)

	# Vision owns last_known_pos in COMBAT; hearing updates it otherwise.
	if alert != Alert.COMBAT:
		_bb.set_var(&"last_known_pos", pos)

	if debug_perception:
		print("[%s] HEARD loudness=%.0f dist=%.1f/%.1fm" % [
			_host.name, loudness, dist, loudness * hear_k,
		])


## Squad callout: only same-faction listeners react, and only up to
## SUSPICIOUS (never full COMBAT — last_seen_time is deliberately untouched,
## so the COMBAT time-latch can't fire from this alone). Since this can never
## push alert to COMBAT by itself, it can never trigger ANOTHER callout
## emission either (callouts only fire on the COMBAT rising edge) — no
## infinite echo chains between squadmates.
func _on_voice_callout(pos: Vector3, emitter: Node) -> void:
	var emitter_npc := emitter as HostileNPC
	if emitter_npc == null or emitter_npc.faction == null or _host.faction == null:
		return
	if emitter_npc.faction != _host.faction:
		return

	var dist: float = global_position.distance_to(pos)
	if dist > _callout_loudness() * _hear_k():
		return

	var alert: int = _bb.get_var(&"alert", Alert.RELAXED)
	if alert == Alert.COMBAT:
		return

	_bb.set_var(&"has_last_known", true)
	_bb.set_var(&"last_known_pos", pos)

	if debug_perception:
		print("[%s] SQUAD CALLOUT from %s -> SUSPICIOUS" % [_host.name, emitter_npc.name])


# ── Profile-driven tuning (with fallbacks if ai_profile is unassigned) ────────

func _fov_degrees() -> float:
	return _host.ai_profile.fov_degrees if _host.ai_profile else _DEFAULT_FOV_DEGREES

func _sight_range() -> float:
	return _host.ai_profile.sight_range if _host.ai_profile else _DEFAULT_SIGHT_RANGE

func _eye_height() -> float:
	return _host.ai_profile.eye_height if _host.ai_profile else _DEFAULT_EYE_HEIGHT

func _hear_k() -> float:
	return _host.ai_profile.hear_k if _host.ai_profile else _DEFAULT_HEAR_K

func _combat_hearing_loudness() -> float:
	return _host.ai_profile.combat_hearing_loudness if _host.ai_profile else _DEFAULT_COMBAT_HEARING_LOUDNESS

func _combat_hold() -> float:
	return _host.ai_profile.combat_hold if _host.ai_profile else _DEFAULT_COMBAT_HOLD

func _callout_loudness() -> float:
	return _host.ai_profile.callout_loudness if _host.ai_profile else _DEFAULT_CALLOUT_LOUDNESS

func _time_to_detect_close() -> float:
	return _host.ai_profile.time_to_detect_close if _host.ai_profile else _DEFAULT_TIME_TO_DETECT_CLOSE

func _time_to_detect_far() -> float:
	return _host.ai_profile.time_to_detect_far if _host.ai_profile else _DEFAULT_TIME_TO_DETECT_FAR

func _detect_decay_per_sec() -> float:
	return _host.ai_profile.detect_decay_per_sec if _host.ai_profile else _DEFAULT_DETECT_DECAY_PER_SEC

func _is_hostile() -> bool:
	return _host.is_hostile_to_player()


# ── Public (read by the player's detection HUD) ───────────────────────────────

## Current detection accumulator, 0..1 (0 = unseen, 1 = fully spotted).
func detection_level() -> float:
	return _detection

## Only hostile sensors should light up the player's "being spotted" indicator.
func is_hostile_sensor() -> bool:
	if _is_hostile():
		return true
	for record: Dictionary in enemy_memory.values():
		var actor: Node = record.actor.get_ref()
		if is_instance_valid(actor) and actor.is_in_group(&"Player") and record.retaliating:
			return true
	return false
