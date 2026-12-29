extends RefCounted
## One destructible member in its original local space. The grid fits the
## box exactly, even for a window thinner than the requested pitch.
## Own each instance on one thread at a time. Only mesh() creates a resource.

enum Finish { PLAIN, BRICK, POST, SLAB }
var finish := Finish.PLAIN
var framed_glass := false
var loose: Array[AABB] = []
var count: int
var fraction: float = 1.0
var bearing: float = 1.0
var _size: Vector3
var _start: Vector3
var _n: Vector3i
var _h: Vector3
var _stride: Vector3i
var _base: int
var _total: int
# One empty sentinel cell on every side. X is contiguous, followed by Z,
# then Y. Vertices use the lower corner of the cell at the same address.
var _solid: PackedByteArray
var _layers: PackedInt32Array
var _punctured: PackedByteArray
var _straight: int
var _split_slab := false
var _bounds_min: Vector3i
var _bounds_max: Vector3i
var _skin: Array = []
var _cut: Array = []
var _boxes: Array[AABB] = []
# Published as an immutable snapshot. Projectile sweeps need *all* the
# surviving spans, while the Jolt compound uses only the eight largest.
var _spans: Array[AABB] = []

func _init(size: Vector3, pitch: float) -> void:
	assert(size.is_finite() and size[size.min_axis_index()] > 0.0 and pitch > 0.0)
	_size = size
	_start = -size * 0.5
	_n = Vector3i((size / pitch - Vector3.ONE * 0.00001).ceil()).max(Vector3i.ONE)
	_h = size / Vector3(_n)
	_stride = Vector3i(1, (_n.x + 2) * (_n.z + 2), _n.x + 2)
	_base = _stride.x + _stride.z + _stride.y
	_bounds_min = _n
	_straight = _n.x * _n.z
	_total = _straight * _n.y
	count = _total
	_layers.resize(_n.y)
	_layers.fill(_straight)
	_punctured.resize(_stride.y)
	_solid.resize(_stride.y * (_n.y + 2))
	_solid.fill(1)
	for p: int in _stride.y:
		_solid[p] = 0
		_solid[_solid.size() - 1 - p] = 0
	for y: int in range(1, _n.y + 1):
		var row: int = y * _stride.y
		for x: int in _stride.z:
			_solid[row + x] = 0
			_solid[row + _stride.y - 1 - x] = 0
		for z: int in range(1, _n.z + 1):
			_solid[row + z * _stride.z] = 0
			_solid[row + (z + 1) * _stride.z - 1] = 0

# Snapshot the committed occupancy before handing it to another worker.
# Start with a one-cell shell to avoid filling the source grid twice.
# Geometry, contacts and loose masonry are derived per commit.
func duplicate_grid():
	var next = get_script().new(_size,_size.length())
	next.finish = finish
	next.framed_glass = framed_glass
	next._n = _n
	next._h = _h
	next._stride = _stride
	next._base = _base
	next._total = _total
	next._straight = _straight
	next._bounds_min = _bounds_min
	next._bounds_max = _bounds_max
	next._split_slab = _split_slab
	next._solid = _solid.duplicate()
	next._layers = _layers.duplicate()
	next._punctured = _punctured.duplicate()
	next.count = count
	next.fraction = fraction
	next.bearing = bearing
	return next

func carve(local: Vector3, radius: float) -> int:
	loose.clear()
	if count == 0 or not local.is_finite() or not is_finite(radius) or radius <= 0.0:
		return 0
	# The same local hit always carves the same shell. Avoid noise evaluation
	# inside the guaranteed core or outside its largest possible reach.
	var scale: float = minf(radius * 0.22, 0.23)
	var reach: float = radius + scale
	var outer: float = reach * reach
	var inner: float = (radius - scale) * (radius - scale)
	var first: Vector3 = _start + _h * 0.5 - local
	if (first.abs().max((first + _size - _h).abs())).length_squared() < inner:
		var all: int = count
		_solid.fill(0)
		count = 0
		fraction = 0.0
		bearing = 0.0
		_skin = []
		_cut = []
		_boxes = []
		_spans = []
		return all
	var low: Vector3i = Vector3i(((-Vector3.ONE * reach - first) / _h).ceil()).max(Vector3i.ZERO)
	var high: Vector3i = Vector3i(((Vector3.ONE * reach - first) / _h).floor()).min(_n - Vector3i.ONE)
	var deleted: int = 0
	for y: int in range(low.y, high.y + 1):
		var dy: float = first.y + y * _h.y
		var previous: int = deleted
		for z: int in range(low.z, high.z + 1):
			var dz: float = first.z + z * _h.z
			var yz: float = dy * dy + dz * dz
			if yz >= outer:
				continue
			var row: int = z * _stride.z
			var p: int = _base + y * _stride.y + row
			var left: int = _n.x
			var right: int = -1
			for x: int in range(low.x, high.x + 1):
				if not _solid[p + x]:
					continue
				var dx: float = first.x + x * _h.x
				var d2: float = yz + dx * dx
				if d2 >= outer:
					continue
				if d2 >= inner:
					var noise: float = 0.42 * sin(9 * dx + 5 * dy - 4 * dz) * cos(8 * dy + 5 * dz)
					noise += 0.32 * sin(21 * dy + 13 * dz - 6 * dx) + 0.26 * sin(32 * dx + 16 * dy + 17 * dz)
					if finish==Finish.BRICK:
						# A staggered bed joint tears a whole brick end out at
						# once. Sample in member space, even after it rotates.
						var course := floori((y+.5)*_h.y/.105)
						var along := (x+.5)*_h.x if _size.x>_size.z else (z+.5)*_h.z
						var brick := floori(along/.255+.5*(course&1))
						noise = .25*noise+.75*sin(course*17.23+brick*7.41)
					var limit: float = radius + scale * noise
					if d2 >= limit * limit:
						continue
				_solid[p + x] = 0
				deleted += 1
				left = mini(left, x)
				right = x
				if not _punctured[row + x]:
					_punctured[row + x] = 1
					_straight -= 1
			if right >= 0:
				_bounds_min = _bounds_min.min(Vector3i(left, y, z))
				_bounds_max = _bounds_max.max(Vector3i(right, y, z))
		_layers[y] -= deleted - previous
	return _commit_removal(deleted)

