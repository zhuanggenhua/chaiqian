"""Pearl studio, northern street. Run on a copy of the existing court study.
PEARL_NORTH = mass, sample or finish. See progress.md for coordinate limits.
"""
import bpy
import json
import math
import os
import random
from pathlib import Path
from mathutils import Vector

stage = os.environ.get('PEARL_NORTH', 'finish')
out = Path(os.environ['PEARL_SAVE'])
if out.exists() or out.with_suffix('.json').exists():
    raise FileExistsError(out)
s = bpy.context.scene
street = bpy.data.collections.new('珠影北街 / North')
s.collection.children.link(street)
stone, dark, brick, window = 0xc3b9aa, 0x344148, 0x9c513d, 0x234355
ivory, roof, brown, rail = 0xe5dfd2, 0x54616a, 0x724035, 0x899696
lamps = [0xefa85d,0xffd8a4,0x83bcd1,0xbcdde9]
plots = {}
cache = {}
detail = stage == 'finish'
def view(name,eye,look,lens):
    ob=bpy.data.objects.new(name,bpy.data.cameras.new(name))
    street.objects.link(ob)
    ob.location=eye
    ob.rotation_euler=(Vector(look)-ob.location).to_track_quat('-Z','Y').to_euler()
    ob.data.sensor_width=36
    ob.data.sensor_fit='HORIZONTAL'
    ob.data.lens=lens
    return ob

s.camera=view('Arcade',(-15.7,85,1.76),(-16,116,4.85),22)
view('Rotunda',(15,72,4.65),(-1,92,7.59),20.5)
view('Aerial',(-88,46,59),(1,121,3),27)
def part(color,x,y,z,w,h,d,rz=0,ry=0,glow=0):
    pieces.append([color,*[round(c,4) for c in (x,y,z,w,h,d,rz,ry,glow)]])
def lot(label,x,z,w,d):
    global pieces
    pieces=plots.setdefault(label,[])
    part(0x928f85,x,-.032,z,w,.164,d)

# Relative heights, door rhythm and the gabled and cylindrical frontage come
# from the archived photographs. Plots are adapted to the battle boundaries.
lot('东廊及西廊',-16,-117,49.2,63)
for sign in [-1,1]:
    x=-16+13.6*sign
    part(brick if sign==1 else stone,x,5.65,-117,19.6,11.2,58)
    part(ivory,x,11.47,-117,20,.44,58.34)
    if sign==1:
        for i in range(32):
            a=i*math.tau/32
            part(window,5.35+3.65*math.sin(a),6.86,-90.32+3.65*math.cos(a),.736,13.62,.35,0,a)
for sign in [-1,1]:
    part(0x668395,-16+sign*1.98,9.2,-117,4.33,.16,58,-sign*.4)

if stage!='mass':
    # Thin translucent roof and repeating structural purlins, not a solid gable.
    for i in range(19):
        z=-88-3.22*i
        for sign in [-1,1]:
            part(dark,-16+sign*1.97,9.05,z,4.33,.2,.15,-sign*.4)
            part(dark,-16+sign*3.74,4.17,z,.18,8.27,.21)
            for h in [3.48,7.64,8.18]:
                part(rail,-16+sign*3.62,h,z-1.57,.52,.16,3.21)
            for h in [1.57,5.56]:
                part(window,-16+sign*3.77,h,z-1.61,.12,2.95,3.06)
                part(rail,-16+sign*3.64,h,z-1.61,.1,2.95,.075)
                part(rail,-16+sign*3.64,h+.91,z-1.61,.1,.067,3.15)
            if i%3==0:
                part(brown if sign>0 else dark,-16+sign*3.48,3.18,z-1.56,.73,.45,3.17)
                part(0xffe4a2,-16+sign*3.14,3.08,z-1.56,.064,.094,2.88,0,0,1.6)
        for k in range(10):
            angle=(k-4.5)*.198
            part(dark,-16+4.29*math.sin(angle),10.55-4.29*math.cos(angle),z,.91,.069,.075,angle)
        part(dark,-16,8.10,z,.078,3.58,.09)
    for i in range(32):
        a=i*math.tau/32
        x=5.35+3.86*math.sin(a)
        z=-90.32+3.86*math.cos(a)
        part(rail,x,7.5,z,.158,14.90+.77*math.cos(3*a),.26,0,a)
        for y in [3.75,7.78,11.51,13.78]:part(dark,x,y,z,.796,.13,.24,0,a)
    part(dark,5.35,13.66,-90.32,5.2,.18,5.2,0,.76)
    for sign in [-1,1]:
        x=-16+sign*13.6
        for i in range(5):
            a=x+(i-2)*3.84
            for y in [1.7,5.49,9.12]:
                part(window,a,y,-87.96,2.73,2.81,.24)
                part(rail,a,y,-87.78,.08,2.85,.16)
            part(ivory,a-1.72,5.59,-87.84,.26,11.05,.52)
        part(ivory,x,3.46,-87.25,19.86,.34,1.94)
        part(dark,x,3.69,-87.25,19.86,.18,1.98)
        for j in [-1,1]:
            for i in range(7):
                part(roof,x+1.34*j,11.87,-90.7-8.5*i,2.93,.14,6.47,-j*.21)
        part(rail,x,11.87,-117,.28,.54,58.21)
        for row in range(6):
            z=-92.8-9.6*row
            for q in [-1,1]:
                part(ivory,x+q*9.07,12.01,z,.27,.8,9.7)
            part(dark,x,11.91,z+3.7,18,.52,.17)

