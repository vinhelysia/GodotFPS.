extends "res://Scripts/Range/parts_pilot.gd"
var check_result: Dictionary = {}
var _checks := 0
var _failures: Array[String] = []

func _ready() -> void:
	await super._ready()
	player.set_physics_process(false)
	await get_tree().physics_frame
	await get_tree().physics_frame
	_check(pilot_item.parts_allow_fire(), "Default pilot includes test interlock")
	_check(pilot_item.try_attach(null) == null, "Pilot attach remains null-safe")
	_check((load(PILOT) as WieldableItemPD).attachments[1] is String, "Authored pilot remains immutable path data")
	var rail := (load(RAIL) as AttachmentItemPD).duplicate_instance()
	var optic := (load(OPTIC) as AttachmentItemPD).duplicate_instance()
	_check(not rail.fits(load("res://Scene/Weapons/Firearms/AR/AK47/Ak-47_Wieldable.tres")), "Compound rail cannot flatten into non-pilot weapon")
	_check(pilot_item.attach_part("mount", rail) == null, "Mount installs")
	_check(pilot_item.attach_part("mount/optic", optic) == null, "Child optic installs")
	_check(pilot_item.get_attachment_item(0) == optic, "ADS optic lookup resolves descendant")
	_check(pilot_item.detach(0) == null and pilot_item.get_part("mount/optic") == optic, "Legacy root optic detach cannot remove child")
	_check(is_equal_approx(pilot_item.attachment_multiplier(&"ads_time_multiplier"), 1.15), "Descendant stats counted once")
	var other := InventorySlotPD.clone_wieldable_item(load(PILOT))
	_check(other.attach_part("mount", rail) == rail, "Duplicate ownership rejected")
	_check(pilot_item.attach_part("mount/optic", rail) == rail, "Wrong type and cycle rejected")
	_check(pilot_item.attach_part("unknown", optic) == optic, "Unknown address rejected")
	var incompatible := load("res://Scene/Items/Attachments/red_dot_item.tres") as AttachmentItemPD
	_check(pilot_item.attach_part("mount/optic", incompatible) == incompatible, "Optic filter rejects unsupported part")
	var encoded := pilot_item.get_attachments()
	var snapshot := InventorySlotPD.clone_wieldable_item(pilot_item)
	_check(snapshot.get_part("mount/optic") != optic and snapshot.get_part("mount/optic").get_source_path() == OPTIC, "Snapshot owns independent subtree")
	var invalid := encoded.duplicate(true)
	invalid.slots.mount.children[&"bad_slot"] = invalid.slots.mount
	pilot_item.set_attachments(invalid)
	_check(pilot_item.get_part("mount/optic") == optic, "Invalid/cyclic restore rejected atomically")
	var mount_before := pilot_item.get_part("mount")
	var detached := pilot_item.detach_part("mount")
	_check(detached == mount_before and detached.child_parts[&"optic"] == optic, "Detach preserves subtree identity")
	_check(pilot_item.parts_allow_fire(), "Optional missing mount/optic does not block fire")
	_check(pilot_item.try_attach(detached) == null and pilot_item.get_part("mount/optic") == optic, "Quick-detach rollback keeps subtree")
	var replacement := (load(RAIL) as AttachmentItemPD).duplicate_instance()
	_check(pilot_item.attach_part("mount", replacement) == rail and rail.child_parts[&"optic"] == optic, "Replace returns old subtree intact")
	pilot_item.attach_part("mount", rail)
	var test_part := pilot_item.detach_part("muzzle")
	_check(not pilot_item.parts_allow_fire() and pilot_item.missing_required_parts().size() == 1, "Required test interlock reports missing part")
	pilot_item.try_attach(test_part)
	_check(pilot_item.parts_allow_fire(), "Required part reattach restores validity")
	var holder := InventorySlotPD.new()
	holder.inventory_item = pilot_item
	var error := ResourceSaver.save(holder, "user://parts_pilot_check.tres")
	var restored := ResourceLoader.load("user://parts_pilot_check.tres", "", ResourceLoader.CACHE_MODE_IGNORE) as InventorySlotPD
	_check(error == OK and (restored.inventory_item as WieldableItemPD).get_part("mount/optic").get_source_path() == OPTIC, "Native save/load preserves subtree")
	var restored_weapon := restored.inventory_item as WieldableItemPD
	other.attach_part("mount", (load(RAIL) as AttachmentItemPD).duplicate_instance())
	_check(other.can_attach_part("mount/optic", (load(OPTIC) as AttachmentItemPD).duplicate_instance()), "Duplicate-owner test destination is valid")
	var restored_optic := restored_weapon.get_part("mount/optic")
	_check(other.attach_part("mount/optic", restored_optic) == restored_optic, "Loaded child ownership rebind rejects duplicate install")
	DirAccess.remove_absolute("user://parts_pilot_check.tres")
	var cycle := (load(RAIL) as AttachmentItemPD).duplicate_instance()
	cycle.child_parts[&"optic"] = cycle
	_check(cycle.duplicate_instance() == null, "Malformed runtime cyclic clone rejected")
	cycle.child_parts.clear()
	await _check_ui_and_fire()
	check_result = {"checks": _checks, "passed": _failures.is_empty(), "failures": _failures}
	print("Parts pilot check: " + JSON.stringify(check_result))

