"""Generate MP-153 core animations, FirstPersonArms grips, foley WAVs, and calibration.json.

Reads ONLY retained Phase A reference artifacts (output/eft-firearm/mp153-reference/
and output/eft-firearm/mp153-port/source_clips.json + grip_fit.json). Does NOT edit
scenes or project.godot. Safe and idempotent on repeat runs.
"""
from __future__ import annotations

import bisect
import csv
import importlib.util
import json
import math
import shutil
import sys
import wave
import zlib
from pathlib import Path

import numpy as np

sys.dont_write_bytecode = True

ROOT = Path(__file__).resolve().parents[1]
REF = ROOT.parent / "output" / "eft-firearm" / "mp153-reference"
PORT = ROOT.parent / "output" / "eft-firearm" / "mp153-port"
SFX_DIR = ROOT / "Assets" / "SFX" / "Firearm" / "MP153"
GRIPS_DIR = ROOT / "Assets" / "Weapons" / "FirstPersonArms" / "Grips"
ANIM_LIB_OUT = ROOT / "Assets" / "Weapons" / "FirstPersonArms" / "mp153_core_animations.tres"

# Reuse verified Unity Q=Qz*Qy*Qx curve evaluator from Phase A extractor
_spec = importlib.util.spec_from_file_location("mp153_math", REF / "extract_mp153_reference.py")
mathref = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(mathref)

SKEL = "FirstPersonArms/Model/FirstPersonArms/Skeleton3D"
WEAPON = "Weapon_root/Weapon_root_anim/weapon"
CAM_PATH = "Weapon_root/Camera_animated"

# MP-153 GLB parts are already 1:1 metric in WeaponBone space (+X right, +Y up, -Z forward)
SCALE = 1.0
C = np.array([[1.0, 0.0, 0.0], [0.0, 0.0, 1.0], [0.0, 1.0, 0.0]])
SX = np.diag([-1.0, 1.0, 1.0])
CB = np.array([[-1.0, 0.0, 0.0], [0.0, 0.0, 1.0], [0.0, -1.0, 0.0]])


def fmt(v: float) -> str:
    return "0" if abs(v) < 1e-9 else f"{v:.9g}"


def vec3_str(v) -> str:
    return "Vector3(" + ", ".join(fmt(float(x)) for x in v) + ")"


def trs_str(matrix) -> str:
    return "Transform3D(" + ", ".join(fmt(float(x)) for x in [*matrix[:3, :3].flat, *matrix[:3, 3]]) + ")"


def quat_from_mat3(r) -> np.ndarray:
    m = np.array(r, dtype=float)
    tr = float(np.trace(m))
    if tr > 0.0:
        s = math.sqrt(tr + 1.0) * 2.0
        q = [(m[2, 1] - m[1, 2]) / s, (m[0, 2] - m[2, 0]) / s, (m[1, 0] - m[0, 1]) / s, 0.25 * s]
    else:
        i = int(np.argmax(np.diag(m)))
        j = (i + 1) % 3
        k = (i + 2) % 3
        s = math.sqrt(max(0.0, 1.0 + m[i, i] - m[j, j] - m[k, k])) * 2.0
        q = [0.0, 0.0, 0.0, 0.0]
        q[i] = 0.25 * s
        q[j] = (m[j, i] + m[i, j]) / s
        q[k] = (m[k, i] + m[i, k]) / s
        q[3] = (m[k, j] - m[j, k]) / s
    arr = np.array(q, dtype=float)
    return arr / np.linalg.norm(arr)


def compose_mat4(p, q) -> np.ndarray:
    return np.array(mathref.compose_trs(p, q, (1.0, 1.0, 1.0)), dtype=float)


def mat3_from_quat(q) -> np.ndarray:
    return np.array(mathref.quat_to_mat3(*q), dtype=float)


def smooth(x: float) -> float:
    x = max(0.0, min(1.0, float(x)))
    return x * x * (3.0 - 2.0 * x)


def euler_yxz_quat(rx: float, ry: float, rz: float, weight: float = 1.0) -> np.ndarray:
    qx = np.array([math.sin(math.radians(rx * weight) * 0.5), 0.0, 0.0, math.cos(math.radians(rx * weight) * 0.5)])
    qy = np.array([0.0, math.sin(math.radians(ry * weight) * 0.5), 0.0, math.cos(math.radians(ry * weight) * 0.5)])
    qz = np.array([0.0, 0.0, math.sin(math.radians(rz * weight) * 0.5), math.cos(math.radians(rz * weight) * 0.5)])
    return np.array(mathref.quat_mul(qy, mathref.quat_mul(qx, qz)), dtype=float)


def apply_bone_euler(ref, pose: dict, name: str, eulers_deg, weight: float = 1.0) -> None:
    if abs(weight) < 1e-6:
        return
    n = ref.by_name[name]
    v = dict(pose.get(n["rel_path"], {}))
    r_eft = mat3_from_quat(v.get("quat", n["local_rotation_quat"]))
    q_local = euler_yxz_quat(eulers_deg[0], eulers_deg[1], eulers_deg[2], weight)
    v["quat"] = quat_from_mat3(r_eft @ (CB @ mat3_from_quat(q_local) @ CB.T)).tolist()
    pose[n["rel_path"]] = v


