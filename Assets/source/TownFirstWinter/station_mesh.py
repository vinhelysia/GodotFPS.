"""Closed mesh primitives, per-part atlas UVs and simple Godot collision shells."""

import math
import random

import bpy
from mathutils import Matrix, Vector

from station_spec import ATLAS_ASSETS, CELL, PRINTS, SHEET, SURFACES

BOX_FACES = [(0,3,2,1),(4,5,6,7),(0,1,5,4),(1,2,6,5),(2,3,7,6),(3,0,4,7)]


class StationMesh:
    def __init__(self, name, finish="used"):
        self.name = name
        self.finish = finish
        column = "ForecourtPaving" if name in {"SnowWindrow", "BootTrail"} else name
        self.asset = ATLAS_ASSETS.index(column)
        self.vertices, self.faces, self.face_materials, self.uvs = [], [], [], []
        self.collision_vertices, self.collision_faces = [], []
        self.parts = 0
        self.transform = Matrix.Identity(4)

    def _island(self, vertices, faces, family, solid=False, print_faces=None):
        transformed = [self.transform @ Vector(v) for v in vertices]
        offset = len(self.vertices)
        self.vertices.extend(transformed)
        if solid:
            co = len(self.collision_vertices)
            self.collision_vertices.extend(transformed)
            self.collision_faces.extend(tuple(co+i for i in f) for f in faces)
        self.parts += 1
        for index,face in enumerate(faces):
            self.faces.append(tuple(offset+i for i in face))
            points = [Vector(vertices[i]) for i in face]
            n = (points[1]-points[0]).cross(points[2]-points[0])
            axis = max(range(3),key=lambda a: abs(n[a]))
            uaxis,vaxis = ((1,2),(0,2),(0,1))[axis]
            coord = [(p[uaxis],p[vaxis]) for p in points]
            tag = print_faces.get(index) if print_faces else None
            if family == "footprints":
                self.face_materials.append(4)
                self.uvs.append([(0,0),(1,0),(1,1),(0,1)] if tag == "trail" else [(.002,.002)]*len(face))
                continue
            if tag:
                self.face_materials.append(1)
                xx, yy, w, h = PRINTS[tag]
                margin = 2
                left,right = xx+margin,xx+w-margin
                top,bottom = yy+margin,yy+h-margin
                if axis==1 and n.y>0:
                    left,right = right,left
            else:
                self.face_materials.append(2 if family=="light" else 3 if family=="glass" else 0)
                row = tuple(SURFACES).index(family) if family in SURFACES else 2
                rng = random.Random(self.asset*144103 + self.parts*79 + index*5)
                left = self.asset*CELL + 4 + rng.randrange(0,24)
                right = (self.asset+1)*CELL - 5 - rng.randrange(0,19)
                top = row*CELL + 4 + rng.randrange(0,15)
                bottom = (row+1)*CELL - 5 - rng.randrange(0,20)
                if rng.random()<0.5: left,right=right,left
            umin,umax = min(p[0] for p in coord), max(p[0] for p in coord)
            vmin,vmax = min(p[1] for p in coord), max(p[1] for p in coord)
            face_uv = []
            for u,v in coord:
                su = (u-umin)/max(umax-umin,1e-8)
                sv = (v-vmin)/max(vmax-vmin,1e-8)
                face_uv.append(((left+(right-left)*su)/SHEET,1-(bottom+(top-bottom)*sv)/SHEET))
            self.uvs.append(face_uv)

    def box(self, center, size, family, *, solid=False, label=None, top_label=None, angle=0):
        x,y,z=center
        a,b,c=[s*0.5 for s in size]
        corners=[(-a,-b,-c),(a,-b,-c),(a,b,-c),(-a,b,-c),
                 (-a,-b,c),(a,-b,c),(a,b,c),(-a,b,c)]
        if angle:
            rotate=Matrix.Rotation(angle,3,"Z")
            corners=[rotate@Vector(p) for p in corners]
        pts=[(px+x,py+y,pz+z) for px,py,pz in corners]
        self._island(pts,BOX_FACES,family,solid,{2:label,1:top_label})

    def beam(self, start, end, width, depth, family, *, solid=False):
        a,b=Vector(start),Vector(end)
        axis=(b-a).normalized()
        side=Vector((0,0,1)).cross(axis)
        if side.length<0.001: side=Vector((1,0,0))
        side.normalize()
        up=axis.cross(side).normalized()
        offsets=[side*s*width/2+up*t*depth/2 for s,t in [(-1,-1),(1,-1),(1,1),(-1,1)]]
        self._island([a+p for p in offsets]+[b+p for p in offsets],BOX_FACES,family,solid)

    def rings(self, rings, family, *, solid=False, close_ends=True, wrap=False):
        n=len(rings[0])
        faces=[]
        if close_ends: faces.append(tuple(reversed(range(n))))
        for k in range(len(rings) if wrap else len(rings)-1):
            t=(k+1)%len(rings)
            for i in range(n):
                j=(i+1)%n
                faces.append((k*n+i,k*n+j,t*n+j,t*n+i))
        if close_ends: faces.append(tuple(range((len(rings)-1)*n,len(rings)*n)))
        self._island([v for ring in rings for v in ring],faces,family,solid)

    def lathe(self, x,y, profile, family, sides=12, *, solid=False, hollow=False):
        rings=[[(x+r*math.cos(2*math.pi*i/sides),y+r*math.sin(2*math.pi*i/sides),z) for i in range(sides)] for z,r in profile]
        self.rings(rings,family,solid=solid,close_ends=not hollow,wrap=hollow)

    def rod(self, a,b,r,family, sides=8):
        a,b=Vector(a),Vector(b)
        axis=(b-a).normalized()
        right=axis.cross(Vector((0,0,1)))
        if right.length<0.01: right=Vector((1,0,0))
        right.normalize()
        up=axis.cross(right).normalized()
        ring=[r*(right*math.cos(i*math.tau/sides)+up*math.sin(i*math.tau/sides)) for i in range(sides)]
        self.rings([[a+v for v in ring],[b+v for v in ring]],family)

    def poly_z(self, xy, lo, hi, family, *, solid=False):
        # xy is counter-clockwise seen from above. Heights may vary per corner.
        bottom=[(x,y,lo[i] if isinstance(lo,(list,tuple)) else lo) for i,(x,y) in enumerate(xy)]
        top=[(x,y,hi[i] if isinstance(hi,(list,tuple)) else hi) for i,(x,y) in enumerate(xy)]
        self.rings([bottom,top],family,solid=solid)

    def finish_object(self, collection, materials):
        data=bpy.data.meshes.new(self.name)
        data.from_pydata(self.vertices,[],self.faces)
        data.update()
        for material in materials: data.materials.append(material)
        uv=data.uv_layers.new(name="DepotAtlas")
        for p,mat_id,coords in zip(data.polygons,self.face_materials,self.uvs):
            p.material_index=mat_id
            for i,pair in zip(p.loop_indices,coords):
                uv.data[i].uv=pair
        visual=bpy.data.objects.new(self.name,data)
        collection.objects.link(visual)
        root=bpy.data.objects.new(self.name+"_Origin",None)
        collection.objects.link(root)
        root.empty_display_type="PLAIN_AXES"
        root.empty_display_size=0.25
        visual.parent=root
        if self.collision_vertices:
            hull=bpy.data.meshes.new(self.name+"_collision")
            hull.from_pydata(self.collision_vertices,[],self.collision_faces)
            hull.update()
            collider=bpy.data.objects.new(self.name+"_body-colonly",hull)
            collection.objects.link(collider)
            collider.parent=root
            collider.display_type="WIRE"
            collider.hide_render=True
            collider.hide_set(True)
        return root,visual
