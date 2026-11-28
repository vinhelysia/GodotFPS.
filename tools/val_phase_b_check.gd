extends "res://Scripts/Range/shooting_range.gd"
## Comprehensive runtime QA suite for AS VAL Phase B:
## - Resource / scene / integrally-suppressed contracts
## - 74-bone FirstPersonArms rig, ArmsIK + HandPosers + WristRotation + ForearmTwist
## - 1-frame post-IK measurement (via ForearmTwist.modification_processed) of IK tracking,
##   reach, lateral elbow geometry, trigger finger curl/release, and finger-to-mesh surface contact
## - 900 RPM full-auto burst fire, no empty bolt hold-open (locks_open_on_empty = false),
##   shell ejection, dry fire, fire selector shift
## - All reload state branches + 30-rd magazine mesh swap + load_one + manual rack + patrol + ADS

const VAL_SCRIPT := preload("res://Scene/Weapons/Firearms/AR/AS-VAL/val.gd")
const HAND_POSER_SCRIPT := preload("res://Scripts/Weapons/Helpers/hand_poser.gd")
const FOREARM_TWIST_SCRIPT := preload("res://Scripts/Weapons/Helpers/first_person_forearm_twist.gd")

const VAL_ITEM_PATH := "res://Scene/Weapons/Firearms/AR/AS-VAL/val_item.tres"
const VAL_DATA_PATH := "res://Scene/Weapons/Firearms/AR/AS-VAL/val_data.tres"
const VAL_MAG_20_PATH := "res://Scene/Weapons/Firearms/AR/AS-VAL/val_mag_20.tres"
const VAL_MAG_30_PATH := "res://Scene/Weapons/Firearms/AR/AS-VAL/val_mag_30.tres"
const VAL_SP5_AMMO_PATH := "res://Scene/Weapons/Firearms/AR/AS-VAL/val_9x39_sp5_ammo.tres"
const VAL_SP6_AMMO_PATH := "res://Scene/Weapons/Firearms/AR/AS-VAL/val_9x39_sp6_ammo.tres"
const VAL_PICKUP_PATH := "res://Scene/Weapons/Firearms/AR/AS-VAL/pickup_val.tscn"
const VAL_DROP_PATH := "res://Scene/Weapons/Firearms/AR/AS-VAL/val_drop.tscn"

const CORE_CLIPS: Array[String] = [
	"ready",
	"ADS",
	"patrol_finger",
	"fire_pose",
	"dry_fire",
	"reload",
	"reload_empty",
	"reload_no_mag",
	"reload_no_mag_tactical",
	"load_one",
	"chamber",
	"equip",
	"unequip",
]

var check_result: Dictionary = {}
var _checks: int = 0
var _failures: Array[String] = []
var _last_started_clip: StringName = &""
var _mod_state: Dictionary = {}


func get_check_result() -> Dictionary:
	return check_result


func _ready() -> void:
	start_equipped = true
	await super._ready()
	player.set_process_input(false)
	player.set_physics_process(false)
	var pic: PlayerInteractionComponent = player.player_interaction_component
	pic.set_process_input(false)
	pic.set_process_unhandled_input(false)
	var hud := player.get_node(player.player_hud) as CogitoPlayerHudManager
	var quickslots = hud.inventory_interface.quick_slots
	quickslots.set_process_unhandled_input(false)
	await _settle()

	_check_static_resources()
	var gun := await _equip_fresh_val(true, 20)
	_check(gun != null and gun is VAL_SCRIPT, "AS VAL equips cleanly with val.gd controller")
	if gun != null:
		_check_weapon_wiring(gun)
		_check_skeleton_and_modifiers(gun)
		await _check_clip_ik_reach_and_elbows(gun)
		await _check_trigger_and_finger_curl(gun)
		await _check_fire_auto_burst_and_no_bolt_lock(gun)
		await _check_dry_fire_and_selector(gun)
		await _check_reload_variants()
		await _check_player_reload_handler_and_visuals()
		await _check_manual_rack_patrol_and_ads()
		_check_pickup_and_drop_scenes()

		# Return to clean ready state so screenshots inspect the normal wield pose.
		gun = await _equip_fresh_val(true, 20)
		if gun != null:
			gun._restore_ready_pose()
			await _wait_frames(3)

	check_result = {
		"passed": _failures.is_empty(),
		"checks": _checks,
		"failures": _failures,
		"contacts": _mod_state.get("contacts", {}),
		"elbows": _mod_state.get("ready_elbows", {}),
	}
	var status := "PASS" if _failures.is_empty() else "FAIL"
	print("VAL Phase B check: %s %s" % [status, JSON.stringify(check_result)])


func _on_gun_anim_started(anim_name: StringName) -> void:
	_last_started_clip = anim_name


func _equip_fresh_val(with_mag: bool = true, rounds: int = 20, mag_path: String = VAL_MAG_20_PATH, ammo_path: String = VAL_SP5_AMMO_PATH) -> CogitoFirearm:
	var pic: PlayerInteractionComponent = player.player_interaction_component
	if pic.equipped_wieldable_item != null and pic.equipped_wieldable_item.is_being_wielded:
		pic.equipped_wieldable_item.put_away()
		await _settle()
	var item := (load(VAL_ITEM_PATH) as WieldableItemPD).duplicate(true) as WieldableItemPD
	item.player_interaction_component = pic
	if with_mag:
		var mag := (load(mag_path) as AttachmentItemPD).duplicate_instance()
		mag.loaded_rounds = 0
		if rounds > 0:
			mag.push_cartridges(load(ammo_path) as AmmoItemPD, rounds)
		item.seat_magazine_for_reload(mag)
	else:
		item.detach_magazine_for_reload()
		item.firearm_mechanical_state = {}
		item.charge_current = 0.0
	item.take_out()
	await _settle()
	var gun := pic.equipped_wieldable_node as CogitoFirearm
	if gun != null and gun.animation_player != null and not gun.animation_player.animation_started.is_connected(_on_gun_anim_started):
		gun.animation_player.animation_started.connect(_on_gun_anim_started)
	return gun


