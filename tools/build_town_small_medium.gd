extends SceneTree
## Realistic-Scale Town Builder (300x300 m, Monolithic Blender Buildings):
## Builds res://Scene/Town/town_structures.tscn with:
## - 8 monolithic Buildings instances (4 unique architectural Blender GLBs)
## - 24 BorderKit outdoor cover props
## - 16 Storage industrial .tscn props
## - clipped street/courtyard/loading-apron decals and two arrival screening walls
## Sets owner ONLY on top-level containers and instanced sub-scenes (never sub-children).

const BUILDINGS_DIR := "res://Assets/Environment/Buildings/"
const BORDER_DIR := "res://Assets/Environment/BorderKit/"
const BORDER_EMP_DIR := "res://Assets/Environment/BorderEmpKit/"
const STORAGE_DIR := "res://Assets/Environment/Storage/Models/"
const OUT_SCENE := "res://Scene/Town/town_structures.tscn"
const COLLISION_SCRIPT := "res://Scripts/World/auto_trimesh_collision.gd"
const APT_ORIGIN := Vector3(-62.0, 2.0, -34.0)

# [name, glb, x, z, yaw_deg]
const BUILDINGS := [
	["B01_WestSouthGate", "Checkpoint_Gatehouse.glb", -94.0, 90.0, 270.0],
	["B02_WestNorthGate", "Checkpoint_Gatehouse.glb", -94.0, -88.0, 270.0],
	["B03_CourtyardApts", "Apartment_Block.glb", -62.0, -34.0, 0.0],
	["B04_Warehouse", "Warehouse_Hangar.glb", 12.0, 74.0, 0.0],
	["B05_CivicPost", "Civic_Post.glb", 14.0, -72.0, 0.0],
	["B06_EastDepot", "Warehouse_Hangar.glb", 84.0, 14.0, 0.0],
	["B07_EA_Gatehouse", "Checkpoint_Gatehouse.glb", 98.0, -104.0, 0.0],
	["B08_EC_Gatehouse", "Checkpoint_Gatehouse.glb", 98.0, 88.0, 0.0],
]

# [name, glb, x, z, yaw_deg]
const COVER_PROPS := [
	["Cover_SW_Lane_1", "JerseyBarrier.glb", -118.0, 74.0, 0.0],
	["Cover_SW_Lane_2", "SandbagWall.glb", -76.0, 92.0, 0.0],
	["Cover_NW_Lane_1", "JerseyBarrier.glb", -118.0, -126.0, 0.0],
	["Cover_NW_Lane_2", "BrokenWall.glb", -76.0, -76.0, 90.0],
	["Cover_Court_N", "SandbagWall.glb", -62.0, -10.0, 0.0],
	["Cover_Court_S", "JerseyBarrier.glb", -64.0, 24.0, 0.0],
	["Cover_Court_W", "RubblePile.glb", -80.0, 6.0, 90.0],
	["Cover_Court_E", "ScrapBarricade.glb", -44.0, 0.0, 90.0],
	["Cover_WH_N", "SandbagWall.glb", 8.0, 40.0, 0.0],
	["Cover_WH_S", "JerseyBarrier.glb", 22.0, 96.0, 0.0],
	["Cover_WH_W", "RubblePile.glb", -22.0, 62.0, 90.0],
	["Cover_M700_1", "SteelCrate.glb", 32.0, 46.0, 30.0],
	["Cover_M700_2", "WoodCrate.glb", 20.0, 46.0, 0.0],
	["Cover_USP_1", "SandbagWall.glb", -12.0, -52.0, 0.0],
	["Cover_USP_2", "WoodCrate.glb", -18.0, -50.0, 0.0],
	["Cover_Civic_E", "BrokenWall.glb", 46.0, -56.0, 90.0],
	["Cover_East_N", "SandbagWall.glb", 74.0, -44.0, 0.0],
	["Cover_East_S", "JerseyBarrier.glb", 74.0, -10.0, 0.0],
	["Cover_East_W", "RubblePile.glb", 50.0, -26.0, 90.0],
	["Cover_East_E", "SteelCrate.glb", 100.0, -26.0, 90.0],
	["Cover_EA_1", "SandbagWall.glb", 118.0, -82.0, 0.0],
	["Cover_EA_2", "JerseyBarrier.glb", 86.0, -120.0, 90.0],
	["Cover_EC_1", "SandbagWall.glb", 118.0, 72.0, 0.0],
	["Cover_EC_2", "ScrapBarricade.glb", 88.0, 108.0, 90.0],
]

