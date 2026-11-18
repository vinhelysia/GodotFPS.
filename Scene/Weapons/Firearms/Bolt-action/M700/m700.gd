extends CogitoFirearm
## M700 (Remington Model 700 7.62x51) controller: EFT AnimationPlayer bolt cycling,
## round-by-round internal magazine loading, AICS-10 mag swap, and foley audio.

const FOLEY_RESOURCE_DIR := "res://Assets/SFX/Firearm/M700"
const SHOT_OUTDOOR_WAV := FOLEY_RESOURCE_DIR + "/rem700_outdoor_close1.wav"
const SHOT_SUPPRESSED_WAV := FOLEY_RESOURCE_DIR + "/rem700_outdoor_silenced_close.wav"

const RELOAD_CLIPS: Array[StringName] = [
	&"reload",
	&"reload_empty",
	&"chamber",
	&"internal_reload_start",
	&"internal_reload_insert",
	&"internal_reload_end",
]

const BOLT_CYCLE_CLIPS: Array[StringName] = [
	&"fire_chambering",
	&"chamber",
	&"bolt_open",
	&"bolt_close",
	&"reload_charge",
]

const BLOCKING_CLIPS: Array[StringName] = [
	&"equip",
	&"unequip",
	&"fire_chambering",
	&"chamber",
	&"bolt_open",
	&"bolt_close",
	&"reload_charge",
	&"internal_reload_start",
	&"internal_reload_insert",
	&"internal_reload_end",
	&"reload",
	&"reload_empty",
]

const DRY_FIRE_CLIPS: Array[StringName] = [&"dry_fire", &"dry_fire_disarmed"]

const FOLEY_CUE_FILES: Dictionary = {
	&"bolt_up": ["rem700_bolt_1.wav"],
	&"bolt_back": ["rem700_bolt_2.wav"],
	&"bolt_forward": ["rem700_bolt_3.wav"],
	&"bolt_down": ["rem700_bolt_4.wav"],
	&"hand_on": ["hand_grip4.wav", "hand_grip2.wav"],
	&"hand_off": ["hand_grip3.wav"],
	&"round_load": [
		"mosin_round_load1.wav",
		"mosin_round_load2.wav",
		"mosin_round_load3.wav",
		"mosin_round_load4.wav",
		"mosin_round_load5.wav",
	],
	&"mag_out": ["rem700_mag_out.wav"],
	&"mag_in": ["rem700_mag_in.wav"],
	&"draw": ["mr133_draw.wav"],
	&"holster": ["mr133_holster.wav"],
	&"dry_fire": ["weap_trigger_empty.wav"],
	&"pouch_in": ["generic_mag_pouch_in1.wav"],
	&"pouch_out": ["generic_mag_pouch_out1.wav"],
}

@export_group("Trigger Finger")
@export var trigger_finger_skeleton: Skeleton3D
@export var trigger_finger_bones := PackedStringArray(["Base HumanRDigit21", "Base HumanRDigit22", "Base HumanRDigit23"])
@export_enum("X", "Y", "Z") var trigger_finger_rotation_axis: int = 1
@export var trigger_finger_pull_rotations := Vector3(6.94, 23.05, 2.02)

@export_group("Patrol Sprint")
@export var enable_patrol_finger_discipline: bool = true
@export var patrol_animation_name := &"patrol_finger"

@export_group("Local Reload Foley")
@export_dir var reload_foley_directory := ""

var _foley_banks: Dictionary = {}
var _reload_foley_playback: AudioStreamPlaybackPolyphonic
var _is_patrol_finger_active: bool = false
var _active_bolt_clip: StringName = &""
var _bolt_open_committed: bool = false
var _bolt_close_committed: bool = false
var _internal_reload_active: bool = false
var _internal_reload_is_internal: bool = false
var _mag_swap_out_ratio: float = 0.245
var _mag_swap_in_ratio: float = 0.700
var _rng := RandomNumberGenerator.new()

@onready var arm_skeleton: Skeleton3D = get_node_or_null("FirstPersonArms/Model/FirstPersonArms/Skeleton3D") as Skeleton3D
@onready var first_person_arms: Node = get_node_or_null("FirstPersonArms")
@onready var magazine_visual: Node3D = get_node_or_null("Rig/Magazine") as Node3D


