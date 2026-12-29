extends RefCounted
## Resolve connected material on a worker snapshot. The original coordinates,
## including the empty half of each piece, are retained for subsequent hits.
const Grid = preload("res://voxel.gd")
static var pack_contacts := "--packed-plate-spans" in OS.get_cmdline_user_args()

# Optional A/B only. This hook runs in the existing private cut task.
# Do not launch a new job on handoff, or delay a split to await a pack.
static func prepare_contacts(grid: Grid) -> void:
	if OS.get_thread_caller_id()==OS.get_main_thread_id() or grid._spans.size()<3: return
	var alternatives: Array = []
	for island in grid.slab_islands():
		var source: Array[AABB] = island.spans
		var candidate := pack_spans(grid,source)
		if candidate.size()<source.size():
			alternatives.append([source,candidate])
	if alternatives:
		grid.set_meta(&"_packed_contacts",[grid.count,alternatives])

static func contacts(grid: Grid,spans: Array[AABB]) -> Array[AABB]:
	if not grid.has_meta(&"_packed_contacts"): return spans
	var cache: Array = grid.get_meta(&"_packed_contacts")
	if cache[0]!=grid.count: return spans
	for pair: Array in cache[1]:
		if pair[0]==spans: return pair[1]
	return spans

# Collision-only repartition. A width-first greedy cover can leave many
# thin strips where two fractures meet. Keep the immutable occupancy,
# rendering, centre of mass and the split history in their original grid.
# Test both directions of the slab; only accept a strictly smaller cover.
static func pack_spans(grid: Grid,spans: Array[AABB]) -> Array[AABB]:
	if spans.size()<3: return spans
	var low := grid._n
	var high := Vector3i.ZERO
	var corners: Array[Vector3i] = []
	for box in spans:
		var a := Vector3i(((box.position-grid._start)/grid._h).round())
		var b := a+Vector3i((box.size/grid._h).round())
		if a.min(Vector3i.ZERO)!=Vector3i.ZERO or b.max(grid._n)!=grid._n or a.max(b)!=b: return spans
		low = low.min(a)
		high = high.max(b)
		corners.append(a)
		corners.append(b)
	var extent := high-low
	var best := spans
	for axis: int in [2,0]:
		# One sign-safe word per horizontal run plus its first clear bit.
		# An oversize island simply retains the original exact cover.
		if extent[axis]>62: continue
		var depth := 2-axis
		var stride := extent[depth]
		var rows := PackedInt64Array()
		rows.resize(stride*extent.y)
		for i in range(0,corners.size(),2):
			var a := corners[i]-low
			var b := corners[i+1]-low
			var run := (1<<b[axis])-(1<<a[axis])
			for y in range(a.y,b.y):
				for k in range(y*stride+a[depth],y*stride+b[depth]):
					if rows[k]&run: return spans
					rows[k] |= run
		for backwards in [false,true]:
			var candidate := _pack_rows(grid,low,axis,stride,extent.y,rows.duplicate(),backwards,best.size())
			if candidate and candidate.size()<best.size(): best = candidate
			if best.size()==1: return best
	return best

static func _bit_indices() -> Dictionary[int,int]:
	var indices: Dictionary[int,int] = {}
	for i in 63: indices[1<<i] = i
	return indices

static var _bit_index := _bit_indices()

