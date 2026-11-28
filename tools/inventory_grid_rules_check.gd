extends Node3D
## Headless regression suite for InventoryGridRules.cs (Ticket 06a).

const BACKPACK_PATH := "res://Scene/Items/Gear/Backpack_Field.tres"
const BODY_ARMOR_PATH := "res://Scene/Items/Gear/body_armor_placeholder.tres"
const CANNED_FOOD_PATH := "res://Scene/Items/Consumables/canned_food_item.tres"
const WATER_BOTTLE_PATH := "res://Scene/Items/Consumables/water_bottle_item.tres"
const AK_PATH := "res://Scene/Weapons/Firearms/AR/AK47/Ak-47_Wieldable.tres"
const HOLSTER_PISTOL_PATH := "res://Scene/Weapons/Firearms/Pistol/USP/usp_w.tres"

class FakePocketHost:
	extends Node
	var equipment: CogitoEquipment

var _checks: int = 0
var _failures: Array[String] = []


func _ready() -> void:
	_check_rules_script_ownership()
	_check_effective_size_and_rotation()
	_check_footprint_aliasing_and_null_out()
	_check_grid_bounds_and_swap_rules()
	_check_pocket_boundaries_and_pickup()
	_check_container_and_combined_preview_rules()
	_check_pocket_auto_equip_and_backpack_overflow()
	_check_backpack_preview_is_read_only()

	var result := {
		"checks": _checks,
		"failures": _failures,
		"passed": _failures.is_empty(),
	}
	print("Inventory grid rules check: %s" % JSON.stringify(result))
	get_tree().quit(0 if _failures.is_empty() else 1)


func _check(condition: bool, label: String) -> void:
	_checks += 1
	if not condition:
		_failures.append(label)
		push_error("Inventory grid rules check failed: " + label)


func _slot(item_path: String, quantity: int = 1, rotated: bool = false) -> InventorySlotPD:
	var slot := InventorySlotPD.new()
	slot.inventory_item = load(item_path) as InventoryItemPD
	slot.quantity = quantity
	slot.is_rotated = rotated
	return slot


func _grid(w: int, h: int, is_grid: bool = true) -> CogitoInventory:
	var inv := CogitoInventory.new()
	inv.grid = is_grid
	inv.inventory_size = Vector2i(w, h)
	inv.inventory_slots.resize(w * h)
	return inv


func _place(inv: CogitoInventory, slot: InventorySlotPD, index: int) -> void:
	slot.origin_index = index
	inv.inventory_slots[index] = slot
	inv.add_adjacent_slots(index)


func _check_rules_script_ownership() -> void:
	var rules: RefCounted = CogitoInventory._get_grid_rules()
	_check(rules != null, "CogitoInventory provides cached InventoryGridRules instance")
	var script: Script = rules.get_script() as Script if rules != null else null
	_check(script != null and script.resource_path == "res://Scripts/Inventory/InventoryGridRules.cs",
		"InventoryGridRules resolves to C# script")


func _check_effective_size_and_rotation() -> void:
	var rules: RefCounted = CogitoInventory._get_grid_rules()
	var water := _slot(WATER_BOTTLE_PATH)
	var raw_size: Vector2 = water.inventory_item.item_size
	_check(rules.call("get_effective_size", water, true) == Vector2i(1, 2),
		"1x2 item unrotated keeps 1x2 effective size")
	water.is_rotated = true
	_check(rules.call("get_effective_size", water, true) == Vector2i(2, 1),
		"1x2 item rotated flips to 2x1 effective size")
	_check(water.inventory_item.item_size == raw_size,
		"Rotation never mutates shared item_size on InventoryItemPD")
	_check(rules.call("get_effective_size", water, false) == Vector2i(1, 1),
		"Non-grid mode clamps effective size to 1x1")
	var bag := _slot(BACKPACK_PATH, 1, true)
	_check(rules.call("get_effective_size", bag, true) == Vector2i(3, 2),
		"2x3 backpack rotated flips to 3x2 effective size")


