extends RefCounted
## Parked hydraulic excavator. Side elevations are extruded across Z, with
## independent tracks, a slewing deck, glazed cab and articulated bucket.
const GOLD := "efac1a"
const YELLOW := "ffc426"
const SHADE := "c58513"
const EDGE := "ffda59"
const DARK := "25292b"
const TREAD := "514f47"
const CAST := "635e51"
const BLACK := "171d20"
const GREY := "929594"
const CHROME := "d6d9d7"
const GLASS := "364f59"
const HALF_PI := PI*.5
var _k

func build(k) -> void:
	_k = k
	k.phase(0)
	for s: int in [-1,1]: _track(s)
	_upper()
	_cab()
	_arm()
	_bucket()
	_k = null

func _box(x: float,y: float,z: float,w: float,h: float,d: float,c: String,mat:="steel",a:=0.) -> void:
	_k.box(Vector3(x,y,z),Vector3(w,h,d),c,mat,Vector3(0,0,a))

func _pin(x: float,y: float,z: float,length: float,r: float,c: String,n:=12) -> void:
	_k.tube(Vector3(x,y,z-.5*length),Vector3(x,y,z+.5*length),r,c,"steel",n)

func _tube(a: Vector3,b: Vector3,r: float,c: String,m:="steel") -> void:
	_k.tube(a,b,r,c,m,10)

func _pt(p: Array,z: float) -> Vector3:
	return Vector3(p[0],p[1],z)

func _shell(points: Array,z0: float,z1: float,c: String,m:="paint") -> void:
	var side := PackedVector2Array()
	for p: Array in points: side.append(Vector2(p[0],p[1]))
	if Geometry2D.is_polygon_clockwise(side): side.reverse()
	var triangles := Geometry2D.triangulate_polygon(side)
	for i in range(0,triangles.size(),3):
		var a := side[triangles[i]]
		var b := side[triangles[i+1]]
		var d := side[triangles[i+2]]
		var p := Vector3(a.x,a.y,z0)
		var q := Vector3(b.x,b.y,z0)
		var r := Vector3(d.x,d.y,z0)
		var offset := Vector3(0,0,z1-z0)
		_k.quad(p,q,r,r,c,m)
		_k.quad(p+offset,r+offset,q+offset,q+offset,c,m)
	for i in side.size():
		var a := side[i-1]
		var b := side[i]
		_k.quad(Vector3(a.x,a.y,z0),Vector3(a.x,a.y,z1),Vector3(b.x,b.y,z1),Vector3(b.x,b.y,z0),c,m)

func _line(points: Array,z: float,r: float,c: String,m:="steel") -> void:
	for i in range(1,points.size()):
		_tube(_pt(points[i-1],z),_pt(points[i],z),r,c,m)

func _shoe(x: float,y: float,z: float,a: float,index: int) -> void:
	var c := CAST if index%3==0 else TREAD
	_box(x,y,z,.174,.077,.602,c,"steel",a)
	_box(x-.05*sin(a),y+.05*cos(a),z,.036,.035,.616,"847d68","steel",a)
	_box(x+.034*sin(a),y-.034*cos(a),z,.194,.06,.289,DARK,"steel",a)
	_pin(x+.079*cos(a)+.033*sin(a),y+.079*sin(a)-.033*cos(a),z,.36,.026,CAST,8)

func _track(s: int) -> void:
	var z := s*1.04
	var rim := z+s*.225
	var r := .403
	var y := .474
	_box(0,.498,z,3.12,.24,.38,DARK)
	_box(.02,.57,z,2.96,.199,.452,TREAD)
	for i in 7:
		var x := -1.2+.4*i
		_pin(x,.319,z,.39,.181,DARK)
		_pin(x,.319,rim,.049,.134,CAST)
		_pin(x,.319,rim+.034*s,.026,.064,TREAD)
	for x in [-.79,.79]: _pin(x,.668,z,.29,.145,BLACK)
	for j: int in [-1,1]:
		var x := j*1.64
		_pin(x,y,z,.41,.341,BLACK,20)
		_pin(x,y,rim,.09,.299,CAST,20)
		_pin(x,y,rim+s*.045,.037,.228,DARK,18)
		_pin(x,y,rim+s*.072,.048,.128,TREAD,16)
		for i in 8:
			var a := TAU*i/8.
			_pin(x+.181*cos(a),y+.181*sin(a),rim+s*.068,.019,.023,GREY,6)
		for i in 7:
			var a := ((i+.5)/7.-.5)*PI+(PI if j<0 else 0.)
			_shoe(x+r*cos(a),y+r*sin(a),z,a-HALF_PI,i)
	for i in 18:
		var x := (i-8.5)*3.28/18.
		_shoe(x,y-r,z,PI,i)
		_shoe(x,y+r-.026*pow(cos(x*.955),2.),z,0.,i)
	# Ribbed access step high on the outer truck frame.
	_box(-.86,.495,z+s*.296,.68,.084,.161,GREY)
	for i in 7: _box(-1.13+i*.091,.541,z+s*.319,.034,.023,.111,DARK)

