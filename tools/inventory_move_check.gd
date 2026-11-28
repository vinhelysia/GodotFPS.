extends Node3D
## Headless regression suite for the C# InventoryMoveTransaction (Ticket 06b).
## Covers atomic commit, rollback, signal publishing and host rebinding through the
## InventoryMove facade the inventory UI still calls.

const BACKPACK_PATH := "res://Scene/Items/Gear/Backpack_Field.tres"
const BODY_ARMOR_PATH := "res://Scene/Items/Gear/body_armor_placeholder.tres"
const HELMET_PATH := "res://Scene/Items/Gear/helmet_placeholder.tres"
const AK_PATH := "res://Scene/Weapons/Firearms/AR/AK47/Ak-47_Wieldable.tres"

## Equipment that can be told to refuse equip() AFTER can_equip() already approved
## the move, which is the only way a commit can fail part-way.
class RejectingEquipment:
	extends CogitoEquipment
	var reject_equip: bool = false

	func equip(slot_id: StringName, slot_data: InventorySlotPD) -> InventorySlotPD:
		if reject_equip:
			return slot_data
		return super(slot_id, slot_data)


var _checks: int = 0
var _failures: Array[String] = []
var _inventory_updates: int = 0
var _changed_slots: int = 0


func _ready() -> void:
	_check_transaction_ownership()
	_check_grid_swap_and_publish()
	_check_rejected_move_changes_nothing()
	_check_grid_to_equipment_roundtrip()
	_check_equipment_commit_rollback()
	_check_bag_host_rebinding()

	var result := {
		"checks": _checks,
		"failures": _failures,
		"passed": _failures.is_empty(),
	}
	print("Inventory move check: %s" % JSON.stringify(result))
	get_tree().quit(0 if _failures.is_empty() else 1)


func _check(condition: bool, label: String) -> void:
	_checks += 1
	if not condition:
		_failures.append(label)
		push_error("Inventory move check failed: " + label)


func _slot(item_path: String, quantity: int = 1) -> InventorySlotPD:
	var slot := InventorySlotPD.new()
	slot.inventory_item = load(item_path) as InventoryItemPD
	slot.quantity = quantity
	return slot


func _grid(w: int, h: int, host: Node = null) -> CogitoInventory:
	var inv := CogitoInventory.new()
	inv.grid = true
	inv.inventory_size = Vector2i(w, h)
	inv.inventory_slots.resize(w * h)
	inv.owner = host
	return inv


func _place(inv: CogitoInventory, slot: InventorySlotPD, index: int) -> void:
	slot.origin_index = index
	inv.inventory_slots[index] = slot
	inv.add_adjacent_slots(index)


func _fingerprint(inv: CogitoInventory) -> String:
	var parts: PackedStringArray = []
	for index in inv.inventory_slots.size():
		var slot: InventorySlotPD = inv.inventory_slots[index]
		if slot == null:
			parts.append("-")
		else:
			parts.append("%d:%d:%s" % [slot.get_instance_id(), slot.origin_index, str(slot.is_rotated)])
	return "|".join(parts)


func _loc_grid(inv: CogitoInventory, index: int) -> Dictionary:
	return {"owner": inv, "index": index}


func _loc_equipment(equipment: CogitoEquipment, slot_id: StringName) -> Dictionary:
	return {"owner": equipment, "index": slot_id}


func _on_inventory_updated(_inventory: CogitoInventory) -> void:
	_inventory_updates += 1


func _on_changed_slot(_slot_id: StringName) -> void:
	_changed_slots += 1


func _check_transaction_ownership() -> void:
	var transaction: RefCounted = InventoryMove._get_transaction()
	var script: Script = transaction.get_script() as Script if transaction != null else null
	_check(script != null and script.resource_path == "res://Scripts/Inventory/InventoryMoveTransaction.cs",
		"InventoryMove facade resolves to the C# transaction script")


func _check_grid_swap_and_publish() -> void:
	var inv := _grid(4, 4)
	var armor := _slot(BODY_ARMOR_PATH)
	var helmet := _slot(HELMET_PATH)
	_place(inv, armor, 0)
	_place(inv, helmet, 10)
	var before := _fingerprint(inv)
	_inventory_updates = 0
	inv.inventory_updated.connect(_on_inventory_updated)
	_check(InventoryMove.move(_loc_grid(inv, 0), _loc_grid(inv, 10), armor, false, null), "Same-grid swap commits")
	_check(_inventory_updates == 1, "Same-grid swap publishes inventory_updated exactly once")
	_check(inv.inventory_slots[10] == armor and inv.inventory_slots[0] == helmet, "Swap exchanges slot identity")
	_check(InventoryMove.move(_loc_grid(inv, 10), _loc_grid(inv, 0), armor, false, null), "Inverse swap commits")
	_check(_fingerprint(inv) == before, "Inverse swap restores the exact starting grid")
	inv.inventory_updated.disconnect(_on_inventory_updated)