def hall(label,x,z,w,d,h,body):
    lot(label,x,z,w+3.2,d+4.15)
    part(body,x,.05+h/2,z,w,h,d)
    for k in [-1,1]:
        part(roof,x+k*w*.25,h+.14+w*.031,z,w*.51,.28,d+.72,-k*.124)
    if stage=='mass':return
    for i in range(10):
        part(body,x,h+(i+.5)*w*.0062,z,w*(1-i/10),w*.0062+.012,d)
    for side in [-1,1]:
        face=z+(d*.5+.12)*side
        part(rail,x,h-.21,face,w+.44,.21,.33)
        part(dark,x,h-1.72,face,w-.54,1.43,.32)
        count=round(w/3.85)
        for i in range(count):
            a=x+w*((i+.5)/count-.5)
            part(window,a,h-1.8,face+side*.13,w/count-.32,1.15,.25)
            part(brown,a-w/count*.47,(h-1)*.5,face,.25,h-1,.67)
        part(dark,x,2.743,face,min(8,.49*w),5.38,.47)
        part(rail,x,5.61,face,9.12,.43,1.22)
        for q in [-1,1]:
            part(rail,x+4.15*q,2.74,face,.36,5.4,.98)
    part(rail,x,h+.24+w*.062,z,.58,.32,d+1.16)

def flats(label,x,z,w,d,floors,color):
    lot(label,x,z,w+2.88,d+3.65)
    h=floors*3.22+.66
    part(color,x,.05+h/2,z,w,h,d)
    part(ivory,x,h+.17,z,w+.7,.24,d+.46)
    part(roof,x,h+1.12,z-1,w*.39,1.7,d*.47)
    if stage=='mass':return
    rand=random.Random(label)
    for side in [-1,1]:
        for i in range(floors):
            y=.18+i*3.22
            part(ivory,x,y,z+side*d/2,w+.23,.24,.68)
            for j in range(round(w/3.5)):
                u=x+w*((j+.5)/round(w/3.5)-.5)
                tone=rand.choice(lamps) if rand.random()<.26 else window
                part(tone,u,y+1.69,z+side*(d/2+.034),2.28,1.88,.09,0,0,.83 if tone!=window else 0)
            for j in range(round(d/3.65)):
                u=z+d*((j+.5)/round(d/3.65)-.5)
                part(window,x+side*(w/2+.04),y+1.75,u,.12,1.49,1.89)
    for k in [-1,1]:
        part(stone,x+k*(w*.5-.09),h+.51,z,.24,.61,d)
        part(stone,x,h+.51,z+k*(d*.5-.09),w,.61,.24)

hall('摄影棚',38,-99,38,21,13.36,brown)
hall('录音工坊',78,-103,21,28,8.49,brick)
hall('砖库',-71,-103,32,24,10.12,brick)
hall('北侧设备库',-21,-159,34,13,6.44,0x927a68)
hall('片场',60,-156,41,19,12.76,0x8d5143)
flats('旧宿舍西',-78,-150,21,26,7,0xa6a59a)
flats('旧宿舍东',-53,-151,14,29,6,0xc7bea4)
flats('旧宿舍南',-65,-126,32,11,5,0xb4a795)
flats('临街住宅',76,-130,29,11.8,5,stone)
flats('办公楼',32,-130,28,14,3,0xd8d6c8)
flats('后勤楼',16,-156,19,14,4,0xaca195)

