extends SceneTree
## Godot 4.6.1 --headless --path godot --fixed-fps 90 --script res://tests/slab_flex.gd
const Tower = preload("res://office/tower.gd")
const Grid = preload("res://voxel.gd")
const Web = preload("res://office/slab_web.gd")
const Front = preload("res://office/fracture_front.gd")
const SIZE := Vector3(6.48,.34,5.23)
var checks := 0
var failures := 0

func _initialize() -> void:
	call_deferred("_run")

func check(ok: bool,why: String) -> void:
	checks += 1
	if not ok:
		push_error(why)
		failures += 1

func _occupied(a: Grid,b: Grid,source: Grid) -> bool:
	for i in source._solid.size():
		if a._solid[i]+b._solid[i]!=source._solid[i]: return false
	return true

func _section_tests() -> void:
	var total := 0
	var split := 0
	var oblique := 0
	var box_count := 0
	var coverage := 0.
	var peak := 0
	var elapsed := 0
	for damaged in [false,true]:
		for i in 24:
			var g := Grid.new(SIZE,.172)
			g.finish = Grid.Finish.SLAB
			if damaged: g.carve(Vector3(.28,0.,-.6),.72)
			var arm := Vector3.RIGHT.rotated(Vector3.UP,i*TAU/24.)
			var line := arm.cross(Vector3.UP)
			var half := SIZE*.5
			var scale := minf(.5*SIZE.x/maxf(.0001,absf(line.x)),.5*SIZE.z/maxf(.0001,absf(line.z)))
			var root := arm*.65
			var a := (root-line*scale).clamp(-half,half)
			var b := (root+line*scale).clamp(-half,half)
			var stamp := Time.get_ticks_usec()
			var result := Web.flex_sections(g,a,b,17+i)
			var duration := Time.get_ticks_usec()-stamp
			elapsed += duration
			peak = maxi(duration,peak)
			total += 1
			if result.size()<2: continue
			split += 1
			var left: Grid = result[0].grid
			var right: Grid = result[1].grid
			var balance := Vector3.ZERO
			var counts := PackedInt32Array()
			counts.resize(g._solid.size())
			for data in result:
				var island: Grid = data.grid
				check(island.slab_islands().size()==1,"Disconnected section")
				for j in counts.size(): counts[j]+=island._solid[j]
				balance+=data.center*island.count
			var exact := true
			for j in counts.size():
				if counts[j]!=g._solid[j]: exact=false
			check(exact,"Lost material, overlap or filled hole")
			balance/=g.count
			check(balance.distance_to(g.slab_islands()[0].center)<.0001,"Incorrect centroid")
			var repeat := Web.flex_sections(g,a,b,17+i)
			check(repeat.size()==result.size() and repeat[0].grid._solid==left._solid,"History depended on scheduling")
			if left.spans().size()>1 and right.spans().size()>1: oblique += 1
			var covered := 0.
			for data in result:
				var piece: Grid = data.grid
				check(piece.boxes().size()<=8,"Proxy budget")
				box_count += piece.boxes().size()
				for box: AABB in piece.boxes(): covered += box.get_volume()
			coverage += covered/(g.count*g._h.x*g._h.y*g._h.z)
	check(split>=40 and oblique>=38,"Too many axial or missing splits")
	print("FLEX_OVERLAP samples=",total," split=",split," nonrect=",oblique," boxes=",box_count,
		" coverage=",coverage/maxi(1,split)," average_us=",elapsed/float(total)," peak_us=",peak)

func _flush(t: Tower) -> void:
	var deadline := Time.get_ticks_msec()+2200
	while t.front.running() and Time.get_ticks_msec()<deadline:
		t.front.run(t)
		if t.front.running(): OS.delay_msec(1)
	check(not t.front.running(),"Uncommitted job")

