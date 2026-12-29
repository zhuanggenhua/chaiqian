extends SceneTree
## Progressive collapse integration. Real voxel cuts, Jolt contacts and
## downstream fracture queues, including the office's stepped roof.
const Tower = preload("res://office/tower.gd")
var failures := 0

func _initialize() -> void:
	call_deferred("_test")

func check(ok: bool,why: String) -> void:
	if ok: return
	failures += 1
	push_error(why)

func _drain(t: Tower) -> void:
	var deadline := Time.get_ticks_msec()+3500
	while t.impacts_pending() and Time.get_ticks_msec()<deadline:
		await physics_frame
	check(not t.impacts_pending(),"Fracture queue stalled")

func _cut(t: Tower,id: int) -> void:
	await _drain(t)
	# Target the same member after the first settlement. The old rest
	# point can already be outside the bent column and inside the pile.
	var post := t.columns[id]
	var where := t.unit_of[id].draw.transform*post.deformed_point(post.pos)
	if not t.detonate(where,Vector3.FORWARD,.7):
		check(false,"Missing member %d"%id)
		return
	await t.completed

func _partition(t: Tower) -> void:
	var seen := {}
	for g in t.clusters:
		check(g.body and g.pose.is_finite(),"Orphaned or invalid body")
		if g!=t.fixed:
			check(g.units.size()<=Tower.MAX_SPAN and g.units.size()==g.hi-g.lo+1,"Oversized or disconnected free compound")
		for u in g.units:
			check(not u.retired and not seen.has(u),"A bay was mounted twice")
			seen[u] = true
			if g==t.fixed and u.level>0:
				var lower := t.unit_of[u.ids[0]-16]
				if t.material_network and t._island_mode and lower not in g.units:
					var seat: Tower.FloorFrame.Support = t._standing[u]
					check(not seat.below and seat.axial_load<0.,"Suspended bay still using a removed support")
				else:
					check(lower in g.units,"Suspended static bay")
			if g!=t.fixed:
				check(u.quadrant==g.units.front().quadrant,"Unrelated bays were welded")
	if t.village:
		check(seen.size()+t.crushed_units==t.units.size(),"A bay disappeared")
		return
	# A remnant can own cells from multiple original units. Count every
	# material bit exactly once and independently verify the score counter.
	var masks := t._removed_cells.duplicate()
	var complete := 0
	for key: int in t._original_masks:
		if masks.get(key,0)==t._original_masks[key]: complete += 1
	check(complete==t.crushed_units,"Incorrect retired group total")
	for u: Tower.Unit in seen:
		check(not u.ids.is_empty(),"Empty carrier still mounted")
		for id in u.ids:
			var key := id & ~5
			var bit := 1<<((id&1)+((id>>1)&2))
			check(t.unit_of[id]==u and not (int(masks.get(key,0)) & bit),"A cell was lost, credited or mounted twice")
			masks[key] = int(masks.get(key,0)) | bit
	check(masks==t._original_masks,"Missing or extra cells after partition")

