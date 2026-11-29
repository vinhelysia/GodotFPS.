class_name EftRecoilProfile
extends Resource
## Native dynamics plus explicit project calibration; backend AKM tuning is not recovered.

@export_group("Project calibration")
@export_range(10.0, 240.0) var simulation_hz: float = 60.0
@export var rotation_strength := Vector2(18.0, 23.0)
@export var position_strength := Vector2(13.0, 21.0)
@export var angle_degrees := Vector2(80.0, 100.0)
@export_range(0.0, 2.0) var ads_multiplier: float = 0.6
@export var camera_multipliers := Vector2(0.04, -0.04)
## Rendered camera shake driven by the same shot as the gameplay camera recoil.
@export_range(0.0, 1.0, 0.01) var camera_shake_gain: float = 0.0
@export var shot_groups: Array[EftRecoilShotGroup] = []

@export_group("Native process coefficients: return, damping, intensity")
@export var hand_rotation := Vector3(0.66, 0.66, 0.26)
@export var hand_position := Vector3(0.08, 0.5, 1.0)
@export var camera_rotation := Vector3(0.05, 0.5, 1.0)

@export_group("Native hand rotation")
@export_range(1, 100) var stable_shot: int = 10
@export var progress_power: bool = true
@export_range(1, 100) var progress_power_shot: int = 2
@export_range(0.0, 2.0) var category_multiplier: float = 0.5
@export var return_speed_curve: Curve
@export var stable_angle_range := Vector2(2.0, 30.0)
@export var next_point_distance := Vector2(0.1, 8.0)
@export_range(0.0, 1.0) var next_point_distance_limit: float = 0.95
@export_range(0.0, 1.0) var next_point_lerp: float = 0.2
@export var stable_angle_step: float = 2.0
@export var return_trajectory_offset: float = 0.01
@export_range(0.0, 1.0) var return_trajectory_damping: float = 0.1
@export var after_recoil_vertical := Vector2.ZERO
@export var after_recoil_horizontal := Vector2.ZERO
@export var reset_after_shot: bool = false


func is_valid() -> bool:
	for coefficients: Vector3 in [hand_rotation, hand_position, camera_rotation]:
		if not coefficients.is_finite() or coefficients.x < 0.0 \
				or coefficients.y < 0.0 or coefficients.y > 1.0 or coefficients.z < 0.0:
			return false
	return is_finite(simulation_hz) and simulation_hz >= 10.0 and simulation_hz <= 240.0 \
		and rotation_strength.is_finite() and position_strength.is_finite() and angle_degrees.is_finite() \
		and camera_multipliers.is_finite() and stable_shot > 0 and is_finite(ads_multiplier) \
		and camera_shake_gain >= 0.0 and camera_shake_gain <= 1.0
