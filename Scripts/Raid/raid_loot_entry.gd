extends Resource
class_name RaidLootEntry
## Single weighted item entry inside a RaidLootPool.

@export var item: InventoryItemPD
@export_range(0.1, 100.0, 0.1) var weight: float = 10.0
@export_range(1, 60, 1) var min_quantity: int = 1
@export_range(1, 60, 1) var max_quantity: int = 1
