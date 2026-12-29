extends SceneTree
## A single Jolt contact manifold on each fresh office, no scripted damage.
## Launch the same 0.6 cube with slab or carrier mass. Only the first
## contact is admitted, so a later bounce cannot disguise the initial loss.
## The collider is a test weight, not a replacement for the tower geometry.
## --headless --path godot --fixed-fps 90 --script res://tests/impact_ladder.gd
const T = preload("res://office/tower.gd")
var failures := 0
var checks := 0

func check(ok: bool, reason: String) -> void:
	checks += 1
	if not ok:
		push_error(reason)
		failures += 1

func _initialize() -> void:
	call_deferred("_run")

func _trial(s: T, speed: float, along: float, cell: int, carrier := false, retain := false) -> void:
	var t := T.new()
	t._seat_reactions = true
	t._curtain_contact = true
	t.fixed_commit = true
	root.add_child(t)
	s.peers.append(t)
	t.peers.append(s)
	s.connect_tiles()
	t.connect_tiles()
	await physics_frame
	var slab := t.floors[cell]
	var initial := t.fixed.units.size()
	var mass := s.unit_of[cell].mass if carrier else slab.mass
	var b := s._moving_body(mass,1)
	var box := BoxShape3D.new()
	box.size = Vector3.ONE*.6
	PhysicsServer3D.body_add_shape(b.get_rid(),box.get_rid())
	var gap := maxf(.04,speed*.014)
	var face := slab.pos + Vector3.FORWARD*(slab.size.z*.5)
	b.position = face - s.global_position + Vector3.FORWARD*(gap+.30)
	b.linear_velocity = Vector3(along,0.,speed)
	s.add_child(b)
	var arrival := -1
	var peak_j := 0.
	var peak := 0.
	var first_loss := 0.
	var launch := -1
	# Follow the response for four seconds after the contact.
	var contact_steps := 0
	var initial_speed := 0.
	for tick in (1100 if retain else 365):
		await physics_frame
		if b:
			if b.pressure:
				if arrival<0:
					arrival = tick
					initial_speed = b.pressure[0].z
				contact_steps += 1
				for j in range(0,b.pressure.size(),3):
					peak = maxf(peak,b.pressure[j].z)
					peak_j = maxf(peak_j,b.pressure[j+2].length())
				s._drain_pressure(b)
			s._capture_contact(b,false)
			if retain and arrival>=0 and contact_steps==1 and t._socket_loss: first_loss=Array(t._socket_loss).max()
			if not retain and (arrival>=0 or tick>=25):
				b.queue_free()
				b=null
				if arrival<0: break
				if t._socket_loss: first_loss=Array(t._socket_loss).max()
		if t.releases and launch<0: launch=tick
	var standing := t.fixed.units.size() if t.fixed else 0
	var lost := first_loss
	if t._socket_loss: lost=Array(t._socket_loss).max()
	print("LADDER cell=",cell," v=",speed," side=",along," mass=",mass,
			" arrival=",arrival," closing=",peak," points=",t.manifold_count,
			" hits=",t.incoming_hits," peak_j=",peak_j,
			" incident=",t.incident_work," absorbed=",t.storey_work," first_loss=",first_loss,
			" final_loss=",lost," cut=",t.incoming_removed," release_tick=",launch," standing=",standing,
			" crushed=",t.crushed_units," drift=",t.supported_shift)
	check(arrival>=0 and t.manifold_count>0,"Missing Jolt contact")
	check(t.storey_work<=t.incident_work+.001,"Phantom energy")
	if retain:
		print("FOLLOW_CONTACT contacts=",contact_steps," standing=",standing," cut=",t.incoming_removed,
			" impulse=",peak_j," ended=",b.position," target_work=",t.storey_work," motion=",t.supported_shift)
		check(absf(initial_speed-speed)<.03 and peak_j>0. and contact_steps>0,"First physical impact missing")
		check(t.incoming_removed>0 and t.incoming_hits>0 and t.storey_work>0.,"Physical spall and load required")
		check(standing>=initial*3/4 and t.escaped_units==0,"Secondary contacts caused global failure")
		b.queue_free()
		s.peers.clear()
		s._tile_ids.clear()
		s._targets_by_id.clear()
		t.peers.clear()
		t.queue_free()
		await physics_frame
		return
	check(t.incident_work<=.5*mass*speed*speed+.001,"Spent tangential or duplicate kinetic energy")
	check(absf(peak-speed)<.03 and peak_j>0.,"Wrong approach speed or missing impulse")
	if speed<=4.:
		check(t.crushed_units==0 and t.releases==0 and initial==standing,"Minor hit caused progressive collapse")
	if speed>=4.:
		check(t.incoming_removed>0 and t.incoming_hits>0,"Significant impact lost its local material response")
	if speed>=9.:
		check(t.storey_work>0. and first_loss>0.,"Heavy impact failed to load the joint")
	if speed<=2.:
		check(t.storey_work==0. and first_loss==0. and lost==0. and t.incoming_removed==0,"Light contact broke support")
	s.peers.clear()
	s._tile_ids.clear()
	s._targets_by_id.clear()
	t.peers.clear()
	t.queue_free()
	await physics_frame

func _run() -> void:
	var ground := StaticBody3D.new()
	var pad := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(400.,1.,400.)
	pad.shape = box
	pad.position.y = -.5
	ground.add_child(pad)
	root.add_child(ground)
	var s := T.new()
	s._seat_reactions = true
	s.fixed_commit = true
	s.position = Vector3(2.5,0.,-37.5)
	root.add_child(s)
	s.set_physics_process(false)
	await _trial(s,.9,sqrt(22.*22.-.9*.9),17)
	for v: float in [.9,2.,4.,9.,22.]:
		await _trial(s,v,0.,17)
	for v: float in [.9,2.,4.,9.]:
		await _trial(s,v,0.,17,true)
	for v: float in [4.,9.]:
		await _trial(s,v,0.,17,true,true)
	s.queue_free()
	await physics_frame
	print("IMPACT_LADDER checks=",checks," failures=",failures)
	quit(int(failures!=0))

