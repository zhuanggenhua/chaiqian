"""可复用的米制构件。每栋地标、一个桥段或一个街区为一个可选择单元。"""
import bpy,math,random
from math import cos,sin,pi,hypot
from mathutils import Vector
import numpy as np

# sRGB、金属度、粗糙度、自发光、窗层高（米）
SURF={
'Distant':('708696',0,.92,0,0),
'Ivory':('dadcce',.25,.33,0,0),'Zinc':('838f9c',.63,.32,0,0),
'Graphite':('303944',.45,.41,0,0),'Sandstone':('bca68f',.04,.73,0,0),
'Granite':('878786',.08,.68,0,0),'Champagne':('bd9565',.54,.28,0,0),
'Charcoal':('303237',.04,.77,0,0),'Earth':('4c624c',.01,.88,0,0),
'Scarlet':('9f3426',.25,.38,0,0),'Patina':('327474',.32,.31,0,0),
'Pale':('acbdca',.48,.26,0,0),'Pearl':('ebede9',.54,.29,0,0),
'Water':('305367',.54,.16,0,0),'Glass':('254659',.48,.16,0,0),
'WestGlass':('31536b',.52,.20,0,4.20),'EastGlass':('568092',.48,.22,0,4.60),
'Office':('395568',.41,.25,0,3.80),'Office2':('476770',.4,.21,0,3.90),
'Home':('867a70',.05,.55,0,3.30),'Home2':('79685d',.08,.51,0,3.30),
'Home3':('9a9183',.13,.48,0,3.30),'Slate':('515866',.17,.48,0,3.60),
'Flame':('ffae4a',.12,.29,2.6,0),'Light':('ffe6b5',.08,.27,2.8,0),
'Blue':('52bde3',.22,.22,1.3,0),'Red':('ff4a2c',.12,.29,2,0),
'Willow':('486337',0,.84,0,0),'Fern':('637b40',0,.81,0,0),
'Banyan':('264832',0,.78,0,0),'Bark':('524639',0,.83,0,0)
}

def rgb(h):
    return tuple((i/255)**2.2 for i in bytes.fromhex(h))

def material(k):
    name='P_'+k
    if bpy.data.materials.get(name):return bpy.data.materials[name]
    m=bpy.data.materials.new(name)
    m.use_nodes=True
    h,met,rough,power,floor=SURF[k]
    c=(*rgb(h),1)
    t=m.node_tree
    bs=next(n for n in t.nodes if n.type=='BSDF_PRINCIPLED')
    bs.inputs['Base Color'].default_value=m.diffuse_color=c
    bs.inputs['Metallic'].default_value=met
    bs.inputs['Roughness'].default_value=rough
    bs.inputs['Emission Color'].default_value=c
    bs.inputs['Emission Strength'].default_value=power
    def node(kind,x,y):
        n=t.nodes.new('ShaderNode'+kind)
        n.location=(x,y)
        return n
    def calc(op,a,b,x,y):
        n=node('Math',x,y);n.operation=op
        for i,v in enumerate((a,b)):
            if isinstance(v,(float,int)):n.inputs[i].default_value=v
            else:t.links.new(v,n.inputs[i])
        return n.outputs[0]
    coords=node('NewGeometry',-1780,100)
    if floor:
        sep=node('SeparateXYZ',-1570,80)
        t.links.new(coords.outputs['Position'],sep.inputs[0])
        x,y,z=sep.outputs
        u=calc('ADD',x,y,-1360,320)
        u=calc('DIVIDE',u,3.45,-1180,320)
        v=calc('DIVIDE',z,floor,-1180,90)
        def window(p,minv,y):
            return calc('GREATER_THAN',calc('FRACT',p,0,-1000,y),minv,-810,y)
        panes=calc('MULTIPLY',window(u,.06,330),window(v,.22,110),-622,260)
        comb=node('CombineXYZ',-790,-220)
        t.links.new(calc('FLOOR',u,0,-1010,-140),comb.inputs[0])
        t.links.new(calc('FLOOR',v,0,-1010,-330),comb.inputs[1])
        noise=node('TexWhiteNoise',-608,-222);t.links.new(comb.outputs[0],noise.inputs[0])
        on=calc('GREATER_THAN',noise.outputs[0],.94,-418,-188)
        lit=calc('MULTIPLY',on,panes,-233,-195)
        for input_name,factor,base,bright,off in [
            ('Base Color',panes,c,(.045,.08,.128,1),292),
            ('Emission Color',lit,(.002,.006,.012,1),(1,.64,.33,1),-140)]:
            mix=node('MixRGB',-36,off)
            mix.inputs[1].default_value=base
            mix.inputs[2].default_value=bright
            t.links.new(factor,mix.inputs[0]);t.links.new(mix.outputs[0],bs.inputs[input_name])
        bs.inputs['Emission Strength'].default_value=.37
    elif k in ('Water','Earth','Granite','Charcoal','Sandstone','Ivory','Graphite'):
        n=node('TexNoise',-835,120)
        n.inputs['Scale'].default_value=1.37 if k=='Water' else .42
        n.inputs['Detail'].default_value=4
        vec=node('VectorMath',-1050,80);vec.operation='MULTIPLY'
        vec.inputs[1].default_value=(.19,1,.2) if k=='Water' else (1,1,1)
        t.links.new(coords.outputs['Position'],vec.inputs[0])
        t.links.new(vec.outputs[0],n.inputs['Vector'])
        bump=node('Bump',-408,10)
        bump.inputs['Strength'].default_value=.5 if k=='Water' else .16
        bump.inputs['Distance'].default_value=.08 if k=='Water' else .048
        t.links.new(n.outputs['Fac'],bump.inputs['Height'])
        t.links.new(bump.outputs[0],bs.inputs['Normal'])
        mix=node('MixRGB',-401,300)
        mix.inputs[1].default_value=(*(v*.41 for v in c[:3]),1)
        mix.inputs[2].default_value=(*(v*1.46 for v in c[:3]),1)
        t.links.new(n.outputs[0],mix.inputs[0]);t.links.new(mix.outputs[0],bs.inputs['Base Color'])
    else:t.nodes.remove(coords)
    bs.location=(230,240)
    next(n for n in t.nodes if n.type=='OUTPUT_MATERIAL').location=(592,240)
    return m