func _local(site: int) -> void:
	var t := Tower.new()
	t.village = site>=3
	t.site_id = site
	t.arcade_ball = site>=0
	root.add_child(t)
	await physics_frame
	var height := t.fixed.hi+1
	var initial := t.fixed.units.size()
	var margin := t.reserve
	var occupied := {}
	for owner in t.unit_of:
		if owner: occupied[owner] = true
	check(initial==occupied.size() and margin>0.,"Intact paths")
	for id in t.unit_of[16].ids:
		await _cut(t,id)
		if id==16:
			check(t.releases==0 and t.reserve>0. and t.reserve<margin,"Single cut should reduce reserve")
		if t.releases: break
	check(t.releases==1 and t.critical_level==1,"Only the affected bay should detach")
	if t.material_network and t._island_mode:
		check(t.fixed.units.size()==initial-1 and t._standing.has(t.unit_of[0])
				and t._standing.has(t.unit_of[32]) and not t._standing.has(t.unit_of[16])
				and t.fixed.hi==height-1,"Local release moved an adjacent support or upper deck")
	else:
		check(t.fixed.units.size()==initial-height+1 and t.fixed.hi==height-1,"Unrelated bays or the floor below moved")
	check(t.reserve>0. and t.last_direction.x<0. and t.last_direction.z<0.,"Strength and lean must be local")
	_partition(t)
	var standing := t.fixed.units.size()
	# Empty edit queues do not mean a released member has landed. Keep
	# the six-second sample, then observe any unresolved carrier until
	# its first breakup or half a second of rest, bounded by 12 s total.
	for i in 540: await physics_frame
	await _drain(t)
	var quiet := 0
	var extra := 0
	while not t.crushed_units and t.dynamic_count()>0 and extra<540:
		var resting := not t.falling() and not t.impacts_pending()
		for g in t.clusters:
			if g==t.fixed: continue
			for d in g.physical():
				var b := d.body as Tower.Body
				if b.linear_velocity.length()>.15 or b.angular_velocity.length()>.04:
					resting = false
		quiet = quiet+1 if resting else 0
		if quiet>=45: break
		extra += 1
		await physics_frame
	if extra: await _drain(t)
	_partition(t)
	print("LOCAL site=",site," standing=",standing," now=",t.fixed.units.size() if t.fixed else 0,
		" split=",t.splits," crumbled=",t.crushed_units," cuts=",t.secondary_cuts,
		" peak=",t.peak_bodies," fixed cuts=",t.debris_fixed_cuts," moving=",t.dynamic_count()," extra=",extra," deposited=",t.pile.deposited)
	check(t.crushed_units>0 and t.pile.deposited>0 and t.secondary_cuts>0,"No impact breakup at site %d after %d extra steps (quiet=%d)"%[site,extra,quiet])
	check(t.fixed and t.fixed.hi==height-1 and t.fixed.units.size()>=height*2,"Local failure spread through healthy structure")
	if t.fixed and t.unit_of[15] in t.fixed.units:
		var previous := t.releases
		for id in t.unit_of[15].ids.duplicate():
			await _cut(t,id)
			if t.releases>previous: break
		check(t.releases>previous and t.fixed and t.fixed.units.size()<standing,"Second path did not advance demolition")
		_partition(t)
	t.queue_free()
	await physics_frame

func _seats() -> void:
	var t := Tower.new()
	t.village = true
	t.site_id = 6
	root.add_child(t)
	await physics_frame
	var base := t.unit_of[0]
	for id in base.ids:
		t.hide_part(t.floors[id])
	base.weigh()
	t._redistribute()
	check(t.releases==1 and t.fixed.units.size()==10,"A missing seat must detach only its own path")
	check(t.columns[16].alive,"An intact post should drop with the bay")
	for i in 420: await physics_frame
	await _drain(t)
	_partition(t)
	print("SEAT standing=",t.fixed.units.size()," crumbled=",t.crushed_units," moving=",t.dynamic_count())
	check(t.crushed_units>=1,"Loose posts balanced on disjoint stubs")
	t.queue_free()
	await physics_frame

func _gap() -> void:
	var t := Tower.new()
	t.village = true
	t.site_id = 6
	root.add_child(t)
	await physics_frame
	var gone := t.unit_of[16]
	for part in gone.parts: t.hide_part(part)
	gone.weigh()
	t._redistribute()
	check(t.releases==1 and t.fixed.units.size()==10,"Failure must stop below the gap")
	check(gone.retired and t.crushed_units==1,"A fully consumed unit remained in the simulation")
	check(t.dynamic_count()==1 and t.clusters.back().lo==2,"Missing floor created an invisible collider")
	_partition(t)
	var moving: Tower.Cluster = t.clusters.back()
	var roof := t.unit_of[32]
	for part in roof.parts:
		if part.alive: t.hide_part(part)
	roof.weigh()
	t._rebuild_moving(moving)
	check(t.dynamic_count()==0 and roof.retired and t.crushed_units==2,"Moving ghost collider")
	_partition(t)
	for u in t.fixed.units:
		if u.level>0: continue
		for id in u.ids: t.hide_part(t.columns[id])
		u.weigh()
	t._redistribute()
	check(not t.fixed and t.reserve==0. and t.worst==-1,"No static structure should report a healthy reserve")
	_partition(t)
	t.queue_free()
	await physics_frame

func _test() -> void:
	var world := StaticBody3D.new()
	var shape := CollisionShape3D.new()
	shape.shape = BoxShape3D.new()
	shape.shape.size = Vector3(440.,1.,440.)
	shape.position.y = -.5
	world.add_child(shape)
	root.add_child(world)
	await _gap()
	await _seats()
	for site in [-1,2,3,6,7]:
		await _local(site)
	print("LOAD_PATHS failures=",failures)
	quit(int(failures!=0))
