extends "res://Scripts/Range/shooting_range.gd"
## Verification fixture for MP-153 Phase B EFT port:
## 1. Resource & attachment schema check (Shotgun_Resource, Buckshot/Slug, Tube 4/7, Pickup scene).
## 2. Equip, ArmsIK/WristRotation/HandPoser/ForearmTwist modifiers, ready pose stopped & idle visuals.
## 3. Buckshot (8-pellet cone) vs Slug (1-pellet 0-spread 6.5x dmg) ballistics + last-round hold-open.
## 4. Dry fire preserves bolt lock & does not overwrite Rig/Bolt offset.
## 5. Empty locked reload (`reload_charge` -> `reload_charge_to_loop` -> `internal_reload_insert` -> `internal_reload_end`).
## 6. Empty closed-bolt reload (`reload_first_empty` -> `reload_first_empty_to_loop` -> `internal_reload_insert` -> `internal_reload_end`).
## 7. Partial reload + LMB and RMB interruption cleanly exits via `internal_reload_end`.
## 8. Attachment swap `mp153_tube_4.tres` <-> `mp153_tube_7.tres` toggles Tube4/Tube7 and 4<->7 capacity.
## 9. Manual chamber rack (`manipulate_slide`) extracts live round to inventory without shell casing.
## 10. Pitfall #6 1-frame delayed `ForearmTwist.modification_processed` bone-to-mesh contact audit.

const MP153_ITEM_PATH := "res://Scene/Weapons/Firearms/Shotgun/MP-153/mp153_item.tres"
const MP153_DATA_PATH := "res://Scene/Weapons/Firearms/Shotgun/MP-153/mp153_data.tres"
const MP153_PICKUP_PATH := "res://Scene/Weapons/Firearms/Shotgun/MP-153/pickup_mp153.tscn"
const BUCKSHOT_AMMO_PATH := "res://Scene/Weapons/Firearms/Shotgun/MP-153/mp153_12x70_buckshot_ammo.tres"
const SLUG_AMMO_PATH := "res://Scene/Weapons/Firearms/Shotgun/MP-153/mp153_12x70_slug_ammo.tres"
const TUBE_4_PATH := "res://Scene/Weapons/Firearms/Shotgun/MP-153/mp153_tube_4.tres"
const TUBE_7_PATH := "res://Scene/Weapons/Firearms/Shotgun/MP-153/mp153_tube_7.tres"

var check_result: Dictionary = {}
var _checks: int = 0
var _failures: Array[String] = []
var _metrics: Dictionary = {}


func get_check_result() -> Dictionary:
	return check_result


func _ready() -> void:
	start_equipped = false
	await super._ready()
	player.set_process_input(false)
	player.set_physics_process(false)
	var pic: PlayerInteractionComponent = player.player_interaction_component
	pic.set_process_input(false)
	pic.set_process_unhandled_input(false)
	var hud: CogitoPlayerHudManager = player.get_node(player.player_hud) as CogitoPlayerHudManager
	hud.inventory_interface.quick_slots.set_process_unhandled_input(false)
	await _settle()

	_check_resources_and_pickup()
	var gun: Mp153Firearm = await _equip_mp153()
	if gun != null:
		_check_initial_equip_and_ik(gun)
		await _check_buckshot_slug_and_hold_open(gun)
		await _check_empty_locked_reload(gun)
		await _check_empty_closed_reload(gun)
		await _check_partial_reload_interruption(gun)
		await _check_tube_attachment_swap(gun)
		await _check_manual_chamber_rack(gun)
		await _check_bone_to_mesh_contacts(gun)
		await _prepare_final_display_state(gun)

	check_result = {
		"passed": _failures.is_empty(),
		"checks": _checks,
		"failures": _failures,
		"metrics": _metrics,
	}
	var status: String = "PASS" if _failures.is_empty() else "FAIL"
	print("MP153 Phase B check: %s %s" % [status, JSON.stringify(check_result)])


