"""Tower apron, river and Guangzhou south plaza. Pixel control points in survey.md.
Run with Python + Pillow. No source photography is used as a texture.
Local metres: x east, z south, heights above relative plaza zero.
"""
from math import sin,cos,pi,hypot,atan2
from pathlib import Path
from random import Random
from PIL import Image,ImageDraw,ImageFilter
import json
here=Path(__file__).parent
rng=Random(551)
S=.54925
def xy(u,v): return ((u-632)*S,(v-710)*S)
# North edge through the principal quay, 0.125 m per texel.
size=512
north=-132
scale=8
def px(p): return (round((p[0]+size/2)*scale),round((p[1]-north)*scale))
def uv(u,v): return px(xy(u,v))
base=Image.new('RGBA',(4096,4096),'#717467')
d=ImageDraw.Draw(base)
def face(points,c):d.polygon([uv(*p) for p in points],c)
def road(path,w,c):d.line([uv(*p) for p in path],fill=c,width=round(w*scale),joint='curve')
def loop(x,z,a,b,angle=0,n=120):
    for i in range(n):
        t=2*pi*i/n
        yield (x+a*cos(t)*cos(angle)-b*sin(t)*sin(angle),z+a*cos(t)*sin(angle)+b*sin(t)*cos(angle))
def oval(x,z,a,b,angle,c):
    d.polygon([px(p) for p in loop(x,z,a,b,angle)],fill=c)
def band(path,w,lanes=2):
    road(path,w+6,'#a39e93')
    road(path,w+.7,'#e8e0c8')
    road(path,w,'#414851')
    road(path,.18,'#ffcc70')
    for (x,z),(X,Z) in zip(path,path[1:]):
        a,b=xy(x,z);e,f=xy(X,Z)
        length=hypot(e-a,f-b)
        ux,uz=(e-a)/length,(f-b)/length
        for side in (-1,1):
            for k in range(1,lanes):
                t=side*k*w/(2*lanes)
                for j in range(0,int(length)-2,7):
                    d.line([px((a+ux*p+uz*t,b+uz*p-ux*t)) for p in [j,j+3]],'#d4d1ba',1)
        if length>35:
            for j in range(-int(w*.5),int(w*.5)):
                d.line([px((a+ux*p+uz*j,b+uz*p-ux*j)) for p in [3,6.3]],'#e1dfd0',4)
grass='#42543b'
stone='#b5ad9d'
face([(80,469),(1230,469),(1160,604),(372,666),(350,1030),(120,1110)],grass)
face([(336,642),(490,528),(832,520),(987,584),(844,973),(777,1410),(474,1410)],grass)
face([(266,664),(490,502),(765,491),(1130,534),(1148,954),(922,982),(796,835),(506,870),(352,760)],grass)
face([(892,972),(933,758),(1045,627),(1156,612),(1140,909),(948,1005)],'#878780')
face([(116,675),(210,643),(310,701),(350,939),(174,966)],'#aeaa9c')
face([(90,470),(1240,470),(1240,515),(812,514),(738,536),(384,492),(200,565),(90,565)],'#bfb8a7')
road([(88,499),(277,482),(421,487),(689,517),(757,517),(815,502),(1166,504)],5,'#8a887f')
road([(88,513),(277,496),(423,501),(689,531),(757,531),(815,516),(1166,518)],3,'#58615b')
band([(88,606),(241,584),(292,562),(386,551),(512,545),(802,570),(1010,575),(1180,578)],23,3)
band([(267,556),(312,632),(346,725),(372,868),(408,1032),(433,1310),(461,1448)],16)
band([(1048,563),(979,643),(901,713),(867,818),(843,955),(794,1268),(769,1460)],16)
band([(860,610),(838,738),(817,870),(823,912)],8,1)
band([(146,1061),(316,1035),(401,1015)],9,1)
# Paving rings clipped to the tapering roof boundary.
deck=[(425,498),(543,504),(687,525),(744,527),(803,514),(777,605),(765,698),(790,713),(750,795),(730,849),(720,930),(580,930),(553,825),(513,743),(469,701),(458,599)]
mask=Image.new('L',base.size)
ImageDraw.Draw(mask).polygon([uv(*p) for p in deck],255)
paving=Image.new('RGBA',base.size,stone)
p=ImageDraw.Draw(paving)
theta=1.01
for r in range(9,-1,-1):
    a,b=45+11*r,35+10.1*r
    for add,c in [(4.8,'#8a8982'),(4.46,'#938f85'),(0,'#bdb4a6')]:
        p.polygon([px(q) for q in loop(0,0,a+add,b+add,theta)],c)
    for angle in range(0,360,4):
        u=angle*pi/180
        p.line([px(((a+j)*cos(u)*cos(theta)-(b+j)*sin(u)*sin(theta),(a+j)*cos(u)*sin(theta)+(b+j)*sin(u)*cos(theta))) for j in [0,10.9]],'#998f81',1)
