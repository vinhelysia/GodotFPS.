extends "res://Scripts/Range/shooting_range.gd"
## Verification fixture for EFT Firearms Milestones F2 & F3 (Rust GDExtension core):
## - F2: Chamber cartridge identity + LIFO mixed-ammo magazine CartridgeStack + per-round ballistics.
## - F3: Event-driven reload phases (MagOut -> MagIn -> ChamberFeed), mid-phase interruption,
##       strict EFT Magazine Swap, no-mag single-round chamber loading, and persistence/corpse parity.

const PS_AMMO_PATH := "res://Scene/Items/Bullets/76239/7.62x39mm_Item.tres"
const BP_AMMO_PATH := "res://Scene/Items/Bullets/76239/7.62x39mm_BP_Item.tres"
const ACP_AMMO_PATH := "res://Scene/Items/Bullets/45. ACP/45.ACP_Item.tres"
const AK_MAG_PATH := "res://Scene/Items/Attachments/ak_mag_30.tres"
const AK_ITEM_PATH := "res://Scene/Weapons/Firearms/AR/AK47/Ak-47_Wieldable.tres"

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

	_check_rust_cartridge_stack_and_inventory_loading()
	_check_lifo_chamber_feed_and_per_cartridge_ballistics()
	await _check_detach_magazine_and_hand_load_chamber()
	await _check_event_driven_mag_swap_and_interruptions()
	await _check_persistence_world_drop_and_npc_corpse()

	check_result = {
		"passed": _failures.is_empty(),
		"checks": _checks,
		"failures": _failures,
	}
	var status := "PASS" if _failures.is_empty() else "FAIL"
	print("Firearm F2/F3 check: %s %s" % [status, JSON.stringify(check_result)])


func _check_rust_cartridge_stack_and_inventory_loading() -> void:
	var ps_ammo := load(PS_AMMO_PATH) as AmmoItemPD
	var bp_ammo := load(BP_AMMO_PATH) as AmmoItemPD
	var acp_ammo := load(ACP_AMMO_PATH) as AmmoItemPD
	_check(ps_ammo != null and bp_ammo != null, "Both 7.62x39mm PS and BP AmmoItemPD resources load")
	_check(bp_ammo.matches_caliber("7.62x39mm") and not acp_ammo.matches_caliber("7.62x39mm"),
		"AmmoItemPD.matches_caliber accepts same-caliber variants and rejects wrong caliber")

	var mag := (load(AK_MAG_PATH) as AttachmentItemPD).duplicate_instance()
	mag.loaded_rounds = 0
	mag.cartridge_stack = []

	var inv := CogitoInventory.new()
	inv.grid = true
	inv.inventory_size = Vector2i(4, 4)
	inv.inventory_slots.resize(16)
	var mag_slot := InventorySlotPD.new()
	mag_slot.inventory_item = mag
	mag_slot.quantity = 1
	mag_slot.origin_index = 0
	inv.inventory_slots[0] = mag_slot
	inv.add_adjacent_slots(0)

	# Drag 15 PS rounds onto the magazine, then 10 BP rounds, then 1 single BP round.
	var ps_slot := InventorySlotPD.new()
	ps_slot.inventory_item = ps_ammo
	ps_slot.quantity = 15
	var rem_ps := inv.drop_slot_data(ps_slot, 0)
	_check(rem_ps == null and mag.loaded_rounds == 15, "Dragging 15 PS rounds onto empty AK mag loads 15")

	var bp_slot := InventorySlotPD.new()
	bp_slot.inventory_item = bp_ammo
	bp_slot.quantity = 10
	var rem_bp := inv.drop_slot_data(bp_slot, 0)
	_check(rem_bp == null and mag.loaded_rounds == 25, "Dragging 10 BP rounds onto partially loaded AK mag stacks on top (25 total)")

	var single_bp := InventorySlotPD.new()
	single_bp.inventory_item = bp_ammo
	single_bp.quantity = 2
	var rem_single := inv.drop_single_slot_data(single_bp, 0)
	_check(rem_single != null and rem_single.quantity == 1 and mag.loaded_rounds == 26,
		"Single-drop loads 1 BP cartridge onto the top of the magazine stack")

	# Reject wrong caliber (.45 ACP)
	var acp_slot := InventorySlotPD.new()
	acp_slot.inventory_item = acp_ammo
	acp_slot.quantity = 5
	var rem_acp := inv.drop_slot_data(acp_slot, 0)
	_check(rem_acp == acp_slot and rem_acp.quantity == 5 and mag.loaded_rounds == 26,
		"Wrong-caliber ammo stack is rejected by magazine")

	# Verify LIFO indexing: index 0..10 (11 rounds) are BP; index 11..25 (15 rounds) are PS.
	_check(mag.get_bullet_at_position(0) == BP_AMMO_PATH and mag.get_bullet_at_position(10) == BP_AMMO_PATH,
		"Top 11 positions (0..10) of magazine LIFO stack are 7.62x39mm BP")
	_check(mag.get_bullet_at_position(11) == PS_AMMO_PATH and mag.get_bullet_at_position(25) == PS_AMMO_PATH,
		"Bottom 15 positions (11..25) of magazine LIFO stack are 7.62x39mm PS")
	_check(mag.get_bullet_at_position(26) == "", "Out-of-bounds magazine position returns empty string")


