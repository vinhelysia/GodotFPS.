extends "res://Scripts/Range/shooting_range.gd"

const AMMO_68 = preload("res://Scene/Weapons/Firearms/AR/MCX-SPEAR/spear_68x51_ammo.tres")
const SLX = preload("res://Scene/Weapons/Firearms/AR/MCX-SPEAR/slx.tres")

var check_result: Dictionary = {}
var checks: Dictionary = {}


func _ready() -> void:
	await super._ready()
	player.set_process_input(false)
	var interaction: PlayerInteractionComponent = player.player_interaction_component
	interaction.set_process_input(false)
	interaction.set_process_unhandled_input(false)
	var hold := $WeaponBench/SPEAR/ExtendedPickupInteraction as ExtendedPickupInteraction
	var pickup := $WeaponBench/SPEAR/PickupComponent as PickupComponent
	var bench_item := pickup.slot_data.inventory_item as WieldableItemPD
	var original_slot := pickup.slot_data
	var auto_pickup := player.get_node("AutoPickUpZone") as AutoPickUpZone
	for malformed_slot in [null, InventorySlotPD.new()]:
		pickup.slot_data = malformed_slot
		auto_pickup._attempt_pick_up($WeaponBench/SPEAR)
		pickup.pick_up(interaction)
		checks["missing pickup payload stays disabled " + str(malformed_slot == null)] = hold.set_disabled(player)
		hold.use()
	pickup.slot_data = original_slot
	checks["starts with no firearm"] = interaction.equipped_wieldable_item == null
	hold.set_disabled(player)
	hold.use()
	for supply in $SpearSupplies.get_children():
		var supply_pickup := supply.get_node("PickupComponent") as PickupComponent
		checks[str(supply.name) + " has an authored item payload"] = (
			supply_pickup.slot_data != null and supply_pickup.slot_data.inventory_item != null
		)
		if supply_pickup.slot_data == null or supply_pickup.slot_data.inventory_item == null:
			continue
		auto_pickup._attempt_pick_up(supply)
		supply_pickup.interact(interaction)
	await get_tree().create_timer(0.65).timeout

	var gun := interaction.equipped_wieldable_node as CogitoFirearm
	if gun == null:
		checks["equipped"] = false
		_finish()
		return
	var item := gun._item_ref
	var arms := gun.get_node("FirstPersonArms/Model/FirstPersonArms/Skeleton3D") as Skeleton3D
	var arm_mesh := arms.get_node("ArmsMesh") as MeshInstance3D
	checks["both hands use the full rig skin"] = arm_mesh.skin != null and arm_mesh.mesh != null \
		and arms.find_bone("Base HumanLPalm") >= 0 and arms.find_bone("Base HumanRPalm") >= 0
	var left_hand_motion := gun.get_node("Hands/LeftHandGrip/ReloadMotion") as Node3D
	checks["wields an independent bench pickup"] = item != bench_item and not $WeaponBench.has_node("SPEAR")
	checks["supplies picked up"] = $SpearSupplies.get_child_count() == 0
	var rig := gun.get_node("WeaponControls") as Skeleton3D
	var magazine_bone := rig.find_bone("Magazine")
	var magazine_visual := gun.get_node("FirstPersonArms/Model/FirstPersonArms/Skeleton3D/MagazineBone/Magazine") as Node3D
	var local_audio := gun.sound_shoot_suppressed != null

	checks["equipped"] = gun._setup_valid and gun.is_visible_in_tree() and gun._mechanics.get_loaded_total() == 21
	checks["default magazine holds twenty plus a chambered round"] = gun._mechanics.magazine_capacity == 20 \
		and gun._mechanics.magazine_rounds == 20 and gun._mechanics.chamber_rounds == 1
	checks["SPEAR uses 800 RPM"] = is_equal_approx(gun.weapon_data.fireRate, 800.0) \
		and is_equal_approx(gun.weapon_data.get_fire_cooldown(), 0.075)
	checks["xps2 fitted, slx separate"] = item.get_attachment_item(AttachmentItemPD.AttachmentSlot.OPTIC).name == "EOTech XPS2" \
		and item.get_attachment_item(AttachmentItemPD.AttachmentSlot.MUZZLE) == null
	checks["6.8x51 chamber"] = gun._mechanics.peek_chamber_ammo_path() == AMMO_68.resource_path

	gun.action_secondary(false)
	await get_tree().create_timer(0.35).timeout
	var camera := gun.get_viewport().get_camera_3d()
	var optic_mount := gun.get_node("%Optic_Mount") as Marker3D
	var reticle := optic_mount.to_global(Vector3(0, 0.043571, 0.010226))
	var screen_center := camera.get_viewport().get_visible_rect().size * 0.5
	var reticle_error := camera.unproject_position(reticle).distance_to(screen_center)
	if not gun._ads.is_aiming or reticle_error >= 2.0:
		print("SPEAR ADS check: aiming=%s fov=%s reticle_error_px=%s" % [gun._ads.is_aiming, camera.fov, reticle_error])
	checks["xps2 ads alignment"] = gun._ads.is_aiming and reticle_error < 2.0
	checks["xps2 gemini eye relief"] = absf(camera.to_local(reticle).z + 0.1419) < 0.001
	gun.action_secondary(true)
	await get_tree().create_timer(0.35).timeout
	await _check_ads_after_strafing(gun, camera, optic_mount, screen_center)

	var original_mount_position := optic_mount.position
	optic_mount.position += Vector3(0.026, 0.018, -0.041)
	gun._apply_attachment_visuals()
	gun.action_secondary(false)
	await get_tree().create_timer(0.35).timeout
	var moved_reticle := optic_mount.to_global(Vector3(0, 0.043571, 0.010226))
	checks["xps2 realigns after socket moves"] = gun._ads.is_aiming \
		and camera.unproject_position(moved_reticle).distance_to(screen_center) < 2.0 \
		and absf(camera.to_local(moved_reticle).z + 0.1419) < 0.001
	gun.action_secondary(true)
	await get_tree().create_timer(0.35).timeout
	optic_mount.position = original_mount_position
	gun._apply_attachment_visuals()
	await _check_spray(gun, optic_mount)

	var trigger := gun.get_node("trigger") as Node3D
	var trigger_rest := trigger.rotation_degrees
	var finger_skeleton := gun.get_node("FirstPersonArms/Model/FirstPersonArms/Skeleton3D") as Skeleton3D
	var finger_bones := [finger_skeleton.find_bone("Base HumanRDigit21"), finger_skeleton.find_bone("Base HumanRDigit22"), finger_skeleton.find_bone("Base HumanRDigit23")]
	var finger_rest: Array[Quaternion] = []
	for bone in finger_bones:
		finger_rest.append(finger_skeleton.get_bone_pose_rotation(bone))
	var finger_tip_rest := gun.to_local(finger_skeleton.to_global(finger_skeleton.get_bone_global_pose(finger_bones[2]).origin))
	var middle_bone := finger_skeleton.find_bone("Base HumanRDigit32")
	var middle_rest := finger_skeleton.get_bone_pose_rotation(middle_bone)
	gun.set_physics_process(false)
	gun.action_primary(item, false)
	await get_tree().create_timer(0.08).timeout
	checks["SPEAR trigger pulls back on X only"] = trigger.rotation_degrees.is_equal_approx(
		trigger_rest + Vector3(-20.0, 0.0, 0.0))
	var pull_angles: Vector3 = gun.trigger_finger_pull_rotations
	var finger_pulled := true
	for joint in range(finger_bones.size()):
		var expected := finger_rest[joint] * Quaternion(Vector3.UP, deg_to_rad(pull_angles[joint]))
		finger_pulled = finger_pulled and finger_skeleton.get_bone_pose_rotation(finger_bones[joint]).is_equal_approx(expected)
	checks["all three index joints curl with the trigger"] = finger_pulled
	var finger_tip_pulled := gun.to_local(finger_skeleton.to_global(finger_skeleton.get_bone_global_pose(finger_bones[2]).origin))
	checks["trigger finger curls backward toward trigger"] = pull_angles.y > 0.0 and pull_angles.z >= 0.0 \
		and finger_tip_pulled.z > finger_tip_rest.z and finger_tip_pulled.y < finger_tip_rest.y
	checks["trigger finger keeps other fingers posed"] = finger_skeleton.get_bone_pose_rotation(middle_bone).is_equal_approx(middle_rest)
	gun.action_primary(item, true)
	gun.set_physics_process(true)
	await get_tree().create_timer(0.22).timeout
	checks["SPEAR trigger returns to rest on release"] = trigger.rotation_degrees.is_equal_approx(trigger_rest)
	var finger_restored := true
	for joint in range(finger_bones.size()):
		finger_restored = finger_restored and finger_skeleton.get_bone_pose_rotation(finger_bones[joint]).is_equal_approx(finger_rest[joint])
	checks["all three index joints return to their saved poses"] = finger_restored
	checks["fire unsuppressed"] = gun._mechanics.get_loaded_total() == 20 and gun.audio_stream_player_3d.stream == gun.sound_shoot
	gun.action_secondary(false)
	await get_tree().create_timer(0.35).timeout
	gun.reload()
	var reload_length := gun.animation_player.current_animation_length
	checks["regular reload uses the source phases"] = is_equal_approx(reload_length, 3.846665)
	checks["tactical reload allows ADS without Mastery"] = gun.is_ads_active() and gun._state == CogitoFirearm.WeaponState.RELOADING
	var mag_out_sample := 1.5
	var foley_playback := gun.get("_reload_foley_playback") as AudioStreamPlaybackPolyphonic
	if foley_playback != null:
		var clips: Dictionary = gun.get("_reload_foley")
		var probe := clips[&"button"] as AudioStreamWAV
		var first_voice := foley_playback.play_stream(probe, 0.0, -80.0)
		foley_playback.stop_stream(first_voice)
		var foley_sample := 0.8
		await get_tree().create_timer(foley_sample).timeout
		var later_voice := foley_playback.play_stream(probe, 0.0, -80.0)
		foley_playback.stop_stream(later_voice)
		# Polyphonic playback encodes the voice slot above the playback sequence number.
		checks["reload animation starts button and magazine foley"] = first_voice >= 0 and later_voice >= 0 \
			and (later_voice & 0xffffffff) == (first_voice & 0xffffffff) + 4
		await get_tree().create_timer(mag_out_sample - foley_sample).timeout
	else:
		checks["reload uses project sound when local foley is unavailable"] = gun._audio_reload.stream == gun.sound_reload and gun._audio_reload.playing
		await get_tree().create_timer(mag_out_sample).timeout
	checks["source MagHide follows committed MagOut"] = gun._mechanics.operation_phase == FirearmMechanicalState.PHASE_RELOAD_MAG_IN \
		and not magazine_visual.visible and item.get_magazine() == null
	var left_hand := left_hand_motion.get_node("Hand") as Node3D
	var hand_pose := gun.global_transform.affine_inverse() * left_hand.global_transform
	checks["support hand leaves the handguard for magazine exchange"] = hand_pose.origin.distance_to(Vector3(-0.068754, -0.037735, -0.19)) > 0.15
	checks["support fingers use the source pose away from the grip"] = arms.get_node("LeftHandPoser").grip_weight < 0.01
	var insertion_sample := 2.3
	await get_tree().create_timer(insertion_sample - mag_out_sample).timeout
	checks["replacement magazine is visible as the support hand inserts it"] = magazine_visual.visible \
		and gun._mechanics.operation_phase == FirearmMechanicalState.PHASE_RELOAD_MAG_IN
	await get_tree().create_timer(3.2 - insertion_sample).timeout
	checks["seated magazine stays visible after MagIn"] = magazine_visual.visible and item.get_magazine() != null
	await get_tree().create_timer(reload_length - 3.2 + 0.15).timeout
	checks["support hand returns after reload"] = left_hand_motion.transform.is_equal_approx(Transform3D.IDENTITY)
	checks["mag swap completes"] = gun._state == CogitoFirearm.WeaponState.IDLE \
		and gun._mechanics.get_loaded_total() == 21 and magazine_visual.visible \
		and rig.get_bone_pose_position(magazine_bone).is_zero_approx()
	checks["ADS returns to alignment after tactical reload"] = gun.is_ads_active() \
		and camera.unproject_position(optic_mount.to_global(Vector3(0, 0.043571, 0.010226))).distance_to(screen_center) < 2.0
	gun.action_secondary(true)
	await get_tree().create_timer(0.35).timeout

	item.put_away()
	while interaction.is_changing_wieldables:
		await get_tree().process_frame
	var slx_slot: InventorySlotPD
	for slot in player.inventory_data.inventory_slots:
		if slot != null and slot.inventory_item == SLX:
			slx_slot = slot
			break
	var attachment_equipment := AttachmentEquipment.new()
	attachment_equipment.bind(item, player.inventory_data)
	checks["fit slx through inventory transaction"] = slx_slot != null and InventoryMove.move(
		{"owner": player.inventory_data, "index": slx_slot.origin_index},
		{"owner": attachment_equipment, "index": &"muzzle"}, slx_slot, false, player)
	item.take_out()
	while interaction.is_changing_wieldables:
		await get_tree().process_frame
	gun = interaction.equipped_wieldable_node as CogitoFirearm
	if gun == null:
		checks["re-equipped"] = false
		_finish(local_audio)
		return
	checks["slx visual at muzzle"] = gun.bullet_point.get_children().any(
		func(node: Node) -> bool: return node.is_in_group(&"attachment_visual"))
	gun._try_fire()
	var expected_sound := gun.sound_shoot_suppressed if local_audio else gun.sound_shoot
	checks["fire with slx"] = gun._mechanics.get_loaded_total() == 20 \
		and gun.audio_stream_player_3d.stream == expected_sound and gun._flash_suppressed

	var restored := InventorySlotPD.clone_wieldable_item(item)
	checks["snapshot retains xps2 and slx"] = restored.get_attachment_item(AttachmentItemPD.AttachmentSlot.OPTIC) != null \
		and restored.get_attachment_item(AttachmentItemPD.AttachmentSlot.MUZZLE) != null

	item.put_away()
	while interaction.is_changing_wieldables:
		await get_tree().process_frame
	var detached := attachment_equipment.unequip(&"muzzle")
	checks["slx detaches"] = detached != null and detached.inventory_item == SLX
	item.take_out()
	while interaction.is_changing_wieldables:
		await get_tree().process_frame
	gun = interaction.equipped_wieldable_node as CogitoFirearm
	checks["no stale muzzle visual"] = gun != null and gun.bullet_point.get_child_count() == 0 and not gun._flash_suppressed
	if gun != null:
		await get_tree().create_timer(0.2).timeout
		await _check_empty_reload(gun)
	_finish(local_audio)


