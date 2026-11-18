extends RefCounted
class_name InventoryMove

## One atomic item move between two locations. A "location" is the same
## {owner, index} Dictionary the inventory UI already uses:
##   - owner: CogitoInventory  -> index is a grid slot index
##   - owner: CogitoEquipment  -> index is an equipment slot id
##
## can_move() only reads live data and works on shallow preview copies, so a
## rejected move leaves both locations untouched. move() validates first, then
## commits while owner/slot signals are blocked, and only publishes the
## inventory/equipment updates after the whole swap/merge has landed.

## Public entry points -------------------------------------------------------

static func can_move(source: Dictionary, target: Dictionary, slot: InventorySlotPD, rotated: bool) -> bool:
	return not _analyze(source, target, slot, rotated).is_empty()


static func move(source: Dictionary, target: Dictionary, slot: InventorySlotPD, rotated: bool, host: Node = null) -> bool:
	var analysis := _analyze(source, target, slot, rotated)
	if analysis.is_empty():
		return false

	var displaced: InventorySlotPD = analysis["displaced"]
	var blocked_objects := _block_signals(source, target, slot, displaced)
	var success := false
	if analysis["merge"]:
		success = _commit_merge(source, slot, displaced)
	else:
		success = _commit_swap(source, target, slot, rotated, displaced, host)
	_restore_signal_blocking(blocked_objects)

	# A failed commit rolled itself back, so its old state is already what the
	# UI is showing and nothing needs to be republished.
	if success:
		_publish(source, target, displaced if analysis["merge"] else null)
	return success


## Validation ---------------------------------------------------------------

## Returns an empty Dictionary when the move is invalid. Otherwise:
##   { "merge": bool, "displaced": InventorySlotPD or null }
## `displaced` is the item currently occupying the target (the swap partner),
## or the stack the source merges into.
static func _analyze(source: Dictionary, target: Dictionary, slot: InventorySlotPD, rotated: bool) -> Dictionary:
	if not _is_valid_location(source) or not _is_valid_location(target):
		return {}
	if slot == null or slot.inventory_item == null or slot.quantity <= 0 or slot.has_ambiguous_container_quantity():
		return {}
	if _is_wielded(slot):
		return {}
	# The UI can only move the item that really sits at the source location.
	if not _source_matches(source, slot):
		return {}
	# Same origin + same orientation changes nothing. Rotating in place is a
	# real move, so only the exact no-op is rejected here.
	if source["owner"] == target["owner"] and source["index"] == target["index"] \
			and slot.is_rotated == rotated:
		return {}

	if target["owner"] is CogitoInventory:
		return _analyze_inventory_target(source, target, slot, rotated)

	if target["owner"] is CogitoEquipment:
		return _analyze_equipment_target(source, target, slot, rotated)

	return {}


static func _analyze_inventory_target(source: Dictionary, target: Dictionary, slot: InventorySlotPD, rotated: bool) -> Dictionary:
	var target_inventory := target["owner"] as CogitoInventory
	var target_index: int = target["index"]
	if target_index < 0 or target_index >= target_inventory.inventory_slots.size():
		return {}

	var slot_at_target := target_inventory.get_slot_data(target_index)
	# Hovering the source's own cells is not an obstacle: the item may shift
	# into its own footprint or rotate in place. The preview below clears the
	# source before asking the fit rule, so treat this cell as empty.
	if slot_at_target == slot:
		slot_at_target = null

	# Stacking does not need a footprint check: the source stack disappears into
	# the target stack, so only the merge rule and the wielded guard apply.
	if slot_at_target != null and slot_at_target.can_fully_merge_with(slot):
		if _is_wielded(slot_at_target):
			return {}
		return {"merge": true, "displaced": slot_at_target}

	# A backpack grid may never receive another container, and no bag may ever be
	# dropped into its own child grid (which would make it its own parent).
	if target_inventory.is_container_contents and slot.is_container():
		return {}
	if target_inventory == slot.contents:
		return {}

	var preview := _preview_inventory(target_inventory)
	# Same-grid moves overlap their own old cells, so clear the source from the
	# preview before asking the real fit rule.
	if source["owner"] == target["owner"]:
		preview.null_out_slots(slot)

	var moved_preview := _preview_slot(slot, rotated, target_index)
	if not preview.is_enough_space(moved_preview, target_index, false):
		return {}

	var displaced := preview.get_item_to_swap(moved_preview, target_index)
	if displaced == slot:
		return {}
	if displaced != null:
		if _is_wielded(displaced):
			return {}
		# A swap has to be legal in both directions. The outgoing item must fit
		# back into the source, otherwise one item would be left in the cursor.
		if not _can_place_at_source(source, target, slot, displaced, rotated):
			return {}

	return {"merge": false, "displaced": displaced}