base.paste(paving,(0,0),mask)
del mask,paving,p
for path in [[(462,550),(461,832),(434,898),(414,982)],[(810,539),(868,581),(823,705),(792,874),(813,933)],[(400,730),(470,726),(513,756),(543,819)],[(449,868),(519,900),(589,913)],[(723,847),(800,804),(833,773)],[(743,793),(797,754),(832,714)],[(457,810),(505,846),(565,860)],[(816,979),(779,1086),(785,1144),(754,1316)],[(457,932),(499,986),(508,1098),(498,1225),(515,1312)]]:
    road(path,3.2,'#b4ae9d')
face([(423,931),(817,931),(792,1082),(745,1255),(758,1391),(453,1392)],stone)
face([(500,932),(579,932),(560,1027),(543,1110),(578,1144),(551,1267),(524,1266)],grass)
face([(721,931),(815,931),(795,1057),(763,1164),(725,1160),(699,1108)],grass)
west=base.copy()
for n in range(7):
    path=[(600+sin(i*pi/105)*(118+n*24),1100+cos(i*pi/105)*(136+n*20)) for i in range(105,210)]
    road(path,1.6,'#938d82')
cut=Image.new('L',base.size)
ImageDraw.Draw(cut).polygon([uv(*p) for p in [(428,933),(495,933),(513,1112),(508,1255),(466,1294)]],255)
west.paste(base,(0,0),cut)
base=west
d=ImageDraw.Draw(base)
ax,az=xy(647,1079)
for i,c in enumerate(['#93928b','#b9b1a4','#9c988d','#d0bf9f']):
    oval(ax,az,53-i*5,48-i*5,theta,c)
face([(598,1145),(670,1152),(683,1256),(582,1250)],'#375563')
for u,v,a,b in [(561,750,10,17),(728,812,20,13),(693,662,9,13),(640,893,10,8),(660,893,10,8),(680,893,10,8)]:
    oval(*xy(u,v),a*S+.9,b*S+.9,-.46,'#524a40')
    oval(*xy(u,v),a*S,b*S,-.46,'#232929')
# Real opening under the spiral ramp. The arena stops north of this opening.
oval(ax,az,34,24,theta,(0,0,0,0))
# Local warm pools around actual luminaires, screen-independent.
lights=Image.new('L',base.size)
spot=ImageDraw.Draw(lights)
items=[]
def box(kind,x,y,z,w,h,t,yaw=0,group=''):
    items.append([kind,*[round(v,3) for v in (x,y,z,w,h,t,yaw)],group])
def line(kind,A,B,y,h,t,group=''):
    x,z=A;X,Z=B
    box(kind,(x+X)/2,y,(z+Z)/2,hypot(X-x,Z-z)+.04,h,t,atan2(Z-z,X-x),group)