func _notches(t: Tower,legacy: bool) -> void:
	var old := t.front.continued
	var third_stage_loss := 0.
	for index in 12:
		var p := t.floors[128+index]
		var u := t.unit_of[p.cell]
		var arm := Vector3(2.6,-.17,-1.8)
		var entry := Vector3(-3.24,0.,-1.7)
		var exit := Vector3(3.24,0.,1.7)
		t.front.request(p,entry,exit,2)
		_flush(t)
		check(p.vox!=null and t.front.paths[p].stage==2,"Missing precursor")
		var source: Grid = p.vox.duplicate_grid()
		var before := t.front.continued
		var original := t.cut_volume
		if index%2 or legacy: t.front.bend_request(p,entry,exit,3)
		else: t.front.bend_impact(p,arm,Vector3.UP,43.*u.mass,u.mass)
		_flush(t)
		if t.front.continued>before:
			var wing := u.leaves.back() as Tower.Part
			check(wing.cell==p.cell and _occupied(p.vox,wing.vox,source),"A previous slit was filled, duplicated or widened")
		third_stage_loss += t.cut_volume-original
	var delta := t.front.continued-old
	print("FLEX_NOTCH attempts=12 continued=",delta," third_stage_loss_m3=",third_stage_loss)
	check(delta==0 if legacy else delta>=8,"Old front prevented a bent plate from separating")
	check(third_stage_loss>0. if legacy else third_stage_loss<.0001,"Wrong volume charged at final separation")

func _run() -> void:
	_section_tests()
	var t := Tower.new()
	root.add_child(t)
	t.set_physics_process(false)
	var p := t.floors[113]
	var u := t.unit_of[113]
	var centered := Vector3(0.,-.17,0.)
	var hit := Vector3(2.5,-.17,2.1)
	var weight := u.mass
	var original := t.salvage
	for i in 120:
		t.front.bend_impact(p,centered,Vector3.UP,70.*weight,weight)
		t.front.bend_impact(p,hit,Vector3.UP,.5*weight,weight)
	check(not t.front.running(),"Centred or tiny impacts produced a through split")
	t.front.bend_impact(p,hit,Vector3.UP,43.*weight,weight)
	var legacy := "--legacy-impact-sections" in OS.get_cmdline_user_args()
	check(t.front.running()!=legacy,"Incorrect bending activation")
	t.front.bend_impact(p,hit,Vector3.UP,43.*weight,weight)
	check(t.front.pending.size()==int(not legacy),"Repeated impact scheduled duplicate workers")
	_flush(t)
	check(t.front.sections==int(not legacy) and u.leaves.size()==int(not legacy),"Incorrect suspended section count")
	if not legacy and u.leaves:
		var wing := u.leaves[0]
		check(t._hanging.has(wing) and t.oblique_wings==1,"Missing diagonal reinforcement hinge")
		check(p.vox.count+wing.vox.count==p.vox._total,"Gap in an intact plate")
		check(p.shapes and wing.shapes and p.patch and wing.patch,"Mesh/shape transfer")
		check(is_equal_approx(p.fraction+wing.fraction,1.) and is_equal_approx(u.mass,weight),"Mass changed on split")
		check(absf(t.cut_volume)<.0001 and is_equal_approx(t.salvage,original),"Free demolition credit")
		t.front.bend_impact(p,hit,Vector3.UP,43.*weight,weight)
		check(not t.front.running(),"Repeated impact opened the same spent plane")
	_notches(t,legacy)
	if not legacy and u.leaves:
		t.front.bend_impact(p,p.centroid+Vector3(-1.5,0.,1.7),Vector3.UP,43.*weight,weight)
		check(t.front.running(),"Completed section suppressed independent bending")
		_flush(t)
	print("SLAB_FLEX legacy=",legacy," sections=",t.front.sections," oblique=",t.oblique_wings,
		" mass_delta=",u.mass-weight," cut_volume=",t.cut_volume," checks=",checks," failures=",failures)
	t.queue_free()
	await physics_frame
	quit(int(failures!=0))