if detail:
    pieces=plots['东廊及西廊']
    rng=random.Random(1729)
    # Roof plate, service vents and the pin-like extensions at the rotunda.
    for i in range(16):
        a=i*math.tau/16
        part(dark,5.35+1.85*math.sin(a),13.72,-90.32+1.85*math.cos(a),1.5,.16,3.86,0,a)
    for sign in [-1,1]:
        facade=-16+23.4*sign
        mid=-16+13.6*sign
        for j in range(14):
            z=-90.23-4.0*j
            part(ivory,facade+sign*.14,5.48,z+1.8,.39,11.15,.24)
            for k in range(3):
                col=window if rng.random()>.24 else rng.choice(lamps)
                part(col,facade+.038*sign,1.65+3.66*k,z,.15,2.56,3.08,0,0,.95 if col!=window else 0)
                part(rail,facade+.15*sign,1.65+3.66*k,z,.13,2.56,.07)
                part(rail,facade+.15*sign,2.42+3.66*k,z,.13,.1,3.15)
            if j%3==1:
                part([brown,rail,brick][j%5%3],facade+.81*sign,3.12,z,1.86,.18,3.56,-sign*.14)
            if j%2==0:
                part(roof,mid+sign*5.36,12.06,z,3.19,.73,2.31)
                for m in range(6):part(rail,mid+sign*5.36,12.48,z+(m-2.5)*.32,2.75,.16,.19)
        for i in range(4):
            x=mid-7.93+i*3.84
            part(dark,x+.23,2.98,-86.04,3.56,.73,.24)
            for k in range(rng.randrange(3,6)):part(lamps[i],x-.73+k*.446,3.01,-85.90,.34,.39,.079,0,0,1.18)
            for h in [1.41,5.57,9.19]:
                part(rail,x+.25,h+.58,-87.76,2.9,.083,.09)
            part(rail,x+.10,5.35,-87.72,.10,10.48,.14)
        for i in range(12):
            x=-16+2.98*sign
            z=-91-4.83*i
            part(0xbdb098,x,.81,z,.91,.078,1.21)
            part(dark,x,.44,z,.12,.78,.12)
            for k in [-1,1]:
                part(0xb34231,x,.51,z+.85*k,.52,.085,.55)
                part(0xb34231,x,.76,z+1.11*k,.53,.54,.058)
                part(dark,x,.28,z+.85*k,.07,.51,.07)
            if i%2==0:
                part(brown,x,.34,z+2.64,.78,.57,1.27)
                part(0x3e6642,x,.82,z+2.64,.76,.41,1.23)
            # Illuminated interior set back from the frame.
            part(lamps[(i+int(sign))%4],-16+3.676*sign,1.46,z,.078,2.6,2.26,0,0,.51)
            for k in range(5):
                part(0x634530,-16+3.59*sign,1.43,z-.98+k*.47,.075,2.74,.061)
    for i in range(59):
        for k in range(7):
            part(rng.choice([0xb89f8c,0xb8a094,0xc3b6a2,0xd3c9b8,0xc5a894]),-19+k,.064,-87.5-i,.993,.025,.993)
    for label,items in plots.items():
        if label=='东廊及西廊':continue
        _,x,y,z,w,h,d,*_=items[1]
        pieces=items
        if label in ['摄影棚','录音工坊','砖库','北侧设备库','片场']:
            for sign in [-1,1]:
                for k in range(8):
                    a=z+d*((k+.5)/8-.5)
                    part(brown,x+sign*(w*.5+.094),h*.47,a,.25,h*.94,.38)
                    part(window,x+sign*(w*.5+.035),h-1.74,a+d/16,.13,1.14,d/8-.26)
                for k in range(1,13):
                    u=k/13
                    part(rail,x+sign*w*.5*u,h+.32+w*.062*(1-u),z,.083,.16,d+.67)
                for j in [-1,0,1]:
                    part(0x648190,x+sign*w*.22,h+.34+w*.034,z+j*d*.29,w*.27,.15,d*.144,-sign*.124)
            for k in range(11):part(rail,x-3.65+k*.73,2.58,z+d/2+.4,.058,5.08,.13)
        else:
            for k in range(int(h/3.22)):
                for sign in [-1,1]:
                    u=x+sign*w*.33
                    part(0xd2cfbf,u,k*3.22+1.27,z+d*.5+.37,1.23,.67,.58)
                    part(rail,u,k*3.22+1.27,z+d*.5+.68,.71,.56,.103)
                    part(rail,u,k*3.22+1.07,z-d*.5-.47,3.86,.24,.94)
                    part(dark,u,k*3.22+1.68,z-d*.5-.91,3.87,.085,.084)
                    for j in [-1,1]:part(rail,u+j*1.8,k*3.22+1.36,z-d*.5-.91,.087,.73,.087)
            for j in [-1,1]:
                part(rail,x+w*.25*j,h+.54,z+d*.26,2.07,.88,1.68)
                part(roof,x+w*.25*j,h+.99,z+d*.26,2.14,.12,1.74)