func _check_lifo_chamber_feed_and_per_cartridge_ballistics() -> void:
	var pic: PlayerInteractionComponent = player.player_interaction_component
	var gun := pic.equipped_wieldable_node as CogitoFirearm
	var item := pic.equipped_wieldable_item
	_check(gun != null and item != null, "AK-47 is equipped for live chamber/stack verification")
	if gun == null or item == null:
		return

	# Configure weapon with 1 PS round in the chamber and [2 PS bottom, 2 BP top] in the magazine.
	gun._mechanics.reconstruct_from_total(1)
	gun._mechanics.set_magazine_stack_array([
		{"ammo_path": PS_AMMO_PATH, "count": 2},
		{"ammo_path": BP_AMMO_PATH, "count": 2},
	], 30)
	gun._commit_mechanics_to_item()

	_check(gun._mechanics.chamber_rounds == 1 and gun._mechanics.magazine_rounds == 4,
		"Live mechanics holds 1 chambered + 4 magazine rounds")
	_check(gun._mechanics.peek_chamber_ammo_path() == PS_AMMO_PATH,
		"Initial chambered round is 7.62x39mm PS")
	_check(gun._mechanics.get_magazine_bullet_at_position(0) == BP_AMMO_PATH,
		"Top magazine round waiting to feed next is 7.62x39mm BP")

	# Clear existing projectiles and fire Shot 1 (chambered PS round).
	_clear_projectiles()
	gun._fire_cooldown = 0.0
	gun._try_fire()
	var projs_1 := _get_projectiles()
	var base_dmg := item.get_effective_damage()
	var base_vel := float(gun.weapon_data.weaponVelocity)
	_check(projs_1.size() == 1 and is_equal_approx(projs_1[0]._damage, base_dmg * 1.0)
		and is_equal_approx(projs_1[0].flight_velocity.length(), base_vel * 1.0),
		"Shot 1 fires the chambered PS cartridge with standard PS damage and velocity")
	_check(gun._mechanics.peek_chamber_ammo_path() == BP_AMMO_PATH and gun._mechanics.magazine_rounds == 3,
		"Cycling after Shot 1 feeds the top BP cartridge from the magazine into the chamber")

	# Fire Shot 2 (chambered BP round).
	_clear_projectiles()
	gun._fire_cooldown = 0.0
	gun._try_fire()
	var projs_2 := _get_projectiles()
	_check(projs_2.size() == 1 and is_equal_approx(projs_2[0]._damage, base_dmg * 1.25)
		and is_equal_approx(projs_2[0].flight_velocity.length(), base_vel * 1.1)
		and is_equal_approx(float(projs_2[0].get_meta("penetration_power", 0.0)), 47.0),
		"Shot 2 fires the newly chambered BP cartridge with 1.25x damage, 1.1x velocity, and 47 penetration")
	_check(gun._mechanics.peek_chamber_ammo_path() == BP_AMMO_PATH and gun._mechanics.magazine_rounds == 2,
		"Cycling after Shot 2 feeds the second BP cartridge into the chamber")

	# Fire Shot 3 (second BP round -> cycles PS round into chamber).
	_clear_projectiles()
	gun._fire_cooldown = 0.0
	gun._try_fire()
	_check(gun._mechanics.peek_chamber_ammo_path() == PS_AMMO_PATH and gun._mechanics.magazine_rounds == 1,
		"Cycling after Shot 3 transitions back to the bottom PS run in the magazine")
	_clear_projectiles()


