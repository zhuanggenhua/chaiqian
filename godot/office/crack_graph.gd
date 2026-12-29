extends RefCounted
## Equilibrium of a single 4 x 4 office diaphragm, including interfaces
## crossing the old quadrant boundaries. Inputs are committed snapshots.
const Web = preload("res://office/slab_web.gd")
const Native = preload("res://office/native_frame.gd")
static var _solver = null
static var _checked := false
static var native_cuts := 0
const N := 16
const EPS := .000001

# One intact edge can transfer one standard seat reaction. Both faces
# must have material at the same sample. Fractured ties can reduce this
# further even if the two lips still touch in their rest configuration.
static func _join(base: int, i: int, j: int, side: int, floors: Array, cuts: Dictionary,
		links: PackedInt32Array, residual: PackedFloat64Array) -> void:
	var a = floors[base+i]
	var b = floors[base+j]
	if not a or not b or not a.alive or not b.alive: return
	var width := 1.
	if a.rim or b.rim: width = Web.overlap(a.rim,b.rim,side)
	if cuts: width *= clampf(cuts.get(Vector2i(base+i,base+j),1.),0.,1.)
	if width<=EPS: return
	links[i] |= 1<<j
	links[j] |= 1<<i
	residual[i*N+j] = width
	residual[j*N+i] = width

# Load a cell's own seat first. Route the shortfall to spare seats by
# shortest residual paths, with reverse capacity to reroute earlier flow.
# Once no path remains the reachable side of the cut is the overloaded
# region. This finds a weak neck even in a connected, well-supported floor.
static func _overload(mask: int, balance: PackedFloat64Array, links: PackedInt32Array,
		residual: PackedFloat64Array) -> int:
	var parent := PackedInt32Array()
	var queue := PackedInt32Array()
	parent.resize(N)
	queue.resize(N)
	while true:
		var seen := 0
		var size := 0
		for i in N:
			if balance[i]<=EPS: continue
			parent[i] = i
			queue[size] = i
			seen |= 1<<i
			size += 1
		if not size or seen==mask: return seen
		var donor := -1
		var cursor := 0
		while cursor<size and donor<0:
			var i := queue[cursor]
			cursor += 1
			var candidates := links[i] & ~seen
			while candidates:
				var bit := candidates & -candidates
				candidates ^= bit
				var j := _index(bit)
				if residual[i*N+j]<=EPS: continue
				parent[j] = i
				seen |= bit
				if balance[j]<-EPS:
					donor = j
					break
				queue[size] = j
				size += 1
		if donor<0: return seen
		var amount := -balance[donor]
		var origin := donor
		while parent[origin]!=origin:
			amount = minf(amount,residual[parent[origin]*N+origin])
			origin = parent[origin]
		amount = minf(amount,balance[origin])
		balance[origin] -= amount
		balance[donor] += amount
		while donor!=origin:
			var prev := parent[donor]
			residual[prev*N+donor] -= amount
			residual[donor*N+prev] += amount
			donor = prev
	return 0

# The input has exactly one of the 16 floor bits set.
static func _index(bit: int) -> int:
	return int((bit & 0xaaaa)!=0) + 2*int((bit & 0xcccc)!=0) + 4*int((bit & 0xf0f0)!=0) + 8*int((bit & 0xff00)!=0)

static func _component(mask: int, links: PackedInt32Array) -> int:
	var queue := mask & -mask
	var reached := queue
	while queue:
		var bit := queue & -queue
		queue ^= bit
		var more := links[_index(bit)] & mask & ~reached
		reached |= more
		queue |= more
	return reached

static func _ids(base: int, mask: int) -> PackedInt32Array:
	var result := PackedInt32Array()
	for i in N:
		if mask & (1<<i): result.append(base+i)
	return result

# ids are global cell numbers on one level. seats and loads use the
# tower's common units of bearing area. cuts[Vector2i(low,high)] is the
# remaining transfer fraction. Absent cells have no shared load path.
static func solve(ids: Array, floors: Array, seats: Dictionary, loads: Dictionary,
		cuts: Dictionary = {}) -> Dictionary:
	var groups: Array[PackedInt32Array] = []
	var keep: Array[PackedInt32Array] = []
	var detach: Array[PackedInt32Array] = []
	var capacity := {}
	var demand := {}
	var margin := {}
	var answer := {"groups":groups,"keep":keep,"detach":detach,
		"capacity":capacity,"demand":demand,"margin":margin}
	var base := -1
	var mask := 0
	for id: int in ids:
		if id<0 or id>=floors.size(): continue
		if base<0: base = id & ~15
		if id>=base and id<base+N: mask |= 1<<(id-base)
	if not mask: return answer
	var links := PackedInt32Array()
	var balance := PackedFloat64Array()
	var residual := PackedFloat64Array()
	links.resize(N)
	balance.resize(N)
	residual.resize(N*N)
	var deficit := false
	for i in N:
		if not (mask & (1<<i)): continue
		balance[i] = maxf(0.,loads.get(base+i,0.))-maxf(0.,seats.get(base+i,0.))
		deficit = deficit or balance[i]>EPS
		if i%4!=3 and mask & (1<<(i+1)):
			_join(base,i,i+1,1,floors,cuts,links,residual)
		if i<12 and mask & (1<<(i+4)):
			_join(base,i,i+4,3,floors,cuts,links,residual)
	var failed := 0
	if deficit:
		if not _checked:
			_solver = Native.create()
			_checked = true
		if _solver:
			var batch := PackedVector3Array()
			batch.resize(N+1)
			batch[0] = Vector3(-1,mask,0)
			for i in N:
				batch[i+1] = Vector3(balance[i],residual[i*N+i+1] if i%4!=3 else 0.,
					residual[i*N+i+4] if i<12 else 0.)
			var outcome: PackedVector3Array = _solver.solve(batch)
			failed = int(outcome[0].z)
			native_cuts += 1
		else: failed = _overload(mask,balance,links,residual)
	while mask:
		var group := _component(mask,links)
		mask ^= group
		groups.append(_ids(base,group))
		var remaining := group
		while remaining:
			var falling := (remaining & -remaining & failed)!=0
			var part := _component(remaining & (failed if falling else ~failed),links)
			remaining ^= part
			var cells: PackedInt32Array = groups.back() if part==group else _ids(base,part)
			var area := 0.
			var load := 0.
			for id in cells:
				area += maxf(0.,seats.get(id,0.))
				load += maxf(0.,loads.get(id,0.))
				if not falling: continue
				# Every boundary path of an overloaded region is saturated.
				# Averaging both residuals recovers the original edge width.
				var i := id-base
				var outside := links[i] & ~part
				while outside:
					var bit := outside & -outside
					outside ^= bit
					var j := _index(bit)
					area += .5*(residual[i*N+j]+residual[j*N+i])
			if falling or area<=EPS: detach.append(cells)
			else: keep.append(cells)
			var reserve := 1.-load/area if area>EPS else -1.
			for id in cells:
				capacity[id] = area
				demand[id] = load
				margin[id] = reserve
	return answer
