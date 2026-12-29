extends SceneTree
## End-to-end cell ownership, graph release and real independent motion.
const T = preload("res://office/tower.gd")
var failures := 0
var checks := 0

func check(ok: bool,msg: String) -> void:
	checks += 1
	if not ok:
		failures += 1
		push_error(msg)

func _initialize() -> void:
	call_deferred("_run")

func _run() -> void:
	var t := T.new()
	root.add_child(t)
	t.set_physics_process(false)
	var m := t.fixed.mass
	var cost := t.salvage
	var cells := PackedInt32Array([97,98,101,102])
	var old := t.unit_of[101]
	var still := t.unit_of[96]
	var n := t.fixed.shape_parts.size()
	for id in cells:
		for other in T.Domains.neighbors(id):
			if other not in cells: t.domains.sever(id,other)
	var loaded := t.evaluate()
	check(not loaded.moved,"Sound isolated floor lost its support")
	for id in cells:
		t.hide_part(t.columns[id])
		t.unit_of[id].tile_dirty = true
		t.unit_of[id].weigh()
	t._refresh_tiles(t.fixed.units)
	m = t.fixed.mass
	cost = t.salvage
	n = t.fixed.shape_parts.size()
	var state := t.evaluate()
	check(state.moved==cells,"Crossing component was rounded to a quadrant")
	t._redistribute(state)
	var unit := t.unit_of[101]
	check(unit.remnant and t.domains.crossing==1,"Connected fragment did not acquire a body")
	check(t.fixed.units.has(still) and old==still and not t.fixed.units.has(unit),"Supported neighbours were released")
	check(t.fixed.mass<m and is_equal_approx(t.fixed.mass+unit.mass,m),"Mass changed at separation")
	check(t.salvage==cost and t.crushed_units==0,"Cell reassignment paid money")
	if not unit.remnant:
		t.queue_free()
		await physics_frame
		quit(1)
		return
	var g : T.Cluster = t.clusters.back()
	var moving := g.body as T.Body
	check(t.fixed.shape_parts.size()+g.shape_parts.size()==n,"Shape lost or duplicated")
	for id in cells:
		check(t.unit_of[id]==unit and t.floors[id] in g.shape_parts,"Different owners in one connected component")
		check(t.floors[id] not in t.fixed.shape_parts and t.columns[id] not in t.fixed.shape_parts,"Static ghost collider")
	for tie in t._ties:
		check(tie.source==t.unit_of[tie.id] and tie.neighbor==t.unit_of[tie.across],"Invalid lateral attachment")
	for rod in t.rods.links:
		check(rod.a==t.unit_of[rod.left.cell] and rod.b==t.unit_of[rod.right.cell],"Steel endpoint on wrong carrier")
	# Only the new carrier receives the off-centre impulse. Read back
	# the Jolt motion, not just a calculated target transform.
	await physics_frame
	await physics_frame
	var prior := moving.position
	var adjacent := still.draw.transform
	moving.apply_impulse(Vector3(5.,-22.,15.),Vector3(2.,0.,0.))
	for i in 4: await physics_frame
	g.sync()
	t.publish_motion()
	check(moving.position.distance_to(prior)>.0001 and moving.angular_velocity.length()>.0001,"No Jolt angular or linear freedom")
	check(still.draw.transform==adjacent and unit.draw.transform!=adjacent,"Independent transform did not reach renderer")
	var previous_v := moving.linear_velocity
	var previous_w := moving.angular_velocity
	var center := moving.position
	check(t._resplit(g,g.pose*t.floors[101].pos,8.),"Contact did not cut the moving web")
	var separate : T.Cluster = t.clusters.back()
	check(t.domains.recut==1 and separate.body!=moving and not separate.units[0].retired,"Daughter still rigidly attached")
	check(is_equal_approx(g.mass+separate.mass+t.fixed.mass,m) and cost==t.salvage,"Duplicate mass or credit on repeat fracture")
	var expected := previous_v+previous_w.cross(separate.body.position-center)
	check(expected.distance_to((separate.body as T.Body).linear_velocity)<.01,"Lost point velocity at separation")
	check(is_equal_approx(T.Domains.ligament(255),-.25) and is_equal_approx(T.Domains.ligament(65280),.25),"Lost signed centre of residual edge")
	_mixed()
	_compound_cut()
	print("CROSS_RELEASE checks=",checks," failures=",failures," mass=",separate.mass," speed=",previous_v," spin=",previous_w)
	t.queue_free()
	await physics_frame
	quit(int(failures!=0))