# At the first unclaimed corner, test every reachable depth/height.
# Intersect rows cumulatively: each accepted box is a subset of the
# remaining solid, then all those bits are retired exactly once.
static func _pack_rows(grid: Grid,low: Vector3i,axis: int,stride: int,layers: int,
		rows: PackedInt64Array,backwards: bool,limit: int) -> Array[AABB]:
	var boxes: Array[AABB] = []
	var depth := 2-axis
	var common := PackedInt64Array()
	common.resize(stride)
	for y in layers:
		for row in stride:
			var start := stride-1-row if backwards else row
			var offset := y*stride+start
			while rows[offset]:
				if boxes.size()+1>=limit: return []
				var bit := rows[offset]&-rows[offset]
				var left: int = _bit_index[bit]
				var best := 0
				var width := 0
				var length := 0
				var height := 0
				var max_run := stride-row
				for layer in range(y,layers):
					var mask := rows[offset]
					var active_width: int = _bit_index[(mask+bit)&~mask]-left
					for j in max_run:
						var sample := rows[layer*stride+(start-j if backwards else start+j)]
						if layer>y: sample &= common[j]
						if not (sample&bit):
							max_run = j
							break
						common[j] = sample
						# Adding the start bit carries to the first vacant cell.
						if (mask&sample)!=mask:
							mask &= sample
							active_width = _bit_index[(mask+bit)&~mask]-left
						var volume := active_width*(j+1)*(layer+1-y)
						if volume>best:
							best = volume
							width = active_width
							height = layer+1-y
							length = j+1
					if not max_run: break
				var first := start-length+1 if backwards else start
				var strip := ((1<<width)-1)<<left
				for layer in range(y,y+height):
					for j in range(layer*stride+first,layer*stride+first+length):
						rows[j] ^= strip
				var a := low+Vector3i.UP*y
				var size := Vector3i.UP*height
				a[axis] += left
				a[depth] += first
				size[axis] = width
				size[depth] = length
				boxes.append(AABB(grid._start+Vector3(a)*grid._h,Vector3(size)*grid._h))
	return boxes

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
	var full_depth := true
	for box: AABB in spans:
		var begin := Vector3i(((box.position-g._start)/g._h).round())
		var size := Vector3i((box.size/g._h).round())
		full_depth = full_depth and size.y==g._n.y
		for y in range(begin.y,begin.y+size.y):
			g._layers[y] += size.x*size.z
			g.count += size.x*size.z
			for z in range(begin.z,begin.z+size.z):
				var start := g._base+y*g._stride.y+z*g._stride.z+begin.x
				for i in size.x: g._solid[start+i] = 1
	if full_depth:
		# Each complete vertical run has the same footprint. Skip a
		# second flood through every layer on complementary halves.
		g._straight = g._layers[0]
		for z in g._n.z:
			var row := z*g._stride.z
			for x in g._n.x:
				g._punctured[row+x] = 1-g._solid[g._base+row+x]
	else:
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

# Complementary full-depth bands have identical footprints at every Y.
# Build one padded XZ slice in contiguous runs, then replicate it with
# packed array copies. A fresh cut never needs a flood per material cell.
static func _band_grid(source: Grid,bands: Array[AABB],ones: PackedByteArray,empty: PackedByteArray) -> Grid:
	var section: Grid = source.duplicate_grid()
	var stride := section._stride.z
	var layer := empty.slice(0,stride)
	# _solid uses padded XYZ indices. _punctured is indexed directly
	# by z * stride + x, without the leading sentinel row or column.
	var holes := PackedByteArray()
	var area := 0
	for box in bands:
		var first := roundi((box.position.x-source._start.x)/source._h.x)+1
		var width := roundi(box.size.x/source._h.x)
		var depth := roundi(box.size.z/source._h.z)
		var tail := stride-first-width
		area += width*depth
		var row := empty.slice(0,first)
		row.append_array(ones.slice(0,width))
		row.append_array(empty.slice(0,tail))
		var open_row := ones.slice(0,first-1)
		open_row.append_array(empty.slice(0,width))
		open_row.append_array(ones.slice(0,tail+1))
		for z in depth:
			layer.append_array(row)
			holes.append_array(open_row)
	layer.append_array(empty.slice(0,stride))
	holes.append_array(ones)
	holes.append_array(ones)
	_set_footprint(section,empty,layer,holes,area)
	section._spans = bands
	section._boxes = bands.duplicate()
	return section

static func _set_footprint(section: Grid,empty: PackedByteArray,layer: PackedByteArray,holes: PackedByteArray,area: int) -> void:
	var cells := empty.duplicate()
	for y in section._n.y: cells.append_array(layer)
	cells.append_array(empty)
	section._solid = cells
	section._punctured = holes
	section._layers.fill(area)
	section._straight = area
	section.count = area*section._n.y
	section.fraction = float(section.count)/section._total
	section.bearing = section.fraction
	section._bounds_min = Vector3i.ZERO
	section._bounds_max = section._n-Vector3i.ONE
	section._split_slab = true

