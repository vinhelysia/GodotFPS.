extends Node
## Automated verification suite for Option B (Hybrid Tarkov-style dynamic item icons).
## Runs hash/eligibility/assembly checks in both headless & windowed modes, plus
## real Vulkan 2x-SSAA + IconShadow rendering, pixel-diff, and RAM/disk cache checks
## when a rendering device is available.

var _checks: int = 0
var _failures: Array[String] = []
var _is_headless: bool = false


func _ready() -> void:
	_is_headless = DisplayServer.get_name() == "headless"
	_run.call_deferred()


func _check(cond: bool, msg: String) -> bool:
	_checks += 1
	if not cond:
		_failures.append(msg)
		push_error("dynamic_icon_check FAIL: " + msg)
	return cond


func _run() -> void:
	_check_eligibility_and_hashes()
	_check_preview_assembly()
	if not _is_headless:
		await _check_live_gpu_rendering_and_cache()
	var result := {
		"checks": _checks,
		"passed": _failures.is_empty(),
		"failures": _failures,
		"headless": _is_headless,
	}
	print("Dynamic icon check: " + ("PASS " if _failures.is_empty() else "FAIL ") + JSON.stringify(result))
	if _is_headless:
		get_tree().quit(0 if _failures.is_empty() else 1)


func _load_weapon(path: String) -> WieldableItemPD:
	var src := load(path) as WieldableItemPD
	return InventorySlotPD.clone_wieldable_item(src)


func _load_att(path: String) -> AttachmentItemPD:
	var src := load(path) as AttachmentItemPD
	return src.duplicate_instance()


func _set_weapon_mag_rounds(weapon: WieldableItemPD, mag_rounds: int, chamber_rounds: int = 0) -> void:
	var state := weapon.get_firearm_mechanical_state()
	state["version"] = FirearmMechanicalState.SAVE_VERSION
	state["magazine_rounds"] = mag_rounds
	state["chamber_rounds"] = chamber_rounds
	weapon.set_firearm_mechanical_state(state)
	weapon.charge_current = float(mag_rounds + chamber_rounds)


