extends SceneTree
## Phase 0 Assembly Proof:
## 1. Prints Town.tscn baseline anchor transforms/paths.
## 2. Builds res://tools/town_phase0_proof.tscn with 1 Type-L (4x2) and 1 Type-V (4x2)
##    according to the Orchestrator modular spec, plus a floor at y=2.0.
## 3. Verifies floor tops (2.0 / 5.0), stair/balcony alignment, single StaticBody3D per mesh,
##    and breach/portal/stair clearances.

const APT_DIR := "res://Assets/Environment/ApartmentKit/"
const OUT_SCENE := "res://tools/town_phase0_proof.tscn"

var _kit_cache: Dictionary = {}


func _init() -> void:
	_print_town_baseline()
	var root := Node3D.new()
	root.name = "Phase0AssemblyProof"

	_add_environment_and_floor(root)

	var sample_l := _build_cluster("Sample_TypeL_4x2", Vector3(-14.0, 2.0, 0.0), 4, 2, false)
	root.add_child(sample_l)
	_set_owner_recursive(sample_l, root)

	var sample_v := _build_cluster("Sample_TypeV_4x2", Vector3(14.0, 2.0, 0.0), 4, 2, true)
	root.add_child(sample_v)
	_set_owner_recursive(sample_v, root)

	var packed := PackedScene.new()
	assert(packed.pack(root) == OK, "Failed to pack Phase 0 proof scene")
	assert(ResourceSaver.save(packed, OUT_SCENE) == OK, "Failed to save Phase 0 proof scene")
	print("PHASE0_SAVED|%s" % OUT_SCENE)

	_verify_proof_geometry(sample_l, sample_v)
	root.free()
	quit(0)


func _print_town_baseline() -> void:
	var txt := FileAccess.get_file_as_string("res://Scene/Town.tscn")
	assert(not txt.is_empty(), "Cannot read res://Scene/Town.tscn")
	var wanted := [
		"RaidSpawn",
		"RaidSpawnNorth",
		"Player",
		"Extract",
		"ExtractSE",
		"Floor",
		"Pickup_M700",
		"Pickup_usp",
		"Scav_Courtyard",
		"Scav_Warehouse",
		"Scav_OuterShed",
		"PatrolPath_Courtyard",
		"PatrolPath_Warehouse",
		"PatrolPath_OuterShed",
	]
	var current_node := ""
	for line in txt.split("\n"):
		if line.begins_with("[node name=\""):
			var q2 := line.find("\"", 12)
			current_node = line.substr(12, q2 - 12) if q2 > 12 else ""
		elif line.begins_with("transform = ") and current_node in wanted:
			print("BASELINE|%s|%s" % [current_node, line.strip_edges()])


func _add_environment_and_floor(root: Node3D) -> void:
	var env_node := WorldEnvironment.new()
	env_node.name = "WorldEnvironment"
	var env := Environment.new()
	env.background_mode = Environment.BG_SKY
	var sky := Sky.new()
	sky.sky_material = load("res://Assets/Shaders/toon_sky_material.tres")
	env.sky = sky
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.75, 0.78, 0.82)
	env_node.environment = env
	root.add_child(env_node)
	env_node.owner = root

	var sun := DirectionalLight3D.new()
	sun.name = "DirectionalLight3D"
	sun.rotation_degrees = Vector3(-45.0, -35.0, 0.0)
	sun.shadow_enabled = true
	root.add_child(sun)
	sun.owner = root

	var floor_body := StaticBody3D.new()
	floor_body.name = "Floor"
	floor_body.position = Vector3(0.0, 1.5, 0.0)
	var floor_mesh_inst := MeshInstance3D.new()
	floor_mesh_inst.name = "Mesh"
	var box_mesh := BoxMesh.new()
	box_mesh.size = Vector3(80.0, 1.0, 50.0)
	floor_mesh_inst.mesh = box_mesh
	floor_mesh_inst.material_override = load("res://Assets/Shaders/town_ground_concrete.tres")
	var floor_col := CollisionShape3D.new()
	floor_col.name = "Collision"
	var box_shape := BoxShape3D.new()
	box_shape.size = Vector3(80.0, 1.0, 50.0)
	floor_col.shape = box_shape
	floor_body.add_child(floor_mesh_inst)
	floor_body.add_child(floor_col)
	root.add_child(floor_body)
	floor_mesh_inst.owner = root
	floor_col.owner = root
	floor_body.owner = root


