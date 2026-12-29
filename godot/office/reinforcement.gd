extends Node3D
## Residual tension after the concrete connection has failed. Both ends
## stay in member coordinates even when their Jolt bodies are replaced.
const Structure = preload("res://office/structure.gd")
const Frame = preload("res://office/floor_frame.gd")
const Fold = preload("res://office/local_fold.gd")
const MAX_SEGMENTS := 3072
# The native post section (kernel.hpp) reaches yield at this opening.
# Use the same force scale on a released ligament. The lip has a longer
# free length, so its spring uses the bundle law's own yield stroke.
const YIELD_SCALE: float = 1700. * .052
# Two opposing catalogue slabs (7 units each). The capacity of an exposed
# cross section must not grow when its carrier picks up another storey.
const SLAB_REDUCED_MASS: float = 7. * .5
# NIST IMF two-span assembly, Fig. 11/12 (pub_id=914256): two bars
# ruptured at 1090 and 1130 mm centre deflection. Use their *relative*
# separation as a scatter scale only. Game stroke includes debonding
# and opening of the whole joint and is not a single bar strain.
const STROKE_SPREAD: float = (1130.-1090.)/1090.
var _legacy: bool = "--legacy-rebar" in OS.get_cmdline_user_args()

class Bridge:
	var a: Structure.Unit
	var b: Structure.Unit
	var left: Structure.Part
	var right: Structure.Part
	var ra: Vector3
	var rb: Vector3
	var span: Vector3
	# The section changes on attachment or anchor recession. Keep its
	# float residuals with the bar, never a world-space point or row index.
	var section_dirty := true
	var packed_scale: Vector3
	var packed_residual: Vector3
	var gauge: float:
		set(value):
			gauge = value
			section_dirty = true
	var strength: float:
		set(value):
			strength = value
			section_dirty = true
	var share: float = 1.0:
		set(value):
			share = value
			section_dirty = true
	var distributed: bool = false
	var embed: Vector3
	var depth_a: int = 0
	var depth_b: int = 0
	var grip: float = 1.0:
		set(value):
			grip = value
			section_dirty = true
	var lane := 1
	var set_length := 0.
	var work := 0.
	var load := 0.
	var failed := false
	var pa: Vector3
	var pb: Vector3
	var direction: Vector3
	var broken_a: Vector3
	var broken_b: Vector3
	var released_a: float = 0.
	var released_b: float = 0.
	var fraction_a := -1.
	var fraction_b := -1.

	# Only the originally embedded length, in the original bar direction,
	# can transfer bond after cover loss. No nearest-neighbour reattachment.
	# Advancing this material point consumes anchorage; it cannot increase
	# the tensile extension, even if the two deck rotations differ.
	func supported(first: bool) -> bool:
		var member: Structure.Part = left if first else right
		var root: Vector3 = ra if first else rb
		if anchored(member,root): return true
		if failed or not distributed or embed.is_zero_approx() or not member.alive: return false
		var depth: int = depth_a if first else depth_b
		var step_in: Vector3 = -embed if first else embed
		for i: int in range(depth+1,3):
			var next: Vector3 = root+step_in*float(i-depth)
			if not member.bounds.has_point(next) or not anchored(member,next): continue
			gauge += root.distance_to(next)
			if first:
				ra = next
				depth_a = i
			else:
				rb = next
				depth_b = i
			grip = (3.-maxi(depth_a,depth_b))/3.
			return true
		return false

	# A fully developed anchorage and steel yield are different events.
	# Approximate the hardening part of a bond-slip envelope followed by
	# pullout. The -2 native return map still owns permanent slip, once.
	func envelope() -> float:
		var slip: float = set_length/(.86+1.28*strength)
		if not distributed: return 1.-.65*slip
		return grip*(1.+.12*slip-.77*smoothstep(.65,1.,slip))

	# The anchorage is embedded roughly 0.4 m inside each plate. A fixed
	# 0.45 m stub was almost entirely buried. Split the actual length at
	# rupture and leave the hook as the final portion of each end.
	func rupture_shape() -> void:
		var skew: float = sin(float(lane+left.id)*3.73)
		var length: float = gauge+set_length
		var cut: float = length*(.5+.09*skew)
		released_a = maxf(.01,cut-Vector3(.24*skew,.22,0.).length())
		released_b = maxf(.01,length-cut-Vector3(.18*skew,.31,0.).length())
		var socket_a: Basis = a.motion.basis*left.surface_basis(ra)
		var socket_b: Basis = b.motion.basis*right.surface_basis(rb)
		broken_a = socket_a.transposed()*direction*(released_a/(.49+.13*skew))
		broken_b = socket_b.transposed()*-direction*(released_b/(.45-.16*skew))

	# The tangent is evaluated at the two material points. As in Jolt's
	# AxisConstraintPart, both angular Jacobians contribute to J M^-1 J^T.
	# Return axial velocity and inverse effective mass. The standing frame
	# uses the same I = 18 m about its pivot as FloorFrame.Support.
	static func endpoint(deck: Structure.Cluster,base: Frame.Support,at: Vector3,n: Vector3) -> Vector2:
		if deck:
			var arm: Vector3 = (at-deck.frame_center).cross(n)
			return Vector2(deck.frame_v.dot(n)+arm.dot(deck.frame_spin),
					deck.inverse_mass+arm.dot(deck.frame_inertia*arm))
		var arm: Vector3 = (at-base.pivot-base.offset).cross(n)
		return Vector2(base.speed_at(at).dot(n),(1.+arm.length_squared()/18.)/maxf(1.,base.unit.mass))

	# The native kernel has already committed the current plastic stroke
	# and pullout work once. Predict the elastic increment implicitly,
	# never yielding a second time during that prediction. Closing the
	# crack unloads the steel and cannot push its two ends apart.
	func traction(rate: float,inverse: float,dt: float) -> float:
		if failed or inverse<=0. or strength<=0.: return 0.
		var gap: float = pa.distance_to(pb)-gauge-set_length
		var yield_gap: float = .16+.08*strength
		var scale: float = SLAB_REDUCED_MASS if distributed else 1./inverse
		var tangent: float = scale*YIELD_SCALE*strength*share*envelope()/yield_gap
		var projected: float = clampf((gap+rate*dt)/(1.+inverse*tangent*dt*dt),0.,yield_gap)
		return tangent*projected

	# A strand has no compressive resistance. On unloading the acquired
	# extension becomes slack. The dissipated work never recovers.
	func pull(length: float) -> float:
		load = 0.
		if failed: return 0.
		var extension := length-gauge-set_length
		if extension<=0.: return 0.
		var yield_gap := .16+.08*strength
		var capacity := .86+1.28*strength
		var travel := minf(maxf(0.,extension-yield_gap),capacity-set_length)
		set_length += travel
		work += travel*strength*(envelope() if distributed else 1.)
		if set_length>=capacity-.0001:
			failed = true
			return 0.
		load = strength*minf(1.,extension/yield_gap)*envelope()
		return load

	# Read the last published spans, never an in-flight worker grid.
	static func anchored(part: Structure.Part,root: Vector3) -> bool:
		if not part.alive: return false
		if not part.vox: return not part.bounds.has_volume() or part.bounds.has_point(root)
		for box in part.spans:
			if box.has_point(root-part.pos): return true
		return false

