"""航拍近岸街坊、道路及有共享网格的背景模块。"""
from math import sin,cos,pi,tau,hypot,atan2
from random import Random
from survey import far,south,RIGHT,LEFT,HAIXIN,ERSHA
from kit import Batch,copy_at

def cbd():
    # 中心点按屋面与楼脚修正。公共地标单独保留，不叠加通用塔楼。
    anchors=[(375,404,18,22,92),(323,399,29,30,143),(339,352,19,26,118),
      (260,415,29,18,81),(220,403,22,18,123),(161,393,21,26,65),(171,352,19,31,92),
      (244,361,25,16,128),(302,283,22,15,130),(354,305,20,18,108),(369,207,20,20,239),
      (304,195,26,23,185),(244,192,21,22,164),(178,194,24,23,145),(436,122,32,21,274),
      (459,71,21,30,201),(345,75,27,27,143),(605,107,25,32,256),(715,142,33,26,197),
      (771,130,22,30,263),(827,167,28,25,216),(921,161,31,27,191),(753,311,25,21,137),
      (731,371,22,25,155),(775,405,23,22,174),(830,413,22,18,135),(798,344,26,23,169),
      (854,347,26,27,133),(942,405,28,27,172),(913,442,18,16,92),(963,368,23,26,139),
      (699,213,22,31,188),(373,270,22,24,144),(813,216,22,20,186),
      (625,49,23,31,272),(654,114,17,21,184),(302,58,23,20,150)]
    for j,(u,v,w,d,h) in enumerate(anchors):
        x,y=far(u,v)
        w*=2.197;d*=2.197
        block=Batch('CBD%02d'%j,'NewTown',(x,y,-.28))
        rng=Random('CBD%d'%j)
        glass=rng.choice(['Office','Office2','Slate'])
        cladding=rng.choice(['Zinc','Ivory','Granite','Champagne'])
        block.box('Granite',x,y,1.32,w+9,d+9,4)
        block.box('Glass',x,y,6.5,w+5,d+5,6.71)
        for z in (3.45,9.93):
            block.box(cladding,x,y,z,w+7,d+7,.86)
        if j%4==0:
            def contour(z,r):
                return [(x+cos(tau*i/20)*w*r,y+sin(tau*i/20)*d*r,z) for i in range(20)]
            block.loft(glass,[contour(10,.5),contour(h*.73,.5),contour(h,.43)])
            for s in range(4,int(h/4.5)):
                z=s*4.5
                r=.5035-.07*max(0,z/h-.73)/.27
                block.loft('Zinc' if s%11 else 'Light',[contour(z,r),contour(z+.29,r)])
        else:
            block.box(glass,x,y,5+h/2,w,d,h-10)
            for sign in (-1,1):
                for column in range(6):
                    x1=x+w*(column/5-.5)
                    block.box(cladding,x1,y+sign*d*.5,h*.5+5,1.21,.93,h-9.24)
                for col in range(4):
                    y1=y+d*(col/3-.5)
                    block.box('Zinc',x+w*.5*sign,y1,h*.5+5,.99,1.33,h-8.71)
            for z in range(13,int(h)-1,13):
                block.box('Zinc',x,y,z,w+1.07,d+1.07,.74)
        block.box('Graphite',x,y,h+1,w*.67,d*.69,2.17)
        for t in range(4):
            block.box('Zinc',x+w*(t-1.5)*.125,y,h+3.11,w*.084,d*.43,2.2)
        block.box(rng.choice(['Blue','Light','Flame']),x,y,h-.1,w*.88,d*.88,.44)
        block.finish()

