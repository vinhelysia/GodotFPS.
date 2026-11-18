extends Node3D
## Runs production recoil, player and firearms without touching saves or gameplay loot.

const ITEMS := [
	"res://Scene/Weapons/Firearms/AR/AK47/Ak-47_Wieldable.tres",
	"res://Scene/Weapons/Firearms/Pistol/USP/usp_w.tres",
	"res://Scene/Weapons/Firearms/Bolt-action/M700/M700_Wieldable.tres",
]

var check_result: Dictionary = {}
var _checks: int = 0
var _failures: Array[String] = []
var player: CogitoPlayer
var gun: CogitoFirearm
var recoil: Node3D


func _ready() -> void:
	_check_spring()
	player = load("res://Scene/Player/cogito_player.tscn").instantiate() as CogitoPlayer
	add_child(player)
	player.set_physics_process(false)
	player.set_process(false)
	player.set_process_input(false)
	player.get_node("PlayerLean").set_physics_process(false)
	player.get_node("Body/Neck/Head/Wieldables").set_process(false)
	CogitoSceneManager._current_scene_root_node = self
	await get_tree().process_frame
	player.is_movement_paused = false
	player.is_showing_ui = false
	recoil = player.get_node("Body/Neck/Head/CameraRecoil")
	recoil.set_process(false)
	_check_camera()
	gun = _equip(ITEMS[0])
	await gun.wait_for_wield_transition()
	await _check_mouse_sway()
	_check_shots()
	await _check_ads_and_auto()
	await _check_interrupted_reload_and_reequip()
	gun.unequip()
	_check(recoil.current_rotation == Vector3.ZERO and gun._shoot_motion.rotation_spring.current == Vector3.ZERO,
		"Unequip clears camera and gun state")
	gun.queue_free()
	await get_tree().process_frame
	gun = _equip(ITEMS[1])
	await gun.wait_for_wield_transition()
	await _check_slide()
	gun.unequip()
	gun.queue_free()
	await get_tree().process_frame
	gun = _equip(ITEMS[2])
	await gun.wait_for_wield_transition()
	await _check_bolt()
	gun.unequip()
	gun.queue_free()
	var visual_result := await _capture_preview()
	check_result = {"passed": _failures.is_empty(), "checks": _checks, "failures": _failures}
	check_result["visual"] = visual_result
	print("Recoil check: %s %s" % ["PASS" if _failures.is_empty() else "FAIL", JSON.stringify(check_result)])


func _check_mouse_sway() -> void:
	var wieldables := player.get_node("Body/Neck/Head/Wieldables")
	wieldables._process(0.0)
	wieldables.reset_motion()
	player.mouse_movement.emit(Vector2(20, -10))
	wieldables._apply_combined_motion()
	_check(wieldables.position.is_equal_approx(Vector3(20, -10, 0) * (0.00035 / 3.0)),
		"Mouse sway has the reduced hipfire gain")
	player.mouse_movement.emit(Vector2(1000, -500))
	wieldables._apply_combined_motion()
	_check(is_equal_approx(wieldables.position.length(), 0.02), "Fast mouse input is capped at 20 mm in hipfire")
	gun.action_secondary(false)
	wieldables._apply_combined_motion()
	_check(gun.is_ads_active() and is_equal_approx(wieldables.position.length(), 0.008),
		"ADS caps that same mouse swing at 8 mm")
	gun.action_secondary(true)
	var previous: Vector3 = wieldables._sway_offset
	wieldables._process(0.35)
	_check(wieldables._sway_offset.dot(previous) > 0.0 and wieldables._sway_offset.length() < previous.length() * 0.2,
		"Mouse sway settles without reversing after a long frame")
	wieldables.reset_motion()
	await get_tree().create_timer(gun._eff_ads_time + 0.05).timeout


