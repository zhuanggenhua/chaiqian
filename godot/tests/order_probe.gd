extends Node
## Optional diagnostic. Read observations after the physics server sync,
## before the block collector consumes contacts or releases another tile.
var game
var output: FileAccess
var last := -1
var stop := 320
var detailed := false
var done := false
var contact_budget := 0
var loose_budget := 0
var trace_pieces := false
var activated: Array = []

func watch(controller,path: String) -> void:
	game = controller
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--order-end="): stop = int(arg.trim_prefix("--order-end="))
		if arg=="--order-detail": detailed = true
		if arg.begins_with("--order-contacts="): contact_budget = clampi(int(arg.trim_prefix("--order-contacts=")),16,1024)
		if arg.begins_with("--order-loose="): loose_budget = clampi(int(arg.trim_prefix("--order-loose=")),2,1024)
		if arg=="--order-pile": trace_pieces = true
	process_physics_priority = 9998
	set_physics_process(contact_budget>0 or loose_budget>0 or trace_pieces)
	if not path.is_absolute_path() or FileAccess.file_exists(path):
		push_error("Expected a new absolute order trace path")
		get_tree().quit(2)
		return
	output = FileAccess.open(path,FileAccess.WRITE)
	if not output:
		push_error("Cannot open order trace")
		get_tree().quit(2)
		return
	get_tree().physics_frame.connect(_tick)

# Optional capacity experiment. Before Jolt integrates a new deck, raise
# the number of *reported* contacts only. No collider or filter changes.
func _physics_process(_delta: float) -> void:
	if done: return
	activated.clear()
	for t in game.block:
		if trace_pieces:
			for p in t.pile.pool:
				if p.age==0. or p.rolling>0. or p.contact_speed>1.5:
					var state: PackedVector3Array = t.pile._motion(p)
					activated.append([p.spawn_order,hash(p.transform),hash(p.size),hash([state[1],state[2]]),
						hash([p.contact_speed,p.hit_at,p.hit_normal]),hash([p.rolling,p.division])])
		if loose_budget:
			for p in t.pile.pool:
				if p.armed and p.max_contacts_reported<loose_budget: p.max_contacts_reported = loose_budget
		if not contact_budget: continue
		for g in t.clusters:
			if g==t.fixed: continue
			for d in g.physical():
				if d.body.max_contacts_reported<contact_budget:
					d.body.max_contacts_reported = contact_budget

func _tick() -> void:
	if game.block_step==last: return
	last = game.block_step
	if last<150: return
	var plots: Array = []
	for t in game.block:
		var decks := []
		var manifold := []
		var selected := []
		var payload := []
		var count := 0
		for g in t.clusters:
			if g==t.fixed: continue
			for d in g.physical():
				var b = d.body
				var key: int = d.units[0].ids[0] if d.units and d.units[0].ids else -1
				var pose = [key,b.transform,b.linear_velocity,b.angular_velocity,b.sleeping]
				decks.append([key,hash(pose),hash([d.mass,d.center,d.shape_parts.size()])])
				if not b.contact: continue
				selected.append([key,hash([b.hit_at,b.hit_normal,b.contact_speed,b.max_impulse,b.crush_at,b.crush_speed,b.crush_impulse,b.strike_speed,b.pressure])])
				var ring := []
				for j in range(0,b.pressure.size(),3):
					ring.append(hash([b.pressure[j],b.pressure[j+1],b.pressure[j+2]]))
				ring.sort()
				payload.append([key,hash([b.bearing,b.bearing_at if b.bearing else Vector3.ZERO]),
					hash([b.hit_at,b.hit_normal]),hash([b.crush_at,b.crush_speed,b.crush_impulse]),
					hash(b.pressure),hash(ring),ring.size()])
				if not detailed: continue
				var state := PhysicsServer3D.body_get_direct_state(b.get_rid())
				if not state: continue
				var raw := []
				for i in state.get_contact_count():
					var cp := [state.get_contact_local_shape(i),state.get_contact_collider_shape(i),
						state.get_contact_local_position(i),state.get_contact_local_normal(i),state.get_contact_impulse(i),
						state.get_contact_local_velocity_at_position(i),state.get_contact_collider_velocity_at_position(i),
						state.get_contact_collider_position(i)]
					raw.append(hash(cp))
					count += 1
				var order := hash(raw)
				raw.sort()
				manifold.append([key,order,hash(raw),raw.size(),b.max_contacts_reported])
		var loose := []
		var touching := []
		for b in t.debris.pool:
			loose.append([b.transform,b.linear_velocity,b.angular_velocity])
			touching.append(b.contact)
		var pile := []
		var contact := []
		var expanded := 0
		for b in t.pile.pool:
			var state: PackedVector3Array = t.pile._motion(b)
			pile.append([b.spawn_order,b.transform,state[1],state[2],b.settled])
			if b.max_contacts_reported>2: expanded += 1
			if trace_pieces and b.armed:
				var body := PhysicsServer3D.body_get_direct_state(b.get_rid())
				if not body or not body.get_contact_count(): continue
				var points := []
				for i in body.get_contact_count():
					points.append(hash([body.get_contact_local_position(i),body.get_contact_local_normal(i),
						body.get_contact_local_velocity_at_position(i),body.get_contact_collider_velocity_at_position(i),
						body.get_contact_impulse(i)]))
				points.sort()
				contact.append([b.spawn_order,hash(points),points.size(),b.max_contacts_reported])
		var seats := []
		for s in t._standing.values(): seats.append([s.offset,s.spin,s.velocity])
		var cuts := []
		for e in t._edits: cuts.append([e.p.id,e.origin,e.radius])
		plots.append({"deck":decks,"selected":selected,"payload":payload,"manifold":manifold,"n":count,
			"contact":contact,"expanded":expanded,"pile_rng":str(t.pile._rng.state) if t.pile.activated else "",
			"debris":hash(loose),"touching":hash(touching),"rng":str(t.debris.rng.state),"pile":hash(pile),
			"spawn":[loose.size(),pile.size(),t.pile.staged,t.pile.activated],
			"seats":hash(seats),"packet":hash(t._packet),"solved":hash(t._edge_result),
			"cut":[t._task>=0,cuts.size(),hash(cuts),t.front.advances,t.front.pending.size(),t.front.tasks.size()],
			"result":[t.removed,t.releases,t.splits,t.crushed_units,t.pile.secondary_count,t.incoming_hits]})
	output.store_line(JSON.stringify({"step":last,"frame":Engine.get_process_frames(),"tick":Engine.get_physics_frames(),"queue":game.queue.size(),"plots":plots,"activated":activated}))
	if last>=stop: finish()

func finish() -> void:
	if done or not output: return
	if get_tree().physics_frame.is_connected(_tick): get_tree().physics_frame.disconnect(_tick)
	output.close()
	set_physics_process(false)
	print("ORDER_END step=",last)
	done = true
