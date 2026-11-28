@tool
extends EditorScenePostImport

const WEATHER_SHADER: Shader = preload("res://Assets/Shaders/building_weathered_surface.gdshader")

const MAT_PRESETS: Dictionary = {
	"Wall_RedCladding": {
		"is_directional": true,
		"align_cols": 16.0,
		"grime_strength": 0.32,
		"rust_strength": 0.30,
		"drip_strength": 0.24,
		"baseboard_dirt": 0.35,
		"macro_contrast": 0.14,
	},
	"Concrete_Base": {
		"is_directional": false,
		"grime_strength": 0.48,
		"peel_strength": 0.0,
		"rust_strength": 0.0,
		"drip_strength": 0.28,
		"baseboard_dirt": 0.45,
		"macro_contrast": 0.18,
	},
	"Wall_Exterior": {
		"is_directional": false,
		"grime_strength": 0.45,
		"peel_strength": 0.38,
		"rust_strength": 0.0,
		"drip_strength": 0.48,
		"baseboard_dirt": 0.50,
		"macro_contrast": 0.20,
		"peel_color": Color(0.42, 0.39, 0.35, 1.0),
	},
	"Wall_Brick": {
		"is_directional": true,
		"brick_rows": 20.0,
		"grime_strength": 0.38,
		"peel_strength": 0.0,
		"rust_strength": 0.0,
		"drip_strength": 0.32,
		"baseboard_dirt": 0.45,
		"macro_contrast": 0.18,
	},
	"Interior_Plaster": {
		"is_directional": false,
		"grime_strength": 0.42,
		"peel_strength": 0.52,
		"rust_strength": 0.0,
		"drip_strength": 0.36,
		"baseboard_dirt": 0.25,
		"macro_contrast": 0.18,
		"peel_color": Color(0.49, 0.45, 0.38, 1.0),
	},
	"Interior_Wainscot": {
		"is_directional": false,
		"grime_strength": 0.42,
		"peel_strength": 0.58,
		"rust_strength": 0.0,
		"drip_strength": 0.35,
		"baseboard_dirt": 0.55,
		"macro_contrast": 0.18,
		"peel_color": Color(0.58, 0.54, 0.44, 1.0),
	},
	"Floor_Concrete": {
		"is_directional": false,
		"grime_strength": 0.52,
		"peel_strength": 0.0,
		"rust_strength": 0.0,
		"drip_strength": 0.0,
		"baseboard_dirt": 0.0,
		"macro_contrast": 0.20,
	},
	"Roof_Metal": {
		"is_directional": true,
		"align_cols": 16.0,
		"grime_strength": 0.34,
		"peel_strength": 0.0,
		"rust_strength": 0.58,
		"drip_strength": 0.10,
		"baseboard_dirt": 0.0,
		"macro_contrast": 0.16,
	},
	"Metal_Dark": {
		"is_directional": false,
		"grime_strength": 0.25,
		"peel_strength": 0.0,
		"rust_strength": 0.26,
		"drip_strength": 0.10,
		"baseboard_dirt": 0.15,
		"macro_contrast": 0.12,
	},
	"Marking_Panel": {
		"is_directional": false,
		"grime_strength": 0.30,
		"peel_strength": 0.22,
		"rust_strength": 0.0,
		"drip_strength": 0.15,
		"baseboard_dirt": 0.15,
		"macro_contrast": 0.14,
	},
	"Wood_Furniture": {
		"is_directional": true,
		"align_cols": 12.0,
		"grime_strength": 0.28,
		"peel_strength": 0.0,
		"rust_strength": 0.0,
		"drip_strength": 0.0,
		"baseboard_dirt": 0.18,
		"macro_contrast": 0.14,
	},
	"Fabric_Cushion": {
		"is_directional": false,
		"grime_strength": 0.30,
		"peel_strength": 0.0,
		"rust_strength": 0.0,
		"drip_strength": 0.0,
		"baseboard_dirt": 0.0,
		"macro_contrast": 0.14,
	},
	"Ceramic_Tile": {
		"is_directional": true,
		"brick_rows": 8.0,
		"align_cols": 8.0,
		"grime_strength": 0.24,
		"peel_strength": 0.0,
		"rust_strength": 0.0,
		"drip_strength": 0.22,
		"baseboard_dirt": 0.20,
		"macro_contrast": 0.10,
		"normal_scale": 1.05,
	},
	"Porcelain_White": {
		"is_directional": false,
		"grime_strength": 0.20,
		"peel_strength": 0.0,
		"rust_strength": 0.0,
		"drip_strength": 0.12,
		"baseboard_dirt": 0.10,
		"macro_contrast": 0.08,
		"normal_scale": 0.65,
	},
	"Stainless_Brushed": {
		"is_directional": true,
		"grime_strength": 0.22,
		"peel_strength": 0.0,
		"rust_strength": 0.08,
		"drip_strength": 0.10,
		"baseboard_dirt": 0.0,
		"macro_contrast": 0.10,
		"normal_scale": 0.75,
	},
	"Fabric_Blanket": {
		"is_directional": false,
		"grime_strength": 0.24,
		"peel_strength": 0.0,
		"rust_strength": 0.0,
		"drip_strength": 0.0,
		"baseboard_dirt": 0.0,
		"macro_contrast": 0.14,
		"normal_scale": 0.95,
	},
	"Linoleum_Floor": {
		"is_directional": true,
		"grime_strength": 0.34,
		"peel_strength": 0.0,
		"rust_strength": 0.0,
		"drip_strength": 0.0,
		"baseboard_dirt": 0.0,
		"macro_contrast": 0.14,
		"normal_scale": 0.85,
	},
	"Paint_SafetyRed": {
		"is_directional": false,
		"grime_strength": 0.22,
		"peel_strength": 0.08,
		"rust_strength": 0.10,
		"drip_strength": 0.08,
		"baseboard_dirt": 0.0,
		"macro_contrast": 0.10,
		"normal_scale": 0.60,
	},
	"Mirror_Glass": {
		"is_directional": false,
		"grime_strength": 0.10,
		"peel_strength": 0.0,
		"rust_strength": 0.0,
		"drip_strength": 0.05,
		"baseboard_dirt": 0.0,
		"macro_contrast": 0.04,
		"normal_scale": 0.25,
	},
}