func _check_spray(gun: CogitoFirearm, socket: Node3D) -> void:
	var saved := gun._mechanics.to_save_dict()
	gun.action_secondary(false)
	await get_tree().create_timer(gun._eff_ads_time + 0.1).timeout
	var before := gun._mechanics.get_loaded_total()
	var optic := gun._optic_aim_camera.get_parent() as Node3D
	var max_socket_error := 0.0
	var max_pivot_error := 0.0
	gun.action_primary(gun._item_ref, false)
	for frame in 75:
		await get_tree().physics_frame
		max_socket_error = maxf(max_socket_error, optic.global_position.distance_to(socket.global_position))
		max_pivot_error = maxf(max_pivot_error, gun.get_grip_local_position().distance_to(gun.to_local(gun.grip_point.global_position)))
	gun.action_primary(gun._item_ref, true)
	var shots := before - gun._mechanics.get_loaded_total()
	var expected_shots := 1 + int(floor((75.0 / Engine.physics_ticks_per_second) / gun.weapon_data.get_fire_cooldown()))
	checks["spray follows the configured 800 RPM while ADS stays active"] = shots == expected_shots and gun.is_ads_active()
	print("SPEAR spray cadence: shots=%d expected=%d" % [shots, expected_shots])
	checks["spray keeps optic on the rail"] = max_socket_error < 0.0001
	checks["spray uses the fitted grip in gun coordinates"] = max_pivot_error < 0.00001
	await get_tree().create_timer(3.0).timeout
	var camera := get_viewport().get_camera_3d()
	var center := get_viewport().get_visible_rect().size * 0.5
	var reticle := socket.to_global(Vector3(0, 0.043571, 0.010226))
	checks["spray recovers the ADS placement"] = camera.unproject_position(reticle).distance_to(center) < 2.0 \
		and gun.position.distance_to(gun._eff_ads_position) < 0.002
	gun.action_secondary(true)
	await get_tree().create_timer(gun._eff_ads_time + 0.1).timeout
	gun._mechanics.restore_from_save_dict(saved)
	gun._commit_mechanics_to_item()
	gun._shoot_motion.cancel(true)
	gun._restore_ready_pose()


