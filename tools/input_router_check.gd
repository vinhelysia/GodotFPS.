extends Node

const FEATURE_LAB := preload("res://Scene/Range/feature_lab.tscn")
const STASH_HUB := preload("res://Scene/Hideout/stash_hub.tscn")
const ROUTER_PATH := "res://Scripts/Core/InputRouter.cs"

class RouteOwner extends Node:
	var calls: Array[String]
	var label: String
	var consumes_input := false

	func input(_event: InputEvent) -> void:
		calls.append(label + ":input")
		if consumes_input:
			get_viewport().set_input_as_handled()

	func unhandled(_event: InputEvent) -> void:
		calls.append(label + ":unhandled")


var _calls: Array[String] = []
var _observer: Callable
var _checks := 0
var _failures: Array[String] = []


func _ready() -> void:
	_run.call_deferred()


func _run() -> void:
	var correct_autoload: bool = InputRouter.get_script().resource_path == ROUTER_PATH
	_check(correct_autoload, "The production autoload is the C# router")
	if correct_autoload:
		_check_stack()
		await _check_feature_lab()
		await _check_stash_terminal()

	print("Input router check: " + JSON.stringify({
		"checks": _checks,
		"failures": _failures,
		"passed": _failures.is_empty(),
		"router": InputRouter.get_script().resource_path,
		"user_directory": OS.get_user_data_dir(),
	}))
	if DisplayServer.get_name() == "headless" or "--quit-input-router-check" in OS.get_cmdline_user_args():
		get_tree().quit(0 if _failures.is_empty() else 1)


func _check_stack() -> void:
	_observer = func(_event: InputEvent) -> void: _calls.append("observer")
	InputRouter.connect(&"InputObserved", _observer)
	var game := _add_route_owner("game", self)
	var modal := _add_route_owner("modal", self)

	InputRouter.Push(game.input, game.unhandled)
	_key(KEY_F11)
	_expect_calls(["observer", "game:input", "game:unhandled"], "Observe before both keyboard routing phases")

	InputRouter.Push(modal.input, Callable())
	_joypad_button(JOY_BUTTON_BACK)
	_expect_calls(["observer", "modal:input"], "Modal owns the gamepad event even without an unhandled callback")

	InputRouter.Push(game.input, game.unhandled)
	_key(KEY_F11)
	_expect_calls(["observer", "game:input", "game:unhandled"], "Pushing a duplicate route moves it to the top")
	InputRouter.Remove(game.input)
	_key(KEY_F11)
	_expect_calls(["observer", "modal:input"], "One removal reveals the previous route")
	InputRouter.Remove(modal.input)
	_key(KEY_F11)
	_expect_calls(["observer"], "A previously reordered route does not remain on the stack")

	InputRouter.Push(game.input, game.unhandled)
	InputRouter.Push(modal.input, modal.unhandled)
	modal.consumes_input = true
	_key(KEY_F11)
	_expect_calls(["observer", "modal:input"], "A handled event never reaches the unhandled phase")

	modal.process_mode = Node.PROCESS_MODE_WHEN_PAUSED
	_key(KEY_F11)
	_expect_calls(["observer", "game:input", "game:unhandled"], "An owner that cannot process gives way to the next route")
	get_tree().paused = true
	_key(KEY_F11)
	_expect_calls(["observer", "modal:input"], "The always-processing router reaches an eligible owner while paused")
	get_tree().paused = false
	InputRouter.Remove(modal.input)

	var other_viewport := SubViewport.new()
	add_child(other_viewport)
	var foreign := _add_route_owner("foreign", other_viewport)
	InputRouter.Push(foreign.input, foreign.unhandled)
	_key(KEY_F11)
	_expect_calls(["observer", "game:input", "game:unhandled"], "A foreign viewport cannot own main viewport events")
	InputRouter.Remove(foreign.input)
	other_viewport.free()

	InputRouter.Push(modal.input, Callable())
	remove_child(modal)
	_key(KEY_F11)
	_expect_calls(["observer", "game:input", "game:unhandled"], "A detached owner is pruned")
	add_child(modal)
	modal.process_mode = Node.PROCESS_MODE_INHERIT
	_key(KEY_F11)
	_expect_calls(["observer", "game:input", "game:unhandled"], "A pruned owner remains removed after re-entering")
	InputRouter.Push(modal.input, Callable())
	modal.free()
	_key(KEY_F11)
	_expect_calls(["observer", "game:input", "game:unhandled"], "A freed owner is pruned")

	InputRouter.Remove(game.input)
	game.free()
	InputRouter.disconnect(&"InputObserved", _observer)


