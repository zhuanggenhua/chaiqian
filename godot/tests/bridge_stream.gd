extends SceneTree
## Regression for the shared endpoint stream and the single-post cap path.
## Compare both authorities in one process, in identical constraint order.
const Structure = preload("res://office/structure.gd")
const Steel = preload("res://office/reinforcement.gd")
const Frame = preload("res://office/floor_frame.gd")
const Plate = preload("res://office/plate_field.gd")

class Fixture extends Node:
	var kernel: Object
	var native_steel := 0
	var recover_bays := true
	var _standing := {}
	var _folds := {}
	var force := Vector3.ZERO
	var moment := Vector3.ZERO

	func _frame_load(u: Structure.Unit,d: Structure.Cluster,at: Vector3,f: Vector3,t: Vector3) -> void:
		if u.level!=0: return
		force += f
		var pivot: Vector3 = d.frame_center if d else _standing[u].pivot
		moment += (at-pivot).cross(f)+t

var compared := 0
var loaded := 0
var broken := 0
var columns := 0
var errors := 0

func check(ok: bool,reason: String) -> void:
	if ok: return
	if errors<3: push_error(reason)
	errors += 1

func _initialize() -> void:
	seed(573401)
	var kernel: Object = ClassDB.instantiate("OfficeKernel")
	for code in [69,70]:
		var probe: PackedVector3Array = kernel.solve(PackedVector3Array([Vector3(-code,0,0)]))
		if probe[0]!=Vector3(code,1,0):
			push_error("Missing structural stream %d"%code)
			quit(1)
			return
	for i in 48:
		_compare_bridges(kernel,i)
		_compare_caps(kernel,i)
	check(loaded>0 and broken>0,"Missing tension or rupture coverage")
	print("BRIDGE_STREAM anchors=",compared," loaded=",loaded," ruptured=",broken," columns=",columns," errors=",errors)
	quit(int(errors>0))

func _compare_bridges(kernel: Object,index: int) -> void:
	var t := Fixture.new()
	t.kernel = kernel
	var ref := Steel.new()
	var fast := Steel.new()
	ref._bridge_mode = 0
	fast._bridge_mode = 1
	fast._bridge_audit = false
	var a := Structure.Unit.new()
	var b := Structure.Unit.new()
	b.level = 1
	var p := Structure.Part.new()
	var q := Structure.Part.new()
	q.cell = 1
	var active := {}
	for body: Structure.Unit in [a,b]:
		body.mass = randf_range(2.4,18.9)
		body.pending = true
		body.buffered = true
		var deck := Structure.Cluster.new()
		deck.frame_center = Vector3(body.level*2.,1.,1.)
		deck.frame_v = Vector3(randf(),randf(),randf())
		deck.frame_spin = Vector3(randf(),randf(),randf())
		deck.frame_inertia = Basis.from_scale(Vector3(.17,.10,.23))
		deck.inverse_mass = 1./body.mass
		active[body] = deck
	for slab: Structure.Part in [p,q]:
		slab.size = Vector3(4.,.35,4.)
		slab.fitted = (index%3)!=0
		slab.frame = Transform3D(Basis(Vector3.FORWARD,.05),Vector3.UP*.028)
		slab.fit_loss = randf_range(.01,.04)
		slab.shortening = randf_range(.01,.04)
		if (index+int(slab==p))%2:
			slab.plate = Plate.new()
			slab.plate.active = true
			for k in 25:
				slab.plate.grid.append(Vector3(randf(),randf(),randf())*.05)
	if index%4:
		var fold := Steel.Fold.new(p,a,true,1.)
		fold.omega = randf_range(-.4,.6)
		t._folds[0] = fold
	if index%5:
		# A column rooted in a folded cell follows the speed at the
		# slab material point. Its own fitted frame can differ.
		var seat := Structure.Part.new()
		seat.size = q.size
		seat.frame = Transform3D(Basis(Vector3.RIGHT,.17),Vector3.LEFT*.4)
		var fold := Steel.Fold.new(seat,b,false,-1.)
		fold.omega = randf_range(-.3,.8)
		t._folds[1] = fold
	for side in 3:
		var strength := randf_range(.26,.91)
		var area := randf_range(.11,.98)
		var anchor := Vector3.RIGHT+Vector3.BACK*(side-1)
		for group: Steel in [ref,fast]:
			group.attach_bundle(a,b,p,q,anchor,anchor+Vector3.RIGHT,Vector3.BACK,strength,area)
	for tick in 9:
		# Transfer one carrier through support authority without changing
		# the fibre list. No cached body row may escape its step.
		if tick==2:
			var support := Frame.Support.new(a)
			support.pivot = Vector3(.7,.9,1.2)
			support.offset = Vector3(.4,1.1,.2)
			support.velocity = Vector3(.1,.4,.5)
			support.spin = Vector3(.2,.3,.4)
			t._standing[a] = support
			active.erase(a)
		var gap := 3.4 if tick==8 else (.04+tick*.117)
		b.motion = Transform3D(Basis(Vector3.FORWARD,.15),Vector3.RIGHT*gap)
		var dt := 1./float(90+index)
		t.force = Vector3.ZERO
		t.moment = Vector3.ZERO
		ref.step(t,active,dt)
		var force := t.force
		var moment := t.moment
		t.force = Vector3.ZERO
		t.moment = Vector3.ZERO
		fast.step(t,active,dt)
		check(force==t.force and moment==t.moment,"Wrench mismatch %d/%d %s %s"%[index,tick,force,t.force])
		check(ref.loaded==fast.loaded and ref.ruptured==fast.ruptured and ref.work==fast.work,"Energy or state mismatch")
		for j in ref.links.size():
			var left := ref.links[j]
			var right := fast.links[j]
			check(left.pa==right.pa and left.pb==right.pb and left.direction==right.direction and left.load==right.load and left.set_length==right.set_length,"Anchor row mismatch")
		loaded += fast.loaded
	compared += fast.bridge_rows
	broken += fast.ruptured
	check(fast.bridge_rows>0,"Empty active batch")
	ref.free()
	fast.free()
	t.free()