func _check_detach_magazine_and_hand_load_chamber() -> void:
	var pic: PlayerInteractionComponent = player.player_interaction_component
	var item := pic.equipped_wieldable_item
	# Unequip weapon so we can detach the magazine in inventory.
	item.use(player)
	await _settle()
	_check(not item.is_being_wielded, "AK-47 holstered before magazine detach")

	var detached_mag := item.detach(AttachmentItemPD.AttachmentSlot.MAGAZINE)
	_check(detached_mag != null and detached_mag.loaded_rounds == 1
		and detached_mag.get_bullet_at_position(0) == PS_AMMO_PATH,
		"Detached magazine carries the remaining 1 PS round and its cartridge stack")
	_check(item.get_magazine() == null and int(item.charge_current) == 1
		and item.get_chamber_ammo_path() == PS_AMMO_PATH,
		"Weapon retains its 1 chambered PS round when the magazine is detached")

	# Re-equip the mag-less AK-47 and fire the single chambered round.
	item.use(player)
	await _settle()
	var gun := pic.equipped_wieldable_node as CogitoFirearm
	_check(gun != null and gun._mechanics.has_no_magazine() and gun._mechanics.can_fire(),
		"Equipped mag-less AK-47 reports has_no_magazine() and can_fire() with 1 chambered round")

	_clear_projectiles()
	gun._fire_cooldown = 0.0
	gun._try_fire()
	_check(gun._mechanics.is_empty() and not gun._mechanics.can_fire(),
		"Firing the chambered round on a mag-less weapon leaves it completely empty")
	_clear_projectiles()

	# Clear pockets, put 5 loose BP rounds in pockets (no magazines), and reload to hand-load 1 BP round into chamber.
	_clear_pockets()
	var bp_slot := InventorySlotPD.new()
	bp_slot.inventory_item = load(BP_AMMO_PATH)
	bp_slot.quantity = 5
	player.inventory_data.pick_up_slot_data(bp_slot)

	gun.reload()
	_check(gun._state == CogitoFirearm.WeaponState.RELOADING
		and gun._mechanics.operation_phase == FirearmMechanicalState.PHASE_CHAMBER_HAND_LOAD,
		"Reloading a mag-less weapon enters PHASE_CHAMBER_HAND_LOAD")
	await _settle()
	_check(gun._state == CogitoFirearm.WeaponState.IDLE
		and gun._mechanics.chamber_rounds == 1
		and gun._mechanics.magazine_rounds == 0
		and gun._mechanics.peek_chamber_ammo_path() == BP_AMMO_PATH
		and _ammo_count("7.62x39mm BP") == 4,
		"Direct chamber hand-load consumes 1 loose BP round and chambers it with no magazine attached")


