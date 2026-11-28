#!/usr/bin/env python3
"""Build AS VAL (9x39mm) Godot 4 AnimationLibrary, Grip Resources, Foley WAVs, and calibration.json.

Idempotent Phase B generator (Pitfall #7): writes ONLY animation library, grip poses,
copied WAVs under Assets/SFX/Firearm/AS_VAL/, and val-port/calibration.json.
Does NOT modify val.tscn, val_data.tres, or project.godot.
"""

from __future__ import annotations

import csv
import json
import math
import shutil
import sys
from pathlib import Path
from typing import Any

import numpy as np

sys.dont_write_bytecode = True

PROJECT_ROOT = Path("D:/Decompile/godot-fps-cogito-master")
REF_DIR = Path("D:/Decompile/output/eft-firearm/val-reference")
PORT_DIR = Path("D:/Decompile/output/eft-firearm/val-port")

OUT_ANIM_LIB = PROJECT_ROOT / "Assets/Weapons/FirstPersonArms/val_core_animations.tres"
OUT_GRIP_DIR = PROJECT_ROOT / "Assets/Weapons/FirstPersonArms/Grips"
OUT_SFX_DIR = PROJECT_ROOT / "Assets/SFX/Firearm/AS_VAL"
OUT_CALIB = PORT_DIR / "calibration.json"

sys.path.insert(0, str(REF_DIR))
from extract_val_reference import ClipEvaluator, quat_to_mat3, quat_normalize, unity_quat_to_godot  # noqa: E402

SX4 = np.diag([-1.0, 1.0, 1.0, 1.0])
SX3 = np.diag([-1.0, 1.0, 1.0])
# tarkov_spear_arms.glb binds every arm/hand/digit bone rotated by RX_M90 relative to SX-conjugated EFT axes.
RX_M90_3 = np.array([[1.0, 0.0, 0.0], [0.0, 0.0, 1.0], [0.0, -1.0, 0.0]], dtype=np.float64)
RX_P90_3 = np.linalg.inv(RX_M90_3)
RX_M90_4 = np.eye(4, dtype=np.float64)
RX_M90_4[:3, :3] = RX_M90_3
C_WEAP = np.array([[1.0, 0.0, 0.0], [0.0, 0.0, 1.0], [0.0, 1.0, 0.0]], dtype=np.float64)


def eft_child_quat_to_sa(q_u: Any) -> np.ndarray:
    """Convert EFT Unity local quaternion of any arm/hand/digit child bone (parent >= 0) into tarkov_spear_arms bone axes."""
    R_g = SX3 @ np.array(quat_to_mat3(tuple(q_u)), dtype=np.float64) @ SX3
    return rot3_to_quat_xyzw(RX_P90_3 @ R_g @ RX_M90_3)

HAND_ORDER = [
    "Palm",
    "Digit11", "Digit12", "Digit13",
    "Digit21", "Digit22", "Digit23",
    "Digit31", "Digit32", "Digit33",
    "Digit41", "Digit42", "Digit43",
    "Digit51", "Digit52", "Digit53",
]

ALL_DIGITS_AND_TWIST = (
    ["Base HumanLForearm2", "Base HumanLForearm3"]
    + [f"Base HumanL{part}" for part in HAND_ORDER[1:]]
    + ["Base HumanRForearm2", "Base HumanRForearm3"]
    + [f"Base HumanR{part}" for part in HAND_ORDER[1:]]
)

NON_TRIGGER_DIGITS = (
    [f"Base HumanL{part}" for part in HAND_ORDER[1:]]
    + [f"Base HumanR{part}" for part in HAND_ORDER[1:] if not part.startswith("Digit2")]
)

FOLEY_CUE_MAP = {
    "AmmoIn": "ak74_round_in_chamber.wav",
    "BoltIn": "val_boltin.wav",
    "BoltOut": "val_boltout.wav",
    "Button": "kedr_magrelease_button.wav",
    "Draw": "weap_in.wav",
    "DryFire": "ak74_trigger_empty.wav",
    "GunFlip": "m203_hand_final_movement.wav",
    "GunFlip1": "sr2m_flip_01.wav",
    "GunFlip2": "m203_flip_2.wav",
    "HandOff": "hand_grip3.wav",
    "HandOn": "hand_grip4.wav",
    "Holster": "weap_out.wav",
    "MagIn": "val_magin.wav",
    "MagInFail": "ak_magin_fail1.wav",
    "MagOut": "val_magout.wav",
    "MagPullOut": "weap_mag_pullout.wav",
    "MagSbrosnik": "weap_magin_sbrosnik.wav",
    "Misfire": "ak74_trigger_hammer.wav",
}

WEAPON_KEY = "Weapon_root/Weapon_root_anim/weapon"
L_COLLAR_KEY = "Base HumanLCollarbone"
R_COLLAR_KEY = "Base HumanRCollarbone"
L_UPPER_KEY = f"{L_COLLAR_KEY}/Base HumanLUpperarm"
L_FOREARM1_KEY = f"{L_UPPER_KEY}/Base HumanLForearm1"
L_PALM_KEY = f"{L_FOREARM1_KEY}/Base HumanLForearm2/Base HumanLForearm3/Base HumanLPalm"
R_UPPER_KEY = f"{R_COLLAR_KEY}/Base HumanRUpperarm"
R_FOREARM1_KEY = f"{R_UPPER_KEY}/Base HumanRForearm1"
R_PALM_KEY = f"{R_FOREARM1_KEY}/Base HumanRForearm2/Base HumanRForearm3/Base HumanRPalm"

BEND_L_KEY = f"{WEAPON_KEY}/Bend_Goal_Left"
BEND_R_KEY = f"{WEAPON_KEY}/Bend_Goal_Right"
BOLT_KEY = f"{WEAPON_KEY}/weapon_bolt"
SELECTOR_KEY = f"{WEAPON_KEY}/weapon_selector"
RELEASE_KEY = f"{WEAPON_KEY}/weapon_release"
MAG_KEY = f"{WEAPON_KEY}/mod_magazine"
PATRON_KEY = f"{WEAPON_KEY}/patron_in_weapon"


def mat4_from_trs(pos: Any, quat_xyzw: Any, scale: Any = (1.0, 1.0, 1.0)) -> np.ndarray:
    m = np.eye(4, dtype=np.float64)
    r = np.array(quat_to_mat3(tuple(quat_xyzw)), dtype=np.float64)
    r *= np.array(scale, dtype=np.float64)[None, :]
    m[:3, :3] = r
    m[:3, 3] = np.array(pos, dtype=np.float64)
    return m


