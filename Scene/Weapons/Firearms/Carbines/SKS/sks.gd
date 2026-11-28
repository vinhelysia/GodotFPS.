extends CogitoFirearm
## SKS semi-automatic carbine controller.
## Handles EFT native AnimationPlayer presentation, polyphonic foley,
## interruptible internal 10-round top-load, detachable 20-round mag swap,
## last-round bolt hold-open, and manual bolt manipulation.

const FOLEY_RESOURCE_DIR := "res://Assets/SFX/Firearm/SKS"
const MESH_ROOT := "FirstPersonArms/Model/FirstPersonArms/Skeleton3D/WeaponBone/Rig/"
const BOLT_CARRIER_LOCK_Z_OFFSET := 0.081191

const RELOAD_CLIPS: Array[StringName] = [
	&"reload",
	&"reload_empty",
	&"internal_reload_start",
	&"internal_reload_start_catch",
	&"internal_reload_insert",
	&"internal_reload_end",
	&"chamber",
	&"reload_off_catch",
]
const BLOCKING_CLIPS: Array[StringName] = [
	&"equip",
	&"unequip",
	&"reload",
	&"reload_empty",
	&"internal_reload_start",
	&"internal_reload_start_catch",
	&"internal_reload_insert",
	&"internal_reload_end",
	&"chamber",
	&"reload_off_catch",
]
const DRY_FIRE_CLIPS: Array[StringName] = [&"dry_fire"]

const FOLEY_FILE_MAP := {
	&"Draw": "weap_in.wav",
	&"Holster": "weap_out.wav",
	&"BoltOut": "sks_slider_up.wav",
	&"BoltIn": "sks_slider_down.wav",
	&"BoltOnCatch": "longweapon_jam_rattle2.wav",
	&"BoltForward": "sks_slider_catch.wav",
	&"HandleOut": "weap_bolt_handle_out.wav",
	&"HandleIn": "weap_bolt_handle_in.wav",
	&"HandOn": "hand_grip4.wav",
	&"HandOnHard": "hand_grip7.wav",
	&"HandOff": "hand_grip3.wav",
	&"MagOut": "sks_mag_out.wav",
	&"MagIn": "sks_mag_in.wav",
	&"Button": "weap_magrelease_button.wav",
	&"ShaftLock": "sks_magrelease_button.wav",
	&"MagPullOut": "generic_mag_pouch_out1.wav",
	&"MagSbrosnik": "generic_mag_pouch_in1.wav",
	&"RoundIn": "mosin_round_load1.wav",
	&"RoundInChamber": "ak74_round_in_chamber.wav",
	&"DryFire": "weap_trigger_empty.wav",
	&"GunFlip": "weapon_generic_rifle_spin2.wav",
}
const ROUND_IN_VARIANT_FILES := [
	"mosin_round_load1.wav",
	"mosin_round_load2.wav",
	"mosin_round_load3.wav",
	"mosin_round_load4.wav",
	"mosin_round_load5.wav",
]

@export_group("SKS Foley")
@export var foley: Dictionary[StringName, AudioStream] = {}
@export var round_in_variants: Array[AudioStream] = []

@export_group("Trigger Finger")
@export_enum("X", "Y", "Z") var trigger_finger_rotation_axis: int = 1
@export var trigger_finger_pull_rotations := Vector3(2.5, 11.0, 2.0)

var _patrol := false
var _manual_rack := false
var _rack_opened := false
var _rack_closed := false
var _internal_reload_active := false
var _internal_reload_is_internal := true
var _internal_interrupt_requested := false
var _foley_playback: AudioStreamPlaybackPolyphonic
var _round_in_cursor := 0


func _ready() -> void:
	super._ready()
	if _shoot_motion != null and not _shoot_motion.shoot_visual_finished.is_connected(_on_shoot_visual_finished):
		_shoot_motion.shoot_visual_finished.connect(_on_shoot_visual_finished)
	_load_foley_fallbacks()
	_restore_ready_pose()
	_bind_trigger_finger()


