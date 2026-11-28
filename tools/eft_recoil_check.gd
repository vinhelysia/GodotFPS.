extends "res://Scripts/Range/shooting_range.gd"
## Native equations, clock adaptation, then the production AK/player/target flow.

var check_result: Dictionary = {}
var _checks := 0
var _failures: Array[String] = []


func _ready() -> void:
	_check_equations()
	_check_shot_routing()
	_check_clock()
	_check_render_sampling()
	await super._ready()
	player.set_process_input(false)
	player.set_physics_process(false)
	player.get_node("Body/Neck/Head/Wieldables").set_process(false)
	var pic: PlayerInteractionComponent = player.player_interaction_component
	pic.set_process_input(false)
	pic.set_process_unhandled_input(false)
	var hud := player.get_node(player.player_hud) as CogitoPlayerHudManager
	hud.inventory_interface.quick_slots.set_process_unhandled_input(false)
	await _settle()
	var gun := pic.equipped_wieldable_node as CogitoFirearm
	var model := gun._shoot_motion.native_model
	_check(model != null, "Production AK selects native model")
	var context := gun._build_fire_context()
	var ammo := gun._item_ref.charge_current
	gun._try_fire()
	_check(gun._item_ref.charge_current == ammo - 1 and model.rotation.needs_update, "Confirmed shot consumes ammo and queues native force")
	var rounds: Array[FirearmProjectile] = []
	for child in get_children():
		if child is FirearmProjectile:
			rounds.append(child)
	_check(not rounds.is_empty(), "Native shot spawns a production projectile")
	if not rounds.is_empty():
		_check(rounds.back().flight_velocity.normalized().is_equal_approx(context.shot_direction), "Projectile uses the pre-impulse shot direction")
	await get_tree().create_timer(0.18).timeout
	_check(model.rotation.current.x < 0.0 and model.position.current.y > 0.0, "Native pitch and backward translation run on engine ticks")
	_check($Targets/Target10.hits > 0, "Production native shot reaches the target")
	_check_pivot(gun)
	pic.attempt_action_secondary(false)
	pic.attempt_action_primary(false)
	await get_tree().create_timer(0.3).timeout
	pic.attempt_action_primary(true)
	_check(gun.is_ads_active(), "ADS stays active during native recoil")
	_check(gun._shoot_motion.base_position.distance_to(gun._eff_ads_position) < 0.001, "ADS base tween completes while recoil composes on top")
	_check(model.rotation.current.length() > 0.01, "Automatic shots accumulate native rotation")
	var camera_peak := model.camera.current.length()
	pic.attempt_action_secondary(true)
	await get_tree().create_timer(3.0).timeout
	_check(model.camera.current.length() < maxf(0.001, camera_peak * 0.1), "Native camera recovers after release")
	_check(model.rotation.current.is_finite() and gun.transform.is_finite(), "Native recovery leaves finite weapon state")
	_check_camera_limits(gun)
	pic.attempt_reload()
	await _settle()
	_check(gun._item_ref.charge_current == ammo, "Native AK reload completes with real reserve ammo")
	var event := InputEventAction.new()
	event.action = "quickslot_2"
	event.pressed = false
	hud.inventory_interface.quick_slots._unhandled_input(event)
	await _settle()
	var bolt_action := pic.equipped_wieldable_node as CogitoFirearm
	var bolt_model := bolt_action._shoot_motion.native_model if bolt_action != null else null
	_check(bolt_model != null and bolt_model != model and bolt_action.weapon_data.manual_cycle_required,
		"M700 equips with its own native recoil model")
	var camera := player.get_node("Body/Neck/Head/CameraRecoil")
	_check(camera._native_active and camera._native_rotation.is_zero_approx(),
		"Changing to M700 starts native camera recoil from rest")
	check_result = {"passed": _failures.is_empty(), "checks": _checks, "failures": _failures}
	print("EFT recoil check: " + JSON.stringify(check_result))


