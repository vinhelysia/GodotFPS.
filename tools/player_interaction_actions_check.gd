extends Node3D

const PLAYER_SCENE := preload("res://Scene/Player/cogito_player.tscn")
const DRINK_SCRIPT_PATH := "res://Scripts/Player/DrinkAction.cs"
const ACTIONS_SCRIPT_PATH := "res://Scripts/Player/PlayerInteractionActions.cs"
const WATER_ITEM_PATH := "res://Scene/Items/Consumables/water_bottle_item.tres"

var _checks := 0
var _failures: Array[String] = []
var _drink_events: Array[bool] = []


class MockCarryable:
	extends Node
	var input_map_action: String = "interact"
	var enable_manual_rotating: bool = false
	var is_carryable_while_wielding: bool = false
	var last_force: float = -1.0
	var throw_count: int = 0
	var _pic: PlayerInteractionComponent

	func throw(force: float) -> void:
		throw_count += 1
		last_force = force
		if _pic:
			_pic.stop_carrying()


class MockInteractable:
	extends Node3D
	var interaction_nodes: Array[Node] = []
	var interacted_count: int = 0

	func interact(_pic: PlayerInteractionComponent) -> void:
		interacted_count += 1


class MockWieldable:
	extends Node3D
	var animation_player: AnimationPlayer
	var primary_calls: Array = []
	var secondary_calls: Array = []

	func _init() -> void:
		animation_player = AnimationPlayer.new()
		add_child(animation_player)

	func action_primary(item_ref, is_released: bool) -> void:
		primary_calls.append([item_ref, is_released])

	func action_secondary(is_released: bool) -> void:
		secondary_calls.append(is_released)


class TransitionWieldable:
	extends Node3D
	signal transition_completed
	var item_reference: WieldableItemPD
	var transition_waits := 0

	func equip(_pic: PlayerInteractionComponent) -> void:
		pass

	func unequip() -> void:
		pass

	func wait_for_wield_transition() -> void:
		transition_waits += 1
		await transition_completed


class TransitionItem:
	extends WieldableItemPD

	func build_wieldable_scene():
		return TransitionWieldable.new()


func _ready() -> void:
	_run.call_deferred()