func _process(delta: float) -> void:
	super._process(delta)
	if _state != WeaponState.IDLE or _is_busy_animation_playing() or _is_wield_tween_running():
		return
	var wants_patrol := visible and _is_player_sprinting() and not is_ads_active()
	if wants_patrol != _patrol:
		_patrol = wants_patrol
		_apply_static_pose_clip(&"bolt_open_idle" if _is_bolt_locked_visual() else (&"patrol_finger" if _patrol else &"ready"))


func equip(interaction: PlayerInteractionComponent) -> void:
	_clear_sks_action_state()
	_patrol = false
	super.equip(interaction)
	_restore_ready_pose()


func unequip() -> void:
	_clear_sks_action_state()
	set_cartridge_visible(false)
	super.unequip()


func interrupt_reload() -> void:
	_clear_sks_action_state()
	set_cartridge_visible(false)
	super.interrupt_reload()
	_restore_ready_pose()


func _bind_trigger_finger() -> void:
	var skeleton := get_node_or_null("FirstPersonArms/Model/FirstPersonArms/Skeleton3D") as Skeleton3D
	if _trigger != null and skeleton != null:
		_trigger.bind_finger(
			skeleton,
			PackedStringArray(["Base HumanRDigit21", "Base HumanRDigit22", "Base HumanRDigit23"]),
			trigger_finger_rotation_axis,
			trigger_finger_pull_rotations
		)


func _is_bolt_locked_visual() -> bool:
	return _mechanics != null and (_mechanics.bolt_locked_open or _mechanics.is_bolt_open())


func _apply_static_pose_clip(clip: StringName) -> void:
	if animation_player == null or not animation_player.has_animation(clip):
		return
	animation_player.play(clip)
	animation_player.advance(0.0)
	animation_player.stop(true)
	var arms := get_node_or_null("FirstPersonArms")
	if arms != null and arms.has_method(&"reset_grips"):
		arms.reset_grips()


func _restore_ready_pose() -> void:
	var pose_clip: StringName = &"bolt_open_idle" if _is_bolt_locked_visual() else (&"patrol_finger" if _patrol else &"ready")
	_apply_static_pose_clip(pose_clip)
	set_cartridge_visible(false)
	_apply_magazine_mesh(_item_ref.get_magazine() if _item_ref != null else null)
	_apply_mechanics_visual_state()
	if _trigger != null and _trigger._finger_weight < 0.001 \
			and (_trigger._tween == null or not _trigger._tween.is_running()):
		_bind_trigger_finger()


func _apply_mechanics_visual_state() -> void:
	super._apply_mechanics_visual_state()
	if _shoot_motion == null or _shoot_motion.fire_part == null or _mechanics == null:
		return
	if _is_bolt_locked_visual():
		_shoot_motion.fire_part_locked = true
		_shoot_motion.fire_part.position = _shoot_motion.fire_part_rest_position + Vector3(0.0, 0.0, BOLT_CARRIER_LOCK_Z_OFFSET)
	else:
		_shoot_motion.fire_part_locked = false
		_shoot_motion.fire_part.position = _shoot_motion.fire_part_rest_position


func _is_busy_animation_playing() -> bool:
	return animation_player != null and animation_player.is_playing() \
		and StringName(animation_player.current_animation) in BLOCKING_CLIPS


func _is_wield_tween_running() -> bool:
	return _wield_tween != null and _wield_tween.is_running()


func _get_reload_animation_name() -> String:
	if _mechanics == null:
		return "reload"
	var spare := _ammo.find_best_spare_magazine(_item_ref) if _ammo != null else {}
	if spare.is_empty() and _mechanics.chamber_rounds == 0 and _mechanics.magazine_rounds > 0:
		return "reload_off_catch" if _is_bolt_locked_visual() else "chamber"
	return "reload_empty" if _is_bolt_locked_visual() else "reload"


