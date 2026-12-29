extends RefCounted
## Per-storey bearing graph. Unit is only the current owner of each cell.
## A tension bridge can remain after its concrete path is removed here.
const S = preload("res://office/structure.gd")
const Graph = preload("res://office/crack_graph.gd")
var cut := {}
var dirty := {}
var examined := 0
var separated := 0
var crossing := 0
var released_cells := 0
var recut := 0
var colliding := 0
var further_breaks := 0
var peak_live := 0
var live := 0
var peak_twist := 0.
var peak_torque := 0.
var peak_ms := 0.
var fracture_jobs := {}
var strips := {}
var free_webs := 0
var upper_cross := 0

static func ligament(mask: int) -> float:
	var sum := 0.
	var n := 0
	for i in 16:
		if mask&(1<<i):
			n += 1
			sum += float(i)-7.5
	return sum/(16.*n) if n else 0.

static func edge(i: int,j: int) -> Vector2i:
	return Vector2i(mini(i,j),maxi(i,j))

static func neighbors(i: int) -> PackedInt32Array:
	var ids := PackedInt32Array()
	if i&3: ids.append(i-1)
	if (i&3)!=3: ids.append(i+1)
	if i&12: ids.append(i-4)
	if (i&12)!=12: ids.append(i+4)
	return ids

func sever(i: int,j: int) -> void:
	cut[edge(i,j)] = 0.
	dirty[i>>4] = true

func change(i: int) -> void:
	dirty[i>>4] = true
	if i<240: dirty[(i>>4)+1] = true

var _graph := PackedVector3Array()
var batches := 0

func solve_plate(t: S,solver,paths: Array,level: int,standing_nodes: Dictionary,areas: PackedFloat32Array) -> PackedVector3Array:
	if not _graph: _graph.resize(73)
	_graph[0] = Vector3(-11,0,0)
	for i in 16: _graph[9+i*4] = Vector3.ZERO
	for q in 4:
		var path = paths[level*4+q]
		if not path: continue
		var u: S.Unit = path.unit
		_graph[1+q*2] = Vector3(path.demand,u.mass,0)
		_graph[2+q*2] = standing_nodes[u].eccentric
		for id in u.ids:
			var post := t.columns[id]
			var slab := t.floors[id]
			var j := 9+(id&15)*4
			_graph[j] = Vector3(q+1,areas[id],maxf(slab.fraction,.1*post.fraction))
			_graph[j+1] = post.pos-u.center
			_graph[j+2] = Vector3(_edge(t.floors,id,1) if (id&3)!=3 else 0.,
				_edge(t.floors,id,4) if (id&12)!=12 else 0.,0.)
			_graph[j+3] = Vector3(0,0,float(post.alive or slab.alive))
	examined += 1
	batches += 1
	return solver.solve(_graph)

func _edge(floors: Array[S.Part],id: int,step: int) -> float:
	var a := floors[id]
	var b := floors[id+step]
	if not a.alive or not b or not b.alive: return 0.
	var width := Graph.Web.overlap(a.rim,b.rim,1 if step==1 else 3) if a.rim or b.rim else 1.
	return width*clampf(cut.get(Vector2i(id,id+step),.29)*sqrt(a.fraction*b.fraction),0.,1.)

# Loads include everything still being carried by a vertical line. Once
# its seat has left, a cell must find a lateral route to another seat.
func standing(t, paths: Array, level: int) -> Dictionary:
	var ids: Array[int] = []
	var seats := {}
	var loads := {}
	var edges := {}
	var up: Dictionary = t._standing
	var live := {}
	for k in range(level*4,level*4+4):
		var path = paths[k]
		if not path: continue
		var tributary := 0.
		for id: int in path.unit.ids:
			tributary += maxf(t.floors[id].fraction,.1*t.columns[id].fraction)
		live[path.unit] = tributary
	for i in range(level*16,level*16+16):
		var owner: S.Unit = t.unit_of[i]
		if not owner or not up.has(owner) or not t.floors[i]: continue
		var path = paths[level*4+owner.quadrant]
		if not path or path.unit!=owner: continue
		var post: S.Part = t.columns[i]
		var slab: S.Part = t.floors[i]
		ids.append(i)
		var section: float = t.link_area(i)
		if i>=16 and not up.has(t.unit_of[i-16]): section = 0.
		seats[i] = section
		# The dead-load term is distributed over every surviving seat
		# candidate, including the eccentric side of the loaded plate.
		# The floor still has to carry the full stack demand. Lost area
		# concentrates it on the remaining slab, not on the missing lip.
		var share: float = path.demand*maxf(slab.fraction,.1*post.fraction)/maxf(.001,live[owner])
		var base = up[owner]
		var r := post.pos-owner.center
		var torque: Vector3 = base.eccentric
		var bend := (r.x*torque.z-r.z*torque.x)/maxf(1.,owner.mass*550.)
		# An erased post and slab have no weight or lateral route. Their
		# former tributary load remains on the surviving members below.
		loads[i] = maxf(.005,share+clampf(bend,-.15*share,.15*share)) if slab.alive or post.alive else 0.
		for step: int in [1,4]:
			if (step==1 and (i&3)==3) or (step==4 and (i&12)==12): continue
			var pair := Vector2i(i,i+step)
			# A surviving strip can share only a fraction of a whole post.
			var other: S.Part = t.floors[i+step]
			if not other: continue
			edges[pair] = cut.get(pair,.29)*sqrt(slab.fraction*other.fraction)
	examined += 1
	return Graph.solve(ids,t.floors,seats,loads,edges)

# A running fracture can intersect a previous one in another batch.
# Only torn lips and neighbouring lips already yielding on the same
# side can separate. Never weld two already-separated moving surfaces.
func tongue(t, fold) -> PackedInt32Array:
	var root: S.Part = fold.slab
	var cell := root.cell
	var candidates: Array[int] = [cell]
	var source: S.Unit = t.unit_of[cell]
	var normal := source.motion.basis*root.frame.basis.y
	var from: Vector3 = source.motion*root.deformed_point(root.pos)
	for j in neighbors(cell):
		var next = t._folds.get(j)
		if not next or not next.slab.alive or cut.has(edge(cell,j)): continue
		if not next.torn and (next.crack_step<1 or absf(next.angle)<.055): continue
		var b: S.Unit = t.unit_of[j]
		if b.retired or b.remnant or b.ids.size()<2: continue
		var p: S.Part = next.slab
		var line := (p.pos+root.pos)*.5
		var a_edge := source.motion*root.deformed_point(line)
		var b_edge := b.motion*p.deformed_point(line)
		# Check the actual lips of the two bodies before freezing
		# deformed parts, not their distant undeformed batch origins.
		if a_edge.distance_squared_to(b_edge)>.64 or normal.dot(b.motion.basis*p.frame.basis.y)<.91: continue
		if from.distance_to(b.motion*p.deformed_point(p.pos))>1.1*p.size.length(): continue
		candidates.append(j)
	if candidates.size()==1: return PackedInt32Array(candidates)
	var islands := Graph.solve(candidates,t.floors,{}, {},cut)
	for group: PackedInt32Array in islands.groups:
		if cell in group: return group
	return PackedInt32Array([cell])

