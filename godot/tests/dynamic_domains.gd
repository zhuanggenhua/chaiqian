extends SceneTree
## --headless --path godot --fixed-fps 90 --script res://tests/dynamic_domains.gd
const T = preload("res://office/tower.gd")
var failed := 0
var checks := 0

func check(ok: bool,msg: String) -> void:
	checks += 1
	if not ok:
		failed += 1
		push_error(msg)

func _initialize() -> void:
	call_deferred("_run")

func _advance(t: T,p: T.Part,stage: int) -> void:
	t.front.request(p,Vector3(-3.24,0,-1.75),Vector3(3.24,0,1.75),stage)
	var deadline := Time.get_ticks_msec()+2200
	while t.front.running() and Time.get_ticks_msec()<deadline:
		t.front.run(t)
		if t.front.running(): OS.delay_msec(1)
	check(not t.front.running(),"Worker did not commit")
	if t._recheck_support: t._step_fractures(1./90.)

func _run() -> void:
	var t := T.new()
	root.add_child(t)
	t.set_physics_process(false)
	var p := t.floors[113]
	var u := t.unit_of[p.cell]
	var original := u.mass
	var income := t.salvage
	var tile := (t._standing[u] as T.FloorFrame.Support).tile
	var count := PhysicsServer3D.body_get_shape_count(tile.get_rid())
	_advance(t,p,1)
	check(not u.divided and u.leaves.is_empty(),"Unfinished crack lost its support")
	_advance(t,p,2)
	check(not u.divided and u.leaves.is_empty(),"A remaining ligament was ignored")
	_advance(t,p,3)
	check(u.divided and u.leaves.size()==1 and t._hanging.size()==1,"Missing through-cut wing")
	if not u.leaves:
		t.queue_free()
		await physics_frame
		quit(1)
		return
	var leaf := u.leaves[0]
	var wing: T.Suspension = t._hanging[leaf]
	var lost := 1.-p.fraction-leaf.fraction
	check(is_equal_approx(t.salvage-income,lost*p.value),"Duplicate salvage for transferred concrete")
	check(is_equal_approx(original-u.mass,lost*p.mass),"Daughter mass was lost or counted twice")
	check(absf(t.cut_volume-p.bounds.get_volume()*lost)<.0001,"Kerf volume incorrect")
	check(tile==t._standing[u].tile and PhysicsServer3D.body_get_shape_count(tile.get_rid())==
			count-1+p.shapes.size()+leaf.shapes.size(),"Unrefreshed fixed body")
	check(t.oblique_wings==1 and t.plate_splits==1,"Diagonal cut became an axial hinge")
	var link := T.Bearing.new()
	t._bearing_web(u,link)
	check(link.area<4. and link.neutral.distance_to(Vector3(-5.865,0,-5.865))>.001,"Seat reactions unchanged")
	check(link.edges.x<1. or link.edges.y<1.,"Edge loan crosses an opening")
	var pa := t.floors[112]
	var old := pa.rim
	pa.rim = PackedInt32Array([65535,0,65535,0])
	var groups := T.Web.domains(u.ids,t.floors)
	check(groups.size()>=2,"Disconnected pressure paths share a bearing")
	pa.rim = old
	var point := leaf.pos+leaf.shapes[0].get_center()
	for k in 48:
		t.rods.step(t,{})
		t._swing(1./90.,{})
		if wing.broken: break
		check(t.floors[112].frame==Transform3D.IDENTITY,"An intact neighbour followed the swing")
	check(wing.peak>.15 and not wing.broken and leaf.alive,"Unsupported plate missed its hanging phase")
	check(wing.loaded and t.rods.peak_load>0.,"Internal strand never carried tension")
	var normal := leaf.frame.basis.y
	var where := leaf.deformed_point(point)
	var hit := t.sweep_ball(where+normal*.56,-normal*1.1,.04)
	check(hit and hit.part==leaf and hit.velocity.length()>.01,"Swinging offcut ignored by ball")
	t._sync_proxy(u,t.fixed,t._standing[u])
	var part_index := t.fixed.shape_parts.find(leaf)-int(t._tile_start[tile.get_instance_id()])
	var xform := PhysicsServer3D.body_get_shape_transform(tile.get_rid(),part_index)
	check((tile.global_transform*xform.origin).distance_to(where)<.001,"Swinging collider missed its mesh")
	var start: int = t.pile.deposited
	wing.omega = -15.
	t._swing(1./90.,{})
	t._step_fractures(1./90.)
	check(not leaf.alive and p.alive and t.pile.deposited==start+1,"Daughter release took out parent")
	check(not t.fixed.shape_parts.has(leaf) and t.fixed.shape_parts.has(p),"Dangling released collider")
	check(absf(t.salvage-income-lost*p.value-(original-u.mass-lost*p.mass)/p.mass*p.value*.086)<.001,"Ghost salvage after pullout")
	print("DYNAMIC_DOMAINS checks=",checks," failures=",failed," turn=",wing.peak," offset=",link.offset," credit=",link.edges)
	t.queue_free()
	await physics_frame
	quit(int(failed>0))
