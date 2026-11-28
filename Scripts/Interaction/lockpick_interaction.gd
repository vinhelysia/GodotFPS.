extends InteractionComponent

signal lockpick_success

const MINIGAME := preload("res://Scene/UI/Components/cogito_lockpick_minigame.tscn")
const LockpickGame := preload("res://Scripts/UI/Components/cogito_lockpick_minigame.gd")

@export var door: CogitoDoor
@export var required_lockpick_item: InventoryItemPD
@export_range(2.0, 25.0, 0.5) var tolerance: float = 7.0

var _interactor: PlayerInteractionComponent
var _modal: LockpickGame


func _ready() -> void:
	set_process(false)
	if door == null:
		door = get_parent() as CogitoDoor


func set_disabled(_player: CogitoPlayer) -> bool:
	return is_disabled or not is_instance_valid(door) or not door.is_locked


func interact(interactor: PlayerInteractionComponent) -> void:
	var player := interactor.player
	if set_disabled(player) or player.is_showing_ui or player.is_movement_paused or player.is_dead:
		return
	if attribute_check != AttributeCheck.NONE and not check_attribute(interactor):
		return
	if _find_pick(player).is_empty():
		interactor.send_hint(null, "A lockpick is required.")
		return
	_interactor = interactor
	_modal = MINIGAME.instantiate() as LockpickGame
	_modal.tolerance = tolerance
	_modal.finished.connect(_finish)
	player._on_pause_movement()
	player.is_showing_ui = true
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	player.get_node(player.player_hud).add_child(_modal)
	set_process(true)
	was_interacted_with.emit(interaction_text, input_map_action)


func _process(_delta: float) -> void:
	if not is_instance_valid(_interactor) or not is_instance_valid(_interactor.player) or _interactor.player.is_dead:
		if is_instance_valid(_modal):
			_modal.cancel()
		else:
			set_process(false)


func _find_pick(player: CogitoPlayer) -> Dictionary:
	var item := required_lockpick_item if required_lockpick_item != null else door.lockpick
	if item == null:
		return {}
	var backpack: CogitoInventory = player.equipment.get_backpack_contents() if player.equipment != null else null
	for inventory: CogitoInventory in [player.inventory_data, backpack]:
		if inventory == null:
			continue
		for slot in inventory.inventory_slots:
			if slot != null and slot.inventory_item == item and slot.quantity > 0:
				return {"inventory": inventory, "slot": slot}
	return {}


func _finish(result: LockpickGame.Result) -> void:
	_modal.queue_free()
	_modal = null
	set_process(false)
	var interactor := _interactor
	_interactor = null
	if not is_instance_valid(interactor) or not is_instance_valid(interactor.player):
		return
	var player := interactor.player
	player.is_showing_ui = false
	if player.is_inside_tree() and not player.is_dead:
		player._on_resume_movement()
		if is_instance_valid(door) and door.is_locked and result != LockpickGame.Result.CANCELLED:
			var pick := _find_pick(player)
			if not pick.is_empty():
				if result == LockpickGame.Result.UNLOCKED:
					door.unlock_door(false)
					lockpick_success.emit()
				else:
					pick.inventory.remove_item_from_stack(pick.slot)
					interactor.send_hint(null, "The lockpick broke.")
		interactor._rebuild_interaction_prompts()


func _exit_tree() -> void:
	if is_instance_valid(_modal) and not _modal.is_queued_for_deletion():
		_modal.cancel()