# A crack advances in the plane of a panel, penetrating its depth. Both
# endpoints are member-local. Reuse them and the salt as the tip advances.
# Re-evaluating an old prefix can only find empty cells, never heal a hole.
func fracture(from: Vector3,to: Vector3,half_width: float,progress: float,salt: int,depth_axis := -1) -> int:
	loose.clear()
	if not count or not from.is_finite() or not to.is_finite(): return 0
	if not is_finite(progress) or progress<=0. or not is_finite(half_width) or half_width<=0.: return 0
	var d := _size.min_axis_index() if depth_axis==-1 else depth_axis
	if d<0 or d>2: return 0
	var u := (d+1)%3
	var v := (d+2)%3
	var origin := Vector2(from[u],from[v])
	var line := Vector2(to[u],to[v])-origin
	var length := line.length()
	if length<.0001 or not is_finite(length): return 0
	progress = minf(progress,1.)
	var pitch := maxf(_h[u],_h[v])
	var steps := clampi(ceili(length/maxf(.4,pitch*3.)),3,24)
	var rng := RandomNumberGenerator.new()
	rng.seed = salt
	var side := line.orthogonal()/length
	var amplitude := minf(length*.16,maxf(.48,2.6*pitch))
	var a := origin
	var deleted := 0
	for i in steps:
		var t := float(i+1)/steps
		var b := origin+line*t
		if i+1<steps: b += side*amplitude*rng.randf_range(-1.,1.)
		var radius := half_width*rng.randf_range(.82,1.33)*(1.28-.5*t)
		deleted += _slit(a,b,radius,progress*steps-i,d,u,v)
		if steps>=5 and (i==floori(steps/3.) or i==floori(2.*steps/3.)) and progress>t:
			# A side branch consumes additional travel after its root has
			# opened. Both bends exist even in a partial advance.
			var sign_side := -1. if i*2>steps else 1.
			var arm := (line*rng.randf_range(.08,.18)
				+side*length*sign_side*rng.randf_range(.11,.24))
			var elbow := b+arm*.5+line*rng.randf_range(-.06,.06)
			var branch := (progress-t)*2./minf(.33,1.-t)
			deleted += _slit(b,elbow,radius*.7,branch,d,u,v)
			if branch>1.: deleted += _slit(elbow,b+arm,radius*.5,branch-1.,d,u,v)
		if progress<=t: break
		a = b
	if d==1 and deleted and finish==Finish.SLAB: _split_slab = true
	return _commit_removal(deleted)

# Rasterise just the segment's footprint, then clear its occupied columns.
# Use the full segment for distance even at partial progress. The tip gate
# determines which cells are reachable, so repeated stages are idempotent.
func _slit(a: Vector2,b: Vector2,width: float,tip: float,d: int,u: int,v: int) -> int:
	var delta := b-a
	if delta.length_squared()<1.e-10 or tip<=0.: return 0
	var along := delta/delta.length_squared()
	# A diagonal split needs at least half a cell diagonal of coverage.
	var pitch := Vector2(_h[u],_h[v])
	var radius := maxf(width,pitch.length()*.501)
	var first := Vector2(_start[u],_start[v])+.5*pitch
	var pad := Vector2.ONE*radius
	var low := Vector2i(((a.min(b)-pad-first)/pitch).ceil()).max(Vector2i.ZERO)
	var high := Vector2i(((a.max(b)+pad-first)/pitch).floor()).min(Vector2i(_n[u]-1,_n[v]-1))
	var deleted := 0
	var cell := Vector3i.ZERO
	for j in range(low.y,high.y+1):
		cell[v] = j
		var row := _base+j*_stride[v]
		for i in range(low.x,high.x+1):
			var point := first+Vector2(i,j)*pitch-a
			var t := clampf(point.dot(along),0.,1.)
			if t>tip or (point-delta*t).length_squared()>radius*radius: continue
			cell[u] = i
			var base := row+i*_stride[u]
			for k in _n[d]:
				var index := base+k*_stride[d]
				if not _solid[index]: continue
				cell[d] = k
				_solid[index] = 0
				deleted += 1
				_layers[cell.y] -= 1
				var path := cell.x+cell.z*_stride.z
				if not _punctured[path]:
					_punctured[path] = 1
					_straight -= 1
				_bounds_min = _bounds_min.min(cell)
				_bounds_max = _bounds_max.max(cell)
	return deleted