def digit_joint_eulers(spec, digit: int):
    if isinstance(spec, dict):
        return spec[str(digit)]
    return [[0.0, float(deg), 0.0] for deg in spec]


def fitted_pose(
    ref,
    base_pose: dict,
    fit: dict,
    include_left: bool = False,
    include_right_grip: bool = False,
    include_trigger: bool = False,
    trigger_weight: float = 1.0,
) -> dict:
    pose = dict(base_pose)
    if include_left:
        for joint, eul in enumerate(fit.get("left_thumb_deg", []), 1):
            apply_bone_euler(ref, pose, f"Base HumanLDigit1{joint}", eul)
        for digit in range(2, 6):
            for joint, eul in enumerate(digit_joint_eulers(fit["left_fingers_2_to_5_deg"], digit), 1):
                apply_bone_euler(ref, pose, f"Base HumanLDigit{digit}{joint}", eul)
    if include_right_grip:
        for digit in range(3, 6):
            for joint, eul in enumerate(digit_joint_eulers(fit["right_fingers_3_to_5_deg"], digit), 1):
                apply_bone_euler(ref, pose, f"Base HumanRDigit{digit}{joint}", eul)
    if include_trigger:
        for joint, eul in enumerate(fit.get("right_index_trigger_deg", []), 1):
            apply_bone_euler(ref, pose, f"Base HumanRDigit2{joint}", eul, trigger_weight)
    return pose


