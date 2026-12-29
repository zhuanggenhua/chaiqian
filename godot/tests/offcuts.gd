extends SceneTree
## Replay a short L-shaped post remnant and an unsupported length of trim.
## --headless --path godot --fixed-fps 90 --script res://tests/offcuts.gd
const Tower = preload("res://office/tower.gd")
var failed := 0
var checks := 0

func check(ok: bool,why: String) -> void:
	checks += 1
	if not ok:
		failed += 1
		push_error(why)

func _initialize() -> void:
	call_deferred("_run")

func _run() -> void:
	var t := Tower.new()
	root.add_child(t)
	t.set_physics_process(false)
	await physics_frame
	var u := Tower.Unit.new()
	var id := t.columns.size()
	u.ids.append(id)
	u.draw = MultiMeshInstance3D.new()
	t.add_child(u.draw)
	t._original_masks[id & ~5] = 15
	t.unit_of.append(u)
	var post := Tower.Part.new()
	post.cell = id
	post.size = Vector3(.6,3.2,.6)
	post.pos = Vector3(0.,1.6,0.)
	post.bounds = AABB(post.pos-post.size*.5,post.size)
	post.vox = Tower.Volume.new(post.size,.1)
	post.mass = 2.
	post.value = 30.
	var a := AABB(Vector3(.1,-1.6,-.3),Vector3(.1,.1,.3))
	var b := AABB(Vector3(0.,-1.6,-.2),Vector3(.1,.1,.1))
	post.spans.assign([a,b])
	post.shapes.append(a.merge(b))
	post.fraction = (a.get_volume()+b.get_volume())/post.bounds.get_volume()
	t.columns.append(post)
	var floor_part := Tower.Part.new()
	floor_part.role = 1
	floor_part.cell = id
	t.floors.append(floor_part)
	var rail := Tower.Part.new()
	rail.role = 2
	rail.cell = id
	rail.pos = Vector3(0.,1.5,2.45)
	rail.size = Vector3(.07,2.8,.13)
	rail.bounds = AABB(rail.pos-rail.size*.5,rail.size)
	rail.mass = .009
	rail.material = Tower.Surface.STEEL
	rail.value = 10.
	u.parts.assign([post,rail])
	u.weigh()
	var g := Tower.Cluster.new()
	g.units.append(u)
	g.measure()
	g.pose = Transform3D(Basis(Vector3.UP,.3),Vector3(0.,8.,0.))
	var body := t._moving_body(g.mass,1)
	g.body = body
	body.transform = g.pose.translated_local(g.center)
	t.add_child(body)
	t.clusters.append(g)
	var v := Vector3(.4,-2.,.8)
	var w := Vector3(.2,.7,-.1)
	body.linear_velocity = v
	body.angular_velocity = w
	var pivot := body.position
	var mass := g.mass
	var credit := t.salvage
	check(not t._disassemble_stub(g),"Still carried by slab")
	floor_part.alive = false
	u.leaves.append(rail)
	check(not t._disassemble_stub(g),"Live branch still holds the carrier")
	u.leaves.clear()
	post.spans[0] = AABB(Vector3(.1,1.5,-.3),a.size)
	check(not t._disassemble_stub(g),"Upper end of a live post")
	post.spans[0] = AABB(a.position,Vector3(.1,.9,.3))
	check(not t._disassemble_stub(g),"Long remaining compression member")
	post.spans[0] = a
	check(t.pile._requests.is_empty(),"Premature debris created")
	check(t._disassemble_stub(g),"No transfer after slab and seat were lost")
	check(t.pile._requests.size()==3,"Expected two disjoint pieces plus the rail")
	check(g.body==null and not t.clusters.has(g) and u.retired,"Old contact body retained")
	check(is_equal_approx(t.salvage,credit),"Material transfer paid demolition credit")
	check(not t._disassemble_stub(g),"Double retirement")
	var total := 0.
	var volume := 0.
	for r in t.pile._requests:
		check(r.separated and r.w.is_equal_approx(w),"Lost spin")
		check(r.v.is_equal_approx(v+w.cross(r.pose.origin-pivot)),"Lost tangential velocity")
		total += r.carried_mass
		volume += r.size.x*r.size.y*r.size.z
	check(is_equal_approx(total,mass),"Lost material mass")
	check(is_equal_approx(volume,a.get_volume()+b.get_volume()+rail.bounds.get_volume()),"Filled an empty corner")
	for step in 5: await physics_frame
	check(t.pile.pieces.size()==3,"Physical pieces missing")
	var active_mass := 0.
	for p in t.pile.pieces:
		active_mass += p.mass
		check(p.solid!=null and p.armed,"Missing collision proxy")
	check(is_equal_approx(active_mass,mass),"Jolt mass differs from transfer")
	t.queue_free()
	await physics_frame
	print("OFFCUT checks=",checks," failures=",failed)
	quit(1 if failed else 0)