# A path can contain many segments. Recompute bearing, unbonding and
# cached surfaces only once, after the last cell update on this worker.
func _commit_removal(deleted: int) -> int:
	if deleted:
		if (finish==Finish.BRICK or framed_glass) and deleted<count:
			deleted += _unbond(count-deleted)
		count -= deleted
		fraction = float(count) / _total
		bearing = float(_minimum_layer()) / (_n.x * _n.z)
		if bearing > 0.0 and not _straight and not _connected():
			bearing = 0.0
		_skin = []
		_cut = []
		_boxes = []
		_spans = []
	return deleted

# Retain only masonry or glazing connected to the panel perimeter.
# The two thin plaster faces are never anchors. Accounting, ray picking
# and the rendered cut all consume the same pruned occupancy.
func _unbond(remaining: int) -> int:
	var seen := _solid.duplicate()
	var offsets := PackedInt32Array([1,-1,_stride.z,-_stride.z,_stride.y,-_stride.y])
	var todo: PackedInt32Array
	todo.resize(remaining)
	var removed := 0
	var along_x := _size.x>_size.z
	var first_top := _n.y*_stride.y
	for start in range(_stride.y,first_top+_stride.y):
		if not seen[start]: continue
		todo[0] = start
		seen[start] = 0
		var length := 1
		var cursor := 0
		var anchored := false
		while cursor<length:
			var i := todo[cursor]
			cursor += 1
			if not anchored:
				var lateral := i%_stride.z if along_x else floori(float(i%_stride.y)/_stride.z)
				anchored = i<2*_stride.y or i>=first_top or lateral==1 or lateral==(_n.x if along_x else _n.z)
			for offset in offsets:
				if seen[i+offset]:
					seen[i+offset] = 0
					todo[length] = i+offset
					length += 1
		if anchored and length>3: continue
		var low := _n
		var high := Vector3i.ZERO
		for j in length:
			var i := todo[j]
			_solid[i] = 0
			var q := i-_base
			var y := floori(float(q)/_stride.y)
			var cell := Vector3i(q%_stride.z,y,floori(float(q%_stride.y)/_stride.z))
			low = low.min(cell)
			high = high.max(cell)
			_layers[y] -= 1
			if not _punctured[q%_stride.y]:
				_punctured[q%_stride.y] = 1
				_straight -= 1
		_bounds_min = _bounds_min.min(low)
		_bounds_max = _bounds_max.max(high)
		removed += length
		if not framed_glass and loose.size()<2 and length>=4:
			var bounds := AABB(_start+Vector3(low)*_h,Vector3(high-low+Vector3i.ONE)*_h)
			var volume := length*_h.x*_h.y*_h.z
			var size := bounds.size*pow(volume/bounds.get_volume(),1./3.)
			loose.append(AABB(bounds.get_center()-.5*size,size))
	return removed

func _minimum_layer() -> int:
	var smallest: int = _n.x * _n.z
	for area: int in _layers:
		smallest = mini(smallest, area)
	return smallest

# An oblique through-cut can leave every layer occupied but prevent any
# path from the foot to the head. Only flood if no straight path remains.
func _connected() -> bool:
	var seen: PackedByteArray = _solid.duplicate()
	var todo: PackedInt32Array
	todo.resize(count)
	var length: int = 0
	for p: int in range(_stride.y, 2 * _stride.y):
		if seen[p]:
			todo[length] = p
			seen[p] = 0
			length += 1
	var cursor: int = 0
	var top: int = _n.y * _stride.y
	var offsets: PackedInt32Array = PackedInt32Array([_stride.y, -_stride.y, -1, 1, -_stride.z, _stride.z])
	while cursor < length:
		var i: int = todo[cursor]
		if i >= top:
			return true
		cursor += 1
		for offset: int in offsets:
			if seen[i + offset]:
				seen[i + offset] = 0
				todo[length] = i + offset
				length += 1
	return false

