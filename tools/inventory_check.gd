extends Node3D
## Inventory regression fixture. Run res://tools/inventory_check.tscn through the
## editor / Godot MCP and read the report; it never quits the editor.
##
## Entry point:
##   res://tools/inventory_check.tscn
## Report:
##   `check_result` and `get_check_result()` -> {
##       "passed": bool, "checks": int, "skipped": Array[String], "failures": Array[String]
##   }
##
## This is a data-only fixture: it never builds the inventory UI rig. InventoryMove
## and clone_for_snapshot are REQUIRED here: when they are missing the report
## records a failure, never a skip, so this gate cannot false-PASS.

const BACKPACK_PATH := "res://Scene/Items/Gear/Backpack_Field.tres"
const BACKPACK_PICKUP_PATH := "res://Scene/Items/Pickups/pickup_backpack.tscn"
const CANNED_FOOD_ITEM_PATH := "res://Scene/Items/Consumables/canned_food_item.tres"
const CANNED_FOOD_PICKUP_PATH := "res://Scene/Items/Consumables/pickup_canned_food.tscn"
const WATER_BOTTLE_ITEM_PATH := "res://Scene/Items/Consumables/water_bottle_item.tres"
const BODY_ARMOR_PATH := "res://Scene/Items/Gear/body_armor_placeholder.tres"
const HELMET_PATH := "res://Scene/Items/Gear/helmet_placeholder.tres"
const AK_WIELDABLE_PATH := "res://Scene/Weapons/Firearms/AR/AK47/Ak-47_Wieldable.tres"
const AK_MAG_PATH := "res://Scene/Items/Attachments/ak_mag_30.tres"
const RED_DOT_PATH := "res://Scene/Items/Attachments/red_dot_item.tres"
const CORPSE_SCENE_PATH := "res://Scene/Enemies/CorpseContainer.tscn"

const RaidSaveSnapshot := preload("res://Scripts/Raid/raid_save_snapshot.gd")

class FakePlayerHost:
	extends Node
	var inventory_data: CogitoInventory
	var equipment: CogitoEquipment

var check_result: Dictionary = {}
var _checks: int = 0
var _failures: Array[String] = []
var _skipped: Array[String] = []
var _temp_files: Array[String] = []
var _move_invoker: Object = null


func get_check_result() -> Dictionary:
	return check_result


func _ready() -> void:
	_check_backpack_resource()
	_check_backpack_pickup_scene()
	_check_slot_contents_are_per_instance()
	_check_container_rules()
	_check_existing_grid_fit_rules()
	_check_move_contract()
	_check_self_overlap_and_preview()
	_check_move_merge_atomicity()
	_check_move_guards()
	_check_merge_and_signals()
	_check_equipment_changed_signal()
	_check_pickup_partial_remainder()
	_check_pocket_backpack_overflow()
	_check_partial_backpack_overflow()
	_check_container_quantity_guard()
	_check_equip_unequip_keeps_contents()
	_check_snapshot_clone()
	_check_snapshot_cycle()
	_check_resource_roundtrip()
	_check_raid_snapshot()
	_check_corpse_container_structure()
	_cleanup_temp_files()

	check_result = {
		"passed": _failures.is_empty(),
		"checks": _checks,
		"skipped": _skipped,
		"failures": _failures,
	}
	var status := "PASS" if _failures.is_empty() else "FAIL"
	print("Inventory check: %s %s" % [status, JSON.stringify(check_result)])


#region Backpack definition

func _check_backpack_resource() -> void:
	var backpack := load(BACKPACK_PATH) as GearItemPD
	_check(backpack != null, "Backpack definition loads as GearItemPD")
	if backpack == null:
		return
	_check(backpack.gear_slot == GearItemPD.GearSlot.BACKPACK, "Backpack uses the BACKPACK gear slot")
	_check(backpack.container_size == Vector2i(4, 4), "Backpack declares a 4x4 contents grid")
	_check(backpack.item_size == Vector2(2, 3), "Backpack outer footprint is 2x3 for rotation checks")
	_check(not backpack.is_stackable, "Backpack is a non-stackable container")
	_check(backpack.icon != null, "Backpack reuses an existing placeholder icon")
	_check(backpack.drop_scene == BACKPACK_PICKUP_PATH, "Backpack points at its existing pickup scene")


func _check_backpack_pickup_scene() -> void:
	var scene := load(BACKPACK_PICKUP_PATH) as PackedScene
	_check(scene != null, "Backpack pickup scene exists")
	if scene == null:
		return
	var pickup := scene.instantiate()
	var component := pickup.get_node_or_null("PickupComponent") as PickupComponent
	_check(component != null and component.slot_data != null, "Backpack pickup has slot_data")
	var item: GearItemPD = null
	if component != null and component.slot_data != null:
		item = component.slot_data.inventory_item as GearItemPD
	_check(item != null and item.gear_slot == GearItemPD.GearSlot.BACKPACK, "Backpack pickup carries the backpack item")
	_check(pickup.find_children("*", "MeshInstance3D", true, false).size() == 1, "Pickup reuses native placeholder geometry")
	_check(pickup.find_children("*", "CollisionShape3D", true, false).size() == 1, "Pickup keeps a native placeholder collision shape")
	pickup.free()

#endregion


#region Per-instance contents and container rules