func _check_static_resources() -> void:
	var item := load(VAL_ITEM_PATH) as WieldableItemPD
	var data := load(VAL_DATA_PATH) as AssaultRifle_Resource
	var sp5 := load(VAL_SP5_AMMO_PATH) as AmmoItemPD
	var sp6 := load(VAL_SP6_AMMO_PATH) as AmmoItemPD
	var mag20 := load(VAL_MAG_20_PATH) as AttachmentItemPD
	var mag30 := load(VAL_MAG_30_PATH) as AttachmentItemPD

	_check(item != null and item.ammo_item_name == "9x39mm", "val_item.tres uses caliber ammo_item_name == '9x39mm'")
	_check(data != null and is_equal_approx(data.fireRate, 900.0), "val_data.tres sets fireRate == 900.0 RPM")
	_check(data != null and is_equal_approx(float(data.weaponVelocity), 295.0), "val_data.tres sets weaponVelocity == 295 m/s")
	_check(data != null and data.magazine_capacity == 20 and data.chamber_capacity == 1, "val_data.tres sets 20+1 capacity")
	_check(data != null and not data.locks_open_on_empty, "val_data.tres sets locks_open_on_empty == false (AS VAL)")
	_check(data != null and is_equal_approx(data.gunshot_loudness, 25.0), "val_data.tres sets suppressed gunshot_loudness == 25.0")
	_check(sp5 != null and sp5.caliber == "9x39mm" and sp6 != null and sp6.caliber == "9x39mm",
		"9x39 SP-5 and SP-6 share '9x39mm' caliber")
	_check(mag20 != null and mag20.fits(item) and mag20.magazine_capacity == 20,
		"val_mag_20.tres attaches to AS VAL (cap 20)")
	_check(mag30 != null and mag30.fits(item) and mag30.magazine_capacity == 30 and mag30.magazine_mesh != null,
		"val_mag_30.tres attaches to AS VAL (cap 30) with ValMagazine30 mesh")


func _check_weapon_wiring(gun: Node) -> void:
	_check(gun.muzzle_flash_scene == null, "Integrally suppressed AS VAL keeps muzzle_flash_scene == null")
	_check(gun.sound_shoot != null, "AS VAL assigns silenced VSS close shot audio stream")
	_check(gun.get_node_or_null("%Bullet_Point") != null, "%Bullet_Point exists")
	_check(gun.get_node_or_null("%AimCamera") != null, "%AimCamera exists")
	_check(gun.get_node_or_null("%shell_eject_point") != null, "%shell_eject_point exists")
	_check(gun.get_node_or_null(gun.fire_part_node) is RemoteTransform3D, "fire_part_node resolves to Rig/Bolt RemoteTransform3D")
	_check(gun._trigger != null and gun._trigger.has_trigger(), "TriggerAnimator bound to TriggerMotion/trigger")
	for cue in [&"MagOut", &"MagIn", &"BoltOut", &"BoltIn", &"DryFire", &"Misfire", &"Button", &"AmmoIn"]:
		_check(gun.foley.get(cue) != null, "Foley cue '%s' is wired" % cue)


func _check_skeleton_and_modifiers(gun: Node) -> void:
	var skel := gun.get_node_or_null(gun.skeleton_path) as Skeleton3D
	_check(skel != null and skel.get_bone_count() == 74, "AS VAL FirstPersonArms Skeleton3D has 74 bones")
	if skel == null:
		return
	var arms_ik := skel.get_node_or_null("ArmsIK") as TwoBoneIK3D
	var left_poser := skel.get_node_or_null("LeftHandPoser")
	var right_poser := skel.get_node_or_null("RightHandPoser")
	var wrist_rot := skel.get_node_or_null("WristRotation") as CopyTransformModifier3D
	var forearm_twist := skel.get_node_or_null("ForearmTwist")
	_check(arms_ik != null and arms_ik.active, "ArmsIK TwoBoneIK3D is present and active")
	_check(left_poser != null and left_poser.get_script() == HAND_POSER_SCRIPT and left_poser.active,
		"LeftHandPoser is present and active")
	_check(right_poser != null and right_poser.get_script() == HAND_POSER_SCRIPT and right_poser.active,
		"RightHandPoser is present and active")
	_check(wrist_rot != null and wrist_rot.active, "WristRotation CopyTransformModifier3D is present and active")
	_check(forearm_twist != null and forearm_twist.get_script() == FOREARM_TWIST_SCRIPT and forearm_twist.active,
		"ForearmTwist FirstPersonForearmTwist is present and active")


