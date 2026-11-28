class_name ItemIconService
extends Node
## Runtime Tarkov-style dynamic item icon studio & 2-tier cache (RAM + disk PNG).
## Lazily attached once under SceneTree root (no project.godot autoload required),
## automatically disabled in headless mode, and renders at most one queued icon
## at a time (2x supersampled 3D SubViewport + MSAA 4x + IconShadow composite).

signal icon_ready(icon_hash: String, texture: Texture2D)

const SERVICE_NODE_NAME: String = "_ItemIconService"
const DISK_CACHE_DIR: String = "user://icon_cache"
const COMPOSITE_SHADER_PATH: String = "res://Assets/Shaders/icon_shadow_composite.gdshader"

@export var enable_disk_cache: bool = true

var _ram_cache: Dictionary = {}        # icon_hash -> ImageTexture
var _pending_hashes: Dictionary = {}   # icon_hash -> true
var _queue: Array[Dictionary] = []
var _is_rendering: bool = false
var _studio_ready: bool = false

var _vp3d: SubViewport
var _pivot: Node3D
var _camera: Camera3D
var _vp2d: SubViewport
var _composite_rect: ColorRect
var _composite_mat: ShaderMaterial


static func get_for(requester: Node) -> ItemIconService:
	if requester == null or Engine.is_editor_hint():
		return null
	if DisplayServer.get_name() == "headless":
		return null
	var tree := requester.get_tree()
	if tree == null or tree.root == null:
		return null
	var existing := tree.root.get_node_or_null(SERVICE_NODE_NAME) as ItemIconService
	if existing != null:
		return existing
	var svc := ItemIconService.new()
	svc.name = SERVICE_NODE_NAME
	if tree.root.is_node_ready():
		tree.root.add_child(svc)
	else:
		tree.root.add_child.call_deferred(svc)
	return svc


static func get_fallback_texture(item: InventoryItemPD, variant: StringName = &"grid") -> Texture2D:
	if item == null:
		return null
	if variant == &"quickslot":
		var qs := item.get("quickslot_icon") as Texture2D
		if qs != null:
			return qs
	return item.icon


func _ready() -> void:
	_setup_studio()
	if not _queue.is_empty() and not _is_rendering:
		_process_next.call_deferred()


func _exit_tree() -> void:
	_queue.clear()
	_pending_hashes.clear()
	_ram_cache.clear()
	_is_rendering = false


## Returns {"texture": Texture2D, "hash": String, "pending": bool}.
## Static items return their authored icon immediately with pending = false.
## Dynamic items hit RAM cache -> disk PNG cache -> or enqueue an async 1-at-a-time render.
func request_icon(item: InventoryItemPD, variant: StringName = &"grid") -> Dictionary:
	var fallback := get_fallback_texture(item, variant)
	if item == null or not ItemIconVisualBuilder.supports_dynamic_icon(item):
		return {"texture": fallback, "hash": "", "pending": false}

	var target_size := ItemIconVisualBuilder.get_target_size(item, variant)
	var icon_hash := ItemIconVisualBuilder.compute_icon_hash(item, variant, target_size)

	if _ram_cache.has(icon_hash):
		return {"texture": _ram_cache[icon_hash] as Texture2D, "hash": icon_hash, "pending": false}

	if enable_disk_cache:
		var disk_tex := _load_from_disk_cache(icon_hash, target_size)
		if disk_tex != null:
			_ram_cache[icon_hash] = disk_tex
			return {"texture": disk_tex, "hash": icon_hash, "pending": false}

	if not _pending_hashes.has(icon_hash):
		_pending_hashes[icon_hash] = true
		var snapshot := InventorySlotPD.clone_item_for_snapshot(item)
		_queue.append({
			"hash": icon_hash,
			"item": snapshot if snapshot != null else item,
			"variant": variant,
			"size": target_size,
		})
		if _studio_ready and not _is_rendering:
			_process_next.call_deferred()

	return {"texture": fallback, "hash": icon_hash, "pending": true}


func clear_cache(clear_disk: bool = false) -> void:
	_ram_cache.clear()
	if not clear_disk:
		return
	var dir := DirAccess.open(DISK_CACHE_DIR)
	if dir == null:
		return
	dir.list_dir_begin()
	var fn := dir.get_next()
	while not fn.is_empty():
		if not dir.current_is_dir() and fn.ends_with(".png"):
			dir.remove(fn)
		fn = dir.get_next()
	dir.list_dir_end()


