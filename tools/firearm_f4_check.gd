extends "res://Scripts/Range/shooting_range.gd"
## Verification fixture for EFT Firearms Milestone F4 (M700 Bolt-Action & USP Pistol on Rust Core):
## 1. M700 (internal_5): firing leaves spent casing in chamber (`has_spent_case()`, `get_chamber_rounds() == 0`, `not can_fire()`).
## 2. M700 (internal_5): 2-phase bolt cycle (`step_bolt_open` extracts casing, `bolt_open == true` -> `step_bolt_close` feeds top round, `can_fire()`).
## 3. M700 (internal_5): unequip between Open and Close persists `bolt_open == true`; re-equip keeps bolt open; pressing fire automatically closes bolt without firing.
## 4. M700 (internal_5): round-by-round reload from empty with 3 M80 + 2 M61 rounds in pockets -> LIFO order, ends with 1 in chamber + 4 in mag.
## 5. M700 (internal_5): interrupting round-by-round reload after 2 rounds retains 2 rounds in mag and consumes only 2 from pockets.
## 6. M700 (internal_5): opening bolt on a live chambered round returns that round to the player's inventory.
## 7. M700 (internal_5): save/load, clone, and NPC corpse handover preserve `chamber_spent` and `bolt_open`.
## 8. M700 (AICS 10): detachable magazine swap (F3 path) leaves chamber empty after `MagIn` (`needs_bolt_cycle`) until bolt is cycled.
## 9. USP (`usp_mag_12` / `usp_mag_15`): firing last round locks slide; swapping to `usp_mag_15` releases slide at `ChamberFeed` keyframe BEFORE reload animation ends.
## 10. USP: tactical reload with 1 live round in chamber skips `ChamberFeed` and preserves the chambered round.
## 11. USP: legacy loose-ammo reload path (`_check_slide` parity) chambers a round and releases slide lock.

const M700_ITEM_PATH := "res://Scene/Weapons/Firearms/Bolt-action/M700/M700_Wieldable.tres"
const M700_INTERNAL_MAG_PATH := "res://Scene/Items/Attachments/m700_internal_5.tres"
const M700_AICS_MAG_PATH := "res://Scene/Items/Attachments/m700_aics_10.tres"
const M80_AMMO_PATH := "res://Scene/Items/Bullets/76251/7_62x51mm_item.tres"
const M61_AMMO_PATH := "res://Scene/Items/Bullets/76251/7_62x51mm_M61_item.tres"

const USP_ITEM_PATH := "res://Scene/Weapons/Firearms/Pistol/USP/usp_w.tres"
const USP_MAG_12_PATH := "res://Scene/Items/Attachments/usp_mag_12.tres"
const USP_MAG_15_PATH := "res://Scene/Items/Attachments/usp_mag_15.tres"
const ACP_AMMO_PATH := "res://Scene/Items/Bullets/45. ACP/45.ACP_Item.tres"

var check_result: Dictionary = {}
var _checks: int = 0
var _failures: Array[String] = []


func get_check_result() -> Dictionary:
	return check_result


func _ready() -> void:
	start_equipped = true
	await super._ready()
	player.set_process_input(false)
	player.set_physics_process(false)
	var pic: PlayerInteractionComponent = player.player_interaction_component
	pic.set_process_input(false)
	pic.set_process_unhandled_input(false)
	var hud := player.get_node(player.player_hud) as CogitoPlayerHudManager
	var quickslots = hud.inventory_interface.quick_slots
	quickslots.set_process_unhandled_input(false)
	await _settle()

	await _check_m700_spent_case_and_two_phase_bolt_cycle()
	await _check_m700_unequip_mid_cycle_and_fire_closes_bolt()
	await _check_m700_internal_round_by_round_and_interruption()
	await _check_m700_live_round_extracted_to_inventory_and_persistence()
	await _check_m700_aics_detachable_mag_swap()
	await _check_usp_slide_release_tactical_and_legacy()

	check_result = {
		"passed": _failures.is_empty(),
		"checks": _checks,
		"failures": _failures,
	}
	var status := "PASS" if _failures.is_empty() else "FAIL"
	print("Firearm F4 check: %s %s" % [status, JSON.stringify(check_result)])


