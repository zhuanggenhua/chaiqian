extends SceneTree
## Independent Jolt decks with no static obstacle, support, input or blast.
## A local test impulse enters through the real body at an eccentric point.
const Tower = preload("res://office/tower.gd")
var failures := 0

func check(ok: bool,label: String) -> void:
	if not ok:
		failures += 1
		push_error(label)

func _initialize() -> void:
	call_deferred("_test")

func _test() -> void:
	var t := Tower.new()
	root.add_child(t)
	await physics_frame
	t.set_physics_process(false)
	var g := Tower.Cluster.new()
	t._unmount(t.fixed)
	for k in range(4):
		var u := t.unit_of[k*16]
		t.fixed.units.erase(u)
		g.units.append(u)
	t.fixed.measure()
	t._mount(t.fixed,Transform3D.IDENTITY,Vector3.ZERO,Vector3.ZERO)
	g.measure()
	t.clusters.append(g)
	t._mount(g,Transform3D(Basis.IDENTITY,Vector3(70.,10.,0.)),Vector3.ZERO,Vector3.ZERO)
	var dt := 1./Engine.physics_ticks_per_second
	check(g.decks.size()==4 and t._seams.size()==3,"Expected one connected four-deck stack")
	for tick in range(15):
		await physics_frame
		g.sync()
		t._step_storeys(dt)
	print("FREE drop=",t.prebreak_drop," shear=",t.prebreak_shear," bend=",t.prebreak_bend)
	check(t.prebreak_drop<.0001 and t.prebreak_shear<.0001 and t.prebreak_bend<.002,"Free fall strained a rigid motion")
	var lower := g.decks[1]
	var upper := g.decks[2]
	var body := upper.body as Tower.Body
	body.apply_impulse(Vector3(1.5,-1.8,.1)*body.mass,Vector3(1.9,0.,1.2))
	var peak_error := 0.
	var tested := false
	for tick in range(10):
		await physics_frame
		g.sync()
		t._step_storeys(dt)
		var column := t.columns[32]
		var foot := column.pos-Vector3.UP*column.size.y*.5
		var top := column.pos+Vector3.UP*column.size.y*.5
		var p := upper.pose*column.deformed_point(foot)
		peak_error = maxf(peak_error,p.distance_to(lower.pose*foot))
		check((upper.pose*column.deformed_point(top)).distance_to(upper.pose*top)<.002,"Top of column detached")
		check(column.rest_point(column.deformed_point(foot)).distance_to(foot)<.001,"Lost voxel rest address")
		if column.fitted and not tested:
			var eye := column.deformed_point(column.pos)-column.frame.basis.z*1.15
			var world := upper.pose*eye
			var direction := upper.pose.basis*column.frame.basis.z
			var shot := t.sweep_ball(world,direction*2.,.02)
			var ray := t.ray(world,direction)
			check(ray.get("part")==column and shot.get("part")==column,"Bent column could not be picked")
			if ray and shot:
				check(ray.at.distance_to(shot.at)<.005,"Ray and sweep disagree after bending")
				check((upper.pose*column.deformed_point(shot.rest_local)).distance_to(shot.at)<.001,"Moving impact lost its material point")
			tested = true
	check(tested and peak_error<.002,"Bottom of column left its supporting slab")
	check(t._pending_seams.is_empty() and g.units.size()==4,"Subcritical impulse broke a joint")
	check(t.prebreak_drop>.002 and t.prebreak_shear>.002 and t.prebreak_bend>.03,"No pre-fracture response")
	print("BEFORE_SPLIT drop=",t.prebreak_drop," shear=",t.prebreak_shear," bend=",t.prebreak_bend," max_endpoint_error=",peak_error)
	# A topology change must preserve the *individual* velocity fields.
	var ids := {}
	for d in g.decks:
		ids[d.lo] = [d.body.get_instance_id(),d.pose,d.body.linear_velocity,d.body.angular_velocity]
	t._split(g,2,-1,0.,upper.body.position)
	for group in t.clusters:
		if group==t.fixed: continue
		for d in group.physical():
			var old: Array = ids[d.lo]
			check(old[0]==d.body.get_instance_id() and d.pose.is_equal_approx(old[1]),"Partition jumped or remounted")
			check(d.body.linear_velocity.is_equal_approx(old[2]) and d.body.angular_velocity.is_equal_approx(old[3]),"Partition added momentum")
	check(t.dynamic_count()==2 and t._seams.size()==2,"Partition did not retain the other interfaces")
	t.queue_free()
	await physics_frame
	print("STOREYS failures=",failures)
	quit(int(failures!=0))