def rot3_to_quat_xyzw(R: np.ndarray) -> np.ndarray:
    """Convert orthonormal 3x3 matrix (det = +1) to normalized xyzw quaternion."""
    tr = float(np.trace(R))
    if tr > 0.0:
        s = 2.0 * math.sqrt(tr + 1.0)
        w = 0.25 * s
        x = (R[2, 1] - R[1, 2]) / s
        y = (R[0, 2] - R[2, 0]) / s
        z = (R[1, 0] - R[0, 1]) / s
    elif R[0, 0] > R[1, 1] and R[0, 0] > R[2, 2]:
        s = 2.0 * math.sqrt(1.0 + R[0, 0] - R[1, 1] - R[2, 2])
        w = (R[2, 1] - R[1, 2]) / s
        x = 0.25 * s
        y = (R[0, 1] + R[1, 0]) / s
        z = (R[0, 2] + R[2, 0]) / s
    elif R[1, 1] > R[2, 2]:
        s = 2.0 * math.sqrt(1.0 + R[1, 1] - R[0, 0] - R[2, 2])
        w = (R[0, 2] - R[2, 0]) / s
        x = (R[0, 1] + R[1, 0]) / s
        y = 0.25 * s
        z = (R[1, 2] + R[2, 1]) / s
    else:
        s = 2.0 * math.sqrt(1.0 + R[2, 2] - R[0, 0] - R[1, 1])
        w = (R[1, 0] - R[0, 1]) / s
        x = (R[0, 2] + R[2, 0]) / s
        y = (R[1, 2] + R[2, 1]) / s
        z = 0.25 * s
    q = np.array([x, y, z, w], dtype=np.float64)
    return q / np.linalg.norm(q)


def mat4_to_godot_pos_quat(M: np.ndarray, prev_q: np.ndarray | None = None) -> tuple[np.ndarray, np.ndarray]:
    pos = M[:3, 3].copy()
    q = rot3_to_quat_xyzw(M[:3, :3])
    if prev_q is not None and float(np.dot(q, prev_q)) < 0.0:
        q = -q
    return pos, q


def align_quat_sign(q: tuple[float, float, float, float], prev_q: np.ndarray | None) -> np.ndarray:
    arr = np.array(q, dtype=np.float64)
    arr /= np.linalg.norm(arr)
    if prev_q is not None and float(np.dot(arr, prev_q)) < 0.0:
        arr = -arr
    return arr


class ValSkeletonSolver:
    def __init__(self) -> None:
        self.rest = json.loads((REF_DIR / "skeleton_rest_matrices.json").read_text())
        self.avatar = json.loads((REF_DIR / "avatar_path_map.json").read_text())
        self.parts_manifest = json.loads((PORT_DIR / "parts_manifest.json").read_text())
        self.grip_fit = json.loads((PORT_DIR / "grip_fit.json").read_text())
        self.h2p: dict[int, str] = {int(k): v for k, v in self.avatar["hash_to_path"].items()}

        self.M_rib_u = np.array(self.rest["bones"]["Weapon_root"]["unity_world_matrix"], dtype=np.float64) @ np.linalg.inv(
            np.array(self.rest["bones"]["Weapon_root"]["unity_local_matrix"], dtype=np.float64)
        )
        self.short_to_path: dict[str, str] = {}
        for bp in self.rest["bones"]:
            self.short_to_path[bp.split("/")[-1]] = bp

        self._ev_cache: dict[str, ClipEvaluator] = {}
        self.events_by_clip = self._load_events()

    def _load_events(self) -> dict[str, list[dict[str, Any]]]:
        by_clip: dict[str, list[dict[str, Any]]] = {}
        with open(REF_DIR / "event_timeline.csv", newline="", encoding="utf-8") as f:
            for r in csv.DictReader(f):
                clips = [x.strip() for x in r.get("clip_name", "").split("|") if x.strip()]
                fn = r.get("function_name", "").strip()
                sp = r.get("string_param", "").strip()
                t_s = float(r.get("clip_time_s") or 0.0)
                for c in clips:
                    by_clip.setdefault(c, []).append({"time": t_s, "fn": fn, "param": sp})
        for lst in by_clip.values():
            lst.sort(key=lambda e: e["time"])
        return by_clip

    def eval_clip(self, name: str) -> ClipEvaluator:
        if name not in self._ev_cache:
            d = json.loads((REF_DIR / f"raw/clips/{name}.json").read_text())
            self._ev_cache[name] = ClipEvaluator(d["tree"], self.h2p)
        return self._ev_cache[name]

    def get_local_u(self, pose: dict[str, Any], bp: str) -> tuple[tuple[float, float, float], tuple[float, float, float, float], tuple[float, float, float]]:
        info = self.rest["bones"].get(bp)
        p = tuple(info["unity_local_pos"]) if info else (0.0, 0.0, 0.0)
        q = tuple(info["unity_local_quat_xyzw"]) if info else (0.0, 0.0, 0.0, 1.0)
        s = tuple(info.get("unity_local_scale", (1.0, 1.0, 1.0))) if info else (1.0, 1.0, 1.0)
        ov = pose.get(bp)
        if ov:
            if "pos" in ov:
                p = tuple(ov["pos"])
            if "quat" in ov:
                q = tuple(ov["quat"])
            if "scale" in ov:
                s = tuple(ov["scale"])
        return p, q, s

    def build_world_u(self, pose: dict[str, Any], bp: str, cache: dict[str, np.ndarray]) -> np.ndarray:
        if bp in cache:
            return cache[bp]
        p, q, s = self.get_local_u(pose, bp)
        M_loc = mat4_from_trs(p, q, s)
        if "/" in bp:
            M_w = self.build_world_u(pose, bp.rsplit("/", 1)[0], cache) @ M_loc
        else:
            M_w = self.M_rib_u @ M_loc
        cache[bp] = M_w
        return M_w

    def build_local_part_u(self, pose: dict[str, Any], bp: str) -> np.ndarray:
        p, q, s = self.get_local_u(pose, bp)
        return mat4_from_trs(p, q, s)


def compute_elbow_pole_skel(
    u_pos: np.ndarray, f_pos: np.ndarray, p_pos: np.ndarray, bend_pos: np.ndarray | None, side_sign: float
) -> np.ndarray:
    """Compute a stable outward TwoBoneIK3D pole position in FirstPersonArms (Skeleton3D) space
    using the AKM/SKS projection-bend formula so elbows hang naturally below the shoulders."""
    axis = p_pos - u_pos
    denom = max(float(np.dot(axis, axis)), 1e-8)
    projection = u_pos + axis * (float(np.dot(f_pos - u_pos, axis)) / denom)
    bend = f_pos - projection
    length = float(np.linalg.norm(bend))
    if length < 1e-4:
        bend = np.array([side_sign * 0.2, -0.2, 0.0], dtype=np.float64)
        length = float(np.linalg.norm(bend))
    return projection + (bend / length) * max(0.35, length * 2.0)


def smoothstep01(x: float) -> float:
    u = max(0.0, min(1.0, float(x)))
    return u * u * (3.0 - 2.0 * u)


def blend_pos_quat(
    p0: np.ndarray, q0: np.ndarray, p1: np.ndarray, q1: np.ndarray, w: float
) -> tuple[np.ndarray, np.ndarray]:
    u = max(0.0, min(1.0, float(w)))
    qq = -q1 if float(np.dot(q0, q1)) < 0.0 else q1
    q = (1.0 - u) * q0 + u * qq
    q /= max(float(np.linalg.norm(q)), 1e-12)
    p = (1.0 - u) * p0 + u * p1
    return p, q


