extends Resource
class_name CogitoEquipment

signal changed_slot(slot_id: StringName)

const _EQUIPMENT_RULES_SCRIPT := preload("res://Scripts/Inventory/EquipmentRules.cs")

static var _equipment_rules: RefCounted = null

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


static func _get_equipment_rules() -> RefCounted:
	if _equipment_rules == null:
		_equipment_rules = _EQUIPMENT_RULES_SCRIPT.new()
	return _equipment_rules


func can_equip(slot_id: StringName, slot_data: InventorySlotPD) -> bool:
	return _get_equipment_rules().call("can_equip", self, slot_id, slot_data)


func equip(slot_id: StringName, slot_data: InventorySlotPD) -> InventorySlotPD:
	return _get_equipment_rules().call("equip", self, slot_id, slot_data) as InventorySlotPD


func unequip(slot_id: StringName) -> InventorySlotPD:
	return _get_equipment_rules().call("unequip", self, slot_id) as InventorySlotPD


func get_equipped(slot_id: StringName) -> InventorySlotPD:
	return slots.get(slot_id)


## The grid inside the worn backpack, or null when no backpack is worn.
## Pass `host` (usually the player) to bind the grid to the node whose game
## context owns it, so item.use() from inside the bag targets the right node.
func get_backpack_contents(host: Node = null) -> CogitoInventory:
	return _get_equipment_rules().call("get_backpack_contents", self, host) as CogitoInventory
