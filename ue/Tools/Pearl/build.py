"""Blender -b --factory-startup --disable-autoexec GZ032.blend -P build.py -- outdir phase."""
import bpy,sys,json
from pathlib import Path
import numpy as np
sys.dont_write_bytecode=True
here=Path(__file__).resolve().parent
sys.path.insert(0,str(here))
from kit import Batch,collection,material
from survey import RETIRED,retain,TILES,PITCH
import bridges,proof
root=here.parents[1]
scene=bpy.context.scene
out=Path(sys.argv[sys.argv.index('--')+1])
phase=sys.argv[sys.argv.index('--')+2]
out.mkdir(exist_ok=True,parents=True)
file=out/'Pearl.blend'
assert not file.exists(),file

def recover():
    labels=json.loads((root/'SourceArt/Canton/Placement.json').read_text('utf8'))
    originals=sorted([o for o in scene.objects if o.type=='MESH' and not o.hide_render],key=lambda x:x.name)
    assert len(originals)==162
    for i,o in enumerate(originals):
        assert labels['SM_GZ%03d'%i]['label']==o.name
        o['SourceTag']='SM_GZ%03d'%i
        if i in (89,106,156):o.data.materials[0]=material('Home3')
        if i in (104,154):o.data.materials[0]=material('Home')
        if i==152:o.data.materials[0]=material('Office')
        if i not in RETIRED:continue
        o.hide_render=True
        o.hide_viewport=True
        if i in (85,102,134,135,137,151,141,132,76,127,129,97,109,147,159):continue
        m=o.data
        assert len(m.vertices)%8==0 and len(m.polygons)*8==len(m.vertices)*6,i
        block=Batch('Legacy%03d'%i,'Plaza')
        for n in range(len(m.vertices)//8):
            pts=[tuple(o.matrix_world@m.vertices[n*8+j].co) for j in range(8)]
            xyz=[sum(a)/8 for a in zip(*pts)]
            if not retain(i,*xyz):continue
            faces=[tuple(v-n*8 for v in m.polygons[6*n+j].vertices) for j in range(6)]
            block.add('Granite',pts,faces)
        part=block.finish()
        if part:
            part.data.materials[0]=o.data.materials[0].copy()
            part['Legacy']=i
    # 保护原件和破坏索引。将塔体和近景按用途移动到独立集合。
    for i,o in enumerate(originals):
        target=('Archive' if i in RETIRED else 'Tower' if i<19 else 'Base' if i<72 or 110<=i<=124
                else 'Haixinsha' if 127<=i<=144 else 'Court' if i<95 else 'Haizhu')
        c=collection('Original / '+target)
        for prev in list(o.users_collection):prev.objects.unlink(o)
        c.objects.link(o)

def terrain():
    directory=root/'SourceArt/Pearl/Terrain'
    spec=json.loads((directory/'Tiles.json').read_text('utf8'))
    for name,row in spec.items():
        x,y,nx,ny=TILES[name]
        w,h=row['size']
        z=np.fromfile(directory/(name+'.r16'),dtype='<u2').astype(np.float32)
        z=(z-32768)*(row['z_scale']/12800)
        # 与 UE 采用同一高度图。第一行在北。
        xx,yy=np.meshgrid(np.arange(w)*PITCH,np.arange(h-1,-1,-1)*PITCH)
        mesh=bpy.data.meshes.new('Terrain_'+name)
        mesh.vertices.add(w*h)
        mesh.vertices.foreach_set('co',np.column_stack((xx.ravel(),yy.ravel(),z)).astype(np.float32).ravel())
        j=np.arange(w*h,dtype=np.int32).reshape(h,w)[:-1,:-1].ravel()
        mesh.loops.add(len(j)*4)
        mesh.loops.foreach_set('vertex_index',np.column_stack((j,j+w,j+w+1,j+1)).ravel())
        mesh.polygons.add(len(j))
        mesh.polygons.foreach_set('loop_start',np.arange(len(j),dtype=np.int32)*4)
        mesh.update(calc_edges=True)
        mesh.materials.append(material('Earth'))
        ob=bpy.data.objects.new(mesh.name,mesh)
        collection('Landscape').objects.link(ob)
        ob.location=(x,y,0)
        ob['Layer']=name

def sky():
    world=scene.world.node_tree
    bg=next(n for n in world.nodes if n.type=='BACKGROUND')
    tex=world.nodes.new('ShaderNodeTexCoord')
    sep=world.nodes.new('ShaderNodeSeparateXYZ')
    ramp=world.nodes.new('ShaderNodeValToRGB')
    tex.location=(-1000,480);sep.location=(-789,480);ramp.location=(-555,480)
    world.links.new(tex.outputs['Normal'],sep.inputs[0])
    absolute=world.nodes.new('ShaderNodeMath');absolute.operation='ABSOLUTE'
    absolute.location=(-593,210)
    world.links.new(sep.outputs['Z'],absolute.inputs[0])
    world.links.new(absolute.outputs[0],ramp.inputs[0])
    ramp.color_ramp.elements[0].color=(.71,.79,.90,1)
    ramp.color_ramp.elements[1].color=(.042,.093,.22,1)
    ramp.color_ramp.elements.new(.21).color=(.245,.374,.626,1)
    world.links.new(ramp.outputs[0],bg.inputs[0])
    # 原生 Cycles 有界体积。UE 光雾由其正式关卡自行负责。
    haze=bpy.data.materials.new('Atmosphere')
    haze.use_nodes=True
    nodes=haze.node_tree.nodes
    vol=nodes.new('ShaderNodeVolumeScatter')
    vol.inputs['Color'].default_value=(.72,.83,.98,1)
    vol.inputs['Density'].default_value=.000245
    vol.inputs['Anisotropy'].default_value=.31
    out_node=next(n for n in nodes if n.type=='OUTPUT_MATERIAL')
    nodes.remove(next(n for n in nodes if n.type=='BSDF_PRINCIPLED'))
    haze.node_tree.links.new(vol.outputs[0],out_node.inputs['Volume'])
    atmosphere=Batch('MistVolume','Atmosphere')
    atmosphere.box('Earth',0,0,356,10600,10600,930)
    volume=atmosphere.finish()
    volume.data.materials[0]=haze
    del volume['Pearl']
    volume.display_type='WIRE'

recover()
import gardens
gardens.rebuild()
terrain()
bridges.quay()
bridges.haixin()
bridges.crossings()
if phase!='bridge':
    import landmarks,districts
    landmarks.make()
    districts.make()
    districts.surroundings()
    from survey import clear_opera
    clear_opera(scene)
    sky()
proof.cameras()
scene['Survey']='Canton / tower platform, X east Y north Z up, metres'
scene['Landscape']='Terrain/*.r16 mirrors; in UE use Landscape mode on the four peripheral tiles'
bpy.context.view_layer.update()
print('PEARL BUILD',len(scene.objects),len(bpy.data.meshes))
assert bpy.ops.wm.save_as_mainfile(filepath=str(file),compress=True)=={'FINISHED'}