func _equip_fresh_weapon(item_path: String) -> CogitoFirearm:
	var pic: PlayerInteractionComponent = player.player_interaction_component
	if pic.equipped_wieldable_item != null and pic.equipped_wieldable_item.is_being_wielded:
		pic.equipped_wieldable_item.put_away()
		await _settle()
	var item := (load(item_path) as WieldableItemPD).duplicate(true) as WieldableItemPD
	item.player_interaction_component = pic
	item.take_out()
	await _settle()
	return pic.equipped_wieldable_node as CogitoFirearm


func _check_m700_spent_case_and_two_phase_bolt_cycle() -> void:
	var gun := await _equip_fresh_weapon(M700_ITEM_PATH)
	var item: WieldableItemPD = player.player_interaction_component.equipped_wieldable_item
	_check(gun != null and item != null, "M700 equips cleanly")
	if gun == null or item == null:
		return

	var internal_mag := item.get_magazine()
	_check(internal_mag != null and internal_mag.is_internal_magazine
		and gun._mechanics.reload_mode == FirearmMechanicalState.RELOAD_MODE_INTERNAL_MAG
		and gun._mechanics.bolt_action,
		"M700 with m700_internal_5 configures Rust core with bolt_action=true and RELOAD_MODE_INTERNAL_MAG")

	# Test 1: Fire 1 round -> spent case remains in chamber, chamber_rounds == 0, not can_fire().
	# Cancel automatic post-fire cycle tween immediately after _consume_and_commit_shot so we can inspect the spent case before Bolt Open.
	gun._mechanics.reconstruct_from_total(3) # 1 in chamber + 2 in mag
	gun._commit_mechanics_to_item()
	_clear_projectiles()
	gun._fire_cooldown = 0.0
	gun._try_fire()
	gun._cancel_mechanical_tweens()
	gun._state = CogitoFirearm.WeaponState.IDLE

	_check(gun._mechanics.has_spent_case()
		and gun._mechanics.chamber_rounds == 0
		and gun._mechanics.magazine_rounds == 2
		and gun._mechanics.get_loaded_total() == 2
		and not gun._mechanics.can_fire(),
		"Test 1: Firing M700 leaves a spent casing in chamber, live chamber_rounds == 0, loaded_total excludes casing, and can_fire() is false")

	# Test 2: Two-phase Bolt Open -> Bolt Close.
	var open_info := gun._mechanics.step_bolt_open()
	_check(bool(open_info.get("was_spent", false))
		and str(open_info.get("extracted_path", "")) == M80_AMMO_PATH
		and gun._mechanics.is_bolt_open()
		and not gun._mechanics.has_spent_case()
		and not gun._mechanics.can_fire(),
		"Test 2a: step_bolt_open() extracts the spent casing, sets bolt_open=true, and keeps can_fire() false")

	var chambered_path := gun._mechanics.step_bolt_close()
	gun._commit_mechanics_to_item()
	_check(chambered_path == M80_AMMO_PATH
		and not gun._mechanics.is_bolt_open()
		and gun._mechanics.chamber_rounds == 1
		and gun._mechanics.magazine_rounds == 1
		and gun._mechanics.can_fire(),
		"Test 2b: step_bolt_close() feeds top round from magazine into chamber, closes bolt, and restores can_fire()")
	_clear_projectiles()