func _load_kit(piece_name: String) -> PackedScene:
	if not _kit_cache.has(piece_name):
		var path := APT_DIR + piece_name + ".glb"
		var scene := load(path) as PackedScene
		assert(scene != null, "Missing kit GLB: %s" % path)
		_kit_cache[piece_name] = scene
	return _kit_cache[piece_name]


func _spawn_piece(parent: Node3D, piece_name: String, local_pos: Vector3, yaw_deg: float = 0.0, node_name: String = "") -> Node3D:
	var inst := _load_kit(piece_name).instantiate() as Node3D
	if not node_name.is_empty():
		inst.name = node_name
	inst.position = local_pos
	inst.rotation_degrees = Vector3(0.0, yaw_deg, 0.0)
	parent.add_child(inst)
	_attach_trimesh_once(inst)
	return inst


func _attach_trimesh_once(node: Node) -> void:
	if node is MeshInstance3D:
		var mi := node as MeshInstance3D
		var has_body := false
		for c in mi.get_children():
			if c is StaticBody3D:
				has_body = true
				break
		if not has_body and mi.mesh != null:
			mi.create_trimesh_collision()
	for child in node.get_children():
		_attach_trimesh_once(child)


func _build_cluster(cluster_name: String, center_world: Vector3, n_x: int, m_z: int, is_type_v: bool) -> Node3D:
	var cluster := Node3D.new()
	cluster.name = cluster_name
	cluster.position = center_world

	var half_x := 2.0 * float(n_x)
	var half_z := 2.0 * float(m_z)
	var xmin := -half_x
	var xmax := half_x
	var zmin := -half_z
	var zmax := half_z

	# Floor slabs: ground (local y = 0.0 -> world 2.0), upper/roof (local y = 3.0 -> world 5.0),
	# plus roof at local y = 6.0 -> world 8.0 for Type V.
	var floor_levels := [0.0, 3.0]
	if is_type_v:
		floor_levels.append(6.0)

	for lvl_idx in floor_levels.size():
		var fy: float = floor_levels[lvl_idx]
		for i in n_x:
			for j in m_z:
				# Type V: skip upper floor (lvl_idx == 1) at the two South corner stairwell bays (0, M-1) and (N-1, M-1)
				if is_type_v and lvl_idx == 1 and j == m_z - 1 and (i == 0 or i == n_x - 1):
					continue
				var cx := xmin + 2.0 + 4.0 * float(i)
				var cz := zmin + 2.0 + 4.0 * float(j)
				_spawn_piece(cluster, "Floor_Slab", Vector3(cx, fy, cz), 0.0, "Floor_L%d_%d_%d" % [lvl_idx, i, j])

	# Ground floor walls (local y = 0.0)
	var portal_j := maxi(m_z / 2 - 1, 0)
	var breach_j := mini(portal_j + 1, m_z - 1)
	_build_ground_walls(cluster, n_x, m_z, xmin, xmax, zmin, zmax, portal_j, breach_j, is_type_v)

	if is_type_v:
		_build_upper_and_roof_v(cluster, n_x, m_z, xmin, xmax, zmin, zmax)

	return cluster


