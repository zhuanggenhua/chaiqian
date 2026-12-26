"""Blender 5.2 --background --factory-startup --python BuildStreetTrees.py [-- preview].
Build six botanical prototypes in metres, one shared ground pivot per fracture set.
No scene import, random source, third-party assets or download needed.
"""
from pathlib import Path
from math import sin,cos,pi,tau
from mathutils import Vector as V
import bpy,random,json,sys

OUT=Path(__file__).resolve().parents[2]/'SourceArt/Pearl/StreetTrees'
Z=V((0,0,1))
def radial(a):return V((cos(a),sin(a),0))
def unit(a,slope):return (radial(a)+slope*Z).normalized()
def tint(v):return (v,v,v,1.)
def clamp(v):return min(1,max(0,v))

def preview_material(key):
    m=bpy.data.materials.new(key)
    m.use_nodes=True
    graph=m.node_tree
    b=graph.nodes.get('Principled BSDF')
    b.inputs['Roughness'].default_value=.63 if key=='Leaf' else .86
    tex=graph.nodes.new('ShaderNodeTexImage')
    tex.image=bpy.data.images.load(str(OUT/('T_GZTree_'+key+'.png')))
    tex.location=(-680,310)
    col=graph.nodes.new('ShaderNodeVertexColor')
    col.layer_name='TreeTint'
    col.location=(-690,50)
    mult=graph.nodes.new('ShaderNodeMixRGB')
    mult.blend_type='MULTIPLY'
    mult.inputs[0].default_value=1.
    mult.location=(-400,320)
    graph.links.new(tex.outputs[0],mult.inputs[1])
    graph.links.new(col.outputs[0],mult.inputs[2])
    graph.links.new(mult.outputs[0],b.inputs['Base Color'])
    if key=='Leaf':graph.links.new(tex.outputs['Alpha'],b.inputs['Alpha'])
    return m

class Part:
    def __init__(self,n,part):
        self.name=f'SM_GZTree_{n}_{part}'
        self.verts=[];self.uv=[];self.faces=[];self.cols=[];self.slots=[]
        self.tubes=self.sprigs=0
    def vertex(self,p,color):
        self.cols.append(color);self.verts.append(p.copy())
        return len(self.verts)-1
    def face(self,f,uv,slot=0):
        self.faces.append(f);self.slots.append(slot);self.uv.extend(uv)
    def tube(self,ps,rs,sides,closed=False,shade=.95,offset=0,rough=.05):
        self.tubes+=1
        rows=[];up=radial(offset);h=0
        for i,(p,radius) in enumerate(zip(ps,rs)):
            tangent=(ps[min(len(ps)-1,i+1)]-ps[max(0,i-1)]).normalized()
            x=up-tangent*up.dot(tangent)
            if x.length<.05:x=tangent.orthogonal()
            x.normalize();y=tangent.cross(x)
            row=[]
            for k in range(sides):
                a=tau*k/sides
                bark=sin(a*5+offset*7+i*.12)*.62+cos(a*3-offset*2+i*.16)*.38
                pt=p+(x*cos(a)+y*sin(a))*radius*(1+rough*bark)
                row.append(self.vertex(pt,tint(clamp(shade*(.94+.055*bark)))))
            if i:
                h2=h+(ps[i]-ps[i-1]).length*.63
                width=max(.07,rs[0]*tau*.61)
                width=round(width) if width>.5 else width
                for k in range(sides):
                    j=(k+1)%sides
                    u=offset+width*k/sides;v=offset+width*(k+1)/sides
                    self.face([rows[-1][k],rows[-1][j],row[j],row[k]],[(u,h),(v,h),(v,h2),(u,h2)])
                h=h2
            rows.append(row);up=x
        if closed:
            for row in [rows[0][::-1],rows[-1]]:
                self.face(row,[(.5+.45*cos(tau*k/sides),.5+.45*sin(tau*k/sides)) for k in range(sides)])
    def sprig(self,p,angle,rise,size,row,gen):
        self.sprigs+=1
        f=unit(angle,rise)
        side=radial(angle+pi/2)
        normal=f.cross(side)
        roll=gen.uniform(-1.24,1.24)
        side=side*cos(roll)+normal*sin(roll)
        normal=f.cross(side)
        col=gen.randrange(4)
        droop=gen.uniform(.08,.32)*size
        w=size*gen.uniform(.39,.53)
        fresh=gen.uniform(-.05,.09)
        gain=gen.uniform(.79,1.)*(.69+.31*clamp((p.z-3)/4))
        rows=[]
        for j in range(3):
            t=j/2
            line=[]
            # UV origin of the twig lies 3% above the lower boundary.
            center=p+f*size*(t-.03)-Z*(droop*(t*t-.03*t))
            for k in range(3):
                q=(k-1)
                tc=clamp(gain*(.84+.19*t))
                clr=(clamp(tc*(.96+fresh)),tc,clamp(tc*(.92-fresh)),1.)
                line.append(self.vertex(center+q*w*side+normal*(abs(q)*.117*size*(.5+t)),clr))
            if j:
                for k in range(2):
                    lo=(col+k*.5)*.25;hi=lo+.125
                    y=1-(row+1-t)*.25
                    self.face([rows[-1][k],line[k],line[k+1],rows[-1][k+1]],
                        [(lo,y-.125),(lo,y),(hi,y),(hi,y-.125)],1)
            rows.append(line)
    def finish(self):
        m=bpy.data.meshes.new(self.name)
        m.from_pydata(self.verts,[],self.faces)
        m.materials.append(WOOD)
        if self.sprigs:m.materials.append(LEAF)
        uv=m.uv_layers.new(name='UVMap')
        assert len(m.loops)==len(self.uv)
        uv.data.foreach_set('uv',[x for p in self.uv for x in p])
        c=m.color_attributes.new(name='TreeTint',type='BYTE_COLOR',domain='CORNER')
        c.data.foreach_set('color',[v for f in self.faces for i in f for v in self.cols[i]])
        m.polygons.foreach_set('material_index',self.slots)
        for poly in m.polygons:poly.use_smooth=len(poly.vertices)==4
        assert not m.validate(),self.name
        m.update();m.calc_loop_triangles()
        assert min(t.area for t in m.loop_triangles)>1.e-10,self.name
        ob=bpy.data.objects.new(self.name,m)
        bpy.context.collection.objects.link(ob)
        bpy.context.view_layer.objects.active=ob
        ob.select_set(True)
        bounds={'min':[round(min(v[i] for v in self.verts),4) for i in range(3)],
                'max':[round(max(v[i] for v in self.verts),4) for i in range(3)]}
        stats=dict(**bounds,triangles=len(m.loop_triangles),tubes=self.tubes,sprigs=self.sprigs)
        print('TREE',self.name,stats,flush=True)
        assert bpy.ops.export_scene.fbx(filepath=str(OUT/(self.name+'.fbx')),use_selection=True,
             object_types={'MESH'},axis_forward='-Y',axis_up='Z',apply_unit_scale=True,
             apply_scale_options='FBX_SCALE_UNITS',mesh_smooth_type='FACE',
             bake_anim=False,use_triangles=True,path_mode='STRIP',use_custom_props=False,
             colors_type='LINEAR')=={'FINISHED'}
        ob.select_set(False)
        return ob,stats