func _check_event_driven_mag_swap_and_interruptions() -> void:
	var pic: PlayerInteractionComponent = player.player_interaction_component
	var gun := pic.equipped_wieldable_node as CogitoFirearm
	var item := pic.equipped_wieldable_item

	# Seat a 10-round PS magazine onto the weapon first.
	var start_mag := (load(AK_MAG_PATH) as AttachmentItemPD).duplicate_instance()
	start_mag.loaded_rounds = 0
	start_mag.push_cartridges(load(PS_AMMO_PATH) as AmmoItemPD, 10)
	item.seat_magazine_for_reload(start_mag)
	gun._initialize_equipped_mechanics()
	gun._mechanics.chamber_rounds = 1
	gun._mechanics.set_magazine_stack_array(start_mag.get_cartridge_stack(), 30)
	gun._commit_mechanics_to_item()

	# 1. Strict Magazine Swap rejection when no spare magazine is in inventory.
	_clear_pockets()
	var loose_ps := InventorySlotPD.new()
	loose_ps.inventory_item = load(PS_AMMO_PATH)
	loose_ps.quantity = 30
	player.inventory_data.pick_up_slot_data(loose_ps)
	gun.strict_magazine_swap = true
	gun.reload()
	_check(gun._state == CogitoFirearm.WeaponState.IDLE and gun._mechanics.magazine_rounds == 10,
		"Strict EFT Magazine Swap refuses reload when only loose rounds (no spare magazines) are in inventory")

	# 2. Place two spare magazines in pockets: a 12-round mag and a 25-round mixed mag (15 PS + 10 BP).
	var spare_small := (load(AK_MAG_PATH) as AttachmentItemPD).duplicate_instance()
	spare_small.loaded_rounds = 0
	spare_small.push_cartridges(load(PS_AMMO_PATH) as AmmoItemPD, 12)
	var slot_small := InventorySlotPD.new()
	slot_small.inventory_item = spare_small
	slot_small.quantity = 1
	player.inventory_data.pick_up_slot_data(slot_small)

	var spare_best := (load(AK_MAG_PATH) as AttachmentItemPD).duplicate_instance()
	spare_best.loaded_rounds = 0
	spare_best.push_cartridges(load(PS_AMMO_PATH) as AmmoItemPD, 15)
	spare_best.push_cartridges(load(BP_AMMO_PATH) as AmmoItemPD, 10)
	var slot_best := InventorySlotPD.new()
	slot_best.inventory_item = spare_best
	slot_best.quantity = 1
	player.inventory_data.pick_up_slot_data(slot_best)

	# Phase A interruption: start reload, interrupt BEFORE MagOut -> no state change.
	gun.reload()
	_check(gun._state == CogitoFirearm.WeaponState.RELOADING
		and gun._mechanics.operation_phase == FirearmMechanicalState.PHASE_RELOAD_MAG_OUT,
		"Reload with spare magazines in pockets begins at PHASE_RELOAD_MAG_OUT")
	gun.interrupt_reload()
	_check(gun._state == CogitoFirearm.WeaponState.IDLE
		and item.get_magazine() != null
		and gun._mechanics.magazine_rounds == 10
		and gun._mechanics.chamber_rounds == 1
		and _count_mags_with_rounds(25) == 1,
		"Interrupting reload before MagOut leaves seated 10-round mag and spare 25-round mag untouched")

	# Phase B interruption: start reload, commit MagOut, then interrupt BEFORE MagIn!
	gun.reload()
	gun.on_anim_mag_out()
	_check(gun._mechanics.operation_phase == FirearmMechanicalState.PHASE_RELOAD_MAG_IN
		and item.get_magazine() == null
		and gun._mechanics.magazine_rounds == 0
		and gun._mechanics.chamber_rounds == 1,
		"on_anim_mag_out() detaches magazine immediately while keeping 1 round in the chamber")
	gun.interrupt_reload()
	_check(gun._state == CogitoFirearm.WeaponState.IDLE
		and item.get_magazine() == null
		and gun._mechanics.has_no_magazine()
		and gun._mechanics.chamber_rounds == 1
		and gun._mechanics.can_fire()
		and _count_mags_with_rounds(10) == 1
		and _count_mags_with_rounds(25) == 1,
		"Interrupting after MagOut stores old 10-round mag in pockets and leaves weapon mag-less with 1 chambered round")

	# Fire the single chambered round while mag-less so the weapon is now completely empty (0 chamber, no mag).
	_clear_projectiles()
	gun._fire_cooldown = 0.0
	gun._try_fire()
	_check(gun._mechanics.is_empty() and item.get_magazine() == null,
		"Mag-less weapon fires its chambered round and becomes completely empty")
	_clear_projectiles()

	# Phase C interruption: start reload on the mag-less empty weapon, commit MagIn, then interrupt BEFORE ChamberFeed!
	gun.reload()
	_check(gun._state == CogitoFirearm.WeaponState.RELOADING
		and gun._mechanics.operation_phase == FirearmMechanicalState.PHASE_RELOAD_MAG_IN,
		"Reloading a mag-less weapon with spare mag in pockets starts at PHASE_RELOAD_MAG_IN")
	gun.on_anim_mag_in()
	_check(gun._mechanics.operation_phase == FirearmMechanicalState.PHASE_RELOAD_CHAMBER_FEED
		and item.get_magazine() != null
		and gun._mechanics.magazine_rounds == 25
		and gun._mechanics.chamber_rounds == 0,
		"on_anim_mag_in() seats the fullest 25-round spare magazine while chamber is still empty before ChamberFeed")
	gun.interrupt_reload()
	_check(gun._state == CogitoFirearm.WeaponState.IDLE
		and item.get_magazine() != null
		and gun._mechanics.magazine_rounds == 25
		and gun._mechanics.chamber_rounds == 0
		and not gun._mechanics.can_fire()
		and _count_mags_with_rounds(25) == 0,
		"Interrupting after MagIn on empty reload keeps 25-round magazine seated with an empty chamber (cannot fire yet)")

	# Phase D completion: remove remaining spare mags so reload racks the bolt (ChamberFeed) from the seated 25-round mag!
	_remove_all_mags_from_pockets()
	gun.reload()
	_check(gun._state == CogitoFirearm.WeaponState.RELOADING
		and gun._mechanics.operation_phase == FirearmMechanicalState.PHASE_RELOAD_CHAMBER_FEED,
		"Pressing reload with seated 25-round mag and empty chamber enters PHASE_RELOAD_CHAMBER_FEED")
	await _settle()
	_check(gun._state == CogitoFirearm.WeaponState.IDLE
		and gun._mechanics.chamber_rounds == 1
		and gun._mechanics.magazine_rounds == 24
		and gun._mechanics.peek_chamber_ammo_path() == BP_AMMO_PATH
		and gun._mechanics.can_fire(),
		"Completing ChamberFeed feeds top BP cartridge from seated magazine into chamber (1 chamber + 24 mag)")
	gun.strict_magazine_swap = false


