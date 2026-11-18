extends Weapon_Resource

class_name BoltAction_Resource

func _init() -> void:
	magazine_capacity = 5
	chamber_capacity = 1
	locks_open_on_empty = false
	manual_cycle_required = true
	auto_chambers_on_empty_reload = false


func get_mechanics_config() -> Dictionary:
	var cfg := super.get_mechanics_config()
	cfg["bolt_action"] = true
	cfg["manual_cycle_required"] = true
	cfg["auto_chambers_on_empty_reload"] = false
	return cfg

@export_group("Bolt Action")
## Animation name for the bolt cycling action played after each shot.
@export var boltCycleAnimation: String = "bolt_cycle"
## Duration of the bolt cycle in seconds (used as fallback if no animation).
@export var boltCycleDuration: float = 0.8

@export_group("Bolt Tween")
## Bolt handle rotation when locked/closed (radians). Match the rest keyframe in your AnimationPlayer.
@export var bolt_locked_rotation: Vector3 = Vector3(-0.39269873, 0.0, -1.570796)
## Bolt handle rotation when unlocked/open.
@export var bolt_unlocked_rotation: Vector3 = Vector3(-1.2234758, 0.0017453292, -1.5742869)
## Bolt position when fully forward (chambered).
@export var bolt_position_forward: Vector3 = Vector3(0.05584554, 0.059166227, 0.0)
## Bolt position when fully back (ejected).
@export var bolt_position_back: Vector3 = Vector3(-0.1278401, 0.059375823, -0.0010124445)
## Duration in seconds for each bolt phase.
@export var bolt_unlock_duration: float = 0.2
@export var bolt_pull_duration: float = 0.233
@export var bolt_hold_duration: float = 0.2
@export var bolt_push_duration: float = 0.167
@export var bolt_lock_duration: float = 0.233
## Root viewmodel position offset at peak of bolt cycle (applied relative to current position).
@export var bolt_root_position_offset: Vector3 = Vector3(-0.137, -0.032, 0.032)
## Root viewmodel rotation offset at peak of bolt cycle (radians, applied relative to current rotation).
@export var bolt_root_rotation_offset: Vector3 = Vector3(-0.2617994, 0.0174532, 0.034906585)
## Time to ease the viewmodel out to the bolt-cycle peak offset.
@export var bolt_root_out_duration: float = 0.5
## Time to ease the viewmodel back to its rest pose after the bolt closes.
@export var bolt_root_return_duration: float = 0.7

@export_group("Shell Ejection Timing")
## Seconds after bolt cycle starts before the shell casing is ejected.
## Default matches the moment the bolt finishes unlocking and starts pulling back.
## Only used when the weapon's Shell Eject Timing is set to On Cycle and bolt tween is active.
@export var shell_eject_delay: float = 0.267

@export_group("Internal Magazine Reload")
## Duration in seconds per cartridge inserted into an internal magazine.
@export var reload_round_duration: float = 0.35
## Duration in seconds to open the bolt at the start of an internal reload.
@export var reload_open_duration: float = 0.25
## Duration in seconds to close the bolt at the end of an internal reload.
@export var reload_close_duration: float = 0.25
## Duration in seconds for procedural external magazine swap when no reload animation exists.
@export var procedural_mag_swap_duration: float = 0.9
## When true, opening the bolt on a live chambered round returns that round to inventory.
@export var eject_live_round_to_inventory: bool = true

func get_fire_mode() -> FireMode:
	return FireMode.BOLT_ACTION


func handles_own_shell_eject(weapon: Node) -> bool:
	# Bolt-action always handles its own eject — either through the bolt-tween
	# shell_eject_delay path or through the cycle animation. The orchestrator's
	# ON_FIRE eject would fire too early.
	var firearm := weapon as CogitoFirearm
	return firearm != null and (firearm._bolt_part != null or firearm.has_method(&"play_bolt_cycle_animation"))


