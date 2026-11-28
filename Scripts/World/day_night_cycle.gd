extends Node
## Scene-owned clock, EFT WeatherController/MBOIT_Scattering winter atmosphere, and tactical lights.
## Pauses with Town; no persistent world clock.

const WASTELAND_POST_SHADER := preload("res://Assets/Shaders/wasteland_post.gdshader")

@export_range(1.0, 120.0, 1.0) var cycle_minutes: float = 30.0
@export_range(0.0, 24.0, 0.25) var start_hour: float = 8.25
@export var running: bool = true
@export var sun: DirectionalLight3D
@export var world_environment: WorldEnvironment
@export var night_lights: Array[Light3D] = []
@export_range(0.05, 2.0, 0.05) var update_interval: float = 0.15
@export_range(-180.0, 180.0, 1.0) var sun_azimuth: float = -35.0
@export var day_sun_energy: float = 0.88
@export var day_ambient_energy: float = 0.76
@export var night_ambient_energy: float = 0.45
@export var sun_day_color: Color = Color(0.88, 0.91, 0.96)
@export var sun_horizon_color: Color = Color(0.86, 0.72, 0.58)
@export var sky_day_color: Color = Color(0.36, 0.41, 0.45)
@export var horizon_day_color: Color = Color(0.64, 0.69, 0.73)
@export var sky_night_color: Color = Color(0.09, 0.12, 0.16)
@export var horizon_night_color: Color = Color(0.18, 0.21, 0.26)
@export var ambient_day_color: Color = Color(0.60, 0.65, 0.70)
@export var ambient_night_color: Color = Color(0.20, 0.26, 0.35)

@export_group("EFT Winter Atmosphere (WeatherController & MBOIT)")
@export_range(0.0, 1.0, 0.01) var cloudiness: float = 0.78
@export_range(0.001, 0.03, 0.0005) var base_fog_density: float = 0.0078
@export var min_max_desaturate: Vector2 = Vector2(0.14, 0.34)
@export var enable_volumetric_fog: bool = true
@export var enable_post_overlay: bool = true
@export var spawn_tactical_lights: bool = true

var current_hour: float
var sun_height: float = 0.5
var effective_fog_density: float = 0.009
var _night_energies: Array[float] = []
var _since_update: float = 0.0
var _post_layer: CanvasLayer
var _post_mat: ShaderMaterial


func _ready() -> void:
	if sun == null or world_environment == null or world_environment.environment == null:
		push_error("DayNightCycle requires a sun and WorldEnvironment.")
		set_process(false)
		return
	# Avoid modifying a cached/shared Environment when a second Town is created.
	world_environment.environment = world_environment.environment.duplicate(true)
	_configure_eft_winter_environment(world_environment.environment)
	if DisplayServer.get_name() != "headless":
		if enable_post_overlay:
			_setup_post_overlay()
		if spawn_tactical_lights:
			_spawn_tactical_winter_lights.call_deferred()
	for light in night_lights:
		_night_energies.append(light.light_energy if is_instance_valid(light) else 0.0)
	set_hour(start_hour)


func _configure_eft_winter_environment(env: Environment) -> void:
	# EFT PrismEffects / MBOIT_Scattering baseline
	env.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	env.fog_enabled = true
	env.fog_mode = Environment.FOG_MODE_EXPONENTIAL
	env.fog_density = base_fog_density
	env.fog_aerial_perspective = 0.55
	env.fog_sky_affect = 0.62
	# EFT MBOIT HeightFalloff: dense cold haze near street level, clearer toward upper stories
	env.fog_height = 2.0
	env.fog_height_density = 0.12

	env.volumetric_fog_enabled = enable_volumetric_fog
	env.volumetric_fog_density = 0.0115
	env.volumetric_fog_albedo = Color(0.74, 0.79, 0.84)
	env.volumetric_fog_anisotropy = 0.66
	env.volumetric_fog_length = 120.0
	env.volumetric_fog_ambient_inject = 0.32

	env.ssao_enabled = true
	env.glow_enabled = true
	env.glow_intensity = 0.62
	env.glow_bloom = 0.06
	env.glow_hdr_threshold = 0.95

	env.adjustment_enabled = true
	env.adjustment_contrast = 1.10
	env.adjustment_saturation = 0.78

	if sun != null:
		sun.light_volumetric_fog_energy = 1.75