func _upper() -> void:
	_box(0,.639,0,2.28,.306,1.89,CAST)
	for x in [-1.,1.]:
		_box(x,.54,0,.312,.23,1.95,DARK)
	_tube(Vector3(0,.75,0),Vector3(0,1.02,0),.763,BLACK)
	_tube(Vector3(0,.9,0),Vector3(0,.974,0),.825,CAST)
	_box(.204,1.103,0,3.954,.221,2.56,DARK)
	_box(.204,1.283,0,3.918,.154,2.52,GOLD,"paint")
	# Rounding at the rear of the cast counterweight.
	_box(1.944,1.718,0,.612,1.204,2.51,GOLD,"paint")
	_box(2.316,1.718,0,.365,1.204,2.028,GOLD,"paint")
	for s: int in [-1,1]:
		_tube(Vector3(2.246,1.119,s*1.006),Vector3(2.246,2.317,s*1.006),.249,GOLD,"paint")
		_box(2.491,1.789,s*.85,.045,.118,.275,"a83222","light")
		_box(2.018,1.504,s*1.27,.36,.071,.032,CHROME)
	_box(2.507,1.914,0,.046,.298,1.28,DARK)
	for i in 4: _box(2.536,1.799+.076*i,0,.036,.026,1.201,TREAD)
	_box(1.061,1.879,0,1.898,1.044,2.419,SHADE,"paint")
	_box(-.677,1.711,-.816,1.715,.726,.832,GOLD,"paint")
	_box(-.676,2.093,-.816,1.7,.083,.851,GOLD,"paint")
	_shell([[.248,2.368],[.373,2.583],[1.347,2.583],[1.616,2.346]],-.97,.927,DARK)
	for i in 12: _box(.455+.076*i,2.593,.26,.022,.021,1.1,CAST)
	for s: int in [-1,1]:
		var z := s*1.245
		_box(.578,1.87,z,.778,.974,.076,GOLD,"paint")
		_box(1.344,1.87,z,.725,.974,.076,YELLOW,"paint")
		_box(.56,2.08,z+s*.048,.526,.347,.044,DARK)
		for i in 6: _box(.56,1.939+i*.055,z+s*.081,.462,.026,.025,CAST)
		for j in 8: _box(1.108+j*.068,2.072,z+s*.047,.041,.35,.023,BLACK,"steel",-.21)
		_box(.524,1.713,z+s*.067,.243,.046,.063,DARK)
		_box(1.46,1.654,z+s*.063,.268,.156,.052,DARK)
		_box(1.36,1.444,z+s*.057,.62,.069,.051,BLACK)
	# Raised exhaust stack and the railing around the service access.
	_tube(Vector3(1.363,2.39,-.733),Vector3(1.363,2.819,-.733),.076,DARK)
	_tube(Vector3(1.363,2.796,-.733),Vector3(1.57,2.899,-.733),.071,DARK)
	_line([[.22,2.39],[.22,2.78],[.317,2.877],[1.592,2.877],[1.674,2.794],[1.674,2.378]],1.056,.023,YELLOW)
	_line([[-1.419,2.13],[-1.32,2.681],[-1.08,2.76],[-.377,2.76],[-.251,2.61],[-.251,2.127]],-1.026,.023,YELLOW)