func _check_resources_and_pickup() -> void:
	var data: Shotgun_Resource = load(MP153_DATA_PATH) as Shotgun_Resource
	var buck: AmmoItemPD = load(BUCKSHOT_AMMO_PATH) as AmmoItemPD
	var slug: AmmoItemPD = load(SLUG_AMMO_PATH) as AmmoItemPD
	var tube4: AttachmentItemPD = load(TUBE_4_PATH) as AttachmentItemPD
	var tube7: AttachmentItemPD = load(TUBE_7_PATH) as AttachmentItemPD
	var pickup_ps: PackedScene = load(MP153_PICKUP_PATH) as PackedScene

	_check(data != null and data.weaponVelocity == 415 and data.magazine_capacity == 4
		and data.chamber_capacity == 1 and data.locks_open_on_empty
		and not data.auto_chambers_on_empty_reload and data.pellet_count == 8
		and is_equal_approx(data.spread_deg_hip, 3.2) and is_equal_approx(data.spread_deg_ads, 2.2)
		and is_equal_approx(data.trigger_reset_time, 0.14) and data.bulletProjectileToLoad != null,
		"Shotgun_Resource mp153_data.tres matches EFT MP-153 parameters")
	_check(buck != null and buck.caliber == "12x70mm" and buck.pellet_count == 8
		and is_equal_approx(buck.spread_deg, 3.2) and is_equal_approx(buck.damage_multiplier, 1.0)
		and is_equal_approx(buck.penetration_power, 12.0),
		"Buckshot ammo resource has 8 pellets, 3.2 deg spread, 1.0x damage, 12.0 pen")
	_check(slug != null and slug.caliber == "12x70mm" and slug.pellet_count == 1
		and is_zero_approx(slug.spread_deg) and is_equal_approx(slug.damage_multiplier, 6.5)
		and is_equal_approx(slug.penetration_power, 28.0),
		"Slug ammo resource has 1 pellet, 0.0 deg spread, 6.5x damage, 28.0 pen")
	_check(tube4 != null and tube4.is_internal_magazine and tube4.magazine_capacity == 4
		and tube4.attachment_slot == AttachmentItemPD.AttachmentSlot.MAGAZINE
		and "MP-153" in tube4.compatible_weapons,
		"Tube 4 attachment is an internal 4-rnd MP-153 magazine")
	_check(tube7 != null and tube7.is_internal_magazine and tube7.magazine_capacity == 7
		and tube7.attachment_slot == AttachmentItemPD.AttachmentSlot.MAGAZINE
		and "MP-153" in tube7.compatible_weapons,
		"Tube 7 attachment is an internal 7-rnd MP-153 magazine")
	var inst: Node = pickup_ps.instantiate() if pickup_ps != null else null
	_check(inst != null and inst is CogitoObject, "pickup_mp153.tscn instantiates cleanly as CogitoObject")
	if inst != null:
		inst.free()


func _equip_mp153() -> Mp153Firearm:
	var pic: PlayerInteractionComponent = player.player_interaction_component
	var slot := InventorySlotPD.new()
	slot.inventory_item = InventorySlotPD.clone_item_for_snapshot(load(MP153_ITEM_PATH) as InventoryItemPD)
	slot.quantity = 1
	var rejected: InventorySlotPD = player.equipment.equip(&"primary_1", slot)
	_check(rejected == null, "MP-153 fits into player primary_1 equipment slot")
	slot.inventory_item.player_interaction_component = pic
	slot.inventory_item.use(player)
	await _settle()
	var gun: Mp153Firearm = pic.equipped_wieldable_node as Mp153Firearm
	_check(gun != null and gun._setup_valid, "MP-153 equips and passes CogitoFirearm setup validation")
	return gun


