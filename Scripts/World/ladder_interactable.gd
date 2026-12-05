extends StaticBody3D
class_name LadderInteractable
## Non-blocking Layer-2 interactable proxy owned by LadderZone so looking at a ladder
## from the bottom, mid-span, or top landing displays "[F] Climb Ladder", and hides
## the center-screen prompt while the player is actively climbing.

signal object_state_updated(interaction_text: String)

var display_name: String = "Ladder"
var interaction_text: String = "Climb Ladder"
var interaction_nodes: Array[Node] = []
var ladder_zone: Node = null
var _cached_player: CogitoPlayer = null


func setup_for_zone(zone: Node, box_size: Vector3) -> void:
	ladder_zone = zone
	collision_layer = 2
	collision_mask = 0
	add_to_group("interactable")

	var col := CollisionShape3D.new()
	col.name = "InteractCollider"
	var shape := BoxShape3D.new()
	# Extend +1.15m above the ladder box so players standing on the top deck can look down at the gap and press [F]
	shape.size = Vector3(maxf(box_size.x, 0.95), box_size.y + 1.15, 0.28)
	col.shape = shape
	col.position = Vector3(0.0, 0.575, -0.18)
	add_child(col)

	var basic_scene := load("res://Scene/Components/Interactions/BasicInteraction.tscn") as PackedScene
	if basic_scene != null:
		var basic := basic_scene.instantiate()
		basic.name = "BasicInteraction"
		basic.set("input_map_action", "interact")
		basic.set("interaction_text", interaction_text)
		add_child(basic)
		interaction_nodes = [basic]


func _process(_delta: float) -> void:
	if not is_instance_valid(_cached_player):
		var tree := get_tree()
		if tree != null:
			_cached_player = tree.get_first_node_in_group(&"Player") as CogitoPlayer
	if _cached_player != null:
		var want_layer := 0 if _cached_player.on_ladder else 2
		if collision_layer != want_layer:
			collision_layer = want_layer


func interact(player_interaction_component: PlayerInteractionComponent) -> void:
	if player_interaction_component == null or player_interaction_component.player == null:
		return
	_cached_player = player_interaction_component.player
	if is_instance_valid(ladder_zone) and ladder_zone.has_method("interact_mount"):
		ladder_zone.call("interact_mount", player_interaction_component.player)
