extends Node3D
class_name PlayerInteractionComponent

# Signals for UI/HUD use
signal interaction_prompt(interaction_text: String)
signal hint_prompt(hint_icon: Texture2D, hint_text: String)
signal updated_wieldable_data(wielded_item: WieldableItemPD, ammo_in_inventory: int, ammo_item: AmmoItemPD)
# Signals for Interaction raycast system
signal interactive_object_detected(interaction_nodes: Array[Node])
signal nothing_detected()
signal started_carrying(interaction_node: Node)
signal update_crosshair(is_visible: bool)

var look_vector: Vector3
var device_id: int = -1  # Used for displaying correct input prompts depending on input device.

## Raycast3D for interaction check.
@export var interaction_raycast: RayCast3D
@export var carryable_position: Node3D

var interactable: # Updated via signals from InteractionRayCast
	set = _set_interactable

var carried_object = null:  # Used for carryable handling.
	set = _set_carried_object
	
var is_carrying: bool:
	get: return carried_object != null

# Power with which object are thrown (opposed to being dropped)
#@export var throw_power: float = 10
@export_group("Throw Settings")
## The maximum power you can apply to a thrown object
@export var max_throw_power: float = 25.0
## Multiplied with the mass of the thrown object, up to the Max Throw Power. Prevents throwing lightweight objects incredibly fast.
@export var throw_power_mass_multiplier: float = 10.0
## Drain stamina if calculated throw power exceeds this value
@export var throw_stamina_threshold: float = 20.0
@export var throw_stamina_drain: float = 5.0
## When stamina is below cost on a throw attempt, drop instead
@export var drop_when_cant_throw: bool = true
## Leave empty to ignore stamina cost evaluation when throwing
@export var stamina_attribute: CogitoAttribute
var player: CogitoPlayer

@export_group("Drop Settings")
## The maximum power you can use when dropping objects
@export var max_drop_power: float = 1.0
## Multiplied by the mass of the thrown object, up to the Max Drop Power
@export var drop_power_mass_multiplier: float = 1.0

@export_group("Wieldable Settings")
## List of Wieldable nodes
@export var wieldable_nodes: Array[Node]
@export var wieldable_container: Node3D
@export var consumable_action: Node
var is_changing_wieldables: bool = false # Used to avoid any input acitons while wieldables are being swapped
# Various variables used for wieldable handling
var equipped_wieldable_item: WieldableItemPD = null
var equipped_wieldable_node = null
var wieldable_was_on: bool = false
var is_wielding: bool:
	get: return equipped_wieldable_item != null
	
var player_rid
# Briefly interrupt quickslot cycling after an interactable is unseen
var can_cycle_quickslots: bool = true
@onready var cycle_quickslots_interrupt_timer: Timer = $Timer
@onready var _actions: Node = get_node_or_null("Actions")


func _get_actions() -> Node:
	if is_instance_valid(_actions):
		return _actions
	_actions = get_node_or_null("Actions")
	if _actions == null:
		var actions_script := load("res://Scripts/Player/PlayerInteractionActions.cs")
		if actions_script != null:
			_actions = actions_script.new()
			_actions.name = "Actions"
			add_child(_actions)
	return _actions


func _ready():
	player = get_parent() as CogitoPlayer
	InputRouter.connect(&"InputObserved", _release_held_actions)
	cycle_quickslots_interrupt_timer.connect("timeout", Callable(self, "_on_can_cycle_quickslots_timeout"))


func _exit_tree() -> void:
	InputRouter.disconnect(&"InputObserved", _release_held_actions)


func exclude_player(rid: RID):
	player_rid = rid
	interaction_raycast.add_exception_rid(rid)


func _process(_delta):
	pass


func is_consumable_action_active() -> bool:
	var actions := _get_actions()
	return actions.call(&"IsConsumableActionActive") if actions else false


func cancel_consumable_action() -> void:
	var actions := _get_actions()
	if actions:
		actions.call(&"CancelConsumableAction")


func _notification(what: int) -> void:
	var actions := _get_actions()
	if actions:
		actions.call(&"OnNotification", what)


func route_unhandled_input(event: InputEvent) -> void:
	_get_actions().call(&"RouteUnhandledInput", event)


func _release_held_actions(event: InputEvent) -> void:
	_get_actions().call(&"ReleaseHeldActions", event)


func route_action_input(event: InputEvent) -> void:
	_get_actions().call(&"RouteActionInput", event)


func _handle_interaction(action: String) -> void:
	_get_actions().call(&"HandleInteraction", action)


