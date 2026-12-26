import bpy,json
from mathutils import Vector
from pathlib import Path
out=Path(bpy.data.filepath).parent
rows={}
for j,obj in enumerate(sorted([m for m in bpy.context.scene.objects if m.type=='MESH' and not m.hide_render],key=lambda x:x.name)):
    vs=[obj.matrix_world @ v.co for v in obj.data.vertices]
    lo=[min(v[i] for v in vs) for i in range(3)]
    hi=[max(v[i] for v in vs) for i in range(3)]
    rows['SM_GZ%03d'%j]=dict(label=obj.name,extent=[b-a for a,b in zip(lo,hi)],mid=[(b+a)/2 for a,b in zip(lo,hi)],tri=sum(len(p.vertices)-2 for p in obj.data.polygons),uv=len(obj.data.uv_layers))
print('WORLD',rows['SM_GZ017'])
(out/'WorldBounds.json').write_text(json.dumps(rows,ensure_ascii=False,indent=1),'utf8')