func _check_initial_equip_and_ik(gun: Mp153Firearm) -> void:
	var skel: Skeleton3D = gun.get_node_or_null("FirstPersonArms/Model/FirstPersonArms/Skeleton3D") as Skeleton3D
	var arms_ik: TwoBoneIK3D = skel.get_node_or_null("ArmsIK") as TwoBoneIK3D if skel != null else null
	var wrist_rot: CopyTransformModifier3D = skel.get_node_or_null("WristRotation") as CopyTransformModifier3D if skel != null else null
	var left_poser: SkeletonModifier3D = skel.get_node_or_null("LeftHandPoser") as SkeletonModifier3D if skel != null else null
	var right_poser: SkeletonModifier3D = skel.get_node_or_null("RightHandPoser") as SkeletonModifier3D if skel != null else null
	var forearm_twist: SkeletonModifier3D = skel.get_node_or_null("ForearmTwist") as SkeletonModifier3D if skel != null else null

	_check(arms_ik != null and arms_ik.active
		and wrist_rot != null and wrist_rot.active
		and left_poser != null and left_poser.active
		and right_poser != null and right_poser.active
		and forearm_twist != null and forearm_twist.active,
		"ArmsIK, WristRotation, LeftHandPoser, RightHandPoser, and ForearmTwist are active")

	var wb: Node3D = skel.get_node_or_null("WeaponBone") as Node3D if skel != null else null
	_check(wb != null and wb.global_position.distance_to(gun.global_position) < 0.01,
		"WeaponBone aligns with MP-153 root origin (got dist=%.4fm)" % (wb.global_position.distance_to(gun.global_position) if wb != null else 99.0))

	var tube4: Node3D = gun.get_node_or_null("FirstPersonArms/Model/FirstPersonArms/Skeleton3D/WeaponBone/Body/Tube4") as Node3D
	var tube7: Node3D = gun.get_node_or_null("FirstPersonArms/Model/FirstPersonArms/Skeleton3D/WeaponBone/Body/Tube7") as Node3D
	var shell_feed: Node3D = gun.get_node_or_null("FirstPersonArms/Model/FirstPersonArms/Skeleton3D/WeaponBone/Rig/ShellFeedMotion/ShellFeed") as Node3D
	var bolt: Node3D = gun.get_node_or_null("Rig/Bolt") as Node3D

	_check(tube4 != null and tube4.visible and tube7 != null and not tube7.visible,
		"Default MP-153 equip shows Tube4 and hides Tube7")
	_check(shell_feed != null and not shell_feed.visible,
		"ShellFeed mesh stays hidden in ready idle")
	_check(bolt != null and bolt.position.is_equal_approx(Vector3.ZERO),
		"Bolt starts closed at Vector3.ZERO on loaded MP-153")
	_check(not gun.animation_player.is_playing() and gun._state == CogitoFirearm.WeaponState.IDLE,
		"MP-153 leaves AnimationPlayer stopped in IDLE after _restore_ready_pose()")


