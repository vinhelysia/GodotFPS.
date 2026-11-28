extends "res://Scripts/Range/shooting_range.gd"

var check_result: Dictionary = {}
var _checks: Dictionary = {}
var _wrist_errors := Vector2.INF
var _right_wrist_alignment := Vector2.ZERO
var _right_elbow_offset := Vector2.ZERO
var _right_elbow_hinge: float = 0.0
var _support_tip_extent: float = 0.0
var _receiver_rest_in_gun: Transform3D
var _skeleton: Skeleton3D
var _arms: Node3D
var _hand_output: Array[Array] = [[], []]


func _ready() -> void:
	await super._ready()
	player.set_process_input(false)
	var interaction: PlayerInteractionComponent = player.player_interaction_component
	interaction.set_process_input(false)
	interaction.set_process_unhandled_input(false)
	var item := InventorySlotPD.clone_wieldable_item(load(
		"res://Scene/Weapons/Firearms/AR/MCX-SPEAR/spear_item.tres") as WieldableItemPD)
	for supply in $SpearSupplies.get_children():
		(supply.get_node("PickupComponent") as PickupComponent).interact(interaction)
	item.player_interaction_component = interaction
	item.take_out()
	await get_tree().create_timer(0.7).timeout
	var gun := interaction.equipped_wieldable_node as CogitoFirearm
	_arms = gun.get_node("FirstPersonArms")
	_skeleton = _arms.get_node("Model/FirstPersonArms/Skeleton3D") as Skeleton3D
	_receiver_rest_in_gun = gun.global_transform.affine_inverse() * _skeleton.get_node("WeaponBone/Body").global_transform
	_skeleton.get_node("ForearmTwist").modification_processed.connect(_measure_wrists)
	_skeleton.get_node("LeftHandPoser").modification_processed.connect(_capture_hand.bind(0))
	_skeleton.get_node("RightHandPoser").modification_processed.connect(_capture_hand.bind(1))
	_checks["full first-person hierarchy"] = _skeleton.get_bone_count() == 74
	_checks["uses the normal SPEAR scene"] = gun.scene_file_path == "res://Scene/Weapons/Firearms/AR/MCX-SPEAR/spear.tscn"
	for attachment: String in ["WeaponBone", "MagazineBone", "ChargingHandleBone", "BoltBone", "TriggerBone", "CatchBone"]:
		var mount := _skeleton.get_node(attachment) as BoneAttachment3D
		_checks[attachment + " fitted to a real bone"] = mount.bone_idx >= 0 and mount.get_child_count() > 0
	for side: String in ["L", "R"]:
		var prefix := "Base Human" + side
		var chain := [prefix + "Collarbone", prefix + "Upperarm", prefix + "Forearm1",
			prefix + "Forearm2", prefix + "Forearm3", prefix + "Palm"]
		for index in range(1, chain.size()):
			var bone := _skeleton.find_bone(chain[index])
			_checks[chain[index] + " parent"] = bone >= 0 and (
				_skeleton.get_bone_parent(bone) == _skeleton.find_bone(chain[index - 1]))
	var mesh := _skeleton.get_node("ArmsMesh") as MeshInstance3D
	_checks["mesh has a skin"] = mesh.skin != null and mesh.mesh != null
	await get_tree().create_timer(0.1).timeout
	_check_wrists("ready")
	_check_weapon_parts(gun, "ready")
	for side: String in ["Left", "Right"]:
		var grip := gun.get_node("Hands/" + side + "HandGrip") as Node3D
		var saved := grip.transform
		grip.position += Vector3(0.008, -0.006, 0.004)
		grip.rotate_y(deg_to_rad(3.0))
		await get_tree().create_timer(0.05).timeout
		var target := _arms.get_node(side + "Target") as Node3D
		var marker: Node3D = _arms.left_hand if side == "Left" else _arms.right_hand
		_checks[side + " Inspector grip edit moves its IK target"] = target.global_position.distance_to(marker.global_position) < 0.0001
		_checks[side + " Inspector grip edit keeps full finger grip"] = _skeleton.get_node(side + "HandPoser").grip_weight > 0.999
		grip.transform = saved
		await get_tree().create_timer(0.05).timeout
	gun.action_secondary(false)
	await get_tree().create_timer(0.4).timeout
	_check_wrists("ADS")
	_checks["ADS remains active"] = gun.is_ads_active()
	gun.action_secondary(true)
	await get_tree().create_timer(0.4).timeout
	await _check_reload_fingers(gun)
	for clip: String in ["fire_pose", "reload", "reload_empty", "reload_charge", "reload_no_mag", "reload_no_mag_catch", "reload_no_mag_tactical", "chamber"]:
		var animation := gun.animation_player.get_animation(clip)
		gun.animation_player.play(clip)
		for phase in [0.15, 0.3, 0.5, 0.7, 0.88, 0.95]:
			gun.animation_player.seek(animation.length * phase, true)
			gun.animation_player.pause()
			await get_tree().create_timer(0.05).timeout
			_check_wrists(clip + " " + str(phase))
			_check_weapon_parts(gun, clip + " " + str(phase))
		gun.animation_player.stop()
		gun._state = CogitoFirearm.WeaponState.RELOADING
		gun.interrupt_reload()
		await get_tree().create_timer(0.05).timeout
		_check_wrists(clip + " cancelled")
	gun.animation_player.play("reload")
	gun.animation_player.seek(1.2, true)
	gun.animation_player.pause()
	gun._trigger.pull(gun.trigger_pull_rotation)
	await get_tree().create_timer(0.09).timeout
	_check_weapon_parts(gun, "trigger pulled on tilted receiver")
	gun._trigger.release_delayed(0.0)
	await get_tree().create_timer(0.09).timeout
	_check_weapon_parts(gun, "trigger released on tilted receiver")
	gun._restore_ready_pose()
	await get_tree().create_timer(0.05).timeout
	var joint := _skeleton.find_bone("Base HumanRDigit22")
	var rest := _skeleton.get_bone_pose_rotation(joint)
	gun._trigger.pull(gun.trigger_pull_rotation)
	await get_tree().create_timer(0.09).timeout
	_checks["trigger finger bends"] = rest.angle_to(_skeleton.get_bone_pose_rotation(joint)) > 0.1
	_check_weapon_parts(gun, "trigger pulled")
	gun._trigger.release_delayed(0.0)
	await get_tree().create_timer(0.09).timeout
	_checks["trigger finger restores saved pose"] = rest.angle_to(_skeleton.get_bone_pose_rotation(joint)) < 0.001
	await _check_hand_posers(gun)
	var failures: Array[String] = []
	for label: String in _checks:
		if not _checks[label]:
			failures.append(label)
	check_result = {"passed": failures.is_empty(), "checks": _checks.size(), "failures": failures}
	print("First person arms check ", JSON.stringify(check_result))
	player.set_process_input(true)
	interaction.set_process_input(true)
	interaction.set_process_unhandled_input(true)


