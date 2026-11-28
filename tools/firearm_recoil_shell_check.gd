extends "res://Scripts/Range/shooting_range.gd"

const SPEAR := "res://Scene/Weapons/Firearms/AR/MCX-SPEAR/spear_item.tres"
var check_result: Dictionary = {}
var _checks := 0
var _failures: Array[String] = []
var _launches: Dictionary = {}


func _ready() -> void:
	await super._ready()
	player.set_process_input(false)
	player.get_node("Body/Neck/Head/Wieldables").set_process(false)
	var interaction: PlayerInteractionComponent = player.player_interaction_component
	interaction.set_process_input(false)
	interaction.set_process_unhandled_input(false)

	for entry in WEAPONS:
		await _check_weapon(entry[1])
	await _check_weapon(SPEAR)
	check_result = {"checks": _checks, "failures": _failures, "passed": _failures.is_empty(), "launches": _launches}
	print("Firearm recoil and shell check: ", JSON.stringify(check_result))


func _check_weapon(path: String) -> void:
	var interaction: PlayerInteractionComponent = player.player_interaction_component
	var item := InventorySlotPD.clone_wieldable_item(load(path) as WieldableItemPD)
	item.player_interaction_component = interaction
	item.take_out()
	var arriving := interaction.equipped_wieldable_node as CogitoFirearm
	_check(arriving != null and interaction.is_changing_wieldables and arriving._wield_tween.is_running()
		and not arriving.animation_player.is_playing(), item.name + " equips with a tween and locks input")
	for frame in range(100):
		if not interaction.is_changing_wieldables:
			break
		await get_tree().create_timer(0.025).timeout

	var gun := interaction.equipped_wieldable_node as CogitoFirearm
	_check(gun != null and gun._item_ref == item, item.name + " equips")
	if gun == null or gun._item_ref != item:
		return
	_check(gun.position.is_equal_approx(gun.default_position), item.name + " reaches its authored ready pose")
	var container := gun.get_parent()
	container.reset_motion()
	player.is_sprinting = true
	player.main_velocity.x = player.SPRINTING_SPEED
	container._process(0.2)
	player.is_sprinting = false
	player.main_velocity.x = 0.0
	await container._sprint_pose_tween.finished
	_check(container._sprint_pose_position.is_equal_approx(gun.sprint_position_offset)
		and container._sprint_pose_rotation.is_equal_approx(gun.sprint_rotation_offset_deg),
		item.name + " reaches sprint pose through the shared tween")
	container._process(0.2)
	await container._sprint_pose_tween.finished
	_check(container._sprint_pose_position.is_zero_approx(), item.name + " leaves the sprint pose")
	container.reset_motion()
	var native := gun._shoot_motion.native_model
	_check(native != null and native.profile.is_valid(), item.name + " uses a valid native recoil profile")
	var camera := get_viewport().get_camera_3d()
	var is_bolt_action := gun.weapon_data.manual_cycle_required
	var ads_eye_before := Vector3.ZERO
	if is_bolt_action:
		gun.action_secondary(false)
		await get_tree().create_timer(gun._eff_ads_time + 0.1).timeout
		_check(gun.is_ads_active() and gun._optic_aim_camera != null, "M700 aims through TAC30 before firing")
		var scope := gun._ads._get_scope_controller()
		_check(scope != null and scope._render_requested
			and scope._scope_vp.render_target_update_mode == SubViewport.UPDATE_ALWAYS,
			"M700 PiP renders through the nested optic")
		if gun._optic_aim_camera != null:
			ads_eye_before = camera.to_local(gun._optic_aim_camera.global_position)

	for shell in get_tree().get_nodes_in_group(&"shell_casings"):
		shell.queue_free()
	await get_tree().process_frame
	var rounds := gun._mechanics.get_loaded_total()
	gun._try_fire()
	_check(gun._mechanics.get_loaded_total() == rounds - 1 and native != null
		and native.rotation.force.x < 0.0 and native.position.force.y > 0.0,
		item.name + " fires with native rotation and translation impulses")
	_check(get_tree().get_nodes_in_group(&"shell_casings").is_empty(), item.name + " waits for its ejection event")

	if is_bolt_action:
		await get_tree().create_timer(gun._get_shoot_visual_duration() * 0.5).timeout
		_check(gun._mechanics.has_spent_case() and get_tree().get_nodes_in_group(&"shell_casings").is_empty(),
			"M700 retains the case through the shot window")

	var shells: Array[Node] = []
	for frame in range(60):
		await get_tree().physics_frame
		shells = get_tree().get_nodes_in_group(&"shell_casings")
		if not shells.is_empty():
			break
	var casing := shells.front() as ShellCasingFx if not shells.is_empty() else null
	_check(shells.size() == 1 and casing != null, item.name + " spawns one casing")
	if casing != null:
		await get_tree().physics_frame
		var launch := camera.global_basis.orthonormalized().inverse() * (casing.linear_velocity - casing.player_velocity)
		_launches[item.name] = str(launch)
		if is_bolt_action:
			_check(gun.shell_ejection_profile != null and casing.ejection_profile == gun.shell_ejection_profile
				and launch.x > 3.0 and launch.z < 0.0,
				"M700 uses its calibrated shell ejection profile and ejects right and forward in ADS")
		else:
			_check(gun.shell_ejection_profile != null and casing.ejection_profile == gun.shell_ejection_profile
				and launch.x > 2.75 and launch.z < 0.6,
				item.name + " clears the port toward screen right")
			if gun.weapon_data is Pistol_Resource:
				_check(launch.y > 1.4, "USP ejects upward and right")
			else:
				_check(absf(launch.y) < launch.x * 0.5, item.name + " ejects mostly sideways")
		if path == SPEAR:
			var model := casing.get_node("CasingModel") as Node3D
			var mesh := model.find_children("*", "MeshInstance3D", true, false).front() as MeshInstance3D
			var shape := casing.get_node("CollisionShape3D") as CollisionShape3D
			var mesh_bounds := (casing.global_transform.affine_inverse() * mesh.global_transform) * mesh.get_aabb()
			var length := mesh_bounds.size.z
			_check(length > 0.06 and length < 0.07 and absf((shape.shape as CylinderShape3D).height - length) < 0.003,
				"SPEAR mesh and collider are both approximately 6.4 cm long")
			_check(casing.global_basis.z.dot(camera.global_basis.z) > 0.7,
				"SPEAR casing mouth starts facing away from the player")
		else:
			var mesh := casing.find_children("*", "MeshInstance3D", true, false).front() as MeshInstance3D
			var collider := casing.get_node("CollisionShape3D") as CollisionShape3D
			var bounds := mesh.transform * mesh.get_aabb()
			var expected_length := 0.064 if is_bolt_action else (0.025 if gun.weapon_data is Pistol_Resource else 0.04)
			_check(casing.global_basis.get_scale().is_equal_approx(Vector3.ONE)
				and absf(bounds.size[bounds.size.max_axis_index()] - expected_length) < 0.001
				and absf((collider.shape as CylinderShape3D).height - expected_length) < 0.001,
				item.name + " spawns its authored casing size without inheriting viewmodel scale")
	if is_bolt_action:
		for frame in range(120):
			if gun._state == CogitoFirearm.WeaponState.IDLE:
				break
			await get_tree().physics_frame
		_check(gun.is_ads_active() and gun._optic_aim_camera != null
			and camera.to_local(gun._optic_aim_camera.global_position).distance_to(ads_eye_before) < 0.002,
			"M700 returns to the same TAC30 eye point after the ejection and bolt cycle")
		gun.action_secondary(true)
	item.put_away()
	_check(interaction.is_changing_wieldables and gun._wield_tween.is_running()
		and not gun.animation_player.is_playing(), item.name + " holsters with a tween before removal")
	for frame in range(100):
		if not interaction.is_changing_wieldables:
			break
		await get_tree().create_timer(0.025).timeout


func _check(ok: bool, label: String) -> void:
	_checks += 1
	if not ok:
		_failures.append(label)