func _ready() -> void:
	super._ready()
	_rng.randomize()
	var clip_motion := get_node_or_null("Hands/RightHandGrip/ClipMotion") as Node3D
	if clip_motion != null:
		_bolt_hand = clip_motion
	if _shoot_motion != null and not _shoot_motion.shoot_visual_finished.is_connected(_on_shoot_visual_finished):
		_shoot_motion.shoot_visual_finished.connect(_on_shoot_visual_finished)
	_load_reload_foley()
	_load_shot_audio_fallbacks()
	_restore_ready_pose()
	_bind_trigger_finger()


func _process(delta: float) -> void:
	super._process(delta)
	_update_patrol_finger_discipline()


func equip(_player_interaction_component: PlayerInteractionComponent) -> void:
	_clear_m700_action_state()
	_is_patrol_finger_active = false
	super.equip(_player_interaction_component)
	_restore_ready_pose()
	_bind_trigger_finger()


func unequip() -> void:
	_is_patrol_finger_active = false
	if _audio_reload != null:
		_audio_reload.stop()
	_reload_foley_playback = null
	super.unequip()
	_clear_m700_action_state()
	_restore_ready_pose()


func interrupt_reload() -> void:
	_is_patrol_finger_active = false
	if _state == WeaponState.RELOADING or (_audio_reload != null and _audio_reload.playing):
		if _audio_reload != null:
			_audio_reload.stop()
		_reload_foley_playback = null
	super.interrupt_reload()
	_clear_m700_action_state()
	_restore_ready_pose()
	_bind_trigger_finger()


func _apply_magazine_mesh(magazine: AttachmentItemPD) -> void:
	# Keep magazine mesh visible during a mag swap until the fresh magazine seats or reload cancels.
	if _state == WeaponState.RELOADING and _reload_is_mag_swap and magazine == null:
		return
	if magazine_visual != null:
		magazine_visual.visible = magazine != null and not magazine.is_internal_magazine


func _apply_mechanics_visual_state() -> void:
	# M700 bolt position and rotation come from the static/active AnimationPlayer clips, not BoltAction_Resource tweens.
	var mag := _item_ref.get_magazine() if _item_ref != null else null
	_apply_magazine_mesh(mag)


func manipulate_slide() -> bool:
	if not _setup_valid or not visible or _mechanics == null or animation_player == null:
		return false
	if _state != WeaponState.IDLE or _is_player_input_blocked() or _obstruction_blocked:
		return false
	if _is_wield_tween_running() or _is_busy_animation_playing():
		return false

	var clip: StringName = &"bolt_close" if _mechanics.is_bolt_open() else &"bolt_open"
	if not animation_player.has_animation(clip):
		return false

	if is_ads_active():
		_cancel_ads_with_duration(ads_to_sprint_time, true)

	_cancel_mechanical_tweens()
	_is_patrol_finger_active = false
	_trigger_held = false
	_state = WeaponState.CYCLING
	if clip == &"bolt_open":
		_mechanics.begin_bolt_cycle()
	return play_bolt_cycle_animation(clip)


func play_bolt_cycle_animation(clip: StringName) -> bool:
	if animation_player == null or not animation_player.has_animation(clip):
		return false
	_post_fire_cycle_tween = null
	if _bolt_cycle_tween != null:
		_bolt_cycle_tween.kill()
		_bolt_cycle_tween = null
	_shoot_motion.reset_recoil()
	if _ads != null:
		_ads.cancel_tweens_and_snap(weapon_data, _eff_ads_fov, default_position, _eff_ads_position)
	_is_patrol_finger_active = false
	_active_bolt_clip = clip
	_bolt_open_committed = _mechanics != null and _mechanics.is_bolt_open()
	_bolt_close_committed = false
	_ensure_foley_playback()
	animation_player.speed_scale = 1.0
	if not _play_anim(String(clip)):
		_clear_m700_action_state()
		_state = WeaponState.IDLE
		_restore_ready_pose()
		return false
	return true