var links: Array[Bridge] = []
class Stub:
	var member: Structure.Part
	var root: Vector3
	var tail: Vector3
	var hook: Vector3

var _stubs: Array[Stub] = []
# The native span may have exhausted both tensile paths before handing
# over the concrete. In that case only the two material ends survive.
# They turn with their own sockets and never enter the structural graph.
func _spent_end(link: Bridge,first: bool,middle: Vector3) -> void:
	if not link.supported(first): return
	var stub: Stub = Stub.new()
	stub.member = link.left if first else link.right
	stub.root = link.ra if first else link.rb
	var direction: Vector3 = link.embed.normalized()*(1. if first else -1.)
	var skew: float = sin(float(stub.member.id+link.lane)*3.73)
	stub.tail = direction*(stub.root.distance_to(middle)+.10+.075*skew)
	stub.hook = direction*.15+Vector3.DOWN*(.18+.06*skew)+link.span*(.15*skew)
	_stubs.append(stub)

func _leave_end(link: Bridge,first: bool) -> void:
	if not _batch: return
	var stub: Stub = Stub.new()
	stub.member = link.left if first else link.right
	stub.root = link.ra if first else link.rb
	var arm: Vector3 = link.broken_a if first else link.broken_b
	var size: float = link.released_a if first else link.released_b
	if not link.failed:
		var owner: Structure.Unit = link.a if first else link.b
		var socket: Basis = owner.motion.basis*stub.member.surface_basis(stub.root)
		arm = socket.transposed()*(link.direction if first else -link.direction)
		size = maxf(.01,.5*(link.gauge+link.set_length)-.16)
	if arm.is_zero_approx() or size<=0.: return
	stub.tail = arm.normalized()*size
	stub.hook = Vector3.DOWN*.16+link.span*.075*float(link.lane-1)
	_stubs.append(stub)

