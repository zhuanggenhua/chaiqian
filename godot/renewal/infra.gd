extends RefCounted
## Completed sites 04, 05, 07 and 08. See docs/InfraReferences.md.
## Facades, signs and vehicle fronts face local +Z. Dimensions are in metres.
const IVORY := "e5e2d4"
const INK := "25313a"
const GLASS := "405d69"
const LIGHT := "f7f3da"
const ZINC := "a7b2b3"
const CEMENT := "b3b3a8"
const KERB := "d0cfc7"
const TAR := "474e53"
const YELLOW := "f7bd2e"
const RED := "b53b30"
const GREEN := "25775c"
const SKY := "1985ae"
const BLUE := "175080"
const OAK := "a36b46"
const TIRE := "26292e"
const STEEL := "5e7076"
const HALF_PI := PI*.5
var _kit
var _origin := Vector3.ZERO
var _yaw := 0.
var _pitch := 0.

func build(k,stage: int) -> void:
	_kit = k
	_at()
	match stage:
		3: _lane()
		4: _viaduct()
		6: _depot()
		7: _court()
	_kit = null

func _at(x:=0.,y:=0.,z:=0.,yaw:=0.,pitch:=0.) -> void:
	_origin = Vector3(x,y,z)
	_yaw = yaw
	_pitch = pitch

func _p(x: float,y: float,z: float) -> Vector3:
	return _origin+Vector3(x,y,z).rotated(Vector3.RIGHT,_pitch).rotated(Vector3.UP,_yaw)

func _b(x: float,y: float,z: float,w: float,h: float,d: float,c: String,m:="paint",a:=0.) -> void:
	_kit.box(_p(x,y,z),Vector3(w,h,d),c,m,Vector3(_pitch,_yaw+a,0))

func _post(x: float,z: float,bottom: float,top: float,r: float,c: String,m:="steel") -> void:
	_kit.tube(_p(x,bottom,z),_p(x,top,z),r,c,m)

func _bar(x: float,y: float,z: float,w: float,r: float,c: String) -> void:
	_kit.tube(_p(x-w*.5,y,z),_p(x+w*.5,y,z),r,c)

func _label(words: String,x: float,y: float,z: float,h: float,c:=LIGHT) -> void:
	_kit.sign(words,_p(x,y,z),h,c,_yaw)

func _shrub(x: float,y: float,z: float,r: float,index: int) -> void:
	var palette := ["577538","627e42","8c993d","3a6339","58733c","9e5e3e"]
	_kit.ball(_p(x,y+.48*r,z),Vector3(r,r*.78,r*.94),palette[posmod(index,6)],"foliage")

func _light(x: float,z: float,h: float) -> void:
	_post(x,z,0.,.45,.15,STEEL)
	_post(x,z,.45,h,.058,ZINC)
	_kit.tube(_p(x,h-.15,z),_p(x-.65,h+.28,z),.046,ZINC)
	_b(x-.8,h+.31,z,.69,.105,.26,STEEL,"steel")
	_b(x-.8,h+.247,z,.5,.04,.22,LIGHT,"light")

func _island(x: float,z: float,w: float,d: float) -> void:
	_b(x,.19,z,w,.38,d,KERB,"concrete")
	_b(x,.395,z,w-.25,.07,d-.25,"597146","foliage")
	var cols := maxi(1,floori(w/1.12))
	var rows := maxi(1,floori(d/1.12))
	for i in cols:
		for j in rows:
			var seed := i*7+j*5
			var radius := .46+.06*(seed%3)
			_shrub(x+w*((i+.5)/cols-.5),.34,z+d*((j+.5)/rows-.5),radius,seed)

func _bench(x: float,z: float) -> void:
	for s: int in [-1,1]:
		_b(x+s*.78,.27,z,.1,.53,.55,STEEL,"steel")
		_b(x+s*.78,.72,z-.24,.08,.58,.09,STEEL,"steel")
	for j in 5: _b(x,.55,z-.22+j*.11,2.06,.07,.096,OAK,"wood")
	for j in 3: _b(x,.65+j*.13,z-.25,2.06,.112,.065,OAK,"wood")