func _check_buckshot_slug_and_hold_open(gun: Mp153Firearm) -> void:
	var item: WieldableItemPD = gun._item_ref
	_clear_pockets()
	_clear_projectiles()
	_clear_shell_casings()

	# Load 1 buckshot in chamber + 1 buckshot in tube (2 total)
	gun._mechanics.reconstruct_from_total(0)
	gun._mechanics.step_hand_load_chamber(BUCKSHOT_AMMO_PATH, 1)
	gun._mechanics.step_insert_round(BUCKSHOT_AMMO_PATH)
	gun._commit_mechanics_and_hud()

	gun._fire_cooldown = 0.0
	gun.action_primary(item, false)
	gun.action_primary(item, true)
	var projs: Array[Node] = _get_projectiles()
	_check(projs.size() == 8, "Buckshot shot spawns exactly 8 pellets (got %d)" % projs.size())
	if not projs.is_empty():
		var p0: Node = projs[0]
		var p0_dmg: float = float(p0.get("_damage")) if p0.get("_damage") != null else 0.0
		var p0_pen: float = float(p0.get_meta("penetration_power", 0.0))
		var p0_vel: float = (p0.get("flight_velocity") as Vector3).length() if p0.get("flight_velocity") is Vector3 else 0.0
		_check(is_equal_approx(p0_dmg, 16.0)
			and is_equal_approx(p0_pen, 12.0)
			and p0_vel > 390.0,
			"Buckshot pellet carries 16.0 damage (1.0x), 12.0 pen, ~415 m/s velocity (got dmg=%.2f, pen=%.1f, v=%.1f)" % [p0_dmg, p0_pen, p0_vel])
	_clear_projectiles()

	# Wait briefly so ON_FIRE shell casing spawns
	await get_tree().create_timer(gun.fire_part_out_time + 0.06).timeout
	_check(get_tree().get_nodes_in_group("shell_casings").size() >= 1,
		"Firing MP-153 ejects a red hull shell casing into world")
	_clear_shell_casings()

	# Clear remainder, load 1 SLUG in chamber only (empty tube) -> firing spawns 1 accurate slug & locks bolt open!
	gun._mechanics.reconstruct_from_total(0)
	gun._mechanics.step_hand_load_chamber(SLUG_AMMO_PATH, 1)
	gun._commit_mechanics_and_hud()
	await _settle()

	gun._fire_cooldown = 0.0
	gun.action_primary(item, false)
	gun.action_primary(item, true)
	projs = _get_projectiles()
	_check(projs.size() == 1, "Slug shot spawns exactly 1 projectile (got %d)" % projs.size())
	if not projs.is_empty():
		var ps: Node = projs[0]
		var ps_dmg: float = float(ps.get("_damage")) if ps.get("_damage") != null else 0.0
		var ps_pen: float = float(ps.get_meta("penetration_power", 0.0))
		_check(is_equal_approx(ps_dmg, 104.0)
			and is_equal_approx(ps_pen, 28.0),
			"Slug projectile carries 104.0 damage (6.5x) and 28.0 pen (got dmg=%.2f, pen=%.1f)" % [ps_dmg, ps_pen])
	_clear_projectiles()

	await get_tree().create_timer(0.22).timeout
	var bolt: Node3D = gun.get_node("Rig/Bolt") as Node3D
	_check(gun._mechanics.is_empty()
		and gun._mechanics.bolt_locked_open
		and gun._shoot_motion.fire_part_locked
		and bolt.position.distance_to(Vector3(0.0, 0.0, 0.089036)) < 1e-4,
		"Last round locks bolt open at +0.089036 Z on Rig/Bolt")

	# Dry fire while bolt locked open must NOT overwrite Rig/Bolt back to 0 or spawn projectile
	gun._fire_cooldown = 0.0
	gun.action_primary(item, false)
	await get_tree().create_timer(0.1).timeout
	gun.action_primary(item, true)
	await _settle()
	_check(_get_projectiles().is_empty()
		and gun._mechanics.bolt_locked_open
		and bolt.position.distance_to(Vector3(0.0, 0.0, 0.089036)) < 1e-4,
		"Dry fire preserves last-round bolt hold-open visual & state")


func _check_empty_locked_reload(gun: Mp153Firearm) -> void:
	_clear_pockets()
	gun._mechanics.reconstruct_from_total(0)
	gun._mechanics.bolt_locked_open = true
	gun._commit_mechanics_and_hud()
	gun._apply_mechanics_visual_state()

	_give_ammo(BUCKSHOT_AMMO_PATH, 8)
	gun.reload()
	_check(gun._state == CogitoFirearm.WeaponState.RELOADING
		and gun.animation_player.current_animation == &"reload_charge",
		"Empty locked-open reload starts with reload_charge clip")

	# Sample ShellFeed ON during port load (`t ~ 0.60s`), then verify port load + bolt release (`~1.65s`).
	await get_tree().create_timer(0.60).timeout
	var sf: Node3D = gun.get_node("FirstPersonArms/Model/FirstPersonArms/Skeleton3D/WeaponBone/Rig/ShellFeedMotion/ShellFeed") as Node3D
	_check(sf.visible, "ShellFeed mesh becomes visible while hand inserts shell into open port during reload_charge")

	await get_tree().create_timer(1.05).timeout
	_check(gun._mechanics.chamber_rounds == 1 and not gun._mechanics.bolt_locked_open,
		"reload_charge loads 1 shell into chamber and releases bolt_locked_open at release cue")

	await _settle_long(10.0)
	var bolt: Node3D = gun.get_node("Rig/Bolt") as Node3D
	var left_buck: int = _ammo_count("12x70mm Buckshot")
	_check(gun._state == CogitoFirearm.WeaponState.IDLE
		and gun._mechanics.chamber_rounds == 1
		and gun._mechanics.magazine_rounds == 4
		and left_buck == 3
		and bolt.position.is_equal_approx(Vector3.ZERO)
		and not sf.visible,
		"Empty locked reload chains reload_charge -> reload_charge_to_loop -> insert loop -> end (1+4, 3 left)")