func start_eft_internal_reload(is_internal: bool) -> bool:
	if animation_player == null or _mechanics == null or _item_ref == null:
		return false
	var avail_ammo := _ammo.get_available_ammo(_item_ref) if _ammo != null else 0
	var mag_room := _mechanics.magazine_capacity - _mechanics.magazine_rounds
	var can_top_load := is_internal and mag_room > 0 and avail_ammo > 0
	var can_hand_load := (not is_internal) and _mechanics.chamber_rounds < _mechanics.chamber_capacity and avail_ammo > 0
	var can_chamber_from_mag := _mechanics.chamber_rounds == 0 and _mechanics.magazine_rounds > 0
	if not can_top_load and not can_hand_load and not can_chamber_from_mag:
		return true

	_shoot_motion.cancel(true)
	_apply_rest_pose()
	_is_patrol_finger_active = false
	_reload_mechanics_snapshot = _mechanics.to_save_dict()
	_reload_is_mag_swap = false
	_reload_is_chamber_rack_only = false
	_reload_phase_committed = true
	_internal_reload_active = true
	_internal_reload_is_internal = is_internal
	_state = WeaponState.RELOADING
	_ensure_foley_playback()

	if not _mechanics.is_bolt_open():
		if can_top_load or can_hand_load:
			return _play_internal_stage(&"internal_reload_start")
		# Only a round already waiting in the mag needs chambering with closed bolt.
		_internal_reload_active = false
		return _play_internal_stage(&"chamber")

	if is_internal:
		_mechanics.begin_internal_load()
	if _can_insert_another_round():
		return _play_internal_stage(&"internal_reload_insert")
	return _play_internal_stage(&"internal_reload_end")


## Called by `fire_chambering` AnimationPlayer method track at the shell-ejection frame.
func ShellEject() -> void:
	on_bolt_opened_eject()


## Called by AnimationPlayer method tracks (`chamber`, `bolt_open`, `internal_reload_start`).
func on_bolt_opened_eject() -> void:
	if _mechanics == null:
		return
	if _state == WeaponState.IDLE and not _internal_reload_active and _active_bolt_clip == &"":
		return
	_bolt_open_committed = true
	if _reload_is_chamber_rack_only and _mechanics.chamber_rounds == 0 and not _mechanics.is_bolt_open():
		# Racking an already-empty chamber under `use_chamber_rack_only` keeps PHASE_RELOAD_CHAMBER_FEED intact.
		return
	if not _mechanics.is_bolt_open():
		var bolt_res := weapon_data as BoltAction_Resource
		if bolt_res != null:
			bolt_res._execute_bolt_open_keyframe(self)
		else:
			var info := _mechanics.step_bolt_open()
			if bool(info.get("was_spent", false)):
				_spawn_shell_casing()
			_commit_mechanics_to_item()
	if _internal_reload_active and _internal_reload_is_internal:
		_mechanics.begin_internal_load()
		_commit_mechanics_to_item()


## Called by `internal_reload_insert` AnimationPlayer method track when a cartridge seats into the mag/chamber.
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
	var ok := false
	if _internal_reload_is_internal:
		ok = _mechanics.step_insert_round(ammo_path)
	else:
		ok = _mechanics.step_hand_load_chamber(ammo_path, 1) > 0
	if not ok:
		_ammo.return_ammo_by_path(ammo_path, consumed, _item_ref)
	_reload_phase_committed = true
	_commit_mechanics_to_item()


## Called by AnimationPlayer method tracks (`chamber`, `bolt_close`, `internal_reload_end`).
func on_chamber_from_magazine() -> void:
	if _mechanics == null:
		return
	if _state == WeaponState.IDLE and not _internal_reload_active and _active_bolt_clip == &"":
		return
	if _bolt_close_committed:
		return
	_bolt_close_committed = true
	if _internal_reload_active and _internal_reload_is_internal:
		_mechanics.finish_internal_load()
	if _reload_is_chamber_rack_only and _mechanics.operation_phase == FirearmMechanicalState.PHASE_RELOAD_CHAMBER_FEED:
		on_anim_chamber_feed()
		return
	var bolt_res := weapon_data as BoltAction_Resource
	if bolt_res != null:
		bolt_res._execute_bolt_close_keyframe(self)
	else:
		_mechanics.step_bolt_close()
		_commit_mechanics_to_item()


## Called by detachable magazine reload clips (`reload`, `reload_empty`) right after seating the new mag.
func on_mag_swap_complete() -> void:
	if _state != WeaponState.RELOADING or _mechanics == null:
		return
	if _mechanics.operation_phase == FirearmMechanicalState.PHASE_RELOAD_MAG_OUT:
		on_anim_mag_out()
	if _mechanics.operation_phase == FirearmMechanicalState.PHASE_RELOAD_MAG_IN:
		on_anim_mag_in()


func _get_reload_animation_name() -> String:
	if _mechanics == null:
		return "reload"
	var clip := "reload"
	if _mechanics.magazine_rounds > 0 and _mechanics.chamber_rounds == 0 and _ammo.find_best_spare_magazine(_item_ref).is_empty():
		clip = "chamber"
	elif _mechanics.chamber_rounds == 0:
		clip = "reload_empty"

	if clip == "reload":
		_mag_swap_out_ratio = 0.245
		_mag_swap_in_ratio = 0.700
	elif clip == "reload_empty":
		_mag_swap_out_ratio = 0.133
		_mag_swap_in_ratio = 0.629

	_apply_mag_swap_speed_override(clip)
	return clip


