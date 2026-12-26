"""Reopen the authoring file and reimport the shipping GLB in a blank scene."""
import bpy,sys,math
from pathlib import Path
from mathutils import Vector as V
root=Path(__file__).resolve().parent
def inspect():
 objs={o.get('joint'):o for o in bpy.context.scene.objects if o.type=='MESH'}
 assert len(objs)==19 and None not in objs
 assert not bpy.data.libraries
 assert all(len(o.data.uv_layers)==2 for o in objs.values())
 assert all(o.data.materials and o.get('meters')==2.8 for o in objs.values())
 return {k:(o.matrix_world.copy(),[o.matrix_world@v.co for v in o.data.vertices]) for k,o in objs.items()}
def limits(pts):
 return [f(p[i] for p in pts) for i in range(3) for f in (min,max)]
original=inspect()
bpy.ops.wm.read_factory_settings(use_empty=True)
assert 'FINISHED' in bpy.ops.import_scene.gltf(filepath=str(root/'ZH-01.glb'))
other=inspect()
assert set(original)==set(other)
for name,(old,verts) in original.items():
 m,pts=other[name]
 assert (old.translation-m.translation).length<.001,name
 assert max(abs(a-b) for a,b in zip(limits(verts),limits(pts)))<.002,name
allpts=[p for _,pts in other.values() for p in pts]
bounds=limits(allpts)
assert abs(bounds[4])<.002 and 22<bounds[5]<26
print('PASS GLB round trip',len(other),'joints, extents',bounds,flush=True)
