extends CogitoFirearm

## First-person AS VAL controller wiring EFT core animations, foley cues,
## patrol finger discipline, manual bolt rack, chamber round FX, and 20/30-rd magazine swaps.

const RELOAD_CLIPS: Array[StringName] = [
	&"reload",
	&"reload_empty",
	&"reload_no_mag",
	&"reload_no_mag_tactical",
	&"load_one",
	&"chamber",
]
const BUSY_CLIPS: Array[StringName] = [
	&"reload",
	&"reload_empty",
	&"reload_no_mag",
	&"reload_no_mag_tactical",
	&"load_one",
	&"chamber",
	&"equip",
	&"unequip",
	&"dry_fire",
]

@export_group("Trigger Finger")
@export var trigger_finger_bones := PackedStringArray([
	"Base HumanRDigit21",
	"Base HumanRDigit22",
	"Base HumanRDigit23",
])
@export_enum("X", "Y", "Z") var trigger_finger_rotation_axis: int = 1
@export var trigger_finger_pull_rotations := Vector3(4.0, 18.0, 6.0)

@export_group("Patrol Finger Discipline")
@export var enable_patrol_finger_discipline: bool = true
@export var patrol_animation_name := &"patrol_finger"

@export_group("Foley Audio")
@export var foley: Dictionary[StringName, AudioStream] = {}

@export_group("Visual Rig Nodes")
@export var skeleton_path: NodePath = NodePath("FirstPersonArms/Model/FirstPersonArms/Skeleton3D")
@export var arms_ik_path: NodePath = NodePath("FirstPersonArms/Model/FirstPersonArms/Skeleton3D/ArmsIK")
@export var trigger_motion_path: NodePath = NodePath("FirstPersonArms/Model/FirstPersonArms/Skeleton3D/WeaponBone/TriggerPivot/TriggerMotion")
@export var magazine_node_path: NodePath = NodePath("FirstPersonArms/Model/FirstPersonArms/Skeleton3D/WeaponBone/Rig/MagazinePivot/MagazineMotion/Magazine")
@export var empty_magazine_node_path: NodePath = NodePath("FirstPersonArms/Model/FirstPersonArms/Skeleton3D/WeaponBone/Rig/MagazinePivot/MagazineMotion/EmptyMagazine")
@export var replacement_magazine_node_path: NodePath = NodePath("FirstPersonArms/Model/FirstPersonArms/Skeleton3D/WeaponBone/Rig/ReplacementMagazinePivot/ReplacementMagazineMotion/ReplacementMagazine")
@export var chamber_round_node_path: NodePath = NodePath("FirstPersonArms/Model/FirstPersonArms/Skeleton3D/WeaponBone/Rig/ChamberRoundPivot/ChamberRoundMotion/ChamberRound")
@export var selector_motion_path: NodePath = NodePath("FirstPersonArms/Model/FirstPersonArms/Skeleton3D/WeaponBone/Rig/SelectorPivot/SelectorMotion/Selector")

@onready var _skeleton: Skeleton3D = get_node_or_null(skeleton_path) as Skeleton3D
@onready var _magazine_node: Node3D = get_node_or_null(magazine_node_path) as Node3D
@onready var _empty_magazine_node: Node3D = get_node_or_null(empty_magazine_node_path) as Node3D
@onready var _replacement_magazine_node: Node3D = get_node_or_null(replacement_magazine_node_path) as Node3D
@onready var _chamber_round_node: Node3D = get_node_or_null(chamber_round_node_path) as Node3D
@onready var _selector_motion: Node3D = get_node_or_null(selector_motion_path) as Node3D

var _foley_playback: AudioStreamPlaybackPolyphonic = null
var _patrol_active: bool = false
var _manual_rack: bool = false
var _rack_opened: bool = false
var _rack_closed: bool = false
var _reload_event_index: int = 0
var _is_full_auto: bool = true
var _default_mag_meshes: Dictionary = {}


