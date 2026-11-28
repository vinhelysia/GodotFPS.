"""Build split MP-153 part GLBs from D:/Blender/low-poly-mp-153/source/mp153.blend.

Run via Blender 5.1 CLI:
  "C:/Program Files/Blender Foundation/Blender 5.1/blender.exe" \
    --background --factory-startup "D:/Blender/low-poly-mp-153/source/mp153.blend" \
    --python "D:/Decompile/godot-fps-cogito-master/tools/build_mp153_parts_glb.py"

Outputs metric 1:1 Godot WeaponBone-aligned GLBs (+X right, +Y up, -Z forward/muzzle)
into Scene/Weapons/Firearms/Shotgun/MP-153/Models/.
"""
from __future__ import annotations

import json
import math
from pathlib import Path

import bpy
import bmesh
from mathutils import Vector


ROOT = Path(__file__).resolve().parents[1]
BLEND_PATH = Path(r"D:\Blender\low-poly-mp-153\source\mp153.blend")
MODELS_DIR = ROOT / "Scene" / "Weapons" / "Firearms" / "Shotgun" / "MP-153" / "Models"
PORT_DIR = ROOT.parent / "output" / "eft-firearm" / "mp153-port"

# Metric scale verified in Phase A (receiver 213.1mm vs EFT 213.6mm, trigger->lifter 62.3mm vs 61.3mm)
SCALE = 0.068

# Blender trigger top pivot (X=2.8837, Y=0.0, Z=-0.2760) anchored onto EFT weapon_trigger
# in weapon-local Godot frame (-0.00003, -0.00382, -0.32166).
TRIG_TOP_B = Vector((2.8837, 0.0, -0.2760))
EFT_TRIG_G = Vector((-0.00003, -0.00382, -0.32166))
REF_B = Vector((
    TRIG_TOP_B.x - EFT_TRIG_G.z / SCALE,
    TRIG_TOP_B.y - EFT_TRIG_G.x / SCALE,
    TRIG_TOP_B.z - EFT_TRIG_G.y / SCALE,
))

# Barrel clamp seam on Tube (Cube.003 tube island clamp collar ends at X_b = -4.9409)
TUBE4_CUT_X_B = -4.941


def blender_world_to_godot_vec(p_b: Vector) -> Vector:
    """Convert Blender world coords (-X fwd, +Y right, +Z up) to Godot (+X right, +Y up, -Z fwd)."""
    return Vector((
        (p_b.y - REF_B.y) * SCALE,
        (p_b.z - REF_B.z) * SCALE,
        (p_b.x - REF_B.x) * SCALE,
    ))


def godot_vec_to_blender_pre_gltf(g: Vector) -> Vector:
    """Blender Z-up coords that become `g` after Blender GLTF exporter's `export_yup=True` (+Y->-Z, +Z->+Y)."""
    return Vector((g.x, -g.z, g.y))


def collect_mesh_islands(obj):
    """Extract connected mesh islands in Blender world space with materials preserved cleanly."""
    me = obj.data
    mw = obj.matrix_world.copy()
    neg_det = mw.determinant() < 0.0

    bm = bmesh.new()
    bm.from_mesh(me)
    bm.verts.ensure_lookup_table()
    bm.faces.ensure_lookup_table()

    # Bake world transform first; if object had negative scale, reverse face winding once.
    for v in bm.verts:
        v.co = mw @ v.co
    if neg_det:
        bmesh.ops.reverse_faces(bm, faces=bm.faces[:])
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces[:])

    visited = set()
    islands = []
    for v in bm.verts:
        if v.index in visited:
            continue
        stack = [v]
        comp_verts = set()
        while stack:
            cur = stack.pop()
            if cur.index in visited:
                continue
            visited.add(cur.index)
            comp_verts.add(cur.index)
            for e in cur.link_edges:
                nxt = e.other_vert(cur)
                if nxt.index not in visited:
                    stack.append(nxt)
        comp_faces = [f for f in bm.faces if any(fv.index in comp_verts for fv in f.verts)]
        pts = [bm.verts[i].co.copy() for i in comp_verts]
        mins = Vector((min(p.x for p in pts), min(p.y for p in pts), min(p.z for p in pts)))
        maxs = Vector((max(p.x for p in pts), max(p.y for p in pts), max(p.z for p in pts)))
        center = (mins + maxs) * 0.5
        islands.append({
            "vert_indices": comp_verts,
            "face_indices": [f.index for f in comp_faces],
            "mins": mins,
            "maxs": maxs,
            "center": center,
            "vert_count": len(comp_verts),
            "poly_count": len(comp_faces),
        })
    return bm, islands


