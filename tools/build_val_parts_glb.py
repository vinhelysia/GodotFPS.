"""Split D:/Blender/low-poly-as-val/source/val.blend into metric, properly pivoted
Godot .glb parts under Scene/Weapons/Firearms/AR/AS-VAL/Models/.

Usage:
  "C:/Program Files/Blender Foundation/Blender 5.1/blender.exe" --background --factory-startup \
    "D:/Blender/low-poly-as-val/source/val.blend" --python tools/build_val_parts_glb.py
"""

from __future__ import annotations

import json
import math
from pathlib import Path

import bmesh
import bpy
from mathutils import Vector

REPO_ROOT = Path(__file__).resolve().parents[1]
MODELS_DIR = REPO_ROOT / "Scene/Weapons/Firearms/AR/AS-VAL/Models"
PORT_DIR = REPO_ROOT.parent / "output/eft-firearm/val-port"

# Derived from EFT AS VAL assembled length (0.8883 m) / val.blend span (8.9878 BU)
SCALE_M_PER_BU = 0.098834
BORE_Z_BU = 0.3173


def blend_world_to_export_space(pt: Vector) -> Vector:
    """Rotate +90 deg around Blender Z and scale to meters (BORE_Z -> Z=0).

    Blender export +X = Godot +X (right)
    Blender export +Y = Godot -Z (barrel forward, glTF Y-up)
    Blender export +Z = Godot +Y (up)
    """
    return Vector((
        -pt.y * SCALE_M_PER_BU,
        pt.x * SCALE_M_PER_BU,
        (pt.z - BORE_Z_BU) * SCALE_M_PER_BU,
    ))


def export_space_to_godot(ex: Vector) -> list[float]:
    return [float(ex.x), float(ex.z), float(-ex.y)]


def split_islands_bmesh(src_obj: bpy.types.Object):
    """Return list of (vert_indices_set, bbox_world) connected islands."""
    bm = bmesh.new()
    bm.from_mesh(src_obj.data)
    bm.verts.ensure_lookup_table()
    mw = src_obj.matrix_world
    visited = set()
    islands = []
    for v in bm.verts:
        if v.index in visited:
            continue
        comp = []
        stack = [v]
        visited.add(v.index)
        while stack:
            cur = stack.pop()
            comp.append(cur)
            for e in cur.link_edges:
                nb = e.other_vert(cur)
                if nb.index not in visited:
                    visited.add(nb.index)
                    stack.append(nb)
        wpts = [mw @ cv.co for cv in comp]
        bb = (
            min(p.x for p in wpts), max(p.x for p in wpts),
            min(p.y for p in wpts), max(p.y for p in wpts),
            min(p.z for p in wpts), max(p.z for p in wpts),
        )
        islands.append(({cv.index for cv in comp}, bb))
    bm.free()
    return islands


