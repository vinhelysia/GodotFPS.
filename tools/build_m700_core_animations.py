import json
import math
import sys
from pathlib import Path

sys.path.insert(0, r"D:\Decompile\output\eft-firearm\m700-reference")
import extract_m700_reference as mref
import UnityPy

PROJECT_ROOT = Path(r"d:\Decompile\godot-fps-cogito-master")
GRIPS_DIR = PROJECT_ROOT / "Assets" / "Weapons" / "FirstPersonArms" / "Grips"
OUT_LIB = PROJECT_ROOT / "Assets" / "Weapons" / "FirstPersonArms" / "m700_core_animations.tres"

REF_DIR = Path(r"D:\Decompile\output\eft-firearm\m700-reference")
PORT_DIR = Path(r"D:\Decompile\output\eft-firearm\m700-port")

# Weapon relative paths in EFT hierarchy
P_W = "Weapon_root/Weapon_root_anim/weapon"
P_TRIG = P_W + "/weapon_trigger"
P_BOLT = P_W + "/weapon_bolt"
P_BH = P_BOLT + "/weapon_bolthandle"
P_HAM = P_BOLT + "/weapon_hammer"
P_MAG = P_W + "/mod_magazine"
P_PAT = P_W + "/patron_in_weapon"
P_LCOL = "Base HumanLCollarbone"
P_LUP = P_LCOL + "/Base HumanLUpperarm"
P_LF1 = P_LUP + "/Base HumanLForearm1"
P_LF2 = P_LF1 + "/Base HumanLForearm2"
P_LF3 = P_LF2 + "/Base HumanLForearm3"
P_LP = P_LF3 + "/Base HumanLPalm"
P_RCOL = "Base HumanRCollarbone"
P_RUP = P_RCOL + "/Base HumanRUpperarm"
P_RF1 = P_RUP + "/Base HumanRForearm1"
P_RF2 = P_RF1 + "/Base HumanRForearm2"
P_RF3 = P_RF2 + "/Base HumanRForearm3"
P_RP = P_RF3 + "/Base HumanRPalm"

LEFT_DIGIT_NAMES = [f"Base HumanLDigit{d}{s}" for d in range(1, 6) for s in range(1, 4)]
RIGHT_DIGIT_NAMES = [f"Base HumanRDigit{d}{s}" for d in range(1, 6) for s in range(1, 4)]


def mat3_mul(a, b):
    return [
        [sum(a[i][k] * b[k][j] for k in range(3)) for j in range(3)]
        for i in range(3)
    ]


def mat3_T(a):
    return [[a[j][i] for j in range(3)] for i in range(3)]


def mat3_vec(a, v):
    return [sum(a[i][j] * v[j] for j in range(3)) for i in range(3)]


def quat_to_mat3(q):
    x, y, z, w = q
    xx, yy, zz = x * x, y * y, z * z
    xy, xz, yz = x * y, x * z, y * z
    wx, wy, wz = w * x, w * y, w * z
    return [
        [1.0 - 2.0 * (yy + zz), 2.0 * (xy - wz), 2.0 * (xz + wy)],
        [2.0 * (xy + wz), 1.0 - 2.0 * (xx + zz), 2.0 * (yz - wx)],
        [2.0 * (xz - wy), 2.0 * (yz + wx), 1.0 - 2.0 * (xx + yy)],
    ]


def mat3_to_quat(m):
    tr = m[0][0] + m[1][1] + m[2][2]
    if tr > 0.0:
        s = math.sqrt(tr + 1.0) * 2.0
        w = 0.25 * s
        x = (m[2][1] - m[1][2]) / s
        y = (m[0][2] - m[2][0]) / s
        z = (m[1][0] - m[0][1]) / s
    elif m[0][0] > m[1][1] and m[0][0] > m[2][2]:
        s = math.sqrt(1.0 + m[0][0] - m[1][1] - m[2][2]) * 2.0
        w = (m[2][1] - m[1][2]) / s
        x = 0.25 * s
        y = (m[0][1] + m[1][0]) / s
        z = (m[0][2] + m[2][0]) / s
    elif m[1][1] > m[2][2]:
        s = math.sqrt(1.0 + m[1][1] - m[0][0] - m[2][2]) * 2.0
        w = (m[0][2] - m[2][0]) / s
        x = (m[0][1] + m[1][0]) / s
        y = 0.25 * s
        z = (m[1][2] + m[2][1]) / s
    else:
        s = math.sqrt(1.0 + m[2][2] - m[0][0] - m[1][1]) * 2.0
        w = (m[1][0] - m[0][1]) / s
        x = (m[0][2] + m[2][0]) / s
        y = (m[1][2] + m[2][1]) / s
        z = 0.25 * s
    n = math.sqrt(x * x + y * y + z * z + w * w)
    return [x / n, y / n, z / n, w / n]


def v_sub(a, b):
    return [a[0] - b[0], a[1] - b[1], a[2] - b[2]]


def v_add(a, b):
    return [a[0] + b[0], a[1] + b[1], a[2] + b[2]]


def v_scale(a, s):
    return [a[0] * s, a[1] * s, a[2] * s]


def v_dot(a, b):
    return sum(a[i] * b[i] for i in range(3))


def v_norm(a):
    return math.sqrt(v_dot(a, a))


def v_unit(a):
    n = v_norm(a)
    return [x / n for x in a] if n > 1e-8 else [0.0, 0.0, 1.0]


def smoothstep(edge0, edge1, x):
    if edge1 <= edge0:
        return 1.0 if x >= edge1 else 0.0
    t = max(0.0, min(1.0, (x - edge0) / (edge1 - edge0)))
    return t * t * (3.0 - 2.0 * t)


def m700_rot_x(deg):
    rad = math.radians(deg)
    c, s = math.cos(rad), math.sin(rad)
    return [[1.0, 0.0, 0.0], [0.0, c, -s], [0.0, s, c]]


def m700_rot_z(deg):
    rad = math.radians(deg)
    c, s = math.cos(rad), math.sin(rad)
    return [[c, -s, 0.0], [s, c, 0.0], [0.0, 0.0, 1.0]]


def ensure_quat_hemisphere(q, prev):
    if prev is None:
        return q
    if sum(q[i] * prev[i] for i in range(4)) < 0.0:
        return [-x for x in q]
    return q


def fmt_f(x):
    if abs(x) < 1e-7:
        return "0"
    return f"{x:.6g}"


C_BIPED = [[-1.0, 0.0, 0.0], [0.0, 0.0, 1.0], [0.0, -1.0, 0.0]]
C_BIPED_T = mat3_T(C_BIPED)
S_X = [[-1.0, 0.0, 0.0], [0.0, 1.0, 0.0], [0.0, 0.0, 1.0]]
R_M700_FPA = [[0.0, 0.0, 1.0], [0.0, 1.0, 0.0], [-1.0, 0.0, 0.0]]
R_FPA_M700 = mat3_T(R_M700_FPA)
C_WEAPON = [[0.0, 0.0, 1.0], [-1.0, 0.0, 0.0], [0.0, 1.0, 0.0]]
C_WEAPON_T = mat3_T(C_WEAPON)


def mat4_pos(m):
    return [m[0][3], m[1][3], m[2][3]]


def mat4_rot(m):
    return [[m[i][j] for j in range(3)] for i in range(3)]


def fpa_pos_of(u_mat):
    return mat3_vec(S_X, mat4_pos(u_mat))


def fpa_rot_biped_of(u_mat):
    return mat3_mul(S_X, mat3_mul(mat4_rot(u_mat), C_BIPED))


def fpa_rot_weapon_of(u_mat):
    return mat3_mul(S_X, mat3_mul(mat4_rot(u_mat), C_WEAPON))


