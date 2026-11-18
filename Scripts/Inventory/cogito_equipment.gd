extends Resource
class_name CogitoEquipment

signal changed_slot(slot_id: StringName)

const EQUIPMENT_ORIGIN: Dictionary[StringName, int] = {
	&"primary_1": -10,
	&"primary_2": -11,
	&"holster": -12,
	&"melee": -13
}

# The slots containing InventorySlotPD or null
@export var slots: Dictionary = {
	&"primary_1": null,
	&"primary_2": null,
	&"holster": null,
	&"melee": null,
	&"body_armor": null,
	&"helmet": null,
	&"eyewear": null,
	&"face_cover": null,
	&"earpiece": null,
	&"backpack": null
}

func can_equip(slot_id: StringName, slot_data: InventorySlotPD) -> bool:
	if slot_data == null or slot_data.inventory_item == null:
		return false
	# One equip slot holds one container instance; never absorb an ambiguous stack.
	if slot_data.has_ambiguous_container_quantity():
		return false
	var equipped_slot := get_equipped(slot_id)
	if equipped_slot and equipped_slot.inventory_item and equipped_slot.inventory_item.is_being_wielded:
		return false
		
	var item = slot_data.inventory_item
	
	match slot_id:
		&"primary_1", &"primary_2":
			return item is WieldableItemPD and item.get("weapon_slot") == 0 # WeaponSlot.PRIMARY
		&"holster":
			return item is WieldableItemPD and item.get("weapon_slot") == 1 # WeaponSlot.HOLSTER
		&"melee":
			return item is WieldableItemPD and item.get("weapon_slot") == 2 # WeaponSlot.MELEE
		&"body_armor":
			return item is GearItemPD and item.get("gear_slot") == 0 # GearSlot.BODY_ARMOR
		&"helmet":
			return item is GearItemPD and item.get("gear_slot") == 1 # GearSlot.HELMET
		&"eyewear":
			return item is GearItemPD and item.get("gear_slot") == 2 # GearSlot.EYEWEAR
		&"face_cover":
			return item is GearItemPD and item.get("gear_slot") == 3 # GearSlot.FACE_COVER
		&"earpiece":
			return item is GearItemPD and item.get("gear_slot") == 4 # GearSlot.EARPIECE
		&"backpack":
			return item is GearItemPD and item.get("gear_slot") == 5 # GearSlot.BACKPACK
			
	return false

func equip(slot_id: StringName, slot_data: InventorySlotPD) -> InventorySlotPD:
	if not can_equip(slot_id, slot_data):
		return slot_data # Return unchanged if we can't equip
		
	# .get(): equipment saved before a slot existed has no key for it.
	var displaced = slots.get(slot_id)
	slots[slot_id] = slot_data
	# Backpacks get their grid the first time they are worn.
	slot_data.ensure_contents()
	
	# Set slot origin_index to matching negative index if weapon, or -1 for gear
	if EQUIPMENT_ORIGIN.has(slot_id):
		slot_data.origin_index = EQUIPMENT_ORIGIN[slot_id]
	else:
		slot_data.origin_index = -1
		
	changed_slot.emit(slot_id)
	return displaced

func unequip(slot_id: StringName) -> InventorySlotPD:
	var slot_data = slots.get(slot_id)
	if slot_data:
		slots[slot_id] = null
		slot_data.origin_index = -1
		changed_slot.emit(slot_id)
	return slot_data

func get_equipped(slot_id: StringName) -> InventorySlotPD:
	return slots.get(slot_id)


## The grid inside the worn backpack, or null when no backpack is worn.
## Pass `host` (usually the player) to bind the grid to the node whose game
## context owns it, so item.use() from inside the bag targets the right node.
func get_backpack_contents(host: Node = null) -> CogitoInventory:
	var backpack: InventorySlotPD = get_equipped(&"backpack")
	if backpack == null:
		return null
	return backpack.ensure_contents(host)
