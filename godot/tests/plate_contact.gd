extends SceneTree
## Run with and without --box-slab-split. Same contacts, material and pose.
const Pile = preload("res://office/pile.gd")
const Grid = preload("res://voxel.gd")
const Web = preload("res://office/slab_web.gd")
const Factory = preload("res://office/native_frame.gd")
const SIZE := Vector3(6.48,.34,5.23)
const MASS := 7.25
const CODE := Color(.96875,.37,6.48,.34)
var failures := 0
var checks := 0
var legacy := "--box-slab-split" in OS.get_cmdline_user_args()

func _initialize() -> void:
	call_deferred("_run")

func check(success: bool,reason: String) -> void:
	checks += 1
	if success: return
	failures += 1
	if failures<8: push_error(reason)

func _audit_grid() -> void:
	var oblique := 0
	var count := 0
	var boxes := 0
	var max_boxes := 0
	var volume_us := 0
	var row_us := 0
	for size: Vector3 in [SIZE,Vector3(3.5,.34,2.6),Vector3(4.74,.3,1.56)]:
		var source := Grid.new(size,.15)
		for n in 24:
			var point := Vector3(.44*size.x*cos(n*TAU/24.),-.17,.5*size.z*sin(n*TAU/24.))
			var division := .5+point.x/size.x
			var sections := Web.fresh_sections(size,point,division,n/97.)
			var left := sections[0]
			var right := sections[1]
			var exact := true
			for j in source._solid.size():
				if left._solid[j]+right._solid[j]!=source._solid[j]: exact = false
			check(exact and left.count+right.count==source.count,"Overlapping or missing material")
			var moment := Vector3.ZERO
			for section in sections:
				var islands := section.slab_islands()
				check(islands.size()==1,"Extra island on first break")
				moment += islands[0].center*section.fraction
				var spans := section.spans()
				var start := Time.get_ticks_usec()
				var restored := Web.subset(source,spans)
				restored.spans()
				volume_us += Time.get_ticks_usec()-start
				start = Time.get_ticks_usec()
				var packed := Web.loose_section(source,spans)
				packed.spans()
				row_us += Time.get_ticks_usec()-start
				check(packed._solid==restored._solid and packed._punctured==restored._punctured and
					packed.spans()==restored.spans() and packed.boxes()==restored.boxes(),"Packed secondary contacts diverge")
				check(restored._solid==section._solid and restored._layers==section._layers and
					restored._punctured==section._punctured and restored._straight==section._straight,
					"Proxy or load path differs from visible material")
				boxes += spans.size()
				max_boxes = maxi(max_boxes,spans.size())
			check(moment.length()<.00001,"Section centroid")
			check(left._solid==Web.fresh_sections(size,point,division,n/97.)[0]._solid,"Non-repeatable crack")
			if left.spans().size()>1 and right.spans().size()>1: oblique += 1
			count += 1
	check(oblique*100>=count*95 and max_boxes<=6,"Unbroken rectangles or excessive contact cost")
	for size: Vector3 in [SIZE,Vector3(11.4,.28,3.43)]:
		for radius: float in [.11,.33,.93]:
			var g := Grid.new(size,.15)
			g.carve(Vector3(.04,.12,.23),radius)
			g.carve(Vector3(-1.3,-.15,1.04),radius)
			var reference := Web.subset(g,g.spans())
			var actual := Web.loose_section(g,g.spans())
			check(reference._solid==actual._solid and reference._punctured==actual._punctured and
				reference.spans()==actual.spans() and reference.boxes()==actual.boxes(),"Filled cutout or partial layer")
	var cutout := Grid.new(SIZE,.15)
	var centre := cutout._start+Vector3(9,0,7)*cutout._h
	var void_end := cutout._start+Vector3(22,0,24)*cutout._h
	var hole := [AABB(cutout._start,Vector3(SIZE.x,SIZE.y,7*cutout._h.z)),
		AABB(Vector3(cutout._start.x,centre.y,centre.z),Vector3(9*cutout._h.x,SIZE.y,17*cutout._h.z)),
		AABB(Vector3(void_end.x,centre.y,centre.z),Vector3(SIZE.x*.5-void_end.x,SIZE.y,17*cutout._h.z)),
		AABB(Vector3(cutout._start.x,centre.y,void_end.z),Vector3(SIZE.x,SIZE.y,SIZE.z*.5-void_end.z))]
	var intact := Web.subset(cutout,hole)
	var punctured := Web.loose_section(intact,hole)
	check(intact._solid==punctured._solid and intact.spans()==punctured.spans() and
		intact.boxes()==punctured.boxes(),"Punched slab web")
	print("PLATE_SCAN equivalent=",2*count," volume_us=",volume_us," row_us=",row_us)
	print("PLATE_GRID samples=",count," irregular=",oblique," boxes=",boxes," peak_per_body=",max_boxes)

