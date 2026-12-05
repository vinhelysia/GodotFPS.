## Tarkov TurnAwayPose & TurnAwayEffector math evaluator (EFT 1.3.0.1.48558).
## Evaluates exact cubic Hermite curves, two-stage Stage 1/Stage 2 AnimVal blending,
## FOV pullback clamping, elbow IK pole shifts, and 1PV CameraShiftCurve.
class_name EftTurnAwayPose
extends RefCounted

enum Preset {
	RIFLE,
	PISTOL,
	PRONE,
}

## Maps Tarkov WeaponRootAnim (+X right, -Y forward / +Y back, +Z up)
## into Godot Head/Wieldables (+X right, +Y up, -Z forward / +Z back).
const WEAPON_AXES := Basis(Vector3.RIGHT, Vector3.BACK, Vector3.UP)

## EFT TurnAwayEffector constants (playersuperior.bundle & .rdata).
const BLEND_SPEED: float = 8.0
const TURN_AWAY_THRESHOLD: float = 0.42
const TURN_AWAY_LEFT_STANCE_THRESHOLD: float = 0.09
const PLAYER_OVERLAP_THRESHOLD: float = 0.65
const IN_SMOOTH_SPEED: float = 5.0
const OUT_SMOOTH_SPEED: float = 5.0
const MIN_WEAPON_LN: float = 0.65
const OVERLAP_DEADZONE_M: float = 0.02
const READY_TO_AIM_OVERLAP: float = 0.25
const RESUME_AIM_OVERLAP: float = 0.20
const CAMERA_SHIFT_AT_MAX_OVERLAP: float = -0.03
const FOV_MIN_DEG: float = 50.0
const FOV_MAX_DEG: float = 75.0
const FOV_SCALE_AT_MAX_FOV: float = 0.65
const FOV_SCALE_SPAN: float = 0.35

## CameraShiftCurve keyframes: [t, v, in_tangent, out_tangent].
const CAMERA_SHIFT_CURVE: Array = [
	[0.0, 0.0, -0.3483, 0.0],
	[0.2, 0.0, 0.0, -0.0262],
	[1.0, -0.12, -0.0111, -0.0111],
]

## ElbowLeft & ElbowRight 1PV Pos[0] (X) channel; Y and Z are 0 in 1PV.
const ELBOW_CURVE_X: Array = [
	[0.0, 0.0, 1.0, 1.0],
	[0.85, 1.0, 1.0002, 0.0],
	[1.0, 1.0, 0.0, 1.0],
]
const ELBOW_INTENSITY_STAGE1_X: float = -0.30
const ELBOW_INTENSITY_STAGE2_X: float = 0.16

## Preset channel format: { "comp": int, "i0": float, "i1": float, "keys": [[t, v, in, out], ...] }
const RIFLE_POS_CHANNELS: Array = [
	{
		"comp": 0, "i0": 0.05, "i1": 0.14,
		"keys": [
			[0.3, 0.0, 1.4714, 1.4714],
			[0.95, 1.0, 1.1075, 0.0],
			[1.0, 1.0, 0.0, 2.1851],
			[1.2985, 1.3216, 1.4699, 1.4699],
		],
	},
	{
		"comp": 1, "i0": 0.40, "i1": 0.07,
		"keys": [
			[0.0, 0.0, 1.2541, 1.2541],
			[0.9009, 0.9749, 0.8979, 1.0821],
			[1.0, 1.0, 0.2536, -0.0222],
			[1.302, 1.3267, 1.4436, 1.4436],
		],
	},
	{
		"comp": 2, "i0": 0.03, "i1": 0.0,
		"keys": [
			[0.1, 0.0, 1.0, 1.0],
			[0.95, 1.0, 1.0002, 0.0],
			[1.0, 1.0, 0.0, 2.6444],
			[1.299, 1.3217, 1.4627, 1.4627],
		],
	},
]

