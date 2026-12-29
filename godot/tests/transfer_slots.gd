extends SceneTree
## --headless --path godot --fixed-fps 90 --script res://tests/transfer_slots.gd
## Compare full compound replacement and live slot edits on moving seats.
const Tower = preload("res://office/tower.gd")
var checks := 0
var failures := 0

func _initialize() -> void:
	call_deferred("_run")

func check(ok: bool,message: String) -> void:
	checks += 1
	if not ok:
		failures += 1
		push_error(message)

func _snapshot(t: Tower,u: Tower.Unit) -> Array:
	var s: Tower.FloorFrame.Support = t._standing[u]
	var id := s.tile.get_instance_id()
	var rid := s.tile.get_rid()
	var span: Vector2i = t._ranges[u]
	check(t._owners[id]==t.fixed and t._tile_start[id]==span.x,"Outdated shape owner")
	check(PhysicsServer3D.body_get_shape_count(rid)==span.y-span.x,"Incorrect shape count")
	check(PhysicsServer3D.body_get_space(rid)==t.get_world_3d().space,"Missing seat")
	var result := []
	for k in span.y-span.x:
		result.append([t.fixed.shape_parts[span.x+k],PhysicsServer3D.body_get_shape(rid,k),PhysicsServer3D.body_get_shape_transform(rid,k)])
	return result

# Contact state must still map to the floor while an adjacent post changes.
# A real SetShape invalidates Jolt's solver cache, so inspect the next
# physics step, not the previous step's contact list in the event loop.
func _contact(t: Tower,u: Tower.Unit) -> void:
	var s: Tower.FloorFrame.Support = t._standing[u]
	var post := t.columns[u.ids[0]]
	var floor_part := t.floors[u.ids[0]]
	var ball := RigidBody3D.new()
	ball.can_sleep = false
	ball.max_contacts_reported = 8
	var shape := CollisionShape3D.new()
	var sphere := SphereShape3D.new()
	sphere.radius = .18
	shape.shape = sphere
	ball.add_child(shape)
	ball.position = s.pose*(floor_part.pos+Vector3(1.25,.19+floor_part.size.y*.5,0.))
	root.add_child(ball)
	for settling in 18: await physics_frame
	var counts := [0,0]
	for mode in 2:
		t._patch_slots = mode==1
		for step in 12:
			post.fit_loss = .01+.002*step
			u.tile_dirty = true
			t._refresh_tiles(t.fixed.units)
			await physics_frame
			var state := PhysicsServer3D.body_get_direct_state(ball.get_rid())
			var touching := false
			for k in state.get_contact_count():
				var id := state.get_contact_collider_id(k)
				if id!=s.tile.get_instance_id(): continue
				var slot := state.get_contact_collider_shape(k)
				if slot>=0 and t.fixed.shape_parts[t._tile_start[id]+slot]==floor_part:
					touching = true
					break
			if touching: counts[mode] += 1
	ball.queue_free()
	await physics_frame
	print("TRANSFER_CONTACT floor_ticks=",counts)
	check(counts[0]==12 and counts[1]==12,"Lost a floor contact during a post edit")

func _boxes(t: Tower,u: Tower.Unit) -> void:
	var s: Tower.FloorFrame.Support = t._standing[u]
	var rid := s.tile.get_rid()
	var span: Vector2i = t._ranges[u]
	var n := span.y-span.x
	t._map_proxy(u,t.fixed,span,true)
	var packet := u.proxy_geometry.duplicate()
	packet[0] = Vector3(-17,u.level*t.strands+u.quadrant,-1)
	packet[1] = Vector3(n,0,0)
	for index in u.proxy_rows: packet[index].y = 1
	var center := s.mount_origin if s.resident else s.pivot
	var applied: int = t.kernel.refit_body(rid,center,packet)
	check((applied&0xffffffff)==n,"Native compound did not upload")
	packet[0].z = 0
	var numbers := [[],[]]
	for trial in 8:
		for side in 2:
			var mode := (trial+side)%2
			packet[1].z = -1 if mode==0 else 0
			var before := packet.duplicate()
			var begin := Time.get_ticks_usec()
			var total := 0
			for repeat in 8000:
				total += t.kernel.refit_body(rid,center,packet)
			numbers[mode].append(Time.get_ticks_usec()-begin)
			check(total==(n*8000)<<32,"Unexpected resubmit in native packet")
			check(packet==before,"Native batch mutated source")
	for times: Array in numbers: times.sort()
	print("TRANSFER_COW n=",n," repeats=8000 copy_us=",numbers[0]," read_us=",numbers[1])

