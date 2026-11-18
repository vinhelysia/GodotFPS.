extends CogitoFirearm
## Binds local A/B samples and keeps the bone rig in sync with reload commits.

const AUDIO_DIRECTORY := "user://spear-audio-test/"
const FOLEY_RESOURCE_DIR := "res://Assets/SFX/Firearm/SPEAR"
const RELOAD_CLIPS: Array[StringName] = [
	&"reload",
	&"reload_empty",
	&"reload_charge",
	&"reload_no_mag",
	&"reload_no_mag_catch",
	&"reload_no_mag_tactical",
	&"chamber",
]
const BLOCKING_CLIPS: Array[StringName] = [
	&"equip",
	&"unequip",
	&"reload",
	&"reload_empty",
	&"reload_charge",
	&"reload_no_mag",
	&"reload_no_mag_catch",
	&"reload_no_mag_tactical",
	&"chamber",
	&"slide_release",
]
const DRY_FIRE_CLIPS: Array[StringName] = [&"dry_fire"]
const RELOAD_FOLEY_FILES := {
	&"button": "weap_magrelease_button.wav",
	&"mag_out": "weap_magout_plastic.wav",
	&"mag_rattle": "fiveseven_mag_rattle2.wav",
	&"mag_in": "weap_magin_plastic.wav",
	&"shaft_lock": "weap_mag_shaftlock.wav",
	&"handle_out": "weap_bolt_handle_out.wav",
	&"handle_in": "weap_bolt_handle_in.wav",
	&"hand_on": "hand_grip4.wav",
	&"hand_off": "hand_grip3.wav",
	&"pouch_in": "generic_mag_pouch_in1.wav",
	&"pouch_out": "generic_mag_pouch_out1.wav",
	&"bolt_catch": "weap_bolt_catch_button.wav",
	&"bolt_out": "rsass_bolt_out.wav",
	&"bolt_in": "rsass_bolt_in.wav",
	&"draw": "weap_in.wav",
	&"holster": "weap_out.wav",
	&"dry_fire": "weap_trigger_empty.wav",
}

@export_group("Trigger Finger")
@export var trigger_finger_skeleton: Skeleton3D
@export var trigger_finger_bones := PackedStringArray(["Index_1", "Index_2", "Index_3"])
@export_enum("X", "Y", "Z") var trigger_finger_rotation_axis: int = 2
## Joint angles in bone-list order, relative to the saved pose.
@export var trigger_finger_pull_rotations := Vector3(-4.0, -12.0, -1.0)

@export_group("Patrol Sprint")
@export var enable_patrol_finger_discipline: bool = true
@export var patrol_animation_name := &"patrol_finger"

@export_group("Local Reload Foley")
@export_dir var reload_foley_directory := ""
var _reload_foley: Dictionary[StringName, AudioStreamWAV] = {}
var _reload_foley_playback: AudioStreamPlaybackPolyphonic
var _reload_event_index: int = 0
var _is_patrol_finger_active: bool = false
var _manual_slide_op: StringName = &""
var _manual_slide_event_time: float = -1.0
var _manual_slide_committed: bool = false

@onready var rig: Skeleton3D = $WeaponControls
@onready var magazine_visual: Node3D = $FirstPersonArms/Model/FirstPersonArms/Skeleton3D/MagazineBone/Magazine


func _ready() -> void:
	super._ready()
	if _shoot_motion != null and not _shoot_motion.shoot_visual_finished.is_connected(_on_shoot_visual_finished):
		_shoot_motion.shoot_visual_finished.connect(_on_shoot_visual_finished)
	_load_reload_foley()
	_restore_ready_pose()
	_bind_trigger_finger()
	var outdoor := AUDIO_DIRECTORY + "mcx_spear_outdoor_close_01.wav"
	var suppressed := AUDIO_DIRECTORY + "mcx_spear_outdoor_close_silenced_01.wav"
	if FileAccess.file_exists(outdoor) and FileAccess.file_exists(suppressed):
		var outdoor_sample := AudioStreamWAV.load_from_file(outdoor)
		var suppressed_sample := AudioStreamWAV.load_from_file(suppressed)
		if outdoor_sample != null and suppressed_sample != null:
			sound_shoot = outdoor_sample
			sound_shoot_suppressed = suppressed_sample


