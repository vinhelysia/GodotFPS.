class_name ItemIconVisualBuilder
extends RefCounted
## Tarkov-style dynamic icon eligibility, configuration hash, clean 3D assembly
## (world_model + Optic_Mount / Bullet_Point / Magazine_Mount + empty-mag state),
## and orthographic PreviewPivot framing parameters.

const PIPELINE_VERSION: String = "eft_icon_v1"
const GRID_PIXELS_PER_CELL: int = 128
const QUICKSLOT_PIXEL_SIZE: int = 256
const DEFAULT_BOUNDS_SCALE: float = 0.88

const STANDARD_SOCKETS: Array[String] = ["Optic_Mount", "Magazine_Mount"]
const MAGAZINE_SOCKETS: Array[String] = ["Magazine_Mount", "Magazine20_Mount"]

static var _world_model_socket_cache: Dictionary = {}


static func supports_dynamic_icon(item: InventoryItemPD) -> bool:
	if item == null:
		return false
	if item is WieldableItemPD:
		var weapon := item as WieldableItemPD
		if weapon.world_model == null:
			return false
		return _world_model_has_sockets(weapon.world_model)
	if item is AttachmentItemPD:
		var att := item as AttachmentItemPD
		if att.attachment_slot != AttachmentItemPD.AttachmentSlot.MAGAZINE:
			return false
		var tmpl := resolve_attachment_template(att)
		if tmpl == null or tmpl.preview_scene == null:
			return false
		return tmpl.empty_preview_scene != null or not tmpl.empty_cartridge_surfaces.is_empty()
	return false


static func get_target_size(item: InventoryItemPD, variant: StringName) -> Vector2i:
	if variant == &"quickslot":
		return Vector2i(QUICKSLOT_PIXEL_SIZE, QUICKSLOT_PIXEL_SIZE)
	var cells := Vector2i(maxi(int(item.item_size.x), 1), maxi(int(item.item_size.y), 1))
	return Vector2i(cells.x * GRID_PIXELS_PER_CELL, cells.y * GRID_PIXELS_PER_CELL)


static func is_magazine_empty(item: InventoryItemPD) -> bool:
	if item is WieldableItemPD:
		var weapon := item as WieldableItemPD
		var mag := weapon.get_magazine()
		if mag == null:
			return false
		if weapon.has_firearm_mechanical_state():
			var state := weapon.get_firearm_mechanical_state()
			return int(state.get("magazine_rounds", 0)) <= 0
		return int(weapon.charge_current) <= 0
	if item is AttachmentItemPD:
		var att := item as AttachmentItemPD
		return att.loaded_rounds == 0
	return false


static func compute_icon_hash(item: InventoryItemPD, variant: StringName, target_size: Vector2i) -> String:
	var tokens: PackedStringArray = [
		PIPELINE_VERSION,
		String(variant),
		"%dx%d" % [target_size.x, target_size.y],
	]
	if item is WieldableItemPD:
		var weapon := item as WieldableItemPD
		tokens.append("W:" + (weapon.world_model.resource_path if weapon.world_model != null else weapon.name))
		tokens.append("N:" + weapon.name)
		var att_keys: Array = weapon.attachments.keys()
		att_keys.sort()
		for slot_key in att_keys:
			var att := weapon.get_attachment_item(int(slot_key))
			if att != null:
				tokens.append("S%d=%s" % [int(slot_key), _attachment_tree_signature(att, 0)])
		var mag := weapon.get_magazine()
		if mag == null:
			tokens.append("MAG=none")
		else:
			tokens.append("MAG=%s:%s" % [
				_attachment_tree_signature(mag, 0),
				"empty" if is_magazine_empty(weapon) else "loaded"
			])
	elif item is AttachmentItemPD:
		var att := item as AttachmentItemPD
		tokens.append("A:" + _attachment_tree_signature(att, 0))
		tokens.append("STATE=" + ("empty" if is_magazine_empty(att) else "loaded"))
	else:
		tokens.append("I:" + item.resource_path + ":" + item.name)
	return "|".join(tokens).sha256_text().left(16)


static func build_preview_node(item: InventoryItemPD) -> Node3D:
	if item is WieldableItemPD:
		return _build_weapon_preview(item as WieldableItemPD)
	if item is AttachmentItemPD:
		return _build_magazine_preview(item as AttachmentItemPD, is_magazine_empty(item))
	return null