func _check_m700_unequip_mid_cycle_and_fire_closes_bolt() -> void:
	var pic: PlayerInteractionComponent = player.player_interaction_component
	var gun := pic.equipped_wieldable_node as CogitoFirearm
	var item := pic.equipped_wieldable_item

	# Test 3: Fire 1 round and allow the bolt tween to reach past Bolt Open (0.267s), then unequip before Bolt Close (~1.0s)!
	gun._mechanics.reconstruct_from_total(3) # 1 chamber + 2 mag
	gun._commit_mechanics_to_item()
	_clear_projectiles()
	gun._fire_cooldown = 0.0
	gun._try_fire()
	# Wait until after shoot_visual_duration + fire_chambering ShellEject() keyframe (0.471s),
	# but before the full ~1.24s fire_chambering clip finishes.
	var wait_open := gun._get_shoot_visual_duration() + 0.55
	await get_tree().create_timer(wait_open).timeout

	_check(gun._mechanics.is_bolt_open() and not gun._mechanics.has_spent_case() and gun._mechanics.chamber_rounds == 0,
		"Test 3a: Mid-bolt-cycle keyframe has opened the bolt and ejected the spent casing")
	var hand := gun._bolt_hand
	var contact := gun._bolt_part.get_node("BoltHandle/HandContact") as Marker3D
	_check(contact != null and not hand.transform.is_equal_approx(Transform3D.IDENTITY)
		and hand.global_position.distance_to(contact.global_position) < 0.25,
		"M700 right hand tracks the bolt cycle within reach of HandContact")

	# Unequip mid-cycle!
	gun.unequip()
	_check(hand.transform.is_equal_approx(Transform3D.IDENTITY), "M700 restores the right grip when holstered mid-cycle")
	var saved_state := item.get_firearm_mechanical_state()
	_check(bool(saved_state.get("bolt_open", false)) and int(saved_state.get("chamber_rounds", -1)) == 0,
		"Test 3b: Unequipping between Bolt Open and Bolt Close persists bolt_open=true and empty chamber on item")

	# Re-equip and verify bolt stays open visually and mechanically.
	gun.equip(pic)
	await _settle()
	var bolt_res := gun.weapon_data as BoltAction_Resource
	_check(gun._mechanics.is_bolt_open()
		and not gun._mechanics.can_fire()
		and gun._bolt_part != null
		and gun._bolt_part.position.is_equal_approx(bolt_res.bolt_position_back),
		"Test 3c: Re-equipping M700 restores bolt_open=true and places _bolt_part in open pose")

	# Pressing fire while bolt_open == true automatically closes the bolt (feeding a round) without firing a shot!
	_clear_projectiles()
	gun._fire_cooldown = 0.0
	gun._try_fire()
	_check(_get_projectiles().is_empty(),
		"Test 3d: Pressing fire while bolt is open does not spawn a projectile")
	await get_tree().create_timer(0.95).timeout
	_check(hand.transform.is_equal_approx(Transform3D.IDENTITY), "M700 restores the right grip after closing an open bolt")
	_check(gun._state == CogitoFirearm.WeaponState.IDLE
		and not gun._mechanics.is_bolt_open()
		and gun._mechanics.chamber_rounds == 1
		and gun._mechanics.magazine_rounds == 1
		and gun._mechanics.can_fire()
		and gun._bolt_part.position.is_equal_approx(bolt_res.bolt_position_forward),
		"Test 3e: Pressing fire while bolt is open closes the bolt, chambers the top round from mag, and returns _bolt_part to closed pose")


