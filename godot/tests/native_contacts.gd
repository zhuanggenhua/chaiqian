extends SceneTree
## Feed the exact same Jolt manifold to both implementations before the
## world can advance. Exercise resting, sliding, rotating and fast hits.
const Native = preload("res://office/native_frame.gd")
const Body = preload("res://office/cluster_body.gd")

class Witness extends Body:
	var failures := 0
	var samples := 0
	var manifold := 0
	var strikes := 0
	var crushed := 0
	var seats := 0
	var routed := 0
	var multi_route := 0
	var sliding := 0
	var batches := 0

	func check_stream(state: PhysicsDirectBodyState3D) -> void:
		var baseline := signature()
		var points := pressure.duplicate()
		pressure.clear()
		contact_kernel.sample_deck(state,-get_instance_id())
		var packet: PackedVector3Array = contact_kernel.solve(PackedVector3Array([Vector3(-50,0,0)]))
		if packet.size()<2:
			failures += 1
			return
		accept_stream(packet,2,int(packet[1].x))
		if baseline!=signature() or pressure!=points:
			if not failures: push_error("Sparse deck readback changed a contact or pressure row")
			failures += 1
		batches += 1

	func check_routes(state: PhysicsDirectBodyState3D) -> void:
		var native: PackedVector3Array = contact_kernel.contacts(state,6)
		if native[7].x>0.:
			var index := int(native[0].z)
			var j := state.get_contact_impulse(index)
			var n := state.get_contact_local_normal(index)
			if native[7].y!=absf(j.dot(n)) or n!=native[8]:
				push_error("Strike impulse crossed a contact or included tangential friction")
				failures += 1
			if j.length()>native[7].y+.001: sliding += 1
		var expected := []
		for i in ordered_contacts(state,state.get_contact_count()):
			var axis := state.get_contact_local_normal(i)
			var v := state.get_contact_local_velocity_at_position(i)-state.get_contact_collider_velocity_at_position(i)
			var impulse := absf(axis.dot(state.get_contact_impulse(i)))
			if -v.dot(axis)>.01 and impulse>=.001:
				expected.append([i,-v.dot(axis),axis*(-impulse)])
		if native.size()!=9+expected.size()*2:
			failures += 1
			return
		if expected.size()>1: multi_route += 1
		for k in expected.size():
			var row := native[9+k*2]
			var e: Array = expected[k]
			if row.x!=e[0] or row.y!=e[1] or native[10+k*2]!=e[2]:
				if not failures: push_error("Pressure row lost original Jolt point or order")
				failures += 1
			routed += 1

	func signature() -> Array:
		var result := [contact,contact_speed,max_impulse,strike_speed,bearing,crush_speed,crush_impulse]
		if contact_speed>0. or not loose_contact:
			result.append_array([hit_at,hit_normal])
		if bearing: result.append(bearing_at)
		if crush_speed>0.: result.append_array([crush_at,crush_normal])
		if strike_speed>0.: result.append_array([strike_id,strike_shape,strike_at,strike_normal,strike_approach,strike_impulse])
		return result

	func read_manifold(state: PhysicsDirectBodyState3D) -> void:
		pressure.clear()
		super(state)
		if not loose_contact and armed: check_stream(state)
		if not contact: return
		if not loose_contact: check_routes(state)
		var result := signature()
		samples += 1
		if state.get_contact_count()>1: manifold += 1
		if strike_speed>0.: strikes += 1
		if crush_speed>0.: crushed += 1
		if bearing: seats += 1
		contact_speed = 0.
		max_impulse = 0.
		strike_speed = 0.
		crush_speed = 0.
		crush_impulse = 0.
		bearing = false
		_script_contacts(state,state.get_contact_count())
		var original := signature()
		if original!=result:
			if not failures: push_error("manifold diverged %s / %s"%[original,result])
			failures += 1

func _initialize() -> void:
	call_deferred("_run")

func _run() -> void:
	var kernel = Native.create()
	if not kernel or not kernel.has_method("contacts"):
		push_error("Native contact reducer unavailable")
		quit(1)
		return
	var ground := StaticBody3D.new()
	var slab := BoxShape3D.new()
	slab.size = Vector3(60,1,60)
	PhysicsServer3D.body_add_shape(ground.get_rid(),slab.get_rid())
	ground.position.y = -.5
	root.add_child(ground)
	var gid := ground.get_instance_id()
	kernel.solve(PackedVector3Array([Vector3(-49,0,3),Vector3(gid&4194303,(gid>>22)&4194303,gid>>44)]))
	var block := BoxShape3D.new()
	block.size = Vector3(1.2,.7,1.6)
	var group: Array[Witness] = []
	for i in 24:
		var w := Witness.new()
		w.contact_kernel = kernel
		w.foreign_tiles[gid] = 3
		w.loose_contact = bool(i&1)
		w.armed = not bool(i&2)
		w.max_contacts_reported = 16
		PhysicsServer3D.body_add_shape(w.get_rid(),block.get_rid())
		w.position = Vector3((i%6-3)*4.,1.7+.1*i,(i/6-2)*4.)
		w.linear_velocity = Vector3(float(i%4),-8.-.5*i,0.)
		if i%3: w.angular_velocity = Vector3(.6*i,0.,2.)
		group.append(w)
		root.add_child(w)
	for tick in 145: await physics_frame
	var values := [0,0,0,0,0,0]
	var routed := 0
	var multi := 0
	var sliding := 0
	var batches := 0
	for w in group:
		batches += w.batches
		routed += w.routed
		multi += w.multi_route
		sliding += w.sliding
		values[0] += w.samples
		values[1] += w.manifold
		values[2] += w.strikes
		values[3] += w.crushed
		values[4] += w.seats
		values[5] += w.failures
	for i in 5:
		if not values[i]: values[5] += 1
	print("DECK_BATCH samples=",batches)
	if not routed or not multi or not batches: values[5] += 1
	print("CONTACT_ROUTES points=",routed," multi_point_batches=",multi," sliding_hits=",sliding)
	print("CONTACTS samples=%s multiple=%s strikes=%s crushes=%s seats=%s failures=%s"%values)
	quit(int(values[5]!=0))
