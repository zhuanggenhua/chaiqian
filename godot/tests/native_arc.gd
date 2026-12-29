extends SceneTree
## Physics batch invariants and parity with the scalar fold integrator.
const Native = preload("res://office/native_frame.gd")
const Structure = preload("res://office/structure.gd")
const Fold = preload("res://office/local_fold.gd")
var failures := 0
var count := 0
var k

func check(ok: bool,what: String) -> void:
	count += 1
	if ok: return
	if failures<4: push_error(what)
	failures += 1

func _initialize() -> void:
	k = Native.create()
	if not k:
		quit(1)
		return
	var z := Vector3.ZERO
	var x := Vector3.RIGHT
	var y := Vector3.UP
	var b := Vector3.BACK
	var a := PackedVector3Array([Vector3(-6,1,12),z,2*x,b,b,x,-x,Vector3(3,1,0)])
	a.resize(49)
	var r: PackedVector3Array = k.solve(a)
	check(r[0].x==6,"intact bar count")
	# The two half segments of the centre bar meet in world space.
	var tip := Vector3(r[10].x,r[11].y,r[12].z)+Vector3(r[9].y,r[10].z,r[12].x)*.5
	var start := Vector3(r[14].x,r[15].y,r[16].z)-Vector3(r[13].y,r[14].z,r[16].x)*.5
	check(tip.distance_to(start)<.023 and tip.x>.4,"bar row layout")
	a[7].z = 1.
	check(k.solve(a)[0].x==12,"broken bar count")
	var slip := Vector3(.35,.12,-.23)
	r = k.solve(PackedVector3Array([Vector3(-8,0,0),x,y,b,slip,y,2*y,z,z,2*x,z]))
	check(r[10].is_equal_approx(slip) and r[6].is_equal_approx((2*y-slip).normalized()),"seat drift")
	for travel: Vector3 in [z,x*.1,y*.35,-y*.35,-y*.7,x*1.16]:
		var pole: PackedVector3Array = k.solve(PackedVector3Array([Vector3(-8,0,0),x,y,b,travel,y,2*y,z,z,2*x,z]))
		var opening := maxf(0.,-travel.y)
		var rack := sqrt(opening*opening+.44*(travel.x*travel.x+travel.z*travel.z))+.32*maxf(0.,travel.y)
		var expected := -1 if travel.length()<.008 else (3 if rack>.64 or travel.length()>1.12 else (2 if rack>.32 else (1 if rack>.14 else 0)))
		check(pole[9].z==expected,"wall rail engagement")
		var kit: PackedVector3Array = k.solve(PackedVector3Array([Vector3(-18,0,0),x,y,b,travel,y,z,z,z,Vector3(2,.6,.4),z]))
		for i in range(5,11):
			check(kit[i].is_equal_approx(pole[i]),"compact column drift")
		var bounds := AABB(kit[1],kit[2]-kit[1]).grow(.00001)
		var fitted := Transform3D(Basis(kit[5],kit[6],kit[7]),kit[8])
		for corner in 8:
			var pt := Vector3(-.3 if corner&1 else .3,2. if corner&2 else 2.-kit[9].x,-.2 if corner&4 else .2)
			check(bounds.has_point(fitted*pt),"post outside native envelope")
	var wall := Structure.Part.new()
	wall.wall = Structure.WallAnchor.new()
	wall.wall.held = true
	wall.wall.soffit = 2.
	wall.wall.anchor = slip*.5
	wall.size = Vector3.ONE
	wall.fitted = true
	check((wall.frame*z).is_equal_approx(slip) and (wall.frame*(2*y)).is_equal_approx(2*y),"wall pins")
	check(wall.rest_point(wall.deformed_point(x+y)).is_equal_approx(x+y) and absf(wall.mounted_normal(x).dot(wall.frame.basis.y))<.0001,"sheared ray frame")
	r = k.solve(PackedVector3Array([Vector3(-9,0,0),x,y,b,-x,2*x-y,b,Vector3.ONE,x,x,2*x+y,b,Vector3.ONE,x]))
	check(r[0].x==2 and r[1]==2*x and r[2]==z and r[3].is_equal_approx(b),"orbital and spin transfer")
	a = PackedVector3Array([Vector3(-10,1,0),Vector3.ONE,x])
	a.resize(19)
	a[3] = Vector3(1,2,0)
	a[4] = Vector3.ONE
	a[7] = Vector3(1,2,2)
	a[8] = Vector3.ONE
	r = k.solve(a)
	check(r[1].x==0 and r[1].y==0,"withdraw lost neighbour credit")
	for i in range(6,11):
		var invalid := PackedVector3Array([Vector3(-i,1,4),x])
		check(k.solve(invalid)==invalid,"malformed batch")
	var p := Structure.Part.new()
	p.size = Vector3(6.48,.34,5.23)
	p.pos = Vector3(9.75,3.43,7.875)
	p.role = 1
	var u := Structure.Unit.new()
	u.parts.append(p)
	var f := Fold.new(p,u,true)
	var dt := 1./90.
	var angle := z
	var state := z
	var shown := z
	for i in 90:
		var stroke := sin(i*.08)*.53
		f.strain(stroke)
		var changed := f.advance(dt)
		r = k.solve(PackedVector3Array([Vector3(-7,dt,0),angle,Vector3(f.strength,f.length,stroke),state,f.axis,f.pin,shown,z,z]))
		angle = r[1]
		state = r[3]
		check(absf(angle.x-f.angle)<.0001 and absf(angle.y-f.omega)<.0002 and changed==(r[2].x>0.),"fold state")
		if changed:
			shown.x = angle.x
			check(p.frame.origin.distance_to(r[7])<.0001 and p.frame.basis.y.distance_to(r[5])<.0001,"fold transform")
	print("NATIVE_ARC checks=",count," failures=",failures)
	quit(int(failures!=0))

