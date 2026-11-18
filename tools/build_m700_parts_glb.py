import math
import os
import bpy
import bmesh
from mathutils import Vector

SRC_GLB = r"d:\Decompile\godot-fps-cogito-master\Assets\m700.glb"
OUT_GLB = r"d:\Decompile\godot-fps-cogito-master\Assets\Weapons\M700\m700_parts.glb"

BOLT_ORIGIN = (0.05584554, 0.059166227, 0.0)
HANDLE_PIVOT = (-0.17537, 0.059166227, 0.0)
HAMMER_ORIGIN = (-0.24306, 0.059166227, 0.0)
MAG_ORIGIN = (0.040, -0.105, 0.0)
CARTRIDGE_ORIGIN = (0.0, 0.059166227, 0.0)

HANDLE_POLYS = set(range(94, 110)) | set(range(116, 132)) | set(range(240, 300))


def blender_to_m700(co: Vector) -> Vector:
    return Vector((co.x * 0.3, co.z * 0.3, -co.y * 0.3))


def m700_to_blender(v: Vector) -> Vector:
    return Vector((v.x, -v.z, v.y))


def make_pbr_mat(name: str, rgba: tuple, metallic: float, roughness: float):
    mat = bpy.data.materials.get(name)
    if mat is None:
        mat = bpy.data.materials.new(name=name)
    tree = mat.node_tree
    bsdf = None
    for node in tree.nodes:
        if node.type == "BSDF_PRINCIPLED":
            bsdf = node
            break
    if bsdf is None:
        bsdf = tree.nodes.new("ShaderNodeBsdfPrincipled")
    bsdf.inputs["Base Color"].default_value = rgba
    bsdf.inputs["Metallic"].default_value = metallic
    bsdf.inputs["Roughness"].default_value = roughness
    return mat


def create_object_from_polygons(name: str, src_obj, poly_indices: set, origin_m: tuple):
    mesh_data = src_obj.data
    orig_xf = src_obj.matrix_world
    nmat = orig_xf.inverted_safe().transposed().to_3x3()
    ox, oy, oz = origin_m

    bm = bmesh.new()
    vert_map = {}

    for pi in sorted(poly_indices):
        poly = mesh_data.polygons[pi]
        # Original normal in M700 space, then back into our exported Blender object space
        orig_n_m = Vector((
            (nmat @ poly.normal).x,
            (nmat @ poly.normal).z,
            -(nmat @ poly.normal).y,
        )).normalized()
        orig_n_b = m700_to_blender(orig_n_m).normalized()

        face_verts = []
        for vi in poly.vertices:
            if vi not in vert_map:
                m_pt = blender_to_m700(orig_xf @ mesh_data.vertices[vi].co)
                local_m = Vector((m_pt.x - ox, m_pt.y - oy, m_pt.z - oz))
                vert_map[vi] = bm.verts.new(m700_to_blender(local_m))
            face_verts.append(vert_map[vi])

        try:
            f = bm.faces.new(list(reversed(face_verts)))
        except ValueError:
            try:
                f = bm.faces.new(face_verts)
            except ValueError:
                continue
        f.material_index = poly.material_index
        f.normal_update()
        if f.normal.dot(orig_n_b) < 0.0:
            f.normal_flip()

    out_mesh = bpy.data.meshes.new(name)
    bm.to_mesh(out_mesh)
    bm.free()

    obj = bpy.data.objects.new(name, out_mesh)
    for slot in src_obj.material_slots:
        obj.data.materials.append(slot.material)
    obj.location = m700_to_blender(Vector(origin_m))
    bpy.context.collection.objects.link(obj)
    return obj


