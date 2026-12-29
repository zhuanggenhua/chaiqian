extends SceneTree
## Real Jolt contacts in a small isolated fixture. No timer-triggered splits.
const Pile = preload("res://office/pile.gd")
const Aggregate = preload("res://office/aggregate.gd")
var failures := 0

func _initialize() -> void:
	call_deferred("_run")

func check(ok: bool,label: String) -> void:
	if ok: return
	failures += 1
	push_error(label)

func _prepare(pile: Pile) -> void:
	if "--stream" in OS.get_cmdline_user_args():
		pile.kernel = preload("res://office/native_frame.gd").create()
		pile.prepare_stream()
		check(pile._stream,"Native batch stream unavailable")

class Events:
	var rows := PackedVector3Array()
	func solve(_request) -> PackedVector3Array:
		return rows

# Same direct-state format as sample_loose. Check the material limits,
# holder-relative ground sound and a high, glancing impact on metal.
func _event_fidelity() -> void:
	var pile := Pile.new()
	root.add_child(pile)
	pile.position = Vector3(13.,7.,-9.)
	var events := Events.new()
	pile.kernel = events
	pile._stream = true
	var fixtures := [
		[3.5,3.5,2.,0.],[3.5,3.501,2.,0.],[6.,6.,2.,0.],[6.,6.001,2.,0.],
		[INF,4.79,.7,0.],[INF,4.81,.7,0.],[INF,4.81,.8,0.],
		[INF,8.1,2.,7.99],[INF,8.1,2.,8.]]
	for i in range(fixtures.size()-1,-1,-1):
		var row: Array = fixtures[i]
		var p := Pile.Piece.new()
		p.spawn_order = i
		p.split_speed = row[0]
		pile.add_child(p)
		events.rows.append_array(PackedVector3Array([Pile._key(p.get_instance_id()),Vector3(row[1],5.,3.),
			pile.position+Vector3.UP*row[2],Vector3.UP,Vector3(row[3],1.,1.),
			Vector3.LEFT,Vector3(27.,0.,0.),Vector3.ZERO]))
	pile._raw_events = true
	check(pile.read_impacts().size()==fixtures.size(),"Lost raw contacts")
	pile._raw_events = false
	pile._last_poll = -1
	var kept := PackedInt32Array()
	for p in pile.read_impacts(): kept.append(p.spawn_order)
	check(kept==PackedInt32Array([1,3,5,8]),"Wrong or unordered delivered impacts")
	check(pile.read_impacts().size()==4 and pile.stream_hits==2*fixtures.size(),"Repeated event drain in one step")
	pile.free()

# The falling piece belongs to another plot. Its first ray cannot
# reach the heap. After slow motion ends it must find the actual parked
# box in time, including at full occupancy with the Jolt handoff blocked.
func _cross_tail() -> void:
	var other := Pile.new()
	other.position = Vector3(-12.,0.,5.)
	root.add_child(other)
	other._spawn(Transform3D(Basis.IDENTITY,Vector3(12.,7.,-5.)),Vector3(4.,1.,4.),Pile.STONE,Vector3.ZERO,Vector3.ZERO,0,false)
	var rock: Pile.Piece = other.pool.pop_back()
	other._park(rock)
	var pile := Pile.new()
	pile.position = Vector3(9.,0.,-4.)
	root.add_child(pile)
	for i in Pile.MAX_ACTIVE:
		var spot := Vector3(60.+i%32,1.,60.+floori(i/32.))
		pile._spawn(Transform3D(Basis.IDENTITY,spot),Vector3.ONE*.4,Pile.METAL,Vector3.ZERO,Vector3.ZERO,0,false)
	for x in [0.,5.]:
		var origin := Vector3(x,23.,0.)-pile.position
		pile._spawn(Transform3D(Basis.IDENTITY,origin),Vector3.ONE*.4,Pile.METAL,Vector3.DOWN*17.,Vector3.ZERO,0,false)
	await physics_frame
	for tick in 160:
		pile._settle_tail((.045 if tick<10 else 1.)/90.)
	var expected := rock.global_position.y+rock.proxy.size.y*.5
	var landing := PackedFloat32Array()
	for d in pile._drift:
		check(d.touched,"Tail missed a landing")
		landing.append(d.piece.position.y-.5*d.piece.proxy.size.y)
	check(landing.size()==2 and absf(landing[0]-expected)<.002 and absf(landing[1])<.002,"Cross-site heap or road missing")
	print("CROSS_TAIL landed=",landing," rays=",pile._tail_rays," culled=",pile._tail_culled)
	var space := pile.get_world_3d().space
	pile.free()
	other.free()
	check(not Pile._coverage_by_space.has(space),"World retained old heap bound on restart")