func _measure_wrists() -> void:
	for index in 2:
		var side := "Right" if index == 0 else "Left"
		var bone := _skeleton.find_bone("Base HumanRPalm" if index == 0 else "Base HumanLPalm")
		var target := _arms.get_node(side + "Target/Palm") as Node3D
		var wrist := _skeleton.to_global(_skeleton.get_bone_global_pose(bone).origin)
		_wrist_errors[index] = wrist.distance_to(target.global_position)
	var forearm := _skeleton.get_bone_global_pose(_skeleton.find_bone("Base HumanRForearm3")).basis
	var palm := _skeleton.get_bone_global_pose(_skeleton.find_bone("Base HumanRPalm")).basis
	# Palm and forearm have different bind axes; matching their Z axes is not an anatomical check.
	var palm_rotation := (_skeleton.global_basis * palm).orthonormalized().get_rotation_quaternion()
	var target_rotation := (_arms.get_node("RightTarget/Palm") as Node3D).global_basis.orthonormalized().get_rotation_quaternion()
	_right_wrist_alignment = Vector2(forearm.x.normalized().dot(palm.x.normalized()),
		absf(palm_rotation.dot(target_rotation)))
	var shoulder_pose := _skeleton.get_bone_global_pose(_skeleton.find_bone("Base HumanRUpperarm"))
	var elbow_pose := _skeleton.get_bone_global_pose(_skeleton.find_bone("Base HumanRForearm1"))
	var wrist_pose := _skeleton.get_bone_global_pose(_skeleton.find_bone("Base HumanRPalm"))
	var gun := _arms.get_parent() as Node3D
	_support_tip_extent = 0.0
	for digit in range(1, 6):
		var tip := _skeleton.get_bone_global_pose(_skeleton.find_bone("Base HumanLDigit" + str(digit) + "3"))
		_support_tip_extent = maxf(_support_tip_extent, absf(gun.to_local(_skeleton.to_global(tip.origin)).x))
	var elbow := gun.to_local(_skeleton.to_global(elbow_pose.origin))
	var wrist := gun.to_local(_skeleton.to_global(wrist_pose.origin))
	_right_elbow_offset = Vector2(elbow.x - wrist.x, elbow.z - wrist.z)
	var bend_normal := (elbow_pose.origin - shoulder_pose.origin).cross(wrist_pose.origin - elbow_pose.origin).normalized()
	_right_elbow_hinge = (elbow_pose.basis.orthonormalized().inverse() * bend_normal).dot(Vector3.DOWN)


