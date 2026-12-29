extends SceneTree
const Tower=preload("res://office/tower.gd")
const Link = preload("res://office/material_link.gd")
var failures := 0

func check(ok: bool,what: String) -> void:
	if ok: return
	push_error(what)
	failures += 1

func _materials() -> void:
	var foot := Link.Compression.new()
	foot.capacity = 100.
	var elastic := foot.reaction(.02)
	check(elastic>0. and foot.spent==0.,"Elastic contact spent plastic travel")
	var loaded := foot.reaction(.23)
	var spent := foot.spent
	check(loaded>0. and spent>0. and not foot.broken,"Column did not yield")
	for step in 180: foot.reaction(.23)
	check(foot.spent==spent and foot.reaction(-.2)==0. and foot.shortening>0.,"Static load consumed travel or open contact pulled")
	check(foot.reaction(.6)==0. and foot.broken and foot.reaction(.02)==0.,"Crushed contact healed")
	var edge := Link.Strand.new()
	check(edge.tension(.05,1.)>0. and edge.cracked and not edge.broken,"Crack released a live strand")
	check(edge.tension(.18,1.)>0. and edge.slack>0. and edge.tension(.05,1.)==0.,"Unloading must leave slack")
	check(edge.tension(1.,1.)==0. and edge.broken,"Overextended strand survived")
	var hinge := Link.Hinge.new()
	var a := Vector3.RIGHT*.02
	check(hinge.moment(a,100.,1.).x<0. and hinge.rest==Vector3.ZERO,"Elastic bending failed")
	hinge.moment(a*6.,100.,1.)
	var residual := hinge.rest
	check(residual.x>0. and hinge.spent>0. and hinge.moment(residual,100.,1.).is_zero_approx(),"No permanent bend")
	check(hinge.moment(a*45.,100.,1.).is_zero_approx() and hinge.broken,"Yield travel cannot be unlimited")
	print("LAWS compression=",spent," slack=",edge.slack," residual=",residual)

func _initialize() -> void: call_deferred("_run")
func _moving_pair() -> void:
	var t := Tower.new()
	root.add_child(t)
	await physics_frame
	t.set_physics_process(false)
	# Isolate two bodies in flight. The fixture imposes a known closure
	# in a single interface and compares total momentum with free fall.
	var pair: Array[Tower.Cluster] = []
	for id in [0,16]:
		var section := Tower.Cluster.new()
		section.units.append(t.unit_of[id])
		section.measure()
		t.clusters.append(section)
		t._mount(section,Transform3D(Basis.IDENTITY,Vector3(70.,float(id),0.)),Vector3.ZERO,Vector3.ZERO)
		pair.append(section)
	var a := pair[0]
	var b := pair[1]
	var foot := t._seat(t.unit_of[16],t.columns[16],1.,b.mass*t._gravity*.5)
	foot.support = t.unit_of[0]
	foot.anchor = foot.sole+Vector3.UP*16.05
	foot.landing = true
	t._step_feet({foot.support:a,foot.unit:b})
	await physics_frame
	var lower: float = a.body.linear_velocity.y
	var upper: float = b.body.linear_velocity.y
	var mean := (a.mass*lower+b.mass*upper)/(a.mass+b.mass)
	var tick := t._gravity/Engine.physics_ticks_per_second
	print("PAIR lower=",lower," upper=",upper," average=",mean," free_fall=",-tick)
	check(lower< -tick and upper> -tick and absf(mean+tick)<.0005,"Internal reactions must conserve linear momentum")
	t.queue_free()
	await physics_frame

