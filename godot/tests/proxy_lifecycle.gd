extends SceneTree
## --headless --path godot --fixed-fps 90 --script res://tests/proxy_lifecycle.gd
## A/B the same ordered slots and optional -- --proxy-bench load on Jolt.
const Tower = preload("res://office/tower.gd")
var checks := 0
var failures := 0

func _initialize() -> void:
	call_deferred("_run")

func check(ok: bool,message: String) -> void:
	checks += 1
	if not ok:
		failures += 1
		push_error(message)

func _sample(t: Tower,leaf: Tower.Unit,batch: bool) -> Array[Transform3D]:
	var node: Tower.FloorFrame.Support = t._standing[leaf]
	var rid := node.tile.get_rid()
	var id := node.tile.get_instance_id()
	t._stage_tiles = batch
	t._batch_refit = batch and t.kernel!=null and t.kernel.has_method("refit_static")
	leaf.tile_dirty = true
	t._refresh_tiles(t.fixed.units)
	var span: Vector2i = t._ranges[leaf]
	var n := span.y-span.x
	var result: Array[Transform3D] = []
	for step in 3:
		for i in n:
			var p := t.fixed.shape_parts[span.x+i]
			p.fitted = true
			p.frame = Transform3D(Basis(Vector3.FORWARD,.003*float(step)),Vector3(.014*i,.025*step,0.))
		t._sync_proxy(leaf,t.fixed,node,true)
		check(PhysicsServer3D.body_get_space(rid)==t.get_world_3d().space,"Tile left physics space")
		check(PhysicsServer3D.body_get_shape_count(rid)==n,"Lost a slot")
		check(t._tile_start[id]==span.x and t._owners[id]==t.fixed,"Lost collision ownership")
		for i in n:
			var pose := PhysicsServer3D.body_get_shape_transform(rid,i)
			var p := t.fixed.shape_parts[span.x+i]
			check(p.frame.basis.is_equal_approx(pose.basis),"Missing refit rotation")
			check((pose.origin+node.pivot).distance_to(p.frame*p.pos)<.0001,"Lost fitted shape position")
			result.append(pose)
	for i in n:
		var p := t.fixed.shape_parts[span.x+i]
		p.fitted = false
		p.frame = Transform3D.IDENTITY
	return result

func _bench(t: Tower) -> void:
	var tiles: Array[Tower.Unit] = []
	for u in t.fixed.units:
		var span: Vector2i = t._ranges[u]
		if span.y-span.x>=6: tiles.append(u)
	var times := [[],[]]
	for trial in 8:
		for side in 2:
			var mode := (trial+side)%2
			t._stage_tiles = mode==1
			var start := Time.get_ticks_usec()
			for repeat in 5:
				for u in tiles: u.tile_dirty = true
				t._refresh_tiles(t.fixed.units)
			var last: Tower.FloorFrame.Support = t._standing[tiles[-1]]
			var count := PhysicsServer3D.body_get_shape_count(last.tile.get_rid())
			times[mode].append(Time.get_ticks_usec()-start)
			check(count>=6,"Last submitted tile was incomplete")
	for series: Array in times: series.sort()
	print("TILE_TIMES count=",tiles.size()," x5 live_us=",times[0]," staged_us=",times[1])

func _run() -> void:
	var t := Tower.new()
	# This test compares registration strategies for legacy static tiles.
	# See residency.gd for live kinematic tiles.
	t._seat_reactions = false
	root.add_child(t)
	t.set_physics_process(false)
	await physics_frame
	var u: Tower.Unit
	for candidate in t.fixed.units:
		var span: Vector2i = t._ranges[candidate]
		if span.y-span.x>=6:
			u = candidate
			break
	check(u!=null,"Expected a compound office tile")
	if not u:
		quit(1)
		return
	var original := _sample(t,u,false)
	var staged := _sample(t,u,true)
	check(original.size()==staged.size() and original.size()>=18,"Slot count changed")
	for i in mini(original.size(),staged.size()):
		check(original[i].is_equal_approx(staged[i]),"Live and staged pose differ")
	check(t.tile_batches==1,"Missing topology publication")
	if t.kernel: check(t.tile_refits==3,"Missing C++ staged transform update")
	if "--proxy-bench" in OS.get_cmdline_user_args(): _bench(t)
	t._stage_tiles = true
	var prior := (t._prepared[u] as Tower.Cluster).body
	var order := t.fixed.units.duplicate()
	order.erase(u)
	t._refresh_tiles(order)
	t._standing.erase(u)
	var d := Tower.Cluster.new()
	d.units.append(u)
	d.measure()
	t.clusters.append(d)
	t._mount(d,Transform3D.IDENTITY,Vector3.RIGHT,Vector3.FORWARD)
	check(not t._prepared.has(u) and d.body==prior,"Direct cut created a second body")
	check((d.body as Tower.Body).linear_velocity==Vector3.RIGHT,"Lost velocity at direct cut")
	check(PhysicsServer3D.body_get_space(d.body.get_rid())==t.get_world_3d().space,"Direct cut did not activate")
	var key := d.body.get_instance_id()
	t.queue_free()
	await physics_frame
	check(not is_instance_id_valid(key),"Restart retained a staged body")
	print("PROXY_LIFECYCLE checks=",checks," failures=",failures)
	quit(int(failures!=0))