func _check_slot_contents_are_per_instance() -> void:
	var template := load(BACKPACK_PATH) as GearItemPD
	if template == null:
		return
	var first := _slot(template)
	var second := _slot(template)
	var first_contents := first.ensure_contents()
	var second_contents := second.ensure_contents()
	_check(first_contents != null and second_contents != null, "ensure_contents creates a grid")
	_check(first_contents != second_contents, "Two backpack slots do not share contents")
	_check(first_contents.inventory_size == template.container_size, "Contents grid matches container_size")
	_check(first_contents.is_container_contents, "Contents grid refuses other containers")
	first_contents.pick_up_slot_data(_slot(_item(CANNED_FOOD_ITEM_PATH), 1))
	_check(_count_items(first_contents) == 1, "First backpack stores its own item")
	_check(_count_items(second_contents) == 0, "Second backpack stays empty")

	# The authored .tres is shared; only the slot's contents are per instance.
	var template_bag_a := _slot(template)
	var template_bag_b := _slot(template)
	_check(template_bag_a.inventory_item == template_bag_b.inventory_item, "Template item resource is shared by default")
	_check(template_bag_a.ensure_contents() != template_bag_b.ensure_contents(), "Contents are still per slot")


func _check_container_rules() -> void:
	var template := load(BACKPACK_PATH) as GearItemPD
	if template == null:
		return
	var bag := _slot(template)
	var contents := bag.ensure_contents()
	_check(not template.is_stackable, "Container items do not stack")
	_check(not bag.can_fully_merge_with(_slot(template)), "Container slots refuse stack merging")

	var other_bag := _slot(template)
	_check(not contents.pick_up_slot_data(other_bag), "A bag refuses another bag inside it")
	_check(other_bag.quantity == 1, "Refused bag keeps its quantity")
	_check(_count_items(contents) == 0, "Refused bag did not enter contents")

	var self_bag := _slot(template)
	var self_contents := self_bag.ensure_contents()
	_check(not self_contents.pick_up_slot_data(self_bag), "A bag refuses itself inside its own contents")

	var stash := _inventory(6, 6)
	var filled_bag := _slot(template)
	var filled_contents := filled_bag.ensure_contents()
	filled_contents.pick_up_slot_data(_slot(_item(CANNED_FOOD_ITEM_PATH), 2))
	_check(stash.pick_up_slot_data(filled_bag), "A filled bag fits into a normal stash")
	var stored_bag := _find_unique_slot(stash, template.name)
	_check(stored_bag != null, "Stash stores the bag slot")
	_check(stored_bag != null and stored_bag.contents != null and _count_items(stored_bag.contents) == 2, "Stored bag keeps its contents")

#endregion


#region Existing grid fit rules

func _check_existing_grid_fit_rules() -> void:
	var water := _item(WATER_BOTTLE_ITEM_PATH)
	var backpack := load(BACKPACK_PATH) as GearItemPD
	if water == null or backpack == null:
		return
	var inventory := _inventory(4, 4)
	var water_slot := _slot(water)
	_check(inventory.is_enough_space(water_slot, 3, true), "1x2 item fits at the right edge")
	water_slot.is_rotated = true
	_check(not inventory.is_enough_space(water_slot, 3, true), "Rotated 2x1 item would wrap to the next row")

	var bag_slot := _slot(backpack)
	_check(inventory.is_enough_space(bag_slot, 6, true), "2x3 bag fits in the lower right area")
	_check(not inventory.is_enough_space(bag_slot, 10, true), "Bag bottom bound is rejected")
	_check(not inventory.is_enough_space(bag_slot, 3, true), "Bag right bound is rejected")

	var blocker := _slot(_item(CANNED_FOOD_ITEM_PATH))
	_place(inventory, blocker, 5)
	_check(not inventory.is_enough_space(bag_slot, 4, true), "Occupied cell blocks pickup placement")

#endregion


#region InventoryMove contract

