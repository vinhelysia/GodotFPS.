extends "res://Scripts/Range/shooting_range.gd"
## Comprehensive runtime QA suite for USP .45 ACP Phase B (FirstPersonArms rig,
## IK reach/elbow planes, trigger finger, fire/blowback/last-round slide lock,
## dry-fire states, tactical/empty/closed-bolt/no-mag reloads, active `weapon_chamber`
## slide manipulation, sprint patrol discipline, and ADS).

const USP_SCRIPT := preload("res://Scene/Weapons/Firearms/Pistol/USP/usp.gd")
const HAND_POSER_SCRIPT := preload("res://Scripts/Weapons/Helpers/hand_poser.gd")
const FOREARM_TWIST_SCRIPT := preload("res://Scripts/Weapons/Helpers/first_person_forearm_twist.gd")

const USP_ITEM_PATH := "res://Scene/Weapons/Firearms/Pistol/USP/usp_w.tres"
const USP_MAG_12_PATH := "res://Scene/Items/Attachments/usp_mag_12.tres"
const USP_MAG_15_PATH := "res://Scene/Items/Attachments/usp_mag_15.tres"
const ACP_AMMO_PATH := "res://Scene/Items/Bullets/45. ACP/45.ACP_Item.tres"

const CORE_CLIPS: Array[String] = [
	"ready",
	"ADS",
	"fire_pose",
	"reload",
	"reload_empty",
	"reload_charge",
	"reload_no_mag",
	"reload_no_mag_catch",
	"reload_no_mag_tactical",
	"chamber",
	"slide_release",
]

var check_result: Dictionary = {}
var _checks: int = 0
var _failures: Array[String] = []
var _last_started_clip: StringName = &""
var _mod_r_palm_world := Vector3.ZERO
var _mod_l_palm_world := Vector3.ZERO
var _mod_r_upper_world := Vector3.ZERO
var _mod_l_upper_world := Vector3.ZERO
var _mod_sampled: bool = false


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

	var gun := await _equip_fresh_usp(true)
	_check(gun != null and gun is USP_SCRIPT, "USP equips cleanly with usp.gd controller")
	if gun != null:
		_check_skeleton_and_modifiers(gun)
		await _check_clip_ik_reach_and_elbows(gun)
		await _check_trigger_finger(gun)
		await _check_live_fire_blowback_and_slide_lock(gun)
		await _check_dry_fire_variants(gun)
		await _check_reload_variants()
		await _check_active_manual_slide_manipulation()
		await _check_sprint_patrol_and_ads()

	check_result = {
		"passed": _failures.is_empty(),
		"checks": _checks,
		"failures": _failures,
	}
	var status := "PASS" if _failures.is_empty() else "FAIL"
	print("USP Phase B check: %s %s" % [status, JSON.stringify(check_result)])


func set_qa_pose(mode: String) -> void:
	var pic: PlayerInteractionComponent = player.player_interaction_component
	var gun = pic.equipped_wieldable_node
	if gun == null:
		return
	gun.action_secondary(true)
	if gun._ads != null:
		gun._ads.cancel_tweens_and_snap(gun.weapon_data, gun.ads_fov, gun.default_position, gun.ads_position)
	gun.animation_player.stop()
	gun._hammer_armed = true
	if gun._mechanics != null:
		gun._mechanics.bolt_locked_open = false

	match mode:
		"ready":
			gun._restore_ready_pose()
		"ads":
			gun._restore_ready_pose()
			gun.action_secondary(false)
			if gun._ads != null:
				gun._ads.cancel_tweens_and_snap(gun.weapon_data, gun.ads_fov, gun.default_position, gun.ads_position)
		"slide_lock":
			if gun._mechanics != null:
				gun._mechanics.bolt_locked_open = true
			gun._restore_ready_pose()
		"reload":
			gun.show_reload_magazine()
			_freeze_clip_at(gun, &"reload_empty", 0.45)
		"chamber":
			_freeze_clip_at(gun, &"chamber", 0.45)
		_:
			gun._restore_ready_pose()