def grow(n):
    species=n//2
    gen=random.Random(595723+n*901)
    r=gen.uniform
    size=[.29,.31,.235,.25,.177,.205][n]
    fork=[2.63,2.38,3.46,3.21,2.51,2.28][n]
    span=[3.14,3.35,2.76,2.86,2.67,2.91][n]
    height=[7.92,7.59,9.32,9.67,7.66,7.8][n]
    stump,stem,crown=parts=[Part(n,k) for k in ['Stump','Stem','Crown']]
    # Keep an identical cambium ring at the fracture seam on both parts.
    direction=r(0,tau);tilt=radial(direction)*r(.11,.33)
    def core(h):return Z*h+tilt*(h/fork)+radial(direction+pi/2)*(.08*sin(h*2))
    stump.tube([core(h) for h in [-.26,.02,.25,.48,.75]],
               [size*f for f in [1.42,1.34,1.11,1.04,1]],18,True,rough=.095)
    for j in range([10,8,6][species]):
        a=j*2.4+r(-.28,.28)
        d=radial(a);reach=size*r(2.4,4.4)
        p=core(r(.39,.68))+d*(size*.62)
        stump.tube([p,core(.24)+d*(size*1.03),d*reach*.63+Z*.055,d*reach+radial(a+1)*.12-Z*.115],
                   [size*t for t in [.37,.52,.31,.112]],7,False,r(.69,.93),a,.1)
    # Overlap a centimetre to close the stump even with shaded seam normals.
    stem.tube([core(.74+(fork-.74)*j/8) for j in range(9)]+[core(fork+.22)],
              [size*f for f in [1,.99,.981,.956,.91,.9,.87,.91,.94,.77]],18,True,rough=.079)
    if species==0:
        for k in range(6):
            a=k*tau/6
            stem.tube([core(h)+radial(a+sin(h*1.35)*.3)*size*(1.-.13*h/fork) for h in [.74,1.13,1.75,2.2,fork+.04]],
                      [size*x for x in [.2,.157,.14,.147,.24]],6,False,r(.71,.86),a)
    leaders=[7,7,6,7,6,6][n]
    def shoot(p,q,r0,r1,sides,bend):
        axis=(q-p).normalized()
        mid=(p+q)*.5+radial(r(0,tau))*bend-Z*(bend*r(.1,.75))
        pts=[p-axis*r0*.26,p.lerp(mid,.82),mid.lerp(q,.46)+radial(r(0,tau))*(bend*.5),q]
        crown.tube(pts,[r0,r0*.78+r1*.22,r0*.37+r1*.63,r1],sides,False,r(.72,.94),r(0,tau))
        return pts
    for j in range(leaders):
        a=direction+j*2.4+r(-.22,.22)
        # Tiered scaffold: low outward branches, rising upper leaders, central top.
        tier=(j+.27)/leaders
        rad=span*(1-tier*.77)*r(.85,1.07)
        high=fork+(height-fork)*(.31+.69*tier)+r(-.26,.19)
        base=core(fork-r(.05,.30))
        outer=base+radial(a)*rad+Z*(high-base.z)
        crotch=base.lerp(outer,r(.47,.61))+radial(a+r(-1.3,1.3))*.14
        scaffold=shoot(base,crotch,size*r(.41,.57),size*.255,9,.18)
        if species==0 and j<4:
            # Ficus aerial roots in groups of uneven strands, following gravity.
            for g in range(gen.randint(2,5)):
                start=scaffold[2].lerp(crotch,r(.06,.96))
                length=r(.48,1.65) if (n+j+g)%6 else start.z+.12
                end=start+radial(a)*r(-.13,.07)-Z*length
                r0=r(.012,.029)
                crown.tube([start,start.lerp(end,.32)+radial(a+.5)*.048,
                    start.lerp(end,.78)-radial(a)*.043,end],[r0,r0*.87,r0*.61,r0*.39],5,False,.71,a)
        branches=[5,5,5,5,4,5][n]
        for b in range(branches):
            side=(b%2*2-1)
            angle=a+side*(b/branches)*r(.9,1.84)
            start=scaffold[-2].lerp(crotch,1-b*.15)
            split=(outer-start)*r(.6,.9)+radial(angle)*r(.18,.54)
            split+=radial(a+side*pi/2)*(b/branches)*r(.61,1.62)
            split.z+=r(-.36,.35)-.45*b/branches
            limb=shoot(start,start+split,size*r(.155,.29),.024,6,.115)
            for k in range(4):
                s=limb[3].lerp(limb[2],k*.29)
                ca=angle+(-1)**k*(.15+.52*k)+r(-.36,.36)
                tip=s+radial(ca)*r(.37,.89)+Z*r(-.18,.76)
                twig=shoot(s,tip,.021,.008,4,.068)
                for leaf_index in range(4):
                    anchor=tip if leaf_index==0 else twig[-2].lerp(tip,r(.04,.84))
                    aa=ca+leaf_index*2.399+r(-.46,.46)
                    rise=r(-.19,1.04) if leaf_index else r(.67,2.58)
                    row=species+int(species==2 and gen.random()<(.37 if n==5 else .18))
                    crown.sprig(anchor,aa,rise,r(1.05,1.51)*[1.05,1.1,.95][species],row,gen)
    return parts

