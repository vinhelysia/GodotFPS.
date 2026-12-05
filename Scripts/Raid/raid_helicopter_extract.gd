extends Node
class_name RaidHelicopterExtract
## Coordinates the animated UH-60A Black Hawk helicopter extraction sequence:
## STANDBY -> INBOUND (banking approach + GPU rotor blur + EFT approach audio) ->
## LANDING (deceleration flare + touchdown + sliding cabin doors open + EFT landing/idle loop) ->
## BOARDING (walk-in cabin extraction zone unlocked) -> DEPARTING (doors close + climb-out + Town.extract()).

signal heli_state_changed(status_label: String)
signal helicopter_landed
signal helicopter_departing

enum State {
	STANDBY = 0,
	INBOUND = 1,
	LANDING = 2,
	BOARDING = 3,
	DEPARTING = 4,
}

@export var call_radio_switch: CogitoSwitch
@export var helicopter_root: Node3D
@export var lz_touchdown_marker: Marker3D
@export var extract_zone: Area3D
@export var raid_root: Node
@export_range(1.0, 20.0, 0.5) var inbound_seconds: float = 6.0
@export_range(1.0, 12.0, 0.5) var flare_land_seconds: float = 3.2

var state: int = State.STANDBY
var _flight_tween: Tween = null
var _rotor_lod: HelicopterRotorLod = null
var _audio_ctrl: HelicopterAudioController = null
var _anim_player: AnimationPlayer = null
var _cabin_collider: CollisionObject3D = null
var _cabin_light: Light3D = null
var _cockpit_light: Light3D = null
var _landing_spot: Light3D = null


func _ready() -> void:
	_resolve_helicopter_parts()
	_park_offmap_standby()

	if call_radio_switch != null and not call_radio_switch.switched.is_connected(_on_radio_switched):
		call_radio_switch.switched.connect(_on_radio_switched)

	if extract_zone != null and extract_zone.has_signal("extraction_completed"):
		# Intercept ExtractionZone completion so cabin doors close and departure triggers cleanly with Town.extract()
		var town_cb := Callable(raid_root, "extract") if raid_root != null else Callable()
		if raid_root != null and extract_zone.is_connected("extraction_completed", town_cb):
			extract_zone.disconnect("extraction_completed", town_cb)
		if not extract_zone.is_connected("extraction_completed", _on_boarding_completed):
			extract_zone.connect("extraction_completed", _on_boarding_completed)


func _resolve_helicopter_parts() -> void:
	if not is_instance_valid(helicopter_root):
		return
	_rotor_lod = helicopter_root.get_node_or_null("HelicopterRotorLod") as HelicopterRotorLod
	_audio_ctrl = helicopter_root.get_node_or_null("HelicopterAudioController") as HelicopterAudioController
	_cabin_collider = helicopter_root.get_node_or_null("CabinWalkCollider") as CollisionObject3D
	_cabin_light = helicopter_root.get_node_or_null("CabinInteriorLight") as Light3D
	_cockpit_light = helicopter_root.get_node_or_null("CockpitInstrumentLight") as Light3D
	_landing_spot = helicopter_root.get_node_or_null("NoseLandingSpot") as Light3D
	var model := helicopter_root.get_node_or_null("UH60A_Model")
	if model != null:
		_anim_player = model.get_node_or_null("AnimationPlayer") as AnimationPlayer


func _set_cabin_collision_enabled(enabled: bool) -> void:
	if not is_instance_valid(_cabin_collider):
		return
	for child in _cabin_collider.get_children():
		if child is CollisionShape3D:
			(child as CollisionShape3D).set_deferred("disabled", not enabled)


func _park_offmap_standby() -> void:
	state = State.STANDBY
	# The source model is parked with its doors open. Close them before the inbound flight.
	if is_instance_valid(_anim_player) and _anim_player.has_animation("Close cabin doors"):
		_anim_player.play("Close cabin doors")
		_anim_player.seek(_anim_player.get_animation("Close cabin doors").length, true)
		_anim_player.pause()
	if is_instance_valid(helicopter_root):
		helicopter_root.visible = false
		helicopter_root.global_position = Vector3(175.0, 42.0, -13.0)
	if _rotor_lod != null:
		_rotor_lod.set_target_rpm(0.0, true)
	if _audio_ctrl != null:
		_audio_ctrl.stop_all()
	if is_instance_valid(_cabin_light):
		_cabin_light.visible = false
	if is_instance_valid(_cockpit_light):
		_cockpit_light.visible = false
	if is_instance_valid(_landing_spot):
		_landing_spot.visible = false
	_set_cabin_collision_enabled(false)
	if is_instance_valid(extract_zone) and extract_zone.has_method("set_external_ready"):
		extract_zone.call("set_external_ready", false, "LZ Standby — Call UH-60A Evac on Helipad Radio")


func get_status_label() -> String:
	match state:
		State.INBOUND:
			return "INBOUND — Approaching LZ"
		State.LANDING:
			return "LANDING — Stand Clear"
		State.BOARDING:
			return "BOARDING — OPEN"
		State.DEPARTING:
			return "DEPARTING — Airborne"
		_:
			return "STANDBY — Call Radio"


func _on_radio_switched(is_on: bool) -> void:
	if is_on and state == State.STANDBY:
		call_helicopter(false)


