"""Retarget local SPEAR reference samples onto the captured, authored Godot fit."""
import bisect
import csv
import gzip
import json
import math
from pathlib import Path

PROJECT = Path(__file__).resolve().parents[1]
WORK = PROJECT.parent / "output/eft-firearm"
SOURCE = WORK / "spear-reference-20261113"
FIT = json.loads((WORK / "spear-core-port/calibration.json").read_text())
SK = "FirstPersonArms/Model/FirstPersonArms/Skeleton3D"


def add(a, b): return [x + y for x, y in zip(a, b)]
def sub(a, b): return [x - y for x, y in zip(a, b)]
def mul(a, b):
    x, y, z, w = a; X, Y, Z, W = b
    return [w*X+x*W+y*Z-z*Y, w*Y-x*Z+y*W+z*X,
            w*Z+x*Y-y*X+z*W, w*W-x*X-y*Y-z*Z]
def inv(q): return [-q[0], -q[1], -q[2], q[3]]
def rotate(q, p): return mul(mul(q, [*p, 0]), inv(q))[:3]
def compose(a, b): return {"p": add(a["p"], rotate(a["q"], b["p"])), "q": mul(a["q"], b["q"])}
def inverse(a): return {"q": inv(a["q"]), "p": rotate(inv(a["q"]), [-v for v in a["p"]])}
def blend(a, b, t):
    q = b["q"] if sum(x*y for x,y in zip(a["q"],b["q"])) >= 0 else [-v for v in b["q"]]
    q = [x+(y-x)*t for x,y in zip(a["q"], q)]
    length = math.sqrt(sum(v*v for v in q))
    return {"p": [x+(y-x)*t for x,y in zip(a["p"],b["p"])], "q": [v/length for v in q]}
def source_euler(values):
    # Composition calibrated against serialized local quaternions, not inferred from binding attribute 4.
    x,y,z = [math.radians(v)*0.5 for v in values]
    return mul([0,0,math.sin(z),math.cos(z)], mul([0,math.sin(y),0,math.cos(y)], [math.sin(x),0,0,math.cos(x)]))
def weapon_vector(p): return [p[0], p[2], p[1]]
def weapon_quaternion(q): return [-q[0], -q[2], -q[1], q[3]]
def bone_quaternion(q):
    # The imported armature uses (-X,-Z,Y), as recorded by the Blender rig builder.
    return [q[0], q[2], -q[1], q[3]]

def catch_quaternion(q):
    # The low-poly catch has a separately fitted hinge, not the armature's local axes.
    return [q[0], -q[1], -q[2], q[3]]


source = json.loads((SOURCE / "metadata/source-transforms.json").read_text())
transforms, names = source["transforms"], source["names"]
rest = {}
def visit(key, path):
    node = transforms[str(key)]
    rest[path] = {"p": [node["m_LocalPosition"][a] for a in "xyz"],
                  "q": [node["m_LocalRotation"][a] for a in "xyzw"]}
    for child in node["m_Children"]:
        child = str(child["m_PathID"])
        name = names[str(transforms[child]["m_GameObject"]["m_PathID"])]
        visit(child, path + "/" + name if path else name)
root = next(k for k,v in transforms.items() if v["m_Father"]["m_PathID"] == 0
            and names[str(v["m_GameObject"]["m_PathID"])] == "weapon_sig_mcx_spear_68x51_animation")
visit(root, "")
paths = {p.rsplit("/",1)[-1]:p for p in rest}
clips = {}
def clip(name):
    if name not in clips:
        with gzip.open(SOURCE / f"animations/{name}.tracks.json.gz", "rt") as stream:
            data = json.load(stream)
        data["lookup"] = {(t["path"], t["attribute"]):t["values"] for t in data["tracks"]}
        clips[name] = data
    return clips[name]


def sample(name, time):
    data = clip(name); times = data["times"]
    i = min(len(times)-1, max(0, bisect.bisect_right(times,time)-1))
    j = min(i+1,len(times)-1)
    t = (time-times[i])/(times[j]-times[i]) if j != i else 0
    local, world = {}, {}
    for path, base in rest.items():
        position = data["lookup"].get((path,1))
        eulers = data["lookup"].get((path,4))
        rotations = data["lookup"].get((path,2))
        a = {"p": position[i] if position else base["p"],
             "q": source_euler(eulers[i]) if eulers else rotations[i] if rotations else base["q"]}
        b = {"p": position[j] if position else base["p"],
             "q": source_euler(eulers[j]) if eulers else rotations[j] if rotations else base["q"]}
        local[path] = blend(a,b,t)
        parent = path.rpartition("/")[0]
        world[path] = compose(world[parent],local[path]) if path else local[path]
    return local, world


