extends SceneTree
## GDExtension contact projection and damage footprint in a real Office.
const Tower = preload("res://office/tower.gd")
var failures := 0
var checks := 0

func check(ok: bool,msg: String) -> void:
	checks += 1
	if not ok:
		failures += 1
		push_error(msg)

func _initialize() -> void:
	call_deferred("_run")

func sample(t: Tower,arms: Array,speed: float,cap: float,split := false) -> Vector2:
	# Deck and bay each weigh 10 units. I_sender = I_receiver = 180.
	var inverse := Basis.IDENTITY.scaled(Vector3.ONE/180.)
	var rows := PackedVector3Array([Vector3(-36,.1,0),inverse.x,inverse.y,inverse.z])
	for i in arms.size():
		var a := Vector3(arms[i],0.,0.)
		rows.append(Vector3(i if split else 0,.1,speed))
		rows.append(a)
		rows.append(a)
		rows.append(Vector3.DOWN*cap)
	var result: PackedVector3Array = t.kernel.solve(rows)
	var total := Vector2.ZERO
	for i in arms.size():
		var j := result[4+4*i].x
		total += Vector2(j,arms[i]*j)
	return total

func _check_cover(t: Tower) -> void:
	# Compare with the original per-member response, including whether a
	# nearby level merely scars or actually starts a panel fracture.
	var total := 0
	for u in t.units:
		var point := u.center+Vector3(1.,.8,-.5)
		for direct in [false,true]:
			var rows := t._spall_candidates(u,point,7.5,direct)
			var next := 1
			for i in u.parts.size():
				var p := u.parts[i]
				var d := point.distance_to(point.clamp(p.bounds.position,p.bounds.end))
				var falloff := maxf(0.,1.-d/7.5)*(1. if direct else .72)
				var strength := 1.84 if p.material==Tower.Surface.GLASS else (.36 if p.material==Tower.Surface.STEEL else .64)
				var mark := p.role<2 or fposmod(float(p.id)*.61803398,.999)>strength*falloff
				if falloff<=0. or (mark and falloff<=.16): continue
				check(int(rows[next].x)==i and absf(rows[next].y-(0. if mark else falloff))<.00001,"Cover response mismatch")
				next += 1
			total += u.parts.size()
			check(next==int(rows[0].y)+1,"Cover candidate count")
	print("COVER members=",total)

func _run() -> void:
	var t := Tower.new()
	t._seat_reactions = true
	root.add_child(t)
	t.set_physics_process(false)
	t._bearing_use.resize(t.strands*16)
	_check_cover(t)
	var one := sample(t,[0.],10.,100.)
	var many := sample(t,[0.,0.,0.,0.],10.,100.)
	var wide := sample(t,[-3.,3.],10.,100.)
	var flip := sample(t,[3.,-3.],10.,100.)
	var split := sample(t,[0.,0.],10.,100.,true)
	check(is_equal_approx(one.x,50.),"Missing reduced mass")
	check(one.is_equal_approx(many),"Duplicate manifold spent closing work twice")
	check(absf(wide.x-50.)<.001 and absf(wide.y)<.001,"Symmetric pair imparted excess spin")
	check(wide.is_equal_approx(flip),"Point order matters")
	check(absf(split.x-200./3.)<.003,"Distinct seats did not share the sender")
	check(sample(t,[0.],-1.,100.)==Vector2.ZERO,"Separating hit")
	check(sample(t,[0.],10.,2.).x==2.,"Exceeded Jolt estimate")
	var cell := 16*4+5
	var u := t.unit_of[cell]
	var origin := t.columns[cell].pos
	t._impact_socket(u,origin,Vector3.RIGHT,500.,.9)
	check(t.storey_work==0. and t.incident_work==0.,"Grazing contact did structural work")
	t._impact_socket(u,origin,Vector3.RIGHT,500.,10.)
	var touched := 0
	for i in t.columns.size():
		if t._socket_loss[i]>0.:
			touched += 1
			check(i>>4==cell>>4 and absi(i%4-cell%4)+absi((i>>2)%4-(cell>>2)%4)<=1,"Horizontal impact leaked across a void")
	check(touched>0 and touched<5,"One hit stripped the diaphragm")
	check(t.storey_work>0. and t.storey_work<=t.incident_work and t.punch_work==0.,"Invalid shear work")
	t._socket_loss.fill(0.)
	t._impact_socket(u,origin,Vector3.DOWN,500.,10.)
	check(t._socket_loss[cell-16]>0. and t._socket_loss[cell-32]==0.,"Downward reaction skipped the bearing or tunneled through it")
	check(t.punch_work>0. and t.punch_work<=t.storey_work,"Inconsistent punching work")
	var spare: Tower.Cluster = t._prepared[u]
	var stock := spare.body
	u.live = 0
	var left := t.fixed.units.duplicate()
	left.erase(u)
	t._refresh_tiles(left)
	t.fixed.units = left
	var empty: Array[Tower.Unit] = [u]
	check(t._spans(empty).is_empty() and stock.is_queued_for_deletion(),"Unused structural body retained")
	check(not t._standing.has(u) and not t._prepared.has(u) and not t._tile_shapes.has(u),"Carved carrier retained by cache")
	var contact := Tower.StoreyLink.new()
	contact.area = 1.
	contact.seats[0] = Vector3(-4,1,0)
	contact.seats[1] = Vector3(4,1,0)
	var excess := contact.strike_at(240.,10.,Vector3(-4,0,0))
	check(contact.bruises.x==1. and contact.bruises.y<.1,"Corner contact broke opposite pier")
	check(is_equal_approx(excess+340.*contact.impact_loss,240.),"Contact work not conserved")
	contact.broken = true
	check(contact.strike_at(123.,10.,Vector3.ZERO)==123.,"Spent joint absorbed work")
	print("CONTACT_WORK single=",one," repeated=",many," pair=",wide," separate=",split,
		" horizontal_joints=",touched," checks=",checks," failures=",failures)
	t.queue_free()
	await physics_frame
	quit(int(failures>0))