func _check_empty_closed_reload(gun: Mp153Firearm) -> void:
	_clear_pockets()
	gun._mechanics.reconstruct_from_total(0)
	gun._mechanics.bolt_locked_open = false
	gun._commit_mechanics_and_hud()
	gun._apply_mechanics_visual_state()

	_give_ammo(BUCKSHOT_AMMO_PATH, 2)
	gun.reload()
	_check(gun._state == CogitoFirearm.WeaponState.RELOADING
		and gun.animation_player.current_animation == &"reload_first_empty",
		"Empty closed-bolt reload starts with reload_first_empty clip")

	await _settle_long(10.0)
	var left_buck: int = _ammo_count("12x70mm Buckshot")
	_check(gun._state == CogitoFirearm.WeaponState.IDLE
		and gun._mechanics.chamber_rounds == 1
		and gun._mechanics.magazine_rounds == 1
		and left_buck == 0,
		"Empty closed-bolt reload loads 1 chamber + 1 tube when only 2 shells exist in pockets")


func _check_partial_reload_interruption(gun: Mp153Firearm) -> void:
	_clear_pockets()
	gun._mechanics.reconstruct_from_total(2) # 1 chamber + 1 mag
	gun._mechanics.bolt_locked_open = false
	gun._commit_mechanics_and_hud()
	gun._apply_mechanics_visual_state()
	_give_ammo(BUCKSHOT_AMMO_PATH, 6)

	gun.reload()
	_check(gun._state == CogitoFirearm.WeaponState.RELOADING
		and gun.animation_player.current_animation == &"internal_reload_start",
		"Partial reload (1+1) starts with internal_reload_start")

	# Wait through internal_reload_start (0.635s) + past first shell insert keyframe (0.676s -> ~1.42s total)
	await get_tree().create_timer(1.42).timeout
	_check(gun._mechanics.magazine_rounds == 2,
		"First internal_reload_insert commits shell #2 into tube")
	# Cancel with LMB press while insert loop is active!
	gun.action_primary(gun._item_ref, false)
	await _settle_long(6.0)
	var sf: Node3D = gun.get_node("FirstPersonArms/Model/FirstPersonArms/Skeleton3D/WeaponBone/Rig/ShellFeedMotion/ShellFeed") as Node3D
	_check(gun._state == CogitoFirearm.WeaponState.IDLE
		and gun._mechanics.chamber_rounds == 1
		and gun._mechanics.magazine_rounds == 2
		and not sf.visible,
		"LMB press interrupts tubular loop cleanly via internal_reload_end leaving 1+2 and hiding ShellFeed")

	# Verify RMB press during internal_reload_start also interrupts cleanly via internal_reload_end
	gun.reload()
	await get_tree().create_timer(0.15).timeout
	gun.action_secondary(false)
	await get_tree().create_timer(0.05).timeout
	gun.action_secondary(true)
	await _settle_long(4.0)
	_check(gun._state == CogitoFirearm.WeaponState.IDLE
		and not gun.is_ads_active()
		and gun._mechanics.magazine_rounds == 2,
		"RMB press exits internal_reload_start cleanly via internal_reload_end without sticking in ADS")


func _check_tube_attachment_swap(gun: Mp153Firearm) -> void:
	var pic: PlayerInteractionComponent = player.player_interaction_component
	var item: WieldableItemPD = gun._item_ref
	gun.unequip()
	await _settle()

	var t7: AttachmentItemPD = load(TUBE_7_PATH) as AttachmentItemPD
	_check(item.seat_magazine_for_reload(t7), "seat_magazine_for_reload accepts mp153_tube_7.tres")
	gun.equip(pic)
	await _settle()
	var tube4: Node3D = gun.get_node("FirstPersonArms/Model/FirstPersonArms/Skeleton3D/WeaponBone/Body/Tube4") as Node3D
	var tube7: Node3D = gun.get_node("FirstPersonArms/Model/FirstPersonArms/Skeleton3D/WeaponBone/Body/Tube7") as Node3D
	_check(not tube4.visible and tube7.visible and gun._mechanics.magazine_capacity == 7,
		"Fitting mp153_tube_7.tres shows Tube7, hides Tube4, and raises capacity to 7")

	gun.unequip()
	await _settle()
	var t4: AttachmentItemPD = load(TUBE_4_PATH) as AttachmentItemPD
	_check(item.seat_magazine_for_reload(t4), "seat_magazine_for_reload restores mp153_tube_4.tres")
	gun.equip(pic)
	await _settle()
	_check(tube4.visible and not tube7.visible and gun._mechanics.magazine_capacity == 4,
		"Restoring mp153_tube_4.tres shows Tube4, hides Tube7, and restores capacity to 4")