func _check_spring() -> void:
	var spring := RecoilSpring.new()
	spring.add_impulse(Vector3(1, 2, 3))
	spring.advance(0.1, 5.0, 5.0)
	_check(spring.current.is_equal_approx(Vector3(1, 2, 3) * 0.1 * exp(-0.5)), "Critical spring matches analytical displacement")
	_check(spring.velocity.is_equal_approx(Vector3(1, 2, 3) * 0.5 * exp(-0.5)), "Critical spring matches analytical velocity")
	spring.reset()
	spring.add_impulse(Vector3.RIGHT)
	spring.advance(0.5, 2.0, 4.0)
	_check(absf(spring.current.x - (exp(-1.0) - exp(-2.0)) / 2.0) < 0.000001
		and absf(spring.velocity.x - (2.0 * exp(-2.0) - exp(-1.0))) < 0.000001,
		"Unequal spring rates match the analytical displacement and derivative")
	for rates in [Vector2(10, 6), Vector2(20, 40), Vector2(5, 5)]:
		var reference := _sample_burst(120, rates)
		for fps in [30, 60]:
			var sample := _sample_burst(fps, rates)
			_check(sample[0].distance_to(reference[0]) < 0.00001 and sample[1].distance_to(reference[1]) < 0.00001,
				"%s burst response agrees at %d/120 FPS" % [rates, fps])
	spring.reset()
	spring.kick(Vector3(0.01, 0.02, 0.1), 20, 40)
	spring.advance(log(2.0) / 20.0, 20, 40)
	_check(spring.current.is_equal_approx(Vector3(0.01, 0.02, 0.1)), "Isolated kick reaches authored peak")
	spring.advance(5.0, 20, 40)
	_check(spring.current == Vector3.ZERO and spring.velocity == Vector3.ZERO, "Spring settles exactly without pose drift")
	spring.add_impulse(Vector3(INF, 0, 0))
	spring.advance(-1.0, 20, 40)
	_check(spring.current == Vector3.ZERO and spring.velocity == Vector3.ZERO, "Invalid impulse and negative time leave finite state")


func _sample_burst(fps: int, rates: Vector2) -> Array[Vector3]:
	var spring := RecoilSpring.new()
	for frame in int(fps * 0.5):
		if frame % int(fps * 0.1) == 0 and frame < fps * 0.4:
			spring.add_impulse(Vector3(0.7, -0.2, 0.1))
		spring.advance(1.0 / fps, rates.x, rates.y)
	return [spring.current, spring.velocity]


func _check_camera() -> void:
	var head := recoil.get_parent() as Node3D
	var body := player.get_node("Body") as Node3D
	var camera := head.get_node("Eyes/Camera") as Camera3D
	head.position.x = 0.3
	head.rotation = Vector3(0, 0, 0.2)
	var lean_pose := head.transform
	var aim_pose: Transform3D = recoil.get_aim_transform(camera)
	recoil.add_trauma(1.0)
	recoil._shake_time = 0.17
	recoil._apply_shake()
	_check(head.transform.is_equal_approx(lean_pose), "Camera shake never moves the gameplay Head or gun parent")
	_check(recoil.get_aim_transform(camera).is_equal_approx(aim_pose), "Aim transform excludes camera presentation shake")
	_check(not camera.global_transform.is_equal_approx(aim_pose), "Presentation camera still visibly shakes")
	recoil.set_recoil(Vector3(0.07, 0, 0))
	recoil.recoil_fire(false)
	recoil._process(0.05)
	_check(head.rotation.x > 0.0 and is_equal_approx(head.rotation.z, 0.2) and is_zero_approx(body.rotation.y),
		"Recoil adds pitch without changing lean or adding lean-dependent yaw")
	head.rotation.x -= 0.1 # Mouse compensation while recoil is returning.
	for frame in 600:
		recoil._process(1.0 / 60.0)
	_check(absf(head.rotation.x + 0.1) < 0.00001, "Recovery preserves intervening mouse movement")
	recoil.reset_recoil()
	head.rotation.x = deg_to_rad(89.0) - 0.00001
	var limited_pitch := head.rotation.x
	recoil.recoil_fire(false)
	recoil._process(0.1)
	_check(head.rotation.x <= deg_to_rad(89.0) + 0.000001, "Recoil respects the player pitch limit")
	for frame in 600:
		recoil._process(1.0 / 60.0)
	_check(absf(head.rotation.x - limited_pitch) < 0.00001, "Pitch limit does not recover unapplied recoil")
	recoil.reset_recoil()
	head.position.x = 0.0
	head.rotation = Vector3.ZERO
	body.rotation = Vector3.ZERO


