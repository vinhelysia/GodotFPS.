extends CogitoFirearm

const SLIDE_LOCKED_OFFSET := Vector3(-0.455421, 0.0, 0.0)
const BARREL_LOCKED_OFFSET := Vector3(-0.084922, -0.012789, 0.0)
const BARREL_LOCKED_ROT := Quaternion(0.0, 0.0, 0.0169856, 0.999856)
const SLIDE_CATCH_LOCKED_ROT := Quaternion(0.0, 0.0, -0.0260334, 0.999661)
const HAMMER_ARMED_ROT := Quaternion(0.0, 0.0, 0.389418, 0.921061)
const HAMMER_DISARMED_ROT := Quaternion.IDENTITY
const TRIGGER_DISARMED_ROT := Quaternion(0.0, 0.0, 0.130525, 0.991445)

const RELOAD_CLIPS: Array[StringName] = [
	&"reload",
	&"reload_empty",
	&"reload_charge",
	&"reload_no_mag",
	&"reload_no_mag_catch",
	&"reload_no_mag_tactical",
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
const DRY_FIRE_CLIPS: Array[StringName] = [
	&"dry_fire",
	&"dry_fire_disarmed",
	&"dry_fire_catch",
]
const RELOAD_FOLEY_FILES := {
	&"button": "fiveseven_mag_releasebutton.wav",
	&"catch_button": "grach_catch_button.wav",
	&"gun_flip": "weapon_generic_pistol_spin2.wav",
	&"hammer": "pm_trigger_hammer.wav",
	&"hand_off": "hand_grip3.wav",
	&"hand_on": "hand_grip4.wav",
	&"mag_in": "fiveseven_mag_in.wav",
	&"mag_out": "fiveseven_mag_out.wav",
	&"mag_rattle": "fiveseven_mag_rattle.wav",
	&"pouch_in": "generic_mag_pouch_in1.wav",
	&"pouch_out": "generic_mag_pouch_out1.wav",
	&"slide_in": "1911_slide_in_fast.wav",
	&"slide_out": "1911_slide_out.wav",
	&"trigger": "pm_trigger_empty.wav",
}

@export_group("Trigger Finger")
@export var trigger_finger_skeleton: Skeleton3D
@export var trigger_finger_bones := PackedStringArray(["Base HumanRDigit21", "Base HumanRDigit22", "Base HumanRDigit23"])
@export_enum("X", "Y", "Z") var trigger_finger_rotation_axis: int = 1
@export var trigger_finger_pull_rotations := Vector3(-4.0, 22.0, -6.0)

@export_group("Patrol Sprint")
@export var enable_patrol_finger_discipline: bool = true
@export var patrol_animation_name := &"patrol_finger"

@export_group("Local Reload Foley")
@export_dir var reload_foley_directory := "res://Assets/SFX/Firearm/USP"

var _hammer_armed: bool = true
var _manual_slide_op: StringName = &""
var _manual_slide_event_time: float = -1.0
var _manual_slide_committed: bool = false
var _patrol_finger_active: bool = false

var _reload_foley: Dictionary = {}
var _foley_player: AudioStreamPlayer3D
var _foley_playback: AudioStreamPlaybackPolyphonic

var _rest_captured: bool = false
var _body_rest_transform := Transform3D.IDENTITY
var _rig_rest_transform := Transform3D.IDENTITY
var _slide_rest_pos := Vector3.ZERO
var _barrel_rest_pos := Vector3.ZERO
var _barrel_rest_quat := Quaternion.IDENTITY
var _slide_catch_rest_quat := Quaternion.IDENTITY
var _trigger_rest_quat := Quaternion.IDENTITY

@onready var _body_node: Node3D = get_node_or_null("Body") as Node3D
@onready var _rig_node: Node3D = get_node_or_null("Rig") as Node3D
@onready var _slide_node: Node3D = get_node_or_null("Rig/Slide") as Node3D
@onready var _barrel_node: Node3D = get_node_or_null("Rig/Barrel") as Node3D
@onready var _slide_catch_node: Node3D = get_node_or_null("Body/SlideCatch") as Node3D
@onready var _hammer_node: Node3D = get_node_or_null("Rig/Hammer") as Node3D
@onready var _mag_node: Node3D = get_node_or_null("Rig/Magazine") as Node3D
@onready var _empty_mag_node: Node3D = get_node_or_null("Rig/EmptyMagazine") as Node3D
@onready var _trigger_node: Node3D = get_node_or_null("trigger") as Node3D


func _ready() -> void:
	_capture_usp_rest_transforms()
	super._ready()
	if _shoot_motion != null and not _shoot_motion.shoot_visual_finished.is_connected(_on_shoot_visual_finished):
		_shoot_motion.shoot_visual_finished.connect(_on_shoot_visual_finished)
	_setup_foley_audio()
	_restore_ready_pose()
	_bind_trigger_finger()


func _process(delta: float) -> void:
	super._process(delta)
	_advance_manual_slide()
	_update_patrol_finger_discipline()


func equip(_player_interaction_component: PlayerInteractionComponent) -> void:
	_clear_manual_slide_state()
	_patrol_finger_active = false
	super.equip(_player_interaction_component)
	_restore_ready_pose()


func unequip() -> void:
	_abort_manual_slide_if_active()
	_patrol_finger_active = false
	super.unequip()


func interrupt_reload() -> void:
	_abort_manual_slide_if_active()
	_patrol_finger_active = false
	super.interrupt_reload()
	_restore_ready_pose()


func action_primary(item: InventoryItemPD, released: bool) -> void:
	if not released and _can_trigger_dry_fire():
		_item_ref = item
		_trigger_held = true
		_play_dry_fire_clip()
		return
	super.action_primary(item, released)


func manipulate_slide() -> bool:
	if not visible or _mechanics == null or animation_player == null:
		return false
	if _state != WeaponState.IDLE or _is_player_input_blocked() or _obstruction_blocked:
		return false
	if _is_wield_tween_running() or _is_blocking_animation_playing():
		return false

	var clip: String = "slide_release" if _mechanics.bolt_locked_open else "chamber"
	if not animation_player.has_animation(clip):
		return false

	if is_ads_active():
		_cancel_ads_with_duration(ads_to_sprint_time, true)

	_cancel_mechanical_tweens()
	_patrol_finger_active = false
	_manual_slide_op = StringName(clip)
	_manual_slide_committed = false
	_manual_slide_event_time = _find_event_time(clip, &"on_anim_chamber_feed", 0.9 if clip == "slide_release" else 1.55)
	_state = WeaponState.CYCLING

	if _manual_slide_op == &"chamber":
		_mechanics.begin_bolt_cycle()

	if not _play_anim(clip):
		_abort_manual_slide_if_active()
		return false
	return true


func show_reload_magazine() -> void:
	if _mag_node != null:
		_mag_node.visible = true
	if _empty_mag_node != null:
		_empty_mag_node.visible = false


func hide_reload_magazine() -> void:
	if _mag_node != null:
		_mag_node.visible = false
	if _empty_mag_node != null:
		_empty_mag_node.visible = false


func release_reload_bolt() -> void:
	_apply_slide_and_catch_pose(false)


func play_reload_foley(cue: StringName) -> void:
	var stream: AudioStream = _reload_foley.get(cue, null)
	if stream == null or _foley_player == null:
		return
	if _foley_playback != null and _foley_player.is_inside_tree():
		_foley_playback.play_stream(stream)
		return
	_foley_player.stream = stream
	_foley_player.play()


func on_anim_chamber_feed() -> void:
	_hammer_armed = true
	super.on_anim_chamber_feed()
	_apply_mechanics_visual_state()


func on_cycle_complete() -> void:
	super.on_cycle_complete()
	_apply_mechanics_visual_state()


func _get_reload_animation_name() -> String:
	var clip := "reload"
	if _mechanics != null:
		var bolt_open := _mechanics.bolt_locked_open
		var needs_chamber := _mechanics.chamber_rounds <= 0 or _mechanics.has_spent_case()
		if _mechanics.has_no_magazine():
			if bolt_open:
				clip = "reload_no_mag_catch"
			elif needs_chamber:
				clip = "reload_no_mag"
			else:
				clip = "reload_no_mag_tactical"
		else:
			if bolt_open:
				clip = "reload_empty"
			elif needs_chamber:
				clip = "reload_charge"
			else:
				clip = "reload"
	_sync_reload_ratios_from_animation(clip)
	return clip


func _is_reload_animation(clip: StringName) -> bool:
	return clip in RELOAD_CLIPS


func _advance_reload_keyframes() -> void:
	if animation_player != null and _is_reload_animation(animation_player.current_animation):
		_sync_reload_ratios_from_animation(animation_player.current_animation)
	super._advance_reload_keyframes()


func _play_shoot_visual() -> bool:
	_hammer_armed = true
	if _patrol_finger_active:
		_patrol_finger_active = false
		_restore_ready_pose()
	var used_anim := super._play_shoot_visual()
	if _mechanics != null and _mechanics.bolt_locked_open:
		if _barrel_node != null:
			_barrel_node.position = _barrel_rest_pos + BARREL_LOCKED_OFFSET
			_barrel_node.quaternion = BARREL_LOCKED_ROT
		if _slide_catch_node != null:
			_slide_catch_node.quaternion = SLIDE_CATCH_LOCKED_ROT
		_apply_hammer_and_trigger_pose()
	return used_anim


func _on_shoot_visual_finished() -> void:
	if _state == WeaponState.IDLE and not _is_busy_animation_playing():
		if _mechanics != null and _mechanics.bolt_locked_open:
			_restore_ready_pose()
		else:
			_apply_mechanics_visual_state()


func _play_reload_sound() -> void:
	if not _reload_foley.is_empty():
		return
	super._play_reload_sound()


func _apply_mechanics_visual_state() -> void:
	super._apply_mechanics_visual_state()
	if not _rest_captured:
		return
	var locked := _mechanics != null and _mechanics.bolt_locked_open
	_apply_slide_and_catch_pose(locked)
	_apply_hammer_and_trigger_pose()
	if _state != WeaponState.RELOADING:
		if _empty_mag_node != null:
			_empty_mag_node.visible = false
		if _mag_node != null:
			_mag_node.visible = _mechanics == null or not _mechanics.has_no_magazine()


func _on_anim_finished(clip: StringName) -> void:
	if _manual_slide_op != &"" and clip == _manual_slide_op:
		_commit_manual_slide()
		_clear_manual_slide_state()
		_state = WeaponState.IDLE
		_restore_ready_pose()
		return

	if clip in DRY_FIRE_CLIPS:
		_restore_ready_pose()
		return

	if _is_reload_animation(clip) and clip != &"reload" and clip != &"reload_no_mag_tactical":
		_hammer_armed = true

	super._on_anim_finished(clip)
	if _is_reload_animation(clip) or clip == &"equip":
		_restore_ready_pose()


func _apply_static_pose_clip(clip: StringName) -> void:
	if animation_player == null or not animation_player.has_animation(clip):
		return
	animation_player.play(clip)
	animation_player.advance(0.0)
	animation_player.stop(true)


func _restore_ready_pose() -> void:
	if _body_node != null and _rest_captured:
		_body_node.transform = _body_rest_transform
	if _rig_node != null and _rest_captured:
		_rig_node.transform = _rig_rest_transform

	var idle_clip := "ready"
	if _mechanics != null and _mechanics.bolt_locked_open:
		idle_clip = "catch_idle_on"
	elif not _hammer_armed:
		idle_clip = "idle_disarmed"

	_apply_static_pose_clip(StringName(idle_clip))
	_apply_mechanics_visual_state()
	if _trigger != null and (_trigger._tween == null or not _trigger._tween.is_running()):
		_bind_trigger_finger()


func _apply_slide_and_catch_pose(locked: bool) -> void:
	if _slide_node != null:
		var locked_offset := fire_part_position_offset if not fire_part_position_offset.is_zero_approx() else SLIDE_LOCKED_OFFSET
		_slide_node.position = _slide_rest_pos + locked_offset if locked else _slide_rest_pos
	if _barrel_node != null:
		_barrel_node.position = _barrel_rest_pos + BARREL_LOCKED_OFFSET if locked else _barrel_rest_pos
		_barrel_node.quaternion = BARREL_LOCKED_ROT if locked else _barrel_rest_quat
	if _slide_catch_node != null:
		_slide_catch_node.quaternion = SLIDE_CATCH_LOCKED_ROT if locked else _slide_catch_rest_quat


func _apply_hammer_and_trigger_pose() -> void:
	var armed := _hammer_armed or (_mechanics != null and _mechanics.bolt_locked_open)
	if _hammer_node != null:
		_hammer_node.quaternion = HAMMER_ARMED_ROT if armed else HAMMER_DISARMED_ROT
	if _trigger_node != null:
		_trigger_node.quaternion = _trigger_rest_quat if armed else TRIGGER_DISARMED_ROT


func _can_trigger_dry_fire() -> bool:
	if _mechanics == null or _mechanics.can_fire():
		return false
	if not visible or _state != WeaponState.IDLE or _fire_cooldown > 0.0:
		return false
	if _is_player_input_blocked() or _is_player_sprinting() or _obstruction_blocked:
		return false
	if _is_wield_tween_running() or _is_busy_animation_playing():
		return false
	return true


func _play_dry_fire_clip() -> void:
	if _patrol_finger_active:
		_patrol_finger_active = false
	var clip := "dry_fire"
	if _mechanics != null and _mechanics.bolt_locked_open:
		clip = "dry_fire_catch"
	elif not _hammer_armed:
		clip = "dry_fire_disarmed"
	else:
		_hammer_armed = false
	_play_anim(clip)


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

	_hammer_armed = true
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
	if wants_patrol and not _patrol_finger_active:
		_patrol_finger_active = true
		_apply_static_pose_clip(patrol_animation_name)
	elif not wants_patrol and _patrol_finger_active:
		_patrol_finger_active = false
		_restore_ready_pose()


func _sync_reload_ratios_from_animation(clip: String) -> void:
	if animation_player == null or not animation_player.has_animation(clip):
		return
	var anim: Animation = animation_player.get_animation(clip)
	if anim == null or anim.length <= 0.0:
		return
	var events: Variant = anim.get_meta(&"gameplay_events", [])
	if not (events is Array):
		return

	var has_out := false
	var has_in := false
	var has_feed := false
	for entry in events:
		if not (entry is Dictionary):
			continue
		var method_name := String(entry.get("method", ""))
		var t := float(entry.get("time", 0.0))
		var ratio := t / anim.length
		if method_name == "on_anim_mag_out":
			reload_mag_out_ratio = clampf(ratio, 0.05, 0.95)
			has_out = true
		elif method_name == "on_anim_mag_in":
			reload_mag_in_ratio = clampf(ratio, 0.05, 0.95)
			has_in = true
		elif method_name == "on_anim_chamber_feed":
			reload_chamber_feed_ratio = clampf(ratio, 0.05, 0.99)
			has_feed = true

	if not has_out:
		reload_mag_out_ratio = 0.05
	if not has_in:
		reload_mag_in_ratio = 0.70
	if not has_feed:
		reload_chamber_feed_ratio = 0.99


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


func _bind_trigger_finger() -> void:
	var skel := trigger_finger_skeleton
	if skel == null:
		skel = get_node_or_null("FirstPersonArms/Model/FirstPersonArms/Skeleton3D") as Skeleton3D
	if _trigger != null and skel != null:
		_trigger.bind_finger(skel, trigger_finger_bones, trigger_finger_rotation_axis, trigger_finger_pull_rotations)


func _setup_foley_audio() -> void:
	_load_reload_foley()
	_foley_player = get_node_or_null("FoleyAudioPlayer") as AudioStreamPlayer3D
	if _foley_player == null:
		_foley_player = AudioStreamPlayer3D.new()
		_foley_player.name = "FoleyAudioPlayer"
		_foley_player.unit_size = 4.0
		_foley_player.max_distance = 12.0
		if audio_stream_player_3d != null:
			_foley_player.bus = audio_stream_player_3d.bus
		add_child(_foley_player)
	var poly := AudioStreamPolyphonic.new()
	poly.polyphony = 8
	_foley_player.stream = poly
	if _foley_player.is_inside_tree():
		_foley_player.play()
		_foley_playback = _foley_player.get_stream_playback() as AudioStreamPlaybackPolyphonic


func _load_reload_foley() -> void:
	_reload_foley.clear()
	if reload_foley_directory.is_empty():
		return
	for cue in RELOAD_FOLEY_FILES:
		var filename: String = RELOAD_FOLEY_FILES[cue]
		var res_path := reload_foley_directory.path_join(filename)
		var stream: AudioStream = null
		if ResourceLoader.exists(res_path):
			stream = load(res_path) as AudioStream
		if stream == null:
			var abs_path := ProjectSettings.globalize_path(res_path) if res_path.begins_with("res://") else res_path
			if FileAccess.file_exists(abs_path):
				stream = AudioStreamWAV.load_from_file(abs_path)
		if stream != null:
			_reload_foley[cue] = stream


func _capture_usp_rest_transforms() -> void:
	if _rest_captured:
		return
	_rest_captured = true
	if _body_node != null:
		_body_rest_transform = _body_node.transform
	if _rig_node != null:
		_rig_rest_transform = _rig_node.transform
	if _slide_node != null:
		_slide_rest_pos = _slide_node.position
	if _barrel_node != null:
		_barrel_rest_pos = _barrel_node.position
		_barrel_rest_quat = _barrel_node.quaternion
	if _slide_catch_node != null:
		_slide_catch_rest_quat = _slide_catch_node.quaternion
	if _trigger_node != null:
		_trigger_rest_quat = _trigger_node.quaternion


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
