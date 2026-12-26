import bpy, struct
from pathlib import Path
from collections import Counter
# GZ032 has the original tower angle. Only Pearl/Integrate.py installs the paired game meshes and breakable geometry.
root=Path(__file__).resolve().parents[2]/'Saved/LegacyGeometry'
root.mkdir(parents=True,exist_ok=True)
objects=sorted([m for m in bpy.context.scene.objects if m.type=='MESH' and not m.hide_render],key=lambda x:x.name)
assert len(objects)==162
with (root/'Plaza.bin').open('wb') as out:
 for i,o in enumerate(objects):
    m=o.data
    if i==113:
        uv=m.uv_layers.active.data
        print('APRON',[(tuple(round(x,3) for x in (o.matrix_world @ m.vertices[l.vertex_index].co)),tuple(round(x,3) for x in uv[l.index].uv)) for l in list(m.loops)[:12]])
    if i>71 and i not in (110,111,112,115,116,119,120,121,122,124):continue
    m.calc_loop_triangles()
    vs=[o.matrix_world @ v.co for v in m.vertices]
    print(i,o.name,len(vs),len(m.loop_triangles))
    out.write(struct.pack('<iii',i,len(vs),len(m.loop_triangles)))
    for v in vs:out.write(struct.pack('<fff',100*v.x,-100*v.y,100*v.z))
    for f in m.loop_triangles:out.write(struct.pack('<iii',*f.vertices))