# Slab clip and voxel DDA. Distance is metric even when direction isn't unit.
func ray(from: Vector3, direction: Vector3) -> float:
	if count == 0 or direction.is_zero_approx() or not direction.is_finite() or not from.is_finite():
		return -1.0
	var unit: Vector3 = direction.normalized()
	var enter: float = 0.0
	var exit: float = INF
	var sign_step: Vector3i = Vector3i(unit.sign())
	var next: Vector3 = Vector3.INF
	var interval: Vector3 = Vector3.INF
	for d: int in 3:
		if unit[d] == 0.0:
			if from[d] < _start[d] or from[d] > -_start[d]:
				return -1.0
		else:
			var a: float = (_start[d] - from[d]) / unit[d]
			var b: float = (-_start[d] - from[d]) / unit[d]
			enter = maxf(enter, minf(a, b))
			exit = minf(exit, maxf(a, b))
	if enter > exit:
		return -1.0
	var cell: Vector3i = Vector3i(((from + unit * (enter + 0.000001) - _start) / _h).floor())
	cell = cell.clamp(Vector3i.ZERO, _n - Vector3i.ONE)
	for d: int in 3:
		if sign_step[d] != 0:
			var boundary: int = cell[d] + int(sign_step[d] > 0)
			next[d] = (_start[d] + boundary * _h[d] - from[d]) / unit[d]
			interval[d] = _h[d] / absf(unit[d])
	var p: int = _base + cell.x + cell.y * _stride.y + cell.z * _stride.z
	while enter <= exit:
		if _solid[p]:
			return enter
		enter = next[next.min_axis_index()]
		for d: int in 3:
			if next[d] <= enter + 0.0000001:
				cell[d] += sign_step[d]
				if cell[d] < 0 or cell[d] >= _n[d]:
					return -1.0
				p += _stride[d] * sign_step[d]
				next[d] += interval[d]
	return -1.0

# Greedy, disjoint solid cuboids. Retain the eight largest, never span a
# hole merely to reduce shape count. Accurate queries use ray() above.
func boxes() -> Array[AABB]:
	if count == 0 or not _boxes.is_empty():
		return _boxes
	if count == _total:
		_boxes.append(AABB(_start, _size))
		_spans.append(_boxes[0])
		return _boxes
	# Reserve the untouched spans outside the damage bounds first. A single
	# notch near one end must not fragment the other end into thin strips.
	var low: Vector3i = Vector3i.ZERO
	var limit: Vector3i = _n
	for d: int in [1, 2, 0]:
		if low[d] < _bounds_min[d]:
			var end: Vector3i = limit
			end[d] = _bounds_min[d]
			_offer_box(low, end - low)
			low[d] = _bounds_min[d]
		if limit[d] > _bounds_max[d] + 1:
			var begin: Vector3i = low
			begin[d] = _bounds_max[d] + 1
			_offer_box(begin, limit - begin)
			limit[d] = begin[d]
	var remaining: PackedByteArray = _solid.duplicate()
	var plane: int = _stride.y
	var row: int = _stride.z
	for y: int in range(low.y, limit.y):
		for z: int in range(low.z, limit.z):
			var base: int = _base + y * plane + z * row
			var x: int = low.x
			while x < limit.x:
				if not remaining[base + x]:
					x += 1
					continue
				var index: int = base + x
				var width: int = 1
				while x + width < limit.x and remaining[index + width]:
					width += 1
				var depth: int = 1
				while z + depth < limit.z and _fits(remaining, index + depth * row, width, 1):
					depth += 1
				var height: int = 1
				while y + height < limit.y and _fits(remaining, index + height * plane, width, depth):
					height += 1
				for j: int in height:
					for k: int in depth:
						var offset: int = index + j * plane + k * row
						for i: int in width:
							remaining[offset + i] = 0
				_offer_box(Vector3i(x, y, z), Vector3i(width, height, depth))
				x += width
	if _split_slab: _fit_lips()
	return _boxes

# A long crack can make the greedy decomposition keep only thin strips.
# For low coverage, also try four bands along the opening. Each band
# keeps both intact lips, never bridges the gap, and uses at most two
# boxes. Spans remain the exact disjoint decomposition used by sweeps.
func _fit_lips() -> void:
	var covered := 0.
	for box in _boxes: covered += box.get_volume()
	var unit_volume := _h.x*_h.y*_h.z
	if covered>=.85*count*unit_volume: return
	var extent := _bounds_max-_bounds_min
	var d := 0 if extent.x>=extent.z else 2
	var v := 2-d
	var bands: Array[Vector2i] = []
	for i in _n[d]:
		var lo := _n[v]
		var hi := 0
		var base := i*_stride[d]
		for j in range(_bounds_min[v],_bounds_max[v]+1):
			if _punctured[base+j*_stride[v]]:
				lo = mini(lo,j)
				hi = j+1
		bands.append(Vector2i(lo,hi))
	var candidates: Array[AABB] = []
	_band(bands,0,bands.size(),d,2,candidates)
	var area := 0.
	for box in candidates: area += box.get_volume()
	if area>covered: _boxes = candidates