func _check_manual_chamber_rack(gun: Mp153Firearm) -> void:
	_clear_pockets()
	_clear_shell_casings()
	gun._mechanics.reconstruct_from_total(0)
	gun._mechanics.step_hand_load_chamber(BUCKSHOT_AMMO_PATH, 1)
	gun._mechanics.step_insert_round(SLUG_AMMO_PATH)
	gun._commit_mechanics_and_hud()
	gun._apply_mechanics_visual_state()

	_check(gun.manipulate_slide(), "Manual chamber rack (T) starts chamber animation")
	_check(gun._state == CogitoFirearm.WeaponState.CYCLING
		and gun.animation_player.current_animation == &"chamber",
		"MP-153 enters CYCLING and plays chamber clip")
	await _settle_long(4.0)
	var returned_buck: int = _ammo_count("12x70mm Buckshot")
	_check(gun._state == CogitoFirearm.WeaponState.IDLE
		and returned_buck == 1
		and gun._mechanics.peek_chamber_ammo_path() == SLUG_AMMO_PATH
		and gun._mechanics.magazine_rounds == 0
		and get_tree().get_nodes_in_group("shell_casings").is_empty(),
		"Manual rack extracts live Buckshot back to inventory without spawning shell casing and chambers Slug")


func _check_bone_to_mesh_contacts(gun: Mp153Firearm) -> void:
	# Pitfall #6: Measure real Skeleton3D bone globals inside ForearmTwist.modification_processed
	# one+ frame after AnimationPlayer seek(t, true) so ArmsIK + HandPosers + Twist are live.
	var ready_m: Dictionary = await _seek_and_measure(gun, &"ready", 0.0)
	_metrics["ready"] = ready_m
	_check(bool(ready_m.get("used_mod_signal", false)),
		"ForearmTwist.modification_processed fired cleanly on ready contact audit")
	var r_trig: float = float(ready_m.get("r_digit23_to_trigger", 99.0))
	var r_palm_rec: float = float(ready_m.get("r_palm_to_receiver", 99.0))
	var l_palm_rec: float = float(ready_m.get("l_palm_to_receiver", 99.0))
	_check(r_trig < 0.045,
		"Ready RDigit23 contacts Trigger within 45mm (got %.4fm)" % r_trig)
	_check(r_palm_rec < 0.065,
		"Ready RPalm contacts grip/receiver within 65mm (got %.4fm)" % r_palm_rec)
	_check(l_palm_rec < 0.065,
		"Ready LPalm contacts forend/receiver within 65mm (got %.4fm)" % l_palm_rec)
	_check(not bool(ready_m.get("shell_feed_visible", true)),
		"Ready pose keeps ShellFeed hidden")

	var insert_m: Dictionary = await _seek_and_measure(gun, &"internal_reload_insert", 0.42)
	_metrics["insert_042"] = insert_m
	_check(bool(insert_m.get("shell_feed_visible", false)),
		"internal_reload_insert@0.42s keeps ShellFeed visible")
	var l_shell_dist: float = minf(
		float(insert_m.get("l_digit13_to_shell", 99.0)),
		float(insert_m.get("l_digit23_to_shell", 99.0))
	)
	_check(l_shell_dist < 0.045,
		"internal_reload_insert@0.42s left hand fingers hold ShellFeed within 45mm (got %.4fm)" % l_shell_dist)

	var charge_m: Dictionary = await _seek_and_measure(gun, &"reload_charge", 1.48)
	_metrics["charge_148"] = charge_m
	var bc_dist: float = minf(
		float(charge_m.get("r_digit13_to_boltcatch", 99.0)),
		minf(
			float(charge_m.get("r_digit23_to_boltcatch", 99.0)),
			float(charge_m.get("r_palm_to_boltcatch", 99.0))
		)
	)
	_check(bc_dist < 0.065,
		"reload_charge@1.48s right hand presses BoltCatch within 65mm (got %.4fm)" % bc_dist)

	var chamber_m: Dictionary = await _seek_and_measure(gun, &"chamber", 0.78)
	_metrics["chamber_078"] = chamber_m
	var bolt_pull_dist: float = minf(
		float(chamber_m.get("r_palm_to_bolt", 99.0)),
		float(chamber_m.get("r_digit23_to_bolt", 99.0))
	)
	var bolt_z: float = float(chamber_m.get("bolt_z", 0.0))
	_check(bolt_pull_dist < 0.075 and bolt_z > 0.05,
		"chamber@0.78s pulls Bolt back (z=%.4fm) with right hand within 75mm (got %.4fm)" % [bolt_z, bolt_pull_dist])