func _is_reload_animation(clip: StringName) -> bool:
	return clip in RELOAD_CLIPS


func _advance_reload_keyframes() -> void:
	# Detachable mag swap and internal top-load use native AnimationPlayer method tracks.
	pass


func reload() -> void:
	if animation_player != null and StringName(animation_player.current_animation) in [&"fire_pose", &"dry_fire"]:
		animation_player.stop(true)
	super.reload()


func action_secondary(released: bool) -> void:
	if animation_player != null and StringName(animation_player.current_animation) in [&"fire_pose", &"dry_fire"]:
		animation_player.stop(true)
	if not released and _state == WeaponState.RELOADING and _internal_reload_active:
		_internal_interrupt_requested = true
		return
	super.action_secondary(released)


func action_primary(item: InventoryItemPD, released: bool) -> void:
	if not released and _state == WeaponState.RELOADING and _internal_reload_active:
		_internal_interrupt_requested = true
		_trigger_held = false
		return
	if _state != WeaponState.IDLE:
		_trigger_held = false
		return
	var dry := not released and visible and _setup_valid and _mechanics != null \
		and not _mechanics.can_fire() and _fire_cooldown <= 0.0 \
		and not _is_player_sprinting() and not _is_player_input_blocked() \
		and not _obstruction_blocked and not _is_wield_tween_running() and not _is_busy_animation_playing()
	super.action_primary(item, released)
	if dry:
		_play_anim("dry_fire")


func _play_shoot_visual() -> bool:
	if _patrol:
		_patrol = false
		_restore_ready_pose()
	super._play_shoot_visual()
	if animation_player != null and animation_player.has_animation(&"fire_pose"):
		animation_player.play(&"fire_pose")
	return false


func _on_shoot_visual_finished() -> void:
	if _state == WeaponState.IDLE and not _manual_rack and not _internal_reload_active and not _is_busy_animation_playing():
		_restore_ready_pose()


func start_eft_internal_reload(is_internal: bool) -> bool:
	if animation_player == null or _mechanics == null or _item_ref == null:
		return false
	var avail_ammo := _ammo.get_available_ammo(_item_ref) if _ammo != null else 0
	var will_extract_live := is_internal and (not _mechanics.is_bolt_open()) and _mechanics.chamber_rounds > 0
	var effective_room := (_mechanics.magazine_capacity - _mechanics.get_loaded_total()) \
		if will_extract_live \
		else (_mechanics.magazine_capacity - _mechanics.magazine_rounds)
	var can_top_load := is_internal and effective_room > 0 and avail_ammo > 0
	var can_hand_load := (not is_internal) and _mechanics.chamber_rounds < _mechanics.chamber_capacity and avail_ammo > 0
	var can_chamber_from_mag := _mechanics.chamber_rounds == 0 and _mechanics.magazine_rounds > 0
	if not can_top_load and not can_hand_load and not can_chamber_from_mag:
		return true

	_shoot_motion.cancel(true)
	_apply_rest_pose()
	_patrol = false
	_reload_mechanics_snapshot = _mechanics.to_save_dict()
	_reload_is_mag_swap = false
	_reload_is_chamber_rack_only = false
	_reload_phase_committed = true
	_internal_reload_active = true
	_internal_reload_is_internal = is_internal
	_internal_interrupt_requested = false
	_bolt_open_committed = _mechanics.is_bolt_open()
	_bolt_close_committed = false
	_state = WeaponState.RELOADING
	_ensure_foley_playback()

	if _is_bolt_locked_visual():
		if is_internal:
			_mechanics.begin_internal_load()
		if _can_insert_another_round():
			return _play_internal_stage(&"internal_reload_start_catch")
		return _play_internal_stage(&"internal_reload_end")

	if can_top_load or can_hand_load:
		return _play_internal_stage(&"internal_reload_start")
	_internal_reload_active = false
	_reload_is_chamber_rack_only = true
	_mechanics.operation_phase = FirearmMechanicalState.PHASE_RELOAD_CHAMBER_FEED
	return _play_internal_stage(&"chamber")


