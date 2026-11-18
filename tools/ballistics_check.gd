extends Node3D
## Run this scene through the editor; checks the production flight script in a real physics world.

const ProjectileScript = preload("res://Scripts/Weapons/firearm_projectile.gd")
const DAMAGE_MASK: int = 19

class ModifiedWeapon:
	extends WieldableItemPD
	var test_parts: Array[AttachmentItemPD] = []
	func get_attached_items() -> Array[AttachmentItemPD]:
		return test_parts

class PlayerReceiver:
	extends StaticBody3D
	var received_damage: float = 0.0
	func take_damage(amount: float) -> void:
		received_damage += amount

class NpcReceiver:
	extends StaticBody3D
	signal damage_received(amount: float, direction: Vector3, hit_position: Vector3)
	var received_damage: float = 0.0
	var received_direction := Vector3.ZERO
	var received_position := Vector3.ZERO
	func _init() -> void:
		damage_received.connect(func(amount: float, direction: Vector3, hit_position: Vector3):
			received_damage += amount
			received_direction = direction
			received_position = hit_position)

class PropReceiver:
	extends StaticBody3D
	signal damage_received(amount: float)
	var received_damage: float = 0.0
	func _init() -> void:
		damage_received.connect(func(amount: float): received_damage += amount)

var check_result: Dictionary = {}
var _checks: int = 0
var _failures: Array[String] = []
var _projectiles: Array[ProjectileScript] = []