func _check_empty_reload(gun: CogitoFirearm) -> void:
	var skeleton := gun.get_node("FirstPersonArms/Model/FirstPersonArms/Skeleton3D") as Skeleton3D
	var catch_bone := skeleton.find_bone("mod_catch")
	var catch_rest := skeleton.get_bone_pose_rotation(catch_bone)
	gun._mechanics.reconstruct_from_total(1)
	gun._commit_mechanics_to_item()
	gun._try_fire()
	checks["bolt locks after last round"] = gun._mechanics.is_empty() and gun._mechanics.bolt_locked_open
	await get_tree().create_timer(0.2).timeout
	gun.reload()
	if gun.animation_player.current_animation != &"reload_empty":
		checks["locked bolt selects catch release"] = false
		return
	var reload_length := gun.animation_player.current_animation_length
	checks["empty reload uses source catch timing"] = is_equal_approx(reload_length, 4.846668)
	gun.animation_player.seek(3.7, true)
	gun._advance_reload_keyframes()
	checks["bolt catch lever follows its source bone"] = catch_rest.angle_to(skeleton.get_bone_pose_rotation(catch_bone)) > 0.1
	var rig := gun.get_node("WeaponControls") as Skeleton3D
	var handle_bone := rig.find_bone("ChargingHandle")
	checks["catch does not chamber a round before its event"] = gun._mechanics.bolt_locked_open and gun._mechanics.chamber_rounds == 0
	gun.animation_player.seek(3.85, true)
	gun._advance_reload_keyframes()
	checks["catch releases before chamber feed"] = not gun._mechanics.bolt_locked_open and gun._mechanics.chamber_rounds == 0
	gun.animation_player.seek(3.9, true)
	gun._advance_reload_keyframes()
	checks["chamber feed releases bolt"] = gun._mechanics.chamber_rounds == 1 and not gun._mechanics.bolt_locked_open
	var left_hand_motion := gun.get_node("Hands/LeftHandGrip/ReloadMotion") as Node3D
	gun.interrupt_reload()
	checks["cancel returns support hand to grip"] = left_hand_motion.transform.is_equal_approx(Transform3D.IDENTITY)
	checks["cancel resets rig"] = rig.get_bone_pose_position(handle_bone).is_zero_approx() \
		and gun._state == CogitoFirearm.WeaponState.IDLE and gun._mechanics.can_fire()
	gun._mechanics.reconstruct_from_total(0)
	gun._mechanics.bolt_locked_open = false
	gun._commit_mechanics_to_item()
	_seed_spare_magazine()
	gun.reload()
	checks["closed empty bolt selects charging handle"] = gun.animation_player.current_animation == &"reload_charge"
	gun.animation_player.seek(3.9, true)
	gun._advance_reload_keyframes()
	checks["charging waits for the source chamber event"] = gun._mechanics.chamber_rounds == 0
	gun.animation_player.seek(4.15, true)
	gun._advance_reload_keyframes()
	var handle := gun.get_node("WeaponControls/ChargingHandleBone/ChargingHandle") as Node3D
	var reference := gun.get_node("Hands/RightHandGrip/GripReference") as Node3D
	var ready_grip := Transform3D(Basis(Quaternion(0.003644, -0.024851, 0.172346, 0.984716).normalized()), Vector3(0.03876224, -0.1400868, 0.19092408))
	var root_motion := gun.global_transform.affine_inverse() * reference.global_transform * ready_grip.affine_inverse()
	var handle_position := root_motion.affine_inverse() * gun.to_local(handle.global_position)
	checks["charging handle follows the source pull"] = handle_position.z > 0.15
	checks["charging chambers exactly one round"] = gun._mechanics.chamber_rounds == 1
	gun.interrupt_reload()
	_check_magless_reload(gun)


