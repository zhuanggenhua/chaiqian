extends SceneTree
## --headless --path godot --fixed-fps 90 --script res://tests/residency.gd
## Exercise the same office and cut with both carrier protocols. Check the
## physics server directly at publication, before Jolt can integrate gravity.
const T = preload("res://office/tower.gd")
var checks := 0
var failures := 0

func _initialize() -> void:
	call_deferred("_run")

func check(ok: bool, why: String) -> void:
	checks += 1
	if not ok:
		failures += 1
		if failures<=12: push_error(why)

func _check_slots(t: T,d: T.Cluster,u: T.Unit,rid: RID) -> void:
	var count := PhysicsServer3D.body_get_shape_count(rid)
	var expected := 0
	for id in u.ids:
		for p: T.Part in [t.columns[id],t.floors[id]]:
			if not p.alive or t._feet.has(p): continue
			expected += p.shapes.size() if p.vox else 1
	check(count==expected and d.shape_parts.size()==expected,"Lost or duplicated a compound slot")
	var visited := {}
	for i in mini(count,d.shape_parts.size()):
		var p := d.shape_parts[i]
		var slot := int(visited.get(p,0))
		visited[p] = slot+1
		check(p.alive and p.cell in u.ids and not t._feet.has(p),"Wrong shape owner")
		if slot>=(p.shapes.size() if p.vox else 1):
			check(false,"Duplicated compound member")
			continue
		var size := p.shapes[slot].size*Vector3(1,p.axial_scale(),1) if p.vox else p.visible_bounds().size
		var point := p.pos+p.shapes[slot].get_center() if p.vox else p.pos
		var pose := Transform3D(p.surface_basis(point),p.deformed_point(point)-d.center)
		var actual := PhysicsServer3D.body_get_shape_transform(rid,i)
		if t._continuous_columns and p.role==0:
			var rest := p.shapes[slot].size if p.vox else p.size
			var extent := actual.basis.y.length()*rest.y
			check(absf(extent-maxf(.01,size.y))<.0001,"Scaled post lost physical length")
			pose.basis.y *= maxf(.01/rest.y,p.axial_scale())
			size = rest
		check(actual.is_equal_approx(pose),"Wrong slot pose cell="+str(p.cell))
		var box: BoxShape3D = t._box_cache.get(size)
		check(box!=null and PhysicsServer3D.body_get_shape(rid,i)==box.get_rid(),"Incorrect slot size cell="+str(p.cell))