func _is_reload_animation(clip: StringName) -> bool:
	return clip in RELOAD_CLIPS


func _advance_reload_keyframes() -> void:
	if _state != WeaponState.RELOADING or _mechanics == null or animation_player == null:
		return
	if _internal_reload_active:
		return
	if not animation_player.is_playing() or not _is_reload_animation(animation_player.current_animation):
		return
	var length := animation_player.current_animation_length
	if length <= 0.0:
		return
	var ratio := animation_player.current_animation_position / length
	if _reload_is_mag_swap:
		if _mechanics.operation_phase == FirearmMechanicalState.PHASE_RELOAD_MAG_OUT and ratio >= _mag_swap_out_ratio:
			on_anim_mag_out()
		if _mechanics.operation_phase == FirearmMechanicalState.PHASE_RELOAD_MAG_IN and ratio >= _mag_swap_in_ratio:
			on_anim_mag_in()
		if _mechanics.operation_phase == FirearmMechanicalState.PHASE_RELOAD_CHAMBER_FEED and ratio >= reload_chamber_feed_ratio:
			on_anim_chamber_feed()
	elif _reload_is_chamber_rack_only:
		if _mechanics.operation_phase == FirearmMechanicalState.PHASE_RELOAD_CHAMBER_FEED and ratio >= reload_chamber_feed_ratio:
			on_anim_chamber_feed()


func _play_shoot_visual() -> bool:
	if _is_patrol_finger_active:
		_is_patrol_finger_active = false
		_restore_ready_pose()
	super._play_shoot_visual()
	if animation_player != null and animation_player.has_animation(&"fire_pose"):
		animation_player.speed_scale = 1.0
		animation_player.play(&"fire_pose")
	return false


func _on_shoot_visual_finished() -> void:
	if _state == WeaponState.IDLE and _active_bolt_clip == &"" and not _is_busy_animation_playing():
		_restore_ready_pose()


func _on_anim_finished(clip: StringName) -> void:
	if not _setup_valid:
		return

	if _internal_reload_active:
		if clip == &"internal_reload_start":
			if _can_insert_another_round():
				_play_internal_stage(&"internal_reload_insert")
			else:
				_play_internal_stage(&"internal_reload_end")
			return
		if clip == &"internal_reload_insert":
			if _can_insert_another_round():
				_play_internal_stage(&"internal_reload_insert")
			else:
				_play_internal_stage(&"internal_reload_end")
			return
		if clip == &"internal_reload_end":
			if not _bolt_close_committed:
				on_chamber_from_magazine()
			_clear_m700_action_state()
			_clear_reload_tracking()
			_state = WeaponState.IDLE
			_restore_ready_pose()
			_capture_rest_state()
			return

	if clip in BOLT_CYCLE_CLIPS and (_state == WeaponState.CYCLING or _active_bolt_clip == clip) and not _reload_is_chamber_rack_only:
		if clip != &"bolt_open":
			if clip in [&"fire_chambering", &"chamber"] and not _bolt_open_committed and _mechanics != null and not _mechanics.is_bolt_open():
				on_bolt_opened_eject()
			if not _bolt_close_committed:
				on_chamber_from_magazine()
		_clear_m700_action_state()
		_state = WeaponState.IDLE
		_restore_ready_pose()
		_capture_rest_state()
		return

	if clip in DRY_FIRE_CLIPS:
		_restore_ready_pose()
		return

	if _is_reload_animation(clip):
		if clip == &"chamber" and _reload_is_chamber_rack_only and not _bolt_close_committed:
			on_chamber_from_magazine()
		animation_player.speed_scale = 1.0
		_clear_m700_action_state()
		super._on_anim_finished(clip)
		_restore_ready_pose()
		return

	super._on_anim_finished(clip)
	if clip in [&"fire_pose", &"equip"]:
		_restore_ready_pose()


func action_primary(item: InventoryItemPD, released: bool) -> void:
	if _state == WeaponState.RELOADING or _state == WeaponState.CYCLING:
		_trigger_held = false
		return
	var should_dry_fire := not released and _can_trigger_dry_fire()
	super.action_primary(item, released)
	if should_dry_fire:
		if _is_patrol_finger_active:
			_is_patrol_finger_active = false
		if animation_player != null and animation_player.has_animation(&"dry_fire"):
			_ensure_foley_playback()
			animation_player.speed_scale = 1.0
			_play_anim("dry_fire")