func _check_weapon_parts(gun: CogitoFirearm, label: String) -> void:
	var optic := gun._optic_aim_camera.get_parent() as Node3D
	var socket := gun.get_node("%Optic_Mount") as Node3D
	_checks[label + " optic follows the animated rail"] = optic.get_parent() == socket \
		and optic.global_transform.is_equal_approx(socket.global_transform)
	for entry: Array in [["MagazineBone/Magazine", "WeaponControls/MagazineBone/Magazine"],
			["ChargingHandleBone/ChargingHandle", "WeaponControls/ChargingHandleBone/ChargingHandle"],
			["BoltBone/Bolt", "WeaponControls/BoltBone/Bolt"], ["TriggerBone/Trigger", "trigger"]]:
		var mesh: Node3D = _skeleton.get_node(entry[0])
		var control: Node3D = gun.get_node(entry[1])
		var expected := control.global_transform
		if entry[1] == "trigger":
			var receiver: Node3D = _skeleton.get_node("WeaponBone/Body")
			var receiver_motion := gun.global_transform.affine_inverse() * receiver.global_transform * _receiver_rest_in_gun.affine_inverse()
			expected = gun.global_transform * receiver_motion * gun.global_transform.affine_inverse() * control.global_transform
		_checks[label + " " + entry[0] + " follows its control"] = (
			mesh.global_position.distance_to(expected.origin) < 0.0001
			and absf(mesh.global_basis.orthonormalized().get_rotation_quaternion().dot(
				expected.basis.orthonormalized().get_rotation_quaternion())) > 0.99999)


func _check_reload_fingers(gun: CogitoFirearm) -> void:
	var ready_rotations: Array = _hand_output[0].duplicate()
	gun.animation_player.play("reload")
	gun.animation_player.seek(0.27, true)
	gun.animation_player.pause()
	await get_tree().create_timer(0.08).timeout
	_checks["source fingers take over after releasing handguard"] = _skeleton.get_node("LeftHandPoser").grip_weight < 0.01
	for digit in range(1, 6):
		var largest := 0.0
		for joint in range(1, 4):
			var entry := (digit - 1) * 3 + joint
			largest = maxf(largest, (ready_rotations[entry] as Quaternion).angle_to(_hand_output[0][entry]))
		_checks["left finger " + str(digit) + " changes its ready pose"] = largest > 0.1
		if digit > 1:
			var entry := (digit - 1) * 3 + 2
			var delta := (ready_rotations[entry] as Quaternion).inverse() * (_hand_output[0][entry] as Quaternion)
			_checks["left finger " + str(digit) + " opens on the imported curl axis"] = delta.y < -0.08 \
				and absf(delta.y) > 4.0 * maxf(absf(delta.x), absf(delta.z))
	gun._restore_ready_pose()
	await get_tree().create_timer(0.08).timeout


