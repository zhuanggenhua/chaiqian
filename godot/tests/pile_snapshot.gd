extends SceneTree
## Compare the motion consumed by picking, fracture and settlement against
## the actual Jolt bodies. Compare --node-pile, defaults and --lazy-pile
## at 90 Hz. All three traces should describe the same rigid motion.
const Pile = preload("res://office/pile.gd")
const Native = preload("res://office/native_frame.gd")
var failures := 0
var checks := 0
var trace := PackedVector3Array()

class Protected:
	var by_id := {}

func _initialize() -> void:
	call_deferred("_run")

func check(condition: bool,label: String) -> void:
	checks += 1
	if condition: return
	failures += 1
	if failures<6: push_error(label)

func _inspect(pile: Pile,p: Pile.Piece) -> void:
	var state := PhysicsServer3D.body_get_direct_state(p.get_rid())
	if not state:
		check(false,"Lost the active RID")
		return
	var motion := pile._motion(p)
	check(p.global_transform.is_equal_approx(state.transform),"Piece pose does not match Jolt")
	check(motion[1].is_equal_approx(state.linear_velocity),"Stale linear velocity")
	check(motion[2].is_equal_approx(state.angular_velocity),"Stale angular velocity")
	check((motion[0].y>0.)==state.sleeping,"Stale sleep state")
	var point := p.position+Vector3(.1,.1,.12)
	var expected := state.linear_velocity+state.angular_velocity.cross(point-p.position)
	check(pile._contact(p,point,Vector3.UP).velocity.is_equal_approx(expected),"Stale impact velocity")
	trace.append_array(PackedVector3Array([p.position,p.basis.x,p.basis.y,p.basis.z,motion[1],motion[2]]))

func _run() -> void:
	var ground := StaticBody3D.new()
	var shape := CollisionShape3D.new()
	shape.shape = BoxShape3D.new()
	shape.shape.size = Vector3(220.,1.,220.)
	shape.position.y = -.5
	ground.add_child(shape)
	root.add_child(ground)
	var pile := Pile.new()
	pile.position = Vector3(17.,0.,-10.)
	root.add_child(pile)
	pile.kernel = Native.create()
	pile.prepare_stream()
	var snapshot := "--node-pile" not in OS.get_cmdline_user_args()
	check(pile._stream and pile._snapshot==snapshot,"Requested capture path unavailable")
	var lazy := snapshot and "--lazy-pile" in OS.get_cmdline_user_args() and "--legacy-draw" not in OS.get_cmdline_user_args()
	check(pile._lazy==lazy,"Requested publication mode unavailable")
	pile.deposited = 1
	pile._rng.seed = 4512
	var size := Vector3(1.2,.5,.65)
	pile._spawn(Transform3D(Basis.IDENTITY,Vector3(1.,4.,-3.)),size,Pile.METAL,
		Vector3(.6,2.,1.4),Vector3(2.,.2,.4),0,false)
	# Hold a private test reference so the public exposure guard does not
	# turn off deferred writes before we have exercised them.
	var p: Pile.Piece = pile._pool[0] if lazy else pile.pool[0]
	var rid := p.get_rid()
	for i in 56:
		await physics_frame
		if lazy and i==6:
			var state := PhysicsServer3D.body_get_direct_state(rid)
			check(pile._lazy and not p.global_transform.is_equal_approx(state.transform),"Airborne pose was eagerly published")
			var center := pile.to_local(state.transform.origin)
			var hit := pile.ray(center+Vector3.UP*2.,Vector3.DOWN)
			check(hit.get("piece_id",0)==p.get_instance_id() and p.global_transform.is_equal_approx(state.transform),"Ray did not pull the latest snapshot")
		if lazy and i==10:
			check(pile.has_fast_piece(0.,.01) and pile.active_count()==1,"Flight check lost the active piece")
		_inspect(pile,p)
		if i==22:
			var ray := pile.ray(p.position+Vector3.UP*2.,Vector3.DOWN)
			check(ray.get("piece_id",0)==p.get_instance_id(),"Picking lost a moving piece")
			check(pile.hit(p.position,.9,Vector3.RIGHT)==1,"Impulse missed moving metal")
	for i in 600:
		await physics_frame
		if p.settled: break
	check(p.settled and p.support_id==ground.get_instance_id(),"Missing genuine support")
	check(pile._snapshot_request(0,-3)[0].y==0.,"Parked body retained a live snapshot")
	check(pile.hit(p.position,1.,Vector3.UP)==1 and not p.settled and p.get_rid()==rid,"Failed to wake the same piece")
	for i in 14:
		await physics_frame
		if lazy and i==7:
			check(pile._lazy and pile.pieces[0]==p and not pile._lazy,"Retained array did not pin continuous updates")
		if lazy and i>=7:
			check(p.global_transform.is_equal_approx(PhysicsServer3D.body_get_direct_state(rid).transform),"Retained reference is stale")
		_inspect(pile,p)
	pile.protect_walls(Protected.new())
	check(pile._snapshot_request(0,-3)[0].y==0.,"Late wall retained a compact record")
	for i in 32:
		await physics_frame
		if p.settled: break
		_inspect(pile,p)
	check(p.get_rid()==rid,"Late protection replaced the active body")
	var uid := p.get_instance_id()
	pile.free()
	await physics_frame
	check(not is_instance_id_valid(uid),"Exit leaked a piece")
	print("SNAPSHOT mode=",snapshot," checks=",checks," trace=",hash(trace)," failures=",failures," lazy=",lazy)
	quit(int(failures!=0))