func _check_clip_ik_reach_and_elbows(gun: Node) -> void:
	var skel := gun.get_node(gun.skeleton_path) as Skeleton3D
	var r_palm_target := gun.get_node("FirstPersonArms/RightTarget/Palm") as Node3D
	var l_palm_target := gun.get_node("FirstPersonArms/LeftTarget/Palm") as Node3D
	var r_upper_idx := skel.find_bone("Base HumanRUpperarm")
	var l_upper_idx := skel.find_bone("Base HumanLUpperarm")
	var r_fore1_idx := skel.find_bone("Base HumanRForearm1")
	var l_fore1_idx := skel.find_bone("Base HumanLForearm1")
	var r_palm_idx := skel.find_bone("Base HumanRPalm")
	var l_palm_idx := skel.find_bone("Base HumanLPalm")
	var r_d22_idx := skel.find_bone("Base HumanRDigit22")

	var r_finger_bones: Array[int] = [
		skel.find_bone("Base HumanRDigit12"),
		skel.find_bone("Base HumanRDigit32"),
		skel.find_bone("Base HumanRDigit42"),
		skel.find_bone("Base HumanRDigit52"),
	]
	var l_finger_bones: Array[int] = [
		skel.find_bone("Base HumanLDigit12"),
		skel.find_bone("Base HumanLDigit22"),
		skel.find_bone("Base HumanLDigit32"),
		skel.find_bone("Base HumanLDigit42"),
		skel.find_bone("Base HumanLDigit52"),
	]

	var cam := get_viewport().get_camera_3d()
	var ap: AnimationPlayer = gun.animation_player
	var forearm_twist := skel.get_node("ForearmTwist") as SkeletonModifier3D
	_mod_state = {"sampled": false, "contacts": {}}

	var probe_cb := func() -> void:
		_mod_state["r_palm_xform"] = skel.global_transform * skel.get_bone_global_pose(r_palm_idx)
		_mod_state["l_palm_xform"] = skel.global_transform * skel.get_bone_global_pose(l_palm_idx)
		_mod_state["r_upper_world"] = skel.to_global(skel.get_bone_global_pose(r_upper_idx).origin)
		_mod_state["l_upper_world"] = skel.to_global(skel.get_bone_global_pose(l_upper_idx).origin)
		_mod_state["r_elbow_world"] = skel.to_global(skel.get_bone_global_pose(r_fore1_idx).origin)
		_mod_state["l_elbow_world"] = skel.to_global(skel.get_bone_global_pose(l_fore1_idx).origin)
		_mod_state["r_d22_rot"] = skel.get_bone_pose_rotation(r_d22_idx)
		var r_pts: Array[Vector3] = []
		for bi in r_finger_bones:
			r_pts.append(skel.to_global(skel.get_bone_global_pose(bi).origin))
		var l_pts: Array[Vector3] = []
		for bi in l_finger_bones:
			l_pts.append(skel.to_global(skel.get_bone_global_pose(bi).origin))
		_mod_state["r_finger_pts"] = r_pts
		_mod_state["l_finger_pts"] = l_pts
		_mod_state["sampled"] = true

	forearm_twist.modification_processed.connect(probe_cb)

	for clip in CORE_CLIPS:
		if clip == "ADS":
			gun._restore_ready_pose()
			gun.action_secondary(false)
			await get_tree().create_timer(0.28).timeout
			_mod_state["sampled"] = false
			await _wait_frames(3)
			_verify_ik_sample(clip, 0.0, cam, r_palm_target, l_palm_target)
			gun.action_secondary(true)
			await get_tree().create_timer(0.28).timeout
			continue

		_check(ap.has_animation(clip), "AnimationPlayer has clip '%s'" % clip)
		if not ap.has_animation(clip):
			continue
		var length := ap.get_animation(clip).length
		var samples: Array[float] = [0.0, 0.5 * length, maxf(0.0, length - 0.001)]
		if length <= 0.08:
			samples = [0.0]
		for t in samples:
			ap.play(clip)
			ap.seek(t, true, true)
			ap.advance(0.0)
			ap.stop(true)
			_mod_state["sampled"] = false
			await _wait_frames(2)
			_verify_ik_sample(clip, t, cam, r_palm_target, l_palm_target)

			if clip == "ready" and is_zero_approx(t):
				_check_ready_surface_contacts(gun)

	if forearm_twist.modification_processed.is_connected(probe_cb):
		forearm_twist.modification_processed.disconnect(probe_cb)
	gun._restore_ready_pose()
	await _wait_frames(2)


func _verify_ik_sample(clip: String, t: float, cam: Camera3D, r_target: Node3D, l_target: Node3D) -> void:
	_check(bool(_mod_state.get("sampled", false)), "%s@%.2fs fired ForearmTwist.modification_processed" % [clip, t])
	var r_xform: Transform3D = _mod_state["r_palm_xform"]
	var l_xform: Transform3D = _mod_state["l_palm_xform"]
	var r_upper: Vector3 = _mod_state["r_upper_world"]
	var l_upper: Vector3 = _mod_state["l_upper_world"]
	var r_elbow: Vector3 = _mod_state["r_elbow_world"]
	var l_elbow: Vector3 = _mod_state["l_elbow_world"]

	_check(r_xform.is_finite() and l_xform.is_finite() and r_upper.is_finite() and l_upper.is_finite(),
		"%s@%.2fs produces finite bone poses" % [clip, t])
	var r_reach := r_xform.origin.distance_to(r_upper)
	var l_reach := l_xform.origin.distance_to(l_upper)
	_check(r_reach <= 0.545 and l_reach <= 0.545,
		"%s@%.2fs arm reach within anatomical span (R=%.4fm, L=%.4fm)" % [clip, t, r_reach, l_reach])

	var r_err := r_xform.origin.distance_to(r_target.global_position)
	var l_err := l_xform.origin.distance_to(l_target.global_position)
	_check(r_err < 0.005 and l_err < 0.005,
		"%s@%.2fs palm IK error < 5mm (R=%.5fm, L=%.5fm)" % [clip, t, r_err, l_err])
	var r_rot_err := r_xform.basis.get_rotation_quaternion().angle_to(r_target.global_basis.get_rotation_quaternion())
	var l_rot_err := l_xform.basis.get_rotation_quaternion().angle_to(l_target.global_basis.get_rotation_quaternion())
	_check(r_rot_err < 0.08 and l_rot_err < 0.08,
		"%s@%.2fs palm rotation matches target rotation (R=%.4frad, L=%.4frad)" % [clip, t, r_rot_err, l_rot_err])

	if cam != null:
		var inv_cam := cam.global_transform.affine_inverse()
		var c_r_up := inv_cam * r_upper
		var c_l_up := inv_cam * l_upper
		var c_r_el := inv_cam * r_elbow
		var c_l_el := inv_cam * l_elbow
		if clip == "ready" and is_zero_approx(t):
			_mod_state["ready_elbows"] = {
				"c_l_up": c_l_up,
				"c_l_el": c_l_el,
				"c_r_up": c_r_up,
				"c_r_el": c_r_el,
			}
		_check(c_r_el.x > c_l_el.x and c_r_el.y < c_r_up.y - 0.05 and c_l_el.y < c_l_up.y - 0.05,
			"%s@%.2fs elbows stay non-crossed and below shoulders in camera view (Rx=%.3f, Lx=%.3f, Ry=%.3f/%.3f, Ly=%.3f/%.3f)" % [clip, t, c_r_el.x, c_l_el.x, c_r_el.y, c_r_up.y, c_l_el.y, c_l_up.y])