func play_post_fire_visual(weapon: Node) -> void:
	var firearm := weapon as CogitoFirearm
	firearm._state = CogitoFirearm.WeaponState.CYCLING
	if firearm._mechanics != null:
		firearm._mechanics.begin_bolt_cycle()
	# Animation-shoot-motion mode chains the cycle in on_anim_finished instead.
	if firearm._uses_animation_shoot_motion():
		return
	firearm._schedule_post_fire_cycle(firearm._get_shoot_visual_duration(),
			_start_cycle.bind(firearm, true))


func handle_fire_when_cannot_fire(weapon: Node) -> bool:
	var firearm := weapon as CogitoFirearm
	if firearm == null or firearm._mechanics == null or firearm._state != CogitoFirearm.WeaponState.IDLE:
		return false
	# 1. If the bolt is currently open, pressing fire automatically closes the bolt (feeding a round if available).
	if firearm._mechanics.is_bolt_open():
		_run_bolt_close_from_open(firearm)
		return true
	# 2. If there is a spent casing in the chamber or an unchambered round in the magazine, cycle the bolt.
	if firearm._mechanics.has_spent_case() or (firearm._mechanics.chamber_rounds == 0 and firearm._mechanics.magazine_rounds > 0):
		firearm._state = CogitoFirearm.WeaponState.CYCLING
		firearm._mechanics.begin_bolt_cycle()
		_start_cycle(firearm, false)
		return true
	return false


func start_reload(weapon: Node) -> bool:
	var firearm := weapon as CogitoFirearm
	if firearm == null or firearm._mechanics == null or firearm._item_ref == null:
		return false

	var current_mag := firearm._item_ref.get_magazine()
	var is_internal := current_mag != null and current_mag.is_internal_magazine

	if is_internal or current_mag == null:
		if firearm.has_method(&"start_eft_internal_reload") and firearm.start_eft_internal_reload(is_internal):
			return true
		return _start_internal_or_chamber_reload(firearm, is_internal)

	# Detachable magazine (e.g. AICS 10-round mag) when the scene has no "reload" animation in AnimationPlayer.
	var reload_anim := firearm._get_reload_animation_name()
	if firearm.animation_player == null or reload_anim == "" or not firearm.animation_player.has_animation(reload_anim):
		return _start_procedural_external_mag_reload(firearm)

	return false


func on_anim_finished(weapon: Node, anim_name: StringName) -> void:
	var firearm := weapon as CogitoFirearm
	# Shoot animation finished → kick off the bolt cycle (animation shoot mode).
	if firearm._uses_animation_shoot_motion() and firearm._is_shoot_animation_name(anim_name):
		_start_cycle(firearm, true)
		return
	# Bolt-cycle animation finished → ready for next shot.
	if _is_bolt_cycle_anim(firearm, anim_name):
		firearm.on_cycle_complete()
		firearm._state = CogitoFirearm.WeaponState.IDLE
		firearm._capture_rest_state()


func on_reset(weapon: Node) -> void:
	var firearm := weapon as CogitoFirearm
	if firearm._bolt_part != null:
		if firearm._mechanics != null and firearm._mechanics.is_bolt_open():
			firearm._bolt_part.position = bolt_position_back
			firearm._bolt_part.rotation = bolt_unlocked_rotation
		else:
			firearm._bolt_part.position = bolt_position_forward
			firearm._bolt_part.rotation = bolt_locked_rotation


func apply_mechanics_visual_state(weapon: Node) -> void:
	var firearm := weapon as CogitoFirearm
	if firearm == null or firearm._bolt_part == null or firearm._mechanics == null:
		return
	if firearm._state == CogitoFirearm.WeaponState.CYCLING or firearm._state == CogitoFirearm.WeaponState.RELOADING:
		return
	if firearm._mechanics.is_bolt_open():
		firearm._bolt_part.position = bolt_position_back
		firearm._bolt_part.rotation = bolt_unlocked_rotation
	else:
		firearm._bolt_part.position = bolt_position_forward
		firearm._bolt_part.rotation = bolt_locked_rotation