func _equip(path: String) -> CogitoFirearm:
	var item := InventorySlotPD.clone_item_for_snapshot(load(path) as InventoryItemPD) as WieldableItemPD
	var firearm := item.wieldable_scene.instantiate() as CogitoFirearm
	# This fixture retains the analytic spring path; native AK uses eft_recoil_check.
	firearm.native_recoil_profile = null
	player.get_node("Body/Neck/Head/Wieldables").add_child(firearm)
	firearm.item_reference = item
	firearm.equip(player.player_interaction_component)
	firearm.show()
	firearm.set_physics_process(false)
	firearm.set_process(false)
	return firearm


func _rounds() -> Array[FirearmProjectile]:
	var rounds: Array[FirearmProjectile] = []
	for child in get_children():
		if child is FirearmProjectile and not child.is_queued_for_deletion():
			rounds.append(child)
	return rounds


func _check_shots() -> void:
	var first_context := gun._build_fire_context()
	var initial_charge := gun._item_ref.charge_current
	gun._try_fire()
	var rounds := _rounds()
	_check(not rounds.is_empty() and gun._item_ref.charge_current == initial_charge - 1, "Confirmed player shot consumes one round and creates a projectile")
	if rounds.is_empty():
		return
	var first: FirearmProjectile = rounds.back()
	first.set_physics_process(false)
	var initial_velocity := first.flight_velocity
	_check(first.global_position.is_equal_approx(first_context.shot_origin)
		and first.flight_velocity.normalized().is_equal_approx(first_context.shot_direction), "First shot uses the pre-impulse origin and direction snapshot")
	gun._shoot_motion.advance(0.05)
	recoil._process(0.05)
	var old_offset := gun._shoot_motion.position_spring.current
	var old_velocity := gun._shoot_motion.position_spring.velocity
	var next_context := gun._build_fire_context()
	gun._fire_cooldown = 0
	gun._try_fire()
	var second: FirearmProjectile = _rounds().back()
	second.set_physics_process(false)
	_check(gun._shoot_motion.position_spring.current.is_equal_approx(old_offset)
		and gun._shoot_motion.position_spring.velocity.z > old_velocity.z, "Second shot adds velocity while the first kick is active, without snapping its offset")
	_check(second != first and second.flight_velocity.normalized().is_equal_approx(next_context.shot_direction), "Second projectile uses the current recovered recoil state")
	_check(first.flight_velocity.is_equal_approx(initial_velocity), "Later recoil does not rotate a projectile already in flight")
	var clean_context := gun._build_fire_context()
	recoil.add_trauma(1)
	recoil._shake_time += 0.2
	recoil._apply_shake()
	var shaken_context := gun._build_fire_context()
	_check(clean_context.shot_direction.is_equal_approx(shaken_context.shot_direction)
		and clean_context.shot_origin.is_equal_approx(shaken_context.shot_origin), "Camera shake does not change shot origin or direction")
	gun._shoot_motion.cancel(true)
	var attachments := gun._item_ref.get_attachments().duplicate()
	var fitted := attachments.duplicate()
	fitted[AttachmentItemPD.AttachmentSlot.GRIP] = "res://Scene/Items/Attachments/foregrip_item.tres"
	gun._item_ref.set_attachments(fitted)
	gun._configure_recoil()
	_check(is_equal_approx(gun._shoot_motion.intensity_multiplier, 0.85)
		and recoil.recoil.is_equal_approx(Vector3(gun.weapon_data.recoilVertical, gun.weapon_data.recoilHorizontal, 0) * 0.85),
		"Real foregrip resource scales both gun and camera configuration once")
	fitted[AttachmentItemPD.AttachmentSlot.MUZZLE] = "res://Scene/Items/Attachments/muzzle_brake_item.tres"
	gun._item_ref.set_attachments(fitted)
	gun._configure_recoil()
	_check(is_equal_approx(gun._shoot_motion.intensity_multiplier, 0.65)
		and recoil.recoil.is_equal_approx(Vector3(gun.weapon_data.recoilVertical, gun.weapon_data.recoilHorizontal, 0) * 0.65),
		"Foregrip and muzzle brake add their recoil deltas before scaling the gun and camera")
	gun._item_ref.set_attachments(attachments)
	gun._configure_recoil()
	var charge_before_block := gun._item_ref.charge_current
	gun._mechanics.reconstruct_from_total(0)
	gun._fire_cooldown = 0
	gun._try_fire()
	_check(gun._shoot_motion.position_spring.velocity == Vector3.ZERO and recoil.target_rotation == Vector3.ZERO,
		"Dry fire adds no gun or camera impulse")
	gun._mechanics.reconstruct_from_total(int(charge_before_block))
	player.is_sprinting = true
	gun._try_fire()
	_check(gun._shoot_motion.position_spring.velocity == Vector3.ZERO and gun._item_ref.charge_current == charge_before_block,
		"Sprint blocks the shot without consuming ammo or adding recoil")
	player.is_sprinting = false
	# A simple aligned pose independently checks that camera pitch is not added twice.
	recoil.reset_recoil()
	var old_rotation := gun._rest_rotation_degrees
	var old_muzzle := gun.bullet_point.transform
	var head := recoil.get_parent() as Node3D
	head.rotation.x = 0.2
	gun._shoot_motion.play(gun.position, Vector3.ZERO, false)
	gun._shoot_motion.rotation_spring.current = Vector3(0.1, 0, 0)
	gun._shoot_motion.advance(0.0)
	gun.bullet_point.global_position = head.get_node("Eyes/Camera").global_position
	var aligned := gun._build_fire_context()
	var expected := Vector3(0, sin(0.3), -cos(0.3))
	_check(aligned.shot_direction.distance_to(expected) < 0.00001, "0.2 camera + 0.1 relative gun pitch yields 0.3, not 0.5 radians")
	gun._shoot_motion.cancel(true)
	head.rotation.x = 0
	gun.bullet_point.transform = old_muzzle
	gun._rest_rotation_degrees = old_rotation
	gun._apply_rest_pose()
	gun._capture_rest_state()
	for projectile in _rounds():
		projectile.queue_free()