func _check_eligibility_and_hashes() -> void:
	# 1. Static items stay static (zero runtime GPU overhead)
	var sp5 := load("res://Scene/Weapons/Firearms/AR/AS-VAL/val_9x39_sp5_ammo.tres") as InventoryItemPD
	var slx := load("res://Scene/Weapons/Firearms/AR/MCX-SPEAR/slx.tres") as InventoryItemPD
	var ak47 := load("res://Scene/Weapons/Firearms/AR/AK47/Ak-47_Wieldable.tres") as InventoryItemPD
	_check(not ItemIconVisualBuilder.supports_dynamic_icon(sp5), "Static ammo does not use dynamic icon")
	_check(not ItemIconVisualBuilder.supports_dynamic_icon(slx), "Static suppressor does not use dynamic icon")
	_check(not ItemIconVisualBuilder.supports_dynamic_icon(ak47), "Non-opted-in AK47 stays static")

	# 2. All 4 target firearms support dynamic icons
	var val_w := _load_weapon("res://Scene/Weapons/Firearms/AR/AS-VAL/val_item.tres")
	var sks_w := _load_weapon("res://Scene/Weapons/Firearms/Carbines/SKS/sks_item.tres")
	var mp_w := _load_weapon("res://Scene/Weapons/Firearms/Shotgun/MP-153/mp153_item.tres")
	var sp_w := _load_weapon("res://Scene/Weapons/Firearms/AR/MCX-SPEAR/spear_item.tres")
	_check(ItemIconVisualBuilder.supports_dynamic_icon(val_w), "AS VAL supports dynamic icon")
	_check(ItemIconVisualBuilder.supports_dynamic_icon(sks_w), "SKS supports dynamic icon")
	_check(ItemIconVisualBuilder.supports_dynamic_icon(mp_w), "MP-153 supports dynamic icon")
	_check(ItemIconVisualBuilder.supports_dynamic_icon(sp_w), "MCX-SPEAR supports dynamic icon")

	# 3. Exact target sizes
	_check(ItemIconVisualBuilder.get_target_size(val_w, &"grid") == Vector2i(512, 256), "AS VAL grid target is 512x256")
	_check(ItemIconVisualBuilder.get_target_size(val_w, &"quickslot") == Vector2i(256, 256), "AS VAL quickslot target is 256x256")
	_check(ItemIconVisualBuilder.get_target_size(sks_w, &"grid") == Vector2i(640, 128), "SKS grid target is 640x128")
	_check(ItemIconVisualBuilder.get_target_size(mp_w, &"grid") == Vector2i(640, 128), "MP-153 grid target is 640x128")
	_check(ItemIconVisualBuilder.get_target_size(sp_w, &"grid") == Vector2i(128, 128), "SPEAR 1x1 grid target is 128x128")

	# 4. AS VAL hash sensitivity: 20 loaded, 20 empty, 30 loaded, 30 empty, no mag
	var val_hashes := {}
	_set_weapon_mag_rounds(val_w, 20, 1)
	val_hashes["20_loaded"] = ItemIconVisualBuilder.compute_icon_hash(val_w, &"grid", Vector2i(512, 256))
	val_hashes["20_quick"] = ItemIconVisualBuilder.compute_icon_hash(val_w, &"quickslot", Vector2i(256, 256))
	_set_weapon_mag_rounds(val_w, 0, 1)
	val_hashes["20_empty"] = ItemIconVisualBuilder.compute_icon_hash(val_w, &"grid", Vector2i(512, 256))
	val_w.try_attach(_load_att("res://Scene/Weapons/Firearms/AR/AS-VAL/val_mag_30.tres"))
	_set_weapon_mag_rounds(val_w, 30, 1)
	val_hashes["30_loaded"] = ItemIconVisualBuilder.compute_icon_hash(val_w, &"grid", Vector2i(512, 256))
	_set_weapon_mag_rounds(val_w, 0, 0)
	val_hashes["30_empty"] = ItemIconVisualBuilder.compute_icon_hash(val_w, &"grid", Vector2i(512, 256))
	val_w.detach(AttachmentItemPD.AttachmentSlot.MAGAZINE)
	val_hashes["no_mag"] = ItemIconVisualBuilder.compute_icon_hash(val_w, &"grid", Vector2i(512, 256))
	_check(_all_unique(val_hashes.values()), "AS VAL produces 6 distinct hashes across mag/empty/quickslot states")

	# 5. SKS hash sensitivity: Internal 10, Tapco 20 loaded, Tapco 20 empty, no mag
	var sks_hashes := {}
	_set_weapon_mag_rounds(sks_w, 10, 1)
	sks_hashes["int10"] = ItemIconVisualBuilder.compute_icon_hash(sks_w, &"grid", Vector2i(640, 128))
	sks_w.try_attach(_load_att("res://Scene/Weapons/Firearms/Carbines/SKS/sks_mag_20.tres"))
	_set_weapon_mag_rounds(sks_w, 20, 1)
	sks_hashes["tapco_loaded"] = ItemIconVisualBuilder.compute_icon_hash(sks_w, &"grid", Vector2i(640, 128))
	_set_weapon_mag_rounds(sks_w, 0, 0)
	sks_hashes["tapco_empty"] = ItemIconVisualBuilder.compute_icon_hash(sks_w, &"grid", Vector2i(640, 128))
	sks_w.detach(AttachmentItemPD.AttachmentSlot.MAGAZINE)
	sks_hashes["no_mag"] = ItemIconVisualBuilder.compute_icon_hash(sks_w, &"grid", Vector2i(640, 128))
	_check(_all_unique(sks_hashes.values()), "SKS produces 4 distinct hashes across Internal10/Tapco20/empty/no_mag")

	# 6. MP-153 hash sensitivity: Tube 4, Tube 7, no tube
	var mp_hashes := {}
	mp_hashes["tube4"] = ItemIconVisualBuilder.compute_icon_hash(mp_w, &"grid", Vector2i(640, 128))
	mp_w.try_attach(_load_att("res://Scene/Weapons/Firearms/Shotgun/MP-153/mp153_tube_7.tres"))
	mp_hashes["tube7"] = ItemIconVisualBuilder.compute_icon_hash(mp_w, &"grid", Vector2i(640, 128))
	mp_w.detach(AttachmentItemPD.AttachmentSlot.MAGAZINE)
	mp_hashes["no_tube"] = ItemIconVisualBuilder.compute_icon_hash(mp_w, &"grid", Vector2i(640, 128))
	_check(_all_unique(mp_hashes.values()), "MP-153 produces 3 distinct hashes across Tube4/Tube7/no_tube")

	# 7. MCX-SPEAR hash sensitivity: default(XPS2+20), +SLX, -XPS2, 30-rd, empty 20-rd, no mag
	var sp_hashes := {}
	_set_weapon_mag_rounds(sp_w, 20, 1)
	sp_hashes["default"] = ItemIconVisualBuilder.compute_icon_hash(sp_w, &"grid", Vector2i(128, 128))
	sp_w.try_attach(_load_att("res://Scene/Weapons/Firearms/AR/MCX-SPEAR/slx.tres"))
	sp_hashes["plus_slx"] = ItemIconVisualBuilder.compute_icon_hash(sp_w, &"grid", Vector2i(128, 128))
	sp_w.detach(AttachmentItemPD.AttachmentSlot.OPTIC)
	sp_hashes["no_optic_slx"] = ItemIconVisualBuilder.compute_icon_hash(sp_w, &"grid", Vector2i(128, 128))
	sp_w.try_attach(_load_att("res://Scene/Weapons/Firearms/AR/MCX-SPEAR/spear_mag_30.tres"))
	_set_weapon_mag_rounds(sp_w, 30, 1)
	sp_hashes["mag30"] = ItemIconVisualBuilder.compute_icon_hash(sp_w, &"grid", Vector2i(128, 128))
	_set_weapon_mag_rounds(sp_w, 0, 0)
	sp_hashes["mag30_empty"] = ItemIconVisualBuilder.compute_icon_hash(sp_w, &"grid", Vector2i(128, 128))
	sp_w.detach(AttachmentItemPD.AttachmentSlot.MAGAZINE)
	sp_hashes["no_mag"] = ItemIconVisualBuilder.compute_icon_hash(sp_w, &"grid", Vector2i(128, 128))
	_check(_all_unique(sp_hashes.values()), "MCX-SPEAR produces 6 distinct hashes across optic/muzzle/mag/empty states")

	# 8. Detached magazines toggle loaded vs empty
	for mp in [
		"res://Scene/Weapons/Firearms/AR/AS-VAL/val_mag_20.tres",
		"res://Scene/Weapons/Firearms/AR/AS-VAL/val_mag_30.tres",
		"res://Scene/Weapons/Firearms/Carbines/SKS/sks_mag_20.tres",
		"res://Scene/Weapons/Firearms/AR/MCX-SPEAR/spear_mag_20.tres",
		"res://Scene/Weapons/Firearms/AR/MCX-SPEAR/spear_mag_30.tres",
	]:
		var m := _load_att(mp)
		_check(ItemIconVisualBuilder.supports_dynamic_icon(m), mp.get_file() + " supports dynamic empty/loaded icon")
		m.loaded_rounds = 10
		var sz := ItemIconVisualBuilder.get_target_size(m, &"grid")
		var h_loaded := ItemIconVisualBuilder.compute_icon_hash(m, &"grid", sz)
		m.loaded_rounds = 0
		var h_empty := ItemIconVisualBuilder.compute_icon_hash(m, &"grid", sz)
		_check(h_loaded != h_empty, mp.get_file() + " hash changes between loaded and empty")


