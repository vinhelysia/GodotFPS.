extends SceneTree
## Phase 1 Builder:
## Generates res://Scene/Town/town_structures.tscn containing all 22 ApartmentKit
## clusters (B01..B22) per the Orchestrator layout spec + enclosed Type-V stairwells
## verified in Phase 0. Checks all 9 protected XZ reservations before saving.

const APT_DIR := "res://Assets/Environment/ApartmentKit/"
const OUT_SCENE := "res://Scene/Town/town_structures.tscn"

var _kit_cache: Dictionary = {}

# [id, x, z, n_x, m_z, stories, type, has_roof_damage]
const CLUSTERS := [
	["B01_SouthArrivalScreen", -208.0, 160.0, 4, 8, 2, "K", false],
	["B02_NorthArrivalScreen", -208.0, 8.0, 4, 10, 2, "K", false],
	["B03_WestTransitDepot", -184.0, 96.0, 4, 6, 1, "L", false],
	["B04_CourtyardNorthApts", -128.0, -16.0, 10, 2, 2, "V", false],
	["B05_CourtyardSouthSvc", -128.0, 24.0, 8, 2, 1, "L", false],
	["B06_CourtyardEastGate", -84.0, 4.0, 2, 6, 1, "L", false],
	["B07_MainWarehouse", -48.0, 40.0, 10, 4, 1, "L", false],
	["B08_WarehouseSvcRow", -48.0, 80.0, 8, 2, 1, "L", false],
	["B09_CivicAdmin", 32.0, 0.0, 8, 6, 2, "V", false],
	["B10_OuterShedLong", 20.0, 112.0, 8, 2, 1, "L", false],
	["B11_OuterShedRepair", 52.0, 92.0, 4, 6, 1, "L", false],
	["B12_SwitchyardDispatch", 96.0, 112.0, 4, 4, 1, "L", false],
	["B13_NorthRelayRuin", 104.0, -80.0, 4, 8, 2, "V", true],
	["B14_NorthLogistics", 128.0, -136.0, 8, 4, 1, "L", false],
	["B15_NETransitGate", 196.0, -188.0, 6, 4, 1, "L", false],
	["B16_SouthCustoms", 184.0, 140.0, 4, 4, 1, "L", false],
	["B17_SouthOverwatchRuin", 156.0, 184.0, 6, 4, 2, "V", true],
	["B18_NWMunicipalDepot", -160.0, -112.0, 8, 6, 1, "L", false],
	["B19_SWSalvageRow", -96.0, 168.0, 8, 4, 1, "L", false],
	["B20_NorthUtilityRuin", -32.0, -176.0, 6, 4, 1, "L", false],
	["B21_EA_SightScreen", 224.0, -236.0, 1, 4, 2, "K", false],
	["B22_EC_SightScreen", 200.0, 148.0, 1, 4, 2, "K", false],
]

# Protected XZ rectangles: [label, min_x, max_x, min_z, max_z]
const PROTECTED_ZONES := [
	["S1_Player", -244.36, -228.36, 162.45, 178.45],
	["S2", -244.36, -228.36, 2.23, 18.23],
	["E_A", 228.36, 244.36, -244.36, -228.36],
	["E_C", 206.77, 222.77, 139.73, 155.73],
	["M700", 16.0, 24.0, 71.0, 79.0],
	["USP", 4.0, 12.0, -16.0, -8.0],
	["Courtyard_Patrol", -136.0, -118.0, -4.0, 9.0],
	["Warehouse_Patrol", -50.0, -32.0, 55.0, 67.0],
	["OuterShed_Patrol", 12.0, 30.0, 91.0, 103.0],
]