func _band(bands: Array[Vector2i],begin: int,end: int,d: int,depth: int,out: Array[AABB]) -> void:
	var v := 2-d
	var low := _n[v]
	var high := 0
	var width := end-begin
	var prefix: PackedInt32Array
	if depth: prefix.resize(width)
	for i in range(begin,end):
		low = mini(low,bands[i].x)
		high = maxi(high,bands[i].y)
		if depth: prefix[i-begin] = (i+1-begin)*maxi(high-low,0)
	if depth and width>1 and high>low:
		var cost := prefix[width-1]
		var split := (begin+end)>>1
		var a := _n[v]
		var b := 0
		for i in range(end-1,begin,-1):
			a = mini(a,bands[i].x)
			b = maxi(b,bands[i].y)
			var loss := prefix[i-begin-1]+(end-i)*maxi(b-a,0)
			if loss<cost:
				cost = loss
				split = i
		if cost<prefix[width-1] or depth>1:
			_band(bands,begin,split,d,depth-1,out)
			_band(bands,split,end,d,depth-1,out)
			return
	var origin := _start
	var size := _size
	origin[d] += begin*_h[d]
	size[d] = width*_h[d]
	if low>0:
		size[v] = low*_h[v]
		out.append(AABB(origin,size))
	if high>0 and high<_n[v]:
		origin[v] += high*_h[v]
		size[v] = (_n[v]-high)*_h[v]
		out.append(AABB(origin,size))

func spans() -> Array[AABB]:
	if _spans.is_empty(): boxes()
	return _spans

# Bit i samples the centre of bin i on the edge, always in increasing
# material coordinates. A sample belongs to a half-open voxel interval.
static func _edge_samples(first: int, end: int, size: int) -> int:
	return (1 << ceili(16. * end / size - .5)) - (1 << ceili(16. * first / size - .5))

# The spans are an exact, disjoint tiling of the remaining cells. Flooding
# their common faces is equivalent to six-neighbour connectivity, including
# a surviving bridge on just one layer. A shared edge or corner carries no
# load. Never use the reduced Jolt boxes for this decision.
func slab_islands() -> Array[Dictionary]:
	var islands: Array[Dictionary] = []
	if not count: return islands
	if count == _total:
		var full: Array[AABB] = [AABB(_start, _size)]
		islands.append({"count":count, "center":Vector3.ZERO,
			"edge":PackedInt32Array([65535,65535,65535,65535]), "spans":full, "boxes":full.duplicate()})
		return islands
	# Normal callers have already built these on the private cut worker.
	# A read before publication must not write the source's lazy caches.
	if _spans.is_empty():
		var copy = duplicate_grid()
		copy.boxes()
		return copy.slab_islands()
	var lo: Array[Vector3i] = []
	var hi: Array[Vector3i] = []
	var pending := PackedInt32Array()
	for i in _spans.size():
		var span := _spans[i]
		lo.append(Vector3i(((span.position-_start)/_h).round()))
		hi.append(lo[i]+Vector3i((span.size/_h).round()))
		pending.append(i)
	var remaining := pending.size()
	var stack := PackedInt32Array()
	stack.resize(remaining)
	var margin := .25*_h[_h.min_axis_index()]
	while remaining:
		remaining -= 1
		stack[0] = pending[remaining]
		var depth := 1
		var pieces: Array[AABB] = []
		var edges := PackedInt32Array([0,0,0,0])
		var cells := 0
		var moment := Vector3.ZERO
		while depth:
			depth -= 1
			var i := stack[depth]
			var a := lo[i]
			var b := hi[i]
			var size := b-a
			var weight := size.x*size.y*size.z
			cells += weight
			moment += _spans[i].get_center()*weight
			pieces.append(_spans[i])
			if a.x==0: edges[0] |= _edge_samples(a.z,b.z,_n.z)
			if b.x==_n.x: edges[1] |= _edge_samples(a.z,b.z,_n.z)
			if a.z==0: edges[2] |= _edge_samples(a.x,b.x,_n.x)
			if b.z==_n.z: edges[3] |= _edge_samples(a.x,b.x,_n.x)
			var reach := _spans[i].grow(margin)
			for k in range(remaining-1,-1,-1):
				var j := pending[k]
				if not reach.intersects(_spans[j]): continue
				var overlap := b.min(hi[j])-a.max(lo[j])
				if overlap.x<0 or overlap.y<0 or overlap.z<0: continue
				if int(overlap.x==0)+int(overlap.y==0)+int(overlap.z==0)!=1: continue
				stack[depth] = j
				depth += 1
				remaining -= 1
				pending[k] = pending[remaining]
		if not islands and not remaining:
			islands.append({"count":cells, "center":moment/cells, "edge":edges,
				"spans":_spans.duplicate(), "boxes":_boxes.duplicate()})
			return islands
		# Give each separated piece its own collision budget. The existing
		# lip fit can cover more of a diagonal than the eight largest spans.
		var proxies := _island_boxes(pieces)
		var rank := islands.size()
		while rank and islands[rank-1].count<cells: rank -= 1
		islands.insert(rank, {"count":cells, "center":moment/cells, "edge":edges,
			"spans":pieces, "boxes":proxies})
	return islands