func _check_persistence_world_drop_and_npc_corpse() -> void:
	var pic: PlayerInteractionComponent = player.player_interaction_component
	var item := pic.equipped_wieldable_item

	# 1. Snapshot clone & ResourceSaver roundtrip preserve mixed cartridge_stack and chamber identity.
	var cloned := InventorySlotPD.clone_wieldable_item(item)
	var cloned_state := cloned.get_firearm_mechanical_state()
	_check(cloned_state.get("chamber_rounds", 0) == 1
		and cloned.get_chamber_ammo_path() == BP_AMMO_PATH
		and cloned.get_magazine_cartridge_stack().size() == 2,
		"InventorySlotPD.clone_wieldable_item preserves chambered BP round and 2-run mixed magazine stack")

	var temp_path := "user://f2_f3_weapon_roundtrip_%d.tres" % Time.get_ticks_usec()
	var holder := InventorySlotPD.new()
	holder.inventory_item = cloned
	holder.quantity = 1
	var save_err := ResourceSaver.save(holder, temp_path)
	var loaded_holder := ResourceLoader.load(temp_path, "", ResourceLoader.CACHE_MODE_IGNORE) as InventorySlotPD
	DirAccess.remove_absolute(temp_path)
	var loaded_weapon := loaded_holder.inventory_item as WieldableItemPD if loaded_holder != null else null
	_check(save_err == OK and loaded_weapon != null
		and loaded_weapon.get_chamber_ammo_path() == BP_AMMO_PATH
		and loaded_weapon.get_magazine_rounds() == 24
		and loaded_weapon.get_magazine_cartridge_stack().size() == 2,
		"ResourceSaver/ResourceLoader roundtrip preserves exact chambered cartridge and mixed magazine stack")

	# 2. World drop preserves mixed stack.
	var hud := player.get_node(player.player_hud) as CogitoPlayerHudManager
	var ui: Control = hud.inventory_interface
	var drop_slot := InventorySlotPD.new()
	drop_slot.inventory_item = InventorySlotPD.clone_wieldable_item(item)
	drop_slot.quantity = 1
	var orig_pos := player.position
	player.position = Vector3(0, 2.5, 5.0)
	await get_tree().physics_frame
	var dropped: bool = ui._drop_item(drop_slot)
	player.position = orig_pos
	var drop_ok := false
	for node in get_children():
		var pickup := node.get_node_or_null("PickupComponent")
		if pickup != null and pickup.slot_data != null and pickup.slot_data.inventory_item is WieldableItemPD:
			var dropped_w := pickup.slot_data.inventory_item as WieldableItemPD
			if dropped_w.get_magazine_rounds() == 24 and dropped_w.get_chamber_ammo_path() == BP_AMMO_PATH:
				drop_ok = dropped_w.get_magazine_cartridge_stack().size() == 2
				node.queue_free()
	_check(dropped and drop_ok, "World-dropped weapon pickup preserves chambered BP round and mixed magazine stack")

	# 3. Live HostileNPC death -> CorpseContainer handover preserves mixed cartridge stack.
	var npc := (load("res://Scene/Enemies/Scav.tscn") as PackedScene).instantiate() as HostileNPC
	npc.position = Vector3(25, 0, -10)
	add_child(npc)
	npc.bt_player.active = false
	npc.get_node("Perception").set_physics_process(false)
	await get_tree().process_frame
	npc.equipped_wieldable = InventorySlotPD.clone_wieldable_item(item)
	npc.bt_player.blackboard.set_var(&"ammo", 25)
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
				if cw.get_chamber_ammo_path() == BP_AMMO_PATH and cw.get_magazine_cartridge_stack().size() == 2:
					corpse_ok = true
			node.queue_free()
	_check(corpse_ok, "HostileNPC death handover to CorpseContainer preserves chambered BP round and mixed magazine stack")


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