def eval_unity_fk(nodes, rest_bones, pose_dict=None):
    world = {}
    for node in nodes:
        rp = node["rel_path"]
        rb = rest_bones[rp]
        lp = list(rb["local_position"])
        lq = list(rb["local_rotation_quat"])
        if pose_dict and rp in pose_dict:
            ov = pose_dict[rp]
            if "pos" in ov:
                lp = list(ov["pos"])
            if "quat" in ov:
                lq = list(ov["quat"])
        m_local = mref.compose_trs(lp, lq, (1.0, 1.0, 1.0))
        par = node["parent_rel_path"]
        world[rp] = m_local if par is None else mref.mat4_mul(world[par], m_local)
    return world


def solve_elbow_pole(p_upper, p_forearm, p_palm, min_dist=0.35):
    arm_vec = v_sub(p_palm, p_upper)
    len2 = v_dot(arm_vec, arm_vec)
    rel = v_sub(p_forearm, p_upper)
    t_proj = v_dot(rel, arm_vec) / max(len2, 1e-6)
    proj = v_add(p_upper, v_scale(arm_vec, t_proj))
    bend_dir = v_sub(p_forearm, proj)
    dist = max(v_norm(bend_dir) * 2.0, min_dist)
    return v_add(proj, v_scale(v_unit(bend_dir), dist))


def get_local_arm_rot_godot(nodes_by_name, rest_bones, ov, bone_name):
    n = nodes_by_name[bone_name]
    rp = n["rel_path"]
    lq = ov.get(rp, {}).get("quat", rest_bones[rp]["local_rotation_quat"])
    m_loc_u = mref.compose_trs((0.0, 0.0, 0.0), lq, (1.0, 1.0, 1.0))
    r_loc_u = [[m_loc_u[i][j] for j in range(3)] for i in range(3)]
    return mat3_to_quat(mat3_mul(C_BIPED_T, mat3_mul(r_loc_u, C_BIPED)))


def write_grip_pose(path: Path, rotations_16):
    lines = [
        '[gd_resource type="Resource" script_class="FirearmGripPose" load_steps=2 format=3]',
        "",
        '[ext_resource type="Script" path="res://Scripts/Weapons/Helpers/firearm_grip_pose.gd" id="1_grip"]',
        "",
        "[resource]",
        'script = ExtResource("1_grip")',
        "rotations = Array[Quaternion](["
        + ", ".join(
            f"Quaternion({fmt_f(q[0])}, {fmt_f(q[1])}, {fmt_f(q[2])}, {fmt_f(q[3])})"
            for q in rotations_16
        )
        + "])",
    ]
    path.write_text("\n".join(lines) + "\n", encoding="utf-8")


def extract_grip_array(nodes_by_name, rest_bones, ov, palm_name, digit_names):
    out = [get_local_arm_rot_godot(nodes_by_name, rest_bones, ov, palm_name)]
    for dn in digit_names:
        out.append(get_local_arm_rot_godot(nodes_by_name, rest_bones, ov, dn))
    return out


class SampleFrame:
    def __init__(self, t, wk, ov, cal, extra=None):
        self.t = t
        self.wk = wk
        self.ov = ov
        self.cal = cal
        self.extra = extra or {}


def sample_clip_segment(clips, h2r, nodes, rest_bones, cal, segments, dt=1.0 / 60.0):
    """Sample a concatenated list of (clip_name, speed_scale, mode_dict) at fixed fps."""
    frames = []
    t_accum = 0.0
    for seg_idx, (cname, speed, mode) in enumerate(segments):
        tr = clips[cname]
        ev = mref.ClipEvaluator(tr, h2r)
        raw_dur = float(tr["m_MuscleClip"]["m_StopTime"])
        play_dur = raw_dur / speed
        steps = max(2, int(round(play_dur / dt)))
        start_k = 0 if seg_idx == 0 else 1
        for k in range(start_k, steps + 1):
            u = k / steps
            t_raw = u * raw_dur
            t_out = t_accum + u * play_dur
            ov = ev.eval_pose(t_raw)
            wk = eval_unity_fk(nodes, rest_bones, ov)
            frames.append(SampleFrame(t_out, wk, ov, cal, {**mode, "seg": cname, "u": u}))
        t_accum += play_dur
    return frames, t_accum