const RIFLE_ROT_CHANNELS: Array = [
	{
		"comp": 0, "i0": 0.0, "i1": 3.5,
		"keys": [
			[0.1, 0.0, 1.0, 1.0],
			[0.9498, 1.0, 1.0002, 0.0],
			[1.0, 1.0, 0.0, 2.5322],
			[1.3, 1.2002, 0.1442, 1.387],
		],
	},
	{
		"comp": 1, "i0": -25.0, "i1": 0.0,
		"keys": [
			[0.5, 0.0, 3.6406, 3.6406],
			[0.95, 1.0, 1.0917, 0.0],
			[1.0, 1.0, 0.0, 3.0852],
			[1.3023, 1.2889, 1.3888, 1.3888],
		],
	},
	{
		"comp": 2, "i0": -3.0, "i1": -56.89,
		"keys": [
			[0.3, 0.0, 1.8463, 1.8463],
			[0.95, 1.0, 1.0607, 0.0],
			[1.0, 1.0, 0.0, 5.7746],
			[1.0612, 1.1493, 0.8731, 0.1791],
			[1.495, 1.1988, 0.0219, 1.4836],
		],
	},
]

const PISTOL_POS_CHANNELS: Array = [
	{
		"comp": 0, "i0": 0.05, "i1": 0.15,
		"keys": [
			[0.3, 0.0, 1.4714, 1.4714],
			[0.95, 1.0, 1.1075, 0.0],
			[1.0, 1.0, 0.0, -0.055],
			[1.2985, 1.3216, 1.4699, 1.4699],
		],
	},
	{
		"comp": 1, "i0": 0.40, "i1": 0.07,
		"keys": [
			[0.0, 0.0, 1.5147, 1.5147],
			[0.9, 1.0, 0.129, 0.0],
			[1.0, 1.0, 0.0, -0.0222],
			[1.302, 1.3267, 1.4436, 1.4436],
		],
	},
	{
		"comp": 2, "i0": 0.03, "i1": 0.03,
		"keys": [
			[0.0, 0.0, 1.0, 1.0],
			[0.95, 1.0, 1.0002, 0.0],
			[1.0, 1.0, 0.0, -0.046],
			[1.299, 1.3217, 1.4627, 1.4627],
		],
	},
]

const PISTOL_ROT_CHANNELS: Array = [
	{
		"comp": 0, "i0": 0.0, "i1": 16.94,
		"keys": [
			[0.0, 0.0, 1.0, 1.0],
			[0.9498, 1.0, 1.0002, 0.0],
			[1.0, 1.0, 0.0, -0.0865],
			[1.3008, 1.2812, 1.387, 1.387],
		],
	},
	{
		"comp": 1, "i0": -25.0, "i1": -15.0,
		"keys": [
			[0.5, 0.0, 3.6406, 3.6406],
			[0.95, 1.0, 1.0917, 0.0],
			[1.0, 1.0, 0.0, -0.0651],
			[1.3023, 1.2889, 1.3888, 1.3888],
		],
	},
	{
		"comp": 2, "i0": -3.0, "i1": -60.0,
		"keys": [
			[0.3, 0.0, 1.8463, 1.8463],
			[0.95, 1.0, 1.0607, 0.0],
			[1.0, 1.0, 0.0, -0.1275],
			[1.2959, 1.1988, 0.0219, 1.4836],
		],
	},
]

const PRONE_POS_CHANNELS: Array = [
	{
		"comp": 0, "i0": 0.05, "i1": 0.05,
		"keys": [
			[0.3, 0.0, 1.4714, 1.4714],
			[0.95, 1.0, 1.1075, 0.0],
			[1.0, 1.0, 0.0, -0.055],
			[1.2985, 1.3216, 1.4699, 1.4699],
		],
	},
	{
		"comp": 1, "i0": 0.40, "i1": 0.40,
		"keys": [
			[0.0, 0.0, 1.5147, 1.5147],
			[0.9, 1.0, 0.129, 0.0],
			[1.0, 1.0, 0.0, -0.0222],
			[1.302, 1.3267, 1.4436, 1.4436],
		],
	},
	{
		"comp": 2, "i0": 0.03, "i1": 0.03,
		"keys": [
			[0.0, 0.0, 1.0, 1.0],
			[0.95, 1.0, 1.0002, 0.0],
			[1.0, 1.0, 0.0, -0.046],
			[1.299, 1.3217, 1.4627, 1.4627],
		],
	},
]

