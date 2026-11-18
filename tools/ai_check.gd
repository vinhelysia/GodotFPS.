extends Node3D
## Seeded production-AI fixture. Read check_result through Godot MCP after completion.
const SEED: int = 8112026
var check_result: Dictionary = {}
var _failures: Array[String] = []
var _checks: int = 0
var actors: Array[HostileNPC] = []

func _ready() -> void:
	seed(SEED)
	var scene := load("res://Scene/Enemies/Scav.tscn") as PackedScene
	for index in 4:
		var actor := scene.instantiate() as HostileNPC
		actor.name = "FixtureScav%d" % index
		actor.position = Vector3(index * 4, 0, 0)
		add_child(actor)
		actor.bt_player.active = false
		actor.get_node("Perception").set_physics_process(false)
		actors.append(actor)
	var player := (load("res://Scene/Player/cogito_player.tscn") as PackedScene).instantiate() as CogitoPlayer
	player.name = "FixturePlayer"
	player.add_to_group("Player")
	player.position = Vector3(0, 0, -8)
	add_child(player)
	await get_tree().process_frame
	await get_tree().process_frame
	_check(actors.size() == 4, "Four production Scavs instantiated")
	for actor in actors:
		_check(actor.equipped_wieldable != null and actor.pockets != null, "Production loadout initialized")
		_check(actor.bt_player.blackboard.get_var(&"ammo", 0) > 0, "Production ammo seeded")
		var saved := actor.save()
		_check(saved.kit_from_save and saved.saved_enemy_state == "", "Save retains kit without legacy FSM")
	var sensor := actors[0].get_node("Perception") as ScavPerception
	_check(sensor.detection_level() == 0.0 and sensor.is_hostile_sensor(), "Player HUD public sensor API")
	var dying := actors[3]
	var kit := dying.equipment
	dying.get_node("CogitoHealthAttribute").subtract(10000.0)
	await get_tree().process_frame
	await get_tree().process_frame
	_check(not is_instance_valid(dying), "Death frees production NPC")
	var corpses := get_tree().get_nodes_in_group("Persist")
	var found_corpse := false
	for corpse in corpses:
		if corpse is CorpseContainer and corpse.equipment == kit:
			found_corpse = true
	_check(found_corpse, "Corpse receives exact equipment instance")
	await _check_combat(player)
	_finish("p1")

func _check(value: bool, label: String) -> void:
	_checks += 1
	if not value:
		_failures.append(label)

func _finish(phase: String) -> void:
	check_result = {"phase": phase, "seed": SEED, "checks": _checks, "failures": _failures, "passed": _failures.is_empty()}
	print("AI check: " + JSON.stringify(check_result))