func _seed_spare_magazine() -> void:
	for slot in player.inventory_data.inventory_slots:
		if slot != null and slot.inventory_item is AttachmentItemPD:
			var magazine := slot.inventory_item as AttachmentItemPD
			if magazine.attachment_slot == AttachmentItemPD.AttachmentSlot.MAGAZINE:
				magazine.push_cartridges(AMMO_68, magazine.magazine_capacity)
				return


func _check_magless_reload(gun: CogitoFirearm) -> void:
	for loaded_chamber in [false, true]:
		gun._mechanics.reconstruct_from_total(2 if loaded_chamber else 0)
		gun._mechanics.bolt_locked_open = not loaded_chamber
		gun._commit_mechanics_to_item()
		_seed_spare_magazine()
		gun.reload()
		gun.animation_player.seek(1.5, true)
		gun._advance_reload_keyframes()
		gun.interrupt_reload()
		checks["cancel after MagOut preserves absent magazine " + str(loaded_chamber)] = gun._mechanics.has_no_magazine() \
			and gun._item_ref.get_magazine() == null and gun._mechanics.chamber_rounds == (1 if loaded_chamber else 0)
		gun.reload()
		var expected := &"reload_no_mag_tactical" if loaded_chamber else &"reload_no_mag_catch"
		checks["magless recovery chooses matching clip " + str(loaded_chamber)] = gun.animation_player.current_animation == expected
		gun.animation_player.seek(gun.animation_player.current_animation_length - 0.01, true)
		gun._advance_reload_keyframes()
		gun._on_anim_finished(expected)
		checks["magless reload restores firing and magazine " + str(loaded_chamber)] = gun._mechanics.can_fire() \
			and gun._item_ref.get_magazine() != null and gun.magazine_visual.visible
	# No spare magazines: rack the loaded magazine without replaying the swap.
	for slot in player.inventory_data.inventory_slots.duplicate():
		if slot != null and slot.inventory_item is AttachmentItemPD \
				and slot.inventory_item.attachment_slot == AttachmentItemPD.AttachmentSlot.MAGAZINE:
			player.inventory_data.remove_slot_data(slot)
	gun._mechanics.reconstruct_from_total(8)
	gun._mechanics.chamber_rounds = 0
	gun._mechanics.bolt_locked_open = false
	gun._commit_mechanics_to_item()
	gun.reload()
	checks["loaded magazine without a spare selects chamber only"] = gun.animation_player.current_animation == &"chamber"
	var before := gun._mechanics.get_loaded_total()
	gun.animation_player.seek(0.7, true)
	gun._advance_reload_keyframes()
	gun._on_anim_finished(&"chamber")
	checks["racking feeds one round without adding or discarding ammo"] = gun._mechanics.can_fire() \
		and gun._mechanics.get_loaded_total() == before
	_check_core_parity_features(gun)


