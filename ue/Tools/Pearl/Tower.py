"""空白 Blender 只链接塔体 19 项到独立副本，复核旧配方后改角度、同步输出破坏面。"""
from pathlib import Path
from hashlib import sha256
import sys,struct,json,math
import bpy
import numpy as np
from mathutils import Vector,Matrix

here=Path(__file__).resolve().parent
sys.path.insert(0,str(here))
sys.dont_write_bytecode=True
from TowerGeometry import geometry

root=here.parents[1]
source=root/'SourceArt/Canton'
out=Path(sys.argv[sys.argv.index('--')+1])
out.mkdir(exist_ok=True,parents=True)
assert not any(out.iterdir()),out
legacy=json.loads((source/'Placement.json').read_text('utf8'))
labels=[legacy['SM_GZ%03d'%i]['label'] for i in range(19)]
if '--scene' in sys.argv:
    assert Path(bpy.data.filepath).name=='Pearl.blend'
    scene=bpy.context.scene
    parts=[scene.objects[k] for k in labels]
    from survey import clear_opera
    clear_opera(scene)
else:
    assert not bpy.data.filepath
    scene=bpy.data.scenes.new('Tower135')
    bpy.context.window.scene=scene
    scene.unit_settings.system='METRIC'
    with bpy.data.libraries.load(str(source/'GZ032.blend'),link=False) as (old,new):
        assert set(labels)<=set(old.objects)
        new.objects=labels.copy()
    parts=new.objects
    for name,obj in zip(labels,parts):
        assert name==obj.name,(name,obj.name)
        col=legacy['SM_GZ%03d'%labels.index(name)]['layer']
        if col not in scene.collection.children:
            scene.collection.children.link(bpy.data.collections.new(col))
        scene.collection.children[col].objects.link(obj)
    bpy.context.view_layer.update()

def read(mesh):
    xyz=np.empty((len(mesh.vertices),3),np.float32)
    mesh.vertices.foreach_get('co',xyz.ravel())
    return xyz

def damage(obj):
    mesh=obj.data
    mesh.calc_loop_triangles()
    vs=np.asarray([list(obj.matrix_world@v.co) for v in mesh.vertices],float)
    tri=np.empty((len(mesh.loop_triangles),3),'<i4')
    mesh.loop_triangles.foreach_get('vertices',tri.ravel())
    return (vs*[100,-100,100]).astype('<f4'),tri

def same_faces(mesh,faces):
    return len(mesh.polygons)==len(faces) and all(tuple(f.vertices)==ref for f,ref in zip(mesh.polygons,faces))

def digest(path):
    return sha256(path.read_bytes()).hexdigest()

# 同一 GZ032 由两份独立导出读回。若用户已修改原始模型或破坏面，停止重建。
original=Path(sys.argv[sys.argv.index('--base')+1]) if '--base' in sys.argv else root/'Content/Fabrication/Plaza.bin'
prior=geometry(2.42)
assert set(prior)==set(labels)
error=0.
with original.open('rb') as f:
    for i,obj in enumerate(parts):
        mesh=obj.data
        vs,faces=prior[obj.name]
        assert len(vs)==len(mesh.vertices) and len(mesh.materials)==1 and mesh.users==1,obj.name
        error=max(error,float(np.max(abs(np.asarray(vs)-read(mesh)))))
        assert error<.0001,(obj.name,error)
        assert same_faces(mesh,faces),obj.name
        old,verts,triangles=struct.unpack('<3i',f.read(12))
        xyz,tri=damage(obj)
        assert (old,verts,triangles)==(i,len(xyz),len(tri)),obj.name
        orig=np.frombuffer(f.read(12*verts),'<f4').reshape(-1,3)
        assert np.max(np.abs(orig-xyz))<.01,obj.name
        assert f.read(12*triangles)==tri.tobytes(),obj.name
        print('ORIGINAL',i,obj.name,len(vs),len(tri),error)
    tail=f.read()
del prior
angle=math.radians(135.)
revised=geometry(angle)
placements=[]
info={}
with (out/'Plaza.bin').open('wb') as patch:
    for i,obj in enumerate(parts):
        mesh=obj.data
        vs,faces=revised[obj.name]
        assert same_faces(mesh,faces) and len(vs)==len(mesh.vertices),obj.name
        mesh.vertices.foreach_set('co',np.asarray(vs,np.float32).ravel())
        mesh.update()
        obj['SourceTag']='SM_GZ%03d'%i
        obj['TwistDegrees']=135.
        xyz,tri=damage(obj)
        patch.write(struct.pack('<3i',i,len(xyz),len(tri)))
        patch.write(xyz.tobytes())
        patch.write(tri.tobytes())
        tag='SM_GZ%03d'%i
        key='SM_T135_%03d'%i
        placements.append(dict(tag=tag,mesh=key,label=obj.name,xyz=legacy[tag]['xyz']))
        info[key]=dict(tri=len(tri),slots=legacy[tag]['mats'],vertices=len(vs))
    patch.write(tail)
del revised
bpy.context.view_layer.update()
scene['CantonTower']='135 degrees / 24 columns / 46 rings'
file='Pearl135.blend' if '--scene' in sys.argv else 'Tower135.blend'
assert bpy.ops.wm.save_as_mainfile(filepath=str(out/file),compress=True)=={'FINISHED'}
for obj in scene.objects:obj.select_set(False)
for obj,item in zip(parts,placements):
    mesh=obj.data
    key=item['mesh']
    obj.name=key
    mesh.name=key
    mat=mesh.materials[0]
    mat.name=info[key]['slots'][0]
    assert mat.name==info[key]['slots'][0]
    matrix=obj.matrix_world.copy()
    matrix.translation-=Vector(item['xyz'])
    mesh.transform(matrix)
    obj.parent=None
    obj.matrix_world=Matrix.Identity(4)
    obj.hide_set(False)
    obj.hide_viewport=False
    obj.select_set(True)
    p=read(mesh)
    info[key].update(min=p.min(0).tolist(),max=p.max(0).tolist())
bpy.context.view_layer.update()
assert len(bpy.context.selected_objects)==19
assert bpy.ops.export_scene.fbx(filepath=str(out/'Tower135.fbx'),use_selection=True,object_types={'MESH'},
    axis_forward='-Y',axis_up='Z',apply_unit_scale=True,apply_scale_options='FBX_SCALE_UNITS',
    use_mesh_modifiers=True,mesh_smooth_type='FACE',bake_anim=False,path_mode='STRIP',use_custom_props=False)=={'FINISHED'}
spec=dict(parts=placements,meshes=info,legacy_error_m=error,base_sha256=digest(original),
          files={k:digest(out/k) for k in ['Tower135.fbx','Plaza.bin',file]})
(out/'Tower135.json').write_text(json.dumps(spec,indent=1),'utf8')
print('TOWER STAGED',len(parts),sum(r['tri'] for r in info.values()),spec['files'])


