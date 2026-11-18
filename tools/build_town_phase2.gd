extends SceneTree
## Phase 1 + Phase 2 Builder:
## Builds res://Scene/Town/town_structures.tscn with:
## - All 22 ApartmentKit clusters (B01..B22)
## - All 20 fixed BorderKit patrol/loot cover props
## - Formulaic lane cover stations along outdoor lanes (with exact rejection logging)

const APT_DIR := "res://Assets/Environment/ApartmentKit/"
const BORDER_DIR := "res://Assets/Environment/BorderKit/"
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

# Fixed cover props: [name, glb, x, z, yaw_deg]
const FIXED_COVER := [
	["Cover_Courtyard_N", "SandbagWall.glb", -128.0, -6.0, 0.0],
	["Cover_Courtyard_S", "JerseyBarrier.glb", -128.0, 12.0, 0.0],
	["Cover_Courtyard_W", "RubblePile.glb", -142.0, 4.0, 90.0],
	["Cover_Courtyard_E", "SteelCrate.glb", -112.0, 4.0, 0.0],
	["Cover_Warehouse_N", "SandbagWall.glb", -42.0, 52.0, 0.0],
	["Cover_Warehouse_S", "ScrapBarricade.glb", -42.0, 70.0, 0.0],
	["Cover_Warehouse_W", "RubblePile.glb", -56.0, 60.0, 90.0],
	["Cover_Warehouse_E", "SteelCrate.glb", -24.0, 60.0, 90.0],
	["Cover_OuterShed_N", "SandbagWall.glb", 20.0, 88.0, 0.0],
	["Cover_OuterShed_S", "JerseyBarrier.glb", 20.0, 104.0, 0.0],
	["Cover_OuterShed_W", "RubblePile.glb", 4.0, 96.0, 90.0],
	["Cover_OuterShed_E", "SteelCrate.glb", 36.0, 96.0, 90.0],
	["Cover_M700_SW", "JerseyBarrier.glb", 12.0, 82.0, 0.0],
	["Cover_M700_E", "SteelCrate.glb", 28.0, 76.0, 90.0],
	["Cover_USP_N", "SandbagWall.glb", 8.0, -20.0, 0.0],
	["Cover_USP_NW", "WoodCrate.glb", 0.0, -20.0, 0.0],
	["Cover_EA_N", "SandbagWall.glb", 240.0, -224.0, 0.0],
	["Cover_EA_S", "JerseyBarrier.glb", 240.0, -248.0, 0.0],
	["Cover_EC_N", "SandbagWall.glb", 220.0, 132.0, 0.0],
	["Cover_EC_S", "JerseyBarrier.glb", 220.0, 164.0, 0.0],
]

