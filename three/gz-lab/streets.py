"""Canton shoreline study. Metres, east X north Y up Z. Blender --background."""
import bpy, math, random
from mathutils import Vector
from pathlib import Path
from math import sin,cos,pi
base=Path(__file__).resolve().parent
phase='streets'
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
        if k<45:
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
detail(0,450)


# The colour programme is a night-time approximation of the published indigo view.
def streets():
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
    # South-bank morphology inferred from the IBA photograph. Ground level is
    # the plaza datum. The two long streets meet the old east-west routes.
    asphalt=mat('Basalt asphalt',(.123,.145,.168),.06,.72)
    paint=mat('Street paint',(.72,.71,.65),.05,.55)
    paving=mat('Promenade paving',(.38,.36,.31),.05,.7)
    render=mat('Limewash',(.67,.6,.47),.02,.68)
    warm=mat('Ochre tile',(.37,.19,.103),.03,.64)
    wall=mat('Ivory tile',(.53,.53,.51),.06,.47)
    sheet=mat('Factory zinc',(.155,.189,.217),.47,.42)
    rust=mat('Oxide roof',(.171,.083,.047),.23,.6)
    window=mat('Reflecting pane',(.024,.058,.091),.3,.19)
    dim=mat('Lit apartment',(.87,.54,.26),.04,.39,.82)
    frost=mat('Office light',(.39,.63,.83),.05,.3,.67)
    sodium=mat('Sodium arc',(1,.45,.105),.05,.31,5.3)
    bark=mat('Trunk',(.114,.063,.038))
    foliage=[mat('Canopy '+str(i),v,0,.77) for i,v in enumerate([(.034,.103,.052),(.058,.18,.071),(.098,.213,.063),(.026,.119,.086)])]
    box('South bank',green,0,-1300,-2,6600,2816,4)
    box('North bank',deck,0,2290,-2,6700,3000,4)
    box('Island',green,0,605,-2,1400,230,4)
    box('Channel',river,0,450,-5.2,6600,690,1)
    # Each street has its own local distance and lateral offset. The same
    # offsets drive the kerbs, markings, lights and tree lines.
    def strip(seq,m,ax,ay,bx,by,width,z,height=.06):
        length=math.hypot(bx-ax,by-ay)
        dx=(by-ay)/length*width/2
        dy=(ax-bx)/length*width/2
        rim=[(ax-dx,ay-dy),(ax+dx,ay+dy),(bx+dx,by+dy),(bx-dx,by-dy)]
        poly(seq,m,[(x,y,t) for t in [z-height,z] for x,y in rim],
             [(0,3,2,1),(4,5,6,7)]+[(i,(i+1)%4,(i+1)%4+4,i+4) for i in range(4)])
    def tree(x,y,size=1):
        key=random.Random(f'tree {x:.1f},{y:.1f}')
        h=size*key.uniform(6.8,10.3)
        tube('Planting',bark,(x,y,-.09),(x,y,h*.68),.22*size,.13*size,5,False)
        for j in range(3):
            col=key.choice(foliage)
            a=j*pi*2/3+key.random()
            cx=x+cos(a)*h*.16
            cy=y+sin(a)*h*.16
            vs=[];fs=[]
            for layer,(b,r) in enumerate([(.37,.12),(.61,.33),(.84,.28),(1,.083)]):
                for k in range(6):
                    angle=k*pi/3+layer*.33
                    rr=h*r*key.uniform(.75,1.21)
                    vs.append((cx+rr*cos(angle),cy+rr*sin(angle),h*(b+key.uniform(-.058,.058))))
                    if layer:
                        i=6*layer+k
                        t=6*layer+(k+1)%6
                        fs.extend([(i-6,t-6,t),(i-6,t,i)])
            fs.extend([(5,4,3,2,1,0),(18,19,20,21,22,23)])
            poly('Evergreens',col,vs,fs)
    avenues=[-110,-370,-598,-771,-955,-1148,77]
    def road(x,y,a,b,width,axis=False,garden=False):
        length=math.hypot(a-x,b-y)
        dx=(a-x)/length
        dy=(b-y)/length
        def at(t,side=0):return (x+t*dx+side*dy,y+t*dy-side*dx)
        def crossing(t):
            px,py=at(t)
            if axis:return min(abs(py-k) for k in avenues)<14
            return py<=-109 and min(abs(px-k) for k in [-95,86-(py+109)*121/1241,304-(py+109)*99/662 if py>=-771 else 403-(py+771)*40/549])<14
        def run(m,offset,w,t0,t1,z):
            strip('Boulevards',m,*at(t0,offset),*at(t1,offset),w,z)
        rng=random.Random(str((x,y,a,b)))
        z=.12 if axis else .08
        strip('Boulevards',asphalt,x,y,a,b,width,z,.2)
        for side in [-1,1]:
            edge=side*(width*.5)
            run(paving,edge+side*1.42,2.84,0,length,.19 if axis else .16)
            run(paint,edge-side*.72,.2,0,length,z+.012)
            if width>=19:
                for t in range(3,int(length-6),13):
                    run(paint,side*4.2,.21,t,t+5,z+.015)
            for t in range(7+10*side if side>0 else 7,int(length-6),34):
                if crossing(t):continue
                px,py=at(t,edge+side*.9)
                xx,yy=at(t,edge-side*1.75)
                tube('Masts',dark,(px,py,0),(px,py,7.9),.13,.093,5,False)
                tube('Masts',dark,(px,py,7.9),(xx,yy,8.4),.1,.073,5,False)
                box('Lamps',sodium,xx,yy,8.36,1.34,.87,.43)
                if axis and 360<px<457 and -1170<py<-655 and side<0:
                    point=bpy.data.lights.new('Lantern pool','POINT')
                    point.energy=1750
                    point.color=(1,.58,.26)
                    point.shadow_soft_size=.76
                    pole=bpy.data.objects.new('Lantern pool',point)
                    pole.location=(xx,yy,7.94)
                    s.collection.objects.link(pole)
            if garden:
                for t in range(2,int(length-5),10):
                    if crossing(t) or rng.random()<.09:continue
                    tree(*at(t+rng.random()*2,edge+side*rng.uniform(3.3,5.9)),rng.uniform(.87,1.43))
        run(paint,0,.33,0,length,z+.018)
        if width>=16:
            for t in range(21,int(length-22),48):
                if rng.random()<.44:continue
                side=rng.choice([-1,1])
                offset=side*2.3
                if crossing(t):continue
                strip('Traffic',rng.choice([wall,white,dark,warm,deck]),*at(t-2.3,offset),*at(t+2.3,offset),1.9,z+1.1,1.03)
                strip('Traffic',window,*at(t-1.35,offset),*at(t+1.18,offset),1.76,z+1.53,.46)
                run(cool,offset,1.68,t+side*2.22,t+side*2.33,z+.88)
                run(red,offset,1.62,t-side*2.22,t-side*2.33,z+.9)
    road(443,-1320,403,-771,21,True,True)
    road(403,-771,304,-109,21,True,True)
    road(207,-1350,86,-109,15,True,True)
    road(-93,-1310,-95,-109,19,True,True)
    for yy in avenues:
        road(-880,yy,900,yy,15 if yy!=-771 else 23,False,yy in [77,-771,-110,-370])
    # Near sample. Distinct materials, roof maintenance rails, vent housings,
    # sawtooth northlights and a projecting entrance above the loading bays.
    def block(x,y,w,d,floors,finish,industrial=False):
        rng=random.Random(f'block {x} {y}')
        h=floors*3.35+1.1
        label='Works' if industrial else 'Tenements'
        box(label,finish,x,y,h/2,w,d,h)
        box(label,sheet,x,y,h+.12,w+.58,d+.53,.27)
        for side in (-1,1):
            xx=x+side*w/2
            yy=y+side*d/2
            box(label,finish,xx,y,h+.54,.34,d,1.1)
            box(label,finish,x,yy,h+.54,w,.34,1.1)
            cols=max(3,round(w/3.9))
            rows=max(2,round(d/4.3))
            for level in range(floors):
                z=2.7+level*3.35
                for i in range(cols):
                    xx1=x+w*((i+.5)/cols-.5)
                    m=window if rng.random()<.81 else rng.choice([dim,dim,frost])
                    box(label,m,xx1,yy+side*.09,z,w/cols*.68,.21,1.85)
                for i in range(rows):
                    yy1=y+d*((i+.5)/rows-.5)
                    m=window if rng.random()<.8 else rng.choice([dim,frost])
                    box(label,m,xx+side*.09,yy1,z,.21,d/rows*.59,1.85)
                if not industrial and level>0:
                    for direction in [-1,1]:
                        bx=x+direction*(w/2-4.3)
                        box(label,finish,bx,yy+side*.72,z-.58,8.55,1.87,.85)
                        box(label,dark,bx,yy+side*1.59,z+.04,8.48,.15,.18)
            if industrial:
                box(label,rust,x,yy+side*.21,h/2,4.3,.34,h)
                box(label,sheet,x,yy+side*1.31,4,12,3,.44)
            else:
                for xx1 in [x-w*.31,x+w*.31]:
                    box(label,finish,xx1,yy+side*.94,h*.5,1.15,1.97,h+1.3)
            box(label,sheet,xx+side*.36,y-d*.25,h/2,.53,1.19,h+1)
        if floors>10:
            for side in [-1,1]:
                for edge in [-1,1]:
                    box(label,render,x+side*w*.465,y+edge*d*.485,h*.5,1.51,1.77,h+2)
                box(label,warm,x+side*(w/2+.24),y,h*.5,1.11,4.2,h+1.4)
        box(label,finish,x-w*.12,y,h+1.8,w*.41,d*.49,3.6)
        box(label,sheet,x-w*.12,y,h+3.68,w*.42,d*.52,.24)
        for offset in [0,3.3,6.6]:
            box(label,paint,x+w*.26,y-d*.28+offset,h+.8,3,2,1.38)
            box(label,dark,x+w*.26,y-d*.28+offset,h+1.52,2.35,1.79,.16)
    def shed(x,y,w,d,finish):
        box('Sheds',wall,x,y,6,w,d,12)
        for side in [-1,1]:
            for z in [4.1,9.6]:
                box('Sheds',window,x,y+side*d*.5,z,w-.7,.28,2.45)
                box('Sheds',window,x+side*w*.5,y,z,.28,d-1,2.45)
            for i in range(0,int(w),5):
                box('Sheds',warm,x-w/2+i,y+side*d*.5,6,.58,.83,12.1)
            for i in range(0,int(d),5):
                box('Sheds',warm,x+side*w*.5,y-d/2+i,6,.79,.54,12.1)
        bays=round(d/12)
        for i in range(bays):
            yy=y-d/2+d*i/bays
            lo=x-w*.51;hi=x+w*.51;top=yy+d/bays
            poly('Northlights',finish,[(lo,yy,12),(hi,yy,12),(hi,top,14.81),(lo,top,14.81)],[(0,1,2,3)])
            poly('Northlights',window,[(lo,top,12),(hi,top,12),(hi,top,14.81),(lo,top,14.81)],[(0,1,2,3)])
            for xx in [lo,hi]:
                poly('Northlights',wall,[(xx,yy,12),(xx,top,12),(xx,top,14.81)],[(0,1,2)])
            box('Northlights',paving,x,top,14.86,w*1.02,.43,.19)
    block(381,-1100,38,30,8,render,True)
    block(372,-1060,30,22,6,wall,True)
    shed(323,-1046,54,108,sheet)
    shed(256,-1040,50,86,rust)
    shed(302,-901,104,63,sheet)
    shed(488,-1038,64,114,sheet)
    for xx in [218,285,358,447,531]:
        for yy in range(-1120,-984,9):
            if xx!=358 or yy<-1077:tree(xx,yy,1.07)
    for x,y,f in [(-241,-482,19),(-179,-481,18),(-132,-463,18),(229,-438,30),(290,-432,29),(393,-475,28),(458,-462,31),(510,-468,30)]:
        block(x,y,43,33,f,wall)
    for x in [-210,-155,155,210,266]:
        house(x,-201,108+int(14*cos(x)),38,43,True)
    rng=random.Random(7734)
    for row in range(4):
        y=850+210*row
        for x in range(-1850,1850,72):
            if abs(x)<330 and row>1:continue
            house(x,y+rng.randint(0,54),rng.randint(35,98+row*35),rng.randint(28,54),rng.randint(33,53))
    # Break the flat lower edge of the district in the reverse view. At
    # >2 km individual window frames are subpixel, so keep rooftop form
    # and sparse illuminated rooms only on the two exposed long faces.
    skyline=mat('Hazy skyline',(.11,.145,.194),.1,.62,.33)
    far=mat('Distant ridge',(.114,.148,.206),.03,.89,.47)
    for sign in [-1,1]:
        for row in range(3):
            for i in range(-43,44):
                r=random.Random(f'{sign} {row} {i} skyline')
                x=i*76+r.uniform(-10,10)
                y=sign*(1295+row*241+r.uniform(0,120)) if sign<0 else 1860+row*240+r.uniform(0,142)
                h=r.uniform(35,116)+row*29+35*cos(i*.44+row)**3
                w=r.uniform(25,54)
                d=r.uniform(27,51)
                box('Horizon',skyline,x,y,h*.5,w,d,h)
                box('Horizon',skyline,x+4,y,h+4,w*.42,d*.6,9)
                if row==0:
                    for j in range(4,int(h),8):
                        if r.random()<.42:continue
                        box('Far rooms',r.choice([dim,frost]),x+r.uniform(-.32,.32)*w,y-sign*(d*.5+.11),j,r.uniform(2,9),.6,1.7)
        for i in range(-75,75):
            def ridge(k):
                h=125+65*sin(k*.31)+34*sin(k*.67)+12*sin(k*1.827)
                return (k*48,sign*2650,h)
            x0,y0,z0=ridge(i)
            x1,y1,z1=ridge(i+1)
            poly('Hills',far,[(x0,y0,-2),(x1,y1,-2),(x1,y1,z1),(x0,y0,z0)],[(0,1,2,3)])
    # Zinc exhaust stacks with caps and flashing on the industrial roofs.
    for ax,ay,w,d,saw in [(323,-1046,54,108,True),(256,-1040,50,86,True),
                          (488,-1038,64,114,True),(325,-1179,60,33,False),(387,-1180,37,29,False)]:
        z=14.1 if saw else (21.5 if ax==325 else 24.9)
        for idx in range(4 if saw else 2):
            xx=ax-w*.29+idx*3.5
            yy=ay+d*.33
            tube('Ventilation',sheet,(xx,yy,z-2.1),(xx,yy,z+1.85),.66,n=9,game=False)
            tube('Ventilation',paint,(xx,yy,z+1.6),(xx,yy,z+2.01),.91,.83,9,False)
            tube('Ventilation',dark,(xx,yy,z+2.01),(xx,yy,z+2.31),.86,.1,9,False)
        if saw:
            for k in range(0,int(w),7):
                for j in range(round(d/12)):
                    dy=d/round(d/12)
                    sy=ay-d/2+dy*j
                    xx=ax-w/2+k
                    tube('Roof joints',sheet,(xx,sy,12.09),(xx,sy+dy,14.88),.103,n=5,game=False)
        else:
            tube('Pipes',paving,(ax-w*.41,ay-d*.39,z+.5),(ax+w*.42,ay-d*.39,z+.5),.32,n=8,game=False)
            for side in [-1,1]:
                box('Pipes',dark,ax+side*w*.38,ay-d*.39,z+.22,1.05,1.49,.57)
    # Finer facades in the light industrial belt. Setbacks avoid the main
    # road, part of the old factories remains low against the tower base.
    for x,y,w,d,n in [(325,-1179,60,33,6),(387,-1180,37,29,7),(313,-1122,51,25,4),(464,-1120,38,22,4),
                      (264,-815,65,22,3),(145,-860,39,30,3),(86,-805,36,18,3),(565,-677,46,33,15),
                      (453,-680,39,42,16),(508,-672,45,40,14),(612,-687,37,44,15),(154,-526,55,29,2),
                      (52,-443,45,24,3),(313,-656,42,26,3),(232,-647,67,35,2),(30,-686,47,23,4),
                      (530,-843,42,30,6),(551,-901,55,21,5),(456,-874,38,57,3),(672,-518,44,41,20)]:
        block(x,y,w,d,n,render if x%3 else wall,n<9)
    for x,y,w,d in [(92,-889,42,58),(217,-875,43,67),(305,-732,59,30),(49,-540,45,47),
                    (457,-809,58,25),(575,-802,49,21),(546,-1010,30,57),(222,-303,68,40),(145,-289,43,36)]:
        shed(x,y,w,d,rust if x%2 else sheet)
    # Outer housing belts frame A without occupying the sightline down
    # the original boulevard. Insets vary by block, not per lit window.
    for x in [-852,-762,-669,-578,-488,-409,-328,-274,645,728,809,893]:
        for y in [-680,-313,-221,-36]:
            r=random.Random(f'housing {x} {y}')
            if y==-680 and x>0 and x<700:continue
            if abs(x+462)<45 and y==-36:continue
            house(x+r.randint(-13,15),y+r.randint(-9,9),r.randint(42,108),r.randint(34,54),r.randint(34,55))
    for x,y,n in [(-206,-273,14),(-145,-278,17),(-339,-504,25),(-408,-493,19),(-508,-464,24),
                  (398,-298,25),(466,-299,20),(556,-306,28),(627,-473,23),(484,-538,10)]:
        block(x,y,42,34,n,wall)
    # A few copper roof caps catch the skyline, with a real supporting drum.
    for x,y,n in [(229,-438,30),(290,-432,29),(393,-475,28),(458,-462,31),(510,-468,30)]:
        z=3.35*n+1.1
        for col in [-1,1]:
            px=x+col*15
            tube('Pavilions',render,(px,y,z),(px,y,z+5),5.52,n=12,game=False)
            tube('Pavilions',sheet,(px,y,z+5),(px,y,z+7),6.4,4.8,12,False)
            tube('Pavilions',sheet,(px,y,z+7),(px,y,z+12),4.8,.45,12,False)
            tube('Pavilions',lamp,(px,y,z+12),(px,y,z+13.5),.35,n=6,game=False)
    # Pocket parks and river boulevard. Leave gaps at approach roads.
    for x,y,sx,sy in [(47,-985,81,144),(255,-1150,25,15),(265,-567,67,13),(-22,-501,41,79),
                     (30,-287,36,49),(142,-706,23,38),(598,-550,67,12),(-164,-619,45,11),
                     (347,-845,9,34),(-80,-855,9,46),(-180,-339,53,8),(-256,-94,50,5),
                     (51,-150,29,10),(439,-620,53,5),(302,-539,27,19),(610,-1054,40,74)]:
        r=random.Random(f'garden {x} {y}')
        for i in range(min(108,max(12,sx*sy//20))):
            px=x+r.uniform(-sx,sx);py=y+r.uniform(-sy,sy)
            if min(abs(py-k) for k in avenues)<14:continue
            tree(px,py,r.uniform(.71,1.72))
    for i in range(-65,66):
        x=i*9.2
        if abs(x)<88:continue
        r=random.Random(f'promenade {i}')
        for y in [37,57]:
            if r.random()<.18:continue
            tree(x+r.uniform(-2,2),y+r.uniform(-6,5),r.uniform(.98,1.73))
    # Actual sloping reaches at the waterfront, warm parapet slots and
    # narrow piers give the evening reflections a broken silhouette.
    for x in range(-650,651,13):
        box('Seawall',paving,x,110.26,-2.35,12.75,.59,5.2)
        box('Seawall',dark,x,110.72,-3.94,13,.4,1.37)
        box('Seawall',dim,x,110.64,-.41,9.22,.15,.21)
    for x in [-346,-237,169,290]:
        box('Pontoons',sheet,x,117,-4.61,4.6,20,.78)
        box('Pontoons',deck,x,127,-4.47,36,5.52,.66)
        for xx in [x-15,x+15]:
            box('Pontoons',dark,xx,129,-4.54,1.2,1.2,3.24)
            box('Pontoons',lamp,xx,129,-2.89,.58,.58,.21)
        strip('Pontoons',paving,x,107,x,112,3.71,.17,.28)
        poly('Pontoons',deck,[(x-2,112,.18),(x+2,112,.18),(x+2,122,-4.1),(x-2,122,-4.1)],[(0,1,2,3)])
    for yy in [99,504]:
        for x in range(-644,641,19):
            tree(x,yy+(-4 if yy<200 else 6),1.13)
            box('Quay light',lamp,x,yy,1.9,.81,.82,1.12)
            box('Quay light',dark,x,yy,.82,.35,.35,1.6)
        box('Quay',paving,0,yy,.025,1380,8,.14)
    for y in [105,496]:
        for z in [.6,1.09]:box('Quay',dark,0,y,z,1380,.13,.12)
        for x in range(-689,690,6):box('Quay',dark,x,y,.63,.26,.21,1.28)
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

streets()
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
bpy.ops.wm.save_as_mainfile(filepath=str(base/('Pearl-'+phase+'.blend')),compress=True)