# Five cells, one whole original owner and one corner of another.
# Damage from a single front must not turn the two into separate pieces.
func _mixed() -> void:
	var t := T.new()
	root.add_child(t)
	t.set_physics_process(false)
	var cells := PackedInt32Array([96,97,98,100,101])
	var still := t.unit_of[99]
	for id in cells:
		for other in T.Domains.neighbors(id):
			if other not in cells: t.domains.sever(id,other)
		t.hide_part(t.columns[id])
		t.unit_of[id].tile_dirty = true
		t.unit_of[id].weigh()
	t._refresh_tiles(t.fixed.units)
	var mass := t.fixed.mass
	var state := t.evaluate()
	check(not state.moved and state.starts[0]==6,"Part of a connected tongue scheduled for early removal")
	t._redistribute(state)
	var u := t.unit_of[96]
	check(u.remnant and u.ids.size()==5 and t.unit_of[98]==u,"Lost the connected corner during handoff")
	check(t._standing.has(still) and still.ids.size()==3,"Unrelated cells joined moving carrier")
	var remaining := 0.
	for g in t.clusters: remaining += g.mass
	check(is_equal_approx(remaining,mass),"Whole/partial handoff changed mass")
	if u.remnant:
		var body: T.Cluster = t.clusters.back()
		body.shock = 5.
		body.shock_point = t.floors[98].pos
		check(t._check_motion(body,1./90.) and t.domains.recut>0 and not u.retired,"Unsupported slab missed impact fracture")
		# Isolate the last live piece after a cut left one empty cell.
		if u.ids.size()>1:
			var empty := u.ids[0]
			for p in u.parts:
				if p.cell==empty and p.alive: t.hide_part(p)
			u.weigh()
			var fragment := t._separate(PackedInt32Array(u.ids.slice(1)))
			check(fragment!=null and u.retired and not body in t.clusters,"Empty source was remounted without a collider")
			check(t.escaped_units==0 and t.crushed_units==0,"A transfer paid for an incomplete floor")
			if fragment:
				var last := fragment.units[0]
				for p in last.parts:
					if p.alive: t.hide_part(p)
				t._refresh_slab(last)
				check(not last.retired and fragment.body!=null,"Modified topology before force flush")
				t._flush_empty_decks()
				check(last.retired and fragment not in t.clusters and t.escaped_units==0,"Fully peeled shell escaped")
				t._flush_empty_decks()
				check(t.empty_decks==1,"Retired a shell more than once")
	t.queue_free()

class CountingTower extends T:
	var commits := 0
	func _refresh_tiles(left: Array[Unit]) -> void:
		commits += 1
		super(left)

func _compound_cut() -> void:
	var t := CountingTower.new()
	root.add_child(t)
	t.set_physics_process(false)
	# A partial tongue and a whole bay fail during the same transaction.
	for cells in [PackedInt32Array([97,98,101,102]),PackedInt32Array([155,158,159])]:
		for id in cells:
			for other in T.Domains.neighbors(id):
				if other not in cells: t.domains.sever(id,other)
			t.hide_part(t.columns[id])
			# Also sever the hanger through the floor above.
			t.columns[id+16].section = 0.
			t.unit_of[id].tile_dirty = true
			t.unit_of[id].weigh()
	t.fixed.measure()
	var mass := t.fixed.mass
	t.commits = 0
	var state := t.evaluate()
	check(not state.moved.is_empty() and state.starts[t.unit_of[155].quadrant]==9,"Mixed release was not armed")
	t._redistribute(state)
	print("MIXED commits=",t.commits," releases=",t.releases," separated=",t.domains.separated)
	check(t.commits==1 and t.releases>0 and t.domains.separated>0,"Expected one static tile rebuild per mixed release")
	var total := 0.
	for g in t.clusters:
		total += g.mass
	check(is_equal_approx(total,mass),"Mixed release duplicated mass")
	for p in t.fixed.shape_parts:
		if not p.alive or not t._standing.has(t.unit_of[p.cell]):
			check(false,"Stale shape after mixed release")
			break
	t.queue_free()
