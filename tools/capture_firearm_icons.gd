@tool
extends "res://Scripts/Tool/capture_icon.gd"
## Studio batch icon renderer built on top of Scripts/Tool/capture_icon.gd.
## Uses target_viewport, save_path, and _save_icon() with consistent 3-point studio
## lighting, transparent SubViewport background, and exact item_size aspect framing.

const SPECS: Array[Dictionary] = [
	# --- AS VAL (4x2 + quickslot + 20/30 mags) ---
	{
		"out": "res://Scene/Weapons/Firearms/AR/AS-VAL/val_icon.png",
		"src": "res://Scene/Weapons/Firearms/AR/AS-VAL/val_drop.tscn",
		"size": Vector2i(1024, 512),
		"rot": Vector3(0.0, 0.0, 0.0),
		"cam_dir": Vector3(1.0, 0.04, 0.06),
		"margin": 1.14,
	},
	{
		"out": "res://Scene/Weapons/Firearms/AR/AS-VAL/val_quick.png",
		"src": "res://Scene/Weapons/Firearms/AR/AS-VAL/val_drop.tscn",
		"size": Vector2i(512, 512),
		"rot": Vector3(42.0, 0.0, 0.0),
		"cam_dir": Vector3(1.0, 0.04, 0.06),
		"margin": 1.16,
	},
	{
		"out": "res://Scene/Weapons/Firearms/AR/AS-VAL/val_mag_20_icon.png",
		"src": "res://Scene/Weapons/Firearms/AR/AS-VAL/Models/ValMagazine20.glb",
		"size": Vector2i(512, 256),
		"rot": Vector3(-78.0, 0.0, 0.0),
		"cam_dir": Vector3(1.0, 0.14, 0.16),
		"margin": 1.24,
	},
	{
		"out": "res://Scene/Weapons/Firearms/AR/AS-VAL/val_mag_30_icon.png",
		"src": "res://Scene/Weapons/Firearms/AR/AS-VAL/Models/ValMagazine30.glb",
		"size": Vector2i(512, 256),
		"rot": Vector3(-78.0, 0.0, 0.0),
		"cam_dir": Vector3(1.0, 0.14, 0.16),
		"margin": 1.16,
	},
	# --- SKS (5x1 + quickslot + internal 10 + Tapco 20) ---
	{
		"out": "res://Scene/Weapons/Firearms/Carbines/SKS/sks_icon.png",
		"src": "res://Scene/Weapons/Firearms/Carbines/SKS/sks_drop.tscn",
		"size": Vector2i(1280, 256),
		"rot": Vector3(0.0, 0.0, 0.0),
		"cam_dir": Vector3(1.0, 0.04, 0.05),
		"margin": 1.14,
	},
	{
		"out": "res://Scene/Weapons/Firearms/Carbines/SKS/sks_quick.png",
		"src": "res://Scene/Weapons/Firearms/Carbines/SKS/sks_drop.tscn",
		"size": Vector2i(512, 512),
		"rot": Vector3(42.0, 0.0, 0.0),
		"cam_dir": Vector3(1.0, 0.04, 0.05),
		"margin": 1.16,
	},
	{
		"out": "res://Scene/Weapons/Firearms/Carbines/SKS/sks_internal_10_icon.png",
		"src": "res://Scene/Weapons/Firearms/Carbines/SKS/Models/SksInternalMag10.glb",
		"size": Vector2i(256, 256),
		"rot": Vector3(18.0, 0.0, 0.0),
		"cam_dir": Vector3(1.0, 0.28, 0.35),
		"margin": 1.24,
	},
	{
		"out": "res://Scene/Weapons/Firearms/Carbines/SKS/sks_mag_20_icon.png",
		"src": "res://Scene/Weapons/Firearms/Carbines/SKS/Models/SksMag20.glb",
		"size": Vector2i(512, 256),
		"rot": Vector3(-76.0, 0.0, 0.0),
		"cam_dir": Vector3(1.0, 0.14, 0.18),
		"margin": 1.18,
	},
	# --- MP-153 (5x1 + quickslot + 4-rnd/7-rnd tubes + Buckshot/Slug shells) ---
	{
		"out": "res://Scene/Weapons/Firearms/Shotgun/MP-153/mp153_icon.png",
		"src": "res://Scene/Weapons/Firearms/Shotgun/MP-153/mp153_drop.tscn",
		"size": Vector2i(1280, 256),
		"rot": Vector3(0.0, 0.0, 0.0),
		"cam_dir": Vector3(1.0, 0.04, 0.05),
		"margin": 1.12,
	},
	{
		"out": "res://Scene/Weapons/Firearms/Shotgun/MP-153/mp153_quick.png",
		"src": "res://Scene/Weapons/Firearms/Shotgun/MP-153/mp153_drop.tscn",
		"size": Vector2i(512, 512),
		"rot": Vector3(42.0, 0.0, 0.0),
		"cam_dir": Vector3(1.0, 0.04, 0.05),
		"margin": 1.15,
	},
	{
		"out": "res://Scene/Weapons/Firearms/Shotgun/MP-153/mp153_tube_4_icon.png",
		"src": "res://Scene/Weapons/Firearms/Shotgun/MP-153/Models/mp153_tube_4.glb",
		"size": Vector2i(256, 256),
		"rot": Vector3(40.0, 0.0, 0.0),
		"cam_dir": Vector3(1.0, 0.16, 0.20),
		"margin": 1.24,
	},
	{
		"out": "res://Scene/Weapons/Firearms/Shotgun/MP-153/mp153_tube_7_icon.png",
		"src": "res://Scene/Weapons/Firearms/Shotgun/MP-153/Models/mp153_tube_7.glb",
		"size": Vector2i(512, 256),
		"rot": Vector3(14.0, 0.0, 0.0),
		"cam_dir": Vector3(1.0, 0.14, 0.16),
		"margin": 1.08,
	},
	{
		"out": "res://Scene/Weapons/Firearms/Shotgun/MP-153/mp153_buckshot_icon.png",
		"src": "res://Scene/Weapons/Firearms/Shotgun/MP-153/Models/mp153_shell_12ga.glb",
		"size": Vector2i(256, 256),
		"rot": Vector3(135.0, 0.0, 0.0),
		"cam_dir": Vector3(1.0, 0.16, 0.20),
		"margin": 1.26,
	},
	{
		"out": "res://Scene/Weapons/Firearms/Shotgun/MP-153/mp153_slug_icon.png",
		"src": "res://Scene/Weapons/Firearms/Shotgun/MP-153/Models/mp153_shell_12ga.glb",
		"size": Vector2i(256, 256),
		"rot": Vector3(135.0, 0.0, 0.0),
		"cam_dir": Vector3(1.0, 0.16, 0.20),
		"margin": 1.26,
		"surface_color": {1: Color(0.16, 0.42, 0.22, 1.0)},
	},
	# --- MCX-SPEAR 6.8x51 (1x1 icon + quickslot + 20/30 mags + SLX + XPS2) ---
	{
		"out": "res://Scene/Weapons/Firearms/AR/MCX-SPEAR/spear_icon.png",
		"src": "res://Scene/Weapons/Firearms/AR/MCX-SPEAR/pickup_spear.tscn::Model",
		"size": Vector2i(512, 512),
		"rot": Vector3(42.0, 0.0, 0.0),
		"cam_dir": Vector3(1.0, 0.05, 0.06),
		"margin": 1.15,
	},
	{
		"out": "res://Scene/Weapons/Firearms/AR/MCX-SPEAR/spear_mag_20_icon.png",
		"src": "res://Scene/Weapons/Firearms/AR/MCX-SPEAR/Models/SpearMagazine.glb",
		"size": Vector2i(256, 256),
		"rot": Vector3(-32.0, 0.0, 0.0),
		"cam_dir": Vector3(1.0, 0.16, 0.22),
		"margin": 1.20,
	},
	{
		"out": "res://Scene/Weapons/Firearms/AR/MCX-SPEAR/spear_mag_30_icon.png",
		"src": "res://Scene/Weapons/Firearms/AR/MCX-SPEAR/Models/SpearMagazine.glb",
		"size": Vector2i(256, 256),
		"rot": Vector3(-36.0, 0.0, 0.0),
		"scale": Vector3(1.0, 1.32, 1.0),
		"cam_dir": Vector3(1.0, 0.16, 0.22),
		"margin": 1.14,
		"surface_color": {0: Color(0.32, 0.36, 0.42, 1.0)},
	},
	{
		"out": "res://Scene/Weapons/Firearms/AR/MCX-SPEAR/slx_icon.png",
		"src": "res://Scene/Weapons/Firearms/AR/MCX-SPEAR/Models/SLX.glb",
		"size": Vector2i(256, 256),
		"rot": Vector3(38.0, 0.0, 0.0),
		"cam_dir": Vector3(1.0, 0.18, 0.24),
		"margin": 1.18,
	},
	{
		"out": "res://Scene/Weapons/Firearms/AR/MCX-SPEAR/xps2_icon.png",
		"src": "res://Scene/Weapons/Firearms/AR/MCX-SPEAR/Models/XPS2.glb",
		"size": Vector2i(256, 256),
		"rot": Vector3(16.0, 0.0, 0.0),
		"cam_dir": Vector3(1.0, 0.24, 0.38),
		"margin": 1.22,
	},
]