func _check_ads_and_auto() -> void:
	gun._play_shoot_visual()
	gun._shoot_motion.advance(0.02)
	gun.action_secondary(false)
	_check(gun.is_ads_active(), "ADS can start while a procedural kick is active")
	await get_tree().create_timer(gun._eff_ads_time + 0.1).timeout
	var ads_position := gun._ads.get_rest_position(gun.weapon_data, gun._eff_ads_position, gun.default_position)
	_check(gun.position.is_equal_approx(ads_position + gun._shoot_motion.position_spring.current), "ADS tween changes base pose without overwriting recoil")
	gun._shoot_motion.advance(5.0)
	_check(gun.position.is_equal_approx(ads_position), "Settled spring retains the ADS pose after mechanical completion")
	gun.action_secondary(true)
	await get_tree().create_timer(gun._eff_ads_time + 0.1).timeout
	_check(not gun.is_ads_active() and gun.position.is_equal_approx(gun.default_position), "ADS release returns to the hip base pose")
	gun._fire_cooldown = 0
	gun._trigger_held = true
	var charge := gun._item_ref.charge_current
	for frame in 30:
		gun._physics_process(1.0 / 60.0)
		gun._process(1.0 / 60.0)
		recoil._process(1.0 / 60.0)
	_check(gun._item_ref.charge_current <= charge - 4 and gun._shoot_motion.position_spring.current.is_finite(), "Held auto-fire produces repeated finite accumulated recoil")
	player.is_showing_ui = true
	gun._physics_process(0.01)
	_check(not gun._trigger_held, "UI interruption releases held fire")
	player.is_showing_ui = false
	gun._shoot_motion.intensity_multiplier = 0.5
	gun._shoot_motion.cancel(true)
	gun._play_shoot_visual()
	var half_impulse := gun._shoot_motion.position_spring.velocity
	gun._shoot_motion.cancel(true)
	gun._shoot_motion.intensity_multiplier = 1.0
	gun._play_shoot_visual()
	_check(gun._shoot_motion.position_spring.velocity.is_equal_approx(half_impulse * 2), "Gun intensity multiplier is applied exactly once")
	gun._shoot_motion.cancel(true)


