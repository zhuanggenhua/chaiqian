extends Node3D
## Shared masonry envelopes for Jolt, the swept steel ball and overflow
## debris. Charges can only come from contacts, never an estimated fall axis.
const Structure = preload("res://office/structure.gd")
const Damage = preload("res://village/impact_marks.gd")
const Masonry = preload("res://village/masonry.gd")
const Bricks = preload("res://village/brick_fall.gd")
const CHIP_SPEED := 4.4
signal damaged(event: Dictionary)

# Per-category payout tuning. Keep the uncooked contact measurements in
# events so changing tariffs does not alter the physical response.
var rates := {"direct":1.0,"bounce":1.0,"collapse":1.0,"debris":1.0}
var costs := {"direct":0,"bounce":0,"collapse":0,"debris":0}
var total := 0
var locked := false
var events: Array[Dictionary] = []
var by_id := {}
var _boxes: Array[AABB] = []
var _addresses: Array[String] = []
var _strikes := {}
var _loss := {}
var _clock := 0.
var _marks := Damage.new()
var bricks := Bricks.new()
var shells: Dictionary[int,Masonry] = {}
var _houses: Array[StaticBody3D] = []
var _solids: Array = []
var _references: Array = []

func configure(blocks: Array) -> void:
	add_child(_marks)
	add_child(bricks)
	var material := PhysicsMaterial.new()
	material.friction = .55
	material.bounce = .09
	for block in blocks:
		var box: AABB = block.box
		if not box.has_volume(): continue
		var house := StaticBody3D.new()
		house.position = box.get_center()
		house.physics_material_override = material
		house.collision_layer = 1
		house.collision_mask = 1|2|4
		add_child(house)
		by_id[house.get_instance_id()] = _boxes.size()
		_boxes.append(box)
		_addresses.append(block.name)
		_houses.append(house)
		_solids.append([box])
		_references.append([])
		_rebuild(_houses.size()-1)

func _rebuild(index: int) -> void:
	var body := _houses[index]
	var rid := body.get_rid()
	PhysicsServer3D.body_clear_shapes(rid)
	_references[index].clear()
	for box: AABB in _solids[index]:
		var solid := BoxShape3D.new()
		solid.size = box.size
		solid.margin = minf(.008,.17*box.size[box.size.min_axis_index()])
		_references[index].append(solid)
		var local := Transform3D(Basis.IDENTITY,box.get_center()-body.position)
		PhysicsServer3D.body_add_shape(rid,solid.get_rid(),local)

func _physics_process(dt: float) -> void:
	_clock += dt

func ray(origin: Vector3,dir: Vector3) -> Dictionary:
	var best := {}
	var nearest := INF
	for i in _boxes.size():
		if _boxes[i].intersects_ray(origin,dir)==null: continue
		for box: AABB in _solids[i]:
			var at = box.intersects_ray(origin,dir)
			if at==null or origin.distance_squared_to(at)>=nearest: continue
			nearest = origin.distance_squared_to(at)
			var offset: Vector3 = at-box.get_center()
			var side := (box.size*.5-offset.abs()).min_axis_index()
			var n := Vector3.ZERO
			n[side] = signf(offset[side])
			best = {"at":at,"normal":n,"neighbor":i}
	return best

func sweep(start: Vector3,motion: Vector3,radius: float) -> Dictionary:
	if radius<=0. or not is_finite(radius) or not start.is_finite() or not motion.is_finite() or motion.is_zero_approx():
		return {}
	var region := AABB(start,motion).abs().grow(radius+.0001)
	var fraction := 1.
	var best := {}
	for i in _boxes.size():
		if not _boxes[i].intersects(region): continue
		for box: AABB in _solids[i]:
			if not box.intersects(region): continue
			var hit := Structure._sweep_box(start,motion,radius,box,fraction)
			if hit:
				fraction = hit.fraction
				hit.center = start+motion*fraction
				hit.neighbor = i
				hit.velocity = Vector3.ZERO
				best = hit
	return best

func ball_hit(hit: Dictionary,shot: int,bounces: int,speed: float) -> void:
	if speed<=3.: return
	_bill(hit.neighbor,hit.at,hit.normal,"bounce" if bounces else "direct",speed,1.,-shot,shot)

func collect(body: RigidBody3D,small: bool) -> void:
	for i: int in body.wall_hits:
		var hit: Dictionary = body.wall_hits[i]
		_bill(i,hit.at,hit.normal,"debris" if small else "collapse",hit.speed,body.mass,body.get_instance_id())
	body.wall_hits.clear()

