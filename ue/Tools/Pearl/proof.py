"""只读重开验证，独立记录取景、材质依赖和相机参数。"""
import bpy,sys,json,os
from mathutils import Vector
from pathlib import Path
sys.path.insert(0,str(Path(__file__).resolve().parent))
from survey import VIEWS

def cameras():
    s=bpy.context.scene
    for name,(at,to,lens) in VIEWS.items():
        if s.objects.get(name): continue
        data=bpy.data.cameras.new(name)
        obj=bpy.data.objects.new(name,data)
        s.collection.objects.link(obj)
        obj.location=at
        obj.rotation_euler=(Vector(to)-Vector(at)).to_track_quat('-Z','Y').to_euler()
        data.sensor_fit='HORIZONTAL'
        data.sensor_width=36
        data.lens=lens
        data.clip_end=8200
    s.camera=s.objects['Pearl_A']

def render(out,width,samples,keys):
    s=bpy.context.scene
    out.mkdir(exist_ok=False,parents=True)
    missing=[i.name for i in bpy.data.images if i.source=='FILE' and not i.packed_file and i.users and not Path(bpy.path.abspath(i.filepath)).is_file()]
    assert not missing,missing
    obs=[o for o in s.objects if o.type=='MESH' and not o.hide_render]
    assert all(len(o.material_slots) and all(m.material for m in o.material_slots) for o in obs)
    cameras()
    cycles=bpy.context.preferences.addons['cycles'].preferences
    backend=os.environ.get('PEARL_DEVICE','OPTIX')
    s.cycles.device='CPU'
    if backend!='CPU':
        cycles.compute_device_type=backend
        cycles.refresh_devices()
        assert any(d.type==backend for d in cycles.devices)
        for dev in cycles.devices:dev.use=dev.type==backend
        s.cycles.device='GPU'
    s.render.engine='CYCLES'
    s.cycles.samples=samples
    s.cycles.use_denoising=True
    s.cycles.max_bounces=4
    s.render.resolution_x=width
    s.render.resolution_y=round(width*.625)
    s.render.resolution_percentage=100
    s.render.image_settings.file_format='PNG'
    report=dict(source=bpy.data.filepath,version=bpy.app.version_string,views={},width=width,
        samples=samples,backend=backend,exposure=s.view_settings.exposure,meshes=len(obs),
        triangles=sum(sum(len(p.vertices)-2 for p in m.polygons) for m in set(o.data for o in obs)),
        materials=len(bpy.data.materials),unresolved=missing)
    for k in keys:
        s.camera=s.objects['Pearl_'+k]
        s.render.filepath=str(out/(k+'.png'))
        bpy.context.view_layer.update()
        report['views'][k]=[list(s.camera.location),list(s.camera.rotation_euler),s.camera.data.lens]
        assert bpy.ops.render.render(write_still=True)=={'FINISHED'}
        (out/'proof.json').write_text(json.dumps(report,indent=2),'utf8')
if __name__=='__main__':
    dest,width,samples,keys=sys.argv[sys.argv.index('--')+1:]
    render(Path(dest),int(width),int(samples),keys)