def preview(objects):
    scene=bpy.context.scene
    for n,ob in objects:
        ob.location.x=(n%3-1)*9.2
        ob.location.z=11.7*(1-n//3)
    scene.render.engine='CYCLES';scene.cycles.samples=5;scene.cycles.max_bounces=2
    scene.cycles.transparent_max_bounces=20;scene.cycles.use_denoising=True
    scene.world.use_nodes=True
    scene.world.node_tree.nodes['Background'].inputs[0].default_value=(.77,.87,.96,1)
    bpy.ops.object.light_add(type='SUN',rotation=(.79,-.5,-.44))
    bpy.context.object.data.energy=3.3
    bpy.ops.object.camera_add(location=(0,-39,10.9),rotation=(pi/2,0,0))
    scene.camera=bpy.context.object;scene.camera.data.type='ORTHO';scene.camera.data.ortho_scale=29
    scene.render.resolution_x,scene.render.resolution_y=1536,1270
    scene.render.resolution_percentage=100
    scene.render.filepath=str(OUT/'TreePreview.png')
    bpy.ops.render.render(write_still=True)

if __name__=='__main__':
    bpy.ops.wm.read_factory_settings(use_empty=True)
    bpy.context.scene.world=bpy.data.worlds.new('World')
    WOOD=preview_material('Bark');LEAF=preview_material('Leaf')
    objects=[];report={}
    for i in range(6):
        for part in grow(i):
            ob,report[part.name]=part.finish()
            objects.append((i,ob))
    (OUT/'TreeMeshes.json').write_text(json.dumps(report,indent=2),'utf8')
    if 'preview' in sys.argv:preview(objects)