def compute_weights_and_transforms(frame: SampleFrame, ref_data):
    """Map one EFT SampleFrame to M700 Godot node local transforms."""
    wk = frame.wk
    ov = frame.ov
    cal = frame.cal
    ex = frame.extra

    S = cal["m700_scale"]
    INV_S = cal["inv_m700_scale"]
    fpa_origin_m = cal["fpa_origin_m"]
    r_grip_base_pos = cal["right_hand_grip"]["pos_m700"]
    r_grip_base_rot = quat_to_mat3(cal["right_hand_grip"]["quat_m700"])
    l_grip_base_pos = cal["left_hand_grip"]["pos_m700"]
    l_grip_base_rot = quat_to_mat3(cal["left_hand_grip"]["quat_m700"])
    r_elbow_rest_fpa = cal["right_elbow_fpa"]
    l_elbow_rest_fpa = cal["left_elbow_fpa"]

    mech = cal["mechanics"]
    offs = cal["offsets_m"]

    w_idle_p_fpa = ref_data["w_idle_p_fpa"]
    w_idle_r_fpa = ref_data["w_idle_r_fpa"]
    w_idle_r_t = mat3_T(w_idle_r_fpa)

    # Current EFT weapon transform in FPA
    pw_fpa = fpa_pos_of(wk[P_W])
    rw_fpa = fpa_rot_weapon_of(wk[P_W])

    # Convert to M700 metric delta relative to idle_armed weapon pose:
    # Note: EFT weapon bone (P_W) pivots at the buttstock (weapon_root_m ~= [-0.4614, -0.0058, 0]), NOT M700 origin (0,0,0)!
    # A point x attached to M700 transforms as T(x) = w_rest + wp_delta + wr_rel * (x - w_rest)
    # = [wp_delta + (I - wr_rel) * w_rest] + wr_rel * x.
    wp_delta_m = mat3_vec(w_idle_r_t, v_sub(pw_fpa, w_idle_p_fpa))
    w_scale = ex.get("weapon_motion_scale", 1.0)
    wr_rel = mat3_mul(w_idle_r_t, rw_fpa)
    if w_scale == 0.0:
        wp_fixed_m = [0.0, 0.0, 0.0]
        wr_rel = [[1.0, 0.0, 0.0], [0.0, 1.0, 0.0], [0.0, 0.0, 1.0]]
    else:
        wp_delta_scaled = v_scale(wp_delta_m, w_scale)
        pivot_comp_m = v_sub(ref_data["weapon_root_m"], mat3_vec(wr_rel, ref_data["weapon_root_m"]))
        wp_fixed_m = v_add(wp_delta_scaled, pivot_comp_m)

    wp_m700 = v_scale(wp_fixed_m, INV_S)
    wq_m700 = mat3_to_quat(wr_rel)

    # M700 current metric transform (world rel M700 rest root): T_m700_w(x) = wp_fixed_m + wr_rel * x
    # And FPA <-> M700 metric: p_m = fpa_origin_m + R_M700_FPA * p_fpa
    def fpa_to_m700_m(p_fpa):
        return v_add(fpa_origin_m, mat3_vec(R_M700_FPA, p_fpa))

    # --- Mechanical Weapon Parts (in M700 local coordinates) ---
    # 1. Trigger (child of m700 root, so it must carry Body's rigid transform wp_fixed + wr_rel * rest)
    trig_eul = ov.get(P_TRIG, {}).get("euler_zyx", ref_data["rest_bones"][P_TRIG]["local_euler_zyx_deg"])
    trig_pull_deg = float(trig_eul[0])  # +7.91 deg in EFT -> -7.91 deg Z in M700
    trig_pos_m = v_add(wp_fixed_m, mat3_vec(wr_rel, [x * S for x in mech["trigger_rest_m700"]]))
    trig_pos_m700 = v_scale(trig_pos_m, INV_S)
    trig_q = mat3_to_quat(mat3_mul(wr_rel, m700_rot_z(-trig_pull_deg)))

    # 2. Bolt travel (along -X in M700_m rel idle EFT bolt rest)
    p_bolt_rel_w = mat3_vec(mat3_T(rw_fpa), v_sub(fpa_pos_of(wk[P_BOLT]), pw_fpa))
    bolt_dx_m = p_bolt_rel_w[0] - ref_data["eft_bolt_rest_rel_w"][0]
    if "force_bolt_dx_m" in ex:
        bolt_dx_m = ex["force_bolt_dx_m"]
    bolt_dx_m = max(mech["bolt_travel_m"], min(0.0, bolt_dx_m))
    bolt_pos_m700 = [
        mech["bolt_rest_m700"][0] + bolt_dx_m * INV_S,
        mech["bolt_rest_m700"][1],
        mech["bolt_rest_m700"][2],
    ]

    # 3. BoltHandle lift rotation around +X (scaled 0..-90 EFT -> 0..-76 M700 for TAC30 clearance!)
    bh_eul = ov.get(P_BH, {}).get("euler_zyx", ref_data["rest_bones"][P_BH]["local_euler_zyx_deg"])
    raw_bh_deg = float(bh_eul[1])  # 0 to -90
    if "force_bh_frac" in ex:
        bh_frac = ex["force_bh_frac"]
    else:
        bh_frac = max(0.0, min(1.0, -raw_bh_deg / 90.0))
    bh_deg_x = bh_frac * mech["bolt_unlock_deg_x"]
    bh_q = mat3_to_quat(m700_rot_x(bh_deg_x))

    # 4. Hammer (parented under Rig/Bolt): rest = 0 (uncocked), cocked = -0.013659 along X_m700
    # In EFT m700_fire: +50.41 mm = cocked, +44.33 mm = fired (-6.08 mm travel).
    ham_pos_u = ov.get(P_HAM, {}).get("pos", ref_data["rest_bones"][P_HAM]["local_position"])
    ham_raw_mm = float(ham_pos_u[1]) * 1000.0
    cock_frac = max(0.0, min(1.0, (ham_raw_mm - 44.33) / 6.08))
    if "force_cock_frac" in ex:
        cock_frac = ex["force_cock_frac"]
    hammer_pos_rel_bolt = [
        mech["hammer_rest_m700"][0] - mech["bolt_rest_m700"][0] + cock_frac * mech["hammer_cocked_dx_m700"],
        0.0,
        0.0,
    ]

    # 5. Magazine (AICS-10, child of Rig): follows EFT mod_magazine delta rel weapon + M700_MAG_REST_M700
    pm_rel_w = mat3_vec(mat3_T(rw_fpa), v_sub(fpa_pos_of(wk[P_MAG]), pw_fpa))
    mag_delta_m = v_sub(pm_rel_w, ref_data["eft_mag_rest_rel_w"])
    mag_r_fpa = fpa_rot_weapon_of(wk[P_MAG])
    mag_rot_rel_w = mat3_mul(mat3_T(rw_fpa), mag_r_fpa)
    mag_pos_m700 = [
        mech["mag_rest_m700"][0] + mag_delta_m[0] * INV_S,
        mech["mag_rest_m700"][1] + mag_delta_m[1] * INV_S,
        mech["mag_rest_m700"][2] + mag_delta_m[2] * INV_S,
    ]
    mag_q_m700 = mat3_to_quat(mag_rot_rel_w)

    # 6. Cartridge (7.62x51 single round, child of Rig): follows EFT patron_in_weapon + breech_shift_m envelope
    ppat_rel_w = mat3_vec(mat3_T(rw_fpa), v_sub(fpa_pos_of(wk[P_PAT]), pw_fpa))
    pat_delta_m = v_sub(ppat_rel_w, ref_data["eft_pat_rest_rel_w"])
    pat_r_fpa = fpa_rot_weapon_of(wk[P_PAT])
    pat_rot_rel_w = mat3_mul(mat3_T(rw_fpa), pat_r_fpa)
    w_breech = ex.get("breech_weight", 0.0)
    pat_delta_shifted_m = v_add(pat_delta_m, v_scale(offs["breech_shift_m"], w_breech))
    # Anchor Cartridge rest to EFT patron rest -> wait at load_loop u=0.50:
    # eft_pat_breech_m + breech_shift_m == m700_pat_breech_m = M700_CARTRIDGE_REST_M + [-0.020, -0.011, 0]!
    # Note: pat_delta_m ALREADY subtracts eft_pat_rest_rel_w. Wait:
    # eft_pat_breech_m - M700_CARTRIDGE_REST_M = (eft_pat_rest_rel_w + weapon_root_m + pat_delta_breech) - M700_CARTRIDGE_REST_M
    # Look! Because breech_shift_m was computed as m700_pat_breech_m - eft_pat_breech_m,
    # M700_CARTRIDGE_REST_M + (eft_pat_breech_m - eft_pat_rest) != m700_pat_breech_m unless we add (eft_pat_rest_m - M700_CARTRIDGE_REST_M)!
    # Let's check: at load_loop, pat_pos_m SHOULD equal (weapon_root_m + ppat_rel_w + w_breech * breech_shift_m) - weapon_root_m = ppat_rel_w + w_breech * breech_shift_m when w_breech=1!
    # Check: when w_breech = 0, pat_pos_m = M700_CARTRIDGE_REST_M + pat_delta_m; when w_breech = 1, we want weapon_m pos = eft_pat_pos_m + breech_shift_m -> rel chamber = (eft_pat_rest_m - M700_CARTRIDGE_REST_M) + pat_delta_m + breech_shift_m!
    # Notice eft_pat_rest_m = [0.0426, 0.0162, 0] vs M700_CARTRIDGE_REST_M = [0.0, 0.0263, 0], diff = [+0.0426, -0.0101, 0]!
    pat_origin_diff_m = v_sub(ref_data["eft_pat_rest_m"], [x * S for x in mech["cartridge_rest_m700"]])
    pat_pos_m = v_add(
        [x * S for x in mech["cartridge_rest_m700"]],
        v_add(pat_delta_m, v_add(pat_origin_diff_m, v_scale(offs["breech_shift_m"], w_breech))),
    )
    pat_pos_m700 = v_scale(pat_pos_m, INV_S)
    pat_q_m700 = mat3_to_quat(pat_rot_rel_w)

    # --- Hand IK Targets (ClipMotion & ReloadMotion in 1:1 meters!) ---
    # HandGrip is child of M700 root; Body moves by T(x) = wp_fixed_m + wr_rel * x.
    rp_fpa_raw = fpa_pos_of(wk[P_RP])
    rp_rot_fpa_raw = fpa_rot_biped_of(wk[P_RP])
    rp_m_raw = fpa_to_m700_m(rp_fpa_raw)
    rp_rot_m = mat3_mul(R_M700_FPA, rp_rot_fpa_raw)

    # Apply weapon-local shifts to RightPalm:
    # 1) When grabbing bolt handle (w_bolt in [0..1]), anchor EFT pocket onto ACTUAL M700 knob(bh_deg_x, bolt_dx_m)!
    w_bolt = ex.get("bolt_grab_weight", 0.0)
    if w_bolt > 1e-4:
        # Actual M700 knob position rel weapon rest at current bh_deg_x and bolt_dx_m:
        knob_rel_piv_m = v_sub(ref_data["m700_knob_rest_m"], [x * S for x in mech["bolthandle_pivot_m700"]])
        knob_rot_m = mat3_vec(m700_rot_x(math.radians(bh_deg_x)), knob_rel_piv_m)
        knob_cur_rel_w_m = v_add([x * S for x in mech["bolthandle_pivot_m700"]], knob_rot_m)
        knob_cur_rel_w_m[0] += bolt_dx_m
        # World M700_m position of current M700 knob on animated weapon:
        m700_knob_world_m = v_add(wp_fixed_m, mat3_vec(wr_rel, knob_cur_rel_w_m))
        # Compute current EFT pocket world M700_m using current RDigit13, RDigit22, RDigit23!
        p_rd13_m = fpa_to_m700_m(fpa_pos_of(wk[P_RP + "/Base HumanRDigit11/Base HumanRDigit12/Base HumanRDigit13"]))
        p_rd22_m = fpa_to_m700_m(fpa_pos_of(wk[P_RP + "/Base HumanRDigit21/Base HumanRDigit22"]))
        p_rd23_m = fpa_to_m700_m(fpa_pos_of(wk[P_RP + "/Base HumanRDigit21/Base HumanRDigit22/Base HumanRDigit23"]))
        eft_pocket_world_m = v_scale(v_add(p_rd13_m, v_scale(v_add(p_rd22_m, p_rd23_m), 0.5)), 0.5)
        # Apply delta scaled by wr_rel weight? Wait both are already in animated M700 world space!
        bolt_delta_world_m = v_sub(m700_knob_world_m, eft_pocket_world_m)
        rp_m_raw = v_add(rp_m_raw, v_scale(bolt_delta_world_m, w_bolt))

    # 2) When loading single round (w_breech in [0..1]), apply wr_rel * (breech_shift_m + pat_origin_diff_m)?
    # Check: during u=0.50 of load_loop, shifting Cartridge AND RPalm identically by breech_shift_m keeps RPalm-to-Cartridge distance IDENTICAL to EFT!
    if w_breech > 1e-4:
        breech_shift_world = mat3_vec(wr_rel, v_scale(offs["breech_shift_m"], w_breech))
        rp_m_raw = v_add(rp_m_raw, breech_shift_world)

    # Convert rp_m_raw back if w_scale == 0.0 (weapon fixed) -> wait keep rp_m_raw relative to weapon if w_scale != 1.0
    if w_scale == 0.0:
        # Remove raw weapon motion so hand rides cleanly with motionless weapon
        rp_rel_raw_w = mat3_vec(mat3_T(fpa_rot_weapon_of(wk[P_W])), v_sub(rp_fpa_raw, pw_fpa))
        rp_m_raw = v_add(ref_data["weapon_root_m"], rp_rel_raw_w)
        rp_rot_m = mat3_mul(R_M700_FPA, mat3_mul(w_idle_r_fpa, mat3_mul(mat3_T(rw_fpa), rp_rot_fpa_raw)))

    # Express RightTarget in RightHandGrip local space (1:1 meters):
    clip_motion_pos = mat3_vec(mat3_T(r_grip_base_rot), v_sub(rp_m_raw, v_scale(r_grip_base_pos, S)))
    clip_motion_q = mat3_to_quat(mat3_mul(mat3_T(r_grip_base_rot), rp_rot_m))

    # Left Hand (Forend shift OR Mag shift)
    lp_fpa_raw = fpa_pos_of(wk[P_LP])
    lp_rot_fpa_raw = fpa_rot_biped_of(wk[P_LP])
    lp_m_raw = fpa_to_m700_m(lp_fpa_raw)
    lp_rot_m = mat3_mul(R_M700_FPA, lp_rot_fpa_raw)

    w_forend = ex.get("forend_weight", 1.0)
    w_mag = ex.get("mag_weight", 0.0)
    left_shift_local_m = v_add(
        v_scale(offs["left_forend_shift_m"], w_forend),
        v_scale(offs["mag_shift_m"], w_mag),
    )
    if w_scale == 0.0:
        lp_rel_raw_w = mat3_vec(mat3_T(fpa_rot_weapon_of(wk[P_W])), v_sub(lp_fpa_raw, pw_fpa))
        lp_m_raw = v_add(v_add(ref_data["weapon_root_m"], lp_rel_raw_w), left_shift_local_m)
        lp_rot_m = mat3_mul(R_M700_FPA, mat3_mul(w_idle_r_fpa, mat3_mul(mat3_T(rw_fpa), lp_rot_fpa_raw)))
    else:
        lp_m_raw = v_add(lp_m_raw, mat3_vec(wr_rel, left_shift_local_m))

    reload_motion_pos = mat3_vec(mat3_T(l_grip_base_rot), v_sub(lp_m_raw, v_scale(l_grip_base_pos, S)))
    reload_motion_q = mat3_to_quat(mat3_mul(mat3_T(l_grip_base_rot), lp_rot_m))

    # Elbows (inside FirstPersonArms coordinates, delta rel elbow_rest_fpa!)
    # Shift LPalm/RPalm in FPA matching shifted hands for accurate pole plane!
    rp_fpa_shifted = mat3_vec(R_FPA_M700, v_sub(rp_m_raw, fpa_origin_m))
    lp_fpa_shifted = mat3_vec(R_FPA_M700, v_sub(lp_m_raw, fpa_origin_m))
    r_elbow_fpa = solve_elbow_pole(fpa_pos_of(wk[P_RUP]), fpa_pos_of(wk[P_RF1]), rp_fpa_shifted)
    l_elbow_fpa = solve_elbow_pole(fpa_pos_of(wk[P_LUP]), fpa_pos_of(wk[P_LF1]), lp_fpa_shifted)
    r_elbow_motion = v_sub(r_elbow_fpa, r_elbow_rest_fpa)
    l_elbow_motion = v_sub(l_elbow_fpa, l_elbow_rest_fpa)

    # Collarbones (pos + rot in Skeleton3D FPA space!)
    l_col_pos = fpa_pos_of(wk[P_LCOL])
    l_col_rot = mat3_to_quat(fpa_rot_biped_of(wk[P_LCOL]))
    r_col_pos = fpa_pos_of(wk[P_RCOL])
    r_col_rot = mat3_to_quat(fpa_rot_biped_of(wk[P_RCOL]))

    nbn = ref_data["nodes_by_name"]
    rb = ref_data["rest_bones"]

    # Forearm2/3 twist bones + all digits
    rot_bones = {
        "Base HumanLForearm2": get_local_arm_rot_godot(nbn, rb, ov, "Base HumanLForearm2"),
        "Base HumanLForearm3": get_local_arm_rot_godot(nbn, rb, ov, "Base HumanLForearm3"),
        "Base HumanRForearm2": get_local_arm_rot_godot(nbn, rb, ov, "Base HumanRForearm2"),
        "Base HumanRForearm3": get_local_arm_rot_godot(nbn, rb, ov, "Base HumanRForearm3"),
    }
    for dn in LEFT_DIGIT_NAMES + RIGHT_DIGIT_NAMES:
        rot_bones[dn] = get_local_arm_rot_godot(nbn, rb, ov, dn)

    return {
        "t": frame.t,
        "wp": wp_m700,
        "wq": wq_m700,
        "trig_pos": trig_pos_m700,
        "trig_q": trig_q,
        "bolt_pos": bolt_pos_m700,
        "bh_q": bh_q,
        "hammer_pos": hammer_pos_rel_bolt,
        "mag_pos": mag_pos_m700,
        "mag_q": mag_q_m700,
        "pat_pos": pat_pos_m700,
        "pat_q": pat_q_m700,
        "clip_motion_pos": clip_motion_pos,
        "clip_motion_q": clip_motion_q,
        "reload_motion_pos": reload_motion_pos,
        "reload_motion_q": reload_motion_q,
        "r_elbow_motion": r_elbow_motion,
        "l_elbow_motion": l_elbow_motion,
        "l_col_pos": l_col_pos,
        "l_col_q": l_col_rot,
        "r_col_pos": r_col_pos,
        "r_col_q": r_col_rot,
        "rot_bones": rot_bones,
        "l_poser_w": ex.get("l_poser_w", 1.0),
        "r_poser_w": ex.get("r_poser_w", 1.0),
        "pat_vis": ex.get("pat_vis", False),
    }


