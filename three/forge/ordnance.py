from forging import *

def carriage(b,s):
 b.box(K,(0,-.55,.24),(.682,1.124,1.021),(-.23,0,0),.174,.021)
 b.pin(T,(0,-.161,.063),X,.426,1.106,16)
 for q in sides:
  b.box(D,(.41*q,-.347,.24),(.164,1.053,1.17),(-.292,0,0),.177,.017)
  b.pin(G,(.491*q,-.012,.03),X,.335,.174,12)
  b.pin(K,(.583*q,-.012,.03),X,.258,.037,12)

def cannon(b):
 # Counter-recoiling upper slide and split heat shrouds.
 b.box(D,(0,0,.127),(.82,.811,3.12),cut=.204,b=.038)
 b.lathe(K,ZERO,[(-4.974,.236),(-4.799,.292),(-1.44,.341),(-1.072,.419),(.696,.419)],Z,16)
 b.lathe(G,ZERO,[(-5.348,.285),(-5.273,.308),(-4.71,.31),(-4.492,.24)],Z,16)
 b.pin(R,(0,0,-5.357),Z,.216,.048,16)
 b.pin(T,(0,0,-4.571),Z,.287,.16,16)
 b.lathe(T,ZERO,[(-2.975,.322),(-2.871,.336),(-1.21,.355)],Z,16)
 b.box(A,(0,.284,-1.207),(.88,.451,2.85),(.021,0,0),.168,.031,.847)
 b.box(B,(0,.224,1.121),(.916,.531,1.393),(-.07,0,0),.191,.029,.82)
 b.box(F,(0,.318,.262),(.929,.391,.402),cut=.155)
 for s in sides:
  b.rod(T,(.374*s,.093,-3.135),(.374*s,.093,-.109),.068)
  b.box(G,(.381*s,-.014,-1.156),(.229,.411,2.438),cut=.15)
  b.box(D,(.379*s,-.026,.836),(.272,.522,1.273),cut=.169)
 b.vent((0,.015,1.771),.657,.592,5,glow=H)
 if b.d:
  from finish import artillery
  artillery(b)

def rack(b):
 # Back-mounted sealed six-cell ready box.
 b.box(K,(0,0,.29),(1.165,1.184,2.687),cut=.151,b=.031)
 b.box(A,(0,.049,.484),(1.263,1.232,1.878),cut=.17,b=.032)
 b.box(G,(0,.057,-.686),(1.298,1.302,.617),cut=.16,b=.026)
 b.box(D,(0,.071,-1.074),(1.193,1.21,.278),cut=.133,b=.023)
 for i in range(2):
  for j in range(3):
   x=(i-.5)*.471;y=(1-j)*.366+.062
   b.pin(T,(x,y,-1.239),Z,.178,.157,10)
   b.pin(R,(x,y,-1.325),Z,.143,.12,10)
   b.rod(F,(x,y,-1.334),(x,y,-1.498),.116,10,.039)
 b.box(D,(0,.016,1.52),(1.081,1.084,.397),cut=.153)
 b.vent((0,.021,1.733),.806,.76,6)
 for s in sides:
  b.box(F,(.514*s,.623,.433),(.163,.148,1.274),cut=.131)
 if b.d:
  from finish import launchbox
  launchbox(b)

def rifle(b):
 # Wrist and trigger are joint-local. The weapon extends behind the grip.
 with b.work((.29,-1.39,-.156)):
  b.box(K,(0,.079,-.076),(.542,.448,1.564),cut=.158)
  b.box(G,(0,.231,-1.078),(.618,.558,2.341),cut=.153)
  b.prism(D,(.168,.006,-1.362),[(-1.15,-.25),(-1.01,-.472),(-.542,-.521),(.399,-.26),(.545,-.275),(.681,-.423),(1.003,-.336),(1.143,.26),(.827,.369),(-.986,.377)],.482,(0,pi/2,0),.023)
  b.box(A,(0,.448,-.938),(.683,.274,1.821),cut=.211,b=.023)
  b.box(B,(0,.343,-2.193),(.707,.43,.671),(.09,0,0),.17,.025)
  b.box(D,(0,.151,.592),(.479,.712,1.214),cut=.146)
  b.lathe(K,(0,.17,0),[(-3.825,.179),(-3.486,.229),(-2.22,.257)],Z,14)
  b.pin(T,(0,.17,-3.486),Z,.272,.141,14)
  b.pin(R,(0,.17,-3.825),Z,.201,.103,16)
  b.pin(L,(0,.17,-3.888),Z,.134,.049,14)
  for s in sides:
   b.box(G,(.276*s,.191,-2.776),(.171,.344,1.262),cut=.134)
   b.box(L,(.369*s,.224,-2.88),(.039,.043,.837),cut=0,b=0)
  if b.d:
   from finish import emitter
   emitter(b)

def drillcase(b):
 b.rod(K,(0,-1.392,-.131),(-.235,-1.629,-.592),.361,12)
 b.lathe(G,(-.252,-1.642,-.411),[(-.701,.319),(-.614,.495),(-.267,.531),(.221,.38)],Z,14)
 b.pin(F,(-.252,-1.642,-.811),Z,.553,.192,16)
 b.pin(K,(-.252,-1.642,-1.043),Z,.439,.222,16)
 for i in range(5):
  with b.work((-.252,-1.642,-.613),(0,0,i*2*pi/5)):
   b.box(A,(0,.484,.055),(.36,.199,.664),(.279,0,0),.147,.019,.75)

def station(detail=True):
 from frame import thorax,head,hip,arm,forearm,thigh,shin,boot
 # In the workshop pose, solve the same two-link chain used at runtime.
 parts=[]
 def batch(name,pose,method,*args):
  b=Part(name,pose,detail);method(b,*args);parts.append(b)
 base=frame(ZERO)
 batch('Body',base,thorax);batch('Skull',base,head);batch('Basin',base,hip)
 bend=math.acos((3.94**2-2.07**2-2.05**2)/(2*2.07*2.05))
 incline=math.atan2(2.05*sin(bend),2.07+2.05*cos(bend))
 for s in sides:
  side='L' if s<0 else 'R'
  a=frame((1.696*s,6.452,0),(-.161,0,s*.095))
  wrist=a@frame((.16*s,-1.43,.115),(.237,0,0))
  leg=frame((s*.88,4.43,0),(incline,0,0))
  knee=leg@frame((0,-2.07,0),(-bend,0,0))
  foot=frame((s*.88,.49,0),(0,-s*.153,0))
  batch('Upper'+side,a,arm,s)
  batch('Fore'+side,wrist,forearm,s)
  batch('Femur'+side,leg,thigh,s)
  batch('Calf'+side,knee,shin,s)
  batch('Foot'+side,foot,boot,s)
  carrier=frame((s*1.17,7.451,.57))
  batch('Mount'+side,carrier,carriage,s)
  if s>0:
   batch('Gun',carrier@frame(ZERO,(.178,0,0)),cannon)
   batch('Rifle',wrist,rifle)
  else:
   batch('Cells',carrier@frame(ZERO,(.391,0,0)),rack)
   batch('Coupling',wrist,drillcase)
 return parts