func _check_feature_lab() -> void:
	var lab := FEATURE_LAB.instantiate()
	add_child(lab)
	await get_tree().process_frame
	await get_tree().physics_frame

	var player := lab.get_node("Player") as CogitoPlayer
	var interaction: PlayerInteractionComponent = player.player_interaction_component
	var hud := player.get_node(player.player_hud) as CogitoPlayerHudManager
	var inventory = hud.inventory_interface
	var menu := player.get_node(player.pause_menu) as CogitoPauseMenu
	_check(player.has_node("PlayerLedgeClimb"), "The actual Feature Lab player loads")

	var rifle: InventorySlotPD = player.equipment.get_equipped(&"primary_1")
	if rifle:
		rifle.inventory_item.use(player)
		for frame in 90:
			if not interaction.is_changing_wieldables:
				break
			await get_tree().physics_frame
	var firearm := interaction.equipped_wieldable_node as CogitoFirearm
	_check(firearm != null, "Feature Lab provides a usable firearm")
	if firearm:
		_action(&"action_secondary", true)
		# Seed held trigger state so the check never needs to fire a projectile.
		firearm._trigger_held = true
		_check(firearm.is_ads_active(), "Play input reaches the firearm before the modal")

	_keyboard_action(&"inventory")
	_check(inventory.is_inventory_open, "Tab opens the production inventory")
	if firearm:
		_action(&"action_primary", false)
		_action(&"action_secondary", false)
		_check(not firearm._trigger_held and not firearm.is_ads_active(),
			"Global observers release trigger and ADS before inventory routing")

	_keyboard_action(&"menu")
	_check(not inventory.is_inventory_open and not get_tree().paused,
		"Escape closes the inventory without opening pause")
	_joypad_button(JOY_BUTTON_BACK)
	_check(inventory.is_inventory_open, "Gamepad inventory input reaches the gameplay owner")
	_joypad_button(JOY_BUTTON_BACK)
	_check(not inventory.is_inventory_open, "Gamepad inventory input closes the modal")

	if firearm:
		_action(&"action_secondary", true)
		firearm._trigger_held = true
		_check(firearm.is_ads_active(), "ADS can be engaged again before pausing")
	_keyboard_action(&"menu")
	_check(get_tree().paused and menu.is_pausemenu_open, "Escape opens the real pause menu")
	if firearm:
		_check(not firearm._trigger_held and not firearm.is_ads_active(),
			"Pausing releases trigger and ADS through the pause notification")
	_keyboard_action(&"menu")
	_check(not get_tree().paused and not menu.is_pausemenu_open, "Escape resumes from the paused input owner")

	var door := lab.get_node("LockedDoor") as CogitoDoor
	var lockpick := door.get_node("LockpickInteraction")
	lockpick.interact(interaction)
	_check(player.is_showing_ui, "The real lockpick interaction opens its modal")
	_keyboard_action(&"menu")
	_check(not player.is_showing_ui and door.is_locked and not get_tree().paused,
		"Escape cancels lockpicking without opening pause or unlocking")
	_keyboard_action(&"inventory")
	_check(inventory.is_inventory_open, "Gameplay receives input after lockpick cancellation")
	_keyboard_action(&"inventory")
	lab.queue_free()
	await get_tree().process_frame


func _check_stash_terminal() -> void:
	var hub := STASH_HUB.instantiate()
	hub.restore_save_on_start = false
	add_child(hub)
	await get_tree().process_frame
	await get_tree().physics_frame

	var player := hub.get_node("Player") as CogitoPlayer
	var terminal := hub.get_node("Props/Table/Terminal")
	var hud := player.get_node(player.player_hud) as CogitoPlayerHudManager
	terminal.camera_duration = 0.0
	var screen := terminal.screen_mesh as MeshInstance3D
	var camera_target := screen.global_position + screen.global_basis.z.normalized() * 1.5
	player.global_position += camera_target - player.camera.global_position
	hub.open_terminal()
	_check(terminal.is_viewing and player.process_mode == Node.PROCESS_MODE_DISABLED,
		"The production Hub terminal owns input and suspends the player")

	_keyboard_action(&"inventory")
	_check(terminal.is_viewing and not hud.inventory_interface.is_inventory_open,
		"Terminal input cannot open the player inventory")
	_keyboard_action(&"menu")
	_check(not terminal.is_viewing and not player.is_showing_ui and not get_tree().paused,
		"Escape closes the terminal and returns to the player")
	_keyboard_action(&"inventory")
	_check(hud.inventory_interface.is_inventory_open, "Gameplay routing resumes after terminal teardown")
	_keyboard_action(&"inventory")
	hub.queue_free()
	await get_tree().process_frame


func _add_route_owner(label: String, parent: Node) -> RouteOwner:
	var owner_node := RouteOwner.new()
	owner_node.calls = _calls
	owner_node.label = label
	parent.add_child(owner_node)
	return owner_node


func _expect_calls(expected: Array[String], message: String) -> void:
	_check(_calls == expected, "%s (got %s)" % [message, str(_calls)])
	_calls.clear()


func _key(keycode: Key) -> void:
	var event := InputEventKey.new()
	event.physical_keycode = keycode
	event.pressed = true
	get_viewport().push_input(event)


func _keyboard_action(action: StringName) -> void:
	for binding in InputMap.action_get_events(action):
		if binding is InputEventKey:
			var event := binding.duplicate() as InputEventKey
			event.pressed = true
			get_viewport().push_input(event)
			return
	_check(false, "Keyboard binding exists for " + str(action))


func _joypad_button(button: JoyButton) -> void:
	var event := InputEventJoypadButton.new()
	event.button_index = button
	event.pressed = true
	get_viewport().push_input(event)


func _action(action: StringName, pressed: bool) -> void:
	var event := InputEventAction.new()
	event.action = action
	event.pressed = pressed
	get_viewport().push_input(event)


func _check(passed: bool, description: String) -> void:
	_checks += 1
	if not passed:
		_failures.append(description)
