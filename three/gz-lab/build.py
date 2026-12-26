"""Canton shoreline study. Metres, east X north Y up Z. Blender --background."""
import bpy, math, sys, json, random
from mathutils import Vector
from pathlib import Path
from math import sin,cos,pi
base=Path(__file__).resolve().parent
phase=sys.argv[sys.argv.index('--')+1] if '--' in sys.argv else 'final'
s=bpy.context.scene
for ob in list(s.objects): bpy.data.objects.remove(ob,do_unlink=True)
s.name='Pearl'
s.render.engine='CYCLES'
s.render.resolution_x=1600
s.render.resolution_y=1068
s.render.resolution_percentage=100
s.cycles.samples=28
s.cycles.max_bounces=4
s.render.image_settings.file_format='PNG'
s.unit_settings.system='METRIC'
s['origin']='Approximate plaza level. East +X north +Y. Heights relative to plaza.'
s['calibration']='IBA, 2010, south skyline. Modern bridge modelled for present-day context.'
s.world.use_nodes=True
bg=next(x for x in s.world.node_tree.nodes if x.type=='BACKGROUND')
bg.inputs[0].default_value=(.153,.248,.47,1)
bg.inputs[1].default_value=.49
def camera(name,at,to,lens):
    d=bpy.data.cameras.new(name)
    o=bpy.data.objects.new(name,d)
    s.collection.objects.link(o)
    o.location=at
    o.rotation_euler=(Vector(to)-o.location).to_track_quat('-Z','Y').to_euler()
    d.sensor_fit='HORIZONTAL'
    d.sensor_width=36
    d.lens=lens
    d.clip_end=7500
    return o
s.camera=camera('A',(500,-1467,90),(6,0,197),40.1)
camera('B',(30,-48,4),(9,-12,62),21)
camera('C',(-295,680,65),(0,0,250),27)
camera('D',(-290,-1300,22),(-100,0,221),34)
light=bpy.data.lights.new('Evening key','SUN')
light.energy=2
light.angle=.19
light.color=(1,.82,.68)
o=bpy.data.objects.new('West',light)
s.collection.objects.link(o)
o.rotation_euler=(.62,-.73,-.12)
materials={}
def mat(key,rgb,metal=0,rough=.45,emit=0):
    m=bpy.data.materials.new(key)
    m.use_nodes=True
    bs=next(x for x in m.node_tree.nodes if x.type=='BSDF_PRINCIPLED')
    bs.inputs['Base Color'].default_value=(*rgb,1)
    bs.inputs['Metallic'].default_value=metal
    bs.inputs['Roughness'].default_value=rough
    if emit:
        bs.inputs['Emission Color'].default_value=(*rgb,1)
        bs.inputs['Emission Strength'].default_value=emit
    materials[key]=m
    return key
white=mat('Porcelain steel',(.72,.78,.85),.43,.26)
stone=mat('Cast concrete',(.23,.27,.33))
glass=mat('Curtain wall',(.038,.103,.17),.45,.14)
deck=mat('Plinth',(.25,.285,.335),.21,.43)
dark=mat('Weathered frame',(.068,.085,.103),.55,.34)
green=mat('River park',(.037,.094,.071))
river=mat('Water',(.012,.075,.12),.58,.18)
lamp=mat('Amber', (1,.55,.24),.08,.3,2.4)
cool=mat('Ice',(.4,.77,1),.18,.23,2.7)
blue=mat('Indigo',(.11,.21,.98),.25,.38,1.6)
red=mat('Beacon',(1,.042,.009),0,.22,3.9)
groups={}
meshdata={}
recipe=[]
def bucket(seq,m):
    return meshdata.setdefault((seq,m),([],[]))
def poly(seq,m,vs,fs):
    v,f=bucket(seq,m)
    j=len(v)
    v.extend(vs)
    f.extend(tuple(j+i for i in face) for face in fs)
def tube(seq,m,a,b,r,q=None,n=8,game=True):
    a,b=Vector(a),Vector(b)
    q=r if q is None else q
    if game: recipe.append([seq,m,*a,*b,r,q,n])
    d=b-a
    u=d.orthogonal().normalized()
    v=d.normalized().cross(u)
    rim=[cos(i*2*pi/n)*u+sin(i*2*pi/n)*v for i in range(n)]
    pts=[tuple(center+dir*radius) for center,radius in ((a,r),(b,q)) for dir in rim]
    faces=[(i,(i+1)%n,n+(i+1)%n,n+i) for i in range(n)]
    faces.extend([tuple(reversed(range(n))),tuple(range(n,2*n))])
    poly(seq,m,pts,faces)