func _check_ui_and_fire() -> void:
	var hud := player.get_node(player.player_hud) as CogitoPlayerHudManager
	var ui: Control = hud.inventory_interface
	ui.open_inventory()
	ui._mod_weapon_in_slot(player.equipment.get_equipped(&"primary_1"))
	var panel: AttachmentPanel = ui.attachment_panel
	_check(panel._slots.has(&"mount/optic"), "Real modding panel exposes child slot")
	ui._on_equipment_slot_pressed(panel._equipment, &"mount", "inventory_move_item")
	_check(ui.grabbed_slot_data != null and ui.grabbed_slot_data.inventory_item.child_parts.has(&"optic"), "UI detach carries optic subtree on cursor")
	_check(not panel._slots.has(&"mount/optic"), "UI removes child slot when mount detached")
	ui._on_equipment_slot_pressed(panel._equipment, &"mount", "inventory_move_item")
	_check(ui.grabbed_slot_data == null and panel._slots.has(&"mount/optic"), "UI reattach rebuilds child slot")
	_check(panel._slots[&"mount/optic"].equipment_slot_clicked.is_connected(ui._on_equipment_slot_pressed), "Dynamic child slot connected to real inventory handler")
	ui._on_equipment_slot_pressed(panel._equipment, &"mount/optic", "inventory_move_item")
	_check(ui.grabbed_slot_data != null and pilot_item.get_part("mount/optic") == null, "UI child detach is address-aware")
	ui._on_equipment_slot_pressed(panel._equipment, &"mount/optic", "inventory_move_item")
	_check(ui.grabbed_slot_data == null and pilot_item.get_part("mount/optic") != null, "UI child reattach succeeds")
	# Full-inventory quick-detach must roll back using the real inventory owner.
	var inventory: CogitoInventory = player.inventory_data
	var original_slots := inventory.inventory_slots.duplicate()
	for slot in original_slots:
		if slot != null:
			inventory.remove_slot_data(slot)
	for index in inventory.inventory_slots.size():
		var filler := InventorySlotPD.new()
		filler.inventory_item = load("res://Scene/Items/Attachments/red_dot_item.tres")
		filler.quantity = 1
		inventory.inventory_slots[index] = filler
	var keep_muzzle := pilot_item.detach_part("muzzle")
	var keep_mag := pilot_item.detach_part("magazine")
	var mount_before := pilot_item.get_part("mount")
	ui._detach_from_weapon_slot(player.equipment.get_equipped(&"primary_1"))
	_check(pilot_item.get_part("mount") == mount_before and mount_before.child_parts.has(&"optic"), "Full-inventory quick detach rolls back entire subtree")
	pilot_item.try_attach(keep_muzzle)
	pilot_item.try_attach(keep_mag)
	inventory.inventory_slots = original_slots
	inventory.inventory_updated.emit(inventory)
	panel.close()
	ui.close_inventory()
	var interlock := pilot_item.detach_part("muzzle")
	pilot_item.use(player)
	await _settle()
	var pic: PlayerInteractionComponent = player.player_interaction_component
	var before := pilot_item.charge_current
	pic.attempt_action_primary(false)
	await get_tree().create_timer(0.2).timeout
	pic.attempt_action_primary(true)
	_check(pilot_item.charge_current == before, "Player incomplete pilot does not consume ammunition")
	var data := load("res://Scene/Weapons/Firearms/AR/AK47/AK47.tres") as Weapon_Resource
	data.fire({"item_ref": pilot_item})
	_check(not pilot_item.parts_allow_fire(), "Shared firearm dispatch rejects incomplete pilot before context use")
	pilot_item.use(player)
	await _settle()
	pilot_item.try_attach(interlock)
	pilot_item.use(player)
	await _settle()
	var gun: Node = pic.equipped_wieldable_node as CogitoFirearm
	var mounted := 0
	for node in gun.find_children("*", "", true, false):
		if node.is_in_group(&"attachment_visual"):
			mounted += 1
	_check(mounted == 1 and gun._ads._get_scope_controller() != null
		and gun._ads._get_scope_controller().get_parent() == gun.get_node("%Optic_Mount"),
		"Nested optic visible once on its socket with ScopeController discovery")
	pic.attempt_action_primary(false)
	await get_tree().create_timer(0.2).timeout
	pic.attempt_action_primary(true)
	_check(pilot_item.charge_current < before, "Complete pilot fires actual player weapon")
	pilot_item.use(player)
	await _settle()
	_check(pic.equipped_wieldable_node == null, "Unequip cleans live weapon and mounted optic")
	var npc := (load("res://Scene/Enemies/Scav.tscn") as PackedScene).instantiate() as HostileNPC
	npc.position = Vector3(30, 0, 10)
	add_child(npc)
	npc.bt_player.active = false
	npc.get_node("Perception").set_physics_process(false)
	await get_tree().process_frame
	npc.equipped_wieldable = InventorySlotPD.clone_wieldable_item(pilot_item)
	npc.equipped_wieldable.detach_part("muzzle")
	var shoot := load("res://Scripts/Enemies/BT/Tasks/bt_shoot.gd").new() as BTAction
	_check(not shoot._shoot(npc, player, npc.position + Vector3.UP, 10), "Production NPC shot rejects incomplete pilot")
	var npc_slot := InventorySlotPD.new()
	npc_slot.inventory_item = npc.equipped_wieldable
	npc_slot.quantity = 1
	npc.equipment.equip(&"primary_1", npc_slot)
	var npc_optic := npc.equipped_wieldable.get_part("mount/optic")
	npc.get_node("CogitoHealthAttribute").subtract(10000)
	await get_tree().process_frame
	await get_tree().process_frame
	var corpse_found := false
	for node in get_tree().get_nodes_in_group(&"Persist"):
		if node is CorpseContainer:
			var slot: InventorySlotPD = node.equipment.get_equipped(&"primary_1")
			if slot != null and slot.inventory_item is WieldableItemPD and not slot.inventory_item.part_slots.is_empty():
				corpse_found = slot.inventory_item.get_part("mount/optic") == npc_optic
	_check(corpse_found and not is_instance_valid(npc), "Production death preserves exact optic subtree on corpse")
	var drop_slot := InventorySlotPD.new()
	drop_slot.inventory_item = InventorySlotPD.clone_wieldable_item(pilot_item)
	drop_slot.quantity = 1
	player.position = Vector3(0, 0.82, 0)
	await get_tree().physics_frame
	var dropped: bool = ui._drop_item(drop_slot)
	_check(dropped, "Production UI world drop succeeds")
	var drop_preserved := false
	for node in get_children():
		var pickup := node.get_node_or_null("PickupComponent")
		if pickup != null and pickup.slot_data != null:
			var item: WieldableItemPD = pickup.slot_data.inventory_item as WieldableItemPD
			if item != null and not item.part_slots.is_empty():
				drop_preserved = item.get_part("mount/optic") != null and item.get_part("mount/optic").get_source_path() == OPTIC
				node.queue_free()
	_check(drop_preserved, "World drop carries versioned pilot subtree")

func _settle() -> void:
	for frame in 160:
		await get_tree().create_timer(0.05).timeout
		var pic: PlayerInteractionComponent = player.player_interaction_component
		var gun: Node = pic.equipped_wieldable_node
		if not pic.is_changing_wieldables and (gun == null or not gun.animation_player.is_playing()):
			return
	_check(false, "Weapon animation timeout")

func _check(condition: bool, label: String) -> void:
	_checks += 1
	if not condition:
		_failures.append(label)
		push_error("Parts pilot: " + label)