func _check_wrists(label: String) -> void:
	if label in ["ready", "ADS"]:
		_checks[label + " support fingers wrap close to the handguard"] = _support_tip_extent < 0.055
	_checks[label + " wrist contact"] = _wrist_errors.x < 0.003 and _wrist_errors.y < 0.003
	# The source reload bends the wrist; allow up to 60 degrees while keeping the ready calibration stricter.
	_checks[label + " right wrist does not fold backwards"] = _right_wrist_alignment.x > (0.5 if label.begins_with("reload") or label.begins_with("chamber") else 0.8)
	_checks[label + " right wrist keeps the authored grip rotation"] = _right_wrist_alignment.y > 0.99999
	_checks[label + " right elbow stays right of and behind the wrist"] = _right_elbow_offset.x > 0.015 and _right_elbow_offset.y > 0.15
	_checks[label + " right elbow bends on its anatomical hinge"] = _right_elbow_hinge > 0.95


func _capture_hand(hand: int) -> void:
	var prefix := "Base HumanL" if hand == 0 else "Base HumanR"
	var names := PackedStringArray([prefix + "Palm"])
	for digit in range(1, 6):
		for joint in range(1, 4):
			names.append(prefix + "Digit" + str(digit) + str(joint))
	_hand_output[hand].clear()
	for bone_name in names:
		_hand_output[hand].append(_skeleton.get_bone_pose_rotation(_skeleton.find_bone(bone_name)))