func _check_ready_surface_contacts(gun: Node) -> void:
	var val_body_root := gun.get_node_or_null("FirstPersonArms/Model/FirstPersonArms/Skeleton3D/WeaponBone/Body/ValBody")
	var mi := _find_first_mesh_instance(val_body_root)
	_check(mi != null and mi.mesh != null, "ValBody MeshInstance3D resolved for post-IK surface contact audit")
	if mi == null or mi.mesh == null:
		return

	var r_pts: Array[Vector3] = _mod_state.get("r_finger_pts", [])
	var l_pts: Array[Vector3] = _mod_state.get("l_finger_pts", [])
	var max_r := 0.0
	for p in r_pts:
		max_r = maxf(max_r, _min_distance_to_mesh_triangles(p, mi))
	var max_l := 0.0
	for p in l_pts:
		max_l = maxf(max_l, _min_distance_to_mesh_triangles(p, mi))
	_mod_state["contacts"] = {"L_max_m": max_l, "R_max_m": max_r}
	_check(max_r < 0.032 and max_l < 0.032,
		"Post-IK ready grip digits contact ValBody pistol grip & forend (R_max=%.4fm, L_max=%.4fm)" % [max_r, max_l])


func _check_trigger_and_finger_curl(gun: Node) -> void:
	var skel := gun.get_node(gun.skeleton_path) as Skeleton3D
	var tm := gun.get_node(gun.trigger_motion_path) as Node3D
	var trig_node := tm.get_node("trigger") as Node3D
	var d22 := skel.find_bone("Base HumanRDigit22")
	gun._restore_ready_pose()
	await _wait_frames(3)
	var rest_trigger_x: float = trig_node.rotation_degrees.x
	var rest_d22: Quaternion = skel.get_bone_pose_rotation(d22)

	var item: WieldableItemPD = player.player_interaction_component.equipped_wieldable_item
	gun._fire_cooldown = 0.0
	gun.action_primary(item, false)
	await get_tree().create_timer(0.09).timeout
	await _wait_frames(2)
	var pulled_trigger_x: float = trig_node.rotation_degrees.x
	var pulled_d22: Quaternion = skel.get_bone_pose_rotation(d22)
	var finger_delta_deg: float = rad_to_deg(rest_d22.angle_to(pulled_d22))
	gun.action_primary(item, true)
	await get_tree().create_timer(0.18).timeout
	await _settle()
	var released_trigger_x: float = trig_node.rotation_degrees.x

	_check(pulled_trigger_x < rest_trigger_x - 10.0,
		"Firing rotates ValTrigger cleanly (rest=%.1f -> pulled=%.1f deg)" % [rest_trigger_x, pulled_trigger_x])
	_check(finger_delta_deg > 8.0,
		"Firing curls RDigit22 trigger finger onto trigger (delta=%.1f deg)" % finger_delta_deg)
	_check(absf(released_trigger_x - rest_trigger_x) < 2.0,
		"Releasing trigger returns ValTrigger to rest (%.1f deg)" % released_trigger_x)


func _check_fire_auto_burst_and_no_bolt_lock(gun: Node) -> void:
	_clear_casings()
	gun._mechanics.reconstruct_from_total(6)
	gun._commit_mechanics_to_item()
	var start_total: int = gun._mechanics.get_loaded_total()
	var item: WieldableItemPD = player.player_interaction_component.equipped_wieldable_item
	var bolt := gun.get_node(gun.fire_part_node) as Node3D

	_last_started_clip = &""
	gun._fire_cooldown = 0.0
	gun.action_primary(item, false)
	await get_tree().create_timer(0.32).timeout
	gun.action_primary(item, true)
	await get_tree().create_timer(0.15).timeout

	var after_burst: int = gun._mechanics.get_loaded_total()
	var fired_count: int = start_total - after_burst
	_check(fired_count >= 3, "900 RPM full-auto fires burst smoothly (%d rounds in 0.32s)" % fired_count)
	_check(_count_casings() >= 3, "Full-auto burst ejects 9x39 shell casings (count=%d)" % _count_casings())
	_check(_last_started_clip != &"dry_fire", "Full-auto live burst never misfires dry_fire clip")

	# Drain remaining rounds to 0 -> verify AS VAL does NOT lock bolt open on empty.
	for _shot_i in 30:
		if gun._mechanics.get_loaded_total() <= 0:
			break
		gun._fire_cooldown = 0.0
		gun._try_fire()
		await get_tree().create_timer(0.08).timeout
	await get_tree().create_timer(0.16).timeout
	await _settle()
	_check(gun._mechanics.is_empty() and not gun._mechanics.bolt_locked_open,
		"AS VAL closes bolt on empty without locking open")
	_check(bolt.position.z < 0.01, "Rig/Bolt returns forward to closed battery after empty shot (z=%.4f)" % bolt.position.z)