func _show_ends() -> void:
	var tower: Node = get_parent()
	for i in range(_stubs.size()-1,-1,-1):
		var end: Stub = _stubs[i]
		var p: Structure.Part = end.member
		var owner: Structure.Unit = tower.unit_of[p.cell]
		if owner.retired or not Bridge.anchored(p,end.root):
			_stubs.remove_at(i)
			continue
		var socket: Transform3D = owner.motion*p.surface_pose(end.root)
		var tip: Vector3 = socket*end.tail
		_line(socket.origin,tip)
		_line(tip,tip+socket.basis*end.hook)

var _intact: Array[Bridge] = []
var started := 0
var loaded := 0
var ruptured := 0
var lost_anchor := 0
var recessed_anchors: int = 0
var peak := 0
var peak_load := 0.
var work := 0.
var frames_under_load := 0
var displayed := 0
var _batch: MultiMesh
var _cursor := 0
# Both the native links and the script-owned socket ends write the same
# 3 x 4 rows. Never mix slot writes with bulk uploads on this MultiMesh.
var _rows := PackedFloat32Array()
var _capacity := 0

func _ready() -> void:
	if DisplayServer.get_name()=="headless": return
	var metal := StandardMaterial3D.new()
	# Ochre mill scale with darker rib shadows. Repeat in cylinder UVs
	# so the material stays legible under the short-span shadow without
	# changing depth testing or multiplying the number of visible rods.
	var rib: GradientTexture2D = GradientTexture2D.new()
	rib.width = 2
	rib.height = 32
	rib.fill_to = Vector2.DOWN
	rib.gradient = Gradient.new()
	rib.gradient.offsets = PackedFloat32Array([0.,.12,.27,.42,1.])
	rib.gradient.colors = PackedColorArray([Color("8e4827"),Color("c47c49"),Color("67331f"),Color("985332"),Color("8e4827")])
	metal.albedo_texture = rib
	metal.uv1_scale = Vector3(1.,12.,1.)
	metal.metallic = .28
	metal.roughness = .63
	var rod := CylinderMesh.new()
	rod.radial_segments = 5
	rod.rings = 0
	rod.top_radius = .033
	rod.bottom_radius = .033
	rod.height = 1.
	rod.material = metal
	_batch = MultiMesh.new()
	_batch.transform_format = MultiMesh.TRANSFORM_3D
	_batch.mesh = rod
	_batch.instance_count = MAX_SEGMENTS
	_batch.visible_instance_count = 0
	_batch.custom_aabb = AABB(Vector3(-90.,-12.,-90.),Vector3(180.,108.,180.))
	var node := MultiMeshInstance3D.new()
	node.multimesh = _batch
	node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(node)

func prime_draws(parent: Node3D) -> void:
	if not _batch: return
	var sample := MultiMeshInstance3D.new()
	sample.multimesh = MultiMesh.new()
	sample.multimesh.transform_format = MultiMesh.TRANSFORM_3D
	sample.multimesh.mesh = _batch.mesh
	sample.multimesh.instance_count = 1
	sample.multimesh.set_instance_transform(0,Transform3D.IDENTITY)
	sample.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	parent.add_child(sample)