func play_reload_foley(cue: StringName) -> void:
	if _foley_banks.is_empty():
		return
	if _reload_foley_playback == null:
		_ensure_foley_playback()
	if _reload_foley_playback == null:
		return
	var bank: Array = _foley_banks.get(cue, [])
	if bank.is_empty():
		return
	var idx: int = _rng.randi_range(0, bank.size() - 1) if bank.size() > 1 else 0
	var clip := bank[idx] as AudioStreamWAV
	if clip != null:
		_reload_foley_playback.play_stream(clip)


func _play_reload_sound() -> void:
	if _foley_banks.is_empty():
		super._play_reload_sound()
		return
	_ensure_foley_playback()


func _ensure_foley_playback() -> void:
	if _foley_banks.is_empty() or _audio_reload == null:
		return
	if not (_audio_reload.stream is AudioStreamPolyphonic):
		_audio_reload.stream = AudioStreamPolyphonic.new()
	if not _audio_reload.playing and _audio_reload.is_inside_tree():
		_audio_reload.play()
	if _audio_reload.playing:
		_reload_foley_playback = _audio_reload.get_stream_playback() as AudioStreamPlaybackPolyphonic


func _load_reload_foley() -> void:
	_foley_banks.clear()
	var dirs: Array[String] = []
	if not reload_foley_directory.is_empty():
		dirs.append(reload_foley_directory)
	if FOLEY_RESOURCE_DIR != reload_foley_directory:
		dirs.append(FOLEY_RESOURCE_DIR)
	for cue: StringName in FOLEY_CUE_FILES:
		var files: Array = FOLEY_CUE_FILES[cue]
		var loaded: Array = []
		for fname: String in files:
			var wav := _load_wav_from_dirs(dirs, fname)
			if wav != null:
				loaded.append(wav)
		if not loaded.is_empty():
			_foley_banks[cue] = loaded


func _load_shot_audio_fallbacks() -> void:
	if sound_shoot == null:
		sound_shoot = _load_wav_direct(SHOT_OUTDOOR_WAV)
	if sound_shoot_suppressed == null:
		sound_shoot_suppressed = _load_wav_direct(SHOT_SUPPRESSED_WAV)


func _load_wav_from_dirs(dirs: Array[String], filename: String) -> AudioStreamWAV:
	for dir_path in dirs:
		var full_path := dir_path.path_join(filename)
		var wav := _load_wav_direct(full_path)
		if wav != null:
			return wav
	return null


func _load_wav_direct(full_path: String) -> AudioStreamWAV:
	var clip: AudioStreamWAV = null
	if full_path.begins_with("res://") and ResourceLoader.exists(full_path):
		clip = load(full_path) as AudioStreamWAV
	if clip == null:
		var abs_path := ProjectSettings.globalize_path(full_path) if full_path.begins_with("res://") else full_path
		if FileAccess.file_exists(abs_path):
			clip = AudioStreamWAV.load_from_file(abs_path)
	return clip


func _play_internal_stage(clip: StringName) -> bool:
	if animation_player == null or not animation_player.has_animation(clip):
		return false
	var speed := 1.0
	var bolt_res := weapon_data as BoltAction_Resource
	if bolt_res != null:
		var anim_len := animation_player.get_animation(clip).length
		if clip == &"internal_reload_start" and bolt_res.reload_open_duration < 0.24:
			speed = anim_len / maxf(bolt_res.reload_open_duration, 0.03)
		elif clip == &"internal_reload_insert" and bolt_res.reload_round_duration < 0.34:
			speed = anim_len / maxf(bolt_res.reload_round_duration, 0.03)
		elif clip == &"internal_reload_end" and bolt_res.reload_close_duration < 0.24:
			speed = anim_len / maxf(bolt_res.reload_close_duration, 0.03)
	animation_player.speed_scale = speed
	_ensure_foley_playback()
	if not _play_anim(String(clip)):
		animation_player.speed_scale = 1.0
		_clear_m700_action_state()
		_clear_reload_tracking()
		_state = WeaponState.IDLE
		_restore_ready_pose()
		return false
	return true


