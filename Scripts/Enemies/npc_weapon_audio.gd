extends Node3D
class_name NpcWeaponAudio
## Pooled 3D spatialized Escape-from-Tarkov weapon audio for HostileNPC:
## - Resolves per-caliber / per-weapon unsuppressed & suppressed EFT gunshot WAVs
## - Uses a fixed ring-pool of AudioStreamPlayer3D voices (zero per-shot node allocations or leaks!)
## - Applies wall-occlusion low-pass muffling between muzzle and active listener Camera3D
## - Schedules 3-stage weapon-matched reload foley (mag_out -> mag_in -> bolt_rack) + bolt-action cycle

const SHOT_POOL_SIZE: int = 4
const FOLEY_POOL_SIZE: int = 2

const STREAM_PATHS := {
	&"akm_loud": "res://Assets/SFX/Firearm/AKM/akm_close_outdoor_01.wav",
	&"akm_silenced": "res://Assets/SFX/Firearm/AKM/akm_close_outdoor_silenced_01.wav",
	&"akm_mag_out": "res://Assets/SFX/Firearm/AKM/akm_magout_metal.wav",
	&"akm_mag_in": "res://Assets/SFX/Firearm/AKM/akm_magin_metal.wav",
	&"akm_bolt": "res://Assets/SFX/Firearm/AKM/ak74_slider_down.wav",

	&"val_silenced": "res://Assets/SFX/Firearm/AS_VAL/vss_outdoor_close_01.wav",
	&"val_mag_out": "res://Assets/SFX/Firearm/AS_VAL/val_magout.wav",
	&"val_mag_in": "res://Assets/SFX/Firearm/AS_VAL/val_magin.wav",
	&"val_bolt": "res://Assets/SFX/Firearm/AS_VAL/val_boltin.wav",

	&"m700_loud": "res://Assets/SFX/Firearm/M700/rem700_outdoor_close1.wav",
	&"m700_silenced": "res://Assets/SFX/Firearm/M700/rem700_outdoor_silenced_close.wav",
	&"bolt_open": "res://Assets/SFX/Firearm/SKS/weap_bolt_handle_out.wav",
	&"bolt_close": "res://Assets/SFX/Firearm/SKS/weap_bolt_handle_in.wav",

	&"mp153_loud": "res://Assets/SFX/Firearm/MP153/mp153_fire_01.wav",
	&"mp153_silenced": "res://Assets/SFX/Firearm/MP153/mp153_fire_silenced.wav",
	&"mp153_shell": "res://Assets/SFX/Firearm/MP153/mp153_shell_in_01.wav",
	&"mp153_bolt": "res://Assets/SFX/Firearm/MP153/mp153_bolt_forward.wav",

	&"sks_loud": "res://Assets/SFX/Firearm/SKS/sks_fire_close.wav",
	&"sks_silenced": "res://Assets/SFX/Firearm/SKS/sks_fire_silenced_close.wav",
	&"sks_mag_out": "res://Assets/SFX/Firearm/SKS/sks_mag_out.wav",
	&"sks_mag_in": "res://Assets/SFX/Firearm/SKS/sks_mag_in.wav",
	&"sks_bolt": "res://Assets/SFX/Firearm/SKS/sks_slider_down.wav",

	&"usp_loud": "res://Assets/SFX/Firearm/usp_fire_close.wav",
}

static var _stream_cache: Dictionary = {}
static var _live_instances: int = 0

var _shot_pool: Array[AudioStreamPlayer3D] = []
var _foley_pool: Array[AudioStreamPlayer3D] = []
var _shot_cursor: int = 0
var _foley_cursor: int = 0
var _pending_foley_events: Array[Dictionary] = []

var shots_played: int = 0
var reloads_played: int = 0
var last_played_stream_path: String = ""
var last_was_suppressed: bool = false
var last_was_occluded: bool = false