func _play_internal_stage(clip: StringName) -> bool:
	if _play_anim(String(clip)):
		return true
	_clear_sks_action_state()
	_state = WeaponState.IDLE
	_restore_ready_pose()
	return false


func _can_insert_another_round() -> bool:
	if _internal_interrupt_requested or _mechanics == null or _ammo == null or _item_ref == null:
		return false
	if _ammo.get_available_ammo(_item_ref) <= 0:
		return false
	if _internal_reload_is_internal:
		return _mechanics.magazine_rounds < _mechanics.magazine_capacity
	return _mechanics.chamber_rounds < _mechanics.chamber_capacity


func manipulate_slide() -> bool:
	if not _setup_valid or not visible or _mechanics == null or _state != WeaponState.IDLE:
		return false
	if _is_player_input_blocked() or _obstruction_blocked or _is_player_sprinting() \
			or _is_wield_tween_running() or _is_busy_animation_playing():
		return false
	var is_open := _is_bolt_locked_visual()
	var clip: String = "reload_off_catch" if is_open else "chamber"
	if animation_player == null or not animation_player.has_animation(clip):
		return false
	_shoot_motion.cancel(true)
	_manual_rack = true
	_rack_opened = is_open
	_rack_closed = false
	_patrol = false
	_trigger_held = false
	if not is_open:
		_mechanics.begin_bolt_cycle()
	_state = WeaponState.CYCLING
	if _play_anim(clip):
		return true
	_mechanics.abort_operation()
	_clear_sks_action_state()
	_state = WeaponState.IDLE
	return false


## Called by `internal_reload_start` and detachable closed-bolt `reload` when bolt opens.
func on_bolt_opened_eject() -> void:
	if _mechanics == null or _bolt_open_committed:
		return
	if _state != WeaponState.RELOADING and not _manual_rack:
		return
	_bolt_open_committed = true
	if not _mechanics.is_bolt_open():
		var info := _mechanics.step_bolt_open()
		var extracted_path := str(info.get("extracted_path", ""))
		var was_spent := bool(info.get("was_spent", false))
		if was_spent:
			_spawn_shell_casing()
		elif not extracted_path.is_empty() and _ammo != null:
			_ammo.return_ammo_by_path(extracted_path, 1, _item_ref)
	_mechanics.bolt_locked_open = true
	if _internal_reload_active and _internal_reload_is_internal:
		_mechanics.begin_internal_load()
	_reload_phase_committed = true
	_commit_mechanics_to_item()


## Called by `internal_reload_insert` AnimationPlayer method track per loose cartridge.
func on_insert_round() -> void:
	if _state != WeaponState.RELOADING or not _internal_reload_active or _mechanics == null or _ammo == null or _item_ref == null:
		return
	var first_ammo := _ammo.peek_first_compatible_ammo(_item_ref)
	if first_ammo == null:
		return
	var ammo_path := first_ammo.resource_path if not first_ammo.resource_path.is_empty() else _resolve_default_ammo_path()
	var consumed := _ammo.consume_ammo(_item_ref, 1)
	if consumed <= 0:
		return
	var ok := _mechanics.step_insert_round(ammo_path) \
		if _internal_reload_is_internal \
		else (_mechanics.step_hand_load_chamber(ammo_path, 1) > 0)
	if not ok:
		_ammo.return_ammo_by_path(ammo_path, consumed, _item_ref)
	_reload_phase_committed = true
	_commit_mechanics_to_item()