func _check_core_parity_features(gun: CogitoFirearm) -> void:
	var expected_clips := [
		&"ready", &"catch_idle_on", &"patrol_finger", &"equip", &"unequip",
		&"fire_pose", &"dry_fire", &"reload", &"reload_empty", &"reload_charge",
		&"reload_no_mag", &"reload_no_mag_catch", &"reload_no_mag_tactical",
		&"chamber", &"slide_release",
	]
	var has_all_clips := true
	for clip_name in expected_clips:
		has_all_clips = has_all_clips and gun.animation_player.has_animation(clip_name)
	checks["spear library has all 15 core clips"] = has_all_clips

	var skeleton := gun.get_node("FirstPersonArms/Model/FirstPersonArms/Skeleton3D") as Skeleton3D
	var catch_bone := skeleton.find_bone("mod_catch")
	var index_tip_bone := skeleton.find_bone("Base HumanRDigit23")

	gun._mechanics.reconstruct_from_total(0)
	gun._mechanics.bolt_locked_open = false
	gun._commit_mechanics_to_item()
	gun._restore_ready_pose()
	var ready_catch_rot := skeleton.get_bone_pose_rotation(catch_bone)
	var ready_index_rot := skeleton.get_bone_pose_rotation(index_tip_bone)

	gun._mechanics.bolt_locked_open = true
	gun._restore_ready_pose()
	checks["catch_idle_on poses mod_catch and locks bolt in idle"] = not gun.animation_player.is_playing() \
		and gun._shoot_motion.fire_part_locked \
		and ready_catch_rot.angle_to(skeleton.get_bone_pose_rotation(catch_bone)) > 0.1

	gun._mechanics.reconstruct_from_total(0)
	gun._mechanics.bolt_locked_open = false
	gun._commit_mechanics_to_item()
	gun._fire_cooldown = 0.0
	gun._restore_ready_pose()
	gun.action_primary(gun._item_ref, false)
	gun.action_primary(gun._item_ref, true)
	checks["dry_fire plays on empty trigger pull"] = gun.animation_player.current_animation == &"dry_fire"
	gun._on_anim_finished(&"dry_fire")

	gun._mechanics.reconstruct_from_total(5)
	gun._mechanics.chamber_rounds = 0
	gun._mechanics.bolt_locked_open = true
	gun._commit_mechanics_to_item()
	gun._restore_ready_pose()
	var before_release_total := gun._mechanics.get_loaded_total()
	var released: bool = gun.manipulate_slide()
	var selected_slide_release := released and gun.animation_player.current_animation == &"slide_release"
	gun.animation_player.seek(0.5, true)
	gun._advance_manual_slide()
	gun._on_anim_finished(&"slide_release")
	checks["manipulate_slide releases locked bolt and feeds chamber"] = selected_slide_release \
		and not gun._mechanics.bolt_locked_open and gun._mechanics.chamber_rounds == 1 \
		and gun._mechanics.get_loaded_total() == before_release_total

	gun._mechanics.reconstruct_from_total(5)
	gun._mechanics.bolt_locked_open = false
	gun._commit_mechanics_to_item()
	gun._restore_ready_pose()
	var racked: bool = gun.manipulate_slide()
	var selected_chamber := racked and gun.animation_player.current_animation == &"chamber"
	gun.animation_player.seek(0.65, true)
	gun._advance_manual_slide()
	gun._on_anim_finished(&"chamber")
	checks["manipulate_slide racks charging handle and cycles round"] = selected_chamber \
		and not gun._mechanics.bolt_locked_open and gun._mechanics.chamber_rounds == 1 \
		and gun._mechanics.get_loaded_total() == 4

	gun._is_patrol_finger_active = true
	gun._restore_ready_pose()
	checks["patrol_finger extends index finger without active playback"] = not gun.animation_player.is_playing() \
		and ready_index_rot.angle_to(skeleton.get_bone_pose_rotation(index_tip_bone)) > 0.2
	gun._is_patrol_finger_active = false
	gun._restore_ready_pose()


