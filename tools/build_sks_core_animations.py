"""Generate SKS core AnimationLibrary, grips, foley WAVs, and calibration.json.

Reads retained Phase A reference artifacts + raw EFT SKS clips (read-only) and
1:1 metric GLB layout from output/eft-firearm/sks-port/parts_layout.json.
Idempotent: running twice produces identical outputs.
"""
from __future__ import annotations

import bisect
import csv
import importlib.util
import json
import math
from pathlib import Path
import shutil
import sys

sys.dont_write_bytecode = True

ROOT = Path(__file__).resolve().parents[1]
REF = ROOT.parent / "output/eft-firearm/sks-reference"
PORT = ROOT.parent / "output/eft-firearm/sks-port"
M700_REF = ROOT.parent / "output/eft-firearm/m700-reference/extract_m700_reference.py"
CLIENT_ASSETS_BUNDLE = Path(
    r"D:\SteamLibrary\steamapps\common\Escape from Tarkov\build\EscapeFromTarkov_Data\StreamingAssets\Windows\assets\content\weapons\sks\client_assets.bundle"
)

sys.path.insert(0, str(ROOT.parent / "output/eft-recoil/tools/python"))
import numpy as np  # noqa: E402
import UnityPy  # noqa: E402

_spec = importlib.util.spec_from_file_location("sks_curve_math", str(M700_REF))
mathref = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(mathref)

SKEL = "FirstPersonArms/Model/FirstPersonArms/Skeleton3D"
WEAPON_PATH = "Weapon_root/Weapon_root_anim/weapon"
SCALE = 1.0  # SKS GLBs are exported at exact 1:1 metric scale.

# Basis conversions (matching AKM/M700 EFT -> Godot Tarkov arms rig)
C = np.array([[1.0, 0.0, 0.0], [0.0, 0.0, 1.0], [0.0, 1.0, 0.0]])
SX = np.diag([-1.0, 1.0, 1.0])
CB = np.array([[-1.0, 0.0, 0.0], [0.0, 0.0, 1.0], [0.0, -1.0, 0.0]])

# SKS carrier travel constants measured in Phase A (meters along +Z Godot)
BOLT_CARRIER_MAX_M = 0.101010
BOLT_CARRIER_LOCK_M = 0.081191


def f(v: float) -> str:
    return "0" if abs(v) < 1e-9 else f"{v:.9g}"


def vec(v) -> str:
    return "Vector3(" + ", ".join(f(float(x)) for x in v) + ")"


def trs(m) -> str:
    vals = [*m[:3, :3].flat, *m[:3, 3]]
    return "Transform3D(" + ", ".join(f(float(x)) for x in vals) + ")"


def quat(r) -> np.ndarray:
    m = np.array(r, dtype=float)
    tr = float(np.trace(m))
    if tr > 0.0:
        s = math.sqrt(tr + 1.0) * 2.0
        q = [(m[2, 1] - m[1, 2]) / s, (m[0, 2] - m[2, 0]) / s, (m[1, 0] - m[0, 1]) / s, 0.25 * s]
    else:
        i = int(np.argmax(np.diag(m)))
        j, k = (i + 1) % 3, (i + 2) % 3
        s = math.sqrt(max(0.0, 1.0 + m[i, i] - m[j, j] - m[k, k])) * 2.0
        q = [0.0, 0.0, 0.0, 0.0]
        q[i] = 0.25 * s
        q[j] = (m[j, i] + m[i, j]) / s
        q[k] = (m[k, i] + m[i, k]) / s
        q[3] = (m[k, j] - m[j, k]) / s
    arr = np.array(q, dtype=float)
    return arr / np.linalg.norm(arr)


def matrix(p, q) -> np.ndarray:
    return np.array(mathref.compose_trs(p, q, (1.0, 1.0, 1.0)), dtype=float)


def rotation(q) -> np.ndarray:
    return np.array(mathref.quat_to_mat3(*q), dtype=float)


def smooth(x: float) -> float:
    x = float(np.clip(x, 0.0, 1.0))
    return x * x * (3.0 - 2.0 * x)