# [name, tscn, x, z, yaw_deg]
const STORAGE_PROPS := [
	["Sto_Container_YardW", "Container_01.tscn", -44.0, 74.0, 90.0],
	["Sto_Container_YardE", "Container_02.tscn", 50.0, 92.0, 90.0],
	["Sto_Container_Switchyard", "Container_01.tscn", 94.0, -56.0, 90.0],
	["Sto_WH_Rack_1", "StorageRack_01.tscn", 6.0, 84.5, 180.0],
	["Sto_WH_Rack_2", "StorageRack_02.tscn", 18.0, 84.5, 180.0],
	["Sto_WH_Pallet", "EUR-Pallet.tscn", 32.0, 64.5, 0.0],
	["Sto_WH_Crate", "Crate_01.tscn", 32.0, 64.5, 0.0],
	["Sto_WH_Barrel_1", "Barrel_01.tscn", 26.0, 84.2, 0.0],
	["Sto_WH_Barrel_2", "Barrel_02.tscn", 28.5, 84.2, 0.0],
	["Sto_Court_Locker", "Locker.tscn", -55.0, -23.0, 0.0],
	["Sto_Court_Cabinet", "Cabinet_01.tscn", -69.0, -23.0, 0.0],
	["Sto_Court_Trash", "GarbageCan.tscn", -38.0, 28.0, 0.0],
	["Sto_Civic_ElecBox", "ElectricBox_01.tscn", -5.0, -78.0, 90.0],
	["Sto_Civic_Cabinet", "Cabinet_02.tscn", 22.0, -67.0, 0.0],
	["Sto_East_Rack", "StorageRack_01.tscn", 78.0, 24.5, 180.0],
	["Sto_East_Barrel", "Barrel_03.tscn", 90.0, 24.2, 0.0],
]