idle_local, idle_world = sample("spear_idle_armed",0)
for name in ["Base HumanLUpperarm", "Base HumanLPalm", "Base HumanRUpperarm", "Base HumanRPalm", "weapon", "Bend_Goal_Left", "Bend_Goal_Right"]:
    q, reference = idle_local[paths[name]]["q"], rest[paths[name]]["q"]
    assert abs(sum(a*b for a,b in zip(q,reference))) > 0.9999999, name
weapon_idle_inverse = inverse(idle_world[paths["weapon"]])
idle_relative = {n: compose(weapon_idle_inverse,idle_world[p]) for n,p in paths.items()}
identity = {"p":[0,0,0], "q":[0,0,0,1]}
nodes = FIT["nodes"]
right_path = "Hands/RightHandGrip/ClipMotion"
left_path = "Hands/LeftHandGrip/ReloadMotion"
rig_inverse = inverse(FIT["skeleton"])
weapon_parent = FIT["bones"][FIT["bones"]["weapon"]["parent"]]["global"]
weapon_parent_inverse = inverse(compose(rig_inverse,weapon_parent))
pivot = nodes["Hands/RightHandGrip/Hand"]["p"]


def _smooth_window(time_s: float, fade_in_start: float, hold_start: float, hold_end: float, fade_out_end: float) -> float:
    if time_s <= fade_in_start or time_s >= fade_out_end:
        return 0.0
    if hold_start <= time_s <= hold_end:
        return 1.0
    t = (time_s - fade_in_start) / (hold_start - fade_in_start) if time_s < hold_start else (fade_out_end - time_s) / (fade_out_end - hold_end)
    return t * t * (3.0 - 2.0 * t)


def _left_contact_offset(name: str, time_s: float) -> list[float]:
    if name == "spear_reload_charge_0_to_idle":
        weight = _smooth_window(time_s, 0.30, 0.48, 0.80, 1.02)
        return [v * weight for v in (-0.0006, 0.0164, 0.0049)]
    if name == "spear_reload_catch_0_to_idle":
        weight = _smooth_window(time_s, 0.15, 0.30, 0.62, 0.85)
        return [v * weight for v in (0.0085, 0.0004, 0.0067)]
    return [0.0, 0.0, 0.0]


def retarget(name, time, bolt_open=False):
    local, world = sample(name,time)
    weapon = compose(weapon_idle_inverse,world[paths["weapon"]])
    root_q = weapon_quaternion(weapon["q"])
    root_motion = {"p":add(weapon_vector(weapon["p"]), sub(pivot,rotate(root_q,pivot))), "q":root_q}
    relative = {n:compose(inverse(world[paths["weapon"]]),world[paths[n]]) for n in
                ["weapon_L_IK_marker","weapon_R_IK_marker","Bend_Goal_Left","Bend_Goal_Right","mod_magazine","mod_charge","weapon_bolt"]}
    if bolt_open:
        _, catch_world = sample("spear_reload_catch_0_to_idle", 0)
        relative["weapon_bolt"] = compose(inverse(catch_world[paths["weapon"]]), catch_world[paths["weapon_bolt"]])
    def fitted(source_name, base):
        source_pose, source_idle = relative[source_name], idle_relative[source_name]
        delta = weapon_quaternion(mul(source_pose["q"],inv(source_idle["q"])))
        return compose(root_motion,{"p":add(base["p"], weapon_vector(sub(source_pose["p"],source_idle["p"]))),
                                    "q":mul(delta,base["q"])})
    result = {}
    for side, letter, hand_path, parent_path, motion_path in [
        ("Left","L","Hands/LeftHandGrip/ReloadMotion/Hand","Hands/LeftHandGrip",left_path),
        ("Right","R","Hands/RightHandGrip/Hand","Hands/RightHandGrip",right_path)]:
        desired = fitted(f"weapon_{letter}_IK_marker",nodes[hand_path])
        if side == "Left":
            desired = {"p": add(desired["p"], rotate(root_motion["q"], _left_contact_offset(name, time))), "q": desired["q"]}
        motion = compose(compose(inverse(nodes[parent_path]),desired),inverse(nodes[hand_path]["local"]))
        result[motion_path] = motion
        result[f"Hands/{side}HandGrip/GripReference"] = compose(inverse(nodes[parent_path]),compose(root_motion,nodes[hand_path]))
        pole_path = f"FirstPersonArms/{side}Elbow"
        desired = fitted("Bend_Goal_"+side,nodes[pole_path])
        result[f"FirstPersonArms/{side}ElbowMotion"] = compose(compose(inverse(nodes["FirstPersonArms"]),desired),inverse(nodes[pole_path]["local"]))
    for source_name, path in [("mod_magazine","WeaponControls/MagazineBone/Magazine"),
                              ("mod_charge","WeaponControls/ChargingHandleBone/ChargingHandle"),
                              ("weapon_bolt","WeaponControls/BoltBone/Bolt")]:
        result[path] = fitted(source_name,nodes[path])
    result[SK+":weapon"] = compose(weapon_parent_inverse,compose(rig_inverse,compose(root_motion,FIT["bones"]["weapon"]["global"])))
    for bone, base in FIT["bones"].items():
        if "Digit" not in bone and "Forearm2" not in bone and "Forearm3" not in bone and bone != "mod_catch": continue
        path = paths[bone]
        convert = catch_quaternion if bone == "mod_catch" else bone_quaternion
        delta = mul(inv(convert(idle_local[path]["q"])),convert(local[path]["q"]))
        result[SK+":"+bone] = {"p":base["local"]["p"], "q":mul(base["local"]["q"],delta)}
    return result


