extends "res://Scripts/Range/shooting_range.gd"
## Integration & Phase B verification suite for SKS 7.62x39mm carbine.

const SKS_ITEM_PATH := "res://Scene/Weapons/Firearms/Carbines/SKS/sks_item.tres"
const SKS_MAG_20_PATH := "res://Scene/Weapons/Firearms/Carbines/SKS/sks_mag_20.tres"
const SKS_PICKUP_PATH := "res://Scene/Weapons/Firearms/Carbines/SKS/pickup_sks.tscn"
const AMMO_76239_PATH := "res://Scene/Items/Bullets/76239/7.62x39mm_Item.tres"

var check_result: Dictionary = {}
var _checks := 0
var _failures: Array[String] = []
var _contacts: Dictionary = {}
var _gun


func _ready() -> void:
	await super._ready()
	player.set_process_input(false)
	player.player_interaction_component.set_process_input(false)
	player.player_interaction_component.set_process_unhandled_input(false)
	player.get_node("Body/Neck/Head/Wieldables").set_process(false)

	# Verify pickup_sks.tscn instantiates cleanly
	var pickup := (load(SKS_PICKUP_PATH) as PackedScene).instantiate() as Node3D
	_check(pickup != null and pickup.get_node_or_null("SksDrop") != null, "pickup_sks.tscn + sks_drop.tscn load cleanly")
	if pickup != null:
		pickup.free()

	var item := InventorySlotPD.clone_wieldable_item(load(SKS_ITEM_PATH))
	item.player_interaction_component = player.player_interaction_component
	item.take_out()
	await get_tree().create_timer(1.25).timeout

	_gun = player.player_interaction_component.equipped_wieldable_node
	_check(_gun != null and _gun.name == &"SKS", "Production SKS wieldable root contract")
	if _gun == null:
		_emit_report()
		return

	_check(_gun.weapon_data is SemiAutoCarbine_Resource, "weapon_data is SemiAutoCarbine_Resource")
	_check(int(_gun.weapon_data.weaponVelocity) == 735, "SKS velocity is 735 m/s")
	_check(is_equal_approx(_gun.weapon_data.get_fire_cooldown(), 0.11), "Trigger reset cadence is 0.11 s")
	_check(_gun._mechanics.get_loaded_total() == 11 and _gun._mechanics.magazine_rounds == 10 and _gun._mechanics.chamber_rounds == 1,
		"SKS starts 10+1 with internal 10-round mag")
	_check(_gun.sound_shoot != null and _gun.sound_shoot_suppressed != null and _gun.foley.size() >= 20,
		"Dedicated SKS normal/suppressed/foley audio loaded")

	var skeleton: Skeleton3D = _gun.get_node("FirstPersonArms/Model/FirstPersonArms/Skeleton3D")
	skeleton.get_node("ForearmTwist").modification_processed.connect(_capture_contact)
	var mount: Node3D = skeleton.get_node("WeaponBone")
	_check(_gun.bullet_point.get_parent() == mount and _gun.grip_point.get_parent() == mount
		and _gun.get_node("%Optic_Mount").get_parent() == mount and _gun.get_node("%AimCamera").get_parent() == mount,
		"Muzzle/grip/optic/AimCamera inherit WeaponBone receiver")

	var internal_mag: Node3D = mount.get_node("Rig/InternalMag10")
	var mag20: Node3D = mount.get_node("Rig/Magazine20Motion/Magazine20")
	var repl_mag: Node3D = mount.get_node("Rig/ReplacementMagazineMotion/ReplacementMagazine")
	var cart_node: Node3D = mount.get_node("Rig/CartridgeMotion/Cartridge")
	_check(internal_mag.visible and not mag20.visible and not repl_mag.visible and not cart_node.visible,
		"Internal 10-round mag visible while detachable/cartridge meshes stay hidden at ready")

	var bolt_motion: Node3D = mount.get_node("Rig/BoltCarrierMotion")
	var bolt_rest_z := bolt_motion.position.z
	var trigger_motion: Node3D = mount.get_node("TriggerMotion")
	var trigger_rest := trigger_motion.position
	var ready_mount: Transform3D = mount.transform
	var right_elbow: Node3D = _gun.get_node("FirstPersonArms/RightElbow")
	var left_elbow: Node3D = _gun.get_node("FirstPersonArms/LeftElbow")

	# 1. Post-modifier IK/wrist contact & bolt/trigger hierarchy audit across all clips
	for clip: StringName in [
		&"ready", &"bolt_open_idle", &"dry_fire", &"equip", &"unequip",
		&"chamber", &"reload_off_catch", &"internal_reload_start", &"internal_reload_start_catch",
		&"internal_reload_insert", &"internal_reload_end", &"reload", &"reload_empty"
	]:
		var anim: Animation = _gun.animation_player.get_animation(clip)
		_check(anim != null, "Animation clip present: " + str(clip))
		if anim == null:
			continue
		for fraction in [0.0, 0.35, 0.7, 0.95]:
			_gun.animation_player.play(clip)
			_gun.animation_player.seek(anim.length * fraction, true)
			_gun.animation_player.pause()
			await get_tree().process_frame
			await get_tree().process_frame
			_check(not _contacts.is_empty() and _contacts.get("R", 1.0) < 0.006 and _contacts.get("L", 1.0) < 0.006,
				str(clip) + " post-modifier wrist contact @" + str(fraction))
			_check(trigger_motion.position.distance_to(trigger_rest) < 0.0001,
				str(clip) + " trigger pivot stays welded to receiver @" + str(fraction))
			_check(bolt_motion.position.distance_to(_gun.get_node("Rig/BoltCarrier").position) < 0.0001,
				str(clip) + " bolt carrier RemoteTransform synced @" + str(fraction))
			_check(_gun.to_local(_gun.grip_point.global_position).distance_to(_gun.get_grip_local_position()) < 0.0001,
				str(clip) + " grip recoil pivot weapon-local @" + str(fraction))
			_check(_gun.to_local(right_elbow.global_position).x > 0.0 and _gun.to_local(left_elbow.global_position).x < 0.0,
				str(clip) + " elbow poles on correct sides @" + str(fraction))
			if clip == &"internal_reload_insert":
				_check(bolt_motion.position.z - bolt_rest_z > 0.075,
					"internal_reload_insert holds bolt visually locked open @" + str(fraction))
			if clip == &"reload_empty":
				if fraction <= 0.36:
					_check(bolt_motion.position.z - bolt_rest_z > 0.075,
						"reload_empty keeps BoltCarrier locked open before off_catch @" + str(fraction))
				elif fraction >= 0.90:
					_check(absf(bolt_motion.position.z - bolt_rest_z) < 0.002,
						"reload_empty closes BoltCarrier cleanly by end @" + str(fraction))

	_gun.animation_player.stop(true)
	_gun._restore_ready_pose()
	await get_tree().process_frame
	_check(mount.transform.origin.distance_to(ready_mount.origin) < 0.001, "Ready restores WeaponBone cleanly")

	# Verify SksCartridge clears open breech visibly at t=0.35s of internal_reload_insert
	var cart_motion: Node3D = mount.get_node("Rig/CartridgeMotion")
	_gun.animation_player.play(&"internal_reload_insert")
	_gun.animation_player.seek(0.35, true)
	_gun.animation_player.pause()
	await get_tree().process_frame
	_check(cart_motion.position.y >= 0.045 and cart_motion.position.z <= -0.450 and cart_motion.position.z >= -0.514,
		"internal_reload_insert elevates SksCartridge visibly into open breech (pos=%s)" % str(cart_motion.position))
	_gun.animation_player.stop(true)
	_gun._restore_ready_pose()
	await get_tree().process_frame

	# 2. Trigger pull & RDigit22 index finger curl
	var digit_joint := skeleton.find_bone("Base HumanRDigit22")
	var digit_rest := skeleton.get_bone_pose_rotation(digit_joint)
	_gun._trigger.pull(_gun.trigger_pull_rotation)
	await get_tree().create_timer(0.09).timeout
	_check(digit_rest.angle_to(skeleton.get_bone_pose_rotation(digit_joint)) > 0.1,
		"RDigit22 bends cleanly on trigger pull")
	_check(absf(trigger_motion.rotation_degrees.x - _gun.trigger_pull_rotation) < 0.2 and trigger_motion.position.distance_to(trigger_rest) < 0.0001,
		"Trigger mesh rotates without detaching")
	_gun._trigger.release_delayed(0.0)
	await get_tree().create_timer(0.09).timeout
	_check(digit_rest.angle_to(skeleton.get_bone_pose_rotation(digit_joint)) < 0.002,
		"RDigit22 restores ready pose after release")

	# 3. Semi-auto fire + shell ejection + last-round bolt hold-open
	_gun._fire_cooldown = 0.0
	var old_shell_count := get_tree().get_nodes_in_group(&"shell_casings").size()
	_gun.action_primary(item, false)
	_gun.action_primary(item, true)
	await get_tree().create_timer(0.16).timeout
	_check(_gun._mechanics.get_loaded_total() == 10 and get_tree().get_nodes_in_group(&"shell_casings").size() > old_shell_count,
		"Semi-auto shot consumes 1 round & ejects casing")

	_gun._mechanics.reconstruct_from_total(1)
	_gun._commit_mechanics_to_item()
	_gun._fire_cooldown = 0.0
	_gun.action_primary(item, false)
	_gun.action_primary(item, true)
	await get_tree().create_timer(0.22).timeout
	_check(_gun._mechanics.get_loaded_total() == 0 and _gun._mechanics.bolt_locked_open and _gun._shoot_motion.fire_part_locked,
		"Last round locks bolt open mechanistically")
	_check(bolt_motion.position.z - bolt_rest_z > 0.075,
		"Last round visually locks BoltCarrier back (+81.19mm)")

	# Dry-fire check when empty hold-open
	_gun._fire_cooldown = 0.0
	_gun.action_primary(item, false)
	_gun.action_primary(item, true)
	await get_tree().create_timer(0.6).timeout
	_check(_gun._mechanics.get_loaded_total() == 0 and _gun._mechanics.bolt_locked_open
		and bolt_motion.position.z - bolt_rest_z > 0.075,
		"Dry fire preserves empty bolt hold-open")

	# 4. Internal 10-rd top-load: Open catch start -> interrupt after 2 rounds on LMB
	_clear_inventory_ammo_and_mags()
	_add_loose_ammo(20)
	_gun.reload()
	await _wait_until(func(): return _gun._mechanics.magazine_rounds >= 2, 4.5)
	_check(_gun._mechanics.magazine_rounds >= 2 and _gun._state == CogitoFirearm.WeaponState.RELOADING,
		"Internal top-load increments loose rounds one by one")
	var mag_before_interrupt: int = _gun._mechanics.magazine_rounds
	_gun.action_primary(item, false)
	_gun.action_primary(item, true)
	await _wait_idle(3.0)
	var after_interrupt_inv: int = _gun._ammo.get_available_ammo(item)
	_check(_gun._state == CogitoFirearm.WeaponState.IDLE and not _gun._mechanics.bolt_locked_open
		and _gun._mechanics.chamber_rounds == 1
		and _gun._mechanics.get_loaded_total() == mag_before_interrupt
		and after_interrupt_inv + _gun._mechanics.get_loaded_total() == 20,
		"Mid-reload LMB interrupt closes bolt, chambers 1, and conserves rounds")
	_check(bolt_motion.position.distance_to(_gun._shoot_motion.fire_part_rest_position) < 0.002,
		"BoltCarrier returns closed after internal_reload_end")

	# 5. Internal top-load from CLOSED bolt with live chamber round -> returns live round & fills cleanly
	var gun_before_closed: int = _gun._mechanics.get_loaded_total()
	var inv_before_closed: int = _gun._ammo.get_available_ammo(item)
	_gun.reload()
	await _wait_until(func(): return _gun._bolt_open_committed, 1.8)
	_check(_gun._mechanics.chamber_rounds == 0 and _gun._ammo.get_available_ammo(item) == inv_before_closed + 1,
		"Opening closed bolt during top-load returns live chamber round to inventory")
	await _wait_idle(14.0)
	_check(_gun._state == CogitoFirearm.WeaponState.IDLE and _gun._mechanics.get_loaded_total() == 10
		and _gun._mechanics.magazine_rounds == 9 and _gun._mechanics.chamber_rounds == 1
		and (_gun._ammo.get_available_ammo(item) + _gun._mechanics.get_loaded_total() == gun_before_closed + inv_before_closed),
		"Full internal top-load finishes 9+1 (10 total) with exact ammo conservation")

	# 6. Manual rack (T) on closed live chamber + open catch
	var inv_pre_rack: int = _gun._ammo.get_available_ammo(item)
	_check(_gun.manipulate_slide(), "Closed manual rack starts")
	await _wait_idle(2.2)
	_check(_gun._state == CogitoFirearm.WeaponState.IDLE
		and _gun._ammo.get_available_ammo(item) == inv_pre_rack + 1
		and _gun._mechanics.get_loaded_total() == 9 and _gun._mechanics.chamber_rounds == 1,
		"Closed manual rack returns extracted live round and chambers next round")

	_gun._mechanics.reconstruct_from_total(0)
	_gun._mechanics.bolt_locked_open = true
	_gun._commit_mechanics_to_item()
	_gun._apply_mechanics_visual_state()
	_check(_gun.manipulate_slide(), "Open-catch manual bolt release starts")
	await _wait_idle(2.2)
	_check(_gun._state == CogitoFirearm.WeaponState.IDLE and not _gun._mechanics.bolt_locked_open
		and bolt_motion.position.distance_to(_gun._shoot_motion.fire_part_rest_position) < 0.002,
		"Open-catch manual rack releases bolt catch cleanly")

	# 7. Detachable Tapco 20-round magazine workflow
	_clear_inventory_ammo_and_mags()
	_add_loose_ammo(10)
	var tapco_item := InventorySlotPD.clone_wieldable_item(load(SKS_ITEM_PATH))
	var atts := tapco_item.get_attachments()
	atts[4] = SKS_MAG_20_PATH
	tapco_item.set_attachments(atts)
	tapco_item.charge_max = 21.0
	tapco_item.charge_current = 6.0  # 5 in mag + 1 in chamber
	tapco_item.player_interaction_component = player.player_interaction_component
	tapco_item.take_out()
	await get_tree().create_timer(1.25).timeout

	_gun = player.player_interaction_component.equipped_wieldable_node
	internal_mag = _gun.get_node("FirstPersonArms/Model/FirstPersonArms/Skeleton3D/WeaponBone/Rig/InternalMag10")
	mag20 = _gun.get_node("FirstPersonArms/Model/FirstPersonArms/Skeleton3D/WeaponBone/Rig/Magazine20Motion/Magazine20")
	repl_mag = _gun.get_node("FirstPersonArms/Model/FirstPersonArms/Skeleton3D/WeaponBone/Rig/ReplacementMagazineMotion/ReplacementMagazine")
	_check(not internal_mag.visible and mag20.visible and not repl_mag.visible,
		"Tapco 20-rd fitted: InternalMag10 hidden, Magazine20 visible")
	_check(_gun._mechanics.magazine_capacity == 20 and _gun._mechanics.magazine_rounds == 5 and _gun._mechanics.chamber_rounds == 1,
		"Tapco 20-rd initialized with 5+1")

	_add_spare_mag_20(20)
	_add_spare_mag_20(20)
	var inv_pre_swap: int = _gun._ammo.get_available_ammo(tapco_item)
	_gun.reload()
	await _wait_idle(5.2)
	_check(_gun._state == CogitoFirearm.WeaponState.IDLE
		and _gun._mechanics.magazine_rounds == 19 and _gun._mechanics.chamber_rounds == 1
		and _gun._ammo.get_available_ammo(tapco_item) == inv_pre_swap + 1
		and mag20.visible and not repl_mag.visible and not internal_mag.visible,
		"Closed-bolt 20-rd rock-in swap extracts live chamber to inventory and seats 19+1")

	# Drain 20-rd to empty hold-open -> reload_empty with second 20-rd mag
	_gun._mechanics.reconstruct_from_total(1)
	_gun._commit_mechanics_to_item()
	_gun._fire_cooldown = 0.0
	_gun.action_primary(tapco_item, false)
	_gun.action_primary(tapco_item, true)
	await get_tree().create_timer(0.22).timeout
	_check(_gun._mechanics.bolt_locked_open and _gun._mechanics.get_loaded_total() == 0,
		"Tapco 20-rd locks bolt open on last round")
	_gun.reload()
	await _wait_idle(5.2)
	_check(_gun._state == CogitoFirearm.WeaponState.IDLE and not _gun._mechanics.bolt_locked_open
		and _gun._mechanics.magazine_rounds == 19 and _gun._mechanics.chamber_rounds == 1,
		"Open-bolt reload_empty swaps in 20-rd mag and releases bolt catch cleanly")

	# Tapco 20 chamber-rack-only via player handler (mag > 0, chamber == 0, no spare)
	_clear_inventory_ammo_and_mags()
	_gun._mechanics.reconstruct_from_total(0)
	_gun._mechanics.push_magazine_rounds(AMMO_76239_PATH, 4)
	_gun._mechanics.bolt_locked_open = false
	_gun._commit_mechanics_to_item()
	_gun._restore_ready_pose()
	player.player_interaction_component.attempt_reload()
	await _wait_idle(2.5)
	_check(_gun._state == CogitoFirearm.WeaponState.IDLE
		and _gun._mechanics.magazine_rounds == 3 and _gun._mechanics.chamber_rounds == 1 and _gun._mechanics.can_fire(),
		"Tapco 20 chamber-rack-only via pic.attempt_reload() chambers 1 round cleanly (1+3)")

	# Iron sight ADS check
	_gun.action_secondary(false)
	await get_tree().create_timer(0.4).timeout
	_check(_gun.is_ads_active(), "SKS enters iron sight ADS cleanly")
	_gun.action_secondary(true)
	await get_tree().create_timer(0.35).timeout

	_emit_report()
	player.set_process_input(true)
	player.player_interaction_component.set_process_input(true)
	player.player_interaction_component.set_process_unhandled_input(true)