func _ready() -> void:
	var player := _box(PlayerReceiver.new(), Vector3(10, 0, 100), 16) as PlayerReceiver
	var npc := _box(NpcReceiver.new(), Vector3(10, 0, 200)) as NpcReceiver
	var prop := _box(PropReceiver.new(), Vector3(10, 0, 300)) as PropReceiver
	_box(StaticBody3D.new(), Vector3(5, 0, 400))
	var covered := _box(PlayerReceiver.new(), Vector3(10, 0, 400), 16) as PlayerReceiver
	var shooter := _box(StaticBody3D.new(), Vector3(0, 0, 500))
	var excluded_target := _box(PlayerReceiver.new(), Vector3(10, 0, 500), 16) as PlayerReceiver
	_box(StaticBody3D.new(), Vector3(0, 0, 600))
	var inside_target := _box(PlayerReceiver.new(), Vector3(10, 0, 600), 16) as PlayerReceiver
	_box(StaticBody3D.new(), Vector3(5, 0, 700), 4)
	var corpse_target := _box(PlayerReceiver.new(), Vector3(10, 0, 700), 16) as PlayerReceiver
	var live_target := _box(PlayerReceiver.new(), Vector3(10, 0, 800), 16) as PlayerReceiver
	var weapon_paths := [
		["res://Scene/Weapons/Firearms/AR/AK47/AK47.tres", "res://Scene/Weapons/Firearms/AR/AK47/Ak-47_Wieldable.tres"],
		["res://Scene/Weapons/Firearms/Bolt-action/M700/M700.tres", "res://Scene/Weapons/Firearms/Bolt-action/M700/M700_Wieldable.tres"],
		["res://Scene/Weapons/Firearms/Pistol/USP/usp.tres", "res://Scene/Weapons/Firearms/Pistol/USP/usp_w.tres"],
	]
	var weapon_targets: Array[PropReceiver] = []
	for index in weapon_paths.size():
		weapon_targets.append(_box(PropReceiver.new(), Vector3(10, 0, 900 + index * 100)) as PropReceiver)
	var scav_target := _box(PlayerReceiver.new(), Vector3(10, 0, 1200), 16) as PlayerReceiver
	await get_tree().physics_frame
	await get_tree().physics_frame

	var flight := _round(Vector3(0, 1000, 0), Vector3(100, 0, 0))
	flight.gravity_acceleration = 9.81
	flight._advance_flight(1.0)
	_check(absf(flight.global_position.x - 100.0) < 0.002, "No-drag time of flight: 100m in 1s")
	_check(absf(flight.global_position.y - 995.095) < 0.002, "No-drag analytical drop: g*t*t/2")
	_check(absf(flight.flight_velocity.y + 9.81) < 0.002, "Gravity updates vertical velocity")
	_check(not flight.is_in_group("Persist") and not flight.is_in_group("interactable"), "Flight has no pickup/save ownership")
	_check(flight.freeze and flight.collision_layer == 0 and flight.collision_mask == 0, "Sweeps own projectile collision")

	var dragged := _round(Vector3(0, 1000, 10), Vector3(100, 0, 0))
	dragged.drag_per_meter = 0.001
	dragged._advance_flight(1.0)
	_check(absf(dragged.flight_velocity.x - 100.0 / 1.1) < 0.002, "Quadratic drag speed matches v0/(1+k*v0*t)")
	_check(dragged.global_position.x < flight.global_position.x, "Drag reduces distance travelled")
	var previous_speed := dragged.flight_velocity.length()
	dragged._advance_flight(0.1)
	_check(dragged.flight_velocity.length() < previous_speed, "Drag continues reducing speed")

	var thin_wall := _round(Vector3(0, 0, 100), Vector3(1000, 0, 0))
	_check(player.received_damage == 0.0, "Launch causes no instantaneous damage")
	thin_wall._advance_flight(0.02)
	_check(player.received_damage == 12.5, "Thin-wall sweep hits player layer and take_damage API")
	_check(thin_wall.is_queued_for_deletion(), "Round stops after its first hit")
	thin_wall._advance_flight(0.02)
	_check(player.received_damage == 12.5, "A stopped round cannot damage twice")

	var npc_round := _round(Vector3(0, 0, 200), Vector3(1000, 0, 0))
	npc_round._advance_flight(0.02)
	_check(npc.received_damage == 12.5 and npc.received_direction.is_equal_approx(Vector3.RIGHT), "NPC three-argument damage signal")
	_check(absf(npc.received_position.x - 9.99) < 0.002, "Damage carries the swept impact point")
	_round(Vector3(0, 0, 300), Vector3(1000, 0, 0))._advance_flight(0.02)
	_check(prop.received_damage == 12.5, "Prop one-argument damage signal")
	_round(Vector3(0, 0, 400), Vector3(1000, 0, 0))._advance_flight(0.02)
	_check(covered.received_damage == 0.0, "World cover blocks the target behind it")
	_round(Vector3(0, 0, 500), Vector3(1000, 0, 0), shooter.get_rid())._advance_flight(0.02)
	_check(excluded_target.received_damage == 12.5, "Shooter RID is excluded even when the round starts inside it")
	var inside_cover := _round(Vector3(0, 0, 600), Vector3(1000, 0, 0))
	inside_cover._advance_flight(0.02)
	_check(inside_cover.is_queued_for_deletion() and inside_target.received_damage == 0.0, "Starting inside cover stops the round")
	_round(Vector3(0, 0, 700), Vector3(1000, 0, 0))._advance_flight(0.02)
	_check(corpse_target.received_damage == 12.5, "Corpse interaction layer is outside the damage mask")

	var range_round := _round(Vector3(0, 1000, 20), Vector3(100, 0, 0), RID(), 5.0)
	range_round._advance_flight(0.1)
	_check(range_round.is_queued_for_deletion() and absf(range_round.global_position.x - 5.0) < 0.002, "Range cleanup stops at the configured path length")
	var expired := _round(Vector3(0, 1000, 30), Vector3(100, 0, 0))
	expired.max_lifetime = 0.05
	expired._advance_flight(0.1)
	_check(expired.is_queued_for_deletion() and absf(expired.global_position.x - 5.0) < 0.002, "Lifetime cleanup does not simulate beyond expiry")
	var invalid := _round(Vector3(0, 1000, 40), Vector3(INF, 0, 0))
	_check(invalid.is_queued_for_deletion(), "Non-finite launch is rejected")

	for index in weapon_paths.size():
		var data := load(weapon_paths[index][0]) as Weapon_Resource
		var item := load(weapon_paths[index][1]) as WieldableItemPD
		_check(data != null and item != null and data.Type == Weapon_Resource.FireType.PROJECTILE \
				and data.bulletProjectileToLoad != null, "Firearm %d has a configured projectile resource" % index)
		if data == null or item == null or data.bulletProjectileToLoad == null:
			continue
		var muzzle := Marker3D.new()
		add_child(muzzle)
		muzzle.global_position = Vector3(0, 0, 900 + index * 100)
		var aim_point := muzzle.global_position + Vector3(100, 2, 2)
		var child_count := get_child_count()
		data.fire({"bullet_point": muzzle, "aim_point": aim_point,
			"item_ref": item, "player_interaction_component": null,
			"scene_tree": get_tree(), "shot_range": 100.0})
		var projectile := get_child(get_child_count() - 1) as ProjectileScript
		_check(get_child_count() == child_count + 1 and projectile != null, "Firearm %d dispatch creates a flight round" % index)
		if projectile == null:
			muzzle.queue_free()
			continue
		_projectiles.append(projectile)
		projectile.set_physics_process(false)
		_check(projectile.global_position.is_equal_approx(muzzle.global_position), "Firearm %d launches at the muzzle" % index)
		var expected_velocity := (aim_point - muzzle.global_position).normalized() * float(data.weaponVelocity)
		_check(projectile.flight_velocity.is_equal_approx(expected_velocity), "Firearm %d preserves aim and resource muzzle velocity" % index)
		projectile._advance_flight(0.05)
		_check(weapon_targets[index].received_damage == item.get_effective_damage(), "Firearm %d carries item damage through impact" % index)
		_check_modified_velocity(data, muzzle, aim_point)
		muzzle.queue_free()

	var snapshot_data := load(weapon_paths[0][0]) as Weapon_Resource
	var snapshot_item := load(weapon_paths[0][1]) as WieldableItemPD
	var snapshot_muzzle := Marker3D.new()
	add_child(snapshot_muzzle)
	var frozen_origin := Vector3(0, 1000, 50)
	snapshot_muzzle.global_position = frozen_origin + Vector3.UP
	snapshot_data.fire({"bullet_point": snapshot_muzzle, "shot_origin": frozen_origin,
		"shot_direction": Vector3(2, 0, 0), "aim_point": frozen_origin + Vector3.FORWARD,
		"item_ref": snapshot_item, "player_interaction_component": null,
		"scene_tree": get_tree(), "shot_range": 100.0})
	var snapshot_round := get_child(get_child_count() - 1) as ProjectileScript
	_projectiles.append(snapshot_round)
	snapshot_round.set_physics_process(false)
	_check(snapshot_round.global_position.is_equal_approx(frozen_origin), "Shot snapshot preserves origin when the muzzle later moves")
	_check(snapshot_round.flight_velocity.is_equal_approx(Vector3.RIGHT * float(snapshot_data.weaponVelocity)), "Explicit recoil direction overrides convergence and preserves muzzle speed")
	var invalid_direction := snapshot_data._resolve_muzzle_shot({"bullet_point": snapshot_muzzle,
		"aim_point": snapshot_muzzle.global_position + Vector3.FORWARD, "shot_direction": Vector3(INF, 0, 0)})
	_check(invalid_direction.direction.is_equal_approx(Vector3.FORWARD), "Invalid explicit direction safely retains legacy convergence")
	snapshot_muzzle.queue_free()

	var scav_data := load(weapon_paths[2][0]) as Weapon_Resource
	scav_data.spawn_projectile(get_tree(), Vector3(0, 0, 1200), Vector3.RIGHT, 7.0, RID(), 100.0, DAMAGE_MASK)
	var scav_round := get_child(get_child_count() - 1) as ProjectileScript
	_projectiles.append(scav_round)
	scav_round.set_physics_process(false)
	scav_round._advance_flight(0.05)
	_check(scav_target.received_damage == 7.0, "Shared Scav spawn route hits the player with its damage mask")

	var live_round := _round(Vector3(0, 0, 800), Vector3(1000, 0, 0))
	live_round.set_physics_process(true)
	await get_tree().physics_frame
	await get_tree().physics_frame
	_check(live_target.received_damage == 12.5, "Real physics ticks advance the production projectile")
	for projectile in _projectiles:
		if is_instance_valid(projectile):
			projectile.queue_free()
	check_result = {"passed": _failures.is_empty(), "checks": _checks, "failures": _failures}
	print("Ballistics check: %s %s" % ["PASS" if _failures.is_empty() else "FAIL", JSON.stringify(check_result)])