func _drop() -> void:
	var site := Pile.Structure.new()
	root.add_child(site)
	var floor_body := StaticBody3D.new()
	var shape := CollisionShape3D.new()
	shape.shape = BoxShape3D.new()
	shape.shape.size = Vector3(60.,1.,60.)
	shape.position.y = -.5
	floor_body.add_child(shape)
	site.add_child(floor_body)
	var pile := Pile.new()
	site.add_child(pile)
	pile.kernel = Factory.create()
	pile.prioritize_slabs = true
	pile.prepare_stream()
	check(pile._stream,"Missing native contacts")
	var heavy := Transform3D(Basis(Vector3.FORWARD,.06),Vector3(9.,8.,0.))
	pile.deposit(heavy,SIZE,Pile.STONE,Vector3.DOWN*11.,Vector3.ZERO,9.,1,MASS,false,CODE)
	pile.deposit(Transform3D(Basis.IDENTITY,Vector3(-9.,.3,0.)),SIZE,Pile.STONE,Vector3.ZERO,Vector3.ZERO,.4,3,MASS,false,CODE)
	for tick in 240: await physics_frame
	var drop := 0
	var soft := 0
	var irregular := 0
	var mass := 0.
	for p in pile.pieces:
		if p.position.x<0.:
			soft += 1
			check(not p.grid and is_equal_approx(p.mass,MASS),"Light touch broke a panel")
		else:
			drop += 1
			if p.grid and p.contacts.size()>1: irregular += 1
		mass += p.mass
		check(p.position.y>.01 and p.position.y<2.,"Slab left the ground")
	check(soft==1 and drop>=2 and absf(mass-2.*MASS)<.0001,"Unexpected fall response")
	check(legacy or irregular>=2 and pile.fresh_breaks==1,"Real contact bypassed fracture")
	var retained := pile.pieces.size()
	for tick in 120: await physics_frame
	check(pile.pieces.size()==retained,"Static pile fractured without input")
	var impact := pile.ray(Vector3(9.,4.,0.),Vector3.DOWN)
	check(impact and pile.hit(impact.at,1.4,Vector3.RIGHT)>0 and pile.pieces.size()>retained,"Cannot re-break a landed plate")
	print("PLATE_DROP soft=",soft," hard=",drop," irregular=",irregular," after_hit=",pile.pieces.size())
	site.queue_free()
	await physics_frame

func _run() -> void:
	_audit_grid()
	await _drop()
	var site := Pile.Structure.new()
	root.add_child(site)
	var pile := Pile.new()
	site.add_child(pile)
	pile.set_physics_process(false)
	pile.prioritize_slabs = true
	pile.kernel = Factory.create()
	var velocity := Vector3(1.3,-2.,.52)
	var spin := Vector3(.47,-.27,.7)
	var times := PackedInt32Array()
	var irregular := 0
	var count := 0
	var momentum_error := 0.
	for i in 24:
		var pose := Transform3D(Basis(Vector3.UP,.61*i),Vector3(13.*i,7.,0.))
		var instant := i%2==0
		var v := -velocity if instant else velocity
		var size := SIZE if i%4<2 else Vector3(SIZE.z,SIZE.y,SIZE.x)
		var point := pose*Vector3(.37*size.x,0.,size.z*.5*sin(i))
		pile.deposit(pose,size,Pile.STONE,v,spin,9.,i,MASS,false,CODE,point)
		var before := pile.pieces.size()
		var started := Time.get_ticks_usec()
		pile._release(pile._requests.pop_back())
		if not instant:
			check(pile.pieces.size()==before+1,"Falling plate separated in midair")
			var carried := pile.pieces.back() as Pile.Piece
			check(not carried.grid,"Unused grid allocated to intact body")
			check(legacy or carried.proxy.size.is_equal_approx(carried.size),"Parent collision envelope mismatch")
			carried.split_contact = carried.transform.affine_inverse()*point
			carried.division = pile._cut_ratio(carried,carried.split_contact)
			pile.pool.erase(carried)
			pile._crush(carried,Vector3.ZERO,12.)
		times.append(Time.get_ticks_usec()-started)
		check(pile.pieces.size()==before+2,"Unexpected body count")
		var mass := 0.
		var volume := 0.
		var moment := Vector3.ZERO
		var linear := Vector3.ZERO
		for j in range(before,pile.pieces.size()):
			var p := pile.pieces[j]
			mass += p.mass
			volume += p.volume
			moment += p.mass*(p.position-pose.origin)
			linear += p.mass*p.linear_velocity
			if p.grid and p.contacts.size()>1: irregular += 1
			if not legacy:
				check(p.tint==CODE and p.grid and p.grid.finish==Grid.Finish.SLAB,"Material identity")
				check(p.get_child_count()==1 and p.get_child(0).mesh.get_surface_count()==2,"Missing section geometry")
				check(p.split_speed<INF,"Children lost secondary breakability")
			count += 1
		check(absf(mass-MASS)<.0001 and absf(volume-SIZE.x*SIZE.y*SIZE.z)<.0001,"Mass or volume changed")
		check(moment.length()<.0005,"Release centroid")
		momentum_error = maxf(momentum_error,(linear-MASS*v).length())
	check(momentum_error<.001,"Translational impulse injected at split")
	check(irregular==0 if legacy else irregular==count,"Rectangular release")
	times.sort()
	print("PLATE_HANDOFF legacy=",legacy," count=",count," irregular=",irregular," momentum_error=",momentum_error,
		" fresh=",pile.fresh_breaks," median_us=",times[12]," p95_us=",times[22]," checks=",checks," failures=",failures)
	site.queue_free()
	await physics_frame
	quit(int(failures>0))