class SksReference:
    def __init__(self, layout: dict):
        self.layout = layout
        sh = json.loads((REF / "source_hierarchy.json").read_text(encoding="utf-8"))
        self.nodes = sh["variants"]["animation_prefab"]["nodes"]
        sr = json.loads((REF / "skeleton_rest_matrices.json").read_text(encoding="utf-8"))
        self.rest_bones = sr["bones"]
        self.by_name = {b["name"]: b for b in self.rest_bones.values()}
        self.by_path = {b["rel_path"]: b for b in self.rest_bones.values()}
        self.paths = {int(b["path_hash"]): b["rel_path"] for b in self.rest_bones.values() if b["path_hash"] != 0}

        env = UnityPy.load(str(CLIENT_ASSETS_BUNDLE))
        self.clips: dict[str, mathref.ClipEvaluator] = {}
        for obj in env.objects:
            if obj.type.name == "AnimationClip":
                tr = obj.read_typetree()
                self.clips[tr["m_Name"]] = mathref.ClipEvaluator(tr, self.paths)

        self.states = list(csv.DictReader((REF / "controller_states.csv").open(encoding="utf-8")))
        self.events = list(csv.DictReader((REF / "event_timeline.csv").open(encoding="utf-8")))

        self.raw_idle = self.pose("sks_idle_armed", 0.0)
        self.world_idle = self.fk(self.raw_idle)
        self.w0 = self.world_idle[WEAPON_PATH]

        self.A = np.eye(4, dtype=float)
        self.A[:3, :3] = C / SCALE
        self.H = self.A @ np.linalg.inv(self.w0)
        self.FPA = self.H.copy()
        self.FPA[:3, :3] = self.H[:3, :3] @ SX
        self.inv_fpa = np.linalg.inv(self.FPA)
        assert np.linalg.det(self.FPA[:3, :3]) > 0.0, "FPA basis must remain right-handed"

        self.palm_offsets_wb = {
            "L": np.array([0.008, 0.012, -0.012], dtype=float),
            "R": np.array([-0.016, 0.008, -0.010], dtype=float),
        }
        self.idle_local_hand = {
            side: self.A @ np.linalg.inv(self.w0) @ self.world_idle[self.by_name[f"Base Human{side}Palm"]["rel_path"]]
            for side in ("R", "L")
        }
        self.base_targets = {}
        for side in ("R", "L"):
            p0 = self.palm(self.world_idle, side)
            p0[:3, 3] += self.palm_offsets_wb[side]
            self.base_targets[side] = p0

        # Part pivots in Godot WeaponBone space
        bw = np.array(layout["body_in_weapon"], dtype=float)
        parts = layout["parts_in_body"]
        self.part_rest_w = {
            "Rig/BoltCarrier": bw + np.array(parts["SksBoltCarrier"], dtype=float),
            "trigger": bw + np.array(parts["SksTrigger"], dtype=float),
            "Rig/Magazine20": bw + np.array(parts["SksMag20"], dtype=float),
            "Rig/ReplacementMagazine": bw + np.array(parts["SksMag20"], dtype=float),
            "Rig/Cartridge": bw + np.array(parts["SksCartridge"], dtype=float),
        }

        # Rest local transforms relative to weapon bone for animated mechanical parts
        inv_w0 = np.linalg.inv(self.w0)
        self.mech_sources = {
            "Rig/BoltCarrier": self.by_name["weapon_bolt_carrier"]["rel_path"],
            "trigger": self.by_name["weapon_trigger"]["rel_path"],
            "Rig/Magazine20": self.by_name["mod_magazine"]["rel_path"],
            "Rig/ReplacementMagazine": self.by_name["mod_magazine"]["rel_path"],
            "Rig/Cartridge": self.by_name["patron_in_weapon"]["rel_path"],
        }
        self.mech_rest_u = {k: inv_w0 @ self.world_idle[rp] for k, rp in self.mech_sources.items()}

    def pose(self, name: str, time: float) -> dict:
        return self.clips[name].eval_pose(time)

    def fk(self, pose: dict) -> dict[str, np.ndarray]:
        out: dict[str, np.ndarray] = {}
        for n in self.nodes:
            rp = n["rel_path"]
            rb = self.by_path[rp]
            v = pose.get(rp, {})
            local = matrix(v.get("pos", rb["local_position"]), v.get("quat", rb["local_rotation_quat"]))
            par = n["parent_rel_path"]
            out[rp] = local if par is None else out[par] @ local
        return out

    def palm(self, world: dict[str, np.ndarray], side: str) -> np.ndarray:
        source = world[self.by_name[f"Base Human{side}Palm"]["rel_path"]]
        out = self.H @ source
        out[:3, :3] = out[:3, :3] @ CB
        out[:3, :3] *= SCALE
        return out

    def source_bone(self, pose: dict, name: str) -> tuple[np.ndarray, np.ndarray]:
        rb = self.by_name[name]
        v = pose.get(rb["rel_path"], {})
        r = rotation(v.get("quat", rb["local_rotation_quat"]))
        p = np.array(v.get("pos", rb["local_position"]), dtype=float)
        if rb["parent_rel_path"] is None or rb["parent_rel_path"] == "":
            world = self.fk(pose)[rb["rel_path"]]
            return SX @ world[:3, 3], SX @ world[:3, :3] @ CB
        return CB.T @ p, CB.T @ r @ CB

    def mech_delta(self, world: dict[str, np.ndarray], weapon: np.ndarray, key: str) -> tuple[np.ndarray, np.ndarray]:
        rp = self.mech_sources[key]
        local = np.linalg.inv(weapon) @ world[rp]
        rest = self.mech_rest_u[key]
        dp_u = local[:3, 3] - rest[:3, 3]
        dr_u = local[:3, :3] @ rest[:3, :3].T
        pos_w = self.part_rest_w[key] + (C @ dp_u) / SCALE
        rot_w = C @ dr_u @ C.T
        if key == "trigger":
            pos_w = self.part_rest_w[key].copy()
        return pos_w, quat(rot_w)

    def hold_weight(self, world: dict[str, np.ndarray], weapon: np.ndarray, side: str) -> float:
        local_hand = self.A @ np.linalg.inv(weapon) @ world[self.by_name[f"Base Human{side}Palm"]["rel_path"]]
        dist_m = float(np.linalg.norm((local_hand[:3, 3] - self.idle_local_hand[side][:3, 3]) * SCALE))
        return float(1.0 - smooth((dist_m - 0.015) / 0.045))

    def frame(self, pose: dict, weapon_motion_scale: float = 1.0, bolt_lock_hold: bool = False) -> dict:
        world = self.fk(pose)
        weapon = world[WEAPON_PATH]
        delta = self.H @ weapon @ np.linalg.inv(self.A)
        delta_rot = delta[:3, :3]
        if weapon_motion_scale != 1.0:
            # Interpolate weapon delta smoothly toward identity when desired
            pass
        desired = self.inv_fpa @ delta
        result: dict = {
            f"{SKEL}:weapon": (desired[:3, 3], quat(desired[:3, :3] / SCALE)),
            "bones": {},
        }
        for side in ("L", "R"):
            palm = self.palm(world, side)
            w_hold = self.hold_weight(world, weapon, side)
            palm[:3, 3] += w_hold * (delta_rot @ self.palm_offsets_wb[side])
            motion = np.linalg.inv(self.base_targets[side]) @ palm
            hand_key = (
                "Hands/LeftHandGrip/ReloadMotion"
                if side == "L"
                else "Hands/RightHandGrip/ClipMotion"
            )
            result[hand_key] = (motion[:3, 3], quat(motion[:3, :3]))

            upper, forearm, palm_pos = [
                SX @ world[self.by_name[f"Base Human{side}{bn}"]["rel_path"]][:3, 3]
                for bn in ("Upperarm", "Forearm1", "Palm")
            ]
            axis = palm_pos - upper
            proj = upper + axis * np.dot(forearm - upper, axis) / max(float(np.dot(axis, axis)), 1e-8)
            bend = forearm - proj
            length = float(np.linalg.norm(bend))
            pole = proj + bend / max(length, 1e-8) * max(0.35, length * 2.0)
            result[f"FirstPersonArms/{'Left' if side == 'L' else 'Right'}Elbow"] = (
                pole,
                np.array([0.0, 0.0, 0.0, 1.0]),
            )
            for bname in (
                [f"Base Human{side}Collarbone"]
                + [f"Base Human{side}Forearm{i}" for i in (2, 3)]
                + [f"Base Human{side}Digit{d}{j}" for d in range(1, 6) for j in range(1, 4)]
            ):
                p, r = self.source_bone(pose, bname)
                result["bones"][bname] = (p, quat(r))

        for key in ("Rig/BoltCarrier", "trigger", "Rig/Magazine20", "Rig/ReplacementMagazine", "Rig/Cartridge"):
            result[key] = self.mech_delta(world, weapon, key)

        if bolt_lock_hold:
            bc_pos = self.part_rest_w["Rig/BoltCarrier"] + np.array([0.0, 0.0, BOLT_CARRIER_LOCK_M])
            result["Rig/BoltCarrier"] = (bc_pos, np.array([0.0, 0.0, 0.0, 1.0]))

        return result