func _ready() -> void:
	super._ready()
	_cache_default_mag_meshes()
	_rebind_trigger_animator()
	_restore_ready_pose()
	_bind_trigger_finger()
	set_chamber_round_visible(false)


func _process(delta: float) -> void:
	super._process(delta)
	if _setup_valid and visible and _manual_rack:
		_advance_val_reload_events()


func _physics_process(delta: float) -> void:
	super._physics_process(delta)
	if _setup_valid and visible:
		_update_patrol_finger_discipline()


func equip(_player_interaction_component: PlayerInteractionComponent) -> void:
	_clear_manual_rack_state()
	_patrol_active = false
	super.equip(_player_interaction_component)
	_restore_ready_pose()
	_bind_trigger_finger()
	set_chamber_round_visible(false)


func interrupt_reload() -> void:
	_abort_manual_rack()
	_foley_playback = null
	_patrol_active = false
	super.interrupt_reload()
	_restore_ready_pose()
	_bind_trigger_finger()
	set_chamber_round_visible(false)


func unequip() -> void:
	_abort_manual_rack()
	_foley_playback = null
	_patrol_active = false
	super.unequip()
	_restore_ready_pose()


func action_primary(_passed_item_reference: InventoryItemPD, _is_released: bool) -> void:
	if _state == WeaponState.RELOADING or _state == WeaponState.CYCLING or _manual_rack:
		_trigger_held = false
		return
	var dry := (
		not _is_released
		and _can_trigger_dry_fire()
		and _fire_cooldown <= 0.0
		and not _obstruction_blocked
		and not _is_wield_tween_running()
		and not _is_busy_animation_playing()
	)
	super.action_primary(_passed_item_reference, _is_released)
	if dry:
		_patrol_active = false
		if animation_player != null and animation_player.has_animation(&"dry_fire"):
			_ensure_foley_playback()
			_play_anim("dry_fire")


func action_secondary(_is_released: bool) -> void:
	if not _is_released:
		_stop_quick_animations()
	super.action_secondary(_is_released)


func reload() -> void:
	_stop_quick_animations()
	super.reload()


func manipulate_slide() -> bool:
	if not _setup_valid or not visible or _mechanics == null or animation_player == null:
		return false
	if _state != WeaponState.IDLE or _manual_rack or _is_player_input_blocked() or _obstruction_blocked:
		return false
	if _is_wield_tween_running() or _is_busy_animation_playing():
		return false
	if not animation_player.has_animation(&"chamber"):
		return false

	_stop_quick_animations()
	if is_ads_active():
		_cancel_ads_with_duration(ads_to_sprint_time, true)

	_cancel_mechanical_tweens()
	_patrol_active = false
	_trigger_held = false
	_manual_rack = true
	_rack_opened = false
	_rack_closed = false
	_reload_event_index = 0
	_state = WeaponState.CYCLING
	_mechanics.begin_bolt_cycle()

	_ensure_foley_playback()
	if not _play_anim("chamber"):
		_clear_manual_rack_state()
		_state = WeaponState.IDLE
		return false
	return true


func set_fire_selector_auto(is_auto: bool) -> void:
	_is_full_auto = is_auto
	if _selector_motion != null:
		# Cross-bolt selector behind trigger shifts laterally between auto (rest) and semi.
		_selector_motion.position.x = 0.0 if is_auto else -0.0045
	play_foley(&"Button")


func play_foley(cue: StringName) -> void:
	var stream := foley.get(cue) as AudioStream
	if stream == null:
		return
	_ensure_foley_playback()
	if _foley_playback != null:
		_foley_playback.play_stream(stream)


