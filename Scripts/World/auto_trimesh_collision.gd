extends Node3D
## Attaches trimesh StaticBody3D collision to instanced GLB/DAE MeshInstance3D children
## at runtime (skipping flat decals and pre-collided Interiors_A doors), and applies
## Storage_Palette_Mat to Storage pack meshes with "Storage_*" materials.

const STORAGE_MAT_PATH := "res://Assets/Environment/Storage/Storage_Palette_Mat.tres"
var _storage_mat: Material


func _ready() -> void:
	_storage_mat = load(STORAGE_MAT_PATH) as Material
	_attach_recursive(self)


func _attach_recursive(node: Node) -> void:
	if node is MeshInstance3D:
		var mi := node as MeshInstance3D
		if mi.mesh != null:
			_apply_storage_palette_if_needed(mi)
			if not _is_decal_mesh(mi) and not _has_static_body(mi):
				mi.create_trimesh_collision()
	for child in node.get_children():
		_attach_recursive(child)


func _is_decal_mesh(mi: MeshInstance3D) -> bool:
	var n := mi.name.to_lower()
	return n.contains("decal") or n.contains("separator")


func _apply_storage_palette_if_needed(mi: MeshInstance3D) -> void:
	if _storage_mat == null or mi.material_override != null:
		return
	for surf_idx in mi.mesh.get_surface_count():
		var mat := mi.get_active_material(surf_idx)
		if mat != null and mat.resource_name.begins_with("Storage_"):
			mi.material_override = _storage_mat
			return


func _has_static_body(mi: MeshInstance3D) -> bool:
	for child in mi.get_children():
		if child is StaticBody3D:
			return true
	return false
