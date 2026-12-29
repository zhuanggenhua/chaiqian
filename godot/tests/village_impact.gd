extends SceneTree
## Behind the office, a retained building receives the same real ball,
## spall, queued pile and moving quadrant used by the village contract.
const Tower = preload("res://office/tower.gd")
const Ball = preload("res://cannon/ball.gd")
const Street = preload("res://village/street.gd")
const Protection = preload("res://village/impact.gd")
var failures := 0
var checks := 0

class Tool extends Node:
	var bounces := 0
	var game := {}
	func ball_impact(_at,_normal,_power,_ground,_glass) -> void:
		pass

func _initialize() -> void:
	call_deferred("_test")

func check(ok: bool,label: String) -> void:
	checks += 1
	if ok: return
	failures += 1
	push_error(label)

func _fire(t: Tower,pos: Vector3,v: Vector3,id: int,bank: bool,inside := false) -> void:
	var shot := Ball.new()
	var tool := Tool.new()
	tool.game = {"tower":t,"fx":tool}
	t.add_child(tool)
	tool.add_child(shot)
	shot.position = pos
	shot.velocity = v
	shot.serial = id
	var old := t.neighbors.total
	for i in 32:
		if not shot.step(tool,1./90.): break
		if shot.velocity.x<0.: break
	check(shot.velocity.x<0. and ((shot.position.x>28.)==inside),"Retained building reflected at the wrong depth")
	check(shot.bounces==(2 if bank else 1),"Incorrect number of contacts")
	check(shot.cuts==0 and not t.projectiles_pending(),"Neighbour hit counted as paid demolition")
	check(t.neighbors.total>old and t.neighbors.events.back().shot==id,"Shot identity or fee missing")
	tool.queue_free()

func _opening() -> void:
	# The real western frontage, between the second and third storey
	# slabs. All four paths must agree on which surface remains.
	var street := Street.new()
	root.add_child(street)
	var h := Protection.new()
	root.add_child(h)
	h.configure(Street.plots())
	var aim := Vector3(-9.81,8.,10.)
	var across := Vector3.FORWARD*12.
	var intact := h.sweep(aim,across,Ball.R)
	check(intact.get("neighbor")==0,"Wrong street frontage")
	var block := street._blocks[0]
	check(block.inserts.is_empty() and block.removed.is_empty(),"Unhit facade should stay merged")
	h.ball_hit(intact,1,0,44.)
	var shell := h.shells[0]
	var area := shell.area
	check(area>2. and not shell.rim.is_empty(),"No brick courses opened")
	check(block.inserts.size()==2 and block.removed.has(block.shell[0]),"Old solid still covers the breach")
	check(h.bricks.multimesh.visible_instance_count>0,"No loose brick bodies")
	var recessed := h.sweep(aim,across,Ball.R)
	check(recessed.at.z<6.34-1.8 and recessed.at.z>3.5,"Second ball did not enter room")
	check(h.ray(aim,Vector3.FORWARD).at.distance_to(recessed.at)<.01,"Picker disagrees with open wall")
	check(h.sweep(aim+Vector3.RIGHT*2.6,across,Ball.R).at.z>6.3,"Intact wall disappeared")
	check(h.sweep(aim+Vector3.DOWN*1.45,across,Ball.R).at.z>6.,"Slab or sill no longer catches low ball")
	await physics_frame
	await physics_frame
	var q := PhysicsRayQueryParameters3D.create(aim,aim+across,1)
	var jolt := h.get_world_3d().direct_space_state.intersect_ray(q)
	check(jolt and jolt.position.distance_to(recessed.at)<.015,"Jolt retained a hidden collider in the opening")
	h.ball_hit(recessed,2,0,31.)
	check(shell.area>area and h.events.back().opened>0.,"A repeat strike should widen the broken reveals")
	check(h.costs.direct==h.total and h.events.size()==2,"Wrong invoice after two distinct shots")
	var top := Street.plots()[7].box as AABB
	var above := top.get_center()+Vector3.UP*4.
	var roof := h.sweep(above,Vector3.DOWN*9.,Ball.R)
	check(roof.get("neighbor")==7,"Rooftop room not intercepted")
	h.ball_hit(roof,3,1,34.)
	check(block.inserts.size()==4 and h.shells.has(7),"Separate rooftop breach was lost")
	h.queue_free()
	await physics_frame
	street.restore()
	check(block.inserts.is_empty() and block.removed.is_empty(),"Breach survived a reset")
	var fresh := Protection.new()
	root.add_child(fresh)
	fresh.configure(Street.plots())
	check(fresh.sweep(aim,across,Ball.R).at.distance_to(intact.at)<.001 and fresh.total==0,"Fresh wall or ledger not restored")
	var side := Vector3(-10.,8.,13.)
	var lateral := Vector3.LEFT*9.
	var wall := fresh.sweep(side,lateral,Ball.R)
	check(wall.neighbor==5,"Left alley side-wall fixture")
	fresh.ball_hit(wall,5,1,24.)
	var side_shell := fresh.shells[5]
	check(side_shell.lining.size()==side_shell.skin_count,"An interior side lost its plaster backing")
	check(fresh.ray(side,Vector3.LEFT).at.x<wall.at.x-1.,"Side breach failed to reveal the room")
	print("BREACH initial=",area," expanded=",shell.area," boxes=",shell.parts.size()," depth=",intact.at.z-recessed.at.z)
	fresh.queue_free()
	street.queue_free()
	await physics_frame