def collection(k):
    name='Pearl / '+k
    if not bpy.data.collections.get(name):
        c=bpy.data.collections.new(name)
        bpy.context.scene.collection.children.link(c)
    return bpy.data.collections[name]

def uv_project(mesh):
    # 按面的主法线展开世界尺度 UV。非独占图集，供平铺材质和 Lumen 使用。
    vs=np.empty((len(mesh.vertices),3),np.float32)
    vi=np.empty(len(mesh.loops),np.int32)
    mesh.vertices.foreach_get('co',vs.ravel())
    mesh.loops.foreach_get('vertex_index',vi)
    ns=np.empty((len(mesh.polygons),3),np.float32)
    mesh.polygons.foreach_get('normal',ns.ravel())
    count=np.empty(len(mesh.polygons),np.int32)
    mesh.polygons.foreach_get('loop_total',count)
    axis=np.repeat(np.argmax(np.abs(ns),axis=1),count)
    uv=np.column_stack((vs[vi,(axis+1)%3],vs[vi,(axis+2)%3]))*.125
    mesh.uv_layers.new(name='UV0').data.foreach_set('uv',uv.astype(np.float32).ravel())

class Batch:
    def __init__(self,key,group,pivot=None):
        self.key=key
        self.group=group
        self.pivot=pivot
        self.v=[];self.f=[];self.index=[];self.slots={}
    def add(self,k,points,faces):
        first=len(self.v)
        self.v.extend(points)
        slot=self.slots.setdefault(k,len(self.slots))
        for f in faces:
            self.f.append(tuple(first+i for i in f))
            self.index.append(slot)
    def loft(self,k,loops):
        # 截面沿前进方向逆时针。保留端盖及侧壁。
        n=len(loops[0])
        end=n*(len(loops)-1)
        faces=[tuple(reversed(range(n))),tuple(range(end,end+n))]
        for j in range(0,end,n):
            for i in range(n):
                a=j+i;b=j+(i+1)%n
                faces.append((a,b,b+n,a+n))
        self.add(k,[v for ring in loops for v in ring],faces)
    def box(self,k,x,y,z,w,d,h,angle=0):
        a,b=cos(angle),sin(angle)
        self.loft(k,[[(x+u*a-v*b,y+u*b+v*a,t) for u,v in
            [(-w/2,-d/2),(w/2,-d/2),(w/2,d/2),(-w/2,d/2)]] for t in (z-h/2,z+h/2)])
    def beam(self,k,start,end,width,height=None,n=0):
        a,b=Vector(start),Vector(end)
        f=(b-a).normalized()
        assert f.length>.99,(self.key,start,end)
        side=Vector((0,0,1)).cross(f)
        if side.length<.001:side=Vector((1,0,0))
        side.normalize()
        top=f.cross(side)
        half=(height or width)/2
        ring=[(cos(i*2*pi/n)*width*.5,sin(i*2*pi/n)*half) for i in range(n)] if n else [
            (-width*.5,-half),(width*.5,-half),(width*.5,half),(-width*.5,half)]
        self.loft(k,[[tuple(v+side*r+top*q) for r,q in ring] for v in (a,b)])
    def sweep(self,k,line,w,h,offset=0,rise=0):
        rings=[]
        for i,(x,y,z) in enumerate(line):
            a=line[max(0,i-1)];b=line[min(len(line)-1,i+1)]
            dx,dy=b[0]-a[0],b[1]-a[1];l=hypot(dx,dy)
            assert l>.0001,(self.key,a,b)
            rings.append([(x-(offset+u)*dy/l,y+(offset+u)*dx/l,z+v+rise)
                          for u,v in [(-w/2,-h/2),(w/2,-h/2),(w/2,h/2),(-w/2,h/2)]])
        self.loft(k,rings)
    def finish(self):
        if not self.v:return
        name='SM_PR_'+self.key
        mesh=bpy.data.meshes.new(name)
        vs=np.array(self.v,dtype=np.float64)
        pivot=self.pivot if self.pivot is not None else (*((vs[:,:2].max(0)+vs[:,:2].min(0))*.5),vs[:,2].min())
        mesh.from_pydata((vs-pivot).tolist(),[],self.f)
        if mesh.validate(verbose=False):raise ValueError(name+' invalid topology')
        for mat in self.slots:mesh.materials.append(material(mat))
        mesh.polygons.foreach_set('material_index',np.array(self.index,dtype=np.int32))
        mesh.update()
        uv_project(mesh)
        ob=bpy.data.objects.new(name,mesh)
        ob.location=pivot
        collection(self.group).objects.link(ob)
        ob['Pearl']=self.key
        ob['District']=self.group
        self.v.clear();self.f.clear();self.index.clear()
        return ob

def copy_at(obj,loc,yaw=0,scale=1):
    clone=obj.copy()
    obj.users_collection[0].objects.link(clone)
    clone.location=loc
    clone.rotation_euler.z=yaw
    clone.scale=(scale,)*3
    return clone