func _check_dry_fire_and_selector(gun: Node) -> void:
	var item: WieldableItemPD = player.player_interaction_component.equipped_wieldable_item
	_last_started_clip = &""
	gun._fire_cooldown = 0.0
	gun.action_primary(item, false)
	gun.action_primary(item, true)
	_check(_last_started_clip == &"dry_fire", "Dry fire on empty chamber plays 'dry_fire' (got '%s')" % _last_started_clip)
	await _settle()

	var sel := gun.get_node(gun.selector_motion_path) as Node3D
	gun.set_fire_selector_auto(false)
	await _wait_frames(2)
	_check(sel != null and is_equal_approx(sel.position.x, -0.0045),
		"Selector toggle to semi shifts Selector mesh laterally (-0.0045 m)")
	gun.set_fire_selector_auto(true)
	await _wait_frames(2)
	_check(sel != null and is_zero_approx(sel.position.x),
		"Selector toggle back to full-auto restores Selector rest x=0")


func _check_reload_variants() -> void:
	# 1. Tactical reload: 20-rd mag with chambered round -> swap in 30-rd spare mag + verify mesh swap
	var gun := await _equip_fresh_val(true, 4, VAL_MAG_20_PATH, VAL_SP5_AMMO_PATH)
	gun._mechanics.reconstruct_from_total(4)
	gun._commit_mechanics_to_item()
	_clear_pockets()
	_give_spare_mag(VAL_MAG_30_PATH, VAL_SP6_AMMO_PATH, 30)
	_last_started_clip = &""
	gun.reload()
	_check(_last_started_clip == &"reload", "Tactical reload with chambered round plays 'reload'")
	await _settle()
	var mag_mi := _find_first_mesh_instance(gun.get_node(gun.magazine_node_path))
	var expected_30_mesh := (load(VAL_MAG_30_PATH) as AttachmentItemPD).magazine_mesh
	_check(gun._mechanics.chamber_rounds == 1 and gun._mechanics.magazine_rounds == 30,
		"Tactical reload preserves chambered SP-5 and seats 30-rd SP-6 mag")
	_check(mag_mi != null and mag_mi.mesh == expected_30_mesh,
		"Reloading val_mag_30 swaps visible Magazine mesh to ValMagazine30.obj")

	# 2. Empty reload from seated 30-rd mag back into 20-rd spare mag
	gun._mechanics.reconstruct_from_total(0)
	gun._commit_mechanics_to_item()
	_clear_pockets()
	_give_spare_mag(VAL_MAG_20_PATH, VAL_SP5_AMMO_PATH, 20)
	_last_started_clip = &""
	gun.reload()
	_check(_last_started_clip == &"reload_empty", "Empty reload plays 'reload_empty'")
	await _settle()
	_check(gun._mechanics.chamber_rounds == 1 and gun._mechanics.magazine_rounds == 19,
		"reload_empty seats 20-rd mag and charges 1 round into chamber (1+19)")
	_check(mag_mi != null and mag_mi.mesh != expected_30_mesh,
		"Reloading val_mag_20 swaps visible Magazine mesh back from 30-rd to 20-rd")

	# 3. Closed-bolt rack-only chamber reload (0 chamber, rounds in mag, NO spare mag)
	gun._mechanics.reconstruct_from_total(0)
	gun._mechanics.push_magazine_rounds(VAL_SP5_AMMO_PATH, 3)
	gun._commit_mechanics_to_item()
	_clear_pockets()
	_last_started_clip = &""
	gun.reload()
	_check(_last_started_clip == &"chamber", "Reload with 0 chamber, loaded mag, and no spare mag plays 'chamber'")
	await _settle()
	_check(gun._state == CogitoFirearm.WeaponState.IDLE,
		"Closed-bolt chamber reload returns firearm state to IDLE")
	_check(gun._mechanics.chamber_rounds == 1 and gun._mechanics.magazine_rounds == 2,
		"Closed-bolt chamber reload feeds 1 round from mag into chamber (1+2)")

	# 4. No-mag empty reload ('reload_no_mag') and no-mag tactical reload ('reload_no_mag_tactical')
	for cfg in [["reload_no_mag", 0, 19], ["reload_no_mag_tactical", 1, 20]]:
		var expected_clip := StringName(cfg[0])
		var chamber_cnt := int(cfg[1])
		var expected_mag := int(cfg[2])
		gun = await _equip_fresh_val(false, 0)
		gun._mechanics.reconstruct_from_total(chamber_cnt)
		gun._commit_mechanics_to_item()
		_clear_pockets()
		_give_spare_mag(VAL_MAG_20_PATH, VAL_SP5_AMMO_PATH, 20)
		_last_started_clip = &""
		gun.reload()
		_check(_last_started_clip == expected_clip,
			"No-mag reload selects '%s' (chamber=%d)" % [expected_clip, chamber_cnt])
		await _settle()
		_check(not gun._mechanics.has_no_magazine() and gun._mechanics.chamber_rounds == 1 and gun._mechanics.magazine_rounds == expected_mag,
			"After '%s', magazine seated with 1+%d rounds" % [expected_clip, expected_mag])

	# 5. Hand-load single round ('load_one') with no mag and no spare mag, loose 9x39mm SP-6 ammo
	gun = await _equip_fresh_val(false, 0)
	_clear_pockets()
	_give_loose_ammo(VAL_SP6_AMMO_PATH, 5)
	_last_started_clip = &""
	gun.reload()
	_check(_last_started_clip == &"load_one", "No-mag reload with only loose 9x39mm ammo selects 'load_one'")
	await _settle()
	_check(gun._mechanics.has_no_magazine() and gun._mechanics.chamber_rounds == 1,
		"load_one chambers 1 loose SP-6 round directly without attaching a magazine")


