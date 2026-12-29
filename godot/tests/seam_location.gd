extends SceneTree
## --headless --path godot --script res://tests/seam_location.gd
## One storey in material space. The front and fold tests do not need
## a renderer or an active Jolt space.
const T = preload("res://office/tower.gd")
var checks := 0
var failed := 0

func check(ok: bool, message: String) -> void:
	checks += 1
	if not ok:
		failed += 1
		push_error(message)

func _storey() -> T:
	var t := T.new()
	var paths: Array[T.Bearing] = []
	var released := {}
	# The corner carries both a front and a side seam. Other cells have
	# independent carriers so there are off-centre edges on both axes.
	for id in 16:
		var u: T.Unit
		if id in [1, 4, 5]:
			u = t.units[0]
		else:
			u = T.Unit.new()
			u.quadrant = t.units.size()
			t.units.append(u)
			paths.append(T.Bearing.new())
			released[u] = 0
		var slab := T.Part.new()
		slab.id = id
		slab.cell = id
		slab.role = 1
		slab.size = Vector3(6.48, .34, 5.23)
		slab.pos = Vector3(((id & 3) - 1.5) * 6.5, 3.43, ((id >> 2) - 1.5) * 5.25)
		u.center += slab.pos
		u.ids.append(id)
		u.parts.append(slab)
		u.strips[id] = T.Strip.new()
		t.floors.append(slab)
		t.unit_of.append(u)
	t.strands = t.units.size()
	for u in t.units:
		u.center /= u.ids.size()
		t._edge_ties(u, released, paths)
	return t

func _tie(t: T, a: int, b: int) -> T.Tie:
	for edge in t._ties:
		if edge.id == a and edge.across == b:
			return edge
	check(false, "Missing material edge %d to %d" % [a, b])
	return null

func _pane(t: T, cell: int, axis: int, coordinate: float) -> T.Part:
	var u := t.unit_of[cell]
	var p := T.Part.new()
	p.id = 16 + cell * 4 + u.parts.size()
	p.cell = cell
	p.role = 2
	p.material = T.Surface.GLASS
	p.size = Vector3(.08, 2.6, .08)
	p.size[axis] = 1.
	p.pos = t.floors[cell].pos
	p.pos.y -= 1.3
	p.pos[axis] = coordinate
	p.pos[2 - axis] = 10.46 if axis == Vector3.AXIS_X else 12.96
	u.parts.append(p)
	var strip: T.Strip = u.strips[cell]
	strip.parts.append(p)
	return p

func _off_centre(t: T, a: int, b: int, axis: int, edge_at: float) -> void:
	var tie := _tie(t, a, b)
	if not tie: return
	check(is_equal_approx(tie.local[axis], edge_at), "Wrong rest-space joint position")
	var left := _pane(t, a, axis, edge_at - .5)
	var right := _pane(t, b, axis, edge_at + .5)
	var inner := a if edge_at > 0. else b
	var remote := _pane(t, inner, axis, signf(edge_at) * .5)
	t._rim_damage(tie, 1)
	check(not t._skin_fronts.has(remote) and not t.front.paths.has(remote),
			"A remote pane next to the building centre took off-centre damage")
	for pane: T.Part in [left, right]:
		var side := 1. if pane == left else -1.
		check(t.front.paths.has(pane), "Rim crack missed pane %d" % pane.id)
		if t.front.paths.has(pane):
			var path: T.Front.Path = t.front.paths[pane]
			check(is_equal_approx(path.from[axis], .5 * side) and is_equal_approx(path.to[axis], -.5 * side),
					"Crack did not travel from the common lip into pane %d" % pane.id)
		var slab := t.floors[pane.cell]
		var u := t.unit_of[pane.cell]
		var fold := t._load_panel(u, slab, axis == Vector3.AXIS_X, .7, side)
		check(fold != null, "An overloaded edge did not create a fold")
		if not fold: continue
		check(is_equal_approx(fold.lever[axis], side) and (slab.pos[axis] - fold.pin[axis]) * side > 0.,
				"Hinge is on the loaded lip of slab %d" % slab.cell)
		var pin := fold.pin
		var reversed := t._load_panel(u, slab, axis == Vector3.AXIS_X, -.8, -side)
		check(reversed == fold and fold.pin == pin, "Load reversal moved a material hinge")

