class_name MuzzleFlashBurst
extends Node3D
## Samples Inspector min/max ranges once per shot; sparks finish after the flash fades.

@export_group("Flash ranges (X = minimum, Y = maximum)")
@export var length_m := Vector2(0.45, 0.70)
@export var width_m := Vector2(0.28, 0.40)
@export var front_diameter_m := Vector2(0.50, 0.65)
@export var duration_seconds := Vector2(0.035, 0.060)
@export var brightness_multiplier := Vector2(1.0, 1.5)
@export var roll_degrees := Vector2(-180.0, 180.0)
@export_group("Light ranges (X = minimum, Y = maximum)")
@export var light_energy_range := Vector2(1.5, 3.0)
@export var light_radius_m := Vector2(1.5, 2.2)
@export_group("Spark ranges (X = minimum, Y = maximum)")
## Inclusive count, capped at 16. Set both values to zero to disable sparks.
@export var spark_count := Vector2i(2, 6)
@export var spark_lifetime_seconds := Vector2(0.10, 0.18)
## Each spark samples a speed within this interval.
@export var spark_speed_mps := Vector2(1.5, 3.5)

@onready var flash: Node3D = $Flash
@onready var light: OmniLight3D = $Light
@onready var sparks: GPUParticles3D = $Sparks
var rng := RandomNumberGenerator.new()
var flash_duration := 0.04
var _age := 0.0
var _frames := 0
var _light_energy := 0.0
var _long_size: Vector2
var _front_size: float
var _cone_transform: Transform3D


func _ready() -> void:
	rng.randomize()
	_long_size = ($Flash/PlaneA.mesh as QuadMesh).size
	_front_size = ($Flash/BrightFlash.mesh as QuadMesh).size.x
	_cone_transform = $Flash/Cone.transform
	# Per-burst particle tuning must not mutate another shot's shared resource.
	sparks.process_material = sparks.process_material.duplicate()
	set_process(false)


func play() -> void:
	_age = 0.0
	_frames = 0
	flash.visible = true
	light.visible = true
	flash.rotation.z = deg_to_rad(_sample(roll_degrees, -360.0, 360.0))
	var length := _sample(length_m, 0.01, 3.0) / _long_size.x
	var width := _sample(width_m, 0.01, 3.0) / _long_size.y
	$Flash/PlaneA.scale = Vector3(length, width, 1.0)
	$Flash/PlaneB.scale = Vector3(length, width, 1.0)
	$Flash/Cone.transform = _cone_transform.scaled(Vector3(width, width, length))
	$Flash/BrightFlash.scale = Vector3.ONE * _sample(front_diameter_m, 0.01, 3.0) / _front_size
	flash_duration = _sample(duration_seconds, 0.005, 0.25)
	var brightness := _sample(brightness_multiplier, 0.0, 8.0)
	for mesh: MeshInstance3D in flash.get_children():
		mesh.set_instance_shader_parameter("flash_brightness", brightness)
		mesh.set_instance_shader_parameter("flash_strength", 1.0)
	_light_energy = _sample(light_energy_range, 0.0, 16.0)
	light.light_energy = _light_energy
	light.omni_range = _sample(light_radius_m, 0.01, 10.0)
	var count := rng.randi_range(clampi(mini(spark_count.x, spark_count.y), 0, 16),
		clampi(maxi(spark_count.x, spark_count.y), 0, 16))
	sparks.amount = maxi(count, 1)
	sparks.visible = count > 0
	sparks.lifetime = _sample(spark_lifetime_seconds, 0.01, 1.0)
	var speed := _ordered_range(spark_speed_mps, 0.0, 20.0)
	var material := sparks.process_material as ParticleProcessMaterial
	material.initial_velocity_min = speed.x
	material.initial_velocity_max = speed.y
	var reach := maxf(0.2, speed.y * sparks.lifetime + 0.5 * material.gravity.length() * sparks.lifetime * sparks.lifetime)
	sparks.visibility_aabb = AABB(-Vector3.ONE * reach, Vector3.ONE * reach * 2.0)
	sparks.restart()
	sparks.emitting = count > 0
	set_process(true)


func _sample(bounds: Vector2, minimum: float, maximum: float) -> float:
	var ordered := _ordered_range(bounds, minimum, maximum)
	return rng.randf_range(ordered.x, ordered.y)


func _ordered_range(bounds: Vector2, minimum: float, maximum: float) -> Vector2:
	if not bounds.is_finite():
		return Vector2(minimum, minimum)
	return Vector2(clampf(minf(bounds.x, bounds.y), minimum, maximum),
		clampf(maxf(bounds.x, bounds.y), minimum, maximum))


func _process(delta: float) -> void:
	# Keep the initial pulse for a rendered frame even when a shot lands on a slow frame.
	if _frames > 0:
		_age += delta
	_frames += 1
	var strength := pow(maxf(0.0, 1.0 - _age / flash_duration), 2.0)
	for mesh: MeshInstance3D in flash.get_children():
		mesh.set_instance_shader_parameter("flash_strength", strength)
	flash.visible = _age < flash_duration
	light.light_energy = _light_energy * strength
	light.visible = flash.visible
	if _age >= maxf(flash_duration, sparks.lifetime) + 0.05:
		queue_free()
