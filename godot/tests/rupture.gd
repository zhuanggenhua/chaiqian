extends SceneTree
## godot --headless --path godot --fixed-fps 90 --script res://tests/rupture.gd
const Tower = preload("res://office/tower.gd")
const Rod = preload("res://office/reinforcement.gd")
var failures := 0
var checks := 0

func check(ok: bool,label: String) -> void:
	checks += 1
	if not ok:
		failures += 1
		push_error(label)

func _initialize() -> void:
	call_deferred("_test")

func _bar() -> void:
	var strand := Rod.Bridge.new()
	strand.gauge = 1.
	strand.strength = 1.
	check(strand.pull(.9)==0. and strand.pull(1.1)>0.,"Strand must be tension-only")
	check(strand.pull(1.6)>0. and strand.set_length>0. and strand.work>0.,"No plastic extension")
	var spent := strand.work
	check(strand.pull(1.28)==0. and strand.work==spent,"Slack strand returned plastic work")
	check(strand.pull(4.)==0. and strand.failed and strand.pull(1.6)==0.,"Rupture was reversible")

func _pair(t: Tower,u: Tower.Unit,v: Tower.Unit) -> void:
	var p := t.floors[113]
	var q := t.floors[114]
	var a: Tower.FloorFrame.Support = t._standing[u]
	var b: Tower.FloorFrame.Support = t._standing[v]
	t.rods.attach(u,v,p,q,p.pos,q.pos,Vector3.BACK,1.)
	v.draw.position.x = .2
	t.rods.step(t,{})
	check(t.rods.loaded==1 and a.force.x>0. and a.force.is_equal_approx(-b.force),"Unbalanced anchorage forces")
	check(a.moment.length()>0. and a.moment.is_equal_approx(-b.moment),"Missing or unbalanced eccentric moment")
	v.draw.position.x = 4.
	t.rods.step(t,{})
	check(t.rods.ruptured==1 and t.rods.loaded==0,"Overextended joint still carries load")
	v.retired = true
	t.rods.step(t,{})
	check(t.rods.links.is_empty(),"Retired bay retained broken links")
	v.retired = false
	v.draw.position = Vector3.ZERO

func _eccentric_bundle(t: Tower,u: Tower.Unit,v: Tower.Unit) -> void:
	var p := t.floors[113]
	var q := t.floors[114]
	var original := v.draw.transform
	var prior := t.rods.links.size()
	t.rods.attach_bundle(u,v,p,q,p.pos,q.pos,Vector3.BACK,1.)
	check(t.rods.links.size()==prior+3,"Three physical anchorage pairs required")
	if t.rods.links.size()!=prior+3: return
	var l := t.rods.links[prior]
	var m := t.rods.links[prior+1]
	var r := t.rods.links[prior+2]
	check(is_equal_approx(l.share+m.share+r.share,1.),"Rebar bundle tripled its section")
	var rotation := Basis(Vector3.UP,.34)
	v.draw.transform = Transform3D(rotation,q.pos-rotation*q.pos+Vector3.RIGHT*.1)
	t.rods.step(t,{})
	print("TORSION ",l.load," ",m.load," ",r.load," anchors ",l.failed," ",r.failed," d ",m.pb-m.pa," ",q.pos-p.pos)
	check(l.load==0. and m.load>0. and r.load>m.load,"Rotation did not shift tension to outside fibre")
	v.draw.transform = original
	v.retired = true
	t.rods.step(t,{})
	v.retired = false

func _pane(u: Tower.Unit) -> Tower.Part:
	for p in u.parts:
		if p.material==Tower.Surface.GLASS and p.size.z<.15 and p.size.x>1. and p.glass_share<1.: return p
	return null

func _skin(t: Tower,u: Tower.Unit,p: Tower.Part) -> void:
	var grain := fposmod(p.code.g,1.)
	t._stress_skin(p,u,p.pos,.45,false)
	check(p.alive and int(p.code.g)==2 and t.skin_started==1,"Missing initial cladding damage")
	t._step_cladding(1.)
	check(p.alive and int(p.code.g)==3 and t.skin_cracked==1,"Weak pulse should leave a cracked pane")
	t._stress_skin(p,u,p.pos,.8,false)
	t._step_cladding(1.)
	check(p.alive and int(p.code.g)==4 and is_equal_approx(fposmod(p.code.g,1.),grain),"Lost pane or material variation")
	t._stress_skin(p,u,p.pos,1.,true)
	t._step_cladding(1.)
	t._step_cladding(1.)
	check(not p.alive and t.skin_lost==1 and t.broken_glass==1 and t._skin_fronts.is_empty(),"Pane was lost or charged twice")