func _freeze_clip_at(gun: Node, clip: StringName, fraction: float) -> void:
	var ap: AnimationPlayer = gun.animation_player
	if ap == null or not ap.has_animation(clip):
		return
	var len_s: float = ap.get_animation(clip).length
	ap.play(clip)
	ap.seek(clampf(fraction, 0.0, 1.0) * len_s, true)
	ap.advance(0.0)
	ap.stop(true)


func _on_gun_anim_started(anim_name: StringName) -> void:
	_last_started_clip = anim_name


func _equip_fresh_usp(with_mag: bool = true, rounds: int = 12) -> CogitoFirearm:
	var pic: PlayerInteractionComponent = player.player_interaction_component
	if pic.equipped_wieldable_item != null and pic.equipped_wieldable_item.is_being_wielded:
		pic.equipped_wieldable_item.put_away()
		await _settle()
	var item := (load(USP_ITEM_PATH) as WieldableItemPD).duplicate(true) as WieldableItemPD
	item.player_interaction_component = pic
	if with_mag:
		var mag := (load(USP_MAG_12_PATH) as AttachmentItemPD).duplicate_instance()
		mag.loaded_rounds = 0
		if rounds > 0:
			mag.push_cartridges(load(ACP_AMMO_PATH) as AmmoItemPD, rounds)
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


func _check_skeleton_and_modifiers(gun: Node) -> void:
	var skel := gun.get_node_or_null("FirstPersonArms/Model/FirstPersonArms/Skeleton3D") as Skeleton3D
	_check(skel != null and skel.get_bone_count() == 74, "USP FirstPersonArms Skeleton3D has 74 bones")
	if skel == null:
		return
	var arms_ik := skel.get_node_or_null("ArmsIK") as TwoBoneIK3D
	var left_poser := skel.get_node_or_null("LeftHandPoser")
	var right_poser := skel.get_node_or_null("RightHandPoser")
	var wrist_rot := skel.get_node_or_null("WristRotation") as CopyTransformModifier3D
	var forearm_twist := skel.get_node_or_null("ForearmTwist")
	_check(arms_ik != null and arms_ik.active, "ArmsIK TwoBoneIK3D is present and active")
	_check(left_poser != null and left_poser.get_script() == HAND_POSER_SCRIPT and left_poser.active, "LeftHandPoser is present and active")
	_check(right_poser != null and right_poser.get_script() == HAND_POSER_SCRIPT and right_poser.active, "RightHandPoser is present and active")
	_check(wrist_rot != null and wrist_rot.active, "WristRotation CopyTransformModifier3D is present and active")
	_check(forearm_twist != null and forearm_twist.get_script() == FOREARM_TWIST_SCRIPT and forearm_twist.active,
		"ForearmTwist FirstPersonForearmTwist is present and active")