func _emit_report() -> void:
	check_result = {"passed": _failures.is_empty(), "checks": _checks, "failures": _failures, "contacts": _contacts}
	print("SKS phase B check ", JSON.stringify(check_result))


func _capture_contact() -> void:
	if not is_instance_valid(_gun):
		return
	var skeleton: Skeleton3D = _gun.get_node("FirstPersonArms/Model/FirstPersonArms/Skeleton3D")
	for side: String in ["R", "L"]:
		var palm := skeleton.find_bone("Base Human" + side + "Palm")
		var target: Node3D = _gun.get_node("FirstPersonArms/" + ("RightTarget" if side == "R" else "LeftTarget") + "/Palm")
		_contacts[side] = skeleton.to_global(skeleton.get_bone_global_pose(palm).origin).distance_to(target.global_position)


func _wait_idle(timeout_sec: float) -> void:
	await _wait_until(func(): return _gun._state == CogitoFirearm.WeaponState.IDLE and (not _gun.animation_player.is_playing()), timeout_sec)


func _wait_until(pred: Callable, timeout_sec: float) -> void:
	var deadline := Time.get_ticks_msec() + int(timeout_sec * 1000.0)
	while Time.get_ticks_msec() < deadline:
		if pred.call():
			return
		await get_tree().process_frame


func _clear_inventory_ammo_and_mags() -> void:
	if player.inventory_data == null:
		return
	for i in player.inventory_data.inventory_slots.size():
		var slot: InventorySlotPD = player.inventory_data.inventory_slots[i]
		if slot != null and slot.inventory_item != null:
			if slot.inventory_item is AmmoItemPD or slot.inventory_item is AttachmentItemPD:
				player.inventory_data.inventory_slots[i] = null


func _add_loose_ammo(count: int) -> void:
	var slot := InventorySlotPD.new()
	slot.inventory_item = load(AMMO_76239_PATH)
	slot.quantity = count
	player.inventory_data.pick_up_slot_data(slot)


func _add_spare_mag_20(rounds: int) -> void:
	var mag := (load(SKS_MAG_20_PATH) as AttachmentItemPD).duplicate_instance()
	mag.loaded_rounds = 0
	mag.push_cartridges(load(AMMO_76239_PATH) as AmmoItemPD, rounds)
	var slot := InventorySlotPD.new()
	slot.inventory_item = mag
	slot.quantity = 1
	player.inventory_data.pick_up_slot_data(slot)


func _check(ok: bool, message: String) -> void:
	_checks += 1
	if not ok:
		_failures.append(message)