func _check_m700_internal_round_by_round_and_interruption() -> void:
	var pic: PlayerInteractionComponent = player.player_interaction_component
	var gun := pic.equipped_wieldable_node as CogitoFirearm
	var item := pic.equipped_wieldable_item
	var bolt_res := gun.weapon_data as BoltAction_Resource

	# Speed up round insertion slightly for deterministic test timing, then restore.
	var orig_round_dur := bolt_res.reload_round_duration
	var orig_open_dur := bolt_res.reload_open_duration
	var orig_close_dur := bolt_res.reload_close_duration
	bolt_res.reload_open_duration = 0.10
	bolt_res.reload_round_duration = 0.12
	bolt_res.reload_close_duration = 0.10

	# Test 4: Reload from completely empty with 3 M80 + 2 M61 rounds in pockets -> LIFO order, ends with 1 in chamber + 4 in mag.
	gun._mechanics.reconstruct_from_total(0)
	gun._commit_mechanics_to_item()
	_clear_pockets()

	var slot_m80 := InventorySlotPD.new()
	slot_m80.inventory_item = load(M80_AMMO_PATH)
	slot_m80.quantity = 3
	player.inventory_data.pick_up_slot_data(slot_m80)

	var slot_m61 := InventorySlotPD.new()
	slot_m61.inventory_item = load(M61_AMMO_PATH)
	slot_m61.quantity = 2
	player.inventory_data.pick_up_slot_data(slot_m61)

	gun.reload()
	_check(gun._state == CogitoFirearm.WeaponState.RELOADING,
		"Test 4a: M700 internal magazine reload starts procedurally without requiring a reload AnimationPlayer track")
	await get_tree().create_timer(1.1).timeout

	_check(gun._state == CogitoFirearm.WeaponState.IDLE
		and not gun._mechanics.is_bolt_open()
		and gun._mechanics.chamber_rounds == 1
		and gun._mechanics.magazine_rounds == 4
		and gun._mechanics.peek_chamber_ammo_path() == M61_AMMO_PATH
		and gun._mechanics.get_magazine_bullet_at_position(0) == M61_AMMO_PATH
		and gun._mechanics.get_magazine_bullet_at_position(1) == M80_AMMO_PATH
		and gun._mechanics.get_magazine_bullet_at_position(3) == M80_AMMO_PATH
		and _ammo_count("7.62x51mm") == 0
		and _ammo_count("7.62x51mm M61") == 0,
		"Test 4b: Full internal reload inserts 3 M80 then 2 M61 rounds and chambers the top M61 round on bolt close (1 chamber + 4 mag)")

	# Test 5: Interrupt internal reload after 2 rounds inserted -> mag retains 2 rounds, pockets lose only 2 rounds.
	gun._mechanics.reconstruct_from_total(0)
	gun._commit_mechanics_to_item()
	_clear_pockets()

	var slot_5 := InventorySlotPD.new()
	slot_5.inventory_item = load(M80_AMMO_PATH)
	slot_5.quantity = 5
	player.inventory_data.pick_up_slot_data(slot_5)

	gun.reload()
	# Wait for bolt open (0.10s) + 2 rounds (2 * 0.12s = 0.24s) + 0.05s margin = 0.39s
	await get_tree().create_timer(0.39).timeout
	_check(not gun._reload_hand.transform.is_equal_approx(Transform3D.IDENTITY)
		and not gun._bolt_hand.transform.is_equal_approx(Transform3D.IDENTITY),
		"M700 hands animate during the internal reload")
	gun.interrupt_reload()
	_check(gun._reload_hand.transform.is_equal_approx(Transform3D.IDENTITY)
		and gun._bolt_hand.transform.is_equal_approx(Transform3D.IDENTITY),
		"M700 hands return to grip on interruption")

	_check(gun._state == CogitoFirearm.WeaponState.IDLE
		and gun._mechanics.magazine_rounds == 2
		and _ammo_count("7.62x51mm") == 3,
		"Test 5: Interrupting M700 internal reload after 2 rounds keeps 2 rounds in the internal magazine and leaves 3 rounds in pockets")

	bolt_res.reload_round_duration = orig_round_dur
	bolt_res.reload_open_duration = orig_open_dur
	bolt_res.reload_close_duration = orig_close_dur