# ── Internal: 2-Phase Bolt Cycle ─────────────────────────────────────────────

## Executes Phase 1 (`step_bolt_open`) of the bolt cycle at the bolt-pull keyframe.
func _execute_bolt_open_keyframe(firearm: CogitoFirearm) -> void:
	if firearm == null or firearm._mechanics == null:
		return
	if firearm._mechanics.is_bolt_open():
		return
	var open_info := firearm._mechanics.step_bolt_open()
	var extracted_path := str(open_info.get("extracted_path", ""))
	var was_spent := bool(open_info.get("was_spent", false))
	if was_spent:
		firearm._spawn_shell_casing()
	elif not extracted_path.is_empty() and eject_live_round_to_inventory and firearm._ammo != null:
		firearm._ammo.return_ammo_by_path(extracted_path, 1, firearm._item_ref)
	firearm._commit_mechanics_to_item()


## Executes Phase 2 (`step_bolt_close`) of the bolt cycle when the bolt locks forward.
func _execute_bolt_close_keyframe(firearm: CogitoFirearm) -> void:
	if firearm == null or firearm._mechanics == null:
		return
	firearm._mechanics.step_bolt_close()
	firearm._commit_mechanics_to_item()


## Drives the bolt-cycle viewmodel motion with explicit 2-phase Open and Close commits.
func run_bolt_tween(firearm: CogitoFirearm) -> void:
	if firearm._bolt_cycle_tween:
		firearm._bolt_cycle_tween.kill()
	if firearm._bolt_root_tween:
		firearm._bolt_root_tween.kill()

	# Capture rest transform now — works from any position (hip or ADS)
	var base_pos := firearm.position
	var base_rot := firearm.rotation

	# Save the authoritative rest rotation before any tweening.
	# Restored explicitly before _capture_rest_state() to prevent drift.
	firearm._bolt_pre_cycle_rest_rot = firearm._rest_rotation_degrees

	# Root viewmodel motion — eases to offset as bolt pulls back, returns as it closes
	firearm._bolt_root_tween = firearm.create_tween().set_trans(Tween.TRANS_SINE)
	firearm._bolt_root_tween.tween_property(firearm, "position",
		base_pos + bolt_root_position_offset, bolt_root_out_duration)
	firearm._bolt_root_tween.parallel().tween_property(firearm, "rotation",
		base_rot + bolt_root_rotation_offset, bolt_root_out_duration)
	firearm._bolt_root_tween.tween_property(firearm, "position", base_pos, bolt_root_return_duration)
	firearm._bolt_root_tween.parallel().tween_property(firearm, "rotation", base_rot, bolt_root_return_duration)

	# Bolt handle sequential tween
	firearm._bolt_cycle_tween = firearm.create_tween().set_trans(Tween.TRANS_SINE)
	var contact := firearm._bolt_part.get_node_or_null(^"HandContact") as Marker3D
	# 1. Unlock: rotate handle up
	firearm._bolt_cycle_tween.tween_property(firearm._bolt_part, "rotation",
		bolt_unlocked_rotation, bolt_unlock_duration)
	_follow_bolt(firearm, contact, 0.0, 1.0, bolt_unlock_duration)
	# 2. Pause before pulling
	firearm._bolt_cycle_tween.tween_interval(0.067)
	# 3. Phase 1 commit: Open bolt & extract spent casing (or live round) at shell_eject_delay (0.267s)
	firearm._bolt_cycle_tween.tween_callback(_execute_bolt_open_keyframe.bind(firearm))
	# 4. Pull bolt back
	firearm._bolt_cycle_tween.tween_property(firearm._bolt_part, "position",
		bolt_position_back, bolt_pull_duration)
	_follow_bolt(firearm, contact, 1.0, 1.0, bolt_pull_duration)
	# 5. Hold
	firearm._bolt_cycle_tween.tween_interval(bolt_hold_duration)
	# 6. Push bolt forward
	firearm._bolt_cycle_tween.tween_property(firearm._bolt_part, "position",
		bolt_position_forward, bolt_push_duration)
	_follow_bolt(firearm, contact, 1.0, 1.0, bolt_push_duration)
	# 7. Pause before locking
	firearm._bolt_cycle_tween.tween_interval(0.1)
	# 8. Lock: rotate handle down
	firearm._bolt_cycle_tween.tween_property(firearm._bolt_part, "rotation",
		bolt_locked_rotation, bolt_lock_duration)
	_follow_bolt(firearm, contact, 1.0, 0.0, bolt_lock_duration)
	firearm._bolt_cycle_tween.finished.connect(func():
		firearm._bolt_cycle_tween = null
		if firearm._bolt_root_tween:
			firearm._bolt_root_tween.kill()
			firearm._bolt_root_tween = null
		# Restore rotation to pre-cycle rest value before _capture_rest_state() reads it
		firearm.rotation_degrees = firearm._bolt_pre_cycle_rest_rot
		_execute_bolt_close_keyframe(firearm)
		firearm._state = CogitoFirearm.WeaponState.IDLE
		firearm._capture_rest_state()
	)


