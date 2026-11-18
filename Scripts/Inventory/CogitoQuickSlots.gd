extends Node
class_name CogitoQuickslots

### This script directly references the player inventory a lot, so make sure that reference is set correctly before using.

## If true, the player can assign the same item to multiple quickslots.
@export var allow_multiple_quickslot_binds : bool = true
## When multiple wieldables are quickslotted, cycling will unequip the last wieldable found before cycling back to the first wieldable found
@export var allow_unequip_when_cycling_wieldables: bool = true
@export var quickslot_containers : Array[CogitoQuickslotContainer]
var player_interaction_component: PlayerInteractionComponent
var _equipment: CogitoEquipment

# var assigned_quickslots : Array[InventorySlotPD]
@export var inventory_reference : CogitoInventory:
	set(passed_inventory):
		if inventory_reference:
			if inventory_reference.unbind_quickslot_by_index.is_connected(on_unbind_quickslot_by_index):
				inventory_reference.unbind_quickslot_by_index.disconnect(on_unbind_quickslot_by_index)
			if inventory_reference.picked_up_new_inventory_item.is_connected(on_auto_quickslot_new_item):
				inventory_reference.picked_up_new_inventory_item.disconnect(on_auto_quickslot_new_item)
			if inventory_reference.inventory_updated.is_connected(on_inventory_updated):
				inventory_reference.inventory_updated.disconnect(on_inventory_updated)
		if _equipment and _equipment.changed_slot.is_connected(_on_equipment_changed):
			_equipment.changed_slot.disconnect(_on_equipment_changed)
		_equipment = null
		player_interaction_component = null
		inventory_reference = passed_inventory
		if inventory_reference == null:
			return
		CogitoGlobals.debug_log(true, "CogitoQuickSlots.gd", "Inventory reference (re)set!")
		
		# Connecting unbind signal from inventory
		inventory_reference.unbind_quickslot_by_index.connect(on_unbind_quickslot_by_index)
		inventory_reference.picked_up_new_inventory_item.connect(on_auto_quickslot_new_item)
		inventory_reference.inventory_updated.connect(on_inventory_updated)
		var owner := inventory_reference.owner
		if is_instance_valid(owner):
			if owner is CogitoPlayer:
				player_interaction_component = owner.player_interaction_component
			_equipment = owner.get("equipment") as CogitoEquipment
			if _equipment:
				_equipment.changed_slot.connect(_on_equipment_changed)
		
		
		set_inventory_quickslots(inventory_reference)
		
var inventory_is_open : bool


func _ready() -> void:
	# Connecting to unbind signal to enabling clearing of inventory slot reference on unbind.
	for quickslot in quickslot_containers:
		quickslot.quickslot_cleared.connect(unbind_quickslot)
	
	set_quickslot_focus(false) # Setting focus mode on quickslots to NONE on ready.


# Using this to either set up new inventory or load quickslot of existing inventory
func set_inventory_quickslots(passed_inventory: CogitoInventory) -> void:
	passed_inventory.assigned_quickslots.resize(quickslot_containers.size())
	on_inventory_updated(passed_inventory)


func on_inventory_updated(passed_inv: CogitoInventory) -> void:
	if passed_inv != inventory_reference:
		return
	CogitoGlobals.debug_log(true, "CogitoQuickSlots.gd", "on_inventory_updated called.")
	# Updating all quickslot containers using their assigned inventory slots.
	for i in quickslot_containers.size():
		var assigned := inventory_reference.assigned_quickslots[i]
		# An origin alone is not ownership: a weapon may now be inside a bag/stash.
		if assigned:
			var slot_id: StringName = &""
			for equipment_slot in CogitoEquipment.EQUIPMENT_ORIGIN:
				if CogitoEquipment.EQUIPMENT_ORIGIN[equipment_slot] == -10 - i:
					slot_id = equipment_slot
			if _equipment == null or _equipment.get_equipped(slot_id) != assigned:
				inventory_reference.assigned_quickslots[i] = null
		quickslot_containers[i].update_quickslot_data(inventory_reference.assigned_quickslots[i])
		if inventory_reference.assigned_quickslots[i] == null:
			quickslot_containers[i].set_empty_visual_state()


func _on_equipment_changed(slot_id: StringName) -> void:
	on_inventory_updated(inventory_reference)
	if not CogitoEquipment.EQUIPMENT_ORIGIN.has(slot_id):
		return
	var index := -10 - CogitoEquipment.EQUIPMENT_ORIGIN[slot_id]
	if index >= quickslot_containers.size():
		return
	var container := quickslot_containers[index]
	var equipped := _equipment.get_equipped(slot_id)
	if equipped != null:
		bind_to_quickslot(equipped, container)
	else:
		container.clear_this_quickslot()



