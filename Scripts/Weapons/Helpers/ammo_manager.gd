## Handles inventory ammo queries, spare magazine selection, and consumption during reload.
## Extracted from cogito_weapon.gd to isolate ammo/inventory logic.
class_name AmmoManager
extends RefCounted

var _pic: PlayerInteractionComponent
## name -> AmmoItemPD. Survive consume wiping the last stack so return_ammo
## can still rebuild a normal quantity stack.
var _ammo_templates: Dictionary = {}


func _init(pic: PlayerInteractionComponent) -> void:
	_pic = pic


func set_pic(pic: PlayerInteractionComponent) -> void:
	_pic = pic


func get_inventory() -> CogitoInventory:
	if _pic == null or _pic.get_parent() == null:
		return null
	return _pic.get_parent().get("inventory_data") as CogitoInventory


func get_candidate_inventories() -> Array[CogitoInventory]:
	var list: Array[CogitoInventory] = []
	var pockets := get_inventory()
	if pockets != null:
		list.append(pockets)
	if _pic != null and _pic.get_parent() != null:
		var equipment = _pic.get_parent().get("equipment")
		if equipment != null and equipment.has_method("get_backpack_contents"):
			var bag_inv := equipment.get_backpack_contents() as CogitoInventory
			if bag_inv != null and not list.has(bag_inv):
				list.append(bag_inv)
	return list


func get_available_ammo(item_ref: WieldableItemPD) -> int:
	var inventory := get_inventory()
	if inventory == null or item_ref == null:
		return 0
	var total: int = 0
	var seen: Array[InventorySlotPD] = []
	for slot: InventorySlotPD in inventory.inventory_slots:
		if slot == null or slot.inventory_item == null or seen.has(slot):
			continue
		seen.append(slot)
		var ammo_item := slot.inventory_item as AmmoItemPD
		if ammo_item == null or not ammo_item.matches_caliber(item_ref.ammo_item_name):
			continue
		_ammo_templates[ammo_item.name] = ammo_item
		_ammo_templates[item_ref.ammo_item_name] = ammo_item
		total += ammo_item.reload_amount * slot.quantity
	return total


func peek_first_compatible_ammo(item_ref: WieldableItemPD) -> AmmoItemPD:
	var inventory := get_inventory()
	if inventory == null or item_ref == null:
		return null
	for slot: InventorySlotPD in inventory.inventory_slots:
		if slot == null or slot.inventory_item == null or slot.quantity <= 0:
			continue
		var ammo_item := slot.inventory_item as AmmoItemPD
		if ammo_item != null and ammo_item.matches_caliber(item_ref.ammo_item_name):
			return ammo_item
	return null


func consume_ammo(item_ref: WieldableItemPD, ammo_needed: int) -> int:
	var inventory := get_inventory()
	if inventory == null or item_ref == null:
		return 0
	var ammo_loaded: int = 0
	var inventory_changed: bool = false
	for slot: InventorySlotPD in inventory.inventory_slots:
		if ammo_needed <= 0:
			break
		if slot == null or slot.inventory_item == null:
			continue
		var ammo_item := slot.inventory_item as AmmoItemPD
		if ammo_item == null or not ammo_item.matches_caliber(item_ref.ammo_item_name):
			continue
		_ammo_templates[ammo_item.name] = ammo_item
		_ammo_templates[item_ref.ammo_item_name] = ammo_item
		var per_item: int = maxi(ammo_item.reload_amount, 1)
		var quantity_needed: int = ceili(float(ammo_needed) / float(per_item))
		var quantity_used: int = mini(slot.quantity, quantity_needed)
		var ammo_used: int = per_item * quantity_used
		if quantity_used >= slot.quantity:
			inventory.remove_slot_data(slot)
		else:
			slot.quantity -= quantity_used
		ammo_loaded += ammo_used
		ammo_needed -= ammo_used
		inventory_changed = true
	if inventory_changed:
		inventory.inventory_updated.emit(inventory)
	return ammo_loaded


func return_ammo(item_ref: WieldableItemPD, amount: int) -> void:
	var inventory := get_inventory()
	if inventory == null or item_ref == null or amount <= 0:
		return

	# Project rule: every AmmoItemPD.reload_amount == 1, so "N rounds" is
	# quantity=N on a normal stack — never a single item with reload_amount=N.
	var ammo_item_template: AmmoItemPD = _ammo_templates.get(item_ref.ammo_item_name) as AmmoItemPD
	if ammo_item_template == null:
		for slot: InventorySlotPD in inventory.inventory_slots:
			if slot and slot.inventory_item is AmmoItemPD:
				var candidate := slot.inventory_item as AmmoItemPD
				if candidate.matches_caliber(item_ref.ammo_item_name):
					ammo_item_template = candidate
					_ammo_templates[item_ref.ammo_item_name] = ammo_item_template
					break

	if ammo_item_template == null:
		push_warning("Could not find ammo item template to return %d rounds of '%s'." % [amount, item_ref.ammo_item_name])
		return

	var new_slot := InventorySlotPD.new()
	new_slot.inventory_item = ammo_item_template
	new_slot.quantity = amount
	inventory.pick_up_slot_data(new_slot)


