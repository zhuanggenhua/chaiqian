"""跨江结构、岸墙、水面和路面附属设施。"""
from math import pi,cos,sin,sqrt,tan,radians,hypot,atan2
from kit import Batch
from survey import RIGHT,LEFT,ERSHA,HAIXIN,CANAL,WATER,far

def quay():
    river=Batch('PearlRiver','River')
    # 各水面只铺于外围 Landscape 下方，不进入可钻区。
    river.box('Water',0,582,WATER-.28,3072,900,.56)
    for sign in (-1,1):
        river.box('Water',896*sign,-195,WATER-.31,1280,654,.62)
    river.box('Water',873,-658,WATER-.21,352,272,.42)
    river.finish()
    for key,line,z,close in [('South',RIGHT,-5.1,False),('North',LEFT,-.28,False),
            ('Ersha',ERSHA,.05,False),('Haixinsha',HAIXIN,.75,True)]:
        if close:line=line+[line[0]]
        part=Batch('Quay'+key,'River')
        for j,(a,b) in enumerate(zip(line,line[1:])):
            if key=='South' and max(abs(a[0]),abs(b[0]))<=256: continue
            h=z+.024*(j%3)
            forward=1 if key=='North' else -1
            def pos(t,z,d=0):
                x,y=a;dx,dy=b[0]-x,b[1]-y
                return (x+t*dx-d*dy/hypot(dx,dy),y+t*dy+d*dx/hypot(dx,dy),z)
            def strip(k,w,top,depth,off):
                # 施工断缝和包边缩入，避免岸墙端盖与地砖共面。
                inset={'Granite':0,'Sandstone':.035,'Ivory':.06,'Light':.17}[k]/hypot(a[0]-b[0],a[1]-b[1])
                part.beam(k,pos(inset,top-depth/2,off),pos(1-inset,top-depth/2,off),w,depth)
            strip('Granite',4.8,h+.04,14,-1.28*forward)
            strip('Sandstone',7,h+.16,.19,2.5*forward)
            strip('Ivory',.52,h+.48,.34,-.66*forward)
            strip('Light',.18,h+.405,.106,-.93*forward)
            count=max(1,round(hypot(a[0]-b[0],a[1]-b[1])/18))
            for i in range(count):
                x,y,_=pos((i+.5)/count,h,-3.59*forward)
                part.box('Graphite',x,y,(h-12)/2,.63,.63,h+12)
                x,y,_=pos((i+.5)/count,h,5.1*forward)
                part.box('Zinc',x,y,h+2.25,.19,.19,4.27)
                part.box('Light',x,y,h+4.44,.49,.49,.21)
        part.finish()

def haixin():
    # 198 m 主跨、向东侧倾 10°，主梁中心线按 R129 的圆弧。
    p=far(297,771)
    q=far(279,683)
    theta=atan2(q[1]-p[1],q[0]-p[0])
    dx,dy=cos(theta),sin(theta)
    def point(d,west,z):return (p[0]+dx*d-dy*west,p[1]+dy*d+dx*west,z)
    def deck(t,offset=0,extra=0):
        b=(sqrt(129**2-(198*t-99)**2)-sqrt(129**2-99**2))
        # 栏杆在弧线的真实法向上定位，随桥面变化。
        c=(198*t-99)/129
        return point(198*t+c*offset,b+sqrt(1-c*c)*offset,4.7+4.4*sin(t*pi)+extra)
    def arch(t):
        high=52.8*4*t*(1-t)
        return point(198*t,-tan(radians(10))*high,-7.5+high)
    base=Batch('HaixinArch','HaixinBridge')
    spans=[arch(i/80) for i in range(81)]
    base.sweep('Ivory',spans,3.9,3.4)
    base.sweep('Light',spans[1:-1],.23,.26,-1.96,.43)
    base.sweep('Light',spans[1:-1],.23,.26,1.96,.43)
    for t in (0,1):
        x,y,_=arch(t)
        base.box('Granite',x,y,-6.1,13,17,10,theta)
        base.box('Sandstone',x,y,.99,10,12,5.36,theta)
    for i in range(3,38):
        t=i/40
        base.beam('Pearl',arch(t),deck(t,-6.8),.16,n=6)
        if i%2==0:base.beam('Zinc',arch(t),deck(t,5.2),.13,n=6)
    base.finish()
    main=Batch('HaixinPromenade','HaixinBridge')
    line=[deck(i/84) for i in range(85)]
    main.sweep('Ivory',line,15,1.6,0,-.805)
    main.sweep('Champagne',line,14.64,.14,0,.06)
    main.sweep('Sandstone',line[1:-1],6.4,.11,3.59,.171)
    main.sweep('Pearl',line,5.2,.25,4.25,4.18)
    for side in (-7.35,7.35):
        main.sweep('Zinc',line,.14,.14,side,1.39)
        main.sweep('Light',line[1:-1],.22,.22,side*1.02,-.24)
        main.sweep('Glass',line,.08,1.19,side,.72)
    for i in range(56):
        t=(i+.5)/56
        for side in (-7.35,7.35):
            main.beam('Ivory',deck(t,side,-.1),deck(t,side,1.43),.211)
        if i%2==0:
            for d in (2.2,6.2):main.beam('Pearl',deck(t,5.5,-.07),deck(t,d,4.2),.18)
    main.finish()
    for j in (0,1):
        k=Batch('HaixinRamp'+str(j),'HaixinBridge')
        start=deck(j)
        direction=1 if j else -1
        z=.32 if j else -4.76
        line=[]
        for i in range(37):
            t=i/36
            a=1.46*t
            line.append((start[0]+direction*87*(cos(a)-1),start[1]+direction*87*sin(a),
                         start[2]+(z-start[2])*(t*t*(3-2*t))))
        k.sweep('Ivory',line,10.6,1.28,0,-.66)
        k.sweep('Champagne',line,9.65,.18)
        for side in (-5,5):
            k.sweep('Light',line,.15,.14,side,1.27)
            k.sweep('Zinc',line,.11,1.31,side,.57)
        for x,y,t in line[::7]:
            k.box('Granite',x,y,(t-16)/2,3.65,3.8,t+14)
        k.finish()

