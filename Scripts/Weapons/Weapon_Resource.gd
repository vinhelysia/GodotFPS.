extends Resource
class_name Weapon_Resource


@export var weaponName: String
@export_group("Recoil")
@export var recoilVertical: float
@export var recoilHorizontal: float
@export var recoilRecovery: float = 5.0


@export_flags("Hitscan", "Projectile") var Type
@export var bulletProjectileToLoad: PackedScene
@export var weaponVelocity: int
## Signed percentage points from the weapon template, before attachment modifiers.
@export var velocity_modifier_percent: float = 0.0

@export_group("Audio")
## How loud a shot is to NPC hearing (SoundEvents propagation radius scales with
## this). Suppressed / small-caliber weapons should set this lower for stealth;
## it does not affect the audible SFX volume, only AI perception range.
@export var gunshot_loudness: float = 80.0

@export_group("Firearm Mechanics")
@export var magazine_capacity: int = 30
@export var chamber_capacity: int = 1
@export var locks_open_on_empty: bool = false
@export var auto_chambers_on_empty_reload: bool = true
@export var manual_cycle_required: bool = false

func get_mechanics_config() -> Dictionary:
	return {
		"magazine_capacity": magazine_capacity,
		"chamber_capacity": chamber_capacity,
		"auto_chambers_on_empty_reload": auto_chambers_on_empty_reload,
		"locks_open_on_empty": locks_open_on_empty,
		"has_bolt_catch": locks_open_on_empty,
		"manual_cycle_required": manual_cycle_required,
		"bolt_action": false,
		"reload_mode": FirearmMechanicalState.RELOAD_MODE_EXTERNAL_MAG,
	}

# ── Fire Type (matches @export_flags bit positions) ───────────────────────────
enum FireType { HITSCAN = 1, PROJECTILE = 2 }

# ── Fire Mode (live weapons: AR=AUTO, bolt=BOLT_ACTION, pistol=SEMI) ───────────
enum FireMode { SEMI, AUTO, BOLT_ACTION }

func get_fire_mode() -> FireMode:
	return FireMode.SEMI

# ── Virtual: Fire cooldown ─────────────────────────────────────────────────────
## Seconds between shots. Subclasses override for RPM-based or trigger-reset values.
func get_fire_cooldown() -> float:
	return 0.1


# ── Virtual: Fire dispatch ─────────────────────────────────────────────────────
## Execute the actual shot. Default dispatches hitscan or projectile based on Type.
## ctx keys: bullet_point, camera_collision, is_aiming, item_ref,
##           player_interaction_component, world_3d, viewport, scene_tree
func fire(ctx: Dictionary) -> void:
	var item := ctx.get("item_ref") as WieldableItemPD
	if item != null and not item.parts_allow_fire():
		return
	match Type:
		FireType.HITSCAN: _hitscan_fire(ctx)
		FireType.PROJECTILE: _projectile_fire(ctx)


# ── Virtual: Post-fire visual ─────────────────────────────────────────────────
## Called after a confirmed shot. Run any type-specific visual side-effects
## (bolt root tween, hammer tween, slide-lock detection).
func play_post_fire_visual(_weapon: Node) -> void:
	pass


# ── Virtual: Animation finished ───────────────────────────────────────────────
## Called from the weapon's _on_anim_finished. Use to react to bolt-cycle
## animations completing without polluting the orchestrator with type checks.
func on_anim_finished(_weapon: Node, _anim_name: StringName) -> void:
	pass


# ── Virtual: Reset state on equip ─────────────────────────────────────────────
## Called from the weapon's _reset_state. Snap mechanical parts to rest pose.
func on_reset(_weapon: Node) -> void:
	pass


# ── Virtual: Shell ejection ownership ─────────────────────────────────────────
## True if this resource drives its own shell-eject timing (e.g. bolt-action
## with a timed shell_eject_delay). When true, the orchestrator skips its
## ON_FIRE shell spawn so the resource can do it at the right moment.
func handles_own_shell_eject(_weapon: Node) -> bool:
	return false