func _check_footprint_aliasing_and_null_out() -> void:
	var inv := _grid(4, 4)
	var bag := _slot(BACKPACK_PATH)
	bag.origin_index = 1
	inv.inventory_slots[1] = bag
	inv.add_adjacent_slots(1)
	var expected_cells := [1, 2, 5, 6, 9, 10]
	var all_aliased := true
	for idx in expected_cells:
		all_aliased = all_aliased and inv.inventory_slots[idx] == bag
	_check(all_aliased, "add_adjacent_slots aliases all 2x3 footprint cells to same slot")

	# Sentinel negative origin must never touch grid cells.
	var weapon_sentinel := _slot(AK_PATH)
	weapon_sentinel.origin_index = -10
	inv.null_out_slots(weapon_sentinel)
	_check(inv.inventory_slots[1] == bag and inv.inventory_slots[10] == bag,
		"null_out_slots ignores negative equipment/quickslot sentinels")

	inv.null_out_slots(bag)
	var all_cleared := true
	for idx in expected_cells:
		all_cleared = all_cleared and inv.inventory_slots[idx] == null
	_check(all_cleared, "null_out_slots clears every aliased cell of the footprint")


func _check_grid_bounds_and_swap_rules() -> void:
	var inv := _grid(4, 4)
	var bag := _slot(BACKPACK_PATH)
	_check(not inv.is_enough_space(bag, -1, true), "Negative placement index is rejected")
	_check(not inv.is_enough_space(bag, 16, true), "Out-of-bounds placement index is rejected")
	_check(not inv.is_enough_space(bag, 3, true), "Row-wrapping footprint is rejected")
	_check(not inv.is_enough_space(bag, 8, true), "Bottom-overflow footprint is rejected")
	_check(inv.is_enough_space(bag, 6, true), "Valid 2x3 footprint fits at index 6")

	var food_a := _slot(CANNED_FOOD_PATH)
	var food_b := _slot(CANNED_FOOD_PATH)
	_place(inv, food_a, 0)
	_place(inv, food_b, 4)
	_check(not inv.is_enough_space(bag, 0, true), "Pickup mode rejects occupied footprint")
	_check(not inv.is_enough_space(bag, 0, false), "Swap mode rejects footprint covering two distinct items")

	inv.null_out_slots(food_b)
	_check(inv.is_enough_space(bag, 0, false), "Swap mode accepts footprint overlapping a single item")
	_check(inv.get_item_to_swap(bag, 0) == food_a, "get_item_to_swap returns the single overlapped item")

	var armor := _slot(BODY_ARMOR_PATH)
	_place(inv, armor, 1)
	_check(not inv.is_enough_space(bag, 0, false), "Two distinct items across armor and food reject swap")


func _check_pocket_boundaries_and_pickup() -> void:
	var pockets := PocketInventory.new()
	_check(pockets.inventory_size == Vector2i(4, 2), "Default PocketInventory initializes 4x2 grid")

	var rotated_water := _slot(WATER_BOTTLE_PATH, 1, true) # 2x1
	_check(pockets.is_enough_space(rotated_water, 0, true), "2x1 item fits inside left pocket at index 0")
	_check(not pockets.is_enough_space(rotated_water, 1, true), "2x1 item crossing boundary at index 1 is rejected")
	_check(pockets.is_enough_space(rotated_water, 2, true), "2x1 item fits inside right pocket at index 2")
	_check(not pockets.is_enough_space(rotated_water, 3, true), "2x1 item wrapping row at index 3 is rejected")

	var upright_water := _slot(WATER_BOTTLE_PATH, 1, false) # 1x2
	_check(pockets.is_enough_space(upright_water, 1, true), "1x2 item fits vertically inside left pocket at index 1")

	# Occupy index 0 and index 3 so free cells [1,2] and [5,6] straddle the pocket boundary.
	_place(pockets, _slot(CANNED_FOOD_PATH), 0)
	_place(pockets, _slot(CANNED_FOOD_PATH), 3)
	_place(pockets, _slot(CANNED_FOOD_PATH), 4)
	_place(pockets, _slot(CANNED_FOOD_PATH), 7)
	_check(not pockets.can_pick_up_slot_data(rotated_water),
		"can_pick_up_slot_data respects pocket boundary when only straddling cells are free")

	pockets.null_out_slots(pockets.get_slot_data(3))
	_check(pockets.can_pick_up_slot_data(rotated_water),
		"can_pick_up_slot_data accepts 2x1 item once right pocket has contiguous space")


