"""Build 1:1 metric SKS component GLBs from D:/Blender/low-poly-sks/source/sks.blend.

Run via Blender CLI (idempotent):
    "C:/Program Files/Blender Foundation/Blender 5.1/blender.exe" \
        --background --factory-startup "D:/Blender/low-poly-sks/source/sks.blend" \
        --python "D:/Decompile/godot-fps-cogito-master/tools/build_sks_parts_glb.py"

Outputs GLBs to Scene/Weapons/Firearms/Carbines/SKS/Models/ and layout metrics
to D:/Decompile/output/eft-firearm/sks-port/parts_layout.json.
"""
from __future__ import annotations

import json
import math
import os
from pathlib import Path

import bmesh
import bpy
from mathutils import Euler, Matrix, Vector

ROOT = Path(__file__).resolve().parents[1]
OUT_MODELS_DIR = ROOT / "Scene/Weapons/Firearms/Carbines/SKS/Models"
PORT_DIR = ROOT.parent / "output/eft-firearm/sks-port"
BLEND_PATH = Path(r"D:\Blender\low-poly-sks\source\sks.blend")

# Verified SKS scale factor (1.020 m real-world OAL / 10.5576 BU = 0.09661 m/BU)
SCALE_M_PER_BU = 0.09661

# Offset placing SksBody (0,0,0) inside EFT weapon bone space (Godot metric +X_r, +Y_up, +Z_back)
# Calibrated so rear sight notch (0.0568..0.0590 m) and front sight tip (0.0579 m)
# align level with EFT aim_camera (0.05804 m), trigger aligns with Z = -0.3218 m,
# and right/left palms cradle stock wrist & wood forend without mesh clipping.
BODY_IN_WEAPON = (0.0, 0.0190, -0.4607)


def blend_world_to_godot_body(v_b: Vector) -> Vector:
    """Convert .blend world coordinate (+X fwd, +Z up, -Y right) in BU -> Godot body meters (+X r, +Y up, -Z fwd)."""
    return Vector((-v_b.y * SCALE_M_PER_BU, v_b.z * SCALE_M_PER_BU, -v_b.x * SCALE_M_PER_BU))


def godot_body_to_blender_yup(v_g: Vector) -> Vector:
    """Convert Godot body meters (+X r, +Y up, -Z fwd) -> Blender Z-up meters for glTF export_yup=True."""
    return Vector((v_g.x, -v_g.z, v_g.y))


def collect_mesh_in_body_space(obj_names: list[str], pivot_g: Vector = Vector((0.0, 0.0, 0.0)), name: str = "Part"):
    """Merge named source mesh objects, convert to Godot metric space, center at pivot_g, export at Blender origin."""
    bm = bmesh.new()
    materials: list[bpy.types.Material | None] = []
    mat_index_map: dict[str, int] = {}

    for oname in obj_names:
        src = bpy.data.objects[oname]
        mw = src.matrix_world
        nmat = mw.inverted_safe().transposed().to_3x3()
        src_mesh = src.data

        local_slot_to_merged = {}
        for s_idx, slot in enumerate(src.material_slots):
            m = slot.material
            m_key = m.name if m else "__none__"
            if m_key not in mat_index_map:
                mat_index_map[m_key] = len(materials)
                materials.append(m)
            local_slot_to_merged[s_idx] = mat_index_map[m_key]

        vmap: dict[int, bmesh.types.BMVert] = {}
        for v in src_mesh.vertices:
            pg = blend_world_to_godot_body(mw @ v.co) - pivot_g
            vmap[v.index] = bm.verts.new(godot_body_to_blender_yup(pg))

        bm.verts.ensure_lookup_table()
        for poly in src_mesh.polygons:
            verts = [vmap[vi] for vi in poly.vertices]
            try:
                f = bm.faces.new(verts)
            except ValueError:
                continue
            orig_n = nmat @ poly.normal
            exp_n = Vector((-orig_n.y, orig_n.x, orig_n.z))
            f.normal_update()
            if exp_n.length > 1e-6 and f.normal.dot(exp_n) < 0.0:
                f.normal_flip()
            f.material_index = local_slot_to_merged.get(poly.material_index, 0)
            f.smooth = poly.use_smooth

    if name == "SksBody":
        dark_mat = bpy.data.materials.get("1b")
        dark_idx = mat_index_map.get("1b", 0)
        if "1b" not in mat_index_map and dark_mat is not None:
            dark_idx = len(materials)
            mat_index_map["1b"] = dark_idx
            materials.append(dark_mat)

        def add_body_baffle_box(gx0: float, gx1: float, gy0: float, gy1: float, gz0: float, gz1: float) -> None:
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
            vs = [bm.verts.new(godot_body_to_blender_yup(p - pivot_g)) for p in corners_g]
            for q in [(0, 3, 2, 1), (4, 5, 6, 7), (0, 1, 5, 4), (2, 3, 7, 6), (1, 2, 6, 5), (3, 0, 4, 7)]:
                f = bm.faces.new([vs[i] for i in q])
                f.material_index = dark_idx

        # Internal receiver floor & left wall under open bolt carrier so top-loading is never see-through
        add_body_baffle_box(-0.013, 0.013, -0.020, -0.005, -0.095, 0.075)
        add_body_baffle_box(-0.0135, -0.0095, -0.020, 0.018, -0.095, 0.075)
        add_body_baffle_box(-0.013, 0.013, -0.020, 0.018, 0.055, 0.095)

    out_mesh = bpy.data.meshes.new(name)
    bm.to_mesh(out_mesh)
    bm.free()

    for m in materials:
        out_mesh.materials.append(m)

    out_obj = bpy.data.objects.new(name, out_mesh)
    bpy.context.collection.objects.link(out_obj)
    return out_obj


