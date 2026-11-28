extends Node3D
## Production HUD layout smoke. No save files, new item types or input actions.
## Run through the editor/MCP; read check_result. Leaves the populated UI open.

var player: CogitoPlayer
var stash: CogitoContainer
var ui: Control
var check_result: Dictionary = {}
var _checks: int = 0
var _failures: Array[String] = []


func _ready() -> void:
	player = load("res://Scene/Player/cogito_player.tscn").instantiate() as CogitoPlayer
	add_child(player)
	player.set_physics_process(false)
	CogitoSceneManager._current_scene_root_node = self
	await get_tree().process_frame
	await get_tree().process_frame
	ui = player.get_node(player.player_hud).inventory_interface
	_seed_gear()
	stash = CogitoContainer.new()
	stash.name = "LayoutStash"
	stash.display_name = "STASH"
	stash.inventory_data = CogitoInventory.new()
	stash.inventory_data.grid = true
	stash.inventory_data.inventory_size = Vector2i(8, 12)
	stash.inventory_data.inventory_slots.resize(96)
	var animator := AnimationPlayer.new()
	animator.name = "AnimationPlayer"
	stash.add_child(animator)
	add_child(stash)
	for index in 10:
		stash.inventory_data.pick_up_slot_data(_slot("res://Scene/Items/Attachments/ak_mag_30.tres"))
	stash.inventory_data.pick_up_slot_data(_slot("res://Scene/Weapons/Firearms/AR/AK47/Ak-47_Wieldable.tres"))
	stash.inventory_data.pick_up_slot_data(_slot("res://Scene/Weapons/Firearms/Bolt-action/M700/M700_Wieldable.tres"))
	stash.inventory_data.pick_up_slot_data(_slot("res://Scene/Items/Gear/Backpack_Field.tres"))
	var rotated_bag := _slot("res://Scene/Items/Gear/Backpack_Field.tres")
	rotated_bag.is_rotated = true
	stash.inventory_data.pick_up_slot_data(rotated_bag)
	var iconless_armor := _slot("res://Scene/Items/Gear/body_armor_placeholder.tres")
	iconless_armor.inventory_item = iconless_armor.inventory_item.duplicate() as InventoryItemPD
	iconless_armor.inventory_item.icon = null
	stash.inventory_data.pick_up_slot_data(iconless_armor)
	player.get_node(player.player_hud).toggle_inventory_interface(stash)
	await get_tree().process_frame
	await get_tree().process_frame
	_check_layout()
	_check_drag_and_rebind()
	await get_tree().process_frame
	_check_tabs_and_close()
	await get_tree().process_frame
	await get_tree().process_frame
	_check_item_rendering()
	await _check_interaction_contracts()
	check_result = {"passed": _failures.is_empty(), "checks": _checks, "failures": _failures}
	print("Inventory layout check: %s %s" % ["PASS" if _failures.is_empty() else "FAIL", JSON.stringify(check_result)])


func _slot(path: String, quantity: int = 1) -> InventorySlotPD:
	var slot := InventorySlotPD.new()
	slot.inventory_item = InventorySlotPD.clone_item_for_snapshot(load(path) as InventoryItemPD)
	slot.quantity = quantity
	return slot