func _setup_post_overlay() -> void:
	_post_layer = CanvasLayer.new()
	_post_layer.name = "WastelandPostOverlay"
	_post_layer.layer = -1
	var rect := ColorRect.new()
	rect.name = "PostQuad"
	rect.set_anchors_preset(Control.PRESET_FULL_RECT)
	rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_post_mat = ShaderMaterial.new()
	_post_mat.shader = WASTELAND_POST_SHADER
	rect.material = _post_mat
	_post_layer.add_child(rect)
	add_child(_post_layer)


func _spawn_tactical_winter_lights() -> void:
	var host := get_parent() as Node3D
	if host == null or host.has_node("TacticalWinterLights"):
		return
	var root := Node3D.new()
	root.name = "TacticalWinterLights"
	host.add_child(root)

	# 1. Cold-white high-intensity checkpoint & street floodlights (cutting through volumetric fog & reflecting in wet road puddles)
	var floodlights := [
		{"name": "Flood_WestSouthGate", "pos": Vector3(-100.0, 8.6, 82.0), "target": Vector3(-92.0, 2.0, 90.0)},
		{"name": "Flood_WestNorthGate", "pos": Vector3(-100.0, 8.6, -80.0), "target": Vector3(-92.0, 2.0, -88.0)},
		{"name": "Flood_CourtyardApts", "pos": Vector3(-48.0, 9.5, -14.0), "target": Vector3(-60.0, 2.0, -28.0)},
		{"name": "Flood_WarehouseApron", "pos": Vector3(2.0, 9.2, 56.0), "target": Vector3(12.0, 2.0, 68.0)},
		{"name": "Flood_EastDepot", "pos": Vector3(68.0, 9.2, 22.0), "target": Vector3(82.0, 2.0, 14.0)},
	]
	for fl in floodlights:
		var spot := SpotLight3D.new()
		spot.name = fl["name"]
		spot.position = fl["pos"]
		spot.light_color = Color(0.86, 0.93, 1.0)
		spot.light_energy = 7.5
		spot.light_volumetric_fog_energy = 5.5
		spot.spot_range = 36.0
		spot.spot_angle = 46.0
		spot.spot_attenuation = 1.15
		spot.shadow_enabled = true
		root.add_child(spot)
		spot.look_at_from_position(fl["pos"], fl["target"], Vector3.UP)

	# 2. Warm amber sodium doorway worklights (contrast against cold slate-blue snow)
	var sodium_lights := [
		{"name": "Sodium_AptsPorch", "pos": Vector3(-62.0, 4.5, -23.4), "energy": 3.4, "range": 16.0},
		{"name": "Sodium_CivicPorch", "pos": Vector3(14.0, 4.8, -59.0), "energy": 3.2, "range": 16.0},
		{"name": "Sodium_WarehouseDoor", "pos": Vector3(12.0, 5.2, 61.2), "energy": 3.4, "range": 18.0},
		{"name": "Sodium_EastDepotDoor", "pos": Vector3(84.0, 5.2, 2.0), "energy": 3.4, "range": 18.0},
	]
	for sl in sodium_lights:
		var omni := OmniLight3D.new()
		omni.name = sl["name"]
		omni.position = sl["pos"]
		omni.light_color = Color(1.0, 0.66, 0.30)
		omni.light_energy = sl["energy"]
		omni.light_volumetric_fog_energy = 3.8
		omni.omni_range = sl["range"]
		root.add_child(omni)

	# 3. Red tactical signal flares burning on the snow (Images 1 & 8)
	var flares := [
		{"name": "Flare_ArrivalBarricade", "pos": Vector3(-104.0, 2.15, 86.0)},
		{"name": "Flare_CourtyardBarricade", "pos": Vector3(-52.0, 2.15, -14.0)},
		{"name": "Flare_ExtractEA", "pos": Vector3(128.0, 2.15, -128.0)},
		{"name": "Flare_ExtractEC", "pos": Vector3(128.0, 2.65, 112.0)},
	]
	var flare_mat := StandardMaterial3D.new()
	flare_mat.albedo_color = Color(1.0, 0.15, 0.10)
	flare_mat.emission_enabled = true
	flare_mat.emission = Color(1.0, 0.18, 0.12)
	flare_mat.emission_energy_multiplier = 6.0
	var flare_mesh := CylinderMesh.new()
	flare_mesh.top_radius = 0.045
	flare_mesh.bottom_radius = 0.045
	flare_mesh.height = 0.28

	for flr in flares:
		var flare_node := Node3D.new()
		flare_node.name = flr["name"]
		flare_node.position = flr["pos"]
		var omni := OmniLight3D.new()
		omni.light_color = Color(1.0, 0.16, 0.12)
		omni.light_energy = 4.2
		omni.light_volumetric_fog_energy = 6.5
		omni.omni_range = 18.0
		flare_node.add_child(omni)

		var mi := MeshInstance3D.new()
		mi.mesh = flare_mesh
		mi.material_override = flare_mat
		mi.rotation_degrees = Vector3(78.0, 24.0, 0.0)
		flare_node.add_child(mi)
		root.add_child(flare_node)