func _check_clip_ik_reach_and_elbows(gun: Node) -> void:
	var skel := gun.get_node("FirstPersonArms/Model/FirstPersonArms/Skeleton3D") as Skeleton3D
	var r_palm_target := gun.get_node("FirstPersonArms/RightTarget/Palm") as Node3D
	var l_palm_target := gun.get_node("FirstPersonArms/LeftTarget/Palm") as Node3D
	var r_elbow_pole := gun.get_node("FirstPersonArms/RightElbowMotion/RightElbow") as Node3D
	var l_elbow_pole := gun.get_node("FirstPersonArms/LeftElbowMotion/LeftElbow") as Node3D
	var r_upper_idx := skel.find_bone("Base HumanRUpperarm")
	var l_upper_idx := skel.find_bone("Base HumanLUpperarm")
	var r_palm_idx := skel.find_bone("Base HumanRPalm")
	var l_palm_idx := skel.find_bone("Base HumanLPalm")
	var cam := get_viewport().get_camera_3d()
	var ap: AnimationPlayer = gun.animation_player
	var forearm_twist := skel.get_node("ForearmTwist") as SkeletonModifier3D
	var probe_cb := func() -> void:
		_mod_r_palm_world = skel.to_global(skel.get_bone_global_pose(r_palm_idx).origin)
		_mod_l_palm_world = skel.to_global(skel.get_bone_global_pose(l_palm_idx).origin)
		_mod_r_upper_world = skel.to_global(skel.get_bone_global_pose(r_upper_idx).origin)
		_mod_l_upper_world = skel.to_global(skel.get_bone_global_pose(l_upper_idx).origin)
		_mod_sampled = true
	forearm_twist.modification_processed.connect(probe_cb)

	for clip in CORE_CLIPS:
		if clip == "ADS":
			gun._restore_ready_pose()
			gun.action_secondary(false)
			await get_tree().create_timer(0.28).timeout
			_mod_sampled = false
			await _wait_frames(3)
			_verify_ik_sample(clip, 0.0, skel, cam, r_upper_idx, l_upper_idx, r_palm_idx, l_palm_idx,
				r_palm_target, l_palm_target, r_elbow_pole, l_elbow_pole)
			gun.action_secondary(true)
			await get_tree().create_timer(0.28).timeout
			continue

		_check(ap.has_animation(clip), "AnimationPlayer has clip '%s'" % clip)
		if not ap.has_animation(clip):
			continue
		var length := ap.get_animation(clip).length
		var samples: Array[float] = [0.0, 0.5 * length, maxf(0.0, length - 0.001)]
		if length <= 0.06:
			samples = [0.0]
		for t in samples:
			ap.play(clip)
			ap.seek(t, true)
			ap.advance(0.0)
			_mod_sampled = false
			await _wait_frames(3)
			_verify_ik_sample(clip, t, skel, cam, r_upper_idx, l_upper_idx, r_palm_idx, l_palm_idx,
				r_palm_target, l_palm_target, r_elbow_pole, l_elbow_pole)
		ap.stop(true)

	if forearm_twist.modification_processed.is_connected(probe_cb):
		forearm_twist.modification_processed.disconnect(probe_cb)
	gun._restore_ready_pose()
	await _wait_frames(3)


func _verify_ik_sample(clip: String, t: float, _skel: Skeleton3D, cam: Camera3D,
		_r_upper_idx: int, _l_upper_idx: int, _r_palm_idx: int, _l_palm_idx: int,
		r_palm_target: Node3D, l_palm_target: Node3D,
		r_elbow_pole: Node3D, l_elbow_pole: Node3D) -> void:
	_check(_mod_sampled, "%s t=%.2f ForearmTwist.modification_processed sampled" % [clip, t])
	var r_palm_world := _mod_r_palm_world
	var l_palm_world := _mod_l_palm_world
	var r_upper_world := _mod_r_upper_world
	var l_upper_world := _mod_l_upper_world

	var r_ik_err := r_palm_world.distance_to(r_palm_target.global_position)
	var l_ik_err := l_palm_world.distance_to(l_palm_target.global_position)
	var r_reach := r_upper_world.distance_to(r_palm_world)
	var l_reach := l_upper_world.distance_to(l_palm_world)
	var r_elbow_cam_x := cam.to_local(r_elbow_pole.global_position).x
	var l_elbow_cam_x := cam.to_local(l_elbow_pole.global_position).x

	_check(r_ik_err < 0.005, "%s t=%.2f right wrist IK error %.4f < 0.005 m" % [clip, t, r_ik_err])
	_check(l_ik_err < 0.005, "%s t=%.2f left wrist IK error %.4f < 0.005 m" % [clip, t, l_ik_err])
	_check(r_reach < 0.545, "%s t=%.2f right arm reach %.4f < 0.545 m" % [clip, t, r_reach])
	_check(l_reach < 0.545, "%s t=%.2f left arm reach %.4f < 0.545 m" % [clip, t, l_reach])
	_check(r_elbow_cam_x > 0.0, "%s t=%.2f RightElbow stays on right side (cam.x=%.3f)" % [clip, t, r_elbow_cam_x])
	_check(l_elbow_cam_x < 0.0, "%s t=%.2f LeftElbow stays on left side (cam.x=%.3f)" % [clip, t, l_elbow_cam_x])