func _run() -> void:
	var floor_body := _add_box("Floor", Vector3(0, -0.5, 0), Vector3(40, 1, 40))
	var player := PLAYER_SCENE.instantiate() as CogitoPlayer
	player.position = Vector3(0, 0.82, 0)
	add_child(player)
	player.set_physics_process(false)
	player.set_process_input(false)
	player.player_interaction_component.set_process_input(false)
	player.is_movement_paused = false
	player.is_dead = false
	player.is_showing_ui = false
	if player.stamina_attribute:
		player.stamina_attribute.set_process(false)
	CogitoSceneManager._current_scene_root_node = self
	CogitoSceneManager._current_player_node = player
	await _ticks(3)

	var pic: PlayerInteractionComponent = player.player_interaction_component
	var drink := player.get_node_or_null("DrinkAction")
	var actions: Node = pic.get_node_or_null("Actions") if pic else null
	var drink_path := (drink.get_script() as Script).resource_path if drink and drink.get_script() else ""
	var actions_path := (actions.get_script() as Script).resource_path if actions and actions.get_script() else ""
	_check(
		drink_path == DRINK_SCRIPT_PATH and actions_path == ACTIONS_SCRIPT_PATH,
		"Production player loads DrinkAction.cs and PlayerInteractionActions.cs"
	)
	if drink_path != DRINK_SCRIPT_PATH or actions_path != ACTIONS_SCRIPT_PATH:
		_finish(player, floor_body)
		return

	# 1. DrinkAction guards, cancel, completion, and player_state_loaded cancel
	var water := load(WATER_ITEM_PATH) as AnimatedConsumableItem
	var thirst := player.player_attributes.get("thirst") as CogitoAttribute
	var inv := player.inventory_data as CogitoInventory
	inv.owner = player
	var slot := InventorySlotPD.new()
	slot.inventory_item = water
	slot.quantity = 2
	inv.inventory_slots[0] = slot

	drink.connect(&"Finished", func(completed: bool): _drink_events.append(completed))

	thirst.set_attribute(100.0, 100.0)
	_check(
		not water.begin_inventory_use(inv, slot, player),
		"DrinkAction rejects bottle when thirst is already full"
	)

	thirst.set_attribute(40.0, 100.0)
	var mock_weapon := MockWieldable.new()
	var mock_wield_item := WieldableItemPD.new()
	pic.equipped_wieldable_item = mock_wield_item
	pic.equipped_wieldable_node = mock_weapon
	player.wieldables.add_child(mock_weapon)

	_drink_events.clear()
	var started := water.begin_inventory_use(inv, slot, player)
	_check(
		started and bool(drink.get(&"IsActive")) and pic.is_consumable_action_active() and not mock_weapon.visible,
		"DrinkAction begins when thirst < max, sets IsActive, and hides equipped weapon"
	)
	_check(
		mock_weapon.primary_calls.size() == 1 and mock_weapon.primary_calls[0][1] == true
		and mock_weapon.secondary_calls.size() == 1 and mock_weapon.secondary_calls[0] == true,
		"DrinkAction releases primary and secondary weapon actions before locking input"
	)
	mock_weapon.primary_calls.clear()
	pic.attempt_action_primary(false)
	_check(mock_weapon.primary_calls.is_empty(), "Active DrinkAction blocks pressed primary weapon action")

	pic.cancel_consumable_action()
	await _ticks(2)
	_check(
		not pic.is_consumable_action_active() and _drink_events == [false]
		and is_equal_approx(thirst.value_current, 40.0) and slot.quantity == 2 and mock_weapon.visible,
		"Cancelling DrinkAction emits Finished(false), restores weapon visibility, and preserves thirst/quantity"
	)

	# Complete a drink animation by advancing its bottle AnimationPlayer
	_drink_events.clear()
	started = water.begin_inventory_use(inv, slot, player)
	var bottle_view: Node3D = null
	for child in player.camera.get_children():
		if child.has_node("AnimationPlayer") and (child.get_node("AnimationPlayer") as AnimationPlayer).has_animation("drink"):
			bottle_view = child
			break
	_check(started and bottle_view != null, "DrinkAction attaches drink view scene to camera")
	if bottle_view != null:
		var anim := bottle_view.get_node("AnimationPlayer") as AnimationPlayer
		anim.seek(anim.current_animation_length - 0.01, true)
		anim.advance(0.05)
	await _ticks(2)
	_check(
		not pic.is_consumable_action_active() and _drink_events == [true]
		and is_equal_approx(thirst.value_current, 80.0) and slot.quantity == 1,
		"Completed drink animation restores thirst, decrements stack, and emits Finished(true)"
	)

	# player_state_loaded cancels an active drink
	_drink_events.clear()
	water.begin_inventory_use(inv, slot, player)
	player.player_state_loaded.emit()
	await _ticks(2)
	_check(not pic.is_consumable_action_active() and _drink_events == [false], "player_state_loaded cancels active DrinkAction")

	pic.equipped_wieldable_item = null
	pic.equipped_wieldable_node = null
	mock_weapon.queue_free()

	# 2. Interaction action routing & carrying/throwing/dropping
	var target := MockInteractable.new()
	var basic: InteractionComponent = load("res://Scene/Components/Interactions/BasicInteraction.tscn").instantiate()
	basic.input_map_action = "interact"
	target.add_child(basic)
	add_child(target)
	target.interaction_nodes = [basic]
	pic.interactable = target
	var interact_ev := InputEventAction.new()
	interact_ev.action = &"interact"
	interact_ev.pressed = true
	interact_ev.strength = 1.0
	pic.route_unhandled_input(interact_ev)
	_check(target.interacted_count == 1, "route_unhandled_input triggers BasicInteraction on targeted interactable")
	pic.interactable = null
	target.queue_free()

	var rb := RigidBody3D.new()
	rb.mass = 2.5
	add_child(rb)
	var carry := MockCarryable.new()
	carry._pic = pic
	rb.add_child(carry)
	pic.start_carrying(carry)
	player.stamina_attribute.set_attribute(100.0, 100.0)
	var primary_ev := InputEventAction.new()
	primary_ev.action = &"action_primary"
	primary_ev.pressed = true
	primary_ev.strength = 1.0
	pic.route_action_input(primary_ev)
	_check(
		carry.throw_count == 1 and is_equal_approx(carry.last_force, 25.0)
		and is_equal_approx(player.stamina_attribute.value_current, 95.0) and not pic.is_carrying,
		"Throwing heavy carried object clamps force, drains stamina, and stops carrying"
	)

	# Low stamina fallback drops instead of throwing full force
	player.stamina_attribute.set_attribute(1.0, 100.0)
	pic.start_carrying(carry)
	pic.route_action_input(primary_ev)
	_check(
		carry.throw_count == 2 and is_equal_approx(carry.last_force, 1.0)
		and is_equal_approx(player.stamina_attribute.value_current, 1.0) and not pic.is_carrying,
		"Low stamina throw falls back to drop_when_cant_throw force without draining stamina"
	)

	# on_death cancels drink and clears carried_object
	thirst.set_attribute(50.0, 100.0)
	water.begin_inventory_use(inv, slot, player)
	pic.start_carrying(carry)
	pic.on_death()
	_check(not pic.is_consumable_action_active() and not pic.is_carrying, "on_death cancels DrinkAction and clears carried_object")
	rb.queue_free()

	# 3. TryDropInventoryItem spawns pickup when clear and rejects obstructed wall
	await _ticks(2)
	var drop_slot := InventorySlotPD.new()
	drop_slot.inventory_item = water
	drop_slot.quantity = 1
	var drop_ok: bool = pic.try_drop_inventory_item(drop_slot, 0.0)
	var spawned_water: Node = null
	for child in get_children():
		if child != player and child != floor_body and child.has_method(&"find_interaction_nodes") and child.name.contains("Water"):
			spawned_water = child
			break
	_check(drop_ok and spawned_water != null, "try_drop_inventory_item spawns pickup scene when forward space is clear")
	if spawned_water:
		spawned_water.queue_free()

	var wall := _add_box("DropBlocker", Vector3(0, 1.2, -0.45), Vector3(2.0, 2.0, 0.2))
	await _ticks(3)
	var blocked_ok: bool = pic.try_drop_inventory_item(drop_slot, 0.0)
	_check(not blocked_ok, "try_drop_inventory_item rejects drop when obstructed right in front of camera")
	wall.queue_free()

	# 4. save() dictionary contract
	var saved: Dictionary = pic.save()
	_check(
		saved.has("equipped_wieldable_item") and saved.has("is_wielding") and saved.has("wieldable_was_on"),
		"save() returns expected interaction component keys"
	)

	await _check_wield_transitions(pic)
	_finish(player, floor_body)