func call_helicopter(instant_land: bool = false) -> void:
	if state != State.STANDBY or not is_instance_valid(helicopter_root) or not is_instance_valid(lz_touchdown_marker):
		return
	_resolve_helicopter_parts()
	if _flight_tween != null and _flight_tween.is_valid():
		_flight_tween.kill()

	var lz_pos := lz_touchdown_marker.global_position
	var lz_yaw := lz_touchdown_marker.global_rotation_degrees.y

	helicopter_root.visible = true
	if is_instance_valid(_landing_spot):
		_landing_spot.visible = true
	if is_instance_valid(_cabin_light):
		_cabin_light.visible = true
	if is_instance_valid(_cockpit_light):
		_cockpit_light.visible = true

	# Engage full flight RPM -> GPU motion-blur rotor discs immediately active (0 skinned rotor tris!)
	if _rotor_lod != null:
		_rotor_lod.set_target_rpm(1.0, true)

	if instant_land:
		helicopter_root.global_position = lz_pos
		helicopter_root.global_rotation_degrees = Vector3(0.0, lz_yaw, 0.0)
		_complete_touchdown_and_open_doors(true)
		return

	state = State.INBOUND
	if is_instance_valid(extract_zone) and extract_zone.has_method("set_external_ready"):
		extract_zone.call("set_external_ready", false, "UH-60A Black Hawk Inbound — Stand Clear of Helipad!")
	if _audio_ctrl != null:
		_audio_ctrl.play_approach(true)
	heli_state_changed.emit(get_status_label())

	# Approach vector from East airspace (+135m X, +36m Y, slight North offset) banking into final approach
	var start_pos := lz_pos + Vector3(135.0, 36.0, -24.0)
	var high_gate := lz_pos + Vector3(22.0, 10.5, -2.5)
	var hover_pos := lz_pos + Vector3(0.0, 4.2, 0.0)

	helicopter_root.global_position = start_pos
	helicopter_root.global_rotation_degrees = Vector3(-9.5, lz_yaw - 10.0, 12.0)

	_flight_tween = create_tween()
	# Leg 1: Fast nose-down cruise inbound to East Helipad high gate
	_flight_tween.tween_property(helicopter_root, "global_position", high_gate, inbound_seconds).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	_flight_tween.parallel().tween_property(helicopter_root, "global_rotation_degrees", Vector3(8.5, lz_yaw, -4.0), inbound_seconds).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)

	# Transition to LANDING flare + EFT landing downwash audio
	_flight_tween.tween_callback(_begin_landing_flare)

	# Leg 2: Deceleration flare into hover over the "H" pad
	_flight_tween.tween_property(helicopter_root, "global_position", hover_pos, flare_land_seconds * 0.55).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	_flight_tween.parallel().tween_property(helicopter_root, "global_rotation_degrees", Vector3(3.5, lz_yaw, 0.0), flare_land_seconds * 0.55).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_OUT)

	# Leg 3: Vertical settle from 4.2m hover onto landing gear tires on the concrete helipad deck
	_flight_tween.tween_property(helicopter_root, "global_position", lz_pos, flare_land_seconds * 0.45).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)
	_flight_tween.parallel().tween_property(helicopter_root, "global_rotation_degrees", Vector3(0.0, lz_yaw, 0.0), flare_land_seconds * 0.45).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_OUT)

	_flight_tween.tween_callback(_complete_touchdown_and_open_doors.bind(false))


func _begin_landing_flare() -> void:
	state = State.LANDING
	if is_instance_valid(extract_zone) and extract_zone.has_method("set_external_ready"):
		extract_zone.call("set_external_ready", false, "UH-60A Touching Down — Stand Clear of Landing Gear!")
	if _audio_ctrl != null:
		_audio_ctrl.play_landing()
	heli_state_changed.emit(get_status_label())


func _complete_touchdown_and_open_doors(instant_doors: bool) -> void:
	state = State.BOARDING
	if is_instance_valid(helicopter_root) and is_instance_valid(lz_touchdown_marker):
		helicopter_root.global_position = lz_touchdown_marker.global_position
		helicopter_root.global_rotation_degrees = Vector3(0.0, lz_touchdown_marker.global_rotation_degrees.y, 0.0)
	_set_cabin_collision_enabled(true)

	if _anim_player != null and _anim_player.has_animation("Open cabin doors"):
		_anim_player.speed_scale = 1.0
		_anim_player.play("Open cabin doors")
		if instant_doors:
			var len_d := _anim_player.get_animation("Open cabin doors").length
			_anim_player.seek(len_d, true)

	if _audio_ctrl != null:
		_audio_ctrl.play_door_open()
		_audio_ctrl.play_idle_loop()

	if is_instance_valid(extract_zone) and extract_zone.has_method("set_external_ready"):
		extract_zone.call("set_external_ready", true)

	heli_state_changed.emit(get_status_label())
	helicopter_landed.emit()


func _on_boarding_completed() -> void:
	if state == State.DEPARTING:
		return
	state = State.DEPARTING
	if is_instance_valid(extract_zone) and extract_zone.has_method("set_external_ready"):
		extract_zone.call("set_external_ready", false, "UH-60A Airborne — Extracting!")

	if _anim_player != null and _anim_player.has_animation("Close cabin doors"):
		_anim_player.speed_scale = 1.2
		_anim_player.play("Close cabin doors")
	if _audio_ctrl != null:
		_audio_ctrl.play_door_close()
		_audio_ctrl.play_departure()

	heli_state_changed.emit(get_status_label())
	helicopter_departing.emit()

	if raid_root != null and raid_root.has_method("extract"):
		raid_root.call("extract")