static func _get_stream(key: StringName) -> AudioStream:
	if _stream_cache.has(key):
		return _stream_cache[key] as AudioStream
	var p: String = STREAM_PATHS.get(key, "")
	if p.is_empty() or not ResourceLoader.exists(p):
		return null
	var st := ResourceLoader.load(p) as AudioStream
	if st != null:
		_stream_cache[key] = st
	return st


static func clear_shared_cache() -> void:
	_stream_cache.clear()


func _enter_tree() -> void:
	_live_instances += 1


func _exit_tree() -> void:
	_live_instances = maxi(0, _live_instances - 1)
	if _live_instances == 0:
		_stream_cache.clear()


func _ready() -> void:
	var target_bus := &"SFX" if AudioServer.get_bus_index(&"SFX") >= 0 else &"Master"
	for i in SHOT_POOL_SIZE:
		var asp := AudioStreamPlayer3D.new()
		asp.name = "ShotVoice_%d" % i
		asp.bus = target_bus
		asp.attenuation_model = AudioStreamPlayer3D.ATTENUATION_INVERSE_DISTANCE
		asp.panning_strength = 1.15
		asp.max_polyphony = 1
		add_child(asp)
		_shot_pool.append(asp)

	for j in FOLEY_POOL_SIZE:
		var fasp := AudioStreamPlayer3D.new()
		fasp.name = "FoleyVoice_%d" % j
		fasp.bus = target_bus
		fasp.attenuation_model = AudioStreamPlayer3D.ATTENUATION_INVERSE_DISTANCE
		fasp.unit_size = 7.0
		fasp.max_distance = 28.0
		fasp.panning_strength = 1.0
		add_child(fasp)
		_foley_pool.append(fasp)
	set_process(false)


func _process(delta: float) -> void:
	if _pending_foley_events.is_empty():
		set_process(false)
		return
	var remaining: Array[Dictionary] = []
	for ev in _pending_foley_events:
		var t_left: float = float(ev["delay"]) - delta
		if t_left <= 0.0:
			_play_foley_stream(ev["stream"] as AudioStream, float(ev.get("pitch", 1.0)))
		else:
			ev["delay"] = t_left
			remaining.append(ev)
	_pending_foley_events = remaining
	if _pending_foley_events.is_empty():
		set_process(false)


func cancel_reload_foley() -> void:
	_pending_foley_events.clear()
	set_process(false)
	for fasp in _foley_pool:
		if is_instance_valid(fasp) and fasp.playing:
			fasp.stop()


func shutdown() -> void:
	_pending_foley_events.clear()
	set_process(false)
	for asp in _shot_pool:
		if is_instance_valid(asp) and asp.playing:
			asp.stop()
	for fasp in _foley_pool:
		if is_instance_valid(fasp) and fasp.playing:
			fasp.stop()


func classify_weapon_family(wieldable: WieldableItemPD, weapon_data: Weapon_Resource) -> StringName:
	var label := ""
	if wieldable != null:
		label += wieldable.name.to_lower() + " " + wieldable.ammo_item_name.to_lower()
	if weapon_data != null:
		label += " " + weapon_data.weaponName.to_lower()

	if label.contains("val") or label.contains("vss") or label.contains("9x39"):
		return &"val"
	if label.contains("m700") or label.contains("rem700") or (label.contains("7.62x51") and not label.contains("spear")):
		return &"m700"
	if label.contains("spear") or label.contains("6.8x51"):
		return &"spear"
	if label.contains("mp-153") or label.contains("mp153") or label.contains("12x70") or label.contains("shotgun"):
		return &"mp153"
	if label.contains("sks"):
		return &"sks"
	if label.contains("usp") or label.contains("45") or label.contains("pistol"):
		return &"usp"
	return &"akm"