def highway(name,line,width,liede):
    road=Batch(name+'Deck','Crossings')
    road.sweep('Granite',line,width,3.5,0,-1.82)
    road.sweep('Charcoal',line,width-.4,.17)
    for j in (-1,1):
        road.sweep('Ivory',line,.67,1.02,j*(width-.85)*.5,.58)
        road.sweep('Light',line,.22,.14,width*j*.5,-.49)
        road.sweep('Champagne',line,.19,.046,j*.61,.108)
    road.sweep('Zinc',line,.82,.72,0,.436)
    for i,(x,y,z) in enumerate(line):
        if i==len(line)-1:continue
        if i%3==0:
            road.box('Zinc',x,y,z+5.81,.29,.29,11.12)
            road.box('Graphite',x,y,z+11.4,10.5,.31,.28)
            for s in (-1,1):road.box('Light',x+s*4.94,y,z+11.11,1.12,.6,.35)
        if i%5==0 and (not liede or y<112 or y>580):
            for side in (-1,1):
                road.box('Granite',x+side*width*.27,y,(z-21)/2,5,5,z+13)
            road.box('Sandstone',x,y,z-5.15,width*.89,6,3.31)
        if i%2==0:
            for m in (-2,-1,1,2):road.box('Ivory',x+width*m*.157,y,z+.105,.24,6.5,.036)
    road.finish()

def crossings():
    pts=[(-940-34*sin((j-23)*.046),-610+j*15,min(13.2,13.2-max(0,abs(j-61)-34)*.36)) for j in range(123)]
    highway('Guangzhou',pts,48,False)
    cx,cy=far(978,646)
    pts=[(cx-(j-61)*.48,cy+(j-61)*15,14.1-max(0,abs(j-61)-33)*.45) for j in range(123)]
    highway('Liede',pts,36,True)
    k=Batch('LiedePearls','Crossings')
    k.box('Granite',cx,cy,-9,68,25,14)
    for s in (-1,1):
        def rim(t):
            return cx+s*(6+21*sin(t*pi)**.73),cy,-5+131*t
        edge=[rim(i/48) for i in range(49)]
        k.loft('Ivory',[[(x+xx,y+yy,z) for xx,yy in ((-3.55,-3.3),(3.55,-3.3),(3.55,3.3),(-3.55,3.3))] for x,y,z in edge])
        k.loft('Light',[[(x+3.55*s+xx,y+yy,z) for xx,yy in ((-.17,-.2),(.17,-.2),(.17,.2),(-.17,.2))] for x,y,z in edge[1:-1]])
        for side in (-1,1):
            def cable(t):
                y=side*240*t
                return (cx-y*.032+s*(6+t*11),cy+y,23+101*(1-t)**2)
            cableline=[cable(i/32) for i in range(33)]
            k.sweep('Ivory',cableline,1.0,.91)
            for i in range(1,33):
                x,y,z=cable(i/32)
                k.beam('Zinc',(x,y,z),(cx-(y-cy)*.032+s*16.4,y,14),.24)
    k.box('Pearl',cx,cy,122.99,16.7,7.4,5.6)
    k.finish()