func begin_reload_visual() -> void:
	var is_empty_mag := _mechanics != null and _mechanics.magazine_rounds <= 0
	var current_mag := _item_ref.get_magazine() if _item_ref != null else null
	var current_is_30 := current_mag != null and current_mag.magazine_capacity >= 30

	if current_mag != null:
		_apply_mesh_to_holder(_magazine_node, current_mag.magazine_mesh)
	if _magazine_node != null:
		_magazine_node.visible = current_mag != null and (not is_empty_mag or current_is_30)
	if _empty_magazine_node != null:
		_empty_magazine_node.visible = current_mag != null and is_empty_mag and not current_is_30
	if _replacement_magazine_node != null:
		var incoming_mag := _reload_spare_candidate.get("magazine") as AttachmentItemPD
		if incoming_mag != null:
			_apply_mesh_to_holder(_replacement_magazine_node, incoming_mag.magazine_mesh)
		elif current_mag != null:
			_apply_mesh_to_holder(_replacement_magazine_node, current_mag.magazine_mesh)
		else:
			_apply_mesh_to_holder(_replacement_magazine_node, null)
		_replacement_magazine_node.visible = false


func set_reload_magazine(show_incoming: bool) -> void:
	if show_incoming:
		if _replacement_magazine_node != null:
			_replacement_magazine_node.visible = true
	else:
		if _magazine_node != null:
			_magazine_node.visible = false
		if _empty_magazine_node != null:
			_empty_magazine_node.visible = false


func set_chamber_round_visible(show_round: bool) -> void:
	if _chamber_round_node != null:
		_chamber_round_node.visible = show_round


func rack_open() -> void:
	if not _manual_rack or _rack_opened:
		return
	_rack_opened = true
	if _mechanics != null:
		var ejected: Dictionary = _mechanics.step_bolt_open()
		if _did_eject_casing(ejected) and shell_casing_scene != null and shell_eject_point != null:
			_spawn_shell_casing()
		_commit_mechanics_to_item()
		if player_interaction_component != null and _item_ref != null:
			_item_ref.update_wieldable_data(player_interaction_component)


func rack_close() -> void:
	if _manual_rack and _rack_opened and not _rack_closed:
		_rack_closed = true
		if _mechanics != null:
			_mechanics.step_bolt_close()
			_mechanics.bolt_locked_open = false
			_commit_mechanics_to_item()
			if player_interaction_component != null and _item_ref != null:
				_item_ref.update_wieldable_data(player_interaction_component)
			_apply_mechanics_visual_state()


func _did_eject_casing(ejected: Dictionary) -> bool:
	if ejected.is_empty():
		return false
	if bool(ejected.get("was_spent", false)) or bool(ejected.get("spent", false)) or bool(ejected.get("has_spent_case", false)):
		return true
	return String(ejected.get("extracted_path", "")) != "" or String(ejected.get("ammo_path", "")) != ""


func _abort_manual_rack() -> void:
	if not _manual_rack:
		return
	if _mechanics != null:
		if not _rack_opened:
			_mechanics.abort_operation()
		elif not _rack_closed:
			_mechanics.step_bolt_close()
		_mechanics.bolt_locked_open = false
		_commit_mechanics_to_item()
	_clear_manual_rack_state()
	if _state == WeaponState.CYCLING:
		_state = WeaponState.IDLE


func on_anim_mag_out() -> void:
	if _state != WeaponState.RELOADING or _mechanics == null:
		return
	if _mechanics.operation_phase != FirearmMechanicalState.PHASE_RELOAD_MAG_OUT:
		return
	super.on_anim_mag_out()


func on_anim_mag_in() -> void:
	if _state != WeaponState.RELOADING or _mechanics == null:
		return
	super.on_anim_mag_in()
	if _replacement_magazine_node != null:
		_replacement_magazine_node.visible = false
	if _empty_magazine_node != null:
		_empty_magazine_node.visible = false
	if _magazine_node != null:
		_magazine_node.visible = _item_ref != null and _item_ref.get_magazine() != null


func on_anim_chamber_feed() -> void:
	if _state == WeaponState.RELOADING:
		super.on_anim_chamber_feed()


