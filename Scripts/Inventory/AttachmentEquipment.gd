extends CogitoEquipment
class_name AttachmentEquipment

## Presents ONE weapon's attachments as a CogitoEquipment so the modding panel
## can reuse EquipmentSlotUI / collect_equipment_slots() / the grabbed-slot
## cursor / inventory_interface's _on_equipment_slot_pressed() verbatim.
##
## The weapon item is the source of truth (WieldableItemPD.attachments); the
## inherited `slots` dict is just a rebuilt view of it, so get_equipped() works
## unchanged. Bind it to a weapon with bind() before showing the panel.

## Index = AttachmentItemPD.AttachmentSlot enum value. Append-only.
const SLOT_IDS: Array[StringName] = [&"optic", &"muzzle", &"grip", &"stock", &"magazine"]

var weapon_item: WieldableItemPD
## Where stripped magazine rounds go, and where attachments are dragged from.
var inventory: CogitoInventory


func bind(new_weapon: WieldableItemPD, new_inventory: CogitoInventory) -> void:
	weapon_item = new_weapon
	inventory = new_inventory
	rebuild()


## Refreshes the `slots` view from the weapon. Call after any external change
## (e.g. the X-key quick-detach) to resync the panel.
func rebuild() -> void:
	_get_equipment_rules().call("rebuild_attachment_slots", self)


func can_equip(slot_id: StringName, slot_data: InventorySlotPD) -> bool:
	return _get_equipment_rules().call("can_equip_attachment", self, slot_id, slot_data)


func equip(slot_id: StringName, slot_data: InventorySlotPD) -> InventorySlotPD:
	return _get_equipment_rules().call("equip_attachment", self, slot_id, slot_data) as InventorySlotPD


func unequip(slot_id: StringName) -> InventorySlotPD:
	return _get_equipment_rules().call("unequip_attachment", self, slot_id) as InventorySlotPD


func compatible_address(item: AttachmentItemPD) -> StringName:
	return _get_equipment_rules().call("compatible_attachment_address", self, item)