## Called by `internal_reload_end` AnimationPlayer method track when bolt closes & feeds top round.
func on_internal_reload_end_chamber() -> void:
	if _mechanics == null or _bolt_close_committed:
		return
	_bolt_close_committed = true
	if _internal_reload_is_internal:
		_mechanics.finish_internal_load()
	_mechanics.step_bolt_close()
	_mechanics.bolt_locked_open = false
	_commit_mechanics_to_item()
	if weapon_data != null:
		weapon_data.on_reload_chamber_feed(self)


func rack_open() -> void:
	if not _manual_rack or _rack_opened:
		return
	_rack_opened = true
	var info := _mechanics.step_bolt_open()
	var extracted_path := str(info.get("extracted_path", ""))
	var was_spent := bool(info.get("was_spent", false))
	if was_spent:
		_spawn_shell_casing()
	elif not extracted_path.is_empty() and _ammo != null:
		_ammo.return_ammo_by_path(extracted_path, 1, _item_ref)
	_commit_mechanics_to_item()


func rack_close() -> void:
	if _state == WeaponState.RELOADING and _reload_is_chamber_rack_only:
		on_anim_chamber_feed()
		return
	if not _manual_rack or not _rack_opened or _rack_closed:
		return
	_rack_closed = true
	_mechanics.step_bolt_close()
	_mechanics.bolt_locked_open = false
	_commit_mechanics_to_item()
	if weapon_data != null:
		weapon_data.on_reload_chamber_feed(self)


func _on_anim_finished(clip: StringName) -> void:
	if not _setup_valid:
		return

	if _internal_reload_active:
		if clip in [&"internal_reload_start", &"internal_reload_start_catch", &"internal_reload_insert"]:
			if clip == &"internal_reload_start" and not _bolt_open_committed:
				on_bolt_opened_eject()
			if _can_insert_another_round():
				_play_internal_stage(&"internal_reload_insert")
			else:
				_play_internal_stage(&"internal_reload_end")
			return
		if clip == &"internal_reload_end":
			if not _bolt_close_committed:
				on_internal_reload_end_chamber()
			set_cartridge_visible(false)
			_clear_sks_action_state()
			_clear_reload_tracking()
			_state = WeaponState.IDLE
			_restore_ready_pose()
			_capture_rest_state()
			return

	if _manual_rack and clip in [&"chamber", &"reload_off_catch"]:
		if clip == &"chamber" and not _rack_opened:
			rack_open()
		if not _rack_closed:
			rack_close()
		_clear_sks_action_state()
		_state = WeaponState.IDLE
		_restore_ready_pose()
		_capture_rest_state()
		return

	if clip in DRY_FIRE_CLIPS:
		_restore_ready_pose()
		return

	if clip in [&"reload", &"reload_empty"]:
		_clear_sks_action_state()
		super._on_anim_finished(clip)
		_restore_ready_pose()
		return

	super._on_anim_finished(clip)
	if _is_reload_animation(clip) or clip in [&"fire_pose", &"equip"]:
		_restore_ready_pose()


func _clear_sks_action_state() -> void:
	_manual_rack = false
	_rack_opened = false
	_rack_closed = false
	_internal_reload_active = false
	_internal_interrupt_requested = false
	_bolt_open_committed = false
	_bolt_close_committed = false


var _bolt_open_committed := false
var _bolt_close_committed := false


func _apply_magazine_mesh(magazine: AttachmentItemPD) -> void:
	if _state == WeaponState.RELOADING and _reload_is_mag_swap:
		return
	var internal_node := get_node_or_null(MESH_ROOT + "InternalMag10") as Node3D
	var mag20_node := get_node_or_null(MESH_ROOT + "Magazine20Motion/Magazine20") as Node3D
	var repl_node := get_node_or_null(MESH_ROOT + "ReplacementMagazineMotion/ReplacementMagazine") as Node3D
	if internal_node != null:
		internal_node.visible = magazine != null and magazine.is_internal_magazine
	if mag20_node != null:
		mag20_node.visible = magazine != null and not magazine.is_internal_magazine
	if repl_node != null:
		repl_node.visible = false