# Street frontage. Door and window groups are separate from the rendered
# shell, so a second house can run along the side of the same courtyard.
func _house(bays: int,floors: int,retail: bool,variant: int) -> void:
	var w := bays*3.6
	var h := 3.5+floors*2.88
	var wall: String = ["d0c5ae","d4ccbb","d8d4c2","c7c6af"][variant%4]
	_kit.phase(1)
	_b(0,.29,-2.66,w+.18,.58,5.52,STEEL,"concrete")
	_kit.phase(2)
	_b(0,1.94,-2.67,w,3.24,5.34,"af997e","brick")
	_b(0,3.46+floors*1.44,-2.67,w,h-3.46,5.34,wall,"concrete")
	for s: int in [-1,1]:
		_b(s*(w*.5-.16),h*.5,.028,.31,h,.105,CEMENT,"concrete")
		for back in [1.4,3.94]:
			for j in floors:
				_b(s*(w*.5+.025),5.+j*2.88,-back,.1,1.45,1.45,GLASS,"glass")
				_b(s*(w*.5+.078),5.+j*2.88,-back,.055,1.45,.067,ZINC,"steel")
				_b(s*(w*.5+.07),4.25+j*2.88,-back,.22,.12,1.6,IVORY,"concrete")
	_kit.phase(3)
	_b(0,h+.09,-2.55,w+.45,.18,5.92,KERB,"concrete")
	_b(0,h+.2,-2.63,w,.085,5.23,"797c79","concrete")
	_b(0,h+.34,.01,w,.39,.16,wall,"concrete")
	_b(0,3.5,.13,w+.15,.17,.54,IVORY,"concrete")
	for i in bays:
		var x := (i+.5)*3.6-w*.5
		if retail:
			_shop(x,i+variant*3)
		elif i==floori(bays*.5):
			_b(x,1.47,.12,2.42,2.91,.25,INK,"steel")
			for s: int in [-1,1]:
				_b(x+s*.52,1.52,.28,.93,2.47,.06,GLASS,"glass")
				_b(x+s*.11,1.37,.35,.056,.57,.1,ZINC,"steel")
				_b(x+s*1.34,1.48,.16,.29,2.98,.64,wall,"brick")
			_b(x,2.96,.56,3.14,.18,1.56,IVORY,"concrete")
			_b(x,.14,.69,3.12,.28,1.39,CEMENT,"concrete")
			_b(x,3.22,.12,1.08,.4,.07,BLUE)
			_label("%d 号"%(variant+3),x,3.22,.17,.26)
		else:
			_window(x,1.62,i+variant,false)
		for j in floors:
			_window(x,4.96+j*2.88,i*5+j+variant,true)
		if i%3==0:
			var pipe := x-1.54
			_post(pipe,.16,.32,h,.065,IVORY)
			for j in floors: _post(pipe,.16,4.+j*2.88,4.1+j*2.88,.086,STEEL)

func _window(x: float,y: float,seed: int,upper: bool) -> void:
	var tint: String = [GLASS,"33464b","546973","455056","566269"][seed%5]
	_b(x,y,.056,2.36,1.78,.13,IVORY,"concrete")
	_b(x,y,.126,2.2,1.59,.06,tint,"glass")
	_b(x,y+.41,.17,2.22,.046,.07,ZINC,"steel")
	_b(x,y-.92,.14,2.55,.103,.44,KERB,"concrete")
	for dx in [-.44,.44]: _b(x+dx,y,.17,.052,1.58,.05,ZINC,"steel")
	if seed%4==1:
		_b(x+.76,y-.18,.16,.61,1.14,.025,"ae9b86","tile")
	if seed%3==0 or not upper:
		_b(x,y-.86,.47,2.6,.13,.92,CEMENT,"concrete")
		_bar(x,y+.11,.86,2.51,.036,STEEL)
		for s: int in [-1,1]:
			_kit.tube(_p(x+1.23*s,y+.11,.86),_p(x+1.23*s,y+.11,.08),.036,STEEL)
		for j in 10: _post(x-1.23+j*.273,.86,y-.85,y+.11,.024,STEEL)
		if seed%2==0 and upper:
			_b(x,y+1.05,.46,2.68,.082,1.1,"426d7c","steel")
	elif seed%3==1:
		_b(x+.71,y-1.04,.37,.86,.54,.5,IVORY,"steel")
		_kit.tube(_p(x+.57,y-1.04,.615),_p(x+.57,y-1.04,.642),.206,STEEL)
		for j in 5: _b(x+.57,y-1.18+.069*j,.65,.34,.019,.017,ZINC,"steel")
		_kit.tube(_p(x+1.28,y-.84,.15),_p(x+1.03,y-.84,.42),.039,IVORY)
	elif upper:
		for s: int in [-1,1]:
			_kit.tube(_p(x+1.08*s,y+.57,.14),_p(x+1.08*s,y+.57,.98),.027,ZINC)
		_bar(x,y+.57,.95,2.32,.029,ZINC)
		for j in 2:
			var cloth: String = [IVORY,"999eaf","6c869d","c57961"][(seed+j)%4]
			_b(x-.52+j*.83,y+.16,.949,.64,.84,.025,cloth,"tile")

