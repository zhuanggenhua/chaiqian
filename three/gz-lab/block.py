# Run in a disposable background process on Pearl-streets.blend.
import bpy, json, os
from mathutils import Vector
from pathlib import Path
s=bpy.context.scene
src=Path(os.environ['PEARL_BLOCK'])
out=Path(os.environ['PEARL_SAVE'])
assert not out.exists()
plots=json.loads(src.read_text('utf8'))
# Display the battle block as a separate study without modifying the skyline collection.
for obj in s.objects:
    if obj.type=='MESH': obj.hide_render=True; obj.hide_set(True)
block=bpy.data.collections.new('Pearl studio courtyard')
s.collection.children.link(block)
def camera(name,at,to,lens):
    data=bpy.data.cameras.new(name)
    ob=bpy.data.objects.new(name,data)
    block.objects.link(ob)
    ob.location=at
    ob.rotation_euler=(Vector(to)-ob.location).to_track_quat('-Z','Y').to_euler()
    data.sensor_width=36
    data.sensor_fit='HORIZONTAL'
    data.lens=lens
    return ob
s.camera=camera('Front',(-1.2,-29,1.64),(0,-5,5.1),22)
camera('Corner',(16,-19,4.8),(2,-4,5.1),21)
camera('Backwards',(-18,17,12),(1,0,6),22)
s.render.resolution_x=1600
s.render.resolution_y=944
bg=next(n for n in s.world.node_tree.nodes if n.type=='BACKGROUND')
for link in list(bg.inputs[0].links):s.world.node_tree.links.remove(link)
bg.inputs[0].default_value=(.74,.83,1,1)
bg.inputs[1].default_value=.78
s.view_settings.exposure=.45
s.objects['West'].rotation_euler=(.84,.32,-.24)
cache={}
def material(col,m):
    if (col,m) in cache:return cache[col,m]
    mat=bpy.data.materials.new(f'{col:06X} / {m}')
    mat.use_nodes=True
    bs=next(n for n in mat.node_tree.nodes if n.type=='BSDF_PRINCIPLED')
    rgb=[((col>>i & 255)/255)**2.2 for i in (16,8,0)]
    if m==6:rgb=(.34,.108,.055)
    if 2<=m<=5:rgb=[(.03,.068,.085),(.02,.04,.053),(.29,.23,.16),(.12,.20,.24)][m-2]
    bs.inputs['Base Color'].default_value=(*rgb,1)
    bs.inputs['Roughness'].default_value=.17 if 2<=m<=5 else .62
    bs.inputs['Metallic'].default_value=.47 if 1<=m<=5 else 0
    cache[col,m]=mat
    return mat
def model(name,parts):
    v=[];f=[];indices=[];slots={}
    for col,m,x,z,y,w,h,d,*pitch in parts:
        j=len(v)
        v.extend((x+a*w/2,-y+b*d/2,z+c*h/2+a*(pitch[0] if pitch else 0)/2) for c in (-1,1) for a,b in ((-1,-1),(1,-1),(1,1),(-1,1)))
        f.extend(tuple(j+i for i in face) for face in ((3,2,1,0),(4,5,6,7),(0,1,5,4),(1,2,6,5),(2,3,7,6),(3,0,4,7)))
        indices.extend([slots.setdefault((col,m),len(slots))]*6)
    mesh=bpy.data.meshes.new(name)
    mesh.from_pydata(v,[],f)
    for pair in slots:mesh.materials.append(material(*pair))
    mesh.polygons.foreach_set('material_index',indices)
    obj=bpy.data.objects.new(name,mesh)
    block.objects.link(obj)
    mod=obj.modifiers.new('Concrete edges','BEVEL')
    mod.width=.018;mod.segments=1
model('Pavement',[(0x737471,0,0,-.04,0,320,.08,320)])
for x,z,style,parts in plots:
    if src.stem=='sample' and (x or z):continue
    model(f'{style} · {x} / {z}',parts)
extras=src.with_suffix('.street.json')
if extras.exists():
    for name,verts,faces,colors in json.loads(extras.read_text('utf8')):
        mesh=bpy.data.meshes.new(name)
        mesh.from_pydata([(x,-z,y) for x,y,z in verts],[],faces)
        slots={}
        ids=[slots.setdefault(col,len(slots)) for col in colors]
        for col in slots:mesh.materials.append(material(col,0))
        mesh.polygons.foreach_set('material_index',ids)
        ob=bpy.data.objects.new(name,mesh)
        block.objects.link(ob)
    model('Court',[(0x98978e,0,0,.05,0,24,.1,24)]+[(0xa9a79e,0,x,.112,z,.994,.024,.994) for x in [i+.5 for i in range(-12,12)] for z in [i+.5 for i in range(-12,12)]])
bpy.ops.wm.save_as_mainfile(filepath=str(out),compress=True)