# Outdoor lane polylines in exact table order (skipping interior B09/B11, loot spurs, and 4m E-A branch)
const OUTDOOR_LANES := [
	# Spawn approaches
	[Vector2(-236.36, 170.45), Vector2(-224, 170.45), Vector2(-224, 128), Vector2(-184, 128), Vector2(-160, 104), Vector2(-160, 56), Vector2(-156, 40), Vector2(-156, 4)],
	[Vector2(-236.36, 170.45), Vector2(-236.36, 200), Vector2(-184, 200), Vector2(-160, 128), Vector2(-160, 104)],
	[Vector2(-236.36, 10.23), Vector2(-224, 10.23), Vector2(-224, -32), Vector2(-184, -32), Vector2(-164, -48), Vector2(-156, -32), Vector2(-156, 4)],
	[Vector2(-236.36, 10.23), Vector2(-224, 10.23), Vector2(-224, 40), Vector2(-184, 40), Vector2(-156, 40), Vector2(-156, 4)],
	# POI direct & flanks
	[Vector2(-156, 4), Vector2(-100, 4)],
	[Vector2(-156, 4), Vector2(-156, -32), Vector2(-100, -32), Vector2(-100, 4)],
	[Vector2(-156, 4), Vector2(-156, 40), Vector2(-100, 40), Vector2(-100, 4)],
	[Vector2(-80, 60), Vector2(-12, 60)],
	[Vector2(-80, 60), Vector2(-80, 24), Vector2(-12, 24), Vector2(-12, 60)],
	[Vector2(-80, 60), Vector2(-80, 96), Vector2(-12, 96), Vector2(-12, 60)],
	[Vector2(-8, -2), Vector2(-8, -28), Vector2(64, -28), Vector2(64, -2)],
	[Vector2(-8, -2), Vector2(-8, 28), Vector2(64, 28), Vector2(64, -2)],
	[Vector2(-4, 96), Vector2(-4, 68), Vector2(72, 68), Vector2(72, 96)],
	[Vector2(-4, 96), Vector2(-4, 128), Vector2(72, 128), Vector2(72, 96)],
	# Connectors & service flanks
	[Vector2(-100, 4), Vector2(-100, 24), Vector2(-80, 24), Vector2(-80, 60)],
	[Vector2(-100, 4), Vector2(-100, -32), Vector2(-8, -32), Vector2(-8, -2)],
	[Vector2(-12, 60), Vector2(-8, 28), Vector2(-8, -2)],
	[Vector2(-12, 60), Vector2(-12, 96), Vector2(-4, 96)],
	[Vector2(64, -2), Vector2(72, 28), Vector2(72, 68), Vector2(72, 96)],
	[Vector2(72, 96), Vector2(88, 96)],
	[Vector2(-100, 4), Vector2(-100, -48), Vector2(-184, -48), Vector2(-184, -80), Vector2(-128, -80), Vector2(-96, -112), Vector2(-64, -112), Vector2(-64, -152), Vector2(0, -152), Vector2(48, -112), Vector2(80, -112)],
	[Vector2(-184, 128), Vector2(-184, 200), Vector2(-128, 200), Vector2(-64, 200), Vector2(-64, 136), Vector2(-12, 128), Vector2(-4, 96)],
	# Extract approaches
	[Vector2(88, 96), Vector2(112, 96), Vector2(108, 64), Vector2(108, -32), Vector2(80, -48), Vector2(80, -112), Vector2(80, -160), Vector2(160, -160), Vector2(176, -176), Vector2(176, -208), Vector2(216, -208), Vector2(216, -224), Vector2(232, -224), Vector2(232, -236.36), Vector2(236.36, -236.36)],
	[Vector2(64, -2), Vector2(64, -28), Vector2(48, -64), Vector2(48, -112), Vector2(80, -112)],
	[Vector2(88, 96), Vector2(112, 96), Vector2(112, 128), Vector2(144, 128), Vector2(144, 160), Vector2(184, 160), Vector2(196, 176), Vector2(228, 176), Vector2(228, 147.73), Vector2(214.77, 147.73)],
	[Vector2(88, 96), Vector2(144, 96), Vector2(176, 112), Vector2(204, 124), Vector2(228, 124), Vector2(228, 147.73), Vector2(214.77, 147.73)],
]

const LANE_CYCLE := ["JerseyBarrier.glb", "SandbagWall.glb", "BrokenWall.glb"]


