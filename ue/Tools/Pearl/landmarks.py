"""珠江新城双塔和公共建筑。楼板高度、次要立面按照片推估。"""
from math import pi,tau,sin,cos,atan2,hypot
from random import Random
from kit import Batch
from survey import far

def west():
    # 圆角三角形外筒和斜网格。三分对称，塔腹略宽于上下两端。
    X,Y=-124,1257
    b=Batch('IFC','Finance',(X,Y,-.28))
    def hull(t,z,pad=0):
        theta=t*tau+.17
        radius=(42.7+4.5*sin(pi*z/438.6)-4.3*z/438.6)*(1+.107*cos(3*theta))+pad
        return (X+radius*cos(theta),Y+radius*sin(theta),z-.28)
    def level(z,pad=0):return [hull(j/48,z,pad) for j in range(48)]
    b.loft('WestGlass',[level(i*438.22/24) for i in range(25)])
    for j in range(1,103):
        z=j*4.21
        b.loft('Zinc' if j%13 else 'Light',[level(z,.10),level(z+.19,.10)])
    # 每道交叉网格沿曲面分段，避免直弦穿入塔身。
    for i in range(12):
        for sign in (-1,1):
            def truss(u):return hull(i/12+sign*u/12,438.02*u/8,.65+.16*sign)
            for j in range(64):b.beam('Pale',truss(j/8),truss((j+1)/8),.74,.9)
    b.loft('Light',[level(436.8,.31),level(438.6,.31)])
    b.finish()
    p=Batch('IFCPodium','Finance',(X,Y,-.28))
    p.box('Granite',X,Y,1.7,153,169,4.4)
    p.box('Glass',X-7,Y+52,13,126,54,21)
    p.box('Champagne',X-7,Y+52,24,128,56,1.15)
    for j in range(28):
        p.box('Ivory',X-65+j*4.3,Y+79,13,.87,.84,21)
    p.finish()

def east():
    X,Y=173,1287
    b=Batch('CTF','Finance',(X,Y,-.28))
    # 功能分区逐段退台，竖向瓷质肋延长到梳齿冠顶。
    def ring(z,w,d,r=6):
        return [(X+u,Y+v,z-.28) for u,v in [
           (-w+r,-d),(w-r,-d),(w,-d+r),(w,d-r),(w-r,d),(-w+r,d),(-w,d-r),(-w,-d+r)]]
    profiles=[(.33,43,42),(298,43,42),(316,40,38),(367,40,38),(383,36,35),
              (446,36,35),(457,32,31),(508,32,31),(522,30,29)]
    b.loft('EastGlass',[ring(*v) for v in [(-.4,43,42),*profiles[1:]]])
    def dims(z):
        for (a,w,d),(t,v,c) in zip(profiles,profiles[1:]):
            if z<=t:return w+(v-w)*(z-a)/(t-a),d+(c-d)*(z-a)/(t-a)
        return 30,29
    for i in range(1,112):
        z=i*4.61
        w,d=dims(z)
        strong=i in (14,37,64,80,97,110)
        b.loft('Light' if strong else 'Zinc',[ring(z,w+.27,d+.27),ring(z+(1.4 if strong else .28),w+.27,d+.27)])
    for axis in range(2):
        for side in (-1,1):
            for j in range(-13,14):
                def p(z,w,d):
                    xx,yy=(side*(w+.33),j/13*(d-6)) if axis else (j/13*(w-6),side*(d+.33))
                    return (X+xx,Y+yy,z-.28)
                for u,v in zip(profiles,profiles[1:]):
                    b.beam('Ivory' if j%4 else 'Pearl',p(*u),p(*v),.48 if j%4 else 1.06,.82)
                b.beam('Pearl',p(*profiles[-1]),p(530-(13-abs(j))*.46,30,29),.53)
    b.loft('Light',[ring(521,30.4,29.4),ring(522.27,30.4,29.4)])
    b.finish()
    p=Batch('CTFPlinth','Finance')
    for i in range(7):
        p.box('Glass',X+7,Y-14,2+i*5,137-2*i,166-2*i,5.08)
        p.box('Champagne',X+7,Y-14,4.1+i*5,139-2*i,167.8-2*i,.77)
        p.box('Flame',X+7,Y-97+i,4.58+i*5,133-2*i,.26,.24)
    p.finish()

