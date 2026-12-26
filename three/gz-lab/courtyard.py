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
s.camera=camera('Front',(-1.2,-35,1.72),(0,-7,5.92),21.7)
camera('Elevation',(2,-86,22),(0,0,4),30)
camera('Eye',(0,-43,17.6),(0,0,12.7),18.3)
camera('Corner',(20,-23,4.2),(3.3,-6,5.45),22.8)
camera('Backwards',(-28,20.9,17.5),(-3,0,5.4),19.3)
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
    if m==0 and max(rgb)-min(rgb)<.19:
        nodes=mat.node_tree.nodes;links=mat.node_tree.links
        coord=nodes.new('ShaderNodeTexCoord')
        noise=nodes.new('ShaderNodeTexNoise')
        noise.inputs['Scale'].default_value=1.22 if max(rgb)>.44 else 2.288
        noise.inputs['Detail'].default_value=4.1
        links.new(coord.outputs['Object'],noise.inputs['Vector'])
        ramp=nodes.new('ShaderNodeValToRGB')
        for stop,factor,level in zip(ramp.color_ramp.elements,(.765,1.008),(.257,.684)):
            stop.position=level
            stop.color=(*[q*factor for q in rgb],1.)
        links.new(noise.outputs['Fac'],ramp.inputs['Fac'])
        links.new(ramp.outputs[0],bs.inputs['Base Color'])
        bump=nodes.new('ShaderNodeBump')
        bump.inputs['Strength'].default_value=.136
        bump.inputs['Distance'].default_value=.024
        links.new(noise.outputs['Fac'],bump.inputs['Height'])
        links.new(bump.outputs['Normal'],bs.inputs['Normal'])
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
    if os.environ.get('PEARL_HALL') and style:continue
    model(f'{style} · {x} / {z}',parts)
extras=src.with_suffix('.street.json')
if extras.exists():
    for name,verts,faces,colors in json.loads(extras.read_text('utf8')):
        if name=='canopy':
            # Retain each transform. The preview uses real leaf triangles
            # instead of a camera-facing texture or a flattened crown.
            import math,random
            from mathutils import Matrix
            rng=random.Random(38)
            color_ids={};pnts=[];tri=[];ids=[]
            for col,data in verts:
                transform=Matrix([data[n:n+4] for n in range(0,16,4)]).transposed()
                index=color_ids.setdefault(col,len(color_ids))
                for k in range(35):
                    angle=rng.random()*math.tau
                    length=rng.uniform(.044,.087);w=length*.48
                    center=Vector((rng.uniform(-.35,.35),rng.uniform(-.34,.34),rng.uniform(-.069,.069)))
                    a=Vector((math.cos(angle)*length,math.sin(angle)*length,.016))
                    b=Vector((-math.sin(angle)*w,math.cos(angle)*w,rng.uniform(-.025,.025)))
                    j=len(pnts)
                    for delta in [a,b,-a,-b]:
                        v=transform@(center+delta)
                        pnts.append((v.x,-v.z,v.y))
                    tri.extend([(j,j+1,j+2),(j,j+2,j+3)])
                    ids.extend([index,index])
            mesh=bpy.data.meshes.new('Leaf sprays')
            mesh.from_pydata(pnts,[],tri)
            for col in color_ids:mesh.materials.append(material(col,0))
            mesh.polygons.foreach_set('material_index',ids)
            block.objects.link(bpy.data.objects.new('Leaf sprays',mesh))
            continue
        mesh=bpy.data.meshes.new(name)
        mesh.from_pydata([(x,-z,y) for x,y,z in verts],[],faces)
        slots={}
        ids=[slots.setdefault(col,len(slots)) for col in colors]
        for col in slots:mesh.materials.append(material(col,0))
        mesh.polygons.foreach_set('material_index',ids)
        ob=bpy.data.objects.new(name,mesh)
        block.objects.link(ob)
    apron=src.with_suffix('.apron.json')
    if apron.exists():
        court=json.loads(apron.read_text('utf8'))
        model('Court',[(col,0,x,y/2,z,w,y,d) for kind,x,y,z,w,d,col in court if kind=='yard'])
        model('Paint and joints',[(col,0,x,y-.002,z,w,.004,d) for kind,x,y,z,w,d,col in court if kind=='trim'])
    else:
        model('Court',[(0x868783,0,0,.05,0,92.75,.1,24.2)])
bpy.ops.wm.save_as_mainfile(filepath=str(out),compress=True)