def material(rgb,glow):
    key=rgb,glow
    if key in cache:return cache[key]
    mat=bpy.data.materials.new('北街 %06x'%rgb)
    mat.use_nodes=True
    bs=next(n for n in mat.node_tree.nodes if n.type=='BSDF_PRINCIPLED')
    col=tuple(((rgb>>shift&255)/255)**2.2 for shift in (16,8,0))+(1,)
    bs.inputs['Base Color'].default_value=col
    bs.inputs['Roughness'].default_value=.22 if rgb in [window,rail,0x668395] else .74
    if rgb==0x668395:
        bs.inputs['Base Color'].default_value=(.87,.93,.98,1)
        bs.inputs['Transmission Weight'].default_value=.88
        bs.inputs['Roughness'].default_value=.14
        bs.inputs['IOR'].default_value=1.34
        if detail:
            # Thin sheet, transparent to skylight and mildly reflective to the camera.
            nodes=mat.node_tree.nodes
            mix=nodes.new('ShaderNodeMixShader')
            clear=nodes.new('ShaderNodeBsdfTransparent')
            mix.inputs[0].default_value=.80
            target=next(n for n in nodes if n.type=='OUTPUT_MATERIAL')
            mat.node_tree.links.new(bs.outputs[0],mix.inputs[1])
            mat.node_tree.links.new(clear.outputs[0],mix.inputs[2])
            mat.node_tree.links.new(mix.outputs[0],target.inputs[0])
    if glow:
        bs.inputs['Emission Color'].default_value=col
        bs.inputs['Emission Strength'].default_value=.26*glow
    cache[key]=mat
    return mat
def build(label,boxes):
    verts=[];faces=[];slots={};idx=[]
    for rgb,x,y,z,w,h,d,rz,ry,glow in boxes:
        base=len(verts)
        a,b=math.cos(ry),math.sin(ry)
        c,e=math.cos(rz),math.sin(rz)
        for side in [-1,1]:
            for p,q in [(-1,-1),(1,-1),(1,1),(-1,1)]:
                u,v,t=p*w*.5,side*h*.5,-q*d*.5
                X,Z=c*u-e*v,e*u+c*v
                verts.append((x+a*X+b*t,-z+b*X-a*t,y+Z))
        faces.extend(tuple(i+base for i in f) for f in [(3,2,1,0),(4,5,6,7),(0,1,5,4),(1,2,6,5),(2,3,7,6),(3,0,4,7)])
        idx.extend([slots.setdefault((rgb,glow),len(slots))]*6)
    mesh=bpy.data.meshes.new(label)
    mesh.from_pydata(verts,[],faces)
    for key in slots:mesh.materials.append(material(*key))
    mesh.polygons.foreach_set('material_index',idx)
    ob=bpy.data.objects.new(label,mesh)
    street.objects.link(ob)
    edge=ob.modifiers.new('压角','BEVEL')
    edge.width=.022
    edge.segments=1
for name,boxes in plots.items():build(name,boxes)
out.with_suffix('.json').write_text(json.dumps(plots,ensure_ascii=False,separators=(',',':')),'utf8')
print('North-',len(plots),sum(map(len,plots.values())))
bpy.ops.wm.save_as_mainfile(filepath=str(out),compress=True)