func _prepare_final_display_state(gun: Mp153Firearm) -> void:
	_clear_pockets()
	_clear_projectiles()
	_clear_shell_casings()
	_give_ammo(BUCKSHOT_AMMO_PATH, 16)
	gun._mechanics.reconstruct_from_total(5)
	gun._mechanics.bolt_locked_open = false
	gun._commit_mechanics_and_hud()
	gun._restore_ready_pose()
	await _settle()


func _seek_and_measure(gun: Mp153Firearm, clip: StringName, t: float) -> Dictionary:
	var skel: Skeleton3D = gun.get_node("FirstPersonArms/Model/FirstPersonArms/Skeleton3D") as Skeleton3D
	var twist: SkeletonModifier3D = skel.get_node("ForearmTwist") as SkeletonModifier3D
	if t <= 0.0:
		gun.animation_player.speed_scale = 0.0
		gun.animation_player.play(clip)
		gun.animation_player.seek(0.0, true, true)
	else:
		gun.animation_player.speed_scale = 1.0
		gun.animation_player.play(clip)
		if t > 0.05:
			gun.animation_player.advance(0.05)
			gun.animation_player.advance(t - 0.05)
		else:
			gun.animation_player.advance(t)
		gun.animation_player.speed_scale = 0.0
	await get_tree().process_frame
	var cap := {"done": false, "snap": {}}
	var cb := func() -> void:
		if bool(cap["done"]):
			return
		cap["done"] = true
		var measured: Dictionary = _capture_contact_metrics(gun, skel)
		measured["used_mod_signal"] = true
		cap["snap"] = measured
	twist.modification_processed.connect(cb, CONNECT_ONE_SHOT)
	for _i in 6:
		if bool(cap["done"]):
			break
		await get_tree().process_frame
	if twist.modification_processed.is_connected(cb):
		twist.modification_processed.disconnect(cb)
	if not bool(cap["done"]):
		var fallback: Dictionary = _capture_contact_metrics(gun, skel)
		fallback["used_mod_signal"] = false
		cap["snap"] = fallback
	gun.animation_player.stop(true)
	gun.animation_player.speed_scale = 1.0
	gun._restore_ready_pose()
	return cap["snap"] as Dictionary


func _capture_contact_metrics(gun: Mp153Firearm, skel: Skeleton3D) -> Dictionary:
	var wb: Node = skel.get_node("WeaponBone")
	var receiver: Node = wb.get_node("Body/Receiver")
	var trig: Node = wb.get_node("TriggerMotion/trigger")
	var bolt: Node = wb.get_node("Rig/CarrierMotion/Bolt")
	var bolt_catch: Node = wb.get_node("Rig/BoltCatchPivot/BoltCatchMotion/BoltCatch")
	var shell_feed: Node3D = wb.get_node("Rig/ShellFeedMotion/ShellFeed") as Node3D
	var rig_bolt: Node3D = gun.get_node("Rig/Bolt") as Node3D

	var r_d13: Vector3 = _bone_world_pos(skel, "Base HumanRDigit13")
	var r_d23: Vector3 = _bone_world_pos(skel, "Base HumanRDigit23")
	var r_palm: Vector3 = _bone_world_pos(skel, "Base HumanRPalm")
	var l_palm: Vector3 = _bone_world_pos(skel, "Base HumanLPalm")
	var l_d13: Vector3 = _bone_world_pos(skel, "Base HumanLDigit13")
	var l_d23: Vector3 = _bone_world_pos(skel, "Base HumanLDigit23")

	return {
		"r_digit23_to_trigger": _min_dist_to_meshes(trig, r_d23),
		"r_palm_to_receiver": _min_dist_to_meshes(receiver, r_palm),
		"l_palm_to_receiver": _min_dist_to_meshes(receiver, l_palm),
		"l_digit13_to_shell": _min_dist_to_meshes(shell_feed, l_d13),
		"l_digit23_to_shell": _min_dist_to_meshes(shell_feed, l_d23),
		"r_digit13_to_boltcatch": _min_dist_to_meshes(bolt_catch, r_d13),
		"r_digit23_to_boltcatch": _min_dist_to_meshes(bolt_catch, r_d23),
		"r_palm_to_boltcatch": _min_dist_to_meshes(bolt_catch, r_palm),
		"r_palm_to_bolt": _min_dist_to_meshes(bolt, r_palm),
		"r_digit23_to_bolt": _min_dist_to_meshes(bolt, r_d23),
		"shell_feed_visible": shell_feed.visible,
		"bolt_z": rig_bolt.position.z,
	}