func _check_equations() -> void:
	var process := EftRecoilProcess.new()
	process.current = Vector3(1, 2, -3)
	process.velocity = Vector3(0.2, -0.4, 0.6)
	process.offset = Vector3(0.1, 0, 0.3)
	process.use_offset = true
	process.intensity = 0.5
	for axis in 3:
		process.add_acceleration(axis, Vector3(2, -1, 3)[axis])
	var expected := (process.velocity + Vector3(2, -1, 3) * 0.5 - (process.current - process.offset) * 0.08) * 0.5
	var start := process.current
	process.step(1.0 / 60.0)
	_check(process.velocity.is_equal_approx(expected) and process.current.is_equal_approx(start + expected), "Base native recurrence matches independent equation")
	_check(process.force == Vector3.ZERO and not process.needs_update, "Native input is consumed exactly once")
	process.add_acceleration(3, 4.0)
	process.add_acceleration(0, NAN)
	_check(process.force == Vector3.ZERO, "Invalid axis and non-finite force are rejected")
	var profile := EftRecoilProfile.new()
	var rotation := EftRotationRecoilProcess.new()
	rotation.profile = profile
	rotation.rng = RandomNumberGenerator.new()
	rotation.current = Vector3(-1, 0, 0.1)
	rotation.velocity = Vector3(-0.2, 0, 0.3)
	rotation.force = Vector3(-0.4, 0, 0.2)
	rotation.needs_update = true
	rotation.return_speed = 0.66
	rotation.damping = 0.66
	rotation.intensity = 0.26
	rotation.return_start_x = 0.0
	expected = (rotation.velocity + rotation.force * 0.26) * 0.66 - rotation.current * (0.66 * 0.008)
	start = rotation.current
	rotation.step(1.0 / 60.0)
	_check(rotation.velocity.is_equal_approx(expected) and rotation.current.is_equal_approx(start + expected), "Rotation preserves native damping-before-return order")
	rotation.reset()
	rotation.current = Vector3(-2, 0, 0.1)
	rotation.stable_current = rotation.current
	rotation.stable = true
	rotation.auto_fire = true
	profile.next_point_distance = Vector2.ONE
	rotation.velocity = Vector3.ONE * 9
	rotation.add_acceleration(0, -2)
	_check(rotation.velocity == Vector3.ZERO, "Stable shot clears previous velocity")
	start = rotation.current
	expected = start + Vector3(-2 * profile.category_multiplier * rotation.intensity, 0, 0) * profile.next_point_lerp
	rotation.step(1.0 / 60.0)
	_check(rotation.current.is_equal_approx(expected), "Stable point uses native velocity projection and lerp")
	rotation.reset()
	_check(rotation.current == Vector3.ZERO and rotation.force == Vector3.ZERO and not rotation.stable, "Lifecycle reset clears native state")