func _check_combat(player: CogitoPlayer) -> void:
	player.set_physics_process(false)
	player.set_process(false)
	player.position = Vector3(-3, 0, -8)
	var observer := actors[0]
	observer.position = Vector3.ZERO
	observer.rotation = Vector3.ZERO
	var enemy := actors[1]
	enemy.position = Vector3(3, 0, -8)
	enemy.faction = Faction.new()
	enemy.faction.faction_name = "FixtureEnemy"
	actors[2].position = Vector3(40, 0, 0)
	var sensor := observer.get_node("Perception") as ScavPerception
	var bb: Blackboard = observer.bt_player.blackboard
	await get_tree().physics_frame
	await get_tree().physics_frame
	await _check_part_visibility(sensor, enemy)
	sensor._physics_process(3.0)
	_check(sensor.enemy_memory.has(player.get_instance_id()) and sensor.enemy_memory.has(enemy.get_instance_id()), "Independent player and NPC memory")
	_check(sensor.enemy_memory[player.get_instance_id()].detection == 1.0 and sensor.enemy_memory[enemy.get_instance_id()].detection == 1.0, "Both targets independently detected")
	_check(not sensor.enemy_memory.has(actors[2].get_instance_id()), "Same faction remains friendly")
	var selected: Node3D = bb.get_var(&"target")
	sensor._physics_process(0.01)
	_check(bb.get_var(&"target") == selected, "Hysteresis retains equivalent target")
	var remembered: Vector3 = bb.get_var(&"last_known_pos")
	var wall := _wall(Vector3(0, 1, -4), Vector3(14, 4, 0.25))
	await get_tree().physics_frame
	await get_tree().physics_frame
	player.position.z = -12
	enemy.position.z = -12
	sensor._physics_process(0.1)
	_check(not bb.get_var(&"target_visible") and not bb.get_var(&"can_shoot"), "Wall blocks sight and shooting")
	_check(bb.get_var(&"last_known_pos") == remembered and observer.observed_target_position() == remembered, "Lost sight uses snapshot after target moves")
	var shoot := load("res://Scripts/Enemies/BT/Tasks/bt_shoot.gd").new() as BTAction
	_check(not shoot._result_hits_target({"collider": player}, enemy), "Other Player is not selected NPC shot result")
	_check(shoot._result_hits_target({"collider": enemy}, enemy), "Exact NPC shot result accepted")
	var child := Node3D.new()
	enemy.add_child(child)
	_check(shoot._result_hits_target({"collider": child}, enemy), "Selected target child accepted")
	var projectile := FirearmProjectile.new()
	add_child(projectile)
	projectile.launch(Vector3.FORWARD * 100, 1.0, enemy.get_rid(), 100, 19)
	projectile._apply_damage(observer, Vector3.BACK, observer.position)
	sensor._physics_process(0.01)
	_check(observer.last_attacker != null and observer.last_attacker.get_ref() == enemy, "Projectile identifies NPC attacker")
	_check(sensor.enemy_memory[enemy.get_instance_id()].source == &"hit", "Hit knowledge is distinct from vision")
	var seen_before: float = sensor.enemy_memory[enemy.get_instance_id()].last_seen
	_check(sensor.enemy_memory[enemy.get_instance_id()].last_contact >= seen_before, "Hit updates combat contact independently")
	projectile.queue_free()
	observer.damage_received.emit(1.0, Vector3.ZERO, Vector3.ZERO)
	sensor._physics_process(0.01)
	_check(observer.last_attacker == null, "Legacy damage source remains unknown")
	var ally_before := sensor.enemy_memory.has(actors[2].get_instance_id())
	observer.receive_projectile_damage(1, Vector3.ZERO, Vector3.ZERO, actors[2])
	sensor._physics_process(0.01)
	_check(sensor.enemy_memory.has(actors[2].get_instance_id()) == ally_before, "Friendly fire does not create hostile target")
	var neutral := Faction.new()
	neutral.default_disposition = Faction.Disposition.NEUTRAL
	observer.faction = neutral
	sensor.enemy_memory.clear()
	bb.set_var(&"target", null)
	bb.set_var(&"has_last_known", false)
	sensor._physics_process(0.01)
	_check(sensor.enemy_memory.is_empty(), "Neutral observer does not initiate combat")
	observer.receive_projectile_damage(1, Vector3.ZERO, Vector3.ZERO, enemy)
	sensor._physics_process(0.01)
	_check(bb.get_var(&"target") == enemy and not bb.get_var(&"target_visible"), "Neutral retaliates against actual NPC without inventing LOS")
	_check(sensor.detection_level() == 0.0, "NPC fight does not illuminate player HUD")
	observer.receive_projectile_damage(1, Vector3.ZERO, Vector3.ZERO, player)
	sensor._physics_process(0.01)
	_check(sensor.is_hostile_sensor() and sensor.detection_level() >= 0.99, "Player retaliation uses player HUD semantics")
	_check(sensor.enemy_memory[player.get_instance_id()].recognized_parts == 0, "Hit awareness never seeds visual recognition")
	# Consume only selected enemy's investigation; leave the other memory pending.
	var selected_now: Node3D = bb.get_var(&"target")
	sensor.enemy_memory[selected_now.get_instance_id()].last_contact = -999.0
	sensor._prev_alert = ScavPerception.Alert.SUSPICIOUS
	bb.set_var(&"has_last_known", false)
	sensor._physics_process(0.01)
	_check(sensor.enemy_memory[selected_now.get_instance_id()].investigated, "Completed investigation consumes selected observation")
	var enemy_id := enemy.get_instance_id()
	enemy.queue_free()
	await get_tree().process_frame
	sensor._physics_process(0.01)
	_check(not sensor.enemy_memory.has(enemy_id), "Freed enemy is removed safely")
	wall.add_to_group(&"ai_vision_transparent")
	_check(sensor._can_see(player), "Tagged glass permits vision")
	_check(not shoot._result_hits_target(shoot._cast_ray(observer, Vector3(0, 1, 0), player.position + Vector3.UP), player), "Glass still blocks firearm trace")
	wall.queue_free()
	await get_tree().physics_frame
	await get_tree().physics_frame
	player.position = Vector3(0, 0, 10)
	_check(not sensor._can_see(player), "Outside FOV is not visible")
	player.position = Vector3(0, 0, -8)
	_check(sensor._can_see(player), "Target reacquired inside FOV")
	player.crouching_collision_shape.disabled = false
	_check(shoot._get_aim_pos(player) == player.crouching_collision_shape.global_position, "Crouched shot uses short collider center")
	player.crouching_collision_shape.disabled = true
	bb.set_var(&"alert", ScavPerception.Alert.SUSPICIOUS)
	bb.set_var(&"has_last_known", false)
	sensor._on_sound_emitted(Vector3(1, 0, -3), 80, &"gunshot", player)
	_check(bb.get_var(&"has_last_known"), "Neutral retaliation still hears player")
	sensor.enemy_memory[player.get_instance_id()].last_contact = -999.0
	player.position = Vector3(0, 0, 10)
	sensor._physics_process(0.01)
	_check(sensor.enemy_memory[player.get_instance_id()].source == &"hearing" and sensor.enemy_memory[player.get_instance_id()].position == Vector3(1, 0, -3), "Hearing observation survives next sensor projection")
	bb.set_var(&"has_last_known", false)
	sensor._on_sound_emitted(Vector3(1, 0, -3), 80, &"impact", null)
	_check(bb.get_var(&"has_last_known"), "Unattributed environmental sound investigates without identity")
	await _integrated_combat(observer, actors[2], player)