func _check_trigger_finger(gun: Node) -> void:
	var skel := gun.get_node("FirstPersonArms/Model/FirstPersonArms/Skeleton3D") as Skeleton3D
	var d22_idx := skel.find_bone("Base HumanRDigit22")
	_check(gun._trigger != null and gun._trigger.has_trigger(), "TriggerAnimator has bound trigger mesh/finger")
	var q_rest := skel.get_bone_pose_rotation(d22_idx)
	gun._trigger.pull(gun.trigger_pull_rotation)
	await get_tree().create_timer(0.08).timeout
	await _wait_frames(2)
	var q_pulled := skel.get_bone_pose_rotation(d22_idx)
	_check(q_rest.angle_to(q_pulled) > 0.08, "Trigger finger Base HumanRDigit22 curls when trigger pulled")

	gun._trigger.release_delayed(gun.trigger_min_hold_time)
	await get_tree().create_timer(gun.trigger_min_hold_time + 0.20).timeout
	await _wait_frames(3)
	var q_released := skel.get_bone_pose_rotation(d22_idx)
	var rest_diff := q_rest.angle_to(q_released)
	_check(rest_diff < 0.03, "Trigger finger restores after release_delayed (diff=%.4f)" % rest_diff)


func _check_live_fire_blowback_and_slide_lock(gun: Node) -> void:
	gun._mechanics.reconstruct_from_total(2) # 1 in chamber + 1 in mag
	gun._commit_mechanics_to_item()
	_clear_casings()

	# Shot 1: live fire, blowback, shell ejection, next round feeds
	gun._fire_cooldown = 0.0
	gun._try_fire()
	await get_tree().create_timer(0.03).timeout
	var slide := gun.get_node("Rig/Slide") as Node3D
	var barrel := gun.get_node("Rig/Barrel") as Node3D
	var slide_catch := gun.get_node("Body/SlideCatch") as Node3D
	_check(slide.position.x < gun._slide_rest_pos.x - 0.1,
		"Shot 1 triggers slide blowback (x=%.3f)" % slide.position.x)
	await get_tree().create_timer(0.28).timeout
	_check(_count_casings() >= 1, "Shot 1 ejects a .45 ACP shell casing (count=%d)" % _count_casings())
	_check(gun._mechanics.chamber_rounds == 1 and gun._mechanics.magazine_rounds == 0
		and not gun._mechanics.bolt_locked_open,
		"Shot 1 feeds last round from mag into chamber without locking open")

	# Shot 2 (last round): locks slide open & tilts barrel & raises slide catch
	gun._fire_cooldown = 0.0
	gun._try_fire()
	await get_tree().create_timer(0.30).timeout
	await _settle()
	_check(gun._mechanics.bolt_locked_open
		and gun._mechanics.chamber_rounds == 0
		and gun._mechanics.magazine_rounds == 0,
		"Last round sets bolt_locked_open == true with empty chamber/mag")
	_check(slide.position.distance_to(gun._slide_rest_pos + gun.SLIDE_LOCKED_OFFSET) < 0.01,
		"Last round locks Rig/Slide rearward")
	var barrel_pos_err := barrel.position.distance_to(gun._barrel_rest_pos + gun.BARREL_LOCKED_OFFSET)
	var barrel_rot_err := barrel.quaternion.angle_to(gun.BARREL_LOCKED_ROT)
	_check(barrel_pos_err < 0.01 and barrel_rot_err < 0.02,
		"Last round holds Rig/Barrel in Browning tilt pose (pos_err=%.4f rot_err=%.4f)" % [barrel_pos_err, barrel_rot_err])
	var catch_rot_err := slide_catch.quaternion.angle_to(gun.SLIDE_CATCH_LOCKED_ROT)
	_check(catch_rot_err < 0.02,
		"Last round raises Body/SlideCatch lever (rot_err=%.4f)" % catch_rot_err)


