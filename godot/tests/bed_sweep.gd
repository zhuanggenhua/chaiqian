extends SceneTree
## Exercise the real layer 8 Jolt query, not a mocked cast.
const Pile = preload("res://office/pile.gd")
const Web = preload("res://office/slab_web.gd")
const Grid = preload("res://voxel.gd")
var failures := 0

class Site extends Node3D:
	var skin := ShaderMaterial.new()
	var cut_mat := ShaderMaterial.new()

func check(ok: bool,label: String) -> void:
	if not ok:
		failures += 1
		push_error(label)

func _initialize() -> void:
	call_deferred("_run")

func _run() -> void:
	var site := Site.new()
	site.position = Vector3(11.,0.,-7.)
	root.add_child(site)
	var pile := Pile.new()
	site.add_child(pile)
	pile.set_physics_process(false)
	pile.prioritize_slabs = true
	var axes := Basis(Vector3.UP,.57)
	var chips: Array[Pile.Piece] = []
	for location: Vector3 in [Vector3(-1.25,.125,.44),Vector3(.88,.125,.36),Vector3(3.6,.125,.35)]:
		var pose := Transform3D(axes,axes*location)
		pile._spawn(pose,Vector3(.36,.24,.29),Pile.STONE,Vector3.ZERO,Vector3.ZERO,0,false)
		var chip: Pile.Piece = pile.pool.pop_back()
		pile._park(chip)
		chips.append(chip)
	await physics_frame
	var grid := Grid.new(Vector3(4.,.2,3.),.1)
	grid.finish = Grid.Finish.SLAB
	grid = Web.subset(grid,[AABB(grid._start,Vector3(4.,.2,1.)),
		AABB(Vector3(-2.,-.1,-.5),Vector3(1.4,.2,2.))])
	pile.deposit_plate(grid,Transform3D(axes,Vector3.UP*.79),Vector3.DOWN*17.,Vector3.ZERO,4.,Color.WHITE)
	var slab: Pile.Piece = pile.pool.front()
	var old_solid := slab.solid.size
	await physics_frame
	var state := PhysicsServer3D.body_get_direct_state(slab.get_rid())
	var gap := state.transform.origin.y-.1-chips[0].global_position.y-chips[0].proxy.size.y*.5
	var dt := 1./Engine.physics_ticks_per_second
	var reach := -state.linear_velocity.y*dt*2.
	check(gap>.02 and gap<reach and state.get_contact_count()==0,"The fixture must start clear of the bed")
	pile._mobilise_bed(dt)
	check(not chips[0].settled and not chips[0].freeze and pile.bed_wakes==1,"Missed a future supporting contact")
	check(chips[1].settled and chips[2].settled,"Hole or remote debris incorrectly woke")
	check(chips[0].linear_velocity.is_zero_approx() and chips[0].angular_velocity.is_zero_approx(),"Wake introduced energy")
	check(slab.solid.size==old_solid and pile._bed_query.shape!=slab.solid,"Query resized a real collider")
	pile._mobilise_bed(dt)
	check(pile.bed_wakes==1,"Repeated sweep reactivated an active body")
	print("BED_SWEEP gap=",gap," reach=",reach," wakes=",pile.bed_wakes," v=",chips[0].linear_velocity,
		" w=",chips[0].angular_velocity," hole_parked=",chips[1].settled," remote_parked=",chips[2].settled," failures=",failures)
	site.free()
	quit(int(failures>0))