class Mp153Reference:
    def __init__(self, fit: dict):
        self.fit = fit
        sh = json.loads((REF / "source_hierarchy.json").read_text(encoding="utf-8"))
        sr = json.loads((REF / "skeleton_rest_matrices.json").read_text(encoding="utf-8"))
        self.nodes = sh["nodes"]
        self.rest_bones = sr["bones"]
        for n in self.nodes:
            rp = n["rel_path"]
            rb = self.rest_bones.get(rp) or self.rest_bones[n["name"]]
            n["local_position"] = rb["local_position"]
            n["local_rotation_quat"] = rb["local_rotation_quat"]

        self.by_name = {}
        for n in self.nodes:
            self.by_name.setdefault(n["name"], n)

        self.paths = {int(n["path_hash"]): n["rel_path"] for n in self.nodes}
        self.paths.update({zlib.crc32(n["rel_path"].encode()) & 0xFFFFFFFF: n["rel_path"] for n in self.nodes})

        raw_clips = json.loads((PORT / "source_clips.json").read_text(encoding="utf-8"))
        self.clips = {nm: mathref.ClipEvaluator(tr, self.paths) for nm, tr in raw_clips.items()}
        self.states = list(csv.DictReader((REF / "controller_states.csv").open(encoding="utf-8")))
        self.events = list(csv.DictReader((REF / "event_timeline.csv").open(encoding="utf-8")))

        self.raw_idle = self.pose("mr153_idle_armed", 0.0)
        self.idle = fitted_pose(self, self.raw_idle, self.fit, include_left=True, include_right_grip=True, include_trigger=True)
        self.world_idle = self.fk(self.raw_idle)
        self.w0 = self.world_idle[WEAPON]

        self.A = np.eye(4)
        self.A[:3, :3] = C
        self.H = self.A @ np.linalg.inv(self.w0)
        self.FPA = self.H.copy()
        self.FPA[:3, :3] = self.H[:3, :3] @ SX
        self.inv_fpa = np.linalg.inv(self.FPA)

        self.palm_offsets_wb = {
            "L": np.array(self.fit.get("left_palm_offset_wb", [0.0, 0.0, 0.0]), dtype=float),
            "R": np.array(self.fit.get("right_palm_offset_wb", [0.0, 0.0, 0.0]), dtype=float),
        }
        self.idle_local_hand = {
            side: self.A @ np.linalg.inv(self.w0) @ self.world_idle[self.by_name[f"Base Human{side}Palm"]["rel_path"]]
            for side in ("R", "L")
        }
        self.base_targets = {}
        for side in ("R", "L"):
            target = self.palm(self.world_idle, side)
            target[:3, 3] += self.palm_offsets_wb[side]
            self.base_targets[side] = target

    def pose(self, name: str, time: float) -> dict:
        return self.clips[name].eval_pose(time)

    def fk(self, pose: dict) -> dict:
        out = {}
        for n in self.nodes:
            rp = n["rel_path"]
            v = pose.get(rp, {})
            local = compose_mat4(v.get("pos", n["local_position"]), v.get("quat", n["local_rotation_quat"]))
            par = n["parent_rel_path"]
            out[rp] = out[par] @ local if par is not None else local
        return out

    def palm(self, world: dict, side: str) -> np.ndarray:
        source = world[self.by_name[f"Base Human{side}Palm"]["rel_path"]]
        out = self.H @ source
        out[:3, :3] = out[:3, :3] @ CB
        return out

    def source_bone(self, pose: dict, name: str):
        n = self.by_name[name]
        v = pose.get(n["rel_path"], {})
        r = mat3_from_quat(v.get("quat", n["local_rotation_quat"]))
        p = np.array(v.get("pos", n["local_position"]), dtype=float)
        par = n["parent_rel_path"]
        if par is None or par == "":
            world = self.fk(pose)[n["rel_path"]]
            return SX @ world[:3, 3], SX @ world[:3, :3] @ CB
        return CB.T @ p, CB.T @ r @ CB

    def hold_weight(self, world: dict, weapon: np.ndarray, side: str) -> float:
        local_hand = self.A @ np.linalg.inv(weapon) @ world[self.by_name[f"Base Human{side}Palm"]["rel_path"]]
        dist_m = float(np.linalg.norm(local_hand[:3, 3] - self.idle_local_hand[side][:3, 3]))
        return float(1.0 - smooth((dist_m - 0.015) / 0.045))

    def frame(self, pose: dict, trigger_scale: float = 0.0, fit_grips: bool = False) -> dict:
        world = self.fk(pose)
        weapon = world[WEAPON]
        delta = self.H @ weapon @ np.linalg.inv(self.A)
        delta_rot = delta[:3, :3]

        if fit_grips:
            pose = fitted_pose(self, pose, self.fit, include_left=True, include_right_grip=True)
        if trigger_scale > 1e-6:
            w_trig = self.hold_weight(world, weapon, "R") * trigger_scale
            pose = fitted_pose(self, pose, self.fit, include_trigger=True, trigger_weight=w_trig)

        desired = self.inv_fpa @ delta
        res = {
            f"{SKEL}:Weapon_root": (np.zeros(3), np.array([0.0, 0.0, 0.0, 1.0])),
            f"{SKEL}:Weapon_root_anim": (np.zeros(3), np.array([0.0, 0.0, 0.0, 1.0])),
            f"{SKEL}:weapon": (desired[:3, 3], quat_from_mat3(desired[:3, :3])),
            "bones": {},
        }

        for side in ("L", "R"):
            palm = self.palm(world, side)
            w_hold = self.hold_weight(world, weapon, side)
            palm[:3, 3] += w_hold * (delta_rot @ self.palm_offsets_wb[side])
            motion = np.linalg.inv(self.base_targets[side]) @ palm
            motion_node = "Hands/LeftHandGrip/ReloadMotion" if side == "L" else "Hands/RightHandGrip/ClipMotion"
            res[motion_node] = (motion[:3, 3], quat_from_mat3(motion[:3, :3]))

            up, f1, pm = [
                SX @ world[self.by_name[f"Base Human{side}{part}"]["rel_path"]][:3, 3]
                for part in ("Upperarm", "Forearm1", "Palm")
            ]
            axis = pm - up
            proj = up + axis * np.dot(f1 - up, axis) / max(float(np.dot(axis, axis)), 1e-8)
            bend = f1 - proj
            length = float(np.linalg.norm(bend))
            pole = proj + (bend / max(length, 1e-8)) * max(0.35, length * 2.0)
            res[f"FirstPersonArms/{'Left' if side == 'L' else 'Right'}Elbow"] = (pole, np.array([0.0, 0.0, 0.0, 1.0]))

            bone_names = (
                [f"Base Human{side}Collarbone"]
                + [f"Base Human{side}Forearm{i}" for i in (2, 3)]
                + [f"Base Human{side}Digit{d}{j}" for d in range(1, 6) for j in range(1, 4)]
            )
            for bname in bone_names:
                p_b, r_b = self.source_bone(pose, bname)
                res["bones"][bname] = (p_b, quat_from_mat3(r_b))

        # Mechanical parts in WeaponBone frame
        # 1. Bolt (translates +89.036 mm along +Z)
        sl_loc = np.linalg.inv(weapon) @ world[f"{WEAPON}/weapon_slide_0"]
        sl_rest = np.linalg.inv(self.w0) @ self.world_idle[f"{WEAPON}/weapon_slide_0"]
        sl_delta_pos = C @ (sl_loc[:3, 3] - sl_rest[:3, 3])
        res["Rig/Bolt"] = (sl_delta_pos, np.array([0.0, 0.0, 0.0, 1.0]))

        # 2. Lifter (pure rotation around rear hinge authored on LifterMotion)
        lf_loc = np.linalg.inv(weapon) @ world[f"{WEAPON}/weapon_ammo_feeder"]
        lf_rest = np.linalg.inv(self.w0) @ self.world_idle[f"{WEAPON}/weapon_ammo_feeder"]
        lf_rot = C @ lf_loc[:3, :3] @ lf_rest[:3, :3].T @ C.T
        res["Rig/Lifter"] = (np.zeros(3), quat_from_mat3(lf_rot))

        # 3. BoltCatch (pure translation/rot delta relative to BoltCatchPivot)
        bc_loc = np.linalg.inv(weapon) @ world[f"{WEAPON}/weapon_bolt_catch"]
        bc_rest = np.linalg.inv(self.w0) @ self.world_idle[f"{WEAPON}/weapon_bolt_catch"]
        bc_delta_pos = C @ (bc_loc[:3, 3] - bc_rest[:3, 3])
        bc_rot = C @ bc_loc[:3, :3] @ bc_rest[:3, :3].T @ C.T
        res["Rig/BoltCatch"] = (bc_delta_pos, quat_from_mat3(bc_rot))

        # 4. ShellFeed (full WeaponBone-local transform of patron_in_weapon)
        pat_loc = np.linalg.inv(weapon) @ world[f"{WEAPON}/patron_in_weapon"]
        pat_pos = C @ pat_loc[:3, 3]
        pat_rot = C @ pat_loc[:3, :3] @ C.T
        res["Rig/ShellFeed"] = (pat_pos, quat_from_mat3(pat_rot))

        return res