# shortcut: baseline SpeedReload=1; add skill/ergonomic speed when that gameplay system exists.
start = ("spear_hands_out_half_1",1.25,"Hands.RELOAD START")
out = ("spear_mag_out_0",1,"Hands.RELOAD OUT")
insert = ("spear_mag_in_0",1,"Hands.RELOAD IN")
catch = ("spear_reload_catch_0_to_idle",1.05,"Hands.RELOAD CATCH TO IDLE")
charge = ("spear_reload_charge_0_to_idle",1,"Hands.RELOAD CHARGE TO IDLE")
plans = {"ready":[("spear_idle_armed",1,"Hands.IDLE")],
         "catch_idle_on":[("spear_on_catch",1,"Hands.ON CATCH")],
         "patrol_finger":[("spear_patrol",1,"Hands.PATROL")],
         "equip":[("spear_out_to_idle",1,"Hands.OUT TO IDLE")],
         "unequip":[("spear_idle_to_out",1,"Hands.IDLE TO OUT")],
         "fire_pose":[("spear_fire",13,"Hands.FIRE")],
         "dry_fire":[("spear_dry_fire",1,"Hands.DRY FIRE")],
         "reload":[start,out,insert,("spear_hands_in_half_2",1,"Hands.RELOAD END")],
         "reload_empty":[start,out,insert,catch],
         "reload_charge":[start,out,insert,charge],
         "reload_no_mag":[("spear_hands_out",1.1,"Hands.RELOAD START EMPTY"),insert,charge],
         "reload_no_mag_catch":[("spear_hands_out",1.1,"Hands.RELOAD START EMPTY"),insert,catch],
         "reload_no_mag_tactical":[("spear_hands_out",1.1,"Hands.RELOAD START EMPTY"),insert,("spear_hands_in_half_2",1,"Hands.RELOAD END")],
         "chamber":[charge],
         "slide_release":[catch]}
events = list(csv.DictReader((SOURCE/"metadata/event_timeline.csv").open(encoding="utf-8-sig")))
methods = {"MagOut":"on_anim_mag_out", "MagHide":"hide_reload_magazine", "MagShow":"show_reload_magazine",
           "MagIn":"on_anim_mag_in", "OffBoltCatch":"release_reload_bolt", "AddAmmoInChamber":"on_anim_chamber_feed"}
sounds = {"HandOff":"hand_off","HandOn":"hand_on","Button":"button","MagOut":"mag_out",
          "MagIn":"mag_in","MagRattle":"mag_rattle","ShaftLock":"shaft_lock","MagPullIn":"pouch_in",
          "MagPullOut":"pouch_out","HandleOpen":"handle_out","HandleClose":"handle_in",
          "BoltOut":"bolt_out","BoltIn":"bolt_in","BoltCatchButton":"bolt_catch",
          "Draw":"draw","Holster":"holster","DryFire":"dry_fire"}