func _island_boxes(pieces: Array[AABB]) -> Array[AABB]:
	if pieces.size()<=8: return pieces.duplicate()
	var fitted: Array[AABB] = []
	var coverage := 0.
	for box in _boxes:
		var sample := box.position+_h*.5
		for span in pieces:
			if span.has_point(sample):
				fitted.append(box)
				coverage += box.get_volume()
				break
	var largest := pieces.duplicate()
	largest.sort_custom(func(a: AABB,b: AABB) -> bool: return a.get_volume()>b.get_volume())
	largest.resize(8)
	for box in largest: coverage -= box.get_volume()
	return fitted if coverage>0. else largest

func _offer_box(first: Vector3i, extent: Vector3i) -> void:
	var box: AABB = AABB(_start + Vector3(first) * _h, Vector3(extent) * _h)
	_spans.append(box)
	var rank: int = 0
	while rank < _boxes.size() and _boxes[rank].get_volume() >= box.get_volume():
		rank += 1
	if rank < 8:
		_boxes.insert(rank, box)
		if _boxes.size() > 8:
			_boxes.pop_back()

func _fits(data: PackedByteArray, p: int, width: int, depth: int) -> bool:
	for k: int in depth:
		for i: int in width:
			if not data[p + i]:
				return false
		p += _stride.z
	return true

class Surface:
	var positions: PackedVector3Array
	var normals: PackedVector3Array
	var uvs: PackedVector2Array
	# Section detail is packed alongside the original surface. X is a
	# rim weight, Y distinguishes plaster over brick and steel rods.
	var detail: PackedVector2Array
	var indices: PackedInt32Array

	func quad(a: Vector3, b: Vector3, c: Vector3, d: Vector3, axis: int, side: int, size: Vector3, skin: bool) -> void:
		var n: Vector3 = (c - a).cross(d - b).normalized() * side
		var base: int = positions.size()
		positions.append(a)
		positions.append(b)
		positions.append(c)
		positions.append(d)
		var u: int = 2 if axis == 0 else 0
		var v: int = 2 if axis == 1 else 1
		var du: float = -1.0 if (axis == 0 and side > 0) or (axis == 2 and side < 0) else 1.0
		var dv: float = 1.0 if axis == 1 and side > 0 else -1.0
		if skin:
			du /= size[u]
			dv /= size[v]
		for i: int in range(base, base + 4):
			normals.append(n)
			var p: Vector3 = positions[i]
			uvs.append(Vector2(0.5 + p[u] * du, 0.5 + p[v] * dv))
		# Godot front faces are clockwise as viewed from outside.
		indices.append(base)
		indices.append(base + 2 if side > 0 else base + 1)
		indices.append(base + 1 if side > 0 else base + 2)
		indices.append(base)
		indices.append(base + 3 if side > 0 else base + 2)
		indices.append(base + 2 if side > 0 else base + 3)

	func arrays() -> Array:
		var result: Array = []
		if not positions.is_empty():
			result.resize(Mesh.ARRAY_MAX)
			result[Mesh.ARRAY_VERTEX] = positions
			result[Mesh.ARRAY_NORMAL] = normals
			result[Mesh.ARRAY_TEX_UV] = uvs
			if detail.size(): result[Mesh.ARRAY_TEX_UV2] = detail
			result[Mesh.ARRAY_INDEX] = indices
		return result

class Rim:
	var delta: PackedVector3Array
	var refs: PackedByteArray
	var corners: Array[Vector4i] = []

	func _init(length: int) -> void:
		delta.resize(length)
		refs.resize(length)

