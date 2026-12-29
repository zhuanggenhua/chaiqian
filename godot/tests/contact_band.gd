extends SceneTree
## Cold-start loss of all feet, with contact demand on a middle deck.
## Exercise both ends of a mixed joint and a second, disjoint band.
const T = preload("res://office/tower.gd")
var failures := 0
var checks := 0

func check(ok: bool,msg: String) -> void:
	checks += 1
	if not ok:
		failures += 1
		push_error(msg)

func _initialize() -> void:
	call_deferred("_run")

func _run() -> void:
	var t := T.new()
	t._contact_bands = true
	root.add_child(t)
	t.set_physics_process(false)
	await physics_frame
	var ids := {}
	for u: T.Unit in t._standing: ids[u] = t._standing[u].tile.get_instance_id()
	var target := t.unit_of[96]
	var other := t.unit_of[128]
	var between := t.unit_of[112]
	for i in 16: t.columns[i].section = 0.
	t._touching_rows[target] = true
	t._touching_rows[other] = true
	var state := t.evaluate()
	check(state.transfer.count(1)==t.strands+2,"Contact leaked down a suspended shaft")
	t._redistribute(state)
	check(t.handoff_units==t.strands+2,"Only the loaded rows should change ownership")
	check(t._standing.has(between) and t._flight_rows.has(between),"Free deck between contacts lost")
	check(t._crossings.get(between)==target and t._crossings.get(other)==between,"Missing bracketing sockets")
	var links := {}
	for id in [96,112,128,144]:
		var top := t.unit_of[id]
		var lower := t.unit_of[id-16]
		var link := t._cross_joint.get(top) as T.StoreyLink
		check(link!=null and link.low==ids[lower] and link.high==ids[top],"Socket endpoint identity")
		if not link: continue
		check(not link.broken and not link.released and link.area>0.,"False break on transfer")
		check(instance_from_id(ids[top]).get_collision_exceptions().has(instance_from_id(ids[lower])),"Missing initial exception")
		links[top] = link
		for cell in top.ids: check(not t._feet.has(t.columns[cell]),"Artificial footing on airborne deck")
	if not failures:
		t._touching_rows[between] = true
		t._redistribute()
		check(not t._standing.has(between),"Contact on intervening deck ignored")
		for u: T.Unit in links:
			check(t._cross_joint.get(u)==links[u],"Contact reset joint history")
		t.set_physics_process(true)
		for i in 8: await physics_frame
		for u: T.Unit in [target,other,between]:
			var b := instance_from_id(ids[u]) as T.Body
			check(is_instance_valid(b) and b.transform.is_finite() and b.linear_velocity.is_finite(),"Invalid motion")
		check(t._cross_steps>0 and t._cross_broken==0,"Free descent tore a sound joint")
	print("CONTACT_BAND checks=",checks," failures=",failures," steps=",t._cross_steps)
	t.queue_free()
	await physics_frame
	for id in ids.values(): check(not is_instance_id_valid(id),"Orphan body after restart")
	quit(int(failures!=0))