static func get_framing(item: InventoryItemPD, variant: StringName) -> Dictionary:
	if item is WieldableItemPD:
		var is_square := int(item.item_size.x) == 1 and int(item.item_size.y) == 1
		if variant == &"quickslot" or is_square:
			return {
				"rot": Vector3(42.0, 0.0, 0.0),
				"cam_dir": Vector3(1.0, 0.05, 0.06),
				"bounds_scale": 0.87,
			}
		return {
			"rot": Vector3(0.0, 0.0, 0.0),
			"cam_dir": Vector3(1.0, 0.04, 0.05),
			"bounds_scale": DEFAULT_BOUNDS_SCALE,
		}
	if item is AttachmentItemPD:
		var is_wide := int(item.item_size.x) > int(item.item_size.y)
		if variant == &"quickslot" or not is_wide:
			return {
				"rot": Vector3(-34.0, 0.0, 0.0),
				"cam_dir": Vector3(1.0, 0.16, 0.22),
				"bounds_scale": 0.85,
			}
		return {
			"rot": Vector3(-78.0, 0.0, 0.0),
			"cam_dir": Vector3(1.0, 0.14, 0.18),
			"bounds_scale": 0.85,
		}
	return {
		"rot": Vector3.ZERO,
		"cam_dir": Vector3(1.0, 0.10, 0.12),
		"bounds_scale": DEFAULT_BOUNDS_SCALE,
	}


static func resolve_attachment_template(att: AttachmentItemPD) -> AttachmentItemPD:
	if att == null:
		return null
	if att.preview_scene != null:
		return att
	var src_path := att.get_source_path()
	if not src_path.is_empty() and ResourceLoader.exists(src_path):
		var loaded := load(src_path) as AttachmentItemPD
		if loaded != null and loaded.preview_scene != null:
			return loaded
	# Fallback for inline scene copies whose origin_path was left blank.
	var by_name := _known_template_path_for_name(att.name)
	if not by_name.is_empty() and ResourceLoader.exists(by_name):
		var loaded_by_name := load(by_name) as AttachmentItemPD
		if loaded_by_name != null:
			return loaded_by_name
	return att


static func _known_template_path_for_name(item_name: String) -> String:
	match item_name:
		"AS VAL 20-round magazine":
			return "res://Scene/Weapons/Firearms/AR/AS-VAL/val_mag_20.tres"
		"AS VAL 30-round magazine":
			return "res://Scene/Weapons/Firearms/AR/AS-VAL/val_mag_30.tres"
		"SKS Internal 10-round Magazine":
			return "res://Scene/Weapons/Firearms/Carbines/SKS/sks_internal_10.tres"
		"SKS Tapco 20-round Magazine":
			return "res://Scene/Weapons/Firearms/Carbines/SKS/sks_mag_20.tres"
		"MP-153 4-rnd Tube":
			return "res://Scene/Weapons/Firearms/Shotgun/MP-153/mp153_tube_4.tres"
		"MP-153 7-rnd Tube Extension":
			return "res://Scene/Weapons/Firearms/Shotgun/MP-153/mp153_tube_7.tres"
		"SPEAR 20-round magazine":
			return "res://Scene/Weapons/Firearms/AR/MCX-SPEAR/spear_mag_20.tres"
		"SPEAR 30-round magazine":
			return "res://Scene/Weapons/Firearms/AR/MCX-SPEAR/spear_mag_30.tres"
	return ""


static func _world_model_has_sockets(scene: PackedScene) -> bool:
	var path := scene.resource_path
	if not path.is_empty() and _world_model_socket_cache.has(path):
		return bool(_world_model_socket_cache[path])
	var has_socket := false
	var state := scene.get_state()
	for i in state.get_node_count():
		var node_name := String(state.get_node_name(i))
		if node_name in STANDARD_SOCKETS:
			has_socket = true
			break
	if not path.is_empty():
		_world_model_socket_cache[path] = has_socket
	return has_socket


static func _attachment_tree_signature(att: AttachmentItemPD, depth: int) -> String:
	if att == null or depth > 4:
		return ""
	var base := att.get_source_path()
	if base.is_empty():
		base = att.name
	if att.child_parts.is_empty():
		return base
	var child_keys: Array = att.child_parts.keys()
	child_keys.sort()
	var parts: PackedStringArray = [base]
	for ck in child_keys:
		var child := att.child_parts[ck] as AttachmentItemPD
		if child != null:
			parts.append("%s=%s" % [String(ck), _attachment_tree_signature(child, depth + 1)])
	return "(" + ",".join(parts) + ")"