func _shop(x: float,i: int) -> void:
	var color: String = [RED,GREEN,"864629",BLUE,"ac5e32","266563"][i%6]
	var nameplate: String = ["榕安便利","春和药房","阿福汤粉","修配铺","鲜果铺","街角茶坊"][i%6]
	_b(x,1.47,.03,3.32,2.61,.16,INK,"steel")
	for j in 4:
		_b(x-1.2+j*.8,1.44,.125,.74,2.37,.069,GLASS,"glass")
		_b(x-1.2+j*.8,.74,.166,.74,.2,.031,color)
	_b(x,2.93,.24,3.5,.89,.49,color,"steel")
	_label(nameplate,x,2.95,.498,.5)
	for j in 8:
		var cloth := color if j%2==0 else IVORY
		_kit.quad(_p(x-1.72+j*.43,2.5,.14),_p(x-1.29+j*.43,2.5,.14),_p(x-1.29+j*.43,2.26,1.07),_p(x-1.72+j*.43,2.26,1.07),cloth)
		_b(x-1.505+j*.43,2.19,1.068,.43,.16,.047,cloth)
	if i%2==0:
		_b(x-.89,.55,.64,1.16,.76,.72,OAK,"wood")
		for j in 4:
			_b(x-1.3+j*.27,.96,.65,.22,.095,.6,"dbb376","wood")
			for n in 2: _kit.ball(_p(x-1.3+j*.27,1.06,.5+.24*n),Vector3(.13,.135,.125),YELLOW if j<2 else "789548","foliage")

func _lane() -> void:
	_kit.phase(0)
	# Continue the new lane to the permanent cross streets at z = ±25.
	# The background draw also covers y=0, so give the road a raised wearing course.
	_b(0,-.114,0,6.42,.32,50,TAR,"asphalt")
	for s: int in [-1,1]:
		_b(s*11.12,.065,-.5,15.82,.13,27,KERB,"tile")
		_b(s*3.21,.096,0,.21,.19,49.7,IVORY,"concrete")
		_b(s*2.96,.057,0,.12,.016,49.5,YELLOW)
		_b(s*2.56,.056,0,.51,.016,49.5,"548875")
		for j in 21: _b(s*2.28,.063,-23.2+j*2.32,.052,.019,1.1,IVORY)
		for j in 5:
			_b(s*3.53,.138,-10.+j*4.81,.32,.028,.69,STEEL,"steel")
			for n in 5: _b(s*3.53,.156,-10.25+j*4.81+n*.125,.24,.018,.04,INK)
	# A clear lane runs between the two retained shop rows. Keep the
	# prohibition grid flush with the surface, with no posts in the lane.
	_at(0,.046,0)
	for z in [-6.,6.8]:
		for s: int in [-1,1]:
			_b(0,.032,z+2.2*s,4.45,.025,.102,YELLOW)
			_b(s*2.18,.032,z,.105,.025,4.46,YELLOW)
			for j in range(-4,5):
				var l := (4.36-absf(j*.89))*sqrt(2.)
				_b(j*.445,.036+float(s)*.003,z+s*j*.445,l,.018,.075,YELLOW,"paint",s*PI*.25)
	for s: int in [-1,1]:
		_at(s*10.91,.13,-1.)
		_house(3,3,true,0 if s<0 else 1)
		_at(s*5.51,.13,-9.96,-HALF_PI*s)
		_house(2,3,true,1 if s<0 else 0)
	_at()
	_kit.phase(4)
	for s: int in [-1,1]:
		_island(s*9.3,2.28,5.12,1.25)
		_island(s*4.4,-4.9,1.46,4.75)
		_kit.tree(_p(s*10.56,.39,2.3),5.9)
		_kit.tree(_p(s*4.34,.39,-5.24),5.47)
		_kit.tree(_p(s*14.7,.13,7.43),6.6)
		_light(s*4.45,-.18,4.62)
		_bench(s*8.82,3.82)
		_post(s*3.85,5.2,.13,2.69,.052,ZINC)
		_b(s*3.85,2.34,5.2,1.56,.91,.106,IVORY,"steel")
		_b(s*3.85,2.34,5.26,1.49,.83,.04,BLUE)
		_label("消防车道",s*3.85,2.53,5.29,.301)
		_label("禁止占用",s*3.85,2.144,5.29,.3)
	# A low enamel address marker sits beside the open route.
	_b(-6.8,1.078,6.21,3.97,1.936,.55,"505c60","brick")
	_b(-6.8,2.099,6.21,4.12,.117,.71,IVORY,"concrete")
	_label("榕 安 里",-6.8,1.566,6.507,.66,LIGHT)
	_island(-6.78,6.91,4.8,.86)
	_post(4.82,5.,.13,.98,.153,RED)
	_post(4.82,5.,.95,1.11,.192,RED)
	_bar(4.82,.77,5.,.6,.092,RED)