## Closes an already-open bolt when the player presses fire while `bolt_open == true`.
func _run_bolt_close_from_open(firearm: CogitoFirearm) -> void:
	if firearm._bolt_cycle_tween:
		firearm._bolt_cycle_tween.kill()
	if firearm._bolt_root_tween:
		firearm._bolt_root_tween.kill()

	firearm._state = CogitoFirearm.WeaponState.CYCLING
	firearm._mechanics.begin_bolt_cycle()
	firearm._bolt_pre_cycle_rest_rot = firearm._rest_rotation_degrees

	if firearm.has_method(&"play_bolt_cycle_animation") and firearm.play_bolt_cycle_animation(&"bolt_close"):
		return

	if firearm._bolt_part == null:
		_execute_bolt_close_keyframe(firearm)
		firearm._state = CogitoFirearm.WeaponState.IDLE
		firearm._capture_rest_state()
		return

	firearm._bolt_cycle_tween = firearm.create_tween().set_trans(Tween.TRANS_SINE)
	var contact := firearm._bolt_part.get_node_or_null(^"HandContact") as Marker3D
	firearm._bolt_cycle_tween.tween_property(firearm._bolt_part, "position",
		bolt_position_forward, bolt_push_duration)
	_follow_bolt(firearm, contact, 0.0, 1.0, bolt_push_duration)
	firearm._bolt_cycle_tween.tween_interval(0.05)
	firearm._bolt_cycle_tween.tween_property(firearm._bolt_part, "rotation",
		bolt_locked_rotation, bolt_lock_duration)
	_follow_bolt(firearm, contact, 1.0, 0.0, bolt_lock_duration)
	firearm._bolt_cycle_tween.finished.connect(func():
		firearm._bolt_cycle_tween = null
		firearm.rotation_degrees = firearm._bolt_pre_cycle_rest_rot
		_execute_bolt_close_keyframe(firearm)
		firearm._state = CogitoFirearm.WeaponState.IDLE
		firearm._capture_rest_state()
	)


# ── Internal: Procedural Internal Magazine Round-by-Round Reload ─────────────

func _follow_bolt(firearm: CogitoFirearm, contact: Marker3D, from: float, to: float, duration: float) -> void:
	var hand := firearm._bolt_hand
	if hand == null or contact == null:
		return
	var grip := hand.get_parent() as Node3D
	firearm._bolt_cycle_tween.parallel().tween_method(func(weight: float):
		var target := grip.global_transform.affine_inverse() * contact.global_transform
		hand.transform = Transform3D.IDENTITY.interpolate_with(target.orthonormalized(), weight)
	, from, to, duration)