class Site extends Node3D:
	var skin := ShaderMaterial.new()
	var cut_mat := ShaderMaterial.new()

func _perforated_slab() -> void:
	var site := Site.new()
	root.add_child(site)
	var pile := Pile.new()
	site.add_child(pile)
	_prepare(pile)
	pile.prioritize_slabs = true
	var grid := Pile.Structure.Volume.new(Vector3(4.,.34,3.),.17)
	var cut := grid._start+grid._h*Vector3(5,0,5)
	grid = Pile.Structure.Web.subset(grid,[
		AABB(grid._start,grid._h*Vector3(grid._n.x,grid._n.y,5)),
		AABB(Vector3(grid._start.x,grid._start.y,cut.z),grid._h*Vector3(5,grid._n.y,grid._n.z-5))])
	var pose := Transform3D(Basis(Vector3.UP,.75),Vector3.UP*4.)
	var velocity := Vector3(1.,-2.,3.)
	var spin := Vector3(.1,.4,.2)
	pile.deposit_plate(grid,pose,velocity,spin,4.,Color.WHITE)
	check(pile.pieces.size()==1 and pile.pool.size()==1 and pile._drift.is_empty(),"Split connected slab on handoff")
	var p: Pile.Piece = pile.pieces.front()
	var bearing_point := Vector3(.46,-.17,-.68)
	site.position = Vector3(15.,0.,-19.)
	p.strike_at = p.to_global(bearing_point)
	p.hit_at = p.transform*Vector3(-.92,.17,.51)
	check(pile._break_point(p).is_equal_approx(bearing_point),"Fracture borrowed the fastest unloaded point or another site frame")
	site.position = Vector3.ZERO
	var fines := Aggregate.new()
	site.add_child(fines)
	check(is_inf(fines._surface(grid,Vector3(1.,0.,.8),1.)),"Loose gravel spawned in a void")
	check(fines._surface(grid,Vector3(-1.75,0.,.8),1.)>.1 and
		fines._surface(grid,Vector3(-1.75,0.,.8),-1.)<-.1,"Upside-down plate received gravel underneath")
	var pattern := pile._break_profile(p,0)
	p.spawn_order += 1
	check(pattern==pile._break_profile(p,0),"A different admission order moved the crack")
	p.spawn_order -= 1
	var travel := 0.
	for i in range(1,pattern.size()):
		travel += absf(pattern[i]-pattern[i-1])
	var reverse := .5*(travel-absf(pattern[0]-pattern[-1]))
	check(reverse>grid._h.x*.95,"Section never doubles back through the snapped rows")
	print("SECTION_PROFILE reversal_metres=",reverse)
	p.split_contact.z = -.77
	check(pattern!=pile._break_profile(p,0),"Missing second contact coordinate")
	p.split_contact.z = 0.
	var hole := pose*Vector3(1.,0.,.8)
	var edge := pose*Vector3(-1.75,0.,.8)
	var batch := Pile.Structure.PickBatch.new()
	pile.collect_boxes(batch)
	for picks in [null,batch]:
		check(pile.ray(hole+Vector3.UP,Vector3.DOWN,picks).is_empty(),"Cut filled on transfer")
		check(not pile.ray(edge+Vector3.UP,Vector3.DOWN,picks).is_empty(),"Remaining material cannot be targeted")
	check(pile.hit(hole,.45,Vector3.DOWN)==0,"Impulse hit a void")
	var momentum := p.mass*p.linear_velocity
	var centre := p.mass*p.position
	var volume := p.volume
	pile.pool.erase(p)
	pile._crush(p,Vector3.ZERO,14.)
	var count := 0
	var mass := 0.
	for child in pile.pieces:
		count += child.grid.count
		mass += child.mass
		momentum -= child.mass*child.linear_velocity
		centre -= child.mass*child.position
	check(pile.pieces.size()>=2 and grid.count==count,"Impact changed occupied cell count")
	check(absf(mass-4.)<.0001 and momentum.length()<.001 and centre.length()<.001,"Mass, centroid or momentum discontinuity")
	check(absf(pile.plate_volume-pile.plate_released-volume)<.0001,"Plate volume counted twice")
	check(pile.hit(edge,1.,Vector3.DOWN)>0,"Detached plate cannot be broken again")
	print("PLATE count=",count," mass=",mass," momentum_error=",momentum.length()," strikes=",pile.plate_breaks)
	site.free()