func _seed_gear() -> void:
	var gear_paths := {
		&"earpiece": "res://Scene/Items/Gear/earpiece_placeholder.tres",
		&"helmet": "res://Scene/Items/Gear/helmet_placeholder.tres",
		&"face_cover": "res://Scene/Items/Gear/face_cover_placeholder.tres",
		&"body_armor": "res://Scene/Items/Gear/body_armor_placeholder.tres",
		&"eyewear": "res://Scene/Items/Gear/eyewear_placeholder.tres",
		&"primary_1": "res://Scene/Weapons/Firearms/AR/AK47/Ak-47_Wieldable.tres",
		&"primary_2": "res://Scene/Weapons/Firearms/Bolt-action/M700/M700_Wieldable.tres",
		&"holster": "res://Scene/Weapons/Firearms/Pistol/USP/usp_w.tres",
		&"backpack": "res://Scene/Items/Gear/Backpack_Field.tres",
	}
	for slot_id in gear_paths:
		player.equipment.equip(slot_id, _slot(gear_paths[slot_id]))
	player.inventory_data.pick_up_slot_data(_slot("res://Scene/Items/Consumables/canned_food_item.tres", 3))
	player.inventory_data.pick_up_slot_data(_slot("res://Scene/Items/Consumables/water_bottle_item.tres"))
	var contents: CogitoInventory = player.equipment.get_backpack_contents(player)
	contents.pick_up_slot_data(_slot("res://Scene/Items/Attachments/ak_mag_30.tres"))
	contents.pick_up_slot_data(_slot("res://Scene/Items/Attachments/usp_mag_12.tres"))
	contents.pick_up_slot_data(_slot("res://Scene/Items/Consumables/water_bottle_item.tres", 2))


func _check_layout() -> void:
	var tab: Control = ui.get_node("LayoutMargin/LayoutHBox/CogitoTabMenu/TAB_player_inventory")
	var equipment: Control = tab.get_node("EquipmentScroll")
	var storage: Control = tab.get_node("StorageScroll")
	var loot: ScrollContainer = ui.get_node("LayoutMargin/LayoutHBox/RightColumn")
	var viewport := get_viewport().get_visible_rect()
	_check(equipment.get_global_rect().end.x <= storage.global_position.x, "Equipment is left of storage")
	_check(storage.get_global_rect().end.x <= loot.global_position.x, "Storage is left of external loot")
	for column in [equipment, storage, loot]:
		_check(viewport.encloses(column.get_global_rect()), "Inventory column stays inside the viewport")
		_check(column.get_global_rect().end.y <= ui.get_node("QuickUseHeader").global_position.y,
			"Inventory columns do not cover the quick-use row")
	_check(ui.equipment_slots_ui.size() == 10, "All ten existing equipment slots remain bound")
	_check(ui.backpack_inventory_ui.loaded_inventory_data == player.equipment.get_backpack_contents(player), "Center grid shows the equipped backpack")
	_check(ui.external_inventory_ui.loaded_inventory_data == stash.inventory_data, "Right grid shows the real stash")
	_check(ui.external_inventory_ui.get_global_rect().size.y > loot.size.y, "Tall stash scrolls instead of expanding the columns")
	var clipped_cell: Rect2 = ui.external_inventory_ui.slot_array[95].get_global_rect()
	_check(ui._drag_target(clipped_cell.end - Vector2(4, 4)).is_empty(), "Clipped portion of a loot cell cannot receive a drag")
	_check(ui.get_node("BackButton").is_visible_in_tree(), "Back button is visible while inventory is open")
	_check(ui.no_backpack_hint.visible == false, "Equipped backpack hides the empty-state hint")
	var bag_slots: Array = ui.backpack_inventory_ui.slot_array
	var pocket_slots: Array = ui.inventory_ui.slot_array
	_check(pocket_slots[4].get_node_or_null(pocket_slots[4].focus_neighbor_bottom) == bag_slots[0], "Gamepad focus links pockets to backpack")
	_check(bag_slots[0].get_node_or_null(bag_slots[0].focus_neighbor_top) == pocket_slots[4], "Gamepad focus returns from backpack to pockets")