func _check_m700_live_round_extracted_to_inventory_and_persistence() -> void:
	var pic: PlayerInteractionComponent = player.player_interaction_component
	var gun := pic.equipped_wieldable_node as CogitoFirearm
	var item := pic.equipped_wieldable_item
	var bolt_res := gun.weapon_data as BoltAction_Resource

	# Test 6: Opening the bolt when a LIVE round is in the chamber returns that live round to the player's inventory.
	_clear_pockets()
	gun._mechanics.reconstruct_from_total(1) # 1 live M80 round in chamber, 0 in mag
	gun._commit_mechanics_to_item()
	_check(_ammo_count("7.62x51mm") == 0 and gun._mechanics.chamber_rounds == 1,
		"Test 6a: Pre-check starts with 1 live M80 round in M700 chamber and 0 in pockets")

	bolt_res._execute_bolt_open_keyframe(gun)
	_check(gun._mechanics.is_bolt_open()
		and gun._mechanics.chamber_rounds == 0
		and _ammo_count("7.62x51mm") == 1,
		"Test 6b: Opening bolt on a live chambered cartridge returns the live round to the player's inventory")

	# Test 7: Save/load, clone, and NPC corpse handover preserve `chamber_spent` and `bolt_open`.
	gun._mechanics.step_bolt_close()
	gun._mechanics.reconstruct_from_total(3) # 1 chamber + 2 mag
	gun._mechanics.fire_round() # marks chamber round as spent!
	gun._mechanics.bolt_open = true
	gun._commit_mechanics_to_item()

	var cloned := InventorySlotPD.clone_wieldable_item(item)
	var cloned_state := cloned.get_firearm_mechanical_state()
	var cloned_spent: Array = cloned_state.get("chamber_spent", [])
	_check(bool(cloned_state.get("bolt_open", false))
		and cloned_spent.size() == 1 and bool(cloned_spent[0]) == true,
		"Test 7a: InventorySlotPD.clone_wieldable_item preserves chamber_spent=[true] and bolt_open=true")

	var temp_path := "user://f4_m700_roundtrip_%d.tres" % Time.get_ticks_usec()
	var holder := InventorySlotPD.new()
	holder.inventory_item = cloned
	holder.quantity = 1
	var save_err := ResourceSaver.save(holder, temp_path)
	var loaded_holder := ResourceLoader.load(temp_path, "", ResourceLoader.CACHE_MODE_IGNORE) as InventorySlotPD
	DirAccess.remove_absolute(temp_path)
	var loaded_w := loaded_holder.inventory_item as WieldableItemPD if loaded_holder != null else null
	var probe_mech := FirearmMechanicalState.new()
	probe_mech.configure(gun.weapon_data.get_mechanics_config())
	var restored_ok := loaded_w != null and probe_mech.restore_from_save_dict(loaded_w.get_firearm_mechanical_state())
	_check(save_err == OK and restored_ok and probe_mech.has_spent_case() and probe_mech.is_bolt_open() and probe_mech.chamber_rounds == 0,
		"Test 7b: ResourceSaver/ResourceLoader roundtrip restores spent case in chamber and bolt_open=true")

	# Corpse handover check
	var npc := (load("res://Scene/Enemies/Scav.tscn") as PackedScene).instantiate() as HostileNPC
	npc.position = Vector3(25, 0, -10)
	add_child(npc)
	npc.bt_player.active = false
	npc.get_node("Perception").set_physics_process(false)
	await get_tree().process_frame
	npc.equipped_wieldable = InventorySlotPD.clone_wieldable_item(item)
	npc.bt_player.blackboard.set_var(&"ammo", 2)
	var npc_slot := InventorySlotPD.new()
	npc_slot.inventory_item = npc.equipped_wieldable
	npc_slot.quantity = 1
	npc.equipment.equip(&"primary_1", npc_slot)
	npc.get_node("CogitoHealthAttribute").subtract(10000)
	await get_tree().process_frame
	await get_tree().process_frame
	var corpse_ok := false
	for node in get_tree().get_nodes_in_group(&"Persist"):
		if node is CorpseContainer:
			var c_slot: InventorySlotPD = node.equipment.get_equipped(&"primary_1")
			if c_slot != null and c_slot.inventory_item is WieldableItemPD:
				var cw := c_slot.inventory_item as WieldableItemPD
				var c_state := cw.get_firearm_mechanical_state()
				var c_spent: Array = c_state.get("chamber_spent", [])
				if bool(c_state.get("bolt_open", false)) and c_spent.size() == 1 and bool(c_spent[0]):
					corpse_ok = true
			node.queue_free()
	_check(corpse_ok, "Test 7c: HostileNPC death handover to CorpseContainer preserves chamber_spent and bolt_open")