func is_weapon_suppressed(wieldable: WieldableItemPD, family: StringName) -> bool:
	if family == &"val":
		return true
	if wieldable != null and wieldable.has_method("attachment_multiplier"):
		if float(wieldable.attachment_multiplier(&"loudness_multiplier")) < 0.85:
			return true
	return false


func play_gunshot(npc: Node3D, muzzle_pos: Vector3, fallback_stream: AudioStream = null) -> bool:
	if _shot_pool.is_empty():
		return false

	var wieldable: WieldableItemPD = npc.get("equipped_wieldable") as WieldableItemPD if npc != null else null
	var weapon_data: Weapon_Resource = npc.get("equipped_weapon_data") as Weapon_Resource if npc != null else null
	var family := classify_weapon_family(wieldable, weapon_data)
	var suppressed := is_weapon_suppressed(wieldable, family)

	var stream_key := &"akm_loud"
	var base_pitch := 1.0
	var unit_sz := 25.0
	var max_dist := 165.0

	match family:
		&"val":
			stream_key = &"val_silenced"
			unit_sz = 11.0
			max_dist = 72.0
		&"m700":
			stream_key = &"m700_silenced" if suppressed else &"m700_loud"
			unit_sz = 14.0 if suppressed else 34.0
			max_dist = 95.0 if suppressed else 225.0
		&"spear":
			stream_key = &"akm_silenced" if suppressed else &"akm_loud"
			base_pitch = 0.90
			unit_sz = 13.0 if suppressed else 28.0
			max_dist = 85.0 if suppressed else 185.0
		&"mp153":
			stream_key = &"mp153_silenced" if suppressed else &"mp153_loud"
			unit_sz = 13.0 if suppressed else 28.0
			max_dist = 82.0 if suppressed else 175.0
		&"sks":
			stream_key = &"sks_silenced" if suppressed else &"sks_loud"
			unit_sz = 12.0 if suppressed else 25.0
			max_dist = 80.0 if suppressed else 165.0
		&"usp":
			stream_key = &"akm_silenced" if suppressed else &"usp_loud"
			base_pitch = 1.18 if suppressed else 1.0
			unit_sz = 10.0 if suppressed else 19.0
			max_dist = 65.0 if suppressed else 125.0
		_:
			stream_key = &"akm_silenced" if suppressed else &"akm_loud"
			unit_sz = 12.0 if suppressed else 25.0
			max_dist = 80.0 if suppressed else 165.0

	var stream := _get_stream(stream_key)
	if stream == null:
		stream = fallback_stream
	if stream == null:
		return false

	var occluded := _is_occluded_from_listener(npc, muzzle_pos)
	var voice := _shot_pool[_shot_cursor]
	_shot_cursor = (_shot_cursor + 1) % _shot_pool.size()

	voice.stop()
	voice.global_position = muzzle_pos
	voice.stream = stream
	voice.unit_size = unit_sz
	voice.max_distance = max_dist
	voice.pitch_scale = base_pitch * randf_range(0.965, 1.035)
	voice.volume_db = (-2.0 if suppressed else 0.5) + (-5.5 if occluded else 0.0)
	voice.attenuation_filter_cutoff_hz = 1950.0 if occluded else (4200.0 if suppressed else 7400.0)
	voice.attenuation_filter_db = -18.0 if occluded else -10.0
	voice.play()

	shots_played += 1
	last_played_stream_path = stream.resource_path
	last_was_suppressed = suppressed
	last_was_occluded = occluded

	# M700 bolt-action follow-up bolt cycle
	if family == &"m700":
		_queue_foley(_get_stream(&"bolt_open"), 0.34, 0.96)
		_queue_foley(_get_stream(&"bolt_close"), 0.62, 0.96)

	return true