# [name, glb, bx, by, bz, yaw_deg] (Blender Z-up local coords relative to B03_CourtyardApts)
const APARTMENT_EMP_PROPS := [
	["Emp_F1_S4_FieldPhone", "GOV_TA57_FieldPhoneDesk.glb", -2.90, -8.50, 0.0, 180.0],
	["Emp_F1_S4_FileCabinet", "GOV_Filing_Cabinet_4Drawer.glb", 3.20, -8.60, 0.0, 180.0],
	["Emp_F1_S1_Wardrobe", "GOV_Dorms_WoodenWardrobe.glb", -22.50, -2.20, 0.0, 0.0],
	["Emp_F1_S3_JacketRack", "MIL_Jacket_LockerRack.glb", -4.80, -2.25, 0.0, 0.0],
	["Emp_F1_N1_RifleSafe", "GOV_Tall_RifleSafe.glb", -16.10, 3.00, 0.0, -90.0],
	["Emp_F1_N2_DuffelBag", "CNV_Sports_DuffelBag.glb", -8.40, 2.25, 0.0, 0.0],
	["Emp_F1_N4_CampKitchen", "CNV_Propane_CampKitchen.glb", 7.55, 5.20, 0.0, -90.0],
	["Emp_F2_S4_CompactSafe", "GOV_Dorms_CompactSafe.glb", -3.35, -8.70, 4.0, 180.0],
	["Emp_F2_S4_PC_Tower", "CRP_PC_Block_SystemUnit.glb", 2.95, -8.82, 4.78, 180.0],
	["Emp_F2_S1_Wardrobe", "GOV_Dorms_WoodenWardrobe.glb", -22.50, -2.20, 4.0, 0.0],
	["Emp_F2_S2_LockerRack", "MIL_Jacket_LockerRack.glb", -16.65, -5.20, 4.0, 90.0],
	["Emp_F2_S6_FieldPhone", "GOV_TA57_FieldPhoneDesk.glb", 11.20, -5.20, 4.0, 90.0],
	["Emp_F2_S7_Toolbox", "MIL_Plastic_Toolbox.glb", 22.80, -2.30, 4.0, 0.0],
	["Emp_F2_N1_Medbag", "CRP_SMU06_Medbag.glb", -22.80, 2.30, 4.0, 0.0],
	["Emp_F2_N2_FileCabinet", "GOV_Filing_Cabinet_4Drawer.glb", -14.90, 2.35, 4.0, 0.0],
	["Emp_F2_N3_TrenchStove", "MIL_Potbelly_TrenchStove.glb", -6.80, 2.35, 4.0, 0.0],
	["Emp_F3_S4_CompactSafe", "GOV_Dorms_CompactSafe.glb", -3.35, -8.70, 8.0, 180.0],
	["Emp_F3_S5_Wardrobe", "GOV_Dorms_WoodenWardrobe.glb", 5.10, -2.20, 8.0, 0.0],
	["Emp_F3_N1_JacketRack", "MIL_Jacket_LockerRack.glb", -16.15, 3.00, 8.0, -90.0],
	["Emp_F3_N3_PC_Tower", "CRP_PC_Block_SystemUnit.glb", -0.55, 8.82, 8.78, 180.0],
]


func _init() -> void:
	var root := Node3D.new()
	root.name = "TownStructures"
	populate(root, root)
	DirAccess.make_dir_recursive_absolute("res://Scene/Town")
	var packed := PackedScene.new()
	assert(packed.pack(root) == OK, "Failed to pack town_structures.tscn")
	assert(ResourceSaver.save(packed, OUT_SCENE) == OK, "Failed to save town_structures.tscn")
	print("SMALL_MED_BUILD|OK|buildings=%d|cover=%d|storage=%d|emp=%d|saved=%s" % [BUILDINGS.size(), COVER_PROPS.size(), STORAGE_PROPS.size(), APARTMENT_EMP_PROPS.size(), OUT_SCENE])
	root.free()
	quit(0)


static func populate(root: Node3D, scene_owner: Node) -> void:
	# Both Town and the standalone template use these same measured placements.
	for label in ["Buildings", "BorderKit_Cover", "Storage_Props", "BorderEmp_Props", "Siteworks"]:
		var old := root.get_node_or_null(NodePath(label))
		if old != null:
			old.free()
	root.set_script(load(COLLISION_SCRIPT))
	root.add_to_group("town_navigation_geometry", true)

	var bldg_root := Node3D.new()
	bldg_root.name = "Buildings"
	root.add_child(bldg_root)
	bldg_root.owner = scene_owner

	for spec in BUILDINGS:
		_spawn_asset(bldg_root, BUILDINGS_DIR, spec[1], Vector3(spec[2], 2.0, spec[3]), spec[4], spec[0], scene_owner)

	var cover_root := Node3D.new()
	cover_root.name = "BorderKit_Cover"
	root.add_child(cover_root)
	cover_root.owner = scene_owner

	for fc in COVER_PROPS:
		_spawn_asset(cover_root, BORDER_DIR, fc[1], Vector3(fc[2], 2.0, fc[3]), fc[4], fc[0], scene_owner)

	var storage_root := Node3D.new()
	storage_root.name = "Storage_Props"
	root.add_child(storage_root)
	storage_root.owner = scene_owner

	for sp in STORAGE_PROPS:
		_spawn_asset(storage_root, STORAGE_DIR, sp[1], Vector3(sp[2], 2.0, sp[3]), sp[4], sp[0], scene_owner)
	# Measured height of the existing EUR-Pallet; the crate rests on its deck.
	storage_root.get_node("Sto_WH_Crate").position.y = 2.144

	var emp_root := Node3D.new()
	emp_root.name = "BorderEmp_Props"
	root.add_child(emp_root)
	emp_root.owner = scene_owner

	for ep in APARTMENT_EMP_PROPS:
		_spawn_asset(emp_root, BORDER_EMP_DIR, ep[1], APT_ORIGIN + Vector3(ep[2], ep[4], -ep[3]), ep[5], ep[0], scene_owner)

	_build_siteworks(root, scene_owner)