def make_pbr_mat(name: str, rgba: tuple[float, float, float, float], metallic: float, roughness: float):
    mat = bpy.data.materials.get(name)
    if mat is None:
        mat = bpy.data.materials.new(name=name)
    mat.use_nodes = True
    tree = mat.node_tree
    bsdf = next((n for n in tree.nodes if n.type == "BSDF_PRINCIPLED"), None)
    if bsdf is None:
        bsdf = tree.nodes.new("ShaderNodeBsdfPrincipled")
    bsdf.inputs["Base Color"].default_value = rgba
    bsdf.inputs["Metallic"].default_value = metallic
    bsdf.inputs["Roughness"].default_value = roughness
    return mat


def export_single_glb(obj: bpy.types.Object, filepath: Path) -> None:
    filepath.parent.mkdir(parents=True, exist_ok=True)
    bpy.ops.object.select_all(action="DESELECT")
    obj.select_set(True)
    bpy.context.view_layer.objects.active = obj
    bpy.ops.export_scene.gltf(
        filepath=str(filepath),
        export_format="GLB",
        use_selection=True,
        export_apply=True,
        export_yup=True,
        export_materials="EXPORT",
    )
    obj.select_set(False)


def build_tapco_20_magazine(name: str, mat_poly, mat_metal, mat_brass, mat_copper) -> tuple[bpy.types.Object, Vector]:
    """Build procedural Tapco Intrafuse SKS 20-round polymer duckbill magazine matching EFT AABB (0.0325W x 0.1309L x 0.1612H m)."""
    # Pivot at EFT mod_magazine front latch anchor in body coordinates
    # EFT mod_magazine rel weapon = [-0.00251, -0.00475, -0.54571]
    latch_in_weapon = Vector((-0.00251, -0.00475, -0.54571))
    latch_in_body = latch_in_weapon - Vector(BODY_IN_WEAPON)  # ~= [-0.00251, -0.02375, -0.08501]

    bm = bmesh.new()

    def add_quad_ring_loft(sections: list[tuple[float, float, float, float, float]], mat_idx: int):
        """Loft rectangular cross sections: (z_min, z_max, y, half_w, curve_shift_z_Unused)."""
        rings = []
        for zf, zb, y, hw, _ in sections:
            pts = [
                Vector((-hw, y, zf)),
                Vector((+hw, y, zf)),
                Vector((+hw, y, zb)),
                Vector((-hw, y, zb)),
            ]
            rings.append([bm.verts.new(godot_body_to_blender_yup(p)) for p in pts])
        for r_i in range(len(rings) - 1):
            r0, r1 = rings[r_i], rings[r_i + 1]
            for k in range(4):
                kn = (k + 1) % 4
                f = bm.faces.new([r0[k], r0[kn], r1[kn], r1[k]])
                f.material_index = mat_idx
        f_top = bm.faces.new(rings[0])
        f_top.material_index = mat_idx
        f_bot = bm.faces.new(list(reversed(rings[-1])))
        f_bot.material_index = mat_idx

    # All coordinates below are relative to latch_in_body (front upper hinge at Z=0, Y=0, X=0).
    # Body stays inside sks.blend magwell bounds (X=+-0.0115 upper -> +-0.0155 lower flared sleeve)
    # and spans ~0.161 m vertically with slight AK-style forward curve for 7.62x39 taper.
    sections = [
        # (z_front, z_back, y, half_width, unused)
        (-0.006, 0.098, +0.044, 0.0102, 0.0),   # Top feed lip block inside receiver
        (-0.010, 0.104, +0.020, 0.0112, 0.0),   # Mid magwell neck
        (-0.015, 0.106, -0.002, 0.0138, 0.0),   # Stop shoulder & front duckbill root
        (-0.012, 0.088, -0.042, 0.0148, 0.0),   # Upper exposed polymer body
        (-0.022, 0.072, -0.084, 0.0152, 0.0),   # Curved middle body
        (-0.040, 0.052, -0.118, 0.0156, 0.0),   # Lower body
        (-0.044, 0.056, -0.128, 0.0162, 0.0),   # Flared floorplate lip
    ]
    add_quad_ring_loft(sections, 0)

    # Characteristic SKS front duckbill hook extension (engages front crosspin at latch pivot)
    duckbill_sections = [
        (-0.016, +0.006, +0.014, 0.0065, 0.0),
        (-0.022, +0.002, +0.004, 0.0072, 0.0),
        (-0.012, +0.002, -0.010, 0.0072, 0.0),
    ]
    add_quad_ring_loft(duckbill_sections, 0)

    # Rear latch tang engaging receiver catch (~Z = +0.105 rel pivot)
    rear_lug_sections = [
        (0.098, 0.112, +0.014, 0.0068, 0.0),
        (0.098, 0.110, -0.006, 0.0075, 0.0),
    ]
    add_quad_ring_loft(rear_lug_sections, 1)

    # Subtle Tapco grip ribs along sides (5 thin horizontal ribs)
    for rib_i in range(5):
        u = (rib_i + 1) / 6.0
        y_hi = -0.018 - u * 0.088
        y_lo = y_hi - 0.0045
        zf = -0.008 - u * 0.024
        zb = zf + 0.076
        add_quad_ring_loft([
            (zf, zb, y_hi, 0.0160, 0.0),
            (zf, zb, y_lo, 0.0160, 0.0),
        ], 0)

    # Top dummy 7.62x39 cartridge peeking through feed lips
    # Case rear at z=+0.085, neck at z=+0.046, tip at z=+0.018, centered at X=+0.002, Y=+0.045
    cart_prof = [
        (+0.086, 0.0052, 2),
        (+0.056, 0.0048, 2),
        (+0.048, 0.0038, 2),
        (+0.036, 0.0038, 3),
        (+0.016, 0.0005, 3),
    ]
    rings = []
    cx, cy = 0.002, 0.045
    n_sides = 8
    for pz, pr, _ in cart_prof:
        ring = []
        for k in range(n_sides):
            ang = 2.0 * math.pi * k / n_sides
            p = Vector((cx + pr * math.cos(ang), cy + pr * math.sin(ang), pz))
            ring.append(bm.verts.new(godot_body_to_blender_yup(p)))
        rings.append(ring)
    for r_i in range(len(rings) - 1):
        mat_i = cart_prof[r_i + 1][2]
        r0, r1 = rings[r_i], rings[r_i + 1]
        for k in range(n_sides):
            kn = (k + 1) % n_sides
            f = bm.faces.new([r0[k], r0[kn], r1[kn], r1[k]])
            f.material_index = mat_i

    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    mesh = bpy.data.meshes.new(name)
    bm.to_mesh(mesh)
    bm.free()
    mesh.materials.append(mat_poly)    # 0
    mesh.materials.append(mat_metal)   # 1
    mesh.materials.append(mat_brass)   # 2
    mesh.materials.append(mat_copper)  # 3

    obj = bpy.data.objects.new(name, mesh)
    bpy.context.collection.objects.link(obj)
    return obj, latch_in_body