static func _analyze_equipment_target(source: Dictionary, target: Dictionary, slot: InventorySlotPD, rotated: bool) -> Dictionary:
	var target_equipment := target["owner"] as CogitoEquipment
	if not _equipment_can_receive(target_equipment, target["index"], slot):
		return {}

	var displaced := target_equipment.get_equipped(target["index"])
	if displaced == slot:
		return {}
	if displaced != null:
		if _is_wielded(displaced):
			return {}
		if not _can_place_at_source(source, target, slot, displaced, rotated):
			return {}

	return {"merge": false, "displaced": displaced}


## True when `displaced` can go back to the source after `slot` has moved to
## the target. Same-grid swaps have to reserve the moved item's new cells in the
## source preview first.
static func _can_place_at_source(source: Dictionary, target: Dictionary, slot: InventorySlotPD, displaced: InventorySlotPD, rotated: bool) -> bool:
	if displaced == null:
		return true
	if _is_wielded(displaced):
		return false

	var source_owner: Variant = source["owner"]
	if source_owner is CogitoEquipment:
		return _equipment_can_receive(source_owner, source["index"], displaced)

	var source_inventory := source_owner as CogitoInventory
	if source_inventory.is_container_contents and displaced.is_container():
		return false
	# Swapping a bag back into its own child grid is the same nesting error from
	# the other direction, so reject it before anything is removed.
	if source_inventory == displaced.contents:
		return false

	var preview := _preview_inventory(source_inventory)
	preview.null_out_slots(slot)
	# Only the same grid needs the outgoing item's old cells cleared and the
	# moved item pre-placed; a cross-grid source stays empty until the commit.
	if target["owner"] == source_owner:
		var target_index: int = target["index"]
		preview.null_out_slots(displaced)
		var moved_preview := _preview_slot(slot, rotated, target_index)
		preview.inventory_slots[target_index] = moved_preview
		preview.add_adjacent_slots(target_index)

	# pickup = true: the outgoing item may not overlap anything left behind.
	var source_index: int = source["index"]
	return preview.is_enough_space(displaced, source_index, true)


static func _equipment_can_receive(equipment: CogitoEquipment, slot_id: Variant, slot: InventorySlotPD) -> bool:
	if equipment == null or slot == null or slot.inventory_item == null:
		return false
	if equipment is AttachmentEquipment:
		var attachment_equipment := equipment as AttachmentEquipment
		# Attachments are single objects, and a weapon being held cannot be modded.
		if slot.quantity != 1:
			return false
		if _is_wielded(_weapon_slot(attachment_equipment.weapon_item)):
			return false
	return equipment.can_equip(slot_id, slot)


## Commit --------------------------------------------------------------------

static func _commit_merge(source: Dictionary, slot: InventorySlotPD, target_slot: InventorySlotPD) -> bool:
	if target_slot == null:
		return false
	var quantity_before := target_slot.quantity
	target_slot.fully_merge_with(slot)
	if _remove_source_slot(source, slot) == null:
		target_slot.quantity = quantity_before
		return false
	return true


