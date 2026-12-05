extends Node
class_name RaidContainerLoot
## Populates a parent CogitoContainer's 2D grid once from a RaidLootPool on a fresh raid.
## Skips rolling if the container already holds items (e.g. restored from a saved state).

@export var loot_pool: RaidLootPool
@export var deterministic_seed: int = 0

var _has_rolled: bool = false


func _ready() -> void:
	populate_if_empty.call_deferred()


func populate_if_empty() -> void:
	if _has_rolled or loot_pool == null:
		return
	var container := get_parent() as CogitoContainer
	if container == null or container.inventory_data == null:
		return
	_has_rolled = true

	var inv := container.inventory_data
	if inv.resource_path.begins_with("res://"):
		inv = inv.duplicate(true) as CogitoInventory
		container.inventory_data = inv
		inv.owner = container
		inv.apply_initial_inventory()

	for existing in inv.inventory_slots:
		if existing != null and existing.inventory_item != null and existing.quantity > 0:
			return

	var rng := RandomNumberGenerator.new()
	if deterministic_seed != 0:
		rng.seed = deterministic_seed
	else:
		rng.randomize()

	for slot in loot_pool.roll_entries(rng):
		inv.pick_up_slot_data(slot)