static func _spawn_asset(parent: Node3D, dir: String, piece_name: String, pos: Vector3, yaw_deg: float, node_name: String, owner_root: Node) -> Node3D:
	var packed := load(dir + piece_name) as PackedScene
	assert(packed != null, "Missing asset: " + dir + piece_name)
	var inst := packed.instantiate() as Node3D
	inst.name = node_name
	inst.position = pos
	inst.rotation_degrees = Vector3(0.0, yaw_deg, 0.0)
	parent.add_child(inst)
	inst.owner = owner_root
	return inst


static func _subtract_rect(rect: Rect2, hole: Rect2) -> Array[Rect2]:
	if not rect.intersects(hole):
		return [rect]
	var cut := rect.intersection(hole)
	var pieces: Array[Rect2] = []
	for piece in [Rect2(rect.position, Vector2(rect.size.x, cut.position.y - rect.position.y)),
		Rect2(Vector2(rect.position.x, cut.end.y), Vector2(rect.size.x, rect.end.y - cut.end.y)),
		Rect2(Vector2(rect.position.x, cut.position.y), Vector2(cut.position.x - rect.position.x, cut.size.y)),
		Rect2(Vector2(cut.end.x, cut.position.y), Vector2(rect.end.x - cut.end.x, cut.size.y))]:
		if piece.size.x > 0.001 and piece.size.y > 0.001:
			pieces.append(piece)
	return pieces


static func _floor_footprints() -> Array[Rect2]:
	var footprints: Array[Rect2] = []
	for spec in BUILDINGS:
		var local_rects: Array[Rect2] = []
		match spec[1]:
			"Warehouse_Hangar.glb": local_rects = [Rect2(-24.18, -12.18, 48.36, 24.36)]
			"Apartment_Block.glb": local_rects = [Rect2(-24.16, -9.66, 48.32, 19.32)]
			"Civic_Post.glb": local_rects = [Rect2(-18.18, -12.18, 36.36, 15.36), Rect2(-12.18, 3.00, 24.36, 9.18)]
			"Checkpoint_Gatehouse.glb": local_rects = [Rect2(-10.18, -6.18, 20.36, 12.36)]
		var transform := Transform2D(deg_to_rad(-float(spec[4])), Vector2(spec[2], spec[3]))
		for rect in local_rects:
			footprints.append((transform * rect).grow(0.04))
	return footprints


static func _surface(parent: Node3D, scene_owner: Node, label: String, rects: Array, color: Color, y: float) -> void:
	var tool := SurfaceTool.new()
	tool.begin(Mesh.PRIMITIVE_TRIANGLES)
	var emitted := false
	var footprints := _floor_footprints()
	for rect in rects:
		var pieces: Array[Rect2] = [rect]
		for hole in footprints:
			var next: Array[Rect2] = []
			for piece in pieces:
				next.append_array(_subtract_rect(piece, hole))
			pieces = next
		for piece in pieces:
			var a := Vector3(piece.position.x, y, piece.position.y)
			var b := Vector3(piece.position.x, y, piece.end.y)
			var c := Vector3(piece.end.x, y, piece.end.y)
			var d := Vector3(piece.end.x, y, piece.position.y)
			# Godot front faces use clockwise winding when seen from above.
			for point in [a, c, b, a, d, c]:
				tool.set_normal(Vector3.UP)
				tool.add_vertex(point)
			emitted = true
	if not emitted:
		return
	var material := StandardMaterial3D.new()
	material.albedo_color = color
	material.roughness = 0.95
	var mesh := MeshInstance3D.new()
	# The existing collision owner deliberately ignores mesh names containing Decal.
	mesh.name = "SurfaceDecal_" + label
	mesh.mesh = tool.commit()
	mesh.material_override = material
	mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	parent.add_child(mesh)
	mesh.owner = scene_owner


