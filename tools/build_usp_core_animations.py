"""Build Tarkov USP .45 ACP grip poses, foley audio WAVs, and AnimationLibrary for USP.tscn.

Reads read-only shipped EFT USP assets and D:/Decompile/output/eft-firearm/usp-reference/
metadata without modifying the game installation. Writes:
- D:/Decompile/output/eft-firearm/usp-reference/audio/*.wav
- D:/Decompile/godot-fps-cogito-master/Assets/SFX/Firearm/USP/*.wav
- D:/Decompile/godot-fps-cogito-master/Assets/Weapons/FirstPersonArms/Grips/usp_right_grip.tres
- D:/Decompile/godot-fps-cogito-master/Assets/Weapons/FirstPersonArms/Grips/usp_left_support.tres
- D:/Decompile/godot-fps-cogito-master/Assets/Weapons/FirstPersonArms/Grips/usp_left_magazine.tres
- D:/Decompile/godot-fps-cogito-master/Assets/Weapons/FirstPersonArms/usp_core_animations.tres
"""
from __future__ import annotations

import csv
import json
import math
import re
import shutil
import sys
from pathlib import Path

import numpy as np

REF_DIR = Path(r"D:/Decompile/output/eft-firearm/usp-reference")
sys.path.insert(0, str(REF_DIR))
import extract_usp_reference as ex  # noqa: E402
import UnityPy  # noqa: E402

GODOT_ROOT = Path(r"D:/Decompile/godot-fps-cogito-master")
USP_BUNDLE = Path(
    r"D:/SteamLibrary/steamapps/common/Escape from Tarkov/build/EscapeFromTarkov_Data/StreamingAssets/Windows/assets/content/weapons/usp/client_assets.bundle"
)
USP_TSCN = GODOT_ROOT / "Scene/Weapons/Firearms/Pistol/USP/USP.tscn"
OUT_LIB = GODOT_ROOT / "Assets/Weapons/FirstPersonArms/usp_core_animations.tres"
GRIP_DIR = GODOT_ROOT / "Assets/Weapons/FirstPersonArms/Grips"
REF_AUDIO_DIR = REF_DIR / "audio"
SFX_USP_DIR = GODOT_ROOT / "Assets/SFX/Firearm/USP"

# Verified USP scale & EFT->USP calibration (weapon-space -> USP.tscn local units)
USP_SCALE = 0.1029541
INV_SCALE = 1.0 / USP_SCALE
USP_AVG_OFFSET = np.array([-4.99682, 0.32211, -0.00021], dtype=np.float64)
USP_ROOT_POS_CAM = np.array([0.154431, -0.111877, -0.235079], dtype=np.float64)

# Basis conversions:
# Unity root_world -> Godot Skeleton3D: x_g = -x_u, y_g = y_u, z_g = z_u
P_ROOT = np.diag([-1.0, 1.0, 1.0])
# Unity Biped child bone -> Godot Skeleton3D child bone: x_g = -x_u, y_g = -z_u, z_g = y_u
C_BIPED = np.array([[-1.0, 0.0, 0.0], [0.0, 0.0, -1.0], [0.0, 1.0, 0.0]], dtype=np.float64)
# Unity weapon_space -> Godot USP local (excluding scale & translation): (-y_u, z_u, x_u)
C_WP = np.array([[0.0, -1.0, 0.0], [0.0, 0.0, 1.0], [1.0, 0.0, 0.0]], dtype=np.float64)
# FirstPersonArms -> Camera (180 deg Y in Camera space)
B_CAM_FROM_FPA = np.diag([-1.0, 1.0, -1.0])

LEFT_FINGER_BONES = [
    f"Base HumanLDigit{d}{s}" for d in range(1, 6) for s in range(1, 4)
]
RIGHT_FINGER_BONES = [
    f"Base HumanRDigit{d}{s}" for d in range(1, 6) for s in range(1, 4)
]
LEFT_HAND_POSE_BONES = ["Base HumanLPalm"] + LEFT_FINGER_BONES
RIGHT_HAND_POSE_BONES = ["Base HumanRPalm"] + RIGHT_FINGER_BONES

EFT_BONE_PATHS = {
    "Base HumanLCollarbone": "Base HumanLCollarbone",
    "Base HumanLUpperarm": "Base HumanLCollarbone/Base HumanLUpperarm",
    "Base HumanLForearm1": "Base HumanLCollarbone/Base HumanLUpperarm/Base HumanLForearm1",
    "Base HumanLForearm2": "Base HumanLCollarbone/Base HumanLUpperarm/Base HumanLForearm1/Base HumanLForearm2",
    "Base HumanLForearm3": "Base HumanLCollarbone/Base HumanLUpperarm/Base HumanLForearm1/Base HumanLForearm2/Base HumanLForearm3",
    "Base HumanLPalm": "Base HumanLCollarbone/Base HumanLUpperarm/Base HumanLForearm1/Base HumanLForearm2/Base HumanLForearm3/Base HumanLPalm",
    "Base HumanRCollarbone": "Base HumanRCollarbone",
    "Base HumanRUpperarm": "Base HumanRCollarbone/Base HumanRUpperarm",
    "Base HumanRForearm1": "Base HumanRCollarbone/Base HumanRUpperarm/Base HumanRForearm1",
    "Base HumanRForearm2": "Base HumanRCollarbone/Base HumanRUpperarm/Base HumanRForearm1/Base HumanRForearm2",
    "Base HumanRForearm3": "Base HumanRCollarbone/Base HumanRUpperarm/Base HumanRForearm1/Base HumanRForearm2/Base HumanRForearm3",
    "Base HumanRPalm": "Base HumanRCollarbone/Base HumanRUpperarm/Base HumanRForearm1/Base HumanRForearm2/Base HumanRForearm3/Base HumanRPalm",
}
for d in range(1, 6):
    for side, palm in [("L", "Base HumanLPalm"), ("R", "Base HumanRPalm")]:
        p1 = f"Base Human{side}Digit{d}1"
        p2 = f"Base Human{side}Digit{d}2"
        p3 = f"Base Human{side}Digit{d}3"
        EFT_BONE_PATHS[p1] = f"{EFT_BONE_PATHS[palm]}/{p1}"
        EFT_BONE_PATHS[p2] = f"{EFT_BONE_PATHS[palm]}/{p1}/{p2}"
        EFT_BONE_PATHS[p3] = f"{EFT_BONE_PATHS[palm]}/{p1}/{p2}/{p3}"

FOLEY_CUE_ALIASES = {
    "CatchButton": ("catch_button", "grach_catch_button"),
    "CatchSlider": ("catch_slider", "pm_catch_slider"),
    "Draw": ("draw", "pm_draw"),
    "Holster": ("holster", "pm_holster"),
    "MagButton": ("button", "fiveseven_mag_releasebutton"),
    "MagIn": ("mag_in", "fiveseven_mag_in"),
    "MagOut": ("mag_out", "fiveseven_mag_out"),
    "MagPullIn": ("pouch_in", "generic_mag_pouch_in1"),
    "MagPullOut": ("pouch_out", "generic_mag_pouch_out1"),
    "SlideIn": ("slide_in", "1911_slide_out"),
    "SlideOut": ("slide_out", "1911_slide_in_fast"),
    "SlideInSlow": ("slide_in_slow", "fiveseven_slider_in_slow"),
    "Hammer": ("hammer", "pm_trigger_hammer"),
    "Trigger": ("trigger", "pm_trigger_empty"),
    "AmmoIn": ("ammo_in", "weap_round_in_chamber_hand"),
    "AmmoInHand": ("ammo_in_hand", "ak74_round_catch"),
    "HandOn": ("hand_on", "hand_grip4"),
    "HandOff": ("hand_off", "hand_grip3"),
    "MagRattle": ("mag_rattle", "fiveseven_mag_rattle"),
    "MagRattle1": ("mag_rattle", "fiveseven_mag_rattle2"),
    "MagRattle2": ("mag_rattle", "fiveseven_mag_rattle2"),
    "GunFlip1": ("gun_flip", "weapon_generic_pistol_spin2"),
}


