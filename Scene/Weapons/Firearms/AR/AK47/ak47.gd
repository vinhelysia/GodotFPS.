extends CogitoFirearm
## AKM core animation adapter. Ammo, recoil, ADS and root Tweens stay in Cogito.

@export_group("AKM Foley")
@export var foley: Dictionary[StringName, AudioStream] = {}
@export_group("Trigger Finger")
@export_enum("X", "Y", "Z") var trigger_finger_rotation_axis: int = 1
@export var trigger_finger_pull_rotations := Vector3(2.5, 11.0, 2.0)

const RELOAD_CLIPS: Array[StringName] = [
	&"reload", &"reload_empty", &"reload_no_mag", &"reload_no_mag_tactical", &"load_one", &"chamber",
]
const MESH_ROOT := "FirstPersonArms/Model/FirstPersonArms/Skeleton3D/WeaponBone/Rig/"
var _patrol := false
var _manual_rack := false
var _rack_opened := false
var _rack_closed := false
var _foley_playback: AudioStreamPlaybackPolyphonic


func _ready() -> void:
	super._ready()
	_restore_ready_pose()
	_bind_trigger_finger()


func _process(delta: float) -> void:
	super._process(delta)
	if _manual_rack:
		_advance_clip_events()
	if _state != WeaponState.IDLE or _is_busy_animation_playing() or _is_wield_tween_running():
		return
	var wants_patrol := visible and _is_player_sprinting() and not is_ads_active()
	if wants_patrol != _patrol:
		_patrol = wants_patrol
		_apply_static_pose_clip(&"patrol_finger" if _patrol else &"ready")


func equip(interaction: PlayerInteractionComponent) -> void:
	_patrol = false
	super.equip(interaction)
	_restore_ready_pose()


func _bind_trigger_finger() -> void:
	var skeleton := get_node_or_null("FirstPersonArms/Model/FirstPersonArms/Skeleton3D") as Skeleton3D
	if _trigger != null and skeleton != null:
		_trigger.bind_finger(skeleton,
			PackedStringArray(["Base HumanRDigit21", "Base HumanRDigit22", "Base HumanRDigit23"]),
			trigger_finger_rotation_axis, trigger_finger_pull_rotations)


func _apply_static_pose_clip(clip: StringName) -> void:
	if animation_player == null or not animation_player.has_animation(clip):
		return
	animation_player.play(clip)
	animation_player.advance(0.0)
	animation_player.stop(true)
	$FirstPersonArms.reset_grips()


func _restore_ready_pose() -> void:
	_apply_static_pose_clip(&"ready")
	_apply_magazine_mesh(_item_ref.get_magazine() if _item_ref != null else null)
	if _trigger != null and _trigger._finger_weight < 0.001 \
			and (_trigger._tween == null or not _trigger._tween.is_running()):
		_bind_trigger_finger()


func _is_busy_animation_playing() -> bool:
	return animation_player != null and animation_player.is_playing() \
		and StringName(animation_player.current_animation) in RELOAD_CLIPS + [&"dry_fire"]


func _is_wield_tween_running() -> bool:
	return _wield_tween != null and _wield_tween.is_running()


func _get_reload_animation_name() -> String:
	if _mechanics == null:
		return "reload"
	var spare := _ammo.find_best_spare_magazine(_item_ref)
	if _mechanics.has_no_magazine():
		if spare.is_empty():
			return "load_one"
		return "reload_no_mag_tactical" if _mechanics.chamber_rounds > 0 else "reload_no_mag"
	if _mechanics.chamber_rounds == 0 and _mechanics.magazine_rounds > 0 and spare.is_empty():
		return "chamber"
	return "reload" if _mechanics.chamber_rounds > 0 else "reload_empty"


func _is_reload_animation(clip: StringName) -> bool:
	return clip in RELOAD_CLIPS


func reload() -> void:
	# Fire/dry-fire clips are visual layers, not locks on the existing reload API.
	if animation_player != null and StringName(animation_player.current_animation) in [&"fire_pose", &"dry_fire"]:
		animation_player.stop(true)
	super.reload()


func action_secondary(released: bool) -> void:
	# Preserve procedural ADS during a shot; this clip only supplies finger motion.
	if animation_player != null and animation_player.current_animation == &"fire_pose":
		animation_player.stop(true)
	super.action_secondary(released)


func _advance_reload_keyframes() -> void:
	# Source metadata replaces generic normalized ratios; core callbacks are phase guarded.
	if _state == WeaponState.RELOADING:
		_advance_clip_events()


func _advance_clip_events() -> void:
	if animation_player == null or not animation_player.is_playing():
		return
	var clip := animation_player.get_animation(animation_player.current_animation)
	var events: Array = clip.get_meta(&"gameplay_events", [])
	for event: Dictionary in events:
		if animation_player.current_animation_position < float(event["time"]):
			continue
		var method := StringName(event["method"])
		if method == &"rack_open" or method == &"rack_close":
			if _manual_rack:
				call(method)
			elif method == &"rack_close" and _state == WeaponState.RELOADING and _reload_is_chamber_rack_only:
				on_anim_chamber_feed()
		elif _state == WeaponState.RELOADING:
			call(method)