# Secondary hits on a loose slab often cross several earlier notches.
# A one-word row is an exact representation only on a full-depth grid.
# Retain the volume flood for partial-depth holes and oversize grids.
static func loose_section(source: Grid,spans: Array) -> Grid:
	if source._n.x>62 or source._straight*source._n.y!=source.count:
		return subset(source,spans)
	var grid: Grid = source.duplicate_grid()
	var rows := PackedInt64Array()
	rows.resize(grid._n.z)
	var area := 0
	for box: AABB in spans:
		var first := Vector3i(((box.position-grid._start)/grid._h).round())
		var extent := Vector3i((box.size/grid._h).round())
		if extent.y!=grid._n.y: return subset(source,spans)
		var bits := (1<<(first.x+extent.x))-(1<<first.x)
		for z in range(first.z,first.z+extent.z): rows[z] |= bits
		area += extent.x*extent.z
	var empty := PackedByteArray()
	empty.resize(grid._stride.y)
	var layer := empty.duplicate()
	var holes := empty.duplicate()
	holes.fill(1)
	# Repeat the voxel scanner's left-to-right maximal width, then depth.
	# Merge a run exactly when every occupied bit survives on the next row.
	for z in rows.size():
		while rows[z]:
			var x: int = _bit_index[rows[z]&-rows[z]]
			var free := (~rows[z])&(-1<<x)
			var end: int = _bit_index[free&-free]
			var run := (1<<end)-(1<<x)
			var next := z
			while next<rows.size() and (rows[next]&run)==run:
				rows[next] &= ~run
				var offset := next*grid._stride.z+x
				var start := offset+grid._stride.z+1
				for k in end-x:
					layer[start+k] = 1
					holes[offset+k] = 0
				next += 1
			grid._offer_box(Vector3i(x,0,z),Vector3i(end-x,grid._n.y,next-z))
	_set_footprint(grid,empty,layer,holes,area)
	grid._fit_lips()
	return grid

# An intact panel needs no grid while falling. At the first *actual* split
# make a shared, stepped failure plane in its material frame. The fracture
# root comes from the contact solver. The transverse arm turns the plane,
# and the local aggregate deflects it on either side of that root. Each
# band reaches both outer edges so both sections are connected even at
# a sharp reversal. Their span lists are already exact collision covers.
static func fresh_sections(size: Vector3,contact: Vector3,division: float,grain: float) -> Array[Grid]:
	var source := Grid.new(size,.15)
	source.finish = Grid.Finish.SLAB
	var rows := source._n.z
	var cols := source._n.x
	var dx := source._h.x
	var dz := source._h.z
	var side_a: Array[AABB] = []
	var side_b: Array[AABB] = []
	var pivot := clampf(contact.z,-size.z*.5,size.z*.5)
	var share := clampf(division,.21,.79) if division>=0. else .5
	var seed_value := TAU*fposmod(grain,1.)
	var skew := (share-.5)*signf(pivot)
	var slope := clampf(.38*cos(seed_value)+.92*skew,-.55,.55)
	var root := size.x*share
	var teeth := minf(.115*size.x,.17*size.z)
	var bands := clampi(ceili(size.z/.83),3,6)
	var first := 0
	for k in bands:
		var stop := rows
		if k+1<bands:
			var jitter := .29*sin(seed_value+2.38*k)
			stop = clampi(roundi((k+1+jitter)*rows/bands),first+1,rows-(bands-k-1))
		var z := source._start.z+first*dz
		var depth := (stop-first)*dz
		var offset := z+.5*depth-pivot
		var rough := sin(seed_value+2.66*k)+.43*sin(seed_value*2.+4.71*k)
		var mark := root+slope*offset+teeth*rough*smoothstep(.0,2.*dz,absf(offset))
		var column := clampi(roundi(mark/dx),1,cols-1)
		var width := column*dx
		var low := Vector3(source._start.x,source._start.y,z)
		if side_a and is_equal_approx(side_a[-1].size.x,width):
			side_a[-1].size.z += depth
			side_b[-1].size.z += depth
		else:
			side_a.append(AABB(low,Vector3(width,size.y,depth)))
			side_b.append(AABB(low+Vector3.RIGHT*width,Vector3(size.x-width,size.y,depth)))
		first = stop
	var ones := PackedByteArray()
	ones.resize(source._stride.z)
	ones.fill(1)
	var empty := PackedByteArray()
	empty.resize(source._stride.y)
	return [_band_grid(source,side_a,ones,empty),_band_grid(source,side_b,ones,empty)]