def make_anim_block(anim_name, duration, states, loop_mode=0, method_events=None, key_pat_vis=True, only_index_finger=False):
    lines = [f'[sub_resource type="Animation" id="Animation_{anim_name}"]']
    lines.append(f'resource_name = "{anim_name}"')
    lines.append(f"length = {fmt_f(duration)}")
    if loop_mode != 0:
        lines.append(f"loop_mode = {loop_mode}")

    ti = 0

    def add_v3(path_str, vals):
        nonlocal ti
        lines.append(f'tracks/{ti}/type = "position_3d"')
        lines.append(f'tracks/{ti}/imported = false')
        lines.append(f'tracks/{ti}/enabled = true')
        lines.append(f'tracks/{ti}/path = NodePath("{path_str}")')
        lines.append(f'tracks/{ti}/interp = 1')
        lines.append(f'tracks/{ti}/loop_wrap = true')
        arr = []
        for t, v in vals:
            arr.extend([fmt_f(t), "1", fmt_f(v[0]), fmt_f(v[1]), fmt_f(v[2])])
        lines.append(f'tracks/{ti}/keys = PackedFloat32Array({", ".join(arr)})')
        ti += 1

    def add_q4(path_str, vals):
        nonlocal ti
        lines.append(f'tracks/{ti}/type = "rotation_3d"')
        lines.append(f'tracks/{ti}/imported = false')
        lines.append(f'tracks/{ti}/enabled = true')
        lines.append(f'tracks/{ti}/path = NodePath("{path_str}")')
        lines.append(f'tracks/{ti}/interp = 1')
        lines.append(f'tracks/{ti}/loop_wrap = true')
        arr = []
        prev = None
        for t, q in vals:
            q = ensure_quat_hemisphere(q, prev)
            prev = q
            arr.extend([fmt_f(t), "1", fmt_f(q[0]), fmt_f(q[1]), fmt_f(q[2]), fmt_f(q[3])])
        lines.append(f'tracks/{ti}/keys = PackedFloat32Array({", ".join(arr)})')
        ti += 1

    def add_val(path_str, vals, update_mode=1):
        nonlocal ti
        lines.append(f'tracks/{ti}/type = "value"')
        lines.append(f'tracks/{ti}/imported = false')
        lines.append(f'tracks/{ti}/enabled = true')
        lines.append(f'tracks/{ti}/path = NodePath("{path_str}")')
        lines.append(f'tracks/{ti}/interp = 1')
        lines.append(f'tracks/{ti}/loop_wrap = true')
        ts = ", ".join(fmt_f(t) for t, _ in vals)
        tr = ", ".join("1" for _ in vals)
        vs = ", ".join(str(v).lower() if isinstance(v, bool) else fmt_f(v) for _, v in vals)
        lines.append(f'tracks/{ti}/keys = {{\n"times": PackedFloat32Array({ts}),\n"transitions": PackedFloat32Array({tr}),\n"update": {update_mode},\n"values": [{vs}]\n}}')
        ti += 1

    if only_index_finger:
        for bn in ("Base HumanRDigit21", "Base HumanRDigit22", "Base HumanRDigit23"):
            add_q4(f"FirstPersonArms/Model/FirstPersonArms/Skeleton3D:{bn}", [(s["t"], s["rot_bones"][bn]) for s in states])
        return "\n".join(lines)

    # Body and Rig move together; Optic_Mount is parented under Body so TAC30 stays welded at its rail offset!
    for node_p in ("Body", "Rig"):
        add_v3(node_p, [(s["t"], s["wp"]) for s in states])
        add_q4(node_p, [(s["t"], s["wq"]) for s in states])

    add_v3("trigger", [(s["t"], s["trig_pos"]) for s in states])
    add_q4("trigger", [(s["t"], s["trig_q"]) for s in states])
    add_v3("Rig/Bolt", [(s["t"], s["bolt_pos"]) for s in states])
    add_q4("Rig/Bolt/BoltHandle", [(s["t"], s["bh_q"]) for s in states])
    add_v3("Rig/Bolt/Hammer", [(s["t"], s["hammer_pos"]) for s in states])
    add_v3("Rig/Magazine", [(s["t"], s["mag_pos"]) for s in states])
    add_q4("Rig/Magazine", [(s["t"], s["mag_q"]) for s in states])
    add_v3("Rig/Cartridge", [(s["t"], s["pat_pos"]) for s in states])
    add_q4("Rig/Cartridge", [(s["t"], s["pat_q"]) for s in states])
    if key_pat_vis:
        add_val("Rig/Cartridge:visible", [(s["t"], bool(s["pat_vis"])) for s in states], update_mode=1)

    add_v3("Hands/RightHandGrip/ClipMotion", [(s["t"], s["clip_motion_pos"]) for s in states])
    add_q4("Hands/RightHandGrip/ClipMotion", [(s["t"], s["clip_motion_q"]) for s in states])
    add_v3("Hands/LeftHandGrip/ReloadMotion", [(s["t"], s["reload_motion_pos"]) for s in states])
    add_q4("Hands/LeftHandGrip/ReloadMotion", [(s["t"], s["reload_motion_q"]) for s in states])
    add_v3("FirstPersonArms/RightElbowMotion", [(s["t"], s["r_elbow_motion"]) for s in states])
    add_v3("FirstPersonArms/LeftElbowMotion", [(s["t"], s["l_elbow_motion"]) for s in states])

    skel = "FirstPersonArms/Model/FirstPersonArms/Skeleton3D:"
    add_v3(skel + "Base HumanLCollarbone", [(s["t"], s["l_col_pos"]) for s in states])
    add_q4(skel + "Base HumanLCollarbone", [(s["t"], s["l_col_q"]) for s in states])
    add_v3(skel + "Base HumanRCollarbone", [(s["t"], s["r_col_pos"]) for s in states])
    add_q4(skel + "Base HumanRCollarbone", [(s["t"], s["r_col_q"]) for s in states])

    for bn in ["Base HumanLForearm2", "Base HumanLForearm3", "Base HumanRForearm2", "Base HumanRForearm3"] + LEFT_DIGIT_NAMES + RIGHT_DIGIT_NAMES:
        add_q4(skel + bn, [(s["t"], s["rot_bones"][bn]) for s in states])

    add_val("FirstPersonArms/Model/FirstPersonArms/Skeleton3D/LeftHandPoser:grip_weight", [(s["t"], float(s["l_poser_w"])) for s in states], update_mode=0)
    add_val("FirstPersonArms/Model/FirstPersonArms/Skeleton3D/RightHandPoser:grip_weight", [(s["t"], float(s["r_poser_w"])) for s in states], update_mode=0)

    if method_events:
        lines.append(f'tracks/{ti}/type = "method"')
        lines.append(f'tracks/{ti}/imported = false')
        lines.append(f'tracks/{ti}/enabled = true')
        lines.append(f'tracks/{ti}/path = NodePath(".")')
        lines.append(f'tracks/{ti}/interp = 1')
        lines.append(f'tracks/{ti}/loop_wrap = true')
        ev_sorted = sorted(method_events, key=lambda x: x[0])
        ts = ", ".join(fmt_f(t) for t, _, _ in ev_sorted)
        tr = ", ".join("1" for _ in ev_sorted)
        vals = []
        for _, mname, args in ev_sorted:
            arg_str = ", ".join(f'"{a}"' if isinstance(a, str) else fmt_f(a) for a in args)
            vals.append(f'{{"args": [{arg_str}], "method": &"{mname}"}}')
        lines.append(f'tracks/{ti}/keys = {{\n"times": PackedFloat32Array({ts}),\n"transitions": PackedFloat32Array({tr}),\n"values": [{", ".join(vals)}]\n}}')
        ti += 1

    return "\n".join(lines)


