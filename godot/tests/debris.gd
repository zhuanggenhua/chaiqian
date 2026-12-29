extends SceneTree
## Deterministic fixtures release real members from the real office.
## Contacts, local cuts, support evaluation and prices use the game path.
const Tower = preload("res://office/tower.gd")
var failures := 0

func _initialize() -> void:
	call_deferred("_test")

func check(ok: bool,label: String) -> void:
	if ok: return
	failures += 1
	push_error(label)

func _settle(t: Tower,ticks: int) -> void:
	for i in ticks: await physics_frame
	# In accelerated headless mode 400 simulation ticks can elapse in
	# less than one mesh worker's wall time. Bound the real wait instead.
	var deadline := Time.get_ticks_msec()+2500
	while Time.get_ticks_msec()<deadline:
		if not t.impacts_pending(): return
		await physics_frame
	check(false,"Fracture queue did not drain")

func _drop_stone(t: Tower,speed: float,offset: float) -> void:
	# Launch one member of the existing rubble pool. Leave the others
	# outside the tower where hitting bare ground cannot score.
	t.debris.burst(Vector3(58.,5.,0.),Vector3.RIGHT,.25,Vector3.ZERO)
	var b := t.debris.pool.back() as Tower.Body
	var point := t.floors[245].pos+Vector3(1.,offset,-1.1)
	b.transform = Transform3D(Basis.IDENTITY,point)
	b.launched_at = point
	b.linear_velocity = Vector3.DOWN*speed
	b.angular_velocity = Vector3.ZERO
	b.sleeping = false
	await _settle(t,110)
	print("STONE speed=",speed," cuts=",t.rubble_cuts," remaining=",t.floors[245].fraction,
		" removed=",t.debris_removed," cash=",t.salvage)

func _release(t: Tower,id: int,offset: Vector3,velocity: Vector3) -> void:
	# Relocate a whole floor quadrant with the game's compound shapes.
	var g := Tower.Cluster.new()
	var u := t.unit_of[id]
	t._unmount(t.fixed)
	t.fixed.units.erase(u)
	t.fixed.measure()
	t._mount(t.fixed,Transform3D.IDENTITY,Vector3.ZERO,Vector3.ZERO)
	g.units.append(u)
	g.measure()
	t.clusters.append(g)
	t._mount(g,Transform3D(Basis.IDENTITY,offset),velocity,Vector3.ZERO)
	check(not t._standing.has(u),"Moved deck retained a static support")
	check(PhysicsServer3D.body_get_shape_count(g.body.get_rid())==g.shape_parts.size(),"Mismatched contact map")

func _slab_drop(moving: bool) -> void:
	var t := Tower.new()
	root.add_child(t)
	var shift := Vector3.ZERO
	if moving:
		shift = Vector3(42.,-14.*Tower.H,0.)
		_release(t,229,shift,Vector3.ZERO)
	_release(t,245,shift+Vector3.UP*6.,Vector3.DOWN*6.)
	await _settle(t,122)
	var damaged := 0
	for id in t.unit_of[229].ids:
		if t.floors[id].fraction<1.: damaged += 1
	print("FLOOR moving=",moving," struck=",damaged," cluster=",t.cluster_cuts," fixed=",t.debris_fixed_cuts,
		" moving=",t.debris_moving_cuts," voxels=",t.debris_removed)
	check(damaged>0 and t.cluster_cuts>=1 and t.debris_removed>0,"Falling compound should break struck floor")
	check((t.debris_moving_cuts if moving else t.debris_fixed_cuts)>0,"Wrong target type")
	t.queue_free()
	await physics_frame

func _queued_rebound() -> void:
	var t := Tower.new()
	root.add_child(t)
	# Two distinct contacts while one worker owns the volume. Repeating
	# the second at the same point must not count as fresh damage.
	for bounce in 3:
		var x := -2.36 if bounce==0 else 2.36
		var hit := t.sweep_ball(Vector3(x,5.32,-14.),Vector3.BACK*5.,.12)
		check(not hit.is_empty(),"Expected ball contact")
		if not hit: break
		hit.bounce = bounce
		check(t.projectile_hit(hit.at,hit.normal,.62,hit),"Accept projectile during a pending cut")
	await _settle(t,8)
	print("BALL cuts=",t.projectile_cuts," rebound=",t.projectile_rebound_cuts,
		" rebound_voxels=",t.projectile_rebound_removed," total=",t.removed)
	check(t.projectile_cuts==2 and t.projectile_rebound_cuts==1,"Duplicate rebound counted as new damage")
	check(t.projectile_rebound_removed>0 and t.projectile_rebound_removed<t.projectile_removed,"Rebound accounting")
	check(t.projectile_removed==t.removed and t.debris_removed==0,"Separate shot damage from debris damage")
	t.queue_free()
	await physics_frame

func _moving_impulse() -> void:
	var t := Tower.new()
	root.add_child(t)
	var shift := Vector3(42.,0.,0.)
	_release(t,245,shift,Vector3.ZERO)
	var g := t.clusters.back() as Tower.Cluster
	# Isolate the incoming momentum while the cut worker runs.
	var before := g.body as Tower.Body
	before.gravity_scale = 0.
	var from := t.floors[245].pos+shift+Vector3(1.,2.,1.)
	var hit := t.sweep_ball(from,Vector3.DOWN*3.,.27)
	check(hit.get("moving",false),"Expected a detached slab")
	if hit:
		hit.speed = 32.
		check(t.projectile_hit(hit.at,hit.normal,.64,hit),"Detached slab hit")
		await _settle(t,1)
		await physics_frame
		var body := g.body as Tower.Body
		print("KICK speed=",body.linear_velocity.y," spin=",body.angular_velocity.length())
		check(body.linear_velocity.y < -1. and body.angular_velocity.length()>.01,"Offset hit must move and rotate the slab")
	t.queue_free()
	await physics_frame

func _test() -> void:
	var ground := StaticBody3D.new()
	var box := CollisionShape3D.new()
	box.shape = BoxShape3D.new()
	box.shape.size = Vector3(440.,1.,440.)
	box.position.y = -.5
	ground.add_child(box)
	root.add_child(ground)
	var t := Tower.new()
	root.add_child(t)
	var chip := Tower.fragment_bite(.04,20.,12.)
	var chunk := Tower.fragment_bite(1.8,20.,12.)
	check(chip<.25 and chunk>chip*2.,"A small chip cannot cut a full post like a heavy slab")
	check(Tower.fragment_bite(1.8,20.,.2)<chip,"A glancing hit must transfer less damage")
	await _drop_stone(t,0.,1.1)
	check(t.removed==0 and t.salvage==0.,"Resting or low-energy contacts must not score")
	await _drop_stone(t,16.,4.5)
	check(t.floors[245].fraction<1. and t.debris_removed>0 and t.salvage>0.,"Real stone must damage roof")
	check(t.debris_fixed_cuts==1 and t.rubble_cuts==1 and t.cluster_cuts==0,"One stone can damage only once")
	var paid := t.salvage
	await _settle(t,170)
	check(t.salvage==paid,"Resting pile cannot continue to earn")
	t.queue_free()
	await physics_frame
	await _slab_drop(false)
	await _slab_drop(true)
	await _queued_rebound()
	await _moving_impulse()
	print("DEBRIS failures=",failures)
	quit(int(failures!=0))