func _retained_gravel() -> void:
	var site := Pile.Structure.new()
	root.add_child(site)
	var part := Pile.Structure.Part.new()
	part.code.g = 1.25
	part.size = Vector3(5.,.3,4.)
	site.floors.append(part)
	var unit := Pile.Structure.Unit.new()
	unit.ids.append(0)
	unit.draw = MultiMeshInstance3D.new()
	site.add_child(unit.draw)
	site.unit_of.append(unit)
	var body := RigidBody3D.new()
	site.add_child(body)
	var cluster := Pile.Structure.Cluster.new()
	cluster.body = body
	cluster.units.append(unit)
	site.clusters.append(cluster)
	var gravel := Aggregate.new()
	site.add_child(gravel)
	body.sleeping = false
	gravel._decks()
	check(gravel.cells.is_empty(),"Airborne deck got a settled gravel layer")
	body.sleeping = true
	gravel._decks()
	var n := gravel.multimesh.visible_instance_count
	check(n>0 and gravel.cells.has(part.get_instance_id()),"Sleeping structural deck got no fines")
	gravel._decks()
	check(n==gravel.multimesh.visible_instance_count,"Duplicate gravel on sleeping deck")
	body.sleeping = false
	gravel._decks()
	check(gravel.cells.is_empty() and gravel.holes.size()==n,"Gravel floated after deck took another impact")
	body.sleeping = true
	gravel._decks()
	check(gravel.holes.is_empty() and gravel.multimesh.visible_instance_count==n,"Gravel slots not reused")
	part.alive = false
	gravel._decks()
	check(gravel.cells.is_empty() and gravel.resting.is_empty(),"Gravel persisted on a removed plate")
	print("RETAINED_GRAVEL slots=",n," released=",gravel.holes.size())
	site.free()