func _process(delta: float) -> void:
	super._process(delta)
	_advance_manual_slide()
	_update_patrol_finger_discipline()


func equip(_player_interaction_component: PlayerInteractionComponent) -> void:
	_clear_manual_slide_state()
	_is_patrol_finger_active = false
	super.equip(_player_interaction_component)
	_restore_ready_pose()


func _apply_magazine_mesh(magazine: AttachmentItemPD) -> void:
	if _state == WeaponState.RELOADING and _reload_is_mag_swap and magazine == null:
		return
	if magazine_visual != null:
		magazine_visual.visible = magazine != null


func show_reload_magazine() -> void:
	if _state == WeaponState.RELOADING and _reload_is_mag_swap \
			and _mechanics.operation_phase == FirearmMechanicalState.PHASE_RELOAD_MAG_IN:
		magazine_visual.show()


func hide_reload_magazine() -> void:
	if _state == WeaponState.RELOADING and _reload_is_mag_swap \
			and _mechanics.operation_phase == FirearmMechanicalState.PHASE_RELOAD_MAG_IN:
		magazine_visual.hide()


func release_reload_bolt() -> void:
	if (_state == WeaponState.RELOADING or _manual_slide_op == &"slide_release") and _mechanics != null and _mechanics.bolt_locked_open:
		_mechanics.bolt_locked_open = false
		_commit_mechanics_to_item()


func manipulate_slide() -> bool:
	if not _setup_valid or not visible or _mechanics == null or animation_player == null:
		return false
	if _state != WeaponState.IDLE or _is_player_input_blocked() or _obstruction_blocked:
		return false
	if _is_wield_tween_running() or _is_busy_animation_playing():
		return false

	var clip: String = "slide_release" if _mechanics.bolt_locked_open else "chamber"
	if not animation_player.has_animation(clip):
		return false

	if is_ads_active():
		_cancel_ads_with_duration(ads_to_sprint_time, true)

	_cancel_mechanical_tweens()
	_is_patrol_finger_active = false
	_trigger_held = false
	_manual_slide_op = StringName(clip)
	_manual_slide_committed = false
	_manual_slide_event_time = _find_event_time(clip, &"on_anim_chamber_feed", 0.44 if clip == "slide_release" else 0.55)
	_state = WeaponState.CYCLING

	if _manual_slide_op == &"chamber":
		_mechanics.begin_bolt_cycle()

	_ensure_foley_playback()
	if not _play_anim(clip):
		_abort_manual_slide_if_active()
		return false
	return true


func _get_reload_animation_name() -> String:
	_reload_event_index = 0
	if _mechanics.has_no_magazine():
		if _mechanics.chamber_rounds > 0:
			return "reload_no_mag_tactical"
		return "reload_no_mag_catch" if _mechanics.bolt_locked_open else "reload_no_mag"
	if _mechanics.chamber_rounds > 0:
		return "reload"
	if _mechanics.magazine_rounds > 0 and _ammo.find_best_spare_magazine(_item_ref).is_empty():
		return "chamber"
	if _mechanics.bolt_locked_open:
		return "reload_empty"
	return "reload_charge"


func _is_reload_animation(clip: StringName) -> bool:
	return clip in RELOAD_CLIPS


func _apply_mechanics_visual_state() -> void:
	if (_state == WeaponState.RELOADING or _manual_slide_op != &"") and _mechanics != null and _shoot_motion != null:
		# The source tracks own the bolt's travel until the reload or manual slide op has finished.
		_shoot_motion.fire_part_locked = _mechanics.bolt_locked_open
		return
	super._apply_mechanics_visual_state()


func _advance_reload_keyframes() -> void:
	if _state != WeaponState.RELOADING or not animation_player.is_playing():
		return
	var clip := animation_player.get_animation(animation_player.current_animation)
	if clip == null:
		return
	var events: Array = clip.get_meta("gameplay_events", [])
	while _reload_event_index < events.size():
		var event: Dictionary = events[_reload_event_index]
		if animation_player.current_animation_position < float(event.time):
			break
		_reload_event_index += 1
		call(event.method)