static func _commit_swap(source: Dictionary, target: Dictionary, slot: InventorySlotPD, rotated: bool, displaced: InventorySlotPD, host: Node) -> bool:
	var original_rotation: bool = slot.is_rotated
	var moved := _remove_source_slot(source, slot)
	if moved == null:
		return false
	moved.is_rotated = rotated

	if target["owner"] is CogitoInventory:
		return _commit_into_inventory(source, target, moved, displaced, original_rotation)
	return _commit_into_equipment(source, target, moved, displaced, original_rotation, host)


static func _commit_into_inventory(source: Dictionary, target: Dictionary, moved: InventorySlotPD, displaced: InventorySlotPD, original_rotation: bool) -> bool:
	var target_inventory := target["owner"] as CogitoInventory
	var target_index: int = target["index"]
	# Remember where the hovered item really started. The hovered cell can be
	# any cell of its footprint, so target_index is not its origin.
	var displaced_origin: int = displaced.origin_index if displaced != null else -1
	# The moved bag's contents still point at the host it came from, which is
	# the host any item swapped back into that source equipment slot must keep.
	var source_host := _contents_host(moved)

	# Take the outgoing item out first so the incoming footprint can reuse any
	# of its cells (a plain swap of two differently sized items).
	if displaced != null:
		target_inventory.null_out_slots(displaced)
	moved.origin_index = target_index
	target_inventory.inventory_slots[target_index] = moved
	target_inventory.add_adjacent_slots(target_index)

	if displaced != null and not _place_back_at_source(source, displaced, source_host):
		# Roll back to the exact cells the swapped item occupied, not to the
		# hovered cell. A failed move must leave both stores as they were.
		target_inventory.null_out_slots(moved)
		if displaced_origin >= 0 and displaced_origin < target_inventory.inventory_slots.size():
			displaced.origin_index = displaced_origin
			target_inventory.inventory_slots[displaced_origin] = displaced
			target_inventory.add_adjacent_slots(displaced_origin)
		moved.is_rotated = original_rotation
		_restore_at_source(source, moved, source_host)
		return false

	# The item now lives in this grid, so its contents grid follows that grid's
	# owner (player, corpse, stash...). do not leave the previous host bound.
	_bind_contents_to_host(moved, target_inventory.owner)
	return true


static func _commit_into_equipment(source: Dictionary, target: Dictionary, moved: InventorySlotPD, displaced: InventorySlotPD, original_rotation: bool, host: Node) -> bool:
	var target_equipment := target["owner"] as CogitoEquipment
	# Captured before the target rebinds it: this is the host the source
	# equipment slot belongs to, so anything swapped back there must keep it.
	var source_host := _contents_host(moved)
	# equip() returns whatever it displaced. Never ignore it: that return value
	# is the item that has to go back to the source.
	var returned: InventorySlotPD = target_equipment.equip(target["index"], moved)
	if not _equipment_holds(target_equipment, target["index"], moved):
		moved.is_rotated = original_rotation
		_restore_at_source(source, moved, source_host)
		return false

	# Equipment is a Resource with no owner of its own, so the UI passes the
	# host it already uses for that panel (the player, or the looted owner).
	_bind_contents_to_host(moved, host)

	var outgoing: InventorySlotPD = returned if returned != null else displaced
	if outgoing == null:
		return true

	if not _place_back_at_source(source, outgoing, source_host):
		# Put the target slot back the way it was, then restore the source item.
		target_equipment.unequip(target["index"])
		var restored := target_equipment.equip(target["index"], outgoing)
		if restored != null and not _equipment_holds(target_equipment, target["index"], outgoing):
			push_warning("InventoryMove: target rollback could not restore the displaced item.")
		moved.is_rotated = original_rotation
		_restore_at_source(source, moved, source_host)
		return false

	return true


## Returns the slot that left the source, or null when the source no longer
## holds the expected item. AttachmentEquipment hands back a fresh wrapper for
## the detached attachment, so callers must use the return value.
static func _remove_source_slot(source: Dictionary, slot: InventorySlotPD) -> InventorySlotPD:
	var source_owner: Variant = source["owner"]
	if source_owner is CogitoInventory:
		source_owner.null_out_slots(slot)
		return slot
	var removed := source_owner.unequip(source["index"]) as InventorySlotPD
	if removed == null:
		return null
	return removed


