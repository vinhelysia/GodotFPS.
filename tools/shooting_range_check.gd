extends "res://Scripts/Range/shooting_range.gd"
## Exercises the practice scene's actual loadout, projectile path and menu guards.

var check_result: Dictionary = {}
var _checks := 0
var _failures: Array[String] = []


func _ready() -> void:
	await super._ready()
	player.set_process_input(false)
	player.set_physics_process(false)
	var pic: PlayerInteractionComponent = player.player_interaction_component
	pic.set_process_input(false)
	pic.set_process_unhandled_input(false)
	var hud := player.get_node(player.player_hud) as CogitoPlayerHudManager
	var quickslots = hud.inventory_interface.quick_slots
	quickslots.set_process_unhandled_input(false)
	await _settle()
	_check(player.inventory_data != load("res://Scripts/Inventory/PlayerPockets.tres"), "Fresh pockets")
	_check(quickslots.inventory_reference == player.inventory_data, "Quickslots bound to practice pockets")
	for i in WEAPONS.size():
		var slot: InventorySlotPD = player.equipment.get_equipped(WEAPONS[i][0])
		_check(slot != null and slot.inventory_item != load(WEAPONS[i][1]), "Isolated weapon %d" % i)
		_check(player.inventory_data.assigned_quickslots[i] == slot, "Equipment quickslot %d" % i)
	for path: String in AMMO:
		var ammo := load(path) as AmmoItemPD
		_check(_ammo_count(ammo.name) == ammo.stack_size, "Reserve ammo: " + ammo.name)
	for distance in [10, 25, 50, 100]:
		var target := get_node("Targets/Target%d" % distance)
		_check(is_equal_approx(target.global_position.z, -distance), "Downrange marker %d" % distance)
	var target := $Targets/Target10
	var item := pic.equipped_wieldable_item
	var before := item.charge_current
	pic.attempt_action_primary(false)
	await get_tree().create_timer(0.18).timeout
	pic.attempt_action_primary(true)
	await get_tree().create_timer(0.4).timeout
	_check(item.charge_current < before, "Production AK consumes ammunition")
	_check(target.hits > 0 and target.marks.get_child_count() > 0, "Real projectile registers a target hit and mark")
	var reserve := _ammo_count(item.ammo_item_name)
	pic.attempt_reload()
	await _settle()
	_check(item.charge_current == before and _ammo_count(item.ammo_item_name) < reserve, "Reload consumes reserve ammunition")
	for number in [2, 3, 1]:
		var event := InputEventAction.new()
		event.action = "quickslot_%d" % number
		event.pressed = false
		quickslots._unhandled_input(event)
		await _settle()
		_check(pic.equipped_wieldable_item == player.equipment.get_equipped(WEAPONS[number - 1][0]).inventory_item,
			"Quickslot selects weapon %d" % number)
		var gun := pic.equipped_wieldable_node as CogitoFirearm
		var aim_camera := gun._optic_aim_camera if number == 2 else (gun.get_node_or_null("AimCamera") if gun.get_node_or_null("AimCamera") != null else gun.get_node_or_null("%AimCamera")) as Marker3D
		gun.action_secondary(false)
		await get_tree().create_timer(gun._eff_ads_time + 0.1).timeout
		var camera := gun.get_viewport().get_camera_3d()
		_check(gun.is_ads_active() and aim_camera != null
			and aim_camera.global_position.distance_to(camera.get_camera_transform().origin) < 0.003,
			"Weapon %d aligns its active sight marker to the camera" % number)
		gun.action_secondary(true)
		await get_tree().create_timer(gun._eff_ads_time + 0.1).timeout
	for i in target.max_marks + 5:
		target.damage_received.emit(1.0, Vector3.FORWARD, target.global_position + Vector3(0, 0, 0.1))
	_check(target.marks.get_child_count() == target.max_marks, "Hit marks stay bounded")
	var menu := player.get_node(player.pause_menu) as CogitoPauseMenu
	menu.open_pause_menu()
	_check(menu.save_button.disabled and menu.load_button.disabled, "Practice Save and Load buttons disabled")
	_check(not menu.load_current_slot_data(), "Practice never reads a campaign slot")
	menu._on_save_button_pressed()
	menu._on_load_button_pressed()
	_check(get_tree().paused, "Blocked handlers leave practice paused")
	menu._on_resume_game_button_pressed()
	check_result = {"passed": _failures.is_empty(), "checks": _checks, "failures": _failures}
	print("Shooting range check: " + JSON.stringify(check_result))


func _settle() -> void:
	for frame in 160:
		await get_tree().create_timer(0.05).timeout
		var pic: PlayerInteractionComponent = player.player_interaction_component
		var gun = pic.equipped_wieldable_node
		if not pic.is_changing_wieldables and is_instance_valid(gun) and not gun.animation_player.is_playing():
			return
	_check(false, "Weapon animation completed before timeout")


func _ammo_count(ammo_name: String) -> int:
	var count := 0
	for slot in player.inventory_data.inventory_slots:
		if slot != null and slot.inventory_item.name == ammo_name:
			count += slot.quantity
	return count


func _check(passed: bool, message: String) -> void:
	_checks += 1
	if not passed:
		_failures.append(message)
		push_error("Shooting range check failed: " + message)
