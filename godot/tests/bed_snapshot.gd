extends RefCounted
## Capture geometry and motion only. No scene objects, scripts or solver history.
static func capture(tower: Node, file: String) -> void:
	if file.strip_edges().is_empty() or not is_instance_valid(tower) or not is_instance_valid(tower.pile):
		push_error("Expected a live office tower and CQ_CAPTURE_BED output path")
		return
	var bodies: Array = []
	for cluster in tower.clusters:
		if cluster==tower.fixed: continue
		for deck in cluster.physical():
			if is_instance_valid(deck.body) and not _add(bodies,deck.body,true): return
	for p in tower.pile.pieces:
		if is_instance_valid(p) and p.collision_layer and not _add(bodies,p,false): return
	if bodies.is_empty():
		push_error("No live bodies in bed fixture")
		return
	var exceptions := {}
	for row in bodies:
		if exceptions.has(row[18]):
			push_error("Repeated body in bed fixture")
			return
		exceptions[row[18]] = row[19]
	var pairs := _active_pairs(tower,exceptions)
	var out := FileAccess.open(file,FileAccess.WRITE)
	if not out:
		push_error("Cannot write bed fixture")
		return
	var written := out.store_var(bodies,false)
	out.flush()
	var error := out.get_error()
	out.close()
	if not written or error!=OK:
		push_error("Incomplete bed fixture: "+file)
		return
	print("BED_CAPTURE bodies=",bodies.size()," pairs=",pairs," path=",file)

# PhysicsBody3D.get_collision_exceptions resolves all exception RIDs before
# returning. A retired deck can leave a stale RID there, so use the same live
# links that installed the pairs. Never serialize references outside the bed.
static func _pair(exceptions: Dictionary,a: int,b: int) -> int:
	if a==b or not exceptions.has(a) or not exceptions.has(b) or b in exceptions[a]: return 0
	exceptions[a].append(b)
	exceptions[b].append(a)
	return 1

static func _active_pairs(tower: Node,exceptions: Dictionary) -> int:
	var pairs := 0
	# Driven pairs in _wired_below are outside this fixture (fixed tower).
	# _inherit_sockets transfers them to _seams on release.
	for registry: Dictionary in [tower._seams,tower._cross_joint]:
		for link in registry.values():
			if link and not link.released: pairs += _pair(exceptions,link.low,link.high)
	if tower._bond_contacts:
		for joint in tower._bond_contacts._joints:
			if not joint.live or not is_instance_valid(joint.first) or not is_instance_valid(joint.second): continue
			pairs += _pair(exceptions,joint.first.get_instance_id(),joint.second.get_instance_id())
	return pairs

static func _add(rows: Array,b: RigidBody3D,deck: bool) -> bool:
	if not b.is_inside_tree() or b.is_queued_for_deletion(): return true
	var rid := b.get_rid()
	var boxes: Array = []
	for i in PhysicsServer3D.body_get_shape_count(rid):
		var shape := PhysicsServer3D.body_get_shape(rid,i)
		if PhysicsServer3D.shape_get_type(shape)!=PhysicsServer3D.SHAPE_BOX:
			push_error("Non-box fixture shape")
			return false
		var half: Vector3 = PhysicsServer3D.shape_get_data(shape)
		boxes.append([PhysicsServer3D.body_get_shape_transform(rid,i),half*2.,PhysicsServer3D.shape_get_margin(shape)])
	if boxes.is_empty(): return true
	var s := PhysicsServer3D.body_get_direct_state(rid)
	if not s:
		push_error("Bed fixture needs a live body at a physics synchronization point")
		return false
	var m := b.physics_material_override
	rows.append([deck,b.freeze,b.mass,s.transform,s.linear_velocity,s.angular_velocity,
		b.linear_damp,b.angular_damp,b.linear_damp_mode,b.angular_damp_mode,b.continuous_cd,
		b.max_contacts_reported,m.friction if m else 1.,m.bounce if m else 0.,boxes,
		b.center_of_mass_mode,b.center_of_mass,b.inertia,b.get_instance_id(),[]])
	return true