func _check_dry_fire_variants(gun: Node) -> void:
	var item: WieldableItemPD = player.player_interaction_component.equipped_wieldable_item
	# 1. Locked open -> dry_fire_catch
	_last_started_clip = &""
	gun._fire_cooldown = 0.0
	gun.action_primary(item, false)
	gun.action_primary(item, true)
	_check(_last_started_clip == &"dry_fire_catch", "Dry fire with locked-open slide plays 'dry_fire_catch' (got %s)" % _last_started_clip)
	await _settle()

	# 2. Release empty slide -> closed bolt armed -> dry_fire -> disarms hammer
	var ok_release: bool = gun.manipulate_slide()
	_check(ok_release and _last_started_clip == &"slide_release",
		"manipulate_slide() while bolt_locked_open plays 'slide_release'")
	await _settle()
	_check(not gun._mechanics.bolt_locked_open and gun._hammer_armed,
		"After empty slide_release, bolt is closed and hammer remains armed")

	_last_started_clip = &""
	gun._fire_cooldown = 0.0
	gun.action_primary(item, false)
	gun.action_primary(item, true)
	_check(_last_started_clip == &"dry_fire", "Dry fire with armed closed slide plays 'dry_fire' (got %s)" % _last_started_clip)
	await _settle()
	_check(not gun._hammer_armed, "Dry fire drops hammer (_hammer_armed == false)")

	# 3. Closed bolt disarmed -> dry_fire_disarmed
	_last_started_clip = &""
	gun._fire_cooldown = 0.0
	gun.action_primary(item, false)
	gun.action_primary(item, true)
	_check(_last_started_clip == &"dry_fire_disarmed",
		"Dry fire with hammer already down plays 'dry_fire_disarmed' (got %s)" % _last_started_clip)
	await _settle()


func _check_reload_variants() -> void:
	# A. Empty slide-locked reload ('reload_empty') using spare usp_mag_15
	var gun := await _equip_fresh_usp(true, 1)
	gun._mechanics.reconstruct_from_total(1)
	gun._commit_mechanics_to_item()
	gun._fire_cooldown = 0.0
	gun._try_fire()
	await get_tree().create_timer(0.30).timeout
	await _settle()
	_check(gun._mechanics.bolt_locked_open, "Prep for reload_empty: slide locked open after firing 1 round")

	_clear_pockets()
	_give_spare_usp_mag(USP_MAG_15_PATH, 15)
	_last_started_clip = &""
	gun.reload()
	_check(_last_started_clip == &"reload_empty", "Empty slide-locked reload plays 'reload_empty'")
	await _settle()
	_check(gun._mechanics.chamber_rounds == 1 and gun._mechanics.magazine_rounds == 14
		and not gun._mechanics.bolt_locked_open,
		"reload_empty chambers 1 round, holds 14 in usp_mag_15, and releases slide")

	# B. Tactical reload ('reload') with 1 in chamber + 2 in mag -> spare 15-rd mag
	gun._mechanics.reconstruct_from_total(3)
	gun._commit_mechanics_to_item()
	_clear_pockets()
	_give_spare_usp_mag(USP_MAG_15_PATH, 15)
	_last_started_clip = &""
	gun.reload()
	_check(_last_started_clip == &"reload", "Tactical reload with chambered round plays 'reload'")
	await _settle()
	_check(gun._mechanics.chamber_rounds == 1 and gun._mechanics.magazine_rounds == 15,
		"Tactical reload preserves chambered round and loads 15 in mag")

	# C. Closed-bolt empty reload ('reload_charge') -> 0 chamber, 0 mag, not locked open
	gun._mechanics.reconstruct_from_total(0)
	gun._mechanics.bolt_locked_open = false
	gun._commit_mechanics_to_item()
	_clear_pockets()
	_give_spare_usp_mag(USP_MAG_12_PATH, 12)
	_last_started_clip = &""
	gun.reload()
	_check(_last_started_clip == &"reload_charge",
		"Closed-bolt empty reload plays 'reload_charge'")
	await _settle()
	_check(gun._mechanics.chamber_rounds == 1 and gun._mechanics.magazine_rounds == 11,
		"reload_charge racks 1 round into chamber leaving 11 in 12-rd mag")

	# D. No-mag reloads: reload_no_mag_catch, reload_no_mag, reload_no_mag_tactical
	var no_mag_cases := [
		["reload_no_mag_catch", true, 0],
		["reload_no_mag", false, 0],
		["reload_no_mag_tactical", false, 1],
	]
	for cfg in no_mag_cases:
		var expected_clip: StringName = StringName(cfg[0])
		var bolt_open: bool = cfg[1]
		var chamber_cnt: int = cfg[2]
		gun = await _equip_fresh_usp(false, 0)
		gun._mechanics.reconstruct_from_total(chamber_cnt)
		gun._mechanics.chamber_rounds = chamber_cnt
		gun._mechanics.bolt_locked_open = bolt_open
		gun._commit_mechanics_to_item()
		gun._apply_mechanics_visual_state()
		_clear_pockets()
		_give_spare_usp_mag(USP_MAG_12_PATH, 12)
		_last_started_clip = &""
		gun.reload()
		_check(_last_started_clip == expected_clip,
			"No-mag reload selects '%s' (bolt_open=%s, chamber=%d)" % [expected_clip, bolt_open, chamber_cnt])
		await _settle()
		_check(not gun._mechanics.has_no_magazine() and gun._mechanics.chamber_rounds == 1,
			"After '%s', magazine is seated and chamber has 1 round" % expected_clip)


