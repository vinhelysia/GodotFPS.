extends Node3D

const CHECKPOINT_SLOT := "FeatureLab"
const LOCKPICK := preload("res://Scene/Items/lockpick_item.tres")
const WATER := preload("res://Scene/Items/Consumables/water_bottle_item.tres")
const RIFLE := preload("res://Scene/Weapons/Firearms/AR/AK47/Ak-47_Wieldable.tres")
const RIFLE_AMMO := preload("res://Scene/Items/Bullets/76239/7.62x39mm_Item.tres")

@onready var player: CogitoPlayer = $Player
@onready var corpse: CorpseContainer = $Corpse
@onready var valve: CogitoButton = $Turnwheel
@onready var valve_gate: AnimatableBody3D = $ValveGate
@onready var drop_spawn: Marker3D = $DropSpawn
@onready var status: Label = $LabControls/Status


func _enter_tree() -> void:
	CogitoSceneManager._current_scene_root_node = self
	CogitoSceneManager._current_scene_name = str(name)
	CogitoSceneManager._current_scene_path = scene_file_path


func _ready() -> void:
	var menu := player.get_node(player.pause_menu) as CogitoPauseMenu
	menu.save_button.hide()
	menu.load_button.hide()
	player.increase_currency("credits", 40)
	player.decrease_attribute("thirst", 45.0)
	_give(player.inventory_data, LOCKPICK, 4)
	_give(player.inventory_data, WATER, 1)
	_give(player.inventory_data, RIFLE_AMMO, 30)
	corpse.pockets = CogitoInventory.new()
	corpse.pockets.grid = true
	corpse.pockets.inventory_size = Vector2i(4, 3)
	corpse.pockets.apply_initial_inventory()
	corpse.pockets.owner = corpse
	corpse.equipment = CogitoEquipment.new()
	_give(corpse.pockets, WATER, 2)
	_give(corpse.pockets, RIFLE_AMMO, 12)
	valve.turned.connect(_set_valve_gate)
	$DropButton.pressed.connect(_go_to_drop_platform)
	_set_valve_gate(false)

	# The HUD binds equipment change signals during its deferred setup.
	await get_tree().process_frame
	var rifle := InventorySlotPD.new()
	rifle.inventory_item = InventorySlotPD.clone_item_for_snapshot(RIFLE)
	player.equipment.equip(&"primary_1", rifle)


func _give(inventory: CogitoInventory, item: InventoryItemPD, quantity: int) -> void:
	var slot := InventorySlotPD.new()
	slot.inventory_item = item
	slot.quantity = quantity
	inventory.pick_up_slot_data(slot)


func _unhandled_key_input(event: InputEvent) -> void:
	if not event is InputEventKey or not event.pressed or event.echo:
		return
	if player.is_showing_ui or player.is_movement_paused or player.is_traversal_input_blocked():
		return
	match event.physical_keycode:
		KEY_F5:
			get_viewport().set_input_as_handled()
			_save_world()
		KEY_F9:
			get_viewport().set_input_as_handled()
			_load_world()
		KEY_HOME:
			get_viewport().set_input_as_handled()
			get_tree().reload_current_scene()


func _save_world() -> void:
	var manager := CogitoSceneManager
	manager.save_scene_state(str(name), CHECKPOINT_SLOT)
	var path := manager.scene_state_path(CHECKPOINT_SLOT, str(name))
	status.text = "World checkpoint saved" if FileAccess.file_exists(path) else "World save failed"


func _load_world() -> void:
	var manager := CogitoSceneManager
	if not FileAccess.file_exists(manager.scene_state_path(CHECKPOINT_SLOT, str(name))):
		status.text = "Press F5 to save a world checkpoint first"
		return
	manager.load_scene_state(str(name), CHECKPOINT_SLOT)
	_set_valve_gate(valve.has_been_turned)
	status.text = "World checkpoint restored"


func _set_valve_gate(open: bool) -> void:
	valve_gate.position.y = 3.8 if open else 1.2


func _go_to_drop_platform() -> void:
	player.main_velocity = Vector3.ZERO
	player.velocity = Vector3.ZERO
	player.global_position = drop_spawn.global_position
