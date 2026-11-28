extends RefCounted
class_name InventoryMove

## Thin GDScript boundary for the inventory UI. The transaction rules (validate,
## atomic commit, rollback and signal publishing) live in
## InventoryMoveTransaction.cs. This facade keeps the static call surface that
## inventory_interface.gd and the fixtures use until the UI itself is ported.
##
## A "location" is the {owner, index} Dictionary the inventory UI already uses:
##   - owner: CogitoInventory -> index is a grid slot index
##   - owner: CogitoEquipment -> index is an equipment slot id

const _TRANSACTION_SCRIPT := preload("res://Scripts/Inventory/InventoryMoveTransaction.cs")

static var _transaction: RefCounted = null


static func _get_transaction() -> RefCounted:
	if _transaction == null:
		_transaction = _TRANSACTION_SCRIPT.new()
	return _transaction


static func can_move(source: Dictionary, target: Dictionary, slot: InventorySlotPD, rotated: bool) -> bool:
	return _get_transaction().call("can_move", source, target, slot, rotated)


static func move(source: Dictionary, target: Dictionary, slot: InventorySlotPD, rotated: bool, host: Node = null) -> bool:
	return _get_transaction().call("move", source, target, slot, rotated, host)