func _run() -> void:
	_materials()
	await _moving_pair()
	for village in [false,true]:
		var t := Tower.new()
		t.village = village
		root.add_child(t)
		await physics_frame
		t.set_physics_process(false)
		var base = t.unit_of[0]
		# Apply a reaction on one fixed floor. A lower floor in the same
		# path must carry it while the adjoining path remains unchanged.
		var upper: Tower.Unit = t.unit_of[32]
		var before: Array = t.evaluate().paths
		t._receive(upper,upper.mass*t._gravity)
		var after: Array = t.evaluate().paths
		check(after[0].demand>before[0].demand and after[1].demand==before[1].demand,"Forces did not feed back along the correct path")
		t._reactions.clear()
		for id in base.ids: t.columns[id].section=.28
		t._redistribute()
		var count := 0
		for id in base.ids:
			if t.columns[id].alive: count += 1
		var g: Tower.Cluster=t.clusters[1]
		var b:=g.body as Tower.Body
		print("RELEASE village=",village," lost_posts=",4-count," groups=",t.dynamic_count()," velocity=",b.linear_velocity," w=",b.angular_velocity)
		check(count==base.ids.size() and t.dynamic_count()==1,"Pre-cut stack or removed residual sections")
		check(b.linear_velocity.is_zero_approx() and b.angular_velocity.is_zero_approx(),"Release injected motion")
		check(b.gravity_scale==1. and not b.lock_rotation and not b.axis_lock_angular_x and not b.axis_lock_angular_z,"Artificial restraint")
		if not village:
			if t.material_network and t._island_mode:
				check(g.units.size()==1 and t._standing.has(upper),"Single weak seat released the shaft")
				# A multi-deck split needs a disconnected island. Open
				# the remaining ground contacts for this second fixture.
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
				var island: Tower.Cluster
				for candidate in t.clusters:
					if candidate!=g and candidate.decks.size()>3:
						island=candidate
						break
				check(island!=null and not t.fixed,"No disconnected stack for the split check")
				if not island:
					t.queue_free()
					continue
				g=island
				b=g.body
			b.linear_velocity=Vector3.ZERO
			b.angular_velocity=Vector3.ZERO
			t._split(g,g.lo+2,-1,0.,g.center+Vector3.RIGHT)
			var lower: Tower.Cluster=t.clusters[-2]
			var higher: Tower.Cluster=t.clusters[-1]
			print("REST_SPIN ",lower.body.angular_velocity.length()," ",higher.body.angular_velocity.length())
			check(lower.body.angular_velocity.is_zero_approx() and higher.body.angular_velocity.is_zero_approx(),"Split added angular velocity")
			lower.body.transform=Transform3D(Basis(Vector3.RIGHT,1.2),lower.body.position)
			lower.body.angular_velocity=Vector3.ZERO
			lower.body.linear_velocity=Vector3.ZERO
			lower.sync()
			lower.body.contact=true
			lower.body.hit_at=lower.body.position
			var broke:=false
			for i in 90:
				if t._check_motion(lower,1./90.):
					broke=true
					break
			print("STATIC_SIDE failed_at_rest=",broke)
			check(not broke,"Stationary body broke on a timer")
		else:
			# Translate the supported end without a worker or a direct hit.
			# The same member is shortened, remains pickable and unloads.
			var part := t.columns[base.ids[0]]
			var top := part.pos+Vector3.UP*part.size.y*.5
			var sole := top-Vector3.UP*part.size.y
			b.position.y -= .18
			g.sync()
			t._step_ties()
			check(part.alive and part.shortening>.1 and is_equal_approx(part.shortening,.18) and t.compression_work>0.,"No progressive shortening")
			check(part.deformed_point(top).is_equal_approx(top) and part.rest_point(part.deformed_point(sole)).is_equal_approx(sole),"Shortening geometry drift")
			var start := g.pose*(sole+Vector3.UP*.04)
			var ray := t.ray(start,Vector3.UP)
			var ball := t.sweep_ball(start,Vector3.UP*.35,.02)
			check(ray.get("part")==part and ball.get("part")==part and ray.at.distance_to(start)>.1,"Ray or sweep hit uncompressed geometry")
			var work := t.compression_work
			b.position.y += .18
			g.sync()
			t._step_ties()
			check(part.shortening>0. and part.shortening<.18 and t.compression_work==work,"Unloading did not preserve the permanent set")
			print("MEMBER peak=",t.peak_shortening," permanent=",part.shortening," work=",work)
		t.queue_free()
		await physics_frame
	print("CONTINUITY failures=",failures)
	quit(int(failures!=0))
