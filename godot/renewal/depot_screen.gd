extends RefCounted
## A mobile scalper at work. Deck, feed and conveyors share a centreline.
## Both side conveyors emerge below the sloping screen and maintenance walk.

const RED := "c54229"
const LIP := "ed622b"
const DEEP := "8a3122"
const DARK := "293138"
const BELT := "1c2325"
const IRON := "4d5659"
const SILVER := "a3b1b4"
const YELLOW := "f0b232"
const Z := -3.65
const REAR := Vector3(6.26,3.41,Z)
const FRONT := Vector3(10.92,1.94,Z)
var k: Variant
var rng := RandomNumberGenerator.new()


func build(kit: Variant) -> void:
	k = kit
	rng.seed = 1843
	for d: float in [-1.,1.]:
		_track(d)
		_chassis(d)
	_powerpack()
	_hopper()
	_screen()
	_conveyor(Vector3(10.47,1.59,Z),Vector3(15.84,3.53,Z),1.33,true)
	_conveyor(Vector3(8.61,1.18,Z+1.18),Vector3(4.22,3.18,1.51),.87,false)
	_conveyor(Vector3(9.02,1.15,Z-1.16),Vector3(10.91,3.13,-9.31),.85,false)
	_pile(Vector3(16.26,.013,Z),Vector3(2.62,2.05,2.46),"71675c")
	_pile(Vector3(3.98,.014,1.79),Vector3(2.14,1.52,1.96),"8a7961")
	_pile(Vector3(11.18,.015,-9.83),Vector3(2.27,1.81,2.01),"67655d")


func _track(d: float) -> void:
	var z := Z + d*1.03
	var axle := Vector3.BACK * d
	k.box(Vector3(7.71,.5,z),Vector3(3.60,.82,.51),DARK,"steel")
	for i: int in 9:
		var end := i == 0 or i == 8
		var p := Vector3(5.91+i*.45,.5 if end else .323,z)
		var r := .423 if end else .21
		k.tube(p-axle*.24,p+axle*.274,r,BELT,"rubber",18)
		k.tube(p+axle*.25,p+axle*.299,r*.75,IRON,"steel",16)
		k.tube(p+axle*.29,p+axle*.327,r*.38,"767972","steel",10)
		if end:
			for j: int in 8:
				var a := p+axle*.299+Vector3(.246,0,0).rotated(Vector3.BACK,j*TAU/8)
				k.tube(a,a+axle*.026,.029,SILVER,"steel",6)
	k.box(Vector3(7.71,.61,z+.281*d),Vector3(3.067,.343,.094),IRON,"steel")
	k.box(Vector3(7.71,.734,z+.343*d),Vector3(3.17,.059,.048),"68767a","steel")
	# Individual steel shoes and raised cleats wrap the two end sprockets.
	for s: float in [-1.,1.]:
		for i: int in 18:
			_shoe(Vector3(6.01+i*.20,.507+.45*s,z),0. if s>0 else PI)
		for i: int in 8:
			var a := s*PI*(i+.5)/8
			var p := Vector3(7.71-1.8*s,.507,z) + Vector3.UP.rotated(Vector3.BACK,a)*.45
			_shoe(p,a)


func _shoe(p: Vector3, a: float) -> void:
	k.box(p,Vector3(.178,.073,.651),DARK,"steel",Vector3(0,0,a))
	k.box(p+Vector3.UP.rotated(Vector3.BACK,a)*.043,Vector3(.055,.041,.666),"5c605d","steel",Vector3(0,0,a))