func begin_reload_visual() -> void:
	if _state != WeaponState.RELOADING:
		return
	var mag := _item_ref.get_magazine() if _item_ref != null else null
	var internal_node := get_node_or_null(MESH_ROOT + "InternalMag10") as Node3D
	var mag20_node := get_node_or_null(MESH_ROOT + "Magazine20Motion/Magazine20") as Node3D
	var repl_node := get_node_or_null(MESH_ROOT + "ReplacementMagazineMotion/ReplacementMagazine") as Node3D
	if internal_node != null:
		internal_node.visible = mag != null and mag.is_internal_magazine
	if mag20_node != null:
		mag20_node.visible = mag != null and not mag.is_internal_magazine
	if repl_node != null:
		repl_node.visible = false


func set_reload_magazine(show_incoming: bool) -> void:
	if _state != WeaponState.RELOADING:
		return
	var mag20_node := get_node_or_null(MESH_ROOT + "Magazine20Motion/Magazine20") as Node3D
	var repl_node := get_node_or_null(MESH_ROOT + "ReplacementMagazineMotion/ReplacementMagazine") as Node3D
	if show_incoming:
		if repl_node != null:
			repl_node.visible = true
	else:
		if mag20_node != null:
			mag20_node.visible = false


func set_cartridge_visible(show_cartridge: bool) -> void:
	var cart := get_node_or_null(MESH_ROOT + "CartridgeMotion/Cartridge") as Node3D
	if cart != null:
		cart.visible = show_cartridge


func _play_reload_sound() -> void:
	if foley.is_empty():
		super._play_reload_sound()
		return
	_ensure_foley_playback()


func _ensure_foley_playback() -> void:
	if _audio_reload == null or not _audio_reload.is_inside_tree():
		return
	if not (_audio_reload.stream is AudioStreamPolyphonic):
		_audio_reload.stream = AudioStreamPolyphonic.new()
	if not _audio_reload.playing:
		_audio_reload.play()
	_foley_playback = _audio_reload.get_stream_playback() as AudioStreamPlaybackPolyphonic


func play_reload_foley(cue: String) -> void:
	var stream: AudioStream = null
	if cue == "RoundIn" and not round_in_variants.is_empty():
		stream = round_in_variants[_round_in_cursor % round_in_variants.size()]
		_round_in_cursor += 1
	else:
		stream = foley.get(StringName(cue)) as AudioStream
	if stream == null:
		return
	_ensure_foley_playback()
	if _foley_playback != null:
		_foley_playback.play_stream(stream)


func _load_foley_fallbacks() -> void:
	for cue: StringName in FOLEY_FILE_MAP:
		if not foley.has(cue) or foley[cue] == null:
			var wav := _load_wav(FOLEY_RESOURCE_DIR.path_join(FOLEY_FILE_MAP[cue]))
			if wav != null:
				foley[cue] = wav
	if round_in_variants.is_empty():
		for fname: String in ROUND_IN_VARIANT_FILES:
			var wav := _load_wav(FOLEY_RESOURCE_DIR.path_join(fname))
			if wav != null:
				round_in_variants.append(wav)
	if sound_shoot == null:
		sound_shoot = _load_wav(FOLEY_RESOURCE_DIR.path_join("sks_fire_close.wav"))
	if sound_shoot_suppressed == null:
		sound_shoot_suppressed = _load_wav(FOLEY_RESOURCE_DIR.path_join("sks_fire_silenced_close.wav"))


func _load_wav(res_path: String) -> AudioStreamWAV:
	if ResourceLoader.exists(res_path):
		return load(res_path) as AudioStreamWAV
	var abs_path := ProjectSettings.globalize_path(res_path)
	if FileAccess.file_exists(abs_path):
		return AudioStreamWAV.load_from_file(abs_path)
	return null
