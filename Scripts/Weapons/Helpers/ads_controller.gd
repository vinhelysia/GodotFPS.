## Manages ADS (aim down sights) transitions: FOV tween + weapon position tween.
## Extracted from cogito_weapon.gd to isolate ADS lifecycle.
class_name ADSController
extends RefCounted

const DEFAULT_FOV: float = 75.0

var _owner: Node3D  # The weapon node
var _motion: ShootMotionController
var _camera_tween: Tween = null
var _weapon_tween: Tween = null
var is_aiming: bool = false

# Scope sensitivity
var _base_mouse_sens: float = -1.0


func _init(owner: Node3D, motion: ShootMotionController) -> void:
	_owner = owner
	_motion = motion


func enter(weapon_data: Weapon_Resource, ads_fov: float, ads_time: float,
		ads_position: Vector3, default_position: Vector3,
		block_during_shot: bool, is_shot_active: bool,
		animation_player: AnimationPlayer,
		player_interaction_component: PlayerInteractionComponent) -> bool:
	if is_aiming:
		return false
	if animation_player.is_playing():
		return false
	if block_during_shot and is_shot_active:
		return false

	is_aiming = true
	_set_scope_rendering(true)
	_apply_scope_sensitivity(player_interaction_component)
	_cancel_tweens()
	_play_transition(weapon_data, ads_fov, ads_time, ads_position, default_position, false)

	if player_interaction_component:
		player_interaction_component.update_crosshair.emit(false)
	return true


func exit(weapon_data: Weapon_Resource, ads_fov: float, ads_time: float,
		default_position: Vector3, block_during_shot: bool,
		is_shot_active: bool, immediate: bool,
		player_interaction_component: PlayerInteractionComponent,
		duration_override: float = -1.0) -> void:
	if not is_aiming and not immediate:
		return
	if not immediate and block_during_shot and is_shot_active:
		return

	is_aiming = false
	_set_scope_rendering(false)
	_restore_scope_sensitivity(player_interaction_component)
	_cancel_tweens()
	_play_transition(weapon_data, ads_fov, ads_time, Vector3.ZERO, default_position,
			immediate, duration_override)

	if player_interaction_component:
		player_interaction_component.update_crosshair.emit(true)


func cancel_tweens_and_snap(weapon_data: Weapon_Resource, ads_fov: float,
		default_position: Vector3, ads_position: Vector3) -> void:
	_cancel_tweens()
	var camera := _owner.get_viewport().get_camera_3d()
	var target_fov := DEFAULT_FOV
	if is_aiming:
		var override_fov := weapon_data.get_ads_fov_override() if weapon_data else -1.0
		target_fov = override_fov if override_fov > 0.0 else ads_fov
	if camera:
		camera.fov = target_fov
	if weapon_data == null or not weapon_data.is_scope_weapon():
		_motion.base_position = get_rest_position(weapon_data, ads_position, default_position)


func get_rest_position(weapon_data: Weapon_Resource, ads_position: Vector3,
		default_position: Vector3) -> Vector3:
	if is_aiming and (weapon_data == null or not weapon_data.is_scope_weapon()):
		return ads_position
	return default_position


## Place the authored eye point on the camera before container sway and recoil.
func align_eye_position(eye_point: Marker3D, rest_rotation_degrees: Vector3, fallback: Vector3) -> Vector3:
	if not is_instance_valid(eye_point):
		return fallback
	var camera := _owner.get_viewport().get_camera_3d()
	var weapon_container := _owner.get_parent_node_3d()
	var head := weapon_container.get_parent_node_3d() if weapon_container != null else null
	if camera == null or head == null:
		return fallback
	var rest_basis := Basis.from_euler(rest_rotation_degrees * (PI / 180.0), _owner.rotation_order)
	var eye_in_weapon := _owner.to_local(eye_point.global_position)
	var recoil_node := head.get_node_or_null("CameraRecoil")
	var view_pose: Transform3D = recoil_node.get_unshaken_camera_transform(camera) if recoil_node != null else camera.get_camera_transform()
	var camera_in_head := head.to_local(view_pose.origin)
	# Eyes moves with footsteps. Use its neutral translation so entering ADS mid-step cannot bake in bob.
	var eyes := head.get_node_or_null("Eyes") as Node3D
	if eyes != null and camera.get_parent() == eyes:
		camera_in_head -= eyes.position
	return camera_in_head - rest_basis * (eye_in_weapon * _owner.scale)


func _play_transition(weapon_data: Weapon_Resource, ads_fov: float, ads_time: float,
		ads_position: Vector3, default_position: Vector3,
		immediate: bool, duration_override: float = -1.0) -> void:
	var camera := _owner.get_viewport().get_camera_3d()
	var is_scope := weapon_data != null and weapon_data.is_scope_weapon()
	var target_fov := DEFAULT_FOV
	var duration := duration_override if duration_override >= 0.0 else ads_time

	if is_aiming:
		var override_fov := weapon_data.get_ads_fov_override() if weapon_data else -1.0
		target_fov = override_fov if override_fov > 0.0 else ads_fov
		if duration_override < 0.0:
			var override_dur := weapon_data.get_ads_duration_override() if weapon_data else -1.0
			if override_dur > 0.0:
				duration = override_dur
	else:
		if duration_override < 0.0 and weapon_data and weapon_data.get_ads_duration_override() > 0.0:
			duration = weapon_data.get_ads_duration_override()

	if camera:
		if immediate:
			camera.fov = target_fov
		else:
			_camera_tween = _owner.create_tween()
			_camera_tween.tween_property(camera, "fov", target_fov, duration)

	if is_scope:
		return

	var target_pos := get_rest_position(weapon_data, ads_position, default_position)
	if immediate:
		_motion.base_position = target_pos
	else:
		_weapon_tween = _owner.create_tween()
		_weapon_tween.tween_property(_motion, "base_position", target_pos, duration)


func _cancel_tweens() -> void:
	if _camera_tween:
		_camera_tween.kill()
		_camera_tween = null
	if _weapon_tween:
		_weapon_tween.kill()
		_weapon_tween = null


func _apply_scope_sensitivity(pic: PlayerInteractionComponent) -> void:
	if pic == null:
		return
	var sc := _get_scope_controller()
	if sc == null:
		return
	var player := pic.get_parent() if pic else null
	if player == null or not "MOUSE_SENS" in player:
		return
	_base_mouse_sens = player.MOUSE_SENS
	player.MOUSE_SENS = _base_mouse_sens * sc.get_sensitivity_multiplier()


func _set_scope_rendering(enabled: bool) -> void:
	var sc := _get_scope_controller()
	if sc:
		sc.set_rendering_enabled(enabled)


func is_view_blocked() -> bool:
	var scope := _get_scope_controller()
	return scope != null and scope.is_view_blocked(_owner.get_viewport().get_camera_3d())


func _get_scope_controller() -> ScopeController:
	for child in _owner.find_children("*", "Node3D", true, false):
		if child is ScopeController:
			return child as ScopeController
	return null


func _restore_scope_sensitivity(pic: PlayerInteractionComponent) -> void:
	if _base_mouse_sens < 0.0:
		return
	var player := pic.get_parent() if pic else null
	if player and "MOUSE_SENS" in player:
		player.MOUSE_SENS = _base_mouse_sens
	_base_mouse_sens = -1.0