func _check_move_contract() -> void:
	var move_script := _find_inventory_move_script()
	if move_script == null:
		_check(false, "InventoryMove script/class exists")
		return
	if not _script_has_method(move_script, "can_move") or not _script_has_method(move_script, "move"):
		_check(false, "InventoryMove exposes can_move() and move()")
		return
	# The current contract is a static helper. Call it on the script resource;
	# fall back to an instance if a future version turns the methods instance-bound.
	if _script_method_is_static(move_script, "can_move") and _script_method_is_static(move_script, "move"):
		_move_invoker = move_script
	else:
		_move_invoker = move_script.new()
	if _move_invoker == null:
		_check(false, "InventoryMove can be invoked for move checks")
		return

	var backpack := load(BACKPACK_PATH) as GearItemPD
	if backpack == null:
		return

	var bag := _slot(backpack)
	var inventory := _inventory(4, 4)
	_place(inventory, bag, 0)
	_check(not _can_move(inventory, 0, inventory, -1, bag), "Negative target index is rejected")
	_check(not _can_move(inventory, 0, inventory, 20, bag), "Out-of-bounds target index is rejected")
	_check(not _can_move(inventory, 0, inventory, 3, bag), "Overlapping target that wraps a row is rejected")
	_check(_can_move(inventory, 0, inventory, 6, bag), "Clear legal target is accepted")

	var rotated_inventory := _inventory(5, 5)
	var rotated_bag := _slot(backpack)
	_place(rotated_inventory, rotated_bag, 0)
	# Two separate stacks only the rotated footprint touches: a resize cannot swap
	# both back into the source, so the rotated move must be rejected.
	_place(rotated_inventory, _slot(_item(CANNED_FOOD_ITEM_PATH)), 9)
	_place(rotated_inventory, _slot(_item(CANNED_FOOD_ITEM_PATH)), 14)
	_check(_can_move(rotated_inventory, 0, rotated_inventory, 7, rotated_bag, false), "Unrotated move fits")
	_check(not _can_move(rotated_inventory, 0, rotated_inventory, 7, rotated_bag, true), "Rotation collides with two separate items")

	var swap_inventory := _inventory(4, 4)
	var armor := _slot(_item(BODY_ARMOR_PATH))
	var helmet := _slot(_item(HELMET_PATH))
	_place(swap_inventory, armor, 0)
	_place(swap_inventory, helmet, 10)
	var swap_before := _fingerprint(swap_inventory)
	_check(_can_move(swap_inventory, 0, swap_inventory, 10, armor), "Valid 2x2 swap is accepted")
	_check(_move(swap_inventory, 0, swap_inventory, 10, armor), "Valid swap move returns true")
	_check(swap_inventory.inventory_slots[10] == armor and swap_inventory.inventory_slots[11] == armor, "Moved item owns all target cells")
	_check(swap_inventory.inventory_slots[0] == helmet and swap_inventory.inventory_slots[1] == helmet, "Displaced item owns all source cells")
	_check(_move(swap_inventory, 10, swap_inventory, 0, armor), "Inverse swap move returns true")
	_check(_fingerprint(swap_inventory) == swap_before, "Inverse swap restores the original grid")

	var rejected_inventory := _inventory(4, 4)
	var rejected_bag := _slot(backpack)
	_place(rejected_inventory, rejected_bag, 0)
	# Two different stacks under the target footprint: not a valid single-item swap.
	_place(rejected_inventory, _slot(_item(CANNED_FOOD_ITEM_PATH)), 10)
	_place(rejected_inventory, _slot(_item(CANNED_FOOD_ITEM_PATH)), 14)
	var rejected_before := _fingerprint(rejected_inventory)
	_check(not _can_move(rejected_inventory, 0, rejected_inventory, 6, rejected_bag), "Move overlapping two blockers is rejected")
	_check(not _move(rejected_inventory, 0, rejected_inventory, 6, rejected_bag), "Rejected move returns false")
	_check(_fingerprint(rejected_inventory) == rejected_before, "Rejected move leaves grid and aliases unchanged")

	var signal_inventory := _inventory(4, 4)
	var signal_bag := _slot(backpack)
	_place(signal_inventory, signal_bag, 0)
	var observed := {"grid": ""}
	var handler := func(data: CogitoInventory) -> void:
		observed["grid"] = _fingerprint(data)
	signal_inventory.inventory_updated.connect(handler)
	_check(_move(signal_inventory, 0, signal_inventory, 6, signal_bag), "Move used for signal observation succeeds")
	signal_inventory.inventory_updated.disconnect(handler)
	_check(observed["grid"] == _fingerprint(signal_inventory), "inventory_updated observes the final moved grid")

#endregion


#region Stack merge and signals

func _check_self_overlap_and_preview() -> void:
	if _move_invoker == null:
		return
	var inventory := _inventory(4, 4)
	var bag := _slot(_item(BACKPACK_PATH))
	_place(inventory, bag, 0)
	_check(_can_move(inventory, 0, inventory, 1, bag), "Move accepts overlap with its own source cells")
	_check(_move(inventory, 0, inventory, 1, bag), "Self-overlapping move commits")
	_check(bag.origin_index == 1 and inventory.inventory_slots[0] == null and inventory.inventory_slots[10] == bag,
		"Self-overlapping move clears only the old footprint")
	_check(_can_move(inventory, 1, inventory, 1, bag, true), "Rotation in place is not rejected as a no-op")
	_check(_move(inventory, 1, inventory, 1, bag, true), "Rotation in place commits")
	_check(bag.is_rotated and inventory.inventory_slots[7] == bag and inventory.inventory_slots[9] == null,
		"Rotation in place replaces the old footprint")

	# Exercise the actual bound preview callback without constructing the HUD.
	var interface := Control.new()
	interface.set_script(load("res://Scripts/UI/Inventory/inventory_interface.gd"))
	var view := PanelContainer.new()
	view.set_script(load("res://Scripts/UI/Inventory/InventoryUI.gd"))
	view.set("loaded_inventory_data", inventory)
	interface.set("_mouse_drag_source", {"owner": inventory, "index": 1})
	interface.set("_mouse_drag_slot", bag)
	interface.set("grabbed_slot_data", bag.duplicate(false))
	var verdict := Callable(interface, "_drag_preview_verdict").bind(view)
	_check(verdict.call(0) == 0, "Bound mouse preview accepts the same legal self-overlap as commit")
	_check(verdict.call(3) == -1, "Bound mouse preview rejects a footprint crossing the right bound")
	view.free()
	interface.free()


func _check_move_merge_atomicity() -> void:
	if _move_invoker == null:
		return
	var inventory := _inventory(2, 1)
	var source := _slot(_item(CANNED_FOOD_ITEM_PATH), 2)
	var target := _slot(_item(CANNED_FOOD_ITEM_PATH), 2)
	_place(inventory, source, 0)
	_place(inventory, target, 1)
	var observed := {"stack": false, "inventory": false}
	var on_stack := func() -> void:
		observed["stack"] = inventory.inventory_slots[0] == null and target.quantity == 4
	var on_inventory := func(_data: CogitoInventory) -> void:
		observed["inventory"] = inventory.inventory_slots[0] == null and target.quantity == 4
	target.stack_has_changed.connect(on_stack)
	inventory.inventory_updated.connect(on_inventory)
	_check(_move(inventory, 0, inventory, 1, source), "Shared move helper merges a complete stack")
	_check(observed["stack"] and observed["inventory"], "Merge callbacks see the removed source and final target quantity")
	target.stack_has_changed.disconnect(on_stack)
	inventory.inventory_updated.disconnect(on_inventory)