func unbind_quickslot(quickslot_to_unbind: CogitoQuickslotContainer) -> void:
	# Finding the passed quickslot in the containers and saving it's index.
	var slot_index : int = quickslot_containers.find(quickslot_to_unbind, 0)
	
	if slot_index != -1:
		# Nulling out the inventory slot of the same index.
		inventory_reference.assigned_quickslots[slot_index] = null
	else:
		CogitoGlobals.debug_log(true, "CogitoQuickSlots.gd", "quickslot wasn't found in the quickslot_container array.")


func on_unbind_quickslot_by_index(passed_index: int) -> void:
	if passed_index != -1:
		quickslot_containers[passed_index].clear_this_quickslot()
		unbind_quickslot(quickslot_containers[passed_index])


func bind_to_quickslot(itemslot_to_bind: InventorySlotPD, quickslot_to_bind: CogitoQuickslotContainer):
	var slot_index : int = quickslot_containers.find(quickslot_to_bind, 0)
	
	if slot_index > -1:
		# Guard: Only allow binding the correct equipment weapon
		var expected_origin = -10 - slot_index
		if itemslot_to_bind.origin_index != expected_origin:
			CogitoGlobals.debug_log(true, "CogitoQuickSlots.gd", "Rejected quickslot bind: item not equipped in correct slot.")
			return
			
		if !allow_multiple_quickslot_binds:
			unbind_itemslot_from_quickslots(itemslot_to_bind)
		inventory_reference.assigned_quickslots[slot_index] = itemslot_to_bind
		quickslot_to_bind.update_quickslot_data(itemslot_to_bind)
		CogitoGlobals.debug_log(true, "CogitoQuickSlots.gd", "Assigned quickslot " + str(slot_index) + " to " + itemslot_to_bind.inventory_item.name )
	else:
		CogitoGlobals.debug_log(true, "CogitoQuickSlots.gd", "quickslot wasn't found in the quickslot_container array.")


func unbind_itemslot_from_quickslots(itemslot_to_unbind: InventorySlotPD):
	for quickslot in quickslot_containers:
		if quickslot.inventory_slot_reference == itemslot_to_unbind:
			unbind_quickslot(quickslot)
			quickslot.clear_this_quickslot()


func _unhandled_input(event):
	if inventory_reference == null or not self.visible:
		return
	
	if inventory_is_open:
		CogitoGlobals.debug_log(true, "CogitoQuickSlots.gd", "Inventory is open, no item used.")
		return
	
	if event.is_action_released("quickslot_1"):
		if inventory_reference.assigned_quickslots[0]:
			CogitoGlobals.debug_log(true, "CogitoQuickSlots.gd", "Using quickslot 1...")
			inventory_reference.use_slot_data(inventory_reference.assigned_quickslots[0].origin_index)
		else:
			CogitoGlobals.debug_log(true, "CogitoQuickSlots.gd", "Nothing assigned in quickslot 1...")
			return
	
	if event.is_action_released("quickslot_2"):
		if inventory_reference.assigned_quickslots[1]:
			CogitoGlobals.debug_log(true, "CogitoQuickSlots.gd", "Using quickslot 2...")
			inventory_reference.use_slot_data(inventory_reference.assigned_quickslots[1].origin_index)
		else:
			CogitoGlobals.debug_log(true, "CogitoQuickSlots.gd", "Nothing assigned in quickslot 2...")
			return
		
	if event.is_action_released("quickslot_3"):
		if inventory_reference.assigned_quickslots[2]:
			CogitoGlobals.debug_log(true, "CogitoQuickSlots.gd", "Using quickslot 3...")
			inventory_reference.use_slot_data(inventory_reference.assigned_quickslots[2].origin_index)
		else:
			CogitoGlobals.debug_log(true, "CogitoQuickSlots.gd", "Nothing assigned in quickslot 3...")
			return

	if event.is_action_released("quickslot_4"):
		if inventory_reference.assigned_quickslots[3]:
			CogitoGlobals.debug_log(true, "CogitoQuickSlots.gd", "Using quickslot 4...")
			inventory_reference.use_slot_data(inventory_reference.assigned_quickslots[3].origin_index)
		else:
			CogitoGlobals.debug_log(true, "CogitoQuickSlots.gd", "Nothing assigned in quickslot 4...")
			return
	
	if is_instance_valid(player_interaction_component) and player_interaction_component.can_cycle_quickslots:
		if event.is_action_released("quickslot_prev_wieldable"):
			_cycle_through_quickslotted_wieldables(false)
		elif event.is_action_released("quickslot_next_wieldable"):
			_cycle_through_quickslotted_wieldables(true)


func update_inventory_status(is_open: bool):
	inventory_is_open = is_open
	# Sets unhandled key input to the opposite of what is_open is.
	set_process_unhandled_input(!is_open)
	set_quickslot_focus(is_open)