var _camera: Camera3D
var _pivot: Node3D


func _ready() -> void:
	if Engine.is_editor_hint():
		super._ready()
		return

	_setup_studio()
	var results: Array[String] = []
	for spec: Dictionary in SPECS:
		var out_path := String(spec["out"])
		var vp_size := spec["size"] as Vector2i
		target_viewport.size = vp_size

		var subject := _instantiate_subject(String(spec["src"]))
		if subject == null:
			push_error("capture_firearm_icons: failed to load " + String(spec["src"]))
			continue

		if spec.has("scale"):
			subject.scale = spec["scale"] as Vector3
		if spec.has("surface_color"):
			_apply_surface_colors(subject, spec["surface_color"] as Dictionary)
		_lift_studio_dark_materials(subject)

		_pivot.rotation_degrees = Vector3.ZERO
		_pivot.position = Vector3.ZERO
		_pivot.add_child(subject)
		_frame_subject(subject, spec["rot"] as Vector3, spec["cam_dir"] as Vector3, float(spec["margin"]), vp_size)

		# Two frames so transform & viewport resize commit cleanly before capture_icon._save_icon()
		await get_tree().process_frame
		await get_tree().process_frame

		save_path = out_path
		await _save_icon()

		var img := target_viewport.get_texture().get_image()
		var opaque := 0
		var transparent := 0
		for y in img.get_height():
			for x in img.get_width():
				var a := img.get_pixel(x, y).a
				if a > 0.5:
					opaque += 1
				elif a < 0.05:
					transparent += 1
		results.append("%s (%dx%d) opaque=%d transparent=%d" % [
			out_path.get_file(), img.get_width(), img.get_height(), opaque, transparent
		])
		subject.free()

	print("ICON_CAPTURE_DONE count=%d" % results.size())
	for line in results:
		print("  ICON: " + line)
	get_tree().quit()