func _check_part_visibility(sensor: ScavPerception, enemy: HostileNPC) -> void:
	var eye := sensor.global_position + Vector3.UP * sensor._eye_height()
	var blockers: Array[StaticBody3D] = []
	for height in ScavPerception.VISION_SAMPLE_HEIGHTS:
		var midpoint := eye.lerp(sensor._aim_point(enemy, height), 0.5)
		blockers.append(_wall(midpoint, Vector3(0.25, 0.10, 0.10)))
	var glass := ScavPerception.AI_VISION_TRANSPARENT_GROUP
	blockers[0].add_to_group(glass)
	await get_tree().physics_frame
	await get_tree().physics_frame
	var fill_time := 1.0 / sensor._detection_gain_rate(enemy, sensor.global_position.distance_to(enemy.global_position))
	var record := sensor._memory_for(enemy)
	_check(sensor._sample_visible_parts(enemy) == 1, "Partial cover exposes only the head sample")
	sensor._physics_process(fill_time * 0.6)
	_check(record.visible and not record.can_shoot, "Partial exposure does not yet authorize a shot")
	blockers[0].remove_from_group(glass)
	blockers[1].add_to_group(glass)
	_check(sensor._sample_visible_parts(enemy) == 2, "Changed cover exposes only the chest sample")
	sensor._physics_process(fill_time * 0.6)
	_check(not record.can_shoot, "Alternating exposed parts cannot pool recognition")
	sensor._physics_process(fill_time * 0.5)
	_check(record.can_shoot and record.recognized_parts == 2, "A single part reaching full detection authorizes a shot")
	blockers[1].remove_from_group(glass)
	sensor._physics_process(0.1)
	_check(not record.visible and not record.can_shoot and record.recognized_parts == 2, "Brief full cover preserves recognition but removes fresh sight and shot permission")
	# A sentinel keeps this check deterministic when both ticks share a millisecond.
	record.observed_at = -1.0
	blockers[2].add_to_group(glass)
	sensor._physics_process(fill_time * 0.01)
	_check(record.visible and not record.can_shoot and record.observed_at == -1.0, "A new part cannot inherit recognition or refresh the memory snapshot")
	blockers[2].remove_from_group(glass)
	blockers[1].add_to_group(glass)
	sensor._physics_process(fill_time * 0.01)
	_check(record.can_shoot and record.part_levels[1] < 1.0, "Re-exposing the recognized part authorizes a shot before refill")
	blockers[1].remove_from_group(glass)
	sensor._physics_process(2.0 / sensor._detect_decay_per_sec())
	_check(record.recognized_parts == 0 and record.part_levels[1] == 0.0, "Full decay clears the recognized part")
	blockers[1].add_to_group(glass)
	sensor._physics_process(fill_time * 0.1)
	_check(record.visible and not record.can_shoot, "A fully forgotten part must fill again")
	for blocker in blockers:
		blocker.queue_free()
	await get_tree().process_frame
	await get_tree().physics_frame