func _chassis(d: float) -> void:
	var z := Z+d*1.13
	k.box(Vector3(7.48,1.131,z),Vector3(7.91,.318,.205),IRON,"steel")
	k.box(Vector3(7.48,1.295,z),Vector3(7.94,.073,.293),DARK,"steel")
	k.beam(Vector3(3.66,1.17,z),Vector3(3.66,2.7,z),.188,.176,DARK)
	k.beam(Vector3(3.72,1.4,z),Vector3(5.41,2.73,z),.154,.15,IRON)
	k.beam(Vector3(6.29,1.18,z),Vector3(6.29,2.87,z),.174,.174,IRON)
	# Stabiliser with telescoping foot.
	k.box(Vector3(3.49,1.13,z),Vector3(.235,1.188,.253),DARK,"steel")
	k.tube(Vector3(3.49,.128,z),Vector3(3.49,.584,z),.081,SILVER)
	k.box(Vector3(3.49,.077,z),Vector3(.41,.153,.39),IRON,"steel")
	for i: int in 6:
		var p := Vector3(3.85+i*1.44,1.122,z)
		k.tube(p,p+Vector3.BACK*d*.154,.051,SILVER,"steel",6)
	var head := Vector3(11.85,2.69,z)
	k.beam(Vector3(11.35,1.09,z),head,.175,.161,DARK)
	k.beam(head,Vector3(11.85,2.69,Z),.158,.172,IRON)
	var hook := Vector3(13.54,2.6,Z+.79*d)
	_ram(head,hook)
	_hose(Vector3(9.12,1.16,z),Vector3(11.24,.776,z+d*.37),head)


func _powerpack() -> void:
	k.box(Vector3(4.903,1.91,Z),Vector3(2.54,1.247,2.17),DEEP)
	for side: float in [-1.,1.]:
		var z := Z+1.091*side
		k.box(Vector3(4.94,1.915,z),Vector3(2.18,.966,.05),RED)
		k.box(Vector3(4.424,1.921,z+side*.037),Vector3(.977,.827,.045),DARK)
		for i: int in 12:
			k.box(Vector3(4.424,1.56+.066*i,z+side*.064),Vector3(.94,.024,.039),IRON,"steel")
		k.box(Vector3(5.89,1.933,z+side*.032),Vector3(.062,.218,.055),DARK)
		for y: float in [1.56,2.28]:
			k.box(Vector3(5.11,y,z+side*.034),Vector3(.107,.045,.046),SILVER,"steel")
	k.sign("分拣场",Vector3(5.465,1.924,Z+1.132),.208)
	k.tube(Vector3(4.14,2.26,Z-1.12),Vector3(4.14,3.28,Z-1.12),.079,DARK)
	k.tube(Vector3(4.14,3.254,Z-1.12),Vector3(3.73,3.44,Z-1.12),.083,DARK)
	k.tube(Vector3(11.85,2.77,Z),Vector3(11.85,2.876,Z),.114,BELT)
	k.tube(Vector3(11.85,2.876,Z),Vector3(11.85,3.041,Z),.085,"f98720","light")


func _hopper() -> void:
	# A wide turned lip, splayed sides and a narrower, inclined apron feeder.
	var corners: Array[Vector3] = []
	var rim: Array[Vector3] = []
	for p: Vector2 in [Vector2(-1,-1),Vector2(1,-1),Vector2(1,1),Vector2(-1,1)]:
		corners.append(Vector3(4.79+p.x*1.529,3.403+p.x*.245,Z+p.y*1.143))
		rim.append(Vector3(4.669+p.x*1.775,4.513,Z+p.y*1.658))
	for i: int in 4:
		var j := (i+1)%4
		var a := corners[i]
		var b := corners[j]
		k.quad(a,b,b+Vector3.DOWN*.705,a+Vector3.DOWN*.705,DEEP)
		k.beam(a,b,.119,.097,RED,"paint")
		if i == 1:
			continue
		k.quad(a,rim[i],rim[j],b,RED)
		k.beam(rim[i],rim[j],.12,.072,LIP,"paint")
		for t: float in [.05,.325,.675,.95]:
			var base := a.lerp(b,t)
			k.beam(base,rim[i].lerp(rim[j],t),.104,.108,LIP,"paint")
			var tab := base+Vector3.DOWN*.165
			k.box(tab,Vector3(.105,.229,.109),RED)
			k.tube(tab-Vector3.BACK*.063,tab+Vector3.BACK*.064,.035,SILVER,"steel",6)
	k.beam(Vector3(3.21,3.142,Z),Vector3(6.44,3.627,Z),2.267,.091,BELT,"rubber")
	for i: int in 11:
		k.box(Vector3(3.37+i*.284,3.233+i*.0426,Z),Vector3(.058,.048,2.209),IRON,"steel")
	_pile(Vector3(4.566,3.316,Z),Vector3(1.37,.904,1.194),"766c5d",false)