# Integrate tension across the torn edge. Off-centre anchorage makes
# opening and rotation load the outer fibres at different times. A cut
# loses that fibre's own share, without giving it to its neighbours.
func attach_bundle(a: Structure.Unit,b: Structure.Unit,p: Structure.Part,q: Structure.Part,
		ra: Vector3,rb: Vector3,span: Vector3,strength: float,area: float = 1.) -> void:
	if area<0. or strength<=0. or a.retired or b.retired or not p.alive or not q.alive: return
	if area==0. and not _batch: return
	var axial: Vector3 = (rb-ra).normalized()
	var depth: Vector3 = axial.cross(span).normalized()
	var height: float = minf(p.size.dot(depth.abs()),q.size.dot(depth.abs()))
	var orientation: float = 1. if (p.id^q.id)&2 else -1.
	# In the kernel full opening after slack = yield + plastic capacity
	# = 1.02 + 1.36*s. Centre the distribution so sum(strength*area)
	# stays unchanged. Narrow rim strips have less steel, not more brittle steel.
	var scatter: float = minf(.15*strength,STROKE_SPREAD*(1.02+1.36*strength)/1.36)
	for lane: int in 3:
		var shift: Vector3 = span*((lane-1)*.36)
		# Triangular quadrature across two layers with zero first moment.
		# A floor folding about its edge must load its outer fibres first.
		shift += depth*minf(.20,.31*height)*(.5 if lane!=1 else -1.)
		var grade: float = strength+orientation*(lane-1)*scatter
		attach(a,b,p,q,ra+shift,rb+shift,span,grade,lane,area)

func attach(a: Structure.Unit,b: Structure.Unit,p: Structure.Part,q: Structure.Part,
		ra: Vector3,rb: Vector3,span: Vector3,strength: float,lane: int = -1,area: float = 1.) -> void:
	if a.retired or b.retired or not p.alive or not q.alive: return
	var link := Bridge.new()
	if lane>=0:
		link.lane = lane
		link.share = area/3.
		link.distributed = true
		# Three stations along the same short developed length; an
		# upright cannot extend down through its thin supporting slab.
		link.embed = (rb-ra).normalized()*.31
	link.a = a
	link.b = b
	link.left = p
	link.right = q
	link.ra = ra
	link.rb = rb
	link.span = span
	link.gauge = ra.distance_to(rb)+.07
	link.strength = strength
	if link.distributed:
		link.share *= minf(p.fraction,q.fraction)
		if link.share<=0.:
			if _batch:
				_spent_end(link,true,(ra+rb)*.5)
				_spent_end(link,false,(ra+rb)*.5)
			return
	else:
		link.strength *= minf(p.fraction,q.fraction)
	links.append(link)
	started += 1

# A dense index lasts one solve only. A seat changing owner between
# steps, a newly cut opening, and a yielded anchorage all take effect
# before the next projection. No scene object is dereferenced in C++.
var _bridge_mode := 0 if "--script-bridges" in OS.get_cmdline_user_args() else -1
var _bridge_audit := "--audit-bridges" in OS.get_cmdline_user_args()
var _body_rows: Dictionary[Structure.Unit,int] = {}
var _anchor_rows: Dictionary[Structure.Part,int] = {}
var bridge_rows := 0
var bridge_verified := 0

func _append_anchor(rows: PackedVector3Array,active: Dictionary,standing: Dictionary,folds: Dictionary,u: Structure.Unit,p: Structure.Part) -> int:
	var grid := p.plate!=null and p.plate.active
	if grid and p.plate.grid.size()!=25: return 0
	var body: int = _body_rows.get(u,0)
	var first := rows.size()
	if not body:
		var d: Structure.Cluster = active.get(u)
		var s: Frame.Support = null if d else standing.get(u)
		if not d and not s: return 0
		body = first
		first += 12
		_body_rows[u] = body
		rows.resize(first+7)
		var pose := u.motion
		rows[body] = pose.basis.x
		rows[body+1] = pose.basis.y
		rows[body+2] = pose.basis.z
		rows[body+3] = pose.origin
		var mass := d.inverse_mass if d else u.mass
		var packed_mass := Vector3(mass,0,int(d==null))
		packed_mass.y = mass-packed_mass.x
		rows[body+11] = packed_mass
		if d:
			rows[body+4] = d.frame_center
			rows[body+5] = d.frame_v
			rows[body+6] = d.frame_spin
			rows[body+8] = d.frame_inertia.x
			rows[body+9] = d.frame_inertia.y
			rows[body+10] = d.frame_inertia.z
		else:
			rows[body+4] = s.pivot
			rows[body+5] = s.velocity
			rows[body+6] = s.spin
			rows[body+7] = s.offset
	else:
		rows.resize(first+7)
	_anchor_rows[p] = first
	rows[first] = Vector3(body,int(grid),int(p.fitted))
	var loss := p.loss()
	rows[first+1] = Vector3(p.pos.y,p.size.y,loss)
	var fold: Fold = folds.get(p.cell) if p.fitted else null
	rows[first+2] = Vector3(loss-rows[first+1].z,int(fold!=null),0.)
	if p.fitted:
		var frame: Transform3D = p.frame
		rows[first+3] = frame.basis.x
		rows[first+4] = frame.basis.y
		rows[first+5] = frame.basis.z
		rows[first+6] = frame.origin
	if grid: rows.append_array(p.plate.grid)
	if fold:
		rows.append(fold.axis*fold.omega)
		rows.append(fold.pin)
		var slab := fold.slab.frame
		rows.append(slab.basis.x)
		rows.append(slab.basis.y)
		rows.append(slab.basis.z)
		rows.append(slab.origin)
	return first