func _check_rejected_move_changes_nothing() -> void:
	var inv := _grid(4, 4)
	var armor := _slot(BODY_ARMOR_PATH)
	var helmet_a := _slot(HELMET_PATH)
	var helmet_b := _slot(HELMET_PATH)
	_place(inv, armor, 0)
	_place(inv, helmet_a, 2)
	_place(inv, helmet_b, 10)
	var before := _fingerprint(inv)
	_inventory_updates = 0
	inv.inventory_updated.connect(_on_inventory_updated)
	# Target footprint (cells 1,2,5,6) overlaps armor's own cells and helmet_a.
	_check(not InventoryMove.can_move(_loc_grid(inv, 0), _loc_grid(inv, 1), armor, false),
		"Overlap with a second item is rejected by can_move")
	_check(not InventoryMove.move(_loc_grid(inv, 0), _loc_grid(inv, 1), armor, false, null),
		"Overlap with a second item is rejected by move")
	_check(not InventoryMove.can_move(_loc_grid(inv, 0), _loc_grid(inv, 0), armor, false),
		"Identical origin and orientation is a rejected no-op")
	_check(InventoryMove.can_move(_loc_grid(inv, 0), _loc_grid(inv, 0), armor, true),
		"Rotating in place stays a legal move")
	_check(_fingerprint(inv) == before and _inventory_updates == 0,
		"Rejected moves leave the grid untouched and publish nothing")
	inv.inventory_updated.disconnect(_on_inventory_updated)


func _check_grid_to_equipment_roundtrip() -> void:
	var inv := _grid(4, 4)
	var equipment := CogitoEquipment.new()
	var armor := _slot(BODY_ARMOR_PATH)
	_place(inv, armor, 0)
	_changed_slots = 0
	equipment.changed_slot.connect(_on_changed_slot)
	_check(not InventoryMove.can_move(_loc_grid(inv, 0), _loc_equipment(equipment, &"helmet"), armor, false),
		"Body armor is refused by the helmet slot")
	_check(InventoryMove.move(_loc_grid(inv, 0), _loc_equipment(equipment, &"body_armor"), armor, false, null),
		"Grid to equipment move commits")
	_check(equipment.get_equipped(&"body_armor") == armor and inv.inventory_slots[0] == null and inv.inventory_slots[5] == null,
		"Equipped item left every grid cell")
	_check(_changed_slots == 1, "Equipment publishes changed_slot exactly once")
	_check(InventoryMove.move(_loc_equipment(equipment, &"body_armor"), _loc_grid(inv, 5), armor, false, null),
		"Equipment to grid move commits")
	_check(equipment.get_equipped(&"body_armor") == null and inv.inventory_slots[5] == armor and armor.origin_index == 5,
		"Unequipped item owns its new grid origin")
	equipment.changed_slot.disconnect(_on_changed_slot)


func _check_equipment_commit_rollback() -> void:
	var inv := _grid(8, 6)
	var equipment := RejectingEquipment.new()
	var equipped_ak := _slot(AK_PATH)
	var grid_ak := _slot(AK_PATH)
	equipment.equip(&"primary_1", equipped_ak)
	_place(inv, grid_ak, 0)
	var before := _fingerprint(inv)
	equipment.reject_equip = true
	_inventory_updates = 0
	_changed_slots = 0
	inv.inventory_updated.connect(_on_inventory_updated)
	equipment.changed_slot.connect(_on_changed_slot)
	_check(InventoryMove.can_move(_loc_grid(inv, 0), _loc_equipment(equipment, &"primary_1"), grid_ak, true),
		"Validation approves the swap before the equip refusal")
	_check(not InventoryMove.move(_loc_grid(inv, 0), _loc_equipment(equipment, &"primary_1"), grid_ak, true, null),
		"A refused equip makes the whole move fail")
	_check(_fingerprint(inv) == before, "Failed commit restores the exact source cells")
	_check(not grid_ak.is_rotated, "Failed commit restores the original rotation")
	_check(equipment.get_equipped(&"primary_1") == equipped_ak, "Failed commit leaves the displaced item equipped")
	_check(_inventory_updates == 0 and _changed_slots == 0, "Failed commit publishes nothing")
	_check(not inv.is_blocking_signals() and not equipment.is_blocking_signals() and not grid_ak.is_blocking_signals(),
		"Signal blocking is restored after a failed commit")
	inv.inventory_updated.disconnect(_on_inventory_updated)
	equipment.changed_slot.disconnect(_on_changed_slot)


func _check_bag_host_rebinding() -> void:
	var host_a := Node.new()
	var host_b := Node.new()
	add_child(host_a)
	add_child(host_b)
	var inv_a := _grid(6, 6, host_a)
	var inv_b := _grid(6, 6, host_b)
	var bag := _slot(BACKPACK_PATH)
	bag.ensure_contents(host_a)
	_place(inv_a, bag, 0)
	_check(bag.contents.owner == host_a, "Bag contents start bound to the source host")
	_check(InventoryMove.move(_loc_grid(inv_a, 0), _loc_grid(inv_b, 0), bag, false, null),
		"Bag moves between two grids")
	_check(inv_b.inventory_slots[0] == bag and inv_a.inventory_slots[0] == null, "Bag changed grids")
	_check(bag.contents.owner == host_b, "Moved bag contents rebind to the target grid host")
	_check(not InventoryMove.can_move(_loc_grid(inv_b, 0), _loc_grid(bag.contents, 0), bag, false),
		"A bag can never be dropped into its own contents grid")
	host_a.queue_free()
	host_b.queue_free()