func _setup_studio() -> void:
	target_viewport = get_node_or_null("SubViewport") as SubViewport
	if target_viewport == null:
		target_viewport = SubViewport.new()
		target_viewport.name = "SubViewport"
		add_child(target_viewport)
	target_viewport.transparent_bg = true
	target_viewport.own_world_3d = true
	target_viewport.world_3d = World3D.new()
	target_viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	target_viewport.render_target_clear_mode = SubViewport.CLEAR_MODE_ALWAYS
	target_viewport.msaa_3d = Viewport.MSAA_4X

	_pivot = Node3D.new()
	_pivot.name = "SubjectPivot"
	target_viewport.add_child(_pivot)

	_camera = Camera3D.new()
	_camera.projection = Camera3D.PROJECTION_ORTHOGONAL
	target_viewport.add_child(_camera)

	var sky_mat := ProceduralSkyMaterial.new()
	sky_mat.sky_top_color = Color(0.84, 0.87, 0.92)
	sky_mat.sky_horizon_color = Color(0.72, 0.75, 0.80)
	sky_mat.ground_bottom_color = Color(0.36, 0.38, 0.42)
	sky_mat.ground_horizon_color = Color(0.60, 0.63, 0.68)
	var studio_sky := Sky.new()
	studio_sky.sky_material = sky_mat

	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0.0, 0.0, 0.0, 0.0)
	env.sky = studio_sky
	env.reflected_light_source = Environment.REFLECTION_SOURCE_SKY
	env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	env.ambient_light_sky_contribution = 1.0
	env.ambient_light_energy = 1.15
	_camera.environment = env

	# 3-point studio lighting balanced for both dark gunmetal and FDE tan surfaces
	var key := DirectionalLight3D.new()
	key.light_energy = 1.55
	key.look_at_from_position(Vector3(3.0, 2.5, 1.5), Vector3.ZERO, Vector3.UP)
	target_viewport.add_child(key)

	var rim := DirectionalLight3D.new()
	rim.light_energy = 1.35
	rim.light_color = Color(0.92, 0.96, 1.0)
	rim.look_at_from_position(Vector3(-2.0, 3.0, -2.5), Vector3.ZERO, Vector3.UP)
	target_viewport.add_child(rim)

	var fill := DirectionalLight3D.new()
	fill.light_energy = 0.85
	fill.look_at_from_position(Vector3(2.5, -1.6, -1.2), Vector3.ZERO, Vector3.UP)
	target_viewport.add_child(fill)


func _instantiate_subject(src: String) -> Node3D:
	if not src.contains("::"):
		var ps := load(src) as PackedScene
		return ps.instantiate() as Node3D if ps != null else null
	var bits := src.split("::")
	var ps := load(bits[0]) as PackedScene
	if ps == null:
		return null
	var host := ps.instantiate() as Node3D
	var sub := host.get_node_or_null(NodePath(bits[1])) as Node3D
	if sub == null:
		host.free()
		return null
	var clone := sub.duplicate() as Node3D
	clone.transform = Transform3D.IDENTITY
	host.free()
	return clone


