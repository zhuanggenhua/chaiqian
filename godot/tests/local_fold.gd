extends SceneTree
## godot --headless --path godot --fixed-fps 90 --script res://tests/local_fold.gd
const Tower = preload("res://office/tower.gd")
var failures := 0
var checks := 0

func check(ok: bool,label: String) -> void:
	checks += 1
	if not ok:
		failures += 1
		push_error(label)

func _initialize() -> void:
	call_deferred("_test")

func _test() -> void:
	var t := Tower.new()
	root.add_child(t)
	t.set_physics_process(false)
	var dt := 1./90.
	var u := t.unit_of[112]
	var body := t._standing[t.unit_of[127]].tile as PhysicsBody3D
	var a := t.floors[112]
	var b := t.floors[113]
	var v := t.unit_of[114]
	var shift := Transform3D(Basis.IDENTITY,Vector3.UP*.5)
	t.begin_flex()
	t.flex_edge(u,v,Transform3D.IDENTITY,shift,1.,0)
	t.end_flex()
	var lip := Vector3(0.,a.pos.y,-7.875)
	var hub := Vector3(0.,a.pos.y,0.)
	check(b.deformed_point(lip).distance_to(lip)<.00001,"Outer lip still follows a severed tie")
	check(b.deformed_point(hub).distance_to(hub+Vector3.UP*.25)<.0001,"Interior connector lost its load")
	t.begin_flex()
	t.end_flex()
	var left: Array[Tower.Unit] = t.fixed.units.duplicate()
	left.erase(u)
	t._refresh_tiles(left)
	check(body==t._standing[t.unit_of[127]].tile,"Rebuilt an untouched tile")
	for other in left:
		var tile := t._standing[other].tile as PhysicsBody3D
		var first: int = t._tile_start[tile.get_instance_id()]
		check(t.unit_of[t.fixed.shape_parts[first].cell]==other,"Stale shape-to-member map")
	t._standing.erase(u)
	var deck := Tower.Cluster.new()
	deck.units.append(u)
	deck.measure()
	t.clusters.append(deck)
	t._mount(deck,Transform3D.IDENTITY,Vector3.ZERO,Vector3.ZERO)
	var mass := u.mass
	check(t._load_panel(u,a,true,.01)==null,"Unloaded bay subdivided")
	var fold := t._load_panel(u,a,true,1.25)
	for i in 7:
		fold.strain(1.25)
		t._advance_panels(dt)
	check(absf(fold.angle)>.03 and not fold.torn,"Missing pre-tear rotation")
	check(not b.fitted and not b.frame.origin.length(),"Adjacent slab moved rigidly with child")
	var point := a.pos+Vector3(-1.7,a.size.y*.5,.4)
	var bent := a.deformed_point(point)
	check(bent.distance_to(point)>.1 and a.rest_point(bent).distance_to(point)<.0001,"Material coordinates lost")
	check(a.deformed_point(fold.pin).distance_to(fold.pin)<.0001,"Open pivot before tearing")
	var n := a.surface_basis(point).y
	var hit := t.sweep_ball(bent+n*.63,-n*1.2,.08)
	check(hit and hit.part==a and hit.at.distance_to(bent)<.0001,"Ball missed hinged slab")
	if hit: check(hit.velocity.distance_to(fold.speed_at(point))<.0001,"Missing rotating contact speed")
	var expected: float = t.salvage
	for part in u.parts:
		if part.cell==a.cell and part.alive:
			expected += part.value*part.fraction*(.086 if part.role<2 else .17)
	for i in 40:
		fold.strain(4.5)
		t._advance_panels(dt)
		if fold.torn: break
	check(fold.torn,"Excessive opening did not tear")
	var balance := t.salvage
	t._commit_panels()
	# Separation and contact are now different events. A peeled slab
	# keeps its shape, value and mass until it actually takes damage.
	var carrier: Tower.Cluster = t.clusters.back()
	check(a.alive and t.unit_of[a.cell].remnant and carrier!=deck and a in carrier.shape_parts,"No independent slab before contact")
	check(is_equal_approx(carrier.mass+deck.mass,mass) and is_equal_approx(t.salvage,balance),"Mass or credit changed at release")
	if carrier!=deck:
		carrier.shock_point = a.deformed_point(a.pos)
		carrier.shock = 5.
		check(t._check_motion(carrier,dt),"Detached slab failed to break on impact")
	check(t.opened_cells==1 and b.alive and not a.alive and not u.retired,"One opening retired its neighbours")
	check(t.pile.deposited>=2 and deck.mass<mass and is_equal_approx(deck.body.mass,deck.mass),"Mass or debris not transferred")
	check(not a in deck.shape_parts and b in deck.shape_parts,"Removed cell still blocks other contacts")
	check(absf(t.salvage-expected)<.001,"Double-counted salvage")
	var price := t.salvage
	t._commit_panels()
	check(is_equal_approx(t.salvage,price),"Repeated charge for a release")
	# Isolate a fast thin slab against a pavement matching main.tscn.
	# This intentionally crosses more than the road depth in one step.
	t.pile.set_physics_process(false)
	var ground := StaticBody3D.new()
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(440.,1.,440.)
	shape.shape = box
	ground.position.y = -.5
	ground.add_child(shape)
	root.add_child(ground)
	for part in u.parts:
		if part!=b and part.alive: t.hide_part(part)
	u.weigh()
	t._rebuild(deck)
	var start := Vector3(48.,1.1,0.)
	var fast := deck.body as RigidBody3D
	fast.transform = Transform3D(Basis.IDENTITY,start)
	fast.linear_velocity = Vector3.DOWN*260.
	check(fast.continuous_cd,"Free deck has no continuous collision")
	var lowest := start.y
	for i in 12:
		await physics_frame
		lowest = minf(lowest,fast.position.y)
	print("PAVEMENT low=",lowest," end_velocity=",fast.linear_velocity.y)
	check(lowest>-.1 and lowest<.4 and fast.linear_velocity.y> -20.,"Free deck passed through pavement")
	ground.queue_free()
	t.queue_free()
	await physics_frame
	print("LOCAL_FOLD checks=",checks," failures=",failures)
	quit(int(failures!=0))