func _check_drag_and_rebind() -> void:
	var source: InventorySlotPD = player.inventory_data.inventory_slots[0]
	var bag: CogitoInventory = player.equipment.get_backpack_contents(player)
	ui._begin_mouse_drag({"owner": player.inventory_data, "index": 0}, source)
	var preview: int = ui.backpack_inventory_ui.placement_preview.call(15)
	_check(ui.grabbed_slot_node.size == Vector2(48, 48), "Drag preview uses the scene-authored compact cell size")
	ui._commit_mouse_drag({"owner": bag, "index": 15})
	ui.cancel_mouse_drag()
	_check(preview == 0 and bag.inventory_slots[15] == source and source.quantity == 3, "Cross-column drag keeps preview/commit and quantity consistent")
	ui._begin_mouse_drag({"owner": bag, "index": 15}, source)
	ui._finish_mouse_drag(Vector2(1270, 710))
	_check(bag.inventory_slots[15] == source and ui.grabbed_slot_data == null, "Release outside cancels without dropping the item")
	ui.set_external_inventory(stash)
	ui.set_external_inventory(stash)
	_check(stash.inventory_data.inventory_button_press.get_connections().filter(
		func(connection): return connection.callable == ui._external_inventory_button_press).size() == 1,
		"Reopening loot does not duplicate its input handler")
	ui._begin_mouse_drag({"owner": bag, "index": 15}, source)
	ui._commit_mouse_drag({"owner": player.inventory_data, "index": 0})
	ui.cancel_mouse_drag()
	var bag_slot: InventorySlotPD = player.equipment.get_equipped(&"backpack")
	ui._begin_mouse_drag({"owner": player.equipment, "index": &"backpack"}, bag_slot)
	_check(ui.grabbed_slot_node.size == Vector2(96, 144), "Equipment drag uses a 2x3 compact footprint")
	ui.rotate_item()
	_check(ui.grabbed_slot_node.size == Vector2(144, 96), "Rotated equipment drag uses a 3x2 compact footprint")
	ui.cancel_mouse_drag()
	_check(not bag_slot.is_rotated and bag_slot.contents == bag, "Cancelling rotation keeps the original backpack instance unchanged")


func _check_tabs_and_close() -> void:
	ui.cogito_tab_menu.current_tab = 1
	_check(ui.cogito_tab_menu.get_current_tab_control().name == &"TAB_quests", "Tasks tab keeps the existing quest view")
	ui.cogito_tab_menu.current_tab = 2
	_check(ui.cogito_tab_menu.get_current_tab_control().name == &"TAB_stats", "Stats tab keeps the existing attribute view")
	ui.cogito_tab_menu.current_tab = 0
	ui._on_close_pressed()
	_check(not ui.is_inventory_open and not ui.get_node("LayoutMargin/LayoutHBox/RightColumn").visible,
		"Back closes player and loot layout through the HUD")
	player.get_node(player.player_hud).toggle_inventory_interface(stash)
	_check(ui.is_inventory_open, "Inventory and loot reopen normally")
	ui.clear_external_inventory()
	_check(ui.empty_loot_hint.is_visible_in_tree() and not ui.external_inventory_ui.is_visible_in_tree(), "Standalone gear view shows the empty loot state")
	ui.set_external_inventory(stash)
	var bag: InventorySlotPD = player.equipment.unequip(&"backpack")
	_check(ui.no_backpack_hint.is_visible_in_tree() and not ui.backpack_inventory_ui.visible, "Unequipping the backpack shows its empty state")
	player.equipment.equip(&"backpack", bag)
	_check(ui.backpack_inventory_ui.loaded_inventory_data == bag.contents and not ui.no_backpack_hint.visible, "Re-equipping restores the same contents view")