func _check_modified_velocity(data: Weapon_Resource, muzzle: Marker3D, aim_point: Vector3) -> void:
	var modified_data := data.duplicate() as Weapon_Resource
	modified_data.velocity_modifier_percent = 2.0
	var first := AttachmentItemPD.new()
	first.velocity_modifier_percent = -3.0
	var second := AttachmentItemPD.new()
	second.velocity_modifier_percent = 8.0
	var modified_item := ModifiedWeapon.new()
	modified_item.test_parts.assign([first, second])
	var ammo := AmmoItemPD.new()
	ammo.velocity_multiplier = 1.1
	var expected_speed := float(data.weaponVelocity) * 1.07
	var direction := (aim_point - muzzle.global_position).normalized()

	modified_data.fire({"bullet_point": muzzle, "aim_point": aim_point,
		"item_ref": modified_item, "player_interaction_component": null, "chambered_ammo": ammo,
		"scene_tree": get_tree(), "shot_range": 100.0})
	var player_round := get_child(get_child_count() - 1) as ProjectileScript
	_check(player_round != null and player_round.flight_velocity.is_equal_approx(direction * expected_speed * 1.1),
		"%s applies summed weapon/mod velocity deltas to the chambered ammo speed" % data.weaponName)
	if player_round != null:
		player_round.queue_free()

	var npc_round := modified_data.spawn_projectile(get_tree(), muzzle.global_position, direction,
		7.0, RID(), 100.0, DAMAGE_MASK, 1.0, modified_item) as ProjectileScript
	_check(npc_round != null and npc_round.flight_velocity.is_equal_approx(direction * expected_speed),
		"%s applies the same weapon/mod velocity deltas on the Scav spawn route" % data.weaponName)
	if npc_round != null:
		npc_round.queue_free()


func _box(body: StaticBody3D, at: Vector3, layer: int = 1) -> StaticBody3D:
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(0.02, 2, 2)
	shape.shape = box
	body.add_child(shape)
	body.collision_layer = layer
	body.collision_mask = 0
	add_child(body)
	body.global_position = at
	return body


func _round(at: Vector3, velocity: Vector3, shooter_rid: RID = RID(), shot_range: float = 1000.0) -> ProjectileScript:
	var projectile := ProjectileScript.new()
	projectile.gravity_acceleration = 0.0
	projectile.drag_per_meter = 0.0
	add_child(projectile)
	projectile.global_position = at
	projectile.launch(velocity, 12.5, shooter_rid, shot_range, DAMAGE_MASK)
	projectile.set_physics_process(false)
	_projectiles.append(projectile)
	return projectile


func _check(condition: bool, description: String) -> void:
	_checks += 1
	if not condition:
		_failures.append(description)
		push_error("Ballistics check: " + description)
