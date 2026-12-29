extends SceneTree
## Custom template --headless --fixed-fps 90 --script res://tests/office_jolt.gd
## Exercise two independent World3Ds, one with a shared listener. Probe both
## sides of shape reporting: our own compound and an unreported collider.
var bridge: Object
var failures := 0
var shapes: Array[BoxShape3D] = []

func _initialize() -> void:
	call_deferred("_run")

func _check(condition: bool, detail: String) -> void:
	if condition: return
	failures += 1
	push_error(detail)

func _boxes(body: PhysicsBody3D, dims: Vector3, split: float) -> void:
	var shape := BoxShape3D.new()
	shape.size = dims
	shapes.append(shape)
	for x in ([-split,split] if split else [0.]):
		PhysicsServer3D.body_add_shape(body.get_rid(),shape.get_rid(),Transform3D(Basis.IDENTITY,Vector3.RIGHT*x))

func _dynamic(site: Node3D, pos: Vector3, dims: Vector3, mass: float, kind: int, split := 0.) -> RigidBody3D:
	var body := RigidBody3D.new()
	body.position = pos
	body.mass = mass
	body.continuous_cd = true
	body.max_contacts_reported = 32
	# The ground uses its default mask 1. Its one-sided filter on a
	# layer-4 chip must not suppress support for the dynamic participant.
	body.collision_layer = 4 if kind==1 else 1
	body.collision_mask = 5
	_boxes(body,dims,split)
	if kind: _check(bridge.tag(body.get_rid(),kind),"failed to tag before tree entry")
	site.add_child(body)
	return body

func _scene(parent: Node, enabled: bool, merge: bool) -> Array:
	var site := Node3D.new()
	parent.add_child(site)
	var space := site.get_world_3d().space
	_check(bridge.connect_space(space),"space connection failed")
	if enabled: _check(bridge.connect_space(space),"second owner failed")
	_check(bridge.set_options(space,enabled,merge),"option setup failed")
	var ground := StaticBody3D.new()
	ground.position.y = -.5
	_boxes(ground,Vector3(10,1,10),0.)
	site.add_child(ground)
	var chip := _dynamic(site,Vector3(0,.09,0),Vector3(.42,.18,.38),.000071,1)
	_dynamic(site,Vector3(0,1.34,0),Vector3(2.4,.32,2.4),6.,2)
	var compound := _dynamic(site,Vector3(-3,.15,0),Vector3(.4,.3,.4),1.,1,.65)
	# Two coplanar boxes belonging to different parts of a static body.
	# Reduction on a reporting single shape may collapse the OTHER IDs.
	var seam := StaticBody3D.new()
	seam.position = Vector3(10,-.5,0)
	_boxes(seam,Vector3(.9,1,1),.7)
	site.add_child(seam)
	var wide := _dynamic(site,Vector3(10,.15,0),Vector3(2.8,.3,.72),1.,1)
	return [space,site,chip,compound,wide]

func _mask(body: RigidBody3D, local: bool) -> int:
	var state := PhysicsServer3D.body_get_direct_state(body.get_rid())
	var mask := 0
	for i in state.get_contact_count():
		var index := state.get_contact_local_shape(i) if local else state.get_contact_collider_shape(i)
		if index>=0 and index<=1: mask |= 1<<index
	return mask

