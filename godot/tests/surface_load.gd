extends SceneTree
## The same visible facade inputs as the first-office replay. Sample both
## paths on a fresh structure. Timing belongs to the release scene test.
const T = preload("res://office/tower.gd")
const S = preload("res://office/structure.gd")

const CONTACTS := [
	Vector3(9.661854,7.297455,-10.94999),
	Vector3(-2.307171,7.823866,-10.31001),
	Vector3(3.170596,5.564784,-8.219994)
]

var failures := 0

func _initialize() -> void:
	call_deferred("_test")

func check(ok: bool,message: String) -> void:
	if not ok:
		push_error(message)
		failures += 1

func _shield() -> void:
	var p := S.Part.new()
	p.size = Vector3(4.,.34,4.)
	var a := Vector3(0.,2.,0.)
	var b := Vector3(0.,-2.,0.)
	check(is_equal_approx(S._crossed(p,a,b),.34),"Intact plate depth")
	check(is_equal_approx(S._crossed(p,a,Vector3.ZERO),.17),"Path ends in concrete")
	p.vox = S.Volume.new(p.size,.1)
	p.vox.carve(Vector3.ZERO,.72)
	p.spans = p.vox.spans()
	check(is_zero_approx(S._crossed(p,a,b)),"An existing hole cannot absorb a later hit")
	var offset := Vector3.RIGHT*1.45
	check(is_equal_approx(S._crossed(p,a+offset,b+offset),.34),"The remaining web still shields")

func _invoice(t: T) -> void:
	var d := T.Cluster.new()
	var id := 48
	d.units.append(t.unit_of[id])
	var span := t.floors[id].size
	var area := span.x*span.z
	t.slab_removed[id] = .45
	t._unmeasured[id] = true
	t._meter_removed(id,.15)
	t._measure_landed(d)
	check(is_equal_approx(t.cleared_bay_area,.10*area),"Standing impact paid before bearing")
	d.pose = Transform3D(Basis.IDENTITY,Vector3.DOWN*5.)
	t._measure_landed(d)
	t._measure_landed(d)
	check(is_equal_approx(t.cleared_bay_area,.30*area),"Pay measured loss once after landing")
	t._meter_removed(id,1.)
	check(is_equal_approx(t.cleared_bay_area,.30*area),"Metered loss never exceeds measured damage")
	var rate := T.clearance_share(t.slab_removed[id])
	check(is_equal_approx(t.cleared_bay_area+area*(rate-t._cut_advances[id]*2./3.),area*rate),
		"Retired area must deduct the advance")
	t.slab_removed.erase(id)
	t._cut_advances.erase(id)
	t.cleared_bay_area = 0.
	t.metered_cut_area = 0.

func _route(surface_load: bool) -> Array[int]:
	var t := T.new()
	t.individual_bays = true
	root.add_child(t)
	await physics_frame
	var initial := t.fixed.units.size()
	check(initial==244,"Expected full office")
	_invoice(t)
	var losses: Array[int] = []
	for i in CONTACTS.size():
		if not t.detonate(CONTACTS[i],Vector3.FORWARD,5.2,surface_load):
			check(false,"No facade contact")
			break
		await t.completed
		var lost := 0
		for id in t.columns.size():
			if t.columns[id] and t.link_area(id)<=.01: lost += 1
		losses.append(lost)
		for step in 60: await physics_frame
		check(t.fixed and t.fixed.units.size()*10>=initial*9,"Remote bays released")
		if i==0:
			check(t.removed>0 and t.releases==0,"Facing must break without a global release")
	if surface_load:
		check(t.releases>0 and t.pile.pieces.size()>0,"Local release and interactive debris required")
		for step in 270: await physics_frame
		check(t.fixed and t.fixed.units.size()*10>=initial*9 and not t.escaped_units,"Delayed collapse")
	print("SURFACE_LOAD local=",surface_load," lost=",losses," fixed=",t.fixed.units.size() if t.fixed else 0,
		" release=",t.releases," removed=",t.cut_volume)
	t.queue_free()
	await physics_frame
	await physics_frame
	return losses

func _corner() -> void:
	var t := T.new()
	t.individual_bays = true
	root.add_child(t)
	await physics_frame
	var initial := t.fixed.units.size()
	# Surface samples from the corner0 input trace on the office. A chip,
	# a missing corner and a further interior loss must remain distinct.
	var points := [Vector3(-12.7883,3.447168,-10.48999),Vector3(-7.688183,3.355301,-9.021126),
		Vector3(-9.940804,3.598545,-2.968569)]
	for i in points.size():
		var before := t.cut_volume
		if not t.detonate(points[i],Vector3.FORWARD,5.2,true):
			check(false,"No corner contact")
			break
		await t.completed
		for step in 180: await physics_frame
		check(t.cut_volume>before,"Missing local material loss")
		check(t.fixed and t.fixed.units.size()*10>=initial*9,"Corner collapse reached remote bays")
		if not i: check(t.fixed and t.fixed.units.size()==initial,"One corner should not detach a floor")
		print("SURFACE_CORNER input=",i+1," fixed=",t.fixed.units.size() if t.fixed else 0,
			" release=",t.releases," removed=",t.cut_volume)
	check(t.releases>0 and not t.escaped_units,"Additional damage should release local structure")
	t.queue_free()
	await physics_frame
	await physics_frame

func _test() -> void:
	_shield()
	var ground := StaticBody3D.new()
	var shape := CollisionShape3D.new()
	shape.shape = BoxShape3D.new()
	shape.shape.size = Vector3(440.,1.,440.)
	shape.position.y = -.5
	ground.add_child(shape)
	root.add_child(ground)
	var raw := await _route(false)
	var local := await _route(true)
	await _corner()
	if raw.size()==3 and local.size()==3:
		check(local[0]<=1 and local[0]<raw[0] and local[2]<raw[2],"Single input still cuts several storeys")
	print("SURFACE_LOAD_END failures=",failures)
	quit(int(failures>0))