# Smooth only vertices touching a cut. Each contributes the same point
# to every incident quad; neighbouring skin faces cannot split at a seam.
func _find_rim(rim: Rim) -> void:
	for d: int in 3:
		var u: int = (d + 1) % 3
		var v: int = (d + 2) % 3
		var s: int = _stride[d]
		var su: int = _stride[u]
		var sv: int = _stride[v]
		var du: Vector3 = Vector3.ZERO
		var dv: Vector3 = Vector3.ZERO
		du[u] = _h[u] * 0.42
		dv[v] = _h[v] * 0.42
		var point: Vector3i = Vector3i.ZERO
		for q: int in range(maxi(1, _bounds_min[d]), mini(_n[d], _bounds_max[d] + 2)):
			point[d] = q
			for j: int in range(_bounds_min[v], _bounds_max[v] + 1):
				point[v] = j
				var row: int = _base + q * s + j * sv
				for i: int in range(_bounds_min[u], _bounds_max[u] + 1):
					var p: int = row + i * su
					var side: int = _solid[p - s] - _solid[p]
					if not side:
						continue
					point[u] = i
					rim.corners.append(Vector4i(point.x, point.y, point.z, side * (d + 1)))
					rim.delta[p] += du + dv
					rim.delta[p + su] += dv - du
					rim.delta[p + sv] += du - dv
					rim.delta[p + su + sv] -= du + dv
					rim.refs[p] += 1
					rim.refs[p + su] += 1
					rim.refs[p + sv] += 1
					rim.refs[p + su + sv] += 1
	# Project tangential displacements onto the original exterior planes.
	for p: int in rim.refs.size():
		if not rim.refs[p]:
			continue
		var shift: Vector3 = rim.delta[p] / rim.refs[p]
		if finish==Finish.BRICK: shift *= .33
		var x: int = p % _stride.z
		var z: int = floori(float(p % _stride.y) / _stride.z)
		var y: int = floori(float(p) / _stride.y)
		if x == 1 or x == _n.x + 1:
			shift.x = 0.0
		if y == 1 or y == _n.y + 1:
			shift.y = 0.0
		if z == 1 or z == _n.z + 1:
			shift.z = 0.0
		# Keep the same material coordinates as the worker mesh. A shared
		# corner retreats in both skin and section, never opening a seam.
		if finish==Finish.POST or finish==Finish.SLAB:
			var grain := (p*2654435761)&0x3fffffff
			grain ^= grain>>13
			var corner := Vector3i(x,y,z)
			shift *= .56
			for axis in 3:
				var q := (float((grain>>(10*axis))&1023)-511.5)*(.185/511.5)
				if corner[axis]==1: q = absf(q)
				elif corner[axis]==_n[axis]+1: q = -absf(q)
				shift[axis] += _h[axis]*q
		rim.delta[p] = shift

func _face(out: Surface, rim: Rim, point: Vector3i, d: int, side: int, w: int, h: int, skin: bool) -> void:
	var u: int = (d + 1) % 3
	var v: int = (d + 2) % 3
	var p: int = _base + point.x + point.y * _stride.y + point.z * _stride.z
	var s: int = w * _stride[u]
	var t: int = h * _stride[v]
	var a: Vector3 = _start + Vector3(point) * _h
	var du: Vector3 = Vector3.ZERO
	var dv: Vector3 = Vector3.ZERO
	du[u] = w * _h[u]
	dv[v] = h * _h[v]
	out.quad(a + rim.delta[p], a + du + rim.delta[p + s], a + du + dv + rim.delta[p + s + t],
			a + dv + rim.delta[p + t], d, side, _size, skin)
	if finish!=Finish.PLAIN:
		var brick := 1. if finish==Finish.BRICK else 0.
		out.detail.append(Vector2(mini(1,rim.refs[p]),brick))
		out.detail.append(Vector2(mini(1,rim.refs[p+s]),brick))
		out.detail.append(Vector2(mini(1,rim.refs[p+s+t]),brick))
		out.detail.append(Vector2(mini(1,rim.refs[p+t]),brick))

# Keep a single-cell rim next to deformed vertices. All remaining coplanar
# exterior cells can be combined into rectangles with continuous UVs.
func _plane(out: Surface, rim: Rim, d: int, side: int) -> void:
	var u: int = (d + 1) % 3
	var v: int = (d + 2) % 3
	var w: int = _n[u]
	var h: int = _n[v]
	var point: Vector3i = Vector3i.ZERO
	point[d] = _n[d] if side > 0 else 0
	if count == _total or (side < 0 and _bounds_min[d] > 0) or (side > 0 and _bounds_max[d] < _n[d] - 1):
		_face(out, rim, point, d, side, w, h, true)
		return
	var su: int = _stride[u]
	var sv: int = _stride[v]
	var offset: int = _stride[d] if side > 0 else 0
	var mask: PackedByteArray
	mask.resize(w * h)
	for j: int in h:
		point[v] = j
		var row: int = _base + point[d] * _stride[d] + j * sv
		for i: int in w:
			var p: int = row + i * su
			if not _solid[p - offset]:
				continue
			if rim.refs[p] or rim.refs[p + su] or rim.refs[p + sv] or rim.refs[p + su + sv]:
				point[u] = i
				_face(out, rim, point, d, side, 1, 1, true)
			else:
				mask[j * w + i] = 1
	for j: int in h:
		var i: int = 0
		while i < w:
			var first: int = j * w + i
			if not mask[first]:
				i += 1
				continue
			var width: int = 1
			while i + width < w and mask[first + width]:
				width += 1
			var height: int = 1
			while j + height < h:
				var complete: bool = true
				for k: int in width:
					if not mask[first + height * w + k]:
						complete = false
						break
				if not complete:
					break
				height += 1
			for k: int in height:
				for l: int in width:
					mask[first + k * w + l] = 0
			point[u] = i
			point[v] = j
			_face(out, rim, point, d, side, width, height, true)
			i += width

