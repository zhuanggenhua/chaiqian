extends SceneTree
## Same small Jolt test with and without --seat-reactions. The support
## moves into a free cube. No external work is applied to the cube.
const T = preload("res://office/tower.gd")
var failures := 0
var checks := 0

func check(ok: bool,reason: String) -> void:
	checks += 1
	if not ok:
		failures += 1
		push_error(reason)

func _initialize() -> void:
	call_deferred("_run")

func _run() -> void:
	var t := T.new()
	t.position = Vector3(4.,0.,-37.5)
	root.add_child(t)
	t.set_physics_process(false)
	var slab := t.floors[0]
	var seat: T.FloorFrame.Support = t._standing[t.unit_of[0]]
	var id := seat.tile.get_instance_id()
	var enabled := t._seat_reactions
	if T.FloorFrame.Support.compose_rotation:
		var turning := T.FloorFrame.Support.new(t.unit_of[16])
		var second := T.FloorFrame.Support.new(t.unit_of[32])
		turning.turn = Vector3.RIGHT*deg_to_rad(15.)
		second.turn = Vector3.FORWARD*.31
		turning.advance(0.)
		second.advance(0.)
		var relative := turning.pose.basis.transposed()*second.pose.basis
		var start := turning.pose.basis
		turning.spin = Vector3.UP
		second.spin = turning.spin
		for i in 90:
			turning.advance(1./90.)
			second.advance(1./90.)
		var actual := turning.pose.basis*start.transposed()
		check((actual.x-Basis(Vector3.UP,1.).x).length()<.00002,"World spin was integrated about a tilted axis")
		var after := turning.pose.basis.transposed()*second.pose.basis
		check((relative.x-after.x).length()+(relative.y-after.y).length()<.00003,"Common world spin bent a connected pair")
		check((turning.pose*turning.pivot-turning.pivot).length()<.00001,"Rotation changed the material pivot")
	var b := t._moving_body(6.,1)
	b.gravity_scale = 0.
	b.can_sleep = false
	var box := BoxShape3D.new()
	box.size = Vector3.ONE*.3
	PhysicsServer3D.body_add_shape(b.get_rid(),box.get_rid())
	b.position = slab.pos+Vector3.FORWARD*(slab.size.z*.5+.22)
	t.add_child(b)
	for i in 3: await physics_frame
	check(not b.contact,"Initial overlap with the witness")
	check(t._targets_by_id.has(id)==enabled,"Wrong local target registration")
	if enabled:
		var yaw := Basis(Vector3.UP,.003)
		seat.pose = Transform3D(yaw,seat.pivot-yaw*seat.pivot)
		T._sync_seat(seat,t.fixed.body.position)
		if seat.resident and t._drive_seats:
			check((seat.tile as T.Body).angular_velocity.y>.26,"Driven yaw not submitted")
			await physics_frame
		check(seat.tile.basis.is_equal_approx(yaw),"Pure twist was skipped "+str(seat.tile.basis))
		seat.pose = Transform3D.IDENTITY
		T._sync_seat(seat,t.fixed.body.position)
	var peak := 0.
	for i in 14:
		if i<6:
			seat.pose = Transform3D(Basis.IDENTITY,Vector3.FORWARD*(i+1)*.03)
			seat.offset = seat.pose.origin
			if enabled: T._sync_seat(seat,t.fixed.body.position)
			else: seat.tile.position = seat.pivot+seat.offset-t.fixed.body.position
		await physics_frame
		peak = maxf(peak,b.crush_speed)
		if not b.pressure: continue
		var before := b.linear_velocity
		t._seat_motion.clear()
		var dt := 1./Engine.physics_ticks_per_second
		var bounds := t._peer_region(dt)
		check(bounds==t._peer_region(dt) and t._sweep_boxes.size()==t._standing.size(),"Inconsistent same-step sweep")
		for swept: AABB in t._sweep_boxes:
			check(bounds.grow(.001).encloses(swept),"Receiver excluded from site bounds")
		var initial := seat.velocity
		t._drain_pressure(b)
		var after := seat.velocity
		if after!=initial:
			check(t._sweep_epoch==-1,"Contact did not invalidate the receiver snapshot")
			var current := t._peer_region(dt)
			check(current.grow(.001).encloses(t._sweep_support(seat,dt)),"Reused a stale sweep after the first contact")
		t._drain_pressure(b)
		check(seat.velocity==after and b.pressure.is_empty(),"Consumed the manifold twice")
		check(b.linear_velocity==before,"Repeated Jolt's impulse on the free body")
	check(t.manifold_count==0 and t.storey_work==0. and t.incoming_hits==0,"Local reaction billed to another building")
	check(T._seat_impulse(-1.,10.,.5,.5)==0.,"Separating contact did work")
	check(T._seat_impulse(2.,10.,.5,.5)==2.,"Effective mass bound missing")
	check(T._seat_impulse(2.,.1,.5,.5)==.1,"Exceeded the reported impulse")
	if enabled:
		check(peak>2. and peak<3.5,"Support motion was missing or doubled")
		check(t.local_impulse>0. and seat.velocity.z>0.,"No reciprocal load on the supported side")
		check(b.linear_velocity.z< -1.,"Kinematic surface did not push the free body")
	if enabled and t._drive_seats and t._seat_bodies:
		# A controlled body is delayed at a time of impact. Its next
		# command must come from the two physics targets, not from lag.
		var deck := seat.tile as T.Body
		var prior := seat.proxy.translated_local(seat.mount_origin)
		deck.transform = prior.translated(Vector3.UP*1.5)
		seat.pose = seat.proxy.translated(Vector3.DOWN*.02)
		T._sync_seat(seat,t.fixed.body.position)
		check(absf(deck.linear_velocity.y+1.8)<.0005,"Position error fed into the impact drive")
		check(deck.transform.is_equal_approx(prior),"Previous structural pose was not restored")
		var suspended := T.FloorFrame.Support.new(t.unit_of[16])
		suspended.velocity = Vector3(2.,-8.,0.)
		suspended.offset.y = -suspended.pivot.y-.02
		suspended.advance(0.)
		var corner := suspended.pivot+Vector3(1.,0.,1.)
		suspended.ground_contact(PackedVector3Array([corner]),0.,0.)
		var contact := suspended.pose*corner
		check(contact.y>=-.0001 and suspended.speed_at(contact).y>-.001,"Hanging corner penetrated ground")
		check(suspended.spin.length()>.01 and suspended.velocity.y<0. and suspended.velocity.x==2.,"Ground did not produce eccentric reaction")
		var sliding := T.FloorFrame.Support.new(t.unit_of[16])
		sliding.offset.y = -sliding.pivot.y
		sliding.advance(0.)
		sliding.velocity = Vector3(3.,-2.,4.)
		var centre := PackedVector3Array([sliding.pivot])
		sliding.ground_contact(centre,0.,.63)
		check(sliding.velocity.distance_to(Vector3(2.244,0.,2.992))<.0001,"Diagonal slip exceeded the combined friction disk")
		sliding.velocity = Vector3(.1,-1.,.2)
		sliding.ground_contact(centre,0.,.63)
		check(sliding.velocity.length()<.0001,"Sticking contact kept sliding")
		sliding.velocity = Vector3(1.,1.,.1)
		sliding.ground_contact(centre,0.,.63)
		check(sliding.velocity==Vector3(1.,1.,.1),"Separating contact lost speed")
	# A last non-structural fixture must not ride a different bay until
	# that bay tears off. It leaves exactly once with the local twist.
	var bay := t.unit_of[18]
	var joint: T.FloorFrame.Support = t._standing[bay]
	var sample: T.Part
	for p in bay.parts:
		if p.cell==18 and p.fitting:
			sample = p
			break
	check(sample!=null,"No steel fitting in fixture bay")
	if sample:
		joint.velocity = Vector3(1.,-1.,3.)
		joint.spin = Vector3(0.,0.,.3)
		sample.wall = T.WallAnchor.new()
		sample.wall.held = true
		t.hide_part(t.floors[18])
		t._weigh_cut(t.fixed,bay)
		check(sample.alive,"Cutting the slab also removed trim still held at its post")
		var point := bay.motion*sample.deformed_point(sample.pos+sample.centroid)
		var volume := sample.bounds.get_volume()*sample.fraction
		var mass := sample.mass*sample.fraction
		t.hide_part(t.columns[18])
		var credit := t.salvage
		t._weigh_cut(t.fixed,bay)
		t._weigh_cut(t.fixed,bay)
		var seen := 0
		for req in t.pile._requests:
			if req.seed_id!=sample.id: continue
			seen += 1
			check(is_equal_approx(req.carried_mass,mass),"Loose fitting acquired mass on release")
			check(is_equal_approx(req.size.x*req.size.y*req.size.z,volume),"Loose fitting volume changed")
			check(req.pose.origin.is_equal_approx(point) and req.v.is_equal_approx(joint.speed_at(point)) and req.w==joint.spin,"Fitting lost its pose or velocity")
		check(seen==1 and not sample.alive and is_equal_approx(t.salvage,credit),"Missing or duplicated loose fitting or award")
	print("SEAT_REACTIONS enabled=",enabled," calls=",t.local_reactions," reaction=",t.local_impulse,
		" peak_speed=",peak," cube_vz=",b.linear_velocity.z," seat_vz=",seat.velocity.z,
		" checks=",checks," failed=",failures)
	t.queue_free()
	await physics_frame
	quit(int(failures>0))