func _setup_studio() -> void:
	if _studio_ready:
		return

	# 1. 3D Supersample SubViewport (2x target size, MSAA 4x, isolated World3D)
	_vp3d = SubViewport.new()
	_vp3d.name = "IconStudio3D"
	_vp3d.transparent_bg = true
	_vp3d.own_world_3d = true
	_vp3d.world_3d = World3D.new()
	_vp3d.render_target_update_mode = SubViewport.UPDATE_DISABLED
	_vp3d.render_target_clear_mode = SubViewport.CLEAR_MODE_ALWAYS
	_vp3d.msaa_3d = Viewport.MSAA_4X
	_vp3d.size = Vector2i(256, 256)
	add_child(_vp3d)

	_pivot = Node3D.new()
	_pivot.name = "SubjectPivot"
	_vp3d.add_child(_pivot)

	_camera = Camera3D.new()
	_camera.projection = Camera3D.PROJECTION_ORTHOGONAL
	_vp3d.add_child(_camera)

	# Neutral studio softbox sky provides specular IBL for metallic=1.0 steel
	# while BG_COLOR(0,0,0,0) preserves pure transparent alpha.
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
	env.ambient_light_energy = 1.10
	_camera.environment = env

	# Tarkov-calibrated 3-point directional rig: Key (white), Fill (soft), Hair (cool blue rim)
	var key_light := DirectionalLight3D.new()
	key_light.name = "KeyLight"
	key_light.light_energy = 1.45
	key_light.light_color = Color(1.0, 1.0, 1.0)
	key_light.look_at_from_position(Vector3(3.0, 2.5, 1.5), Vector3.ZERO, Vector3.UP)
	_vp3d.add_child(key_light)

	var fill_light := DirectionalLight3D.new()
	fill_light.name = "FillLight"
	fill_light.light_energy = 0.65
	fill_light.light_color = Color(1.0, 1.0, 1.0)
	fill_light.look_at_from_position(Vector3(2.5, -1.6, -1.2), Vector3.ZERO, Vector3.UP)
	_vp3d.add_child(fill_light)

	var hair_light := DirectionalLight3D.new()
	hair_light.name = "HairLight"
	hair_light.light_energy = 1.25
	hair_light.light_color = Color(0.88, 0.94, 1.0)
	hair_light.look_at_from_position(Vector3(-2.0, 3.0, -2.5), Vector3.ZERO, Vector3.UP)
	_vp3d.add_child(hair_light)

	# 2. 2D IconShadow + 2x->1x Downscale Composite SubViewport
	_vp2d = SubViewport.new()
	_vp2d.name = "IconComposite2D"
	_vp2d.transparent_bg = true
	_vp2d.disable_3d = true
	_vp2d.render_target_update_mode = SubViewport.UPDATE_DISABLED
	_vp2d.render_target_clear_mode = SubViewport.CLEAR_MODE_ALWAYS
	_vp2d.size = Vector2i(128, 128)
	add_child(_vp2d)

	_composite_mat = ShaderMaterial.new()
	_composite_mat.shader = load(COMPOSITE_SHADER_PATH) as Shader
	_composite_mat.set_shader_parameter("source_tex", _vp3d.get_texture())

	_composite_rect = ColorRect.new()
	_composite_rect.set_anchors_preset(Control.PRESET_FULL_RECT)
	_composite_rect.color = Color.WHITE
	_composite_rect.material = _composite_mat
	_vp2d.add_child(_composite_rect)

	_studio_ready = true


func _process_next() -> void:
	if _is_rendering or not _studio_ready or not is_inside_tree():
		return
	if _queue.is_empty():
		return
	_is_rendering = true

	while not _queue.is_empty() and is_inside_tree():
		var job: Dictionary = _queue.pop_front()
		var icon_hash := String(job["hash"])
		var item := job["item"] as InventoryItemPD
		var variant := job["variant"] as StringName
		var target_size := job["size"] as Vector2i

		var tex := await _render_job(item, variant, target_size)
		_pending_hashes.erase(icon_hash)
		if tex != null:
			_ram_cache[icon_hash] = tex
			if enable_disk_cache:
				_save_to_disk_cache(icon_hash, tex.get_image())
			icon_ready.emit(icon_hash, tex)

	_is_rendering = false


