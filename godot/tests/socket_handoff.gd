extends SceneTree
## A split can hand one structural connection to two independent decks.
## Check both the tension and the contact side of that handoff.
const T = preload("res://office/tower.gd")
const DT: float = 1./90.
enum Mode { NATIVE, OPEN, SCRIPT }
var failures: int = 0

func check(ok: bool,msg: String) -> void:
	if not ok:
		failures += 1
		push_error(msg)

func _initialize() -> void:
	call_deferred("_run")

func _pair(mode: Mode) -> void:
	var t: T = T.new()
	t.recover_bays = true
	t.individual_bays = true
	root.add_child(t)
	t.set_physics_process(false)
	var low: T.Unit = t.unit_of[0]
	var high: T.Unit = t.unit_of[16]
	var keep: Array[T.Unit] = t.fixed.units.duplicate()
	keep.erase(low)
	keep.erase(high)
	t._refresh_tiles(keep)
	t._standing.erase(low)
	t._standing.erase(high)
	var group: T.Cluster = T.Cluster.new()
	group.units.assign([low,high])
	group.measure()
	t.clusters.append(group)
	t._mount(group,Transform3D(Basis.IDENTITY,Vector3.RIGHT*70.),Vector3.ZERO,Vector3.ZERO)
	var lower: T.Cluster = group.deck(low)
	var upper: T.Cluster = group.deck(high)
	var socket: T.StoreyLink = t._seams[high]
	check(socket.area>.01 and socket.seats[0].y>0.,"Fixture has no material anchor")
	var original_kernel: Object = t.kernel
	if mode==Mode.OPEN:
		t._release_contact(socket,lower,upper)
		check(socket.released and not socket.broken,"Opening collision broke an intact socket")
	else:
		if mode==Mode.SCRIPT: t.kernel = null
		upper.body.position.y += 1.55
		group.sync()
		t._step_storeys(DT)
		check(socket.broken and socket.released,"Terminal failure was not published")
	t._split(group,1,-1,0.,upper.body.position)
	t.kernel = original_kernel
	var count: int = t.rods.links.size()
	check(count==(0 if mode==Mode.NATIVE else 3),"Spent native bar recreated or live anchor lost, mode %d"%mode)
	if mode==Mode.NATIVE:
		var leaf: T.Cluster = t._parents[lower]
		var column: T.Part = t.columns[0]
		var ground: StaticBody3D = StaticBody3D.new()
		var pad: CollisionShape3D = CollisionShape3D.new()
		var box: BoxShape3D = BoxShape3D.new()
		box.size = Vector3(2.,.5,2.)
		pad.shape = box
		ground.add_child(pad)
		var sole: Vector3 = lower.pose*(column.pos-Vector3.UP*column.size.y*.5)
		ground.position = sole-Vector3.UP*.26
		t.add_child(ground)
		await physics_frame
		leaf.sync()
		var before: int = PhysicsServer3D.body_get_shape_count(lower.body.get_rid())
		check(column in lower.shape_parts and not low.tile_dirty,"Expected an unedited lower post")
		leaf.shock = 2.
		leaf.landed = true
		leaf.shock_point = lower.pose.affine_inverse()*sole
		check(t._check_motion(leaf,DT) and t._feet.has(column),"Measured stop created no compression foot")
		var after: int = PhysicsServer3D.body_get_shape_count(lower.body.get_rid())
		check(column not in lower.shape_parts and before==after+1,"Jolt and compression foot both own post")
		check(t.floors[0] in lower.shape_parts and after==lower.shape_parts.size(),"Lost slab or stale shape indices")
		var foot_count: int = t._feet.size()
		lower.body.position.y += .7
		leaf.sync()
		t._step_feet({low:lower})
		var restored: int = PhysicsServer3D.body_get_shape_count(lower.body.get_rid())
		check(column in lower.shape_parts and not t._feet.has(column) and restored==before,"Unloading did not return rigid post contact")
		print("LANDING shapes=",before,"->",after,"->",restored," feet=",foot_count,"->",t._feet.size())
		# Land again after permanent crushing. Zero additional travel
		# should be unloaded, and the first 6 mm must already carry load.
		t.shorten_post(column,.12)
		low.weigh()
		t._rebuild(lower)
		var toe: Vector3 = column.deformed_point(column.pos-Vector3.UP*column.size.y*.5)
		var top: Vector3 = ground.position+Vector3.UP*box.size.y*.5
		lower.body.position += top-lower.pose*toe
		leaf.sync()
		check(t._landing(lower,low,3.,DT) and t._feet.has(column),"Shortened post missed its second seat")
		if t._feet.has(column):
			var foot: T.Foot = t._feet[column]
			var travel: float = foot.normal.dot(foot.anchor-lower.pose*foot.sole)
			var first: float = foot.law.reaction(travel)
			var next: float = foot.law.reaction(travel+.006)
			check(foot.anchor.is_equal_approx(top),"The measured support point moved below the surface")
			check(absf(travel-.12)<.00001 and first<foot.law.capacity*.0001,"Contact lost its permanent shortening datum")
			check(next>0. and next<foot.law.capacity and is_equal_approx(foot.law.permanent,.12),"Second seating has a dead range or added plastic work")
			print("RESEAT travel=",travel," first=",first," after_6mm=",next)
	print("SOCKET mode=",mode," broken=",socket.broken," released=",socket.released," fibres=",count)
	t.queue_free()
	await physics_frame

func _run() -> void:
	await _pair(Mode.NATIVE)
	await _pair(Mode.OPEN)
	await _pair(Mode.SCRIPT)
	print("SOCKET_HANDOFF failures=",failures)
	quit(int(failures>0))