def blend_transform(a: tuple[np.ndarray, np.ndarray], b: tuple[np.ndarray, np.ndarray], w: float):
    p0, q0 = a
    p1, q1 = b
    qq = q1 if float(np.dot(q1, q0)) >= 0.0 else -q1
    q = q0 * (1.0 - w) + qq * w
    return p0 * (1.0 - w) + p1 * w, q / np.linalg.norm(q)


def sample_frame(times: list[float], frames: list[dict], t: float) -> dict:
    if t <= times[0]:
        return frames[0]
    if t >= times[-1]:
        return frames[-1]
    i = bisect.bisect_right(times, t) - 1
    u = (t - times[i]) / max(times[i + 1] - times[i], 1e-9)
    a, b = frames[i], frames[i + 1]
    out = {"bones": {bn: blend_transform(a["bones"][bn], b["bones"][bn], u) for bn in a["bones"]}}
    for key in a:
        if key != "bones":
            out[key] = blend_transform(a[key], b[key], u)
    return out


def transform_tracks(path: str, times: list[float], positions, quaternions, include_position: bool = True, include_rotation: bool = True):
    tracks = []
    if include_position:
        tracks.append(("position_3d", path, [v for t, p in zip(times, positions) for v in (t, 1.0, *p)]))
    if include_rotation:
        qs = []
        prev = None
        for t, q in zip(times, quaternions):
            arr = np.array(q, dtype=float)
            if prev is not None and float(np.dot(arr, prev)) < 0.0:
                arr = -arr
            prev = arr
            qs.extend((t, 1.0, *arr))
        tracks.append(("rotation_3d", path, qs))
    return tracks