func _start_internal_or_chamber_reload(firearm: CogitoFirearm, is_internal: bool) -> bool:
	var avail_ammo := firearm._ammo.get_available_ammo(firearm._item_ref) if firearm._ammo != null else 0
	var mag_room := firearm._mechanics.magazine_capacity - firearm._mechanics.magazine_rounds
	var can_top_load := is_internal and mag_room > 0 and avail_ammo > 0
	var can_hand_load := (not is_internal) and firearm._mechanics.chamber_rounds < firearm._mechanics.chamber_capacity and avail_ammo > 0
	var can_chamber_from_mag := firearm._mechanics.chamber_rounds == 0 and firearm._mechanics.magazine_rounds > 0

	if not can_top_load and not can_hand_load and not can_chamber_from_mag:
		return true

	firearm._shoot_motion.cancel(true)
	firearm._apply_rest_pose()
	firearm._bolt_pre_cycle_rest_rot = firearm._rest_rotation_degrees
	firearm._reload_mechanics_snapshot = firearm._mechanics.to_save_dict()
	firearm._reload_phase_committed = true
	firearm._state = CogitoFirearm.WeaponState.RELOADING
	firearm._play_reload_sound()

	if firearm._bolt_cycle_tween:
		firearm._bolt_cycle_tween.kill()
		firearm._bolt_cycle_tween = null

	var tween := firearm.create_tween().set_trans(Tween.TRANS_SINE)
	firearm._bolt_cycle_tween = tween
	var hand := firearm._reload_hand
	var contact := firearm._bolt_part.get_node_or_null(^"HandContact") as Marker3D if firearm._bolt_part != null else null

	# Step 1: Open bolt if not already open (extracts spent casing or returns live round to inventory).
	if not firearm._mechanics.is_bolt_open():
		if firearm._bolt_part != null:
			tween.tween_property(firearm._bolt_part, "rotation", bolt_unlocked_rotation, reload_open_duration * 0.45)
			_follow_bolt(firearm, contact, 0.0, 1.0, reload_open_duration * 0.45)
		tween.tween_callback(func():
			_execute_bolt_open_keyframe(firearm)
			if is_internal:
				firearm._mechanics.begin_internal_load()
		)
		if firearm._bolt_part != null:
			tween.tween_property(firearm._bolt_part, "position", bolt_position_back, reload_open_duration * 0.55)
			_follow_bolt(firearm, contact, 1.0, 0.0, reload_open_duration * 0.55)
	else:
		tween.tween_callback(func():
			if is_internal:
				firearm._mechanics.begin_internal_load()
		)

	# Step 2: Insert rounds one-by-one.
	# Opening the bolt extracted any live round back to inventory, so calculate how many rounds can be inserted now.
	var had_live_chamber := firearm._mechanics.chamber_rounds > 0 and not firearm._mechanics.is_bolt_open()
	var effective_avail := avail_ammo + (1 if (had_live_chamber and eject_live_round_to_inventory) else 0)
	var rounds_to_insert := 0
	if is_internal:
		rounds_to_insert = mini(maxi(firearm._mechanics.magazine_capacity - firearm._mechanics.magazine_rounds, 0), effective_avail)
	elif can_hand_load:
		rounds_to_insert = mini(firearm._mechanics.chamber_capacity, effective_avail)

	for _i in rounds_to_insert:
		if hand != null:
			tween.tween_property(hand, "transform", _reload_hand_pose(hand, ^"../../RetrieveGrip"), reload_round_duration * 0.45)
			tween.tween_property(hand, "transform", _reload_hand_pose(hand, ^"../../LoadGrip"), reload_round_duration * 0.55)
		else:
			tween.tween_interval(reload_round_duration)
		tween.tween_callback(_insert_single_round_step.bind(firearm, is_internal))

	# Step 3: Finish internal load & close bolt to chamber the top round.
	if firearm._bolt_part != null:
		tween.tween_property(firearm._bolt_part, "position", bolt_position_forward, reload_close_duration * 0.5)
		_follow_bolt(firearm, contact, 0.0, 1.0, reload_close_duration * 0.5)
		tween.tween_property(firearm._bolt_part, "rotation", bolt_locked_rotation, reload_close_duration * 0.5)
		_follow_bolt(firearm, contact, 1.0, 0.0, reload_close_duration * 0.5)
	else:
		tween.tween_interval(reload_close_duration * 0.5)
		tween.tween_interval(reload_close_duration * 0.5)
	if hand != null:
		tween.parallel().tween_property(hand, "transform", Transform3D.IDENTITY, reload_close_duration * 0.5)

	tween.finished.connect(func():
		firearm._bolt_cycle_tween = null
		firearm.rotation_degrees = firearm._bolt_pre_cycle_rest_rot
		if is_internal:
			firearm._mechanics.finish_internal_load()
		_execute_bolt_close_keyframe(firearm)
		firearm._clear_reload_tracking()
		firearm._state = CogitoFirearm.WeaponState.IDLE
		firearm._apply_mechanics_visual_state()
		firearm._capture_rest_state()
	)
	return true


