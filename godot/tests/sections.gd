extends SceneTree
## Material-specific cut rims and real Jolt impacts, using the same
## components and fragment batches as the village scene.
const Tower = preload("res://office/tower.gd")
const Pile = preload("res://office/pile.gd")
const Volume = preload("res://voxel.gd")
var failures := 0
var checks := 0

func _initialize() -> void:
	call_deferred("_test")

func check(ok: bool,label: String) -> void:
	checks += 1
	if ok: return
	failures += 1
	push_error(label)

func _cut(t: Tower,p: Tower.Part,at: Vector3,radius: float) -> void:
	var job := Tower.Cut.new()
	job.p = p
	job.origin = at
	job.radius = radius
	t._edits.append(job)
	t._carve(0)
	t._edits.clear()
	t.apply_cut(job)

func _coupon(t: Tower,p: Tower.Part,finish: int) -> void:
	_cut(t,p,Vector3.ZERO,.46)
	check(p.alive and p.fraction<1. and p.patch!=null,"No surviving cut patch")
	if not p.patch: return
	check(p.vox.finish==finish,"Wrong finish on a village member")
	var mesh: ArrayMesh = p.patch.mesh
	var rods := 0
	var rim := 0
	for i in mesh.get_surface_count():
		var arrays := mesh.surface_get_arrays(i)
		var uv2: PackedVector2Array = arrays[Mesh.ARRAY_TEX_UV2]
		var vertices: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		check(uv2.size()==vertices.size(),"Every cut vertex needs a material code")
		for entry in uv2:
			if entry.y>1.5: rods += 1
			if i==0 and entry.x>.5: rim += 1
	check(rim>0,"Original skin should chip around a breach")
	if finish==Volume.Finish.BRICK:
		check(rods==0,"Unreinforced infill acquired rods")
		var prior := p.vox.count
		_cut(t,p,Vector3.ZERO,.46)
		check(p.vox.count==prior,"Repeated strike removed the same bricks twice")
		_cut(t,p,Vector3.UP*.61,.35)
		check(p.vox.count<prior,"Second breach did not remove more brickwork")
	else:
		check(rods>0 and rods<=14*52,"Unsupported bar count")
	print("SECTION finish=",finish," edge_vertices=",rim," steel_vertices=",rods)
	_cut(t,p,Vector3.ZERO,p.size.length()+.5)
	check(not p.alive and not p.patch and p.vox.mesh()==null,"Re-cut left an orphan rim or steel")

func _ring() -> void:
	var pane := Volume.new(Vector3(2.4,2.4,.08),.1)
	pane.framed_glass = true
	for i in 16:
		var a := TAU*i/16.
		pane.carve(Vector3(cos(a),sin(a),0.)*.72,.255)
	check(pane.ray(Vector3(0,0,1),Vector3.FORWARD)<0 and pane.loose.is_empty(),"Unsupported glass should drop without spawning bricks")
	check(pane.ray(Vector3(1.,1.,1.),Vector3.FORWARD)>0,"Frame-connected glass must remain")
	var wall := Volume.new(Vector3(2.4,2.4,.2),.1)
	wall.finish = Volume.Finish.BRICK
	var released := false
	var removed := 0
	var start := wall.count
	for i in 16:
		var a := TAU*i/16.
		removed += wall.carve(Vector3(cos(a),sin(a),0.)*.72,.255)
		for box in wall.loose:
			if box.get_center().length()<.2: released = true
	check(released,"A detached centre remained suspended in the hole")
	check(wall.ray(Vector3.BACK,Vector3.FORWARD)<0.,"The centre retained an invisible collider")
	check(start-removed==wall.count,"Detached volume accounting")
	var volume := 0.
	for box in wall.spans(): volume += box.get_volume()
	check(is_equal_approx(volume,wall.count*.001),"Spans disagree with detached material")
	check(wall.ray(Vector3(1.1,1.1,1.),Vector3.FORWARD)>0.,"A corner of the intact wall disappeared")

func _test() -> void:
	_ring()
	var t := Tower.new()
	t.village = true
	root.add_child(t)
	_coupon(t,t.columns[0],Volume.Finish.POST)
	_coupon(t,t.floors[0],Volume.Finish.SLAB)
	var brick_found := false
	for p in t.parts:
		if p.masonry and p.size.y>2. and p.size.x>2.:
			_coupon(t,p,Volume.Finish.BRICK)
			brick_found = true
			break
	check(brick_found,"Missing brick coupon")
	var before: int = t.pile.deposited
	t.debris.burst(Vector3(20.,4.,0.),Vector3.BACK,1.,Vector3.ZERO,true)
	check(t.debris.pool.is_empty() and t.pile.deposited==before+5,"Masonry burst became generic boulders")
	await physics_frame
	await physics_frame
	check(t.pile.pieces.size()>=5,"Brick spawn count")
	for p: Pile.Piece in t.pile.pieces:
		check(p.material==Pile.BRICK and p.collision_layer==4,"Non-physical red fragment")
	t.queue_free()
	await physics_frame

	var ground := StaticBody3D.new()
	var shape := CollisionShape3D.new()
	shape.shape = BoxShape3D.new()
	shape.shape.size = Vector3(120.,1.,120.)
	shape.position.y = -.5
	ground.add_child(shape)
	root.add_child(ground)
	var pile := Pile.new()
	root.add_child(pile)
	var size := Vector3(1.32,.2,.92)
	for kind in [Pile.BRICK,Pile.STONE,Pile.METAL]:
		var pose := Transform3D(Basis.IDENTITY,Vector3(kind*10.,6.,0.))
		pile.deposit(pose,size,kind,Vector3.DOWN*9.,Vector3.ZERO,6.,3)
	check(pile.brick_splits==0,"Brick split before impact")
	for tick in 230: await physics_frame
	check(pile.brick_splits>0,"A dropped wall did not break on impact")
	var volume := 0.
	var brick: Pile.Piece
	var intact := 0
	for p in pile.pieces:
		if p.material==Pile.BRICK:
			volume += p.size.x*p.size.y*p.size.z
			if not brick: brick = p
		else: intact += 1
	check(intact==2,"A short slab or metal piece disintegrated like brick")
	check(is_equal_approx(volume,size.x*size.y*size.z),"Daughter pieces duplicate or lose volume")
	var n := pile.brick_splits
	for tick in 90: await physics_frame
	check(pile.brick_splits==n,"Quiet pile generated a second impact")
	if brick:
		check(pile.hit(brick.position,1.4,Vector3.RIGHT)>0,"Repeat strike missed loose brick")
		check(pile.brick_splits>n,"A second strike should split a surviving brick section")
	print("SECTIONS checks=",checks," failures=",failures," contact_splits=",n," total_brick_splits=",pile.brick_splits)
	quit(int(failures>0))