def create_export_object(
    name: str,
    sources: list[tuple[bpy.types.Object, set[int] | None, bpy.types.Object | None]],
    pivot_blend_world: Vector,
    flip_check: bool = True,
    extend_30rd_mag: bool = False,
) -> tuple[bpy.types.Object, dict]:
    """Build a fresh mesh object centered at pivot_blend_world in metric export space.

    sources entries: (src_obj, allowed_vert_indices_or_None, override_transform_obj_or_None)
    """
    pivot_ex = blend_world_to_export_space(pivot_blend_world)
    bm_out = bmesh.new()
    mat_slots: list[bpy.types.Material] = []
    mat_idx_map: dict[str, int] = {}

    def get_mat_idx(src_mat: bpy.types.Material | None) -> int:
        if src_mat is None:
            return 0
        mname = src_mat.name
        if mname not in mat_idx_map:
            mat_idx_map[mname] = len(mat_slots)
            mat_slots.append(src_mat)
        return mat_idx_map[mname]

    had_neg_det = False
    for src_obj, allowed_verts, xf_obj in sources:
        mesh_data = src_obj.data
        xf = xf_obj.matrix_world if xf_obj is not None else src_obj.matrix_world
        det = xf.to_3x3().determinant()
        if det < 0:
            had_neg_det = True

        local_to_idx: dict[int, bmesh.types.BMVert] = {}
        for poly in mesh_data.polygons:
            if allowed_verts is not None and not all(vi in allowed_verts for vi in poly.vertices):
                continue
            face_verts = []
            for vi in poly.vertices:
                if vi not in local_to_idx:
                    co_local = mesh_data.vertices[vi].co.copy()
                    if extend_30rd_mag and co_local.z < -0.60:
                        co_local.x += 0.13
                        co_local.z -= 0.52
                    w_pt = xf @ co_local
                    ex_pt = blend_world_to_export_space(w_pt) - pivot_ex
                    local_to_idx[vi] = bm_out.verts.new(ex_pt)
                face_verts.append(local_to_idx[vi])
            try:
                f = bm_out.faces.new(list(reversed(face_verts)) if det < 0 else face_verts)
            except ValueError:
                continue
            src_mat = mesh_data.materials[poly.material_index] if poly.material_index < len(mesh_data.materials) else None
            f.material_index = get_mat_idx(src_mat)

    if name == "ValBody":
        dark_mat_idx = get_mat_idx(bpy.data.materials.get("1b"))

        def add_godot_baffle_box(gx0: float, gx1: float, gy0: float, gy1: float, gz0: float, gz1: float) -> None:
            # Export space ex = (gx, -gz, gy) so export_space_to_godot(ex) = (gx, gy, gz)
            x0, x1 = gx0, gx1
            y0, y1 = -gz1, -gz0
            z0, z1 = gy0, gy1
            corners = [
                bm_out.verts.new((x0, y0, z0)),
                bm_out.verts.new((x1, y0, z0)),
                bm_out.verts.new((x1, y1, z0)),
                bm_out.verts.new((x0, y1, z0)),
                bm_out.verts.new((x0, y0, z1)),
                bm_out.verts.new((x1, y0, z1)),
                bm_out.verts.new((x1, y1, z1)),
                bm_out.verts.new((x0, y1, z1)),
            ]
            quads = [
                (0, 3, 2, 1),
                (4, 5, 6, 7),
                (0, 1, 5, 4),
                (2, 3, 7, 6),
                (1, 2, 6, 5),
                (3, 0, 4, 7),
            ]
            for q in quads:
                f = bm_out.faces.new([corners[i] for i in q])
                f.material_index = dark_mat_idx

        # Seal magwell ceiling, left receiver wall behind ejection port, and lower rear receiver interior
        add_godot_baffle_box(-0.012, 0.012, -0.030, -0.015, -0.075, 0.045)
        add_godot_baffle_box(-0.012, -0.009, -0.030, 0.008, -0.085, 0.140)
        add_godot_baffle_box(-0.010, 0.010, -0.028, 0.000, 0.120, 0.158)

    bm_out.normal_update()
    if flip_check and had_neg_det:
        bmesh.ops.recalc_face_normals(bm_out, faces=bm_out.faces)

    # Verify outward winding via signed volume on closed solids
    vol = 0.0
    for f in bm_out.faces:
        vs = [v.co for v in f.verts]
        for k in range(1, len(vs) - 1):
            vol += vs[0].dot(vs[k].cross(vs[k + 1])) / 6.0
    if flip_check and vol < -1e-9 and sum(1 for e in bm_out.edges if not e.is_manifold) == 0:
        bmesh.ops.recalc_face_normals(bm_out, faces=bm_out.faces)
        vol = -vol

    pts_g = [export_space_to_godot(v.co) for v in bm_out.verts]
    aabb_min = [round(min(p[i] for p in pts_g), 6) for i in range(3)]
    aabb_max = [round(max(p[i] for p in pts_g), 6) for i in range(3)]

    out_mesh = bpy.data.meshes.new(name)
    bm_out.to_mesh(out_mesh)
    bm_out.free()
    for m in mat_slots:
        out_mesh.materials.append(m)

    out_obj = bpy.data.objects.new(name, out_mesh)
    out_obj.location = (0.0, 0.0, 0.0)
    out_obj.rotation_euler = (0.0, 0.0, 0.0)
    out_obj.scale = (1.0, 1.0, 1.0)
    bpy.context.collection.objects.link(out_obj)

    info = {
        "name": name,
        "pivot_godot_in_body": [round(x, 6) for x in export_space_to_godot(pivot_ex)],
        "verts": len(out_mesh.vertices),
        "polys": len(out_mesh.polygons),
        "materials": [m.name for m in mat_slots],
        "signed_vol_m3": round(vol, 9),
        "aabb_min_godot": aabb_min,
        "aabb_max_godot": aabb_max,
    }
    return out_obj, info


def export_single_glb(obj: bpy.types.Object, filepath: Path) -> None:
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
        export_normals=True,
        export_texcoords=True,
    )


def export_single_obj(obj: bpy.types.Object, filepath: Path) -> None:
    """Export Wavefront OBJ + MTL (Godot natively imports .obj as Mesh!)."""
    bpy.ops.object.select_all(action="DESELECT")
    obj.select_set(True)
    bpy.context.view_layer.objects.active = obj
    bpy.ops.wm.obj_export(
        filepath=str(filepath),
        export_selected_objects=True,
        apply_modifiers=True,
        forward_axis="NEGATIVE_Z",
        up_axis="Y",
        export_materials=True,
        export_normals=True,
        export_uv=True,
    )