func _check_item_rendering() -> void:
	var saw_rotated_item := false
	var saw_iconless_item := false
	for inventory_ui in [ui.inventory_ui, ui.backpack_inventory_ui, ui.external_inventory_ui]:
		var frames_join := true
		var content_fills_cells := true
		var outlines_match := true
		var empty_grid_kept := true
		var columns: int = inventory_ui.grid_container.columns
		for cell: SlotPanel in inventory_ui.slot_array:
			var frame := cell.get_theme_stylebox("panel") as StyleBoxFlat
			if cell.item_data == null:
				for side in [SIDE_LEFT, SIDE_TOP, SIDE_RIGHT, SIDE_BOTTOM]:
					empty_grid_kept = empty_grid_kept and frame.get_border_width(side) == 1
				continue
			var background := cell.background_panel.get_theme_stylebox("panel") as StyleBoxFlat
			var footprint := Vector2i(cell.item_data.item_size)
			if cell.is_rotated:
				saw_rotated_item = true
				footprint = Vector2i(footprint.y, footprint.x)
			if cell.item_data.icon == null:
				saw_iconless_item = true
			var offset := cell.slot_index - cell.origin_index
			var coords := Vector2i(offset % columns, int(offset / columns))
			var expected_borders := [int(coords.x == 0), int(coords.y == 0),
				int(coords.x == footprint.x - 1), int(coords.y == footprint.y - 1)]
			for side in [SIDE_LEFT, SIDE_TOP, SIDE_RIGHT, SIDE_BOTTOM]:
				frames_join = frames_join and frame.get_border_width(side) == expected_borders[side]
				outlines_match = outlines_match and background.get_border_width(side) == expected_borders[side]
			var content_rect := cell.get_global_rect().grow_individual(-expected_borders[0],
				-expected_borders[1], -expected_borders[2], -expected_borders[3])
			content_fills_cells = content_fills_cells and cell.background_panel.get_global_rect() == content_rect
			content_fills_cells = content_fills_cells and cell.texture_rect.get_global_rect() == content_rect
		_check(frames_join, "%s: occupied cells have no internal grid frames" % inventory_ui.name)
		_check(content_fills_cells, "%s: backgrounds and icon slices meet without inset gaps" % inventory_ui.name)
		_check(outlines_match, "%s: only the item's outer footprint has a border" % inventory_ui.name)
		_check(empty_grid_kept, "%s: empty cells keep their grid borders" % inventory_ui.name)
	_check(saw_rotated_item and saw_iconless_item, "Rendering checks include rotated and iconless multi-cell items")
	var gear_frames_kept := true
	for cell: EquipmentSlotUI in ui.equipment_slots_ui.values():
		var frame := cell.get_theme_stylebox("panel") as StyleBoxFlat
		gear_frames_kept = gear_frames_kept and frame.border_width_left == 1 and frame.border_width_right == 1
	_check(gear_frames_kept, "Equipment frames are unchanged by grid seam suppression")
	_check(player.equipment.get_equipped(&"body_armor").inventory_item.icon != null,
		"Iconless test item does not modify the shared equipment resource")


func _check(condition: bool, description: String) -> void:
	_checks += 1
	if not condition:
		_failures.append(description)