static func _build_siteworks(root: Node3D, scene_owner: Node) -> void:
	var test := _subtract_rect(Rect2(0, 0, 10, 10), Rect2(3, 3, 4, 4))
	var area := 0.0
	for rect in test:
		assert(not rect.intersects(Rect2(3, 3, 4, 4)))
		area += rect.get_area()
	assert(is_equal_approx(area, 84.0))
	assert(_subtract_rect(Rect2(0, 0, 1, 1), Rect2(-1, -1, 3, 3)).is_empty())
	assert(_subtract_rect(Rect2(0, 0, 1, 1), Rect2(2, 2, 1, 1)).size() == 1)
	var site := Node3D.new()
	site.name = "Siteworks"
	root.add_child(site)
	site.owner = scene_owner
	var roads = [
		Rect2(-108, 32, 236, 16),
		Rect2(-36, -132, 14, 246),
		Rect2(114, -134, 14, 260),
		Rect2(-36, -48, 150, 12),
		Rect2(-108, -14, 72, 10),
		Rect2(-132, 60, 96, 10),
		Rect2(-132, -132, 96, 10),
		Rect2(-36, 102, 150, 12),
	]
	_surface(site, scene_owner, "ResidentialCourt", [Rect2(-90, -24, 54, 56)], Color(0.44, 0.45, 0.43), 2.008)
	_surface(site, scene_owner, "CivicForecourt", [Rect2(-4, -60, 42, 12), Rect2(10, -64, 8, 5)], Color(0.42, 0.43, 0.42), 2.008)
	_surface(site, scene_owner, "CargoAprons", [
		Rect2(-18, 48, 60, 54),
		Rect2(50, -36, 64, 68),
		Rect2(84, -114, 30, 22),
		Rect2(84, 78, 30, 22),
	], Color(0.30, 0.32, 0.33), 2.008)
	_surface(site, scene_owner, "Roads", roads, Color(0.16, 0.18, 0.19), 2.016)
	var markings: Array[Rect2] = []
	for x in range(-104, 124, 10):
		markings.append(Rect2(x, 39.85, 3.6, 0.25))
	for z in range(-126, 120, 10):
		markings.append(Rect2(-29.1, z, 0.25, 3.6))
		markings.append(Rect2(120.9, z, 0.25, 3.6))
	# Marked loading & courtyard bays outside doors and patrol paths
	for z in [60.0, 66.0, 72.0, 78.0, 84.0]:
		markings.append(Rect2(-17.0, z, 4.5, 0.14))
	for x in [-82.0, -74.0, -66.0, -58.0, -50.0]:
		markings.append(Rect2(x, -19.0, 0.14, 3.5))
	_surface(site, scene_owner, "Markings", markings, Color(0.74, 0.72, 0.59), 2.025)
	var kit := "res://Assets/Environment/ApartmentKit/"
	for lane in 2:
		var start_z := 72.0 if lane == 0 else -112.0
		var segs := 9 if lane == 0 else 10
		for i in segs:
			_spawn_asset(site, kit, "Wall_Solid.glb", Vector3(-110, 2, start_z + 2 + i * 4), 90, "ArrivalScreen_%d_%d" % [lane, i], scene_owner)
		for z in [start_z, start_z + segs * 4.0]:
			_spawn_asset(site, kit, "Corner_Post.glb", Vector3(-110, 2, z), 0, "ArrivalPost_%d_%d" % [lane, int(z)], scene_owner)