func _courtyard_tree(x: float,z: float,height: float) -> void:
	_post(x,z,.04,.58,1.62,OAK,"wood")
	_post(x,z,.58,.64,1.67,"905e39","wood")
	_post(x,z,.64,.66,1.32,"596b37","foliage")
	for i in 40:
		var a := TAU*i/40.
		_b(x+1.622*sin(a),.334,z+1.622*cos(a),.222,.47,.036,"885533","wood",a)
	for i in 10:
		var a := TAU*i/10.
		_shrub(x+sin(a)*.99,.63,z+cos(a)*.99,.36,i)
	for i in 3:
		var a := TAU*i/3.
		_kit.tube(_p(x+.93*cos(a),.59,z+.93*sin(a)),_p(x,2.57,z),.053,OAK,"wood")
	_kit.tree(_p(x,.66,z),height)

func _play_area() -> void:
	_b(0,.072,0,15.9,.072,12.5,"5b9db4","rubber")
	for i in 3:
		var x := -4.4+i*4.78
		var z := -1.9+2.07*(i%2)
		_post(x,z,.108,.117,2.94,IVORY,"rubber")
		_post(x,z,.117,.123,2.84,"4489a8","rubber")
		_post(x,z,.123,.128,1.91,"77b8cc","rubber")
	# A small covered slide with a raised deck and a second flight of steps.
	_kit.phase(4)
	for x in [3.5,4.83]:
		for z in [-3.4,-2.2]: _post(x,z,.12,2.74,.067,IVORY)
	_b(4.17,1.43,-2.8,1.55,.19,1.48,SKY)
	_kit.ball(_p(4.17,2.91,-2.8),Vector3(1.24,.48,1.11),BLUE)
	_post(4.17,-2.8,3.27,3.55,.17,SKY)
	for i in 7:
		_b(4.17,.25+i*.19,-5.29+i*.224,1.03,.142,.249,IVORY)
	for x in [3.62,4.72]:
		_kit.tube(_p(x,.9,-5.51),_p(x,2.46,-3.4),.054,SKY)
		_kit.tube(_p(x,2.42,-3.4),_p(x,2.42,-2.2),.037,IVORY)
		for i in 6: _post(x,-3.38+i*.22,1.46,2.41,.021,IVORY)
	for i in 10:
		var a := float(i)/10.
		var b := a+.1
		var y1 := .9+.63*cos(a*PI)
		var y2 := .9+.63*cos(b*PI)
		var p := _p(4.17,y1,-2.13+3.16*a)
		var q := _p(4.17,y2,-2.13+3.16*b)
		_kit.beam(p,q,1.02,.102,IVORY,"paint")
		for s: int in [-1,1]:
			var rim := Vector3(.5*s,.1,0)
			_kit.beam(p+rim,q+rim,.122,.255,SKY,"paint")
	# Swing frame and seats are kept off the slide's run-out.
	for x in [-6.,-2.3]:
		for z in [-3.05,-.71]:
			_kit.tube(_p(x,.09,z),_p(x,2.65,-1.87),.071,IVORY)
	_bar(-4.15,2.65,-1.87,4.05,.091,SKY)
	for x in [-5.,-3.31]:
		for s: int in [-1,1]: _post(x+.29*s,-1.87,.59,2.63,.017,STEEL)
		_b(x,.595,-1.87,.72,.13,.4,YELLOW,"rubber")