const PRONE_ROT_CHANNELS: Array = [
	{
		"comp": 0, "i0": -9.0, "i1": -9.0,
		"keys": [
			[0.0, 0.0, 1.0, 1.0],
			[0.9498, 1.0, 1.0002, 0.0],
			[1.0, 1.0, 0.0, -0.0865],
			[1.3008, 1.2812, 1.387, 1.387],
		],
	},
	{
		"comp": 1, "i0": -25.0, "i1": -25.0,
		"keys": [
			[0.5, 0.0, 3.6406, 3.6406],
			[0.95, 1.0, 1.0917, 0.0],
			[1.0, 1.0, 0.0, -0.0651],
			[1.3023, 1.2889, 1.3888, 1.3888],
		],
	},
	{
		"comp": 2, "i0": -3.0, "i1": -3.0,
		"keys": [
			[0.3, 0.0, 1.8463, 1.8463],
			[0.95, 1.0, 1.0607, 0.0],
			[1.0, 1.0, 0.0, -0.1275],
			[1.2959, 1.1988, 0.0219, 1.4836],
		],
	},
]


## Evaluates a clamped Unity cubic Hermite AnimationCurve (m_PreInfinity=2, m_PostInfinity=2).
static func eval_hermite_curve(keys: Array, t: float) -> float:
	var count := keys.size()
	if count == 0:
		return 0.0
	var first: Array = keys[0]
	if t <= float(first[0]):
		return float(first[1])
	var last: Array = keys[count - 1]
	if t >= float(last[0]):
		return float(last[1])

	for i in range(count - 1):
		var k0: Array = keys[i]
		var k1: Array = keys[i + 1]
		var t0 := float(k0[0])
		var t1 := float(k1[0])
		if t <= t1:
			var dt := t1 - t0
			if dt <= 0.000001:
				return float(k0[1])
			var u := (t - t0) / dt
			var u2 := u * u
			var u3 := u2 * u
			var v0 := float(k0[1])
			var v1 := float(k1[1])
			var m0 := float(k0[3]) * dt
			var m1 := float(k1[2]) * dt
			return (2.0 * u3 - 3.0 * u2 + 1.0) * v0 \
				+ (u3 - 2.0 * u2 + u) * m0 \
				+ (-2.0 * u3 + 3.0 * u2) * v1 \
				+ (u3 - u2) * m1
	return float(last[1])


## Computes Tarkov _fovScale [0.65..1.0] from vertical camera FOV [75°..50°].
static func compute_fov_scale(camera_fov_deg: float) -> float:
	var alpha := clampf((camera_fov_deg - FOV_MIN_DEG) / (FOV_MAX_DEG - FOV_MIN_DEG), 0.0, 1.0)
	return lerpf(1.0, FOV_SCALE_AT_MAX_FOV, alpha)


## TurnAwayEffector.set_FovScale (0x181e90b20): clamp((_fovScale - 0.65) / 0.35, 0.0, 1.0).
static func compute_normal_fov_scale(fov_scale: float) -> float:
	return clampf((fov_scale - FOV_SCALE_AT_MAX_FOV) / FOV_SCALE_SPAN, 0.0, 1.0)


## AnimVal.Process (0x181e914f0) in 1PV: lerp(Intensity, Intensity1, clamp(_blend, 0, 1)) * Curve(t).
static func evaluate_channels(channels: Array, overlap_value: float, stage2_blend: float) -> Vector3:
	var result := Vector3.ZERO
	var b := clampf(stage2_blend, 0.0, 1.0)
	for ch: Dictionary in channels:
		var comp := int(ch["comp"])
		var intensity := lerpf(float(ch["i0"]), float(ch["i1"]), b)
		var sample := eval_hermite_curve(ch["keys"] as Array, overlap_value)
		match comp:
			0:
				result.x = intensity * sample
			1:
				result.y = intensity * sample
			2:
				result.z = intensity * sample
	return result