func _check(passed: bool, message: String) -> void:
	_checks += 1
	if not passed:
		_failures.append(message)
		push_error("Firearm F2/F3 check failed: " + message)


func _clear_pockets() -> void:
	var inv: CogitoInventory = player.inventory_data
	for i in inv.inventory_slots.size():
		inv.inventory_slots[i] = null
	inv.inventory_updated.emit(inv)


func _remove_all_mags_from_pockets() -> void:
	var inv: CogitoInventory = player.inventory_data
	var to_remove: Array[InventorySlotPD] = []
	for slot in inv.inventory_slots:
		if slot != null and slot.inventory_item is AttachmentItemPD and not to_remove.has(slot):
			to_remove.append(slot)
	for slot in to_remove:
		inv.remove_slot_data(slot)


func _count_mags_with_rounds(expected_rounds: int) -> int:
	var count := 0
	var seen: Array[InventorySlotPD] = []
	for slot in player.inventory_data.inventory_slots:
		if slot == null or slot.inventory_item == null or seen.has(slot):
			continue
		seen.append(slot)
		var mag := slot.inventory_item as AttachmentItemPD
		if mag != null and mag.attachment_slot == AttachmentItemPD.AttachmentSlot.MAGAZINE and mag.loaded_rounds == expected_rounds:
			count += 1
	return count
