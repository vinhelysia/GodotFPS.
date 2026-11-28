class_name Mp153Firearm
extends CogitoFirearm
## IzhMech MP-153 12x70mm controller: EFT AnimationPlayer tubular-magazine reload
## state machine, bolt hold-open visual sync, manual chamber rack, and foley.

## Foley cue dictionary populated on mp153.tscn (cue StringName -> AudioStream).
@export var foley: Dictionary = {}
## Optional extra variants for bottom shell insertion so repeated shells sound natural.
@export var shell_in_variants: Array[AudioStream] = []

@export_group("Trigger Finger")
@export var trigger_finger_bones: PackedStringArray = PackedStringArray(["Base HumanRDigit21", "Base HumanRDigit22", "Base HumanRDigit23"])
@export var trigger_finger_rotation_axis: int = 1
@export var trigger_finger_pull_rotations: Vector3 = Vector3(8.0, 12.0, 10.0)

const _BOLT_LOCKED_OPEN_OFFSET := Vector3(0.0, 0.0, 0.089036)

var _foley_player: AudioStreamPlayer3D = null
var _foley_playback: AudioStreamPlaybackPolyphonic = null
var _arm_skeleton: Skeleton3D = null
var _bolt_node: Node3D = null
var _tube_4_node: Node3D = null
var _tube_7_node: Node3D = null
var _shell_feed_node: Node3D = null
var _first_person_arms: Node = null

var _internal_reload_active: bool = false
var _internal_reload_cancel_requested: bool = false
var _chamber_active: bool = false


func _ready() -> void:
	_cache_mp153_nodes()
	super._ready()
	# Pitfall #4: establish ready skeleton/trigger pose before TriggerAnimator captures rest state.
	_restore_ready_pose()
	_bind_trigger_finger()
	_apply_mechanics_visual_state()


func equip(_player_interaction_component: PlayerInteractionComponent) -> void:
	_internal_reload_active = false
	_internal_reload_cancel_requested = false
	_chamber_active = false
	super.equip(_player_interaction_component)
	_cache_mp153_nodes()
	# Pitfall #4: establish ready pose after super.equip() initializes attachments/mechanics.
	_restore_ready_pose()
	_bind_trigger_finger()
	_apply_mechanics_visual_state()


func unequip() -> void:
	_stop_foley_audio()
	_abort_mp153_sequences()
	super.unequip()
	_restore_ready_pose()


func interrupt_reload() -> void:
	_stop_foley_audio()
	_abort_mp153_sequences()
	super.interrupt_reload()
	_restore_ready_pose()


func reload() -> void:
	# Pitfall #5: stop lingering fire_pose/dry_fire before base reload logic starts.
	_stop_transient_fire_anim()
	super.reload()


func action_primary(item: InventoryItemPD, is_released: bool) -> void:
	if _state == WeaponState.RELOADING or _state == WeaponState.CYCLING:
		_trigger_held = false
		if not is_released and _internal_reload_active:
			# LMB requests clean exit from the shell-by-shell tubular loop (or after first shell).
			_internal_reload_cancel_requested = true
		return
	var should_dry_fire := not is_released and _can_trigger_dry_fire()
	super.action_primary(item, is_released)
	if should_dry_fire and animation_player != null and animation_player.has_animation(&"dry_fire"):
		animation_player.play(&"dry_fire")
		_apply_mechanics_visual_state()


func action_secondary(is_released: bool = false) -> void:
	if not is_released and _internal_reload_active:
		_internal_reload_cancel_requested = true
		return
	# Pitfall #5: stop lingering fire_pose/dry_fire before base ADS transition.
	_stop_transient_fire_anim()
	super.action_secondary(is_released)


func manipulate_slide() -> bool:
	if not _setup_valid or not visible or _mechanics == null or animation_player == null:
		return false
	if _internal_reload_active or _chamber_active or _state != WeaponState.IDLE:
		return false
	if _is_player_input_blocked() or _obstruction_blocked or _is_player_sprinting():
		return false
	if _is_wield_tween_running() or _is_blocking_animation_playing():
		return false
	if not animation_player.has_animation(&"chamber"):
		return false
	if is_ads_active():
		_cancel_ads_with_duration(ads_to_sprint_time, true)
	# Pitfall #5: stop fire_pose/dry_fire before playing manual chamber rack.
	_stop_transient_fire_anim()
	if _shoot_motion != null:
		_shoot_motion.cancel(false)
		_shoot_motion.fire_part_locked = false
	_trigger_held = false
	_chamber_active = true
	_state = WeaponState.CYCLING
	_mechanics.begin_bolt_cycle()
	set_shell_feed_visible(false)
	animation_player.play(&"chamber")
	return true


