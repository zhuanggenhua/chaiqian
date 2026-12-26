"""复用工程 three/gz-lab/build.py 的原始构件公式，角度是唯一几何修订项。"""
import math
from math import cos,sin,pi
from mathutils import Vector

def geometry(angle):
    meshes={}
    white,stone,glass='Porcelain steel','Cast concrete','Curtain wall'
    dark,lamp,cool,blue,red='Weathered frame','Amber','Ice','Indigo','Beacon'
    def poly(seq,m,vs,fs):
        v,f=meshes.setdefault(seq+' '+m,([],[]))
        j=len(v)
        v.extend(vs)
        f.extend(tuple(j+i for i in face) for face in fs)
    def tube(seq,m,a,b,r,q=None,n=8):
        a,b=Vector(a),Vector(b)
        q=r if q is None else q

        d=b-a
        u=d.orthogonal().normalized()
        v=d.normalized().cross(u)
        rim=[cos(i*2*pi/n)*u+sin(i*2*pi/n)*v for i in range(n)]
        pts=[tuple(center+dir*radius) for center,radius in ((a,r),(b,q)) for dir in rim]
        faces=[(i,(i+1)%n,n+(i+1)%n,n+i) for i in range(n)]
        faces.extend([tuple(reversed(range(n))),tuple(range(n,2*n))])
        poly(seq,m,pts,faces)
    def oval(seq,m,z,h,ra,rb):
        vs=[(cos(i*pi/24)*ra,sin(i*pi/24)*rb,z+dz) for dz in [0,h] for i in range(48)]
        fs=[tuple(reversed(range(48))),tuple(range(48,96))]+[(i,(i+1)%48,(i+1)%48+48,i+48) for i in range(48)]
        poly(seq,m,vs,fs)

    # A ruled envelope, bottom and top ellipses specified separately.
    def P(i,z,inner=1):
        a=i*pi/12
        t=z/450
        return Vector((inner*(40*cos(a)*(1-t)+27*cos(a+angle)*t),inner*(30*sin(a)*(1-t)+20*sin(a+angle)*t),z))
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
    def detail(z0,z1):
        for z in range(z0,z1,10):
            for i in range(24):
                a=P(i,z);b=P(i,z+10)
                direction=(b-a).normalized()
                tube('Seams',dark,a+.41*direction,a+.48*direction,1.034-z*.00082,n=12)
                tube('Seams',white,a-.13*direction,a+.24*direction,1.048-z*.00082,n=12)
                tangent=P(i+1,z)-a
                outer=a+(a-Vector((0,0,z))).normalized()*.7
                tube('Welds',dark,a+tangent*.08,a+tangent*.18,.51,n=10)
                tube('Brackets',stone,a+direction*.45,P(i+1,z+10,.98)*.14+a*.86,.22)
                if i%2==0:
                    tube('LED',cool if z<140 else blue,outer+direction,outer+direction*1.63,.16,n=6)
    detail(0,450)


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
    return meshes