func _check_move_guards() -> void:
	if _move_invoker == null:
		return
	var small_source := _inventory(1, 1)
	var target := _inventory(3, 1)
	var small := _slot(_item(CANNED_FOOD_ITEM_PATH))
	small.inventory_item = small.inventory_item.duplicate(false)
	var long_item := InventoryItemPD.new()
	long_item.name = "Fixture long item"
	long_item.item_size = Vector2(3, 1)
	var long_slot := _slot(long_item)
	_place(small_source, small, 0)
	_place(target, long_slot, 0)
	var before := _fingerprint(small_source) + _fingerprint(target)
	_check(not _can_move(small_source, 0, target, 0, small), "Inverse swap rejects an item too large for the source grid")
	_check(not _move(small_source, 0, target, 0, small), "Invalid inverse swap does not commit")
	_check(before == _fingerprint(small_source) + _fingerprint(target), "Invalid inverse swap preserves both grids")

	var empty := _inventory(1, 1)
	small.inventory_item.is_being_wielded = true
	_check(not _can_move(small_source, 0, empty, 0, small), "Shared helper blocks moving a wielded source")
	small.inventory_item.is_being_wielded = false
	var equipment := CogitoEquipment.new()
	_check(not _move_invoker.call("can_move", {"owner": small_source, "index": 0},
		{"owner": equipment, "index": &"backpack"}, small, false), "Shared helper preserves typed equipment compatibility")

	var vertical := _inventory(1, 3)
	long_slot.is_rotated = true
	_check(vertical.is_enough_space(long_slot, 0, true), "Rotated 1x3 footprint fits exactly at the bottom edge")
	_check(not vertical.is_enough_space(long_slot, 1, true), "1x3 footprint rejects bottom overflow")
	long_slot.is_rotated = false

func _check_merge_and_signals() -> void:
	var canned := _item(CANNED_FOOD_ITEM_PATH)
	if canned == null:
		return
	var inventory := _inventory(2, 1)
	var target := _slot(canned, 2)
	_place(inventory, target, 0)
	var observed := {"stack": -1, "grid": ""}
	target.stack_has_changed.connect(func() -> void: observed["stack"] = target.quantity)
	inventory.inventory_updated.connect(func(data: CogitoInventory) -> void: observed["grid"] = _fingerprint(data))

	var grabbed := _slot(canned, 2)
	var returned: InventorySlotPD = inventory.drop_slot_data(grabbed, 0)
	_check(returned == null, "Fully merged stack leaves nothing on the cursor")
	_check(target.quantity == 4, "Stack quantities merge to 4")
	_check(observed["stack"] == 4, "stack_has_changed observes the final quantity")
	_check(observed["grid"] == _fingerprint(inventory), "inventory_updated observes the merged grid")


func _check_equipment_changed_signal() -> void:
	var backpack := load(BACKPACK_PATH) as GearItemPD
	if backpack == null:
		return
	var equipment := CogitoEquipment.new()
	var bag := _slot(backpack)
	var observed := {"slot": null, "contents": null}
	equipment.changed_slot.connect(func(slot_id: StringName) -> void:
		if slot_id == &"backpack":
			var equipped: InventorySlotPD = equipment.get_equipped(slot_id)
			observed["slot"] = equipped
			observed["contents"] = null
			if equipped != null:
				observed["contents"] = equipped.contents)
	var displaced := equipment.equip(&"backpack", bag)
	_check(displaced == null, "Empty backpack equipment slot displaces nothing")
	_check(observed["slot"] == bag, "changed_slot observes the equipped bag")
	_check(observed["contents"] != null, "changed_slot sees the bag contents already created")

#endregion


#region Pickup, remainder and overflow

func _check_pickup_partial_remainder() -> void:
	var canned := _item(CANNED_FOOD_ITEM_PATH)
	if canned == null:
		return

	# Direct inventory route: 3 free units in an existing stack, 5 supplied.
	var inventory := _inventory(1, 1)
	_place(inventory, _slot(canned, 2), 0)
	var incoming := _slot(canned, 5)
	_check(inventory.pick_up_slot_data(incoming), "Partial pickup reports success")
	_check(inventory.get_slot_data(0).quantity == 5, "Partial pickup fills the existing stack")
	_check(incoming.quantity == 2, "Partial pickup leaves the remainder on the source slot")

	# Same behavior through the real world pickup component, without the inventory UI.
	var scene := load(CANNED_FOOD_PICKUP_PATH) as PackedScene
	var pickup: Node3D = null
	if scene != null:
		pickup = scene.instantiate() as Node3D
	var component: PickupComponent = null
	if pickup != null:
		component = pickup.get_node_or_null("PickupComponent") as PickupComponent
	if component == null or component.slot_data == null:
		_check(false, "World pickup scene exposes PickupComponent slot_data")
		if pickup:
			pickup.free()
		return
	component.slot_data.quantity = 5
	var host := FakePlayerHost.new()
	host.inventory_data = _inventory(1, 1)
	_place(host.inventory_data, _slot(canned, 3), 0)
	var interaction := PlayerInteractionComponent.new()
	host.add_child(interaction)
	component.pick_up(interaction)
	_check(host.inventory_data.get_slot_data(0).quantity == 5, "World pickup merges into the player stack")
	_check(component.slot_data.quantity == 3, "World pickup keeps the partial remainder in the world")
	host.free()
	pickup.free()