func _check_player_reload_handler_and_visuals() -> void:
	var pic: PlayerInteractionComponent = player.player_interaction_component
	var expected_30_mesh := (load(VAL_MAG_30_PATH) as AttachmentItemPD).magazine_mesh

	# 1. Empty 20-rd ready pose shows EmptyMagazine, caliber lookup counts SP-5,
	#    pic.attempt_reload() starts reload_empty, ReplacementMagazine shows 30-rd mesh mid-swap,
	#    and detached 20-rd empty mag returns to pockets.
	var gun := await _equip_fresh_val(true, 0, VAL_MAG_20_PATH, VAL_SP5_AMMO_PATH)
	gun._mechanics.reconstruct_from_total(0)
	gun._commit_mechanics_to_item()
	gun._restore_ready_pose()
	await _wait_frames(2)
	var mag_node := gun.get_node(gun.magazine_node_path) as Node3D
	var empty_mag_node := gun.get_node(gun.empty_magazine_node_path) as Node3D
	var rep_mag_mi := _find_first_mesh_instance(gun.get_node(gun.replacement_magazine_node_path))
	_check(empty_mag_node != null and empty_mag_node.visible and mag_node != null and not mag_node.visible,
		"Empty 20-rd AS VAL ready pose displays EmptyMagazine instead of hiding both mags")

	_clear_pockets()
	_give_loose_ammo(VAL_SP5_AMMO_PATH, 60)
	_give_spare_mag(VAL_MAG_30_PATH, VAL_SP6_AMMO_PATH, 30)
	var item := pic.equipped_wieldable_item
	_check(item.get_item_amount_in_inventory(item.ammo_item_name) == 60,
		"WieldableItemPD caliber lookup counts 60 loose 9x39mm SP-5 rounds")

	_last_started_clip = &""
	pic.attempt_reload()
	await _wait_frames(2)
	_check(_last_started_clip == &"reload_empty" and gun._state == CogitoFirearm.WeaponState.RELOADING,
		"pic.attempt_reload() starts reload_empty on empty AS VAL with SP-5 + spare 30-rd mag")
	_check(rep_mag_mi != null and rep_mag_mi.mesh == expected_30_mesh,
		"ReplacementMagazine displays incoming ValMagazine30.obj mesh during 20->30 swap")
	await _settle()
	_check(gun._state == CogitoFirearm.WeaponState.IDLE and gun._mechanics.chamber_rounds == 1 and gun._mechanics.magazine_rounds == 29,
		"pic.attempt_reload() empty->30 settles cleanly in IDLE with 1+29 rounds")
	_check(gun._mechanics.peek_chamber_ammo_path() == VAL_SP6_AMMO_PATH,
		"Chambered round after 30-rd SP-6 swap preserves SP-6 ammo identity")
	var returned_20 := _find_mag_in_pockets(20)
	_check(returned_20 != null and returned_20.loaded_rounds == 0,
		"Detached empty 20-rd magazine returns to inventory after swap")

	# 2. Tactical swap from full 20+1 via pic.attempt_reload() into spare 30-rd SP-6 mag
	gun = await _equip_fresh_val(true, 20, VAL_MAG_20_PATH, VAL_SP5_AMMO_PATH)
	gun._mechanics.reconstruct_from_total(21)
	gun._commit_mechanics_to_item()
	_clear_pockets()
	_give_spare_mag(VAL_MAG_30_PATH, VAL_SP6_AMMO_PATH, 30)
	_last_started_clip = &""
	pic.attempt_reload()
	_check(_last_started_clip == &"reload" and gun._state == CogitoFirearm.WeaponState.RELOADING,
		"pic.attempt_reload() allows tactical swap from full 20+1 to larger spare 30-rd mag")
	await _settle()
	_check(gun._state == CogitoFirearm.WeaponState.IDLE and gun._mechanics.chamber_rounds == 1 and gun._mechanics.magazine_rounds == 30,
		"Full 20+1 tactical swap settles at 1+30 rounds")
	_check(gun._mechanics.peek_chamber_ammo_path() == VAL_SP5_AMMO_PATH,
		"Full 20+1 tactical swap preserves original SP-5 chamber round")
	var returned_full_20 := _find_mag_in_pockets(20)
	_check(returned_full_20 != null and returned_full_20.loaded_rounds == 20,
		"Detached full 20-rd magazine returns to inventory with 20 rounds")

	# 3. Chamber-rack-only via pic.attempt_reload() (loaded mag, empty chamber, no spare mag)
	gun = await _equip_fresh_val(true, 0, VAL_MAG_20_PATH, VAL_SP5_AMMO_PATH)
	gun._mechanics.reconstruct_from_total(0)
	gun._mechanics.push_magazine_rounds(VAL_SP5_AMMO_PATH, 4)
	gun._commit_mechanics_to_item()
	_clear_pockets()
	_last_started_clip = &""
	pic.attempt_reload()
	_check(_last_started_clip == &"chamber" and gun._state == CogitoFirearm.WeaponState.RELOADING,
		"pic.attempt_reload() runs chamber rack-only when mag has rounds and chamber is empty")
	await _settle()
	_check(gun._state == CogitoFirearm.WeaponState.IDLE and gun._mechanics.chamber_rounds == 1 and gun._mechanics.magazine_rounds == 3 and gun._mechanics.can_fire(),
		"Chamber rack-only via pic.attempt_reload() returns to IDLE with 1+3 fireable")

	# 4. Empty spare mag only -> refuses reload cleanly and stays IDLE
	gun._mechanics.reconstruct_from_total(0)
	gun._commit_mechanics_to_item()
	_clear_pockets()
	_give_spare_mag(VAL_MAG_30_PATH, VAL_SP6_AMMO_PATH, 0)
	_last_started_clip = &""
	pic.attempt_reload()
	_check(gun._state == CogitoFirearm.WeaponState.IDLE and _last_started_clip == &"",
		"pic.attempt_reload() with only an empty spare mag stays IDLE")

	# 5. Loose SP-5 only (no spare mag in pockets) -> reloads via loose-ammo fallback
	_clear_pockets()
	_give_loose_ammo(VAL_SP5_AMMO_PATH, 12)
	_last_started_clip = &""
	pic.attempt_reload()
	_check(_last_started_clip == &"reload_empty" and gun._state == CogitoFirearm.WeaponState.RELOADING,
		"pic.attempt_reload() with only loose SP-5 ammo runs loose reload")
	await _settle()
	_check(gun._state == CogitoFirearm.WeaponState.IDLE and gun._mechanics.chamber_rounds == 1 and gun._mechanics.magazine_rounds == 11,
		"Loose SP-5 reload loads all 12 rounds (1+11)")
	_check(gun._mechanics.peek_chamber_ammo_path() == VAL_SP5_AMMO_PATH,
		"Loose SP-5 reload preserves SP-5 ammo identity")

	# 6. Interrupt right after MagOut preserves detached state & stores detached mag
	gun = await _equip_fresh_val(true, 10, VAL_MAG_20_PATH, VAL_SP5_AMMO_PATH)
	gun._mechanics.reconstruct_from_total(11)
	gun._commit_mechanics_to_item()
	_clear_pockets()
	_give_spare_mag(VAL_MAG_30_PATH, VAL_SP6_AMMO_PATH, 30)
	pic.attempt_reload()
	var mag_out_t := 0.0
	var reload_clip := gun.animation_player.get_animation(&"reload")
	for ev: Dictionary in reload_clip.get_meta("gameplay_events", []):
		if StringName(ev.get("method", "")) == &"on_anim_mag_out":
			mag_out_t = float(ev.time)
			break
	await get_tree().create_timer(mag_out_t + 0.08).timeout
	gun.interrupt_reload()
	await _wait_frames(2)
	_check(gun._state == CogitoFirearm.WeaponState.IDLE and gun._mechanics.has_no_magazine() and gun._mechanics.chamber_rounds == 1,
		"Interrupting reload after MagOut leaves gun magless with preserved chamber round")
	var stored_after_abort := _find_mag_in_pockets(20)
	_check(stored_after_abort != null and stored_after_abort.loaded_rounds == 10,
		"Interrupting reload after MagOut returns detached 20-rd mag to pockets")


