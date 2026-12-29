extends SceneTree
## --headless --path godot --script res://tests/rebar.gd
const Steel = preload("res://office/reinforcement.gd")
const Structure = preload("res://office/structure.gd")
const NativeFrame = preload("res://office/native_frame.gd")
var errors: int = 0

class PairHarness extends Node:
	var kernel: Object = null
	var native_steel: int = 0
	var unit_of: Array[Structure.Unit] = []
	var floors: Array[Structure.Part] = []
	var _ties: Array[RefCounted] = []
	var recover_bays: bool = true
	var _standing: Dictionary = {}
	var _folds: Dictionary = {}
	func _frame_load(_u: Structure.Unit,g: Structure.Cluster,at: Vector3,f: Vector3,t: Vector3) -> void:
		g.frame_force += f
		g.frame_torque += (at-g.frame_center).cross(f)+t

class Edge:
	var source: Structure.Unit
	var neighbor: Structure.Unit
	var strip: Steel.Frame.Strip = Steel.Frame.Strip.new()
	var id: int = 0
	var across: int = 1
	var local: Vector3 = Vector3(2.,0.,0.)
	var grain: float = .5

class Joint:
	var tower: PairHarness = PairHarness.new()
	var rods: Steel = Steel.new()
	var a: Structure.Unit = Structure.Unit.new()
	var b: Structure.Unit = Structure.Unit.new()
	var p: Structure.Part = Structure.Part.new()
	var q: Structure.Part = Structure.Part.new()
	var l: Structure.Cluster = Structure.Cluster.new()
	var r: Structure.Cluster = Structure.Cluster.new()
	var active: Dictionary = {}
	var ra: Vector3 = Vector3.RIGHT*1.57
	var rb: Vector3 = Vector3.RIGHT*2.43

	func _init(kernel: Object) -> void:
		tower.kernel = kernel
		for unit: Structure.Unit in [a,b]:
			unit.buffered = true
			unit.pending = true
			unit.mass = 7.
		q.pos = Vector3.RIGHT*4.
		for slab: Structure.Part in [p,q]:
			slab.size = Vector3(4.,.34,3.)
			slab.bounds = AABB(slab.pos-slab.size*.5,slab.size)
		for deck: Structure.Cluster in [l,r]:
			deck.inverse_mass = 1./7.
			deck.frame_inertia = Basis.from_scale(Vector3.ONE*.1)
		r.frame_center = q.pos
		active = {a:l,b:r}

	func probe(dx: float,tilt: float = 0.) -> float:
		var turn: Basis = Basis(Vector3.FORWARD,tilt)
		b.motion = Transform3D(turn,rb-turn*rb+Vector3.RIGHT*dx)
		l.frame_force = Vector3.ZERO
		r.frame_force = Vector3.ZERO
		l.frame_torque = Vector3.ZERO
		r.frame_torque = Vector3.ZERO
		rods.step(tower,active)
		return l.frame_force.x

	func spall(edge: float) -> void:
		if not p.vox: p.vox = Structure.Volume.new(p.size,.2)
		var remains: AABB = p.bounds
		remains.end.x = edge
		p.spans.assign([remains])
		p.fraction = remains.get_volume()/p.bounds.get_volume()

	func close() -> void:
		rods.free()
		tower.free()

func check(value: bool,description: String) -> void:
	if not value:
		errors += 1
		push_error(description)

