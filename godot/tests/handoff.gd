extends SceneTree
## godot --headless --path godot --fixed-fps 90 --script res://tests/handoff.gd
## Exercise the real static -> Jolt handoff, including a changed seat.
const Tower = preload("res://office/tower.gd")
var failures := 0
var checks := 0

func check(ok: bool,why: String) -> void:
	checks += 1
	if not ok:
		failures += 1
		push_error(why)

func _initialize() -> void:
	call_deferred("_run")

# Losing the last support does not mean every elevated deck is
# already colliding. Test this independently of the all-contact case.
func _free_span() -> void:
	var tower := Tower.new()
	root.add_child(tower)
	await physics_frame
	tower.set_physics_process(false)
	var leaves := {}
	for u: Tower.Unit in tower._prepared:
		leaves[u] = tower._prepared[u].body.get_instance_id()
	for id in 16: tower.columns[id].section = 0.
	tower._redistribute()
	var air := tower._flight_rows.size()
	var active := tower.handoff_units
	if tower._contact_front and tower._free_above and tower._free_span and tower._seat_bodies and tower._drive_seats:
		check(active>0 and air>0 and active+air==leaves.size(),"Lost support must not transfer the entire span")
		for u: Tower.Unit in tower._flight_rows:
			check(tower._standing.has(u) and tower._prepared.has(u) and tower._standing[u].axial_load<0.,"Free deck still preloaded or missing")
			check(tower._standing[u].tile.get_instance_id()==leaves[u],"Changed free-flight body")
		for id in leaves.values(): check(tower._owners.has(id),"Incomplete body map in mixed flight")
		check(active==tower.strands,"Uncut upper slabs classified as colliding on first solve")
	print("FREE_SPAN_TEST units=",leaves.size()," contact=",active," air=",air)
	tower.queue_free()
	await physics_frame
	for id in leaves.values(): check(not is_instance_id_valid(id),"Free-flight body survived restart")

