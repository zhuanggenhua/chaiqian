extends SceneTree
## Real voxel cuts, plus a controlled reordering of the same occupied
## spans. Verify slot ownership, shape resources and centroids in Jolt.
const T = preload("res://office/tower.gd")
var failures := 0

func _initialize() -> void:
	call_deferred("_run")

func check(ok: bool,message: String) -> void:
	if not ok:
		failures += 1
		if failures<=5: push_error(message)

func _check_live(t: T,u: T.Unit,slab: T.Part,expected: Array[AABB]) -> void:
	var seat: T.FloorFrame.Support = t._standing[u]
	var rid := seat.tile.get_rid()
	var start: Vector2i = t._ranges[u]
	check(PhysicsServer3D.body_get_shape_count(rid)==start.y-start.x,"Server and material slots diverged")
	var count := 0
	for i in range(start.x,start.y):
		if t.fixed.shape_parts[i]!=slab: continue
		var box := slab.mounted_boxes[count]
		var resource: BoxShape3D = t._box_cache[box.size]
		var pose := PhysicsServer3D.body_get_shape_transform(rid,i-start.x)
		check(PhysicsServer3D.body_get_shape(rid,i-start.x)==resource.get_rid(),"Wrong subshape after a cut")
		check(pose.origin.is_equal_approx(box.get_center()+slab.pos-seat.mount_origin),"Stale centre after a recut")
		check(box in expected,"Extra box covers the hole")
		count += 1
	check(count==expected.size(),"Lost a slab slot")
	for box in expected: check(box in slab.mounted_boxes,"Surviving box missing from Jolt")

func _check_table(t: T) -> void:
	var next := 0
	for unit in t.fixed.units:
		var seat: T.FloorFrame.Support = t._standing[unit]
		var span: Vector2i = t._ranges[unit]
		var count := PhysicsServer3D.body_get_shape_count(seat.tile.get_rid())
		var leaf: T.Cluster = t._prepared[unit]
		check(t._tile_start[seat.tile.get_instance_id()]==next,"Stale global contact slot")
		check(span==Vector2i(next,next+count),"Stale local slot range")
		check(leaf.shape_parts==t.fixed.shape_parts.slice(next,next+count),"Transfer disagrees with contact lookup")
		next += count
	check(next==t.fixed.shape_parts.size() and next==t.fixed.collision_count,"Carrier table not contiguous")

func _run() -> void:
	var t := T.new()
	t.individual_bays = true
	t.fixed_commit = true
	root.add_child(t)
	t.set_physics_process(false)
	await physics_frame
	var slab := t.floors[113]
	var u := t.unit_of[113]
	check(t._seat_bodies and t._patch_slots,"Need a resident Jolt carrier")
	var original: Array[AABB] = []
	var modified: Array[AABB] = []
	for offset: Vector3 in [Vector3(.95,0.,.85),Vector3(-1.65,0.,-.96),Vector3(-.66,0.,1.57)]:
		check(t.request_cut(slab.pos+offset,.63,u),"Cut rejected")
		await physics_frame
		check(t.fixed in t.finish_cut(),"Missing live cut")
		var before := slab.shapes.duplicate()
		if original.size(): modified = before
		else: original = before
		t._refresh_tiles(t.fixed.units)
		_check_live(t,u,slab,before)
		_check_table(t)
	check(original.size()>1 and modified.size()>1,"Need two nontrivial compounds")
	print("SLOT_CUT old=",original.size()," current=",modified.size()," retained=",t.retained_cut_boxes," replaced=",t.replaced_boxes)
	# Refeed identical collision volumes in opposite meshing order.
	# A material edit can change the surface without changing these boxes.
	var baseline := 0
	for optimized in [false,true]:
		t._retain_cut_boxes = optimized
		var start := t.replaced_boxes
		var saved := t.retained_cut_boxes
		var us := 0
		for trial in 48:
			var source := modified.duplicate()
			if trial%2==0: source.reverse()
			slab.shapes = source
			u.tile_dirty = true
			var begin := Time.get_ticks_usec()
			t._refresh_tiles(t.fixed.units)
			us += Time.get_ticks_usec()-begin
			_check_live(t,u,slab,modified)
		var edits := t.replaced_boxes-start
		if optimized: check(edits==0 and baseline>0,"Unchanged boxes replaced")
		else: baseline = edits
		print("SLOT_UPLOAD keep=",optimized," replaced=",edits," retained=",t.retained_cut_boxes-saved," us=",us)
	var shifted := modified.duplicate()
	shifted[0].position.x += .125
	var start := t.replaced_boxes
	slab.shapes = shifted
	u.tile_dirty = true
	t._refresh_tiles(t.fixed.units)
	_check_live(t,u,slab,shifted)
	check(t.replaced_boxes==start+1,"Moved same-size box retained its contact ID")
	var local := t.local_shape_edits
	for index in [0,2,80,230]:
		t.fixed.units[index].tile_dirty = true
	t._refresh_tiles(t.fixed.units)
	_check_table(t)
	check(t.local_shape_edits==local+4,"Non-contiguous batch remapped the full office")
	shifted = slab.shapes.duplicate()
	shifted.pop_back()
	slab.shapes = shifted
	u.tile_dirty = true
	t.fixed.units[2].tile_dirty = true
	t.fixed.units[230].tile_dirty = true
	t._refresh_tiles(t.fixed.units)
	_check_table(t)
	_check_live(t,u,slab,shifted)
	check(t.local_shape_edits==local+4,"Changed cardinality did not remap every dirty carrier")
	t.queue_free()
	await physics_frame
	print("SLOT_REUSE failures=",failures)
	quit(int(failures!=0))