def transform_tracks(path: str, times: list[float], positions, quaternions, include_position: bool = True):
    tracks = []
    if include_position:
        tracks.append(("position_3d", path, [v for t, p in zip(times, positions) for v in (t, 1, *p)]))
    qs = []
    prev = None
    for t, q in zip(times, quaternions):
        q = np.array(q, dtype=float)
        if prev is not None and float(np.dot(q, prev)) < 0.0:
            q = -q
        prev = q
        qs.extend([t, 1, *q])
    tracks.append(("rotation_3d", path, qs))
    return tracks


def format_variant(value) -> str:
    if isinstance(value, bool):
        return str(value).lower()
    if isinstance(value, str):
        return json.dumps(value)
    if isinstance(value, list):
        return "[" + ", ".join(format_variant(v) for v in value) + "]"
    if isinstance(value, dict):
        return "{" + ", ".join(f"{json.dumps(k)}: {format_variant(v)}" for k, v in value.items()) + "}"
    return fmt(float(value))


def build_animation_subresource(
    name: str,
    times: list[float],
    frames: list[dict],
    events: list[tuple[float, str, list]],
    mode: str = "full",
) -> str:
    """Serialize one Animation sub_resource.

    mode:
      - 'fire_only': tracks only Rig/Lifter + non-index RDigit* (leaves Bolt & RDigit2 & SKEL:weapon free for Cogito recoil/lock + TriggerAnimator).
      - 'dry_fire': tracks SKEL:weapon micro flinch + non-index RDigit* + Hands (leaves Bolt & RDigit2 free).
      - 'full': tracks all body/IK/mechanical nodes.
    """
    tracks = []
    if mode == "fire_only":
        tracks += transform_tracks("Rig/Lifter", times, [r["Rig/Lifter"][0] for r in frames], [r["Rig/Lifter"][1] for r in frames], include_position=False)
    else:
        for key in frames[0]:
            if key == "bones":
                continue
            if mode == "dry_fire" and key == "Rig/Bolt":
                continue
            include_pos = key not in ("Rig/Lifter",)
            tracks += transform_tracks(key, times, [r[key][0] for r in frames], [r[key][1] for r in frames], include_position=include_pos)

    for bone in frames[0]["bones"]:
        if mode == "fire_only":
            if "RDigit" not in bone or "RDigit2" in bone:
                continue
        elif mode == "dry_fire":
            if "RDigit2" in bone or "Forearm" in bone or "Collarbone" in bone:
                continue
        include_pos = "Collarbone" in bone and mode == "full"
        tracks += transform_tracks(
            f"{SKEL}:{bone}",
            times,
            [r["bones"][bone][0] for r in frames],
            [r["bones"][bone][1] for r in frames],
            include_position=include_pos,
        )

    lines = [
        f'[sub_resource type="Animation" id="Animation_{name}"]',
        f'resource_name = "{name}"',
        f"length = {fmt(times[-1])}",
    ]
    gameplay = [
        {"time": t, "method": m, "args": a}
        for t, m, a in events
        if m.startswith("on_anim_") or m == "set_shell_feed_visible"
    ]
    lines.append("metadata/gameplay_events = " + format_variant(gameplay))

    for i, (typ, path, values) in enumerate(tracks):
        lines += [
            f'tracks/{i}/type = "{typ}"',
            f'tracks/{i}/path = NodePath("{path}")',
            f"tracks/{i}/interp = 1",
            f'tracks/{i}/keys = PackedFloat32Array(' + ", ".join(fmt(v) for v in values) + ")",
        ]

    next_track = len(tracks)
    vis_events: list[tuple[float, bool]] = [(0.0, False)]
    for et, meth, args in sorted(events, key=lambda x: x[0]):
        if meth == "set_shell_feed_visible" and args:
            vis_events.append((float(et), bool(args[0])))
    sample_ts = sorted({float(t) for t in times} | {et for et, _ in vis_events})
    vis_keys: list[tuple[float, bool]] = []
    for vt in sample_ts:
        state = False
        for et, ev_val in vis_events:
            if et <= vt + 1e-6:
                state = ev_val
        vis_keys.append((vt, state))
    # Collapse duplicate times keeping the latest state at identical timestamp
    dedup_vis: list[tuple[float, bool]] = []
    for vt, vv in vis_keys:
        if dedup_vis and abs(dedup_vis[-1][0] - vt) < 1e-6:
            dedup_vis[-1] = (vt, vv)
        else:
            dedup_vis.append((vt, vv))
    if mode != "fire_only":
        ts_str = ", ".join(fmt(vt) for vt, _ in dedup_vis)
        tr_str = ", ".join("1" for _ in dedup_vis)
        vs_str = ", ".join("true" if vv else "false" for _, vv in dedup_vis)
        lines += [
            f'tracks/{next_track}/type = "value"',
            f'tracks/{next_track}/imported = false',
            f'tracks/{next_track}/enabled = true',
            f'tracks/{next_track}/path = NodePath("{SKEL}/WeaponBone/Rig/ShellFeedMotion/ShellFeed:visible")',
            f'tracks/{next_track}/interp = 1',
            f'tracks/{next_track}/loop_wrap = true',
            f'tracks/{next_track}/keys = {{\n"times": PackedFloat32Array({ts_str}),\n"transitions": PackedFloat32Array({tr_str}),\n"update": 1,\n"values": [{vs_str}]\n}}',
        ]
        next_track += 1

    if events:
        i = next_track
        ev_sorted = sorted(events, key=lambda x: x[0])
        lines += [
            f'tracks/{i}/type = "method"',
            f'tracks/{i}/path = NodePath(".")',
            f'tracks/{i}/keys = {{"times": PackedFloat32Array('
            + ", ".join(fmt(t) for t, _, _ in ev_sorted)
            + '), "transitions": PackedFloat32Array('
            + ", ".join("1" for _ in ev_sorted)
            + '), "values": '
            + format_variant([{"method": m, "args": a} for _, m, a in ev_sorted])
            + "}",
        ]
    return "\n".join(lines)