func start_eft_internal_reload(_has_internal_mag: bool) -> bool:
	if _mechanics == null or _internal_reload_active or _chamber_active:
		return false
	if _ammo == null or _item_ref == null or animation_player == null:
		return false

	var reserve := _ammo.get_available_ammo(_item_ref)
	var need_chamber := _mechanics.chamber_rounds < _mechanics.chamber_capacity
	var need_tube := _mechanics.magazine_rounds < _mechanics.magazine_capacity
	if reserve <= 0 or (not need_chamber and not need_tube):
		return false

	# Pitfall #5: stop fire_pose/dry_fire before entering reload sequence.
	_stop_transient_fire_anim()
	if _shoot_motion != null:
		_shoot_motion.cancel(false)
		_shoot_motion.fire_part_locked = false

	if _ads != null and _ads.is_aiming:
		_ads.exit(weapon_data, _eff_ads_fov, _eff_ads_time, default_position, false, false, false, player_interaction_component)

	_trigger_held = false
	_internal_reload_active = true
	_internal_reload_cancel_requested = false
	_state = WeaponState.RELOADING
	_mechanics.begin_internal_load()
	set_shell_feed_visible(false)

	var first_clip := &"internal_reload_start"
	if need_chamber:
		first_clip = &"reload_charge" if _mechanics.bolt_locked_open else &"reload_first_empty"
	if not animation_player.has_animation(first_clip):
		_abort_mp153_sequences()
		return false

	animation_player.play(first_clip)
	return true


func _play_shoot_visual() -> bool:
	var played := super._play_shoot_visual()
	if animation_player != null and animation_player.has_animation(&"fire_pose"):
		animation_player.play(&"fire_pose")
	_apply_mechanics_visual_state()
	return played


func _apply_magazine_mesh(magazine: AttachmentItemPD) -> void:
	_cache_mp153_nodes()
	var use_tube_7 := false
	if magazine != null:
		use_tube_7 = magazine.magazine_capacity >= 7 or magazine.get_source_path().contains("tube_7")
	if _tube_4_node != null:
		_tube_4_node.visible = not use_tube_7
	if _tube_7_node != null:
		_tube_7_node.visible = use_tube_7
	super._apply_magazine_mesh(magazine)


func _apply_mechanics_visual_state() -> void:
	_cache_mp153_nodes()
	var locked := _mechanics != null and _mechanics.bolt_locked_open
	if _shoot_motion != null:
		_shoot_motion.fire_part_locked = locked
	# Never overwrite Bolt while reload_charge / reload_first_empty / chamber is keying Bolt directly.
	if _bolt_node != null and not _chamber_active and not _is_bolt_keyed_reload_playing():
		_bolt_node.position = _BOLT_LOCKED_OPEN_OFFSET if locked else Vector3.ZERO


func set_shell_feed_visible(is_visible_now: bool) -> void:
	_cache_mp153_nodes()
	if _shell_feed_node != null:
		_shell_feed_node.visible = is_visible_now


func play_foley(cue: String) -> void:
	_ensure_foley_playback()
	if _foley_playback == null:
		return
	var stream: AudioStream = null
	if cue == "ShellIn" and not shell_in_variants.is_empty():
		stream = shell_in_variants[randi() % shell_in_variants.size()]
	else:
		stream = foley.get(StringName(cue)) as AudioStream
		if stream == null:
			stream = foley.get(cue) as AudioStream
	if stream != null:
		_foley_playback.play_stream(stream, 0.0, 0.0, randf_range(0.97, 1.03))


func on_anim_dry_fire_hammer() -> void:
	if _mechanics == null or not _mechanics.bolt_locked_open:
		play_foley("Hammer")


func on_anim_reload_charge_insert() -> void:
	if _mechanics == null or _ammo == null or _item_ref == null:
		return
	if _mechanics.chamber_rounds >= _mechanics.chamber_capacity:
		return
	var ammo_path := _consume_one_compatible_shell_path()
	if ammo_path.is_empty():
		return
	var loaded := _mechanics.step_hand_load_chamber(ammo_path, 1)
	if loaded <= 0:
		_ammo.return_ammo_by_path(ammo_path, 1, _item_ref)
		return
	_commit_mechanics_and_hud()


func on_anim_reload_charge_release() -> void:
	if _mechanics == null:
		return
	_mechanics.bolt_locked_open = false
	if _shoot_motion != null:
		_shoot_motion.fire_part_locked = false
	_commit_mechanics_and_hud()