func _handoffs() -> void:
	var spans := [[],[]]
	var totals := [[],[]]
	var build := [[],[]]
	for iteration in 8:
		for side in 2:
			var mode := (iteration+side)%2
			var t := Tower.new()
			t._seat_reactions = true
			# Spare shape stock is specific to the dormant carrier path.
			# residency.gd exercises both handoff modes with the same cuts.
			t._resident = false
			t._prime_posts = mode==1
			var setup := Time.get_ticks_usec()
			root.add_child(t)
			t.set_physics_process(false)
			t.connect_tiles()
			PhysicsServer3D.body_get_shape_count(t.fixed.body.get_rid())
			build[mode].append(Time.get_ticks_usec()-setup)
			await physics_frame
			var expected := {}
			for u in t.fixed.units:
				var seat: Tower.FloorFrame.Support = t._standing[u]
				seat.pose = Transform3D(Basis(Vector3.FORWARD,.003*u.level),Vector3.DOWN*.1)
				seat.velocity = Vector3(.05*u.level,-.81,.23)
				seat.spin = Vector3(.12,.03,.04)
				expected[u] = seat
				for id in u.ids:
					t.fit_post(t.columns[id],Transform3D(Basis.IDENTITY,Vector3(.15,.032+.00034*id,.12)))
			for id in 16: t.columns[id].section = 0.
			var start := Time.get_ticks_usec()
			t._redistribute()
			PhysicsServer3D.body_get_shape_count(t.clusters[-1].body.get_rid())
			var elapsed := Time.get_ticks_usec()-start
			spans[mode].append(int(1000*t.handoff_mount_ms))
			totals[mode].append(elapsed)
			check(t._tile_shapes.is_empty() and t._tile_poses.is_empty(),"Stale seat cache")
			check((t.fitted_spares>0)==(mode==1),"Missing stock box comparison")
			for g in t.clusters:
				for index in range(1,g.decks.size()):
					var low := g.decks[index-1].body
					var high := g.decks[index].body
					var link: Tower.StoreyLink = t._seams[g.decks[index].units[0]]
					check(link.low==low.get_instance_id() and link.high==high.get_instance_id(),"Wrong seat endpoints")
					check(high in low.get_collision_exceptions() and low in high.get_collision_exceptions(),"Lost collision exclusion")
				for d in g.physical():
					var body := d.body as Tower.Body
					var seat: Tower.FloorFrame.Support = expected[d.units[0]]
					check(PhysicsServer3D.body_get_shape_count(body.get_rid())==d.shape_parts.size(),"Stale collision slots")
					check(seat.speed_at(body.position).distance_to(body.linear_velocity)<.0001 and seat.spin==body.angular_velocity,"Lost angular or linear speed")
					for slot in d.shape_parts.size():
						var p := d.shape_parts[slot]
						if p.role!=0: continue
						var shape: BoxShape3D = t._box_cache[p.visible_bounds().size]
						check(PhysicsServer3D.body_get_shape(body.get_rid(),slot)==shape.get_rid() and shape.size==p.visible_bounds().size,"Wrong final post dimensions")
			t.queue_free()
			await physics_frame
	for numbers: Array in spans+totals+build: numbers.sort()
	print("TRANSFER_SETUP create_us=",build[0]," stock_us=",build[1])
	print("TRANSFER_LIVE create_us=",spans[0]," stock_us=",spans[1]," create_total_us=",totals[0]," stock_total_us=",totals[1])

func _run() -> void:
	if "--transfer-bench" in OS.get_cmdline_user_args(): await _handoffs()
	var t := Tower.new()
	t._seat_reactions = true
	root.add_child(t)
	t.set_physics_process(false)
	await physics_frame
	var tiles: Array[Tower.Unit] = []
	for u in t.fixed.units:
		var span: Vector2i = t._ranges[u]
		if span.y-span.x>=6: tiles.append(u)
	if tiles.is_empty():
		push_error("No compound tiles")
		quit(1)
		return
	var target := tiles[0]
	var seat: Tower.FloorFrame.Support = t._standing[target]
	var rid := seat.tile.get_rid()
	var numbers := [[],[]]
	var reference := []
	for round_id in 8:
		for side in 2:
			var mode := (round_id+side)%2
			t._patch_slots = mode==1
			for u in tiles: u.tile_dirty = true
			t._refresh_tiles(t.fixed.units)
			PhysicsServer3D.body_get_shape_count(rid)
			var begin := Time.get_ticks_usec()
			for repeat in 5:
				for u in tiles:
					var post := t.columns[u.ids[0]]
					post.fitted = true
					post.frame = Transform3D(Basis(Vector3.FORWARD,.005*repeat),Vector3(.03*repeat,.01,0))
					post.fit_loss = .025*repeat
					u.tile_dirty = true
				t._refresh_tiles(t.fixed.units)
			# Include the server queue drain, also with threaded physics.
			PhysicsServer3D.body_get_shape_count(rid)
			numbers[mode].append(Time.get_ticks_usec()-begin)
			var sample := []
			for u in tiles: sample.append(_snapshot(t,u))
			if reference.is_empty(): reference = sample
			check(sample==reference,"Live shape RID, pose or ownership differs")
	for times: Array in numbers: times.sort()
	check(t.tile_batches==0 and t.retained_slots>0,"Animated seats cannot leave space")
	print("TRANSFER seat_count=",tiles.size()," repeats=5 clear_us=",numbers[0]," delta_us=",numbers[1]," retained=",t.retained_slots)
	var after := []
	for mode in 2:
		t._patch_slots = mode==1
		var snaps := []
		for i in [0,-1]:
			var part := t.floors[target.ids[i]]
			for live in [false,true]:
				part.alive = live
				target.tile_dirty = true
				t._refresh_tiles(t.fixed.units)
				snaps.append(_snapshot(t,target))
		if mode==0: after = snaps
		else: check(snaps==after,"Mid-list or tail slot mapped incorrectly")
	check(seat.tile.get_rid()==rid and (seat.tile is Tower.Body if t._seat_bodies else seat.tile is AnimatableBody3D),"Animated support was replaced")
	seat.pose = seat.pose.translated(Vector3(.016,0,0))
	Tower._sync_seat(seat,t.fixed.body.position)
	target.tile_dirty = true
	t._refresh_tiles(t.fixed.units)
	await physics_frame
	var state := PhysicsServer3D.body_get_direct_state(rid)
	check(state.linear_velocity.x>.1,"Seat lost its kinematic velocity")
	await _contact(t,target)
	if t.kernel: _boxes(t,target)
	t.queue_free()
	await physics_frame
	print("TRANSFER_CHECKS ",checks," failures=",failures)
	quit(int(failures!=0))
