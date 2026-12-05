extends Node
class_name HelicopterRotorLod
## Spins the visible blades at low RPM and crossfades to blur discs in flight.

signal rpm_mode_changed(gpu_blur_active: bool)

@export var animation_player: AnimationPlayer
@export var main_rotor_mesh: GeometryInstance3D
@export var tail_rotor_mesh: GeometryInstance3D
@export var main_blur_disc: MeshInstance3D
@export var tail_blur_disc: MeshInstance3D
@export_range(0.1, 2.0, 0.05) var spin_up_rate: float = 0.42
@export_range(0.1, 2.0, 0.05) var spin_down_rate: float = 0.28
@export_range(0.2, 0.9, 0.02) var solid_hide_threshold: float = 0.66
@export var door_clips: PackedStringArray = PackedStringArray(["Open cabin doors", "Close cabin doors"])

var rpm_ratio: float = 0.0
var target_rpm_ratio: float = 0.0
var _gpu_blur_only: bool = false
var _main_mat: ShaderMaterial = null
var _tail_mat: ShaderMaterial = null


func _ready() -> void:
	if is_instance_valid(main_blur_disc):
		main_blur_disc.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		_main_mat = main_blur_disc.material_override as ShaderMaterial
	if is_instance_valid(tail_blur_disc):
		tail_blur_disc.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		_tail_mat = tail_blur_disc.material_override as ShaderMaterial
	_apply_visual_state(true)


func set_target_rpm(target: float, instant: bool = false) -> void:
	target_rpm_ratio = clampf(target, 0.0, 1.0)
	if instant:
		rpm_ratio = target_rpm_ratio
		_apply_visual_state(true)


func get_rpm_ratio() -> float:
	return rpm_ratio


func is_using_gpu_blur_disc() -> bool:
	return _gpu_blur_only


func _process(delta: float) -> void:
	if is_equal_approx(rpm_ratio, target_rpm_ratio):
		return
	var rate := spin_up_rate if target_rpm_ratio > rpm_ratio else spin_down_rate
	rpm_ratio = move_toward(rpm_ratio, target_rpm_ratio, rate * delta)
	_apply_visual_state(false)


func _apply_visual_state(force_update: bool) -> void:
	# 1. Update GPU motion-blur disc uniforms (discs spin purely via TIME in shader — zero CPU transform writes)
	var show_blur := rpm_ratio >= 0.28
	if is_instance_valid(main_blur_disc):
		main_blur_disc.visible = show_blur
		if _main_mat != null:
			_main_mat.set_shader_parameter("rpm_ratio", rpm_ratio)
	if is_instance_valid(tail_blur_disc):
		tail_blur_disc.visible = show_blur
		if _tail_mat != null:
			_tail_mat.set_shader_parameter("rpm_ratio", rpm_ratio)

	# Disable blade shadows while the blur discs take over.
	var now_gpu_only := rpm_ratio >= solid_hide_threshold
	var cast_mode := GeometryInstance3D.SHADOW_CASTING_SETTING_ON if rpm_ratio < 0.18 else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF

	if is_instance_valid(main_rotor_mesh):
		main_rotor_mesh.visible = not now_gpu_only
		main_rotor_mesh.cast_shadow = cast_mode
	if is_instance_valid(tail_rotor_mesh):
		tail_rotor_mesh.visible = not now_gpu_only
		tail_rotor_mesh.cast_shadow = cast_mode

	# Door clips share this player with the low-speed rotor loop.
	if is_instance_valid(animation_player):
		var cur_anim := animation_player.current_animation
		var playing_doors := animation_player.is_playing() and door_clips.has(cur_anim)
		if not playing_doors:
			if not now_gpu_only and rpm_ratio > 0.02:
				if cur_anim != "Rotors spin loop" or not animation_player.is_playing():
					if animation_player.has_animation("Rotors spin loop"):
						animation_player.play("Rotors spin loop")
				animation_player.speed_scale = lerpf(0.25, 2.8, rpm_ratio / maxf(solid_hide_threshold, 0.1))
			elif cur_anim == "Rotors spin loop" and animation_player.is_playing():
				animation_player.stop()
				animation_player.speed_scale = 1.0

	if force_update or now_gpu_only != _gpu_blur_only:
		_gpu_blur_only = now_gpu_only
		rpm_mode_changed.emit(_gpu_blur_only)