def variant_str(value) -> str:
    if isinstance(value, bool):
        return "true" if value else "false"
    if isinstance(value, str):
        return json.dumps(value)
    if isinstance(value, list):
        return "[" + ", ".join(variant_str(v) for v in value) + "]"
    if isinstance(value, dict):
        return "{" + ", ".join(f"{json.dumps(k)}: {variant_str(v)}" for k, v in value.items()) + "}"
    return f(float(value))


GAMEPLAY_EVENT_METHODS = {
    "on_bolt_opened_eject",
    "on_insert_round",
    "on_internal_reload_end_chamber",
    "on_anim_mag_out",
    "on_anim_mag_in",
    "on_anim_chamber_feed",
    "rack_open",
    "rack_close",
}


def build_animation_subresource(
    name: str,
    times: list[float],
    frames: list[dict],
    events: list[tuple[float, str, list]],
    mode: str = "full",
) -> str:
    """Serialize one Godot Animation sub_resource.

    mode:
      - 'full': all targets + bones
      - 'fire_only': non-index right/left grip settling only (trigger & carrier stay owned by CogitoFirearm)
      - 'patrol_only': RDigit21..23 patrol index pose only
      - 'bolt_lock': full static pose with bolt locked at +81.191mm
    """
    tracks = []
    if mode not in ("fire_only", "patrol_only"):
        for key in frames[0]:
            if key == "bones":
                continue
            inc_pos = key != "trigger"
            inc_rot = not key.endswith("Elbow")
            tracks += transform_tracks(
                key,
                times,
                [fr[key][0] for fr in frames],
                [fr[key][1] for fr in frames],
                include_position=inc_pos,
                include_rotation=inc_rot,
            )

    for bone in frames[0]["bones"]:
        if mode == "fire_only" and ("RDigit2" in bone or "Forearm" in bone or "Collarbone" in bone):
            continue
        if mode == "patrol_only" and "RDigit2" not in bone:
            continue
        tracks += transform_tracks(
            f"{SKEL}:{bone}",
            times,
            [fr["bones"][bone][0] for fr in frames],
            [fr["bones"][bone][1] for fr in frames],
            include_position=("Collarbone" in bone) and mode not in ("fire_only", "patrol_only"),
        )

    lines = [
        f'[sub_resource type="Animation" id="Animation_{name}"]',
        f'resource_name = "{name}"',
        f"length = {f(times[-1])}",
    ]
    gameplay = [
        {"time": t, "method": method, "args": args}
        for t, method, args in sorted(events)
        if method in GAMEPLAY_EVENT_METHODS
    ]
    lines.append("metadata/gameplay_events = " + variant_str(gameplay))
    for i, (typ, path, values) in enumerate(tracks):
        lines += [
            f'tracks/{i}/type = "{typ}"',
            f'tracks/{i}/path = NodePath("{path}")',
            f"tracks/{i}/interp = 1",
            f"tracks/{i}/keys = PackedFloat32Array(" + ", ".join(f(v) for v in values) + ")",
        ]
    if events:
        i = len(tracks)
        ev_sorted = sorted(events)
        times_str = ", ".join(f(t) for t, _, _ in ev_sorted)
        trans_str = ", ".join("1" for _ in ev_sorted)
        vals_str = variant_str([{"method": m, "args": a} for _, m, a in ev_sorted])
        lines += [
            f'tracks/{i}/type = "method"',
            f'tracks/{i}/path = NodePath(".")',
            f'tracks/{i}/keys = {{"times": PackedFloat32Array({times_str}), "transitions": PackedFloat32Array({trans_str}), "values": {vals_str}}}',
        ]
    return "\n".join(lines)