def add_bolt_collar_sleeve(bolt_obj, origin_m: tuple):
    ox, oy, oz = origin_m
    bm = bmesh.new()
    bm.from_mesh(bolt_obj.data)

    r = 0.0248
    n_sides = 8
    x0 = -0.17537 - ox
    x1 = -0.15003 - ox
    ring0 = []
    ring1 = []
    for k in range(n_sides):
        ang = math.radians(-180.0 + 22.5 + k * 45.0)
        dy = r * math.cos(ang)
        dz = r * math.sin(ang)
        ring0.append(bm.verts.new(m700_to_blender(Vector((x0, dy, dz)))))
        ring1.append(bm.verts.new(m700_to_blender(Vector((x1, dy, dz)))))

    center_x = 0.5 * (x0 + x1)
    for k in range(n_sides):
        kn = (k + 1) % n_sides
        f = bm.faces.new([ring0[k], ring0[kn], ring1[kn], ring1[k]])
        f.material_index = 0
        f.normal_update()
        outward = f.calc_center_median() - m700_to_blender(Vector((center_x, 0.0, 0.0)))
        if f.normal.dot(outward) < 0.0:
            f.normal_flip()

    bm.to_mesh(bolt_obj.data)
    bm.free()


def seal_handle_collar(handle_obj, pivot_m: tuple):
    bm = bmesh.new()
    bm.from_mesh(handle_obj.data)

    # Add a solid inner cylinder plug under the handle root collar so -75 deg swing shows no back-face gap.
    r = 0.0246
    n_sides = 8
    x0 = -0.0001
    x1 = 0.0253
    ring0 = []
    ring1 = []
    for k in range(n_sides):
        ang = math.radians(-180.0 + 22.5 + k * 45.0)
        dy = r * math.cos(ang)
        dz = r * math.sin(ang)
        ring0.append(bm.verts.new(m700_to_blender(Vector((x0, dy, dz)))))
        ring1.append(bm.verts.new(m700_to_blender(Vector((x1, dy, dz)))))

    center_x = 0.5 * (x0 + x1)
    for k in range(n_sides):
        kn = (k + 1) % n_sides
        f = bm.faces.new([ring0[k], ring0[kn], ring1[kn], ring1[k]])
        f.material_index = 0
        f.normal_update()
        outward = f.calc_center_median() - m700_to_blender(Vector((center_x, 0.0, 0.0)))
        if f.normal.dot(outward) < 0.0:
            f.normal_flip()

    bm.to_mesh(handle_obj.data)
    bm.free()


def add_box(bm: bmesh.types.BMesh, x0, x1, y0, y1, z0, z1, mat_idx: int, top_taper_x=(0.0, 0.0), top_taper_z=0.0):
    v000 = bm.verts.new(m700_to_blender(Vector((x0, y0, z0))))
    v100 = bm.verts.new(m700_to_blender(Vector((x1, y0, z0))))
    v101 = bm.verts.new(m700_to_blender(Vector((x1, y0, z1))))
    v001 = bm.verts.new(m700_to_blender(Vector((x0, y0, z1))))

    v010 = bm.verts.new(m700_to_blender(Vector((x0 + top_taper_x[0], y1, z0 + top_taper_z))))
    v110 = bm.verts.new(m700_to_blender(Vector((x1 + top_taper_x[1], y1, z0 + top_taper_z))))
    v111 = bm.verts.new(m700_to_blender(Vector((x1 + top_taper_x[1], y1, z1 - top_taper_z))))
    v011 = bm.verts.new(m700_to_blender(Vector((x0 + top_taper_x[0], y1, z1 - top_taper_z))))

    quads = [
        (v000, v001, v101, v100),  # bottom
        (v010, v110, v111, v011),  # top
        (v000, v100, v110, v010),  # left
        (v001, v011, v111, v101),  # right
        (v000, v010, v011, v001),  # back
        (v100, v101, v111, v110),  # front
    ]
    for q in quads:
        f = bm.faces.new(q)
        f.material_index = mat_idx


