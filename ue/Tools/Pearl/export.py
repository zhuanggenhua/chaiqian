"""从已保存的原生工程导出一次网格、逐实例记录变换。永不另存改过枢轴的工程。"""
import bpy,json,sys,math
from mathutils import Matrix
from pathlib import Path
import numpy as np
sys.dont_write_bytecode=True
sys.path.insert(0,str(Path(__file__).resolve().parent))
from kit import SURF,rgb
from survey import RETIRED,VIEWS,FICUS
root=Path(bpy.data.filepath).parent
name='Backshore' if sys.argv[-1]=='Backshore' else 'Ficus' if '--' in sys.argv and sys.argv[sys.argv.index('--')+1:]==['Ficus'] else 'Pearl'
out=root/(name+'.fbx')
assert not out.exists(),out
src=bpy.context.scene
meshes={}
materials={}
placed=[]
seen={}
for o in sorted(src.objects,key=lambda o:o.name):
    o.select_set(False)
    if not o.get('Pearl'): continue
    if (o.get('Legacy') in FICUS)!=(name=='Ficus'):continue
    mesh=o.data
    key=mesh.name
    assert key.startswith('SM_PR_')
    assert o.name==key or o.name.startswith(key+'.')
    assert abs(o.rotation_euler.x)+abs(o.rotation_euler.y)<1e-6
    placed.append(dict(mesh=key,name=o.name,district=o['District'],xyz=list(o.location),
                       yaw=math.degrees(o.rotation_euler.z),scale=list(o.scale)))
    if key in seen:continue
    seen[key]=o
    assert len(mesh.uv_layers)>0 and len(mesh.materials)>0
    slots=[]
    for m in mesh.materials:
        if 'Legacy' in o:
            slot='Old%03d'%o['Legacy']
            m.name=slot
            materials[slot]=dict(legacy=o['Legacy'])
        else:
            slot=m.name
            assert slot.startswith('P_'),slot
            k=slot[2:]
            h,metal,rough,radiance,floor=SURF[k]
            materials[slot]=dict(rgb=rgb(h),metal=metal,rough=rough,radiance=radiance,
                 floor=floor,river=k=='Water',leaf=k in ('Willow','Fern','Banyan'))
        slots.append(slot)
    mesh.calc_loop_triangles()
    verts=np.empty((len(mesh.vertices),3),np.float32)
    mesh.vertices.foreach_get('co',verts.ravel())
    idx=np.empty((len(mesh.loop_triangles),3),np.int32)
    mesh.loop_triangles.foreach_get('vertices',idx.ravel())
    a,b,c=verts[idx[:,0]],verts[idx[:,1]],verts[idx[:,2]]
    assert np.all(np.isfinite(verts)) and np.all(np.linalg.norm(np.cross(b-a,c-a),axis=1)>1e-7),key
    meshes[key]=dict(slots=slots,min=verts.min(0).tolist(),max=verts.max(0).tolist(),tri=len(idx))
for key,o in seen.items():
    o.matrix_world=Matrix.Identity(4)
    o.select_set(True)
bpy.context.view_layer.update()
assert len(bpy.context.selected_objects)==len(meshes)
# 维持 Canton 主工程已实测的 FBX 东北上约定。
result=bpy.ops.export_scene.fbx(filepath=str(out),use_selection=True,object_types={'MESH'},
        axis_forward='-Y',axis_up='Z',apply_unit_scale=True,apply_scale_options='FBX_SCALE_UNITS',
        use_mesh_modifiers=True,mesh_smooth_type='FACE',bake_anim=False,use_triangles=True,
        path_mode='STRIP',use_custom_props=False)
assert result=={'FINISHED'}
data=dict(meshes=meshes,materials=materials,actors=placed,retire=sorted(FICUS if name=='Ficus' else RETIRED if name=='Pearl' else []),views=VIEWS if name=='Pearl' else {})
(root/(name+'.json')).write_text(json.dumps(data,indent=1,ensure_ascii=False),'utf8')
print('PEARL FBX',len(meshes),len(placed),len(materials),sum(m['tri'] for m in meshes.values()))