func _bridge_packet(tower: Node,active: Dictionary,dt: float) -> PackedVector3Array:
	var rows := PackedVector3Array()
	if _bridge_mode<0:
		var flag: PackedVector3Array = tower.kernel.solve(PackedVector3Array([Vector3(-69,0,0)]))
		_bridge_mode = int(flag.size()==1 and flag[0]==Vector3(69,1,0))
	if not _bridge_mode: return rows
	var standing: Dictionary = tower._standing
	var folds: Dictionary = tower._folds
	rows.resize(2+6*_intact.size())
	rows[0] = Vector3(-69,_intact.size(),dt)
	rows[1] = Vector3(dt-rows[0].z,0,0)
	var j := 2
	# Consecutive fibres usually use the same two seats. Reuse their
	# addresses only within this solve, in the original encounter order.
	var prev_left: Structure.Part
	var prev_right: Structure.Part
	var left := 0
	var right := 0
	for link in _intact:
		if link.left!=prev_left or link.right!=prev_right:
			prev_left = link.left
			prev_right = link.right
			left = _anchor_rows.get(prev_left,0)
			if not left: left = _append_anchor(rows,active,standing,folds,link.a,prev_left)
			right = _anchor_rows.get(prev_right,0)
			if not right: right = _append_anchor(rows,active,standing,folds,link.b,prev_right)
			if not left or not right or rows.size()>=100000:
				rows.clear()
				break
		rows[j] = Vector3(left,right,int(link.distributed))
		rows[j+1] = link.ra
		rows[j+2] = link.rb
		var section := Vector3(link.gauge,link.strength,link.set_length)
		if link.section_dirty:
			var scale := Vector3(link.share,link.grip,0.)
			scale.z = link.share-scale.x
			link.packed_scale = scale
			link.packed_residual = Vector3(link.gauge-section.x,link.strength-section.y,link.grip-scale.y)
			link.section_dirty = false
		rows[j+3] = section
		rows[j+4] = link.packed_scale
		rows[j+5] = link.packed_residual
		j += 6
	_body_rows.clear()
	_anchor_rows.clear()
	if not rows: return rows
	var solved: PackedVector3Array = tower.kernel.solve(rows)
	if solved.size()!=rows.size() or solved[0].x!=69.:
		push_error("Invalid reinforcement batch")
		_bridge_mode = 0
		return PackedVector3Array()
	bridge_rows += _intact.size()
	return solved