func _build_ground_walls(
	cluster: Node3D,
	n_x: int,
	m_z: int,
	xmin: float,
	xmax: float,
	zmin: float,
	zmax: float,
	portal_j: int,
	breach_j: int,
	is_type_v: bool = false
) -> void:
	# North (yaw 180) and South (yaw 0) walls
	for i in n_x:
		var cx := xmin + 2.0 + 4.0 * float(i)
		_spawn_piece(cluster, "Wall_Solid", Vector3(cx, 0.0, zmin), 180.0, "Wall_G_N_%d" % i)
		var s_piece := "Wall_Solid"
		if is_type_v and (i == 0 or i == n_x - 1):
			s_piece = "Wall_Window"
		_spawn_piece(cluster, s_piece, Vector3(cx, 0.0, zmax), 0.0, "Wall_G_S_%d" % i)

	# West (yaw 270) and East (yaw 90) walls with 4m portal at portal_j and Wall_Breach at breach_j
	for j in m_z:
		var cz := zmin + 2.0 + 4.0 * float(j)
		if j == portal_j:
			continue
		var piece := "Wall_Breach" if j == breach_j else "Wall_Solid"
		_spawn_piece(cluster, piece, Vector3(xmin, 0.0, cz), 270.0, "Wall_G_W_%d" % j)
		_spawn_piece(cluster, piece, Vector3(xmax, 0.0, cz), 90.0, "Wall_G_E_%d" % j)

	# Four exterior corners
	_spawn_corners(cluster, xmin, xmax, zmin, zmax, 0.0, "G")


func _build_upper_and_roof_v(
	cluster: Node3D,
	n_x: int,
	m_z: int,
	xmin: float,
	xmax: float,
	zmin: float,
	zmax: float
) -> void:
	var uy := 3.0
	var ry := 6.0

	# Two enclosed interior Stairwells at South corner bays (0, M-1) and (N-1, M-1), yaw 180:
	# mid-landing sits against South wall (zmax), bottom entry & upper landing open into interior (-Z).
	_spawn_piece(cluster, "Stairwell", Vector3(xmin + 2.0, 0.0, zmax - 2.0), 180.0, "Stair_W")
	_spawn_piece(cluster, "Stairwell", Vector3(xmax - 2.0, 0.0, zmax - 2.0), 180.0, "Stair_E")

	# Balcony on North face at (xc - 2, 5.0, zmin - 0.675), yaw 180 -> local (-2.0, 3.0, zmin - 0.675)
	_spawn_piece(cluster, "Balcony", Vector3(-2.0, uy, zmin - 0.675), 180.0, "Balcony_N")
	var balcony_i := int(floor((-2.0 - xmin) / 4.0))

	# Upper North walls (yaw 180)
	for i in n_x:
		var cx := xmin + 2.0 + 4.0 * float(i)
		var piece := "Wall_Solid"
		if i == balcony_i:
			piece = "Wall_Door"
		elif i == 1 or i == n_x - 2:
			piece = "Wall_Window"
		_spawn_piece(cluster, piece, Vector3(cx, uy, zmin), 180.0, "Wall_U_N_%d" % i)

	# Upper South walls (yaw 0): enclosed stairwells get Wall_Window at bay 0 and N-1; middle bays alternate Window/Solid
	for i in n_x:
		var cx := xmin + 2.0 + 4.0 * float(i)
		var piece := "Wall_Window" if (i == 0 or i == n_x - 1 or (i - 1) % 2 == 0) else "Wall_Solid"
		_spawn_piece(cluster, piece, Vector3(cx, uy, zmax), 0.0, "Wall_U_S_%d" % i)

	# Upper West & East walls: solid
	for j in m_z:
		var cz := zmin + 2.0 + 4.0 * float(j)
		_spawn_piece(cluster, "Wall_Solid", Vector3(xmin, uy, cz), 270.0, "Wall_U_W_%d" % j)
		_spawn_piece(cluster, "Wall_Solid", Vector3(xmax, uy, cz), 90.0, "Wall_U_E_%d" % j)

	_spawn_corners(cluster, xmin, xmax, zmin, zmax, uy, "U")

	# Roof_Parapet around perimeter at ry = 6.0
	for i in n_x:
		var cx := xmin + 2.0 + 4.0 * float(i)
		_spawn_piece(cluster, "Roof_Parapet", Vector3(cx, ry, zmin), 180.0, "Parapet_N_%d" % i)
		_spawn_piece(cluster, "Roof_Parapet", Vector3(cx, ry, zmax), 0.0, "Parapet_S_%d" % i)
	for j in m_z:
		var cz := zmin + 2.0 + 4.0 * float(j)
		_spawn_piece(cluster, "Roof_Parapet", Vector3(xmin, ry, cz), 270.0, "Parapet_W_%d" % j)
		_spawn_piece(cluster, "Roof_Parapet", Vector3(xmax, ry, cz), 90.0, "Parapet_E_%d" % j)