func _court() -> void:
	_kit.phase(0)
	_b(0,-.088,0,39,.22,27,"c8bfae","tile")
	_b(0,.043,0,16.55,.037,13.05,IVORY,"tile")
	_at(0,0,-7.94)
	_house(6,3,false,2)
	for s: int in [-1,1]:
		_at(11.03*s,0,-.77,-s*HALF_PI)
		_house(4,3,false,3+s)
	_at()
	_kit.phase(1)
	_play_area()
	for s: int in [-1,1]:
		_island(8.65*s,1.27,1.29,8.)
		_island(8.65*s,-5.64,1.29,2.63)
		_kit.tree(_p(8.63*s,.4,-5.2),4.96)
		_kit.tree(_p(8.63*s,.4,1.1),5.53)
		_light(s*7.4,5.37,4.13)
		_bench(5.72*s,5.28)
	# Offset the canopies from the play equipment on the entrance sightline.
	_courtyard_tree(-6.05,2.68,5.08)
	_courtyard_tree(.95,3.94,5.05)
	_at(-7.52,0,7.44)
	_b(0,.86,0,3.68,1.71,.51,"705e52","brick")
	_b(0,1.74,0,3.87,.095,.61,IVORY,"concrete")
	_label("西巷小院",0,1.28,.268,.553)
	_island(.12,.7,4.29,.84)
	_at()

# The elevated alignment is a gently graded quadratic curve. Deck, box
# girder, railing, road paint and vehicle orientation use the same tangent.
func _deck(x: float,offset:=0.,rise:=0.) -> Vector3:
	var angle := atan(.027*x-.18)
	return Vector3(x-offset*sin(angle),7.44+.048*x+rise,.0135*x*x-.18*x-2.31+offset*cos(angle))

func _ribbon(a: float,b: float,d0: float,y0: float,d1: float,y1: float,col: String,mat: String) -> void:
	_kit.quad(_deck(a,d0,y0),_deck(b,d0,y0),_deck(b,d1,y1),_deck(a,d1,y1),col,mat)

func _wheels(width: float,z: float,r: float,thick: float) -> void:
	_bar(0,r,z,width,r*.29,INK)
	for s: int in [-1,1]:
		var x := s*width*.5
		_kit.tube(_p(x-s*thick,r,z),_p(x,r,z),r,TIRE,"rubber",18)
		_kit.tube(_p(x,r,z),_p(x+s*.055,r,z),r*.61,ZINC,"steel")
		_kit.tube(_p(x+s*.055,r,z),_p(x+s*.085,r,z),r*.34,STEEL)

func _sedan(c: String) -> void:
	for z in [-1.28,1.28]: _wheels(1.85,z,.344,.237)
	_b(0,.568,0,1.79,.45,4.26,c,"steel")
	_b(0,.806,0,1.75,.172,4.12,c,"steel")
	_b(0,1.127,-.153,1.57,.505,1.98,GLASS,"glass")
	_b(0,1.396,-.16,1.57,.126,1.93,c,"steel")
	for s: int in [-1,1]:
		_b(s*.79,1.126,-.15,.051,.5,.132,INK)
		_b(s*.88,1.039,.832,.242,.098,.128,c,"steel")
		_b(s*.626,.663,2.14,.39,.154,.063,LIGHT,"light")
		_b(s*.626,.664,-2.14,.41,.156,.064,RED)
		var z := -1.108 if s<0 else .795
		_kit.quad(_p(-.785,1.37,z),_p(.785,1.37,z),_p(.809,.884,z+s*.62),_p(-.809,.884,z+s*.62),GLASS,"glass")
		for side: int in [-1,1]:
			var edge := side*.786
			_kit.quad(_p(edge,.85,z),_p(edge,1.382,z),_p(edge,.85,z+.634*s),_p(edge,.848,z+.61*s),GLASS,"glass")
			_kit.beam(_p(edge,1.397,z),_p(edge,.885,z+.636*s),.08,.08,c)
	_b(0,.644,2.143,.77,.225,.055,INK)
	_b(0,.481,2.18,.416,.113,.04,BLUE)