# ── Virtual: Type-specific reload & chamber-feed hooks (Milestone F4) ────────
## Called at the start of CogitoFirearm.reload(). Return true if this resource
## took over the reload flow (e.g. M700 procedural round-by-round reload).
func start_reload(_weapon: Node) -> bool:
	return false


## Called at the ChamberFeed keyframe during an empty reload.
func on_reload_chamber_feed(_weapon: Node) -> void:
	pass


## Called when the player presses fire while _mechanics.can_fire() is false.
## Return true if handled (e.g. closing an open bolt on a bolt-action rifle).
func handle_fire_when_cannot_fire(_weapon: Node) -> bool:
	return false


## Called when _apply_mechanics_visual_state updates mechanical part visuals.
func apply_mechanics_visual_state(_weapon: Node) -> void:
	pass



# ── Virtual: ADS overrides ────────────────────────────────────────────────────
## Negative = use weapon's ads_fov export.
func get_ads_fov_override() -> float:
	return -1.0

## Negative = use weapon's ads_time export.
func get_ads_duration_override() -> float:
	return -1.0

func is_scope_weapon() -> bool:
	return false


# ── Shared fire implementations ───────────────────────────────────────────────

## Layers 1|2 (Environment|Interactables). Scav shots also include Player.
## Deliberately excludes layer 3 ("Corpse", CorpseContainer's
## loot-anywhere-on-body volumes) so bullets pass through corpses instead of
## being absorbed by their interact shapes.
const COLLISION_MASK_DAMAGE: int = 0b0011
const HITSCAN_OVERSHOOT: float = 2.0
const MIN_SHOT_DIR_LEN_SQ: float = 0.0001

## Semi-realistic: always spawn / cast from the muzzle (%Bullet_Point). Aim point
## comes from the camera (crosshair) so hip-fire has natural bore-offset.
## Returns { origin, direction, aim_point, range }.
func _resolve_muzzle_shot(ctx: Dictionary) -> Dictionary:
	var bullet_point: Marker3D = ctx["bullet_point"]
	var origin: Vector3 = ctx.get("shot_origin", bullet_point.global_position)
	var aim_point: Vector3 = ctx.get("camera_collision", origin + Vector3.FORWARD)
	if ctx.has("aim_point"):
		aim_point = ctx["aim_point"]

	var to_aim := aim_point - origin
	var direction: Vector3
	if to_aim.length_squared() > MIN_SHOT_DIR_LEN_SQ:
		direction = to_aim.normalized()
	else:
		# Degenerate (aim on muzzle): fire along barrel forward (-Z of marker).
		direction = -bullet_point.global_transform.basis.z.normalized()
		if direction.length_squared() < MIN_SHOT_DIR_LEN_SQ:
			direction = Vector3.FORWARD
	# Player shots snapshot aim + residual gun recoil; legacy/Scav callers keep convergence.
	if ctx.has("shot_direction"):
		var supplied: Vector3 = ctx["shot_direction"]
		if supplied.is_finite() and supplied.length_squared() > MIN_SHOT_DIR_LEN_SQ:
			direction = supplied.normalized()

	var shot_range: float = float(ctx.get("shot_range", 1000.0))
	return {
		"origin": origin,
		"direction": direction,
		"aim_point": aim_point,
		"range": maxf(shot_range, 1.0),
	}


func _hitscan_fire(ctx: Dictionary) -> void:
	var pic: PlayerInteractionComponent = ctx["player_interaction_component"]
	var item_ref: WieldableItemPD = ctx["item_ref"]
	var chambered_ammo := ctx.get("chambered_ammo") as AmmoItemPD
	var ammo_dmg_mult := chambered_ammo.damage_multiplier if chambered_ammo != null else 1.0
	var shot := _resolve_muzzle_shot(ctx)
	var origin: Vector3 = shot["origin"]
	var direction: Vector3 = shot["direction"]
	var end: Vector3 = origin + direction * (float(shot["range"]) + HITSCAN_OVERSHOOT)
	var query := PhysicsRayQueryParameters3D.create(origin, end)
	if pic and pic.player_rid:
		query.exclude = [pic.player_rid]
	query.collision_mask = COLLISION_MASK_DAMAGE
	var world: World3D = ctx["world_3d"]
	var result := world.direct_space_state.intersect_ray(query)
	if result:
		_deal_damage(result.collider, direction, result.position, item_ref, pic.player if pic else null, ammo_dmg_mult)


