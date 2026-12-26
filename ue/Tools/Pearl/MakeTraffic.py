"""Author original street vehicles in metres. Blender X forward, Y left, Z up.
Each paintable shell and glazing module gets a separate mesh. Save both the
editable source and the indexed render stream from the same evaluated meshes.
"""
from pathlib import Path
import math,struct
import bpy,bmesh
from mathutils import Vector
from math import sin,cos,pi
base=Path(__file__).resolve().parents[2]
out=base/'SourceArt/Pearl/Traffic'
out.mkdir(parents=True,exist_ok=True)
bpy.ops.wm.read_factory_settings(use_empty=True)
scene=bpy.context.scene
scene.world=bpy.data.worlds.new('Pearl daylight')
# linear RGB, roughness, metal
spec={
'Enamel':(.035,.35,.25,.23,.48),'Pearl':(.82,.81,.73,.29,.32),
'Rubber':(.014,.015,.017,.74,0),'Seal':(.015,.018,.022,.37,.07),
'Glass':(.016,.039,.060,.102,.49),'Steel':(.37,.39,.40,.23,.85),
'Red':(.53,.007,.004,.16,.21),'Lamp':(.72,.81,.84,.14,.61),
'Plate':(.016,.16,.36,.33,.26),'Gold':(.95,.42,.025,.29,.22)}
mats=[]
for key,(r,g,b,rough,metal) in spec.items():
    m=bpy.data.materials.new(key)
    m.use_nodes=True
    shader=m.node_tree.nodes.get('Principled BSDF')
    shader.inputs['Base Color'].default_value=(r,g,b,1)
    shader.inputs['Roughness'].default_value=rough
    shader.inputs['Metallic'].default_value=metal
    mats.append(m)

def surface(poly,mat):
    f=bm.faces.new(poly)
    f.material_index=list(spec).index(mat)
    return f
def loft(rings,mat):
    last=None
    for ring in rings:
        row=[bm.verts.new(p) for p in ring]
        if last:
            for i in range(len(row)):
                surface([last[i-1],last[i],row[i],row[i-1]],mat)
        else: surface(row[::-1],mat)
        last=row
    surface(last,mat)
def rect(z,x,x2,w,c):
    return [(x,-w+c,z),(x+c,-w,z),(x2-c,-w,z),(x2,-w+c,z),(x2,w-c,z),(x2-c,w,z),(x+c,w,z),(x,w-c,z)]
def box(c,size,mat,angle=0):
    x,y,z=c;l,w,h=[s*.5 for s in size]
    loft([[(x+a*cos(angle)-t*sin(angle),y+b,z+a*sin(angle)+t*cos(angle)) for a,b in ((l,w),(-l,w),(-l,-w),(l,-w))] for t in [-h,h]],mat)
def rod(start,end,r,mat,n=8,r2=None):
    a=Vector(start);b=Vector(end);d=(b-a).normalized();u=d.orthogonal().normalized();v=d.cross(u)
    loft([[center+rad*(u*cos(i*2*pi/n)+v*sin(i*2*pi/n)) for i in range(n)] for center,rad in ((a,r),(b,r2 or r))],mat)
