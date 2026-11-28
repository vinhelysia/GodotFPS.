extends "res://Scripts/Range/shooting_range.gd"
## Default AK binding, procedural ranges, suppression and independent flash/spark lifetime.

const FLASH := preload("res://Scene/VFX/MuzzleFlash/rifle_flash.tscn")

var check_result: Dictionary = {}
var _checks := 0
var _failures: Array[String] = []


func _ready() -> void:
	_check_random_ranges()
	await super._ready()
	player.set_process_input(false)
	player.set_physics_process(false)
	var pic: PlayerInteractionComponent = player.player_interaction_component
	pic.set_process_input(false)
	pic.set_process_unhandled_input(false)
	await get_tree().create_timer(1.5).timeout
	var gun := pic.equipped_wieldable_node as CogitoFirearm
	_check(gun.muzzle_flash_scene == FLASH, "Range AK uses the default procedural flash")
	var production := load("res://Scene/Weapons/Firearms/AR/AK47/AK47.tscn").instantiate() as CogitoFirearm
	_check(production.muzzle_flash_scene == FLASH, "Default AK scene selects the same procedural flash")
	production.free()
	var ctx := gun._build_fire_context()
	var count := gun.bullet_point.get_child_count()
	gun._flash_suppressed = true
	gun._spawn_muzzle_flash_fpv(ctx.shot_direction)
	_check(gun.bullet_point.get_child_count() == count, "Suppressor prevents all flash layers")
	gun._flash_suppressed = false
	gun.muzzle_flash_scale = 0.7
	gun._spawn_muzzle_flash_fpv(ctx.shot_direction)
	var burst := gun.bullet_point.get_child(-1) as MuzzleFlashBurst
	burst.set_process(false)
	_check(burst.global_position.distance_to(gun.bullet_point.global_position) < 0.0001, "Flash starts at the muzzle")
	_check((-burst.global_basis.z.normalized()).dot(ctx.shot_direction) > 0.999, "Flash points down the actual shot direction")
	_check(burst.global_basis.get_scale().is_equal_approx(Vector3.ONE * 0.7), "Pilot scale survives parent transforms")
	_check(burst.flash.get_child_count() == 4, "Crossed planes, cone and bright core are present")
	_check(burst.sparks.one_shot and not burst.sparks.local_coords and burst.sparks.amount >= 2 and burst.sparks.amount <= 6, "Random sparks use world space and a single burst")
	burst._process(0.1)
	_check(burst.flash.visible and burst.light.visible, "Slow first frame still presents the flash")
	burst._process(0.02)
	_check(burst.light.light_energy > 0.0 and burst.light.light_energy < burst._light_energy, "Flash light fades independently")
	burst._process(0.04)
	_check(not burst.flash.visible and not burst.light.visible and not burst.is_queued_for_deletion(), "Flash ends while sparks may remain")
	burst._process(0.2)
	_check(burst.is_queued_for_deletion(), "Burst frees itself after the spark tail")
	await get_tree().process_frame
	_check(not is_instance_valid(burst), "No expired effect node remains")
	gun.muzzle_flash_scale = 1.0
	for direction in [Vector3.UP, Vector3.DOWN]:
		gun._spawn_muzzle_flash_fpv(direction)
		burst = gun.bullet_point.get_child(-1) as MuzzleFlashBurst
		_check(burst.global_transform.is_finite() and (-burst.global_basis.z).dot(direction) > 0.999, "Vertical aim produces a valid flash basis")
		burst.queue_free()
	var ammo := gun._item_ref.charge_current
	gun._try_fire()
	_check(gun._item_ref.charge_current == ammo - 1, "Production fire consumes exactly one round")
	_check(gun.bullet_point.get_child(-1) is MuzzleFlashBurst, "Production shot spawns the new effect")
	await get_tree().create_timer(0.5).timeout
	_check(gun.bullet_point.get_child_count() == count, "Production flash cleans up without a looping effect")
	_check($Targets/Target10.hits > 0, "Production projectile still hits the range target")
	check_result = {"passed":_failures.is_empty(), "checks":_checks, "failures":_failures}
	print("Muzzle flash check: " + JSON.stringify(check_result))