def q_mul(a: np.ndarray, b: np.ndarray) -> np.ndarray:
    ax, ay, az, aw = a
    bx, by, bz, bw = b
    return np.array([
        aw * bx + ax * bw + ay * bz - az * by,
        aw * by - ax * bz + ay * bw + az * bx,
        aw * bz + ax * by - ay * bx + az * bw,
        aw * bw - ax * bx - ay * by - az * bz,
    ], dtype=np.float64)


def q_conj(q: np.ndarray) -> np.ndarray:
    return np.array([-q[0], -q[1], -q[2], q[3]], dtype=np.float64)


def q_norm(q: np.ndarray) -> np.ndarray:
    n = np.linalg.norm(q)
    return q / n if n > 1e-12 else np.array([0.0, 0.0, 0.0, 1.0], dtype=np.float64)


def q_to_mat(q: np.ndarray) -> np.ndarray:
    x, y, z, w = q_norm(q)
    return np.array([
        [1 - 2 * (y * y + z * z), 2 * (x * y - z * w), 2 * (x * z + y * w)],
        [2 * (x * y + z * w), 1 - 2 * (x * x + z * z), 2 * (y * z - x * w)],
        [2 * (x * z - y * w), 2 * (y * z + x * w), 1 - 2 * (x * x + y * y)],
    ], dtype=np.float64)


def mat_to_q(R: np.ndarray) -> np.ndarray:
    # Enforce closest proper rotation if needed
    U, _, Vt = np.linalg.svd(R)
    R = U @ Vt
    if np.linalg.det(R) < 0:
        U[:, -1] *= -1
        R = U @ Vt
    tr = R[0, 0] + R[1, 1] + R[2, 2]
    if tr > 0:
        s = math.sqrt(tr + 1.0) * 2.0
        q = np.array([(R[2, 1] - R[1, 2]) / s, (R[0, 2] - R[2, 0]) / s, (R[1, 0] - R[0, 1]) / s, 0.25 * s])
    elif R[0, 0] > R[1, 1] and R[0, 0] > R[2, 2]:
        s = math.sqrt(1.0 + R[0, 0] - R[1, 1] - R[2, 2]) * 2.0
        q = np.array([0.25 * s, (R[0, 1] + R[1, 0]) / s, (R[0, 2] + R[2, 0]) / s, (R[2, 1] - R[1, 2]) / s])
    elif R[1, 1] > R[2, 2]:
        s = math.sqrt(1.0 + R[1, 1] - R[0, 0] - R[2, 2]) * 2.0
        q = np.array([(R[0, 1] + R[1, 0]) / s, 0.25 * s, (R[1, 2] + R[2, 1]) / s, (R[0, 2] - R[2, 0]) / s])
    else:
        s = math.sqrt(1.0 + R[2, 2] - R[0, 0] - R[1, 1]) * 2.0
        q = np.array([(R[0, 2] + R[2, 0]) / s, (R[1, 2] + R[2, 1]) / s, 0.25 * s, (R[1, 0] - R[0, 1]) / s])
    return q_norm(q)


def bone_q(q_eft: list[float] | np.ndarray) -> np.ndarray:
    return q_norm(np.array([q_eft[0], q_eft[2], -q_eft[1], q_eft[3]], dtype=np.float64))


def fmt_f(v: float) -> str:
    if abs(v) < 1e-8:
        v = 0.0
    return f"{v:.6g}"


def fmt_t3d(R: np.ndarray, pos: np.ndarray) -> str:
    # Godot .tscn Transform3D(xx, yx, zx, xy, yy, zy, xz, yz, zz, ox, oy, oz) stores rows of R then origin
    vals = [
        R[0, 0], R[0, 1], R[0, 2],
        R[1, 0], R[1, 1], R[1, 2],
        R[2, 0], R[2, 1], R[2, 2],
        pos[0], pos[1], pos[2],
    ]
    return "Transform3D(" + ", ".join(fmt_f(float(x)) for x in vals) + ")"


def extract_audio_clips(manifest: dict) -> dict[str, Path]:
    REF_AUDIO_DIR.mkdir(parents=True, exist_ok=True)
    SFX_USP_DIR.mkdir(parents=True, exist_ok=True)

    wanted_clips = {clip_name for _, clip_name in FOLEY_CUE_ALIASES.values()}
    needed_bundles: dict[Path, set[str]] = {}
    for ev in manifest.get("foley_events", []):
        for c in ev.get("clips", []):
            cname = c.get("clip", "")
            bpath = c.get("bundle", "")
            if cname in wanted_clips and bpath:
                needed_bundles.setdefault(Path(bpath), set()).add(cname)

    extracted: dict[str, Path] = {}
    for bpath, names in sorted(needed_bundles.items()):
        if not bpath.exists():
            print(f"WARN missing bundle: {bpath}")
            continue
        env = UnityPy.load(str(bpath))
        for obj in env.objects:
            if obj.type.name != "AudioClip":
                continue
            ac = obj.read()
            if ac.m_Name not in names:
                continue
            for sample_name, raw in ac.samples.items():
                out_ref = REF_AUDIO_DIR / f"{ac.m_Name}.wav"
                out_sfx = SFX_USP_DIR / f"{ac.m_Name}.wav"
                out_ref.write_bytes(raw)
                shutil.copy2(out_ref, out_sfx)
                extracted[ac.m_Name] = out_ref
                break

    # Also extract usp fire audio if needed for reference
    usp_audio_bundle = Path(
        r"D:/SteamLibrary/steamapps/common/Escape from Tarkov/build/EscapeFromTarkov_Data/StreamingAssets/Windows/assets/content/audio/weapons/usp.bundle"
    )
    if usp_audio_bundle.exists():
        env = UnityPy.load(str(usp_audio_bundle))
        for obj in env.objects:
            if obj.type.name == "AudioClip":
                ac = obj.read()
                for _, raw in ac.samples.items():
                    (REF_AUDIO_DIR / f"{ac.m_Name}.wav").write_bytes(raw)
                    break

    missing = sorted(wanted_clips - set(extracted.keys()))
    assert not missing, f"Missing extracted foley clips: {missing}"
    print(f"Extracted {len(extracted)} foley WAVs to {REF_AUDIO_DIR} and {SFX_USP_DIR}")
    return extracted


class USPClipReader:
    def __init__(self, bundle_path: Path, skel_json_path: Path):
        env = UnityPy.load(str(bundle_path))
        av = next(o.read() for o in env.objects if o.type.name == "Avatar")
        self.tos = dict(av.m_TOS)
        self.clip_trees = {
            o.read_typetree()["m_Name"]: o.read_typetree()
            for o in env.objects
            if o.type.name == "AnimationClip"
        }
        skel = json.loads(skel_json_path.read_text(encoding="utf-8"))
        self.rest_by_path = {}
        for n in skel["weapon_hk_usp_45_model_nodes"]:
            p = n["path"]
            rel = p[len("weapon_hk_usp_45_model/"):] if p.startswith("weapon_hk_usp_45_model/") else ""
            self.rest_by_path[rel] = (
                np.array(n["local_position"], dtype=np.float64),
                np.array(n["local_rotation_xyzw"], dtype=np.float64),
            )
        self.evaluators: dict[str, ex.ClipEvaluator] = {}

    def evaluator(self, cname: str) -> ex.ClipEvaluator:
        if cname not in self.evaluators:
            self.evaluators[cname] = ex.ClipEvaluator(self.clip_trees[cname], self.tos)
        return self.evaluators[cname]

    def eval_pose(self, cname: str, t: float) -> dict:
        ev = self.evaluator(cname)
        vals = ev.eval_at(t)

        def get_local(path: str) -> tuple[np.ndarray, np.ndarray]:
            dp, dq = self.rest_by_path.get(path, (np.zeros(3), np.array([0.0, 0.0, 0.0, 1.0])))
            lp = np.array(vals[(path, 1)][:3], dtype=np.float64) if (path, 1) in vals else dp
            if (path, 4) in vals:
                lq = np.array(ex.euler_zyx_to_quat(vals[(path, 4)][:3]), dtype=np.float64)
            elif (path, 2) in vals:
                lq = np.array(vals[(path, 2)][:4], dtype=np.float64)
            else:
                lq = dq
            return lp, q_norm(lq)

        cache: dict[str, tuple[np.ndarray, np.ndarray]] = {}

        def get_world(path: str) -> tuple[np.ndarray, np.ndarray]:
            if path in cache:
                return cache[path]
            lp, lq = get_local(path)
            if path == "":
                cache[path] = (lp, lq)
                return cache[path]
            parent = path.rsplit("/", 1)[0] if "/" in path else ""
            pp, pq = get_world(parent)
            wp = pp + np.array(ex.quat_rotate(pq, lp), dtype=np.float64)
            wq = q_norm(np.array(ex.quat_mul(pq, lq), dtype=np.float64))
            cache[path] = (wp, wq)
            return cache[path]

        return {"get_local": get_local, "get_world": get_world}