func _render_job(item: InventoryItemPD, variant: StringName, target_size: Vector2i) -> ImageTexture:
	var subject := ItemIconVisualBuilder.build_preview_node(item)
	if subject == null:
		return null

	_lift_studio_dark_materials(subject)
	var render_size := target_size * 2
	_vp3d.size = render_size
	_vp2d.size = target_size
	_composite_rect.size = Vector2(target_size)
	_composite_mat.set_shader_parameter("source_tex", _vp3d.get_texture())
	_composite_mat.set_shader_parameter("source_size", Vector2(render_size))

	_pivot.position = Vector3.ZERO
	_pivot.rotation_degrees = Vector3.ZERO
	_pivot.add_child(subject)

	var framing := ItemIconVisualBuilder.get_framing(item, variant)
	_frame_subject(
		subject,
		framing["rot"] as Vector3,
		framing["cam_dir"] as Vector3,
		float(framing["bounds_scale"]),
		render_size
	)

	# Pass 1: 3D supersampled studio render (2 frames so viewport resize commits cleanly)
	_vp3d.render_target_update_mode = SubViewport.UPDATE_ONCE
	await RenderingServer.frame_post_draw
	if not is_inside_tree():
		if is_instance_valid(subject):
			subject.free()
		return null
	_vp3d.render_target_update_mode = SubViewport.UPDATE_ONCE
	await RenderingServer.frame_post_draw
	if not is_inside_tree():
		if is_instance_valid(subject):
			subject.free()
		return null

	# Pass 2: IconShadow + 2x->1x downscale composite
	_vp2d.render_target_update_mode = SubViewport.UPDATE_ONCE
	await RenderingServer.frame_post_draw
	if not is_inside_tree():
		if is_instance_valid(subject):
			subject.free()
		return null

	var img := _vp2d.get_texture().get_image()
	_pivot.remove_child(subject)
	subject.free()

	if img == null or img.is_empty():
		return null
	return ImageTexture.create_from_image(img)


func _frame_subject(subject: Node3D, rot_deg: Vector3, cam_dir: Vector3, bounds_scale: float, vp_size: Vector2i) -> void:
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

	# Tarkov CenterByBounds formula: orthoHeight = max(span_h, span_w / aspect) / boundsScale
	var cam_inv := _camera.transform.affine_inverse()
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
	var aspect := float(vp_size.x) / maxf(float(vp_size.y), 1.0)
	_camera.size = maxf(span_h, span_w / aspect) / maxf(bounds_scale, 0.1)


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
		var xf := _transform_relative_to_pivot(mi)
		var box := xf * mi.mesh.get_aabb()
		if first:
			total = box
			first = false
		else:
			total = total.merge(box)
	return total


func _transform_relative_to_pivot(node: Node3D) -> Transform3D:
	var xf := Transform3D.IDENTITY
	var cur: Node = node
	while cur != null and cur != _pivot and cur is Node3D:
		xf = (cur as Node3D).transform * xf
		cur = cur.get_parent()
	return xf


func _lift_studio_dark_materials(root_node: Node3D) -> void:
	## Studio-only readability lift (in-memory only, never written to source models)
	## so pitch-black (0,0,0) polymer and dark metallic=1.0 gunmetal read clearly
	## against #0e0e0e inventory slots.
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


func _cache_file_path(icon_hash: String) -> String:
	return "%s/%s.png" % [DISK_CACHE_DIR, icon_hash]


func _load_from_disk_cache(icon_hash: String, expected_size: Vector2i) -> ImageTexture:
	var path := _cache_file_path(icon_hash)
	if not FileAccess.file_exists(path):
		return null
	var img := Image.load_from_file(path)
	if img == null or img.is_empty():
		return null
	if img.get_width() != expected_size.x or img.get_height() != expected_size.y:
		return null
	return ImageTexture.create_from_image(img)


func _save_to_disk_cache(icon_hash: String, img: Image) -> void:
	if img == null or img.is_empty():
		return
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(DISK_CACHE_DIR))
	img.save_png(ProjectSettings.globalize_path(_cache_file_path(icon_hash)))