## Returns `amount` rounds of a specific AmmoItemPD resource path back into the player's inventory.
func return_ammo_by_path(ammo_path: String, amount: int = 1, item_ref: WieldableItemPD = null) -> bool:
	var inventory := get_inventory()
	if inventory == null or amount <= 0:
		return false
	var cleaned := ammo_path.strip_edges()
	var ammo_res: AmmoItemPD = null
	if not cleaned.is_empty() and cleaned.begins_with("res://") and not cleaned.contains("..") and ResourceLoader.exists(cleaned):
		ammo_res = load(cleaned) as AmmoItemPD
	if ammo_res == null and item_ref != null:
		return_ammo(item_ref, amount)
		return true
	if ammo_res == null:
		return false
	_ammo_templates[ammo_res.name] = ammo_res
	if item_ref != null:
		_ammo_templates[item_ref.ammo_item_name] = ammo_res
	var new_slot := InventorySlotPD.new()
	new_slot.inventory_item = ammo_res
	new_slot.quantity = amount
	return inventory.pick_up_slot_data(new_slot)



## True if any compatible magazine item (even empty) exists in pockets/backpack.
func has_any_compatible_magazine(item_ref: WieldableItemPD) -> bool:
	if item_ref == null:
		return false
	for inv in get_candidate_inventories():
		var seen: Array[InventorySlotPD] = []
		for slot: InventorySlotPD in inv.inventory_slots:
			if slot == null or slot.inventory_item == null or seen.has(slot):
				continue
			seen.append(slot)
			var mag := slot.inventory_item as AttachmentItemPD
			if mag != null and mag.attachment_slot == AttachmentItemPD.AttachmentSlot.MAGAZINE and mag.fits(item_ref):
				return true
	return false


## Finds the fullest compatible spare magazine in pockets/backpack with at least 1 round.
func find_best_spare_magazine(item_ref: WieldableItemPD) -> Dictionary:
	if item_ref == null:
		return {}
	var best: Dictionary = {}
	var best_rounds: int = 0
	for inv in get_candidate_inventories():
		var seen: Array[InventorySlotPD] = []
		for slot: InventorySlotPD in inv.inventory_slots:
			if slot == null or slot.inventory_item == null or seen.has(slot):
				continue
			seen.append(slot)
			var mag := slot.inventory_item as AttachmentItemPD
			if mag == null or mag.attachment_slot != AttachmentItemPD.AttachmentSlot.MAGAZINE:
				continue
			if not mag.fits(item_ref):
				continue
			var rounds := mag.loaded_rounds if mag.loaded_rounds >= 0 else mag.magazine_capacity
			if rounds > best_rounds:
				best_rounds = rounds
				best = {
					"inventory": inv,
					"slot": slot,
					"origin_index": slot.origin_index,
					"is_rotated": slot.is_rotated,
					"magazine": mag,
					"rounds": rounds,
				}
	return best


## Removes the selected spare magazine slot from inventory and returns an independent instance.
func take_spare_magazine(candidate: Dictionary) -> AttachmentItemPD:
	if candidate.is_empty():
		return null
	var inv := candidate.get("inventory") as CogitoInventory
	var slot := candidate.get("slot") as InventorySlotPD
	var mag := candidate.get("magazine") as AttachmentItemPD
	if inv == null or slot == null or mag == null:
		return null
	if inv.inventory_slots.find(slot) == -1:
		return null
	var instance := mag.duplicate_instance()
	if instance.loaded_rounds < 0:
		instance.loaded_rounds = instance.magazine_capacity
	inv.remove_slot_data(slot)
	return instance


## Stores a detached magazine back into inventory (prefers the slot vacated by the incoming mag).
func store_detached_magazine(
	magazine: AttachmentItemPD,
	preferred_inv: CogitoInventory = null,
	preferred_index: int = -1,
	preferred_rotated: bool = false
) -> bool:
	if magazine == null:
		return false
	var slot := InventorySlotPD.new()
	slot.inventory_item = magazine.duplicate_instance()
	slot.quantity = 1
	slot.is_rotated = preferred_rotated
	if preferred_inv != null and preferred_index >= 0 and preferred_index < preferred_inv.inventory_slots.size():
		if preferred_inv.inventory_slots[preferred_index] == null and preferred_inv.is_enough_space(slot, preferred_index, true):
			slot.origin_index = preferred_index
			preferred_inv.inventory_slots[preferred_index] = slot
			preferred_inv.add_adjacent_slots(preferred_index)
			preferred_inv.inventory_updated.emit(preferred_inv)
			return true
	var pockets := get_inventory()
	if pockets != null and pockets.pick_up_slot_data(slot):
		return true
	for inv in get_candidate_inventories():
		if inv != pockets and inv.pick_up_slot_data(slot):
			return true
	return false