func _check_container_and_combined_preview_rules() -> void:
	var bag := _slot(BACKPACK_PATH)
	var bag_grid: CogitoInventory = bag.ensure_contents()
	var nested_bag := _slot(BACKPACK_PATH)
	_check(not bag_grid.is_enough_space(nested_bag, 0, true),
		"Container contents grid rejects placing another container")
	_check(not bag_grid.can_pick_up_slot_data(nested_bag),
		"Container contents grid refuses another container on pickup check")

	var root_grid := _grid(4, 4)
	var ambiguous_bag := _slot(BACKPACK_PATH)
	ambiguous_bag.quantity = 2
	_check(not root_grid.is_enough_space(ambiguous_bag, 0, true),
		"Ambiguous container with quantity != 1 is rejected")

	# Fill a 2x1 grid with target food (col 0) and blocker water (col 1), then test 1x2 combined result? No:
	# Fill a 1x2 grid: target water at index 0 (1x2 -> Wait: 2x1 rotated or 2x2 grid).
	var craft_grid := _grid(2, 2)
	var target_a := _slot(CANNED_FOOD_PATH, 1)
	_place(craft_grid, target_a, 0)
	_place(craft_grid, _slot(CANNED_FOOD_PATH, 1), 1)
	var blocker2 := _slot(CANNED_FOOD_PATH, 1)
	_place(craft_grid, blocker2, 2)
	_place(craft_grid, _slot(CANNED_FOOD_PATH, 1), 3) # all 4 cells occupied, none match water bottle
	var output_water := _slot(WATER_BOTTLE_PATH, 1) # 1x2 needs (0,2)
	_check(not craft_grid._can_place_combined_result(output_water, target_a),
		"Combined preview rejects 1x2 output when freeing only cell 0 leaves cell 2 blocked")
	craft_grid.null_out_slots(blocker2)
	_check(craft_grid._can_place_combined_result(output_water, target_a),
		"Combined preview succeeds when freeing target clears full 1x2 footprint")
	_check(craft_grid.inventory_slots[0] == target_a and craft_grid.inventory_slots[2] == null,
		"Combined preview leaves live inventory_slots unchanged")


func _check_pocket_auto_equip_and_backpack_overflow() -> void:
	var rules: RefCounted = CogitoInventory._get_grid_rules()
	var equip := CogitoEquipment.new()
	var host := FakePocketHost.new()
	host.equipment = equip
	add_child(host)

	var pockets := PocketInventory.new()
	pockets.owner = host
	# Fill all pocket cells with non-stackable water bottles (4 bottles of 1x2) so grid is full.
	for col in 4:
		_place(pockets, _slot(WATER_BOTTLE_PATH), col)

	var ak1 := _slot(AK_PATH)
	var ak2 := _slot(AK_PATH)
	var pistol := _slot(HOLSTER_PISTOL_PATH)
	var bag := _slot(BACKPACK_PATH)
	var food := _slot(CANNED_FOOD_PATH)

	_check(rules.call("resolve_auto_equip_slot", equip, ak1) == &"primary_1",
		"Primary weapon resolves to primary_1 when empty")
	equip.equip(&"primary_1", ak1)
	_check(rules.call("resolve_auto_equip_slot", equip, ak2) == &"primary_2",
		"Second primary weapon resolves to primary_2 when primary_1 is occupied")
	_check(rules.call("resolve_auto_equip_slot", equip, pistol) == &"holster",
		"Pistol resolves to holster slot")
	_check(rules.call("resolve_auto_equip_slot", equip, bag) == &"backpack",
		"Backpack resolves to backpack slot")

	_check(not pockets.can_pick_up_slot_data(food),
		"Full pockets with no worn backpack reject extra food pickup")
	equip.equip(&"backpack", bag)
	_check(pockets.can_pick_up_slot_data(food),
		"Wearing backpack allows food pickup overflow when pockets are full")

	host.queue_free()


func _check_backpack_preview_is_read_only() -> void:
	var host := FakePocketHost.new()
	host.equipment = CogitoEquipment.new()
	add_child(host)
	var pockets := PocketInventory.new()
	pockets.owner = host
	var bag := _slot(BACKPACK_PATH)
	host.equipment.slots[&"backpack"] = bag
	var food := _slot(CANNED_FOOD_PATH)
	_check(not pockets.can_pick_up_slot_data(null) and bag.contents == null,
		"Rejecting a missing pickup leaves the backpack uninitialized")
	_check(pockets.can_pick_up_slot_data(food) and bag.contents == null,
		"A pocket fit does not initialize the backpack")
	for column in 4:
		_place(pockets, _slot(WATER_BOTTLE_PATH), column)
	_check(pockets.can_pick_up_slot_data(food) and bag.contents == null,
		"A preview into an empty backpack does not create its grid")
	var previous_host := Node.new()
	add_child(previous_host)
	var contents := bag.ensure_contents(previous_host)
	_check(pockets.can_pick_up_slot_data(food) and contents.owner == previous_host,
		"Previewing an existing bag does not rebind the grid owner")
	previous_host.queue_free()
	host.queue_free()