func _viaduct() -> void:
	_kit.phase(0)
	_b(0,-.178,0,42,.4,29,"adb2a6","tile")
	_b(0,.024,0,9.16,.057,50,TAR,"asphalt")
	for s: int in [-1,1]:
		_b(.124*s,.067,0,.126,.018,48.5,YELLOW)
		_b(4.1*s,.067,0,.139,.018,48.5,LIGHT)
		_b(4.58*s,.141,0,.24,.24,49,KERB,"concrete")
		_b(7.59*s,.09,0,5.8,.18,27,CEMENT,"tile")
		_b(14.7*s,.06,0,8.42,.12,27,"697957","foliage")
	_kit.phase(1)
	for x in [-13.,11.8]:
		var base := _deck(x)
		_b(x,.45,base.z,3.6,.9,4.31,CEMENT,"concrete")
		_b(x,base.y*.5-1.,base.z,2.12,base.y-2.,2.44,"bcbcb0","concrete")
		for s: int in [-1,1]:
			_kit.beam(base+Vector3(0,-3.37,0),_deck(x,2.28*s,-1.61),1.7,.94,CEMENT,"concrete")
			_kit.beam(_deck(x,1.84*s,-1.6),_deck(x,1.84*s,-1.18),.85,.69,TIRE,"rubber")
		_kit.beam(_deck(x,-3.13,-1.913),_deck(x,3.13,-1.913),2.63,.72,CEMENT,"concrete")
	_kit.phase(2)
	for i in 24:
		var a := -24.+i*2.
		var b := a+2.
		_ribbon(a,b,-4.32,-.28,4.32,-.28,KERB,"concrete")
		_ribbon(a,b,-2.52,-1.21,2.52,-1.21,CEMENT,"concrete")
		for s: int in [-1,1]:
			_ribbon(a,b,s*2.52,-1.21,s*3.11,-.28,CEMENT,"concrete")
			_ribbon(a,b,s*4.32,-.28,s*4.32,0.,KERB,"concrete")
	_kit.phase(3)
	for i in 24:
		var a := -24.+i*2.
		var b := a+2.
		_ribbon(a,b,-4.32,0,4.32,0,TAR,"asphalt")
		if i%2==0: _ribbon(a,b,-.078,.021,.078,.021,LIGHT,"paint")
		for s: int in [-1,1]:
			_ribbon(a,b,s*3.63,.021,s*3.78,.021,LIGHT,"paint")
			_ribbon(a,b,s*3.94,0.,s*4.12,.62,KERB,"concrete")
			_ribbon(a,b,s*4.12,.62,s*4.32,.62,IVORY,"concrete")
			_ribbon(a,b,s*4.32,0.,s*4.32,.62,KERB,"concrete")
			_kit.tube(_deck(a,s*4.23,.65),_deck(b,s*4.23,.65),.096,GREEN)
			_kit.tube(_deck(a,s*4.23,.64),_deck(a,s*4.23,1.05),.042,ZINC)
			_kit.tube(_deck(a,s*4.23,1.03),_deck(b,s*4.23,1.03),.051,ZINC)
	_kit.phase(4)
	for s: int in [-1,1]:
		_island(s*5.61,3.49,1.67,14.3)
		_light(5.59*s,8.38,5.1)
		_light(5.59*s,-9.54,5.1)
		for j in 3:
			_kit.tree(_p(s*(11.9+j*2.5),.14,6.6+j*1.5),5.8+j*.58)
			_kit.tree(_p(s*(10.6+j*3.3),.14,-10.),6.7-j*.47)
		_post(s*4.59,3.74,.18,5.05,.118,YELLOW)
		for j in 10: _post(s*4.59,3.74,.49+j*.42,.7+j*.42,.12,INK)
	for j in 22:
		_b(-4.404+j*.42,4.97,3.74,.421,.296,.235,YELLOW if j%2==0 else INK,"steel")
	_b(0,5.06,3.81,1.24,.662,.26,RED)
	_b(0,5.06,3.952,1.139,.542,.04,IVORY)
	_label("4.5 m",0,5.06,3.98,.327,INK)
	var anchor := _deck(-4.1,4.24)
	for x in [0.,5.]:
		# Tie the bearing into the inside face of the curved parapet.
		var foot := _deck(-4.1+x,4.2,.44)
		var top := anchor+Vector3(x,2.2,0.)
		_kit.tube(foot,Vector3(foot.x,top.y,foot.z),.102,ZINC)
		_kit.tube(Vector3(foot.x,top.y,foot.z),top,.099,ZINC)
	_b(anchor.x+2.5,anchor.y+1.99,anchor.z,6.21,1.76,.169,IVORY,"steel")
	_b(anchor.x+2.5,anchor.y+1.99,anchor.z+.091,6.04,1.598,.055,"0a765b")
	_label("东港出口   ↗",anchor.x+2.5,anchor.y+2.2,anchor.z+.13,.742)
	_label("DONGGANG    /    EXIT",anchor.x+2.5,anchor.y+1.615,anchor.z+.13,.28)
	for x in [-15.,-5.,7.,18.]:
		var base := _deck(x,-4.24)
		_kit.tube(base,base+Vector3.UP*4.77,.066,ZINC)
		_kit.tube(base+Vector3.UP*4.62,base+Vector3(0,5.1,1.35),.052,ZINC)
		_kit.box(base+Vector3(0,5.083,1.55),Vector3(.268,.14,.84),IVORY,"steel")
	for i in 3:
		var x: float = [-11.4,1.2,11.5][i]
		var base := _deck(x,-1.84 if i==1 else 1.82,.003)
		_at(base.x,base.y,base.z,HALF_PI-atan(.027*x-.18),-atan(.048))
		_sedan([IVORY,RED,"a9bac2"][i])
	_at(-2.12,.066,7.57)
	_sedan("c4cbd1")
	_at(2.,.066,-5.4,PI)
	_sedan("346485")
	_at()