func step(tower: Node,active: Dictionary,dt: float = 1./90.) -> void:
	var count := 0
	_intact.clear()
	var packet := PackedVector3Array()
	var native: Object = tower.kernel
	for i in range(links.size()-1,-1,-1):
		var link := links[i]
		var a := link.a
		var b := link.b
		var p := link.left
		var q := link.right
		if a.retired or b.retired or not p.alive or not q.alive:
			if not a.retired and Bridge.anchored(p,link.ra): _leave_end(link,true)
			if not b.retired and Bridge.anchored(q,link.rb): _leave_end(link,false)
			links.remove_at(i)
			continue
		if p.fraction!=link.fraction_a or q.fraction!=link.fraction_b:
			var depth: int = link.depth_a+link.depth_b
			var intact_a: bool = link.supported(true)
			var intact_b: bool = link.supported(false)
			if intact_a and intact_b and depth<link.depth_a+link.depth_b: recessed_anchors += 1
			if not intact_a or not intact_b:
				if intact_a: _leave_end(link,true)
				if intact_b: _leave_end(link,false)
				link.failed = true
				links.remove_at(i)
				lost_anchor += 1
				continue
			link.fraction_a = p.fraction
			link.fraction_b = q.fraction
		if link.failed: continue
		_intact.append(link)
	var dense := false
	if native and _intact and _bridge_mode!=0 and (_bridge_audit or _intact.size()>=6):
		packet = _bridge_packet(tower,active,dt)
		dense = not packet.is_empty()
	if not dense or _bridge_audit:
		var old_packet := PackedVector3Array()
		if native:
			old_packet.resize(1+_intact.size()*3)
			old_packet[0] = Vector3(-2,0,0)
		var pos := 1
		for link in _intact:
			link.pa = link.a.motion*link.left.deformed_point(link.ra)
			link.pb = link.b.motion*link.right.deformed_point(link.rb)
			if native:
				old_packet[pos] = link.pa
				old_packet[pos+1] = link.pb
				old_packet[pos+2] = Vector3(link.gauge,link.strength,link.set_length)
				pos += 3
		if native and _intact: old_packet = native.solve(old_packet)
		if not dense: packet = old_packet
		else:
			for k in _intact.size():
				var j := 2+6*k
				if packet[j+1]!=_intact[k].pa or packet[j+2]!=_intact[k].pb or packet[j]!=old_packet[3*k+1] or packet[j+3]!=old_packet[3*k+2] or packet[j+4].x!=old_packet[3*k+3].x:
					push_error("Bridge endpoint or constitutive mismatch at %d"%k)
					break
				bridge_verified += 1
	if native: tower.native_steel += _intact.size()
	for i in _intact.size():
		var link := _intact[i]
		var a := link.a
		var b := link.b
		var q := link.right
		var old := link.work
		var dense_force := 0.
		if native:
			var response: Vector3
			if dense:
				var j := 2+6*i
				link.direction = packet[j]
				link.pa = packet[j+1]
				link.pb = packet[j+2]
				response = packet[j+3]
				link.failed = packet[j+4].x>0.
				dense_force = packet[j+4].y
			else:
				link.direction = packet[i*3+1]
				response = packet[i*3+2]
				link.failed = packet[i*3+3].x>0.
			link.set_length = response.y
			if link.distributed:
				var bond: float = link.envelope()
				# Convert the old post-yield ordinate supplied by -2.
				link.load = response.x*bond/(1.-.65*link.set_length/(.86+1.28*link.strength))
				link.work += response.z*bond
			else:
				link.load = response.x
				link.work += response.z
		else:
			var d := link.pb-link.pa
			link.pull(d.length())
			link.direction = d.normalized()
		var tension := link.load*link.share
		work += (link.work-old)*link.share
		if link.failed:
			ruptured += 1
			link.rupture_shape()
		if link.failed or link.direction.is_zero_approx(): continue
		var left: Structure.Cluster = active.get(a)
		var right: Structure.Cluster = active.get(b)
		var force: float
		if not _legacy and tower.recover_bays and a!=b:
			if dense and not _bridge_audit:
				force = dense_force
			else:
				var fold_a: bool = link.left.fitted and tower._folds.has(link.left.cell)
				var fold_b: bool = q.fitted and tower._folds.has(q.cell)
				var va: Vector2 = Bridge.endpoint(left,tower._standing.get(a),link.pa,link.direction)
				var vb: Vector2 = Bridge.endpoint(right,tower._standing.get(b),link.pb,link.direction)
				var rate: float = vb.x-va.x
				if fold_a: rate -= link.direction.dot(a.motion.basis*tower._folds[link.left.cell].speed_at(link.ra))
				if fold_b: rate += link.direction.dot(b.motion.basis*tower._folds[q.cell].speed_at(link.rb))
				force = link.traction(rate,va.y+vb.y,dt)
				if dense and link.direction*force!=link.direction*dense_force:
					push_error("Bridge reaction mismatch at %d"%i)
		elif not _legacy and tower.recover_bays and q.branch and tower._hanging.has(q):
			# This DOF is a hinge on one carrier. Project into its scalar
			# inertia, using the free material mass to bound the response
			# when the line of pull passes through the pivot.
			var wing: RefCounted = tower._hanging[q]
			var pivot: Vector3 = a.motion*wing.anchor.deformed_point(wing.pin)
			var axis: Vector3 = a.motion.basis*wing.anchor.frame.basis*wing.axis
			var arm: float = (link.pb-pivot).cross(link.direction).dot(axis)
			var inverse: float = arm*arm/wing.inertia+1./maxf(.001,q.mass*q.fraction)
			force = link.traction(wing.omega*arm,inverse,dt)
		else:
			force = tension*a.mass*b.mass/maxf(1.,a.mass+b.mass)*3.6
		if force<=0.: continue
		var f: Vector3 = link.direction*force
		# A collinear pair creates local bending moments but adds
		# neither linear nor angular momentum to the whole assembly.
		if a==b and q.branch:
			# These endpoints share a carrier. Resolve the equal and
			# opposite local couple in the independent hinge coordinate.
			if tower._hanging.has(q): tower._hanging[q].traction(-f,a.motion.basis)
		else:
			tower._frame_load(a,left,link.pa,f,Vector3.ZERO)
			tower._frame_load(b,right,link.pb,-f,Vector3.ZERO)
		peak_load = maxf(peak_load,f.length())
		count += 1
	if count>0: frames_under_load += 1
	peak = maxi(peak,count)
	loaded = count