func _check_m700_aics_detachable_mag_swap() -> void:
	var pic: PlayerInteractionComponent = player.player_interaction_component
	var gun := pic.equipped_wieldable_node as CogitoFirearm
	var item := pic.equipped_wieldable_item
	var bolt_res := gun.weapon_data as BoltAction_Resource

	# Test 8: Fit a detachable AICS 10-round mag (empty) onto M700, put a loaded 8-round AICS mag in pockets, and reload.
	var empty_aics := (load(M700_AICS_MAG_PATH) as AttachmentItemPD).duplicate_instance()
	empty_aics.loaded_rounds = 0
	empty_aics.cartridge_stack = []
	item.seat_magazine_for_reload(empty_aics)
	gun._initialize_equipped_mechanics()
	gun._mechanics.reconstruct_from_total(0)
	gun._commit_mechanics_to_item()

	_check(gun._mechanics.reload_mode == FirearmMechanicalState.RELOAD_MODE_EXTERNAL_MAG,
		"Test 8a: Fitting AICS 10-round magazine switches M700 reload_mode to RELOAD_MODE_EXTERNAL_MAG")

	_clear_pockets()
	var spare_aics := (load(M700_AICS_MAG_PATH) as AttachmentItemPD).duplicate_instance()
	spare_aics.loaded_rounds = 0
	spare_aics.push_cartridges(load(M61_AMMO_PATH) as AmmoItemPD, 8)
	var aics_slot := InventorySlotPD.new()
	aics_slot.inventory_item = spare_aics
	aics_slot.quantity = 1
	player.inventory_data.pick_up_slot_data(aics_slot)

	var orig_swap_dur := bolt_res.procedural_mag_swap_duration
	bolt_res.procedural_mag_swap_duration = 0.25
	gun.reload()
	await get_tree().create_timer(0.35).timeout
	bolt_res.procedural_mag_swap_duration = orig_swap_dur

	_check(gun._state == CogitoFirearm.WeaponState.IDLE
		and gun._mechanics.magazine_rounds == 8
		and gun._mechanics.chamber_rounds == 0
		and not gun._mechanics.can_fire(),
		"Test 8b: After AICS 10-round MagIn on M700, magazine holds 8 rounds while chamber remains empty (cannot fire before bolt cycle)")

	# Trigger bolt cycle by pressing fire (or reload with no fuller mag) and verify it chambers 1 M61 round.
	gun._fire_cooldown = 0.0
	gun._try_fire()
	_check(gun._state == CogitoFirearm.WeaponState.CYCLING,
		"Test 8c: Pressing fire on M700 with unchambered AICS magazine initiates a bolt cycle")
	await get_tree().create_timer(1.25).timeout
	_check(gun._state == CogitoFirearm.WeaponState.IDLE
		and gun._mechanics.chamber_rounds == 1
		and gun._mechanics.magazine_rounds == 7
		and gun._mechanics.peek_chamber_ammo_path() == M61_AMMO_PATH
		and gun._mechanics.can_fire(),
		"Test 8d: Completing bolt cycle feeds top M61 cartridge from AICS-10 into M700 chamber (1 chamber + 7 mag)")