func is_interaction_raycast_colliding() -> bool:
	return _get_actions().call(&"IsInteractionRaycastColliding")


## Helper function to always get raycast destination point
func get_interaction_raycast_tip(distance_offset: float) -> Vector3:
	return _get_actions().call(&"GetInteractionRaycastTip", distance_offset)


func get_carryable_destination_point(distance_offset: float) -> Vector3:
	return _get_actions().call(&"GetCarryableDestinationPoint", distance_offset)



### Carryable Management
func start_carrying(_carried_object):
	carried_object = _carried_object


func stop_carrying():
	carried_object = null
	_rebuild_interaction_prompts() # Ensures the drop prompt gets deleted


### Wieldable Management
func equip_wieldable(wieldable_item: WieldableItemPD):
	_get_actions().call(&"EquipWieldable", wieldable_item)


func change_wieldable_to(next_wieldable: InventoryItemPD):
	_get_actions().call(&"ChangeWieldableTo", next_wieldable)


func _await_wield_transition(wieldable: Node, completed: Callable) -> void:
	if is_instance_valid(wieldable) and wieldable.has_method(&"wait_for_wield_transition"):
		await wieldable.call(&"wait_for_wield_transition")
	completed.call()


func attempt_action_primary(is_released: bool):
	_get_actions().call(&"AttemptActionPrimary", is_released)


func attempt_action_secondary(is_released: bool):
	_get_actions().call(&"AttemptActionSecondary", is_released)


func attempt_reload():
	_get_actions().call(&"AttemptReload")


func attempt_weapon_chamber() -> void:
	_get_actions().call(&"AttemptWeaponChamber")


func on_death():
	_get_actions().call(&"OnDeath")


# Function called by interactables if they need to send a hint. The signal sent here gets picked up by the Player_Hud_Manager.
func send_hint(hint_icon: Texture2D, hint_text: String):
	hint_prompt.emit(hint_icon, hint_text)


# Function to get a normalised vector3 in direction the player is looking.
func Get_Look_Direction() -> Vector3:
	return _get_actions().call(&"GetLookDirection")
	

# This gets a world space collision point of whatever the camera is pointed at, depending on the equipped wieldable range.
func Get_Camera_Collision() -> Vector3:
	return _get_actions().call(&"GetCameraCollision")


func save():
	return _get_actions().call(&"Save")


func set_state():
	_get_actions().call(&"SetState")


func _on_interaction_raycast_interactable_seen(new_interactable) -> void:
	interactable = new_interactable
	

func _on_interaction_raycast_interactable_unseen() -> void:
	interactable = null
	can_cycle_quickslots = false
	cycle_quickslots_interrupt_timer.start()


func _set_interactable(new_interactable) -> void:
	interactable = new_interactable
	# Ensure the drop prompt isn't cleared.
	if is_carrying:
		return
	if interactable == null:
		nothing_detected.emit()
	else:
		interactive_object_detected.emit(interactable.interaction_nodes)


func _set_carried_object(new_carried_object) -> void:
	carried_object = new_carried_object
	if carried_object != null:
		started_carrying.emit(carried_object)


func _rebuild_interaction_prompts() -> void:
	# Ensure the drop prompt isn't cleared.
	if is_carrying:
		return
	nothing_detected.emit() # Clears the prompts
	if interactable != null:
		interactive_object_detected.emit(interactable.interaction_nodes) # Builds the prompts


func _attempt_throw() -> void:
	_get_actions().call(&"AttemptThrow")


func try_drop_inventory_item(slot_data: InventorySlotPD, distance_offset: float) -> bool:
	return _get_actions().call(&"TryDropInventoryItem", slot_data, distance_offset)


func _drop_carried_object() -> void:
	_get_actions().call(&"DropCarriedObject")


func get_carried_object_mass(carried_object) -> float:
	return _get_actions().call(&"GetCarriedObjectMass", carried_object)


## Briefly interrupt quickslot cycling after an interactable is unseen
## This prevents incidental quickslot cycling when only attempting to interact with an item in the world that uses the same input action
func _on_can_cycle_quickslots_timeout() -> void:
	can_cycle_quickslots = true


func _interrupt_wieldable_container_motion() -> void:
	if wieldable_container != null and wieldable_container.has_method("interrupt_motion"):
		wieldable_container.interrupt_motion()


func _reset_wieldable_container_motion() -> void:
	if wieldable_container != null and wieldable_container.has_method("reset_motion"):
		wieldable_container.reset_motion()