func _post_import(scene: Node) -> Object:
	var src := get_source_file()
	var story_h := 14.0
	if src.contains("Apartment_Block"):
		story_h = 4.0
	elif src.contains("Civic_Post"):
		story_h = 4.2

	var converted: Dictionary = {}
	_apply_recursive(scene, story_h, converted)
	return scene


func _apply_recursive(node: Node, story_h: float, converted: Dictionary) -> void:
	if node is MeshInstance3D and node.mesh != null:
		var mesh: Mesh = node.mesh
		for s in mesh.get_surface_count():
			var mat := mesh.surface_get_material(s)
			if mat is StandardMaterial3D:
				var key := mat.get_instance_id()
				if not converted.has(key):
					converted[key] = _make_weathered_material(mat, story_h)
				mesh.surface_set_material(s, converted[key])
	for child in node.get_children():
		_apply_recursive(child, story_h, converted)


func _make_weathered_material(std: StandardMaterial3D, story_h: float) -> ShaderMaterial:
	var sm := ShaderMaterial.new()
	sm.shader = WEATHER_SHADER
	sm.resource_name = std.resource_name
	if std.albedo_texture != null:
		sm.set_shader_parameter("albedo_tex", std.albedo_texture)
	if std.roughness_texture != null:
		sm.set_shader_parameter("orm_tex", std.roughness_texture)
	if std.normal_texture != null:
		sm.set_shader_parameter("normal_tex", std.normal_texture)
	sm.set_shader_parameter("story_height", story_h)

	var preset: Dictionary = MAT_PRESETS.get(std.resource_name, {})
	for param in preset.keys():
		sm.set_shader_parameter(param, preset[param])
	return sm
