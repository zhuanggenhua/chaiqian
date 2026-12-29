extends SceneTree
## Incremental supported frame, constitutive invariants and Jolt handoff.
const Tower = preload("res://office/tower.gd")
const Frame = preload("res://office/floor_frame.gd")
var failures := 0

func check(ok: bool,what: String) -> void:
	if not ok:
		failures += 1
		push_error(what)

func _initialize() -> void:
	call_deferred("_test")

func _bearing_path(dt: float) -> void:
	var site := Tower.new()
	root.add_child(site)
	site.set_physics_process(false)
	var u := site.unit_of[0]
	var seat: Frame.Support = site._standing[u]
	site.columns[0].section = .5
	var solved := site.evaluate()
	var path: Tower.Bearing = solved.paths[u.quadrant]
	var expected: float = path.area-path.demand
	var lost := 0.
	if site.material_network:
		# Independently divide each real donor's reserve over its live perimeter.
		for donor in site.fixed.units:
			if donor==u or donor.level!=0: continue
			var contacts := 0
			var shared := 0
			for id in donor.ids:
				for other in Tower.Domains.neighbors(id):
					if site.unit_of[other]!=donor: contacts += 1
					if site.unit_of[other]==u: shared += 1
			if not shared: continue
			var source: Tower.Bearing = solved.paths[donor.quadrant]
			var contribution := shared*minf(.29*1.38,(source.area-source.demand)/contacts)
			expected += contribution
			if donor==site.unit_of[2]: lost = contribution
	else:
		lost = solved.paths[1].credit
		expected += lost+solved.paths[2].credit
	check(expected>path.area-path.demand and is_equal_approx(seat.budget,expected),
		"Axial yield ignored lateral load sharing")
	for id in site.unit_of[2].ids: site.columns[id].section = 0.
	solved = site.evaluate()
	check(solved.starts[1]==0 and is_equal_approx(seat.budget,expected-lost),
		"Failed neighbour still contributing to compression reserve")
	seat.pose.origin = Vector3.DOWN*.18
	seat.velocity = Vector3.UP*.5
	site._step_supported(dt)
	check(seat.bearing>0. and seat.crush==0.,"Unloading under pressure created permanent damage")
	seat.pose.origin = Vector3.DOWN*.18
	seat.velocity = Vector3.DOWN*.5
	site._step_supported(dt)
	check(seat.crush>0. and seat.crush<=.5*dt+.000001,"Plastic shortening exceeded closing travel")
	site.queue_free()

func _momentum_test() -> void:
	var unit := Tower.Unit.new()
	unit.mass = 8.
	unit.draw = MultiMeshInstance3D.new()
	for speed: float in [1.,.30,.045]:
		var seat := Frame.Support.new(unit)
		seat.impulse_at(seat.pivot+Vector3.RIGHT*2.,Vector3.UP*8.)
		seat.advance(speed/90.)
		check(seat.velocity.is_equal_approx(Vector3.UP),"Impulse scaled by render hit stop")
		check(is_equal_approx(seat.spin.z,2./18.),"Impact lost its moment arm")
		seat.advance(speed/90.)
		check(seat.velocity.is_equal_approx(Vector3.UP),"Impulse delivered twice")
	unit.draw.free()

func _test() -> void:
	_momentum_test()
	var dt := 1./Engine.physics_ticks_per_second
	_bearing_path(dt)
	var strip := Frame.Strip.new()
	strip.direction = Vector3.RIGHT
	var basis := Basis(Vector3.BACK,.4)
	strip.solve(basis,basis,Vector3.ZERO,Vector3.ZERO,Vector3.ZERO,100.,1.,dt)
	check(strip.force.length()<.001 and strip.torque.length()<.001,"Rigid motion generated work")
	strip.solve(Basis.IDENTITY,Basis.IDENTITY,Vector3.DOWN*.7,Vector3.ZERO,Vector3.ZERO,100.,1.,dt)
	check(strip.cracked and not strip.broken and strip.force.y>0. and strip.force.x<0.,"No bridging across sagging slab")
	var work := strip.spent
	for i in 100:
		strip.solve(Basis.IDENTITY,Basis.IDENTITY,Vector3.DOWN*.7,Vector3.ZERO,Vector3.ZERO,100.,1.,dt)
	check(is_equal_approx(strip.spent,work),"Repeated static strain accumulated damage")
	var slopes: Array[float] = []
	for q in [0,1]:
		var t := Tower.new()
		root.add_child(t)
		await physics_frame
		t.set_physics_process(false)
		var a := t.unit_of[8*16+int(q)*2]
		var b := t.unit_of[8*16+(1-int(q))*2]
		var first: Frame.Support = t._standing[a]
		var next: Frame.Support = t._standing[b]
		# A single vertical disturbance. The unforced neighbour can
		# only respond through the transverse plate connections.
		first.velocity = Vector3.DOWN*1.5
		t._strained = true
		for i in 16: t._step_ties(dt)
		var dx := next.offset.length()
		var tilt := next.turn.z
		slopes.append(tilt)
		check(dx>.0001 and absf(tilt)>.00001 and t.releases==0,"Neighbour lacks supported motion")
		check(t.beam_bend>.001 and t.beam_shear>.001,"No strain or bending before failure")
		var pose := next.pose
		var omega := next.spin
		var base := t.unit_of[(1-int(q))*2]
		for id in base.ids: t.columns[id].section=0.
		t._redistribute()
		if t.material_network and t._island_mode:
			check(t._standing.has(b) and t._standing[b]==next and t.releases==1,
					"Bottom damage teleported the connected eighth storey")
			check(next.pose==pose and next.spin==omega,"Re-rooting changed the upper state")
			# Now disconnect the remaining roots. The test below checks
			# the pose, centre-of-mass velocity and spin across that handoff.
			for id in 16: t.columns[id].section=0.
			t._redistribute()
			# Loss of the last root is not an impact. All residual
			# structural rows must already be unsupported. Inject the
			# contact event separately and verify the actual transfer.
			if t.fixed:
				check(t._free_span and t._flight_rows.size()==t.fixed.units.size(),"Root retained after total bearing loss")
				for row in t.fixed.units:
					var support: Tower.FloorFrame.Support = t._standing[row]
					check(t._flight_rows.has(row) and support.axial_load<0.,"Detached row still carries static load")
					support.contact_step = Engine.get_physics_frames()
				t._watch_air_rows()
				check(t._recheck_support,"First contact did not issue a support check")
				t._redistribute()
		var live: Tower.Cluster
		for g in t.clusters:
			if g!=t.fixed and b in g.units: live=g.deck(b)
		check(live!=null and (not t.fixed if t.material_network and t._island_mode else t.releases==1),"Monitored carrier did not hand off on full disconnection")
		if live:
			var body := live.body as RigidBody3D
			var speed := next.speed_at(pose*b.center)
			check((pose*b.center).distance_to(body.position)<.0001,"Position jumped at handoff")
			check(body.basis.is_equal_approx(pose.basis),"Orientation jumped at handoff")
			check(body.angular_velocity.distance_to(omega)<.0001 and body.linear_velocity.distance_to(speed)<.0001,"Handoff reset velocities")
			print("SUPPORTED side=",q," displacement=",dx," rotation=",tilt," transferred_v=",speed.length()," shear=",t.beam_shear)
		t.queue_free()
		await physics_frame
	check(slopes[0]*slopes[1]<0.,"Mirrored loads must reverse the bending direction")
	print("FRAME_RESPONSE failures=",failures)
	quit(int(failures!=0))