func _find_mag_in_pockets(capacity: int) -> AttachmentItemPD:
	var seen: Array[InventorySlotPD] = []
	for slot: InventorySlotPD in player.inventory_data.inventory_slots:
		if slot == null or slot.inventory_item == null or seen.has(slot):
			continue
		seen.append(slot)
		var mag := slot.inventory_item as AttachmentItemPD
		if mag != null and mag.attachment_slot == AttachmentItemPD.AttachmentSlot.MAGAZINE and mag.magazine_capacity == capacity:
			return mag
	return null


func _check_manual_rack_patrol_and_ads() -> void:
	var gun := await _equip_fresh_val(true, 4)
	gun._mechanics.reconstruct_from_total(4)
	gun._commit_mechanics_to_item()
	var pic: PlayerInteractionComponent = player.player_interaction_component

	# Manual bolt rack via weapon_chamber input action helper
	_check(InputMap.has_action("weapon_chamber"), "InputMap defines 'weapon_chamber' action")
	_clear_casings()
	_last_started_clip = &""
	pic.attempt_weapon_chamber()
	_check(_last_started_clip == &"chamber", "attempt_weapon_chamber() plays 'chamber' clip")
	await _settle()
	_check(gun._mechanics.chamber_rounds == 1 and gun._mechanics.magazine_rounds == 2 and _count_casings() >= 1,
		"Manual bolt rack ejects live round casing and chambers next round (1+2)")

	# Sprint patrol finger discipline
	player.is_sprinting = true
	await _wait_frames(4)
	_check(gun._patrol_active, "Sprinting activates patrol_finger discipline pose")
	player.is_sprinting = false
	await _wait_frames(4)
	_check(not gun._patrol_active, "Stopping sprint restores trigger-ready grip pose")

	# ADS align/exit
	gun.action_secondary(false)
	await get_tree().create_timer(0.28).timeout
	_check(gun.is_ads_active(), "action_secondary(false) enters ADS")
	gun.action_secondary(true)
	await get_tree().create_timer(0.28).timeout
	_check(not gun.is_ads_active(), "action_secondary(true) exits ADS")


