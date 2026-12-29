extends RefCounted
## Resolve connected material on a worker snapshot. The original coordinates,
## including the empty half of each piece, are retained for subsequent hits.
const Grid = preload("res://voxel.gd")

static func subset(source: Grid,spans: Array) -> Grid:
	var g: Grid = source.duplicate_grid()
	g._solid.fill(0)
	g._layers.fill(0)
	g._punctured.fill(1)
	g._straight = 0
	g.count = 0
	g._bounds_min = Vector3i.ZERO
	g._bounds_max = g._n-Vector3i.ONE
	g._split_slab = true
	for box: AABB in spans:
		var begin := Vector3i(((box.position-g._start)/g._h).round())
		var size := Vector3i((box.size/g._h).round())
		for y in range(begin.y,begin.y+size.y):
			g._layers[y] += size.x*size.z
			g.count += size.x*size.z
			for z in range(begin.z,begin.z+size.z):
				var start := g._base+y*g._stride.y+z*g._stride.z+begin.x
				for i in size.x: g._solid[start+i] = 1
	for z in g._n.z:
		for x in g._n.x:
			var path := x+z*g._stride.z
			var clear := true
			for y in g._n.y:
				if not g._solid[g._base+path+y*g._stride.y]:
					clear = false
					break
			if clear:
				g._punctured[path] = 0
				g._straight += 1
	g.fraction = float(g.count)/g._total
	g.bearing = float(g._minimum_layer())/(g._n.x*g._n.z)
	if g.bearing>0. and not g._straight and not g._connected(): g.bearing = 0.
	return g

static func near(spans: Array,probe: Vector3) -> Vector3:
	var best := INF
	var anchor := Vector3.ZERO
	for box: AABB in spans:
		var inset := (box.size*.24).min(Vector3.ONE*.085)
		var point := probe.clamp(box.position+inset,box.end-inset)
		var d := point.distance_squared_to(probe)
		if d<best:
			best = d
			anchor = point
	return anchor

# Keep the component resting on the actual column, not the largest
# chunk. A tiny tooth at the edge of the footprint cannot own a post.
static func seat_index(groups: Array,seat: Vector3,total: int) -> int:
	var cost := INF
	var chosen := 0
	for i in groups.size():
		var part: Dictionary = groups[i]
		if part.count<total*.045: continue
		var distance := near(part.spans,seat).distance_squared_to(seat)
		if distance<cost:
			chosen = i
			cost = distance
	return chosen

static func overlap(a: PackedInt32Array,b: PackedInt32Array,side: int) -> float:
	var mask := (65535 if a.is_empty() else a[side]) & (65535 if b.is_empty() else b[side^1])
	if mask==65535: return 1.
	var count := 0
	while mask:
		mask &= mask-1
		count += 1
	return count/16.

# Union only neighbouring pressure paths with surviving material at the
# same edge coordinates. Disconnected seats cannot loan one another area.
static func domains(ids: Array,slabs: Array) -> Array[PackedInt32Array]:
	var remaining := {}
	for id: int in ids:
		if slabs[id] and slabs[id].alive: remaining[id] = true
	var result: Array[PackedInt32Array] = []
	while remaining:
		var key: int = remaining.keys()[0]
		var group := PackedInt32Array([key])
		remaining.erase(key)
		var i := 0
		while i<group.size():
			var a := group[i]
			for shift: int in [1,4]:
				var b := a^shift
				if not remaining.has(b): continue
				var side := (2 if shift==4 else 0)+int(a<b)
				if overlap(slabs[a].rim,slabs[b].rim,side)<=0.: continue
				remaining.erase(b)
				group.append(b)
			i += 1
		result.append(group)
	return result