def opera():
    for i,(x,y,w,d,h) in enumerate([(*far(434,374),68,69,43),(*far(480,370),32,44,25)]):
        shell=Batch('Opera'+str(i),'Culture',(x,y,-.28))
        rr=Random('Opera'+str(i))
        outline=[]
        for j in range(9):
            a=tau*j/9+.21
            outline.append((cos(a)*w*rr.uniform(.88,1.1),sin(a)*d*rr.uniform(.83,1.12)))
        loops=[]
        for j,(s,z,ox,oy) in enumerate([(.69,-1,0,0),(1,h*.43,0,0),(.77,h*.83,-12,3)]):
            loops.append([(x+u*s+ox,y+v*s+oy,z if not j else z+rr.uniform(-.134,.085)*h) for u,v in outline])
        top=x-3,y+9,h
        shell.add('Graphite',loops[0],[tuple(range(8,-1,-1))])
        for j in range(9):
            n=(j+1)%9
            for q in range(2):
                x1,x2=loops[q][j],loops[q][n]
                y1,y2=loops[q+1][j],loops[q+1][n]
                k='Glass' if (not q and j in (1,3,6,7,8)) else ('Ivory' if i else 'Granite')
                shell.add(k,[x1,x2,y2,y1],[(0,1,2),(0,2,3)])
                for a,c in [(x1,x2),(x1,y1),(x1,y2)]:shell.beam('Zinc',a,c,.32)
                if k=='Glass':
                    for t in (.2,.4,.6,.8):
                        def interp(a,b):return tuple(i+t*(j-i) for i,j in zip(a,b))
                        shell.beam('Pale',interp(x1,x2),interp(y1,y2),.21)
            shell.add('Pearl' if i else 'Granite',[loops[-1][j],loops[-1][n],top],[(0,1,2)])
            shell.beam('Zinc',loops[-1][j],top,.34)
        shell.finish()

def museum():
    x,y=far(657,402)
    shell=Batch('GuangdongMuseum','Culture',(x,y,-.28))
    shell.box('Graphite',x,y,6,85,77,13)
    shell.box('Scarlet',x,y,24,109,95,25.7)
    shell.box('Graphite',x,y,36.9,112,98,.46)
    # 博物馆悬挑外壳叠出不规则裁口和红色内衬。
    for side in (-1,1):
        for axis in range(2):
            a=pi/2 if axis else 0
            L=94.05 if axis else 112
            edge=side*(55 if axis else 48)
            for r in range(6):
                for col in range(13):
                    off=(col-6)*L/13
                    def panel(k,u,v,w,d,z,h):
                        shell.box(k,x+u*cos(a)-v*sin(a),y+u*sin(a)+v*cos(a),z,w,d,h,a)
                    mark=(col*17+r*13+axis*11)%23
                    if mark<4:continue
                    panel('Graphite' if mark%3 else 'Zinc',off,edge,L/13-.1,1.76,13.35+4.22*r,4.17)
    shell.finish()
    x,y=far(620,330)
    b=Batch('GuangzhouLibrary','Culture')
    b.box('Glass',x,y,18.8,132,86,39)
    for s in (-1,1):
        for j in range(10):
            t=j/9
            b.box('Sandstone',x-6+t*7*s,y+s*(25+t*6),2+j*4.31,145,32,4.12,s*.09)
            b.box('Ivory',x-6+t*7*s,y+s*(25+t*6),4+j*4.31,146,33,.64,s*.09)
    b.finish()

def axis():
    plaza=Batch('HuachengSquare','Culture')
    for i in range(8):
        y=780+i*112
        w=95+18*cos(i*1.26)
        plaza.box('Granite',-4,y,.05,w,111.85,.58)
        for s in (-1,1):
            plaza.box('Sandstone',-4+s*w*.42,y,.41,13,111,.29)
            plaza.box('Light',-4+s*w*.37,y,.61,.37,110,.15)
            for j in range(13):
                plaza.box('Graphite',-4+s*w*.49,y-49+j*8,.43,1.28,5,.28)
    for i,y in enumerate((805,937,1251,1462)):
        radius=22 if i<2 else 33
        for r,k,z in [(radius,'Sandstone',.84),(radius-1.8,'Water',1.15),(radius/2,'Zinc',1.42)]:
            plaza.beam(k,(-4,y,.26),(-4,y,z),r*2,n=40)
    plaza.finish()
    for i,(u,v,w,h,level) in enumerate([(540,662,30,148,.79),(651,653,17,122,1.6),(384,669,25,118,1.0)]):
        x,y=far(u,817.5-v/2.197)
        b=Batch('ParkLink'+str(i),'Haixinsha')
        b.box('Granite',x,y,level-1,w,h,2)
        for s in (-1,1):
            b.box('Ivory',x+w*.485*s,y,level+.43,.64,h,.87)
            b.box('Light',x+w*.485*s,y,level+.92,.81,h,.16)
        for q in (-1,0,1):
            b.box('Granite',x,y+h*.33*q,-7,w*.46,4,13.27)
        b.finish()

def make():
    west();east();opera();museum();axis()