func _reload_hand_pose(hand: Node3D, marker_path: NodePath) -> Transform3D:
	var marker := hand.get_node_or_null(marker_path) as Marker3D
	if marker == null:
		return Transform3D.IDENTITY
	return (hand.get_parent() as Node3D).transform.affine_inverse() * marker.transform


func _insert_single_round_step(firearm: CogitoFirearm, is_internal: bool) -> void:
	if firearm == null or firearm._state != CogitoFirearm.WeaponState.RELOADING or firearm._mechanics == null or firearm._ammo == null:
		return
	var first_ammo := firearm._ammo.peek_first_compatible_ammo(firearm._item_ref)
	if first_ammo == null:
		return
	var ammo_path := first_ammo.resource_path if not first_ammo.resource_path.is_empty() else firearm._resolve_default_ammo_path()
	var consumed := firearm._ammo.consume_ammo(firearm._item_ref, 1)
	if consumed <= 0:
		return
	var ok := false
	if is_internal:
		ok = firearm._mechanics.step_insert_round(ammo_path)
	else:
		ok = firearm._mechanics.step_hand_load_chamber(ammo_path, 1) > 0
	if not ok:
		firearm._ammo.return_ammo_by_path(ammo_path, consumed, firearm._item_ref)
	firearm._reload_phase_committed = true
	firearm._commit_mechanics_to_item()


# ── Internal: Procedural Detachable Magazine Swap (AICS-10 on M700) ──────────