# A loaded joint separates *between* material cells. The bending
# axis supplies the nominal bisector. Follow the least resistant
# remaining ligament inside its process zone, including old openings.
# The path is stored as integer cell boundaries so both children own
# complementary solids, even at a step in the fracture.
static func flex_profile(grid: Grid,a: Vector3,b: Vector3,along: int,salt: int) -> PackedInt32Array:
	var across := 2-along
	var n := grid._n[along]
	var span := grid._n[across]
	var slope := (b[across]-a[across])/(b[along]-a[along])
	var ideal := (a[across]-grid._start[across]+(grid._start[along]+.5*grid._h[along]-a[along])*slope)/grid._h[across]
	var step := slope*grid._h[along]/grid._h[across]
	var rng := RandomNumberGenerator.new()
	rng.seed = salt
	var cost := PackedFloat32Array()
	var next := PackedFloat32Array()
	var parent := PackedInt32Array()
	var profile := PackedInt32Array()
	cost.resize(span+1)
	next.resize(span+1)
	parent.resize((span+1)*n)
	profile.resize(n)
	var winner := 0
	var lo := 0
	var hi := span
	var grain := 0.
	for i in n:
		var mid := clampi(roundi(ideal),0,span)
		# Short-range variation in aggregate strength is fixed in the
		# material frame. It cannot move when admission order changes.
		grain = .62*grain+rng.randf_range(-1.55,1.55)
		var first := maxi(0,mid-3)
		var last := mini(span,mid+3)
		var low := INF
		for j in range(first,last+1):
			var bridges := grid._n.y
			if grid.count!=grid._total and j>0 and j<span:
				bridges = 0
				var index := grid._base+i*grid._stride[along]+j*grid._stride[across]
				for layer in grid._n.y:
					bridges += grid._solid[index]&grid._solid[index-grid._stride[across]]
					index += grid._stride.y
			var elastic := j-ideal-grain
			var price := .19*elastic*elastic+2.6*bridges/grid._n.y
			var prev := 0
			var best := 0.
			if i:
				best = INF
				for k in range(maxi(lo,j-2),mini(hi,j+2)+1):
					var change := (j-k)-step
					var distance := cost[k]+.085*change*change
					if distance<best:
						prev = k
						best = distance
			parent[i*(span+1)+j] = prev
			next[j] = price+best
			if next[j]<low:
				low = next[j]
				winner = j
		lo = first
		hi = last
		var temp := cost
		cost = next
		next = temp
		ideal += step
	for i in range(n-1,-1,-1):
		profile[i] = winner
		winner = parent[i*(span+1)+winner]
	return profile

static func flex_sections(grid: Grid,a: Vector3,b: Vector3,salt: int) -> Array[Dictionary]:
	var line := b-a
	var along := 0 if absf(line.x)>absf(line.z) else 2
	if absf(line[along])<.001: return []
	var across := 2-along
	var profile := flex_profile(grid,a,b,along,salt)
	var parts := [[],[]]
	for box: AABB in grid.spans():
		var start := roundi((box.position[along]-grid._start[along])/grid._h[along])
		var end := start+roundi(box.size[along]/grid._h[along])
		while start<end:
			var next := start+1
			while next<end and profile[next]==profile[start]: next += 1
			var centre := grid._start[across]+profile[start]*grid._h[across]
			for side in 2:
				var lo := box.position
				var hi := box.end
				lo[along] = grid._start[along]+start*grid._h[along]
				hi[along] = grid._start[along]+next*grid._h[along]
				if side: lo[across] = maxf(lo[across],centre)
				else: hi[across] = minf(hi[across],centre)
				if hi[across]-lo[across]>.5*grid._h[across]:
					parts[side].append(AABB(lo,hi-lo))
			start = next
	var result: Array[Dictionary] = []
	for side in parts:
		if not side: return []
		var half := subset(grid,side)
		if half.count<grid._total*.055: return []
		half.spans()
		var groups := half.slab_islands()
		# A through crack can intersect a previous opening twice. Keep
		# every resulting island and its own contact geometry; cancelling
		# the fracture here would leave a full rectangular panel.
		if groups.is_empty(): return []
		for data in groups:
			data.grid = half if groups.size()==1 else subset(half,data.spans)
			result.append(data)
	return result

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
