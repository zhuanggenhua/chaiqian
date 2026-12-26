"""Survey details shared by the interactive scene and the editable Blender study."""
from math import sin,cos,hypot,atan2,pi,exp
from random import Random

def details(parts,trees,glow,box,far,ax,az,theta):
    # The central, excavatable patch stays on a single datum. The roads
    # descend outside the fighting area. Store control rows in metres.
    X=[-256,-132,-112,-92,-74,94,108,123,256]
    Z=[-132,-119,-104,-80,-58,125,156,220,380]
    def level(x,z):
        return -5.1*min(1,max(0,(-z-80)/39,(-x-74)/38,(x-94)/29))
    heights=[[level(x,z) for x in X] for z in Z]
    def span(axis,p):
        i=next((i for i,t in enumerate(axis[1:]) if p<=t),len(axis)-2)
        return i,max(0,min(1,(p-axis[i])/(axis[i+1]-axis[i])))
    def datum(x,z):
        i,a=span(X,x)
        j,b=span(Z,z)
        lo=heights[j]
        hi=heights[j+1]
        return (lo[i]*(1-a-b)+lo[i+1]*a+hi[i]*b if a+b<=1 else
                hi[i+1]*(a+b-1)+lo[i+1]*(1-b)+hi[i]*(1-a))
    for row in parts:
        k,x,y,z,w,h,d,a,g=row
        if -256<=x<=256 and -151<=z<=380 and not (abs(x)<72 and z>135):
            row[2]=round(y+datum(x,z),3)
            if k=='office' or k=='residence':
                row[2]-=2.7
                row[5]+=5.4
            if g=='canopy2' and k=='glass':
                row[2]-=.35
                row[5]+=.7
        if k=='park' or k=='skyline':
            row[2]-=5.1
            row[5]+=10.2
    def beam(k,p,q,h,d,g=''):
        x,y,z=p
        dx,dy,dz=[j-i for i,j in zip(p,q)]
        run=hypot(dx,dz)
        box(k,x+dx*.5,y+dy*.5,z+dz*.5,hypot(run,dy)+.013,h,d,atan2(dz,dx),g)
        parts[-1].append(round(atan2(dy,run),6))
    # Entry drum rib sections use inclined glass and metal, no stepped roofs.
    for i,(u,v,w,t) in enumerate([(606,831,22,11),(758,713,23,11),(437,723,20,9)]):
        x,z=(u-632)*.54925,(v-710)*.54925
        g='canopy'+str(i)
        y=datum(x,z)
        def arch(u,j,dy=0):
            a=pi*j/20
            return x+u,y+3.19+2.46*sin(a)+dy,z+t*.5*cos(a)
        for j in range(20):
            beam('zinc',arch(0,j),arch(0,j+1),.138,w+.24,g)
            for k in range(9):
                u=w*(k/8-.5)
                beam('steel',arch(u,j,.093),arch(u,j+1,.093),.104,.113,g)
        for side in [-1,1]:
            for k in range(4):
                box('entry',x+side*(w/2+.12),y+1.26,z+(k-1.5)*1.05,.14,2.52,1.005,0,g)
            for j in range(20):
                u=side*(w*.5+.154)
                beam('warm',arch(u,j),arch(u,j+1),.066,.07,g)
            for j in range(10):
                u=x+(j-4.5)*w/10
                box('iron',u,y+1.53,z+side*(t*.5+.117),w/10-.12,.095,.12,0,g)
    # Curved entries, spill light and turnstile line. Reference 12.
    for j in range(2):
        a,b=(34.3,25.58) if not j else (32.22,24.06)
        def rim(i,y):
            t=i*pi/64
            return a*cos(t)*cos(theta)-b*sin(t)*sin(theta),y,a*cos(t)*sin(theta)+b*sin(t)*cos(theta)
        for i in range(128):
            if j==0:
                beam('steel',rim(i,4.96),rim(i+1,4.96),.235,.43,'base')
                beam('blue',rim(i,4.75),rim(i+1,4.75),.066,.34,'base')
                beam('steel',rim(i,.26),rim(i+1,.26),.47,.4,'base')
            elif i%6!=0:
                beam('entry',rim(i,2.48),rim(i+1,2.48),3.95,.13,'base')
    # Two-storey oval atrium and the continuous wing over the stair.
    def ellipse(t,a,b,h):
        return ax+a*cos(t)*cos(theta)-b*sin(t)*sin(theta),h,az+a*cos(t)*sin(theta)+b*sin(t)*cos(theta)
    def arc(k,a,b,h,depth,width,start=0,end=2*pi,n=128):
        last=ellipse(start,a,b,h)
        for i in range(1,n+1):
            pt=ellipse(start+(end-start)*i/n,a,b,h)
            beam(k,last,pt,depth,width)
            last=pt
    for j in range(2):
        a,b=34.35-6.5*j,24.35-6.5*j
        H=-5.1*j
        if j==0:
            # Only the outer strip passes behind the stairs. Leave the inner edge open.
            arc('granite',a+2.62,b+2.62,H-5.27,.34,5.45)
            arc('granite',a-3.34,b-3.34,H-5.27,.34,6.96,5.061,2*pi+4.47)
            arc('granite',a-1.09,b-1.09,H-5.27,.34,2.41,4.47,5.061,19)
            arc('steel',a-6.57,b-6.57,H-5.27,.38,.27,5.061,2*pi+4.47)
            arc('stone',a+.53,b+.53,-5.1,10.26,.59)
            arc('bronze',a+.13,b+.13,-7.6,5.13,.29,4.38,5.24,21)
            arc('warm',a-.75,b-.75,-5.62,.085,.16,4.38,5.24,21)
            arc('granite',a-.28,b-.28,-.19,.39,1.11,2.20,2*pi+1.52)
        else:
            arc('granite',a,b,H-5.27,.34,14.1)
        arc('bronze',a,b,H-.3,.62,1.05)
        arc('warm',a-.52,b-.52,H-.642,.095,.115)
        if not j:arc('warm',a-6.72,b-6.72,H-5.21,.067,.11,5.061,2*pi+4.47)
        for i in range(104):
            if j and 74<=i<=84:continue
            t=i*pi/52
            p=ellipse(t,a,b,H-2.79)
            q=ellipse(t+pi/52,a,b,H-2.79)
            beam(['retail','entry','glass','display','entry','glass','retail','entry','display','glass','retail'][(i+2*j)%11],p,q,4.64,.19)
            box('bronze',p[0],p[1],p[2],.156,4.76,.157)
            for dy,mat in ((-1.68,'iron'),(-4.91,'bronze')):
                beam(mat,ellipse(t,a-.12,b-.12,H+dy),ellipse(t+pi/52,a-.12,b-.12,H+dy),.14,.215)
            if i%2:
                beam('brass',ellipse(t,a-.25,b-.25,H-4.47),ellipse(t+.057,a-.25,b-.25,H-4.47),.56,.45)
            if i%3==0:
                beam('louver',ellipse(t,a-.34,b-.34,H-1.07),ellipse(t+pi/52,a-.34,b-.34,H-1.07),.49,.57)
            if i%4==0:
                beam('warm',ellipse(t,a-.5,b-.5,H-1.4),ellipse(t+.057,a-.5,b-.5,H-1.4),.126,.26)
            panel=['smoke','glass','entry','retail','display','glass'][(i//3+2*j)%6]
            # Deep reveals, transoms and shelf lighting on each side of a shop bay.
            def reveal(k,r,y,d,w,start,end):
                beam(k,ellipse(t+start,a-r,b-r,H-y),ellipse(t+end,a-r,b-r,H-y),d,w)
            reveal(panel,.23,1.1,.87,.17,0,.061)
            reveal('iron',.21,3.36,3.29,.11,.029,.031)
            reveal('bronze',.28,3.15,.072,.12,0,.061)
            if (i//3+j)%3:
                reveal('display',.18,3.69,.74,.13,.005,.022)
                reveal('warm',.34,2.02,.062,.09,.002,.058)
                reveal('steel',.34,4.12,.085,.26,0,.061)
            if i%6==0:
                reveal('iron',.31,3.36,3.44,.52,-.002,.002)
        if j==0:
            for r in (0,1.08):
                arc('bronze',a-6.37,b-6.37,H-5.04+r,.078,.085,5.061,2*pi+4.47)
            for i in range(112):
                if 4.47<i*pi/56<5.061:continue
                x,y,z=ellipse(i*pi/56,a-6.37,b-6.37,-4.53)
                box('steel',x,y,z,.048,1.08,.048)
    box('granite',ax,-10.54,az,52,.68,39,theta)
    for i in range(6):arc('brass',7+2.3*i,4+1.65*i,-10.18,.027,.105)
    # Canopy slopes into the rim and lifts clear of the western stairs.
    def wing(t,j):
        rise=max(0,sin((t-.37)/5.21*pi))**1.62
        return ellipse(t,36.4-7.1*j,26.4-7.1*j,.1+rise*(4.92-.32*j))
    for i in range(126):
        t=.37+5.21*i/126
        u=.37+5.21*(i+1)/126
        beam('copper',wing(t,.5),wing(u,.5),.34,7.48)
        for j in (-.023,1.023):
            p,q=wing(t,j),wing(u,j)
            p=(p[0],p[1]+.193,p[2])
            q=(q[0],q[1]+.193,q[2])
            beam('warm',p,q,.105,.157)
        if i%3==0:beam('brass',wing(t,.01),wing(t,.99),.36,.067)
        for j in (0,1):
            beam('warm',wing(t,j),wing(u,j),.095,.147)
        if 19<i<102 and i%8==0 and not 1.45<t<2.28:
            for s in [-1,1]:
                beam('stone',ellipse(t,33.53,23.53,-5.1),wing(t+.058*s,.64),.24,.24)
    # Ground-level guardrail and continuous lit fascia around the court.
    arc('brass',34.87,24.87,1.07,.103,.11,2.27,2*pi+2.09)
    arc('warm',34.87,24.87,.85,.05,.05,2.27,2*pi+2.09)
    for i in range(156):
        a=i*pi/78
        if 2.09<a<2.27:continue
        box('steel',*ellipse(a,34.87,24.87,.53),.062,1.06,.062)
    for j in range(2):
        for i in range(33):
            a=1.54+j*2.96+i*.017
            y=-5.1*(j+1)+(i+1)*5.1/33
            r,s=32-j*6.5,22-j*6.5
            if i==32:
                end=a+.017
                if not j:
                    # Turn the upper landing into the plaza, clear of the inner railing.
                    for k in range(8):
                        p=end+k*.021
                        beam('granite',ellipse(p,33,23,-.19),ellipse(p+.021,33,23,-.19),.38,7.33)
                        beam('bronze',ellipse(p,29.51,19.51,1),ellipse(p+.021,29.51,19.51,1),.074,.081)
                        box('steel',*ellipse(p,29.51,19.51,.5),.071,1.02,.08)
                else:
                    beam('granite',ellipse(end,r,s,y-.17),ellipse(end+.12,27,17,y-.17),.34,5.6)
            for edge in (-2.53,2.53):
                beam('warm',ellipse(a,r+edge,s+edge,y+1),ellipse(a+.017,r+edge,s+edge,y+1.155),.074,.086)
                if i%2==0:
                    x,_,z=ellipse(a,r+edge,s+edge,y)
                    box('bronze',x,y+.48,z,.071,1.07,.08)
            beam('granite',ellipse(a,r,s,y-.167),ellipse(a+.017,r,s,y-.167),.334,5.21)
            beam('warm',ellipse(a,r-2.48,s-2.48,y-.045),ellipse(a,r+2.48,s+2.48,y-.045),.064,.055)
    # Plinth and vertical fins underneath the luminous sculpture.
    for k in range(3):
        arc('brass',5.6-k*.45,4.7-k*.45,-10.11+.14*k,.18,.53,n=64)
    for i in range(3):
        for j in range(52):
            def ribbon(t):
                a=t*pi/26
                u=i*2*pi/3
                return (ax+4.2*cos(a)*cos(u)+2*sin(u),-6.88+3.17*sin(a),az+4.2*cos(a)*sin(u)-2*cos(u))
            beam('warm',ribbon(j),ribbon(j+1),.116,.144)
    # Reflecting basin and second light court visible from the reverse station.
    box('basin',-.9,.044,269.1,34,.082,48)
    for side in (-1,1):
        for k in range(32):
            def edge(j,h):return -.9+side*(17.15+4.9*(j/32)**2),h,245.1+1.52*j
            beam('granite',edge(k,.56),edge(k+1,.56),1.26,2.25)
            beam('warm',edge(k,1.18),edge(k+1,1.18),.095,2.32)
    ax,az=-1.1,334
    for j in range(7):
        arc('granite',37-j*1.16,28-j*.94,.39+j*.61,.72,2.34,3.25,6.16,60)
        arc('warm',38-j*1.16,29-j*.94,.58+j*.61,.08,.25,3.25,6.16,60)
    # West lobby, lattice and wave roof (ground-view 05).
    def canopy(i,side,drop=0):
        z=135+i*1.99
        return -72+side*7,4.79+5.21*exp(-((z-199)/18.8)**2)-drop,z
    box('granite',-72,-.54,196.69,14.5,1.10,123.6)
    for j in range(62):
        z=135+(j+.5)*1.99
        beam('zinc',canopy(j,0),canopy(j+1,0),.31,14.41)
        for side in (-1,1):
            beam('steel',canopy(j,side,.18),canopy(j+1,side,.18),.43,.39)
            beam('warm',canopy(j,1.033*side,.15),canopy(j+1,1.033*side,.15),.092,.12)
        beam('steel',canopy(j,-1,.46),canopy(j,1,.46),.183,.195)
        beam('warm',canopy(j,-1,.56),canopy(j,1,.56),.056,.07)
        for k in range(4):
            u=k*.5-1
            beam('steel',canopy(j,u,.38),canopy(j+1,u+.5,.38),.106,.13)
            if j%2:beam('steel',canopy(j,u+.5,.38),canopy(j+1,u,.38),.106,.13)
        # Back wall, recessed shop displays and a lowered soffit.
        box('iron',-65.9,2.05,z,.21,4.13,2.01)
        box('bronze',-68.8,3.94,z,6.2,.32,2.01)
        box('warm',-71.91,3.95,z,.08,.073,2.01)
        box('steel',-71.54,1.9,z-.995,.19,3.81,.14)
        door=abs(j-32)<3
        front=-66.5 if door else -71.21
        box(['display','smoke','retail','glass','entry'][j%5] if not door else 'entry',front,1.89,z,.19,3.78,1.99)
        for height in (.12,2.97,3.67):
            box('iron',front-.15,height,z,.16,.139,2)
        if door:
            box('warm',-68.83,3.7,z-.9,5.77,.07,.086)
        if j in (30,35):
            for k in range(4):
                box('warm',-71.63+1.35*k,1.9,z+(1 if j==35 else -1),.14,3.8,.11)
        if j%4==0:
            x,y,v=canopy(j,.67,.56)
            box('steel',x,(y+3.88)/2,v,.35,y-3.88,.35)
            for side in (-1,1):
                beam('steel',(x,4,v),canopy(j+side,-.27,.57),.19,.23)
    # Haixinsha grandstand, open truss, rear shells and multiple screen pairs.
    for i in range(36):
        t=(i-17.5)/18
        x,z=far(429+4*t*t,565+1.97*(i-17.5))
        for j in range(3):
            box('arena',x+12-j*9,6+j*9,z,24,10,4.37)
            box('warm',x+24-j*9,10+j*9,z,.52,.63,4.41)
        for j in range(5):
            def rib(k):return x-28+12*k,40-6*(1-t*t)+.53*(k-2)**2,z
            beam('shell',rib(j),rib(j+1),.9,4.5)
            if i%3==0:beam('warm',rib(j),rib(j+1),1.36,.36)
        beam('steel',(x-20,2,z),rib(1),.89,.31)
        if i in (0,1,34,35):
            for j in range(12):
                box('shell',x-22+j*3.63,14-j*.89,z,3.76,28-1.78*j,4.6)
        if i%4==0:box('steel',x-18,24,z,.38,46,.4)
    for i in range(4):
        x,z=far(492+22*i,567)
        for side in (-1,1):
            box('iron',x,28,z+side*23,.87,54,2)
            for j in range(8):
                box('sail',x,12+j*5,z+side*23,3.1,4.8,34-j*1.16)
    # Southern avenue, roof groups and park edges digitised on the wider image.
    for u,v,U,V in [(180,130,377,215),(377,215,579,251),(579,251,981,280),(116,558,936,547),(491,207,513,90),(576,251,590,116)]:
        A,B=far(u,v+784),far(U,V+784)
        beam('iron',(A[0],-.15,A[1]),(B[0],-.15,B[1]),.34,24)
        beam('warm',(A[0],.044,A[1]),(B[0],.044,B[1]),.09,.35)
    for u,v,w,d,h,n,ang in [(469,136,17,20,61,4,-.13),(476,177,12,12,38,5,-.21),(458,192,19,9,21,2,.12),(368,179,14,14,28,4,-.2),(366,147,11,11,42,6,-.18),(626,176,15,12,48,3,.25),(654,225,14,10,31,3,.33),(725,203,13,12,69,4,.34),(766,155,12,10,63,3,-.21),(610,305,38,39,40,1,0),(459,390,29,15,47,3,.14),(678,421,21,29,81,3,.12),(795,468,23,22,51,4,.02),(529,496,31,16,49,3,0),(614,581,14,20,87,7,.06),(510,647,19,18,94,6,.1)]:
        random=Random(u+v*127)
        for j in range(n):
            x,z=far(u-j*(w+3)*cos(ang),784+v-j*(w+3)*sin(ang))
            H=h*random.uniform(.79,1.14)
            box('skyline',x,H/2-5,z,w*2.15,H+10,d*2.15,ang)
            box('plinth',x,H+1.24,z,w*1.65,2.51,d*1.81,ang)
            box('steel',x,H+3.04,z,w*.62,2.65,d*.67,ang)
    # Mid-ground balustrades and layered planting beds on both sides of the north court.
    for side in (-1,1):
        for k in range(5):
            x,z=side*(56+2*k),121+24*k
            for j in range(9):
                tx=x+side*(j%3)*3.5
                tz=z+j*2.65
                trees.append([tx,tz,1.46+.32*sin(j+z)])
                if j%3==0:
                    box('warm',tx-3*side,1.66,tz,.13,3.28,.13)
                    glow(tx-3*side,tz,4.7)
    # Planted river walk and low-scale foreground of the surrounding streets.
    garden=Random(703)
    for u,v,U,V in [(416,606,630,604),(639,601,761,589),(395,593,417,605),(208,462,784,470),(190,611,261,617)]:
        for j in range(int(hypot(U-u,V-v)/3)):
            t=3*j/hypot(U-u,V-v)
            x,z=far(u+t*(U-u),v+t*(V-v))
            box('canopy',x,4,z-5,7+garden.random()*6,7+garden.random()*6,9,garden.random())
            box('amber',x,1.63,z+1.5,3,.4,.7)
    for u,v,U,V in [(390,212,505,226),(601,235,773,255),(453,248,587,269),(585,175,592,226),(702,245,930,251),(253,205,375,242),(182,150,345,207)]:
        for j in range(int(hypot(U-u,V-v)/3)):
            t=3*j/hypot(U-u,V-v)
            x,z=far(u+t*(U-u),784+v+t*(V-v))
            box('canopy',x,2,z-4,8+garden.random()*7,7+garden.random()*8,10,garden.random())
    # West service terraces abut the slope. Retaining walls land at the building datum.
    for u,v,w,d in [(432,646,16,11),(417,781,26,21)]:
        x,z=(u-632)*.54925,(v-710)*.54925
        box('plinth',x,-4.47,z,w+4,2.05,d+3)
    for j in range(2):
        for i in range(12):
            u=178+30*j+i*13
            x,z=far(u,852+j*27)
            box('skyline',x,22+i%3*3,z,19.4,55+(i%3)*6,27.6,-.17)
    trees[:]=[t for t in trees if not (-83<t[0]<-61 and 131<t[1]<262)]
    # Keep the buried western edge of the lobby within its retaining plinth.
    for t in trees:t.append(round(datum(*t[:2]),3))
    return dict(x=X,z=Z,y=heights)