func play_reload_sequence(npc: Node3D, duration: float, fallback_stream: AudioStream = null) -> void:
	_pending_foley_events.clear()
	var wieldable: WieldableItemPD = npc.get("equipped_wieldable") as WieldableItemPD if npc != null else null
	var weapon_data: Weapon_Resource = npc.get("equipped_weapon_data") as Weapon_Resource if npc != null else null
	var family := classify_weapon_family(wieldable, weapon_data)
	var d := maxf(duration, 0.6)

	match family:
		&"val":
			_queue_foley(_get_stream(&"val_mag_out"), 0.05)
			_queue_foley(_get_stream(&"val_mag_in"), d * 0.52)
			_queue_foley(_get_stream(&"val_bolt"), d * 0.82)
		&"mp153":
			_queue_foley(_get_stream(&"mp153_shell"), d * 0.22)
			_queue_foley(_get_stream(&"mp153_shell"), d * 0.52)
			_queue_foley(_get_stream(&"mp153_bolt"), d * 0.84)
		&"sks":
			_queue_foley(_get_stream(&"sks_mag_out"), 0.05)
			_queue_foley(_get_stream(&"sks_mag_in"), d * 0.52)
			_queue_foley(_get_stream(&"sks_bolt"), d * 0.82)
		&"m700":
			_queue_foley(_get_stream(&"bolt_open"), 0.05)
			_queue_foley(_get_stream(&"sks_mag_in"), d * 0.50)
			_queue_foley(_get_stream(&"bolt_close"), d * 0.84)
		_:
			var out_st := _get_stream(&"akm_mag_out")
			if out_st == null and fallback_stream != null:
				out_st = fallback_stream
			_queue_foley(out_st, 0.05)
			_queue_foley(_get_stream(&"akm_mag_in"), d * 0.52)
			_queue_foley(_get_stream(&"akm_bolt"), d * 0.84)

	reloads_played += 1
	var se := get_node_or_null("/root/SoundEvents")
	if se != null and npc != null:
		se.sound_emitted.emit(npc.global_position + Vector3.UP * 1.1, 22.0, &"reload", npc)


func _queue_foley(stream: AudioStream, delay_sec: float, pitch: float = 1.0) -> void:
	if stream == null:
		return
	if delay_sec <= 0.01:
		_play_foley_stream(stream, pitch)
		return
	_pending_foley_events.append({"stream": stream, "delay": delay_sec, "pitch": pitch})
	set_process(true)


func _play_foley_stream(stream: AudioStream, pitch: float = 1.0) -> void:
	if stream == null or _foley_pool.is_empty():
		return
	var v := _foley_pool[_foley_cursor]
	_foley_cursor = (_foley_cursor + 1) % _foley_pool.size()
	v.stop()
	v.global_position = global_position + Vector3.UP * 1.25
	v.stream = stream
	v.pitch_scale = pitch * randf_range(0.97, 1.03)
	v.volume_db = -2.5
	v.play()


func _is_occluded_from_listener(npc: Node3D, muzzle_pos: Vector3) -> bool:
	var vp := get_viewport()
	if vp == null:
		return false
	var cam := vp.get_camera_3d()
	if cam == null or not cam.is_inside_tree():
		return false
	var listener_pos := cam.global_position
	if muzzle_pos.distance_squared_to(listener_pos) < 2.25:
		return false
	var w3d := get_world_3d()
	if w3d == null:
		return false
	var excl: Array[RID] = []
	if npc is CollisionObject3D:
		excl.append((npc as CollisionObject3D).get_rid())
	var q := PhysicsRayQueryParameters3D.create(muzzle_pos, listener_pos, 1, excl)
	q.collide_with_areas = false
	for _hop in 4:
		var hit := w3d.direct_space_state.intersect_ray(q)
		if hit.is_empty():
			return false
		var col: Object = hit.get("collider")
		if col is CharacterBody3D or (col is Node and ((col as Node).is_in_group(&"Player") or (col as Node).is_in_group(&"ai_vision_transparent"))):
			var next_excl := q.exclude
			next_excl.append(hit["rid"])
			q.exclude = next_excl
			continue
		return true
	return false
