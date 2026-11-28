extends Weapon_Resource
class_name Shotgun_Resource
## Weapon resource for semi-auto and tubular-magazine shotguns with multi-pellet cone dispatch.

@export_group("Shotgun")
## Default pellets per shot when the chambered ammo does not specify a count.
@export var pellet_count: int = 8
## Hip-fire spread cone half-angle in degrees.
@export var spread_deg_hip: float = 3.2
## ADS spread cone half-angle in degrees.
@export var spread_deg_ads: float = 2.2
## Minimum seconds between trigger pulls.
@export var trigger_reset_time: float = 0.14


func _init() -> void:
	magazine_capacity = 4
	chamber_capacity = 1
	locks_open_on_empty = true
	auto_chambers_on_empty_reload = false
	manual_cycle_required = false


func get_fire_mode() -> FireMode:
	return FireMode.SEMI


func get_fire_cooldown() -> float:
	return trigger_reset_time


func fire(ctx: Dictionary) -> void:
	var item := ctx.get("item_ref") as WieldableItemPD
	if item != null and not item.parts_allow_fire():
		return

	var shot := _resolve_muzzle_shot(ctx)
	var chambered_ammo := ctx.get("chambered_ammo") as AmmoItemPD
	var count := _resolve_pellet_count(chambered_ammo)
	var is_aiming := bool(ctx.get("is_aiming", false))
	var cone_deg := _resolve_spread_cone_deg(chambered_ammo, count, is_aiming)

	var base_dir: Vector3 = (shot["direction"] as Vector3).normalized()
	var ref_up := Vector3.RIGHT if absf(base_dir.dot(Vector3.UP)) > 0.99 else Vector3.UP
	var right := base_dir.cross(ref_up).normalized()
	var up := right.cross(base_dir).normalized()

	match Type:
		FireType.HITSCAN:
			_fire_hitscan_pellets(ctx, shot, item, chambered_ammo, count, cone_deg, right, up)
		FireType.PROJECTILE:
			_fire_projectile_pellets(ctx, shot, item, chambered_ammo, count, cone_deg, right, up)


func start_reload(weapon: Node) -> bool:
	var firearm := weapon as CogitoFirearm
	if firearm == null or firearm._mechanics == null or firearm._item_ref == null:
		return false
	var current_mag := firearm._item_ref.get_magazine()
	if current_mag == null or current_mag.is_internal_magazine:
		if firearm.has_method(&"start_eft_internal_reload"):
			return bool(firearm.start_eft_internal_reload(current_mag != null))
	return false


func play_post_fire_visual(weapon: Node) -> void:
	var firearm := weapon as CogitoFirearm
	if firearm == null or firearm._shoot_motion == null:
		return
	firearm._shoot_motion.fire_part_locked = locks_open_on_empty \
		and firearm._mechanics != null and firearm._mechanics.bolt_locked_open


func on_reload_chamber_feed(weapon: Node) -> void:
	var firearm := weapon as CogitoFirearm
	if firearm == null or firearm._shoot_motion == null:
		return
	var locked := locks_open_on_empty \
		and firearm._mechanics != null and firearm._mechanics.bolt_locked_open
	if not locked and firearm._shoot_motion.fire_part_locked:
		firearm._shoot_motion.release_fire_part_lock()
	firearm._shoot_motion.fire_part_locked = locked


func _resolve_pellet_count(chambered_ammo: AmmoItemPD) -> int:
	if chambered_ammo != null:
		if chambered_ammo.has_meta("pellet_count"):
			return maxi(int(chambered_ammo.get_meta("pellet_count")), 1)
		return maxi(chambered_ammo.pellet_count, 1)
	return maxi(pellet_count, 1)


func _resolve_spread_cone_deg(chambered_ammo: AmmoItemPD, count: int, is_aiming: bool) -> float:
	if chambered_ammo != null and (chambered_ammo.has_meta("spread_deg") or chambered_ammo.spread_deg > 0.0):
		var raw_spread := float(chambered_ammo.get_meta("spread_deg")) if chambered_ammo.has_meta("spread_deg") else chambered_ammo.spread_deg
		var cone_deg := maxf(raw_spread, 0.0)
		if is_aiming and spread_deg_hip > 0.0:
			cone_deg *= spread_deg_ads / spread_deg_hip
		return cone_deg
	if count == 1:
		# Single slug stays accurate unless the cartridge explicitly defines spread.
		return 0.0
	return maxf(spread_deg_ads if is_aiming else spread_deg_hip, 0.0)