func _depot() -> void:
	_kit.phase(0)
	_at(0,.043,0)
	_b(0,-.22,0,40,.44,28,"979993","concrete")
	for i in range(-4,5):
		_b(i*4.35,.008,5.05,.094,.014,16.45,"dca52d")
		_b(i*4.35,.008,12.61,1.54,.016,.122,"dca52d")
	for j in 3: _b(0,.002,1.+j*5.52,40,.006,.032,STEEL)
	_kit.phase(1)
	_b(0,.615,-8.42,35.05,1.23,10.82,"888c88","concrete")
	for j in 8:
		_b(-15.23+j*4.35,1.26,-3.12,2.82,.102,.55,ZINC,"steel")
	_kit.phase(2)
	_b(0,6.15,-8.93,34.8,10.02,9.8,"d8dedc","steel")
	_b(0,3.14,-4.06,34.97,3.86,.22,"7c8689","steel")
	for i in 59:
		_b(-17.1+i*.5896,8.14,-4.001,.028,5.89,.089,"b9c1c3","steel")
	for s: int in [-1,1]:
		for i in 16: _b(17.415*s,6.19,-4.4-i*.603,.04,9.96,.029,ZINC,"steel")
	_b(0,11.12,-8.93,35.07,.19,10.06,IVORY,"steel")
	_kit.phase(3)
	for y in [6.11,8.31]:
		_b(0,y,-3.937,34.82,.41,.105,ZINC,"steel")
		for j in 9:
			var x := -15.28+j*3.82
			_b(x,y,-3.857,1.36,.362,.09,GLASS,"glass")
			for s: int in [-1,1]: _b(x+s*.21,y,-3.803,.04,.36,.049,STEEL,"steel")
			_b(x,y+.24,-3.78,1.6,.094,.34,IVORY,"steel")
	for i in 8: _dock(-15.225+4.35*i,i+1)
	_b(0,5.126,-2.77,35.18,.12,2.61,ZINC,"steel")
	_b(0,5.09,-1.433,35.27,.28,.124,BLUE,"steel")
	for i in 9:
		var x := -17.39+i*4.345
		_kit.beam(_p(x,4.13,-3.83),_p(x,5.04,-1.54),.09,.113,STEEL)
		_b(x,4.989,-2.75,.114,.12,2.45,STEEL,"steel")
		_b(x,4.911,-2.16,.539,.067,.22,LIGHT,"light")
	# Roof services and ventilated refrigeration cabinets.
	_b(0,11.38,-4.04,34.99,.42,.163,ZINC,"steel")
	_b(0,11.38,-13.78,34.99,.42,.163,ZINC,"steel")
	for s: int in [-1,1]: _b(17.39*s,11.39,-8.91,.142,.444,9.73,ZINC,"steel")
	_b(-1.2,11.96,-9.4,12.4,1.55,4.39,"949d9c","concrete")
	for i in 4:
		var x := -5.55+i*2.91
		_b(x,12.963,-9.16,2.43,.68,2.14,ZINC,"steel")
		_post(x,-9.16,13.31,13.55,.91,STEEL)
		_post(x,-9.16,13.55,13.58,.744,INK)
		for j in 8: _b(x,12.77+.068*j,-8.068,2.15,.036,.09,STEEL,"steel")
		_post(x-.83,-6.967,11.08,13.28,.068,RED)
		_kit.tube(_p(x-.83,13.28,-6.967),_p(x-.83,13.28,-8.19),.072,RED)
	_kit.phase(4)
	_label("东港冷链园",-6.79,10.05,-3.875,1.37,BLUE)
	_label("DONGGANG    COLD    CHAIN",-6.79,9.077,-3.873,.37,STEEL)
	_b(10.,9.871,-3.879,6.43,1.43,.171,BLUE,"steel")
	_label("A 区   装卸月台",10.,9.87,-3.776,.704)
	for s: int in [-1,1]:
		_light(s*18.52,2.72,5.74)
		_island(s*18.71,6.93,1.46,7.85)
		_kit.tree(_p(s*18.61,.42,8.24),5.72)
	for id in [0,2,5,6]:
		_at(-15.225+id*4.35,.043,-2.86)
		_truck(RED if id==0 or id==5 else (BLUE if id==2 else "e2dfcf"))
	_at()