func _residual_impulse() -> void:
	var g := Tower.Cluster.new()
	var u := Tower.Unit.new()
	var skin := Tower.Part.new()
	skin.pos = Vector3.RIGHT
	skin.mass = 2.
	skin.bounds = AABB(-Vector3.ONE,Vector3.ONE*2.)
	skin.spans.assign([AABB(Vector3(0,-1,-1),Vector3(1,2,2))])
	skin.fraction = .5
	var remote := Tower.Part.new()
	remote.pos = Vector3.LEFT
	remote.mass = 1.
	u.parts.assign([skin,remote])
	u.weigh()
	g.units.append(u)
	g.measure()
	g.pose = Transform3D(Basis(Vector3.UP,PI*.5),Vector3(3.,1.,-1.))
	var source := g.pose*Vector3(1.5,0,0)
	var hit := Tower._distributed_kick(g,source,1.)
	var arm := Vector3(hit.x,hit.y,hit.z)
	check(is_equal_approx(hit.w,.5),"Removed mass or remote cladding received impulse")
	check(arm.is_equal_approx(source-g.pose*g.center),"Blast lever misses the surviving half of the panel")
	check(Tower._distributed_kick(g,source+Vector3.UP*12.,5.45)==Vector4.ZERO,"Distant blast spun a detached remnant")
	check(Tower._distributed_kick(g,source+Vector3.UP*.5,1.).w<hit.w,"Footprint lost its distance falloff")

func _street_contacts() -> void:
	# Give identical masses a head-on contact in free space. A one-way
	# mask accelerates the chip without slowing the driving floor.
	var street := Tower.new()
	street.village = true
	root.add_child(street)
	for layer: int in [2,4]:
		var floor_body := street._moving_body(1.,1)
		var chip := RigidBody3D.new()
		chip.collision_layer = layer
		chip.collision_mask = 1 if layer==2 else 5
		floor_body.position = Vector3(-52,50,-50)
		chip.position = floor_body.position+Vector3.RIGHT*1.5
		floor_body.linear_velocity = Vector3.RIGHT*10.
		for body: RigidBody3D in [floor_body,chip]:
			var box := CollisionShape3D.new()
			box.shape = BoxShape3D.new()
			body.add_child(box)
			body.gravity_scale = 0.
			street.add_child(body)
		for i in 14: await physics_frame
		var a := floor_body.linear_velocity.x
		var b := chip.linear_velocity.x
		print("STREET_IMPULSE layer=",layer," floor=",a," fragment=",b)
		check(a<8. and b>2. and absf(a+b-10.)<.5,"Street floor and fragments must exchange momentum")
		floor_body.queue_free()
		chip.queue_free()
		await physics_frame
	street.queue_free()
	await physics_frame