def copy_audio_assets() -> dict[str, str]:
    OUT_SFX_DIR.mkdir(parents=True, exist_ok=True)
    copied: dict[str, str] = {}
    # Silenced shot sound (vss_outdoor_close_01.wav)
    shot_src = REF_DIR / "audio/vss_silenced/vss_outdoor_close_01.wav"
    shot_dst = OUT_SFX_DIR / "vss_outdoor_close_01.wav"
    shutil.copy2(shot_src, shot_dst)
    copied["sound_shoot"] = f"res://Assets/SFX/Firearm/AS_VAL/{shot_dst.name}"

    for cue, wav_name in FOLEY_CUE_MAP.items():
        src = REF_DIR / "audio/val_sfx" / wav_name
        if not src.exists():
            raise FileNotFoundError(f"Missing EFT WAV for cue {cue}: {src}")
        dst = OUT_SFX_DIR / wav_name
        shutil.copy2(src, dst)
        copied[cue] = f"res://Assets/SFX/Firearm/AS_VAL/{wav_name}"
    return copied


def write_grip_pose(path: Path, quats_xyzw: list[tuple[float, float, float, float]]) -> None:
    assert len(quats_xyzw) == 16
    lines = [
        '[gd_resource type="Resource" script_class="FirearmGripPose" format=3]',
        "",
        '[ext_resource type="Script" path="res://Scripts/Weapons/Helpers/firearm_grip_pose.gd" id="1_grip"]',
        "",
        "[resource]",
        'script = ExtResource("1_grip")',
        "rotations = Array[Quaternion](["
        + ", ".join(f"Quaternion({q[0]:.9g}, {q[1]:.9g}, {q[2]:.9g}, {q[3]:.9g})" for q in quats_xyzw)
        + "])",
        "",
    ]
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text("\n".join(lines), encoding="utf-8")


def _euler_yxz_quat_xyzw(rx_deg: float, ry_deg: float, rz_deg: float, weight: float = 1.0) -> np.ndarray:
    hx = math.radians(rx_deg * weight) * 0.5
    hy = math.radians(ry_deg * weight) * 0.5
    hz = math.radians(rz_deg * weight) * 0.5
    qx = np.array([math.sin(hx), 0.0, 0.0, math.cos(hx)], dtype=np.float64)
    qy = np.array([0.0, math.sin(hy), 0.0, math.cos(hy)], dtype=np.float64)
    qz = np.array([0.0, 0.0, math.sin(hz), math.cos(hz)], dtype=np.float64)
    def qm(a: np.ndarray, b: np.ndarray) -> np.ndarray:
        ax, ay, az, aw = a
        bx, by, bz, bw = b
        return np.array([
            aw * bx + ax * bw + ay * bz - az * by,
            aw * by - ax * bz + ay * bw + az * bx,
            aw * bz + ax * by - ay * bx + az * bw,
            aw * bw - ax * bx - ay * by - az * bz,
        ], dtype=np.float64)
    return qm(qy, qm(qx, qz))


def apply_sa_euler_deg(q_sa: np.ndarray, deg_xyz: list[float] | tuple[float, float, float], weight: float = 1.0) -> np.ndarray:
    if abs(weight) < 1e-6:
        return q_sa
    qd = _euler_yxz_quat_xyzw(float(deg_xyz[0]), float(deg_xyz[1]), float(deg_xyz[2]), weight)
    ax, ay, az, aw = q_sa
    bx, by, bz, bw = qd
    out = np.array([
        aw * bx + ax * bw + ay * bz - az * by,
        aw * by - ax * bz + ay * bw + az * bx,
        aw * bz + ax * by - ay * bx + az * bw,
        aw * bw - ax * bx - ay * by - az * bz,
    ], dtype=np.float64)
    return out / max(float(np.linalg.norm(out)), 1e-12)


def extract_hand_grip_quats(pose: dict[str, Any], solver: ValSkeletonSolver, prefix: str) -> list[tuple[float, float, float, float]]:
    finger_fit: dict[str, list[float]] = solver.grip_fit.get("right_finger_fit_deg", {}) if prefix == "Base HumanR" else {}
    quats = []
    for part in HAND_ORDER:
        bshort = f"{prefix}{part}"
        bp = solver.short_to_path[bshort]
        _, q_u, _ = solver.get_local_u(pose, bp)
        q_sa = eft_child_quat_to_sa(q_u)
        if bshort in finger_fit:
            q_sa = apply_sa_euler_deg(q_sa, finger_fit[bshort], 1.0)
        quats.append((float(q_sa[0]), float(q_sa[1]), float(q_sa[2]), float(q_sa[3])))
    return quats


def fmt_vec3(v: np.ndarray) -> str:
    return f"{float(v[0]):.9g}, {float(v[1]):.9g}, {float(v[2]):.9g}"


def fmt_quat(q: np.ndarray) -> str:
    return f"{float(q[0]):.9g}, {float(q[1]):.9g}, {float(q[2]):.9g}, {float(q[3]):.9g}"