def strip(kind,pts,y,h,t,group=''):
    for a,b in zip(pts,pts[1:]):line(kind,a,b,y,h,t,group)
def close(pts):return pts+pts[:1]
def glow(x,z,r=4):
    u,v=px((x,z))
    spot.ellipse((u-r*8,v-r*8,u+r*8,v+r*8),113)
def light(x,z,h=4.5):
    box('iron',x,h*.5,z,.17,h,.17)
    box('gold',x,h-.64,z,.23,1.37,.23)
    glow(x,z)
# Square glass vents flush with the podium and three illuminated circular wells.
for i,(u,v,a,b) in enumerate([(561,750,10,17),(728,812,20,13),(693,662,9,13),(640,893,10,8),(660,893,10,8),(680,893,10,8)]):
    x,z=xy(u,v)
    ring=close(list(loop(x,z,a*S,b*S,-.46,24)))
    g='well'+str(i)
    strip('bronze',ring,.46,.92,.27,g)
    strip('gold',ring,.925,.086,.25,g)
    for k in range(-3,4):
        line('louver',ring[k%24],ring[(12-k)%24],.24,.18,.15,g)
    glow(x,z,3)
# Glass and steel barrel vaults, repeated ribs and mullions.
for i,(u,v,w,t) in enumerate([(606,831,22,11),(758,713,23,11),(437,723,20,9)]):
    x,z=xy(u,v)
    g='canopy'+str(i)
    for side in [-1,1]:
        box('glass',x,1.62,z+side*(t/2-.175),w,3.24,.14,0,g)
        for j in range(12):
            mid=x+w*((j+.5)/12-.5)
            faceZ=z+side*(t/2-.061)
            box(['smoke','smoke','display','smoke','glass','entry'][j%6],mid,1.53,faceZ,w/12-.045,2.88,.044,0,g)
            box('steel',mid,.25,z+side*t/2,w/12-.04,.36,.15,0,g)
            box('brass',mid,2.58,z+side*t/2,w/12,.08,.14,0,g)
            if j in (2,5,8,11):
                box('warm',mid,2.8,z+side*t/2,w/12-.25,.066,.14,0,g)
        box('gold',x,3.07,z+side*t/2,w,.13,.23,0,g)
        for j in range(13):box('steel',x+w*(j/12-.5),1.6,z+side*t/2,.13,3.2,.19,0,g)
    for side in [-1,1]:
        for j in range(-5,6):
            H=3.1+2.45*(1-(j/5.6)**2)**.5
            box('glass',x+side*w*.5,H/2,z+j*t/11,.18,H,t/11-.05,0,g)
            box('steel',x+side*(w*.5+.1),H/2,z+(j-.5)*t/11,.12,H,.084,0,g)
        box('gold',x+side*(w*.5+.25),2.68,z,.17,.11,t-.2,0,g)
    glow(x,z+t*.6,6)
# Recessed ground-level ticket lobby and vertical glass seams.
wall=close(list(loop(0,0,33.9,25.12,theta,96)))
for i,(a,b) in enumerate(zip(wall,wall[1:])):
    line('glass',a,b,.54,1.08,.37,'base')
    line('ice',a,b,1.12,.17,.43,'base')
    box('steel',a[0],3.45,a[1],.13,6.9,.14,0,'base')
    if i%5==0:glow(*a,2.5)
for i in range(24):
    a=i*pi/12
    x=40*cos(a)*cos(theta)-30*sin(a)*sin(theta)
    z=40*cos(a)*sin(theta)+30*sin(a)*cos(theta)
    box('plinth',x,.25,z,3.7,.5,3.7,a+theta,'foot'+str(i))
    box('ice',x,.53,z,3.21,.08,3.21,a+theta,'foot'+str(i))
for i,(x,z) in enumerate(loop(0,0,46,36,theta,144)):
    box('ice',x,.048,z,.33,.07,.33,0,'guide'+str(i))