func _line(a: Vector3,b: Vector3) -> void:
	if _cursor>=_capacity: return
	var y := b-a
	var n := y.length()
	if n<.01: return
	var basis := Basis(Quaternion(Vector3.UP,y/n))
	basis.y *= n+.021
	var center := (a+b)*.5
	var k := _cursor*12
	_rows[k] = basis.x.x
	_rows[k+1] = basis.y.x
	_rows[k+2] = basis.z.x
	_rows[k+3] = center.x
	_rows[k+4] = basis.x.y
	_rows[k+5] = basis.y.y
	_rows[k+6] = basis.z.y
	_rows[k+7] = center.y
	_rows[k+8] = basis.x.z
	_rows[k+9] = basis.y.z
	_rows[k+10] = basis.z.z
	_rows[k+11] = center.z
	_cursor += 1

var kernel
var _geometry := PackedVector3Array()
var native_segments := 0
# While the native upright still owns the tension, show that same
# socket. Do not add a second spring to the physics. Release the visual
# when the socket gives way and the detached anchors take over.
var _sockets := {}
var _strips: Dictionary = {}
var exposed_peak := 0
var rim_peak: int = 0

# Between discrete strip events the native solver owns the reaction.
# Keep only the registered edge and use the most recent material poses.
# A terminal event disposes of this visual before the free bars appear.
func expose_strip(tie: RefCounted,remaining: float) -> void:
	if not _batch: return
	if remaining<=0. or tie.strip.broken or not tie.strip.cracked:
		_strips.erase(tie)
		return
	_strips[tie] = minf(float(_strips.get(tie,1.)),remaining)

func _strip_steel() -> void:
	var tower: Node = get_parent()
	var initial: int = _cursor
	for tie: RefCounted in _strips.keys():
		var first: Structure.Unit = tie.source
		var last: Structure.Unit = tie.neighbor
		var left: Structure.Part = tower.floors[tie.id]
		var right: Structure.Part = tower.floors[tie.across]
		var joint: Frame.Strip = tie.strip
		if first.retired or last.retired or not left.alive or not right.alive or (
				joint.broken or not joint.cracked or tower.unit_of[tie.id]!=first or
				tower.unit_of[tie.across]!=last or not tie in tower._ties):
			_strips.erase(tie)
			continue
		# Use the same exterior sockets as the handoff in Tower._frame.
		var edge: Vector3 = joint.direction.cross(Vector3.UP)
		var outward: Vector3 = edge*signf(edge.dot(tie.local))
		var rim: Vector3 = tie.local+outward*(.5*absf(left.size.dot(edge))-.49-.25*tie.grain)
		var depth: Vector3 = (-joint.direction).cross(edge)
		var rise: float = minf(.20,.31*minf(left.size.y,right.size.y))
		for lane: int in 3:
			if _strips[tie]<1. and lane!=1: continue
			var root: Vector3 = rim+edge*((lane-1)*.36)+depth*rise*(.5 if lane!=1 else -1.)
			var ra: Vector3 = root+joint.direction*.43
			var rb: Vector3 = root-joint.direction*.43
			if not Bridge.anchored(left,ra) or not Bridge.anchored(right,rb): continue
			var a: Vector3 = first.motion*left.deformed_point(ra)
			var b: Vector3 = last.motion*right.deformed_point(rb)
			if a.distance_squared_to(b)>.90*.90: _line(a,b)
	rim_peak = maxi(rim_peak,_cursor-initial)