def main() -> int:
    solver = ValSkeletonSolver()
    parts = solver.parts_manifest["parts"]

    # Alignment: map EFT weapon_trigger to ValTrigger pivot in ValBody coords.
    trig_val = np.array(parts["ValTrigger"]["pivot_godot_in_body"], dtype=np.float64)
    p_trig_u, _, _ = solver.get_local_u({}, solver.short_to_path["weapon_trigger"])
    eft_trig_u = np.array(p_trig_u, dtype=np.float64)
    shift = trig_val - (C_WEAP @ eft_trig_u)

    A = np.eye(4, dtype=np.float64)
    A[:3, :3] = C_WEAP
    A[:3, 3] = shift
    inv_A = np.linalg.inv(A)

    # Pivot matrices in ValBody coords for local mechanical part deltas
    pivots = {
        "bolt": np.array(parts["ValBolt"]["pivot_godot_in_body"], dtype=np.float64),
        "selector": np.array(parts["ValFireSelector"]["pivot_godot_in_body"], dtype=np.float64),
        "release": np.array(parts["ValMagRelease"]["pivot_godot_in_body"], dtype=np.float64),
        "magazine": np.array(parts["ValMagazine20"]["pivot_godot_in_body"], dtype=np.float64),
    }
    # Chamber round rest inside ValBody ejection port
    p_pat_u, _, _ = solver.get_local_u({}, PATRON_KEY)
    patron_rest_val = C_WEAP @ np.array(p_pat_u, dtype=np.float64) + shift
    pivots["patron"] = patron_rest_val

    T_piv: dict[str, np.ndarray] = {}
    inv_T_piv: dict[str, np.ndarray] = {}
    for k, pv in pivots.items():
        m = np.eye(4, dtype=np.float64)
        m[:3, 3] = pv
        T_piv[k] = m
        inv_T_piv[k] = np.linalg.inv(m)

    # Ready pose at val_idle_armed(t=0)
    ev_idle = solver.eval_clip("val_idle_armed")
    pose_ready = ev_idle.eval_pose(0.0)
    c_ready: dict[str, np.ndarray] = {}
    w0_u = solver.build_world_u(pose_ready, WEAPON_KEY, c_ready)
    FPA = A @ np.linalg.inv(w0_u) @ SX4
    det_fpa = float(np.linalg.det(FPA[:3, :3]))
    assert abs(det_fpa - 1.0) < 1e-5, f"FPA det={det_fpa}"

    # Ready hand palm transforms in ValRoot (FirstPersonArms @ SX4 @ M_palm_u @ SX4)
    rg_off = np.array(solver.grip_fit.get("right_grip_offset", [0.0, 0.0, 0.0]), dtype=np.float64)
    ls_off = np.array(solver.grip_fit.get("left_support_offset", [0.0, 0.0, 0.0]), dtype=np.float64)

    lp0_weap_u = np.linalg.inv(w0_u) @ solver.build_world_u(pose_ready, L_PALM_KEY, c_ready)
    rp0_weap_u = np.linalg.inv(w0_u) @ solver.build_world_u(pose_ready, R_PALM_KEY, c_ready)

    lp0_val = FPA @ (SX4 @ solver.build_world_u(pose_ready, L_PALM_KEY, c_ready) @ SX4 @ RX_M90_4)
    lp0_val[:3, 3] += ls_off
    inv_lp0_val = np.linalg.inv(lp0_val)

    rp0_val = FPA @ (SX4 @ solver.build_world_u(pose_ready, R_PALM_KEY, c_ready) @ SX4 @ RX_M90_4)
    rp0_val[:3, 3] += rg_off
    inv_rp0_val = np.linalg.inv(rp0_val)

    # Rest local matrices of weapon parts in weapon bone space (from idle pose)
    M0_part = {
        "bolt": solver.build_local_part_u(pose_ready, BOLT_KEY),
        "selector": solver.build_local_part_u(pose_ready, SELECTOR_KEY),
        "release": solver.build_local_part_u(pose_ready, RELEASE_KEY),
        "magazine": solver.build_local_part_u(pose_ready, MAG_KEY),
        "patron": solver.build_local_part_u(pose_ready, PATRON_KEY),
    }
    inv_M0_part = {k: np.linalg.inv(v) for k, v in M0_part.items()}

    # Copy audio + build grips
    copied_audio = copy_audio_assets()
    ev_mag_out0 = solver.eval_clip("val_mag_out_0")
    pose_mag_grab = ev_mag_out0.eval_pose(0.45)

    write_grip_pose(OUT_GRIP_DIR / "val_right_grip.tres", extract_hand_grip_quats(pose_ready, solver, "Base HumanR"))
    write_grip_pose(OUT_GRIP_DIR / "val_left_support.tres", extract_hand_grip_quats(pose_ready, solver, "Base HumanL"))
    write_grip_pose(OUT_GRIP_DIR / "val_left_magazine.tres", extract_hand_grip_quats(pose_mag_grab, solver, "Base HumanL"))

    # Sample clips and stitch multi-segment animations
    SAMPLE_DT = 1.0 / 60.0

    def compute_frame_data(sample: dict[str, Any], prev_quats: dict[str, np.ndarray], ik_metrics: dict[str, float]) -> dict[str, Any]:
        pose = sample["pose"]
        mmode = sample["mag_mode"]
        ca: dict[str, np.ndarray] = {}

        w_u = solver.build_world_u(pose, WEAPON_KEY, ca)
        inv_w_u = np.linalg.inv(w_u)
        M_skel_weapon = SX4 @ w_u @ inv_A
        assert abs(np.linalg.det(M_skel_weapon[:3, :3]) - 1.0) < 1e-4
        delta_val = FPA @ M_skel_weapon
        delta_rot = delta_val[:3, :3]

        # Hands in ValRoot -> relative to ready grip (aligned to tarkov_spear_arms Palm bone frame via RX_M90_4)
        lp_u = solver.build_world_u(pose, L_PALM_KEY, ca)
        l_dist = float(np.linalg.norm((inv_w_u @ lp_u)[:3, 3] - lp0_weap_u[:3, 3]))
        w_hold_l = 1.0 - smoothstep01((l_dist - 0.015) / 0.045)
        lp_skel = SX4 @ lp_u @ SX4
        lp_val = FPA @ (lp_skel @ RX_M90_4)
        lp_val[:3, 3] += w_hold_l * (delta_rot @ ls_off)
        M_reload_motion = inv_lp0_val @ lp_val

        rp_u = solver.build_world_u(pose, R_PALM_KEY, ca)
        r_dist = float(np.linalg.norm((inv_w_u @ rp_u)[:3, 3] - rp0_weap_u[:3, 3]))
        w_hold_r = 1.0 - smoothstep01((r_dist - 0.015) / 0.045)
        rp_skel = SX4 @ rp_u @ SX4
        rp_val = FPA @ (rp_skel @ RX_M90_4)
        rp_val[:3, 3] += w_hold_r * (delta_rot @ rg_off)
        M_clip_motion = inv_rp0_val @ rp_val

        # Arm reach metrics in FirstPersonArms space
        lu_skel = (SX4 @ solver.build_world_u(pose, L_UPPER_KEY, ca) @ SX4)[:3, 3]
        lf1_skel = (SX4 @ solver.build_world_u(pose, L_FOREARM1_KEY, ca) @ SX4)[:3, 3]
        ru_skel = (SX4 @ solver.build_world_u(pose, R_UPPER_KEY, ca) @ SX4)[:3, 3]
        rf1_skel = (SX4 @ solver.build_world_u(pose, R_FOREARM1_KEY, ca) @ SX4)[:3, 3]

        ik_metrics["max_l_reach"] = max(ik_metrics["max_l_reach"], float(np.linalg.norm(lp_skel[:3, 3] - lu_skel)))
        ik_metrics["max_r_reach"] = max(ik_metrics["max_r_reach"], float(np.linalg.norm(rp_skel[:3, 3] - ru_skel)))

        l_elbow = compute_elbow_pole_skel(lu_skel, lf1_skel, lp_skel[:3, 3], None, +1.0).copy()
        r_elbow = compute_elbow_pole_skel(ru_skel, rf1_skel, rp_skel[:3, 3], None, -1.0).copy()
        # Keep elbow poles anatomically below and outward from shoulders in FirstPersonArms space
        # without clamping Z back behind the shoulders.
        l_elbow[0] = max(float(l_elbow[0]), 0.12)
        l_elbow[1] = min(float(l_elbow[1]), float(lu_skel[1]) - 0.25)
        r_elbow[0] = min(float(r_elbow[0]), -0.22)
        r_elbow[1] = min(float(r_elbow[1]), float(ru_skel[1]) - 0.22)
        ik_metrics["min_l_elbow_x_skel"] = min(ik_metrics["min_l_elbow_x_skel"], float(l_elbow[0]))
        ik_metrics["max_r_elbow_x_skel"] = max(ik_metrics["max_r_elbow_x_skel"], float(r_elbow[0]))

        # Collarbones in Skeleton3D local space (parent = -1, oriented into SA frame via RX_M90_4)
        lc_skel = SX4 @ solver.build_world_u(pose, L_COLLAR_KEY, ca) @ SX4 @ RX_M90_4
        rc_skel = SX4 @ solver.build_world_u(pose, R_COLLAR_KEY, ca) @ SX4 @ RX_M90_4

        # Part motions relative to their pivot nodes in WeaponBone
        def part_delta(key: str, bp: str) -> np.ndarray:
            M_u = solver.build_local_part_u(pose, bp)
            M_val = A @ (M_u @ inv_M0_part[key]) @ inv_A
            return inv_T_piv[key] @ M_val @ T_piv[key]

        M_bolt = part_delta("bolt", BOLT_KEY)
        M_sel = part_delta("selector", SELECTOR_KEY)
        M_rel = part_delta("release", RELEASE_KEY)
        M_mag_delta = part_delta("magazine", MAG_KEY)
        M_pat = part_delta("patron", PATRON_KEY)

        I4 = np.eye(4, dtype=np.float64)
        if mmode == "out":
            M_mag = M_mag_delta
            M_repmag = I4
        elif mmode == "in":
            M_mag = I4
            M_repmag = M_mag_delta
        else:
            M_mag = I4
            M_repmag = I4

        out: dict[str, Any] = {
            "t": sample["t"],
            "pos": {},
            "rot": {},
        }

        def store_mat(tname: str, mat: np.ndarray) -> None:
            p, q = mat4_to_godot_pos_quat(mat, prev_quats.get(tname))
            prev_quats[tname] = q
            out["pos"][tname] = p
            out["rot"][tname] = q

        store_mat("SKEL:weapon", M_skel_weapon)
        store_mat("ReloadMotion", M_reload_motion)
        store_mat("ClipMotion", M_clip_motion)
        out["pos"]["LeftElbow"] = l_elbow
        out["rot"]["LeftElbow"] = np.array([0.0, 0.0, 0.0, 1.0])
        out["pos"]["RightElbow"] = r_elbow
        out["rot"]["RightElbow"] = np.array([0.0, 0.0, 0.0, 1.0])
        store_mat("Rig/Bolt", M_bolt)
        store_mat("Rig/Selector", M_sel)
        store_mat("Rig/MagazineRelease", M_rel)
        store_mat("Rig/Magazine", M_mag)
        store_mat("Rig/ReplacementMagazine", M_repmag)
        store_mat("Rig/ChamberRound", M_pat)
        store_mat("SKEL:Base HumanLCollarbone", lc_skel)
        store_mat("SKEL:Base HumanRCollarbone", rc_skel)

        right_finger_fit: dict[str, list[float]] = solver.grip_fit.get("right_finger_fit_deg", {})
        cur_clip = str(sample.get("clip", ""))
        for bshort in ALL_DIGITS_AND_TWIST:
            bp = solver.short_to_path[bshort]
            _, q_u, _ = solver.get_local_u(pose, bp)
            q_sa = eft_child_quat_to_sa(q_u)
            if bshort in right_finger_fit and w_hold_r > 1e-4:
                if not (cur_clip == "val_patrol" and "RDigit2" in bshort):
                    q_sa = apply_sa_euler_deg(q_sa, right_finger_fit[bshort], w_hold_r)
            q_a = align_quat_sign((float(q_sa[0]), float(q_sa[1]), float(q_sa[2]), float(q_sa[3])), prev_quats.get(bshort))
            prev_quats[bshort] = q_a
            out["rot"][bshort] = q_a

        return out

    def blend_frames(fr0: dict[str, Any], fr1: dict[str, Any], t_out: float, w: float) -> dict[str, Any]:
        u = smoothstep01(w)
        out: dict[str, Any] = {"t": float(t_out), "pos": {}, "rot": {}}
        for k in fr0["pos"]:
            p, q = blend_pos_quat(fr0["pos"][k], fr0["rot"][k], fr1["pos"][k], fr1["rot"][k], u)
            out["pos"][k] = p
            out["rot"][k] = q
        for k in fr0["rot"]:
            if k not in out["rot"]:
                _, q = blend_pos_quat(np.zeros(3), fr0["rot"][k], np.zeros(3), fr1["rot"][k], u)
                out["rot"][k] = q
        return out

    def interp_frame_at(frames_list: list[dict[str, Any]], t_query: float) -> dict[str, Any]:
        if t_query <= frames_list[0]["t"]:
            return frames_list[0]
        if t_query >= frames_list[-1]["t"]:
            return frames_list[-1]
        for i in range(len(frames_list) - 1):
            t0, t1 = frames_list[i]["t"], frames_list[i + 1]["t"]
            if t0 <= t_query <= t1:
                u = (t_query - t0) / max(t1 - t0, 1e-9)
                return blend_frames(frames_list[i], frames_list[i + 1], t_query, u)
        return frames_list[-1]

    def sample_and_stitch_frames(
        cname: str,
        segments: list[tuple[str, float, str]],
        ready_ref: dict[str, Any],
        ik_metrics: dict[str, float],
    ) -> tuple[float, list[dict[str, Any]], list[dict[str, Any]]]:
        frames: list[dict[str, Any]] = []
        raw_events: list[dict[str, Any]] = []
        prev_quats: dict[str, np.ndarray] = {}
        cursor = 0.0
        mag_out_end_t = 0.0
        mag_out_last2: list[tuple[float, np.ndarray, np.ndarray]] = []

        for idx, (seg_clip, tscale, mmode) in enumerate(segments):
            ev = solver.eval_clip(seg_clip)
            seg_dur = ev.duration / tscale
            overlap = min(0.08, seg_dur * 0.25) if idx > 0 else 0.0
            start_t = cursor - overlap
            end_t = start_t + seg_dur

            for e in solver.events_by_clip.get(seg_clip, []):
                raw_events.append({
                    "time": start_t + e["time"] / tscale,
                    "fn": e["fn"],
                    "param": e["param"],
                    "clip": seg_clip,
                })

            n = max(2, int(math.ceil(seg_dur / SAMPLE_DT)) + 1)
            ts_local = np.linspace(0.0, seg_dur, n)
            seg_frames: list[dict[str, Any]] = []
            for tl in ts_local:
                t_clip = min(ev.duration, float(tl) * tscale)
                pose = ev.eval_pose(t_clip)
                fr = compute_frame_data(
                    {"t": float(start_t + tl), "pose": pose, "mag_mode": mmode, "clip": seg_clip},
                    prev_quats,
                    ik_metrics,
                )
                seg_frames.append(fr)

            if cname == "reload_empty" and idx == 0 and len(seg_frames) >= 2:
                # Sample the drop trajectory BEFORE EFT's MagHide frame resets the hidden magazine back to rest.
                hide_times = [float(e["time"]) for e in solver.events_by_clip.get(seg_clip, []) if e["fn"] == "MagHide"]
                t_cutoff = (min(hide_times) / tscale - 0.02) if hide_times else seg_frames[-1]["t"]
                valid_drop = [f for f in seg_frames if f["t"] <= t_cutoff]
                src_pair = valid_drop[-2:] if len(valid_drop) >= 2 else seg_frames[-2:]
                mag_out_end_t = src_pair[-1]["t"]
                mag_out_last2 = [
                    (src_pair[0]["t"], src_pair[0]["pos"]["Rig/Magazine"].copy(), src_pair[0]["rot"]["Rig/Magazine"].copy()),
                    (src_pair[1]["t"], src_pair[1]["pos"]["Rig/Magazine"].copy(), src_pair[1]["rot"]["Rig/Magazine"].copy()),
                ]

            if idx > 0 and overlap > 1e-6 and frames:
                old_frames = list(frames)
                frames = [f for f in old_frames if f["t"] < start_t - 1e-7]
                for k, fr in enumerate(seg_frames):
                    t_cur = fr["t"]
                    if t_cur < start_t + overlap:
                        w = (t_cur - start_t) / overlap
                        old_fr = interp_frame_at(old_frames, t_cur)
                        seg_frames[k] = blend_frames(old_fr, fr, t_cur, w)
            frames.extend(seg_frames)
            cursor = end_t

        # Smooth 120ms settle back to ready_ref on action clips
        if cname not in ("ready", "patrol_finger", "fire_pose", "unequip") and frames:
            last_fr = frames[-1]
            settle_dur = 0.12
            for s_step in range(1, 7):
                u = s_step / 6.0
                t_s = cursor + settle_dur * u
                frames.append(blend_frames(last_fr, ready_ref, t_s, u))
            cursor += settle_dur

        # Keep outgoing empty magazine on a natural gravity drop trajectory in reload_empty
        if cname == "reload_empty" and len(mag_out_last2) == 2:
            t_prev, p_prev, _ = mag_out_last2[0]
            t_end, p_end, q_end = mag_out_last2[1]
            v_drop = (p_end - p_prev) / max(t_end - t_prev, 1e-4)
            g_vec = np.array([0.0, -9.8, 0.0], dtype=np.float64)
            for fr in frames:
                if mag_out_end_t < fr["t"] <= 1.95:
                    dt = fr["t"] - mag_out_end_t
                    fr["pos"]["Rig/Magazine"] = p_end + v_drop * dt + 0.5 * g_vec * dt * dt
                    fr["rot"]["Rig/Magazine"] = q_end.copy()

        # Re-align quaternion signs sequentially after crossfades
        if frames:
            for k in frames[0]["rot"]:
                pq = None
                for fr in frames:
                    q = fr["rot"][k]
                    if pq is not None and float(np.dot(q, pq)) < 0.0:
                        fr["rot"][k] = -q
                    pq = fr["rot"][k]

        return cursor, frames, raw_events

    # Define the 12 core animations (matches AK47/SPEAR core clips + VAL mechanics)
    def build_methods_for_clip(cname: str, raw_events: list[dict[str, Any]]) -> tuple[list[dict[str, Any]], list[dict[str, Any]]]:
        """Return (method_track_events, gameplay_events_metadata)."""
        methods: list[dict[str, Any]] = []
        gp_events: list[dict[str, Any]] = []

        if cname in ("reload", "reload_empty", "reload_no_mag", "reload_no_mag_tactical"):
            methods.append({"time": 0.0, "method": "begin_reload_visual", "args": []})

        for e in raw_events:
            fn, sp, t, sclip = e["fn"], e["param"], float(e["time"]), e.get("clip", "")
            if fn == "Sound" and sp in FOLEY_CUE_MAP:
                methods.append({"time": t, "method": "play_foley", "args": [sp]})
            elif fn == "MagOut" and cname in ("reload", "reload_empty"):
                methods.append({"time": t, "method": "on_anim_mag_out", "args": []})
                gp_events.append({"args": [], "method": "on_anim_mag_out", "time": t})
            elif fn == "MagHide":
                ev_t = 1.90 if cname == "reload_empty" else t
                methods.append({"time": ev_t, "method": "set_reload_magazine", "args": [False]})
            elif fn == "MagShow":
                if sclip == "val_reload_start":
                    # Do not show ReplacementMagazine during val_reload_start before old mag is pulled out
                    continue
                if cname == "load_one":
                    methods.append({"time": t, "method": "set_chamber_round_visible", "args": [True]})
                else:
                    methods.append({"time": t, "method": "set_reload_magazine", "args": [True]})
            elif fn == "MagIn" and cname.startswith("reload"):
                methods.append({"time": t, "method": "on_anim_mag_in", "args": []})
                gp_events.append({"args": [], "method": "on_anim_mag_in", "time": t})
            elif fn == "AddAmmoInChamber" and cname in ("reload_empty", "reload_no_mag", "load_one", "chamber"):
                methods.append({"time": t, "method": "on_anim_chamber_feed", "args": []})
                if cname != "chamber":
                    gp_events.append({"args": [], "method": "on_anim_chamber_feed", "time": t})
                if cname == "load_one":
                    methods.append({"time": t + 0.12, "method": "set_chamber_round_visible", "args": [False]})
                elif cname == "chamber":
                    methods.append({"time": t, "method": "rack_close", "args": []})
                    methods.append({"time": t, "method": "set_chamber_round_visible", "args": [False]})
                    gp_events.append({"args": [], "method": "rack_close", "time": t})
            elif fn == "ShellEject" and cname == "chamber":
                methods.append({"time": t, "method": "rack_open", "args": []})
                gp_events.append({"args": [], "method": "rack_open", "time": t})

        # Ensure dry_fire has audible click even if EFT clip skips sound at t=0
        if cname == "dry_fire" and not any(m["method"] == "play_foley" for m in methods):
            methods.append({"time": 0.0, "method": "play_foley", "args": ["DryFire"]})
            methods.append({"time": 0.08, "method": "play_foley", "args": ["Misfire"]})

        methods.sort(key=lambda m: (m["time"], m["method"]))
        prev_t = -1.0
        for m in methods:
            t_cur = float(m["time"])
            if t_cur <= prev_t + 1.5e-4:
                t_cur = prev_t + 2.0e-4
            m["time"] = round(t_cur, 6)
            prev_t = m["time"]
        gp_events.sort(key=lambda g: (g["time"], g["method"]))
        return methods, gp_events

    clip_specs = {
        "ready": [("val_idle_armed", 1.0, "seated")],
        "patrol_finger": [("val_patrol", 1.0, "seated")],
        "fire_pose": [("val_fire", 15.0, "seated")],
        "dry_fire": [("val_dry_fire", 1.0, "seated")],
        "reload": [
            ("val_reload_start", 1.0, "out"),
            ("val_mag_out_0", 1.0, "out"),
            ("val_mag_in_0", 1.0, "in"),
            ("val_reload_end", 1.0, "seated"),
        ],
        "reload_empty": [
            ("val_mag_out_all", 1.0, "out"),
            ("val_mag_in_0", 1.0, "in"),
            ("val_reload_charge_0", 1.0, "seated"),
        ],
        "reload_no_mag": [
            ("val_reload_start_empty", 1.0, "in"),
            ("val_mag_in_0", 1.0, "in"),
            ("val_reload_charge_0", 1.0, "seated"),
        ],
        "reload_no_mag_tactical": [
            ("val_hands_out", 1.0, "in"),
            ("val_mag_in_0", 1.0, "in"),
            ("val_reload_end", 1.0, "seated"),
        ],
        "load_one": [("val_ammo_in", 1.0, "seated")],
        "chamber": [("val_misfire_0_armed", 1.0, "seated")],
        "equip": [("val_out_to_idle", 1.0, "seated")],
        "unequip": [("val_idle_to_out", 1.0, "seated")],
    }

    ik_metrics = {
        "max_l_reach": 0.0,
        "max_r_reach": 0.0,
        "min_l_elbow_x_skel": 1e9,
        "max_r_elbow_x_skel": -1e9,
    }

    # Pre-sample ready pose for static pose reference
    ready_frame0 = compute_frame_data({"t": 0.0, "pose": pose_ready, "mag_mode": "seated"}, {}, dict(ik_metrics))

    sub_resources: list[str] = []
    anim_summary: dict[str, Any] = {}

    for cname in sorted(clip_specs.keys()):
        segs = clip_specs[cname]
        if cname == "ready":
            dur = 0.05
            frames = [compute_frame_data({"t": t, "pose": pose_ready, "mag_mode": "seated"}, {}, ik_metrics) for t in np.linspace(0.0, 0.05, 4)]
            methods, gp_events = [], []
        elif cname == "patrol_finger":
            dur = 0.05
            ev_p = solver.eval_clip("val_patrol")
            pose_patrol = ev_p.eval_pose(0.0)
            # Only update RDigit21/22/23; leave gun aim & rest of hand free!
            frames = [compute_frame_data({"t": t, "pose": pose_patrol, "mag_mode": "seated", "clip": "val_patrol"}, {}, ik_metrics) for t in np.linspace(0.0, 0.05, 4)]
            methods, gp_events = [], []
        else:
            dur, frames, raw_events = sample_and_stitch_frames(cname, segs, ready_frame0, ik_metrics)
            methods, gp_events = build_methods_for_clip(cname, raw_events)

        anim_id = f"Animation_{cname}"
        lines = [
            f'[sub_resource type="Animation" id="{anim_id}"]',
            f'resource_name = "{cname}"',
            f"length = {dur:.9g}",
        ]

        t_idx = 0

        def add_pos_track(node_path: str, vecs: list[tuple[float, np.ndarray]]) -> None:
            nonlocal t_idx
            flat = ", ".join(f"{t:.9g}, 1, {fmt_vec3(v)}" for t, v in vecs)
            lines.extend([
                f'tracks/{t_idx}/type = "position_3d"',
                f"tracks/{t_idx}/imported = false",
                f"tracks/{t_idx}/enabled = true",
                f'tracks/{t_idx}/path = NodePath("{node_path}")',
                f"tracks/{t_idx}/interp = 1",
                f"tracks/{t_idx}/loop_wrap = true",
                f"tracks/{t_idx}/keys = PackedFloat32Array({flat})",
            ])
            t_idx += 1

        def add_rot_track(node_path: str, quats: list[tuple[float, np.ndarray]]) -> None:
            nonlocal t_idx
            flat = ", ".join(f"{t:.9g}, 1, {fmt_quat(q)}" for t, q in quats)
            lines.extend([
                f'tracks/{t_idx}/type = "rotation_3d"',
                f"tracks/{t_idx}/imported = false",
                f"tracks/{t_idx}/enabled = true",
                f'tracks/{t_idx}/path = NodePath("{node_path}")',
                f"tracks/{t_idx}/interp = 1",
                f"tracks/{t_idx}/loop_wrap = true",
                f"tracks/{t_idx}/keys = PackedFloat32Array({flat})",
            ])
            t_idx += 1

        SKEL = "FirstPersonArms/Model/FirstPersonArms/Skeleton3D"

        if cname == "patrol_finger":
            for rdig in ["Base HumanRDigit21", "Base HumanRDigit22", "Base HumanRDigit23"]:
                add_rot_track(f"{SKEL}:{rdig}", [(fr["t"], fr["rot"][rdig]) for fr in frames])
        elif cname == "fire_pose":
            for bshort in NON_TRIGGER_DIGITS:
                add_rot_track(f"{SKEL}:{bshort}", [(fr["t"], fr["rot"][bshort]) for fr in frames])
        else:
            # Full upper-body + IK + weapon rig tracks
            add_pos_track(f"{SKEL}:weapon", [(fr["t"], fr["pos"]["SKEL:weapon"]) for fr in frames])
            add_rot_track(f"{SKEL}:weapon", [(fr["t"], fr["rot"]["SKEL:weapon"]) for fr in frames])

            add_pos_track("Hands/LeftHandGrip/ReloadMotion", [(fr["t"], fr["pos"]["ReloadMotion"]) for fr in frames])
            add_rot_track("Hands/LeftHandGrip/ReloadMotion", [(fr["t"], fr["rot"]["ReloadMotion"]) for fr in frames])
            add_pos_track("FirstPersonArms/LeftElbow", [(fr["t"], fr["pos"]["LeftElbow"]) for fr in frames])
            add_rot_track("FirstPersonArms/LeftElbow", [(fr["t"], fr["rot"]["LeftElbow"]) for fr in frames])

            add_pos_track("Hands/RightHandGrip/ClipMotion", [(fr["t"], fr["pos"]["ClipMotion"]) for fr in frames])
            add_rot_track("Hands/RightHandGrip/ClipMotion", [(fr["t"], fr["rot"]["ClipMotion"]) for fr in frames])
            add_pos_track("FirstPersonArms/RightElbow", [(fr["t"], fr["pos"]["RightElbow"]) for fr in frames])
            add_rot_track("FirstPersonArms/RightElbow", [(fr["t"], fr["rot"]["RightElbow"]) for fr in frames])

            for rigname in ["Rig/Bolt", "Rig/Selector", "Rig/MagazineRelease", "Rig/Magazine", "Rig/ReplacementMagazine", "Rig/ChamberRound"]:
                add_pos_track(rigname, [(fr["t"], fr["pos"][rigname]) for fr in frames])
                add_rot_track(rigname, [(fr["t"], fr["rot"][rigname]) for fr in frames])

            add_pos_track(f"{SKEL}:{L_COLLAR_KEY}", [(fr["t"], fr["pos"]["SKEL:Base HumanLCollarbone"]) for fr in frames])
            add_rot_track(f"{SKEL}:{L_COLLAR_KEY}", [(fr["t"], fr["rot"]["SKEL:Base HumanLCollarbone"]) for fr in frames])
            for bshort in ["Base HumanLForearm2", "Base HumanLForearm3"] + [f"Base HumanL{p}" for p in HAND_ORDER[1:]]:
                add_rot_track(f"{SKEL}:{bshort}", [(fr["t"], fr["rot"][bshort]) for fr in frames])

            add_pos_track(f"{SKEL}:{R_COLLAR_KEY}", [(fr["t"], fr["pos"]["SKEL:Base HumanRCollarbone"]) for fr in frames])
            add_rot_track(f"{SKEL}:{R_COLLAR_KEY}", [(fr["t"], fr["rot"]["SKEL:Base HumanRCollarbone"]) for fr in frames])
            for bshort in ["Base HumanRForearm2", "Base HumanRForearm3"] + [f"Base HumanR{p}" for p in HAND_ORDER[1:]]:
                add_rot_track(f"{SKEL}:{bshort}", [(fr["t"], fr["rot"][bshort]) for fr in frames])

            if methods:
                times_str = ", ".join(f"{m['time']:.9g}" for m in methods)
                trans_str = ", ".join("1" for _ in methods)
                vals_list = []
                for m in methods:
                    args_json = json.dumps(m["args"])
                    vals_list.append("{\n" + f'"args": {args_json},\n"method": &"{m["method"]}"\n' + "}")
                lines.extend([
                    f'tracks/{t_idx}/type = "method"',
                    f"tracks/{t_idx}/imported = false",
                    f"tracks/{t_idx}/enabled = true",
                    f'tracks/{t_idx}/path = NodePath(".")',
                    f"tracks/{t_idx}/interp = 1",
                    f"tracks/{t_idx}/loop_wrap = true",
                    f"tracks/{t_idx}/keys = {{",
                    f'"times": PackedFloat32Array({times_str}),',
                    f'"transitions": PackedFloat32Array({trans_str}),',
                    f'"values": [' + ", ".join(vals_list) + "]",
                    "}",
                ])
                t_idx += 1

        if gp_events:
            gp_str = ", ".join(
                "{\n" + f'"args": [],\n"method": "{g["method"]}",\n"time": {g["time"]:.9g}\n' + "}"
                for g in gp_events
            )
            lines.append(f"metadata/gameplay_events = [{gp_str}]")
        else:
            lines.append("metadata/gameplay_events = []")

        sub_resources.append("\n".join(lines))
        anim_summary[cname] = {"duration_s": round(dur, 6), "frames": len(frames), "tracks": t_idx, "methods": len(methods), "gameplay_events": gp_events}

    lib_lines = [
        '[gd_resource type="AnimationLibrary" format=3]',
        "",
        *sub_resources,
        "",
        "[resource]",
        "_data = {",
    ]
    cnames_sorted = sorted(clip_specs.keys())
    for i, cname in enumerate(cnames_sorted):
        comma = "," if i < len(cnames_sorted) - 1 else ""
        lib_lines.append(f'&"{cname}": SubResource("Animation_{cname}"){comma}')
    lib_lines.append("}")
    lib_lines.append("")
    OUT_ANIM_LIB.write_text("\n".join(lib_lines), encoding="utf-8")

    # Write calibration.json with exact FPA, HandGrips, Elbows, Landmarks, Foley map
    rp0_p, rp0_q = mat4_to_godot_pos_quat(rp0_val)
    lp0_p, lp0_q = mat4_to_godot_pos_quat(lp0_val)
    fpa_p, fpa_q = mat4_to_godot_pos_quat(FPA)
    skel_w0_p = ready_frame0["pos"]["SKEL:weapon"]
    skel_w0_q = ready_frame0["rot"]["SKEL:weapon"]

    # Export all 42 Base Human* arm/hand bone ready transforms in SA frame for val.tscn Skeleton3D initialization
    sa_ready_arm_bones: dict[str, dict[str, list[float]]] = {}
    for bshort, bp in solver.short_to_path.items():
        if not bshort.startswith("Base Human"):
            continue
        p_u, q_u, _ = solver.get_local_u(pose_ready, bp)
        if bp in (L_COLLAR_KEY, R_COLLAR_KEY):
            ml = mat4_from_trs(p_u, q_u)
            mw_g = SX4 @ (solver.M_rib_u @ ml) @ SX4 @ RX_M90_4
            bp_p, bp_q = mat4_to_godot_pos_quat(mw_g)
        else:
            p_sa = RX_P90_3 @ np.array([-p_u[0], p_u[1], p_u[2]], dtype=np.float64)
            q_sa = eft_child_quat_to_sa(q_u)
            bp_p, bp_q = p_sa, q_sa
        sa_ready_arm_bones[bshort] = {"pos": bp_p.tolist(), "quat": bp_q.tolist()}

    calib = {
        "det_fpa": det_fpa,
        "trigger_shift_valbody": shift.tolist(),
        "first_person_arms_matrix_row_major": np.round(FPA[:3, :], 8).tolist(),
        "first_person_arms_pos": fpa_p.tolist(),
        "first_person_arms_quat_xyzw": fpa_q.tolist(),
        "skel_weapon_ready_pos": skel_w0_p.tolist(),
        "skel_weapon_ready_quat_xyzw": skel_w0_q.tolist(),
        "right_hand_grip_matrix_row_major": np.round(rp0_val[:3, :], 8).tolist(),
        "right_hand_grip_pos": rp0_p.tolist(),
        "right_hand_grip_quat_xyzw": rp0_q.tolist(),
        "left_hand_grip_matrix_row_major": np.round(lp0_val[:3, :], 8).tolist(),
        "left_hand_grip_pos": lp0_p.tolist(),
        "left_hand_grip_quat_xyzw": lp0_q.tolist(),
        "left_elbow_ready_skel": ready_frame0["pos"]["LeftElbow"].tolist(),
        "right_elbow_ready_skel": ready_frame0["pos"]["RightElbow"].tolist(),
        "lcollar_ready_pos": ready_frame0["pos"]["SKEL:Base HumanLCollarbone"].tolist(),
        "lcollar_ready_quat": ready_frame0["rot"]["SKEL:Base HumanLCollarbone"].tolist(),
        "rcollar_ready_pos": ready_frame0["pos"]["SKEL:Base HumanRCollarbone"].tolist(),
        "rcollar_ready_quat": ready_frame0["rot"]["SKEL:Base HumanRCollarbone"].tolist(),
        "sa_ready_arm_bones": sa_ready_arm_bones,
        "chamber_round_pivot_in_body": patron_rest_val.tolist(),
        "fire_bolt_stroke_m": 0.098449,
        "ik_metrics": ik_metrics,
        "audio_resources": copied_audio,
        "animations": anim_summary,
    }
    OUT_CALIB.write_text(json.dumps(calib, indent=2), encoding="utf-8")

    print("VAL CORE ANIMATIONS BUILT SUCCESSFULLY:")
    print(f"  IK metrics: max_l_reach={ik_metrics['max_l_reach']:.4f}m, max_r_reach={ik_metrics['max_r_reach']:.4f}m, "
          f"min_l_elbow_x_skel={ik_metrics['min_l_elbow_x_skel']:.4f}, max_r_elbow_x_skel={ik_metrics['max_r_elbow_x_skel']:.4f}")
    print(f"  Clips: {list(anim_summary.keys())}")
    print(f"  Wrote: {OUT_ANIM_LIB}")
    print(f"  Wrote: {OUT_CALIB}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