static func _build_weapon_preview(weapon: WieldableItemPD) -> Node3D:
	if weapon.world_model == null:
		return null
	var root := weapon.world_model.instantiate() as Node3D
	if root == null:
		return null

	# 1. Clear built-in default magazine visuals on standardized magazine mounts
	#    so detaching a magazine truly leaves the magwell empty.
	for mount_name in MAGAZINE_SOCKETS:
		var m := root.find_child(mount_name, true, false) as Node3D
		if m != null:
			_clear_children_immediate(m)

	# 2. Mount OPTIC and MUZZLE attachments on Optic_Mount / Bullet_Point.
	var optic_mount := root.find_child("Optic_Mount", true, false) as Node3D
	var muzzle_mount := root.find_child("Bullet_Point", true, false) as Node3D
	for att in weapon.get_attached_items():
		if att == null:
			continue
		if att.attachment_slot == AttachmentItemPD.AttachmentSlot.OPTIC and att.mount_scene != null and optic_mount != null:
			var optic_node := att.mount_scene.instantiate() as Node3D
			if optic_node != null:
				_strip_non_visual_nodes(optic_node)
				optic_mount.add_child(optic_node)
				optic_node.transform = Transform3D.IDENTITY
		elif att.attachment_slot == AttachmentItemPD.AttachmentSlot.MUZZLE and att.mount_scene != null and muzzle_mount != null:
			var muzzle_node := att.mount_scene.instantiate() as Node3D
			if muzzle_node != null:
				_strip_non_visual_nodes(muzzle_node)
				muzzle_mount.add_child(muzzle_node)
				muzzle_node.transform = Transform3D.IDENTITY

	# 3. Mount active magazine visual (respecting empty vs loaded cartridge state).
	var mag := weapon.get_magazine()
	if mag != null:
		var tmpl := resolve_attachment_template(mag)
		var target_mount_name := String(tmpl.preview_mount_name) if (tmpl != null and not tmpl.preview_mount_name.is_empty()) else "Magazine_Mount"
		var target_mount := root.find_child(target_mount_name, true, false) as Node3D
		if target_mount == null:
			target_mount = root.find_child("Magazine_Mount", true, false) as Node3D
		if target_mount != null:
			var mag_node := _build_magazine_preview(mag, is_magazine_empty(weapon))
			if mag_node != null:
				target_mount.add_child(mag_node)
				mag_node.position = Vector3.ZERO
				mag_node.rotation = Vector3.ZERO

	_strip_non_visual_nodes(root)
	return root


static func _build_magazine_preview(mag: AttachmentItemPD, is_empty: bool) -> Node3D:
	var tmpl := resolve_attachment_template(mag)
	if tmpl == null:
		return null
	var use_dedicated_empty := is_empty and tmpl.empty_preview_scene != null
	var scene := tmpl.empty_preview_scene if use_dedicated_empty else tmpl.preview_scene
	if scene == null:
		return null
	var node := scene.instantiate() as Node3D
	if node == null:
		return null
	if tmpl.preview_scale != Vector3.ONE:
		node.scale = tmpl.preview_scale
	if tmpl.preview_tint_surface >= 0:
		_apply_surface_tint(node, tmpl.preview_tint_surface, tmpl.preview_tint_color)
	if is_empty and not use_dedicated_empty and not tmpl.empty_cartridge_surfaces.is_empty():
		_hide_surfaces(node, tmpl.empty_cartridge_surfaces)
	_strip_non_visual_nodes(node)
	return node


static func _clear_children_immediate(parent: Node) -> void:
	for child in parent.get_children():
		parent.remove_child(child)
		child.free()


static func _strip_non_visual_nodes(root_node: Node) -> void:
	var to_remove: Array[Node] = []
	for child in root_node.find_children("*", "", true, false):
		if child is Camera3D or child is SubViewport or child is AudioStreamPlayer3D \
				or child is CollisionShape3D or child is Light3D:
			to_remove.append(child)
	for node in to_remove:
		if is_instance_valid(node) and node.get_parent() != null:
			node.get_parent().remove_child(node)
			node.free()


static func _apply_surface_tint(root_node: Node3D, surface_idx: int, color: Color) -> void:
	var mis := root_node.find_children("*", "MeshInstance3D", true, false)
	if root_node is MeshInstance3D:
		mis.append(root_node)
	for node in mis:
		var mi := node as MeshInstance3D
		if mi == null or mi.mesh == null or surface_idx >= mi.mesh.get_surface_count():
			continue
		var base_mat := mi.get_active_material(surface_idx)
		var mat := base_mat.duplicate() as StandardMaterial3D if base_mat is StandardMaterial3D else StandardMaterial3D.new()
		mat.albedo_color = color
		mi.set_surface_override_material(surface_idx, mat)


static func _hide_surfaces(root_node: Node3D, surfaces: PackedInt32Array) -> void:
	var discard_mat := _get_discard_material()
	var mis := root_node.find_children("*", "MeshInstance3D", true, false)
	if root_node is MeshInstance3D:
		mis.append(root_node)
	for node in mis:
		var mi := node as MeshInstance3D
		if mi == null or mi.mesh == null:
			continue
		var surf_count := mi.mesh.get_surface_count()
		for si in surfaces:
			if si >= 0 and si < surf_count:
				mi.set_surface_override_material(si, discard_mat)


static func _get_discard_material() -> ShaderMaterial:
	var sh := Shader.new()
	sh.code = "shader_type spatial;\nvoid fragment() { discard; }\n"
	var mat := ShaderMaterial.new()
	mat.shader = sh
	return mat
