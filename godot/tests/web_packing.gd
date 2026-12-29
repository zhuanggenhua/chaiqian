extends SceneTree
## Run with --headless --path godot --script res://tests/web_packing.gd
## Compare collision-only covers of the same office slab, never a proxy
## model. All occupancy, mass and moment checks use independent integrals.
const Grid = preload("res://voxel.gd")
const Web = preload("res://office/slab_web.gd")
const Pile = preload("res://office/pile.gd")
const SIZE := Vector3(6.48,.34,5.23)
var samples := PackedInt64Array()
var checks := 0
var failures := 0
var total := 0
var packed := 0
var improved := 0
var worst_drift := 0.
var fixture: Grid

func check(ok: bool,reason: String) -> void:
	checks += 1
	if ok: return
	if failures<8: push_error(reason)
	failures += 1

func _integrate(grid: Grid,boxes: Array[AABB],occupied: PackedByteArray) -> PackedFloat64Array:
	var sums := PackedFloat64Array()
	sums.resize(10)
	var exact := true
	for box in boxes:
		var a := Vector3i(((box.position-grid._start)/grid._h).round())
		var b := a+Vector3i((box.size/grid._h).round())
		exact = exact and box.size.is_equal_approx(Vector3(b-a)*grid._h)
		for y in range(a.y,b.y):
			for z in range(a.z,b.z):
				var start := grid._base+y*grid._stride.y+z*grid._stride.z
				for x in range(a.x,b.x):
					if occupied[start+x] or not grid._solid[start+x]: exact = false
					occupied[start+x] = 1
		# The zeroth, first and second moments determine the momentum
		# of every rigid velocity field, including off-axis rotation.
		var mass := box.get_volume()
		var p := box.get_center()
		sums[0] += mass
		for i in 3:
			sums[1+i] += mass*p[i]
			sums[4+i] += mass*(p[i]*p[i]+box.size[i]*box.size[i]/12.)
			sums[7+i] += mass*p[i]*p[(i+1)%3]
	check(exact,"Overlapping boxes, solid in a hole or off-grid shape")
	return sums

func _audit(grid: Grid) -> void:
	grid.spans()
	grid.prepare_mesh()
	var source := hash([grid._solid,grid._skin,grid._cut,grid._spans])
	var united := PackedByteArray()
	united.resize(grid._solid.size())
	for island in grid.slab_islands():
		var input: Array[AABB] = island.spans
		var start := Time.get_ticks_usec()
		var output := Web.pack_spans(grid,input)
		samples.append(Time.get_ticks_usec()-start)
		check(output.size()<=input.size(),"Extra contacts")
		check(output.size()<input.size() or output==input,"Reordered a tie")
		check(output==Web.pack_spans(grid,input),"Non-repeatable cover")
		total += input.size()
		packed += output.size()
		improved += int(output.size()<input.size())
		if output.size()<input.size() and (not fixture or grid._spans.size()>fixture._spans.size()):
			fixture = grid
		var old := PackedByteArray()
		old.resize(grid._solid.size())
		var now := old.duplicate()
		var before := _integrate(grid,input,old)
		var after := _integrate(grid,output,now)
		var drift := 0.
		for i in before.size():
			drift = maxf(drift,absf(before[i]-after[i])/maxf(1.,absf(before[i])))
		worst_drift = maxf(worst_drift,drift)
		check(drift<.00001,"Inertia, centre or volume changed")
		check(old==now,"Per-island occupancy changed")
		var repeat := Web.subset(grid,input)
		var candidate := Web.subset(grid,output)
		var pt: Vector3 = island.center+Vector3(.17,0.,.24)
		var removed := repeat.carve(pt,.59)
		check(removed==candidate.carve(pt,.59) and repeat._solid==candidate._solid,"Repeat strike changed")
		for i in now.size():
			if not now[i]: continue
			if united[i]: check(false,"Adjacent islands overlap")
			united[i] = 1
	check(united==grid._solid,"Missing material")
	check(source==hash([grid._solid,grid._skin,grid._cut,grid._spans]),"Source grid or drawn surfaces mutated")

func _initialize() -> void:
	call_deferred("_run")