func _dock(x: float,id: int) -> void:
	_b(x,2.994,-3.729,3.32,3.61,.584,INK,"rubber")
	_b(x,2.958,-3.39,2.72,3.28,.18,"a4afb2","steel")
	for i in 12: _b(x,1.46+i*.265,-3.285,2.69,.034,.044,STEEL,"steel")
	_b(x,2.94,-3.26,.829,.431,.109,GLASS,"glass")
	_b(x,4.541,-3.16,1.21,.54,.24,BLUE,"steel")
	_label("%02d"%id,x,4.543,-3.027,.42)
	for s: int in [-1,1]:
		_b(x+s*1.508,2.9,-3.367,.319,3.28,.723,TIRE,"rubber")
		_b(x+s*1.505,1.02,-2.957,.356,.429,.245,TIRE,"rubber")
		_post(x+1.759*s,-2.346,.01,1.155,.098,YELLOW)
		for i in 3: _post(x+1.759*s,-2.346,.155+.305*i,.27+.305*i,.106,INK)

func _truck(c: String) -> void:
	# Rear sits against the leveller, insulated body forward to the cab.
	_b(0,.816,5.59,1.75,.41,10.81,INK,"steel")
	for z in [1.56,2.77,9.67]: _wheels(2.532,z,.518,.37)
	_b(0,2.587,4.087,2.482,2.734,8.215,"ebebe1","steel")
	_b(0,1.176,4.097,2.49,.192,8.217,ZINC,"steel")
	for s: int in [-1,1]:
		for y in [1.31,3.887]:
			_b(1.248*s,y,4.1,.063,.104,8.22,ZINC,"steel")
		for j in 8:
			_b(1.263*s,2.624,.36+j*1.063,.044,2.5,.024,"d4d7d3","steel")
			_b(1.293*s,1.324,.387+j*.999,.031,.074,.449,RED)
		_b(1.291*s,2.14,4.08,.034,.28,8.163,"4597af","steel")
		_b(1.291*s,1.918,4.08,.037,.09,8.163,BLUE,"steel")
		_b(1.14*s,.796,5.653,.21,.47,3.874,STEEL,"steel")
		for y in [.522,.781]: _b(1.283*s,y,5.681,.113,.085,4.,ZINC,"steel")
		_kit.sign("冷 链 运 输",_p(1.303*s,2.957,4.01),.48,BLUE,s*HALF_PI)
	_b(0,3.48,8.43,1.958,.877,.578,IVORY,"steel")
	for x in [-.447,.447]:
		_kit.tube(_p(x,3.507,8.724),_p(x,3.507,8.768),.359,INK)
		for i in 6: _b(x,3.259+i*.095,8.779,.494,.026,.04,STEEL,"steel")
	_b(0,1.404,9.903,2.448,.974,2.15,c,"steel")
	_b(0,2.346,9.809,2.295,.95,1.94,GLASS,"glass")
	_b(0,2.929,9.696,2.457,.282,2.01,c,"steel")
	_b(0,2.747,10.802,2.452,.13,.31,INK,"steel")
	_b(0,2.259,10.81,.063,.769,.081,INK)
	_b(0,.861,10.977,2.473,.535,.312,c,"steel")
	_b(0,1.345,11.014,1.58,.712,.113,INK)
	for i in 5: _b(0,1.111+i*.124,11.085,1.485,.049,.037,ZINC,"steel")
	_b(0,.838,11.147,.464,.162,.041,YELLOW)
	for s: int in [-1,1]:
		_b(s*1.156,2.354,10.748,.132,.985,.156,c,"steel")
		_b(s*1.152,2.342,9.087,.135,.956,.539,c,"steel")
		_b(s*1.004,.919,11.165,.369,.262,.082,LIGHT,"light")
		_b(s*1.014,1.109,11.073,.316,.084,.053,YELLOW,"light")
		_b(s*1.317,2.657,10.584,.469,.061,.082,INK)
		_b(s*1.508,2.396,10.577,.191,.518,.112,TIRE,"rubber")
		_b(s*1.21,1.585,9.323,.109,.072,.289,INK)
		_b(s*1.207,.664,10.572,.187,.15,.565,ZINC,"steel")