func _spent(kernel: Object) -> void:
	var j: Joint = Joint.new(kernel)
	j.q.cell = 1
	j.tower.unit_of.assign([j.a,j.b])
	j.tower.add_child(j.rods)
	# The real renderer uses the same MultiMesh calls, but the headless
	# fixture needs only the number and ownership of submitted segments.
	j.rods._batch = MultiMesh.new()
	j.rods._batch.transform_format = MultiMesh.TRANSFORM_3D
	j.rods._batch.instance_count = 64
	var edge: Edge = Edge.new()
	edge.source = j.a
	edge.neighbor = j.b
	edge.strip.direction = Vector3.LEFT
	edge.strip.cracked = true
	j.tower.floors.assign([j.p,j.q])
	j.tower._ties.append(edge)
	j.rods.expose_strip(edge,1.)
	j.probe(.24)
	j.rods._process(0.)
	check(j.rods.rim_peak==3 and j.rods.links.is_empty(),"Missing early exposure or duplicated spring")
	j.probe(.0)
	j.rods._process(0.)
	check(j.rods._cursor==0,"Closed gap still displays bars")
	j.probe(.25)
	j.rods.expose_strip(edge,.5)
	j.rods._process(0.)
	check(j.rods._cursor==1,"Lost partial native rupture")
	j.tower._ties.clear()
	j.rods._process(0.)
	check(j.rods._cursor==0 and j.rods._strips.is_empty(),"Stale exposure after graph release")
	edge.strip.broken = true
	j.rods.expose_strip(edge,1.)
	check(j.rods._strips.is_empty(),"Terminal edge resurrected")
	j.rods.attach_bundle(j.a,j.b,j.p,j.q,j.ra,j.rb,Vector3.BACK,.8,0.)
	check(j.rods.links.is_empty() and j.probe(1.)==0. and j.tower.native_steel==0,"Spent native span re-entered support graph")
	j.rods._process(0.)
	check(j.rods._stubs.size()==6 and j.rods._cursor==12,"Missing ruptured ends")
	# Mixed native links and six script-generated hooks share one page.
	# Validate the prefix and the row offset without a GPU readback.
	var hooks := j.rods._rows.slice(0,12*12)
	j.rods.kernel = kernel
	for lane in 12:
		j.rods.attach(j.a,j.b,j.p,j.q,j.ra,j.rb,Vector3.BACK,.8,lane%3)
	j.rods._process(0.)
	check(j.rods.native_segments==24 and j.rods._cursor==36,"Mixed steel submission count")
	check(j.rods._rows.slice(24*12,36*12)==hooks,"Hook transforms changed after native prefix")
	check(j.rods._rows.size()==64*12 and j.rods._rows[3]>j.ra.x,"Missing native row")
	j.rods.links.clear()
	j.spall(.65)
	j.rods._process(0.)
	check(j.rods._stubs.size()==3 and j.rods._cursor==6,"Cut end floating or surviving end removed")
	j.b.retired = true
	j.rods._process(0.)
	check(j.rods._stubs.is_empty() and j.rods._cursor==0,"Retired member left floating steel")
	j.close()

func _free_response(kernel: Object) -> void:
	var j: Joint = Joint.new(kernel)
	j.rods.attach_bundle(j.a,j.b,j.p,j.q,j.ra,j.rb,Vector3.BACK,.8)
	var light: float = j.probe(.3)
	j.l.inverse_mass = 1./70.
	j.r.inverse_mass = 1./70.
	var heavy: float = j.probe(.3)
	check(absf(heavy-light)<.04*light,"Larger carrier multiplied section strength")
	j.l.inverse_mass = 1./7.
	j.r.inverse_mass = 1./7.
	# Free axial oscillation about a constant separating load. No extra
	# damping, no rotation lock or forced sleep in the material integrator.
	var x: float = .24
	var v: float = 0.
	var peak_speed: float = 0.
	var last_speed: float = 0.
	for step: int in 540:
		j.r.frame_v = Vector3.RIGHT*v*.5
		j.l.frame_v = -j.r.frame_v
		v += (100.-j.probe(x))*2./(7.*90.)
		x += v/90.
		peak_speed = maxf(peak_speed,absf(v))
		if step>=450: last_speed = maxf(last_speed,absf(v))
	check(last_speed<.01*peak_speed and j.rods.ruptured==0,"Undamped or runaway steel response")
	print("JOINT_FREE force_7=",light," force_70=",heavy," peak_v=",peak_speed," final_second_v=",last_speed)
	j.close()

