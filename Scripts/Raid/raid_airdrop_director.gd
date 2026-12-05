extends Node
class_name RaidAirdropDirector
## Launches a rising red signal flare from B09 Helipad when flare_switch is activated,
## broadcasts a high-loudness SoundEvents alert, and descends a Tier-S Supply Airdrop Crate onto the pad.

signal airdrop_state_changed(state_name: String)
signal airdrop_landed(crate_node: Node3D)

enum State { STANDBY = 0, INBOUND = 1, LANDED = 2 }

@export var flare_switch: CogitoSwitch
@export var drop_landing_marker: Marker3D
@export var crate_scene: PackedScene
@export var crate_parent: Node3D
@export_range(8.0, 60.0, 1.0) var drop_altitude: float = 24.0
@export_range(0.5, 20.0, 0.5) var descent_seconds: float = 4.5
@export_range(60.0, 250.0, 5.0) var flare_loudness: float = 175.0

var state: int = State.STANDBY
var spawned_crate: Node3D = null
var _flare_node: Node3D = null
var _drop_tween: Tween = null


func _ready() -> void:
	if flare_switch != null and not flare_switch.switched.is_connected(_on_flare_switched):
		flare_switch.switched.connect(_on_flare_switched)


func _on_flare_switched(is_on: bool) -> void:
	if is_on and state == State.STANDBY:
		call_airdrop(false)


func get_status_label() -> String:
	match state:
		State.INBOUND:
			return "INBOUND (Descending)"
		State.LANDED:
			return "LANDED (B09 Helipad)"
		_:
			return "STANDBY (B09 Flare)"


func call_airdrop(instant_land: bool = false) -> Node3D:
	if state != State.STANDBY or crate_scene == null or not is_instance_valid(drop_landing_marker) or not is_instance_valid(crate_parent):
		return spawned_crate

	state = State.INBOUND
	var land_world := drop_landing_marker.global_position
	var land_local := crate_parent.to_local(land_world)

	var se := get_node_or_null("/root/SoundEvents")
	if se != null:
		var actor: Node = CogitoSceneManager._current_player_node if is_instance_valid(CogitoSceneManager._current_player_node) else flare_switch
		se.sound_emitted.emit(land_world + Vector3(0.0, 0.2, 0.0), flare_loudness, &"flare", actor)

	_spawn_signal_flare(land_world)

	spawned_crate = crate_scene.instantiate() as Node3D
	spawned_crate.name = "AirdropSupplyCrate_Live"
	crate_parent.add_child(spawned_crate)

	var chute := spawned_crate.get_node_or_null("ParachuteAssembly") as Node3D
	var beacon := spawned_crate.get_node_or_null("DropBeaconLight") as OmniLight3D

	if instant_land or descent_seconds <= 0.1:
		spawned_crate.position = land_local
		_finish_landing(chute, beacon)
	else:
		spawned_crate.position = land_local + Vector3(0.0, drop_altitude, 0.0)
		if chute != null:
			chute.visible = true
		if beacon != null:
			beacon.visible = true
		_drop_tween = create_tween()
		_drop_tween.set_trans(Tween.TRANS_QUAD)
		_drop_tween.set_ease(Tween.EASE_OUT)
		_drop_tween.tween_property(spawned_crate, "position", land_local, descent_seconds)
		_drop_tween.tween_callback(_finish_landing.bind(chute, beacon))

	airdrop_state_changed.emit(get_status_label())
	return spawned_crate


func _finish_landing(chute: Node3D, beacon: OmniLight3D) -> void:
	state = State.LANDED
	if is_instance_valid(chute):
		chute.visible = false
	if is_instance_valid(beacon):
		beacon.visible = true
		beacon.light_energy = 1.8
	airdrop_state_changed.emit(get_status_label())
	airdrop_landed.emit(spawned_crate)


func _spawn_signal_flare(origin: Vector3) -> void:
	if not is_instance_valid(crate_parent):
		return
	_flare_node = Node3D.new()
	_flare_node.name = "ActiveSignalFlare"
	crate_parent.add_child(_flare_node)
	var start_local := crate_parent.to_local(origin + Vector3(0.0, 1.4, 0.0))
	_flare_node.position = start_local

	var light := OmniLight3D.new()
	light.light_color = Color(1.0, 0.18, 0.12, 1.0)
	light.light_energy = 5.5
	light.omni_range = 34.0
	_flare_node.add_child(light)

	var mi := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = Vector3(0.18, 0.18, 0.18)
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(1.0, 0.2, 0.14, 1.0)
	mat.emission_enabled = true
	mat.emission = Color(1.0, 0.18, 0.10, 1.0)
	mat.emission_energy_multiplier = 4.5
	bm.material = mat
	mi.mesh = bm
	_flare_node.add_child(mi)

	var ftw := create_tween()
	ftw.tween_property(_flare_node, "position", start_local + Vector3(0.0, 22.0, 0.0), 3.2)
	ftw.tween_interval(8.0)
	ftw.tween_callback(func():
		if is_instance_valid(_flare_node):
			_flare_node.queue_free()
	)