def main():
    cal = json.loads((PORT_DIR / "calibration.json").read_text())
    sh = json.loads((REF_DIR / "source_hierarchy.json").read_text())
    sr = json.loads((REF_DIR / "skeleton_rest_matrices.json").read_text())
    nodes = sh["nodes"]
    nodes_by_name = {n["name"]: n for n in nodes}
    h2r = {int(n["path_hash"]): n["rel_path"] for n in nodes}
    rest_bones = {b["rel_path"]: b for b in sr["bones"].values()}

    needed_clips = [
        "m700_idle_armed", "m700_fire", "m700_fire_dry", "m700_fire_chambering_0",
        "m700_bolt_open", "m700_on_catch", "m700_bolt_close",
        "m700_bolt_open_to_load", "m700_load_loop", "m700_bolt_close_from_load",
        "m700_hands_out_half_1", "m700_mag_out_0", "m700_mag_out_all_0",
        "m700_mag_in_0", "m700_hands_in_half_2",
        "m700_out_to_idle", "m700_idle_to_out", "m700_patrol",
    ]
    want = set(needed_clips)
    clips = {}
    for rel in (mref.CLIENT_ASSETS_REL, mref.SPIRIT_ANIM_REL, mref.ANIM_FIX_REL, mref.SIMPLE_ANIM_REL, mref.ADD_HANDS_REL):
        env = UnityPy.load(str(mref.CONTENT_DIR / rel))
        for obj in env.objects:
            if obj.type.name == "AnimationClip":
                tr = obj.read_typetree()
                nm = tr.get("m_Name", "")
                if nm in want and nm not in clips:
                    clips[nm] = tr

    ev_idle = mref.ClipEvaluator(clips["m700_idle_armed"], h2r)
    idle_ov = ev_idle.eval_pose(0.0)
    w_idle = eval_unity_fk(nodes, rest_bones, idle_ov)
    w_idle_p_fpa = fpa_pos_of(w_idle[P_W])
    w_idle_r_fpa = fpa_rot_weapon_of(w_idle[P_W])
    w_idle_r_t = mat3_T(w_idle_r_fpa)

    def rel_w_m(p_path, wk):
        return mat3_vec(mat3_T(fpa_rot_weapon_of(wk[P_W])), v_sub(fpa_pos_of(wk[p_path]), fpa_pos_of(wk[P_W])))

    S = cal["m700_scale"]
    ref_data = {
        "rest_bones": rest_bones,
        "nodes_by_name": nodes_by_name,
        "w_idle_p_fpa": w_idle_p_fpa,
        "w_idle_r_fpa": w_idle_r_fpa,
        "weapon_root_m": v_add(cal["fpa_origin_m"], mat3_vec(R_M700_FPA, w_idle_p_fpa)),
        "eft_bolt_rest_rel_w": rel_w_m(P_BOLT, w_idle),
        "eft_mag_rest_rel_w": rel_w_m(P_MAG, w_idle),
        "eft_pat_rest_rel_w": rel_w_m(P_PAT, w_idle),
        "eft_pat_rest_m": v_add(cal["fpa_origin_m"], mat3_vec(R_M700_FPA, fpa_pos_of(w_idle[P_PAT]))),
        "m700_knob_rest_m": [-0.183046 * S, -0.002059 * S, 0.089194 * S],
    }

    # --- Generate 4 FirearmGripPose resources ---
    GRIPS_DIR.mkdir(parents=True, exist_ok=True)
    ev_mag = mref.ClipEvaluator(clips["m700_mag_out_0"], h2r)
    mag_ov = ev_mag.eval_pose(ev_mag.duration * 0.333)
    ev_fc = mref.ClipEvaluator(clips["m700_fire_chambering_0"], h2r)
    bolt_ov = ev_fc.eval_pose(ev_fc.duration * 0.35)

    write_grip_pose(GRIPS_DIR / "m700_right_grip.tres", extract_grip_array(nodes_by_name, rest_bones, idle_ov, "Base HumanRPalm", RIGHT_DIGIT_NAMES))
    write_grip_pose(GRIPS_DIR / "m700_left_support.tres", extract_grip_array(nodes_by_name, rest_bones, idle_ov, "Base HumanLPalm", LEFT_DIGIT_NAMES))
    write_grip_pose(GRIPS_DIR / "m700_left_magazine.tres", extract_grip_array(nodes_by_name, rest_bones, mag_ov, "Base HumanLPalm", LEFT_DIGIT_NAMES))
    write_grip_pose(GRIPS_DIR / "m700_right_bolt.tres", extract_grip_array(nodes_by_name, rest_bones, bolt_ov, "Base HumanRPalm", RIGHT_DIGIT_NAMES))
    print("Generated 4 M700 FirearmGripPose .tres files in", GRIPS_DIR)

    # Helper to process sampled frames with custom envelope lambdas
    def build_states(segments, env_fn=None, dt=1.0 / 60.0):
        frames, dur = sample_clip_segment(clips, h2r, nodes, rest_bones, cal, segments, dt=dt)
        states = []
        for fr in frames:
            if env_fn:
                fr.extra.update(env_fn(fr))
            states.append(compute_weights_and_transforms(fr, ref_data))
        return states, dur

    # Envelopes for smooth contact blending
    def bolt_cycle_env(u, has_hand_leave=True):
        # In fire_chambering_0: hand lifts off grip around u=0.10, grabs knob u=0.20..0.60, returns u=0.72..0.85
        w_grab = smoothstep(0.11, 0.22, u) * (1.0 - smoothstep(0.58, 0.72, u))
        r_poser = 1.0 - smoothstep(0.08, 0.16, u) + smoothstep(0.68, 0.80, u)
        return {
            "bolt_grab_weight": w_grab,
            "r_poser_w": max(0.0, min(1.0, r_poser)),
            "l_poser_w": 1.0,
            "forend_weight": 1.0,
        }

    anims = []

    # 1. RESET / ready / idle_disarmed / bolt_open_idle
    st_ready, dur = build_states([("m700_idle_armed", 0.3333 / 0.05, {"forend_weight": 1.0, "l_poser_w": 1.0, "r_poser_w": 1.0, "force_cock_frac": 1.0, "pat_vis": False})], dt=0.05)
    anims.append(("RESET", make_anim_block("RESET", dur, st_ready)))
    anims.append(("ready", make_anim_block("ready", dur, st_ready)))

    st_disarmed, dur = build_states([("m700_idle_armed", 0.3333 / 0.05, {"forend_weight": 1.0, "l_poser_w": 1.0, "r_poser_w": 1.0, "force_cock_frac": 0.0, "pat_vis": False})], dt=0.05)
    anims.append(("idle_disarmed", make_anim_block("idle_disarmed", dur, st_disarmed)))

    st_open_idle, dur = build_states([("m700_on_catch", 0.0333 / 0.05, {"forend_weight": 1.0, "l_poser_w": 1.0, "r_poser_w": 1.0, "force_bolt_dx_m": cal["mechanics"]["bolt_travel_m"], "force_bh_frac": 1.0, "force_cock_frac": 1.0, "pat_vis": False})], dt=0.05)
    anims.append(("bolt_open_idle", make_anim_block("bolt_open_idle", dur, st_open_idle)))

    # 2. fire_pose, dry_fire, dry_fire_disarmed
    st_fire, dur_f = build_states([("m700_fire", 0.3333 / 0.22, {"forend_weight": 1.0, "l_poser_w": 1.0, "r_poser_w": 1.0, "weapon_motion_scale": 0.0, "pat_vis": False})])
    anims.append(("fire_pose", make_anim_block("fire_pose", dur_f, st_fire)))

    st_dry, dur_df = build_states([("m700_fire_dry", 0.3333 / 0.24, {"forend_weight": 1.0, "l_poser_w": 1.0, "r_poser_w": 1.0, "weapon_motion_scale": 0.0, "pat_vis": False})], env_fn=lambda fr: {"force_cock_frac": 1.0 - smoothstep(0.30, 0.50, fr.extra["u"])})
    anims.append(("dry_fire", make_anim_block("dry_fire", dur_df, st_dry)))

    st_dry_d, dur_dfd = build_states([("m700_fire_dry", 0.3333 / 0.24, {"forend_weight": 1.0, "l_poser_w": 1.0, "r_poser_w": 1.0, "force_cock_frac": 0.0, "weapon_motion_scale": 0.0, "pat_vis": False})])
    anims.append(("dry_fire_disarmed", make_anim_block("dry_fire_disarmed", dur_dfd, st_dry_d)))

    # 3. fire_chambering (~1.24s)
    fc_speed = 1.7667 / 1.24
    st_fc, dur_fc = build_states(
        [("m700_fire_chambering_0", fc_speed, {"pat_vis": False})],
        env_fn=lambda fr: {
            **bolt_cycle_env(fr.extra["u"]),
            "force_cock_frac": smoothstep(0.20, 0.38, fr.extra["u"]),
        },
    )
    anims.append((
        "fire_chambering",
        make_anim_block(
            "fire_chambering",
            dur_fc,
            st_fc,
            method_events=[
                (dur_fc * 0.19, "play_reload_foley", ["bolt_up"]),
                (dur_fc * 0.30, "play_reload_foley", ["bolt_back"]),
                (dur_fc * 0.38, "ShellEject", []),
                (dur_fc * 0.48, "play_reload_foley", ["bolt_forward"]),
                (dur_fc * 0.60, "play_reload_foley", ["bolt_down"]),
                (dur_fc * 0.72, "play_reload_foley", ["hand_on"]),
            ],
        ),
    ))

    # 4. chamber (full manual cycle: eject / feed / cock ~1.05s)
    ch_speed = 1.7667 / 1.05
    st_ch, dur_ch = build_states(
        [("m700_fire_chambering_0", ch_speed, {"pat_vis": False})],
        env_fn=lambda fr: {
            **bolt_cycle_env(fr.extra["u"]),
            "force_cock_frac": smoothstep(0.20, 0.38, fr.extra["u"]),
        },
    )
    anims.append((
        "chamber",
        make_anim_block(
            "chamber",
            dur_ch,
            st_ch,
            method_events=[
                (dur_ch * 0.19, "play_reload_foley", ["bolt_up"]),
                (dur_ch * 0.30, "play_reload_foley", ["bolt_back"]),
                (dur_ch * 0.38, "on_bolt_opened_eject", []),
                (dur_ch * 0.48, "play_reload_foley", ["bolt_forward"]),
                (dur_ch * 0.54, "on_chamber_from_magazine", []),
                (dur_ch * 0.60, "play_reload_foley", ["bolt_down"]),
                (dur_ch * 0.72, "play_reload_foley", ["hand_on"]),
            ],
        ),
    ))

    # 5. bolt_open & bolt_close (~0.82s each)
    bo_speed = 1.1667 / 0.82
    def bo_env(fr):
        u = fr.extra["u"]
        w_grab = smoothstep(0.18, 0.30, u) * (1.0 - smoothstep(0.58, 0.74, u))
        r_poser = 1.0 - smoothstep(0.14, 0.24, u) + smoothstep(0.72, 0.88, u)
        return {
            "bolt_grab_weight": w_grab,
            "r_poser_w": max(0.0, min(1.0, r_poser)),
            "l_poser_w": 1.0,
            "forend_weight": 1.0,
            "force_cock_frac": smoothstep(0.24, 0.45, u),
        }

    st_bo, dur_bo = build_states([("m700_bolt_open", bo_speed, {"pat_vis": False})], env_fn=bo_env)
    anims.append((
        "bolt_open",
        make_anim_block(
            "bolt_open",
            dur_bo,
            st_bo,
            method_events=[
                (dur_bo * 0.24, "play_reload_foley", ["bolt_up"]),
                (dur_bo * 0.45, "play_reload_foley", ["bolt_back"]),
                (dur_bo * 0.56, "on_bolt_opened_eject", []),
                (dur_bo * 0.85, "play_reload_foley", ["hand_on"]),
            ],
        ),
    ))

    def bc_env(fr):
        u = fr.extra["u"]
        w_grab = smoothstep(0.08, 0.20, u) * (1.0 - smoothstep(0.44, 0.58, u))
        r_poser = 1.0 - smoothstep(0.04, 0.14, u) + smoothstep(0.55, 0.72, u)
        return {
            "bolt_grab_weight": w_grab,
            "r_poser_w": max(0.0, min(1.0, r_poser)),
            "l_poser_w": 1.0,
            "forend_weight": 1.0,
            "force_cock_frac": 1.0,
        }

    st_bc, dur_bc = build_states([("m700_bolt_close", bo_speed, {"pat_vis": False})], env_fn=bc_env)
    anims.append((
        "bolt_close",
        make_anim_block(
            "bolt_close",
            dur_bc,
            st_bc,
            method_events=[
                (dur_bc * 0.22, "play_reload_foley", ["bolt_forward"]),
                (dur_bc * 0.34, "on_chamber_from_magazine", []),
                (dur_bc * 0.45, "play_reload_foley", ["bolt_down"]),
                (dur_bc * 0.70, "play_reload_foley", ["hand_on"]),
            ],
        ),
    ))
    # reload_charge alias for open-bolt mag reload finish
    anims.append((
        "reload_charge",
        make_anim_block(
            "reload_charge",
            dur_bc,
            st_bc,
            method_events=[
                (dur_bc * 0.22, "play_reload_foley", ["bolt_forward"]),
                (dur_bc * 0.34, "on_chamber_from_magazine", []),
                (dur_bc * 0.45, "play_reload_foley", ["bolt_down"]),
                (dur_bc * 0.70, "play_reload_foley", ["hand_on"]),
            ],
        ),
    ))

    # 6. Internal-5 Top-Load (internal_reload_start, internal_reload_insert, internal_reload_end)
    def ir_start_env(fr):
        u = fr.extra["u"]
        w_grab = smoothstep(0.18, 0.30, u) * (1.0 - smoothstep(0.50, 0.62, u))
        r_poser = 1.0 - smoothstep(0.12, 0.22, u)
        return {
            "bolt_grab_weight": w_grab,
            "r_poser_w": r_poser,
            "l_poser_w": 1.0,
            "forend_weight": 1.0,
            "force_cock_frac": smoothstep(0.24, 0.45, u),
            "pat_vis": False,
        }

    st_irs, dur_irs = build_states([("m700_bolt_open_to_load", 1.1667 / 0.85, {})], env_fn=ir_start_env)
    anims.append((
        "internal_reload_start",
        make_anim_block(
            "internal_reload_start",
            dur_irs,
            st_irs,
            method_events=[
                (dur_irs * 0.24, "play_reload_foley", ["bolt_up"]),
                (dur_irs * 0.46, "play_reload_foley", ["bolt_back"]),
                (dur_irs * 0.56, "on_bolt_opened_eject", []),
                (dur_irs * 0.65, "play_reload_foley", ["hand_off"]),
            ],
        ),
    ))

    def ir_loop_env(fr):
        u = fr.extra["u"]
        # Cartridge brought up around u=0.05..0.64 into breech slot, hidden after seating
        pat_vis = 0.04 <= u <= 0.65
        w_breech = smoothstep(0.12, 0.30, u) * (1.0 - smoothstep(0.68, 0.88, u))
        return {
            "r_poser_w": 0.0,
            "l_poser_w": 1.0,
            "forend_weight": 1.0,
            "force_cock_frac": 1.0,
            "breech_weight": w_breech,
            "pat_vis": pat_vis,
        }

    st_irl, dur_irl = build_states([("m700_load_loop", 1.5333 / 1.00, {})], env_fn=ir_loop_env)
    anims.append((
        "internal_reload_insert",
        make_anim_block(
            "internal_reload_insert",
            dur_irl,
            st_irl,
            method_events=[
                (dur_irl * 0.40, "play_reload_foley", ["round_load"]),
                (dur_irl * 0.55, "on_insert_round", []),
            ],
        ),
    ))

    def ir_end_env(fr):
        u = fr.extra["u"]
        w_grab = smoothstep(0.16, 0.24, u) * (1.0 - smoothstep(0.50, 0.66, u))
        r_poser = smoothstep(0.62, 0.80, u)
        return {
            "bolt_grab_weight": w_grab,
            "r_poser_w": r_poser,
            "l_poser_w": 1.0,
            "forend_weight": 1.0,
            "force_cock_frac": 1.0,
            "breech_weight": 0.0,
            "pat_vis": False,
        }

    st_ire, dur_ire = build_states([("m700_bolt_close_from_load", 1.1667 / 0.85, {})], env_fn=ir_end_env)
    anims.append((
        "internal_reload_end",
        make_anim_block(
            "internal_reload_end",
            dur_ire,
            st_ire,
            method_events=[
                (dur_ire * 0.26, "play_reload_foley", ["bolt_forward"]),
                (dur_ire * 0.34, "on_chamber_from_magazine", []),
                (dur_ire * 0.44, "play_reload_foley", ["bolt_down"]),
                (dur_ire * 0.72, "play_reload_foley", ["hand_on"]),
            ],
        ),
    ))

    # 7. AICS-10 tactical reload (hands_out_half_1 + mag_out_0 + mag_in_0 + hands_in_half_2) at 1.32x
    spd_mag = 1.32
    def rel_env(fr):
        seg = fr.extra["seg"]
        u = fr.extra["u"]
        if seg == "m700_hands_out_half_1":
            f_w = 1.0 - smoothstep(0.0, 0.9, u)
            m_w = smoothstep(0.2, 1.0, u)
            lp = 1.0 - smoothstep(0.0, 0.6, u)
        elif seg == "m700_hands_in_half_2":
            f_w = smoothstep(0.1, 1.0, u)
            m_w = 1.0 - smoothstep(0.0, 0.8, u)
            lp = smoothstep(0.4, 1.0, u)
        else:
            f_w = 0.0
            m_w = 1.0
            lp = 0.0
        return {"forend_weight": f_w, "mag_weight": m_w, "l_poser_w": lp, "r_poser_w": 1.0, "force_cock_frac": 1.0, "pat_vis": False}

    st_rel, dur_rel = build_states(
        [
            ("m700_hands_out_half_1", spd_mag, {}),
            ("m700_mag_out_0", spd_mag, {}),
            ("m700_mag_in_0", spd_mag, {}),
            ("m700_hands_in_half_2", spd_mag, {}),
        ],
        env_fn=rel_env,
    )
    t_rel_out = 0.3333 / spd_mag + 0.69 / spd_mag
    t_rel_in = (0.3333 + 1.6667 + 0.92) / spd_mag
    anims.append((
        "reload",
        make_anim_block(
            "reload",
            dur_rel,
            st_rel,
            method_events=[
                (0.20, "play_reload_foley", ["hand_off"]),
                (t_rel_out, "play_reload_foley", ["mag_out"]),
                (t_rel_in, "play_reload_foley", ["mag_in"]),
                (t_rel_in + 0.12, "on_mag_swap_complete", []),
                (dur_rel - 0.18, "play_reload_foley", ["hand_on"]),
            ],
        ),
    ))

    # 8. AICS-10 empty/fast reload (mag_out_all_0 + mag_in_0 + hands_in_half_2) at 1.32x
    def rel_e_env(fr):
        seg = fr.extra["seg"]
        u = fr.extra["u"]
        if seg == "m700_mag_out_all_0":
            # starts from idle_armed (forend) -> reaches mag around u=0.25!
            f_w = 1.0 - smoothstep(0.0, 0.25, u)
            m_w = smoothstep(0.10, 0.30, u)
            lp = 1.0 - smoothstep(0.0, 0.22, u)
        elif seg == "m700_hands_in_half_2":
            f_w = smoothstep(0.1, 1.0, u)
            m_w = 1.0 - smoothstep(0.0, 0.8, u)
            lp = smoothstep(0.4, 1.0, u)
        else:
            f_w = 0.0
            m_w = 1.0
            lp = 0.0
        return {"forend_weight": f_w, "mag_weight": m_w, "l_poser_w": lp, "r_poser_w": 1.0, "force_cock_frac": 1.0, "pat_vis": False}

    st_rele, dur_rele = build_states(
        [
            ("m700_mag_out_all_0", spd_mag, {}),
            ("m700_mag_in_0", spd_mag, {}),
            ("m700_hands_in_half_2", spd_mag, {}),
        ],
        env_fn=rel_e_env,
    )
    t_rele_out = 0.45 / spd_mag
    t_rele_in = (1.20 + 0.92) / spd_mag
    anims.append((
        "reload_empty",
        make_anim_block(
            "reload_empty",
            dur_rele,
            st_rele,
            method_events=[
                (0.12, "play_reload_foley", ["hand_off"]),
                (t_rele_out, "play_reload_foley", ["mag_out"]),
                (t_rele_in, "play_reload_foley", ["mag_in"]),
                (t_rele_in + 0.12, "on_mag_swap_complete", []),
                (dur_rele - 0.18, "play_reload_foley", ["hand_on"]),
            ],
        ),
    ))

    # 9. patrol_finger (index finger extended on receiver)
    st_pat, dur_pat = build_states([("m700_patrol", 0.2667 / 0.05, {})], dt=0.05)
    anims.append(("patrol_finger", make_anim_block("patrol_finger", dur_pat, st_pat, only_index_finger=True)))

    # 10. equip (out_to_idle) & unequip (idle_to_out)
    st_eq, dur_eq = build_states(
        [("m700_out_to_idle", 1.00 / 0.55, {})],
        env_fn=lambda fr: {"forend_weight": smoothstep(0.10, 0.70, fr.extra["u"]), "l_poser_w": smoothstep(0.20, 0.80, fr.extra["u"]), "r_poser_w": 1.0, "pat_vis": False},
    )
    anims.append(("equip", make_anim_block("equip", dur_eq, st_eq)))

    st_un, dur_un = build_states(
        [("m700_idle_to_out", 0.8333 / 0.45, {})],
        env_fn=lambda fr: {"forend_weight": 1.0 - smoothstep(0.15, 0.70, fr.extra["u"]), "l_poser_w": 1.0 - smoothstep(0.15, 0.70, fr.extra["u"]), "r_poser_w": 1.0, "pat_vis": False},
    )
    anims.append(("unequip", make_anim_block("unequip", dur_un, st_un)))

    # Assemble AnimationLibrary .tres
    header = [
        '[gd_resource type="AnimationLibrary" format=3]',
        "",
    ]
    body = [blk for _, blk in anims]
    data_entries = [f'&"{nm}": SubResource("Animation_{nm}")' for nm, _ in anims]
    footer = [
        "",
        "[resource]",
        "_data = {",
        ",\n".join(data_entries),
        "}",
    ]
    OUT_LIB.parent.mkdir(parents=True, exist_ok=True)
    OUT_LIB.write_text("\n\n".join(header + body + footer) + "\n", encoding="utf-8")
    print(f"Generated {OUT_LIB} ({len(anims)} animations, {OUT_LIB.stat().st_size} bytes)")
    for nm, blk in anims:
        for line in blk.splitlines()[:3]:
            if line.startswith("length"):
                print(f"  {nm:24s} {line}")


if __name__ == "__main__":
    main()