def write_grip_pose(path: Path, rotations_16: list[np.ndarray]) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    rot_strs = ", ".join(
        "Quaternion(" + ", ".join(f(float(v)) for v in q) + ")" for q in rotations_16
    )
    content = (
        '[gd_resource type="Resource" script_class="FirearmGripPose" format=3]\n\n'
        '[ext_resource type="Script" path="res://Scripts/Weapons/Helpers/firearm_grip_pose.gd" id="1_grip"]\n\n'
        "[resource]\n"
        'script = ExtResource("1_grip")\n'
        f"rotations = Array[Quaternion]([{rot_strs}])\n"
    )
    path.write_text(content, encoding="utf-8")


def main() -> None:
    PORT.mkdir(parents=True, exist_ok=True)
    layout = json.loads((PORT / "parts_layout.json").read_text(encoding="utf-8"))
    ref = SksReference(layout)

    # Clip specifications: (clip_name, state_full_name, extra_opts)
    # Note settle_to_ready controls whether a smooth 0.12s return to idle is appended.
    clip_specs = {
        "ready": {"segs": [("sks_idle_armed", "Hands.IDLE")], "mode": "static", "settle": False},
        "bolt_open_idle": {"segs": [("sks_idle_armed", "Hands.IDLE")], "mode": "bolt_lock", "settle": False},
        "patrol_finger": {"segs": [("sks_patrol", "Hands.PATROL")], "mode": "patrol_only", "settle": False},
        "fire_pose": {"segs": [("sks_fire", "Hands.FIRE")], "mode": "fire_only", "settle": False},
        "dry_fire": {"segs": [("sks_fire_dry", "Hands.DRY FIRE")], "mode": "full", "settle": True},
        "equip": {"segs": [("sks_out_to_idle", "Hands.OUT TO IDLE")], "mode": "full", "settle": True},
        "unequip": {"segs": [("sks_idle_to_out", "Hands.IDLE TO OUT")], "mode": "full", "settle": False},
        "chamber": {"segs": [("sks_misfire", "Hands.RECHAMBER")], "mode": "full", "settle": True},
        "reload_off_catch": {"segs": [("sks_reload_off_catch", "Hands.RELOAD OFF CATCH")], "mode": "full", "settle": True},
        "internal_reload_start": {"segs": [("sks_reload_loop_start", "Hands.RELOAD START INTERNAL")], "mode": "full", "settle": False},
        "internal_reload_start_catch": {"segs": [("sks_reload_loop_start_catch", "Hands.RELOAD START INTERNAL ON CATCH")], "mode": "full", "settle": False},
        "internal_reload_insert": {"segs": [("sks_reload_loop", "Hands.RELOAD IN INTERNAL")], "mode": "full", "settle": False},
        "internal_reload_end": {"segs": [("sks_reload_loop_end", "Hands.RELOAD END INTERNAL")], "mode": "full", "settle": True},
        "reload": {"segs": [("sks_mag_out_1", "Hands.RELOAD OUT"), ("sks_mag_in_1", "Hands.RELOAD IN")], "mode": "full", "settle": True},
        "reload_empty": {
            "segs": [
                ("sks_reload_catch_start", "Hands.RELOAD CATCH START"),
                ("sks_mag_out_catch_1", "Hands.MAG OUT CATCH"),
                ("sks_mag_in_catch_1", "Hands.MAG IN CATCH"),
                ("sks_reload_off_catch", "Hands.RELOAD OFF CATCH"),
            ],
            "mode": "full",
            "settle": True,
        },
    }

    blocks: list[str] = []
    timeline_report: dict = {}

    for name, spec in clip_specs.items():
        segs = spec["segs"]
        mode = spec["mode"]
        is_static = mode in ("static", "bolt_lock") or name == "patrol_finger"
        bolt_lock_hold = mode == "bolt_lock"

        frames: list[dict] = []
        times: list[float] = []
        events: list[tuple[float, str, list]] = []
        spans: list[dict] = []
        offset = 0.0

        mag_out_times: list[float] = []
        mag_out_frames: list[tuple[np.ndarray, np.ndarray]] = []
        mag_in_start_t = 0.0
        mag_in_hide_t = None

        for ci, (clip_name, state_name) in enumerate(segs):
            source = ref.clips[clip_name]
            state_row = next(r for r in ref.states if r["full_name"] == state_name)
            speed = float(state_row["speed"])
            duration = 0.05 if is_static else (source.duration / speed)
            overlap = min(0.08, duration / 4.0) if ci > 0 else 0.0
            start = offset - overlap
            end = start + duration
            count = 2 if is_static else max(2, math.ceil(duration * 60.0))
            new_times = [start + duration * k / count for k in range(count + 1)]
            # Keep BoltCarrier locked open on catch-start / mag-out / mag-in until off-catch releases it.
            seg_bolt_lock_hold = bolt_lock_hold or (name == "reload_empty" and ci < 3)
            seg_frames = [
                ref.frame(
                    ref.pose(clip_name, 0.0 if is_static else source.duration * k / count),
                    bolt_lock_hold=seg_bolt_lock_hold,
                )
                for k in range(count + 1)
            ]

            if name in ("reload", "reload_empty") and (
                (name == "reload" and ci == 0) or (name == "reload_empty" and ci == 1)
            ):
                mag_out_times = list(new_times)
                mag_out_frames = [fr["Rig/Magazine20"] for fr in seg_frames]
            if name == "reload" and ci == 1:
                mag_in_start_t = start
            if name == "reload_empty" and ci == 2:
                mag_in_start_t = start

            if ci > 0:
                old_times, old_frames = times, frames
                keep = [idx for idx, tv in enumerate(old_times) if tv < start - 1e-8]
                frames = [old_frames[idx] for idx in keep]
                times = [old_times[idx] for idx in keep]
                for tv, fr in zip(new_times, seg_frames):
                    if tv >= start + overlap:
                        break
                    w = smooth((tv - start) / max(overlap, 1e-6))
                    old = sample_frame(old_times, old_frames, tv)
                    for key in fr:
                        if key == "bones":
                            for b, pair in list(fr["bones"].items()):
                                fr["bones"][b] = blend_transform(old["bones"][b], pair, w)
                        else:
                            fr[key] = blend_transform(old[key], fr[key], w)

            frames.extend(seg_frames)
            times.extend(new_times)
            offset = end
            spans.append(
                {
                    "clip": clip_name,
                    "state": state_name,
                    "speed": speed,
                    "start": round(start, 5),
                    "duration": round(duration, 5),
                    "overlap": round(overlap, 5),
                }
            )

            if is_static or name == "fire_pose":
                continue

            # Parse EventTimeline entries for this (state, clip)
            saw_add_ammo_in_mag = False
            saw_show_ammo = False
            for ev in ref.events:
                if ev["state"] != state_name:
                    continue
                clip_choices = [c.strip() for c in ev["clip_list"].split("|")]
                if clip_name not in clip_choices:
                    continue
                t_ev = start + float(ev["norm_time"]) * duration
                fn = ev["function"]
                arg = ev["arg"]

                if fn == "Sound":
                    events.append((t_ev, "play_reload_foley", [arg]))
                elif fn == "ShellEject":
                    if name == "chamber":
                        events.append((t_ev, "rack_open", []))
                    elif name in ("internal_reload_start", "reload"):
                        events.append((t_ev, "on_bolt_opened_eject", []))
                elif fn == "AddAmmoInChamber":
                    if name in ("chamber", "reload_off_catch"):
                        events.append((t_ev, "rack_close", []))
                    elif name == "internal_reload_end":
                        events.append((t_ev, "on_internal_reload_end_chamber", []))
                    elif name in ("reload", "reload_empty"):
                        events.append((t_ev, "on_anim_chamber_feed", []))
                elif fn == "MagOut" and name in ("reload", "reload_empty"):
                    events.append((t_ev, "on_anim_mag_out", []))
                elif fn == "MagIn" and name in ("reload", "reload_empty"):
                    events.append((t_ev, "on_anim_mag_in", []))
                elif fn in ("MagShow", "MagHide") and name in ("reload", "reload_empty"):
                    if fn == "MagHide":
                        mag_in_hide_t = t_ev + 0.15
                        events.append((mag_in_hide_t, "set_reload_magazine", [False]))
                    else:
                        events.append((t_ev, "set_reload_magazine", [True]))
                elif fn == "ShowAmmo" and name == "internal_reload_insert":
                    saw_show_ammo = True
                    events.append((t_ev, "set_cartridge_visible", [arg.lower() == "true"]))
                elif fn == "AddAmmoInMag" and name == "internal_reload_insert":
                    saw_add_ammo_in_mag = True
                    events.append((t_ev, "on_insert_round", []))
                    events.append((min(duration - 0.02, t_ev + 0.09), "set_cartridge_visible", [False]))

            if name == "internal_reload_insert":
                if not saw_show_ammo:
                    events.append((0.04, "set_cartridge_visible", [True]))
                if not saw_add_ammo_in_mag:
                    events.append((0.5065, "on_insert_round", []))
                    events.append((0.596, "set_cartridge_visible", [False]))

        # Align SksCartridge arc to the low-poly SksBody open breech (Z in [-0.514, -0.433], top rim Y=+0.052)
        # so the 7.62x39 round clears the receiver wall visibly above the breech before pressing into the mag well.
        if name == "internal_reload_insert":
            for idx, tv in enumerate(times):
                p_cur, q_cur = frames[idx]["Rig/Cartridge"]
                w_in = smooth((tv - 0.16) / 0.18)
                w_seat = smooth((tv - 0.38) / 0.16)
                dy = w_in * (0.024 * (1.0 - w_seat) + 0.014 * w_seat)
                dz = w_in * (-0.038)
                frames[idx]["Rig/Cartridge"] = (p_cur + np.array([0.0, dy, dz]), q_cur)

        if name in ("reload", "reload_empty"):
            events.append((0.0, "begin_reload_visual", []))

        # For mag swap clips, keep outgoing Mag20 on its drop path after MagOut segment finishes
        if name in ("reload", "reload_empty") and mag_out_times:
            t1 = mag_out_times[-1]
            p1, q1 = mag_out_frames[-1]
            v1 = (p1 - mag_out_frames[-2][0]) / max(t1 - mag_out_times[-2], 1e-6)
            gravity = np.array([0.0, -9.8, 0.0])
            hide_limit = (mag_in_hide_t or (t1 + 0.25)) + 0.05
            rest_mag = ref.frame(ref.raw_idle)["Rig/Magazine20"]
            for idx, tv in enumerate(times):
                if tv <= t1:
                    k = max(0, min(len(mag_out_times) - 2, bisect.bisect_right(mag_out_times, tv) - 1))
                    u = max(0.0, min(1.0, (tv - mag_out_times[k]) / max(mag_out_times[k + 1] - mag_out_times[k], 1e-9)))
                    frames[idx]["Rig/Magazine20"] = blend_transform(mag_out_frames[k], mag_out_frames[k + 1], u)
                elif tv <= hide_limit:
                    dt_drop = tv - t1
                    frames[idx]["Rig/Magazine20"] = (p1 + v1 * dt_drop + 0.5 * gravity * dt_drop * dt_drop, q1)
                else:
                    frames[idx]["Rig/Magazine20"] = rest_mag
            # Hold ReplacementMagazine at pouch start until incoming segment begins
            in_start_pose = sample_frame(times, frames, mag_in_start_t)["Rig/ReplacementMagazine"]
            for idx, tv in enumerate(times):
                if tv < mag_in_start_t:
                    frames[idx]["Rig/ReplacementMagazine"] = in_start_pose

        if spec["settle"]:
            frames.append(ref.frame(ref.raw_idle))
            times.append(offset + 0.12)

        anim_mode = "full" if mode in ("static", "bolt_lock") else mode
        blocks.append(build_animation_subresource(name, times, frames, events, mode=anim_mode))
        timeline_report[name] = {
            "duration": round(times[-1], 4),
            "segments": spans,
            "events": [[round(t, 4), m, a] for t, m, a in sorted(events)],
        }

    # Write sks_core_animations.tres
    anim_out = ROOT / "Assets/Weapons/FirstPersonArms/sks_core_animations.tres"
    anim_out.parent.mkdir(parents=True, exist_ok=True)
    header = '[gd_resource type="AnimationLibrary" format=3]\n\n'
    mappings = ",\n".join(f'&"{n}": SubResource("Animation_{n}")' for n in clip_specs)
    anim_out.write_text(
        header + "\n\n".join(blocks) + "\n\n[resource]\n_data = {\n" + mappings + "\n}\n",
        encoding="utf-8",
    )

    # Write grip poses (sks_left_support.tres, sks_right_grip.tres, sks_left_magazine.tres)
    grips_dir = ROOT / "Assets/Weapons/FirstPersonArms/Grips"
    idle_pose = ref.raw_idle
    mag_pose = ref.pose("sks_mag_in_1", 1.4531)  # MagIn contact pose
    for side, pose_dict, fname in (
        ("L", idle_pose, "sks_left_support.tres"),
        ("R", idle_pose, "sks_right_grip.tres"),
        ("L", mag_pose, "sks_left_magazine.tres"),
    ):
        bnames = [f"Base Human{side}Palm"] + [
            f"Base Human{side}Digit{d}{j}" for d in range(1, 6) for j in range(1, 4)
        ]
        rots = [quat(ref.source_bone(pose_dict, bn)[1]) for bn in bnames]
        write_grip_pose(grips_dir / fname, rots)

    # Copy all needed SKS WAVs into Assets/SFX/Firearm/SKS/
    sfx_dir = ROOT / "Assets/SFX/Firearm/SKS"
    sfx_dir.mkdir(parents=True, exist_ok=True)
    wav_mapping = {
        "Body": "sks_fire_close.wav",
        "BodySilenced": "sks_fire_silenced_close.wav",
        "Draw": "weap_in.wav",
        "Holster": "weap_out.wav",
        "BoltOut": "sks_slider_up.wav",
        "BoltIn": "sks_slider_down.wav",
        "BoltOnCatch": "longweapon_jam_rattle2.wav",
        "BoltForward": "sks_slider_catch.wav",
        "HandleOut": "weap_bolt_handle_out.wav",
        "HandleIn": "weap_bolt_handle_in.wav",
        "HandOn": "hand_grip4.wav",
        "HandOnHard": "hand_grip7.wav",
        "HandOff": "hand_grip3.wav",
        "MagOut": "sks_mag_out.wav",
        "MagIn": "sks_mag_in.wav",
        "Button": "weap_magrelease_button.wav",
        "ShaftLock": "sks_magrelease_button.wav",
        "MagPullOut": "generic_mag_pouch_out1.wav",
        "MagSbrosnik": "generic_mag_pouch_in1.wav",
        "RoundIn": "mosin_round_load1.wav",
        "RoundIn2": "mosin_round_load2.wav",
        "RoundIn3": "mosin_round_load3.wav",
        "RoundIn4": "mosin_round_load4.wav",
        "RoundIn5": "mosin_round_load5.wav",
        "RoundInChamber": "ak74_round_in_chamber.wav",
        "DryFire": "weap_trigger_empty.wav",
        "GunFlip": "weapon_generic_rifle_spin2.wav",
    }
    audio_res_paths: dict[str, str] = {}
    for cue, wav_name in wav_mapping.items():
        src_wav = REF / "audio" / wav_name
        assert src_wav.is_file(), f"Missing extracted WAV: {src_wav}"
        dst_wav = sfx_dir / wav_name
        shutil.copyfile(src_wav, dst_wav)
        audio_res_paths[cue] = f"res://Assets/SFX/Firearm/SKS/{wav_name}"

    # Export SKS idle arm pose + calibration.json for sks.tscn assembly
    idle_frame = ref.frame(ref.raw_idle)
    # Build complete initial skeleton bone transforms (0..45) for SKS in Tarkov Spear Arms skeleton order
    # so sks.tscn sits in exact SKS idle armed rest pose even before Play.
    skel_pose_godot: dict[str, dict] = {}
    for side in ("L", "R"):
        for bn in (
            [f"Base Human{side}Collarbone", f"Base Human{side}Upperarm", f"Base Human{side}Forearm1",
             f"Base Human{side}Forearm2", f"Base Human{side}Forearm3", f"Base Human{side}Palm"]
            + [f"Base Human{side}Digit{d}{j}" for d in range(1, 6) for j in range(1, 4)]
        ):
            p, r = ref.source_bone(ref.raw_idle, bn)
            q = quat(r)
            skel_pose_godot[bn] = {"pos": [round(float(x), 8) for x in p], "quat": [round(float(x), 8) for x in q]}

    assert np.max(np.abs(idle_frame[f"{SKEL}:weapon"][0] - ref.inv_fpa[:3, 3])) < 1e-5
    assert np.linalg.norm(idle_frame["Hands/RightHandGrip/ClipMotion"][0]) < 1e-6
    assert np.linalg.norm(idle_frame["Hands/LeftHandGrip/ReloadMotion"][0]) < 1e-6

    cal = {
        "scale": SCALE,
        "bolt_carrier_max_m": BOLT_CARRIER_MAX_M,
        "bolt_carrier_lock_m": BOLT_CARRIER_LOCK_M,
        "first_person_arms_transform": ref.FPA.tolist(),
        "inv_fpa_weapon_bone": ref.inv_fpa.tolist(),
        "hand_grips": {side: ref.base_targets[side].tolist() for side in ("L", "R")},
        "elbows_fpa": {
            "R": idle_frame["FirstPersonArms/RightElbow"][0].tolist(),
            "L": idle_frame["FirstPersonArms/LeftElbow"][0].tolist(),
        },
        "part_rest_in_weapon": {k: v.tolist() for k, v in ref.part_rest_w.items()},
        "skeleton_rest_bones": skel_pose_godot,
        "audio": audio_res_paths,
        "animations": timeline_report,
    }
    (PORT / "calibration.json").write_text(json.dumps(cal, indent=2) + "\n", encoding="utf-8")

    print(
        json.dumps(
            {
                "clips": len(clip_specs),
                "audio_files": len(set(audio_res_paths.values())),
                "det_fpa": round(float(np.linalg.det(ref.FPA[:3, :3])), 6),
                "durations": {k: v["duration"] for k, v in timeline_report.items()},
            },
            indent=2,
        )
    )


if __name__ == "__main__":
    main()