func _check_pickup_and_drop_scenes() -> void:
	var pickup_ps := load(VAL_PICKUP_PATH) as PackedScene
	var drop_ps := load(VAL_DROP_PATH) as PackedScene
	_check(pickup_ps != null and drop_ps != null, "pickup_val.tscn and val_drop.tscn load as PackedScene")
	if pickup_ps != null:
		var inst := pickup_ps.instantiate()
		_check(inst != null and inst is RigidBody3D, "pickup_val.tscn instantiates RigidBody3D CogitoObject")
		if inst != null:
			inst.free()
	if drop_ps != null:
		var drop_inst := drop_ps.instantiate()
		_check(drop_inst != null and drop_inst.get_node_or_null("ValBody") != null, "val_drop.tscn instantiates modular ValBody")
		if drop_inst != null:
			drop_inst.free()


func _give_spare_mag(mag_path: String, ammo_path: String, rounds: int) -> void:
	var mag := (load(mag_path) as AttachmentItemPD).duplicate_instance()
	mag.loaded_rounds = 0
	if rounds > 0:
		mag.push_cartridges(load(ammo_path) as AmmoItemPD, rounds)
	var slot := InventorySlotPD.new()
	slot.inventory_item = mag
	slot.quantity = 1
	var fitted: bool = player.inventory_data.pick_up_slot_data(slot)
	assert(fitted, "Spare AS VAL magazine must fit in test inventory")


func _give_loose_ammo(ammo_path: String, qty: int) -> void:
	var ammo := load(ammo_path) as AmmoItemPD
	var slot := InventorySlotPD.new()
	slot.inventory_item = ammo
	slot.quantity = qty
	var fitted: bool = player.inventory_data.pick_up_slot_data(slot)
	assert(fitted, "Loose 9x39mm ammo must fit in test inventory")


func _clear_pockets() -> void:
	var inv: CogitoInventory = player.inventory_data
	for i in inv.inventory_slots.size():
		inv.inventory_slots[i] = null
	inv.inventory_updated.emit(inv)


func _clear_casings() -> void:
	for shell in get_tree().get_nodes_in_group(&"shell_casings"):
		if is_instance_valid(shell) and not shell.is_queued_for_deletion():
			shell.queue_free()


func _count_casings() -> int:
	var n := 0
	for shell in get_tree().get_nodes_in_group(&"shell_casings"):
		if is_instance_valid(shell) and not shell.is_queued_for_deletion():
			n += 1
	return n


func _find_first_mesh_instance(node: Node) -> MeshInstance3D:
	if node == null:
		return null
	if node is MeshInstance3D:
		return node as MeshInstance3D
	var found := node.find_children("*", "MeshInstance3D", true, false)
	return found[0] as MeshInstance3D if not found.is_empty() else null


func _min_distance_to_mesh_triangles(point_world: Vector3, mi: MeshInstance3D) -> float:
	var local_p := mi.global_transform.affine_inverse() * point_world
	var best_sq := INF
	var m := mi.mesh
	for s in m.get_surface_count():
		var arrays := m.surface_get_arrays(s)
		var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		var indices: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
		if indices.size() >= 3:
			for i in range(0, indices.size() - 2, 3):
				best_sq = minf(best_sq, _point_to_tri_sq(local_p, verts[indices[i]], verts[indices[i + 1]], verts[indices[i + 2]]))
		else:
			for i in range(0, verts.size() - 2, 3):
				best_sq = minf(best_sq, _point_to_tri_sq(local_p, verts[i], verts[i + 1], verts[i + 2]))
	return sqrt(best_sq)


func _point_to_tri_sq(p: Vector3, a: Vector3, b: Vector3, c: Vector3) -> float:
	var ab := b - a
	var ac := c - a
	var ap := p - a
	var d1 := ab.dot(ap)
	var d2 := ac.dot(ap)
	if d1 <= 0.0 and d2 <= 0.0:
		return ap.length_squared()
	var bp := p - b
	var d3 := ab.dot(bp)
	var d4 := ac.dot(bp)
	if d3 >= 0.0 and d4 <= d3:
		return bp.length_squared()
	var vc := d1 * d4 - d3 * d2
	if vc <= 0.0 and d1 >= 0.0 and d3 <= 0.0:
		var v := d1 / (d1 - d3)
		return (a + v * ab - p).length_squared()
	var cp := p - c
	var d5 := ab.dot(cp)
	var d6 := ac.dot(cp)
	if d6 >= 0.0 and d5 <= d6:
		return cp.length_squared()
	var vb := d5 * d2 - d1 * d6
	if vb <= 0.0 and d2 >= 0.0 and d6 <= 0.0:
		var w := d2 / (d2 - d6)
		return (a + w * ac - p).length_squared()
	var va := d3 * d6 - d5 * d4
	if va <= 0.0 and (d4 - d3) >= 0.0 and (d5 - d6) >= 0.0:
		var w2 := (d4 - d3) / ((d4 - d3) + (d5 - d6))
		return (b + w2 * (c - b) - p).length_squared()
	var denom := 1.0 / (va + vb + vc)
	var v2 := vb * denom
	var w3 := vc * denom
	return (a + ab * v2 + ac * w3 - p).length_squared()


func _settle() -> void:
	for _frame in 180:
		await get_tree().create_timer(0.05).timeout
		var pic: PlayerInteractionComponent = player.player_interaction_component
		var gun = pic.equipped_wieldable_node
		var wield_busy: bool = is_instance_valid(gun) and gun.get("_wield_tween") != null and gun._wield_tween.is_running()
		var anim_busy: bool = is_instance_valid(gun) and gun.animation_player != null and gun.animation_player.is_playing()
		if not pic.is_changing_wieldables and not wield_busy and not anim_busy:
			return
	_check(false, "Weapon action completed before timeout")


func _wait_frames(n: int) -> void:
	for _i in n:
		await get_tree().process_frame


func _check(passed: bool, message: String) -> void:
	_checks += 1
	if not passed:
		_failures.append(message)
		push_error("VAL Phase B check failed: " + message)