def build_clean_object_from_faces(name: str, src_obj, src_bm, face_indices: list[int], pivot_godot: Vector, scale_override: Vector | None = None, center_world: Vector | None = None):
    """Create a fresh Blender mesh object in GLTF-ready orientation centered at `pivot_godot`."""
    new_bm = bmesh.new()
    vert_map = {}

    for f_idx in face_indices:
        src_f = src_bm.faces[f_idx]
        new_verts = []
        for v in src_f.verts:
            if v.index not in vert_map:
                if center_world is not None and scale_override is not None:
                    # Shell normalization around its own centroid in Blender world space
                    rel = v.co - center_world
                    g_pos = Vector((
                        rel.y * scale_override.x,
                        rel.z * scale_override.y,
                        rel.x * scale_override.z,
                    ))
                else:
                    g_pos = blender_world_to_godot_vec(v.co) - pivot_godot
                nv = new_bm.verts.new(godot_vec_to_blender_pre_gltf(g_pos))
                vert_map[v.index] = nv
            new_verts.append(vert_map[v.index])
        try:
            nf = new_bm.faces.new(new_verts)
            nf.material_index = src_f.material_index
            nf.smooth = src_f.smooth
        except ValueError:
            pass

    if name == "Receiver":
        dark_idx = 0
        for i, m in enumerate(src_obj.data.materials):
            if m and m.name == "1b":
                dark_idx = i
                break

        def add_receiver_baffle_box(gx0: float, gx1: float, gy0: float, gy1: float, gz0: float, gz1: float) -> None:
            corners_g = [
                Vector((gx0, gy0, gz1)),
                Vector((gx1, gy0, gz1)),
                Vector((gx1, gy0, gz0)),
                Vector((gx0, gy0, gz0)),
                Vector((gx0, gy1, gz1)),
                Vector((gx1, gy1, gz1)),
                Vector((gx1, gy1, gz0)),
                Vector((gx0, gy1, gz0)),
            ]
            vs = [new_bm.verts.new(godot_vec_to_blender_pre_gltf(p - pivot_godot)) for p in corners_g]
            for q in [(0, 3, 2, 1), (4, 5, 6, 7), (0, 1, 5, 4), (2, 3, 7, 6), (1, 2, 6, 5), (3, 0, 4, 7)]:
                f = new_bm.faces.new([vs[i] for i in q])
                f.material_index = dark_idx

        # Internal receiver core behind ejection port and above shell lifter
        add_receiver_baffle_box(-0.013, -0.006, 0.008, 0.055, -0.495, -0.295)
        add_receiver_baffle_box(-0.013, 0.013, 0.012, 0.021, -0.495, -0.295)

    new_bm.normal_update()
    new_me = bpy.data.meshes.new(name + "_Mesh")
    for mat in src_obj.data.materials:
        new_me.materials.append(mat)
    new_bm.to_mesh(new_me)
    new_bm.free()

    new_obj = bpy.data.objects.new(name, new_me)
    bpy.context.collection.objects.link(new_obj)
    return new_obj


def slice_tube_front(src_obj, src_bm, face_indices: list[int], cut_x_b: float):
    """Slice Tube island along Blender X = cut_x_b keeping the rear (x >= cut_x_b) and capping cleanly."""
    sub_bm = bmesh.new()
    vert_map = {}
    for f_idx in face_indices:
        src_f = src_bm.faces[f_idx]
        nvs = []
        for v in src_f.verts:
            if v.index not in vert_map:
                vert_map[v.index] = sub_bm.verts.new(v.co.copy())
            nvs.append(vert_map[v.index])
        try:
            nf = sub_bm.faces.new(nvs)
            nf.material_index = src_f.material_index
            nf.smooth = src_f.smooth
        except ValueError:
            pass

    sub_bm.verts.ensure_lookup_table()
    sub_bm.edges.ensure_lookup_table()
    sub_bm.faces.ensure_lookup_table()

    geom = sub_bm.verts[:] + sub_bm.edges[:] + sub_bm.faces[:]
    res = bmesh.ops.bisect_plane(
        sub_bm,
        geom=geom,
        dist=1e-5,
        plane_co=Vector((cut_x_b, 0.0, 0.0)),
        plane_no=Vector((-1.0, 0.0, 0.0)),
        clear_outer=True,
        clear_inner=False,
    )
    cut_edges = [g for g in res.get("geom_cut", []) if isinstance(g, bmesh.types.BMEdge)]
    if cut_edges:
        bmesh.ops.holes_fill(sub_bm, edges=cut_edges, sides=0)
    bmesh.ops.recalc_face_normals(sub_bm, faces=sub_bm.faces[:])

    for v in sub_bm.verts:
        g_pos = blender_world_to_godot_vec(v.co)
        v.co = godot_vec_to_blender_pre_gltf(g_pos)
    sub_bm.normal_update()

    new_me = bpy.data.meshes.new("Tube4_Mesh")
    for mat in src_obj.data.materials:
        new_me.materials.append(mat)
    sub_bm.to_mesh(new_me)
    sub_bm.free()

    new_obj = bpy.data.objects.new("Tube4", new_me)
    bpy.context.collection.objects.link(new_obj)
    return new_obj


