extends SceneTree
## Structural integration test, not a frame-rate measurement.
const Tower = preload("res://office/tower.gd")
var failures := 0
var loose_completed := 0

func _completed() -> void:
	loose_completed += 1

func _initialize() -> void:
	call_deferred("_test")

func check(ok: bool,what: String) -> void:
	if not ok:
		failures += 1
		push_error(what)

func fire(t: Tower,point: Vector3,radius: float) -> void:
	while t._task>=0: await physics_frame
	if not t.detonate(point,Vector3.FORWARD,radius):
		check(false,"Expected a hit at "+str(point))
		return
	await t.completed

func _rooted_contact(t: Tower,ground: StaticBody3D,id: int,slot: int,n: Vector3,j: Vector3) -> bool:
	if n.y<=.55 or j.y<=0. or slot<0: return false
	if id==ground.get_instance_id(): return slot==0
	var seat := t._tile_support(id,slot)
	return seat!=null and seat.unit in t.fixed.units and t.fixed.shape_parts[t._tile_start[id]+slot].alive

# A fracture can produce a single body reporting only the first six Jolt
# contacts. Inspect a saturated manifold only after all motion checks.
func _verify_support(t: Tower,ground: StaticBody3D,b: Tower.Body) -> bool:
	var rid := b.get_rid()
	var limit := b.max_contacts_reported
	var reported := PhysicsServer3D.body_get_direct_state(rid).get_contact_count()
	print("REST_PROBE id=",b.get_instance_id()," contacts=",reported," limit=",limit," sleeping=",b.sleeping)
	if reported and "--trace-rest" in OS.get_cmdline_user_args():
		var direct := PhysicsServer3D.body_get_direct_state(rid)
		print("TRACE b=",b," v=",b.linear_velocity," w=",b.angular_velocity," mass=",b.mass," bearing=",b.bearing)
		for i in direct.get_contact_count():
			print("BEARING_SAMPLE shape=",direct.get_contact_collider_shape(i)," n=",direct.get_contact_local_normal(i)," p=",direct.get_contact_impulse(i)," target=",direct.get_contact_collider_object(i))
	if limit<=0 or reported!=limit: return false
	b.max_contacts_reported = 128
	var proven := 0
	for step in 3:
		await physics_frame
		if not is_instance_valid(b): return false
		var state := PhysicsServer3D.body_get_direct_state(rid)
		print("REST_SAMPLE count=",state.get_contact_count()," speed=",b.linear_velocity.length()," spin=",b.angular_velocity.length())
		if state.get_contact_count()<=limit or b.linear_velocity.length()>=.15 or b.angular_velocity.length()>=.04: break
		for i in state.get_contact_count():
			var id := state.get_contact_collider_id(i)
			var slot := state.get_contact_collider_shape(i)
			var n := state.get_contact_local_normal(i)
			var impulse := state.get_contact_impulse(i)
			if _rooted_contact(t,ground,id,slot,n,impulse):
				print("REST_MANIFOLD limit=",limit," actual=",state.get_contact_count()," shape=",slot," normal=",n," impulse=",impulse)
				proven += 1
				break
		if proven<=step:
			for i in state.get_contact_count():
				var id := state.get_contact_collider_id(i)
				print("REST_REJECT collider=",id," tile=",t._tile_start.has(id)," shape=",state.get_contact_collider_shape(i)," normal=",state.get_contact_local_normal(i)," impulse=",state.get_contact_impulse(i))
			break
	b.max_contacts_reported = limit
	return proven==3

