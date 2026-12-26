"""空白后台进程打开 FBX，读回单位、轴向、枢轴、材质和三角形。"""
import bpy,sys,json
from pathlib import Path
import numpy as np
from mathutils import Vector
folder=Path(sys.argv[sys.argv.index('--')+1])
name='Backshore' if sys.argv[-1]=='Backshore' else 'Ficus' if sys.argv[-1]=='Ficus' else 'Pearl'
desc=json.loads((folder/(name+'.json')).read_text('utf8'))
assert bpy.ops.import_scene.fbx(filepath=str(folder/(name+'.fbx')),use_anim=False)=={'FINISHED'}
objects={o.name:o for o in bpy.context.scene.objects if o.name.startswith('SM_PR_')}
assert set(objects)==set(desc['meshes'])
errors={}
for key,o in objects.items():
    m=o.data
    row=desc['meshes'][key]
    m.calc_loop_triangles()
    assert len(m.loop_triangles)==row['tri'],key
    assert set(v.name for v in m.materials)==set(row['slots']),key
    assert m.uv_layers.active is not None and abs(o.location.length)<.0001
    vs=np.asarray([list(o.matrix_world@Vector(c)) for c in o.bound_box])
    delta=np.max(np.abs(np.array([row['min'],row['max']])-np.array([vs.min(0),vs.max(0)])))
    assert delta<.005,(key,delta)
    errors[key]=float(delta)
proof=dict(parts=len(errors),actors=len(desc['actors']),max_error_m=max(errors.values()),
           triangles=sum(m['tri'] for m in desc['meshes'].values()),axis='east / north / up')
(folder/('Roundtrip.json' if name=='Pearl' else name+'Roundtrip.json')).write_text(json.dumps(proof,indent=2),'utf8')
print('PEARL ROUNDTRIP',proof)