static func _place_back_at_source(source: Dictionary, slot: InventorySlotPD, source_host: Node = null) -> bool:
	var source_owner: Variant = source["owner"]
	if source_owner is CogitoInventory:
		slot.origin_index = source["index"]
		source_owner.inventory_slots[source["index"]] = slot
		source_owner.add_adjacent_slots(source["index"])
		_bind_contents_to_host(slot, source_owner.owner)
		return true

	# Equipment has no owner of its own. `source_host` is the host the moved
	# item came from (captured before the target rebound it); with no caller
	# hint, fall back to whatever host this slot's contents already had.
	var host_to_bind: Node = source_host if source_host != null else _contents_host(slot)
	var leftover: InventorySlotPD = source_owner.equip(source["index"], slot)
	if leftover == null and _equipment_holds(source_owner, source["index"], slot):
		_bind_contents_to_host(slot, host_to_bind)
		return true
	return false


## Best-effort rollback used only after an equip() unexpectedly rejected an
## already-validated item.
static func _restore_at_source(source: Dictionary, slot: InventorySlotPD, source_host: Node = null) -> void:
	if _place_back_at_source(source, slot, source_host):
		return
	push_warning("InventoryMove: could not restore item to its source after a failed move.")


## Publishing ---------------------------------------------------------------

static func _block_signals(source: Dictionary, target: Dictionary, slot: InventorySlotPD, displaced: InventorySlotPD) -> Dictionary:
	var blocked: Dictionary = {}
	_block_object(blocked, source["owner"])
	_block_object(blocked, target["owner"])
	_block_object(blocked, slot)
	_block_object(blocked, displaced)
	# AttachmentEquipment mirrors a weapon's owner inventory and re-emits
	# inventory_updated from inside equip()/unequip(), so that grid has to be
	# blocked too or it would repaint mid-commit.
	_block_owner_inventory(blocked, source["owner"])
	_block_owner_inventory(blocked, target["owner"])
	return blocked


static func _block_owner_inventory(blocked: Dictionary, owner: Variant) -> void:
	if owner == null or owner is CogitoInventory:
		return
	var mirrored: Variant = owner.get("inventory")
	if mirrored is CogitoInventory:
		_block_object(blocked, mirrored)


static func _block_object(blocked: Dictionary, object: Variant) -> void:
	if object == null or blocked.has(object):
		return
	blocked[object] = object.is_blocking_signals()
	object.set_block_signals(true)


static func _restore_signal_blocking(blocked: Dictionary) -> void:
	for object in blocked.keys():
		if is_instance_valid(object):
			object.set_block_signals(blocked[object])


static func _publish(source: Dictionary, target: Dictionary, changed_stack: InventorySlotPD = null) -> void:
	var inventories: Array[CogitoInventory] = []
	var equipment_slots: Dictionary = {}

	_collect_publish_targets(source["owner"], source["index"], inventories, equipment_slots)
	_collect_publish_targets(target["owner"], target["index"], inventories, equipment_slots)

	# A merge changed a stack's quantity while its slot signal was blocked.
	if changed_stack != null and is_instance_valid(changed_stack) and not changed_stack.is_blocking_signals():
		changed_stack.stack_has_changed.emit()

	# Equipment first: quickslot/equipment consumers can reconcile before the
	# grids repaint.
	for equipment in equipment_slots.keys():
		if is_instance_valid(equipment) and not equipment.is_blocking_signals():
			var slot_ids: Array = equipment_slots[equipment]
			for slot_id in slot_ids:
				equipment.changed_slot.emit(slot_id)
	for inventory in inventories:
		if is_instance_valid(inventory) and not inventory.is_blocking_signals():
			inventory.inventory_updated.emit(inventory)