func _check_shot_routing() -> void:
	var profile := EftRecoilProfile.new()
	profile.rotation_strength = Vector2(10, 10)
	profile.position_strength = Vector2(20, 20)
	profile.angle_degrees = Vector2(90, 90)
	for i in 2:
		var group := EftRecoilShotGroup.new()
		group.start_shot = 1
		group.end_shot = 3
		group.rotation_strength = Vector2.ONE
		profile.shot_groups.append(group)
	var model := EftRecoilModel.new(profile)
	model.fire(false, 1.0)
	_check(is_equal_approx(model.rotation.force.x, -12 * 0.15 * 0.5), "Overlapping shot groups add before native rotation routing")
	_check(is_equal_approx(model.position.force.y, 20 * 0.0007), "Native position force routes to bone Y")
	_check(is_equal_approx(model.camera.force.x, -12 * 0.04), "Native camera channel stays independent")
	var hip := EftRecoilModel.new(profile)
	var ads := EftRecoilModel.new(profile)
	hip.rng.seed = 7
	ads.rng.seed = 7
	hip.fire(false, 1.0)
	ads.fire(true, 0.5)
	_check(ads.rotation.force.is_equal_approx(hip.rotation.force * profile.ads_multiplier * 0.5), "ADS and attachment scaling apply once")
	profile.stable_shot = 3
	model = EftRecoilModel.new(profile)
	for i in 3:
		model.fire(false, 1.0)
		model.advance(1.0 / 60.0, true)
	_check(model.rotation.stable and model.shot_count == 3, "Stable mode starts at the configured shot index")
	model.advance(1.0 / 60.0, false)
	_check(not model.rotation.stable and model.shot_count == 0, "Trigger release resets shot progression")
	model.rotation.current = Vector3(-5, 0, 0)
	_check((model.get_rotation_basis() * Vector3.FORWARD).y > 0, "EFT bone pitch maps to muzzle rise in Godot")
	model.position.current = Vector3(0, 0.1, 0)
	_check(model.get_position() == Vector3(0, 0, 0.1), "EFT bone Y maps to backward gun motion")
	profile.simulation_hz = 0.0
	_check(not profile.is_valid(), "Invalid simulation clock cannot be configured")


func _check_clock() -> void:
	var reference := _sample(120)
	for fps in [30, 60]:
		var sample := _sample(fps)
		_check(sample[0].is_equal_approx(reference[0]) and sample[1].is_equal_approx(reference[1]), "Native clock agrees at %d/120 render FPS" % fps)


func _sample(fps: int) -> Array[Vector3]:
	var model := EftRecoilModel.new(EftRecoilProfile.new())
	model.rng.seed = 55
	for frame in fps * 2:
		if frame < fps and frame % int(fps * 0.1) == 0:
			model.fire(false, 1.0)
		model.advance(1.0 / fps, frame < fps)
	return [model.rotation.current, model.camera.current]


func _check_render_sampling() -> void:
	var model := EftRecoilModel.new(EftRecoilProfile.new())
	model.rng.seed = 55
	model.fire(false, 1.0)
	var tick := 1.0 / model.profile.simulation_hz
	model.advance(tick, true)
	_check(model.get_position(true) == Vector3.ZERO and model.get_camera_rotation(true) == Vector3.ZERO,
		"Render starts at the previous tick instead of snapping to the impulse")
	var state := model.position.current
	var rotation_state := model.rotation.current
	var camera_state := model.camera.current
	model.advance(tick * 0.5, true)
	_check(model.get_position(true).is_equal_approx(model.get_position() * 0.5), "Translation interpolates between native ticks")
	_check(model.get_camera_rotation(true).is_equal_approx(model.get_camera_rotation() * 0.5), "Camera shares the gun interpolation clock")
	var expected := Basis.IDENTITY.slerp(model.get_rotation_basis(), 0.5)
	_check(model.get_rotation_basis(true).is_equal_approx(expected), "Gun rotation interpolates along the quaternion arc")
	_check(model.position.current == state and model.rotation.current == rotation_state and model.camera.current == camera_state,
		"Render interpolation leaves all native simulation states untouched")
	var before := model.get_position(true)
	model.advance(tick * 0.5, true)
	_check(model.get_position(true).is_equal_approx(model.WEAPON_AXES * state), "Tick boundary continues from the completed sample")
	_check(model.get_position(true) != before, "Gun moves on the frame crossing a native tick")
	model.accept_camera_pitch(0.001)
	_check(is_equal_approx(model.get_camera_rotation(true).x, 0.001) and model.camera.velocity.x == 0.0,
		"Pitch clipping corrects the interpolated sample and stops blocked velocity")
	model.reset()
	_check(model.get_position(true) == Vector3.ZERO and model.get_rotation_basis(true).is_equal_approx(Basis.IDENTITY)
		and model.get_camera_rotation(true) == Vector3.ZERO, "Reset clears all render history")
	model.fire(false, 1.0)
	var previous_raw := Vector3.ZERO
	var previous_render := Vector3.ZERO
	var raw_holds := 0
	var render_holds := 0
	for frame in 24:
		model.advance(1.0 / 144.0, true)
		var raw := model.get_position()
		var rendered := model.get_position(true)
		if frame > 3:
			raw_holds += int(raw == previous_raw)
			render_holds += int(rendered == previous_render)
		previous_raw = raw
		previous_render = rendered
	_check(raw_holds >= 10 and render_holds == 0, "144 FPS removes repeated 60 Hz poses between native ticks")