func _check(passed: bool, message: String) -> void:
	_checks += 1
	if not passed:
		_failures.append(message)
		push_error(message)


func _check_random_ranges() -> void:
	var burst := FLASH.instantiate() as MuzzleFlashBurst
	add_child(burst)
	burst.rng.seed = 37
	var lengths: Array[float] = []
	var valid := true
	for i in 32:
		burst.play()
		burst.set_process(false)
		var plane: MeshInstance3D = burst.get_node("Flash/PlaneA")
		var front: MeshInstance3D = burst.get_node("Flash/BrightFlash")
		var length: float = plane.mesh.size.x * plane.scale.x
		lengths.append(length)
		valid = valid and _inside(length, burst.length_m) \
			and _inside(plane.mesh.size.y * plane.scale.y, burst.width_m) \
			and _inside(front.mesh.size.x * front.scale.x, burst.front_diameter_m) \
			and _inside(burst.flash_duration, burst.duration_seconds) \
			and _inside(plane.get_instance_shader_parameter("flash_brightness"), burst.brightness_multiplier) \
			and _inside(burst.light.light_energy, burst.light_energy_range) \
			and _inside(burst.light.omni_range, burst.light_radius_m) \
			and _inside(burst.sparks.lifetime, burst.spark_lifetime_seconds) \
			and burst.sparks.amount >= burst.spark_count.x and burst.sparks.amount <= burst.spark_count.y
	_check(valid, "32 shots keep rendered dimensions, brightness, duration, light and sparks within Inspector ranges")
	_check(lengths.max() - lengths.min() > 0.1, "Successive shots vary instead of repeating one fixed flash")
	var other := FLASH.instantiate() as MuzzleFlashBurst
	add_child(other)
	other.play()
	other.set_process(false)
	_check(burst.sparks.process_material != other.sparks.process_material, "Overlapping shots own separate particle settings")
	var other_brightness = other.get_node("Flash/PlaneA").get_instance_shader_parameter("flash_brightness")
	burst.brightness_multiplier = Vector2(2.0, 2.0)
	burst.length_m = Vector2(0.6, 0.6)
	burst.spark_count = Vector2i.ZERO
	burst.spark_speed_mps = Vector2(7.0, 4.0)
	burst.play()
	burst.set_process(false)
	var plane: MeshInstance3D = burst.get_node("Flash/PlaneA")
	_check(is_equal_approx(plane.mesh.size.x * plane.scale.x, 0.6) and plane.get_instance_shader_parameter("flash_brightness") == 2.0,
		"Equal endpoints produce exact fixed values")
	_check(other.get_node("Flash/PlaneA").get_instance_shader_parameter("flash_brightness") == other_brightness,
		"Changing one shot does not change another shot's shader brightness")
	_check(not burst.sparks.emitting and not burst.sparks.visible, "Zero spark count disables sparks")
	_check(burst.sparks.process_material.initial_velocity_min == 4.0 and burst.sparks.process_material.initial_velocity_max == 7.0,
		"Reversed speed endpoints are ordered before particle emission")
	burst._process(0.0)
	burst._process(0.07)
	burst.play()
	burst.set_process(false)
	_check(burst.flash.visible and burst._age == 0.0 and is_equal_approx(plane.mesh.size.x * plane.scale.x, 0.6),
		"Replaying resets fade without multiplying geometry scale")
	burst.duration_seconds = Vector2(NAN, 0.0)
	burst.width_m = Vector2(-2, -1)
	burst.spark_count = Vector2i(999, 999)
	burst.play()
	burst.set_process(false)
	_check(is_finite(burst.flash_duration) and burst.flash_duration > 0.0 and plane.scale.is_finite()
		and plane.scale.y > 0.0 and burst.sparks.amount == 16, "Invalid ranges remain finite and spark count is bounded")
	burst.free()
	other.free()


func _inside(value: float, interval: Vector2) -> bool:
	return value >= interval.x - 0.00001 and value <= interval.y + 0.00001