func _screen() -> void:
	var length := REAR.distance_to(FRONT)
	var slope := (FRONT-REAR)/length
	var up := Vector3.BACK.cross(slope)
	k.beam(REAR,FRONT,2.119,.148,DARK,"rubber")
	for i: int in 53:
		var p := REAR.lerp(FRONT,i/53.)+up*.09
		k.beam(p-Vector3.BACK,p+Vector3.BACK,.027,.032,IRON)
	for i: int in range(-9,10):
		var p := Vector3.BACK*i*.105+up*.103
		k.beam(REAR+p,FRONT+p,.026,.024,"747a75")
	for d: float in [-1.,1.]:
		var side := Vector3.BACK*d
		var rear := REAR+side*1.083-up*.193
		var front := FRONT+side*1.083-up*.193
		k.beam(rear,front,.145,.937,RED,"paint")
		k.beam(rear+up*.449,front+up*.449,.182,.09,LIP,"paint")
		k.beam(rear-up*.467,front-up*.467,.214,.103,DEEP,"paint")
		for t: float in [.06,.27,.69,.94]:
			var p := rear.lerp(front,t)+side*.086
			k.beam(p-up*.42,p+up*.41,.076,.073,LIP,"paint")
			for s: float in [-1.,1.]:
				var q := p+up*.321*s
				k.tube(q,q+side*.064,.039,SILVER,"steel",6)
		var hub := rear.lerp(front,.481)
		k.tube(hub,hub+side*.159,.384,DEEP,"paint",18)
		k.tube(hub+side*.146,hub+side*.202,.291,LIP,"paint",16)
		k.tube(hub+side*.2,hub+side*.266,.123,IRON)
		_ram(Vector3(7.829,1.27,Z+d*.927),rear-side*.12)
		_hose(hub+side*.195,hub+Vector3(-1.47,-1.048,d*.31),rear-up*.442)
		_walkway(rear-up*.68+side*.469,front-up*.68+side*.469,d)


func _walkway(a: Vector3,b: Vector3,d: float) -> void:
	var out := Vector3.BACK*d
	# End the walk before it reaches the main discharge.
	var end := a.lerp(b,.86)
	k.beam(a,end,.68,.095,IRON)
	k.beam(a+out*.325,end+out*.325,.051,.149,SILVER)
	for i: int in 21:
		var p := a.lerp(end,i/20.)+Vector3.UP*.069
		k.beam(p-out*.311,p+out*.311,.052,.027,SILVER)
	for i: int in 5:
		var p := a.lerp(end,i/4.)+out*.315
		k.tube(p,p+Vector3.UP*.987,.028,SILVER,"steel",8)
		if i % 2 == 0:
			k.beam(p,p-out*.648+Vector3.UP*.375,.064,.076,IRON)
	for y: float in [.496,.993]:
		var shift := out*.316+Vector3.UP*y
		k.tube(a+shift,end+shift,.035,SILVER,"steel",8)
		k.tube(a+shift,a+shift-out*.653,.035,SILVER,"steel",8)
	for side: float in [-1.,1.]:
		var top := end+out*.304*side
		k.beam(top,top+Vector3(.671,-1.032,0),.069,.065,SILVER)
	for i: int in 4:
		var p := end+Vector3(.16775,-.258,0)*(i+1)
		k.beam(p-out*.34,p+out*.34,.181,.045,SILVER)


