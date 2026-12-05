extends Resource
class_name RaidLootPool
## Weighted raid container loot table with guaranteed and random roll counts.

@export var pool_name: String = "Supply Cache"
@export_range(1, 8, 1) var min_rolls: int = 2
@export_range(1, 8, 1) var max_rolls: int = 4
@export var guaranteed_items: Array[RaidLootEntry] = []
@export var weighted_items: Array[RaidLootEntry] = []


func roll_entries(rng: RandomNumberGenerator) -> Array[InventorySlotPD]:
	var result: Array[InventorySlotPD] = []
	for g in guaranteed_items:
		var s := _make_slot(g, rng)
		if s != null:
			result.append(s)

	if weighted_items.is_empty():
		return result

	var total_w := 0.0
	for entry in weighted_items:
		if entry != null and entry.item != null and entry.weight > 0.0:
			total_w += entry.weight
	if total_w <= 0.0:
		return result

	var count := rng.randi_range(mini(min_rolls, max_rolls), maxi(min_rolls, max_rolls))
	for _i in count:
		var pick_w := rng.randf_range(0.0, total_w)
		var acc := 0.0
		for entry in weighted_items:
			if entry == null or entry.item == null or entry.weight <= 0.0:
				continue
			acc += entry.weight
			if pick_w <= acc:
				var slot := _make_slot(entry, rng)
				if slot != null:
					result.append(slot)
				break
	return result


func _make_slot(entry: RaidLootEntry, rng: RandomNumberGenerator) -> InventorySlotPD:
	if entry == null or entry.item == null:
		return null
	var slot := InventorySlotPD.new()
	slot.resource_local_to_scene = true
	# Duplicate non-stackable wieldables/attachments so per-instance charge/parts stay independent
	if entry.item.is_stackable:
		slot.inventory_item = entry.item
	else:
		slot.inventory_item = entry.item.duplicate(true) as InventoryItemPD
	var q_min := maxi(1, mini(entry.min_quantity, entry.max_quantity))
	var q_max := maxi(q_min, maxi(entry.min_quantity, entry.max_quantity))
	var qty := rng.randi_range(q_min, q_max) if entry.item.is_stackable else 1
	if entry.item.is_stackable and entry.item.stack_size > 0:
		qty = mini(qty, entry.item.stack_size)
	slot.quantity = qty
	return slot