for j in range(4):
    for k in range(24):
        x=-19+k*1.73
        z=111.4+.81*j
        box('gold',x,.04,z,.18,.065,.18,0,'pave'+str(j*24+k))
for x in (-28,28):
    for z in range(118,174,12):light(x+(z-118)*(.31 if x>0 else -.31),z)

for x,z in loop(ax,az,45,42,theta,36):light(x,z,3.5)
for u,v,w,t in [(534,1014,28,14),(724,1163,14,16),(754,1163,14,16),(546,1253,22,11),(530,938,37,4),(774,937,29,4)]:
    x,z=xy(u,v)
    box('iron',x,.26,z,w,.55,t)
    for j in range(10):box('roof',x+(j-4.5)*w/10,.58,z,w/10-.19,.2,t-.66)
    for k in [-1,1]:box('gold',x,.72,z+k*t/2,w,.12,.12)
# West block: faceted frame over a dark glass curtain, recessed entrance and roof opening.
wx,wz=xy(149,793)
def local(x,z,a=-.142):return (wx+x*cos(a)-z*sin(a),wz+x*sin(a)+z*cos(a))
for x,z,w,t in [(-31,0,23,98),(31,0,23,98),(0,28,39,42),(0,-34,39,30)]:
    X,Z=local(x,z)
    box('office',X,43,Z,w,86,t,-.142)
    box('plinth',X,86.32,Z,w,.66,t,-.142)
for side in [-1,1]:
    for k in range(2):
        def point(u,v):return local(side*(43+v),u) if k else local(u,side*(49.45+v))
        span=98 if k else 86
        for i in range(27):
            x,z=point(span*(i/26-.5),0)
            box('stone' if i%3==0 else 'bronze',x,46,z,.65 if k else .45,81,.45 if k else .65,-.142)
            for j in range(17):
                if rng.random()<.19:
                    X,Z=point(span*((i+.5)/26-.5),-.28)
                    box('shop',X,8+j*4.6,Z,.2 if k else 2.74,2.94,2.74 if k else .2,-.142)
        for i in range(18):
            line('steel',point(-span/2,.05),point(span/2,.05),6+i*4.7,.37,.43)
        line('gold',point(-span/2,.06),point(span/2,.06),85.8,.24,.5)
        line('bronze',point(-span/2,0),point(span/2,0),6,.85,7)
for i in range(6):
    X,Z=local(0,13+5*i)
    box('iron',X,87.41,Z,29,2,3,-.142)
# Far survey at z16. Island, two bridge decks and opposite-bank massing.
def far(u,v):return ((u-542)*2.197,(v-817.5)*2.197)
for i,(u,v,U,V,h) in enumerate([(412,531,647,606,1.2),(651,540,772,592,.9),(379,558,409,600,1),(428,528,580,541,1),(398,584,419,604,1),(413,603,605,611,.9),(78,543,278,621,1),(108,619,203,645,1),(0,442,1000,475,1)]):
    x,z=far((u+U)/2,(v+V)/2)
    box('park',x,h/2-2,z,(U-u)*2.197,h+4,(V-v)*2.197)
for u,v,U,V in [(123,864,103,466),(980,852,961,450)]:
    line('plinth',far(u,v),far(U,V),13,3.3,35)
    for k in range(18):
        x,z=far(u+(U-u)*k/18,v+(V-v)*k/18)
        box('plinth',x,4,z,5,18,21)
        box('gold',x,16,z,3,.36,33)