func _apply_magazine_mesh(magazine: AttachmentItemPD) -> void:
	if _state == WeaponState.RELOADING and _reload_is_mag_swap and magazine == null:
		return
	var has_mag := magazine != null
	var swap_in: Mesh = magazine.magazine_mesh if has_mag else null
	_apply_mesh_to_holder(_magazine_node, swap_in)
	_apply_mesh_to_holder(_replacement_magazine_node, swap_in)
	var is_empty_mag := _mechanics != null and _mechanics.magazine_rounds <= 0
	var is_30 := has_mag and magazine.magazine_capacity >= 30
	if _magazine_node != null:
		_magazine_node.visible = has_mag and (not is_empty_mag or is_30)
	if _empty_magazine_node != null:
		_empty_magazine_node.visible = has_mag and is_empty_mag and not is_30


func _cache_default_mag_meshes() -> void:
	for holder in [_magazine_node, _replacement_magazine_node, _empty_magazine_node]:
		var mi := _find_mesh_instance(holder)
		if mi != null:
			_default_mag_meshes[holder.get_instance_id()] = mi.mesh


func _apply_mesh_to_holder(holder: Node3D, override_mesh: Mesh) -> void:
	var mi := _find_mesh_instance(holder)
	if mi == null:
		return
	var key := holder.get_instance_id()
	if not _default_mag_meshes.has(key):
		_default_mag_meshes[key] = mi.mesh
	mi.mesh = override_mesh if override_mesh != null else _default_mag_meshes[key]


func _find_mesh_instance(node: Node) -> MeshInstance3D:
	if node == null:
		return null
	if node is MeshInstance3D:
		return node as MeshInstance3D
	var found := node.find_children("*", "MeshInstance3D", true, false)
	return found[0] as MeshInstance3D if not found.is_empty() else null


func _play_shoot_visual() -> bool:
	if _patrol_active:
		_patrol_active = false
		_restore_ready_pose()
	super._play_shoot_visual()
	if animation_player != null and animation_player.has_animation(&"fire_pose"):
		animation_player.play(&"fire_pose")
	return false


func _on_anim_finished(clip: StringName) -> void:
	if _manual_rack and clip == &"chamber":
		rack_open()
		rack_close()
		_clear_manual_rack_state()
		_state = WeaponState.IDLE
		_restore_ready_pose()
		return

	if clip == &"dry_fire":
		_restore_ready_pose()
		return

	super._on_anim_finished(clip)
	if _is_reload_animation(clip) or clip in [&"fire_pose", &"equip"]:
		_restore_ready_pose()


func _get_reload_animation_name() -> String:
	_reload_event_index = 0
	if _mechanics == null:
		return "reload"
	var spare := _ammo.find_best_spare_magazine(_item_ref)
	if _mechanics.has_no_magazine():
		if spare.is_empty():
			return "load_one"
		return "reload_no_mag_tactical" if _mechanics.chamber_rounds > 0 else "reload_no_mag"
	if _mechanics.chamber_rounds > 0:
		return "reload"
	if _mechanics.magazine_rounds > 0 and spare.is_empty():
		return "chamber"
	return "reload_empty"


func _is_reload_animation(clip: StringName) -> bool:
	return clip in RELOAD_CLIPS


func _advance_reload_keyframes() -> void:
	if _setup_valid and _state == WeaponState.RELOADING:
		_advance_val_reload_events()


func _advance_val_reload_events() -> void:
	if animation_player == null or not animation_player.is_playing():
		return
	var clip := animation_player.get_animation(animation_player.current_animation)
	if clip == null:
		return
	var events: Array = clip.get_meta("gameplay_events", [])
	while _reload_event_index < events.size():
		var ev: Dictionary = events[_reload_event_index]
		if animation_player.current_animation_position < float(ev.time):
			break
		_reload_event_index += 1
		var m := StringName(ev.get("method", ""))
		if m == &"rack_open":
			if _manual_rack:
				rack_open()
		elif m == &"rack_close":
			if _manual_rack:
				rack_close()
			elif _state == WeaponState.RELOADING and _reload_is_chamber_rack_only:
				on_anim_chamber_feed()
		elif _state == WeaponState.RELOADING and not m.is_empty() and has_method(m):
			call(m)