func _init() -> void:
	var root := Node3D.new()
	root.name = "TownStructures"

	var apt_root := Node3D.new()
	apt_root.name = "ApartmentKit_Buildings"
	root.add_child(apt_root)

	var overlap_count := 0
	for spec in CLUSTERS:
		var cid: String = spec[0]
		var cx: float = spec[1]
		var cz: float = spec[2]
		var nx: int = spec[3]
		var mz: int = spec[4]
		var stories: int = spec[5]
		var ctype: String = spec[6]
		var roof_dmg: bool = spec[7]

		overlap_count += _check_zone_overlaps(cid, cx, cz, nx, mz)
		var cluster := _build_cluster(cid, Vector3(cx, 2.0, cz), nx, mz, stories, ctype, roof_dmg)
		apt_root.add_child(cluster)

	assert(overlap_count == 0, "Cluster overlaps protected zone(s)!")

	_set_owner_recursive(root, root)
	DirAccess.make_dir_recursive_absolute("res://Scene/Town")

	var packed := PackedScene.new()
	assert(packed.pack(root) == OK, "Failed to pack town_structures.tscn")
	assert(ResourceSaver.save(packed, OUT_SCENE) == OK, "Failed to save town_structures.tscn")

	var mesh_count := 0
	var body_count := 0
	var stack: Array[Node] = [root]
	while stack.size() > 0:
		var n: Node = stack.pop_back()
		if n is MeshInstance3D:
			mesh_count += 1
		elif n is StaticBody3D:
			body_count += 1
		for c in n.get_children():
			stack.append(c)

	print("PHASE1_BUILD|OK|clusters=%d|overlaps=%d|meshes=%d|bodies=%d" % [
		CLUSTERS.size(), overlap_count, mesh_count, body_count
	])
	root.free()
	quit(0)


func _check_zone_overlaps(cid: String, cx: float, cz: float, nx: int, mz: int) -> int:
	var b_min_x := cx - 2.0 * float(nx)
	var b_max_x := cx + 2.0 * float(nx)
	var b_min_z := cz - 2.0 * float(mz)
	var b_max_z := cz + 2.0 * float(mz)
	var hits := 0
	for z in PROTECTED_ZONES:
		var overlap_x := b_min_x < float(z[2]) and b_max_x > float(z[1])
		var overlap_z := b_min_z < float(z[4]) and b_max_z > float(z[3])
		if overlap_x and overlap_z:
			push_error("OVERLAP: %s [%.1f..%.1f, %.1f..%.1f] hits %s" % [cid, b_min_x, b_max_x, b_min_z, b_max_z, z[0]])
			hits += 1
	return hits


func _load_kit(piece_name: String) -> PackedScene:
	if not _kit_cache.has(piece_name):
		var path := APT_DIR + piece_name + ".glb"
		var scene := load(path) as PackedScene
		assert(scene != null, "Missing kit GLB: %s" % path)
		_kit_cache[piece_name] = scene
	return _kit_cache[piece_name]


func _spawn_piece(parent: Node3D, piece_name: String, local_pos: Vector3, yaw_deg: float, node_name: String) -> Node3D:
	var inst := _load_kit(piece_name).instantiate() as Node3D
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


func _build_cluster(
	cluster_name: String,
	center_world: Vector3,
	n_x: int,
	m_z: int,
	stories: int,
	ctype: String,
	roof_dmg: bool
) -> Node3D:
	var cluster := Node3D.new()
	cluster.name = cluster_name
	cluster.position = center_world

	var xmin := -2.0 * float(n_x)
	var xmax := 2.0 * float(n_x)
	var zmin := -2.0 * float(m_z)
	var zmax := 2.0 * float(m_z)

	var floor_levels := [0.0, 3.0]
	if stories == 2:
		floor_levels.append(6.0)

	var roof_lvl := stories
	for lvl_idx in floor_levels.size():
		var fy: float = floor_levels[lvl_idx]
		for i in n_x:
			for j in m_z:
				if ctype == "V" and lvl_idx == 1 and j == m_z - 1 and (i == 0 or i == n_x - 1):
					continue
				var slab_piece := "Floor_Slab"
				if roof_dmg and lvl_idx == roof_lvl and i == n_x - 1 and j == 0:
					slab_piece = "Floor_Damaged"
				var cx := xmin + 2.0 + 4.0 * float(i)
				var cz := zmin + 2.0 + 4.0 * float(j)
				_spawn_piece(cluster, slab_piece, Vector3(cx, fy, cz), 0.0, "Floor_L%d_%d_%d" % [lvl_idx, i, j])

	if ctype == "K":
		for s in stories:
			_build_solid_box_walls(cluster, n_x, m_z, xmin, xmax, zmin, zmax, 3.0 * float(s), "S%d" % s)
		return cluster

	# Ground floor (Type L or V)
	var portal_j := maxi(m_z / 2 - 1, 0)
	var breach_j := mini(portal_j + 1, m_z - 1)
	_build_ground_walls_open(cluster, n_x, m_z, xmin, xmax, zmin, zmax, portal_j, breach_j, ctype == "V")

	if ctype == "V":
		_build_upper_and_roof_v(cluster, n_x, m_z, xmin, xmax, zmin, zmax)

	return cluster