func _check_refit(active: Array,control: Array) -> void:
	var body: RigidBody3D = active[3]
	var other: RigidBody3D = control[3]
	var kernel = preload("res://office/native_frame.gd").create()
	var before: Dictionary = bridge.counters(active[0])
	var center := Vector3(2,.4,-1)
	var packet := PackedVector3Array([Vector3(-12,1,-1)])
	for x in [-.59,.81]:
		var axis := Basis(Vector3.UP,x*.38)
		var point := center+Vector3(x,.02,0.)
		packet.append_array(PackedVector3Array([point,axis.x,axis.y,axis.z,Vector3(.4,.3,.4)]))
		PhysicsServer3D.body_set_shape_transform(other.get_rid(),int(x>0.),Transform3D(axis,point-center))
	_check(kernel.refit_body(body.get_rid(),center,packet)==2,"missing slot updates")
	var after: Dictionary = bridge.counters(active[0])
	for slot in 2:
		var l := PhysicsServer3D.body_get_shape_transform(body.get_rid(),slot)
		var r := PhysicsServer3D.body_get_shape_transform(other.get_rid(),slot)
		_check(l==r,"mismatched compound shape slot")
	var a := PhysicsServer3D.body_get_direct_state(body.get_rid())
	var b := PhysicsServer3D.body_get_direct_state(other.get_rid())
	_check(a.inverse_mass==b.inverse_mass and a.inverse_inertia.is_equal_approx(b.inverse_inertia),"mismatched mass or inertia")
	var batch := OS.get_environment("CQ_BATCH_SHAPES")!="0"
	_check(after.slots_total-before.slots_total==(2 if batch else 0) and after.commits_total-before.commits_total==int(batch),"compound should be committed exactly once")
	print("OFFICE_REFIT slots=",after.slots_total-before.slots_total," commits=",after.commits_total-before.commits_total)

func _run() -> void:
	if not Engine.has_singleton("OfficeJolt"):
		push_error("Requires the OfficeJolt custom template")
		quit(1)
		return
	bridge = Engine.get_singleton("OfficeJolt")
	var merge := "--native-merge" in OS.get_cmdline_user_args()
	var view := SubViewport.new()
	view.world_3d = World3D.new()
	root.add_child(view)
	var active := _scene(root,true,merge)
	var control := _scene(view,false,false)
	_check(active[0]!=control[0],"worlds accidentally shared one space")
	# Publish roles registered before tree entry before the first collision.
	bridge.finish_step(active[0])
	bridge.finish_step(control[0])
	var first: int = bridge.counters(active[0]).steps
	var second: int = bridge.counters(control[0]).steps
	var local := Vector2i.ZERO
	var other := Vector2i.ZERO
	for step in 90:
		await physics_frame
		bridge.finish_step(active[0])
		bridge.finish_step(active[0])
		bridge.finish_step(control[0])
		# Both shape IDs must occur on the same step, not by taking the
		# union of two different, individually ambiguous contacts.
		local.x = maxi(local.x,_mask(active[3],true))
		local.y = maxi(local.y,_mask(control[3],true))
		other.x = maxi(other.x,_mask(active[4],false))
		other.y = maxi(other.y,_mask(control[4],false))
	var a: Dictionary = bridge.counters(active[0])
	var b: Dictionary = bridge.counters(control[0])
	print("OFFICE_JOLT active=",a," control=",b," local=",local," collider=",other)
	_check(a.owners==2 and b.owners==1 and a.tags==4 and b.tags==4,"owner or tag leakage")
	_check(a.steps-first==90 and b.steps-second==90,"duplicate finish or lost step")
	_check(a.modified>0 and b.modified==0 and a.added>0 and b.added>0,"missing or cross-space contact changes")
	_check(a.merged==(2 if merge else 0) and b.merged==0,"compound body or unrelated world opted into reduction")
	_check(local==Vector2i(3,3),"lost a reporting body's shape ID")
	_check(other==Vector2i(3,3),"lost a collider shape ID at a coplanar seam")
	_check_refit(active,control)
	bridge.disconnect_space(active[0])
	_check(bridge.counters(active[0]).owners==1,"detached while still owned")
	_check(bridge.tag(active[2].get_rid(),0),"failed to clear role")
	_check(bridge.set_options(active[0],true,false),"failed to restore manifold flags")
	a = bridge.counters(active[0])
	_check(a.tags==3 and a.merged==0,"tag or manifold flag leaked")
	bridge.disconnect_space(active[0])
	_check(not bridge.counters(active[0]).connected and bridge.counters(control[0]).connected,"incorrect teardown")
	var witness := _dynamic(active[1],Vector3(-3,.15,3),Vector3(.4,.3,.4),1.,0,.65)
	var restored := 0
	for step in 8:
		await physics_frame
		bridge.finish_step(control[0])
		restored |= _mask(witness,true)
	_check(restored==3,"original listener did not resume reporting after detach")
	bridge.disconnect_space(control[0])
	print("OFFICE_JOLT_END merge=",merge," failures=",failures)
	quit(int(failures!=0))