def sample_clip_segment(
    ref: Mp153Reference,
    clip_name: str,
    state_name: str,
    u_start: float = 0.0,
    u_end: float = 1.0,
    trig_start: float = 0.0,
    trig_end: float = 0.0,
    fit_grips: bool = False,
    static_dur: float | None = None,
    shell_vis_windows: list[tuple[float, float]] | None = None,
    custom_events: list[tuple[float, str, list]] | None = None,
):
    src = ref.clips[clip_name]
    state = next(r for r in ref.states if r["full_name"] == state_name)
    speed = float(state["speed"])
    raw_start = src.duration * u_start
    raw_end = src.duration * u_end
    eff_dur = static_dur if static_dur is not None else (raw_end - raw_start) / speed
    count = max(2, math.ceil(eff_dur * 60.0))

    times = [eff_dur * k / count for k in range(count + 1)]
    frames = []
    for k in range(count + 1):
        alpha = k / count
        t_raw = raw_start if static_dur is not None else raw_start + (raw_end - raw_start) * alpha
        w_trig = trig_start + (trig_end - trig_start) * smooth(alpha)
        pose = ref.pose(clip_name, t_raw)
        frames.append(ref.frame(pose, trigger_scale=w_trig, fit_grips=fit_grips))

    events: list[tuple[float, str, list]] = []
    if static_dur is None and custom_events is None:
        # Map native EFT events inside [u_start, u_end]
        for ev in ref.events:
            if ev["state"] != state_name:
                continue
            ev_clips = ev["clip_list"].split("|")
            if clip_name not in ev_clips:
                continue
            u = float(ev["norm_time"])
            if u < u_start - 1e-6 or u > u_end + 1e-6:
                continue
            t_eff = (u - u_start) * src.duration / speed
            fn = ev["function"]
            arg = ev["arg"]
            if fn == "Sound":
                if state_name == "Hands.DRY FIRE" and arg == "Hammer":
                    events.append((t_eff, "on_anim_dry_fire_hammer", []))
                elif state_name == "Hands.RECHAMBER" and arg == "PumpForward":
                    events.append((t_eff, "on_anim_chamber_forward_sound", []))
                else:
                    events.append((t_eff, "play_foley", [arg]))
            elif fn == "AddAmmoInMag" and state_name == "Hands.RELOAD IN":
                events.append((t_eff, "on_anim_internal_insert", []))
            elif fn == "AddAmmoInChamber" and state_name == "Hands.LOAD ONE CATCH ON":
                events.append((t_eff, "on_anim_reload_charge_insert", []))
            elif fn == "OffBoltCatch" and state_name == "Hands.LOAD ONE CATCH ON":
                events.append((t_eff, "on_anim_reload_charge_release", []))
            elif fn == "ShellEject" and state_name == "Hands.RECHAMBER":
                events.append((t_eff, "on_anim_chamber_open", []))
            elif fn == "AddAmmoInChamber" and state_name == "Hands.RECHAMBER":
                events.append((t_eff, "on_anim_chamber_close", []))
    if custom_events:
        events.extend(custom_events)

    if shell_vis_windows:
        events.append((0.0, "set_shell_feed_visible", [False]))
        for s_t, e_t in shell_vis_windows:
            events.append((s_t, "set_shell_feed_visible", [True]))
            events.append((e_t, "set_shell_feed_visible", [False]))
    else:
        events.append((0.0, "set_shell_feed_visible", [False]))

    return times, frames, events