func _sample_cone_direction(base_dir: Vector3, right: Vector3, up: Vector3, cone_deg: float) -> Vector3:
	if cone_deg <= 0.0:
		return base_dir
	var cone_rad := deg_to_rad(cone_deg)
	var phi := randf() * TAU
	# Square-root radial sampling gives uniform density across the circular pattern.
	var theta := sqrt(randf()) * cone_rad
	var radial_dir := right * cos(phi) + up * sin(phi)
	return (base_dir * cos(theta) + radial_dir * sin(theta)).normalized()


func _fire_hitscan_pellets(
	ctx: Dictionary,
	shot: Dictionary,
	item: WieldableItemPD,
	chambered_ammo: AmmoItemPD,
	count: int,
	cone_deg: float,
	right: Vector3,
	up: Vector3
) -> void:
	var world := ctx.get("world_3d") as World3D
	if world == null:
		return
	var pic := ctx.get("player_interaction_component") as PlayerInteractionComponent
	var shooter_rid: RID = RID()
	if pic != null and pic.player_rid:
		shooter_rid = pic.player_rid
	var attacker: Node = pic.player if pic != null else null
	var ammo_dmg_mult: float = chambered_ammo.damage_multiplier if chambered_ammo != null else 1.0
	var origin: Vector3 = shot["origin"]
	var base_dir: Vector3 = (shot["direction"] as Vector3).normalized()
	var total_distance := float(shot["range"]) + HITSCAN_OVERSHOOT

	for _i in range(count):
		var pellet_dir := _sample_cone_direction(base_dir, right, up, cone_deg)
		var end: Vector3 = origin + pellet_dir * total_distance
		var query := PhysicsRayQueryParameters3D.create(origin, end)
		if shooter_rid.is_valid():
			query.exclude = [shooter_rid]
		query.collision_mask = COLLISION_MASK_DAMAGE
		var result := world.direct_space_state.intersect_ray(query)
		if result and item != null:
			_deal_damage(result.collider, pellet_dir, result.position, item, attacker, ammo_dmg_mult)


func _fire_projectile_pellets(
	ctx: Dictionary,
	shot: Dictionary,
	item: WieldableItemPD,
	chambered_ammo: AmmoItemPD,
	count: int,
	cone_deg: float,
	right: Vector3,
	up: Vector3
) -> void:
	var scene_tree := ctx.get("scene_tree") as SceneTree
	if scene_tree == null:
		return
	var pic := ctx.get("player_interaction_component") as PlayerInteractionComponent
	var shooter_rid: RID = RID()
	if pic != null and pic.player_rid:
		shooter_rid = pic.player_rid
	var ammo_dmg_mult: float = chambered_ammo.damage_multiplier if chambered_ammo != null else 1.0
	var ammo_vel_mult: float = chambered_ammo.velocity_multiplier if chambered_ammo != null else 1.0
	var base_damage: float = item.get_effective_damage() if item != null else 0.0
	var pellet_damage := base_damage * ammo_dmg_mult
	var origin: Vector3 = shot["origin"]
	var base_dir: Vector3 = (shot["direction"] as Vector3).normalized()
	var shot_range := float(shot["range"])
	var ammo_path := ""
	if chambered_ammo != null:
		ammo_path = chambered_ammo.resource_path
		if ammo_path.is_empty():
			ammo_path = str(ctx.get("chambered_ammo_path", ""))

	for _i in range(count):
		var pellet_dir := _sample_cone_direction(base_dir, right, up, cone_deg)
		var proj := spawn_projectile(
			scene_tree,
			origin,
			pellet_dir,
			pellet_damage,
			shooter_rid,
			shot_range,
			COLLISION_MASK_DAMAGE,
			ammo_vel_mult,
			item
		)
		if proj != null and chambered_ammo != null:
			proj.set_meta("ammo_path", ammo_path)
			proj.set_meta("penetration_power", chambered_ammo.penetration_power)