func _play_shoot_visual() -> bool:
	if _is_patrol_finger_active:
		_is_patrol_finger_active = false
		_restore_ready_pose()
	super._play_shoot_visual()
	animation_player.play("fire_pose")
	return false


func _on_shoot_visual_finished() -> void:
	if _state == WeaponState.IDLE and _manual_slide_op == &"" and not _is_busy_animation_playing():
		if _mechanics != null and _mechanics.bolt_locked_open:
			_restore_ready_pose()
		else:
			_apply_mechanics_visual_state()


func _on_anim_finished(clip: StringName) -> void:
	if _manual_slide_op != &"" and clip == _manual_slide_op:
		_commit_manual_slide()
		_clear_manual_slide_state()
		_state = WeaponState.IDLE
		rig.reset_bone_poses()
		_restore_ready_pose()
		return

	if clip in DRY_FIRE_CLIPS:
		_restore_ready_pose()
		return

	super._on_anim_finished(clip)
	if _is_reload_animation(clip) or clip in [&"fire_pose", &"equip"]:
		_restore_ready_pose()


func _apply_static_pose_clip(clip: StringName) -> void:
	if animation_player == null or not animation_player.has_animation(clip):
		return
	animation_player.play(clip)
	animation_player.advance(0.0)
	animation_player.stop(true)
	$FirstPersonArms.reset_grips()


func _restore_ready_pose() -> void:
	var pose_clip := &"ready"
	if _is_patrol_finger_active and animation_player != null and animation_player.has_animation(patrol_animation_name):
		pose_clip = patrol_animation_name
	elif _mechanics != null and _mechanics.bolt_locked_open and animation_player != null and animation_player.has_animation(&"catch_idle_on"):
		pose_clip = &"catch_idle_on"
	_apply_static_pose_clip(pose_clip)
	if _item_ref != null:
		_apply_magazine_mesh(_item_ref.get_magazine())
	_apply_mechanics_visual_state()
	if pose_clip != patrol_animation_name and _trigger != null \
			and (_trigger._tween == null or not _trigger._tween.is_running()) \
			and _trigger._finger_weight <= 0.001:
		_bind_trigger_finger()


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
			_play_anim("dry_fire")


func _load_reload_foley() -> void:
	_reload_foley.clear()
	var dirs: Array[String] = []
	if not reload_foley_directory.is_empty():
		dirs.append(reload_foley_directory)
	if FOLEY_RESOURCE_DIR != reload_foley_directory:
		dirs.append(FOLEY_RESOURCE_DIR)
	for cue: StringName in RELOAD_FOLEY_FILES:
		var filename: String = RELOAD_FOLEY_FILES[cue]
		var clip: AudioStreamWAV = null
		for dir_path in dirs:
			var full_path := dir_path.path_join(filename)
			if full_path.begins_with("res://") and ResourceLoader.exists(full_path):
				clip = load(full_path) as AudioStreamWAV
			if clip == null:
				var abs_path := ProjectSettings.globalize_path(full_path) if full_path.begins_with("res://") else full_path
				if FileAccess.file_exists(abs_path):
					clip = AudioStreamWAV.load_from_file(abs_path)
			if clip != null:
				break
		if clip == null:
			_reload_foley.clear()
			return
		_reload_foley[cue] = clip


func _ensure_foley_playback() -> void:
	if _reload_foley.is_empty() or _audio_reload == null:
		return
	if not (_audio_reload.stream is AudioStreamPolyphonic):
		_audio_reload.stream = AudioStreamPolyphonic.new()
	if not _audio_reload.playing and _audio_reload.is_inside_tree():
		_audio_reload.play()
	if _audio_reload.playing:
		_reload_foley_playback = _audio_reload.get_stream_playback() as AudioStreamPlaybackPolyphonic


func _play_reload_sound() -> void:
	if _reload_foley.is_empty():
		super._play_reload_sound()
		return
	_ensure_foley_playback()


func play_reload_foley(cue: StringName) -> void:
	if _reload_foley.is_empty():
		return
	if _reload_foley_playback == null:
		_ensure_foley_playback()
	if _reload_foley_playback == null:
		return
	var clip := _reload_foley.get(cue) as AudioStreamWAV
	if clip:
		_reload_foley_playback.play_stream(clip)