func _check_active_manual_slide_manipulation() -> void:
	_check(InputMap.has_action("weapon_chamber"), "InputMap defines 'weapon_chamber' action")
	var gun := await _equip_fresh_usp(true, 1)
	var pic: PlayerInteractionComponent = player.player_interaction_component
	_clear_pockets()

	# Fire single round to lock slide open, reload a mag with rounds (wait: swap loaded 12-rd mag via mechanics/mag)
	# Test 1: slide locked open + rounds in mag -> attempt_weapon_chamber() runs slide_release and feeds 1
	gun._mechanics.reconstruct_from_total(1)
	gun._commit_mechanics_to_item()
	gun._fire_cooldown = 0.0
	gun._try_fire()
	await get_tree().create_timer(0.30).timeout
	await _settle()
	_check(gun._mechanics.bolt_locked_open, "Active slide test prep: slide is locked open")

	gun._mechanics.push_magazine_rounds(ACP_AMMO_PATH, 4)
	gun._commit_mechanics_to_item()
	_last_started_clip = &""
	pic.attempt_weapon_chamber()
	_check(_last_started_clip == &"slide_release",
		"attempt_weapon_chamber() while bolt_locked_open executes 'slide_release'")
	await _settle()
	_check(not gun._mechanics.bolt_locked_open and gun._mechanics.chamber_rounds == 1
		and gun._mechanics.magazine_rounds == 3,
		"slide_release closes bolt and chambers top round from magazine")

	# Test 2: slide closed + chambered round -> attempt_weapon_chamber() runs 'chamber' cycle
	_last_started_clip = &""
	pic.attempt_weapon_chamber()
	_check(_last_started_clip == &"chamber",
		"attempt_weapon_chamber() while bolt closed executes 'chamber'")
	await _settle()
	_check(gun._mechanics.chamber_rounds == 1 and gun._mechanics.magazine_rounds == 2
		and gun._hammer_armed,
		"'chamber' cycles next round into chamber and leaves hammer armed")


func _check_sprint_patrol_and_ads() -> void:
	var gun = player.player_interaction_component.equipped_wieldable_node
	gun._restore_ready_pose()
	await _wait_frames(2)

	# Sprint patrol finger discipline
	player.is_sprinting = true
	await _wait_frames(4)
	_check(gun._patrol_finger_active, "Sprinting activates patrol finger discipline pose")
	player.is_sprinting = false
	await _wait_frames(4)
	_check(not gun._patrol_finger_active, "Stopping sprint restores trigger-ready grip pose")

	# ADS alignment
	gun.action_secondary(false)
	await get_tree().create_timer(0.26).timeout
	_check(gun.is_ads_active(), "action_secondary(false) activates ADS on USP")
	gun.action_secondary(true)
	await get_tree().create_timer(0.26).timeout
	_check(not gun.is_ads_active(), "action_secondary(true) exits ADS cleanly")


func _give_spare_usp_mag(mag_path: String, rounds: int) -> void:
	var mag := (load(mag_path) as AttachmentItemPD).duplicate_instance()
	mag.loaded_rounds = 0
	if rounds > 0:
		mag.push_cartridges(load(ACP_AMMO_PATH) as AmmoItemPD, rounds)
	var slot := InventorySlotPD.new()
	slot.inventory_item = mag
	slot.quantity = 1
	var fitted: bool = player.inventory_data.pick_up_slot_data(slot)
	assert(fitted, "Spare USP magazine must fit in test inventory")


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


func _settle() -> void:
	for frame in 180:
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
		push_error("USP Phase B check failed: " + message)