def streets():
    # 城区道路从航拍控制点插值。不铺设覆盖中央可挖区的道路网格。
    roads=[
        ('Linjiang',far,[(-110,416),(128,420),(300,429),(503,442),(543,453),(754,471),(1100,517)],29,-.28),
        ('Huacheng',far,[(-100,111),(121,137),(301,155),(492,170),(710,190),(1088,222)],32,-.28),
        ('ZhujiangW',far,[(397,440),(393,342),(398,255),(401,43)],19,-.28),
        ('ZhujiangE',far,[(693,463),(695,353),(691,209),(689,68)],18,-.28),
        ('Jinsui',far,[(125,258),(211,273),(291,279),(402,294)],18,-.28),
        ('Xingguo',far,[(866,466),(863,320),(854,207),(866,100)],20,-.28),
        ('Yiyuan',south,[(172,123),(270,181),(358,209),(401,219),(474,230),(567,249),(647,247),(751,271),(959,274),(1070,284)],27,-.34),
        ('Xingang',south,[(-131,571),(122,568),(282,556),(478,550),(605,549),(772,545),(907,556),(1084,580)],32,-.34),
        ('Chigang',south,[(470,230),(483,329),(469,460),(468,550),(442,661)],16,-.34),
        ('Kecun',south,[(668,249),(676,379),(675,502),(671,630)],18,-.34),
        ('WestLink',south,[(191,246),(328,260),(428,268),(458,260)],16,-.34),
        ('SouthLink',south,[(152,308),(270,290),(434,340),(611,350),(680,349),(760,362)],15,-.34),
        ('EastLink',south,[(238,465),(359,465),(523,449),(665,444),(789,447)],14,-.34),
        ('YuejiangW',far,[(425,792),(307,802),(251,807),(203,833),(136,851)],15,-5.1),
        ('YuejiangE',far,[(659,789),(718,794),(798,821),(852,827),(938,822),(997,806)],24,-5.1)]
    for j,(key,proj,coords,width,z) in enumerate(roads):
        route=Batch(key,'Roads')
        path=[]
        for a,b in zip(coords,coords[1:]):
            u,v=proj(*a);i,k=proj(*b)
            n=max(1,round(hypot(i-u,k-v)/16))
            path.extend((u+(i-u)*l/n,v+(k-v)*l/n,z+.12+j*.018) for l in range(n))
        path.append((*proj(*coords[-1]),z+.12+j*.018))
        if key=='Yiyuan':
            # 从外侧道路过渡到平台边缘，避免侧翼坡道悬空。
            path=[(x,y,t-4.76*min(1,max(0,(443+y)/63))) for x,y,t in path]
        route.sweep('Charcoal',path,width,1.21,0,-.605)
        for side in (-1,1):
            route.sweep('Sandstone',path,3.92,.35,(width*.5+1.93)*side)
            route.sweep('Champagne',path,.12,.067,side*.31,.041)
            for l,(x,y,t) in enumerate(path[:-1]):
                a,b,c=path[l+1]
                rot=atan2(b-y,a-x)
                vx,vy=-sin(rot)*side,cos(rot)*side
                dist=width*.235
                route.box('Ivory',x+vx*dist,y+vy*dist,t+.04,5,.16,.054,rot)
                if l%3==0:
                    dist=width*.5+1.7
                    route.box('Zinc',x+vx*dist,y+vy*dist,t+4.78,.24,.24,9.56)
                    route.box('Light',x+vx*dist,y+vy*dist,t+9.71,.57,1.31,.38,rot)
                if l%4==0:
                    dist=width*.3
                    route.box('Glass',x+vx*dist,y+vy*dist,t+.72,4.52,1.89,1.17,rot)
                    route.box(['Pale','Graphite','Ivory','Scarlet'][(l//4+side)%4],x+vx*dist,y+vy*dist,t+1.35,2.56,1.78,.33,rot)
        route.finish()

def housing():
    # 屋顶和层数按分区拟合。共享五个住宅和四个低层建筑原型。
    prototypes={}
    def place(x,y,z,kind,yaw,scale):
        key='Quarter%02d'%kind
        if key not in prototypes:
            unit=Batch(key,'Neighbourhoods',(x,y,z))
            w,d,h=[(29,19,45),(32,25,62),(23,27,76),(40,20,71),(24,22,97),
                  (31,14,17),(22,17,26),(38,16,31),(22,16,15)][kind]
            c=['Home','Home2','Home3','Office2'][kind%4]
            unit.box(c,x,y,z+h/2-1,w,d,h+2)
            for s in (-1,1):
                unit.box('Sandstone',x+s*w*.42,y,z+h/2,1.66,d+1.2,h+.51)
                unit.box('Granite',x+s*w*.44,y,z+h+.47,2,d+1.6,.65)
            if kind<5:
                for j in range(1,int(h/3.3)):
                    for s in (-1,1):
                        unit.box('Sandstone',x,y+s*(d/2+.41),z+j*3.3,w*.78,1.11,.37)
                unit.box('Ivory',x,y,z+h+.16,w+.43,d+.43,.54)
            unit.box('Zinc',x+1,y,z+h+1.43,w*.41,d*.61,2.75)
            unit.box('Graphite',x+1,y,z+h+2.94,w*.45,d*.63,.42)
            obj=unit.finish()
            obj.rotation_euler.z=yaw;obj.scale=(scale,)*3
            prototypes[key]=obj
        else:copy_at(prototypes[key],(x,y,z),yaw,scale)
    for i,(u,v,U,V,n) in enumerate([
        (658,55,730,77,4),(805,83,847,76,3),(788,112,856,103,4),(782,145,855,132,4),
        (764,177,868,153,6),(747,210,866,188,7),(708,218,789,235,5),(867,228,887,222,2),
        (29,101,95,72,4),(16,152,70,134,4),(17,227,71,198,4),
        (241,279,338,289,6),(721,320,783,318,4),(711,344,759,360,4),
        (741,389,785,383,3),(718,422,784,412,4),(711,463,775,467,4),
        (223,487,344,489,6),(198,525,326,517,6),(503,605,594,601,6),
        (143,581,271,581,7),(710,599,823,613,7),(711,640,819,661,7),
        (818,320,888,348,4),(699,86,742,103,3),(1045,150,1122,188,6)]):
        rng=Random(i+372)
        for j in range(n):
            t=j/(n-1)
            x,y=south(u+(U-u)*t,v+(V-v)*t)
            z=-5.1 if y>-380 else -.34
            k=rng.randrange(5) if i<11 else rng.randrange(5,9)
            place(x,y,z,k,atan2(v-V,U-u),rng.uniform(.83,1.13))
    for i,(u,v,U,V,n) in enumerate([(22,88,26,398,14),(69,120,66,410,12),
         (147,235,345,252,9),(152,309,308,321,7),(738,267,900,281,8),
         (919,211,922,319,5),(921,261,899,345,4),(710,40,921,52,10),
         (1090,90,1077,473,15),(1151,108,1155,484,17),(129,43,290,61,7)]):
        rng=Random(i+408)
        for j in range(n):
            t=j/(n-1)
            x,y=far(u+(U-u)*t,v+(V-v)*t)
            place(x,y,-.28,rng.randrange(5),-.091,rng.uniform(1.01,1.47))

def tree_rows():
    # 枝干和冠簇共用短排原型，避免每棵树单独导出。
    cache={}
    def row(x,y,z,yaw,length,i):
        rng=Random('trees'+str(i))
        n=max(1,round(length/10))
        step=length/n
        while n:
            count=min(n,7)
            key=(count,i%3)
            if key not in cache:
                unit=Batch('Grove%d_%d'%key,'Planting',(x,y,z))
                for t in range(count):
                    u=x+10*t;v=y+rng.uniform(-1.8,1.8)
                    h=rng.uniform(5.2,7.84)
                    unit.beam('Bark',(u,v,z-1.7),(u,v,z+h),.59,n=5)
                    for j in range(4):
                        a=tau*j/4
                        q,r=u+cos(a)*2,v+sin(a)*2
                        size=rng.uniform(2.45,3.51)
                        rings=[]
                        for level,f in [(-.9,.37),(-.31,1),(.52,.77),(.94,.38)]:
                            rings.append([(q+cos(k*tau/6)*f*size,r+sin(k*tau/6)*f*size,
                                          z+h+level*size) for k in range(6)])
                        unit.loft(rng.choice(('Banyan','Willow','Banyan','Fern')),rings)
                obj=unit.finish()
                for p in obj.data.polygons:p.use_smooth=True
                obj.rotation_euler.z=yaw;obj.scale=(step/10,)*3
                cache[key]=obj
            else:copy_at(cache[key],(x,y,z),yaw,step/10)
            n-=count
            x+=count*step*cos(yaw);y+=count*step*sin(yaw)
    groups=[(far,-5.1,[(151,841,279,793),(279,793,411,782),(667,771,734,774),
        (733,776,806,807),(811,808,947,810),(173,879,311,873),(764,848,830,841),(717,990,860,954)]),
        (far,.75,[(403,584,416,603),(430,607,596,600),(625,593,780,579),(691,552,783,562),
                   (669,545,770,565),(452,526,606,532),(627,534,682,543)]),
        (far,.05,[(42,702,200,676),(218,664,326,628),(146,554,269,597),(149,563,162,690),
                   (47,557,83,678),(211,601,302,607),(317,607,335,631),(209,620,255,653)]),
        (far,-.28,[(85,461,345,464),(387,466,493,472),(595,476,810,517),(842,519,956,526),
            (513,436,514,264),(562,435,566,253),(578,239,566,104),(213,441,370,450),
            (702,223,704,423),(408,440,413,182),(161,134,380,150),(124,310,320,352),
            (731,202,941,226),(147,286,365,315),(230,344,274,396),(108,79,109,390)]),
        (south,-.34,[(179,145,336,220),(337,221,461,230),(485,222,603,235),(653,228,798,251),
            (700,280,911,291),(271,579,921,568),(509,460,524,553),(649,291,649,464),
            (140,353,162,548),(699,368,793,365),(683,490,683,634)])]
    i=0
    for proj,z,lines in groups:
        for u,v,U,V in lines:
            x,y=proj(u,v);a,b=proj(U,V)
            row(x,y,z,atan2(b-y,a-x),hypot(a-x,b-y),i)
            i+=1
def make():
    cbd();streets();housing();tree_rows()


def surroundings():
    # 只作远景的山脊与外环街区不承担测绘精度或战斗碰撞。
    rng=Random('Canton perimeter')
    for j in range(8):
        a=j*pi/4
        hill=Batch('Ridge%02d'%j,'Panorama')
        def profile(i):
            t=a+i*pi/256
            r=4710+284*cos(12*t)+165*sin(14*t)
            z=128+127*max(0,sin(t))+65*sin(t*9)+47*cos(t*20)+24*sin(t*51)
            return [(r*q*cos(t),r*q*sin(t),h) for q,h in ((.71,-48),(.86,z*.66),(1,z),(1.06,z*.77),(1.25,-66))]
        for i in range(64):
            p,q=profile(i),profile(i+1)
            for k in range(4):
                hill.add('Distant',[p[k],p[k+1],q[k+1],q[k]],[(0,1,2),(0,2,3)])
        hill.finish()
    zone=[
        (-1910,1935,25,6,135),(-1890,-2170,25,6,91),
        (-2220,790,4,9,96),(1550,820,5,8,112),
        (-2130,-1710,4,9,88),(1570,-1730,5,9,91)]
    for i,(x,y,nx,ny,h) in enumerate(zone):
        block=Batch('SkylineEdge%02d'%i,'Panorama')
        for ix in range(nx):
            for iy in range(ny):
                a=x+ix*145+rng.uniform(-24,24);b=y+iy*112+rng.uniform(-21,21)
                top=h*rng.uniform(.38,1.49)
                w=rng.uniform(33,77);d=rng.uniform(36,72)
                color=rng.choice(['Slate','Office2','Home3','Office','Home'])
                block.box(color,a,b,(top-46)/2,w,d,top+46)
                block.box('Zinc',a+3,b+2,top+2,w*.6,d*.6,4.2)
                block.box('Granite',a,b,1,w+26,d+21,18)
        block.finish()
    # 大桥引道、岛内园路和海心沙典礼广场的独立模型。
    for key,coords,z in [
        ('ErshaPark',[(120,633),(160,607),(218,585),(256,592),(298,613),(350,614)],.05),
        ('ErshaSpur',[(185,559),(186,603),(205,644),(250,658),(277,670)],.05),
        ('HaixinshaPromenade',[(448,602),(522,585),(635,572),(701,555),(769,565)],.75)]:
        b=Batch(key,'Gardens')
        path=[(*far(u,v),z+.1) for u,v in coords]
        b.sweep('Sandstone',path,7.2,.22)
        for side in (-1,1):b.sweep('Ivory',path,.27,.13,side*3.51,.132)
        b.finish()
    park=Batch('AsianGamesPlaza','Haixinsha')
    x,y=far(556,566)
    park.box('Sandstone',x,y,.81,351,135,.25)
    for side in (-1,1):
        park.box('Water',x,y+side*36,1.01,301,34,.16)
        for i in range(21):
            park.box('Granite',x-151+i*15.2,y+side*54,1.35,14.8,1,.7)
    for i in range(7):
        park.box('Graphite',x-140+42*i,y,1.02,1,31,.12)
    for i in range(5):
        u,v=far(664+i*20,558+i*3)
        park.box('Glass',u,v,6.42,33.5,27,11.7)
        park.box('Sandstone',u,v,12.5,35,29,1.17)
        park.box('Zinc',u,v,14.1,12,12,2.2)
    park.finish()
    # 沿街裙房补足主体建筑与道路之间的过渡。
    for j,(x,y,nx,ny) in enumerate([(-818,-961,6,4),(-398,-918,6,3),(340,-868,6,3),
         (-1220,-978,3,6),(-1250,945,3,6),(-855,1021,6,1),(560,1301,5,1),
         (-1134,-339,3,2),(1180,-387,3,2),(1163,1063,4,4)]):
        block=Batch('Podium%02d'%j,'Neighbourhoods')
        for ix in range(nx):
            for iy in range(ny):
                h=rng.uniform(12,41)
                u=x+ix*61;v=y+iy*74
                block.box(rng.choice(['Home','Home3','Slate','Home2']),u,v,h*.5-3.1,47,45,h+6.2)
                block.box('Granite',u,v,h+.28,48,46,.77)
                block.box('Pale',u+3,v,h+1.46,24,13,1.87)
        block.finish()