func _projectile_fire(ctx: Dictionary) -> void:
	var item_ref: WieldableItemPD = ctx["item_ref"]
	var chambered_ammo := ctx.get("chambered_ammo") as AmmoItemPD
	var ammo_dmg_mult := chambered_ammo.damage_multiplier if chambered_ammo != null else 1.0
	var ammo_vel_mult := chambered_ammo.velocity_multiplier if chambered_ammo != null else 1.0
	var shot := _resolve_muzzle_shot(ctx)
	var pic: PlayerInteractionComponent = ctx["player_interaction_component"]
	var shooter_rid := RID()
	if pic:
		shooter_rid = pic.player_rid
	var proj := spawn_projectile(ctx["scene_tree"], shot["origin"], shot["direction"],
		item_ref.get_effective_damage() * ammo_dmg_mult, shooter_rid, shot["range"],
		COLLISION_MASK_DAMAGE, ammo_vel_mult, item_ref)
	if proj != null and chambered_ammo != null:
		proj.set_meta("ammo_path", chambered_ammo.resource_path)
		proj.set_meta("penetration_power", chambered_ammo.penetration_power)


## Player and Scavs share the same projectile scene, speed and flight simulation.
func spawn_projectile(scene_tree: SceneTree, origin: Vector3, direction: Vector3,
		damage: float, shooter_rid: RID, shot_range: float,
		damage_mask: int = COLLISION_MASK_DAMAGE,
		velocity_multiplier: float = 1.0, item_ref: WieldableItemPD = null) -> Node:
	if bulletProjectileToLoad == null or scene_tree.current_scene == null:
		return null

	var proj := bulletProjectileToLoad.instantiate()
	scene_tree.current_scene.add_child(proj)
	# Spawn at muzzle; face flight direction so the mesh leaves the barrel.
	if direction.length_squared() > MIN_SHOT_DIR_LEN_SQ:
		var up := Vector3.UP
		if absf(direction.dot(up)) > 0.99:
			up = Vector3.RIGHT
		proj.global_transform = Transform3D(Basis.looking_at(direction, up), origin)
	else:
		proj.global_position = origin
	var velocity_percent := velocity_modifier_percent
	if item_ref != null:
		velocity_percent += item_ref.get_attachment_velocity_percent()
	var ammo_speed := float(weaponVelocity) * velocity_multiplier
	var effective_speed := ammo_speed * (1.0 + velocity_percent / 100.0)
	if proj.has_method("launch"):
		proj.launch(direction * effective_speed, damage, shooter_rid, shot_range, damage_mask)
		return null if proj.is_queued_for_deletion() else proj
	if "damage_amount" in proj:
		proj.damage_amount = damage
	if proj is RigidBody3D:
		(proj as RigidBody3D).linear_velocity = direction * effective_speed
	elif proj.has_method("set_linear_velocity"):
		proj.set_linear_velocity(direction * effective_speed)
	if "Direction" in proj:
		proj.Direction = direction
	return proj

static func _deal_damage(collider: Node, direction: Vector3, hit_position: Vector3, item_ref: WieldableItemPD, attacker: Node = null, ammo_dmg_mult: float = 1.0) -> void:
	var dmg := item_ref.get_effective_damage() * ammo_dmg_mult
	if collider.has_method("receive_projectile_damage"):
		collider.receive_projectile_damage(dmg, direction, hit_position, attacker)
	elif collider.has_signal("damage_received"):
		collider.damage_received.emit(dmg, direction, hit_position)