func _play_shoot_visual() -> bool:
	if _patrol:
		_patrol = false
		_restore_ready_pose()
	super._play_shoot_visual()
	animation_player.play(&"fire_pose")
	return false


func action_primary(item: InventoryItemPD, released: bool) -> void:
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


func _on_anim_finished(clip: StringName) -> void:
	if _manual_rack and clip == &"chamber":
		rack_open()
		rack_close()
		_manual_rack = false
		_state = WeaponState.IDLE
		_restore_ready_pose()
		return
	super._on_anim_finished(clip)
	if clip in RELOAD_CLIPS or clip == &"dry_fire":
		_restore_ready_pose()


func manipulate_slide() -> bool:
	if not _setup_valid or not visible or _mechanics == null or _state != WeaponState.IDLE:
		return false
	if _is_player_input_blocked() or _obstruction_blocked or _is_player_sprinting() \
			or _is_wield_tween_running() or _is_busy_animation_playing():
		return false
	_shoot_motion.cancel(true)
	_manual_rack = true
	_rack_opened = false
	_rack_closed = false
	_patrol = false
	_trigger_held = false
	_mechanics.begin_bolt_cycle()
	_state = WeaponState.CYCLING
	if _play_anim("chamber"):
		return true
	_mechanics.abort_operation()
	_manual_rack = false
	_state = WeaponState.IDLE
	return false


func rack_open() -> void:
	if not _manual_rack or _rack_opened:
		return
	_rack_opened = true
	var ejected := _mechanics.step_bolt_open()
	if bool(ejected.get("spent", false)) or bool(ejected.get("has_spent_case", false)) \
			or String(ejected.get("ammo_path", "")) != "":
		_spawn_shell_casing()
	_commit_mechanics_to_item()


func rack_close() -> void:
	if not _manual_rack or not _rack_opened or _rack_closed:
		return
	_rack_closed = true
	_mechanics.step_bolt_close()
	_commit_mechanics_to_item()


func _apply_magazine_mesh(magazine: AttachmentItemPD) -> void:
	if _state == WeaponState.RELOADING:
		return # The outgoing visual remains in the hand until native MagHide.
	super._apply_magazine_mesh(magazine)
	var empty := _mechanics != null and _mechanics.magazine_rounds == 0
	get_node(MESH_ROOT + "MagazineMotion/Magazine").visible = magazine != null and not empty
	get_node(MESH_ROOT + "MagazineMotion/EmptyMagazine").visible = magazine != null and empty
	get_node(MESH_ROOT + "ReplacementMagazineMotion/ReplacementMagazine").hide()


func begin_reload_visual() -> void:
	if _state != WeaponState.RELOADING:
		return
	var has_mag := _item_ref != null and _item_ref.get_magazine() != null
	var empty := _mechanics != null and _mechanics.magazine_rounds == 0
	get_node(MESH_ROOT + "MagazineMotion/Magazine").visible = has_mag and not empty
	get_node(MESH_ROOT + "MagazineMotion/EmptyMagazine").visible = has_mag and empty
	get_node(MESH_ROOT + "ReplacementMagazineMotion/ReplacementMagazine").hide()


func set_reload_magazine(show_incoming: bool) -> void:
	if _state != WeaponState.RELOADING:
		return
	if show_incoming:
		get_node(MESH_ROOT + "ReplacementMagazineMotion/ReplacementMagazine").show()
		return
	get_node(MESH_ROOT + "MagazineMotion/Magazine").hide()
	get_node(MESH_ROOT + "MagazineMotion/EmptyMagazine").hide()


func _play_reload_sound() -> void:
	if foley.is_empty():
		super._play_reload_sound()


func play_foley(cue: StringName) -> void:
	var stream := foley.get(cue) as AudioStream
	if stream == null or _audio_reload == null or not _audio_reload.is_inside_tree():
		return
	if not (_audio_reload.stream is AudioStreamPolyphonic):
		_audio_reload.stream = AudioStreamPolyphonic.new()
	if not _audio_reload.playing:
		_audio_reload.play()
	_foley_playback = _audio_reload.get_stream_playback() as AudioStreamPlaybackPolyphonic
	if _foley_playback != null:
		_foley_playback.play_stream(stream)


func interrupt_reload() -> void:
	if _manual_rack and _mechanics != null:
		_mechanics.abort_operation()
		_manual_rack = false
		_state = WeaponState.IDLE
	if _audio_reload != null:
		_audio_reload.stop()
	_foley_playback = null
	super.interrupt_reload()
	_patrol = false
	_restore_ready_pose()


func unequip() -> void:
	interrupt_reload()
	super.unequip()
