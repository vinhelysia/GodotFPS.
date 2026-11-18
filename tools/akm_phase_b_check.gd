extends "res://Scripts/Range/shooting_range.gd"
## Integration checks for the actual AK47 scene and its post-modifier output.

var check_result: Dictionary = {}
var _checks := 0
var _failures: Array[String] = []
var _contacts: Dictionary = {}
var _gun


func _ready() -> void:
	await super._ready()
	player.set_process_input(false)
	player.player_interaction_component.set_process_input(false)
	player.player_interaction_component.set_process_unhandled_input(false)
	player.get_node("Body/Neck/Head/Wieldables").set_process(false)
	var item := InventorySlotPD.clone_wieldable_item(load("res://Scene/Weapons/Firearms/AR/AK47/Ak-47_Wieldable.tres"))
	item.player_interaction_component = player.player_interaction_component
	item.take_out()
	await get_tree().create_timer(0.8).timeout
	_gun = player.player_interaction_component.equipped_wieldable_node
	_check(_gun != null and _gun.name == &"Ak47", "Production AK47 UID/root contract")
	if _gun == null:
		return
	_check(_gun.weapon_data.get_fire_cooldown() == 0.1, "600 RPM remains owned by weapon data")
	_check(_gun._mechanics.get_loaded_total() == 31, "Steel30 pilot starts 30+1")
	_check(_gun.sound_shoot != null and _gun.sound_shoot_suppressed != null and not _gun.foley.is_empty(), "Dedicated AKM normal/suppressed/foley resources")
	var skeleton: Skeleton3D = _gun.get_node("FirstPersonArms/Model/FirstPersonArms/Skeleton3D")
	skeleton.get_node("ForearmTwist").modification_processed.connect(_capture_contact)
	var mount: Node3D = skeleton.get_node("WeaponBone")
	_check(_gun.bullet_point.get_parent() == mount and _gun.grip_point.get_parent() == mount
		and _gun.get_node("%Optic_Mount").get_parent() == mount, "Muzzle/grip/optic inherit the receiver")
	var trigger: Node3D = mount.get_node("TriggerMotion")
	var trigger_rest := trigger.position
	var ready_mount: Transform3D = mount.transform
	for clip: StringName in [&"ready", &"reload", &"reload_empty", &"chamber", &"load_one"]:
		var anim: Animation = _gun.animation_player.get_animation(clip)
		for fraction in [0.0, 0.35, 0.7, 0.95]:
			_gun.animation_player.play(clip)
			_gun.animation_player.seek(anim.length * fraction, true)
			_gun.animation_player.pause()
			await get_tree().process_frame
			await get_tree().process_frame
			_check(not _contacts.is_empty() and _contacts.get("R", 1.0) < 0.006 and _contacts.get("L", 1.0) < 0.006,
				str(clip) + " post-modifier wrist contact @" + str(fraction))
			_check(trigger.position.distance_to(trigger_rest) < 0.0001,
				str(clip) + " trigger pivot stays welded to receiver @" + str(fraction))
			_check(mount.get_node("Rig/CarrierMotion").position.distance_to(_gun.get_node("Rig/Bolt").position) < 0.0001,
				str(clip) + " visible carrier receives local actuator motion @" + str(fraction))
			_check(_gun.to_local(_gun.grip_point.global_position).distance_to(_gun.get_grip_local_position()) < 0.0001,
				str(clip) + " recoil pivot remains weapon-local @" + str(fraction))
	_gun._restore_ready_pose()
	await get_tree().process_frame
	_check(mount.transform.origin.distance_to(ready_mount.origin) < 0.001, "Ready restores receiver after mechanical clips")
	_gun.animation_player.play(&"reload")
	_gun.animation_player.seek(_gun.animation_player.current_animation_length * 0.55, true)
	_gun.animation_player.pause()
	await get_tree().process_frame
	await get_tree().process_frame
	var incoming: MeshInstance3D = mount.get_node("Rig/ReplacementMagazineMotion/ReplacementMagazine")
	var palm_marker: Node3D = _gun.get_node("FirstPersonArms/LeftTarget/Palm")
	var bounds := incoming.get_aabb()
	var local_palm := incoming.to_local(palm_marker.global_position)
	var nearest := local_palm.clamp(bounds.position, bounds.end)
	_check(incoming.to_global(nearest).distance_to(palm_marker.global_position) < 0.085,
		"Incoming steel magazine follows the reloading hand, not a static spare socket")
	_gun._trigger.pull(-14.8)
	await get_tree().create_timer(0.1).timeout
	_check(absf(trigger.rotation_degrees.x + 14.8) < 0.05 and trigger.position.distance_to(trigger_rest) < 0.0001,
		"Visible trigger pulls backward while the receiver is tilted")
	_gun._trigger.release_delayed(0.0)
	await get_tree().create_timer(0.1).timeout
	_gun._restore_ready_pose()
	_gun._fire_cooldown = 0.0
	var before: int = _gun._mechanics.get_loaded_total()
	_gun._trigger_held = true
	for tick in 30:
		await get_tree().physics_frame
	_gun._trigger_held = false
	var burst_count: int = before - _gun._mechanics.get_loaded_total()
	_check(burst_count >= 5 and burst_count <= 6, "Fire pose does not block a 600 RPM burst")
	await get_tree().create_timer(0.2).timeout
	_gun._mechanics.reconstruct_from_total(1)
	_gun._commit_mechanics_to_item()
	_gun._fire_cooldown = 0.0
	_gun._try_fire()
	_check(_gun._mechanics.get_loaded_total() == 0 and not _gun._mechanics.bolt_locked_open,
		"Last AKM shot returns closed, no inherited SPEAR bolt catch")
	await get_tree().create_timer(0.2).timeout
	_gun._mechanics.reconstruct_from_total(31)
	_gun._commit_mechanics_to_item()
	_check(_gun.manipulate_slide(), "Manual chamber operation starts")
	await get_tree().create_timer(2.1).timeout
	_check(_gun._state == CogitoFirearm.WeaponState.IDLE and _gun._mechanics.get_loaded_total() == 30
		and _gun._mechanics.chamber_rounds == 1, "Manual rack ejects exactly one live round and feeds once")
	_gun._mechanics.reconstruct_from_total(0)
	_gun._commit_mechanics_to_item()
	_gun._fire_cooldown = 0.0
	_gun.action_primary(item, false)
	await get_tree().create_timer(0.5).timeout
	_check(_gun._mechanics.get_loaded_total() == 0 and _gun._state == CogitoFirearm.WeaponState.IDLE, "Dry fire does not create ammunition")
	var old_shells: Array[int] = []
	for shell in get_tree().get_nodes_in_group(&"shell_casings"):
		old_shells.append(shell.get_instance_id())
	_check(_gun.manipulate_slide(), "Empty manual rack starts")
	await get_tree().create_timer(2.1).timeout
	var phantom_shell := false
	for shell in get_tree().get_nodes_in_group(&"shell_casings"):
		phantom_shell = phantom_shell or not old_shells.has(shell.get_instance_id())
	_check(not phantom_shell and _gun._mechanics.get_loaded_total() == 0, "Empty manual rack does not invent a cartridge/casing")
	_gun._restore_ready_pose()
	for optic_path: String in ["res://Scene/Items/Attachments/elcan_specter_item.tres", "res://Scene/Items/Attachments/tac30_scope_item.tres"]:
		var scoped_item := InventorySlotPD.clone_wieldable_item(load("res://Scene/Weapons/Firearms/AR/AK47/Ak-47_Wieldable.tres"))
		var attachments := scoped_item.get_attachments()
		attachments[0] = optic_path
		scoped_item.set_attachments(attachments)
		scoped_item.player_interaction_component = player.player_interaction_component
		scoped_item.take_out()
		await get_tree().create_timer(1.3).timeout
		_gun = player.player_interaction_component.equipped_wieldable_node
		_gun.action_secondary(false)
		await get_tree().create_timer(0.5).timeout
		var scope = _gun._ads._get_scope_controller()
		# Legacy ELCAN uses its authored ADS offset; only TAC30 supplies an AimCamera marker.
		var has_aim_reference := _gun._optic_aim_camera != null or optic_path.ends_with("elcan_specter_item.tres")
		_check(_gun.is_ads_active() and has_aim_reference and scope != null and scope._render_requested,
			optic_path.get_file() + " nested optic ADS/PiP request")
		_gun.action_secondary(true)
		await get_tree().create_timer(0.4).timeout
	check_result = {"passed": _failures.is_empty(), "checks": _checks, "failures": _failures, "contacts": _contacts}
	print("AKM core check: ", JSON.stringify(check_result))


func _capture_contact() -> void:
	if not is_instance_valid(_gun):
		return
	var skeleton: Skeleton3D = _gun.get_node("FirstPersonArms/Model/FirstPersonArms/Skeleton3D")
	for side: String in ["R", "L"]:
		var palm := skeleton.find_bone("Base Human" + side + "Palm")
		var target: Node3D = _gun.get_node("FirstPersonArms/" + ("RightTarget" if side == "R" else "LeftTarget") + "/Palm")
		_contacts[side] = skeleton.to_global(skeleton.get_bone_global_pose(palm).origin).distance_to(target.global_position)


func _check(ok: bool, message: String) -> void:
	_checks += 1
	if not ok:
		_failures.append(message)
