extends Node
class_name RaidTimeDirector
## Cycles Town lighting presets ([T] key in sandbox/raid: 10:30 Clear Day -> 17:45 Golden Dusk -> 22:30 Night Ops),
## driving DayNightCycle.set_hour(), compound streetlamps, and atmospheric_raid_sky.tres shader parameters.

signal preset_changed(preset_index: int, preset_name: String)

@export var day_night_cycle: Node
@export var world_environment: WorldEnvironment
@export var allow_key_toggle: bool = true
@export_range(0, 2, 1) var initial_preset: int = 0

const PRESETS := [
	{
		"name": "10:30 Clear Day",
		"hour": 10.5,
		"sun_color": Color(1.0, 0.96, 0.86, 1.0),
		"mie": 0.55,
		"cloud_sunlit": Color(1.0, 0.99, 0.97, 1.0),
		"cloud_shadow": Color(0.35, 0.44, 0.57, 1.0),
	},
	{
		"name": "17:45 Golden Dusk",
		"hour": 17.75,
		"sun_color": Color(1.0, 0.58, 0.28, 1.0),
		"mie": 0.95,
		"cloud_sunlit": Color(1.0, 0.72, 0.46, 1.0),
		"cloud_shadow": Color(0.24, 0.26, 0.38, 1.0),
	},
	{
		"name": "22:30 Night Ops",
		"hour": 22.5,
		"sun_color": Color(0.28, 0.38, 0.55, 1.0),
		"mie": 0.12,
		"cloud_sunlit": Color(0.14, 0.19, 0.28, 1.0),
		"cloud_shadow": Color(0.05, 0.08, 0.14, 1.0),
	},
]

var current_preset: int = 0


func _ready() -> void:
	apply_preset.call_deferred(initial_preset)


func _unhandled_key_input(event: InputEvent) -> void:
	if not allow_key_toggle:
		return
	if event is InputEventKey:
		var ke := event as InputEventKey
		if ke.pressed and not ke.echo and ke.keycode == KEY_T:
			cycle_next_preset()
			get_viewport().set_input_as_handled()


func get_preset_name() -> String:
	return String(PRESETS[current_preset]["name"])


func cycle_next_preset() -> void:
	apply_preset((current_preset + 1) % PRESETS.size())


func apply_preset(idx: int) -> void:
	current_preset = posmod(idx, PRESETS.size())
	var p: Dictionary = PRESETS[current_preset]
	if is_instance_valid(day_night_cycle) and day_night_cycle.has_method("set_hour"):
		day_night_cycle.call("set_hour", float(p["hour"]))

	if is_instance_valid(world_environment) and world_environment.environment != null:
		var env := world_environment.environment
		if current_preset == 2:
			env.ambient_light_color = Color(0.24, 0.34, 0.52, 1.0)
			env.ambient_light_sky_contribution = 0.35
			env.ambient_light_energy = 1.45
		else:
			env.ambient_light_sky_contribution = 1.0
		if env.sky != null:
			var sm := env.sky.sky_material as ShaderMaterial
			if sm != null:
				sm.set_shader_parameter("sky_night_top", Color(0.07, 0.13, 0.26, 1.0))
				sm.set_shader_parameter("sky_night_horizon", Color(0.15, 0.23, 0.38, 1.0))
				sm.set_shader_parameter("sun_color", p["sun_color"])
				sm.set_shader_parameter("mie_intensity", float(p["mie"]))
				sm.set_shader_parameter("cloud_sunlit_color", p["cloud_sunlit"])
				sm.set_shader_parameter("cloud_shadow_color", p["cloud_shadow"])

	preset_changed.emit(current_preset, String(p["name"]))