func on_anim_internal_insert() -> void:
	if _mechanics == null or _ammo == null or _item_ref == null:
		return
	if _mechanics.magazine_rounds >= _mechanics.magazine_capacity:
		return
	var ammo_path := _consume_one_compatible_shell_path()
	if ammo_path.is_empty():
		return
	if not _mechanics.step_insert_round(ammo_path):
		_ammo.return_ammo_by_path(ammo_path, 1, _item_ref)
		return
	_commit_mechanics_and_hud()


func on_anim_chamber_open() -> void:
	if _mechanics == null:
		return
	var res := _mechanics.step_bolt_open()
	var was_spent := bool(res.get("was_spent", false)) or bool(res.get("has_spent_case", false))
	if was_spent:
		_spawn_shell_casing()
	else:
		var live_path := str(res.get("extracted_path", res.get("ammo_path", "")))
		if not live_path.is_empty() and _ammo != null and _item_ref != null:
			_ammo.return_ammo_by_path(live_path, 1, _item_ref)
	_commit_mechanics_and_hud()


func on_anim_chamber_close() -> void:
	if _mechanics == null:
		return
	_mechanics.step_bolt_close()
	_mechanics.bolt_locked_open = false
	if _shoot_motion != null:
		_shoot_motion.fire_part_locked = false
	_commit_mechanics_and_hud()


func on_anim_chamber_forward_sound() -> void:
	if _mechanics == null or not _mechanics.bolt_locked_open:
		play_foley("PumpForward")


func _on_anim_finished(anim_name: StringName) -> void:
	if not _setup_valid:
		return

	if anim_name == &"equip" or anim_name == &"fire_pose" or anim_name == &"dry_fire":
		_restore_ready_pose()
		return

	if anim_name == &"chamber":
		_chamber_active = false
		_state = WeaponState.IDLE
		_restore_ready_pose()
		_capture_rest_state()
		return

	if _internal_reload_active:
		if anim_name == &"reload_charge" or anim_name == &"reload_first_empty":
			if not _internal_reload_cancel_requested and _can_insert_another_round():
				var next_clip := &"reload_charge_to_loop" if anim_name == &"reload_charge" else &"reload_first_empty_to_loop"
				animation_player.play(next_clip)
			else:
				_finish_internal_reload()
			return

		if anim_name == &"reload_charge_to_loop" or anim_name == &"reload_first_empty_to_loop" or anim_name == &"internal_reload_start":
			if not _internal_reload_cancel_requested and _can_insert_another_round():
				animation_player.play(&"internal_reload_insert")
			else:
				animation_player.play(&"internal_reload_end")
			return

		if anim_name == &"internal_reload_insert":
			if not _internal_reload_cancel_requested and _can_insert_another_round():
				animation_player.play(&"internal_reload_insert")
			else:
				animation_player.play(&"internal_reload_end")
			return

		if anim_name == &"internal_reload_end":
			_finish_internal_reload()
			return

	super._on_anim_finished(anim_name)


func _finish_internal_reload() -> void:
	_internal_reload_active = false
	_internal_reload_cancel_requested = false
	if _mechanics != null:
		_mechanics.finish_internal_load()
	_commit_mechanics_and_hud()
	_state = WeaponState.IDLE
	_restore_ready_pose()
	_capture_rest_state()


func _abort_mp153_sequences() -> void:
	_internal_reload_active = false
	_internal_reload_cancel_requested = false
	_chamber_active = false
	set_shell_feed_visible(false)
	if _mechanics != null:
		_mechanics.abort_operation()
	_commit_mechanics_and_hud()
	if _state == WeaponState.RELOADING or _state == WeaponState.CYCLING:
		_state = WeaponState.IDLE


func _can_insert_another_round() -> bool:
	if _mechanics == null or _ammo == null or _item_ref == null:
		return false
	if _mechanics.magazine_rounds >= _mechanics.magazine_capacity:
		return false
	return _ammo.get_available_ammo(_item_ref) > 0


func _consume_one_compatible_shell_path() -> String:
	if _ammo == null or _item_ref == null:
		return ""
	var next_ammo := _ammo.peek_first_compatible_ammo(_item_ref)
	if next_ammo == null:
		return ""
	var ammo_path := next_ammo.resource_path
	if ammo_path.is_empty():
		ammo_path = _resolve_default_ammo_path()
	if _ammo.consume_ammo(_item_ref, 1) <= 0:
		return ""
	return ammo_path


