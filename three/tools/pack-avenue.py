"""Blender 5.2 --background --factory-startup -t 2 --python-exit-code 1 -P tools/pack-avenue.py
Export the actual UE source rigs. X/Z/-Y is Three's right-handed metre frame.
"""
from pathlib import Path
import bpy
import json
import os
import shutil
import struct
import zlib

ue=Path(os.environ.get('CANTON_PROJECT',Path(__file__).resolve().parents[2]/'ue'))
source=ue/'SourceArt/Pearl/StreetTrees'
target=Path(__file__).resolve().parents[1]/'gz-lab/avenue'
target.mkdir(exist_ok=True)
reference=json.loads((source/'TreeMeshes.json').read_text('utf8'))
buf=bytearray(b'GZT1')
for species in range(6):
    for zone in ('Stump','Stem','Crown'):
        label=f'SM_GZTree_{species}_{zone}'
        bpy.ops.object.select_all(action='DESELECT')
        status=bpy.ops.import_scene.fbx(filepath=str(source/(label+'.fbx')), use_custom_normals=True)
        assert status=={'FINISHED'},label
        obj,=bpy.context.selected_objects
        mesh=obj.data
        mesh.transform(obj.matrix_world)
        mesh.calc_loop_triangles()
        tri=mesh.loop_triangles
        assert len(tri)==reference[label]['triangles']
        tallest=max(v.co.z for v in mesh.vertices)
        assert abs(tallest-reference[label]['max'][2])<.01,(label,tallest)
        tint=mesh.color_attributes.active_color
        uv=mesh.uv_layers.active.data
        vertices,faces={},[[],[]]
        for t in tri:
            for i in t.loops:
                j=mesh.loops[i].vertex_index
                x,y,z=mesh.vertices[j].co
                u,v=uv[i].uv
                nx,ny,nz=mesh.corner_normals[i].vector
                c=tint.data[i if tint.domain=='CORNER' else j].color
                row=struct.pack('<3h3b2H3B',*[round(1000*k) for k in (x,z,-y)],
                    *[round(127*k) for k in (nx,nz,-ny)],
                    *[max(0,min(65535,round(65535*k))) for k in (u,v)],
                    *[round(k*255) for k in c[:3]])
                faces[t.material_index].append(vertices.setdefault(row,len(vertices)))
        assert len(vertices)<65536
        buf.extend(struct.pack('<III',len(vertices),len(faces[0]),len(faces[1])))
        buf.extend(b''.join(vertices))
        for group in faces:buf.extend(struct.pack(f'<{len(group)}H',*group))
        print(label,len(vertices),len(tri),flush=True)
(target/'street-trees.bin').write_bytes(zlib.compress(buf,9))
for part in ('Bark','Bark_N','Leaf','Leaf_N'):
    shutil.copyfile(source/('T_GZTree_'+part+'.png'),target/(part+'.png'))
shutil.copyfile(ue/'Content/Fabrication/Traffic.bin',target/'Traffic.bin')
shutil.copyfile(ue/'SourceArt/Finish/Textures/T_shop_names.png',target/'T_shop_names.png')
