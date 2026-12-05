extends Area3D
class_name LadderZone
## Interactive ladder volume: mounts/dismounts CogitoPlayer ONLY when pressing [F] (Interact),
## eliminating accidental walk-by movement hijacking.
## Place with local +Z pointing outward from the ladder face toward the climber.

const LADDER_INTERACTABLE_SCRIPT := preload("res://Scripts/World/ladder_interactable.gd")

@export var ladder_collider: CollisionShape3D

var _interact_body: StaticBody3D = null


func _ready() -> void:
	collision_layer = 0
	collision_mask = 16
	monitoring = false
	set_physics_process(false)
	if ladder_collider == null:
		ladder_collider = get_node_or_null("CollisionShape3D") as CollisionShape3D

	if ladder_collider != null and ladder_collider.shape is BoxShape3D and _interact_body == null:
		var box := ladder_collider.shape as BoxShape3D
		_interact_body = StaticBody3D.new()
		_interact_body.name = "LadderInteractSurface"
		_interact_body.set_script(LADDER_INTERACTABLE_SCRIPT)
		add_child(_interact_body)
		_interact_body.call("setup_for_zone", self, box.size)


func interact_mount(player: CogitoPlayer) -> void:
	if player == null or player.is_dead or ladder_collider == null:
		return
	if player.on_ladder:
		player.dismount_ladder()
		return
	var outward_dir := global_transform.basis.z.normalized()
	player.mount_ladder(ladder_collider, outward_dir)