func _check_wield_transitions(pic: PlayerInteractionComponent) -> void:
	var item := TransitionItem.new()
	item.name = "Transition fixture"
	pic.change_wieldable_to(item)
	var wieldable := pic.equipped_wieldable_node as TransitionWieldable
	_check(wieldable != null and wieldable.transition_waits == 1 and pic.is_changing_wieldables,
		"Equip waits for the wieldable's own completion signal")
	if wieldable == null:
		return
	wieldable.transition_completed.emit()
	await _ticks(2)
	_check(not pic.is_changing_wieldables, "Equip releases input after the wieldable signals completion")
	pic.change_wieldable_to(null)
	_check(wieldable.transition_waits == 2 and pic.is_changing_wieldables and pic.equipped_wieldable_node == wieldable,
		"Unequip keeps the equipped node until its transition completes")
	wieldable.transition_completed.emit()
	await _ticks(2)
	_check(not pic.is_changing_wieldables and pic.equipped_wieldable_node == null,
		"Unequip clears the node and releases input after completion")


func _finish(player: Node, floor_body: Node) -> void:
	if is_instance_valid(player):
		player.queue_free()
	if is_instance_valid(floor_body):
		floor_body.queue_free()
	CogitoSceneManager._current_player_node = null
	CogitoSceneManager._current_scene_root_node = null
	print("Player interaction actions check: " + JSON.stringify({
		"checks": _checks,
		"failures": _failures,
		"passed": _failures.is_empty(),
	}))
	if DisplayServer.get_name() == "headless":
		get_tree().quit(0 if _failures.is_empty() else 1)


func _ticks(count: int) -> void:
	for _i in count:
		await get_tree().physics_frame


func _add_box(box_name: String, center: Vector3, size: Vector3) -> StaticBody3D:
	var body := StaticBody3D.new()
	body.name = box_name
	body.position = center
	var shape := BoxShape3D.new()
	shape.size = size
	var collision := CollisionShape3D.new()
	collision.shape = shape
	body.add_child(collision)
	add_child(body)
	return body


func _check(condition: bool, label: String) -> void:
	_checks += 1
	if not condition:
		_failures.append(label)
