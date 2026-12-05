extends CogitoObject
class_name HideoutMedstation
## Interactive Hideout medical trauma & recovery station.
## Restores player Health, Stamina, Hunger, and Thirst attributes to value_max between raids.

@export var heal_sound: AudioStream
@export var status_lamp: Node3D


func _ready() -> void:
	add_to_group("interactable")
	interaction_nodes = find_children("", "InteractionComponent", true)
	for ic in interaction_nodes:
		if ic.has_signal("was_interacted_with") and not ic.was_interacted_with.is_connected(_on_interacted):
			ic.was_interacted_with.connect(_on_interacted)


func _on_interacted(interaction_text: String, _input_map_action: String) -> void:
	var player := CogitoSceneManager._current_player_node as CogitoPlayer
	if player == null:
		return
	var pic := player.player_interaction_component as PlayerInteractionComponent
	var restored := treat_player(player)
	if pic != null:
		if restored > 0:
			pic.send_hint(null, "Medstation: Restored %d vital attribute(s) to 100%%" % restored)
		else:
			pic.send_hint(null, "Medstation: All vitals already at 100%%")
	var _unused := interaction_text


func treat_player(player: CogitoPlayer) -> int:
	if player == null:
		return 0
	var restored_count := 0
	for attr_node in player.find_children("", "CogitoAttribute", false):
		var cur := float(attr_node.get("value_current"))
		var mx := float(attr_node.get("value_max"))
		if mx > 0.0 and cur < mx - 0.01:
			attr_node.call("set_attribute", mx, mx)
			restored_count += 1

	var asp := get_node_or_null("AudioStreamPlayer3D") as AudioStreamPlayer3D
	if asp != null and heal_sound != null:
		asp.stream = heal_sound
		asp.play()

	if status_lamp != null and is_inside_tree():
		var tw := create_tween()
		tw.tween_property(status_lamp, "scale", Vector3(1.25, 1.25, 1.25), 0.14)
		tw.tween_property(status_lamp, "scale", Vector3.ONE, 0.22)

	return restored_count
