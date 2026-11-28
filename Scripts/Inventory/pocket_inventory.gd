extends CogitoInventory
class_name PocketInventory

@export var pocket_size: Vector2i = Vector2i(2, 2)

func _init() -> void:
	super()
	grid = true
	inventory_size = Vector2i(pocket_size.x * 2, pocket_size.y)
	# Resize slots to 8 (2 pockets of 2x2 = 4x2 = 8 slots)
	inventory_slots.resize(inventory_size.x * inventory_size.y)

func is_enough_space(grabbed_slot_data: InventorySlotPD, to_place_index: int, pickup: bool) -> bool:
	return _get_grid_rules().call("is_enough_pocket_space", self, grabbed_slot_data, to_place_index, pickup, pocket_size)


## The equipment resource of the node that owns these pockets, if any.
func _get_equipment() -> CogitoEquipment:
	if not is_instance_valid(owner):
		return null
	return owner.get("equipment") as CogitoEquipment


## The grid inside the worn backpack. Binding it to `owner` makes item.use()
## calls from that grid target the player, not whatever host equipped the bag.
func _get_backpack_contents() -> CogitoInventory:
	var equipment := _get_equipment()
	if equipment == null:
		return null
	return equipment.get_backpack_contents(owner)


func use_slot_data(index: int):
	# Check if index is a sentinel value
	if index < 0:
		var matched_slot_id: StringName = &""
		# We look up CogitoEquipment via class name or load it
		var cogito_equipment_script = load("res://Scripts/Inventory/cogito_equipment.gd")
		if cogito_equipment_script:
			var origins = cogito_equipment_script.EQUIPMENT_ORIGIN
			for slot_id in origins:
				if origins[slot_id] == index:
					matched_slot_id = slot_id
					break
		
		if matched_slot_id != &"":
			var player_equip := _get_equipment()
			if player_equip:
				var slot_data = player_equip.get_equipped(matched_slot_id)
				if slot_data and slot_data.inventory_item:
					slot_data.inventory_item.use(owner)
		return
	
	super(index)


func can_pick_up_slot_data(slot_data: InventorySlotPD) -> bool:
	return _get_grid_rules().call("can_pick_up_into_pockets", self, slot_data, _get_equipment(), _get_backpack_contents())


func pick_up_slot_data(slot_data: InventorySlotPD) -> bool:
	if not slot_data or not slot_data.inventory_item or slot_data.quantity <= 0:
		return false
	# Reject before the auto-equip branches: equipping one slot must not absorb
	# quantity 2, and rejecting must leave the incoming slot untouched.
	if slot_data.has_ambiguous_container_quantity():
		return false
	var equipment := _get_equipment()
	if equipment != null:
		var chosen_slot: StringName = _get_grid_rules().call("resolve_auto_equip_slot", equipment, slot_data)
		if chosen_slot != &"":
			var item: InventoryItemPD = slot_data.inventory_item
			var prepared_slot: InventorySlotPD = _prepare_slot_for_inventory(slot_data) if item is WieldableItemPD else (slot_data.duplicate() as InventorySlotPD)
			if prepared_slot != null and equipment.can_equip(chosen_slot, prepared_slot):
				equipment.equip(chosen_slot, prepared_slot)
				if item is GearItemPD:
					# The bag (and its grid) now belongs to this host context.
					prepared_slot.bind_contents_owner(owner)
				slot_data.quantity = 0
				inventory_updated.emit(self)
				picked_up_new_inventory_item.emit(prepared_slot)
				return true

	return super(slot_data)


## Pockets fill first, then the worn backpack. The base class calls this for
## whatever did not fit, so only reduce slot_data.quantity by what the bag took.
func pick_up_overflow(slot_data: InventorySlotPD) -> void:
	var backpack := _get_backpack_contents()
	if backpack == null or backpack == self:
		return
	# Peek first so a full backpack does not emit a second "unable to pick up" hint.
	if backpack.can_pick_up_slot_data(slot_data):
		backpack.pick_up_slot_data(slot_data)
