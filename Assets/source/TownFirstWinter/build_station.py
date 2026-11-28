"""Build the editable East Depot kit in background Blender and export its metre-scale modules."""

import json
import struct
import sys
import tempfile
from pathlib import Path

import bmesh
import bpy
from mathutils import Vector
from mathutils.bvhtree import BVHTree

# Blender's --python runner does not add the script's directory to the module path.
sys.path.insert(0, str(Path(__file__).resolve().parent))
from station_mesh import StationMesh
from station_models import MODELS
from station_spec import ASSETS, EXPORT, FINISHES, SOURCE, TEXTURES


def new_material(name, color, roughness):
    mat = bpy.data.materials.new(name)
    mat.diffuse_color = color
    mat.use_nodes = True
    shader = mat.node_tree.nodes.get("Principled BSDF")
    shader.inputs["Base Color"].default_value = color
    shader.inputs["Roughness"].default_value = roughness
    return mat, shader


def image_node(mat, name, position, data=False):
    image = bpy.data.images.load(str(TEXTURES / (name + ".png")), check_existing=True)
    image.name = name
    if data:
        image.colorspace_settings.name = "Non-Color"
    tex = mat.node_tree.nodes.new("ShaderNodeTexImage")
    tex.image = image
    tex.location = position
    return tex


def materials():
    finishes = {}
    for name in FINISHES:
        mat, shader = new_material("DepotSurface_" + name, (1, 1, 1, 1), 1)
        mat.use_fake_user = True
        albedo = image_node(mat, "Depot_" + name + "_albedo", (-580, 280))
        orm = image_node(mat, "Depot_" + name + "_orm", (-580, -100), True)
        separate = mat.node_tree.nodes.new("ShaderNodeSeparateColor")
        separate.location = (-260, -100)
        links = mat.node_tree.links
        links.new(albedo.outputs["Color"], shader.inputs["Base Color"])
        links.new(orm.outputs["Color"], separate.inputs["Color"])
        links.new(separate.outputs["Green"], shader.inputs["Roughness"])
        links.new(separate.outputs["Blue"], shader.inputs["Metallic"])
        finishes[name] = mat
    printed, shader = new_material("DepotPrint", (1, 1, 1, 1), .77)
    tex = image_node(printed, "Depot_print", (-400, 220))
    printed.node_tree.links.new(tex.outputs["Color"], shader.inputs["Base Color"])
    lit, shader = new_material("DepotLitGlass", (.93, .67, .32, 1), .34)
    shader.inputs["Emission Color"].default_value = (1, .61, .26, 1)
    shader.inputs["Emission Strength"].default_value = 1.25
    glass, shader = new_material("DepotWindow", (.26, .39, .39, .27), .24)
    shader.inputs["Alpha"].default_value = .27
    tracks, shader = new_material("DepotBootTracks", (1,1,1,1), 1)
    tex = image_node(tracks, "Depot_bootprints", (-400,220))
    tracks.node_tree.links.new(tex.outputs["Color"], shader.inputs["Base Color"])
    tracks.node_tree.links.new(tex.outputs["Alpha"], shader.inputs["Alpha"])
    return finishes, [printed, lit, glass, tracks]


def topology(obj):
    mesh = obj.data
    bm = bmesh.new()
    bm.from_mesh(mesh)
    bad_edge = sum(not e.is_manifold or not e.is_contiguous for e in bm.edges)
    bad_face = sum(f.calc_area() < 1e-10 for f in bm.faces)
    bm.free()
    mesh.calc_loop_triangles()
    if bad_edge or bad_face:
        raise ValueError(f"{obj.name}: {bad_edge} invalid edges, {bad_face} degenerate faces")
    return len(mesh.loop_triangles)


def bvh(obj):
    return BVHTree.FromPolygons([v.co.copy() for v in obj.data.vertices],
                                [tuple(f.vertices) for f in obj.data.polygons])