func unequip() -> void:
	_abort_manual_slide_if_active()
	_is_patrol_finger_active = false
	_audio_reload.stop()
	_reload_foley_playback = null
	super.unequip()
	rig.reset_bone_poses()
	_restore_ready_pose()


func interrupt_reload() -> void:
	_abort_manual_slide_if_active()
	_is_patrol_finger_active = false
	if _state == WeaponState.RELOADING or (_audio_reload != null and _audio_reload.playing):
		_audio_reload.stop()
		_reload_foley_playback = null
	super.interrupt_reload()
	rig.reset_bone_poses()
	_restore_ready_pose()


func _bind_trigger_finger() -> void:
	var skel := trigger_finger_skeleton
	if skel == null:
		skel = get_node_or_null("FirstPersonArms/Model/FirstPersonArms/Skeleton3D") as Skeleton3D
	if _trigger != null and skel != null:
		_trigger.bind_finger(skel, trigger_finger_bones, trigger_finger_rotation_axis, trigger_finger_pull_rotations)


func _can_trigger_dry_fire() -> bool:
	if not _setup_valid or weapon_data == null or _mechanics == null or _mechanics.can_fire():
		return false
	if not visible or _state != WeaponState.IDLE or _fire_cooldown > 0.0:
		return false
	if _is_player_input_blocked() or _is_player_sprinting() or _obstruction_blocked:
		return false
	if _is_wield_tween_running() or _is_busy_animation_playing():
		return false
	return true


func _advance_manual_slide() -> void:
	if _manual_slide_op == &"" or _manual_slide_committed or animation_player == null:
		return
	if StringName(animation_player.current_animation) != _manual_slide_op:
		return
	if animation_player.current_animation_position >= _manual_slide_event_time:
		_commit_manual_slide()


func _commit_manual_slide() -> void:
	if _manual_slide_committed or _mechanics == null:
		return
	_manual_slide_committed = true

	if _manual_slide_op == &"slide_release":
		if _mechanics.magazine_rounds > 0 and _mechanics.chamber_rounds == 0 and not _mechanics.has_no_magazine():
			_mechanics.step_chamber_feed()
		else:
			_mechanics.step_bolt_close()
		_mechanics.bolt_locked_open = false
	elif _manual_slide_op == &"chamber":
		var ejected: Dictionary = _mechanics.step_bolt_open()
		if _did_eject_casing(ejected):
			_spawn_shell_casing()
		_mechanics.step_bolt_close()
		_mechanics.bolt_locked_open = false

	_commit_mechanics_to_item()
	if player_interaction_component != null and _item_ref != null:
		_item_ref.update_wieldable_data(player_interaction_component)
	_apply_mechanics_visual_state()


func _did_eject_casing(ejected: Dictionary) -> bool:
	if ejected.is_empty():
		return false
	if bool(ejected.get("spent", false)) or bool(ejected.get("has_spent_case", false)):
		return true
	return String(ejected.get("ammo_path", "")) != ""


func _update_patrol_finger_discipline() -> void:
	if _state != WeaponState.IDLE or _manual_slide_op != &"" or _is_busy_animation_playing():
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
		_apply_static_pose_clip(patrol_animation_name)
	elif not wants_patrol and _is_patrol_finger_active:
		_is_patrol_finger_active = false
		_restore_ready_pose()


func _find_event_time(clip: String, method: StringName, fallback: float) -> float:
	if animation_player == null or not animation_player.has_animation(clip):
		return fallback
	var anim: Animation = animation_player.get_animation(clip)
	if anim == null:
		return fallback
	var events: Variant = anim.get_meta(&"gameplay_events", [])
	if events is Array:
		for entry in events:
			if entry is Dictionary and StringName(entry.get("method", "")) == method:
				return float(entry.get("time", fallback))
	return fallback


func _clear_manual_slide_state() -> void:
	_manual_slide_op = &""
	_manual_slide_event_time = -1.0
	_manual_slide_committed = false


func _abort_manual_slide_if_active() -> void:
	if _manual_slide_op == &"":
		return
	if _manual_slide_op == &"chamber" and _mechanics != null:
		_mechanics.abort_operation()
	_clear_manual_slide_state()
	_state = WeaponState.IDLE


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