func _check_ads_after_strafing(gun: CogitoFirearm, camera: Camera3D, mount: Marker3D, screen_center: Vector2) -> void:
	var original_headbob: int = player.HEADBOBBLE
	player.HEADBOBBLE = 1
	var start := player.position
	Input.action_press("right")
	# Enter ADS while the camera is visibly off-center in its walk cycle.
	for frame in range(45):
		await get_tree().physics_frame
		if player.eyes.position.x > 0.02:
			break
	checks["strafe reaches a non-neutral camera before ADS"] = (
		player.position.distance_to(start) > 0.03 and player.eyes.position.x > 0.02
	)
	gun.action_secondary(false)
	await get_tree().create_timer(gun._eff_ads_time + 0.35).timeout
	checks["ADS softens camera bob while still strafing"] = (
		gun.is_ads_active() and player.eyes.position.length() < 0.011 and absf(player.main_velocity.x) > 0.5
	)
	Input.action_release("right")
	await get_tree().create_timer(0.8).timeout
	var reticle := mount.to_global(Vector3(0, 0.043571, 0.010226))
	var error_px := camera.unproject_position(reticle).distance_to(screen_center)
	checks["XPS2 re-centers after stopping without releasing ADS"] = (
		gun.is_ads_active() and error_px < 2.0 and absf(camera.to_local(reticle).z + 0.1419) < 0.001
	)
	print("XPS2 ADS after strafe error in pixels: ", error_px)
	gun.action_secondary(true)
	player.HEADBOBBLE = original_headbob
	await get_tree().create_timer(gun._eff_ads_time + 0.1).timeout


func _finish(local_audio: bool = false) -> void:
	var failures: Array = checks.keys().filter(func(key: String) -> bool: return not checks[key])
	check_result = {"passed": failures.is_empty(), "checks": checks.size(), "failures": failures, "local_audio": local_audio}
	print("SPEAR range check: ", JSON.stringify(check_result))