def check_paths(meshes):
    checks = []
    def segment(tree, a, b, want_hit, label):
        start, end = Vector(a), Vector(b)
        delta = end - start
        hit = tree.ray_cast(start, delta.normalized(), delta.length)[0]
        if (hit is not None) != want_hit:
            raise ValueError(f"{label} from {a} to {b}: {hit}")
        checks.append(label)
    for use_hull in (False, True):
        def target(name):
            root, visual = meshes[name]
            return bvh(next(obj for obj in root.children if obj.name.endswith("-colonly")) if use_hull else visual)
        ticket = target("TicketOffice")
        canopy = target("PlatformCanopy")
        for h in (.20, 1.0, 1.70):
            for y in (.05, .26, .47):
                segment(ticket, (3.85,y,h), (.60,y,h), False, "staff door")
            segment(ticket, (-2.45,.20,h), (1.6,.20,h), False, "staff circulation")
            for y in (-.75, -.10, .39):
                segment(canopy, (-6.2,y,h), (6.2,y,h), False, "platform aisle")
        for a,b,hit,label in (
            ((0,.25,.8),(0,.25,-.2),True,"office floor"),
            ((.4,.25,2.06),(.4,.25,3.2),True,"office ceiling"),
            ((-2.0,.05,1.25),(-3.3,.05,1.25),True,"west wall"),
            ((.2,.8,1.25),(.2,2,1.25),True,"rear wall"),
            ((.05,-2.55,.6),(.05,-1.3,.6),True,"counter face"),
            ((.05,-2.55,1.55),(.05,-1.3,1.55),False,"open service hatch"),
            ((3.7,.3,2.45),(2.25,.3,2.45),True,"door lintel"),
        ):
            segment(ticket,a,b,hit,label)
        segment(canopy, (.5,-.45,2.05),(.5,-.45,3.9),True,"shelter roof")
        segment(canopy, (-5.5,.0,1.00),(-5.5,1.4,1.0),True,"shelter post")
    return len(checks)


def package_gltf(document, binary, dest):
    """Store geometry in GLB. Every instance uses the same on-disk PBR/print atlases."""
    document.pop("images", None)
    document.pop("textures", None)
    document.pop("samplers", None)
    indices = {}
    def texture(name):
        if name not in indices:
            idx = len(indices)
            indices[name] = idx
            document.setdefault("images", []).append({"name":name, "uri":"Textures/" + name + ".png"})
            document.setdefault("textures", []).append({"source":idx, "sampler":0})
        return {"index":indices[name]}
    textured = set()
    for index, mat in enumerate(document.get("materials", [])):
        name = mat.get("name", "")
        pbr = mat.setdefault("pbrMetallicRoughness", {})
        if name.startswith("DepotSurface_"):
            prefix = "Depot_" + name.removeprefix("DepotSurface_")
            pbr.update(baseColorFactor=[1,1,1,1], baseColorTexture=texture(prefix+"_albedo"),
                       roughnessFactor=1, metallicFactor=1, metallicRoughnessTexture=texture(prefix+"_orm"))
            mat["occlusionTexture"] = texture(prefix+"_orm")
            textured.add(index)
        elif name == "DepotPrint":
            pbr.update(baseColorFactor=[1,1,1,1], baseColorTexture=texture("Depot_print"),
                       metallicFactor=0, roughnessFactor=.77)
            textured.add(index)
        elif name == "DepotWindow":
            mat["alphaMode"] = "BLEND"
            mat["doubleSided"] = True
        elif name == "DepotBootTracks":
            pbr.update(baseColorFactor=[1,1,1,1], baseColorTexture=texture("Depot_bootprints"),
                       metallicFactor=0, roughnessFactor=1)
            mat["alphaMode"] = "BLEND"
            mat["doubleSided"] = False
            textured.add(index)
    if not textured:
        raise ValueError(f"Missing authored materials: {dest.name}")
    if indices:
        document["samplers"] = [{"magFilter":9729, "minFilter":9987, "wrapS":33071, "wrapT":33071}]
    for mesh in document["meshes"]:
        for p in mesh["primitives"]:
            if p.get("material") in textured and "TEXCOORD_0" not in p["attributes"]:
                raise ValueError(f"Missing UV in {dest.name} {mesh['name']}")
    document["buffers"][0].pop("uri", None)
    desc = json.dumps(document, ensure_ascii=False, separators=(",",":")).encode("utf8")
    desc += b" " * (-len(desc) % 4)
    binary += bytes(-len(binary) % 4)
    total = 12 + 8 + len(desc) + 8 + len(binary)
    dest.write_bytes(struct.pack("<4sII", b"glTF", 2, total) + struct.pack("<I4s", len(desc), b"JSON")
                     + desc + struct.pack("<I4s", len(binary), b"BIN\x00") + binary)