# Rebuild reinforcement only at transitions from occupied to empty cells.
# Both ends of a severed column can carry stubs. A later hit that removes
# their host also removes the stubs. They have no independent colliders.
func _reinforce(out: Surface, rim: Rim) -> void:
	var roots: PackedVector3Array
	var post := finish==Finish.POST
	for c: Vector4i in rim.corners:
		var d := absi(c.w)-1
		if post!=(d==1): continue
		var layer := (c.x+c.z)%2*(_n.y-1) if _n.y>2 else (_n.y>>1)
		if not post and c.y!=layer: continue
		var dir := Vector3.ZERO
		dir[d] = signi(c.w)
		var half := Vector3.ONE*.5
		half[d] = 0.
		var root := _start+(Vector3(c.x,c.y,c.z)+half)*_h
		if post and (absf(root.x)<_size.x*.19 or absf(root.z)<_size.z*.19): continue
		var busy := false
		for anchor in roots:
			if root.distance_squared_to(anchor)<(.054 if post else .155):
				busy = true
				break
		if busy: continue
		roots.append(root)
		var salt := c.x*37+c.y*19+c.z*13
		var up := Vector3.RIGHT if post else Vector3.UP
		up = up.rotated(dir,salt*.97)
		var side := dir.cross(up)
		var width := .023 if post else .018
		var reach := (.25+.091*(salt%8))*(1. if post else .84)
		var bend := up*(.07+.047*(salt%6))+side*(sin(salt)*.13)
		var points := [root-dir*(_h[d]*.49),root+dir*reach*.37,root+dir*reach*.79+bend*.38,root+dir*reach+bend]
		var ring := [up*width,side*width,-up*width,-side*width]
		var first := out.positions.size()
		for i in 3:
			var a: Vector3 = points[i]
			var b: Vector3 = points[i+1]
			for j in 4:
				var s: Vector3 = ring[j]
				var t: Vector3 = ring[(j+1)%4]
				out.quad(a+s,a+t,b+t,b+s,d,1,_size,false)
		var end: Vector3 = points[3]
		out.quad(end+ring[0],end+ring[1],end+ring[2],end+ring[3],d,1,_size,false)
		for i in range(first,out.positions.size()):
			out.detail.append(Vector2(0.,2.))
		if roots.size()>=14: break

# Only one worker owns this grid. The extension returns the same indexed
# buffers as Surface.arrays(), in skin then section order. No shared scratch.
func prepare_native(kernel) -> bool:
	if not kernel or not count or count==_total or _skin or _cut: return false
	var packet := PackedVector3Array([Vector3(_n),Vector3(_bounds_min),Vector3(_bounds_max),_size,Vector3(finish,0,0)]).to_byte_array()
	packet.append_array(_solid)
	var bytes: PackedByteArray = kernel.surface(packet)
	if bytes.size()<8: return false
	var offset := 8
	var detailed := finish!=Finish.PLAIN
	var stride := 46 if detailed else 38
	var vertices := bytes.decode_u32(0)+bytes.decode_u32(4)
	if vertices==0 or bytes.size()!=8+vertices*stride: return false
	for lane in 2:
		var n := bytes.decode_u32(lane*4)
		if not n: continue
		var arrays := []
		arrays.resize(Mesh.ARRAY_MAX)
		arrays[Mesh.ARRAY_VERTEX] = bytes.slice(offset,offset+n*12).to_vector3_array()
		offset += n*12
		arrays[Mesh.ARRAY_NORMAL] = bytes.slice(offset,offset+n*12).to_vector3_array()
		offset += n*12
		arrays[Mesh.ARRAY_TEX_UV] = bytes.slice(offset,offset+n*8).to_vector2_array()
		offset += n*8
		if detailed:
			arrays[Mesh.ARRAY_TEX_UV2] = bytes.slice(offset,offset+n*8).to_vector2_array()
			offset += n*8
		arrays[Mesh.ARRAY_INDEX] = bytes.slice(offset,offset+n*6).to_int32_array()
		offset += n*6
		if lane==0: _skin = arrays
		else: _cut = arrays
	return true

# Worker-friendly staging. Call mesh() after handing the member back
# to the main thread. No mutable state is shared across members.
func prepare_mesh() -> void:
	if not count or not _skin.is_empty() or not _cut.is_empty():
		return
	var rim: Rim = Rim.new(_solid.size())
	var outer: Surface = Surface.new()
	var inner: Surface = Surface.new()
	if count != _total:
		_find_rim(rim)
		for c: Vector4i in rim.corners:
			_face(inner, rim, Vector3i(c.x, c.y, c.z), absi(c.w) - 1, signi(c.w), 1, 1, false)
		if finish==Finish.POST or finish==Finish.SLAB:
			_reinforce(inner,rim)
	for d: int in 3:
		_plane(outer, rim, d, -1)
		_plane(outer, rim, d, 1)
	_skin = outer.arrays()
	_cut = inner.arrays()

func mesh() -> ArrayMesh:
	if count == 0:
		return null
	prepare_mesh()
	var result: ArrayMesh = ArrayMesh.new()
	if not _skin.is_empty():
		result.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, _skin)
		result.surface_set_name(0, "skin")
	if not _cut.is_empty():
		result.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, _cut)
		result.surface_set_name(result.get_surface_count() - 1, "cut")
	return result