func _check_pivot(gun: CogitoFirearm) -> void:
	var helper := gun._shoot_motion
	var model := helper.native_model
	var saved := model.rotation.current
	model.rotation.current = Vector3(-5, 0, 2)
	helper.advance(0.0)
	var base := Basis.from_euler(helper.base_rotation_degrees * (PI / 180.0), gun.rotation_order)
	var expected := helper.base_position + base * (gun.get_grip_local_position() * gun.scale) + model.get_position(true)
	_check((gun.transform * gun.get_grip_local_position()).distance_to(expected) < 0.00001, "Gun recoil rotates around the authored grip pivot")
	var parent := gun.get_parent_node_3d().global_basis.orthonormalized()
	var visible_residual := parent * gun.basis.orthonormalized() * base.inverse() * parent.inverse()
	_check(helper.get_world_recoil_basis().is_equal_approx(visible_residual), "Shot residual follows the displayed gun rotation")
	model.rotation.current = saved
	helper.advance(0.0)


func _check_camera_limits(gun: CogitoFirearm) -> void:
	var recoil := gun._get_recoil_node()
	var head := recoil.get_parent() as Node3D
	recoil.reset_recoil()
	head.rotation.x = 0.0
	recoil.set_native_recoil(Vector3(0.02, 0, 0))
	head.rotation.x -= 0.005
	recoil.set_native_recoil(Vector3.ZERO)
	_check(absf(head.rotation.x + 0.005) < 0.000001, "Native recovery preserves mouse compensation")
	var limit := deg_to_rad(recoil.HEAD_PITCH_CLAMP_DEG)
	head.rotation.x = limit - 0.001
	var accepted: Vector3 = recoil.set_native_recoil(Vector3(0.1, 0, 0))
	_check(absf(accepted.x - 0.001) < 0.00001, "Native camera reports only the angle accepted by the pitch limit")
	recoil.set_native_recoil(Vector3.ZERO)
	_check(absf(head.rotation.x - (limit - 0.001)) < 0.00001, "Pitch-limit recovery does not undo blocked motion")
	gun._shoot_motion.native_model.camera.current = Vector3(-10, 0, 0)
	gun._shoot_motion.native_model.camera.velocity = Vector3(-1, 0, 0)
	gun._shoot_motion.native_model.advance(1.0 / 60.0, false)
	gun._process(0.0)
	_check(absf(gun._shoot_motion.native_model.get_camera_rotation(true).x - 0.001) < 0.001 \
		and gun._shoot_motion.native_model.camera.velocity.x == 0.0, "Firearm feeds pitch clipping back into the native camera state")
	gun._shoot_motion.native_model.reset()
	gun._process(0.0)
	_check(absf(head.rotation.x - (limit - 0.001)) < 0.00001, "Integrated camera reset preserves the clipped aim baseline")
	head.rotation.x = 0.0


func _settle() -> void:
	for i in 160:
		await get_tree().create_timer(0.05).timeout
		var pic: PlayerInteractionComponent = player.player_interaction_component
		if not pic.is_changing_wieldables and is_instance_valid(pic.equipped_wieldable_node) \
				and not pic.equipped_wieldable_node.animation_player.is_playing():
			return
	_check(false, "Weapon animation completed before timeout")


func _check(passed: bool, message: String) -> void:
	_checks += 1
	if not passed:
		_failures.append(message)
		push_error("EFT recoil check failed: " + message)
