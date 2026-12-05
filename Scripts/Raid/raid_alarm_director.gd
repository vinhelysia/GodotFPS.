extends Node
class_name RaidAlarmDirector
## Triggers the Substation roof siren/beacon, broadcasts a high-loudness SoundEvents alert to nearby AI,
## and deploys an armored Raider QRF squad along the Bunker approach when Substation power is restored.

signal alarm_triggered(qrf_units: Array[Node3D])

@export var power_switch: CogitoSwitch
@export var alarm_beacon: Node3D
@export var beacon_light: OmniLight3D
@export var alarm_audio: AudioStreamPlayer3D
@export var encounters_parent: Node3D
@export var qrf_scene: PackedScene
@export var qrf_ai_profile: AIProfile
@export var qrf_loadout: NPCLoadout
@export var qrf_patrol_path: Node
@export var qrf_spawn_markers: Array[Marker3D] = []
@export_range(40.0, 250.0, 5.0) var alarm_loudness: float = 150.0

var alarm_active: bool = false
var spawned_qrf: Array[Node3D] = []
var _pulse_time: float = 0.0


func _ready() -> void:
	set_process(false)
	if is_instance_valid(beacon_light):
		beacon_light.visible = false
	if power_switch != null and not power_switch.switched.is_connected(_on_power_switched):
		power_switch.switched.connect(_on_power_switched)


func _on_power_switched(is_on: bool) -> void:
	if is_on and not alarm_active:
		trigger_alarm_and_qrf()


func trigger_alarm_and_qrf() -> void:
	if alarm_active:
		return
	alarm_active = true
	set_process(true)

	if is_instance_valid(beacon_light):
		beacon_light.visible = true
	if is_instance_valid(alarm_audio):
		alarm_audio.play()

	var origin_pos := Vector3(2.2, 0.2, 40.5)
	if is_instance_valid(power_switch):
		# Emit at walkable floor level inside the Breaker Room so investigating Scavs have a reachable navmesh target
		origin_pos = Vector3(power_switch.global_position.x - 1.2, 0.2, power_switch.global_position.z)
	elif is_instance_valid(alarm_beacon):
		origin_pos = Vector3(alarm_beacon.global_position.x, 0.2, alarm_beacon.global_position.z)

	var se := get_node_or_null("/root/SoundEvents")
	if se != null:
		var actor: Node = CogitoSceneManager._current_player_node if is_instance_valid(CogitoSceneManager._current_player_node) else power_switch
		se.sound_emitted.emit(origin_pos, alarm_loudness, &"alarm", actor)

	spawned_qrf.clear()
	if qrf_scene != null and is_instance_valid(encounters_parent):
		for idx in qrf_spawn_markers.size():
			var marker := qrf_spawn_markers[idx]
			if not is_instance_valid(marker):
				continue
			var unit := qrf_scene.instantiate() as Node3D
			if unit == null:
				continue
			unit.name = "Raider_QRF_%d" % (idx + 1)
			unit.position = encounters_parent.to_local(marker.global_position)
			if qrf_ai_profile != null:
				unit.set("ai_profile", qrf_ai_profile)
			if qrf_loadout != null:
				unit.set("loadout", qrf_loadout)
			unit.set("squad_id", &"substation_qrf")
			if qrf_patrol_path != null:
				unit.set("patrol_path", qrf_patrol_path)
			encounters_parent.add_child(unit)
			spawned_qrf.append(unit)

	alarm_triggered.emit(spawned_qrf)


func _process(delta: float) -> void:
	if not alarm_active:
		return
	_pulse_time += delta * 5.5
	if is_instance_valid(beacon_light):
		beacon_light.light_energy = 1.6 + 1.4 * (0.5 + 0.5 * sin(_pulse_time))