def build():
    if not bpy.app.background:
        raise RuntimeError("Run in a separate background Blender process.")
    bpy.ops.wm.read_factory_settings(use_empty=True)
    bpy.context.preferences.filepaths.save_version = 0
    scene = bpy.context.scene
    scene.name = "East Depot | First Winter"
    scene.unit_settings.system = "METRIC"
    finishes, common = materials()
    roots, stats = {}, {}
    for name in ASSETS:
        finish = "worn" if name in {"RailPanel","BufferStop","WaterTower"} else "used"
        if name in {"StationClock","HornSpeaker"}:
            finish = "clean"
        collection = bpy.data.collections.new(name)
        scene.collection.children.link(collection)
        model = StationMesh(name, finish)
        MODELS[name](model)
        root, visual = model.finish_object(collection, [finishes[finish], *common])
        roots[name] = root, visual
        tris = topology(visual)
        hull_tris = sum(topology(o) for o in root.children if o != visual)
        stats[name] = {"triangles":tris, "collision_triangles":hull_tris, "parts":model.parts, "finish":finish}
    checks = check_paths(roots)
    with tempfile.TemporaryDirectory() as folder:
        for idx, (name, (root, visual)) in enumerate(roots.items()):
            bpy.ops.object.select_all(action="DESELECT")
            for obj in [root, *root.children]:
                obj.hide_set(False)
                obj.select_set(True)
            bpy.context.view_layer.objects.active = visual
            tmp = Path(folder) / (name + ".gltf")
            result = bpy.ops.export_scene.gltf(filepath=str(tmp), export_format="GLTF_SEPARATE",
                use_selection=True, export_yup=True, export_texcoords=True, export_image_format="NONE",
                export_animations=False, export_lights=False, export_cameras=False)
            if "FINISHED" not in result:
                raise RuntimeError(f"Blender glTF export failed: {name}")
            doc = json.loads(tmp.read_text(encoding="utf8"))
            if stats[name]["collision_triangles"] and not any(n.get("name","").endswith("-colonly") for n in doc["nodes"]):
                raise ValueError(f"Missing collision export for {name}")
            package_gltf(doc, (tmp.parent / doc["buffers"][0]["uri"]).read_bytes(), EXPORT / (name+".glb"))
            for obj in root.children:
                if obj != visual:
                    obj.hide_set(True)
            root.location = ((idx % 4 - 1.5)*16, (idx // 4 - 1.5)*12, 0)
    bpy.ops.object.select_all(action="DESELECT")
    _, ticket = roots["TicketOffice"]
    ticket.select_set(True)
    bpy.context.view_layer.objects.active = ticket
    for screen in bpy.data.screens:
        for area in screen.areas:
            if area.type == "VIEW_3D":
                area.spaces.active.region_3d.view_distance = 62
                area.spaces.active.shading.color_type = "TEXTURE"
    bpy.ops.file.pack_all()
    source_file = SOURCE / "EastDepot_FirstWinter.blend"
    bpy.ops.wm.save_as_mainfile(filepath=str(source_file), compress=True)
    return {"source":str(source_file), "assets":stats, "path_probes":checks}


if __name__ == "__main__":
    build()
