extends Node3D
## Scene-local encounter controls. Uses production Scavs without changing their AI.

const SCAV := preload("res://Scene/Enemies/Scav.tscn")
var actors: Array[HostileNPC] = []
var mode: int = 0
var _resetting: bool = false
@onready var player: CogitoPlayer = get_parent().get_node("Player")
@onready var status: Label = get_parent().get_node("RangeHUD/ArenaStatus")


func _ready() -> void:
	for pickup in get_parent().get_node("WeaponBench").get_children():
		var component := pickup.get_node_or_null("PickupComponent") as PickupComponent
		if component:
			component.slot_data = component.slot_data.clone_for_snapshot()


func _unhandled_key_input(event: InputEvent) -> void:
	if not event is InputEventKey or not event.pressed or event.echo or player.is_showing_ui:
		return
	match event.keycode:
		KEY_F5: start_encounter(1)
		KEY_F6: start_encounter(2)
		KEY_F7: reset_encounter()
		_: return
	get_viewport().set_input_as_handled()


func reset_encounter() -> void:
	if _resetting:
		return
	_resetting = true
	mode = 0
	for actor in actors:
		if is_instance_valid(actor):
			actor.bt_player.active = false
			actor.get_node("Perception").shutdown()
			actor.queue_free()
	actors.clear()
	# Only this practice scene's arena debris and transient rounds are removed.
	for node in get_parent().get_children():
		if node is FirearmProjectile or (node is Node3D and node != player and node.global_position.x > 14.5):
			if node != self:
				node.queue_free()
	await get_tree().process_frame
	if player.is_dead:
		get_tree().reload_current_scene()
		return
	player.velocity = Vector3.ZERO
	player.global_position = Vector3(-5, 0.82, 5.1)
	player.rotation = Vector3.ZERO
	player.head.rotation.x = -0.35
	status.text = "AI: idle | F5 Player vs Scav | F6 NPC vs NPC | F7 Reset"
	_resetting = false


func start_encounter(selected_mode: int) -> void:
	if _resetting or selected_mode not in [1, 2]:
		return
	await reset_encounter()
	if player.is_dead:
		return
	mode = selected_mode
	player.global_position = Vector3(19, 0.85, 1)
	player.rotation = Vector3(0, -0.55, 0)
	player.head.rotation.x = 0.0
	var health: CogitoAttribute = player.player_attributes.get("health")
	if health:
		health.set_attribute(health.value_max, health.value_max)
	var first := Faction.new()
	first.faction_name = "Range A"
	var second := Faction.new()
	second.faction_name = "Range B"
	if mode == 2:
		for faction in [first, second]:
			var relation := FactionRelation.new()
			relation.other_faction = load("res://Scene/Enemies/Factions/player_faction.tres")
			relation.disposition = Faction.Disposition.FRIENDLY
			faction.relation_overrides.append(relation)
	_spawn(Vector3(23, 0.1, -13), first, -PI / 2.0 if mode == 2 else PI)
	if mode == 2:
		_spawn(Vector3(32, 0.1, -13), second, PI / 2.0)
	status.text = "AI: %s | F7 Reset / return | HOME Full reset" % ("Player vs Scav" if mode == 1 else "NPC vs NPC (spectate)")


func _spawn(position: Vector3, faction: Faction, yaw: float) -> void:
	var actor := SCAV.instantiate() as HostileNPC
	actor.faction = faction
	actor.position = position
	actor.rotation.y = yaw
	add_child(actor)
	actors.append(actor)
