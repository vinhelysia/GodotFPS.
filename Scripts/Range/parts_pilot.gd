extends "res://Scripts/Range/shooting_range.gd"
## Isolated project-design pilot; campaign/default AK assets are unchanged.
const PILOT := "res://Scene/Items/Attachments/PartsPilot/ak47_parts_pilot.tres"
const RAIL := "res://Scene/Items/Attachments/PartsPilot/optic_rail.tres"
const OPTIC := "res://Scene/Items/Attachments/elcan_specter_item.tres"
var pilot_item: WieldableItemPD

func _ready() -> void:
	await super._ready()
	pilot_item = InventorySlotPD.clone_wieldable_item(load(PILOT))
	var weapon_slot := InventorySlotPD.new()
	weapon_slot.inventory_item = pilot_item
	weapon_slot.quantity = 1
	assert(player.equipment.equip(&"primary_1", weapon_slot) == null)
	for slot in player.inventory_data.inventory_slots.duplicate():
		if slot != null and slot.inventory_item is AmmoItemPD and slot.inventory_item.name != pilot_item.ammo_item_name:
			player.inventory_data.remove_slot_data(slot)
	for path in [RAIL, OPTIC]:
		var slot := InventorySlotPD.new()
		slot.inventory_item = InventorySlotPD.clone_item_for_snapshot(load(path))
		slot.quantity = 1
		assert(player.inventory_data.pick_up_slot_data(slot))


func _process(_delta: float) -> void:
	var hud := player.get_node(player.player_hud) as CogitoPlayerHudManager
	$RangeHUD.visible = not hud.inventory_interface.is_inventory_open