func _check_interaction_contracts() -> void:
	# Use separate stores so these handler checks cannot change layout fixtures.
	var source := CogitoInventory.new()
	source.grid = true
	source.inventory_size = Vector2i(4, 4)
	source.inventory_slots.resize(16)
	source.owner = player
	var target := CogitoInventory.new()
	target.grid = true
	target.inventory_size = Vector2i(4, 4)
	target.inventory_slots.resize(16)
	target.owner = stash
	var original_view: CogitoInventory = ui.inventory_ui.loaded_inventory_data
	ui.inventory_ui.set_inventory_data(source)
	await get_tree().process_frame
	var armor := _slot("res://Scene/Items/Gear/body_armor_placeholder.tres")
	var helmet := _slot("res://Scene/Items/Gear/helmet_placeholder.tres")
	source.drop_slot_data(armor, 0)
	target.drop_slot_data(helmet, 0)
	ui._begin_mouse_drag({"owner": source, "index": 0}, armor)
	ui._commit_mouse_drag({"owner": target, "index": 0})
	ui.cancel_mouse_drag()
	ui._begin_mouse_drag({"owner": target, "index": 0}, armor)
	ui._commit_mouse_drag({"owner": source, "index": 0})
	ui.cancel_mouse_drag()
	_check(source.get_slot_data(0) == armor and target.get_slot_data(0) == helmet, "UI cross-owner inverse swap preserves slot identity")
	await get_tree().process_frame
	var valid_release_position: Vector2 = ui.inventory_ui.slot_array[8].get_global_rect().get_center()
	ui._begin_mouse_drag({"owner": source, "index": 0}, armor)
	ui._finish_mouse_drag(valid_release_position)
	_check(source.get_slot_data(8) == armor, "Valid native release target commits unchanged source")
	ui._begin_mouse_drag({"owner": source, "index": 8}, armor)
	ui._commit_mouse_drag({"owner": source, "index": 0})
	ui.cancel_mouse_drag()
	ui._begin_mouse_drag({"owner": source, "index": 0}, armor)
	armor.quantity += 1
	ui._finish_mouse_drag(valid_release_position)
	_check(ui.grabbed_slot_data == null and source.get_slot_data(0) == armor, "Changed live source cancels deferred mouse release")
	armor.quantity -= 1
	ui._begin_mouse_drag({"owner": source, "index": 0}, armor)
	ui._notification(NOTIFICATION_WM_WINDOW_FOCUS_OUT)
	_check(ui.grabbed_slot_data == null and source.get_slot_data(0) == armor, "Window focus loss cancels drag without moving source")
	var source_item := armor.inventory_item
	armor.inventory_item = source_item.duplicate(false)
	armor.inventory_item.is_droppable = true
	armor.inventory_item.drop_scene = "res://Scene/Range/range_target.tscn"
	ui.on_inventory_button_press(source, 0, "inventory_drop_item", ui.inventory_ui)
	_check(source.get_slot_data(0) == armor and ui.grabbed_slot_data == null, "Failed world spawn leaves grid source intact")
	armor.inventory_item = source_item
	var external := CogitoEquipment.new()
	var external_weapon := _slot("res://Scene/Weapons/Firearms/AR/AK47/Ak-47_Wieldable.tres")
	external.equip(&"primary_1", external_weapon)
	ui._on_equipment_slot_pressed(external, &"primary_1", "inventory_use_item")
	_check(external.get_equipped(&"primary_1") == external_weapon and not external_weapon.inventory_item.is_being_wielded, "External equipment rejects player-only use")
	ui._on_equipment_slot_pressed(external, &"primary_1", "inventory_move_item")
	_check(ui.grabbed_slot_data == external_weapon and external.get_equipped(&"primary_1") == null, "External equipment cursor pickup allowed")
	ui._on_equipment_slot_pressed(external, &"primary_1", "inventory_move_item")
	_check(ui.grabbed_slot_data == null and external.get_equipped(&"primary_1") == external_weapon, "External equipment cursor placement allowed")
	var failing_weapon := external_weapon.inventory_item.duplicate(false) as WieldableItemPD
	failing_weapon.drop_scene = "res://Scene/Range/range_target.tscn"
	var original_holster: InventorySlotPD = player.equipment.unequip(&"holster")
	var original_primary: InventorySlotPD = player.equipment.unequip(&"primary_1")
	var failing_slot := InventorySlotPD.new()
	failing_slot.inventory_item = failing_weapon
	failing_slot.quantity = 1
	player.equipment.equip(&"primary_1", failing_slot)
	ui._on_equipment_slot_pressed(player.equipment, &"primary_1", "inventory_drop_item")
	_check(player.equipment.get_equipped(&"primary_1") == failing_slot, "Failed world spawn leaves equipment source intact")
	player.equipment.unequip(&"primary_1")
	player.equipment.equip(&"primary_1", original_primary)
	if original_holster != null:
		player.equipment.equip(&"holster", original_holster)
	ui.on_inventory_button_press(source, 0, "inventory_assign_item", ui.inventory_ui)
	await get_tree().process_frame
	_check(ui.grabbed_slot_data == armor and ui.quick_slots.quickslot_containers[0].has_focus(), "Gamepad assignment takes cursor and focuses quickslots")
	ui.on_inventory_button_press(source, 0, "inventory_assign_item", ui.inventory_ui)
	_check(ui.grabbed_slot_data == null, "Gamepad assignment cancel returns cursor item")
	ui.inventory_ui.set_inventory_data(original_view)
