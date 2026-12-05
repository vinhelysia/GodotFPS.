extends CogitoObject
class_name HideoutRangeController
## Interactive Firing Booth Reset Panel for the Hideout's 25m Indoor Shooting Range.
## Clears bullet impact decals and resets hit counters across all RangeTarget lanes.

@export var range_targets: Array[Node3D] = []
@export var reset_sound: AudioStream


func _ready() -> void:
	add_to_group("interactable")
	interaction_nodes = find_children("", "InteractionComponent", true)
	for ic in interaction_nodes:
		if ic.has_signal("was_interacted_with") and not ic.was_interacted_with.is_connected(_on_interacted):
			ic.was_interacted_with.connect(_on_interacted)


func _on_interacted(_interaction_text: String, _input_map_action: String) -> void:
	var prev_hits := reset_all_targets()
	var player := CogitoSceneManager._current_player_node as CogitoPlayer
	if player != null and player.player_interaction_component != null:
		player.player_interaction_component.send_hint(
			null, "Shooting Range: Reset %d target(s) (cleared %d hits)" % [range_targets.size(), prev_hits]
		)


func reset_all_targets() -> int:
	var cleared_hits := 0
	for t in range_targets:
		if not is_instance_valid(t):
			continue
		if "hits" in t:
			cleared_hits += int(t.get("hits"))
			t.set("hits", 0)
		var lbl := t.get_node_or_null("Hits") as Label3D
		if lbl != null:
			lbl.text = "HITS 0"
		var marks := t.get_node_or_null("Marks")
		if marks != null:
			for c in marks.get_children():
				marks.remove_child(c)
				c.queue_free()

	var asp := get_node_or_null("AudioStreamPlayer3D") as AudioStreamPlayer3D
	if asp != null and reset_sound != null:
		asp.stream = reset_sound
		asp.play()

	return cleared_hits