static func get_pos_channels(preset: Preset) -> Array:
	match preset:
		Preset.PISTOL:
			return PISTOL_POS_CHANNELS
		Preset.PRONE:
			return PRONE_POS_CHANNELS
		_:
			return RIFLE_POS_CHANNELS


static func get_rot_channels(preset: Preset) -> Array:
	match preset:
		Preset.PISTOL:
			return PISTOL_ROT_CHANNELS
		Preset.PRONE:
			return PRONE_ROT_CHANNELS
		_:
			return RIFLE_ROT_CHANNELS


static func get_max_z_shift(preset: Preset) -> float:
	var pos_channels := get_pos_channels(preset)
	return float((pos_channels[1] as Dictionary)["i0"])


## Evaluates Tarkov TurnAwayPose in Godot Head/Wieldables space (+X right, +Y up, +Z back).
static func evaluate_wieldables_pose(
		preset: int,
		overlap_value: float,
		stage2_blend: float,
		fov_scale: float = FOV_SCALE_AT_MAX_FOV,
		origin_z_shift: float = 0.0
) -> Dictionary:
	if overlap_value <= 0.001:
		return {
			"eft_pos": Vector3.ZERO,
			"eft_rot_deg": Vector3.ZERO,
			"pos_offset": Vector3.ZERO,
			"rot_basis": Basis.IDENTITY,
			"rot_offset_deg": Vector3.ZERO,
			"left_elbow_shift": Vector3.ZERO,
			"right_elbow_shift": Vector3.ZERO,
		}

	var preset_enum := preset as Preset
	var eft_pos := evaluate_channels(get_pos_channels(preset_enum), overlap_value, stage2_blend)
	var eft_rot_deg := evaluate_channels(get_rot_channels(preset_enum), overlap_value, stage2_blend)

	var max_pull := maxf(0.0, get_max_z_shift(preset_enum) - origin_z_shift)
	eft_pos.y = clampf(eft_pos.y * fov_scale, 0.0, max_pull)

	var pos_offset := WEAPON_AXES * eft_pos
	var rot_basis := (WEAPON_AXES * Basis.from_euler(eft_rot_deg * (PI / 180.0), EULER_ORDER_YXZ) * WEAPON_AXES.transposed()).orthonormalized()
	var rot_offset_deg := rot_basis.get_euler(EULER_ORDER_YXZ) * (180.0 / PI)

	var elbow_x := lerpf(ELBOW_INTENSITY_STAGE1_X, ELBOW_INTENSITY_STAGE2_X, clampf(stage2_blend, 0.0, 1.0)) \
		* eval_hermite_curve(ELBOW_CURVE_X, overlap_value)
	var elbow_shift := Vector3(elbow_x, 0.0, 0.0)

	return {
		"eft_pos": eft_pos,
		"eft_rot_deg": eft_rot_deg,
		"pos_offset": pos_offset,
		"rot_basis": rot_basis,
		"rot_offset_deg": rot_offset_deg,
		"left_elbow_shift": elbow_shift,
		"right_elbow_shift": elbow_shift,
	}


## Evaluates Tarkov CameraShiftCurve target (negative in EFT -> positive +Z pullback in Godot).
static func evaluate_camera_z_target(overlap_value: float, normal_fov_scale: float) -> float:
	if overlap_value <= 0.001:
		return 0.0
	var eft_shift: float
	if overlap_value <= 1.0:
		eft_shift = eval_hermite_curve(CAMERA_SHIFT_CURVE, overlap_value) * normal_fov_scale
	else:
		eft_shift = CAMERA_SHIFT_AT_MAX_OVERLAP
	return -eft_shift