func _check_preview_assembly() -> void:
	# Verify SPEAR preview mounts XPS2 on Optic_Mount, SLX on Bullet_Point, and removes mag when detached
	var sp := _load_weapon("res://Scene/Weapons/Firearms/AR/MCX-SPEAR/spear_item.tres")
	sp.try_attach(_load_att("res://Scene/Weapons/Firearms/AR/MCX-SPEAR/slx.tres"))
	var node := ItemIconVisualBuilder.build_preview_node(sp)
	_check(node != null, "SPEAR preview node builds")
	if node != null:
		var om := node.find_child("Optic_Mount", true, false)
		var bm := node.find_child("Bullet_Point", true, false)
		var mm := node.find_child("Magazine_Mount", true, false)
		_check(om != null and om.get_child_count() == 1, "SPEAR Optic_Mount receives XPS2 visual")
		_check(bm != null and bm.get_child_count() == 1, "SPEAR Bullet_Point receives SLX visual")
		_check(mm != null and mm.get_child_count() == 1, "SPEAR Magazine_Mount receives magazine visual")
		_check(node.find_children("*", "Camera3D", true, false).is_empty(), "Preview strips Camera3D nodes")
		node.free()

	# Detached mag -> empty Magazine_Mount
	sp.detach(AttachmentItemPD.AttachmentSlot.MAGAZINE)
	var node_nomag := ItemIconVisualBuilder.build_preview_node(sp)
	if node_nomag != null:
		var mm2 := node_nomag.find_child("Magazine_Mount", true, false)
		_check(mm2 != null and mm2.get_child_count() == 0, "SPEAR without magazine leaves Magazine_Mount empty")
		node_nomag.free()

	# SKS Tapco 20 mounts on Magazine20_Mount and clears InternalMag10 from Magazine_Mount
	var sks := _load_weapon("res://Scene/Weapons/Firearms/Carbines/SKS/sks_item.tres")
	sks.try_attach(_load_att("res://Scene/Weapons/Firearms/Carbines/SKS/sks_mag_20.tres"))
	var sks_node := ItemIconVisualBuilder.build_preview_node(sks)
	if sks_node != null:
		var m10 := sks_node.find_child("Magazine_Mount", true, false)
		var m20 := sks_node.find_child("Magazine20_Mount", true, false)
		_check(m10 != null and m10.get_child_count() == 0, "SKS Tapco 20 clears InternalMag10")
		_check(m20 != null and m20.get_child_count() == 1, "SKS Tapco 20 mounts SksMag20 on Magazine20_Mount")
		sks_node.free()