def write_grip_pose(out_path: Path, bone_quats: list[np.ndarray]) -> None:
    assert len(bone_quats) == 16
    q_strs = [
        f"Quaternion({fmt_f(q[0])}, {fmt_f(q[1])}, {fmt_f(q[2])}, {fmt_f(q[3])})"
        for q in bone_quats
    ]
    text = (
        '[gd_resource type="Resource" script_class="FirearmGripPose" load_steps=2 format=3]\n\n'
        '[ext_resource type="Script" uid="uid://cmnigt4i8lx5t" path="res://Scripts/Weapons/Helpers/firearm_grip_pose.gd" id="1_pose"]\n\n'
        '[resource]\n'
        'script = ExtResource("1_pose")\n'
        'rotations = Array[Quaternion]([\n'
        + ",\n".join("  " + s for s in q_strs)
        + "\n])\n"
    )
    out_path.write_text(text, encoding="utf-8")


def parse_existing_usp_animations() -> dict[str, str]:
    txt = USP_TSCN.read_text(encoding="utf-8")
    out: dict[str, str] = {}
    for sec in txt.split("\n["):
        if not sec.startswith('sub_resource type="Animation"'):
            continue
        id_m = re.search(r'id="([^"]+)"', sec)
        rn_m = re.search(r'resource_name = "([^"]+)"', sec)
        name = rn_m.group(1) if rn_m else ("RESET" if id_m and id_m.group(1) == "Animation_cucat" else "")
        if name in ("equip", "unequip"):
            out[name] = "[" + sec.strip()
    return out


def sample_segment(reader: USPClipReader, cname: str, fps: float = 60.0) -> list[tuple[float, str, float]]:
    ev = reader.evaluator(cname)
    n = max(1, round(ev.duration * fps))
    return [(ev.duration * i / n, cname, ev.start + ev.duration * i / n) for i in range(n + 1)]


def build_segments(reader: USPClipReader, seg_specs: list[str], drop_duplicate_boundary: bool = True) -> tuple[float, list[tuple[float, str, float]], list[tuple[str, float, float]]]:
    timeline: list[tuple[float, str, float]] = []
    spans: list[tuple[str, float, float]] = []
    cursor = 0.0
    for idx, cname in enumerate(seg_specs):
        ev = reader.evaluator(cname)
        samples = sample_segment(reader, cname)
        spans.append((cname, cursor, ev.duration))
        for si, (dt, cn, ct) in enumerate(samples):
            if idx > 0 and drop_duplicate_boundary and si == 0:
                continue
            timeline.append((cursor + dt, cn, ct))
        cursor += ev.duration
    return cursor, timeline, spans


def enforce_continuous_quats(quats: list[np.ndarray]) -> list[np.ndarray]:
    out = [quats[0]]
    for q in quats[1:]:
        out.append(-q if float(np.dot(out[-1], q)) < 0.0 else q)
    return out


def format_vec3_track(path: str, times: list[float], vecs: list[np.ndarray], interp: int = 1) -> str:
    parts = []
    for t, v in zip(times, vecs):
        parts.append(f"{fmt_f(t)}, 1, {fmt_f(v[0])}, {fmt_f(v[1])}, {fmt_f(v[2])}")
    return (
        'type = "position_3d"\n'
        f'path = NodePath("{path}")\n'
        f"interp = {interp}\n"
        f'keys = PackedFloat32Array({", ".join(parts)})'
    )


def format_quat_track(path: str, times: list[float], quats: list[np.ndarray], interp: int = 1) -> str:
    quats = enforce_continuous_quats(quats)
    parts = []
    for t, q in zip(times, quats):
        parts.append(f"{fmt_f(t)}, 1, {fmt_f(q[0])}, {fmt_f(q[1])}, {fmt_f(q[2])}, {fmt_f(q[3])}")
    return (
        'type = "rotation_3d"\n'
        f'path = NodePath("{path}")\n'
        f"interp = {interp}\n"
        f'keys = PackedFloat32Array({", ".join(parts)})'
    )


def format_value_track(path: str, times: list[float], values: list[object], update: int = 1, interp: int = 1) -> str:
    t_str = ", ".join(fmt_f(t) for t in times)
    tr_str = ", ".join("1" for _ in times)
    def fmt_val(val: object) -> str:
        if isinstance(val, bool):
            return "true" if val else "false"
        if isinstance(val, (int, float)):
            return fmt_f(float(val))
        if isinstance(val, tuple) and len(val) == 3:
            return f"Vector3({fmt_f(val[0])}, {fmt_f(val[1])}, {fmt_f(val[2])})"
        return str(val)
    v_str = ", ".join(fmt_val(v) for v in values)
    return (
        'type = "value"\n'
        'imported = false\n'
        'enabled = true\n'
        f'path = NodePath("{path}")\n'
        f"interp = {interp}\n"
        'loop_wrap = true\n'
        'keys = {\n'
        f'"times": PackedFloat32Array({t_str}),\n'
        f'"transitions": PackedFloat32Array({tr_str}),\n'
        f'"update": {update},\n'
        f'"values": [{v_str}]\n'
        "}"
    )


def format_method_track(path: str, events: list[tuple[float, str, list[str]]]) -> str:
    t_str = ", ".join(fmt_f(t) for t, _, _ in events)
    tr_str = ", ".join("1" for _ in events)
    vals = []
    for _, meth, args in events:
        arg_str = ", ".join(f'"{a}"' for a in args)
        vals.append(f'{{"method": &"{meth}", "args": [{arg_str}]}}')
    return (
        'type = "method"\n'
        'imported = false\n'
        'enabled = true\n'
        f'path = NodePath("{path}")\n'
        'interp = 1\n'
        'loop_wrap = true\n'
        'keys = {\n'
        '"times": PackedFloat32Array(' + t_str + "),\n"
        '"transitions": PackedFloat32Array(' + tr_str + "),\n"
        '"values": [' + ", ".join(vals) + "]\n"
        "}"
    )