func _fronts(t: Tower,u: Tower.Unit,v: Tower.Unit,pane: Tower.Part) -> void:
	var left: Array[Tower.Unit] = t.fixed.units.duplicate()
	left.erase(u)
	t._refresh_tiles(left)
	t._standing.erase(u)
	var deck := Tower.Cluster.new()
	deck.units.append(u)
	deck.measure()
	t.clusters.append(deck)
	var speed := Vector3.DOWN*2.
	t._mount(deck,Transform3D.IDENTITY,speed,Vector3.ZERO)
	var slab := t.floors[113]
	var q := t.floors[114]
	var lip := Vector3(3.1,0.,1.5)
	t.rods.attach(u,v,slab,q,slab.pos+lip,q.pos,Vector3.BACK,1.)
	t.rods.step(t,{u:deck})
	check(t.rods.links.size()==1,"Uncut lip failed to anchor")
	var original := t.rods.links[0]
	var edge := pane.size*Vector3(.46,.44,0.)
	for stage in range(1,4):
		var mass := deck.mass
		var before := slab.fraction
		var glass := pane.fraction
		t.front.request(slab,lip,-lip,stage)
		t.front.request(pane,-edge,edge,stage)
		var deadline := Time.get_ticks_msec()+1500
		while t.front.running() and Time.get_ticks_msec()<deadline:
			t.front.run(t)
			if t.front.running(): OS.delay_msec(1)
		check(not t.front.running(),"Fracture worker stalled")
		if t.front.running(): return
		check(pane.alive and pane.vox and pane.fraction<glass and pane.patch!=null,"Missing glass cut %d"%stage)
		check(slab.alive and slab.vox and slab.fraction<before and slab.patch!=null,"Missing slab cut %d"%stage)
		check(deck.mass<mass and is_equal_approx(deck.body.mass,deck.mass),"Unchanged Jolt mass %d"%stage)
		check(deck.body.linear_velocity.is_equal_approx(speed),"Rebuild lost deck velocity %d"%stage)
		check(slab.shapes.size()>1 and deck.shape_parts.count(slab)==slab.shapes.size()
				and PhysicsServer3D.body_get_shape_count(deck.body.get_rid())==deck.shape_parts.size(),"Stale collision map %d"%stage)
		t.rods.step(t,{u:deck})
		check(original.failed and original not in t.rods.links and t.rods.lost_anchor==1,"Link survived a cut through its anchor")
		for bridge in t.rods.links:
			check(bridge.right.branch and bridge.a==bridge.b and bridge.left==slab,"Unrelated bridge created")
	check(t.front.glass_cuts==3 and t.front.progressed==2 and t.front.through==2,"Incomplete propagation")

func _rim(t: Tower) -> void:
	var tie := Tower.Tie.new()
	tie.id = 116
	tie.across = 120
	tie.local = (t.floors[116].pos+t.floors[120].pos)*.5
	tie.strip = Tower.FloorFrame.Strip.new()
	tie.strip.direction = Vector3.FORWARD
	t._rim_damage(tie,1)
	var panes: Array[Tower.Part] = []
	var spared := 0
	for id in [116,120]:
		var strip: Tower.Strip = t.unit_of[id].strips[id]
		for part in strip.parts:
			if part.material!=Tower.Surface.GLASS or not part.alive: continue
			if absf(part.pos.z)-.5*part.size.z>.14:
				check(not t.front.paths.has(part),"Through crack jumped an intact mullion")
				spared += 1
				continue
			check(t._skin_fronts.has(part) and t.front.paths.has(part),"Unstressed glass across joint")
			panes.append(part)
	check(spared==6,"Unexpected number of panes away from seam")
	check(panes.size()==2,"Expected one pane on each side of the seam")
	t._rim_damage(tie,2)
	t._rim_damage(tie,1)
	t._step_cladding(1.)
	for pane in panes:
		check(pane.alive and t.front.paths[pane].target==2 and int(pane.code.g)>=3,
			"Early whole-pane loss or retreat of a loaded crack")

func _window_kit(t: Tower) -> void:
	var strip: Tower.Strip = t.unit_of[145].strips[145]
	var panes: Array[Tower.Part] = []
	var mass := 0.
	var price := 0.
	var coverage := 0.
	for part in strip.parts:
		if part.material!=Tower.Surface.GLASS: continue
		panes.append(part)
		mass += part.mass
		price += part.value
		coverage += part.glass_share
	check(panes.size()==4 and is_equal_approx(mass,.18) and is_equal_approx(price,2.) and is_equal_approx(coverage,1.),"Mullions changed glazing volume or cost")
	if panes.size()!=4: return
	for i in 3:
		check(is_equal_approx(panes[i].bounds.end.x,panes[i+1].bounds.position.x),"Gap in glass")
	var glass := panes[1]
	var racking := Tower.WallAnchor.pane_strain(glass.size,Vector3.RIGHT*.24)
	var rotation := Tower.WallAnchor.pane_strain(glass.size,Vector3.BACK*.24)
	check(racking>3.*rotation,"Out-of-plane displacement shattered the side window")
	t._stress_skin(glass,t.unit_of[145],glass.pos,1.,true)
	t._step_cladding(1.)
	check(not glass.alive and panes[0].alive and panes[2].alive and panes[3].alive,"Local break removed neighbouring panes")
	var post := t.columns[145]
	var u := t.unit_of[145]
	t._fit_members(u,Transform3D(Basis.IDENTITY,Vector3.RIGHT*.25))
	var where := panes[0].deformed_point(panes[0].pos)
	t._release_rails(u)
	t._fit_members(u,Transform3D(Basis.IDENTITY,Vector3.LEFT*.45))
	check(strip.wall.released and strip.wall.held and post.alive,"Top fastener lost with bottom rail")
	check(where.distance_to(panes[0].pos)>.04 and where.is_equal_approx(panes[0].deformed_point(panes[0].pos)),"Wall jumped back on pin release")

func _test() -> void:
	_bar()
	var t := Tower.new()
	root.add_child(t)
	t.set_physics_process(false)
	var u := t.unit_of[112]
	var v := t.unit_of[114]
	_pair(t,u,v)
	_eccentric_bundle(t,u,v)
	var skin := _pane(v)
	var pane := _pane(u)
	check(skin!=null and pane!=null,"Missing office glazing")
	if skin and pane:
		_skin(t,v,skin)
		_fronts(t,u,v,pane)
	_rim(t)
	if t.kernel: _window_kit(t)
	t.queue_free()
	await physics_frame
	print("RUPTURE checks=",checks," failures=",failures)
	quit(int(failures!=0))
