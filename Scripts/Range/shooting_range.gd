extends Node3D
## Standalone practice loadout; all item state belongs to this scene instance.

const WEAPONS := [
	[&"primary_1", "res://Scene/Weapons/Firearms/AR/AK47/Ak-47_Wieldable.tres"],
	[&"primary_2", "res://Scene/Weapons/Firearms/Bolt-action/M700/M700_Wieldable.tres"],
	[&"holster", "res://Scene/Weapons/Firearms/Pistol/USP/usp_w.tres"],
]
const AMMO := [
	"res://Scene/Items/Bullets/76239/7.62x39mm_Item.tres",
	"res://Scene/Items/Bullets/76251/7_62x51mm_item.tres",
	"res://Scene/Items/Bullets/45. ACP/45.ACP_Item.tres",
	"res://Scene/Weapons/Firearms/AR/MCX-SPEAR/spear_68x51_ammo.tres",
	"res://Scene/Weapons/Firearms/AR/AS-VAL/val_9x39_sp5_ammo.tres",
	"res://Scene/Weapons/Firearms/Shotgun/MP-153/mp153_12x70_buckshot_ammo.tres",
]

@export var start_equipped: bool = false

@onready var player: CogitoPlayer = $Player


func _enter_tree() -> void:
	CogitoSceneManager._current_scene_root_node = self


func _ready() -> void:
	# Replace scene/shared templates before binding any practice items.
	# Expand practice pockets to 2x(2x3) = 12 slots so 6 ammo stacks leave room for pickups (e.g. SLX 2x1).
	var pockets := PocketInventory.new()
	pockets.pocket_size = Vector2i(2, 3)
	pockets.inventory_size = Vector2i(4, 3)
	pockets.inventory_slots.resize(12)
	player.inventory_data = pockets
	player.inventory_data.owner = player
	var hud := player.get_node(player.player_hud) as CogitoPlayerHudManager
	hud.inventory_interface.set_player_inventory_data(player.inventory_data, player)
	for entry: Array in (WEAPONS if start_equipped else []):
		var slot := InventorySlotPD.new()
		slot.inventory_item = InventorySlotPD.clone_item_for_snapshot(load(entry[1]) as InventoryItemPD)
		slot.quantity = 1
		var rejected: Variant = player.equipment.equip(entry[0], slot)
		assert(rejected == null, "Practice weapon must fit its equipment slot")
	for path: String in AMMO:
		var slot := InventorySlotPD.new()
		slot.inventory_item = load(path) as AmmoItemPD
		slot.quantity = slot.inventory_item.stack_size
		var fitted: bool = player.inventory_data.pick_up_slot_data(slot)
		assert(fitted, "Practice ammo must fit the pockets")
	await get_tree().process_frame
	if start_equipped:
		player.equipment.get_equipped(&"primary_1").inventory_item.use(player)


func _unhandled_key_input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and not event.echo \
			and event.keycode == KEY_HOME and not player.is_showing_ui:
		get_viewport().set_input_as_handled()
		get_tree().reload_current_scene()