func _test() -> void:
	var world := StaticBody3D.new()
	var shape := CollisionShape3D.new()
	shape.shape = BoxShape3D.new()
	shape.shape.size = Vector3(440.,1.,440.)
	shape.position.y = -.5
	world.add_child(shape)
	root.add_child(world)
	var office := Tower.new()
	root.add_child(office)
	await physics_frame
	var floor_id := world.get_instance_id()
	check(_rooted_contact(office,world,floor_id,0,Vector3.UP,Vector3.UP),"Ground contact not recognised")
	check(not _rooted_contact(office,world,floor_id,0,Vector3.RIGHT,Vector3.UP),"Side contact cannot support a remnant")
	check(not _rooted_contact(office,world,floor_id,0,Vector3.UP,Vector3.ZERO),"Unloaded contact counted as bearing")
	check(not _rooted_contact(office,world,floor_id,1,Vector3.UP,Vector3.UP),"Invalid ground shape counted as bearing")
	check(office.reserve>0. and office.fixed.collision_count==488,"Undamaged office must be stable")
	var start := Vector3(2.,5.24,-28)
	var near_hit := office.ray(start,Vector3.BACK)
	await fire(office,near_hit.at,1.48)
	var through := office.ray(start,Vector3.BACK)
	check(office.releases==0 and office.removed>0,"Window damage must not collapse a tower")
	check(through.is_empty() or through.at.z>near_hit.at.z+.4,"Picking must pass through the new opening")
	var a := office.removed
	await fire(office,near_hit.at,1.48)
	check(office.removed==a,"Repeated identical carve must not consume new material")
	print("APERTURE removed=",a," stable=",office.reserve," through=",through.get("at"))
	# Sample one load path before, during and after a cut through a column.
	var p := office.columns[16]
	var initial := office.link_area(16)
	await fire(office,p.pos+Vector3(.34,0,0),.29)
	var partial := office.link_area(16)
	await fire(office,p.pos,.73)
	var broken := office.link_area(16)
	print("COLUMN ",[initial,partial,broken]," remaining volume=",p.fraction)
	check(initial>partial and partial>broken and is_zero_approx(broken) and p.fraction>0.,"Severing must be distinct from deleting")
	check(office.releases==0,"One missing column should redistribute its load")
	var foot := office.columns[30]
	var seat := office.floors[14]
	# Isolate the bearing seat. A blast spanning the whole footprint would
	# also clip the bottom of the column and could pass for the wrong reason.
	check(is_equal_approx(office.link_area(30),1.),"Intact control seat")
	seat.vox = Tower.Volume.new(seat.size,.12)
	seat.vox.carve(Vector3(1.4,0.,1.3),.85)
	seat.fraction = seat.vox.fraction
	var away := office.link_area(30)
	seat.vox.carve(Vector3.ZERO,.85)
	seat.fraction = seat.vox.fraction
	check(away>.8 and foot.section==1. and office.link_area(30)==0.,"Removed seat alone must interrupt its load path")
	print("SEAT remote=",away," removed=",office.link_area(30)," column=",foot.section)
	# A pile-only hit still promises an asynchronous completion. The
	# caller must be able to connect immediately after detonate returns.
	var rubble := Vector3(50.,3.,50.)
	office.pile.deposit(Transform3D(Basis.IDENTITY,rubble),Vector3(6.48,.34,5.23),0,Vector3.ZERO,Vector3.ZERO,5.,1)
	for tick in 3: await physics_frame
	rubble = office.pile.pieces.back().position
	check(office.detonate(rubble,Vector3.UP,2.) and office._task<0,"expected rubble-only contact")
	office.completed.connect(_completed)
	await physics_frame
	await physics_frame
	check(loose_completed==1,"lost pile-only completion")
	office.queue_free()
	await physics_frame
	for side: float in [-1.,1.]:
		var t := Tower.new()
		root.add_child(t)
		await physics_frame
		var before := t.reserve
		for x: float in [2.,9.2]:
			var hit := t.ray(Vector3(x*side,5.24,-28),Vector3.BACK)
			check(not hit.is_empty(),"Missing facade hit")
			await fire(t,hit.at,4.6)
			if x==2.:
				check(t.releases==0 and t.reserve>0. and t.reserve<before,"First charge should reduce reserve without release")
		check(t.releases==1 and t.critical_margin<0.,"The second charge should exceed the remaining capacity")
		if t.material_network and t._island_mode:
			var hanging := 0
			var retained := 0
			var rooted := 0
			for u in t.fixed.units:
				if u.quadrant==int(t.history.back().bay):
					retained+=1
					var suspended_seat: Tower.FloorFrame.Support=t._standing[u]
					if u.level>int(t.history.back().level) and suspended_seat.axial_load<0.: hanging+=1
					if u.level<int(t.history.back().level) and suspended_seat.axial_load>=0.: rooted+=1
			print("FIRST_RELEASE side=",side," moving=",t.handoff_units," retained=",retained," hanging=",hanging)
			check(t.splits==0 and t.handoff_units==1 and retained==15
					and hanging==13 and rooted==2 and retained==hanging+rooted,"Transfer reached connected upper storeys or lost suspended mass")
		else:
			check(t.initial_span>4 and t.splits==0,"No pre-slicing the stack on release")
		check(t.last_direction.x*side>0.,"Mirrored damage must change the lean")
		for i in 810: await physics_frame
		print("AT_9S fractured=",t.crushed_units," moving=",t.falling())
		# Require a sustained rest interval; the first turning point of
		# a swinging remnant is not a settled pile.
		var quiet := 0
		var supported := {}
		for i in 1350:
			var settled := not t.falling() and not t.impacts_pending()
			for g in t.clusters:
				if g==t.fixed: continue
				for d in g.physical():
					var body := d.body as Tower.Body
					if body.bearing: supported[body.get_instance_id()] = Engine.get_physics_frames()
					if body.linear_velocity.length()>.15 or body.angular_velocity.length()>.04:
						settled = false
			quiet = quiet+1 if settled else 0
			if quiet>=45: break
			await physics_frame
		print("AFTER_CONTACT fractured=",t.crushed_units," secondary=",t.pile.secondary_count," stroke=",t.peak_shortening," pressure=",t.compression_work," tear=",t.strand_work," yield=",t.peak_set," feedback=",t.load_updates)
		var top := 0.
		for g in t.clusters:
			check(g.pose.is_finite(),"Invalid rigid body pose")
			for u in g.units: top = maxf(top,(u.draw.transform*u.center).y)
		if t.fixed and t.fixed.units.size()!=t.units.size()-t.initial_span:
			for event in t.history:
				if event.event=="bay_release": print("EXTRA ",event)
		check(top>51. and t.fixed and t.fixed.units.size()>=3*t.units.size()/4,"Intact neighbours must stay at original height")
		check(t.splits>0 and t.crushes>0 and t.secondary_cuts>0,"Expected actual descent, contact and further damage")
		# The old 14/16 quota forced even a resting connected remnant to
		# shatter. Account for every floor, and check the support of survivors.
		var accounted := t.crushed_units
		for g in t.clusters:
			if g==t.fixed: continue
			accounted += g.units.size()
			var in_contact := false
			for d in g.physical():
				var b := d.body as Tower.Body
				var last := int(supported.get(b.get_instance_id(),-100))
				if b.bearing or Engine.get_physics_frames()-last<=45 or not t._neighbors_of(d).is_empty(): in_contact = true
				check(b.linear_velocity.length()<1.5 and b.angular_velocity.length()<.25,"Moving remnant")
			for bearing: Tower.Foot in t._feet.values():
				if bearing.unit in g.units and bearing.law.shortening>bearing.law.permanent: in_contact = true
			if not in_contact and g.physical().size()==1:
				in_contact = await _verify_support(t,world,g.physical()[0].body)
			print("REST count=",g.units.size()," supported=",in_contact)
			check(in_contact,"Unsupported remnant")
		var detached: int = t.units.size()-(t.fixed.units.size() if t.fixed else 0)
		if t.material_network and t._island_mode:
			# The measured gap leaves two rooted storeys below the break.
			# A carrier can split or own parts of another original group.
			# Verify all original material, independent of such regrouping.
			var masks := t._removed_cells.duplicate()
			var retired := 0
			for key: int in t._original_masks:
				if masks.get(key,0)==t._original_masks[key]: retired+=1
			check(retired==t.crushed_units,"Retired group accounting drifted")
			for group in t.clusters:
				for u in group.units:
					for id in u.ids:
						var key := id & ~5
						var bit := 1<<((id&1)+((id>>1)&2))
						check(t.unit_of[id]==u and not (int(masks.get(key,0)) & bit),"Cell duplicated after release")
						masks[key] = int(masks.get(key,0)) | bit
			check(masks==t._original_masks,"Missing or extra material after release")
			check(detached==14 and t.releases==2,"Two rooted storeys and three intact wings must remain")
		else:
			check(detached>=16 and accounted==detached,"Lost or duplicated floors after release")
			if detached>16: check(t.releases>1 and t.debris_fixed_cuts>0,"Additional loss without a strike on the fixed structure")
		check(t.crushed_units>0 and t.pile.secondary_count>0,"No post-impact breakup")
		check(t.cracked_ties>0 and t.strand_work>0. and t.load_updates>0,"No connection work or reaction feedback")
		check(t.peak_shortening>0. and t.compression_work>0.,"Missing compression")
		# A mostly axial drop need not leave a permanent bend. Once the
		# observed fold would yield even a full section, plasticity is required.
		var full := Tower.MaterialLink.Hinge.new()
		full.moment(Vector3.RIGHT*deg_to_rad(t.max_fold),1.,1.)
		if full.spent>0.: check(t.peak_set>0. and t.hinge_work>0.,"Missing plastic bending")
		check(t.pile.pieces.size()>t.crushed_units*4,"Missing rubble after impact")
		for piece in t.pile.pieces:
			check(piece.position.is_finite() and piece.position.y>=-.5,"Invalid debris position")
		for u in t.units:
			if u.retired: check(u.live==0 and not u.draw.visible,"A retired floor cannot be drawn or hit twice")
		print("BEFORE_SPLIT drop=",t.prebreak_drop," shear=",t.prebreak_shear," bend=",t.prebreak_bend," breaks=",t.flex_breaks)
		check(t.prebreak_drop>.001 and t.prebreak_shear>.001 and t.prebreak_bend>.01,"No inter-storey motion before fracture")
		print("PROG span=",t.initial_span," torn=",t.torn_ties," edge=",t.edge_cuts," diff=",t.peak_lag)
		check(t.max_fold>1. and t.torn_ties>0 and t.edge_cuts>0,"No fold or damage on the shared face")
		print("MIRROR ",side," before=",before," first=",t.history[0].margin," last=",t.critical_margin,
			" direction=",t.last_direction," top=",top," breaks=",t.splits," rehit=",t.secondary_cuts," fold=",t.max_fold)
		t.queue_free()
		await physics_frame
	# A simultaneous loss must not inject opposite radial velocities.
	# This fixture isolates the two-bank connection from blast impulses.
	var pair := Tower.new()
	root.add_child(pair)
	await physics_frame
	for u in pair.fixed.units:
		if u.level==0 and u.quadrant in [0,1]:
			for id in u.ids: pair.columns[id].section=0.
	pair._redistribute()
	var shared := 0
	for tie in pair._ties:
		if tie.neighbor not in pair.fixed.units: shared += 1
	check(pair.releases==2 and shared>0 and pair.splits==0,"Simultaneous releases must stay connected")
	for step in 5: await physics_frame
	var face_a: Transform3D = pair.unit_of[240].draw.transform
	var face_b: Transform3D = pair.unit_of[243].draw.transform
	var crest := Vector3(0,55,-8)
	var gap := (face_a*crest).distance_to(face_b*crest)
	print("PAIR links=",shared," initial_gap=",gap)
	check(gap<.1,"Neighbours flew apart without edge strain")
	pair.queue_free()
	await physics_frame
	# A weak corner initially borrows support from both adjacent bays.
	# Once those bays lose their lower seats, support must be recomputed
	# within this cut, without waiting for another hit.
	var site := Tower.new()
	site.village = true
	site.site_id = 6
	root.add_child(site)
	await physics_frame
	for u in site.fixed.units:
		if u.level==2 and u.quadrant==0:
			for id in u.ids: site.columns[id].section = .14
	site._redistribute()
	check(site.releases==0,"Intact adjacent bays share the load")
	var foot_id := -1
	for u in site.fixed.units:
		if u.level==1 and u.quadrant in [1,2]:
			for id in u.ids:
				site.hide_part(site.floors[id-16])
				foot_id = id
	site._redistribute()
	check(site.releases==3 and site.fixed.units.size()==7,"Detached neighbors no longer lend support")
	check(site.columns[foot_id].alive,"An intact post over a lost seat must fall with its bay")
	site.queue_free()
	await physics_frame
	print("STRUCTURE failures=",failures)
	quit(int(failures!=0))
