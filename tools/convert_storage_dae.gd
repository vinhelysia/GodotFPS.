extends SceneTree

const MODEL_DIR := "res://Assets/Environment/Storage/Models/"
const MAT_PATH := "res://Assets/Environment/Storage/Storage_Palette_Mat.tres"


func _init() -> void:
	var mat := load(MAT_PATH) as Material
	assert(mat != null, "Missing material: " + MAT_PATH)
	var dir := DirAccess.open(MODEL_DIR)
	assert(dir != null, "Missing dir: " + MODEL_DIR)

	var dae_files: Array[String] = []
	for fname in dir.get_files():
		if fname.ends_with(".dae"):
			dae_files.append(fname)

	var converted := 0
	for fname in dae_files:
		var base := fname.get_basename()
		var mesh := _parse_dae(MODEL_DIR + fname, mat)
		assert(mesh != null and mesh.get_surface_count() > 0, "Failed to parse " + fname)
		var root := Node3D.new()
		root.name = base.replace("-", "_")
		var mi := MeshInstance3D.new()
		mi.name = "Mesh"
		mi.mesh = mesh
		root.add_child(mi)
		mi.owner = root
		var packed := PackedScene.new()
		assert(packed.pack(root) == OK, "Pack failed: " + fname)
		assert(ResourceSaver.save(packed, MODEL_DIR + base + ".tscn") == OK, "Save failed: " + fname)
		root.free()
		dir.remove(fname)
		converted += 1

	print("DAE_TO_TSCN_OK|converted=%d" % converted)
	quit(0)


func _parse_dae(path: String, mat: Material) -> ArrayMesh:
	var parser := XMLParser.new()
	assert(parser.open(path) == OK, "Open failed: " + path)
	var positions := PackedVector3Array()
	var normals := PackedVector3Array()
	var uvs := PackedVector2Array()
	var vcounts: Array[PackedInt32Array] = []
	var p_arrays: Array[PackedInt32Array] = []
	var current_source_id := ""
	var in_float_array := false
	var in_vcount := false
	var in_p := false

	while parser.read() == OK:
		var ntype := parser.get_node_type()
		if ntype == XMLParser.NODE_ELEMENT:
			var nname := parser.get_node_name()
			if nname == "source":
				current_source_id = parser.get_named_attribute_value_safe("id").to_lower()
			elif nname == "float_array":
				in_float_array = true
			elif nname == "vcount":
				in_vcount = true
			elif nname == "p":
				in_p = true
		elif ntype == XMLParser.NODE_TEXT:
			var txt := parser.get_node_data().strip_edges()
			if txt.is_empty():
				continue
			if in_float_array:
				var floats := txt.split_floats(" ", false)
				if current_source_id.contains("positions"):
					var min_y := INF
					for i in range(0, floats.size(), 3):
						min_y = minf(min_y, floats[i + 1])
					for i in range(0, floats.size(), 3):
						positions.append(Vector3(floats[i], floats[i + 1] - min_y, floats[i + 2]))
				elif current_source_id.contains("normals"):
					for i in range(0, floats.size(), 3):
						normals.append(Vector3(floats[i], floats[i + 1], floats[i + 2]))
				elif current_source_id.contains("map"):
					for i in range(0, floats.size(), 2):
						uvs.append(Vector2(floats[i], 1.0 - floats[i + 1]))
				in_float_array = false
			elif in_vcount:
				vcounts.append(_parse_ints(txt))
				in_vcount = false
			elif in_p:
				p_arrays.append(_parse_ints(txt))
				in_p = false
		elif ntype == XMLParser.NODE_ELEMENT_END:
			var ename := parser.get_node_name()
			if ename == "float_array":
				in_float_array = false
			elif ename == "vcount":
				in_vcount = false
			elif ename == "p":
				in_p = false

	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	st.set_material(mat)
	for poly_idx in vcounts.size():
		var vc_list := vcounts[poly_idx]
		var p_list := p_arrays[poly_idx]
		var cursor := 0
		for vc in vc_list:
			for t in range(1, vc - 1):
				for corner: int in [0, t, t + 1]:
					var base_i: int = (cursor + corner) * 3
					var pi: int = p_list[base_i]
					var ni: int = p_list[base_i + 1]
					var ti: int = p_list[base_i + 2]
					st.set_normal(normals[ni])
					st.set_uv(uvs[ti])
					st.add_vertex(positions[pi])
			cursor += vc
	return st.commit()


func _parse_ints(txt: String) -> PackedInt32Array:
	var out := PackedInt32Array()
	for part in txt.split(" ", false):
		out.append(part.to_int())
	return out