# Use the rotated projection of each half-extent when introducing new
# fragments. While Jolt is saturated the same envelopes resolve drift.
func clearance(pose: Transform3D,size: Vector3,drift=null) -> Vector3:
	var b := pose.basis
	var extent := (b.x.abs()*size.x+b.y.abs()*size.y+b.z.abs()*size.z)*.5
	var center := pose.origin
	for i in _boxes.size():
		if not _boxes[i].intersects(AABB(center-extent,extent*2.)): continue
		for box: AABB in _solids[i]:
			var gap := center-box.get_center()
			var depth := box.size*.5+extent-gap.abs()
			if depth.x<=0. or depth.y<=0. or depth.z<=0.: continue
			if box.position.y<=0. and gap.y<0.: depth.y = INF
			var axis := depth.min_axis_index()
			var n := Vector3.ZERO
			n[axis] = 1. if gap[axis]>0. else -1.
			center += n*(depth[axis]+.004)
			if drift!=null:
				var speed := -n.dot(drift.v)
				if speed<=0.: continue
				var at := center.clamp(box.position,box.end)
				var piece: RigidBody3D = drift.piece
				_bill(i,at,n,"debris",speed,piece.mass,piece.get_instance_id())
				drift.v = (drift.v+n*speed)*.77+n*(speed*.12)
				drift.w *= .62
				break
	return center

func deflect(drift,pose: Transform3D) -> Vector3:
	return clearance(pose,drift.piece.proxy.size,drift)

func pending() -> bool:
	if locked: return false
	var tower := get_parent()
	if tower.falling() or tower.pile._requests or tower.pile._drift: return true
	for group in [tower.debris.pool,tower.pile.pool]:
		var rubble := is_same(group,tower.pile.pool)
		for body: RigidBody3D in group:
			if body.wall_hits: return true
			var compact: bool = rubble and body.direct_wall
			if body.wall_asleep if compact else body.sleeping: continue
			var v2: float = (body.wall_velocity if compact else body.linear_velocity).length_squared()
			# Slow sliding on a supported mound is not flight. An airborne
			# chip at the top of its arc still needs a chance to fall.
			if v2>16.: return true
			if body.position.y>1.5 and (not body.contact or v2>CHIP_SPEED*CHIP_SPEED*.25): return true
	return false

func _bill(index: int,at: Vector3,n: Vector3,kind: String,speed: float,mass: float,source: int,shot:=0) -> void:
	if locked: return
	var raw: float
	# Normal approach filters grinding, solver jitter and a stationary
	# stack's support impulse. A heavy falling bay can damage at low speed.
	match kind:
		"direct": raw = clampf(355.+speed*9.,390.,810.)
		"bounce": raw = clampf(125.+speed*7.6,145.,430.)
		"collapse":
			if speed<1.7: return
			raw = clampf(72.+sqrt(mass)*speed*7.4,135.,810.)
		_:
			if speed<CHIP_SPEED: return
			raw = clampf(4.+.31*(mass+.15)*speed*speed,5.,65.)
	var address := _addresses[index]
	# One event for a contact manifold, even across seams, multiple
	# colliders of one building, or consecutive ticks during resolution.
	var pair := "%s/%d"%[address,source]
	var last: Dictionary = _strikes.get(pair,{})
	if last and (_clock-last.time<.22 or at.distance_squared_to(last.at)<1.):
		last.time = _clock
		return
	_strikes[pair] = {"time":_clock,"at":at}
	# Repeated fragments in a single impact area share repair costs.
	# Keep a diminishing increment for fresh damage on the same house.
	var energy := raw
	var key := address+kind
	if shot==0:
		var paid: float = _loss.get(key,0.)
		raw /= 1.+paid/(145. if kind=="debris" else 340.)
		_loss[key] = paid+raw
	var cost := roundi(raw*float(rates[kind]))
	if cost<=0: return
	var radius := clampf(.18+sqrt(energy)*.051,.27,1.65)
	var shell: Masonry
	var opened := 0.
	if kind!="debris" or energy>=34.:
		if not shells.has(index): shells[index] = Masonry.new(_boxes[index])
		shell = shells[index]
		opened = shell.breach(at,n,radius*.79)
		if opened>0.:
			_solids[index] = shell.parts
			_rebuild(index)
			bricks.release(shell.mouth,shell.outward,opened)
	var event := {"kind":kind,"cost":cost,"name":address,"at":at,"normal":n,
		"speed":speed,"shot":shot,"mass":mass,"radius":radius,"time":_clock,"opened":opened}
	costs[kind] += cost
	total += cost
	events.append(event)
	if is_inside_tree():
		if opened>0.:
			get_tree().call_group("village_facade","breach",index,shell)
			_marks.strike(shell.mouth,shell.outward,shell.reach*1.52)
		else:
			get_tree().call_group("village_facade","damage",at,radius)
			_marks.strike(at,n,radius)
	damaged.emit(event)