for u,v,w,t,h in [(656,403,54,52,38),(434,375,42,32,46),(472,373,23,23,33),(375,414,18,18,92),(320,398,29,30,143),(337,360,19,26,118),(260,414,29,18,81),(222,407,22,18,123),(162,394,21,26,65),(174,353,19,31,92),(244,361,25,16,128),(310,284,22,15,130),(353,305,20,18,108),(474,235,28,26,296),(368,208,20,20,239),(302,191,26,23,185),(245,191,21,22,164),(178,193,24,23,145),(436,124,32,21,274),(461,72,21,30,201),(345,75,27,27,143),(604,111,25,32,256),(716,143,33,26,197),(771,134,22,30,263),(827,170,28,25,216),(921,162,31,27,191),(753,309,25,21,137),(731,371,22,25,155),(775,408,23,22,174),(830,407,22,18,135),(798,347,26,23,169),(854,347,26,27,133),(942,406,28,27,172),(913,449,18,16,92),(966,368,23,26,139),(343,839,18,22,67),(376,917,19,21,76),(309,899,18,18,84),(715,924,17,17,103),(753,930,15,15,90),(791,955,18,19,121)]:
    x,z=far(u,v)
    box('skyline',x,h/2,z,w*2.197,h,t*2.197)
    box('iron',x,h+2,z,w*1.7,4,t*1.73)
    box('gold' if u%3 else 'ice',x,h-.6,z,w*2.21,1.35,t*2.21)
# Shared floor plates and setbacks on the arc east of the site. Heights approximate.
for u,v,h,a in [(1036,1098,124,.53),(1116,1020,117,.32),(1223,1010,109,-.22),(1020,1220,113,-.32),(196,1216,86,-.12),(302,1194,74,-.12),(142,1147,65,-.11)]:
    x,z=xy(u,v)
    for offset,w,t in [(0,19,28),(-15,11,19),(15,11,19)]:
        X,Z=x+offset*cos(a),z+offset*sin(a)
        H=h-(4 if offset else 0)
        box('residence',X,H/2,Z,w,H,t,a)
        for s in [-1,1]:
            X1,Z1=X+s*w*.43*cos(a),Z+s*w*.43*sin(a)
            box('stone',X1,H/2,Z1,1.13,H,t+1.3,a)
        for i in range(int(H/3.6)):
            box('bronze',X,i*3.6+.4,Z,w+.9,.38,t+1.8,a)
        box('plinth',X,H+1.9,Z,w*.61,4,t*.6,a)
        box('stone',X,H+4,Z,w*.7,.57,t*.7,a)
# River rail, piers and quayside trams.
for k in range(-52,52):
    x=k*5
    box('plinth',x,-3.3,-131,5,6.62,2)
    if 85<x<115 or 132<x<153 or 216<x<238:continue
    box('steel',x,.64,-130,.1,1.3,.1)
    for y in (.4,1.2):box('steel',x+2.5,y,-130,5,.085,.1)
    if k%4==0:light(x,-126,5.8)
for u in [837,982,1127,1252]:
    x,z=xy(u,451)
    box('iron',x,-3,z,51,2,9)
    box('roof',x,.68,z,49,.55,8)
    for k in range(-23,24,5):box('steel',x+k,-.77,z,.27,3.4,.27)
    box('gold',x,.43,z+3.88,49,.12,.14)
for u in [906,1053,1197]:
    x,z=xy(u,458)
    box('stone',x,-1,z,11,2,17)
    box('roof',x,3,z,11,.8,17)
    for s in (-1,1):box('glass',x+s*5,1.5,z,.3,3,16)
for i in range(9):
    for j in range(14):
        x,z=xy(942+11*j,738+21*i)
        if i<2 and j<5:continue
        d.line([px((x-1.5,z-2.6)),px((x-1.5,z+2.6))],'#d8d2bb',1)
        if rng.random()<.66:
            box(rng.choice(['iron','roof','bronze']),x,.53,z,2,1.03,4.63)
            box('glass',x,1.26,z,1.91,.56,2.59)