func _check_pocket_backpack_overflow() -> void:
	var backpack := load(BACKPACK_PATH) as GearItemPD
	var canned := _item(CANNED_FOOD_ITEM_PATH)
	if backpack == null or canned == null:
		return
	var host := FakePlayerHost.new()
	host.equipment = CogitoEquipment.new()
	var bag := _slot(backpack)
	host.equipment.equip(&"backpack", bag)
	var pockets := PocketInventory.new()
	pockets.owner = host
	host.inventory_data = pockets
	for index in pockets.inventory_slots.size():
		_place(pockets, _slot(canned, 5), index)

	var incoming := _slot(canned, 1)
	var picked := pockets.pick_up_slot_data(incoming)
	_check(picked, "PocketInventory accepts a pickup through backpack overflow")
	_check(incoming.quantity == 0, "Overflow consumes the whole pickup")
	_check(_count_items(bag.contents) == 1, "Overflow item lands in the worn backpack")
	_check(_count_items(pockets) == pockets.inventory_slots.size() * 5, "Pockets themselves stay unchanged")
	host.free()


## Full pockets + a worn backpack whose only room is 2 units in an existing
## stack. The pickup must report eligible, take 2, and leave 3 at the source.
func _check_partial_backpack_overflow() -> void:
	var backpack := load(BACKPACK_PATH) as GearItemPD
	var canned := _item(CANNED_FOOD_ITEM_PATH)
	if backpack == null or canned == null:
		return
	var host := FakePlayerHost.new()
	host.equipment = CogitoEquipment.new()
	var bag := _slot(backpack)
	host.equipment.equip(&"backpack", bag)
	var backpack_contents := host.equipment.get_backpack_contents()
	# One stack below full is the only room left in the whole 4x4 grid.
	_fill_grid_except_room(backpack_contents, canned, 15, canned.stack_size - 2)
	var pockets := PocketInventory.new()
	pockets.owner = host
	host.inventory_data = pockets
	for index in pockets.inventory_slots.size():
		_place(pockets, _slot(canned, canned.stack_size), index)

	var pockets_before := _fingerprint(pockets)
	var incoming := _slot(canned, 5)
	_check(pockets.can_pick_up_slot_data(incoming), "A stack with 2 free units makes the pickup eligible")
	_check(backpack_contents.can_pick_up_slot_data(incoming), "Backpack contents accept a stack with only partial room")
	_check(incoming.quantity == 5, "Eligibility check does not consume the source stack")

	var scene := load(CANNED_FOOD_PICKUP_PATH) as PackedScene
	var pickup: Node3D = null
	if scene != null:
		pickup = scene.instantiate() as Node3D
	var component: PickupComponent = null
	if pickup != null:
		component = pickup.get_node_or_null("PickupComponent") as PickupComponent
	if component == null or component.slot_data == null:
		_check(false, "Partial overflow exercises a real world PickupComponent")
		if pickup != null:
			pickup.free()
		host.free()
		return

	component.slot_data.quantity = 5
	var interaction := PlayerInteractionComponent.new()
	host.add_child(interaction)
	component.pick_up(interaction)
	_check(component.slot_data.quantity == 3, "World pickup leaves the 3 units that did not fit")
	_check(backpack_contents.inventory_slots[15] != null
			and backpack_contents.inventory_slots[15].quantity == 5,
			"World pickup fills the backpack stack that had 2 free units")
	_check(_fingerprint(pockets) == pockets_before, "Overflow leaves the full pockets unchanged")
	host.free()
	pickup.free()


## An ambiguous container quantity (2 bags in one slot) must never be consumed by
## pickup or equip: accepting it would silently lose or duplicate a bag's grid.
func _check_container_quantity_guard() -> void:
	var backpack := load(BACKPACK_PATH) as GearItemPD
	if backpack == null:
		return

	var equipment := CogitoEquipment.new()
	var direct := _slot(backpack, 2)
	_check(not equipment.can_equip(&"backpack", direct), "Equipment refuses a container with quantity 2")
	equipment.equip(&"backpack", direct)
	_check(equipment.get_equipped(&"backpack") == null, "Rejected container equip leaves the slot empty")
	_check(direct.quantity == 2, "Rejected container equip keeps the quantity")

	var host := FakePlayerHost.new()
	host.equipment = CogitoEquipment.new()
	var pockets := PocketInventory.new()
	pockets.owner = host
	host.inventory_data = pockets
	var incoming := _slot(backpack, 2)
	_check(not pockets.pick_up_slot_data(incoming), "Quantity-2 container pickup reports failure")
	_check(incoming.quantity == 2, "Quantity-2 container pickup keeps the source quantity")
	_check(host.equipment.get_equipped(&"backpack") == null, "Quantity-2 container pickup does not auto-equip")
	_check(_count_items(pockets) == 0, "Quantity-2 container pickup stores nothing")
	host.free()

#endregion


#region Equipment contents

func _check_equip_unequip_keeps_contents() -> void:
	var backpack := load(BACKPACK_PATH) as GearItemPD
	if backpack == null:
		return
	var equipment := CogitoEquipment.new()
	var bag := _slot(backpack)
	equipment.equip(&"backpack", bag)
	var contents := equipment.get_backpack_contents()
	contents.pick_up_slot_data(_slot(_item(CANNED_FOOD_ITEM_PATH), 2))

	var removed := equipment.unequip(&"backpack")
	_check(removed == bag, "Unequip returns the same bag slot")
	_check(removed.contents == contents and _count_items(removed.contents) == 2, "Unequip keeps contents")
	equipment.equip(&"backpack", removed)
	_check(equipment.get_backpack_contents() == contents, "Re-equip reuses the same contents grid")
	_check(_count_items(contents) == 2, "Re-equip keeps contents intact")

