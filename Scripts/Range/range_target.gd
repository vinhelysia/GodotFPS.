extends StaticBody3D
## Receives real projectile hits and leaves bounded marks for recoil grouping.

signal damage_received(amount: float, direction: Vector3, hit_position: Vector3)

@export var mark_material: Material
@export_range(1, 256) var max_marks: int = 128
var hits: int = 0
@onready var marks: Node3D = $Marks
@onready var hit_label: Label3D = $Hits
var _mark_mesh: SphereMesh


func _ready() -> void:
	_mark_mesh = SphereMesh.new()
	_mark_mesh.radius = 0.018
	_mark_mesh.height = 0.036
	_mark_mesh.radial_segments = 8
	_mark_mesh.rings = 4
	damage_received.connect(_on_hit)


func _on_hit(_amount: float, direction: Vector3, hit_position: Vector3) -> void:
	hits += 1
	hit_label.text = "HITS %d" % hits
	if marks.get_child_count() >= max_marks:
		var oldest := marks.get_child(0)
		marks.remove_child(oldest)
		oldest.queue_free()
	var mark := MeshInstance3D.new()
	mark.mesh = _mark_mesh
	mark.material_override = mark_material
	marks.add_child(mark)
	mark.global_position = hit_position - direction.normalized() * 0.01