func _start_procedural_external_mag_reload(firearm: CogitoFirearm) -> bool:
	var spare_candidate := firearm._ammo.find_best_spare_magazine(firearm._item_ref) if firearm._ammo != null else {}
	if not spare_candidate.is_empty():
		var spare_rounds := int(spare_candidate.get("rounds", 0))
		if not firearm._mechanics.has_reload_room() and spare_rounds <= firearm._mechanics.magazine_rounds and firearm._mechanics.can_fire():
			return true
		firearm._shoot_motion.cancel(true)
		firearm._apply_rest_pose()
		firearm._bolt_pre_cycle_rest_rot = firearm._rest_rotation_degrees
		firearm._reload_mechanics_snapshot = firearm._mechanics.to_save_dict()
		firearm._reload_is_mag_swap = true
		firearm._reload_spare_candidate = spare_candidate
		firearm._mechanics.begin_reload_operation(true)
		firearm._state = CogitoFirearm.WeaponState.RELOADING
		firearm._play_reload_sound()

		if firearm._bolt_cycle_tween:
			firearm._bolt_cycle_tween.kill()
		var dur := maxf(procedural_mag_swap_duration, 0.2)
		var mag_out_t := dur * firearm.reload_mag_out_ratio
		var mag_in_t := dur * maxf(firearm.reload_mag_in_ratio - firearm.reload_mag_out_ratio, 0.1)
		var tail_t := maxf(dur - mag_out_t - mag_in_t, 0.05)

		var tween := firearm.create_tween()
		firearm._bolt_cycle_tween = tween
		var hand := firearm._reload_hand
		var mag_pose := Transform3D.IDENTITY
		if hand != null:
			mag_pose = _reload_hand_pose(hand, ^"../../MagazineGrip")
			tween.tween_property(hand, "transform", mag_pose, mag_out_t)
		else:
			tween.tween_interval(mag_out_t)
		tween.tween_callback(firearm.on_anim_mag_out)
		if hand != null:
			tween.tween_property(hand, "transform", _reload_hand_pose(hand, ^"../../RetrieveGrip"), mag_in_t * 0.5)
			tween.tween_property(hand, "transform", mag_pose, mag_in_t * 0.5)
		else:
			tween.tween_interval(mag_in_t)
		tween.tween_callback(firearm.on_anim_mag_in)
		if hand != null:
			tween.tween_property(hand, "transform", Transform3D.IDENTITY, tail_t)
		else:
			tween.tween_interval(tail_t)
		tween.finished.connect(func():
			firearm._bolt_cycle_tween = null
			firearm._finish_reload_with_mechanics()
			firearm._state = CogitoFirearm.WeaponState.IDLE
			firearm._capture_rest_state()
		)
		return true

	# If chamber is empty or has a spent case and the detachable magazine still has rounds, rack the bolt!
	if not firearm._mechanics.can_fire() and firearm._mechanics.magazine_rounds > 0:
		handle_fire_when_cannot_fire(firearm)
		return true

	return true


func _start_cycle(firearm: CogitoFirearm, is_post_fire: bool = false) -> void:
	firearm._post_fire_cycle_tween = null
	# The cycle takes ownership of the root pose after the mechanical shot window.
	firearm._shoot_motion.reset_recoil()
	firearm._ads.cancel_tweens_and_snap(firearm.weapon_data, firearm._eff_ads_fov,
			firearm.default_position, firearm._eff_ads_position)
	var cycle_clip: StringName = &"fire_chambering" if is_post_fire else &"chamber"
	if firearm.has_method(&"play_bolt_cycle_animation") and firearm.play_bolt_cycle_animation(cycle_clip):
		return
	if firearm._bolt_part != null:
		run_bolt_tween(firearm)
		return
	_execute_bolt_open_keyframe(firearm)
	var anim := _get_cycle_anim_name(firearm)
	if anim != "" and firearm.animation_player.has_animation(anim):
		firearm.animation_player.play(anim)
	else:
		firearm._complete_cycle_after_delay(boltCycleDuration,
				_finish_cycle.bind(firearm))


func _finish_cycle(firearm: CogitoFirearm) -> void:
	firearm._post_fire_cycle_tween = null
	_execute_bolt_close_keyframe(firearm)
	firearm._state = CogitoFirearm.WeaponState.IDLE
	firearm._capture_rest_state()


func _get_cycle_anim_name(firearm: CogitoFirearm) -> String:
	if firearm._ads.is_aiming and firearm.bolt_cycle_animation_ads != "" \
			and firearm.animation_player.has_animation(firearm.bolt_cycle_animation_ads):
		return firearm.bolt_cycle_animation_ads
	return boltCycleAnimation


func _is_bolt_cycle_anim(firearm: CogitoFirearm, anim_name: StringName) -> bool:
	return anim_name == boltCycleAnimation \
		or (firearm.bolt_cycle_animation_ads != "" and anim_name == firearm.bolt_cycle_animation_ads)