def create_hammer(mat_1b):
    bm = bmesh.new()
    # Main cocking piece shroud tail (slightly recessed behind shroud at fired, protruding at cocked)
    add_box(bm, -0.015, 0.022, -0.006, 0.008, -0.0065, 0.0065, 0, top_taper_x=(0.003, 0.0), top_taper_z=0.001)
    # Lower sear/indicator tang
    add_box(bm, -0.012, 0.018, -0.019, -0.006, -0.0045, 0.0045, 0, top_taper_x=(0.0, 0.0), top_taper_z=0.0)
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)

    mesh = bpy.data.meshes.new("Hammer")
    bm.to_mesh(mesh)
    bm.free()
    mesh.materials.append(mat_1b)

    obj = bpy.data.objects.new("Hammer", mesh)
    obj.location = m700_to_blender(Vector(HAMMER_ORIGIN))
    bpy.context.collection.objects.link(obj)
    return obj


def create_aics_magazine(mat_2b, mat_1b):
    bm = bmesh.new()
    # Upper steel feed-lip tower seated in stock magwell
    add_box(bm, -0.084, 0.084, 0.010, 0.095, -0.023, 0.023, 1, top_taper_x=(0.002, -0.002), top_taper_z=0.002)
    # Exposed AICS-10 polymer magazine body (slight Magpul slant at lower front/bottom)
    add_box(bm, -0.086, 0.086, -0.170, 0.012, -0.025, 0.025, 0, top_taper_x=(0.0, 0.0), top_taper_z=0.001)
    # Subtle side stiffening ribs (polymer 2b)
    for rx in (-0.052, 0.0, 0.052):
        add_box(bm, rx - 0.011, rx + 0.011, -0.158, -0.005, 0.025, 0.0275, 0)
        add_box(bm, rx - 0.011, rx + 0.011, -0.158, -0.005, -0.0275, -0.025, 0)
    # Flared baseplate (1b)
    add_box(bm, -0.092, 0.092, -0.184, -0.170, -0.0285, 0.0285, 1, top_taper_x=(0.003, -0.003), top_taper_z=0.002)
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)

    mesh = bpy.data.meshes.new("Magazine")
    bm.to_mesh(mesh)
    bm.free()
    mesh.materials.append(mat_2b)  # index 0
    mesh.materials.append(mat_1b)  # index 1

    obj = bpy.data.objects.new("Magazine", mesh)
    obj.location = m700_to_blender(Vector(MAG_ORIGIN))
    bpy.context.collection.objects.link(obj)
    return obj


def create_cartridge(mat_blt, mat_copper, mat_primer):
    bm = bmesh.new()
    # 7.62x51mm in m700 units (1 unit = 0.4451427 m -> 71.1 mm = 0.1597, base diameter 12.0 mm = radius 0.0135)
    # Profile segments along +X (center at 0): (x, radius, mat_idx_of_band_to_next)
    profile = [
        (-0.0798, 0.0001, 2),   # center primer rear
        (-0.0798, 0.0062, 2),   # primer face
        (-0.0798, 0.0134, 0),   # case head rim back
        (-0.0748, 0.0134, 0),   # rim edge
        (-0.0725, 0.0110, 0),   # extractor groove rear
        (-0.0685, 0.0110, 0),   # extractor groove front
        (-0.0672, 0.0135, 0),   # case base body
        (-0.0050, 0.0123, 0),   # tapered brass body
        (+0.0120, 0.0098, 0),   # shoulder taper
        (+0.0285, 0.0098, 1),   # neck mouth -> copper bullet
        (+0.0290, 0.0088, 1),   # bullet seating crimp
        (+0.0560, 0.0064, 1),   # spitzer mid ogive
        (+0.0740, 0.0024, 1),   # spitzer tip
        (+0.0798, 0.0004, 1),   # nose point
    ]
    n_sides = 10
    rings = []
    center_back = bm.verts.new(m700_to_blender(Vector((profile[0][0], 0.0, 0.0))))
    center_tip = bm.verts.new(m700_to_blender(Vector((profile[-1][0], 0.0, 0.0))))

    for px, pr, _ in profile[1:]:
        ring = []
        for k in range(n_sides):
            ang = 2.0 * math.pi * k / n_sides
            ring.append(bm.verts.new(m700_to_blender(Vector((px, pr * math.cos(ang), pr * math.sin(ang))))))
        rings.append(ring)

    # Cap back primer
    for k in range(n_sides):
        kn = (k + 1) % n_sides
        f = bm.faces.new([center_back, rings[0][kn], rings[0][k]])
        f.material_index = 2

    # Revolve rings
    for r_idx in range(len(rings) - 1):
        mat_i = profile[r_idx + 1][2]
        r0 = rings[r_idx]
        r1 = rings[r_idx + 1]
        for k in range(n_sides):
            kn = (k + 1) % n_sides
            f = bm.faces.new([r0[k], r0[kn], r1[kn], r1[k]])
            f.material_index = mat_i

    # Cap tip
    last_ring = rings[-1]
    for k in range(n_sides):
        kn = (k + 1) % n_sides
        f = bm.faces.new([last_ring[k], last_ring[kn], center_tip])
        f.material_index = 1

    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)

    mesh = bpy.data.meshes.new("Cartridge")
    bm.to_mesh(mesh)
    bm.free()
    mesh.materials.append(mat_blt)     # 0
    mesh.materials.append(mat_copper)  # 1
    mesh.materials.append(mat_primer)  # 2

    obj = bpy.data.objects.new("Cartridge", mesh)
    obj.location = m700_to_blender(Vector(CARTRIDGE_ORIGIN))
    bpy.context.collection.objects.link(obj)
    return obj