def build(k,glazing):
    van=k==2; taxi=k==0
    rear=(-1.47,-2.11,-2.34)[k]
    cap=(-.98,-1.93,-2.24)[k]
    top=(1.5,1.69,2.25)[k]
    nose=(1.30,1.43,1.94)[k]
    roof=(.49,.61,1.14)[k]
    belt=(.89,.97,1.08)[k]
    length=(2.36,2.30,2.56)[k];w=(.925,.965,.985)[k]
    if glazing:
        loft([rect(belt,rear,nose,w-.065,.145),rect(top-.08,cap,roof,w-.23,.15)],'Glass')
        return
    loft([rect(.19,-length+.15,length-.17,w-.11,.20),rect(.255,-length+.04,length-.04,w-.03,.21),
          rect(.48,-length,length,w-.015,.17),rect(belt-.16,-length+.035,length-.06,w,.245),
          rect(belt,-length+.145,length-.39,w-.07,.16)],'Enamel')
    for side in [-1,1]:
        y=side*(w-.01)
        for center in (-1.48,1.49):
            # wheel arch lip, tyres with separate sidewall, machined spokes
            r=.341 if not van else .372
            wheel=lambda lateral,z=0,x=0:(center,side*lateral,r+z)
            rod(wheel(w-.26),wheel(w+.022),r,'Rubber',26)
            rod(wheel(w+.018),wheel(w+.037),r*.71,'Seal',22)
            rod(wheel(w+.03),wheel(w+.051),.08,'Steel',16)
            for i in range(8):
                a=i*pi/4
                rod((center+.065*cos(a),side*(w+.045),r+.065*sin(a)),
                    (center+r*.69*cos(a+.16),side*(w+.044),r+r*.69*sin(a+.16)),.023,'Steel',6,.035)
            for i in range(12):
                a=i*pi/12;b=(i+1)*pi/12
                rod((center+(r+.042)*cos(a),y,r+(r+.042)*sin(a)),
                    (center+(r+.042)*cos(b),y,r+(r+.042)*sin(b)),.024,'Seal')
        box((0,y,.288),(2.2,.055,.08),'Seal')
        box((0,y,.343),(2.17,.056,.026),'Steel')
        if taxi:box((0,y,.637),(4.12,.025,.117),'Pearl')
        for x in (-1.02,.02,1.06):
            box((x,y,belt*.64),(.012,.014,belt*.50),'Seal')
        for x in (-.89,.15):
            box((x,y,belt-.155),(.174,.047,.034),'Steel')
        for lo,hi,rad in ((rear+.07,cap+.07,.055),(-.18,-.23,.055),(nose-.10,roof-.07,.05)):
            rod((lo,side*(w-.083),belt-.018),(hi,side*(w-.217),top-.054),rad,'Enamel')
        rod((rear+.09,side*(w-.062),belt),(nose-.09,side*(w-.062),belt),.022,'Steel')
        box((nose-.32,y,belt+.09),(.15,.21,.092),'Seal')
        box((nose-.30,side*(w+.07),belt+.114),(.18,.205,.083),'Enamel')
        if k:
            rod((cap+.20,side*.59,top+.038),(roof-.24,side*.59,top+.038),.028,'Steel')
        if van:
            box((-1.24,side*(w-.13),1.56),(2.08,.19,1.13),'Enamel')
            box((-1.27,side*(w-.026),1.61),(1.80,.018,.82),'Pearl')
            box((-1.25,side*(w-.015),1.41),(1.78,.019,.086),'Gold')
        for d in (-1,1):
            x=(length-.071)*d
            box((x,side*.60,belt-.235),(.095,.47,.127),'Lamp' if d>0 else 'Red')
            box((x,side*.811,belt-.24),(.107,.043,.068),'Gold')
    loft([rect(top-.109,cap-.085,roof+.09,w-.195,.121),rect(top-.023,cap,roof,w-.23,.15),
          rect(top,cap+.185,roof-.16,w-.315,.132)],'Enamel')
    box((.0,0,.205),(4.24,1.68,.107),'Seal')
    box((length-.036,0,.51),(.10,.836,.322),'Seal')
    for j in range(4):box((length+.015,0,.399+.071*j),(.012,.816,.016),'Steel')
    for d in (-1,1):
        box((d*(length+.018),0,.484),(.033,.44,.134),'Plate')
        for i in range(6):box((d*(length+.037),-.158+.064*i,.485),(.009,.024,.056),'Pearl')
    if taxi:
        box((-.10,0,top+.088),(.21,.62,.158),'Pearl')
        box((.01,0,top+.088),(.012,.59,.111),'Gold')
    elif not van:
        box((cap+.06,0,top-.041),(.28,1.47,.064),'Seal')
    else:box((-2.28,0,1.63),(.11,1.63,1.08),'Enamel')

data=bytearray(b'CAB1')
for k in range(3):
    for part in range(2):
        bm=bmesh.new()
        build(k,part)
        bmesh.ops.recalc_face_normals(bm,faces=list(bm.faces))
        if part==0:
            bmesh.ops.bevel(bm,geom=[e for e in bm.edges if e.calc_face_angle(0)>.78 and e.calc_length()>.36],
                            offset=.009,segments=2,affect='EDGES',clamp_overlap=True)
        bmesh.ops.triangulate(bm,faces=list(bm.faces))
        bm.normal_update()
        name=['CityTaxi','Crossover','Delivery'][k]+('_Glazing' if part else '_Chassis')
        mesh=bpy.data.meshes.new(name)
        ob=bpy.data.objects.new(name,mesh);scene.collection.objects.link(ob)
        for m in mats:mesh.materials.append(m)
        bm.to_mesh(mesh)
        ob.location.y=3.3*(k-1)
        data.extend(struct.pack('<i',len(bm.faces)))
        for f in bm.faces:
            # Reflection to UE (+Y right) already reverses winding.
            rgb=spec[mats[f.material_index].name]
            data.extend(struct.pack('<5fB',*rgb,int(f.material_index==0)))
            data.extend(struct.pack('<3f',f.normal.x,-f.normal.y,f.normal.z))
            for v in f.verts:data.extend(struct.pack('<3f',100*v.co.x,-100*v.co.y,100*v.co.z))
        print('TRAFFIC',name,len(bm.faces))
        bm.free()
(base/'Content/Fabrication/Traffic.bin').write_bytes(data)
scene.world.use_nodes=True
scene.world.node_tree.nodes['Background'].inputs[0].default_value=(.59,.74,.96,1)
bpy.ops.object.light_add(type='SUN',rotation=(.52,-.67,.33))
bpy.context.object.data.energy=3.8
bpy.ops.mesh.primitive_plane_add(size=90)
road=bpy.data.materials.new('Apron')
road.diffuse_color=(.16,.17,.19,1)
bpy.context.object.data.materials.append(road)
bpy.ops.object.camera_add(location=(10,-9,6.3))
scene.camera=bpy.context.object
scene.camera.rotation_euler=(Vector((0,0,1))-scene.camera.location).to_track_quat('-Z','Y').to_euler()
scene.camera.data.type='ORTHO';scene.camera.data.ortho_scale=11.6
scene.render.engine='CYCLES';scene.cycles.samples=5;scene.cycles.use_denoising=True
scene.render.resolution_x=1120;scene.render.resolution_y=760;scene.render.resolution_percentage=100
scene.render.filepath=str(out/'Fleet.png')
bpy.ops.wm.save_as_mainfile(filepath=str(out/'Fleet.blend'))
bpy.ops.render.render(write_still=True)
