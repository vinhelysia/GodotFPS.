extends Node
class_name RaidExfilDirector
## Assigns an infiltration entry point and enables opposite-side + conditional extracts
## following Escape from Tarkov's ExfiltrationController.EligiblePoints rules.

@export var randomize_on_hub_deploy: bool = true
@export var default_entry_index: int = 0
@export var entry_spawns: Array[Marker3D] = []
@export var entry_names: PackedStringArray = [
	"SW Checkpoint",
	"NW Rail Spur",
	"SE Cargo Approach",
]

@export var extract_ne_rail: Node3D
@export var extract_east_dock: Node3D
@export var extract_sw_roadblock: Node3D
@export var extract_substation_bunker: Node3D
@export var extract_vex_convoy: Node3D
@export var extract_heli_lz: Node3D

var active_entry_index: int = 0
var active_extract_names: PackedStringArray = []


func _ready() -> void:
	var is_hub_deploy: bool = CogitoSceneManager.raid_departure != null
	var chosen := default_entry_index
	if is_hub_deploy and randomize_on_hub_deploy and entry_spawns.size() > 1:
		var rng := RandomNumberGenerator.new()
		rng.randomize()
		chosen = rng.randi_range(0, entry_spawns.size() - 1)
	apply_infiltration(chosen, is_hub_deploy and chosen != 0)


func apply_infiltration(entry_idx: int, move_player_to_spawn: bool = false) -> void:
	if entry_spawns.is_empty():
		return
	active_entry_index = clampi(entry_idx, 0, entry_spawns.size() - 1)
	var spawn_marker := entry_spawns[active_entry_index]

	# Spawn-side opposite exfil table:
	# 0 = SW Checkpoint   -> NE Rail Gate + East Cargo Dock (+ Power Bunker + Paid Convoy V-Ex)
	# 1 = NW Rail Spur    -> East Cargo Dock + SW Roadblock (+ Power Bunker + Paid Convoy V-Ex)
	# 2 = SE Cargo Yard   -> NE Rail Gate + SW Roadblock (+ Power Bunker + Paid Convoy V-Ex)
	var allow_ne := active_entry_index in [0, 2]
	var allow_east := active_entry_index in [0, 1]
	var allow_sw := active_entry_index in [1, 2]

	active_extract_names.clear()
	_set_extract_root_active(extract_ne_rail, allow_ne, "E-1 North Rail Gate")
	_set_extract_root_active(extract_east_dock, allow_east, "E-2 East Cargo Dock")
	_set_extract_root_active(extract_sw_roadblock, allow_sw, "E-3 SW Roadblock")
	_set_extract_root_active(extract_substation_bunker, true, "E-4 Substation Bunker (Power)")
	_set_extract_root_active(extract_vex_convoy, true, "E-5 North Convoy V-Ex (Paid)")
	_set_extract_root_active(extract_heli_lz, true, "E-6 East Helipad UH-60A")

	if move_player_to_spawn and is_instance_valid(spawn_marker):
		_reposition_player_deferred.call_deferred(spawn_marker)


func _reposition_player_deferred(spawn_marker: Marker3D) -> void:
	await get_tree().process_frame
	var player := CogitoSceneManager._current_player_node as Node3D
	if player == null:
		player = get_parent().get_node_or_null("Player") as Node3D
	if is_instance_valid(player) and is_instance_valid(spawn_marker):
		player.global_position = spawn_marker.global_position
		var body := player.get_node_or_null("Body") as Node3D
		if body != null:
			body.global_rotation = spawn_marker.global_rotation


func _set_extract_root_active(extract_root: Node3D, enabled: bool, label: String) -> void:
	if extract_root == null:
		return
	extract_root.visible = enabled
	var zone := extract_root.get_node_or_null("ExtractionZone")
	if zone != null and "active_for_raid" in zone:
		zone.active_for_raid = enabled
	if enabled:
		active_extract_names.append(label)