func _two_layers(kernel: Object) -> void:
	var j: Joint = Joint.new(kernel)
	j.rods.attach_bundle(j.a,j.b,j.p,j.q,j.ra,j.rb,Vector3.BACK,.8)
	j.probe(.067,.50)
	check(j.rods.loaded==1 and j.rods.links[1].load>0.,"No selective tensile layer in folding slab")
	check(j.l.frame_force.is_equal_approx(-j.r.frame_force),"Asymmetric layer reactions")
	j.probe(.45)
	var spent: float = j.rods.work
	var before: float = j.l.frame_force.x
	j.spall(1.45)
	var after: float = j.probe(.45)
	check(j.rods.links.size()==3 and j.rods.recessed_anchors==3,"Lost entire anchorage with cover")
	check(after>0. and after<before and is_equal_approx(j.rods.work,spent),"Recession added work or regained bond")
	j.spall(1.1)
	check(j.probe(.45)<after and j.rods.recessed_anchors==6,"Second station did not lose grip")
	j.spall(.65)
	check(j.probe(.45)==0. and j.rods.lost_anchor==3 and j.rods.links.is_empty(),"Reattached past the original development zone")
	check(j.tower.native_steel==12 if kernel else j.tower.native_steel==0,"Missed native batch")
	j.close()

func _history(kernel: Object,split: bool,prior: bool = false) -> PackedFloat32Array:
	var j: Joint = Joint.new(kernel)
	var areas: PackedFloat32Array = PackedFloat32Array([.37,.63] if split else [1.])
	for area: float in areas:
		if prior:
			# Reproduce the previous code's original allocation for the
			# same fixture, rather than treating a stronger bar as a test.
			for lane: int in 3:
				var d: Vector3 = Vector3.BACK*((lane-1)*.36)
				j.rods.attach(j.a,j.b,j.p,j.q,j.ra+d,j.rb+d,Vector3.BACK,.8*area)
				j.rods.links.back().share = 1./3.
		else:
			j.rods.attach_bundle(j.a,j.b,j.p,j.q,j.ra,j.rb,Vector3.BACK,.8,area)
	var response: PackedFloat32Array = []
	for dx: float in [.06,.19,.30,.70,1.0,1.6,.45,1.6]:
		response.append(j.probe(dx))
	check(response[0]==0. and response[6]==0.,"Compression or slack transmitted force")
	if not prior:
		var n: int = areas.size()
		check(j.rods.ruptured==0 and response[5]>response[2],"Area loss changed steel grade or erased hardening")
		var stroke: float = 1.02+1.36*.8
		for i: int in 3:
			response.append(j.probe(.07+stroke*(1.+(i-.5)*Steel.STROKE_SPREAD)))
			check(j.rods.ruptured==(i+1)*n,"Did not rupture progressively at station %d"%i)
		check(j.probe(2.)==0.,"Failed bundle carried force again")
	response.append(j.rods.work)
	j.close()
	return response

func _pair() -> void:
	# Verify the forces at their actual application points, independent of Jolt.
	var tower: PairHarness = PairHarness.new()
	var rods: Steel = Steel.new()
	var a: Structure.Unit = Structure.Unit.new()
	var b: Structure.Unit = Structure.Unit.new()
	a.buffered = true
	a.pending = true
	b.buffered = true
	b.pending = true
	a.mass = 5.
	b.mass = 5.
	var l: Structure.Cluster = Structure.Cluster.new()
	var r: Structure.Cluster = Structure.Cluster.new()
	l.inverse_mass = .2
	r.inverse_mass = .2
	l.frame_center = Vector3(0.,1.,0.)
	r.frame_center = Vector3(1.,0.,1.)
	l.frame_inertia = Basis.from_scale(Vector3.ONE*.1)
	r.frame_inertia = l.frame_inertia
	var active: Dictionary = {a:l,b:r}
	var p: Structure.Part = Structure.Part.new()
	var q: Structure.Part = Structure.Part.new()
	p.pos = Vector3.UP
	q.pos = p.pos+Vector3.RIGHT
	rods.attach_bundle(a,b,p,q,p.pos,q.pos,Vector3.BACK,.8)
	b.motion = Transform3D(Basis.IDENTITY,Vector3.RIGHT*.26)
	rods.step(tower,active)
	check(rods.loaded==3 and l.frame_force.x>0.,"No transmitted bundle load")
	check(l.frame_force.is_equal_approx(-r.frame_force),"Unbalanced bundle")
	var moment: Vector3 = l.frame_torque+l.frame_center.cross(l.frame_force)
	moment += r.frame_torque+r.frame_center.cross(r.frame_force)
	check(moment.length()<.0001,"Unbalanced moment about world origin")
	b.motion = Transform3D(Basis.IDENTITY,Vector3.RIGHT*3.)
	rods.step(tower,active)
	check(rods.loaded==0 and rods.ruptured==3,"Rupture lost a lane")
	for link: Steel.Bridge in rods.links:
		check(minf(link.released_a,link.released_b)>.43,"Both broken ends stayed buried")
	rods.free()
	tower.free()