def box(seq,m,x,y,z,w,d,h,game=False):
    if game:recipe.append([seq,m,x,y,z,w,d,h])
    vs=[(x+i*w/2,y+j*d/2,z+k*h/2) for k in [-1,1] for i,j in [(-1,-1),(1,-1),(1,1),(-1,1)]]
    fs=[(0,3,2,1),(4,5,6,7)]+[(i,(i+1)%4,(i+1)%4+4,i+4) for i in range(4)]
    poly(seq,m,vs,fs)
def oval(seq,m,z,h,ra,rb):
    vs=[(cos(i*pi/24)*ra,sin(i*pi/24)*rb,z+dz) for dz in [0,h] for i in range(48)]
    fs=[tuple(reversed(range(48))),tuple(range(48,96))]+[(i,(i+1)%48,(i+1)%48+48,i+48) for i in range(48)]
    poly(seq,m,vs,fs)
    recipe.append([seq,m,z,h,ra,rb])
# A ruled envelope, bottom and top ellipses specified separately.
def P(i,z,inner=1):
    a=i*pi/12
    t=z/450
    return Vector((inner*(40*cos(a)*(1-t)+27*cos(a+2.42)*t),inner*(30*sin(a)*(1-t)+20*sin(a+2.42)*t),z))
for i in range(24):
    tube('Shaft',white,P(i,0),P(i,450),1.02,.64,12)
for k in range(46):
    z=k*10
    for i in range(24):
        tube('Hoops',white,P(i,z),P(i+1,z),.45)
        if k<45 and (phase!='sample' or k<10):
            tube('Diagrid',stone,P(i,z,.98),P(i+1,z+10,.98),.29)
oval('Core',stone,0,453,8.7,6.6)
for lo,hi in [(1,33),(85,114),(147,169),(334,355),(370,438)]:
    for z in range(lo,hi,4):
        a,b=P(0,z),P(6,z)
        ra=math.hypot(a.x,b.x)*.85
        rb=math.hypot(a.y,b.y)*.84
        oval('Occupied',glass,z,3.8,ra,rb)
        oval('Floors',dark,z+3.75,.25,ra+.37,rb+.37)
for z,h,r,q in [(450,29,5.5,4.8),(479,57,4.1,3.5),(536,37,2.45,1.55),(573,27,1.25,.42)]:
    tube('Antenna',white,(0,0,z),(0,0,z+h),r,q,20)
for z in [466,481,495,515,535,556,581,598]:
    tube('Antenna',red if z>550 else white,(0,0,z),(0,0,z+1.4),6.1 if z<536 else 2.1)
oval('Plaza',deck,-1,1,79,60)
box('Banks',green,0,-990,-3,4900,2200,3)
box('Banks',river,0,301,-6,5000,389,1)
box('Banks',green,0,606,-3,1400,230,5,True)
box('Banks',deck,0,1610,-4,4100,1640,5)
for y in [108,494]:box('Edge',stone,0,y,-3,1600,4,6,True)
for i in range(45):
    t=i/45
    def arch(t):return (-462+21*sin(pi*t),109+387*t,13+55*sin(pi*t))
    def walk(t):return (-462-21*sin(pi*t),109+387*t,7+7*sin(pi*t))
    tube('Bridge',white,arch(t),arch(t+1/45),1.63)
    tube('Bridge',stone,walk(t),walk(t+1/45),4.8)
    if i%2==0:tube('Bridge',white,arch(t),walk(t),.21)
for x,y,w,d,h in [(-220,1440,70,70,439),(233,1470,85,84,530)]:
    tube('CBD',glass,(x,y,0),(x,y,h),w*.57,w*.4,24)
    for j in range(0,h,6):
        rr=w*(.57-.17*j/h)+.5
        tube('CBD',stone,(x,y,j),(x,y,j+.32),rr,n=24,game=False)
        for k in range(20):
            if (k**2+j*11+k*j)%7<4:continue
            box('CBD light',cool if k%3 else lamp,x+rr*cos(k*pi/10),y+rr*sin(k*pi/10),j+2.7,1.05,1.05,1.6)
    tube('CBD',cool,(x,y,h-3),(x,y,h),w*.41,n=24)