func _wall(pos: Vector3, size: Vector3) -> StaticBody3D:
	var body := StaticBody3D.new()
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = size
	shape.shape = box
	body.add_child(shape)
	body.position = pos
	add_child(body)
	return body

func _integrated_combat(observer: HostileNPC, victim: HostileNPC, player: CogitoPlayer) -> void:
	_wall(Vector3(0, -0.5, 0), Vector3(30, 1, 30))
	player.position = Vector3(100, 0, 100)
	observer.position = Vector3.ZERO
	observer.rotation = Vector3.ZERO
	observer.velocity = Vector3.ZERO
	observer.faction = load("res://Scene/Enemies/Factions/scav_faction.tres")
	observer.ai_profile = observer.ai_profile.duplicate()
	observer.ai_profile.accuracy = 1.0
	observer.ai_profile.strafe_after_shots = 1000
	observer.ai_profile.time_to_detect_close = 0.01
	observer.ai_profile.time_to_detect_far = 0.01
	victim.position = Vector3(0, 0, -6)
	victim.faction = Faction.new()
	victim.faction.faction_name = "IntegratedEnemy"
	victim.get_node("CogitoHealthAttribute").set_attribute(10000, 10000)
	var sensor := observer.get_node("Perception") as ScavPerception
	sensor.enemy_memory.clear()
	var bb: Blackboard = observer.bt_player.blackboard
	bb.set_var(&"target", null)
	bb.set_var(&"has_last_known", false)
	bb.set_var(&"combat_reacted", false)
	bb.set_var(&"shots_fired_since_strafe", 0)
	var start_ammo: int = bb.get_var(&"ammo")
	await get_tree().physics_frame
	await get_tree().physics_frame
	sensor.set_physics_process(true)
	observer.bt_player.active = true
	await get_tree().create_timer(1.5).timeout
	observer.bt_player.active = false
	sensor.set_physics_process(false)
	_check(bb.get_var(&"target") == victim, "Active production BT selects hostile NPC")
	_check(bb.get_var(&"ammo") < start_ammo, "Active production BT spends finite ammo")
	_check(victim.get_node("CogitoHealthAttribute").value_current < 10000, "NPC projectile travels and damages actual NPC")
	_check(victim.last_attacker != null and victim.last_attacker.get_ref() == observer, "Travelling NPC shot retains shooter identity")
	_check(sensor.detection_level() == 0.0, "NPC-only combat leaves player HUD empty")
	var shot_task := load("res://Scripts/Enemies/BT/Tasks/bt_shoot.gd").new() as BTAction
	shot_task.initialize(observer, bb, self)
	bb.set_var(&"reaction_remaining", 0.2)
	bb.set_var(&"combat_reacted", false)
	bb.set_var(&"can_shoot", true)
	shot_task.execute(0.05)
	var remaining: float = bb.get_var(&"reaction_remaining")
	shot_task.abort()
	shot_task.execute(0.05)
	_check(bb.get_var(&"reaction_remaining") < remaining, "Reaction delay survives task abort and reentry")
	bb.set_var(&"combat_reacted", false)
	bb.set_var(&"reaction_remaining", 0.3)
	shot_task.execute(0.05)
	_check(not bb.get_var(&"combat_reacted") and bb.get_var(&"reaction_remaining") > 0.2, "Target change resets reaction even in running task")
	shot_task.abort()
	var ammo_after: int = bb.get_var(&"ammo")
	observer.equipped_weapon_data = null
	bb.set_var(&"combat_reacted", true)
	shot_task.execute(0.2)
	_check(bb.get_var(&"ammo") == ammo_after, "Initialized BT failed spawn does not consume ammo")
	shot_task.abort()
	bb.set_var(&"last_known_pos", Vector3(10, 0, 0))
	victim.position = Vector3(-10, 0, 0)
	observer.rotation = Vector3.ZERO
	observer.rotation_speed = 1.0
	var reload_task := load("res://Scripts/Enemies/BT/Tasks/bt_reload.gd").new() as BTAction
	reload_task.initialize(observer, bb, self)
	reload_task._move_while_reloading(observer, 0.01)
	_check((-observer.basis.z).dot(Vector3.RIGHT) > 0.99, "Reload faces remembered position, not hidden live target")