func _check_hand_posers(gun: CogitoFirearm) -> void:
	_arms.blend_weapon_grips = false
	var left: SkeletonModifier3D = _skeleton.get_node("LeftHandPoser")
	var right: SkeletonModifier3D = _skeleton.get_node("RightHandPoser")
	var support: FirearmGripPose = left.grip_pose
	var secondary: FirearmGripPose = left.second_grip_pose
	var right_grip: FirearmGripPose = right.grip_pose
	var contact: Node3D = left.ik_target
	var source := _skeleton.get_bone_pose_rotation(_skeleton.find_bone("Base HumanLDigit32"))
	var thumb_tip := _skeleton.get_bone_pose_rotation(_skeleton.find_bone("Base HumanLDigit12"))
	var pose_a := FirearmGripPose.new()
	var pose_b := FirearmGripPose.new()
	for index in 16:
		pose_a.rotations.append(Quaternion(Vector3.RIGHT, 0.4))
		pose_b.rotations.append(Quaternion(Vector3.UP, 0.7))
	left.grip_pose = pose_a
	left.second_grip_pose = null
	left.ik_pose = null
	left.grip_weight = 0.0
	await get_tree().create_timer(0.05).timeout
	_check_rotation("zero grip weight preserves animation", _hand_output[0][8], source)
	left.grip_weight = 1.0
	await get_tree().create_timer(0.05).timeout
	_check_rotation("full grip weight applies grip", _hand_output[0][8], pose_a.rotations[8])
	left.grip_weight = 0.5
	await get_tree().create_timer(0.05).timeout
	_check_rotation("partial grip uses normalized lerp", _hand_output[0][8],
		left.normalized_lerp(source, pose_a.rotations[8], 0.5))
	left.grip_weight = 1.0
	left.poser_weight = 0.5
	await get_tree().create_timer(0.05).timeout
	_check_rotation("poser weight blends the final output", _hand_output[0][8],
		left.normalized_lerp(source, pose_a.rotations[8], 0.5))
	left.poser_weight = 1.0
	left.second_grip_pose = pose_b
	left.grip_blend = 0.35
	await get_tree().create_timer(0.05).timeout
	_check_rotation("GripBlender combines two grips", _hand_output[0][8],
		left.normalized_lerp(pose_a.rotations[8], pose_b.rotations[8], 0.35))
	left.second_grip_pose = null
	left.only_palm = true
	await get_tree().create_timer(0.05).timeout
	_check_rotation("onlyPalm includes the thumb base", _hand_output[0][1], pose_a.rotations[1])
	_check_rotation("onlyPalm leaves the third entry untouched", _hand_output[0][2], thumb_tip)
	left.only_palm = false
	var target := Node3D.new()
	add_child(target)
	target.global_position = (_arms.get_node("LeftTarget/Palm") as Node3D).global_position
	left.ik_target = target
	left.ik_pose = pose_b
	await get_tree().create_timer(0.05).timeout
	_check_rotation("near IK target applies interaction pose", _hand_output[0][8], pose_b.rotations[8])
	target.position.x += 0.3
	await get_tree().create_timer(0.05).timeout
	_check_rotation("far IK target preserves the grip", _hand_output[0][8], pose_a.rotations[8])
	_checks["IK distance blend boundaries"] = is_equal_approx(left.get_ik_weight(0.01), 1.0) \
		and is_zero_approx(left.get_ik_weight(0.15)) and is_equal_approx(left.get_ik_weight(0.08), 0.5)
	left.ik_target = contact
	left.ik_pose = null
	target.queue_free()
	right.grip_pose = pose_a
	gun._trigger.pull(gun.trigger_pull_rotation)
	await get_tree().create_timer(0.09).timeout
	for entry in [5, 6]:
		var name := "Base HumanRDigit2" + str(entry - 3)
		_check_rotation("trigger mask keeps " + name, _hand_output[1][entry],
			_skeleton.get_bone_pose_rotation(_skeleton.find_bone(name)))
	_check_rotation("trigger mask still grips the index base", _hand_output[1][4], pose_a.rotations[4])
	right.grip_pose = right_grip
	gun._trigger.release_delayed(0.0)
	var malformed := FirearmGripPose.new()
	left.grip_pose = malformed
	await get_tree().create_timer(0.09).timeout
	_check_rotation("incomplete pose preserves the animation", _hand_output[0][8], source)
	_check_rotation("antipodal quaternion blend stays normalized",
		left.normalized_lerp(Quaternion.IDENTITY, Quaternion(0, 0, 0, -1), 0.5), Quaternion.IDENTITY)
	_check_rotation("Unity Lerp follows the normalized linear quarter point",
		left.normalized_lerp(Quaternion.IDENTITY, Quaternion(0, 1, 0, 0), 0.25),
		Quaternion(0, 0.316227766, 0, 0.948683298))
	left.grip_pose = support
	left.second_grip_pose = secondary
	left.reset_pose()
	_arms.blend_weapon_grips = true
	gun._mechanics.reconstruct_from_total(5)
	gun._commit_mechanics_to_item()
	gun.reload()
	_checks["live production reload starts"] = gun._state == CogitoFirearm.WeaponState.RELOADING
	await get_tree().create_timer(gun.animation_player.current_animation_length * 0.22).timeout
	_checks["reload releases support grip to animation"] = left.grip_weight < 0.01
	gun.interrupt_reload()
	_checks["cancel restores grip and clears interaction pose"] = is_equal_approx(left.grip_weight, 1.0) \
		and left.ik_pose == null and gun._state == CogitoFirearm.WeaponState.IDLE
	gun.reload()
	await get_tree().create_timer(gun.animation_player.current_animation_length + 0.1).timeout
	_checks["tactical reload restores grip after completion"] = gun._state == CogitoFirearm.WeaponState.IDLE \
		and is_equal_approx(left.grip_weight, 1.0) and left.ik_pose == null and gun._mechanics.can_fire()
	gun._mechanics.reconstruct_from_total(0)
	gun._mechanics.bolt_locked_open = true
	gun._commit_mechanics_to_item()
	gun.reload()
	_checks["empty reload selects the authored hand track"] = gun.animation_player.current_animation == "reload_empty"
	await get_tree().create_timer(gun.animation_player.current_animation_length + 0.1).timeout
	_checks["empty reload restores grip after completion"] = gun._state == CogitoFirearm.WeaponState.IDLE \
		and is_equal_approx(left.grip_weight, 1.0) and left.ik_pose == null and gun._mechanics.can_fire()
	gun._mechanics.reconstruct_from_total(gun._mechanics.magazine_capacity + gun._mechanics.chamber_capacity)
	gun._commit_mechanics_to_item()


func _check_rotation(label: String, actual: Quaternion, expected: Quaternion) -> void:
	_checks[label] = absf(actual.normalized().dot(expected.normalized())) > 0.99999