func _initialize() -> void:
	_pair()
	var kernel: Object = NativeFrame.create()
	check(kernel!=null,"Native frame not available")
	_spent(kernel)
	_free_response(kernel)
	_two_layers(null)
	_two_layers(kernel)
	var prior: PackedFloat32Array = _history(kernel,true,true)
	var revised: PackedFloat32Array = _history(kernel,true)
	var scripted: PackedFloat32Array = _history(null,true)
	var intact: PackedFloat32Array = _history(kernel,false)
	for i: int in revised.size():
		check(absf(revised[i]-scripted[i])<.001,"Native/script slip mismatch at %d"%i)
		# A split changes independent implicit prediction by O(dt^2).
		check(absf(revised[i]-intact[i])<maxf(.001,.03*absf(intact[i])),"Area changed capacity at %d"%i)
	print("JOINT dx=.3,1.6 prior=",Vector2(prior[2],prior[5])," split=",Vector2(revised[2],revised[5]),
		" full=",Vector2(intact[2],intact[5])," stepped=",revised.slice(8,11))
	var deck: Structure.Cluster = Structure.Cluster.new()
	deck.inverse_mass = .2
	deck.frame_spin = Vector3.BACK*2.
	deck.frame_inertia = Basis.from_scale(Vector3.ONE*.1)
	var axis: Vector3 = Vector3.RIGHT
	var center: Vector2 = Steel.Bridge.endpoint(deck,null,Vector3.ZERO,axis)
	var offset: Vector2 = Steel.Bridge.endpoint(deck,null,Vector3.UP*2.,axis)
	check(center.is_equal_approx(Vector2(0.,.2)),"Axial mass")
	check(offset.is_equal_approx(Vector2(-4.,.6)),"Angular effective mass")
	var bar: Steel.Bridge = Steel.Bridge.new()
	bar.strength = .8
	bar.gauge = 1.
	bar.pa = Vector3.UP*2.
	bar.pb = bar.pa+axis*1.19
	bar.pull(1.19)
	var dt: float = 1./90.
	var tension: float = bar.traction(0.,offset.y+center.y,dt)
	check(tension>9.81/deck.inverse_mass,"A yielding bundle cannot arrest a falling deck")
	check(bar.traction(-30.,offset.y+center.y,dt)==0.,"Closing wire pushed instead of unloading")
	check(bar.traction(0.,2.*offset.y,dt)<tension,"Lever arms did not reduce axial impulse")
	var force: Vector3 = axis*tension
	check((bar.pa.cross(force)+bar.pb.cross(-force)).is_zero_approx(),"Pair created angular momentum")
	bar.pull(1.64)
	bar.pb = bar.pa+axis*1.22
	check(bar.set_length>0. and bar.traction(0.,.4,dt)==0.,"Slack did not survive unloading")
	bar.pull(4.)
	check(bar.failed and bar.traction(3.,.4,dt)==0.,"Ruptured strand re-engaged")
	print("REBAR failures=",errors," effective_inverse=",offset.y+center.y," pull=",tension)
	quit(int(errors>0))