def build_single_cartridge(name: str) -> tuple[bpy.types.Object, Vector]:
    """Extract one complete 7.62x39mm cartridge (steel/lacquered case + copper bullet) from 76239 strip 10rnd.

    Oriented straight along -Z (bullet tip at -Z, primer base at +Z) centered at (0, 0, 0).
    """
    src = bpy.data.objects["76239 strip 10rnd"]
    mw = src.matrix_world
    bm_src = bmesh.new()
    bm_src.from_mesh(src.data)
    bm_src.verts.ensure_lookup_table()

    # Connected islands -> pair nearest blt (32v) + gl (104v) belonging to middle cartridge
    seen = set()
    islands = []
    for v in bm_src.verts:
        if v.index in seen:
            continue
        st = [v]
        comp = []
        while st:
            c = st.pop()
            if c.index in seen:
                continue
            seen.add(c.index)
            comp.append(c.index)
            for e in c.link_edges:
                st.append(e.other_vert(c))
        pts = [blend_world_to_godot_body(mw @ src.data.vertices[i].co) for i in comp]
        mats = {src.data.polygons[f.index].material_index for vi in comp for f in bm_src.verts[vi].link_faces}
        mat_names = [src.data.materials[m].name for m in mats]
        ctr = sum(pts, Vector((0.0, 0.0, 0.0))) / len(pts)
        islands.append((comp, mat_names, ctr))
    bm_src.free()

    # Find middle 'blt' and closest 'gl' island (index ~11 and ~12 are horizontal center cartridge)
    blt_islands = [x for x in islands if "blt" in x[1]]
    gl_islands = [x for x in islands if "gl" in x[1]]
    blt_pick = sorted(blt_islands, key=lambda x: x[2].y)[len(blt_islands) // 2]
    gl_pick = min(gl_islands, key=lambda x: (x[2] - blt_pick[2]).length)

    blt_pts = [blend_world_to_godot_body(mw @ src.data.vertices[i].co) for i in blt_pick[0]]
    gl_pts = [blend_world_to_godot_body(mw @ src.data.vertices[i].co) for i in gl_pick[0]]
    all_pts = blt_pts + gl_pts
    all_vert_set = set(blt_pick[0]) | set(gl_pick[0])

    center = sum(all_pts, Vector((0.0, 0.0, 0.0))) / len(all_pts)
    blt_ctr = sum(blt_pts, Vector((0.0, 0.0, 0.0))) / len(blt_pts)
    gl_ctr = sum(gl_pts, Vector((0.0, 0.0, 0.0))) / len(gl_pts)
    fwd_axis = (blt_ctr - gl_ctr).normalized()  # case -> bullet tip

    # Rotation mapping fwd_axis -> -Z in Godot body space (0, 0, -1), keeping +X right
    rot_q = fwd_axis.rotation_difference(Vector((0.0, 0.0, -1.0)))

    bm_out = bmesh.new()
    vmap = {}
    for vi in all_vert_set:
        pg = rot_q @ (blend_world_to_godot_body(mw @ src.data.vertices[vi].co) - center)
        vmap[vi] = bm_out.verts.new(godot_body_to_blender_yup(pg))
    bm_out.verts.ensure_lookup_table()
    for poly in src.data.polygons:
        if all(vi in vmap for vi in poly.vertices):
            try:
                f = bm_out.faces.new([vmap[vi] for vi in poly.vertices])
            except ValueError:
                continue
            f.material_index = 0 if src.data.materials[poly.material_index].name == "gl" else 1
            f.smooth = poly.use_smooth

    bmesh.ops.recalc_face_normals(bm_out, faces=bm_out.faces)
    mesh = bpy.data.meshes.new(name)
    bm_out.to_mesh(mesh)
    bm_out.free()
    mesh.materials.append(bpy.data.materials["gl"])
    mesh.materials.append(bpy.data.materials["blt"])

    obj = bpy.data.objects.new(name, mesh)
    bpy.context.collection.objects.link(obj)
    # Rest inside EFT patron_in_weapon relative to SksBody
    patron_in_weapon = Vector((-0.00332, 0.01975, -0.49057))
    cart_in_body = patron_in_weapon - Vector(BODY_IN_WEAPON)
    return obj, cart_in_body


def measure_world_bounds_godot(obj: bpy.types.Object, mw_override: Matrix | None = None):
    pts = [blend_world_to_godot_body(v.co) if mw_override is None else mw_override @ v.co for v in obj.data.vertices]
    mn = [min(p[i] for p in pts) for i in range(3)]
    mx = [max(p[i] for p in pts) for i in range(3)]
    return mn, mx


def main():
    if not bpy.data.objects.get("sks"):
        bpy.ops.wm.open_mainfile(filepath=str(BLEND_PATH))

    OUT_MODELS_DIR.mkdir(parents=True, exist_ok=True)
    PORT_DIR.mkdir(parents=True, exist_ok=True)

    # Measure exact source pivots in Godot body meters BEFORE deleting originals
    bolt_src = bpy.data.objects["sks bolt"]
    bolt_pts = [blend_world_to_godot_body(bolt_src.matrix_world @ v.co) for v in bolt_src.data.vertices]
    bolt_pivot = blend_world_to_godot_body(bolt_src.matrix_world.translation)
    # Align bolt pivot strictly on X=0? Wait: keep exact sks bolt origin so position matches WeaponBone
    bolt_pivot = Vector((0.0, bolt_pivot.y, bolt_pivot.z))

    trig_src = bpy.data.objects["sks trigga"]
    trig_pts = [blend_world_to_godot_body(trig_src.matrix_world @ v.co) for v in trig_src.data.vertices]
    trig_pivot = Vector((
        0.5 * (min(p.x for p in trig_pts) + max(p.x for p in trig_pts)),
        max(p.y for p in trig_pts) - 0.002,
        0.5 * (min(p.z for p in trig_pts) + max(p.z for p in trig_pts)),
    ))

    cover_src = bpy.data.objects["sks mag cover"]
    imag_pivot = blend_world_to_godot_body(cover_src.matrix_world.translation)
    imag_pivot = Vector((0.0, imag_pivot.y, imag_pivot.z))

    sks_src = bpy.data.objects["sks"]
    sks_pts = [blend_world_to_godot_body(sks_src.matrix_world @ v.co) for v in sks_src.data.vertices]
    muz_pts = [p for p in sks_pts if p.z < -0.54]
    muzzle_in_body = Vector((
        0.0,
        0.5 * (min(p.y for p in muz_pts) + max(p.y for p in muz_pts)),
        min(p.z for p in muz_pts),
    ))
    fs_pts = [p for p in sks_pts if -0.539 < p.z < -0.525 and abs(p.x) < 0.002 and p.y > 0.030]
    rs_pts = [p for p in sks_pts if -0.112 < p.z < -0.094 and abs(p.x) < 0.006 and p.y > 0.030]
    front_sight_tip_in_body = Vector((0.0, max(p.y for p in fs_pts), sum(p.z for p in fs_pts) / len(fs_pts)))
    # Notice fs_pts included hood (0.0476 m); authentic SKS post tip is at 0.4022 BU = 0.03886 m
    front_sight_post_in_body = Vector((0.0, 0.4022 * SCALE_M_PER_BU, front_sight_tip_in_body.z))
    # Rear sight U-notch floor (0.3796..0.3882 BU) -> aim right across top of post (0.4022 BU = 0.03886 m)
    rear_sight_notch_in_body = Vector((0.0, 0.4014 * SCALE_M_PER_BU, sum(p.z for p in rs_pts) / len(rs_pts)))

    # Build exported parts centered at their own pivots
    body_obj = collect_mesh_in_body_space(["sks", "sks safe"], Vector((0.0, 0.0, 0.0)), "SksBody")
    bolt_obj = collect_mesh_in_body_space(["sks bolt"], bolt_pivot, "SksBoltCarrier")
    trig_obj = collect_mesh_in_body_space(["sks trigga"], trig_pivot, "SksTrigger")
    imag_obj = collect_mesh_in_body_space(["sks mag empty 10rnd", "sks mag cover"], imag_pivot, "SksInternalMag10")

    mat_poly = make_pbr_mat("tapco_polymer", (0.045, 0.047, 0.050, 1.0), 0.0, 0.76)
    mat_metal = bpy.data.materials.get("1b") or make_pbr_mat("1b", (0.0319, 0.0319, 0.0319, 1.0), 1.0, 0.3)
    mat_brass = bpy.data.materials.get("gl") or make_pbr_mat("gl", (0.0953, 0.0953, 0.0953, 1.0), 1.0, 0.3)
    mat_copper = bpy.data.materials.get("blt") or make_pbr_mat("blt", (0.4508, 0.2159, 0.0, 1.0), 1.0, 0.3)

    mag20_obj, mag20_pivot = build_tapco_20_magazine("SksMag20", mat_poly, mat_metal, mat_brass, mat_copper)
    cart_obj, cart_in_body = build_single_cartridge("SksCartridge")

    # Export each part cleanly at origin
    exports = [
        (body_obj, OUT_MODELS_DIR / "SksBody.glb"),
        (bolt_obj, OUT_MODELS_DIR / "SksBoltCarrier.glb"),
        (trig_obj, OUT_MODELS_DIR / "SksTrigger.glb"),
        (imag_obj, OUT_MODELS_DIR / "SksInternalMag10.glb"),
        (mag20_obj, OUT_MODELS_DIR / "SksMag20.glb"),
        (cart_obj, OUT_MODELS_DIR / "SksCartridge.glb"),
    ]
    for obj, out_path in exports:
        export_single_glb(obj, out_path)

    # Sight-line AimCamera in WeaponBone space
    bw = Vector(BODY_IN_WEAPON)
    front_post_w = bw + front_sight_post_in_body
    rear_notch_w = bw + rear_sight_notch_in_body
    muzzle_w = bw + muzzle_in_body
    # Eye camera sits ~0.34 m behind rear notch along the sight line
    sight_dir = (front_post_w - rear_notch_w).normalized()
    aim_cam_w = rear_notch_w - sight_dir * 0.34

    layout = {
        "scale_m_per_bu": SCALE_M_PER_BU,
        "body_in_weapon": list(BODY_IN_WEAPON),
        "parts_in_body": {
            "SksBody": [0.0, 0.0, 0.0],
            "SksBoltCarrier": [round(a, 6) for a in bolt_pivot],
            "SksTrigger": [round(a, 6) for a in trig_pivot],
            "SksInternalMag10": [round(a, 6) for a in imag_pivot],
            "SksMag20": [round(a, 6) for a in mag20_pivot],
            "SksCartridge": [round(a, 6) for a in cart_in_body],
        },
        "markers_in_weapon": {
            "Bullet_Point": [round(a, 6) for a in muzzle_w],
            "Grip_Point": [round((bw + trig_pivot).x, 6), round((bw + trig_pivot).y, 6), round((bw + trig_pivot).z, 6)],
            "Optic_Mount": [0.0, round(bw.y + 0.0365, 6), round(bw.z + 0.025, 6)],
            "AimCamera": [round(a, 6) for a in aim_cam_w],
            "shell_eject_point": [0.015, round(bw.y + 0.024, 6), round(bw.z - 0.029, 6)],
            "front_sight_post": [round(a, 6) for a in front_post_w],
            "rear_sight_notch": [round(a, 6) for a in rear_notch_w],
        },
        "models": {obj.name: str(p.relative_to(ROOT)).replace("\\", "/") for obj, p in exports},
    }
    out_json = PORT_DIR / "parts_layout.json"
    out_json.write_text(json.dumps(layout, indent=2) + "\n", encoding="utf-8")
    print("SKS GLB export complete:", json.dumps(layout["markers_in_weapon"]))


if __name__ == "__main__":
    main()