func _bone_world_pos(skel: Skeleton3D, bone_name: String) -> Vector3:
	var idx: int = skel.find_bone(bone_name)
	if idx < 0:
		return Vector3(999.0, 999.0, 999.0)
	return (skel.global_transform * skel.get_bone_global_pose(idx)).origin


func _min_dist_to_meshes(root: Node, world_pt: Vector3) -> float:
	var best: float = INF
	var stack: Array[Node] = [root]
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		for c in n.get_children():
			stack.append(c)
		if n is MeshInstance3D and n.mesh != null:
			var xf: Transform3D = (n as Node3D).global_transform
			var mdt := MeshDataTool.new()
			var used_verts: bool = false
			for s in n.mesh.get_surface_count():
				if mdt.create_from_surface(n.mesh, s) == OK and mdt.get_vertex_count() > 0:
					used_verts = true
					for vi in mdt.get_vertex_count():
						best = minf(best, world_pt.distance_to(xf * mdt.get_vertex(vi)))
			if not used_verts:
				var aabb: AABB = n.mesh.get_aabb()
				var local_pt: Vector3 = xf.affine_inverse() * world_pt
				best = minf(best, world_pt.distance_to(xf * local_pt.clamp(aabb.position, aabb.end)))
	return best


func _give_ammo(ammo_path: String, qty: int) -> void:
	var slot := InventorySlotPD.new()
	slot.inventory_item = load(ammo_path) as AmmoItemPD
	slot.quantity = qty
	player.inventory_data.pick_up_slot_data(slot)


func _clear_shell_casings() -> void:
	for casing in get_tree().get_nodes_in_group("shell_casings"):
		casing.free()


func _clear_projectiles() -> void:
	for child in get_children():
		if child.has_method("launch"):
			child.free()


func _get_projectiles() -> Array[Node]:
	var out: Array[Node] = []
	for child in get_children():
		if not child.is_queued_for_deletion() and child.has_method("launch"):
			out.append(child)
	return out


func _settle() -> void:
	await _settle_long(8.0)


func _settle_long(timeout_s: float) -> void:
	var steps: int = int(ceil(timeout_s / 0.05))
	for _frame in steps:
		await get_tree().create_timer(0.05).timeout
		var pic: PlayerInteractionComponent = player.player_interaction_component
		var gun: Node = pic.equipped_wieldable_node
		if not pic.is_changing_wieldables and (not is_instance_valid(gun) or (not gun.animation_player.is_playing() and gun._state == CogitoFirearm.WeaponState.IDLE and not gun._is_wield_tween_running())):
			return
	_check(false, "Weapon animation settled before timeout (%.1fs)" % timeout_s)


func _ammo_count(ammo_name: String) -> int:
	var count: int = 0
	for slot in player.inventory_data.inventory_slots:
		if slot != null and slot.inventory_item != null and slot.inventory_item.name == ammo_name:
			count += slot.quantity
	return count


func _clear_pockets() -> void:
	var inv := player.inventory_data
	for i in inv.inventory_slots.size():
		inv.inventory_slots[i] = null
	inv.inventory_updated.emit(inv)


func _check(passed: bool, message: String) -> void:
	_checks += 1
	if not passed:
		_failures.append(message)
		push_error("MP153 Phase B check failed: " + message)