func _apply_surface_colors(root_node: Node3D, surf_map: Dictionary) -> void:
	var mis := root_node.find_children("*", "MeshInstance3D", true, false)
	if root_node is MeshInstance3D:
		mis.append(root_node)
	for node in mis:
		var mi := node as MeshInstance3D
		if mi == null or mi.mesh == null:
			continue
		for si_key in surf_map:
			var si := int(si_key)
			if si < mi.mesh.get_surface_count():
				var base_mat := mi.mesh.surface_get_material(si)
				var mat: StandardMaterial3D
				if base_mat is StandardMaterial3D:
					mat = base_mat.duplicate() as StandardMaterial3D
				else:
					mat = StandardMaterial3D.new()
				mat.albedo_color = surf_map[si_key] as Color
				mi.set_surface_override_material(si, mat)


func _lift_studio_dark_materials(root_node: Node3D) -> void:
	## Studio-only readability lift (in-memory only, never saved to source models)
	## so pitch-black (0,0,0) polymer and dark metallic=1.0 gunmetal read crisply
	## on dark #0e0e0e inventory slots just like AK47.png.
	var mis := root_node.find_children("*", "MeshInstance3D", true, false)
	if root_node is MeshInstance3D:
		mis.append(root_node)
	for node in mis:
		var mi := node as MeshInstance3D
		if mi == null or mi.mesh == null:
			continue
		for si in mi.mesh.get_surface_count():
			var base_mat := mi.get_active_material(si)
			if not (base_mat is StandardMaterial3D):
				continue
			var sm := base_mat as StandardMaterial3D
			if sm.albedo_texture != null or sm.transparency != BaseMaterial3D.TRANSPARENCY_DISABLED:
				continue
			var c := sm.albedo_color
			if c.s >= 0.15 or c.v >= 0.28:
				continue
			var mat := sm.duplicate() as StandardMaterial3D
			if sm.metallic >= 0.75:
				mat.albedo_color = Color(maxf(c.r, 0.34), maxf(c.g, 0.36), maxf(c.b, 0.39), c.a)
				mat.metallic = 0.65
				mat.roughness = clampf(sm.roughness, 0.34, 0.50)
			else:
				mat.albedo_color = Color(maxf(c.r, 0.14), maxf(c.g, 0.145), maxf(c.b, 0.155), c.a)
				mat.roughness = minf(sm.roughness, 0.56)
			mi.set_surface_override_material(si, mat)


func _frame_subject(subject: Node3D, rot_deg: Vector3, cam_dir: Vector3, margin: float, vp_size: Vector2i) -> void:
	subject.position = Vector3.ZERO
	subject.rotation_degrees = rot_deg
	var raw_aabb := _compute_world_aabb(subject)
	if raw_aabb.size == Vector3.ZERO:
		return
	subject.position = -raw_aabb.get_center()

	var centered_aabb := _compute_world_aabb(subject)
	var radius := maxf(centered_aabb.size.length() * 0.5, 0.005)
	var dir := cam_dir.normalized()
	_camera.look_at_from_position(dir * radius * 5.0, Vector3.ZERO, Vector3.UP)
	_camera.near = 0.001
	_camera.far = radius * 25.0

	var cam_inv := _camera.global_transform.affine_inverse()
	var min_x := INF
	var max_x := -INF
	var min_y := INF
	var max_y := -INF
	for i in 8:
		var corner := centered_aabb.get_endpoint(i)
		var local_c := cam_inv * corner
		min_x = minf(min_x, local_c.x)
		max_x = maxf(max_x, local_c.x)
		min_y = minf(min_y, local_c.y)
		max_y = maxf(max_y, local_c.y)

	var span_w := maxf(max_x - min_x, 0.001)
	var span_h := maxf(max_y - min_y, 0.001)
	var aspect := float(vp_size.x) / float(vp_size.y)
	_camera.size = maxf(span_h, span_w / aspect) * margin


func _compute_world_aabb(root_node: Node3D) -> AABB:
	var mis := root_node.find_children("*", "MeshInstance3D", true, false)
	if root_node is MeshInstance3D:
		mis.append(root_node)
	var total := AABB()
	var first := true
	for node in mis:
		var mi := node as MeshInstance3D
		if mi == null or mi.mesh == null or not mi.visible:
			continue
		var xf := mi.global_transform
		var box := xf * mi.mesh.get_aabb()
		if first:
			total = box
			first = false
		else:
			total = total.merge(box)
	return total