def copy_and_prepare_audio() -> dict[str, str]:
    """Copy exact verified MP-153 WAVs from Phase A archive to Assets/SFX/Firearm/MP153/ (idempotent)."""
    SFX_DIR.mkdir(parents=True, exist_ok=True)
    src_audio = REF / "audio"

    direct_copies = {
        "Body_01": ("mr153_fire_close1.wav", "mp153_fire_01.wav"),
        "Body_02": ("mr153_fire_close2.wav", "mp153_fire_02.wav"),
        "BodySilenced": ("mr153_fire_silenced_close.wav", "mp153_fire_silenced.wav"),
        "Holster": ("mr133_holster.wav", "mp153_holster.wav"),
        "PumpBack": ("mr153_slider_up.wav", "mp153_bolt_back.wav"),
        "PumpForward": ("mr153_slider_down.wav", "mp153_bolt_forward.wav"),
        "ShellIn_01": ("mr133_shell_in_mag2.wav", "mp153_shell_in_01.wav"),
        "ShellIn_02": ("mr133_shell_in_mag3.wav", "mp153_shell_in_02.wav"),
        "LoadOne": ("m3_shell_in_first.wav", "mp153_shell_load_one.wav"),
        "ShellOutRig": ("mr43_ammo_unload_takeaway.wav", "mp153_shell_rig.wav"),
        "Button": ("weap_fireselctor.wav", "mp153_bolt_catch.wav"),
        "MagCover": ("mr133_magcover.wav", "mp153_lifter_click.wav"),
        "Trigger": ("kedr_trigger_empty.wav", "mp153_dry_fire.wav"),
        "Hammer": ("saiga_trigger_hammer.wav", "mp153_hammer.wav"),
        "HandOn": ("hand_grip4.wav", "mp153_hand_on.wav"),
        "HandIn": ("hand_grip4.wav", "mp153_hand_on.wav"),
        "HandOff": ("hand_grip3.wav", "mp153_hand_off.wav"),
        "GunFlip": ("weapon_generic_rifle_spin4.wav", "mp153_gun_flip.wav"),
    }

    audio_map = {}
    for cue, (src_name, dst_name) in direct_copies.items():
        shutil.copyfile(src_audio / src_name, SFX_DIR / dst_name)
        audio_map[cue] = f"res://Assets/SFX/Firearm/MP153/{dst_name}"

    # Q3: Trim mr133_draw.wav cleanly to 1.00s with a 60ms fade-out to match 1.00s equip clip
    with wave.open(str(src_audio / "mr133_draw.wav"), "rb") as w_in:
        sr = w_in.getframerate()
        ch = w_in.getnchannels()
        sw = w_in.getsampwidth()
        pcm = np.frombuffer(w_in.readframes(w_in.getnframes()), dtype=np.int16).reshape(-1, ch).copy()
    keep = min(len(pcm), sr)
    pcm = pcm[:keep].astype(np.float32)
    fade_n = int(sr * 0.06)
    if keep > fade_n:
        pcm[-fade_n:] *= np.linspace(1.0, 0.0, fade_n, dtype=np.float32)[:, None]
    out_draw = SFX_DIR / "mp153_draw.wav"
    with wave.open(str(out_draw), "wb") as w_out:
        w_out.setnchannels(ch)
        w_out.setsampwidth(sw)
        w_out.setframerate(sr)
        w_out.writeframes(np.clip(pcm, -32768, 32767).astype(np.int16).tobytes())
    audio_map["Draw"] = "res://Assets/SFX/Firearm/MP153/mp153_draw.wav"

    return audio_map


def export_grip_resource(ref: Mp153Reference, pose: dict, side: str, filename: str) -> str:
    GRIPS_DIR.mkdir(parents=True, exist_ok=True)
    names = [f"Base Human{side}Palm"] + [f"Base Human{side}Digit{d}{j}" for d in range(1, 6) for j in range(1, 4)]
    rots = [quat_from_mat3(ref.source_bone(pose, b)[1]) for b in names]
    content = (
        '[gd_resource type="Resource" script_class="FirearmGripPose" format=3]\n\n'
        '[ext_resource type="Script" path="res://Scripts/Weapons/Helpers/firearm_grip_pose.gd" id="1"]\n\n'
        '[resource]\n'
        'script = ExtResource("1")\n'
        'rotations = Array[Quaternion](['
        + ", ".join("Quaternion(" + ", ".join(fmt(v) for v in q) + ")" for q in rots)
        + "])\n"
    )
    (GRIPS_DIR / filename).write_text(content, encoding="utf-8")
    return f"res://Assets/Weapons/FirstPersonArms/Grips/{filename}"