def main() -> None:
    manifest = json.loads((REF_DIR / "manifest.json").read_text(encoding="utf-8"))
    extract_audio_clips(manifest)

    reader = USPClipReader(USP_BUNDLE, REF_DIR / "skeleton_rest_matrices.json")
    events_rows = list(csv.DictReader(open(REF_DIR / "event_timeline.csv", encoding="utf-8-sig")))
    events_by_state: dict[str, list[tuple[float, str, str]]] = {}
    for r in events_rows:
        events_by_state.setdefault(r["state"], []).append(
            (float(r["normalized_time"]), r["function"], r["sound_parameter"])
        )

    # Idle reference (usp_idle_armed at t=0)
    idle_pose = reader.eval_pose("usp_idle_armed", 0.0)
    wp0, wq0 = idle_pose["get_world"]("Weapon_root/Weapon_root_anim/weapon")
    Rw0 = q_to_mat(wq0)

    # USP.tscn mesh rest transforms
    RIG_SLIDE_REST = np.array([0.021, 0.469, 0.0], dtype=np.float64)
    RIG_BARREL_REST = np.array([-0.062426552, 0.49709177, 0.0], dtype=np.float64)
    BODY_CATCH_REST = np.array([0.075543135, 0.28364673, 0.0], dtype=np.float64)
    RIG_HAMMER_REST = np.array([-0.76399094, 0.29698247, 0.0], dtype=np.float64)
    TRIGGER_REST = np.array([-0.02381804, 0.23790002, 0.0], dtype=np.float64)
    MAG_REST_POS = np.array([-0.514894, -0.160929, 0.0], dtype=np.float64)
    MAG_REST_ANG = -16.9838 * math.pi / 180.0
    MAG_REST_Q = np.array([0.0, 0.0, math.sin(MAG_REST_ANG * 0.5), math.cos(MAG_REST_ANG * 0.5)], dtype=np.float64)
    MAG_REST_R = q_to_mat(MAG_REST_Q)
    HAMMER_ARMED_Z = 0.8
    HAMMER_ARMED_Q = np.array([0.0, 0.0, math.sin(HAMMER_ARMED_Z * 0.5), math.cos(HAMMER_ARMED_Z * 0.5)], dtype=np.float64)

    # EFT rest local poses of weapon internal parts (t=0 of usp_idle_armed)
    def wp_part_rest(part: str) -> tuple[np.ndarray, np.ndarray]:
        return idle_pose["get_local"](f"Weapon_root/Weapon_root_anim/weapon/{part}")

    rest_slide_p, rest_slide_q = wp_part_rest("mod_reciever")
    rest_barrel_p, rest_barrel_q = wp_part_rest("mod_barrel")
    rest_catch_p, rest_catch_q = wp_part_rest("mod_catch")
    rest_hammer_p, rest_hammer_q = wp_part_rest("mod_hammer")
    rest_trigger_p, rest_trigger_q = wp_part_rest("mod_trigger")
    rest_mag_p, rest_mag_q = wp_part_rest("mod_magazine")

    # Coordinate frame transforms: FirstPersonArms in USP local space
    # Camera->USP: v_usp = [ -v_cam[2], v_cam[1], v_cam[0] ] * inv_s
    # FPA->Camera: v_cam = B_CAM_FROM_FPA @ v_fpa = [-v_fpa[0], v_fpa[1], -v_fpa[2]]
    # Therefore FPA->USP basis = [[0, 0, inv_s], [0, inv_s, 0], [-inv_s, 0, 0]] (columns)
    R_CAM_FROM_USP = np.array([[0.0, 0.0, 1.0], [0.0, 1.0, 0.0], [-1.0, 0.0, 0.0]], dtype=np.float64)
    B_USP_FROM_FPA = (R_CAM_FROM_USP.T @ B_CAM_FROM_FPA) * INV_SCALE
    B_USP_FROM_FPA_UNIT = R_CAM_FROM_USP.T @ B_CAM_FROM_FPA

    def eft_wp_to_usp_local(p_wp: np.ndarray) -> np.ndarray:
        return (C_WP @ p_wp) * INV_SCALE + USP_AVG_OFFSET

    def eft_wp_to_cam(p_wp: np.ndarray) -> np.ndarray:
        return USP_ROOT_POS_CAM + (R_CAM_FROM_USP @ eft_wp_to_usp_local(p_wp)) * USP_SCALE

    # EFT world root_world -> Camera -> FirstPersonArms!
    # At idle_armed t=0, EFT root_world -> weapon space is p_wp = Rw0^T @ (p_rw - wp0) -> Camera:
    # Actually at idle0, RCollarbone & LCollarbone implied fpa_origin_cam = [-0.002418, -1.492691, 0.296792]
    # Let's compute fpa_origin_cam directly from LCollarbone calibration so Collarbone maps 1:1!
    col_l_rw0, _ = idle_pose["get_world"]("Base HumanLCollarbone")
    col_l_wp0 = Rw0.T @ (col_l_rw0 - wp0)
    col_l_cam = eft_wp_to_cam(col_l_wp0)
    col_l_fpa = P_ROOT @ col_l_rw0
    fpa_origin_cam = col_l_cam - (B_CAM_FROM_FPA @ col_l_fpa)
    fpa_origin_usp = R_CAM_FROM_USP.T @ ((fpa_origin_cam - USP_ROOT_POS_CAM) * INV_SCALE)

    def rw_to_fpa(p_rw: np.ndarray, q_rw: np.ndarray) -> tuple[np.ndarray, np.ndarray]:
        p_fpa = P_ROOT @ p_rw
        R_fpa = P_ROOT @ q_to_mat(q_rw) @ C_BIPED.T
        return p_fpa, R_fpa

    def rw_to_usp(p_rw: np.ndarray, q_rw: np.ndarray) -> tuple[np.ndarray, np.ndarray]:
        p_fpa, R_fpa = rw_to_fpa(p_rw, q_rw)
        p_usp = fpa_origin_usp + B_USP_FROM_FPA @ p_fpa
        R_usp = B_USP_FROM_FPA_UNIT @ R_fpa
        return p_usp, R_usp

    # Rest hand / elbow transforms at idle0
    rp0_rw, rq0_rw = idle_pose["get_world"](EFT_BONE_PATHS["Base HumanRPalm"])
    lp0_rw, lq0_rw = idle_pose["get_world"](EFT_BONE_PATHS["Base HumanLPalm"])
    br0_rw, _ = idle_pose["get_world"]("Weapon_root/Weapon_root_anim/weapon/Bend_Goal_Right")
    bl0_rw, _ = idle_pose["get_world"]("Weapon_root/Weapon_root_anim/weapon/Bend_Goal_Left")

    rp0_usp, R_rp0_usp = rw_to_usp(rp0_rw, rq0_rw)
    lp0_usp, R_lp0_usp = rw_to_usp(lp0_rw, lq0_rw)
    rp0_fpa, R_rp0_fpa = rw_to_fpa(rp0_rw, rq0_rw)
    lp0_fpa, R_lp0_fpa = rw_to_fpa(lp0_rw, lq0_rw)
    br0_fpa = P_ROOT @ br0_rw
    bl0_fpa = P_ROOT @ bl0_rw

    # Mag grasp interaction target (middle of usp_mag_in where left hand grasps magazine cleanly)
    mag_in_ev = reader.evaluator("usp_mag_in")
    mag_mid_pose = reader.eval_pose("usp_mag_in", mag_in_ev.start + mag_in_ev.duration * 0.45)
    lp_mag_rw, lq_mag_rw = mag_mid_pose["get_world"](EFT_BONE_PATHS["Base HumanLPalm"])
    lp_mag_fpa, _ = rw_to_fpa(lp_mag_rw, lq_mag_rw)
    # Transform LeftInteractionTarget into weapon-attached coordinates? LeftInteractionTarget sits under FirstPersonArms;
    # at mag_in ~0.45, left palm sits right at magazine insertion path!
    # Also sample catch pose for locked-back override in reload_empty / reload_no_mag_catch / slide_release
    catch_pose = reader.eval_pose("usp_on_catch", 0.05)

    # Export FirearmGripPoses
    GRIP_DIR.mkdir(parents=True, exist_ok=True)
    idle_vals = reader.evaluator("usp_idle_armed").eval_at(0.0)

    def extract_grip_quats(eval_pose_fn, bones_list: list[str]) -> list[np.ndarray]:
        out = []
        for b in bones_list:
            _, lq = eval_pose_fn(EFT_BONE_PATHS[b])
            out.append(bone_q(lq))
        return out

    write_grip_pose(GRIP_DIR / "usp_right_grip.tres", extract_grip_quats(idle_pose["get_local"], RIGHT_HAND_POSE_BONES))
    write_grip_pose(GRIP_DIR / "usp_left_support.tres", extract_grip_quats(idle_pose["get_local"], LEFT_HAND_POSE_BONES))
    write_grip_pose(GRIP_DIR / "usp_left_magazine.tres", extract_grip_quats(mag_mid_pose["get_local"], LEFT_HAND_POSE_BONES))
    print(f"Wrote 3 USP grip pose resources under {GRIP_DIR}")

    # Animation specifications
    # Tuple: (anim_name, segment_list, apply_weapon_motion, bolt_locked_until_catch_release, mag_initially_hidden, use_patrol_finger_only, is_catch_pose)
    # Catch release occurs in usp_reload_catch_end at t_norm = 0.187 (OffBoltCatch) -> Slide closes through 0.34
    STATE_CLIP_TO_EVENT_NAME = {
        "usp_reload_start": "Hands.RELOAD START",
        "usp_mag_out": "Hands.RELOAD OUT",
        "usp_mag_in": "Hands.RELOAD IN",
        "usp_reload_end": "Hands.RELOAD END",
        "usp_reload_catch_end": "Hands.RELOAD CATCH END",
        "usp_reload_arm_0": "Hands.RELOAD CHARGE END",
        "usp_hands_out": "Hands.HANDS OUT",
        "usp_fire_dry": "Hands.DRY FIRE",
        "usp_fire_dry_disarmed": "Hands.DRY FIRE DISARMED",
        "usp_fire_dry_jammed": "Hands.DRY FIRE CATCH",
    }

    ANIM_SPECS = [
        ("ready", ["usp_idle_armed"], False, False, False, False, False),
        ("idle_disarmed", ["usp_idle_disarmed"], False, False, False, False, False),
        ("catch_idle_on", ["usp_on_catch"], False, True, False, False, True),
        ("fire_pose", ["usp_fire"], False, False, False, False, False),
        ("dry_fire", ["usp_fire_dry"], False, False, False, False, False),
        ("dry_fire_disarmed", ["usp_fire_dry_disarmed"], False, False, False, False, False),
        ("dry_fire_catch", ["usp_fire_dry_jammed"], False, True, False, False, True),
        ("reload", ["usp_reload_start", "usp_mag_out", "usp_mag_in", "usp_reload_end"], True, False, False, False, False),
        ("reload_empty", ["usp_reload_start", "usp_mag_out", "usp_mag_in", "usp_reload_catch_end"], True, True, False, False, False),
        ("reload_charge", ["usp_reload_start", "usp_mag_out", "usp_mag_in", "usp_reload_arm_0"], True, False, False, False, False),
        ("reload_no_mag", ["usp_hands_out", "usp_mag_in", "usp_reload_arm_0"], True, False, True, False, False),
        ("reload_no_mag_catch", ["usp_hands_out", "usp_mag_in", "usp_reload_catch_end"], True, True, True, False, False),
        ("reload_no_mag_tactical", ["usp_hands_out", "usp_mag_in", "usp_reload_end"], True, False, True, False, False),
        ("slide_release", ["usp_reload_start", "usp_reload_catch_end"], True, True, False, False, False),
        ("chamber", ["usp_reload_start", "usp_reload_arm_0"], True, False, False, False, False),
        ("patrol_finger", ["usp_patrol"], False, False, False, True, False),
    ]

    ANIM_LIST_TRACKS = []
    # Check IK distance invariants across all sampled animations!
    max_arm_dist_r = 0.0
    max_arm_dist_l = 0.0

    # Build catch slide/barrel/catch snapshot once
    cs_p, _ = catch_pose["get_local"]("Weapon_root/Weapon_root_anim/weapon/mod_reciever")
    cb_p, cb_q = catch_pose["get_local"]("Weapon_root/Weapon_root_anim/weapon/mod_barrel")
    cc_p, cc_q = catch_pose["get_local"]("Weapon_root/Weapon_root_anim/weapon/mod_catch")
    LOCKED_SLIDE_POS = RIG_SLIDE_REST + (C_WP @ (cs_p - rest_slide_p)) * INV_SCALE
    LOCKED_BARREL_POS = RIG_BARREL_REST + (C_WP @ (cb_p - rest_barrel_p)) * INV_SCALE
    LOCKED_BARREL_Q = mat_to_q(C_WP @ (q_to_mat(cb_q) @ q_to_mat(rest_barrel_q).T) @ C_WP.T)
    LOCKED_CATCH_Q = mat_to_q(C_WP @ (q_to_mat(cc_q) @ q_to_mat(rest_catch_q).T) @ C_WP.T)

    # Pre-verify clip stitch gaps where segments join
    for anim_name, segs, apply_w_motion, locked_start, mag_hidden, patrol_only, is_catch in ANIM_SPECS:
        if len(segs) > 1:
            for i in range(len(segs) - 1):
                ea = reader.evaluator(segs[i])
                eb = reader.evaluator(segs[i + 1])
                pa = reader.eval_pose(segs[i], ea.stop)
                pb = reader.eval_pose(segs[i + 1], eb.start)
                wa_p, wa_q = pa["get_world"]("Weapon_root/Weapon_root_anim/weapon")
                wb_p, wb_q = pb["get_world"]("Weapon_root/Weapon_root_anim/weapon")
                gap_mm = float(np.linalg.norm(wa_p - wb_p)) * 1000.0
                gap_deg = 2.0 * math.degrees(math.acos(min(1.0, abs(float(np.dot(wa_q, wb_q))))))
                assert gap_mm < 5.0 and gap_deg < 3.0, (
                    f"{anim_name} stitch {segs[i]}->{segs[i+1]} gap too large: {gap_mm:.2f}mm, {gap_deg:.2f}deg"
                )

    def build_pose_tracks(anim_name: str, segs: list[str], apply_w_motion: bool, locked_start: bool, mag_hidden: bool, patrol_only: bool, is_catch: bool) -> str:
        nonlocal max_arm_dist_r, max_arm_dist_l
        if anim_name in ("ready", "idle_disarmed", "catch_idle_on", "patrol_finger"):
            duration = 0.05
            seg_t = 0.0 if anim_name != "catch_idle_on" else 0.05
            timeline = [(0.0, segs[0], seg_t), (duration, segs[0], seg_t)]
            spans = [(segs[0], 0.0, duration)]
        else:
            duration, timeline, spans = build_segments(reader, segs)

        # Compute catch release absolute time if locked_start
        catch_release_t = None
        if locked_start and "usp_reload_catch_end" in segs:
            for sname, s_start, s_dur in spans:
                if sname == "usp_reload_catch_end":
                    catch_release_t = s_start + s_dur * 0.187
                    break

        times = [t for t, _, _ in timeline]
        # Track buffers
        body_pos, body_rot = [], []
        rig_pos, rig_rot = [], []
        trig_pos, trig_rot = [], []
        slide_pos = []
        barrel_pos, barrel_rot = [], []
        catch_rot = []
        hammer_rot = []
        mag_pos, mag_rot = [], []
        clip_m_pos, clip_m_rot = [], []
        rel_m_pos, rel_m_rot = [], []
        rel_elb_pos, lft_elb_pos = [], []
        lcol_pos, lcol_rot = [], []
        rcol_pos, rcol_rot = [], []
        lfa2_rot, lfa3_rot, rfa2_rot, rfa3_rot = [], [], [], []
        finger_tracks: dict[str, list[np.ndarray]] = {b: [] for b in LEFT_FINGER_BONES + RIGHT_FINGER_BONES}
        left_poser_weights = []
        patrol_finger_only_quats: dict[str, list[np.ndarray]] = {b: [] for b in ["Base HumanRDigit21", "Base HumanRDigit22", "Base HumanRDigit23"]}

        # Find window in reload_charge / reload_no_mag / chamber where left hand racks slide -> set LeftHandPoser.grip_weight = 0.0
        arm0_span = None
        for sname, s_start, s_dur in spans:
            if sname == "usp_reload_arm_0":
                arm0_span = (s_start, s_start + s_dur)
                break

        for t_abs, cname, ctime in timeline:
            pose = reader.eval_pose(cname, ctime)
            get_w = pose["get_world"]
            get_l = pose["get_local"]

            wp, wq = get_w("Weapon_root/Weapon_root_anim/weapon")
            Rw = q_to_mat(wq)
            # Delta weapon matrix in EFT weapon space -> USP local space
            if apply_w_motion:
                # Transform USP local origin: usp0_eft_wp -> move point by M_w(t) @ inv(M_w0)
                # Notice p_fpa = P_ROOT @ p_rw; p_usp = fpa_origin_usp + B_USP_FROM_FPA @ (P_ROOT @ p_rw)
                # Rigid delta D_usp maps usp_idle points P_u to P'_u = R_d @ P_u + t_d
                # Using wp0, Rw0 -> wp, Rw:
                # In world (FPA/USP) coordinates: M_usp_from_eft_rw(p_rw) = fpa_origin_usp + B_USP_FROM_FPA @ P_ROOT @ p_rw
                # Let linear part L = B_USP_FROM_FPA_UNIT @ P_ROOT @ (Rw @ Rw0^T) @ P_ROOT @ B_USP_FROM_FPA_UNIT^T
                # Wait: check determinant of B_USP_FROM_FPA_UNIT @ P_ROOT! det(B_USP_FROM_FPA_UNIT) = +1, det(P_ROOT) = -1 -> det = -1, so L = M @ R_delta @ M^T preserves det = +1!
                M_usp_from_rw = B_USP_FROM_FPA_UNIT @ P_ROOT
                L_d = M_usp_from_rw @ (Rw @ Rw0.T) @ M_usp_from_rw.T
                # Origin transform of USP root (0,0,0 in USP local space):
                # Point USP(0,0,0) in FPA = -B_USP_FROM_FPA_INV @ fpa_origin_usp -> in rw: wp_of_usp_origin
                usp_orig_rw0 = P_ROOT @ (np.linalg.inv(B_USP_FROM_FPA) @ (-fpa_origin_usp))
                usp_orig_rw_t = wp + Rw @ (Rw0.T @ (usp_orig_rw0 - wp0))
                t_d_usp = fpa_origin_usp + B_USP_FROM_FPA @ (P_ROOT @ usp_orig_rw_t)
                q_d = mat_to_q(L_d)
            else:
                L_d = np.eye(3)
                t_d_usp = np.zeros(3)
                q_d = np.array([0.0, 0.0, 0.0, 1.0])

            body_pos.append(t_d_usp)
            body_rot.append(q_d)
            rig_pos.append(t_d_usp)
            rig_rot.append(q_d)

            # Weapon internal parts
            sp, _ = get_l("Weapon_root/Weapon_root_anim/weapon/mod_reciever")
            bp, bq = get_l("Weapon_root/Weapon_root_anim/weapon/mod_barrel")
            cp, cq = get_l("Weapon_root/Weapon_root_anim/weapon/mod_catch")
            hp, hq = get_l("Weapon_root/Weapon_root_anim/weapon/mod_hammer")
            tp, tq = get_l("Weapon_root/Weapon_root_anim/weapon/mod_trigger")
            mp, mq = get_l("Weapon_root/Weapon_root_anim/weapon/mod_magazine")

            if is_catch or (catch_release_t is not None and t_abs < catch_release_t):
                slide_pos.append(LOCKED_SLIDE_POS)
                barrel_pos.append(LOCKED_BARREL_POS)
                barrel_rot.append(LOCKED_BARREL_Q)
                catch_rot.append(LOCKED_CATCH_Q)
            else:
                slide_pos.append(RIG_SLIDE_REST + (C_WP @ (sp - rest_slide_p)) * INV_SCALE)
                barrel_pos.append(RIG_BARREL_REST + (C_WP @ (bp - rest_barrel_p)) * INV_SCALE)
                dR_bar = C_WP @ (q_to_mat(bq) @ q_to_mat(rest_barrel_q).T) @ C_WP.T
                barrel_rot.append(mat_to_q(dR_bar))
                dR_cat = C_WP @ (q_to_mat(cq) @ q_to_mat(rest_catch_q).T) @ C_WP.T
                catch_rot.append(mat_to_q(dR_cat))

            # Hammer: map EFT 0..-60 deg Z into USP [0.8 .. 0.0] rad Z (unless armed pose)
            dR_ham = C_WP @ (q_to_mat(hq) @ q_to_mat(rest_hammer_q).T) @ C_WP.T
            ham_ang = math.atan2(dR_ham[1, 0], dR_ham[0, 0])  # ~0 when armed, ~-1.0472 (-60deg) when disarmed
            frac_disarmed = min(1.0, max(0.0, -ham_ang / (math.pi / 3.0)))
            hz = HAMMER_ARMED_Z * (1.0 - frac_disarmed)
            hammer_rot.append(np.array([0.0, 0.0, math.sin(hz * 0.5), math.cos(hz * 0.5)]))

            # Trigger: rigid body motion D_usp + local trigger pull
            dR_trg = C_WP @ (q_to_mat(tq) @ q_to_mat(rest_trigger_q).T) @ C_WP.T
            trig_pos.append(t_d_usp + L_d @ TRIGGER_REST)
            trig_rot.append(mat_to_q(L_d @ dR_trg))

            # Magazine
            mag_pos.append(MAG_REST_POS + (C_WP @ (mp - rest_mag_p)) * INV_SCALE)
            dR_mag = C_WP @ (q_to_mat(mq) @ q_to_mat(rest_mag_q).T) @ C_WP.T
            mag_rot.append(mat_to_q(dR_mag @ MAG_REST_R))

            # Hands & Elbows (FirstPersonArms-based)
            rp_rw, rq_rw = get_w(EFT_BONE_PATHS["Base HumanRPalm"])
            lp_rw, lq_rw = get_w(EFT_BONE_PATHS["Base HumanLPalm"])
            br_rw, _ = get_w("Weapon_root/Weapon_root_anim/weapon/Bend_Goal_Right")
            bl_rw, _ = get_w("Weapon_root/Weapon_root_anim/weapon/Bend_Goal_Left")

            # Check arm reach against Collarbone->Upperarm
            ru_rw, _ = get_w(EFT_BONE_PATHS["Base HumanRUpperarm"])
            lu_rw, _ = get_w(EFT_BONE_PATHS["Base HumanLUpperarm"])
            max_arm_dist_r = max(max_arm_dist_r, float(np.linalg.norm(rp_rw - ru_rw)))
            max_arm_dist_l = max(max_arm_dist_l, float(np.linalg.norm(lp_rw - lu_rw)))

            rp_usp, R_rp_usp = rw_to_usp(rp_rw, rq_rw)
            lp_usp, R_lp_usp = rw_to_usp(lp_rw, lq_rw)
            # ClipMotion & ReloadMotion local transforms under RightHandGrip / LeftHandGrip (resting at rp0_usp/lp0_usp)
            clip_m_pos.append(R_rp0_usp.T @ (rp_usp - rp0_usp))
            clip_m_rot.append(mat_to_q(R_rp0_usp.T @ R_rp_usp))
            rel_m_pos.append(R_lp0_usp.T @ (lp_usp - lp0_usp))
            rel_m_rot.append(mat_to_q(R_lp0_usp.T @ R_lp_usp))

            rel_elb_pos.append((P_ROOT @ br_rw) - br0_fpa)
            lft_elb_pos.append((P_ROOT @ bl_rw) - bl0_fpa)

            # Collarbones (position & rotation in Skeleton3D)
            lc_rw, lc_q_rw = get_w("Base HumanLCollarbone")
            rc_rw, rc_q_rw = get_w("Base HumanRCollarbone")
            lcol_pos.append(P_ROOT @ lc_rw)
            lcol_rot.append(mat_to_q(P_ROOT @ q_to_mat(lc_q_rw) @ C_BIPED.T))
            rcol_pos.append(P_ROOT @ rc_rw)
            rcol_rot.append(mat_to_q(P_ROOT @ q_to_mat(rc_q_rw) @ C_BIPED.T))

            # Forearm2/3 fallback
            lfa2_rot.append(bone_q(get_l(EFT_BONE_PATHS["Base HumanLForearm2"])[1]))
            lfa3_rot.append(bone_q(get_l(EFT_BONE_PATHS["Base HumanLForearm3"])[1]))
            rfa2_rot.append(bone_q(get_l(EFT_BONE_PATHS["Base HumanRForearm2"])[1]))
            rfa3_rot.append(bone_q(get_l(EFT_BONE_PATHS["Base HumanRForearm3"])[1]))

            # Fingers
            for fb in LEFT_FINGER_BONES + RIGHT_FINGER_BONES:
                finger_tracks[fb].append(bone_q(get_l(EFT_BONE_PATHS[fb])[1]))
            for fb in patrol_finger_only_quats:
                patrol_finger_only_quats[fb].append(bone_q(get_l(EFT_BONE_PATHS[fb])[1]))

            # LeftHandPoser weight: lower to 0 when racking slide in usp_reload_arm_0 so clip fingers pinch slide cleanly
            if arm0_span is not None and arm0_span[0] <= t_abs <= arm0_span[1]:
                u = (t_abs - arm0_span[0]) / max(1e-5, arm0_span[1] - arm0_span[0])
                w = 0.0 if 0.12 <= u <= 0.65 else 1.0
                left_poser_weights.append(w)
            else:
                left_poser_weights.append(1.0)

        # Patrol finger only outputs minimal index-finger discipline tracks
        if patrol_only:
            t_blocks = [
                format_quat_track(f"FirstPersonArms/Model/FirstPersonArms/Skeleton3D:{b}", times, patrol_finger_only_quats[b])
                for b in patrol_finger_only_quats
            ]
            out_lines = [
                f'resource_name = "{anim_name}"',
                f"length = {fmt_f(duration)}",
                f"metadata/source_phases = {json.dumps(segs)}",
                "metadata/gameplay_events = []",
            ]
            for idx, tb in enumerate(t_blocks):
                out_lines.append(tb.replace("\n", f"\ntracks/{idx}/").replace("type =", f"tracks/{idx}/type ="))
            return _assemble_anim_block(anim_name, duration, segs, [], t_blocks)

        track_defs: list[str] = [
            format_vec3_track("Body", times, body_pos),
            format_quat_track("Body", times, body_rot),
            format_vec3_track("Rig", times, rig_pos),
            format_quat_track("Rig", times, rig_rot),
            format_vec3_track("trigger", times, trig_pos),
            format_quat_track("trigger", times, trig_rot),
            format_vec3_track("Rig/Slide", times, slide_pos),
            format_vec3_track("Rig/Barrel", times, barrel_pos),
            format_quat_track("Rig/Barrel", times, barrel_rot),
            format_quat_track("Body/SlideCatch", times, catch_rot),
            format_quat_track("Rig/Hammer", times, hammer_rot),
            format_vec3_track("Rig/Magazine", times, mag_pos),
            format_quat_track("Rig/Magazine", times, mag_rot),
            format_vec3_track("Rig/EmptyMagazine", times, mag_pos),
            format_quat_track("Rig/EmptyMagazine", times, mag_rot),
            format_vec3_track("Hands/RightHandGrip/ClipMotion", times, clip_m_pos),
            format_quat_track("Hands/RightHandGrip/ClipMotion", times, clip_m_rot),
            format_vec3_track("Hands/LeftHandGrip/ReloadMotion", times, rel_m_pos),
            format_quat_track("Hands/LeftHandGrip/ReloadMotion", times, rel_m_rot),
            format_vec3_track("FirstPersonArms/RightElbowMotion", times, rel_elb_pos),
            format_vec3_track("FirstPersonArms/LeftElbowMotion", times, lft_elb_pos),
            format_vec3_track("FirstPersonArms/Model/FirstPersonArms/Skeleton3D:Base HumanLCollarbone", times, lcol_pos),
            format_quat_track("FirstPersonArms/Model/FirstPersonArms/Skeleton3D:Base HumanLCollarbone", times, lcol_rot),
            format_vec3_track("FirstPersonArms/Model/FirstPersonArms/Skeleton3D:Base HumanRCollarbone", times, rcol_pos),
            format_quat_track("FirstPersonArms/Model/FirstPersonArms/Skeleton3D:Base HumanRCollarbone", times, rcol_rot),
            format_quat_track("FirstPersonArms/Model/FirstPersonArms/Skeleton3D:Base HumanLForearm2", times, lfa2_rot),
            format_quat_track("FirstPersonArms/Model/FirstPersonArms/Skeleton3D:Base HumanLForearm3", times, lfa3_rot),
            format_quat_track("FirstPersonArms/Model/FirstPersonArms/Skeleton3D:Base HumanRForearm2", times, rfa2_rot),
            format_quat_track("FirstPersonArms/Model/FirstPersonArms/Skeleton3D:Base HumanRForearm3", times, rfa3_rot),
        ]
        for fb in LEFT_FINGER_BONES + RIGHT_FINGER_BONES:
            track_defs.append(format_quat_track(f"FirstPersonArms/Model/FirstPersonArms/Skeleton3D:{fb}", times, finger_tracks[fb]))

        if arm0_span is not None:
            track_defs.append(format_value_track("FirstPersonArms/Model/FirstPersonArms/Skeleton3D/LeftHandPoser:grip_weight", times, left_poser_weights, update=1))
        if mag_hidden:
            track_defs.append(format_value_track("Rig/Magazine:visible", [0.0], [False], update=1))

        # Collect EFT events -> separate metadata gameplay_events (no duplicate on_anim_* method calls!)
        # from method track cues (play_reload_foley, hide_reload_magazine, show_reload_magazine, release_reload_bolt).
        method_events: list[tuple[float, str, list[str]]] = []
        gameplay_meta: list[dict] = []
        seen_method_ts: set[tuple[int, str, tuple[str, ...]]] = set()
        for seg_name, s_start, s_dur in spans:
            st_name = STATE_CLIP_TO_EVENT_NAME.get(seg_name)
            if not st_name:
                continue
            for n_time, func, snd in events_by_state.get(st_name, []):
                t_ev = min(duration, max(0.0, s_start + n_time * s_dur))
                if func == "Sound" and snd in FOLEY_CUE_ALIASES:
                    cue_key = FOLEY_CUE_ALIASES[snd][0]
                    sig = (round(t_ev * 1000), "play_reload_foley", (cue_key,))
                    if sig not in seen_method_ts:
                        seen_method_ts.add(sig)
                        method_events.append((t_ev, "play_reload_foley", [cue_key]))
                elif func == "MagHide":
                    method_events.append((t_ev, "hide_reload_magazine", []))
                    gameplay_meta.append({"time": t_ev, "method": "hide_reload_magazine"})
                elif func == "MagShow":
                    method_events.append((t_ev, "show_reload_magazine", []))
                    gameplay_meta.append({"time": t_ev, "method": "show_reload_magazine"})
                elif func == "OffBoltCatch":
                    method_events.append((t_ev, "release_reload_bolt", []))
                    gameplay_meta.append({"time": t_ev, "method": "release_reload_bolt"})
                elif func == "MagOut":
                    gameplay_meta.append({"time": t_ev, "method": "on_anim_mag_out"})
                elif func == "MagIn":
                    gameplay_meta.append({"time": t_ev, "method": "on_anim_mag_in"})
                elif func == "AddAmmoInChamber":
                    gameplay_meta.append({"time": t_ev, "method": "on_anim_chamber_feed"})

        method_events.sort(key=lambda x: x[0])
        gameplay_meta.sort(key=lambda x: x["time"])
        if method_events:
            track_defs.append(format_method_track(".", method_events))

        return _assemble_anim_block(anim_name, duration, segs, gameplay_meta, track_defs)

    def _assemble_anim_block(anim_name: str, duration: float, segs: list[str], gameplay_meta: list[dict], track_defs: list[str]) -> str:
        lines = [
            f'[sub_resource type="Animation" id="Animation_{anim_name}"]',
            f'resource_name = "{anim_name}"',
            f"length = {fmt_f(duration)}",
        ]
        for idx, td in enumerate(track_defs):
            for l in td.splitlines():
                if l.startswith(("type =", "imported =", "enabled =", "path =", "interp =", "loop_wrap =", "keys =")):
                    lines.append(f"tracks/{idx}/{l}")
                else:
                    lines.append(l)
        lines.append(f"metadata/source_phases = {json.dumps(segs)}")
        lines.append("metadata/gameplay_events = [" + ", ".join(
            f'{{"time": {fmt_f(g["time"])}, "method": "{g["method"]}"}}' for g in gameplay_meta
        ) + "]")
        return "\n".join(lines)

    # Assemble RESET cleanly from idle0 rest values (no visible=false side effect!)
    reset_tracks = [
        format_value_track("Body:position", [0.0], [(0.0, 0.0, 0.0)], update=0),
        format_value_track("Body:rotation", [0.0], [(0.0, 0.0, 0.0)], update=0),
        format_value_track("Rig:position", [0.0], [(0.0, 0.0, 0.0)], update=0),
        format_value_track("Rig:rotation", [0.0], [(0.0, 0.0, 0.0)], update=0),
        format_value_track("trigger:position", [0.0], [tuple(TRIGGER_REST)], update=0),
        format_value_track("trigger:rotation", [0.0], [(0.0, 0.0, 0.0)], update=0),
        format_value_track("Rig/Slide:position", [0.0], [tuple(RIG_SLIDE_REST)], update=0),
        format_value_track("Rig/Barrel:position", [0.0], [tuple(RIG_BARREL_REST)], update=0),
        format_value_track("Rig/Barrel:rotation", [0.0], [(0.0, 0.0, 0.0)], update=0),
        format_value_track("Body/SlideCatch:rotation", [0.0], [(0.0, 0.0, 0.0)], update=0),
        format_value_track("Rig/Hammer:rotation", [0.0], [(0.0, 0.0, HAMMER_ARMED_Z)], update=0),
        format_value_track("Rig/Magazine:position", [0.0], [tuple(MAG_REST_POS)], update=0),
        format_value_track("Rig/Magazine:rotation", [0.0], [(0.0, 0.0, MAG_REST_ANG)], update=0),
        format_value_track("Rig/Magazine:visible", [0.0], [True], update=1),
        format_value_track("Rig/EmptyMagazine:position", [0.0], [tuple(MAG_REST_POS)], update=0),
        format_value_track("Rig/EmptyMagazine:rotation", [0.0], [(0.0, 0.0, MAG_REST_ANG)], update=0),
        format_value_track("Rig/EmptyMagazine:visible", [0.0], [False], update=1),
        format_vec3_track("Hands/RightHandGrip/ClipMotion", [0.0], [np.zeros(3)]),
        format_quat_track("Hands/RightHandGrip/ClipMotion", [0.0], [np.array([0.0, 0.0, 0.0, 1.0])]),
        format_vec3_track("Hands/LeftHandGrip/ReloadMotion", [0.0], [np.zeros(3)]),
        format_quat_track("Hands/LeftHandGrip/ReloadMotion", [0.0], [np.array([0.0, 0.0, 0.0, 1.0])]),
        format_vec3_track("FirstPersonArms/RightElbowMotion", [0.0], [np.zeros(3)]),
        format_vec3_track("FirstPersonArms/LeftElbowMotion", [0.0], [np.zeros(3)]),
        format_value_track("FirstPersonArms/Model/FirstPersonArms/Skeleton3D/LeftHandPoser:grip_weight", [0.0], [1.0], update=1),
    ]
    reset_block = _assemble_anim_block("RESET", 0.001, ["usp_idle_armed"], [], reset_tracks)

    anim_blocks = [("RESET", "Animation_RESET", reset_block)]
    existing = parse_existing_usp_animations()
    for legacy_name in ("equip", "unequip"):
        if legacy_name in existing:
            blk = re.sub(r'id="Animation_[^"]+"', f'id="Animation_{legacy_name}"', existing[legacy_name], count=1)
            anim_blocks.append((legacy_name, f"Animation_{legacy_name}", blk))

    for spec in ANIM_SPECS:
        blk = build_pose_tracks(*spec)
        anim_blocks.append((spec[0], f"Animation_{spec[0]}", blk))

    assert max_arm_dist_r < 0.545 and max_arm_dist_l < 0.545, (
        f"Arm IK over-extension detected: R={max_arm_dist_r:.4f}m, L={max_arm_dist_l:.4f}m"
    )
    print(f"Verified arm reach across all clips: max R={max_arm_dist_r:.4f}m, max L={max_arm_dist_l:.4f}m (< 0.545m)")

    data_lines = [f'&"{aname}": SubResource("{aid}")' for aname, aid, _ in anim_blocks]
    lib_text = (
        '[gd_resource type="AnimationLibrary" format=3]\n\n'
        + "\n\n".join(blk for _, _, blk in anim_blocks)
        + "\n\n[resource]\n_data = {\n"
        + ",\n".join(data_lines)
        + "\n}\n"
    )
    OUT_LIB.write_text(lib_text, encoding="utf-8")
    print(f"Wrote AnimationLibrary ({len(anim_blocks)} clips) to {OUT_LIB}")

    # Print exact transforms needed in USP.tscn
    # 1) FirstPersonArms under USP
    # 2) RightHandGrip & LeftHandGrip under USP/Hands (Hands scale=1, identity transform!)
    # 3) RightTarget & LeftTarget under FirstPersonArms
    # 4) RightElbow & LeftElbow under RightElbowMotion / LeftElbowMotion
    # 5) LeftInteractionTarget under FirstPersonArms
    print("\n=== EXACT USP.tscn NODE TRANSFORMS ===")
    print("FirstPersonArms:", fmt_t3d(B_USP_FROM_FPA, fpa_origin_usp))
    print("Hands/RightHandGrip:", fmt_t3d(R_rp0_usp, rp0_usp))
    print("Hands/LeftHandGrip:", fmt_t3d(R_lp0_usp, lp0_usp))
    print("FirstPersonArms/RightTarget:", fmt_t3d(R_rp0_fpa, rp0_fpa))
    print("FirstPersonArms/LeftTarget:", fmt_t3d(R_lp0_fpa, lp0_fpa))
    print("FirstPersonArms/RightElbowMotion/RightElbow:", fmt_t3d(np.eye(3), br0_fpa))
    print("FirstPersonArms/LeftElbowMotion/LeftElbow:", fmt_t3d(np.eye(3), bl0_fpa))
    print("FirstPersonArms/LeftInteractionTarget:", fmt_t3d(np.eye(3), lp_mag_fpa))
    # Print Collarbone initial pose in Skeleton3D so Scene rest matches
    lc_rw0, lc_q_rw0 = idle_pose["get_world"]("Base HumanLCollarbone")
    rc_rw0, rc_q_rw0 = idle_pose["get_world"]("Base HumanRCollarbone")
    q_lc0 = mat_to_q(P_ROOT @ q_to_mat(lc_q_rw0) @ C_BIPED.T)
    q_rc0 = mat_to_q(P_ROOT @ q_to_mat(rc_q_rw0) @ C_BIPED.T)
    print(f"Skeleton3D Base HumanLCollarbone q = Quaternion({fmt_f(q_lc0[0])}, {fmt_f(q_lc0[1])}, {fmt_f(q_lc0[2])}, {fmt_f(q_lc0[3])})")
    print(f"Skeleton3D Base HumanRCollarbone q = Quaternion({fmt_f(q_rc0[0])}, {fmt_f(q_rc0[1])}, {fmt_f(q_rc0[2])}, {fmt_f(q_rc0[3])})")


if __name__ == "__main__":
    main()