func _run() -> void:
	# Check the source pulse, before Jolt. More loose material shares the
	# same kinetic work, including an already fractured but co-located part.
	var radius := 5.2
	var direct := Pile._pulse_speed(radius,0.)
	var singles := 0.
	for n in [1,2,8,32,128]:
		var v := Pile._pulse_share(radius,n*.4)*direct
		if n==1: singles = v
		else: check(v<singles,"Adding receivers must not multiply the launch speed")
		check(.4*n*v*v<=.66*.20*radius*radius*direct*direct,"Input work exceeded available energy")
		check(is_equal_approx(v,Pile._pulse_share(radius,n*(.1+.3))*direct),"Splitting created impulse")
	check(Pile._pulse_speed(radius,radius)==0.,"Impulse at outer boundary")
	check(Pile._pulse_speed(radius,radius*.7)<direct,"No radial attenuation")
	var coverage := Pile.Coverage.new()
	coverage.add(1,AABB(Vector3(-.3,0.,-.3),Vector3(.6,.4,.6)))
	coverage.add(2,AABB(Vector3(-.2,10.,-.2),Vector3(.4,.2,.4)))
	check(coverage.highest(AABB(Vector3(-2.,8.,-2.),Vector3.ONE*2.))>10.,"High fragment missing from broad phase")
	check(not coverage.crosses(Vector3(0.,2.,0.),1.),"Air between occupied intervals")
	check(coverage.crosses(Vector3(-.1,9.,0.),1.2),"Ray into upper body")
	check(not coverage.crosses(Vector3(.5,9.,0.),1.2),"Empty area inside same grid cell")
	coverage.remove(2)
	check(coverage.highest(AABB(Vector3.ZERO,Vector3.ONE))<.5 and not coverage.crosses(Vector3(0.,9.,0.),1.2),"Stale height after wake")
	check(coverage.crosses(Vector3(.1,.4,.1),.01),"Support underneath removed body")
	_retained_gravel()
	_perforated_slab()
	var ground := StaticBody3D.new()
	var shape := CollisionShape3D.new()
	shape.shape = BoxShape3D.new()
	shape.shape.size = Vector3(440.,1.,440.)
	shape.position.y = -.5
	ground.add_child(shape)
	root.add_child(ground)
	var pile := Pile.new()
	root.add_child(pile)
	_prepare(pile)
	var slab := Vector3(6.48,.34,5.23)
	pile.deposit(Transform3D(Basis.IDENTITY,Vector3.UP*8.),slab,0,Vector3.DOWN*11.,Vector3.ZERO,5.,1)
	for tick in 240: await physics_frame
	print("First landing: secondary=",pile.secondary_count," pieces=",pile.pieces.size()," active=",pile.pool.size())
	check(pile.secondary_count>0,"Energetic landing should break a concrete slab again")
	for p in pile.pieces:
		check(p.position.y>.03 and p.position.y<3.,"Dropped concrete should remain on the ground")
	var first := pile.pieces.front() as Pile.Piece
	var origin := first.position+Vector3.UP*4.
	# Compare the render-safe picker with Jolt at a synchronization
	# boundary. Oblique probes exercise rotated faces and occlusion.
	for p in pile.pieces:
		var eye := p.position+Vector3(1.47,6.,-.85)
		var dir := (p.position-eye).normalized()
		var pick := pile.ray(eye,dir)
		var q := PhysicsRayQueryParameters3D.create(eye,eye+dir*12.,4)
		var expected := pile.get_world_3d().direct_space_state.intersect_ray(q)
		check(pick and expected and pick.at.distance_to(expected.position)<.025,"Rubble pick missed the Jolt surface")
	var hit := pile.ray(origin,Vector3.DOWN)
	var swept := pile.sweep_ball(origin,Vector3.DOWN*10.,.45)
	check(hit.get("pile",false),"Picking hits real broken concrete")
	check(swept.get("pile",false) and swept.fraction<.45,"A swept ball reaches debris before grade")
	if hit and swept:
		check(hit.normal.y>.1 and swept.normal.y>.1,"Pile surface normals")
		var count := pile.secondary_count
		check(pile.hit(hit.at,1.6,Vector3.RIGHT)>0,"Re-impact disturbs a settled piece")
		check(pile.secondary_count>count,"Direct re-impact causes a smaller fracture")
	for tick in 150: await physics_frame
	pile.queue_free()
	await physics_frame
	pile = Pile.new()
	root.add_child(pile)
	_prepare(pile)
	for i in 10:
		pile.deposit(Transform3D(Basis.IDENTITY,Vector3.UP*(.29+i*.65)),slab,0,Vector3.ZERO,Vector3.ZERO,.3,i)
	for tick in 460: await physics_frame
	var peak := -INF
	for p in pile.pieces: peak = maxf(peak,p.position.y)
	print("Stack: height=",peak," count=",pile.pieces.size()," secondary=",pile.secondary_count," active=",pile.pool.size())
	check(peak>1.4,"Low-speed slabs stack on each other instead of passing through")
	var volume := 0.
	for p in pile.pieces: volume += p.size.x*p.size.y*p.size.z
	check(pile.pieces.size()==10+pile.secondary_count and is_equal_approx(volume,10.*slab.x*slab.y*slab.z),
			"Every settled plate or both daughters must still be present")
	var peak_count := pile.pieces.size()
	for tick in 160: await physics_frame
	check(pile.pieces.size()==peak_count,"Quiet pile cannot award more fractures")
	pile.queue_free()
	await physics_frame
	pile = Pile.new()
	root.add_child(pile)
	_prepare(pile)
	pile.deposit(Transform3D(Basis.IDENTITY,Vector3.UP*6.),Vector3(.26,3.,.18),2,Vector3.DOWN*13.,Vector3.ZERO,19.,7)
	for tick in 260: await physics_frame
	check(pile.pieces.size()==1 and pile.secondary_count==0,"A twisted metal profile stays continuous")
	check(pile.pieces[0].position.y>.025,"Metal profile is supported")
	pile.queue_free()
	await physics_frame
	pile = Pile.new()
	root.add_child(pile)
	_prepare(pile)
	var props := StaticBody3D.new()
	var shelf := CollisionShape3D.new()
	shelf.shape = BoxShape3D.new()
	shelf.shape.size = Vector3(10.,.2,10.)
	shelf.position.y = 5.4
	props.add_child(shelf)
	root.add_child(props)
	var notices := [0,0]
	pile.parked.connect(func(_p): notices[0] += 1)
	pile.unparked.connect(func(_p): notices[1] += 1)
	for side in [-1.,1.]:
		pile.deposit(Transform3D(Basis.IDENTITY,Vector3(side*2.,5.84,0)),Vector3(3.24,.34,5.23),0,Vector3.ZERO,Vector3.ZERO,.5,9)
	for tick in 180: await physics_frame
	check(pile.pool.is_empty() and notices[0]>=2,"Fragments rest on the elevated platform")
	props.queue_free()
	for tick in 220: await physics_frame
	check(notices[1]>=2,"Losing the underlying platform must wake both resting pieces")
	for p in pile.pieces: check(p.position.y<2.,"No frozen concrete hanging above a lost support")
	print("Lost platform: parked=",notices[0]," unparked=",notices[1])
	var pending: Array[int] = []
	if "--stress" in OS.get_cmdline_user_args():
		pile.queue_free()
		await physics_frame
		pile = Pile.new()
		root.add_child(pile)
		_prepare(pile)
		if "--warm" in OS.get_cmdline_user_args() and pile._stream:
			for tick in 65: await physics_frame
			var expected := Pile.MAX_ACTIVE if pile._stage_bodies else 128
			check(pile._reserve.size()==expected,"Aiming-time RID preparation count")
			for p in pile._reserve:
				check(not p.is_inside_tree() and PhysicsServer3D.body_get_shape_count(p.get_rid())==0,"Warm piece entered space")
		for i in 256:
			var at := Vector3((i%4-1.5)*6.5,1.+float(i>>4)*3.6,((i>>2)%4-1.5)*5.25)
			pile.deposit(Transform3D(Basis.IDENTITY,at),slab,0,Vector3.DOWN*10.,Vector3.ZERO,9.,2*i)
			pile.deposit(Transform3D(Basis.IDENTITY,at+Vector3.UP*1.8),Vector3(.69,3.26,.69),1,Vector3.DOWN*10.,Vector3.ZERO,9.,2*i+1)
			if i%4==3: await physics_frame
		var saw_tail := false
		var airborne: Pile.Drift
		var previous_y := 0.
		var descended := false
		var touched := false
		var busy := PackedFloat32Array()
		var stamp := Time.get_ticks_usec()
		for tick in 910:
			await physics_frame
			var now := Time.get_ticks_usec()
			if pile.pool.size()>Pile.FRAGMENT_BUDGET:
				busy.append((now-stamp)*.001)
			stamp = now
			if not saw_tail and not pile._drift.is_empty():
				saw_tail = true
				for d in pile._drift:
					check(not d.piece.is_inside_tree(),"Deferred fragment entered Jolt before handoff")
					check(d.piece.slot<d.piece.batch.visible_instance_count,"Missing deferred draw slot")
			if airborne:
				descended = not airborne.piece.is_inside_tree() and airborne.piece.position.y<previous_y
				airborne = null
			if not pile._drift.is_empty() and (not touched or not descended):
				for d in pile._drift:
					if d.frames==0: continue
					if not descended and not d.touched and d.v.y<-.1:
						airborne = d
						previous_y = d.piece.position.y
					if d.touched:
						var bottom := d.piece.position.y-pile._extent(d.piece.basis,d.piece.proxy.size)
						check(bottom>=-.001,"Waiting slab penetrated the road")
						touched = true
					if touched and (descended or airborne): break
			if tick%150==0:
				print("STRESS t=",tick," count=",pile.pieces.size()," active=",pile.pool.size()," peak=",pile.peak_active," fallback=",pile.fallback_count," secondary=",pile.secondary_count," max_ms=",pile.max_ms)
		if pile._stream and pile._recycle:
			check(pile.reused>0,"Stress must reuse a retired Jolt body")
			var seen := {}
			for p in pile.pieces:
				var rid := p.get_rid()
				check(not seen.has(rid),"Live pieces share a Jolt body")
				seen[rid] = true
				check(PhysicsServer3D.body_get_shape_count(rid)==1 and PhysicsServer3D.body_get_shape(rid,0)==p.solid.get_rid(),"Recycled body carried an old shape")
			for p in pile._reserve+pile._returning:
				check(not seen.has(p.get_rid()) and not p.is_inside_tree() and PhysicsServer3D.body_get_shape_count(p.get_rid())==0,"Reserved body still mounted")
				pending.append(p.get_instance_id())
			print("RECYCLE reused=",pile.reused," verified=",seen.size())
		check(saw_tail,"Load fixture did not reach the deferred path")
		check(descended and touched,"Deferred pieces did not descend and land")
		print("TAIL falling=",descended," landed=",touched," remaining=",pile._drift.size())
		if not busy.is_empty():
			busy.sort()
			print("BUSY ticks=%d median_ms=%.3f p95_ms=%.3f p99_ms=%.3f"%[
				busy.size(),busy[int(.5*busy.size())],busy[int(.95*busy.size())],busy[int(.99*busy.size())]])
		check(pile.peak_active<=Pile.MAX_ACTIVE,"Active rigid body limit")
		check(pile.pieces.size()>=768,"No missing pieces under load")
		check(pile._drift.is_empty() and pile._requests.is_empty(),"Every deferred body re-entered Jolt")
		var highest := 0.
		var vertical := 0
		for p in pile.pieces:
			check(p.is_inside_tree() and p.collision_layer&4,"Fragment never entered the live collision set")
			check(p.position.y>-.5,"Stress test fragment below pavement")
			check(not p.settled or p.support_id!=0,"Every parked piece rests on a support")
			highest = maxf(highest,p.position.y)
			if p.material==Pile.STONE and absf(p.basis.y.y)<.1: vertical += 1
		print("STRESS highest=",highest," vertical slabs=",vertical)
		var poses := PackedFloat32Array()
		for p in pile.pieces:
			var pose := p.transform
			for v in [pose.origin,pose.basis.x,pose.basis.y,pose.basis.z]:
				poses.append(v.x)
				poses.append(v.y)
				poses.append(v.z)
		print("PILE_STATE count=",pile.pieces.size()," poses=",hash(poses)," secondary=",pile.secondary_count," warmed=",pile.staged)
		# Restart with a full queue. Unattached visible fragments need the
		# same lifetime as the pile even if they never reach Jolt.
		for i in 420:
			pile.deposit(Transform3D(Basis.IDENTITY,Vector3(i%20*8.,65.+i/20*5.,0.)),slab,0,Vector3.ZERO,Vector3.ZERO,0.,i)
		for i in 260:
			await physics_frame
			if not pile._drift.is_empty(): break
		check(not pile._drift.is_empty(),"Could not stage mid-collapse restart")
		for d in pile._drift: pending.append(d.piece.get_instance_id())
	pile.queue_free()
	await process_frame
	await process_frame
	for id in pending:
		check(not is_instance_id_valid(id),"Restart leaked a deferred RigidBody3D")
	if "--cross-tail" in OS.get_cmdline_user_args(): await _cross_tail()
	_event_fidelity()
	print("PILE failures=",failures)
	quit(int(failures>0))