func _apply_mag_swap_speed_override(clip: String) -> void:
	if animation_player == null or not animation_player.has_animation(clip):
		return
	var speed := 1.0
	var bolt_res := weapon_data as BoltAction_Resource
	if bolt_res != null and bolt_res.procedural_mag_swap_duration < 0.89:
		var anim_len := animation_player.get_animation(clip).length
		speed = anim_len / maxf(bolt_res.procedural_mag_swap_duration, 0.05)
	animation_player.speed_scale = speed


func _can_insert_another_round() -> bool:
	if _mechanics == null or _ammo == null or _item_ref == null:
		return false
	var avail := _ammo.get_available_ammo(_item_ref)
	if avail <= 0:
		return false
	if _internal_reload_is_internal:
		return _mechanics.magazine_rounds < _mechanics.magazine_capacity
	return _mechanics.chamber_rounds < _mechanics.chamber_capacity


func _apply_static_pose_clip(clip: StringName, reset_skeleton: bool = true) -> void:
	if animation_player == null or not animation_player.has_animation(clip):
		return
	if reset_skeleton and arm_skeleton != null:
		arm_skeleton.reset_bone_poses()
	animation_player.speed_scale = 1.0
	animation_player.play(clip)
	animation_player.advance(0.0)
	animation_player.stop(true)


func _restore_ready_pose() -> void:
	if animation_player == null:
		return
	var base_clip := &"bolt_open_idle" if (_mechanics != null and _mechanics.is_bolt_open()) else &"ready"
	_apply_static_pose_clip(base_clip, true)
	if _is_patrol_finger_active and animation_player.has_animation(patrol_animation_name):
		_apply_static_pose_clip(patrol_animation_name, false)
	if _bolt_hand != null:
		_bolt_hand.transform = Transform3D.IDENTITY
	if _reload_hand != null:
		_reload_hand.transform = Transform3D.IDENTITY
	if first_person_arms != null and first_person_arms.has_method(&"reset_grips"):
		first_person_arms.reset_grips()
	_apply_mechanics_visual_state()
	if not _is_patrol_finger_active and _trigger != null \
			and (_trigger._tween == null or not _trigger._tween.is_running()) \
			and _trigger._finger_weight <= 0.001:
		_bind_trigger_finger()


func _bind_trigger_finger() -> void:
	var skel := trigger_finger_skeleton
	if skel == null:
		skel = arm_skeleton
	if _trigger != null and skel != null:
		_trigger.bind_finger(skel, trigger_finger_bones, trigger_finger_rotation_axis, trigger_finger_pull_rotations)


func _can_trigger_dry_fire() -> bool:
	if not _setup_valid or weapon_data == null or _mechanics == null or _mechanics.can_fire():
		return false
	if _mechanics.is_bolt_open() or _mechanics.has_spent_case():
		return false
	if _mechanics.chamber_rounds == 0 and _mechanics.magazine_rounds > 0:
		return false
	if not visible or _state != WeaponState.IDLE or _fire_cooldown > 0.0:
		return false
	if _is_player_input_blocked() or _is_player_sprinting() or _obstruction_blocked:
		return false
	if _is_wield_tween_running() or _is_busy_animation_playing():
		return false
	return true


func _update_patrol_finger_discipline() -> void:
	if _state != WeaponState.IDLE or _active_bolt_clip != &"" or _is_busy_animation_playing():
		return
	var wants_patrol := (
		enable_patrol_finger_discipline
		and visible
		and _is_player_sprinting()
		and not is_ads_active()
		and not _obstruction_blocked
		and animation_player != null
		and animation_player.has_animation(patrol_animation_name)
	)
	if wants_patrol and not _is_patrol_finger_active:
		_is_patrol_finger_active = true
		_restore_ready_pose()
	elif not wants_patrol and _is_patrol_finger_active:
		_is_patrol_finger_active = false
		_restore_ready_pose()


func _clear_m700_action_state() -> void:
	_active_bolt_clip = &""
	_bolt_open_committed = false
	_bolt_close_committed = false
	_internal_reload_active = false
	_internal_reload_is_internal = false
	if animation_player != null:
		animation_player.speed_scale = 1.0


func _is_wield_tween_running() -> bool:
	return _wield_tween != null and _wield_tween.is_valid() and _wield_tween.is_running()


func _is_blocking_animation_playing() -> bool:
	if animation_player == null or not animation_player.is_playing():
		return false
	return StringName(animation_player.current_animation) in BLOCKING_CLIPS


func _is_busy_animation_playing() -> bool:
	if _is_blocking_animation_playing():
		return true
	if animation_player != null and animation_player.is_playing():
		return StringName(animation_player.current_animation) in DRY_FIRE_CLIPS
	return false