trees=[]
for u,v,U,V,n in [(446,634,451,835,14),(466,866,556,905,10),(489,789,545,851,8),(779,756,742,831,8),(779,809,751,914,10),(808,538,863,589,6),(892,623,927,660,5),(480,965,515,1261,24),(553,953,531,1108,12),(763,974,734,1134,14),(807,966,756,1220,19),(912,719,854,965,20),(304,581,371,849,20),(344,721,404,982,22),(393,901,436,1238,20),(1140,938,986,984,16),(941,998,926,1221,14),(56,537,351,513,20)]:
    for i in range(n):
        x,z=xy(u+(U-u)*i/n+rng.uniform(-5,5),v+(V-v)*i/n+rng.uniform(-6,6))
        trees.append([round(x,2),round(z,2),round(rng.uniform(1.12,1.78),2)])
        if i%4==0:light(x+2.5,z+1.6)
for x,z in [xy(u,v) for u,v in [(503,777),(534,845),(554,903),(748,893),(778,823),(799,769),(790,676),(463,597),(431,541),(771,549)]]:light(x,z,9)
palette=dict(park='334c38',arena='9a2928',red='ff3523',skyline='25394a',iron='373e45',glass='273848',bronze='92755c',gold='ffd393',shop='ffc985',stone='c8bcaa',steel='98a3ab',plinth='75767a',office='243548',residence='746456',ice='85dcff',roof='afb7bc',louver='b9aa90')
# Only our drawn plan ships. Separate tower and fixture batches retain local impact coordinates.
from plaza_details import details
palette.update(smoke='3d6173',display='e0bb87',canopy='303f33',amber='ffb46c',entry='8d775a',granite='61574e',copper='73523d',warm='ffba65',blue='64caff',brass='c9a15b',retail='645646',basin='2b414a',shell='beb6a8',sail='435f92',zinc='626972')
surface=details(items,trees,glow,box,far,ax,az,theta)
layout=dict(surface=surface,centre=[-16,-57],turn=theta,extent=[-256,-132,512,512],trees=trees,parts=items,colors=palette,deck=[xy(*p) for p in deck],atrium=[ax,az])
(here/'waterfront.json').write_text(json.dumps(layout,separators=(',',':')),'utf8')
# Surveyed plaque and curved cut-stone joints. Keep wear independent of the source photograph.
joint=Image.new('L',base.size)
jd=ImageDraw.Draw(joint)
for v in range(498,930,3):
    for u in range(424,809,6):
        x,y=uv(u+(3 if v%2 else 0),v)
        if (base.getpixel((x,y))[:3] not in ((189,180,166),(147,143,133),(181,173,157))):continue
        jd.line([(x,y+12),(x,y),(x+26,y)],fill=33,width=1)
shade=Image.new('RGBA',base.size,'#504a40')
base.paste(shade,(0,0),joint)
# Joint shading and contact under each individual tree.
contact=Image.new('L',base.size)
ink=ImageDraw.Draw(contact)
for tx,tz,sz,_ in trees:
    i,j=px((tx,tz))
    r=round(sz*14)
    ink.ellipse((i-r,j-r,i+r,j+r),fill=131)
for j in range(1450,3700,13):ink.line([(1710,j),(2340,j)],fill=31,width=1)
base.paste(Image.new('RGBA',base.size,'#1a211e'),(0,0),contact.filter(ImageFilter.GaussianBlur(6)))
oval(ax,az,34,24,theta,(0,0,0,0))
# Worn paving panels in the straight approach. Surface falloff belongs to the lamps.
for j in range(122):
    v=121+j*.578
    half=30+(v-121)*.31
    if v>163:break
    for k in range(-23,23):
        x=k*1.43+(j%2)*.715
        if abs(x)>half:continue
        c=round(161+7*sin(41*j+17*k))
        d.rectangle([px((x,v)),px((x+1.33,v+.49))],(c+6,c+1,c-8,255))
oval(ax,az,34,24,theta,(0,0,0,0))
base.save(here/'apron-map.png')
lights.resize((1024,1024)).filter(ImageFilter.GaussianBlur(6)).save(here/'apron-glow.png')
print(len(items),len(trees))