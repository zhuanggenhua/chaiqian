extends RefCounted
## Adjacent uncut slabs already have a compression and shear reaction in
## DiaphragmBond. Their 20 mm construction gap is also inside Jolt's
## speculative contact band. Suppress this duplicate response only while
## the full common face shares the original material and motion regime.
## All decisions are made on the main thread, never by the packet worker.
const Structure = preload("res://office/structure.gd")
const CONTACT_BAND = "physics/jolt_physics_3d/simulation/speculative_contact_distance"

class Joint:
	var a: Structure.Unit
	var b: Structure.Unit
	var first: PhysicsBody3D
	var second: PhysicsBody3D
	var edges: Array[int] = []
	var expected := 0
	var live := false

var _by_edge: Array[Joint] = []
var _incident := {}
var _joints: Array[Joint] = []
var installed := 0
var restored := 0
var active := 0

# Reject L-shaped groups. A collision exception applies to the entire
# body and would also mask the free edge of the notch on such a group.
static func _rectangle(u: Structure.Unit, floors: Array, columns: Array) -> Rect2i:
	if u.retired or u.remnant or u.divided or u.leaves or u.folds or not u.ids:
		return Rect2i()
	var lo := Vector2i(4,4)
	var hi := Vector2i.ZERO
	for id in u.ids:
		if id>>4 != u.level: return Rect2i()
		var cell := Vector2i(id&3,(id>>2)&3)
		lo = lo.min(cell)
		hi = hi.max(cell)
		var slab: Structure.Part = floors[id]
		var post: Structure.Part = columns[id]
		if not slab or not post or not slab.alive or not post.alive: return Rect2i()
		if slab.vox or post.vox or slab.fitted or post.fitted or slab.fraction<1. or post.fraction<1.:
			return Rect2i()
	var box := Rect2i(lo,hi-lo+Vector2i.ONE)
	return box if box.get_area()==u.ids.size() else Rect2i()

static func _width(left: Rect2i, right: Rect2i, step: int) -> int:
	if not left.has_area() or not right.has_area(): return 0
	var along := 0 if step==1 else 1
	var across := 1-along
	if left.end[along]!=right.position[along]: return 0
	var span := mini(left.end[across],right.end[across])-maxi(left.position[across],right.position[across])
	# Every lane along the shorter side must be backed by a real bond.
	return span if span==mini(left.size[across],right.size[across]) else 0

static func _edge(i: int,j: int) -> int:
	return 2*mini(i,j)+int(absi(i-j)==1)

func bind(ties: Array, standing: Dictionary, floors: Array, columns: Array) -> void:
	clear()
	installed = 0
	restored = 0
	if OS.get_environment("CQ_COHESION").begins_with("0"): return
	if not ProjectSettings.has_setting(CONTACT_BAND): return
	var distance := float(ProjectSettings.get_setting_with_override(CONTACT_BAND))
	_by_edge.resize(512)
	var boxes := {}
	for u: Structure.Unit in standing:
		if standing[u].resident:
			boxes[u] = _rectangle(u,floors,columns)
	var groups := {}
	for tie in ties:
		var a: Structure.Unit = tie.source
		var b: Structure.Unit = tie.neighbor
		if a==b or a.level!=b.level or not boxes.has(a) or not boxes.has(b): continue
		var step: int = tie.across-tie.id
		if step!=1 and step!=4: continue
		if not tie.strip or tie.strip.cracked or tie.strip.broken: continue
		if tie.strength<=0. or not is_equal_approx(tie.strength,tie.scale): continue
		if tie.id not in a.ids or tie.across not in b.ids: continue
		var left: Structure.Part = floors[tie.id]
		var right: Structure.Part = floors[tie.across]
		var axis := 0 if step==1 else 2
		var gap := right.bounds.position[axis]-left.bounds.end[axis]
		if gap<-.0001 or gap>distance+.0001 or absf(left.pos.y-right.pos.y)>.0001: continue
		# Reject thin plates where a full-depth step could precede the
		# mixed-mode first-crack displacement in Kernel::transverse.
		if minf(left.size.y,right.size.y)<=.036*tie.strength: continue
		var key := Vector2i((a.level<<4)+a.quadrant,(b.level<<4)+b.quadrant)
		var joint: Joint = groups.get(key)
		if not joint:
			var width := _width(boxes[a],boxes[b],step)
			if width==0: continue
			joint = Joint.new()
			joint.a = a
			joint.b = b
			joint.first = standing[a].tile
			joint.second = standing[b].tile
			joint.expected = width
			groups[key] = joint
		var index := _edge(tie.id,tie.across)
		if index not in joint.edges: joint.edges.append(index)
	for joint: Joint in groups.values():
		if joint.edges.size()!=joint.expected or not joint.first or not joint.second: continue
		if joint.first==joint.second: continue
		joint.first.add_collision_exception_with(joint.second)
		joint.second.add_collision_exception_with(joint.first)
		joint.live = true
		_joints.append(joint)
		for index in joint.edges: _by_edge[index] = joint
		for u in [joint.a,joint.b]:
			if not _incident.has(u): _incident[u] = []
			_incident[u].append(joint)
	installed = _joints.size()
	active = installed

func _restore(joint: Joint) -> void:
	if not joint.live: return
	joint.live = false
	for index in joint.edges: _by_edge[index] = null
	if is_instance_valid(joint.first) and is_instance_valid(joint.second):
		joint.first.remove_collision_exception_with(joint.second)
		joint.second.remove_collision_exception_with(joint.first)
	restored += 1
	active -= 1

# Native strip events include the first crack (before final pullout).
# A single split lane exposes the whole pair, including the opposite lip.
func open(i: int,j: int) -> void:
	if not active: return
	var pair := _by_edge[_edge(i,j)]
	if pair: _restore(pair)

func edit(u: Structure.Unit) -> void:
	if not active or not _incident.has(u): return
	for pair: Joint in _incident[u]: _restore(pair)
	_incident.erase(u)

# A free slab can rotate onto the top of a still-supported slab. Restore
# that interface before the very first step with differential gravity.
func handoff(released: Dictionary) -> void:
	if not active: return
	for u: Structure.Unit in released:
		if not _incident.has(u): continue
		for pair: Joint in _incident[u]:
			if pair.live and (not released.has(pair.a) or not released.has(pair.b)):
				_restore(pair)

func clear() -> void:
	for pair in _joints: _restore(pair)
	_joints.clear()
	_incident.clear()
	_by_edge.clear()