func _test() -> void:
	_residual_impulse()
	await _street_contacts()
	var ground := StaticBody3D.new()
	var shape := CollisionShape3D.new()
	shape.shape = BoxShape3D.new()
	shape.shape.size = Vector3(200.,1.,200.)
	shape.position.y = -.5
	ground.add_child(shape)
	root.add_child(ground)
	var t := Tower.new()
	root.add_child(t)
	var h := t.configure_neighbors([{"name":"安宁里 4 栋","box":AABB(Vector3(28,0,20),Vector3(11,25,30))}])
	var aim := Vector3(20,8,25)
	var hit := t.sweep_ball(aim,Vector3.RIGHT*115.,.56)
	check(hit.get("neighbor")==0 and absf(hit.at.x-28.)<.001,"Continuous contact across an entire house")
	check(h.ray(aim,Vector3.RIGHT).at==hit.at,"Picking and physics disagree")
	check(t.sweep_ball(aim,Vector3.RIGHT*4.,.56).is_empty(),"Preview falsely reached the house")
	check(t.sweep_ball(Vector3(27.45,8,25),Vector3.LEFT,.56).is_empty(),"Separating sphere hit again")
	check(not t.sweep_ball(Vector3(2,2,-14),Vector3.BACK*40.,.56).has("neighbor"),"Tower no longer intercepts shots")
	check(h.total==0,"Preview must be free")
	_fire(t,aim,Vector3.RIGHT*48.,1,false)
	check(h.costs.direct>0 and h.costs.bounce==0,"Direct charge")
	var balance := h.total
	h.ball_hit(hit,1,1,20.)
	check(h.total==balance,"Duplicate collision billed twice")
	var first_area := h.shells[0].area
	_fire(t,aim,Vector3.RIGHT*48.,4,false,true)
	check(h.events.back().at.x>30. and h.shells[0].area>first_area,"Live second projectile missed the room or failed to expand the hole")
	_fire(t,Vector3(20,.78,29),Vector3(41,-8,0),2,true)
	check(h.costs.bounce>0 and h.costs.bounce<h.costs.direct,"Ricochet charge")
	var probe := Tower.Body.new()
	probe.position = Vector3(0,4,0)
	probe.linear_velocity = Vector3.RIGHT*.8
	t.debris.pool.append(probe)
	check(h.pending(),"Slow fragment at apex still prevents payout")
	probe.contact = true
	check(not h.pending(),"Harmless sliding cannot stall settlement")
	probe.linear_velocity = Vector3.RIGHT*5.
	check(h.pending(),"Fast sliding collision remains a risk")
	t.debris.pool.erase(probe)
	probe.free()
	balance = h.total
	# Send both kinds of Jolt debris beyond this fixture's 200 m pavement.
	# No floor or walls exist below grade, so neither can return to play.
	t.pile.deposit(Transform3D(Basis.IDENTITY,Vector3(104,3,2)),Vector3(.4,.3,.3),3,Vector3.DOWN*9.,Vector3.ZERO,2.,7)
	t.debris.burst(Vector3(120.,2.,35.),Vector3.RIGHT,0.,Vector3.DOWN*20.)
	for i in 5: await physics_frame
	check(h.pending(),"Still in flight beyond the pavement edge")
	for i in 140: await physics_frame
	print("OUTSIDE pile=",t.pile.pool.size()," spalls=",t.debris.pool.size()," pending=",h.pending())
	check(t.pile.pool.is_empty() and t.pile.pieces.is_empty(),"An escaped fragment retained its physics or draw slot")
	check(t.debris.pool.is_empty() and not h.pending(),"Below-grade spalls blocked payout")
	check(h.total==balance,"Out-of-scene retirement billed as damage")
	t.debris.burst(Vector3(53.,2.,35.),Vector3.RIGHT,0.,Vector3.ZERO)
	var chip := t.debris.pool.back() as Tower.Body
	chip.linear_velocity = Vector3.UP*110.
	for i in 3: await physics_frame
	# This is an imposed flight without a collision. Reading contacts must
	# not rewrite its velocity to the spawn cap or skip a pending claim.
	check(chip.linear_velocity.y>100. and h.pending(),"High flight must stay unmodified and billable")
	chip.transform = Transform3D(Basis.IDENTITY,Vector3(24.,3.,27.))
	chip.linear_velocity = Vector3.RIGHT*19.
	chip.angular_velocity = Vector3.ZERO
	chip.armed = false
	for i in 32: await physics_frame
	check(h.costs.debris>0 and chip.position.x<28.,"Spall crossing after an earlier strike was not counted")
	balance = h.total
	t.pile.deposit(Transform3D(Basis.IDENTITY,Vector3(24,8,34)),Vector3(1.5,.43,1.),0,Vector3.RIGHT*17.,Vector3.ZERO,3.,11)
	check(h.pending(),"Pending debris must postpone settlement")
	for i in 43: await physics_frame
	check(h.total>balance and t.pile.pieces[0].position.x<28.,"Pile piece was not stopped and billed")
	var g := Tower.Cluster.new()
	var u := t.unit_of[245]
	t._unmount(t.fixed)
	t.fixed.units.erase(u)
	t.fixed.measure()
	t._mount(t.fixed,Transform3D.IDENTITY,Vector3.ZERO,Vector3.ZERO)
	g.units.append(u)
	g.measure()
	t.clusters.append(g)
	t._mount(g,Transform3D(Basis.IDENTITY,Vector3(18.,13.,37.)-g.center),Vector3.RIGHT*16.,Vector3.ZERO)
	for i in 63: await physics_frame
	check(h.costs.collapse>0,"Real falling floor failed to bill")
	for i in 360: await physics_frame
	balance = h.total
	for i in 100: await physics_frame
	check(h.total==balance,"Resting rubble charged again")
	check(h.costs.values().reduce(func(a,b): return a+b)==h.total,"Invoice mismatch")
	h.locked = true
	h.ball_hit(hit,3,0,32.)
	check(h.total==balance and not h.pending(),"Survey mutated the paid invoice")
	print("CONTACTS events=",h.events.size()," breakdown=",h.costs)
	t.queue_free()
	ground.queue_free()
	await physics_frame
	await _opening()
	print("VILLAGE_IMPACT checks=",checks," failures=",failures)
	quit(int(failures!=0))