#endregion


#region Snapshot and persistence

func _check_snapshot_clone() -> void:
	var source := _build_snapshot_inventory()
	if not source.has_method("clone_for_snapshot"):
		_check(false, "CogitoInventory.clone_for_snapshot exists")
		return
	var clone := source.call("clone_for_snapshot") as CogitoInventory
	_check(clone != null and clone != source, "clone_for_snapshot returns a separate inventory")
	if clone != null:
		_check(_all_same_slot(clone, [0, 1, 6, 7, 12, 13]), "Clone keeps multi-cell bag aliases")
		_check(clone.inventory_slots[0] != source.inventory_slots[0], "Clone owns a separate slot instance")
		var clone_contents := clone.inventory_slots[0].contents
		_check(clone_contents != null and clone_contents != source.inventory_slots[0].contents, "Clone owns separate bag contents")
		if clone_contents != null:
			_check(_all_same_slot(clone_contents, [0, 1, 2, 3, 4, 5, 6, 7]), "Clone keeps multi-cell weapon aliases")
			_check(_count_items(clone_contents) == _count_items(source.inventory_slots[0].contents), "Clone keeps contents quantities")
			var clone_weapon := clone_contents.inventory_slots[0].inventory_item as WieldableItemPD
			_check(clone_weapon != null and absf(clone_weapon.charge_current - 18.0) < 0.01, "Clone keeps firearm state")

	var source_bag := source.inventory_slots[0]
	if not source_bag.has_method("clone_for_snapshot"):
		_check(false, "InventorySlotPD.clone_for_snapshot exists")
		return
	var slot_clone := source_bag.call("clone_for_snapshot") as InventorySlotPD
	_check(slot_clone != null and slot_clone != source_bag, "Slot clone is a separate slot")
	if slot_clone != null:
		_check(slot_clone.inventory_item == source_bag.inventory_item, "Slot clone keeps the item resource")
		_check(slot_clone.contents != null and slot_clone.contents != source_bag.contents, "Slot clone owns separate contents")
		_check(slot_clone.contents != null and _count_items(slot_clone.contents) == _count_items(source_bag.contents), "Slot clone keeps contents quantities")


## A hand-authored contents cycle must not hang snapshot cloning or owner
## rebinding. The shared memo is checked first: calling an unguarded clone on a
## cycle would recurse until the engine crashes and hide the whole report.
func _check_snapshot_cycle() -> void:
	var backpack := load(BACKPACK_PATH) as GearItemPD
	if backpack == null:
		return
	var inventory := _inventory(3, 3)
	var bag := _slot(backpack)
	bag.contents = _inventory(4, 4)
	bag.contents.is_container_contents = true
	inventory.inventory_slots[0] = bag
	bag.origin_index = 0
	# Fabricated illegal state: the bag sits inside its own contents grid.
	bag.contents.inventory_slots[0] = bag
	bag.contents.add_adjacent_slots(0)

	var host := FakePlayerHost.new()
	inventory.owner = host
	_check(bag.contents.owner == host, "Owner rebind terminates on a contents cycle")
	_check(bag.contents.inventory_slots[0] == bag, "Owner rebind keeps the fabricated cycle intact")

	var inventory_has_memo := _method_argument_count(inventory, "clone_for_snapshot") >= 1
	var slot_has_memo := _method_argument_count(bag, "clone_for_snapshot") >= 1
	if not inventory_has_memo or not slot_has_memo:
		_check(false, "clone_for_snapshot accepts a shared clone memo on inventory and slot")
		_break_contents_cycle(bag)
		host.free()
		return

	var clone := inventory.call("clone_for_snapshot", {}) as CogitoInventory
	_check(clone != null and clone != inventory, "Cyclic snapshot returns a separate inventory")
	var cloned_bag: InventorySlotPD = null
	if clone != null:
		cloned_bag = clone.inventory_slots[0]
	_check(cloned_bag != null and cloned_bag != bag, "Cyclic snapshot clones the slot")
	if cloned_bag != null:
		_check(cloned_bag.contents != null and cloned_bag.contents != bag.contents, "Cyclic snapshot clones the contents grid")
		if cloned_bag.contents != null:
			_check(cloned_bag.contents.inventory_slots[0] == cloned_bag, "Cyclic snapshot preserves the self-reference")
			_check(cloned_bag.contents.inventory_slots[0] != bag, "Cyclic snapshot shares no live slot with the source")
		_break_contents_cycle(cloned_bag)
	_break_contents_cycle(bag)
	if clone != null:
		clone.inventory_slots[0] = null
	inventory.inventory_slots[0] = null
	host.free()


