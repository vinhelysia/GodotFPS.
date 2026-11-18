extends Resource
class_name InventorySlotPD

const MAX_STACK_SIZE : int = 99

signal stack_has_changed

@export var inventory_item : InventoryItemPD
#@export_range(1, MAX_STACK_SIZE) var quantity : int = 1: set = set_quantity
@export var quantity : int = 1:
	set(value):
		quantity = value
		stack_has_changed.emit()
	
@export var origin_index = -1
@export var is_rotated: bool = false
## Items stored inside this item (backpack). Null until the item is first equipped.
## Contents belong to this slot instance, never to the shared item resource, so two
## backpacks of the same type keep separate contents. A slot that is moved keeps its
## contents; do not keep two live copies of one slot (duplicate() shares this grid).
@export var contents: CogitoInventory


func get_effective_size() -> Vector2i:
	if not inventory_item:
		return Vector2i(1, 1)
	var s := Vector2i(inventory_item.item_size)
	return Vector2i(s.y, s.x) if is_rotated else s


func is_container() -> bool:
	var gear := inventory_item as GearItemPD
	return gear != null and gear.container_size.x > 0 and gear.container_size.y > 0


## A container is one instance in one slot. Quantity 2 means a save/UI path
## duplicated or split one; accepting it would put two bags in one slot or
## consume two into one equip slot. Reject instead of clamping so nothing is lost.
func has_ambiguous_container_quantity() -> bool:
	return is_container() and quantity != 1


## Containers are one-per-slot even if an item resource accidentally marks them
## stackable: every copy needs its own contents grid.
func can_stack() -> bool:
	return inventory_item != null and inventory_item.is_stackable \
			and inventory_item.stack_size > 0 and not is_container()


## Returns the grid inside this item, creating an empty one on first use.
## Returns null when the item is not a container.
##
## Starter contents are never applied here: a newly instantiated backpack starts
## empty. Pass `host` to attach the new grid to the node that owns the inventory.
func ensure_contents(host: Node = null) -> CogitoInventory:
	if not is_container():
		return null
	if contents == null:
		var size: Vector2i = (inventory_item as GearItemPD).container_size
		contents = CogitoInventory.new()
		contents.grid = true
		contents.is_container_contents = true
		contents.inventory_size = size
		contents.inventory_slots.resize(size.x * size.y)
	# Keep the item-grid rules even on contents loaded from an older save.
	contents.grid = true
	contents.is_container_contents = true
	if host != null:
		contents.owner = host
	return contents


## Rebinds the contents grid (creating it empty if needed) to the node whose
## inventory/equipment now shows this item. Use after moving a container to a
## new host so use_slot_data()/item.use() receive the right game context.
func bind_contents_owner(host: Node) -> void:
	ensure_contents(host)


func is_origin(index):
	return origin_index == index

func set_quantity(value: int):
	if is_container():
		quantity = 1
		return

	quantity = value

	if inventory_item == null:
		quantity = 1
		return

	if quantity > 1 and not inventory_item.is_stackable:
		quantity = 1
		CogitoGlobals.debug_log(true, "InventorySlot.gd", "%s is not stackable, setting quantity to 1" % inventory_item.name )


func is_same_item(other_slot_data: InventorySlotPD) -> bool:
	if inventory_item == null or other_slot_data.inventory_item == null:
		return false
	return inventory_item == other_slot_data.inventory_item \
			or inventory_item.name == other_slot_data.inventory_item.name


func can_merge_with(other_slot_data: InventorySlotPD) -> bool:
	if other_slot_data == null or not can_stack() or not other_slot_data.can_stack():
		return false
	return is_same_item(other_slot_data) and quantity < inventory_item.stack_size


func can_fully_merge_with(other_slot_data: InventorySlotPD) -> bool:
	if other_slot_data == null or not can_stack() or not other_slot_data.can_stack():
		return false
	return is_same_item(other_slot_data) \
			and quantity + other_slot_data.quantity <= inventory_item.stack_size


func fully_merge_with(other_slot_data: InventorySlotPD):
	# Callers already checked can_merge_with()/can_fully_merge_with(), but this
	# guard makes a bypassed container merge harmless too.
	if other_slot_data == null or not can_stack() or not other_slot_data.can_stack():
		return
	quantity += other_slot_data.quantity


func create_single_slot_data(index: int) -> InventorySlotPD:
	var new_slot_data = duplicate()
	new_slot_data.origin_index = index
	new_slot_data.quantity = 1
	quantity -= 1
	return new_slot_data
	
	
func create_single_slot_data_gamepad_drop(index: int) -> InventorySlotPD:
	var new_slot_data = duplicate()
	new_slot_data.origin_index = index
	new_slot_data.quantity = 1
	return new_slot_data


## Deep copy for save/gamestate snapshots: the result owns an independent
## contents grid and independent weapon/magazine state, so changing either
## side cannot change the other. Plain item resources are shared because they
## are read-only data; only per-instance state is duplicated.
##
## `clones` is shared with CogitoInventory.clone_for_snapshot(). The copy is
## registered before the contents are traversed, so a contents graph that points
## back at this slot resolves to the copy instead of recursing or copying live data.
func clone_for_snapshot(clones: Dictionary = {}) -> InventorySlotPD:
	if clones.has(self):
		return clones[self]
	var copy := duplicate(false) as InventorySlotPD
	if copy == null:
		return null
	clones[self] = copy
	copy.inventory_item = clone_item_for_snapshot(inventory_item)
	copy.contents = null
	if contents != null:
		copy.contents = contents.clone_for_snapshot(clones)
	return copy


## Clones item state that is allowed to differ per slot. Weapons keep their
## mechanical/attachment state on the resource, and a magazine keeps its rounds
## per instance. Other item resources are shared.
static func clone_item_for_snapshot(item: InventoryItemPD) -> InventoryItemPD:
	if item == null:
		return null
	var wieldable := item as WieldableItemPD
	if wieldable != null:
		return clone_wieldable_item(wieldable)
	var attachment := item as AttachmentItemPD
	if attachment != null and (attachment.attachment_slot == AttachmentItemPD.AttachmentSlot.MAGAZINE or not attachment.part_slots.is_empty() or not attachment.child_parts.is_empty()):
		return attachment.duplicate_instance()
	return item


## One shared copy rule for inventory pickup and snapshots. duplicate(false)
## shares nested Dictionaries, so attachments/mechanical state are copied
## explicitly; live wield references from the source are cleared.
static func clone_wieldable_item(source_item: WieldableItemPD) -> WieldableItemPD:
	var item_copy := source_item.duplicate(false) as WieldableItemPD
	if item_copy == null:
		return source_item
	item_copy.set_firearm_mechanical_state(source_item.get_firearm_mechanical_state())
	item_copy.attachments = {}
	item_copy.set_attachments(source_item.get_attachments())
	item_copy.player_interaction_component = null
	item_copy.is_being_wielded = false
	item_copy.wielded_item = null
	return item_copy