func _check_slide() -> void:
	gun._mechanics.reconstruct_from_total(1)
	gun._try_fire()
	_check(gun._mechanics.bolt_locked_open and gun._shoot_motion.fire_part_locked, "USP last shot locks mechanics and the visual slide")
	await get_tree().create_timer(gun._get_shoot_visual_duration() + 0.1).timeout
	_check(gun._shoot_motion.fire_part.position.is_equal_approx(gun._shoot_motion.fire_part_rest_position + gun.fire_part_position_offset), "USP slide remains open after its shot window")
	var ammo := InventorySlotPD.new()
	ammo.inventory_item = load("res://Scene/Items/Bullets/45. ACP/45.ACP_Item.tres")
	ammo.quantity = 20
	player.inventory_data.pick_up_slot_data(ammo)
	gun.reload()
	_check(gun._state == CogitoFirearm.WeaponState.RELOADING, "USP starts a real reload while the slide is locked")
	var duration := gun.animation_player.current_animation_length
	await get_tree().create_timer(duration + gun.fire_part_return_time + 0.15).timeout
	_check(gun._state == CogitoFirearm.WeaponState.IDLE and gun._mechanics.can_fire()
		and not gun._shoot_motion.fire_part_locked, "USP reload chambers a round and releases slide lock")
	_check(gun._shoot_motion.fire_part.position.is_equal_approx(gun._shoot_motion.fire_part_rest_position), "USP slide returns to its authored rest pose")


func _check_bolt() -> void:
	gun.action_secondary(false)
	# Fire during the ADS transition, so the bolt must take over both pose writers.
	await get_tree().create_timer(0.05).timeout
	_check(gun.is_ads_active(), "M700 enters its production ADS path")
	var rest_rotation := gun.rotation_degrees
	gun._try_fire()
	_check(gun._state == CogitoFirearm.WeaponState.CYCLING and not gun._mechanics.can_fire(), "M700 shot waits for manual chamber cycling")
	await get_tree().create_timer(gun._get_shoot_visual_duration() * 0.5).timeout
	var anim_name := String(gun.animation_player.current_animation) if gun.animation_player != null else ""
	_check(gun._bolt_cycle_tween == null and anim_name != "fire_chambering", "M700 does not start its bolt before the shot window")
	await get_tree().create_timer(gun._get_shoot_visual_duration() * 0.5 + 0.08).timeout
	var bolt_cycling := gun._bolt_cycle_tween != null or (gun.animation_player != null and gun.animation_player.is_playing() and String(gun.animation_player.current_animation) == "fire_chambering")
	_check(bolt_cycling and gun._shoot_motion.rotation_spring.current == Vector3.ZERO, "Bolt takes over after the original mechanical delay")
	await get_tree().create_timer(1.5).timeout
	_check(gun._state == CogitoFirearm.WeaponState.IDLE and gun._mechanics.can_fire(), "M700 finishes cycling and feeds its next round")
	_check(gun.rotation_degrees.is_equal_approx(rest_rotation), "Bolt cycle preserves the original root rotation")
	var base_position := gun._ads.get_rest_position(gun.weapon_data, gun._eff_ads_position, gun.default_position)
	_check(gun.position.distance_to(base_position) < 0.001, "Bolt cycle preserves the original ADS root position")