func _check_usp_slide_release_tactical_and_legacy() -> void:
	var gun := await _equip_fresh_weapon(USP_ITEM_PATH)
	var item: WieldableItemPD = player.player_interaction_component.equipped_wieldable_item
	_check(gun != null and item != null, "USP .45 ACP equips cleanly")
	if gun == null or item == null:
		return

	# Test 9: Fire last round -> slide locks open; swap to usp_mag_15 -> ChamberFeed releases slide BEFORE animation ends.
	_clear_pockets()
	gun._mechanics.reconstruct_from_total(1)
	gun._commit_mechanics_to_item()
	_clear_projectiles()
	gun._fire_cooldown = 0.0
	gun._try_fire()
	_check(gun._mechanics.bolt_locked_open and gun._shoot_motion.fire_part_locked,
		"Test 9a: Firing last round on USP locks both Rust bolt_locked_open and visual slide (fire_part_locked)")

	var spare_15 := (load(USP_MAG_15_PATH) as AttachmentItemPD).duplicate_instance()
	spare_15.loaded_rounds = 0
	spare_15.push_cartridges(load(ACP_AMMO_PATH) as AmmoItemPD, 15)
	var slot_15 := InventorySlotPD.new()
	slot_15.inventory_item = spare_15
	slot_15.quantity = 1
	player.inventory_data.pick_up_slot_data(slot_15)

	gun.reload()
	_check(gun._state == CogitoFirearm.WeaponState.RELOADING
		and gun._mechanics.operation_phase == FirearmMechanicalState.PHASE_RELOAD_MAG_OUT,
		"Test 9b: USP reload with spare usp_mag_15 begins at PHASE_RELOAD_MAG_OUT")

	# Evaluate the live reload dispatcher at both configured animation positions.
	var reload_length := gun.animation_player.current_animation_length
	gun.animation_player.seek(reload_length * gun.reload_mag_in_ratio + 0.001)
	gun._advance_reload_keyframes()
	var saved_at_mag_in := gun._mechanics.to_save_dict()
	_check(gun._mechanics.operation_phase == FirearmMechanicalState.PHASE_RELOAD_CHAMBER_FEED
		and gun._shoot_motion.fire_part_locked and gun._mechanics.bolt_locked_open
		and bool(saved_at_mag_in.get("bolt_locked_open", false)),
		"Test 9c: Slide remains locked open after MagIn before ChamberFeed keyframe")
	gun.animation_player.seek(reload_length * gun.reload_chamber_feed_ratio + 0.001)
	gun._advance_reload_keyframes()
	_check(gun.animation_player.is_playing()
		and not gun._mechanics.bolt_locked_open
		and not gun._shoot_motion.fire_part_locked
		and gun._mechanics.chamber_rounds == 1
		and gun._mechanics.magazine_rounds == 14,
		"Test 9d: ChamberFeed keyframe releases USP slide lock and chambers 1 round (1 chamber + 14 mag) BEFORE reload animation finishes")
	await _settle()

	# Test 10: Tactical reload with 1 round in chamber preserves the chambered round and does not enter ChamberFeed.
	_clear_pockets()
	var spare_12 := (load(USP_MAG_12_PATH) as AttachmentItemPD).duplicate_instance()
	spare_12.loaded_rounds = 0
	spare_12.push_cartridges(load(ACP_AMMO_PATH) as AmmoItemPD, 12)
	var slot_12 := InventorySlotPD.new()
	slot_12.inventory_item = spare_12
	slot_12.quantity = 1
	player.inventory_data.pick_up_slot_data(slot_12)

	# Keep 1 in chamber and 5 in mag so spare_12 (12 rounds) is still an upgrade, or set mag rounds to 5.
	gun._mechanics.magazine_rounds = 5
	gun._commit_mechanics_to_item()
	gun.reload()
	gun.on_anim_mag_out()
	_check(gun._mechanics.chamber_rounds == 1 and gun._mechanics.magazine_rounds == 0,
		"Test 10a: Tactical reload MagOut on USP preserves the 1 chambered cartridge")
	gun.on_anim_mag_in()
	_check(gun._mechanics.operation_phase == FirearmMechanicalState.PHASE_IDLE
		and gun._mechanics.chamber_rounds == 1
		and gun._mechanics.magazine_rounds == 12,
		"Test 10b: Tactical reload MagIn on USP completes directly to PHASE_IDLE (no ChamberFeed) with 1 chamber + 12 mag")
	await _settle()

	# Test 11: Legacy loose-ammo reload path (`_check_slide` parity: no spare magazine items in pockets, only 20 loose .45 ACP rounds).
	_clear_pockets()
	gun._mechanics.reconstruct_from_total(1)
	gun._commit_mechanics_to_item()
	_clear_projectiles()
	gun._fire_cooldown = 0.0
	gun._try_fire()
	_check(gun._mechanics.bolt_locked_open and gun._shoot_motion.fire_part_locked,
		"Test 11a: USP last shot locks slide before legacy loose-ammo reload")

	var loose_acp := InventorySlotPD.new()
	loose_acp.inventory_item = load(ACP_AMMO_PATH)
	loose_acp.quantity = 20
	player.inventory_data.pick_up_slot_data(loose_acp)

	gun.reload()
	var duration := gun.animation_player.current_animation_length
	await get_tree().create_timer(duration + gun.fire_part_return_time + 0.15).timeout
	_check(gun._state == CogitoFirearm.WeaponState.IDLE
		and gun._mechanics.can_fire()
		and not gun._mechanics.bolt_locked_open
		and not gun._shoot_motion.fire_part_locked
		and gun._shoot_motion.fire_part.position.is_equal_approx(gun._shoot_motion.fire_part_rest_position),
		"Test 11b: Legacy loose-ammo reload on USP chambers a round, releases slide lock, and returns slide to rest pose")
	_clear_projectiles()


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
	for frame in 160:
		await get_tree().create_timer(0.05).timeout
		var pic: PlayerInteractionComponent = player.player_interaction_component
		var gun = pic.equipped_wieldable_node
		if not pic.is_changing_wieldables and (not is_instance_valid(gun) or not gun.animation_player.is_playing()):
			return
	_check(false, "Weapon animation completed before timeout")


func _ammo_count(ammo_name: String) -> int:
	var count := 0
	for slot in player.inventory_data.inventory_slots:
		if slot != null and slot.inventory_item != null and slot.inventory_item.name == ammo_name:
			count += slot.quantity
	return count


func _clear_pockets() -> void:
	var inv: CogitoInventory = player.inventory_data
	for i in inv.inventory_slots.size():
		inv.inventory_slots[i] = null
	inv.inventory_updated.emit(inv)


func _check(passed: bool, message: String) -> void:
	_checks += 1
	if not passed:
		_failures.append(message)
		push_error("Firearm F4 check failed: " + message)