func _restore_ready_pose() -> void:
	var pose_clip := patrol_animation_name if (_patrol_active and animation_player != null and animation_player.has_animation(patrol_animation_name)) else &"ready"
	_apply_static_pose_clip(pose_clip)
	if _item_ref != null:
		_apply_magazine_mesh(_item_ref.get_magazine())
	elif _empty_magazine_node != null:
		_empty_magazine_node.visible = false
	if _replacement_magazine_node != null:
		_replacement_magazine_node.visible = false
	set_chamber_round_visible(false)
	_apply_mechanics_visual_state()
	if pose_clip != patrol_animation_name and _trigger != null:
		if (_trigger._tween == null or not _trigger._tween.is_running()) and _trigger._finger_weight <= 0.001:
			_bind_trigger_finger()
		elif _trigger._finger_weight > 0.001:
			_trigger._set_finger_weight(_trigger._finger_weight)


func _apply_static_pose_clip(clip: StringName) -> void:
	if animation_player == null or not animation_player.has_animation(clip):
		return
	animation_player.play(clip)
	animation_player.seek(0.0, true, true)
	animation_player.advance(0.0)
	animation_player.stop(true)
	var fpa := get_node_or_null("FirstPersonArms")
	if fpa != null and fpa.has_method("reset_grips"):
		fpa.reset_grips()


func _bind_trigger_finger() -> void:
	if _trigger != null and _skeleton != null:
		_trigger.bind_finger(_skeleton, trigger_finger_bones, trigger_finger_rotation_axis, trigger_finger_pull_rotations)


func _rebind_trigger_animator() -> void:
	var tm := get_node_or_null(trigger_motion_path) as Node3D
	if tm != null and tm.get_node_or_null("trigger") != null:
		_trigger = TriggerAnimator.new(tm, trigger_rotation_axis)


func _play_reload_sound() -> void:
	if foley.is_empty():
		super._play_reload_sound()


func _ensure_foley_playback() -> void:
	if _audio_reload == null or not _audio_reload.is_inside_tree():
		return
	var poly := _audio_reload.stream as AudioStreamPolyphonic
	if poly == null:
		poly = AudioStreamPolyphonic.new()
		poly.polyphony = 8
		_audio_reload.stream = poly
	if not _audio_reload.playing:
		_audio_reload.play()
	_foley_playback = _audio_reload.get_stream_playback() as AudioStreamPlaybackPolyphonic


func _stop_quick_animations() -> void:
	if animation_player == null or not animation_player.is_playing():
		return
	var cur := StringName(animation_player.current_animation)
	if cur == &"fire_pose" or cur == &"dry_fire":
		animation_player.stop(true)
		_restore_ready_pose()


func _update_patrol_finger_discipline() -> void:
	var wants_patrol := (
		enable_patrol_finger_discipline
		and _state == WeaponState.IDLE
		and not _manual_rack
		and not _is_busy_animation_playing()
		and (_is_player_sprinting() or _obstruction_blocked)
		and not is_ads_active()
	)
	if wants_patrol != _patrol_active:
		_patrol_active = wants_patrol
		_restore_ready_pose()


func _can_trigger_dry_fire() -> bool:
	return _setup_valid and visible and _state == WeaponState.IDLE and _mechanics != null and not _mechanics.can_fire() \
		and not _is_player_sprinting() and not _is_player_input_blocked()


func _is_wield_tween_running() -> bool:
	return _wield_tween != null and _wield_tween.is_running()


func _is_busy_animation_playing() -> bool:
	if animation_player == null or not animation_player.is_playing():
		return false
	return StringName(animation_player.current_animation) in BUSY_CLIPS


func _clear_manual_rack_state() -> void:
	_manual_rack = false
	_rack_opened = false
	_rack_closed = false