static func _collect_publish_targets(owner: Variant, index: Variant, inventories: Array[CogitoInventory], equipment_slots: Dictionary) -> void:
	if owner is CogitoInventory:
		if not inventories.has(owner):
			inventories.append(owner)
		return

	if owner is CogitoEquipment:
		if not equipment_slots.has(owner):
			equipment_slots[owner] = []
		var slot_ids: Array = equipment_slots[owner]
		if not slot_ids.has(index):
			slot_ids.append(index)
		# AttachmentEquipment also mirrors its weapon's owner inventory (pockets).
		var mirrored_inventory: Variant = owner.get("inventory")
		if mirrored_inventory is CogitoInventory and not inventories.has(mirrored_inventory):
			inventories.append(mirrored_inventory)


## Small helpers -------------------------------------------------------------

static func _is_valid_location(location: Dictionary) -> bool:
	if location.is_empty() or not location.has("owner") or not location.has("index"):
		return false
	var owner: Variant = location["owner"]
	var index_type := typeof(location["index"])
	if owner is CogitoInventory:
		return index_type == TYPE_INT
	return owner is CogitoEquipment and index_type in [TYPE_STRING, TYPE_STRING_NAME]


static func _source_matches(source: Dictionary, slot: InventorySlotPD) -> bool:
	var owner: Variant = source["owner"]
	var index: Variant = source["index"]
	if owner is CogitoInventory:
		if typeof(index) != TYPE_INT:
			return false
		var source_index: int = index
		if source_index < 0 or source_index >= owner.inventory_slots.size():
			return false
		if slot.origin_index != source_index:
			return false
		return owner.inventory_slots[source_index] == slot
	return owner.get_equipped(index) == slot


static func _is_wielded(slot: InventorySlotPD) -> bool:
	if slot == null or slot.inventory_item == null:
		return false
	if slot.inventory_item.is_being_wielded:
		return true
	var player: Variant = CogitoSceneManager._current_player_node
	if player == null:
		return false
	var interaction: Variant = player.get("player_interaction_component")
	if interaction == null:
		return false
	return interaction.equipped_wieldable_item == slot.inventory_item


static func _equipment_holds(equipment: CogitoEquipment, slot_id: Variant, slot: InventorySlotPD) -> bool:
	var equipped := equipment.get_equipped(slot_id)
	if equipped == null or slot == null:
		return false
	# AttachmentEquipment returns a fresh wrapper after a rebuild, so compare
	# the underlying attachment item; every other equipment stores the slot
	# instance itself.
	if equipment is AttachmentEquipment:
		return equipped.inventory_item == slot.inventory_item
	return equipped == slot


static func _weapon_slot(weapon: WieldableItemPD) -> InventorySlotPD:
	var slot := InventorySlotPD.new()
	slot.inventory_item = weapon
	return slot


## A moved container keeps its contents grid, but that grid now belongs to the
## node that owns its new container. Never leave the previous host bound.
static func _bind_contents_to_host(slot: InventorySlotPD, host: Node) -> void:
	if slot == null or not slot.is_container():
		return
	var contents: CogitoInventory = slot.ensure_contents(host)
	if contents != null:
		contents.owner = host


## Host a bag's contents grid is bound to, or null when it is not a bag or has
## no grid yet. Captured before a target rebinds it, so the opposite side of a
## swap can keep the host it really belongs to.
static func _contents_host(slot: InventorySlotPD) -> Node:
	if slot == null or not slot.is_container() or slot.contents == null:
		return null
	return slot.contents.owner


static func _preview_inventory(inventory: CogitoInventory) -> CogitoInventory:
	var preview := inventory.duplicate(false) as CogitoInventory
	preview.inventory_slots = inventory.inventory_slots.duplicate()
	return preview


static func _preview_slot(slot: InventorySlotPD, rotated: bool, index: int) -> InventorySlotPD:
	var preview := slot.duplicate(false) as InventorySlotPD
	preview.is_rotated = rotated
	preview.origin_index = index
	return preview