func _commit_mechanics_and_hud() -> void:
	_commit_mechanics_to_item()
	if _item_ref != null and player_interaction_component != null:
		_item_ref.update_wieldable_data(player_interaction_component)


func _restore_ready_pose() -> void:
	_cache_mp153_nodes()
	set_shell_feed_visible(false)
	if animation_player != null and animation_player.has_animation(&"ready"):
		animation_player.speed_scale = 1.0
		animation_player.play(&"ready")
		animation_player.advance(0.0)
		animation_player.stop(true)
	if _first_person_arms != null and _first_person_arms.has_method(&"reset_grips"):
		_first_person_arms.reset_grips()
	_apply_mechanics_visual_state()
	if _trigger != null and _trigger._finger_weight <= 0.001 \
			and (_trigger._tween == null or not _trigger._tween.is_running()):
		_bind_trigger_finger()


func _can_trigger_dry_fire() -> bool:
	if not _setup_valid or not visible or weapon_data == null or _mechanics == null:
		return false
	if _internal_reload_active or _chamber_active or _mechanics.can_fire():
		return false
	if _state != WeaponState.IDLE or _fire_cooldown > 0.0:
		return false
	if _is_player_input_blocked() or _is_player_sprinting() or _obstruction_blocked:
		return false
	if _is_wield_tween_running() or _is_blocking_animation_playing():
		return false
	return _mechanics.chamber_rounds <= 0


func _bind_trigger_finger() -> void:
	_cache_mp153_nodes()
	if _trigger != null and _arm_skeleton != null:
		_trigger.bind_finger(_arm_skeleton, trigger_finger_bones, trigger_finger_rotation_axis, trigger_finger_pull_rotations)


func _stop_transient_fire_anim() -> void:
	if animation_player != null and animation_player.is_playing():
		var cur := animation_player.current_animation
		if cur == &"fire_pose" or cur == &"dry_fire":
			animation_player.stop(true)


func _is_wield_tween_running() -> bool:
	return _wield_tween != null and _wield_tween.is_valid() and _wield_tween.is_running()


func _is_blocking_animation_playing() -> bool:
	if animation_player == null or not animation_player.is_playing():
		return false
	var cur := animation_player.current_animation
	return cur != &"ready" and cur != &"fire_pose" and cur != &"dry_fire"


func _is_bolt_keyed_reload_playing() -> bool:
	if animation_player == null or not animation_player.is_playing():
		return false
	var cur := animation_player.current_animation
	return cur == &"reload_charge" or cur == &"reload_first_empty"


func _ensure_foley_playback() -> void:
	if _foley_playback != null and is_instance_valid(_foley_player):
		return
	_foley_player = get_node_or_null("FoleyPlayer") as AudioStreamPlayer3D
	if _foley_player == null:
		_foley_player = AudioStreamPlayer3D.new()
		_foley_player.name = "FoleyPlayer"
		_foley_player.bus = &"SFX"
		add_child(_foley_player)
	var poly := _foley_player.stream as AudioStreamPolyphonic
	if poly == null:
		poly = AudioStreamPolyphonic.new()
		poly.polyphony = 8
		_foley_player.stream = poly
	if not _foley_player.playing and _foley_player.is_inside_tree():
		_foley_player.play()
	if _foley_player.playing:
		_foley_playback = _foley_player.get_stream_playback() as AudioStreamPlaybackPolyphonic


func _stop_foley_audio() -> void:
	if _foley_player != null:
		_foley_player.stop()
	_foley_playback = null


func _cache_mp153_nodes() -> void:
	if _arm_skeleton == null:
		_arm_skeleton = get_node_or_null("FirstPersonArms/Model/FirstPersonArms/Skeleton3D") as Skeleton3D
	if _bolt_node == null:
		_bolt_node = get_node_or_null("Rig/Bolt") as Node3D
	if _tube_4_node == null:
		_tube_4_node = get_node_or_null("FirstPersonArms/Model/FirstPersonArms/Skeleton3D/WeaponBone/Body/Tube4") as Node3D
	if _tube_7_node == null:
		_tube_7_node = get_node_or_null("FirstPersonArms/Model/FirstPersonArms/Skeleton3D/WeaponBone/Body/Tube7") as Node3D
	if _shell_feed_node == null:
		_shell_feed_node = get_node_or_null("FirstPersonArms/Model/FirstPersonArms/Skeleton3D/WeaponBone/Rig/ShellFeedMotion/ShellFeed") as Node3D
	if _first_person_arms == null:
		_first_person_arms = get_node_or_null("FirstPersonArms")