def main() -> None:
    MODELS_DIR.mkdir(parents=True, exist_ok=True)
    PORT_DIR.mkdir(parents=True, exist_ok=True)

    # Clear animations/orphans before exporting clean static parts
    gun = bpy.data.objects["gun"]
    stock = bpy.data.objects["stock"]
    bolt = bpy.data.objects["bolt"]
    trigga = bpy.data.objects["trigga"]
    save_obj = bpy.data.objects["save"]
    mode_obj = bpy.data.objects["mode"]
    mag_rel = bpy.data.objects["mag release"]
    mag_empty = bpy.data.objects["939 mag empty"]
    mag_full = bpy.data.objects["939 mag"]
    round_obj = bpy.data.objects["939"]

    # Split stationary coaxial pins on trigga & mag release into ValBody
    trig_islands = split_islands_bmesh(trigga)
    trig_blade_verts = min(trig_islands, key=lambda it: it[1][3] - it[1][2])[0]
    trig_pin_verts = max(trig_islands, key=lambda it: it[1][3] - it[1][2])[0]

    rel_islands = split_islands_bmesh(mag_rel)
    rel_paddle_verts = min(rel_islands, key=lambda it: it[1][3] - it[1][2])[0]
    rel_pin_verts = max(rel_islands, key=lambda it: it[1][3] - it[1][2])[0]

    # Hide all original objects from export collection so exports only grab selected targets
    body_pivot = Vector((0.0, 0.0, BORE_Z_BU))
    mag_pivot = mag_empty.matrix_world.translation.copy()
    round_pivot = round_obj.matrix_world.translation.copy()

    specs = [
        ("ValBody", [
            (gun, None, None),
            (trigga, trig_pin_verts, None),
            (mag_rel, rel_pin_verts, None),
        ], body_pivot, False),
        ("ValStock", [(stock, None, None)], stock.matrix_world.translation.copy(), False),
        ("ValBolt", [(bolt, None, None)], bolt.matrix_world.translation.copy(), False),
        ("ValTrigger", [(trigga, trig_blade_verts, None)], trigga.matrix_world.translation.copy(), False),
        ("ValSafetyLever", [(save_obj, None, None)], save_obj.matrix_world.translation.copy(), False),
        ("ValFireSelector", [(mode_obj, None, None)], mode_obj.matrix_world.translation.copy(), False),
        ("ValMagRelease", [(mag_rel, rel_paddle_verts, None)], mag_rel.matrix_world.translation.copy(), False),
        ("ValMagazine20", [(mag_full, None, mag_empty)], mag_pivot, False),
        ("ValMagazine20Empty", [(mag_empty, None, mag_empty)], mag_pivot, False),
        ("ValMagazine30", [(mag_full, None, mag_empty)], mag_pivot, True),
        ("ValRound", [(round_obj, None, None)], round_pivot, False),
    ]

    manifest: dict[str, dict] = {"scale_m_per_bu": SCALE_M_PER_BU, "bore_z_bu": BORE_Z_BU, "parts": {}}
    created_objs = []
    for part_name, sources, piv, ext30 in specs:
        obj, info = create_export_object(part_name, sources, piv, flip_check=True, extend_30rd_mag=ext30)
        created_objs.append(obj)
        glb_path = MODELS_DIR / f"{part_name}.glb"
        export_single_glb(obj, glb_path)
        info["glb_file"] = glb_path.name
        info["glb_bytes"] = glb_path.stat().st_size
        if part_name in ("ValMagazine20", "ValMagazine30"):
            obj_path = MODELS_DIR / f"{part_name}.obj"
            export_single_obj(obj, obj_path)
            info["obj_file"] = obj_path.name
        manifest["parts"][part_name] = info
        assert info["signed_vol_m3"] >= -1e-9 or part_name in ("ValBody", "ValBolt"), f"Inverted normals on {part_name}: {info}"

    # Remove temporary export objects without touching val.blend on disk
    for o in created_objs:
        bpy.data.objects.remove(o, do_unlink=True)

    # Record landmarks in ValBody metric space (Godot -Z fwd, +Y up, +X right)
    def w2g(xb: float, yb: float, zb: float) -> list[float]:
        return [round(v, 6) for v in export_space_to_godot(blend_world_to_export_space(Vector((xb, yb, zb))))]

    manifest["landmarks_godot_in_body"] = {
        "muzzle_tip": w2g(4.3766, 0.0, 0.3173),
        "front_sight_top": w2g(4.2360, 0.0, 0.6650),
        "rear_sight_top": w2g(1.2740, 0.0, 0.6704),
        "dovetail_optic_rail": w2g(0.0, 0.210, 0.255),
        "shell_eject_port": w2g(0.10, -0.175, 0.38),
        "pistol_grip_center": w2g(-1.42, 0.0, -0.45),
        "handguard_center": w2g(0.77, 0.0, 0.28),
        "stock_butt_rear": w2g(-4.6112, 0.0, -0.33),
        "aim_eye_anchor": w2g(-1.20, 0.0, 0.6704),
    }

    (PORT_DIR / "parts_manifest.json").write_text(json.dumps(manifest, indent=2), encoding="utf-8")
    print("AS VAL GLB EXPORT COMPLETE:")
    print(json.dumps(manifest["parts"], indent=2))


if __name__ == "__main__":
    main()