func _init() -> void:
	var root := Node3D.new()
	root.name = "TownStructures"

	var apt_root := Node3D.new()
	apt_root.name = "ApartmentKit_Buildings"
	root.add_child(apt_root)

	for spec in CLUSTERS:
		var cluster := _build_cluster(spec[0], Vector3(spec[1], 2.0, spec[2]), spec[3], spec[4], spec[5], spec[6], spec[7])
		apt_root.add_child(cluster)

	var cover_root := Node3D.new()
	cover_root.name = "BorderKit_Cover"
	root.add_child(cover_root)

	var placed_positions: Array[Vector2] = []
	for fc in FIXED_COVER:
		var inst := _spawn_border(cover_root, fc[1], Vector3(fc[2], 2.0, fc[3]), fc[4], fc[0])
		if inst != null:
			placed_positions.append(Vector2(fc[2], fc[3]))

	var lane_count := 0
	var rejected_count := 0
	var seen_segments: Dictionary = {}
	var station_idx := 0

	for poly in OUTDOOR_LANES:
		for s_i in range(poly.size() - 1):
			var a: Vector2 = poly[s_i]
			var b: Vector2 = poly[s_i + 1]
			var seg_key := _segment_key(a, b)
			if seen_segments.has(seg_key):
				continue
			seen_segments[seg_key] = true

			var diff := b - a
			var seg_len := diff.length()
			if seg_len < 24.0:
				continue

			var u := diff / seg_len
			var n := Vector2(-u.y, u.x)
			var yaw_deg := rad_to_deg(atan2(-n.y, n.x))

			var d := 10.0
			var k := 0
			while seg_len - d >= 8.0:
				var sign_k := 1.0 if (k % 2 == 0) else -1.0
				var pos2 := a + u * d + n * (sign_k * 2.5)
				pos2 = Vector2(snappedf(pos2.x, 0.01), snappedf(pos2.y, 0.01))
				var reason := _check_cover_rejection(pos2, placed_positions)
				if reason.is_empty():
					var glb: String = LANE_CYCLE[station_idx % LANE_CYCLE.size()]
					_spawn_border(cover_root, glb, Vector3(pos2.x, 2.0, pos2.y), yaw_deg, "LaneCover_%03d" % lane_count)
					placed_positions.append(pos2)
					lane_count += 1
				else:
					rejected_count += 1
				station_idx += 1
				k += 1
				d += 20.0

	_set_owner_recursive(root, root)
	DirAccess.make_dir_recursive_absolute("res://Scene/Town")

	var packed := PackedScene.new()
	assert(packed.pack(root) == OK, "Failed to pack town_structures.tscn")
	assert(ResourceSaver.save(packed, OUT_SCENE) == OK, "Failed to save town_structures.tscn")

	print("PHASE2_BUILD|OK|clusters=%d|fixed_cover=%d|lane_cover=%d|rejected=%d" % [
		CLUSTERS.size(), FIXED_COVER.size(), lane_count, rejected_count
	])
	root.free()
	quit(0)


func _segment_key(a: Vector2, b: Vector2) -> String:
	var ka := "%.2f,%.2f" % [a.x, a.y]
	var kb := "%.2f,%.2f" % [b.x, b.y]
	return (ka + "|" + kb) if ka < kb else (kb + "|" + ka)


func _check_cover_rejection(pos2: Vector2, placed: Array[Vector2]) -> String:
	var margin := 1.5
	for z in PROTECTED_ZONES:
		if pos2.x >= float(z[1]) - margin and pos2.x <= float(z[2]) + margin and pos2.y >= float(z[3]) - margin and pos2.y <= float(z[4]) + margin:
			return "protected:" + z[0]
	for spec in CLUSTERS:
		var cx: float = spec[1]
		var cz: float = spec[2]
		var hx: float = 2.0 * float(spec[3]) + 2.0
		var hz: float = 2.0 * float(spec[4]) + 2.0
		if pos2.x >= cx - hx and pos2.x <= cx + hx and pos2.y >= cz - hz and pos2.y <= cz + hz:
			return "building:" + spec[0]
	for p in placed:
		if pos2.distance_to(p) < 3.0:
			return "too_close"
	return ""


func _load_kit(dir: String, piece_name: String) -> PackedScene:
	var key := dir + piece_name
	if not _kit_cache.has(key):
		var path := dir + piece_name
		if not path.ends_with(".glb"):
			path += ".glb"
		var scene := load(path) as PackedScene
		assert(scene != null, "Missing GLB: %s" % path)
		_kit_cache[key] = scene
	return _kit_cache[key]


func _spawn_border(parent: Node3D, glb_name: String, world_pos: Vector3, yaw_deg: float, node_name: String) -> Node3D:
	var inst := _load_kit(BORDER_DIR, glb_name).instantiate() as Node3D
	inst.name = node_name
	inst.position = world_pos
	inst.rotation_degrees = Vector3(0.0, yaw_deg, 0.0)
	parent.add_child(inst)
	_attach_trimesh_once(inst)
	return inst