class Site extends Node3D:
	var skin := ShaderMaterial.new()
	var cut_mat := ShaderMaterial.new()

func _publish(grid: Grid,packed_mode: bool) -> Array:
	# Same handoff as the tower. Compare actual PhysicsServer child
	# transforms and keep all remaining material on the same carrier.
	Web.pack_contacts = packed_mode
	var site := Site.new()
	root.add_child(site)
	var pile := Pile.new()
	site.add_child(pile)
	pile.prioritize_slabs = true
	var pose := Transform3D(Basis(Vector3.UP,.43),Vector3.UP*6.)
	pile.deposit_plate(grid,pose,Vector3(3.,-1.,.4),Vector3(.56,.23,.38),7.,Color.WHITE)
	var state := []
	var shapes := 0
	var seen := PackedByteArray()
	seen.resize(grid._solid.size())
	for p: Pile.Piece in pile.pieces:
		var rid := p.get_rid()
		var count := PhysicsServer3D.body_get_shape_count(rid)
		var material: Array[AABB] = []
		for i in count:
			var offset := PhysicsServer3D.body_get_shape_transform(rid,i).origin+p.pivot
			var size: Vector3 = PhysicsServer3D.shape_get_data(PhysicsServer3D.body_get_shape(rid,i))*2.
			material.append(AABB(offset-.5*size,size))
		_integrate(grid,material,seen)
		shapes += count
		state.append([p.transform,p.material,p.tint,p.mass,p.linear_velocity,p.angular_velocity,p.pivot,p.grid.count])
	check(seen==grid._solid,"Published shape cover changed")
	site.free()
	return [shapes,state]

func _handoff() -> void:
	if not fixture: return
	var selected := Web.pack_contacts
	Web.pack_contacts = true
	var cut := Pile.Structure.Cut.new()
	cut.grid = fixture
	cut.prepare_surface()
	check(not fixture.has_meta(&"_packed_contacts"),"Main thread prepared a cover")
	var task := WorkerThreadPool.add_task(cut.prepare_surface)
	while not WorkerThreadPool.is_task_completed(task): OS.delay_msec(1)
	WorkerThreadPool.wait_for_task_completion(task)
	check(fixture.has_meta(&"_packed_contacts"),"Worker produced no cache")
	var plain := _publish(fixture,false)
	var alternative := _publish(fixture,true)
	check(plain[0]>alternative[0],"No reduction on Jolt publication")
	check(plain[1]==alternative[1],"Pose, mass, material or motion changed on publication")
	var old: Array[AABB] = fixture.slab_islands()[0].spans
	fixture.carve(Vector3.ZERO,SIZE.length())
	check(Web.contacts(fixture,old)==old,"Stale packing reused after a cut")
	print("WEB_HANDOFF shapes=",plain[0]," -> ",alternative[0]," carriers=",plain[1].size()," startup=",selected)
	Web.pack_contacts = selected

func _run() -> void:
	# Cover both sides of a single-word mask boundary as well as normal
	# and more detailed grids. Include partial and through-thickness cuts.
	for seed_id in 24:
		var grid := Grid.new(SIZE,[.15,.0975,.15,.0975,.105,.081][seed_id%6])
		grid.finish = Grid.Finish.SLAB
		grid.carve(Vector3(1.23,.33,-.85),.9)
		grid.fracture(Vector3(-3.24,0.,-.62),Vector3(3.24,0.,.85),.135,.72 if seed_id%3==0 else 1.,seed_id)
		if seed_id%2:
			grid.fracture(Vector3(-.77,0.,-2.615),Vector3(1.21,0.,2.615),.135,1.,seed_id+177)
		_audit(grid)
	check(improved>0 and packed<total,"No shape reduction for damaged plates")
	_handoff()
	samples.sort()
	print("WEB_PACK checks=",checks," failures=",failures," islands=",samples.size()," reduced=",improved,
		" before=",total," after=",packed," max_moment_delta=",worst_drift,
		" median_us=",samples[samples.size()/2]," p95_us=",samples[ceili(.95*samples.size())-1]," max_us=",samples[-1])
	quit(int(failures>0))