def main():
    PORT.mkdir(parents=True, exist_ok=True)
    fit = json.loads((PORT / "grip_fit.json").read_text(encoding="utf-8"))
    ref = Mp153Reference(fit)

    clips_out = {}
    timeline_report = {}

    # 1. ready (static idle with fitted grips + trigger rest)
    clips_out["ready"] = (*sample_clip_segment(ref, "mr153_idle_armed", "Hands.IDLE", trig_start=1.0, trig_end=1.0, fit_grips=True, static_dur=0.05), "full")

    # 2. equip & unequip
    t, fr, ev = sample_clip_segment(ref, "mr153_out_to_idle", "Hands.OUT TO IDLE", trig_start=0.0, trig_end=1.0, fit_grips=False)
    fr.append(ref.frame(ref.raw_idle, trigger_scale=1.0, fit_grips=True))
    t.append(t[-1] + 0.12)
    clips_out["equip"] = (t, fr, ev, "full")

    t, fr, ev = sample_clip_segment(ref, "mr153_idle_to_out", "Hands.IDLE TO OUT", trig_start=1.0, trig_end=0.0, fit_grips=False)
    clips_out["unequip"] = (t, fr, ev, "full")

    # 3. fire_pose (Lifter pitch + non-index fingers only; leaves Rig/Bolt to _shoot_motion & RDigit2 to TriggerAnimator)
    t, fr, ev = sample_clip_segment(ref, "mr153_fire", "Hands.FIRE", trig_start=0.0, trig_end=0.0, fit_grips=False, custom_events=[])
    clips_out["fire_pose"] = (t, fr, ev, "fire_only")

    # 4. dry_fire (Trigger click + conditional hammer click, leaves Rig/Bolt & RDigit2 free)
    t, fr, ev = sample_clip_segment(ref, "mr153_fire_dry", "Hands.DRY FIRE", trig_start=1.0, trig_end=1.0, fit_grips=True)
    clips_out["dry_fire"] = (t, fr, ev, "dry_fire")

    # 5. Tubular reload: chambered start / insert / end (continuous loop compatibility -> no ready snap at start/end of start & insert)
    t, fr, ev = sample_clip_segment(ref, "mr153_hands_out", "Hands.RELOAD START", trig_start=1.0, trig_end=0.0, fit_grips=False)
    clips_out["internal_reload_start"] = (t, fr, ev, "full")

    t, fr, ev = sample_clip_segment(ref, "mr153_reload_loop", "Hands.RELOAD IN", shell_vis_windows=[(0.03, 0.70)])
    clips_out["internal_reload_insert"] = (t, fr, ev, "full")

    t, fr, ev = sample_clip_segment(ref, "mr153_reload_end", "Hands.RELOAD END", trig_start=0.0, trig_end=1.0, fit_grips=False)
    fr.append(ref.frame(ref.raw_idle, trigger_scale=1.0, fit_grips=True))
    t.append(t[-1] + 0.10)
    clips_out["internal_reload_end"] = (t, fr, ev, "full")

    # 6. Q4 Split: reload_charge (mr153_reload_first_catch_0 u=0.0..0.80) & reload_charge_to_loop (u=0.80..1.00)
    t, fr, ev = sample_clip_segment(
        ref, "mr153_reload_first_catch_0", "Hands.LOAD ONE CATCH ON",
        u_start=0.0, u_end=0.80,
        trig_start=0.0, trig_end=1.0,
        shell_vis_windows=[(0.348, 0.99)],
    )
    fr.append(ref.frame(ref.raw_idle, trigger_scale=1.0, fit_grips=True))
    t.append(t[-1] + 0.08)
    clips_out["reload_charge"] = (t, fr, ev, "full")

    t, fr, ev = sample_clip_segment(
        ref, "mr153_reload_first_catch_0", "Hands.LOAD ONE CATCH ON",
        u_start=0.80, u_end=1.00,
        trig_start=1.0, trig_end=0.0,
    )
    clips_out["reload_charge_to_loop"] = (t, fr, ev, "full")

    # 7. Closed-bolt empty fallback: mr153_reload_first_empty_0 split at u=0.88 (speed=1.05x, 3.4286s total)
    spd_fe = 1.05
    dur_fe_full = ref.clips["mr153_reload_first_empty_0"].duration / spd_fe
    fe_events = [
        (0.176853 * dur_fe_full, "play_foley", ["PumpBack"]),
        (0.340702 * dur_fe_full, "play_foley", ["ShellOutRig"]),
        (0.460338 * dur_fe_full, "play_foley", ["LoadOne"]),
        (0.51 * dur_fe_full, "on_anim_reload_charge_insert", []),
        (0.680104 * dur_fe_full, "play_foley", ["Button"]),
        (0.691808 * dur_fe_full, "play_foley", ["PumpForward"]),
        (0.70 * dur_fe_full, "on_anim_reload_charge_release", []),
    ]
    t, fr, ev = sample_clip_segment(
        ref, "mr153_reload_first_empty_0", "Hands.LOAD ONE",
        u_start=0.0, u_end=0.88,
        trig_start=0.0, trig_end=1.0,
        shell_vis_windows=[(0.35 * dur_fe_full, 0.56 * dur_fe_full)],
        custom_events=fe_events,
    )
    fr.append(ref.frame(ref.raw_idle, trigger_scale=1.0, fit_grips=True))
    t.append(t[-1] + 0.08)
    clips_out["reload_first_empty"] = (t, fr, ev, "full")

    t, fr, ev = sample_clip_segment(
        ref, "mr153_reload_first_empty_0", "Hands.LOAD ONE",
        u_start=0.88, u_end=1.00,
        trig_start=1.0, trig_end=0.0,
        custom_events=[],
    )
    clips_out["reload_first_empty_to_loop"] = (t, fr, ev, "full")

    # 8. Manual bolt rack (T weapon_chamber -> mr153_misfire_0)
    t, fr, ev = sample_clip_segment(ref, "mr153_misfire_0", "Hands.RECHAMBER", trig_start=0.0, trig_end=1.0)
    fr.append(ref.frame(ref.raw_idle, trigger_scale=1.0, fit_grips=True))
    t.append(t[-1] + 0.12)
    clips_out["chamber"] = (t, fr, ev, "full")

    blocks = []
    for name, (times, frames, events, mode) in clips_out.items():
        blocks.append(build_animation_subresource(name, times, frames, events, mode=mode))
        timeline_report[name] = {
            "duration": round(float(times[-1]), 4),
            "mode": mode,
            "events": [{"time": round(float(et), 4), "method": em, "args": ea} for et, em, ea in events],
        }

    header = '[gd_resource type="AnimationLibrary" format=3]\n\n'
    mappings = ",\n".join(f'&"{n}": SubResource("Animation_{n}")' for n in clips_out)
    ANIM_LIB_OUT.parent.mkdir(parents=True, exist_ok=True)
    ANIM_LIB_OUT.write_text(header + "\n\n".join(blocks) + "\n\n[resource]\n_data = {\n" + mappings + "\n}\n", encoding="utf-8")

    # Export Grips
    l_support_pose = fitted_pose(ref, ref.raw_idle, fit, include_left=True)
    r_grip_pose = fitted_pose(ref, ref.raw_idle, fit, include_right_grip=True, include_trigger=True)
    l_reload_pose = ref.pose("mr153_reload_loop", 0.43)
    r_bolt_pose = ref.pose("mr153_misfire_0", 0.65)
    grips_out = {
        "left_support": export_grip_resource(ref, l_support_pose, "L", "mp153_left_support.tres"),
        "right_grip": export_grip_resource(ref, r_grip_pose, "R", "mp153_right_grip.tres"),
        "left_reload": export_grip_resource(ref, l_reload_pose, "L", "mp153_left_reload.tres"),
        "right_bolt": export_grip_resource(ref, r_bolt_pose, "R", "mp153_right_bolt.tres"),
    }

    audio_map = copy_and_prepare_audio()

    # Compute exact EFT Camera_animated -> WeaponBone offset & AimCamera alignment
    cam0 = ref.world_idle[ref.by_name["Camera_animated"]["rel_path"]]
    cam_in_wb = ref.H @ cam0
    default_pos = (-cam_in_wb[:3, 3]).tolist()
    # Skeleton idle pose for FirstPersonArms (all arm + weapon bones for crisp editor/t=0 preview)
    skel_pose = ref.frame(ref.raw_idle, trigger_scale=1.0, fit_grips=True)
    idle_bones = {
        bn: {"pos": p.tolist(), "quat": q.tolist()}
        for bn, (p, q) in skel_pose["bones"].items()
    }
    for side in ("L", "R"):
        for seg in ("Upperarm", "Forearm1", "Palm"):
            bname = f"Base Human{side}{seg}"
            pb, rb = ref.source_bone(ref.idle, bname)
            idle_bones[bname] = {"pos": pb.tolist(), "quat": quat_from_mat3(rb).tolist()}
    w_pos, w_quat = skel_pose[f"{SKEL}:weapon"]
    idle_bones["Weapon_root"] = {"pos": [0.0, 0.0, 0.0], "quat": [0.0, 0.0, 0.0, 1.0]}
    idle_bones["Weapon_root_anim"] = {"pos": [0.0, 0.0, 0.0], "quat": [0.0, 0.0, 0.0, 1.0]}
    idle_bones["weapon"] = {"pos": w_pos.tolist(), "quat": w_quat.tolist()}

    calibration = {
        "scale": SCALE,
        "first_person_arms_transform": ref.FPA.tolist(),
        "default_position_eft_camera": [round(float(x), 6) for x in default_pos],
        "aim_camera_wb": [0.0, 0.0725, -0.17734],
        "ads_position": [0.0, -0.0725, 0.17734],
        "hand_grips": {s: ref.base_targets[s].tolist() for s in ("L", "R")},
        "elbows_fpa": {
            "L": skel_pose["FirstPersonArms/LeftElbow"][0].tolist(),
            "R": skel_pose["FirstPersonArms/RightElbow"][0].tolist(),
        },
        "idle_bones": idle_bones,
        "grips": grips_out,
        "audio": audio_map,
        "animations": timeline_report,
        "grip_fit": fit,
    }
    (PORT / "calibration.json").write_text(json.dumps(calibration, indent=2), encoding="utf-8")

    # Sanity checks
    assert abs(float(np.linalg.det(ref.FPA[:3, :3])) - 1.0) < 1e-6
    assert np.max(np.abs(skel_pose[f"{SKEL}:weapon"][0] - ref.inv_fpa[:3, 3])) < 1e-5
    print(json.dumps({
        "status": "ok",
        "clips": list(clips_out.keys()),
        "grips": list(grips_out.values()),
        "wavs_copied": len(set(audio_map.values())),
        "default_pos": calibration["default_position_eft_camera"],
    }))


if __name__ == "__main__":
    main()