def main():
    os.makedirs(os.path.dirname(OUT_GLB), exist_ok=True)
    bpy.ops.wm.read_factory_settings(use_empty=True)
    bpy.ops.import_scene.gltf(filepath=SRC_GLB)

    src_bolt = bpy.data.objects["Cylinder.001"]
    all_polys = set(range(len(src_bolt.data.polygons)))
    body_polys = all_polys - HANDLE_POLYS

    bolt_obj = create_object_from_polygons("Bolt", src_bolt, body_polys, BOLT_ORIGIN)
    add_bolt_collar_sleeve(bolt_obj, BOLT_ORIGIN)

    handle_obj = create_object_from_polygons("BoltHandle", src_bolt, HANDLE_POLYS, HANDLE_PIVOT)
    seal_handle_collar(handle_obj, HANDLE_PIVOT)

    mat_1b = bpy.data.materials.get("1b") or make_pbr_mat("1b", (0.0319, 0.0319, 0.0319, 1.0), 1.0, 0.3)
    mat_2b = bpy.data.materials.get("2b") or make_pbr_mat("2b", (0.0, 0.0, 0.0, 1.0), 0.0, 0.7)
    mat_blt = make_pbr_mat("blt", (0.701961, 0.50196075, 0.0, 1.0), 1.0, 0.3)
    mat_copper = make_pbr_mat("bullet_copper", (0.58, 0.27, 0.12, 1.0), 0.9, 0.32)
    mat_primer = make_pbr_mat("primer_nickel", (0.76, 0.75, 0.72, 1.0), 1.0, 0.25)

    hammer_obj = create_hammer(mat_1b)
    mag_obj = create_aics_magazine(mat_2b, mat_1b)
    cart_obj = create_cartridge(mat_blt, mat_copper, mat_primer)

    # Delete original imported objects & orphan data
    to_remove = [o for o in bpy.data.objects if o not in {bolt_obj, handle_obj, hammer_obj, mag_obj, cart_obj}]
    for o in to_remove:
        bpy.data.objects.remove(o, do_unlink=True)
    for m in list(bpy.data.meshes):
        if m.users == 0:
            bpy.data.meshes.remove(m)

    bpy.ops.export_scene.gltf(
        filepath=OUT_GLB,
        export_format="GLB",
        use_selection=False,
        export_yup=True,
        export_apply=False,
        export_normals=True,
        export_materials="EXPORT",
    )
    print(f"Exported {OUT_GLB}")


if __name__ == "__main__":
    main()