func _check_resource_roundtrip() -> void:
	var source := _build_snapshot_inventory()
	var temp_path := "user://inventory_check_%d_%d.res" % [OS.get_process_id(), Time.get_ticks_usec()]
	_temp_files.append(temp_path)
	var save_error := ResourceSaver.save(source, temp_path)
	_check(save_error == OK, "Inventory with nested backpack saves to user://")
	if save_error != OK:
		return
	var loaded := ResourceLoader.load(temp_path, "", ResourceLoader.CACHE_MODE_IGNORE) as CogitoInventory
	_check(loaded != null, "Saved inventory loads back as CogitoInventory")
	if loaded == null:
		return
	_check(_all_same_slot(loaded, [0, 1, 6, 7, 12, 13]), "Roundtrip keeps multi-cell bag aliases")
	_check(loaded.inventory_slots[0] != null and loaded.inventory_slots[0].origin_index == 0, "Roundtrip keeps the bag origin")
	_check(loaded.inventory_slots[0] != null and loaded.inventory_slots[0].is_rotated == false, "Roundtrip keeps the bag rotation")
	var loaded_contents: CogitoInventory = null
	if loaded.inventory_slots[0] != null:
		loaded_contents = loaded.inventory_slots[0].contents
	_check(loaded_contents != null, "Roundtrip keeps nested bag contents")
	if loaded_contents == null:
		return
	_check(loaded_contents.inventory_size == Vector2i(4, 4), "Roundtrip keeps bag grid size")
	_check(_all_same_slot(loaded_contents, [0, 1, 2, 3, 4, 5, 6, 7]), "Roundtrip keeps multi-cell weapon aliases")
	var loaded_weapon := loaded_contents.inventory_slots[0].inventory_item as WieldableItemPD
	_check(loaded_weapon != null, "Roundtrip keeps the weapon item inside the bag")
	if loaded_weapon != null:
		_check(absf(loaded_weapon.charge_current - 18.0) < 0.01, "Roundtrip keeps firearm charge state")
		_check(loaded_weapon.get_attachments().has(0) and loaded_weapon.get_attachment_item(0) != null, "Roundtrip keeps the optic attachment")
		_check(loaded_weapon.get_attachments().has(4) and loaded_weapon.get_magazine() != null, "Roundtrip keeps the magazine attachment")
	var loaded_mag := loaded_contents.inventory_slots[8].inventory_item as AttachmentItemPD
	_check(loaded_mag != null and loaded_mag.loaded_rounds == 12, "Roundtrip keeps loose magazine rounds")


func _check_raid_snapshot() -> void:
	var state := CogitoPlayerState.new()
	state.player_inventory = _build_snapshot_inventory()
	state.player_equipment = CogitoEquipment.new()
	var bag := _slot(load(BACKPACK_PATH) as GearItemPD)
	state.player_equipment.equip(&"backpack", bag)
	state.player_attributes = {"health": Vector2(50.0, 100.0)}

	var stripped := RaidSaveSnapshot._without_carried_items(state)
	_check(stripped != null, "Raid snapshot helper returns a state")
	if stripped == null:
		return
	_check(stripped.player_inventory.inventory_slots.count(null) == stripped.player_inventory.inventory_slots.size(), "Raid snapshot removes carried inventory")
	var equipment_empty := true
	for slot_id in stripped.player_equipment.slots:
		if stripped.player_equipment.slots[slot_id] != null:
			equipment_empty = false
	_check(equipment_empty, "Raid snapshot removes carried equipment")
	_check(state.player_inventory.inventory_slots[0] != null, "Raid snapshot does not mutate the live inventory")
	_check(state.player_equipment.get_equipped(&"backpack") == bag, "Raid snapshot does not mutate live equipment")
	_check(state.player_attributes["health"] == Vector2(50, 100), "Raid stripping does not reset the source snapshot health")

#endregion


#region Corpse structure (structural only)

## STRUCTURAL ONLY. This assigns CorpseContainer's exported properties directly.
## It proves the fields alias/reference the handed-over instances, but it does
## NOT exercise NPCLootComponent._spawn_loot_container(), which needs a live
## HostileNPC in a scene tree. Production corpse transfer stays untested here.
func _check_corpse_container_structure() -> void:
	var scene := load(CORPSE_SCENE_PATH) as PackedScene
	if scene == null:
		_check(false, "CorpseContainer scene exists")
		return
	var corpse := scene.instantiate() as CorpseContainer
	var pockets := _inventory(4, 2)
	var equipment := CogitoEquipment.new()
	var bag := _slot(load(BACKPACK_PATH) as GearItemPD)
	var contents := bag.ensure_contents()
	contents.pick_up_slot_data(_slot(_item(CANNED_FOOD_ITEM_PATH), 2))
	equipment.equip(&"backpack", bag)
	corpse.pockets = pockets
	corpse.equipment = equipment
	_check(corpse.inventory_data == pockets, "Structural: CorpseContainer aliases inventory_data to pockets")
	_check(corpse.equipment == equipment, "Structural: CorpseContainer keeps the handed-over equipment")
	_check(corpse.equipment.get_backpack_contents() == contents, "Structural: corpse backpack contents stay reachable")
	_check(_count_items(corpse.equipment.get_backpack_contents()) == 2, "Structural: corpse keeps bag contents")
	corpse.free()
	_skip("Production NPCLootComponent corpse transfer", "needs a live HostileNPC death scene")

#endregion


#region Builders and helpers

func _build_snapshot_inventory() -> CogitoInventory:
	var inventory := _inventory(6, 6)
	var backpack := load(BACKPACK_PATH) as GearItemPD
	var bag := _slot(backpack)
	var contents := bag.ensure_contents()
	var weapon := _build_weapon()
	_place(contents, _slot(weapon), 0)
	var magazine := (load(AK_MAG_PATH) as AttachmentItemPD).duplicate_instance()
	magazine.loaded_rounds = 12
	_place(contents, _slot(magazine), 8)
	_place(inventory, bag, 0)
	_place(inventory, _slot(_item(CANNED_FOOD_ITEM_PATH), 2), 35)
	return inventory


func _build_weapon() -> WieldableItemPD:
	var weapon := (load(AK_WIELDABLE_PATH) as WieldableItemPD).duplicate(false) as WieldableItemPD
	weapon.set_attachments({0: RED_DOT_PATH, 4: AK_MAG_PATH})
	weapon.set_magazine_rounds(17)
	return weapon