func _spawn_piece(parent: Node3D, piece_name: String, local_pos: Vector3, yaw_deg: float, node_name: String) -> Node3D:
	var inst := _load_kit(APT_DIR, piece_name).instantiate() as Node3D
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


func _build_cluster(cluster_name: String, center_world: Vector3, n_x: int, m_z: int, stories: int, ctype: String, roof_dmg: bool) -> Node3D:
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
				var slab_piece := "Floor_Damaged" if (roof_dmg and lvl_idx == roof_lvl and i == n_x - 1 and j == 0) else "Floor_Slab"
				_spawn_piece(cluster, slab_piece, Vector3(xmin + 2.0 + 4.0 * float(i), fy, zmin + 2.0 + 4.0 * float(j)), 0.0, "Floor_L%d_%d_%d" % [lvl_idx, i, j])

	if ctype == "K":
		for s in stories:
			_build_solid_box_walls(cluster, n_x, m_z, xmin, xmax, zmin, zmax, 3.0 * float(s), "S%d" % s)
		return cluster

	var portal_j := maxi(m_z / 2 - 1, 0)
	var breach_j := mini(portal_j + 1, m_z - 1)
	_build_ground_walls_open(cluster, n_x, m_z, xmin, xmax, zmin, zmax, portal_j, breach_j, ctype == "V")

	if ctype == "V":
		_build_upper_and_roof_v(cluster, n_x, m_z, xmin, xmax, zmin, zmax)

	return cluster


func _build_solid_box_walls(cluster: Node3D, n_x: int, m_z: int, xmin: float, xmax: float, zmin: float, zmax: float, y_pos: float, tag: String) -> void:
	for i in n_x:
		var cx := xmin + 2.0 + 4.0 * float(i)
		_spawn_piece(cluster, "Wall_Solid", Vector3(cx, y_pos, zmin), 180.0, "Wall_%s_N_%d" % [tag, i])
		_spawn_piece(cluster, "Wall_Solid", Vector3(cx, y_pos, zmax), 0.0, "Wall_%s_S_%d" % [tag, i])
	for j in m_z:
		var cz := zmin + 2.0 + 4.0 * float(j)
		_spawn_piece(cluster, "Wall_Solid", Vector3(xmin, y_pos, cz), 270.0, "Wall_%s_W_%d" % [tag, j])
		_spawn_piece(cluster, "Wall_Solid", Vector3(xmax, y_pos, cz), 90.0, "Wall_%s_E_%d" % [tag, j])
	_spawn_corners(cluster, xmin, xmax, zmin, zmax, y_pos, tag)


func _build_ground_walls_open(cluster: Node3D, n_x: int, m_z: int, xmin: float, xmax: float, zmin: float, zmax: float, portal_j: int, breach_j: int, is_type_v: bool) -> void:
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


func _build_upper_and_roof_v(cluster: Node3D, n_x: int, m_z: int, xmin: float, xmax: float, zmin: float, zmax: float) -> void:
	var uy := 3.0
	var ry := 6.0
	_spawn_piece(cluster, "Stairwell", Vector3(xmin + 2.0, 0.0, zmax - 2.0), 180.0, "Stair_W")
	_spawn_piece(cluster, "Stairwell", Vector3(xmax - 2.0, 0.0, zmax - 2.0), 180.0, "Stair_E")
	_spawn_piece(cluster, "Balcony", Vector3(-2.0, uy, zmin - 0.675), 180.0, "Balcony_N")
	var balcony_i := int(floor((-2.0 - xmin) / 4.0))

	for i in n_x:
		var cx := xmin + 2.0 + 4.0 * float(i)
		var piece := "Wall_Door" if i == balcony_i else ("Wall_Window" if (i == 1 or i == n_x - 2) else "Wall_Solid")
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
	if node != owner_node:
		node.owner = owner_node
	for c in node.get_children():
		_set_owner_recursive(c, owner_node)