for x in ([] if phase in ("city","final") else [-221,-160,-102,155,210,266]):
    box('Residences',deck,x,-201,61,37,42,122,True)

def detail(z0,z1):
    for z in range(z0,z1,10):
        for i in range(24):
            a=P(i,z);b=P(i,z+10)
            direction=(b-a).normalized()
            tube('Seams',dark,a+.41*direction,a+.48*direction,1.034-z*.00082,n=12,game=False)
            tube('Seams',white,a-.13*direction,a+.24*direction,1.048-z*.00082,n=12,game=False)
            tangent=P(i+1,z)-a
            outer=a+(a-Vector((0,0,z))).normalized()*.7
            tube('Welds',dark,a+tangent*.08,a+tangent*.18,.51,n=10,game=False)
            tube('Brackets',stone,a+direction*.45,P(i+1,z+10,.98)*.14+a*.86,.22,game=False)
            if i%2==0:
                tube('LED',cool if z<140 else blue,outer+direction,outer+direction*1.63,.16,n=6,game=False)
detail(0,90 if phase=='sample' else 450)


# The colour programme is a night-time approximation of the published indigo view.
if phase in ('city','final'):
    bg.inputs[0].default_value=(.037,.064,.147,1)
    bg.inputs[1].default_value=.58
    light.energy=.66
    light.color=(.57,.71,1)
    def flood(name,col,power):
        b=next(n for n in materials[name].node_tree.nodes if n.type=='BSDF_PRINCIPLED')
        b.inputs['Emission Color'].default_value=(*col,1)
        b.inputs['Emission Strength'].default_value=power
    flood(white,(.062,.148,.66),.62)
    flood(stone,(.056,.079,.2),.57)
    flood(glass,(.01,.023,.065),.7)
    for k in range(1,46):
        z=k*10
        for i in range(24):
            a=P(i,z,1.018)
            b=P(i+1,z,1.018)
            tube('Cove',cool if k in [10,33,36,44] else blue,a,b,.34)
    for k in range(16):
        p=P(k*1.5,450,.87)
        p.z=451+3*sin(k*pi/8)
        tube('Pods',glass,p,p+Vector((0,0,2.9)),1.59,n=12)
        tube('Pods',lamp,p,p+Vector((0,0,.36)),1.69,n=12)
    for z in range(450,587,7):
        r=4.8 if z<525 else 2.3
        tube('Mast',cool,(0,0,z),(0,0,z+1.5),r)
    # A broken and sloping horizon rather than uniformly scattered windows.
    def house(x,y,h,w,d,hero=False):
        rng=random.Random(str(x)+' '+str(y))
        box('Urban',glass if rng.random()<.6 else dark,x,y,h*.5,w,d,h)
        box('Roof',dark,x,y,h+1,w*.9,d*.91,2)
        box('Roof',deck,x-w*.1,y,h+3,w*.43,d*.48,5)
        for level in range(3,int(h),4 if hero else 7):
            box('Surrounds',stone,x,y,level,w+.55,d+.55,.37)
            for f in [-1,1]:
                if level==3:
                    for edge in range(9):
                        box('Mullion',stone,x+(edge/8-.5)*w,y+f*(d*.5+.17),h*.5,.33,.37,h)
                    for edge in range(6):
                        box('Mullion',stone,x+f*(w*.5+.21),y+(edge/5-.5)*d,h*.5,.27,.45,h)
                for e in range(4):
                    if rng.random()<.78:continue
                    box('Lights',lamp if rng.random()<.75 else cool,x+f*(w*.5+.15),y+(e/4-.36)*d,level-1.4,.24,3,1.38)
            for face in [-1,1]:
                for i in range(7 if hero else 4):
                    if rng.random()<(.64 if hero else .84):continue
                    xx=x+w*((i+.5)/(7 if hero else 4)-.5)
                    box('Lights',lamp if rng.random()<.74 else cool,xx,y+face*(d*.5+.24),level-1.3,2.2,.24,1.56)
        if hero:
            for f in [-1,1]:
                for j in [-1,1]:box('Surrounds',deck,x+f*w*.47,y+j*d*.49,h*.5,1.32,1.7,h+.8)
            tube('Crown',dark,(x,y,h+3),(x,y,h+12),w*.21,1.5,12)
            tube('Crown',lamp,(x,y,h+12),(x,y,h+14),.35)
    for x in [-221,-160,-102,155,210,266]:house(x,-201,108+int(14*cos(x)),38,43,True)
    rng=random.Random(7734)
    for row in range(4):
        y=850+210*row
        for x in range(-1850,1850,72):
            if abs(x)<330 and row>1:continue
            house(x,y+rng.randint(0,54),rng.randint(35,98+row*35),rng.randint(28,54),rng.randint(33,53))
    for row in range(6):
        y=-315-row*130
        for x in range(-1300,1301,87):
            if abs(x+.31*y)<69 or abs(x-.21*y)<85:continue
            house(x,y,rng.randint(15,48 if row>1 else 83),rng.randint(28,58),rng.randint(34,66))
    for y in [-830,-620,-515,-413,-110,81,514]:
        box('Road',dark,0,y,.73,2600,17,.4)
        for i in range(-860,876,28):
            box('Lamps',lamp,i,y-7,3.65,1.1,1,.42)
            box('Masts',dark,i,y-7,2,.13,.13,3.42)
    for sign in [-1,1]:
        x=sign*85
        box('Road',dark,x,-505,.72,21,1150,.41)
        for j in range(-1040,64,23):
            box('Lamps',cool,x+sign*10,j,4.73,1,.82,.41)
            box('Masts',dark,x+sign*10,j,2,.17,.17,5.4)
    for x in range(-203,191,11):
        z=24-abs(x)*.065
        box('Arena',stone,x,607,z*.5,10.9,121,z,True)
        box('Arena',cool,x,607,z+.36,9.7,123,.36,True)
    for k in range(72):
        a=k*pi/36
        p=Vector((61*cos(a),46*sin(a),.2))
        tube('Arcade',stone,p,p+Vector((0,0,6.5)),.47)
        tube('Arcade',lamp,p+Vector((0,0,6.3)),p+Vector((0,0,6.64)),.64)
    oval('Canopy',dark,6.53,.43,63,48)
    for j in range(3):
        oval('Steps',deck,.07+.23*j,.23,78-j*1.7,59-j*1.1)
    # Cool horizon above warmer near-city haze.
    world=s.world.node_tree
    tc=world.nodes.new('ShaderNodeTexCoord')
    sep=world.nodes.new('ShaderNodeSeparateXYZ')
    grad=world.nodes.new('ShaderNodeMapRange')
    grad.inputs[1].default_value=-.47
    grad.inputs[2].default_value=.03
    ramp=world.nodes.new('ShaderNodeValToRGB')
    ramp.color_ramp.elements[0].color=(.009,.022,.072,1)
    ramp.color_ramp.elements[1].color=(.25,.165,.14,1)
    ramp.color_ramp.elements.new(.68).color=(.048,.105,.21,1)
    for output,inp in [(tc.outputs['Normal'],sep.inputs[0]),(sep.outputs['Z'],grad.inputs[0]),(grad.outputs[0],ramp.inputs[0]),(ramp.outputs[0],bg.inputs[0])]:
        world.links.new(output,inp)

for (seq,m),(vs,fs) in meshdata.items():
    if seq not in groups:
        groups[seq]=bpy.data.collections.new(seq)
        s.collection.children.link(groups[seq])
    mesh=bpy.data.meshes.new(seq+' '+m)
    mesh.from_pydata(vs,[],fs)
    mesh.update()
    obj=bpy.data.objects.new(mesh.name,mesh)
    groups[seq].objects.link(obj)
    mesh.materials.append(materials[m])
    if seq in ('Shaft','Hoops','Diagrid','Antenna','Spandrels'):
        for face in mesh.polygons:face.use_smooth=len(face.vertices)==4
bpy.context.view_layer.update()
if phase=='final':
    packed=[[v if isinstance(v,str) else round(v,3) for v in row] for row in recipe]
    (base/'canton.json').write_text(json.dumps(packed,separators=(',',':')),encoding='utf8')
bpy.ops.wm.save_as_mainfile(filepath=str(base/('Pearl-'+phase+'.blend')),compress=True)