func _spawn_corners(cluster: Node3D, xmin: float, xmax: float, zmin: float, zmax: float, y_pos: float, tag: String) -> void:
	_spawn_piece(cluster, "Corner_Post", Vector3(xmin, y_pos, zmin), 0.0, "Corner_%s_NW" % tag)
	_spawn_piece(cluster, "Corner_Post", Vector3(xmax, y_pos, zmin), 0.0, "Corner_%s_NE" % tag)
	_spawn_piece(cluster, "Corner_Post", Vector3(xmin, y_pos, zmax), 0.0, "Corner_%s_SW" % tag)
	_spawn_piece(cluster, "Corner_Post", Vector3(xmax, y_pos, zmax), 0.0, "Corner_%s_SE" % tag)


func _verify_proof_geometry(sample_l: Node3D, sample_v: Node3D) -> void:
	for cluster in [sample_l, sample_v]:
		var meshes := 0
		var bodies := 0
		var dup_bodies := 0
		var stack: Array[Node] = [cluster]
		while stack.size() > 0:
			var n: Node = stack.pop_back()
			if n is MeshInstance3D:
				meshes += 1
				var child_bodies := 0
				for c in n.get_children():
					if c is StaticBody3D:
						child_bodies += 1
				bodies += child_bodies
				if child_bodies > 1:
					dup_bodies += 1
			for c in n.get_children():
				stack.append(c)
		print("PROOF_COLLISION|%s|meshes=%d|bodies=%d|dup_bodies=%d" % [cluster.name, meshes, bodies, dup_bodies])

	# Verify Floor_Slab, Stairwell, Balcony, Wall_Breach local AABBs in world space
	_print_piece_aabb("Floor_Slab@y2", _load_kit("Floor_Slab"), Vector3(0, 2.0, 0), 0.0)
	_print_piece_aabb("Floor_Slab@y5", _load_kit("Floor_Slab"), Vector3(0, 5.0, 0), 0.0)
	_print_piece_aabb("Stairwell@y2_yaw180", _load_kit("Stairwell"), Vector3(0, 2.0, 0), 180.0)
	_print_piece_aabb("Balcony@y5_yaw180", _load_kit("Balcony"), Vector3(0, 5.0, 0), 180.0)
	_print_piece_aabb("Wall_Breach@y2_yaw90", _load_kit("Wall_Breach"), Vector3(0, 2.0, 0), 90.0)


func _print_piece_aabb(label: String, packed: PackedScene, pos: Vector3, yaw_deg: float) -> void:
	var inst := packed.instantiate() as Node3D
	inst.position = pos
	inst.rotation_degrees = Vector3(0.0, yaw_deg, 0.0)
	var aabb := _compute_world_aabb(inst, Transform3D(Basis.from_euler(Vector3(0, deg_to_rad(yaw_deg), 0)), pos))
	print("PIECE_AABB|%s|min=%s|max=%s|size=%s" % [label, aabb.position, aabb.end, aabb.size])
	inst.free()


func _compute_world_aabb(node: Node, xf: Transform3D) -> AABB:
	var has_aabb := false
	var total := AABB()
	for c in node.get_children():
		var child_xf := xf * ((c as Node3D).transform if c is Node3D else Transform3D.IDENTITY)
		if c is MeshInstance3D and (c as MeshInstance3D).mesh != null:
			var local_aabb := (c as MeshInstance3D).mesh.get_aabb()
			var world_aabb := child_xf * local_aabb
			total = world_aabb if not has_aabb else total.merge(world_aabb)
			has_aabb = true
		var sub := _compute_world_aabb(c, child_xf)
		if sub.size != Vector3.ZERO:
			total = sub if not has_aabb else total.merge(sub)
			has_aabb = true
	return total


func _set_owner_recursive(node: Node, owner_node: Node) -> void:
	node.owner = owner_node
	for c in node.get_children():
		_set_owner_recursive(c, owner_node)