func _capture_preview() -> Dictionary:
	await get_tree().process_frame
	var world_environment := WorldEnvironment.new()
	world_environment.environment = Environment.new()
	world_environment.environment.background_mode = Environment.BG_COLOR
	world_environment.environment.background_color = Color(0.12, 0.16, 0.2)
	world_environment.environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	world_environment.environment.ambient_light_color = Color(0.8, 0.85, 1.0)
	world_environment.environment.ambient_light_energy = 0.7
	add_child(world_environment)
	var light := DirectionalLight3D.new()
	light.rotation_degrees = Vector3(-40, -30, 0)
	add_child(light)
	var floor_mesh := MeshInstance3D.new()
	var plane := PlaneMesh.new()
	plane.size = Vector2(50, 50)
	floor_mesh.mesh = plane
	floor_mesh.position.y = -1
	add_child(floor_mesh)
	for x in [-4, -2, 0, 2, 4]:
		var target := MeshInstance3D.new()
		var box := BoxMesh.new()
		box.size = Vector3(0.6, 2, 0.2)
		target.mesh = box
		target.position = Vector3(x, 0.5, -12)
		var material := StandardMaterial3D.new()
		material.albedo_color = Color(0.8, 0.35, 0.15)
		target.material_override = material
		add_child(target)
	gun = _equip(ITEMS[0])
	await gun.wait_for_wield_transition()
	gun.set_process(true)
	gun.set_physics_process(true)
	recoil.set_process(true)
	await RenderingServer.frame_post_draw
	get_viewport().get_texture().get_image().save_png("user://recoil-ak47-equipped.png")
	gun.action_secondary(false)
	await get_tree().create_timer(gun._eff_ads_time + 0.1).timeout
	await RenderingServer.frame_post_draw
	get_viewport().get_texture().get_image().save_png("user://recoil-ak47-ads.png")
	var charge := gun._item_ref.charge_current
	gun.action_primary(gun._item_ref, false)
	await get_tree().create_timer(0.38).timeout
	await RenderingServer.frame_post_draw
	get_viewport().get_texture().get_image().save_png("user://recoil-ak47-burst.png")
	var result := {"shots": int(charge - gun._item_ref.charge_current),
		"gun_offset": gun._shoot_motion.position_spring.current,
		"camera_rotation": recoil.current_rotation}
	_check(result.shots >= 3 and gun._shoot_motion.position_spring.current.length() > 0,
		"Actual engine ticks produce a visible accumulated auto-fire kick")
	gun.action_primary(gun._item_ref, true)
	await get_tree().create_timer(2.0).timeout
	_check(gun._shoot_motion.position_spring.current == Vector3.ZERO and recoil.current_rotation.length() < 0.0001,
		"Actual engine ticks settle both gun and camera after release")
	return result


func _check(condition: bool, message: String) -> void:
	_checks += 1
	if not condition:
		_failures.append(message)
		push_error(message)


func _check_interrupted_reload_and_reequip() -> void:
	await get_tree().create_timer(0.5).timeout
	var ammo := InventorySlotPD.new()
	ammo.inventory_item = load("res://Scene/Items/Bullets/76239/7.62x39mm_Item.tres")
	ammo.quantity = 40
	player.inventory_data.pick_up_slot_data(ammo)
	var mechanics_before := gun._mechanics.to_save_dict()
	var reserve_before: int = gun._ammo.get_available_ammo(gun._item_ref)
	gun.reload()
	_check(gun._state == CogitoFirearm.WeaponState.RELOADING and not gun._reload_mechanics_snapshot.is_empty(),
		"Real reload captures rollback snapshot before interruption")
	await get_tree().create_timer(0.05).timeout
	gun.unequip()
	_check(gun._mechanics.to_save_dict() == mechanics_before and gun._item_ref.get_firearm_mechanical_state() == mechanics_before,
		"Unequip during reload preserves mechanical and item snapshot")
	_check(gun._ammo.get_available_ammo(gun._item_ref) == reserve_before and gun._reload_mechanics_snapshot.is_empty(),
		"Interrupted reload consumes no reserve and clears pending snapshot")
	_check(gun._state == CogitoFirearm.WeaponState.IDLE and not gun._trigger_held,
		"Interrupted reload releases trigger and lifecycle state")
	var item := gun._item_ref
	for repetition in 2:
		gun.equip(player.player_interaction_component)
		await gun.wait_for_wield_transition()
		_check(gun._item_ref == item and gun._mechanics.to_save_dict() == mechanics_before,
			"Repeated equip restores same item mechanics")
		gun.unequip()
	await gun.wait_for_wield_transition()
	gun.equip(player.player_interaction_component)
	await gun.wait_for_wield_transition()
	gun._mechanics.reconstruct_from_total(0)
	var empty_count := _rounds().size()
	gun._try_fire()
	_check(_rounds().size() == empty_count and gun._mechanics.get_loaded_total() == 0,
		"Empty chamber fire guard creates no projectile or ammunition")
	gun._mechanics.restore_from_save_dict(mechanics_before)
	gun._commit_mechanics_to_item()