func _trial(resident: bool,split: bool) -> void:
	var start_failures := failures
	var t := T.new()
	t._resident = resident
	t._seat_reactions = true
	t.fixed_commit = true
	t.position = Vector3(38,0,-7)
	root.add_child(t)
	t.set_physics_process(false)
	var peer := T.new()
	peer._seat_reactions = true
	peer._resident = resident
	root.add_child(peer)
	peer.set_physics_process(false)
	peer.peers.append(t)
	t.peers.append(peer)
	peer.connect_tiles()
	t.connect_tiles()
	await physics_frame
	var space := t.get_world_3d().space
	var initial := t.fixed.units.size()
	var seats := {}
	var ids := {}
	var rids := {}
	var carrier := {}
	check(t._seat_bodies==resident,"Incorrect carrier mode")
	for u in t.fixed.units:
		var s: T.FloorFrame.Support = t._standing[u]
		var b: T.Body = t._prepared[u].body
		var rid := s.tile.get_rid()
		var id := s.tile.get_instance_id()
		seats[u] = s
		ids[u] = id
		rids[u] = rid
		carrier[u] = b.get_instance_id()
		check((b==s.tile)==resident,"Incorrect seat identity")
		if resident and t._drive_seats:
			check(not b.freeze and b.custom_integrator and b.collision_mask==0 and b.max_contacts_reported==(t.report_capacity if t._hot_manifold else 0),"Invalid supported drive")
			check(PhysicsServer3D.body_get_mode(rid)==PhysicsServer3D.BODY_MODE_RIGID,"Changed driven body mode")
		else:
			if resident: check(b.freeze and b.max_contacts_reported==0,"Active contact collector on supported carrier")
			check(PhysicsServer3D.body_get_mode(rid)==PhysicsServer3D.BODY_MODE_KINEMATIC,"Supporting body is not kinematic")
		check(PhysicsServer3D.body_get_space(rid)==space and PhysicsServer3D.body_get_object_instance_id(rid)==id,"Unregistered tile")
		check(PhysicsServer3D.body_get_space(b.get_rid())==(space if resident else RID()),"Dormant carrier in contact space")
		check(peer._targets_by_id.has(id) and t._targets_by_id.has(id),"Missing contact target")
	# A real voxel cut shifts the centre of mass. The partial run publishes
	# it while supported, the full run commits it on the handoff tick.
	var slab := t.floors[113]
	var target := t.unit_of[slab.cell]
	check(t.request_cut(slab.pos+Vector3(.91,0,.68),.78,target),"Cut rejected")
	await physics_frame
	check(t.fixed in t.finish_cut() and slab.shapes.size()>1,"Missing cut before transfer")
	if split: t._refresh_tiles(t.fixed.units)
	for u in t.fixed.units:
		var s: T.FloorFrame.Support = seats[u]
		s.offset = Vector3(.001*u.level,-.02,.03)
		s.pose.basis = Basis(Vector3.FORWARD,.002*u.level)
		s.pose.origin = s.pivot+s.offset-s.pose.basis*s.pivot
		s.velocity = Vector3(.05*u.level,-.81,.23)
		s.spin = Vector3(.12,.03,.04)
		T._sync_seat(s,t.fixed.body.position)
		# A level that moved relative to the one below also has fitted posts.
		if u.level==2:
			t._fit_members(u,s.pose.affine_inverse()*s.below.pose)
	var seen := {}
	var waves: Array[int] = []
	for level in ([4,0] if split else [0]):
		if not t.fixed: break
		for col in 16: t.columns[16*level+col].section = 0.
		var before := seen.size()
		# Probe the actual first-contact boundary. This fixture compares
		# identity and slot parity for a full wave, so also request contact
		# on the suspended rows. Do not rely on a cut alone to activate them.
		if resident and t._drive_seats and t._free_span and t._free_above and t._contact_front:
			var support := t.evaluate()
			var proposed: PackedByteArray = support.transfer
			var mobile: PackedByteArray = support.mobile
			check(proposed.count(1)<mobile.count(1) and not t._flight_rows.is_empty(),"Elevated rows transferred without contact")
			for u: T.Unit in t._flight_rows:
				check(u.level>level and t._standing[u].tile.get_rid()==rids[u],"Invalid pending carrier")
				t._touching_rows[u] = true
		t._redistribute()
		for g in t.clusters:
			if g==t.fixed: continue
			for d in g.physical():
				var u := d.units[0]
				var b := d.body as T.Body
				var id := b.get_instance_id()
				var rid := b.get_rid()
				if seen.has(u):
					check(seen[u]==id,"A second wave replaced a released carrier")
					continue
				seen[u] = id
				var s: T.FloorFrame.Support = seats[u]
				var expected := s.pose.translated_local(d.center)
				check(id==carrier[u] and (rid==rids[u])==resident and (id==ids[u])==resident,"Changed carrier identity")
				check(PhysicsServer3D.body_get_space(rid)==space and PhysicsServer3D.body_get_object_instance_id(rid)==id,"Lost server identity or space")
				check(PhysicsServer3D.body_get_mode(rid)==PhysicsServer3D.BODY_MODE_RIGID and not b.freeze and not b.custom_integrator and b.collision_mask==1,"Released carrier still constrained")
				check(b.max_contacts_reported==t.report_capacity,"Contact capacity changed on released carrier")
				check(t._owners.get(id)==d and not t._prepared.has(u) and not t._standing.has(u),"Stale carrier owner")
				check(t._ranges.get(u)==Vector2i(0,d.shape_parts.size()),"Obsolete local slot range")
				check(not t._tile_start.has(ids[u]) and not t._targets_by_id.has(ids[u]) and not peer._targets_by_id.has(ids[u]),"Retired contact target is still live")
				# Flush Godot's deferred transform notification before reading the server.
				# body_get_direct_state alone does not drain a threaded server queue.
				b.force_update_transform()
				var pose: Transform3D = PhysicsServer3D.body_get_state(rid,PhysicsServer3D.BODY_STATE_TRANSFORM)
				var state := PhysicsServer3D.body_get_direct_state(rid)
				check(pose.is_equal_approx(t.global_transform*expected) and b.transform.is_equal_approx(expected),"Pose discontinuity")
				check(state.linear_velocity.distance_to(s.speed_at(expected.origin))<.0001 and state.angular_velocity.is_equal_approx(s.spin),"Velocity discontinuity")
				check(is_equal_approx(b.mass,d.mass) and d.center.is_equal_approx(u.center),"Wrong mass or centre")
				_check_slots(t,d,u,rid)
		waves.append(seen.size()-before)
		if t.fixed:
			for u in t.fixed.units:
				var driven := resident and t._drive_seats
				var mode := PhysicsServer3D.BODY_MODE_RIGID if driven else PhysicsServer3D.BODY_MODE_KINEMATIC
				var tile: PhysicsBody3D = t._standing[u].tile
				check(tile.get_rid()==rids[u] and PhysicsServer3D.body_get_mode(rids[u])==mode,"Neighbour was detached")
				if driven: check((tile as T.Body).custom_integrator and tile.collision_mask==0,"Neighbour lost support")
	check(seen.size()==initial and not t.fixed and t.handoff_units==initial,"Incomplete transfer")
	check(t._wired_above.is_empty() and t._wired_below.is_empty(),"A prebound socket survived handoff")
	if resident and t._drive_seats and t._prebond: check(t.inherited_pairs>0,"No standing joints reused")
	check(t._tile_shapes.is_empty() and t._tile_poses.is_empty(),"Stale slot cache")
	check(t.same_rid==(initial if resident else 0),"Incorrect RID reuse count")
	if resident and t._drive_seats: check(t.mode_changes==0 and t.driven_handoffs==initial,"Recreated or switched a dynamic body")
	check(not split or (waves.size()==2 and waves.min()>0),"Expected two nonempty release waves")
	check(t._prepared.is_empty() and t._standing.is_empty() and t._tile_start.is_empty(),"Surviving seat after last release")
	var live := 0
	var known := seen.values()
	for node in t.get_children():
		if node is T.Body:
			live += 1
			check(node.get_instance_id() in known,"Extra rigid body")
	check(live==initial and t._owners.size()==initial,"Duplicate rigid body or owner")
	await physics_frame
	for u in seen:
		check(is_instance_id_valid(ids[u])==resident,"Wrong seat lifetime on next physics tick")
		var body := instance_from_id(seen[u]) as T.Body
		check(body and body.is_inside_tree() and body.transform.is_finite() and body.linear_velocity.is_finite(),"Carrier did not survive integration")
	print("RESIDENCY resident=",resident," waves=",waves," same=",t.same_rid," reused=",t.shape_reuse," patched=",t.shape_patch," cut_slots=",slab.shapes.size()," live=",live," failures=",failures-start_failures)
	t.peers.clear()
	peer.queue_free()
	t.queue_free()
	await physics_frame
	for u in ids:
		check(not is_instance_id_valid(ids[u]) and not is_instance_id_valid(carrier[u]),"Restart retained a carrier")

func _run() -> void:
	for resident in [true,false]:
		for split in [false,true]:
			await _trial(resident,split)
	print("RESIDENCY_CHECKS ",checks," failures=",failures)
	quit(int(failures!=0))