func on_auto_quickslot_new_item(slot_data: InventorySlotPD) -> void:
	# Skip auto-quickslot binding entirely for items that are not equipped weapons
	if slot_data.origin_index > -10 or slot_data.origin_index < -13:
		return
		
	if !slot_data.inventory_item.can_auto_slot: # Checking if this item can auto slot.
		return
	
	for i in range(quickslot_containers.size()):
		if !quickslot_containers[i].item_reference:
			continue
		if quickslot_containers[i].item_reference.name == slot_data.inventory_item.name:
			CogitoGlobals.debug_log(true, "CogitoQuickSlots.gd", slot_data.inventory_item.name +
			" already in quickslot " + str(quickslot_containers[i].get_index()))
			return
	
	for i in range(quickslot_containers.size()):
		# Ensure the quickslot is empty before binding the new item
		if !quickslot_containers[i].inventory_slot_reference and !quickslot_containers[i].item_reference:
			if slot_data.inventory_item.slot_number == -1 or slot_data.inventory_item.slot_number == i+1:
				quickslot_containers[i].clear_this_quickslot()
				bind_to_quickslot(slot_data, quickslot_containers[i])
				CogitoGlobals.debug_log(true, "CogitoQuickSlots.gd", "Auto-quickslotted " + slot_data.inventory_item.name)
				return


func set_quickslot_focus(enabled:bool) -> void:
	if enabled:
		for i in range(quickslot_containers.size()):
			quickslot_containers[i].focus_mode = Control.FOCUS_ALL
	else:
		for i in range(quickslot_containers.size()):
			quickslot_containers[i].focus_mode = Control.FOCUS_NONE
	print("CogitoQuickSlots.gd: Set quickslot containers focus_all to ", enabled)


func _cycle_through_quickslotted_wieldables(cycle_up: bool) -> void:
	if player_interaction_component.is_changing_wieldables:
		return
		
	if player_interaction_component.is_carrying:
		CogitoGlobals.debug_log(true, "CogitoQuickSlots.gd", "Can't cycle wieldables while carrying.")
		return
	
	if player_interaction_component.interactable:
		for node: InteractionComponent in player_interaction_component.interactable.interaction_nodes:
			if node.input_map_action == "interact2" and not node.is_disabled:
				CogitoGlobals.debug_log(true, "CogitoQuickSlots.gd", "Looking at an interactable that" +
				" uses this input action eventdon't attempt to cycle wieldables")
				return

	var quickslotted_wieldable_indexes: Array[int] = []
	var current_wieldable_quickslot_index: int = -1
	var current_equipped_wieldable: WieldableItemPD = player_interaction_component.equipped_wieldable_item
	for i in range(quickslot_containers.size()):
		if !quickslot_containers[i].item_reference:
			continue
		# Find all quickslotted wieldable quickslot indexes, possibly for the current wieldable too, if quickslotted
		if quickslot_containers[i].item_reference == current_equipped_wieldable:
			current_wieldable_quickslot_index = i
			quickslotted_wieldable_indexes.append(i)
		elif quickslot_containers[i].item_reference is WieldableItemPD:
			quickslotted_wieldable_indexes.append(i)

	var quickslotted_wieldable_count: int = quickslotted_wieldable_indexes.size()
	if quickslotted_wieldable_count == 0: # No quickslotted wieldables, do nothing
		return
	
	if current_wieldable_quickslot_index == -1: # Not wielding
		if cycle_up:
			inventory_reference.use_slot_data(inventory_reference.assigned_quickslots[quickslotted_wieldable_indexes[0]].origin_index)
		else:
			inventory_reference.use_slot_data(inventory_reference.assigned_quickslots[quickslotted_wieldable_indexes[-1]].origin_index)
		return

	if quickslotted_wieldable_indexes.size() == 1: # Wielding the only quickslotted wieldable, unequip it
		current_equipped_wieldable.put_away()
		return

	# Cycle to the prev/next available quickslotted wieldable
	var cycle_to_index: int = -1
	if cycle_up:
		for i in range(quickslotted_wieldable_count):
			if quickslotted_wieldable_indexes[i] == current_wieldable_quickslot_index:
				if i == quickslotted_wieldable_count-1:
					if allow_unequip_when_cycling_wieldables:
						current_equipped_wieldable.put_away()
					else:
						cycle_to_index = 0
				else:
					cycle_to_index = quickslotted_wieldable_indexes[i+1]
				break
	else:
		for i in range(quickslotted_wieldable_count-1, -1, -1):
			if quickslotted_wieldable_indexes[i] == current_wieldable_quickslot_index:
				if i == 0:
					if allow_unequip_when_cycling_wieldables:
						current_equipped_wieldable.put_away()
					else:
						cycle_to_index = quickslotted_wieldable_count-1
				else:
					cycle_to_index = quickslotted_wieldable_indexes[i-1]
				break

	# Equip the cycled to wieldable
	if cycle_to_index != -1:
		inventory_reference.use_slot_data(inventory_reference.assigned_quickslots[cycle_to_index].origin_index)