func _inventory(width: int, height: int) -> CogitoInventory:
	var inventory := CogitoInventory.new()
	inventory.grid = true
	inventory.inventory_size = Vector2i(width, height)
	inventory.inventory_slots.resize(width * height)
	return inventory


func _item(path: String) -> InventoryItemPD:
	return load(path) as InventoryItemPD


func _slot(item: InventoryItemPD, quantity: int = 1, rotated: bool = false) -> InventorySlotPD:
	var slot_data := InventorySlotPD.new()
	slot_data.inventory_item = item
	slot_data.quantity = quantity
	slot_data.is_rotated = rotated
	return slot_data


func _place(inventory: CogitoInventory, slot_data: InventorySlotPD, index: int, rotated: bool = false) -> void:
	slot_data.is_rotated = rotated
	slot_data.origin_index = index
	inventory.inventory_slots[index] = slot_data
	inventory.add_adjacent_slots(index)


func _unique_slots(inventory: CogitoInventory) -> Array[InventorySlotPD]:
	var unique: Array[InventorySlotPD] = []
	if inventory == null:
		return unique
	for slot_data in inventory.inventory_slots:
		if slot_data != null and not unique.has(slot_data):
			unique.append(slot_data)
	return unique


func _count_items(inventory: CogitoInventory) -> int:
	var total := 0
	for slot_data in _unique_slots(inventory):
		total += slot_data.quantity
	return total


func _find_unique_slot(inventory: CogitoInventory, item_name: String) -> InventorySlotPD:
	for slot_data in _unique_slots(inventory):
		if slot_data.inventory_item != null and slot_data.inventory_item.name == item_name:
			return slot_data
	return null


func _all_same_slot(inventory: CogitoInventory, indexes: Array) -> bool:
	if inventory == null or indexes.is_empty():
		return false
	var first: InventorySlotPD = inventory.inventory_slots[indexes[0]]
	if first == null:
		return false
	for index in indexes:
		if inventory.inventory_slots[index] != first:
			return false
	return true


func _fill_grid_except_room(inventory: CogitoInventory, item: InventoryItemPD,
		room_index: int, room_quantity: int) -> void:
	if inventory == null or item == null:
		return
	for index in inventory.inventory_slots.size():
		var quantity := room_quantity if index == room_index else item.stack_size
		_place(inventory, _slot(item, quantity), index)


## Breaks a fabricated slot <-> contents cycle so RefCounted does not leak it.
func _break_contents_cycle(slot: InventorySlotPD) -> void:
	if slot == null:
		return
	var contents := slot.contents
	if contents != null:
		for index in contents.inventory_slots.size():
			if contents.inventory_slots[index] == slot:
				contents.inventory_slots[index] = null
	slot.contents = null


func _method_argument_count(object: Object, method_name: String) -> int:
	for method in object.get_method_list():
		if str(method.get("name", "")) == method_name:
			var arguments: Array = method.get("args", [])
			return arguments.size()
	return -1


func _fingerprint(inventory: CogitoInventory) -> String:
	var parts: PackedStringArray = []
	for index in inventory.inventory_slots.size():
		var slot_data: InventorySlotPD = inventory.inventory_slots[index]
		if slot_data == null:
			parts.append("%d:none" % index)
		else:
			parts.append("%d:%d:%d:%s:%d" % [
				index,
				slot_data.get_instance_id(),
				int(slot_data.origin_index),
				str(slot_data.is_rotated),
				slot_data.quantity,
			])
	return "|".join(parts)


func _find_inventory_move_script() -> Script:
	for path in ["res://Scripts/Inventory/InventoryMove.gd", "res://Scripts/Inventory/inventory_move.gd"]:
		if ResourceLoader.exists(path):
			return load(path) as Script
	for entry in ProjectSettings.get_global_class_list():
		if str(entry.get("class", "")) == "InventoryMove":
			return load(str(entry.get("path", ""))) as Script
	return null


func _script_has_method(script: Script, method_name: String) -> bool:
	if script.has_method(method_name):
		return true
	for method in script.get_script_method_list():
		if str(method.get("name", "")) == method_name:
			return true
	return false


func _script_method_is_static(script: Script, method_name: String) -> bool:
	for method in script.get_script_method_list():
		if str(method.get("name", "")) == method_name:
			return (int(method.get("flags", METHOD_FLAG_STATIC)) & METHOD_FLAG_STATIC) != 0
	# A static helper is the documented contract; prefer it when flags are absent.
	return true


func _can_move(source_owner, source_index: int, target_owner, target_index: int,
		slot_data: InventorySlotPD, rotated: bool = false) -> bool:
	var source := {"owner": source_owner, "index": source_index}
	var target := {"owner": target_owner, "index": target_index}
	return bool(_move_invoker.call("can_move", source, target, slot_data, rotated))


func _move(source_owner, source_index: int, target_owner, target_index: int,
		slot_data: InventorySlotPD, rotated: bool = false) -> bool:
	var source := {"owner": source_owner, "index": source_index}
	var target := {"owner": target_owner, "index": target_index}
	return bool(_move_invoker.call("move", source, target, slot_data, rotated))


func _cleanup_temp_files() -> void:
	for path in _temp_files:
		var directory := DirAccess.open(path.get_base_dir())
		if directory != null:
			directory.remove(path.get_file())
	_temp_files.clear()


func _check(condition: bool, description: String) -> void:
	_checks += 1
	if not condition:
		_failures.append(description)
		push_error("Inventory check: " + description)


func _skip(description: String, reason: String) -> void:
	_skipped.append("%s (%s)" % [description, reason])

#endregion