func _run() -> void:
	await _free_span()
	var tower := Tower.new()
	root.add_child(tower)
	await physics_frame
	tower.set_physics_process(false)
	check(tower._prepared.size()==tower.units.size(),"One prepared rigid leaf expected for each office bay")
	var leaves := {}
	for u: Tower.Unit in tower._prepared:
		var d: Tower.Cluster = tower._prepared[u]
		leaves[u] = d.body.get_instance_id()
		if tower._seat_bodies:
			check(tower._standing[u].tile==d.body and (d.body.custom_integrator if tower._drive_seats else d.body.freeze) and PhysicsServer3D.body_get_space(d.body.get_rid()).is_valid(),"Resident tile missing")
		else:
			check(not PhysicsServer3D.body_get_space(d.body.get_rid()).is_valid(),"Dormant leaf has a duplicate collider")
	# Exercise an altered post at the interface and a refitted shape.
	var bay := tower.unit_of[112]
	var bent := tower.columns[112]
	tower.fit_post(bent,Transform3D(Basis.IDENTITY,Vector3(.15,.28,.12)))
	var state: Tower.FloorFrame.Support = tower._standing[bay]
	state.offset = Vector3(-.15,-.28,-.12)
	state.pose = Transform3D(Basis.IDENTITY,state.offset)
	state.spin = Vector3(0.,.045,.003)
	state.velocity = Vector3(.02,-.85,-.2)
	# An intact compound with lost facade mass needs new offsets on
	# every box, including straight columns without a fitted axis.
	var glazed := tower.unit_of[176]
	var original := glazed.center
	for member in glazed.parts:
		if member.role==2:
			tower.hide_part(member)
			break
	glazed.weigh()
	check(original!=glazed.center,"Centroid shift fixture")
	var damaged := tower.columns[128]
	damaged.section = .73
	# Force contact demand on every row to exercise full simultaneous
	# transfer, including refits, velocities, seams and subsequent splits.
	for u: Tower.Unit in tower.units: tower._touching_rows[u] = true
	var start := Time.get_ticks_usec()
	for id in 16: tower.columns[id].section = 0.
	tower._redistribute()
	var micros := Time.get_ticks_usec()-start
	check(tower.fixed==null and tower.releases==tower.strands,"Not all failing bays released together")
	check(tower._prepared.is_empty() and tower._tile_start.is_empty(),"Stale dormant or fixed leaf")
	check(tower._owners.size()==tower.units.size() and tower.handoff_units==tower.units.size() and tower.handoff_prepared==tower.units.size(),"Lost handoff identity")
	if tower.fixed!=null or not tower._prepared.is_empty():
		tower.queue_free()
		await physics_frame
		quit(1)
		return
	for g in tower.clusters:
		for d in g.physical():
			var u := d.units.front() as Tower.Unit
			var rid := d.body.get_rid()
			check(d.body.get_instance_id()==leaves[u],"Replaced a staged rigid leaf")
			check(PhysicsServer3D.body_get_space(rid).is_valid(),"Released collider missing from Jolt")
			check(PhysicsServer3D.body_get_shape_count(rid)==d.shape_parts.size(),"Stale shape indices")
			if u.level>0:
				var expected := 0.
				for id in u.ids: expected += tower.link_area(id)
				check(is_equal_approx(tower._seams[u].area,expected/u.ids.size()),"Cached pressure differs from live bearing")
			if u==bay:
				var index := d.shape_parts.find(bent)
				var tr := PhysicsServer3D.body_get_shape_transform(rid,index)
				var expect := state.pose*bent.deformed_point(bent.pos)
				check(expect.distance_to(d.body.transform*tr.origin)<.0001,"Post did not follow the live pose")
				check(tr.basis.is_equal_approx(bent.frame.basis.scaled_local(Vector3(1,bent.axial_scale(),1)) if tower._continuous_columns else bent.frame.basis),"Stale post orientation")
				check(state.speed_at(d.body.position).distance_to(d.body.linear_velocity)<.0001,"Lost linear velocity")
				check(state.spin.distance_to(d.body.angular_velocity)<.0001,"Lost angular velocity")
				# Replace a column shape once more on the next live fit. A
				# shape-size update must not put the column at the body origin.
				var low := g.deck(tower.unit_of[bent.cell-16])
				low.pose = low.pose.translated(Vector3(0.,.2,0.))
				tower._fit_interface(d,low)
				tr = PhysicsServer3D.body_get_shape_transform(rid,index)
				expect = d.pose*bent.deformed_point(bent.pos)
				check(expect.distance_to(d.body.transform*tr.origin)<.0001,"Live post moved to body origin")
				check(tr.basis.is_equal_approx(bent.frame.basis.scaled_local(Vector3(1,bent.axial_scale(),1)) if tower._continuous_columns else bent.frame.basis),"Live post lost its rotation")
			if u==glazed:
				check(absf(d.body.mass-u.mass)<.0001,"Stale shell mass")
				for i in d.shape_parts.size():
					var member := d.shape_parts[i]
					var pos := PhysicsServer3D.body_get_shape_transform(rid,i).origin
					check((pos+u.center).distance_to(member.pos)<.0001,"Stale shell centroid")
			if u.level==0:
				for p in d.shape_parts:
					check(not p in tower._feet and p.alive,"Removed post retained a proxy")
	# A secondary hit removes a whole deck and clips both neighbours
	# in the same tick. No refit may touch an old or missing endpoint.
	var group: Tower.Cluster = tower.clusters[0]
	var missing := group.decks[4]
	var upper := group.decks[5]
	var lower := group.decks[3]
	var high := upper.units[0]
	var low := lower.units[0]
	for p in missing.units[0].parts: p.alive = false
	missing.units[0].weigh()
	for u: Tower.Unit in [high,low]:
		tower.floors[u.ids[0]].alive = false
		u.weigh()
	tower._empty_pending = true
	tower._flush_empty_decks()
	check(not tower._parents.has(missing) and missing.body==null,"Retired floor still mounted")
	check(tower._parents[upper]!=tower._parents[lower] and not tower._seams.has(high),"Bridge survived an empty floor")
	check(upper.mass==high.mass and lower.mass==low.mass,"Changed deck lost its refit")
	for span: Tower.Cluster in [tower._parents[upper],tower._parents[lower]]:
		for j in range(1,span.decks.size()):
			var seam: Tower.StoreyLink = tower._seams[span.decks[j].units[0]]
			check(seam.low==span.decks[j-1].body.get_instance_id() and seam.high==span.decks[j].body.get_instance_id(),"Seam references the wrong bodies")
	print("HANDOFF_TEST units=",tower.handoff_units," elapsed_us=",micros)
	tower.queue_free()
	await physics_frame
	for id in leaves.values(): check(not is_instance_id_valid(id),"Live body survived a restart")
	tower = Tower.new()
	root.add_child(tower)
	leaves.clear()
	for u in tower._prepared: leaves[u] = tower._prepared[u].body.get_instance_id()
	tower.queue_free()
	await physics_frame
	for id in leaves.values(): check(not is_instance_id_valid(id),"Dormant body survived a restart")
	print("HANDOFF checks=",checks," failures=",failures)
	quit(int(failures!=0))