func _build_solid_box_walls(
	cluster: Node3D,
	n_x: int,
	m_z: int,
	xmin: float,
	xmax: float,
	zmin: float,
	zmax: float,
	y_pos: float,
	tag: String
) -> void:
	for i in n_x:
		var cx := xmin + 2.0 + 4.0 * float(i)
		_spawn_piece(cluster, "Wall_Solid", Vector3(cx, y_pos, zmin), 180.0, "Wall_%s_N_%d" % [tag, i])
		_spawn_piece(cluster, "Wall_Solid", Vector3(cx, y_pos, zmax), 0.0, "Wall_%s_S_%d" % [tag, i])
	for j in m_z:
		var cz := zmin + 2.0 + 4.0 * float(j)
		_spawn_piece(cluster, "Wall_Solid", Vector3(xmin, y_pos, cz), 270.0, "Wall_%s_W_%d" % [tag, j])
		_spawn_piece(cluster, "Wall_Solid", Vector3(xmax, y_pos, cz), 90.0, "Wall_%s_E_%d" % [tag, j])
	_spawn_corners(cluster, xmin, xmax, zmin, zmax, y_pos, tag)


func _build_ground_walls_open(
	cluster: Node3D,
	n_x: int,
	m_z: int,
	xmin: float,
	xmax: float,
	zmin: float,
	zmax: float,
	portal_j: int,
	breach_j: int,
	is_type_v: bool
) -> void:
	for i in n_x:
		var cx := xmin + 2.0 + 4.0 * float(i)
		_spawn_piece(cluster, "Wall_Solid", Vector3(cx, 0.0, zmin), 180.0, "Wall_G_N_%d" % i)
		var s_piece := "Wall_Window" if (is_type_v and (i == 0 or i == n_x - 1)) else "Wall_Solid"
		_spawn_piece(cluster, s_piece, Vector3(cx, 0.0, zmax), 0.0, "Wall_G_S_%d" % i)

	for j in m_z:
		var cz := zmin + 2.0 + 4.0 * float(j)
		if j == portal_j:
			continue
		var piece := "Wall_Breach" if j == breach_j else "Wall_Solid"
		_spawn_piece(cluster, piece, Vector3(xmin, 0.0, cz), 270.0, "Wall_G_W_%d" % j)
		_spawn_piece(cluster, piece, Vector3(xmax, 0.0, cz), 90.0, "Wall_G_E_%d" % j)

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

	_spawn_piece(cluster, "Stairwell", Vector3(xmin + 2.0, 0.0, zmax - 2.0), 180.0, "Stair_W")
	_spawn_piece(cluster, "Stairwell", Vector3(xmax - 2.0, 0.0, zmax - 2.0), 180.0, "Stair_E")

	_spawn_piece(cluster, "Balcony", Vector3(-2.0, uy, zmin - 0.675), 180.0, "Balcony_N")
	var balcony_i := int(floor((-2.0 - xmin) / 4.0))

	for i in n_x:
		var cx := xmin + 2.0 + 4.0 * float(i)
		var piece := "Wall_Solid"
		if i == balcony_i:
			piece = "Wall_Door"
		elif i == 1 or i == n_x - 2:
			piece = "Wall_Window"
		_spawn_piece(cluster, piece, Vector3(cx, uy, zmin), 180.0, "Wall_U_N_%d" % i)

	for i in n_x:
		var cx := xmin + 2.0 + 4.0 * float(i)
		var piece := "Wall_Window" if (i == 0 or i == n_x - 1 or (i - 1) % 2 == 0) else "Wall_Solid"
		_spawn_piece(cluster, piece, Vector3(cx, uy, zmax), 0.0, "Wall_U_S_%d" % i)

	for j in m_z:
		var cz := zmin + 2.0 + 4.0 * float(j)
		_spawn_piece(cluster, "Wall_Solid", Vector3(xmin, uy, cz), 270.0, "Wall_U_W_%d" % j)
		_spawn_piece(cluster, "Wall_Solid", Vector3(xmax, uy, cz), 90.0, "Wall_U_E_%d" % j)

	_spawn_corners(cluster, xmin, xmax, zmin, zmax, uy, "U")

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


func _set_owner_recursive(node: Node, owner_node: Node) -> void:
	node.owner = owner_node
	for c in node.get_children():
		_set_owner_recursive(c, owner_node)