func _process(delta: float) -> void:
	if not running:
		return
	current_hour = fposmod(current_hour + delta * 24.0 / (maxf(cycle_minutes, 1.0) * 60.0), 24.0)
	_since_update += delta
	if _since_update >= maxf(update_interval, 0.05):
		_since_update = 0.0
		_apply_lighting()


func set_hour(hour: float) -> void:
	if not is_finite(hour):
		push_warning("DayNightCycle ignored a non-finite hour.")
		return
	current_hour = fposmod(hour, 24.0)
	if is_instance_valid(world_environment) and world_environment.environment != null:
		_apply_lighting()


func _apply_lighting() -> void:
	# Options can replace this resource when AO is applied or restored.
	var environment := world_environment.environment
	sun_height = sin((current_hour - 6.0) * TAU / 24.0)
	var daylight := smoothstep(-0.12, 0.18, sun_height)
	sun.rotation_degrees = Vector3(-(current_hour - 6.0) * 15.0, sun_azimuth, 0.0)
	sun.light_energy = day_sun_energy * daylight
	sun.light_color = sun_horizon_color.lerp(sun_day_color, clampf(sun_height, 0.0, 1.0))

	# EFT WeatherController::ControlComponents (0x180e3a900):
	# Fog density scales by FogMultyplyer(SunHeight) — higher density when winter sun is low
	var fog_mult := lerpf(1.42, 0.94, clampf(sun_height, 0.0, 1.0))
	effective_fog_density = maxf(base_fog_density * fog_mult, 0.001)

	# EFT ControlDesaturateEffect (0x180e3c520) & ControlFogginess (0x180e3c410)
	var t_overcast := clampf(cloudiness, 0.0, 1.0)
	var desat_amount := lerpf(min_max_desaturate.x, min_max_desaturate.y, t_overcast)

	environment.ambient_light_energy = lerpf(night_ambient_energy, day_ambient_energy, daylight)
	environment.ambient_light_color = ambient_night_color.lerp(ambient_day_color, daylight)
	environment.fog_light_color = horizon_night_color.lerp(horizon_day_color, daylight)
	environment.fog_light_energy = lerpf(0.10, 0.72, daylight)
	environment.fog_density = effective_fog_density
	environment.adjustment_saturation = clampf(1.0 - desat_amount * 0.65, 0.55, 1.0)

	if environment.volumetric_fog_enabled:
		environment.volumetric_fog_albedo = horizon_night_color.lerp(Color(0.76, 0.81, 0.86), daylight)
		environment.volumetric_fog_density = effective_fog_density * 1.38

	if environment.sky != null and environment.sky.sky_material != null:
		var sky_mat := environment.sky.sky_material
		if sky_mat is ProceduralSkyMaterial:
			var psky := sky_mat as ProceduralSkyMaterial
			psky.sky_top_color = sky_night_color.lerp(sky_day_color, daylight)
			psky.sky_horizon_color = horizon_night_color.lerp(horizon_day_color, daylight)
			psky.ground_horizon_color = psky.sky_horizon_color
		elif sky_mat is ShaderMaterial:
			var ssky := sky_mat as ShaderMaterial
			ssky.set_shader_parameter("sky_day_top", sky_day_color)
			ssky.set_shader_parameter("sky_day_horizon", horizon_day_color)
			ssky.set_shader_parameter("cloud_coverage", lerpf(0.72, 0.30, t_overcast))

	if _post_mat != null:
		_post_mat.set_shader_parameter("desaturation", desat_amount)
		_post_mat.set_shader_parameter("cold_frost", 0.68)
		_post_mat.set_shader_parameter("radiation", 0.0)
		_post_mat.set_shader_parameter("tint", Color(0.93, 0.96, 1.0))

	for index in night_lights.size():
		var light := night_lights[index]
		if is_instance_valid(light):
			light.light_energy = _night_energies[index] * (1.0 - daylight)
			light.visible = daylight < 0.99