func _compare_caps(kernel: Object,index: int) -> void:
	var stream := PackedVector3Array([Vector3(-70,16,0)])
	var oracle := PackedVector3Array()
	var caps := PackedVector3Array()
	for i in 16:
		var pose := Transform3D(Basis(Vector3.FORWARD,randf_range(-.2,.2)),Vector3(randf(),randf(),randf()))
		var pos := Vector3(randf_range(-12.,12.),randf_range(1.,56.),randf_range(-9.,9.))
		var mask := (index+i)%4
		var dims := Vector3(3.26,.42,.51)
		var h := Vector3.UP*(dims.x*.5)
		var row := PackedVector3Array([Vector3(-18,0,0),pose.basis.x,pose.basis.y,pose.basis.z,pose.origin,
			pos,pos+h+Vector3.RIGHT*.16,pos-h+Vector3.LEFT*.3,pos-h+Vector3.RIGHT*.16,dims,Vector3(mask&1,mask>>1,i+1)])
		oracle.append_array(kernel.solve(row))
		row[0] = Vector3(i+1,mask&1,mask>>1)
		var state := (index+i)%6-2
		row[10] = Vector3(6.5,5.25,state)
		stream.append_array(row)
		var foot := pos-h
		var chord := foot+Vector3.UP*dims.x-pose*foot
		var slope := Vector3.UP+pose.basis.y*.5-chord.normalized()*1.5
		slope.y = 0.
		var along := absf(slope.x)>absf(slope.z) if not state else absi(state)==1
		var side := signf(slope.x if along else slope.z) if not state else signf(state)
		var rise := .5*(6.5 if along else 5.25)*(slope.x if along else slope.z)*side
		if state==3 or chord.y<=0. or absf(rise)<.01: caps.append(Vector3.ZERO)
		else: caps.append(Vector3((1 if along else 2)*side,rise,0))
	var result: PackedVector3Array = kernel.solve(stream)
	check(result[0].x==70.,"Missing cap stream")
	for i in 16:
		var j := 1+11*i
		var bend := result[j+3]
		check(bend.x==caps[i].x and (not bend.x or bend.y==caps[i].y),"Cap bend mismatch")
		for k: int in [1,2,5,6,7,8,9,10]:
			check(result[j+k]==oracle[j-1+k],"Column warp mismatch")
		columns += 1