animations = {}; manifest = {}
for name, phases in plans.items():
    if name in ("ready", "catch_idle_on", "patrol_finger"):
        pose = retarget("spear_idle_armed", 0)
        if name == "catch_idle_on":
            catch_pose = retarget("spear_on_catch", 0)
            pose[SK + ":mod_catch"] = catch_pose[SK + ":mod_catch"]
        elif name == "patrol_finger":
            patrol_pose = retarget("spear_patrol", 0)
            for finger_bone in ("Base HumanRDigit21", "Base HumanRDigit22", "Base HumanRDigit23"):
                pose[SK + ":" + finger_bone] = patrol_pose[SK + ":" + finger_bone]
        frames = [(0, pose)]; cues = []; commits = []; offset = 0.01
        animations[name]=(frames,cues,commits,offset)
        manifest[name]={"length":offset,"phases":[p[0] for p in phases],"events":[]}
        continue
    frames=[]; cues=[]; commits=[]; offset=0; previous=None
    for clip_name,speed,state in phases:
        duration=clip(clip_name)["times"][-1]/speed
        steps=max(1,math.ceil(duration*60))
        for index in range(steps+1):
            t=duration*index/steps
            pose=retarget(clip_name,t*speed, catch in phases and clip_name != catch[0])
            if previous and t<0.08:
                pose={path:blend(previous[path],value,t/0.08) for path,value in pose.items()}
            frames.append((offset+t,pose))
        previous=pose
        for event in events:
            if event["state"]!=state or event["enabled"]!="1": continue
            time=offset+float(event["normalized_time"])*duration
            function=event["function"]
            if function in methods:
                cues.append((time,methods[function],[])); commits.append({"time":time,"method":methods[function]})
            elif function=="Sound" and event["sound_parameter"] in sounds:
                cues.append((time,"play_reload_foley",[sounds[event["sound_parameter"]]]))
        offset+=duration
    if name != "unequip":
        # Finish on the authored ready pose, with a short settle after the source clip.
        final=retarget("spear_idle_armed",0)
        frames.append((offset+0.08,final)); offset+=0.08
    if name == "fire_pose":
        cues, commits = [], []  # Shot mechanics and audio already run through the shared firearm.
    animations[name]=(frames,sorted(cues),commits,offset)
    manifest[name]={"length":offset,"phases":[p[0] for p in phases],"events":sorted(commits,key=lambda e:e["time"])}


def floats(values): return ", ".join(format(v,".9g") for v in values)
def text(value): return json.dumps(value,ensure_ascii=False)
lines=['[gd_resource type="AnimationLibrary" format=3]', '']
for name,(frames,cues,commits,length) in animations.items():
    lines += [f'[sub_resource type="Animation" id="Animation_{name}"]',f'resource_name = {text(name)}',f'length = {length:.9g}']
    track=0
    for path in frames[0][1]:
        if name in ("fire_pose", "dry_fire", "patrol_finger") and (path.startswith("WeaponControls/") or (name in ("fire_pose", "dry_fire") and "RDigit2" in path) or (name in ("dry_fire", "patrol_finger") and path.endswith(":mod_catch"))): continue
        for kind,field in [("position_3d","p"),("rotation_3d","q")]:
            if ":Base Human" in path and field=="p": continue
            values=[]; last=None
            for time,pose in frames:
                value=pose[path][field]
                if field=="q" and last and sum(a*b for a,b in zip(last,value))<0: value=[-v for v in value]
                last=value
                values += [time,1,*value]
            lines += [f'tracks/{track}/type = "{kind}"',f'tracks/{track}/path = NodePath({text(path)})',
                      f'tracks/{track}/interp = 1', f'tracks/{track}/keys = PackedFloat32Array({floats(values)})']
            track+=1
    if cues:
        values=[f'{{"method": &{text(method)}, "args": [{", ".join(text(a) for a in args)}]}}' for t,method,args in cues]
        lines += [f'tracks/{track}/type = "method"',f'tracks/{track}/path = NodePath(".")',
                  f'tracks/{track}/keys = {{"times": PackedFloat32Array({floats(t for t,m,a in cues)}), "transitions": PackedFloat32Array({floats(1 for _ in cues)}), "values": [{", ".join(values)}]}}']
    lines += [f'metadata/source_phases = {text(manifest[name]["phases"])}',
              'metadata/gameplay_events = ['+', '.join(f'{{"time":{e["time"]:.9g}, "method":{text(e["method"])}}}' for e in sorted(commits,key=lambda e:e["time"]))+']','']
lines += ['[resource]','_data = {',',\n'.join(f'&{text(name)}: SubResource("Animation_{name}")' for name in animations),'}','']
destination=PROJECT/"Assets/Weapons/FirstPersonArms/spear_core_animations.tres"
assert all(math.isfinite(v) for frames,_,_,_ in animations.values() for _,pose in frames for tr in pose.values() for f in tr.values() for v in f)
destination.write_text('\n'.join(lines),encoding="utf-8")
(WORK/"spear-core-port/timeline.json").write_text(json.dumps(manifest,indent=2))
print(json.dumps({"library":str(destination),"animations":manifest,"idle_calibration_verified":True}))