func _cab() -> void:
	var outline := [[-1.791,1.338],[-1.818,1.68],[-1.735,2.344],[-1.571,2.971],[-1.462,3.049],[.021,3.049],[.106,2.912],[.106,1.338]]
	var panes := [[-1.694,1.741],[-1.622,2.348],[-1.494,2.875],[-1.418,2.941],[-.033,2.941],[-.023,1.741]]
	_shell(outline,.299,.377,DARK)
	_shell(panes,.379,.397,GLASS,"glass")
	_box(-.811,1.525,.849,1.782,.356,1.046,DARK)
	_box(.046,2.273,.846,.135,1.422,1.077,DARK)
	_box(-.74,3.06,.85,1.701,.102,1.153,YELLOW,"paint")
	_box(-.767,3.124,.83,.793,.036,.617,CAST)
	# Interior remains visible through the outer door and windscreen.
	_box(-.521,1.82,.832,.329,.354,.4,BLACK)
	_box(-.567,2.012,.832,.546,.147,.467,"515756","rubber")
	_box(-.317,2.279,.832,.16,.652,.478,"525754","rubber",-.167)
	_box(-.311,2.64,.83,.144,.187,.332,BLACK,"rubber")
	for z in [.551,1.075]:
		_box(-.724,1.925,z,.607,.276,.13,BLACK)
		_tube(Vector3(-.904,2.,z),Vector3(-.969,2.238,z),.022,CAST)
		_tube(Vector3(-.969,2.238,z),Vector3(-.969,2.308,z),.043,DARK)
	_shell(panes,1.32,1.333,"b0d2e1","clear")
	_line(outline,1.349,.055,DARK)
	_box(-.774,1.713,1.342,1.834,.109,.105,DARK)
	_box(-.412,2.375,1.348,.081,1.283,.096,DARK)
	_box(-.407,2.057,1.406,.051,.236,.049,GREY)
	_box(-.813,2.45,1.345,1.559,.041,.063,DARK)
	_shell([[-1.789,1.344],[-1.778,1.656],[-.533,1.656],[.035,1.989],[.035,1.344]],1.327,1.38,GOLD)
	_box(-.835,1.404,1.397,1.218,.069,.035,DARK)
	_box(-.759,1.189,1.378,1.083,.059,.28,GREY)
	for i in 3:
		var a: Array = outline[i]
		var b: Array = outline[i+1]
		_k.quad(_pt(a,.351),_pt(b,.351),_pt(b,1.343),_pt(a,1.343),GLASS,"glass" if i==0 else "clear")
		_tube(_pt(a,.351),_pt(a,1.343),.042,DARK)
	for j in 7: _pin(-1.837+j*.014,1.79+j*.097,.836,.943,.014,DARK)
	_line([[-1.717,1.569],[-1.719,2.081],[-1.539,2.771]],.833,.016,BLACK)
	_tube(Vector3(-1.609,2.842,1.315),Vector3(-1.695,2.874,1.639),.022,DARK)
	_box(-1.696,2.714,1.636,.095,.359,.202,BLACK)
	_box(-1.639,2.716,1.637,.013,.309,.165,GREY)
	for z in [.415,1.181]:
		_box(-1.512,3.148,z,.219,.14,.22,DARK)
		_box(-1.628,3.152,z,.017,.104,.168,"f6eedd","light")

func _ram(ax: float,ay: float,bx: float,by: float,z: float,r: float) -> void:
	var a := Vector3(ax,ay,z)
	var b := Vector3(bx,by,z)
	_tube(a,b,r*.53,CHROME)
	_tube(a,a.lerp(b,.614),r,GOLD,"paint")
	_tube(a.lerp(b,.055),a.lerp(b,.108),r*1.12,YELLOW)
	_tube(a.lerp(b,.58),a.lerp(b,.631),r*1.14,SHADE)
	_tube(a.lerp(b,.631),a.lerp(b,.653),r*.924,DARK)
	_tube(a.lerp(b,.951),b,r*.798,GOLD)
	for end in [a,b]:
		_pin(end.x,end.y,z,r*1.99,r*1.314,GOLD)
		_pin(end.x,end.y,z,r*2.44,r*.715,DARK)
		_pin(end.x,end.y,z,r*2.5,r*.501,GREY)
	var off := Vector3(0,0,r*.921*signf(z))
	_tube(a.lerp(b,.112)+off,a.lerp(b,.563)+off,.018,SHADE)

func _hinge(x: float,y: float,w: float,r: float) -> void:
	_pin(x,y,0,w,r,GOLD,16)
	_pin(x,y,0,w+.039,r*.752,SHADE,16)
	_pin(x,y,0,w+.066,r*.638,DARK,16)
	_pin(x,y,0,w+.079,r*.39,GREY)