func _await_render(svc: ItemIconService, item: InventoryItemPD, variant: StringName) -> Dictionary:
	var req := svc.request_icon(item, variant)
	var h := String(req["hash"])
	if not bool(req["pending"]):
		return {"hash": h, "tex": req["texture"] as Texture2D, "was_cached": true}
	var got_tex: Texture2D = null
	var deadline := Time.get_ticks_msec() + 8000
	while got_tex == null and Time.get_ticks_msec() < deadline:
		var args: Array = await svc.icon_ready
		if String(args[0]) == h:
			got_tex = args[1] as Texture2D
	return {"hash": h, "tex": got_tex, "was_cached": false}


func _check_live_gpu_rendering_and_cache() -> void:
	var svc := ItemIconService.get_for(self)
	_check(svc != null, "ItemIconService created in windowed mode")
	if svc == null:
		return
	svc.clear_cache(true)
	await get_tree().process_frame

	# Build paired visual cases across all 4 firearms + loose magazine empty/loaded
	var spear_base := _load_weapon("res://Scene/Weapons/Firearms/AR/MCX-SPEAR/spear_item.tres")
	var spear_mod := _load_weapon("res://Scene/Weapons/Firearms/AR/MCX-SPEAR/spear_item.tres")
	spear_mod.try_attach(_load_att("res://Scene/Weapons/Firearms/AR/MCX-SPEAR/slx.tres"))
	spear_mod.try_attach(_load_att("res://Scene/Weapons/Firearms/AR/MCX-SPEAR/spear_mag_30.tres"))
	var spear_bare := _load_weapon("res://Scene/Weapons/Firearms/AR/MCX-SPEAR/spear_item.tres")
	spear_bare.detach(AttachmentItemPD.AttachmentSlot.OPTIC)
	spear_bare.detach(AttachmentItemPD.AttachmentSlot.MAGAZINE)

	var val_20 := _load_weapon("res://Scene/Weapons/Firearms/AR/AS-VAL/val_item.tres")
	var val_30 := _load_weapon("res://Scene/Weapons/Firearms/AR/AS-VAL/val_item.tres")
	val_30.try_attach(_load_att("res://Scene/Weapons/Firearms/AR/AS-VAL/val_mag_30.tres"))
	var val_nomag := _load_weapon("res://Scene/Weapons/Firearms/AR/AS-VAL/val_item.tres")
	val_nomag.detach(AttachmentItemPD.AttachmentSlot.MAGAZINE)

	var sks_10 := _load_weapon("res://Scene/Weapons/Firearms/Carbines/SKS/sks_item.tres")
	var sks_20 := _load_weapon("res://Scene/Weapons/Firearms/Carbines/SKS/sks_item.tres")
	sks_20.try_attach(_load_att("res://Scene/Weapons/Firearms/Carbines/SKS/sks_mag_20.tres"))

	var mp_4 := _load_weapon("res://Scene/Weapons/Firearms/Shotgun/MP-153/mp153_item.tres")
	var mp_7 := _load_weapon("res://Scene/Weapons/Firearms/Shotgun/MP-153/mp153_item.tres")
	mp_7.try_attach(_load_att("res://Scene/Weapons/Firearms/Shotgun/MP-153/mp153_tube_7.tres"))

	var vmag_loaded := _load_att("res://Scene/Weapons/Firearms/AR/AS-VAL/val_mag_20.tres")
	vmag_loaded.loaded_rounds = 20
	var vmag_empty := _load_att("res://Scene/Weapons/Firearms/AR/AS-VAL/val_mag_20.tres")
	vmag_empty.loaded_rounds = 0

	var smag_loaded := _load_att("res://Scene/Weapons/Firearms/AR/MCX-SPEAR/spear_mag_20.tres")
	smag_loaded.loaded_rounds = 20
	var smag_empty := _load_att("res://Scene/Weapons/Firearms/AR/MCX-SPEAR/spear_mag_20.tres")
	smag_empty.loaded_rounds = 0

	var cases: Array = [
		["spear_base", spear_base, &"quickslot", Vector2i(256, 256)],
		["spear_slx_mag30", spear_mod, &"quickslot", Vector2i(256, 256)],
		["spear_bare", spear_bare, &"quickslot", Vector2i(256, 256)],
		["val_20", val_20, &"grid", Vector2i(512, 256)],
		["val_30", val_30, &"grid", Vector2i(512, 256)],
		["val_30_quick", val_30, &"quickslot", Vector2i(256, 256)],
		["val_nomag", val_nomag, &"grid", Vector2i(512, 256)],
		["sks_int10", sks_10, &"grid", Vector2i(640, 128)],
		["sks_tapco20", sks_20, &"grid", Vector2i(640, 128)],
		["mp153_tube4", mp_4, &"grid", Vector2i(640, 128)],
		["mp153_tube7", mp_7, &"grid", Vector2i(640, 128)],
		["valmag20_loaded", vmag_loaded, &"grid", Vector2i(256, 128)],
		["valmag20_empty", vmag_empty, &"grid", Vector2i(256, 128)],
		["spearmag20_loaded", smag_loaded, &"grid", Vector2i(128, 128)],
		["spearmag20_empty", smag_empty, &"grid", Vector2i(128, 128)],
	]

	var images: Dictionary = {}
	for entry in cases:
		var label: String = entry[0]
		var item: InventoryItemPD = entry[1]
		var variant: StringName = entry[2]
		var exp_size: Vector2i = entry[3]
		var res := await _await_render(svc, item, variant)
		var tex := res["tex"] as Texture2D
		_check(tex != null, label + " rendered non-null texture")
		if tex == null:
			continue
		var img := tex.get_image()
		_check(img.get_size() == exp_size, "%s size %s == %s" % [label, str(img.get_size()), str(exp_size)])
		var stats := _alpha_stats(img)
		_check(stats["opaque"] > 100, "%s has opaque item pixels (%d)" % [label, stats["opaque"]])
		_check(stats["transparent"] > 100, "%s preserves transparent background (%d)" % [label, stats["transparent"]])
		_check(stats["shadow"] > 20, "%s has soft IconShadow semi-transparent halo (%d)" % [label, stats["shadow"]])
		images[label] = img

	# Pixel diff checks proving mods, mag swaps, and empty mags actually change rendered pixels!
	_check(_diff_ratio(images["spear_base"], images["spear_slx_mag30"]) > 0.015, "SPEAR +SLX +30-rd differs visibly from base")
	_check(_diff_ratio(images["spear_base"], images["spear_bare"]) > 0.008, "SPEAR bare (no optic/mag) differs visibly from base")
	_check(_diff_ratio(images["val_20"], images["val_30"]) > 0.005, "AS VAL 30-rd differs visibly from 20-rd")
	_check(_diff_ratio(images["val_20"], images["val_nomag"]) > 0.01, "AS VAL without mag differs visibly from 20-rd")
	_check(_diff_ratio(images["sks_int10"], images["sks_tapco20"]) > 0.005, "SKS Tapco 20 differs visibly from Internal 10")
	_check(_diff_ratio(images["mp153_tube4"], images["mp153_tube7"]) > 0.005, "MP-153 Tube 7 differs visibly from Tube 4")
	_check(_diff_ratio(images["valmag20_loaded"], images["valmag20_empty"]) > 0.002, "ValMag20 empty differs visibly from loaded")
	_check(_diff_ratio(images["spearmag20_loaded"], images["spearmag20_empty"]) > 0.002, "SpearMag20 empty differs visibly from loaded")

	# Verify RAM cache hit -> instant (pending == false)
	var ram_hit := svc.request_icon(spear_mod, &"quickslot")
	_check(not bool(ram_hit["pending"]) and ram_hit["texture"] != null, "RAM cache hit returns immediately")

	# Verify Disk PNG cache hit after clearing RAM only -> instant (pending == false)
	svc.clear_cache(false)
	var disk_hit := svc.request_icon(spear_mod, &"quickslot")
	_check(not bool(disk_hit["pending"]) and disk_hit["texture"] != null, "Disk PNG cache hit returns immediately after RAM clear")


func _alpha_stats(img: Image) -> Dictionary:
	var opaque := 0
	var transparent := 0
	var shadow := 0
	for y in img.get_height():
		for x in img.get_width():
			var a := img.get_pixel(x, y).a
			if a > 0.85:
				opaque += 1
			elif a < 0.01:
				transparent += 1
			elif a > 0.05 and a < 0.70:
				shadow += 1
	return {"opaque": opaque, "transparent": transparent, "shadow": shadow}


func _diff_ratio(a: Image, b: Image) -> float:
	if a == null or b == null or a.get_size() != b.get_size():
		return 0.0
	var total := a.get_width() * a.get_height()
	var changed := 0
	for y in a.get_height():
		for x in a.get_width():
			var pa := a.get_pixel(x, y)
			var pb := b.get_pixel(x, y)
			if absf(pa.r - pb.r) + absf(pa.g - pb.g) + absf(pa.b - pb.b) + absf(pa.a - pb.a) > 0.15:
				changed += 1
	return float(changed) / maxf(float(total), 1.0)


func _all_unique(vals: Array) -> bool:
	var seen := {}
	for v in vals:
		if seen.has(v):
			return false
		seen[v] = true
	return true
