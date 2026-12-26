"""Build an independent, editable tower site from Pearl-final.blend and site.py."""
import bpy, json, sys
from pathlib import Path
from math import cos,sin,pi
from mathutils import Vector
here=Path(__file__).parent
dst=Path(sys.argv[sys.argv.index('--')+1])
assert not dst.exists(),dst
s=bpy.context.scene
site=json.loads((here/'waterfront.json').read_text('utf8'))
s.render.resolution_x=1800
s.render.resolution_y=1120
s.render.resolution_percentage=100
s.view_settings.exposure=.35
s.world.use_nodes=True
bg=next(n for n in s.world.node_tree.nodes if n.type=='BACKGROUND')
for link in list(bg.inputs[0].links):s.world.node_tree.links.remove(link)
bg.inputs[0].default_value=(.19,.27,.42,1)
bg.inputs[1].default_value=.68
sun=s.objects['West']
sun.rotation_euler=(.74,-.36,-.58)
sun.data.energy=2.3
sun.data.color=(1,.86,.76)
for ob in list(s.objects):
    if ob.type!='MESH':continue
    if ob.name.split(' ')[0] in ('Shaft','Diagrid','Cove','Hoops','Core','Mast','Pods','Occupied','Floors','Antenna','Brackets','Seams','LED','Welds'):
        ob.rotation_euler.z=-site['turn']
    else:
        ob.hide_render=True
        ob.hide_set(True)
c=bpy.data.collections.new('广州塔 · 珠江南岸实景')
s.collection.children.link(c)
def camera(name,p,t,f):
    data=bpy.data.cameras.new(name)
    ob=bpy.data.objects.new(name,data)
    c.objects.link(ob)
    ob.location=p
    ob.rotation_euler=(Vector(t)-ob.location).to_track_quat('-Z','Y').to_euler()
    data.sensor_fit='HORIZONTAL'
    data.sensor_width=36
    data.lens=f
    data.clip_end=5000
    return ob
s.camera=camera('Plaza',(119,-313,123),(0,-113,9),30)
camera('Entry',(37,-109,15),(0,0,23),24)
camera('Reverse',(-103,84,67),(0,-65,9),25)
camera('SouthBank',(44,-271,43),(8,-149,12),27)
camera('Court',(11,-218,-8.12),(-4,-187,-.5),18)
camera('WestEntry',(-113,-199,2.1),(-71,-199,4.5),23)
camera('Axis',(0,-.01,850),(0,0,0),36)
materials={}
def make(k,hexv):
    m=bpy.data.materials.new('岸线 / '+k)
    m.use_nodes=True
    b=next(n for n in m.node_tree.nodes if n.type=='BSDF_PRINCIPLED')
    rgb=tuple((i/255)**2.2 for i in bytes.fromhex(hexv))
    b.inputs['Base Color'].default_value=(*rgb,1)
    b.inputs['Roughness'].default_value=.22 if k in ('glass','smoke','display','retail','entry','residence','office','river') else .53
    b.inputs['Metallic'].default_value=.45 if k in ('steel','bronze','office') else .07
    if k in ('display','smoke','ice','gold','shop','red','warm','blue','entry','sail','retail','amber'):
        b.inputs['Emission Color'].default_value=(*rgb,1)
        b.inputs['Emission Strength'].default_value={'retail':.29,'entry':.53,'display':1.08,'smoke':.32,'sail':1.26,'shop':1.62}.get(k,3.4)
    materials[k]=m
    return m,b
for k,v in dict(site['colors'],river='345367',leaf='39522d',leaf2='61743c',bark='453b34').items():make(k,v)
def mesh(name,vs,fs,mat):
    me=bpy.data.meshes.new(name)
    me.from_pydata(vs,[],fs)
    me.update()
    ob=bpy.data.objects.new(name,me)
    c.objects.link(ob)
    me.materials.append(materials[mat])
    return ob
buckets={}
def box(k,x,y,z,w,h,d,a=0,g='',tilt=0):
    where=g or ('珠江码头' if z<-121 else '下沉广场' if z>140 and abs(x)<100 else '西区' if x<-100 else '东区' if x>100 else '塔基广场')
    vs,fs=buckets.setdefault((where,k),([],[]))
    i=len(vs)
    vs.extend((x+(u*cos(tilt)-dz*sin(tilt))*cos(a)-v*sin(a),-z-(u*cos(tilt)-dz*sin(tilt))*sin(a)-v*cos(a),y+dz*cos(tilt)+u*sin(tilt)) for dz in (-h/2,h/2) for u,v in [(-w/2,d/2),(w/2,d/2),(w/2,-d/2),(-w/2,-d/2)])
    fs.extend(tuple(i+j for j in f) for f in [(0,3,2,1),(4,5,6,7),(0,1,5,4),(1,2,6,5),(2,3,7,6),(3,0,4,7)])