def export_single_glb(obj, out_path: Path):
    """Export one object cleanly as GLB with Godot +Y-up standard."""
    bpy.ops.object.select_all(action="DESELECT")
    obj.select_set(True)
    bpy.context.view_layer.objects.active = obj
    out_path.parent.mkdir(parents=True, exist_ok=True)
    bpy.ops.export_scene.gltf(
        filepath=str(out_path),
        export_format="GLB",
        use_selection=True,
        export_apply=True,
        export_yup=True,
        export_materials="EXPORT",
    )


def godot_aabb_of_blender_obj(obj) -> dict:
    """Measure exact exported Godot bounds (+X right, +Y up, -Z fwd)."""
    pts = [Vector((v.co.x, v.co.z, -v.co.y)) for v in obj.data.vertices]
    mins = [round(min(p[i] for p in pts), 6) for i in range(3)]
    maxs = [round(max(p[i] for p in pts), 6) for i in range(3)]
    return {"min": mins, "max": maxs, "size": [round(maxs[i] - mins[i], 6) for i in range(3)], "verts": len(pts), "polys": len(obj.data.polygons)}


def main():
    if "Cube.003" not in bpy.data.objects:
        bpy.ops.wm.open_mainfile(filepath=str(BLEND_PATH))

    MODELS_DIR.mkdir(parents=True, exist_ok=True)
    PORT_DIR.mkdir(parents=True, exist_ok=True)

    # Clear stray materials slots or leave clean objects aside during collection
    cube3 = bpy.data.objects["Cube.003"]
    cube2 = bpy.data.objects["Cube.002"]
    cube4 = bpy.data.objects["Cube.004"]
    cyl1 = bpy.data.objects["Cylinder.001"]

    bm3, islands3 = collect_mesh_islands(cube3)
    bm2, islands2 = collect_mesh_islands(cube2)
    bm4, islands4 = collect_mesh_islands(cube4)
    bm_sh, islands_sh = collect_mesh_islands(cyl1)

    # Classify Cube.003 islands geometrically by AABB & vertex count (QA note #13b)
    receiver_faces = []
    trigger_faces = []
    bolt_catch_faces = []
    tube_faces = []

    classified = []
    for idx, isl in enumerate(islands3):
        mn, mx, ct, vc = isl["mins"], isl["maxs"], isl["center"], isl["vert_count"]
        if vc == 14 and ct.z < -0.30 and 2.5 < ct.x < 3.2:
            role = "Trigger"
            trigger_faces.extend(isl["face_indices"])
        elif vc == 16 and ct.y > 0.18 and 0.6 < ct.x < 1.1:
            role = "BoltCatch"
            bolt_catch_faces.extend(isl["face_indices"])
        elif mn.x < -9.5 and mx.z < 0.30:
            role = "Tube"
            tube_faces.extend(isl["face_indices"])
        else:
            role = "Receiver"
            receiver_faces.extend(isl["face_indices"])
        classified.append((idx, role, vc, (round(mn.x, 3), round(mx.x, 3)), (round(ct.y, 3), round(ct.z, 3))))

    assert receiver_faces and trigger_faces and bolt_catch_faces and tube_faces, f"Missing island role: {classified}"

    # Part local pivots in Godot WeaponBone metric frame
    pivots_g = {
        "mp153_receiver": Vector((0.0, 0.0, 0.0)),
        "mp153_tube_4": Vector((0.0, 0.0, 0.0)),
        "mp153_tube_7": Vector((0.0, 0.0, 0.0)),
        "mp153_bolt": Vector((0.0, 0.0, 0.0)),
        "mp153_lifter": blender_world_to_godot_vec(Vector((1.9676, 0.0, -0.1276))),
        "mp153_bolt_catch": blender_world_to_godot_vec(Vector((0.8176, 0.2310, 0.0433))),
        "mp153_trigger": EFT_TRIG_G.copy(),
        "mp153_shell_12ga": Vector((0.0, 0.0, 0.0)),
    }

    bolt_faces = [f for isl in islands4 for f in isl["face_indices"]]
    lifter_faces = [f for isl in islands2 for f in isl["face_indices"]]
    shell_faces = [f for isl in islands_sh for f in isl["face_indices"]]

    # Normalize 12ga shell to EFT patron_12x70_full_LOD0 (63.94mm len, 20.49mm dia)
    sh_min = Vector((min(isl["mins"].x for isl in islands_sh), min(isl["mins"].y for isl in islands_sh), min(isl["mins"].z for isl in islands_sh)))
    sh_max = Vector((max(isl["maxs"].x for isl in islands_sh), max(isl["maxs"].y for isl in islands_sh), max(isl["maxs"].z for isl in islands_sh)))
    sh_center = (sh_min + sh_max) * 0.5
    sh_len_b = sh_max.x - sh_min.x
    sh_dia_b = max(sh_max.y - sh_min.y, sh_max.z - sh_min.z)
    sh_scale = Vector((0.02049 / sh_dia_b, 0.02049 / sh_dia_b, 0.06394 / sh_len_b))

    exported = {}
    objs_to_export = {
        "mp153_receiver": build_clean_object_from_faces("Receiver", cube3, bm3, receiver_faces, pivots_g["mp153_receiver"]),
        "mp153_tube_4": slice_tube_front(cube3, bm3, tube_faces, TUBE4_CUT_X_B),
        "mp153_tube_7": build_clean_object_from_faces("Tube7", cube3, bm3, tube_faces, pivots_g["mp153_tube_7"]),
        "mp153_bolt": build_clean_object_from_faces("Bolt", cube4, bm4, bolt_faces, pivots_g["mp153_bolt"]),
        "mp153_lifter": build_clean_object_from_faces("Lifter", cube2, bm2, lifter_faces, pivots_g["mp153_lifter"]),
        "mp153_bolt_catch": build_clean_object_from_faces("BoltCatch", cube3, bm3, bolt_catch_faces, pivots_g["mp153_bolt_catch"]),
        "mp153_trigger": build_clean_object_from_faces("Trigger", cube3, bm3, trigger_faces, pivots_g["mp153_trigger"]),
        "mp153_shell_12ga": build_clean_object_from_faces("Shell12ga", cyl1, bm_sh, shell_faces, pivots_g["mp153_shell_12ga"], scale_override=sh_scale, center_world=sh_center),
    }

    for part_name, obj in objs_to_export.items():
        glb_path = MODELS_DIR / f"{part_name}.glb"
        export_single_glb(obj, glb_path)
        exported[part_name] = {
            "glb": f"res://Scene/Weapons/Firearms/Shotgun/MP-153/Models/{part_name}.glb",
            "pivot_in_weapon_bone": [round(float(x), 6) for x in pivots_g[part_name]],
            "godot_local_bounds": godot_aabb_of_blender_obj(obj),
            "bytes": glb_path.stat().st_size,
        }

    # Key socket coordinates in WeaponBone metric frame
    muzzle_g = blender_world_to_godot_vec(Vector((-10.4494, 0.0, 0.4849)))
    rib_top_y = blender_world_to_godot_vec(Vector((0.0, 0.0, 0.7483))).y
    eject_g = blender_world_to_godot_vec(Vector((1.05, 0.24, 0.36)))
    forend_center_g = blender_world_to_godot_vec(Vector((-2.08, 0.0, -0.08)))
    wrist_g = blender_world_to_godot_vec(Vector((3.70, 0.0, -0.25)))

    report = {
        "scale_m_per_bu": SCALE,
        "blender_ref_origin": [round(float(x), 6) for x in REF_B],
        "cube3_islands": classified,
        "sockets_weapon_bone": {
            "Bullet_Point": [round(float(x), 6) for x in muzzle_g],
            "AimCamera_rib_top_y": round(float(rib_top_y), 6),
            "shell_eject_point": [round(float(x), 6) for x in eject_g],
            "forend_center": [round(float(x), 6) for x in forend_center_g],
            "stock_wrist": [round(float(x), 6) for x in wrist_g],
        },
        "parts": exported,
    }
    (PORT_DIR / "parts_manifest.json").write_text(json.dumps(report, indent=2), encoding="utf-8")

    bm3.free()
    bm2.free()
    bm4.free()
    bm_sh.free()
    print(json.dumps({"status": "ok", "parts": len(exported), "sockets": report["sockets_weapon_bone"]}))


if __name__ == "__main__":
    main()