func _conveyor(a: Vector3,b: Vector3,width: float,main: bool) -> void:
	var direction := (b-a).normalized()
	var lateral := direction.cross(Vector3.UP).normalized()
	var up := lateral.cross(direction)
	var n := ceili(a.distance_to(b)/.57)
	k.beam(a,b,width,.101,BELT,"rubber")
	k.beam(a-up*.311,b-up*.311,width,.054,"34383a","rubber")
	for i: int in n+1:
		var p := a.lerp(b,float(i)/n)
		if i == 0 or i == n:
			p -= up*.151
			k.tube(p-lateral*(width*.5+.12),p+lateral*(width*.5+.12),.208,DARK,"rubber",16)
		else:
			p -= up*.125
			k.tube(p-lateral*width*.537,p+lateral*width*.537,.088,IRON,"steel",8)
	for d: float in [-1.,1.]:
		var side := lateral*d
		var edge := side*(width*.5+.045)
		var root := a+edge
		var end := b+edge
		k.beam(root+up*.037,end+up*.037,.097,.284,RED,"paint")
		k.beam(root-up*.356,end-up*.356,.091,.114,DEEP,"paint")
		for i: int in n+1:
			var p := root.lerp(end,float(i)/n)
			k.beam(p+up*.128,p-up*.39,.126,.075,LIP,"paint")
			k.tube(p,p+side*.084,.034,SILVER,"steel",6)
		var head := end-up*.151
		k.tube(head,head+side*.164,.189,RED,"paint",12)
		k.tube(head+side*.164,head+side*.216,.098,SILVER,"steel",10)
		var lock := root.lerp(end,.545)
		k.beam(lock-direction*.341+side*.08,lock+direction*.34+side*.08,.043,.083,YELLOW,"paint")
		if not main:
			var foot := Vector3(a.x+side.x*.961,1.12,Z+signf(a.z-Z)*1.13)
			var pin := lock-up*.346
			_ram(foot,pin)
			k.beam(foot,pin-direction*1.26,.091,.104,IRON)
			k.tube(pin-side*.087,pin+side*.094,.077,SILVER)
		_hose(root-up*.27,root.lerp(end,.427)-up*.92,lock-up*.321)


func _ram(a: Vector3,b: Vector3) -> void:
	k.tube(a,a.lerp(b,.636),.078,DARK)
	k.tube(a.lerp(b,.595),b,.045,SILVER)
	k.tube(a.lerp(b,.594),a.lerp(b,.636),.088,RED)
	k.ball(b,Vector3.ONE*.107,IRON,"steel")


func _hose(a: Vector3,control: Vector3,b: Vector3) -> void:
	var last := a
	for i: int in 7:
		var t := (i+1)/7.
		var p := a.lerp(control,t).lerp(control.lerp(b,t),t)
		k.tube(last,p,.034,BELT,"rubber",6)
		last = p


func _pile(center: Vector3, radii: Vector3, tone: String, scatter := true) -> void:
	# Connected, uneven rings give each heap its own angle of repose.
	var last := PackedVector3Array()
	var rings: Array[PackedVector3Array] = []
	for j: int in 5:
		var ring := PackedVector3Array()
		for i: int in 23:
			var a := i*TAU/23
			var r := (1.-j*.238)*rng.randf_range(.871,1.083)
			var y := j*.233+rng.randf_range(-.055,.051) if j else -.033
			ring.append(center+radii*Vector3(cos(a)*r,y,sin(a)*r))
		if j:
			for i: int in 23:
				var next := (i+1)%23
				k.quad(last[i],last[next],ring[next],ring[i],tone,"asphalt")
		rings.append(ring)
		last = ring
	var top := center+Vector3.UP*radii.y
	for i: int in 23:
		k.quad(last[i],last[(i+1)%23],top,top,tone,"asphalt")
	# Sample each rock directly on one of the two triangles of a ring segment.
	# This keeps the chips in contact even on the jagged sides of a heap.
	for i: int in (85 if scatter else 28):
		var angle := rng.randi_range(0,22)
		var next := (angle+1)%23
		var ring := int(pow(rng.randf(),1.7)*3.999)
		var p := rings[ring][angle]
		var s := rng.randf_range(.069,.226)
		if scatter and i%4 == 0:
			p = center.lerp(p,rng.randf_range(1.,1.224))
			p.y = .002
			s *= .65
		else:
			var b := rings[ring][next] if i%2 else rings[ring+1][angle]
			p = p.lerp(b.lerp(rings[ring+1][next],rng.randf()),rng.randf())
		var tint := tone if i%3 else "655d54"
		_stone(p,s,tint)


func _stone(p: Vector3,s: float,color: String) -> void:
	var last := Vector3.ZERO
	var first := Vector3.ZERO
	var top := p+Vector3(.12,.62,-.15)*s
	var low := p-Vector3.UP*.46*s
	for i: int in 6:
		var a := i*TAU/5+p.x
		var r := rng.randf_range(.34,.76)*s
		var v := p + Vector3(cos(a),rng.randf_range(-.266,.38),sin(a))*r
		if i == 0:
			first = v
		else:
			if i == 5: v = first
			k.quad(last,v,top,top,color,"asphalt")
			k.quad(v,last,low,low,color,"asphalt")
		last = v