for obj in s.objects:
    if obj.name.startswith(('Cove ','Shaft ','Hoops ','Diagrid ')):
        mat=obj.data.materials[0].copy()
        obj.data.materials[0]=mat
        tree=mat.node_tree
        bs=next(n for n in tree.nodes if n.type=='BSDF_PRINCIPLED')
        coord=tree.nodes.new('ShaderNodeTexCoord')
        split=tree.nodes.new('ShaderNodeSeparateXYZ')
        grad=tree.nodes.new('ShaderNodeValToRGB')
        tree.links.new(coord.outputs['Generated'],split.inputs[0])
        tree.links.new(split.outputs[2],grad.inputs[0])
        stops=grad.color_ramp.elements
        stops[0].color=(.09,.27,.37,1)
        stops[1].color=(1,.31,.07,1)
        for pos,col in [(.055,(.1,.24,.51,1)),(.14,(1,.058,.015,1)),(.26,(.8,.013,.26,1)),(.46,(.17,.06,.96,1)),(.68,(.03,.54,1,1)),(.83,(.03,1,.42,1))]:
            stops.new(pos).color=col
        tree.links.new(grad.outputs[0],bs.inputs['Emission Color'])
        bs.inputs['Emission Strength'].default_value=2 if obj.name.startswith('Cove') else .72
# Far glazing uses a packed, repeated floor module.
glass=materials['skyline']
bs=next(n for n in glass.node_tree.nodes if n.type=='BSDF_PRINCIPLED')
bs.inputs['Emission Color'].default_value=(.033,.056,.092,1)
bs.inputs['Emission Strength'].default_value=.68
for row in site['parts']:
    if row[0]=='skyline':
        _,x,y,z,w,h,d,a,_=row
        for j in range(1,int(h/5.4)):
            if j*5.4+y-h*.5<1:continue
            for side in [-1,1]:
                k='amber' if sin(x*472+j*33+side)>.38 else 'steel'
                offset=(.22*sin(j*17+x))*w
                box(k,x+offset*cos(a)-side*(d*.5+.1)*sin(a),y-h/2+j*5.4,z+side*(d*.5+.1)*cos(a)+offset*sin(a),w*(.23+.18*sin(z+j)),1.06,.29,a,'远岸窗带')
    if row[0]=='park' and row[3]>380:continue
    if row[8].startswith(('guide','foot','pave')):row[8]='地灯与柱脚'
    box(*row)
box('river',0,-9.6,-441,2400,.8,620)
box('park',0,-5.66,980,2800,10.8,1200)
box('leaf',0,-1.6,-1290,2550,3,1080)
for side in [-1,1]:box('leaf',side*556,-5.65,124,600,1,512)
for side in [-1,1]:box('leaf',side*956,-5.8,124,200,1,512)
for x,z,h,base in site['trees']:
    box('bark',x,base+h*1.8,z,.23*h,3.6*h,.23*h)
    for j in range(10):
        k='leaf' if j%3 else 'leaf2'
        vs,fs=buckets.setdefault(('榕树',k),([],[]))
        i=len(vs)
        for r in range(6):
            t=pi*(r/5-.5)
            for v in range(9):
                a=v*2*pi/9
                b=h*(1.22+.41*cos(13*a+z+j))*cos(t)
                vs.append((x+h*cos(j*2.4)+b*cos(a),-z+h*sin(j*2.4)+b*sin(a),base+h*(4.1+.63*sin(x+j)+1.33*sin(t))))
        for r in range(5):
            for v in range(9):
                q=i+r*9
                fs.append((q+v,q+(v+1)%9,q+9+(v+1)%9,q+9+v))
for (g,k),(vs,fs) in buckets.items():
    ob=mesh(g+' / '+k,vs,fs,k)
    if g=='榕树':
        for poly in ob.data.polygons:poly.use_smooth=True
m,b=make('plaza','beb6a7')
n=m.node_tree.nodes.new('ShaderNodeTexImage')
n.image=bpy.data.images.load(str(here/'apron-map.png'))
n.image.pack()
for key in ('Color','Alpha'):m.node_tree.links.new(n.outputs[key],b.inputs['Base Color' if key=='Color' else 'Alpha'])
x,z,w,d=site['extent']
sf=site['surface']
points=[(u,-v,sf['y'][j][i]) for j,v in enumerate(sf['z']) for i,u in enumerate(sf['x'])]
faces=[]
stride=len(sf['x'])
for j in range(len(sf['z'])-1):
    for i in range(stride-1):
        p=i+j*stride
        faces.extend([(p,p+stride,p+1),(p+1,p+stride,p+stride+1)])
floor=mesh('塔下至南广场 / 铺装',points,faces,'plaza')
uv=floor.data.uv_layers.new()
for lp in floor.data.loops:
    a,b,_=points[lp.vertex_index]
    uv.data[lp.index].uv=((a-x)/w,1+(b+z)/d)
bpy.context.view_layer.update()
bpy.ops.wm.save_as_mainfile(filepath=str(dst),compress=True)