func _seal_direction(t: T) -> void:
	var tie := _tie(t,12,13)
	if not tie: return
	t._rack_front = true
	var a := _pane(t,12,0,tie.local.x-2.5)
	var b := _pane(t,13,0,tie.local.x+2.5)
	a.code = Color(2.,.47,1.,2.6)
	b.code = a.code
	for id in [12,13]:
		var strip: T.Strip = t.unit_of[id].strips[id]
		strip.wall.held = true
		strip.wall.anchor = Vector3.ZERO
	t._rim_damage(tie,1,0.)
	check(not t._skin_fronts.has(a) and not t._skin_fronts.has(b),"Rigid motion reached remote glazing")
	check(a.code.a>0. and b.code.a>0.,"Rigid motion started a diagonal")
	for id in [12,13]:
		var strip: T.Strip = t.unit_of[id].strips[id]
		strip.wall.anchor = Vector3(.25,0,0)
	t._rim_damage(tie,2,0.)
	check(a.code.a>0. and b.code.a<0. and t._skin_draw.has(b) and not t._skin_draw.has(a),"Rail slip crossed the wrong seal")
	check(not t._skin_fronts.has(a) and not t._skin_fronts.has(b) and not t._moving_skin.has(b),
			"Seal strain advanced the fracture clock before anchor loss")
	check(b.code.a<0. and absf(b.code.b)==1.,"Pane orientation lost the physical width")
	check(not t.front.paths.has(b) and b.alive,"Tensile diagonal detached the pane before anchor loss")
	var impact := Vector3(.2,.3,0.)
	t._stress_skin(b,t.unit_of[b.cell],b.pos+impact,.7,true)
	var fracture: T.SkinDamage = t._skin_fronts.get(b)
	check(fracture != null and fracture.source.is_equal_approx(impact) and fracture.reach==0. and fracture.target==1.,
			"A later strike must retain its own fracture origin and full release time")

func _queue(t: T) -> void:
	var first := _tie(t, 1, 2)
	var second := _tie(t, 4, 8)
	if not first or not second: return
	check(first.source == second.source, "Two cracks must share the same initial carrier")
	first.strip.travel = 1.
	second.strip.travel = 2.
	t._tear(first, 4.)
	t._tear(second, 4.)
	t._tear(first, 4.)
	var reverse := T.Tie.new()
	reverse.id = first.across
	reverse.across = first.id
	reverse.source = first.neighbor
	reverse.neighbor = first.source
	reverse.local = first.local
	reverse.outer = first.outer
	reverse.strength = first.strength
	reverse.strip = T.FloorFrame.Strip.new()
	reverse.strip.direction = -first.strip.direction
	reverse.strip.travel = first.strip.travel
	t._tear(reverse, 4.)
	check(t._edge_queue.size() == 2, "Lost a distinct edge or accepted a duplicate tear")
	if t._edge_queue.size() != 2: return
	var high := t._edge_queue[0]
	var low := t._edge_queue[1]
	check(high.lip_cell == 4 and high.opposite_cell == 8 and high.tear_work > low.tear_work,
			"Highest-work edge missed the front of the queue")
	check(low.lip_cell == 1 and low.opposite_cell == 2, "Queued tear lost its material address")
	# Ownership can change on separate physics steps before service.
	var left := T.Unit.new()
	t.unit_of[1] = left
	check(t._resolve_lips(low) and low.lip == left and low.unit == first.neighbor,
			"Left transfer also changed the right owner")
	var right := T.Unit.new()
	t.unit_of[2] = right
	first.neighbor.retired = true
	check(t._resolve_lips(low) and low.lip == left and low.unit == right,
			"Retired right owner swallowed the pending tear")
	check(t._resolve_lips(high) and high.lip == second.source and high.unit == second.neighbor,
			"Transferring one edge redirected its neighbour")
	t.unit_of[2] = left
	check(not t._resolve_lips(low), "A merged carrier was cut against itself")
	t.unit_of[2] = right
	right.retired = true
	check(not t._resolve_lips(low), "Accepted a retired receiver")
	right.retired = false
	t.floors[1].alive = false
	check(not t._resolve_lips(low), "Accepted a removed slab")

func _initialize() -> void:
	call_deferred("_run")

func _run() -> void:
	var t := _storey()
	# Exercise the experimental loaded-edge and queued-fracture paths.
	t._edge_front = true
	t._legacy_fold_axis = "--legacy-fold-axis" in OS.get_cmdline_user_args()
	_off_centre(t, 14, 15, Vector3.AXIS_X, 6.5)
	_off_centre(t, 3, 7, Vector3.AXIS_Z, -5.25)
	_seal_direction(t)
	_queue(t)
	t.front.close()
	# This isolated fixture never runs Tower._ready(), where the two
	# fragment pools would normally become children of the tower.
	t.pile.free()
	t.debris.free()
	t.free()
	await process_frame
	print("SEAM_LOCATION checks=", checks, " failures=", failed)
	quit(1 if failed else 0)
