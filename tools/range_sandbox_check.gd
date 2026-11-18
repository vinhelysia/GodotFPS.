extends "res://Scripts/Range/shooting_range.gd"

var check_result: Dictionary = {}
var failures: Array[String] = []
var checks: int = 0

func _ready() -> void:
	await super._ready()
	player.set_physics_process(false)
	_check(player.equipment.get_equipped(&"primary_1") == null, "Start at bench without weapons")
	var bench := $WeaponBench
	var pickups := bench.get_children().filter(func(node: Node) -> bool: return node.has_node("PickupComponent"))
	_check(pickups.size() == 4, "All four firearms are on the bench")
	var original_pickups := ["AK47", "M700", "USP"]
	for index in original_pickups.size():
		var component := bench.get_node(original_pickups[index] + "/PickupComponent") as PickupComponent
		_check(component.slot_data.inventory_item != load(WEAPONS[index][1]), "Pickup has instance data")
		component.pick_up(player.player_interaction_component)
	for entry: Array in WEAPONS:
		_check(player.equipment.get_equipped(entry[0]) != null, "Bench pickup equips " + str(entry[0]))
	await get_tree().process_frame
	_check(bench.get_child_count() == 5 and bench.has_node("SPEAR"), "Collected pickups removed and SPEAR remains")
	var arena := $Arena
	await arena.start_encounter(2)
	_check(arena.actors.size() == 2, "Two NPC encounter")
	var a: HostileNPC = arena.actors[0]
	var b: HostileNPC = arena.actors[1]
	_check(a.is_hostile_to_actor(b) and not a.is_hostile_to_player(), "Spectator relations")
	await get_tree().process_frame
	await get_tree().process_frame
	var ammo: int = a.bt_player.blackboard.get_var(&"ammo")
	await get_tree().create_timer(5).timeout
	_check(not is_instance_valid(a) or a.bt_player.blackboard.get_var(&"ammo") < ammo, "Live NPC combat fires")
	if is_instance_valid(a):
		a.navigation_agent_3d.target_position = Vector3(34, 0, -25)
		await get_tree().physics_frame
		_check(a.navigation_agent_3d.is_target_reachable(), "Arena navigation reachable around cover")
	await arena.reset_encounter()
	_check(arena.actors.is_empty() and arena.mode == 0, "Reset cleans actors")
	await arena.start_encounter(1)
	_check(arena.actors.size() == 1 and arena.actors[0].is_hostile_to_player(), "Player encounter")
	await arena.reset_encounter()
	_check(arena.actors.is_empty() and player.global_position.x == -5, "Repeated reset returns player")
	check_result = {"checks":checks,"failures":failures,"passed":failures.is_empty()}
	print("Range sandbox check: " + JSON.stringify(check_result))

func _check(ok: bool, label: String) -> void:
	checks += 1
	if not ok:
		failures.append(label)