func open_post(p: Structure.Part,seat: Structure.Part,upper: Structure.Unit,lower: Structure.Unit) -> void:
	if _batch and not _sockets.has(p): _sockets[p] = [seat,upper,lower]

func _socket_steel() -> void:
	var tower = get_parent()
	var start := _cursor
	for p: Structure.Part in _sockets.keys():
		var joint: Array = _sockets[p]
		var seat: Structure.Part = joint[0]
		var hi: Structure.Unit = joint[1]
		var lo: Structure.Unit = joint[2]
		if hi.retired or lo.retired or not p.alive or not seat.alive or not p.fitted or (
				not tower._crossings.has(hi) and not tower._seams.has(hi) and
				not (tower._standing.has(hi) and tower._standing.has(lo))):
			_sockets.erase(p)
			continue
		var root := p.pos-Vector3.UP*(p.size.y*.5)
		var edge := .34*minf(p.size.x,p.size.z)
		for corner in 4:
			var off := Vector3(edge if corner&1 else -edge,0.,edge if corner&2 else -edge)
			var a := lo.motion*seat.deformed_point(root+off)
			var b := hi.motion*p.deformed_point(root+off)
			if a.distance_squared_to(b)<.0016: continue
			_line(a,b)
	exposed_peak = maxi(exposed_peak,_cursor-start)

func _process(_dt: float) -> void:
	if not _batch or (not _cursor and not links and not _sockets and not _strips and not _stubs): return
	_cursor = 0
	_capacity = _batch.instance_count
	var batch: bool = kernel!=null and links.size()>=12 and links.size()*7<=_capacity*4
	if batch:
		# Up to four legs per failed link. Grow the CPU packet on demand,
		# keeping the GPU allocation fixed through births and retirements.
		var needed := 1+4*mini(_capacity,ceili(links.size()/32.)*128)
		if _geometry.size()<needed: _geometry.resize(needed)
	elif _rows.size()!=_capacity*12:
		_rows.resize(_capacity*12)
	var j := 1
	for link in links:
		if link.a.retired or link.b.retired or not link.left.alive or not link.right.alive: continue
		# Both the tip and the released direction follow the local slab
		# tangent, including ongoing folds inside a shared carrier.
		var start: Transform3D = link.a.motion*link.left.surface_pose(link.ra)
		var finish: Transform3D = link.b.motion*link.right.surface_pose(link.rb)
		var a: Vector3 = start.origin
		var b: Vector3 = finish.origin
		var edge_a: Vector3 = start.basis*link.span
		var edge_b: Vector3 = finish.basis*link.span
		if batch:
			_geometry[j] = a
			_geometry[j+1] = b
			_geometry[j+2] = edge_a
			_geometry[j+3] = edge_b
			if link.failed:
				_geometry[j+4] = start.basis*link.broken_a
				_geometry[j+5] = finish.basis*link.broken_b
			_geometry[j+6] = Vector3(link.gauge+link.set_length,link.left.id+link.lane,float(link.failed))
			j += 7
			continue
		var bow := clampf((link.gauge+link.set_length-a.distance_to(b))*.42,.025,.59)
		var skew := sin(float(link.lane+link.left.id)*3.73)
		if not link.failed:
			var mid := a.lerp(b,.41+.12*skew)+Vector3.DOWN*bow+edge_a*(bow*skew*.6)
			_line(a,mid)
			_line(mid,b)
		else:
			var u := a+start.basis*link.broken_a*(.49+.13*skew)
			var v := b+finish.basis*link.broken_b*(.45-.16*skew)
			_line(a,u)
			_line(u,u+Vector3.DOWN*.22+edge_a*(.24*skew))
			_line(b,v)
			_line(v,v+Vector3.DOWN*.31-edge_b*(.18*skew))
	if batch:
		_geometry[0] = Vector3(-6,(j-1)/7,(_geometry.size()-1)/4)
		var buffer: PackedVector3Array = kernel.solve(_geometry)
		_cursor = int(buffer[0].x)
		native_segments += _cursor
		_rows = buffer.slice(1,1+4*_cursor).to_byte_array().to_float32_array()
		_rows.resize(_capacity*12)
	if _strips: _strip_steel()
	if _sockets: _socket_steel()
	if _stubs: _show_ends()
	if _cursor: _batch.buffer = _rows
	_batch.visible_instance_count = _cursor
	displayed = maxi(displayed,_cursor)
