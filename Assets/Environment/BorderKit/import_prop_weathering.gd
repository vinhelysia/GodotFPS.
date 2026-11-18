@tool
extends EditorScenePostImport

const PROP_SHADER: Shader = preload("res://Assets/Shaders/prop_weathered_triplanar.gdshader")

# Surface kinds: 0 = concrete/stone/plaster, 1 = wood, 2 = burlap, 3 = steel/rust, 4 = painted/marking
const MAT_KIND_RULES: Dictionary = {
	"Concrete_Body": {"type": 0, "grime": 0.48, "wear": 0.35},
	"Concrete_Chip": {"type": 0, "grime": 0.52, "wear": 0.42},
	"Concrete_Wall": {"type": 0, "grime": 0.50, "wear": 0.40},
	"Concrete_Fracture": {"type": 0, "grime": 0.55, "wear": 0.45},
	"Slab_Concrete": {"type": 0, "grime": 0.50, "wear": 0.38},
	"Rubble_Chunks": {"type": 0, "grime": 0.58, "wear": 0.45},
	"Masonry_Concrete": {"type": 0, "grime": 0.50, "wear": 0.40},
	"Broken_Core": {"type": 0, "grime": 0.55, "wear": 0.45},
	"Concrete_Exterior": {"type": 0, "grime": 0.48, "wear": 0.40},
	"Plaster_Interior": {"type": 0, "grime": 0.44, "wear": 0.45},
	"Floor_Concrete": {"type": 0, "grime": 0.52, "wear": 0.35},
	"Panel_Seam": {"type": 0, "grime": 0.45, "wear": 0.30},
	"Stake_Timber": {"type": 1, "grime": 0.45, "wear": 0.35},
	"Wood_Planks": {"type": 1, "grime": 0.38, "wear": 0.32},
	"Wood_Trim": {"type": 1, "grime": 0.42, "wear": 0.35},
	"Sandbag_Burlap": {"type": 2, "grime": 0.48, "wear": 0.35},
	"Sandbag_Patched": {"type": 2, "grime": 0.52, "wear": 0.40},
	"Rebar_Rust": {"type": 3, "grime": 0.38, "wear": 0.65},
	"Frame_Steel": {"type": 3, "grime": 0.35, "wear": 0.45},
	"Rusted_Plate": {"type": 3, "grime": 0.40, "wear": 0.70},
	"Weld_Hardware": {"type": 3, "grime": 0.32, "wear": 0.35},
	"Crate_Steel": {"type": 3, "grime": 0.36, "wear": 0.42},
	"Steel_Wear": {"type": 3, "grime": 0.40, "wear": 0.58},
	"Latch_Hardware": {"type": 3, "grime": 0.28, "wear": 0.30},
	"Strap_Steel": {"type": 3, "grime": 0.34, "wear": 0.48},
	"Metal_Frame": {"type": 3, "grime": 0.32, "wear": 0.40},
	"Marking_Panel": {"type": 4, "grime": 0.36, "wear": 0.45},
}


func _post_import(scene: Node) -> Object:
	var converted: Dictionary = {}
	_apply_recursive(scene, converted)
	return scene


func _apply_recursive(node: Node, converted: Dictionary) -> void:
	if node is MeshInstance3D and node.mesh != null:
		var mesh: Mesh = node.mesh
		for s in mesh.get_surface_count():
			var mat := mesh.surface_get_material(s)
			if mat is StandardMaterial3D:
				var key := mat.get_instance_id()
				if not converted.has(key):
					converted[key] = _make_prop_material(mat)
				mesh.surface_set_material(s, converted[key])
	for child in node.get_children():
		_apply_recursive(child, converted)


func _make_prop_material(std: StandardMaterial3D) -> ShaderMaterial:
	var sm := ShaderMaterial.new()
	sm.shader = PROP_SHADER
	sm.resource_name = std.resource_name
	sm.set_shader_parameter("base_color", std.albedo_color)
	sm.set_shader_parameter("base_roughness", std.roughness)
	sm.set_shader_parameter("base_metallic", std.metallic)
	sm.set_shader_parameter("base_y", 0.0)

	var rule: Dictionary = MAT_KIND_RULES.get(std.resource_name, {"type": 0, "grime": 0.42, "wear": 0.35})
	sm.set_shader_parameter("surface_type", int(rule.get("type", 0)))
	sm.set_shader_parameter("grime_strength", float(rule.get("grime", 0.42)))
	sm.set_shader_parameter("wear_strength", float(rule.get("wear", 0.35)))
	return sm