func _arm() -> void:
	# Two-sided fork and tapered main boom.
	for s: int in [-1,1]:
		var z := s*.29
		_shell([[-1.525,1.327],[-1.517,1.627],[-.976,1.938],[-.708,1.918],[-.462,1.342]],z-.052,z+.052,SHADE)
	_shell([[-.642,1.617],[-1.154,2.879],[-2.183,4.082],[-2.488,4.261],[-2.954,4.382],[-5.311,4.516],[-5.531,4.496],[-5.585,4.285],[-5.399,4.176],[-3.104,3.751],[-2.858,3.628],[-2.538,3.282],[-1.067,1.446],[-.783,1.389]],-.224,.224,YELLOW)
	_hinge(-.869,1.638,.817,.229)
	# The dipper passes between two cheek plates at the boom end.
	_shell([[-5.624,5.084],[-5.418,5.057],[-5.2,4.458],[-5.239,4.176],[-5.436,3.831],[-5.616,1.086],[-5.813,.971],[-5.938,1.111],[-5.953,3.896],[-5.916,4.37]],-.165,.165,GOLD)
	for s: int in [-1,1]:
		var z := .266*s
		_shell([[-4.951,4.474],[-5.41,4.565],[-5.627,4.437],[-5.601,4.209],[-5.33,4.142],[-4.951,4.247]],z-.052,z+.052,YELLOW)
		_line([[-1.072,1.697],[-2.701,3.721],[-3.062,3.914],[-5.069,4.245]],.228*s,.022,SHADE)
		_line([[-5.764,4.346],[-5.783,3.98],[-5.764,1.354]],.171*s,.021,SHADE)
		_line([[-5.644,4.142],[-5.625,3.91],[-5.718,2.236]],.177*s,.018,EDGE)
		_ram(-1.448,1.462,-2.59,3.833,.327*s,.108)
	# Short upper link drives the dipper, with hose loops at both ends.
	_shell([[-2.697,4.167],[-2.518,4.554],[-2.357,4.548],[-2.119,3.982]],-.133,.133,GOLD)
	_ram(-2.449,4.455,-5.551,4.969,.016,.111)
	_ram(-5.872,4.065,-6.171,1.494,.033,.094)
	_hinge(-5.434,4.353,.713,.177)
	_hinge(-5.55,4.989,.416,.13)
	_hinge(-5.814,1.448,.495,.113)
	_hinge(-5.79,1.076,.694,.139)
	_hinge(-6.171,1.494,.598,.106)
	_hinge(-6.11,1.053,.647,.109)
	for s: int in [-1,1]:
		var z := s*.227
		_k.beam(Vector3(-5.815,1.448,z),Vector3(-6.171,1.494,z),.091,.119,YELLOW)
		_k.beam(Vector3(-6.171,1.494,z),Vector3(-6.11,1.053,z),.095,.133,GOLD)
		var hose := s*.259
		_line([[-.478,1.771],[-.594,2.174],[-1.058,2.886],[-2.084,4.162],[-2.48,4.331],[-2.853,4.41],[-4.823,4.519]],hose,.025,DARK,"rubber")
		_line([[-4.807,4.519],[-5.027,4.593],[-5.121,4.499],[-5.13,4.069],[-5.278,3.824],[-5.541,3.785],[-5.91,3.913],[-6.006,4.179],[-5.945,4.273],[-5.87,4.119]],s*.349,.028,BLACK,"rubber")
		_tube(Vector3(-5.87,4.119,s*.349),Vector3(-5.87,4.119,0),.024,CAST)
		_line([[-1.461,1.638],[-1.398,2.048],[-1.517,2.794],[-1.742,3.104],[-2.19,3.242],[-2.196,3.086]],s*.407,.023,BLACK,"rubber")
		for i in 5:
			_box(-3.029-i*.391,4.378+i*.022,s*.241,.066,.129,.09,CAST)
		_line([[-1.199,2.664],[-1.396,2.982],[-2.144,3.902],[-2.325,4.039]],s*.243,.018,SHADE)
		_box(-3.963,4.184,s*.229,1.13,.09,.024,DARK,"steel",-.101)
		_box(-3.24,4.097,s*.236,.211,.118,.022,EDGE,"paint",-.101)
	_box(-3.032,3.76,0,.264,.142,.349,DARK)
	_box(-3.179,3.728,0,.047,.124,.298,"f4f3d7","light")

func _bucket() -> void:
	# The folded bucket remains open on the cab side. The floor and wear
	# ribs follow the same curved section as the two side cheeks.
	var section := [[-5.652,.963],[-6.041,1.022],[-6.24,.941],[-6.409,.776],[-6.489,.541],[-6.454,.34],[-6.336,.193],[-6.105,.113],[-5.312,.094]]
	for i in range(1,section.size()):
		var a := _pt(section[i-1],0.)
		var b := _pt(section[i],0.)
		_k.beam(a,b,1.204,.093,CAST)
		for j in 5:
			var off := Vector3(0,0,-.477+.239*j)
			_k.beam(a+off,b+off,.061,.151,TREAD)
	for s: int in [-1,1]:
		var z := s*.601
		_shell(section,z-.037,z+.037,"7c6c4e","steel")
		_line(section,z+s*.048,.028,CAST)
		_k.beam(Vector3(-5.672,.944,z),Vector3(-5.29,.117,z),.121,.089,GREY)
		for j in 3:
			_line([[-6.346+j*.101,.634-j*.141],[-6.043,.51-j*.101],[-5.605,.463-j*.111]],z+s*.042,.022,TREAD)
		_shell([[-6.269,.928],[-6.178,1.14],[-5.782,1.191],[-5.667,1.105],[-5.612,.894]],s*.261-.044,s*.261+.044,CAST,"steel")
	_box(-5.372,.121,0,.204,.133,1.345,GREY)
	for i in 5:
		var z := -.512+i*.256
		_shell([[-5.462,.187],[-5.312,.222],[-4.973,.049],[-4.985,.009],[-5.346,.038]],z-.065,z+.065,"9d8354","steel")
		_pin(-5.321,.134,z,.156,.041,TREAD,8)
