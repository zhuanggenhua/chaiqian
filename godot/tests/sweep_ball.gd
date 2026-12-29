extends SceneTree
## godot --headless --path godot --script res://tests/sweep_ball.gd
## Compare analytical contacts with the live office, including pending cuts.

const Tower = preload("res://office/tower.gd")
const EPS := 0.0001
const R := 0.12
const FROM := Vector3(2.36, 5.32, -14.)
const TRAVEL := Vector3(0, 0, 5.)
var checks := 0
var failures := 0

func _initialize() -> void:
	call_deferred("_run")

func _check(ok: bool, label: String) -> void:
	checks += 1
	if not ok:
		failures += 1
		push_error(label)

func _contact(hit: Dictionary, t: float, at: Vector3, normal: Vector3, label: String) -> void:
	_check(not hit.is_empty(), label + " missed")
	if hit.is_empty(): return
	_check(absf(hit.fraction - t) < EPS, label + " time")
	_check(at.distance_to(hit.at) < EPS, label + " point")
	_check(normal.distance_to(hit.normal) < EPS, label + " normal")

func _analytical() -> void:
	var panel := AABB(Vector3(-1, -1, 0), Vector3(2, 2, .06))
	var start := Vector3(0, 0, -4)
	var motion := Vector3(0, 0, 10)
	_contact(Tower._sweep_box(start, motion, .5, panel), .35, Vector3.ZERO, Vector3.FORWARD, "thin face")
	_contact(Tower._sweep_box(start + motion, -motion, .5, panel), .544,
			Vector3(0, 0, .06), Vector3.BACK, "back face")
	_check(Tower._sweep_box(start, motion, .5, panel, .34).is_empty(), "respect a nearer hit")
	# Centre misses the face. A 3:4:5 triangle determines the first edge contact.
	_contact(Tower._sweep_box(start + Vector3(1.3, 0, 0), motion, .5, panel),
			.36, Vector3.RIGHT, Vector3(.6, 0, -.8), "rounded edge")
	_check(Tower._sweep_box(start + Vector3(1.4, 1.4, 0), motion, .5, panel).is_empty(),
			"rounded corner must reject a cubically inflated AABB false hit")
	_check(Tower._sweep_box(Vector3(0, 0, -.49), -motion, .5, panel).is_empty(),
			"separating overlap must not bounce twice")

func _wait_for_cut(office: Tower) -> bool:
	# --fixed-fps can advance thousands of simulated ticks during one worker job.
	var deadline := Time.get_ticks_msec() + 5000
	while Time.get_ticks_msec() < deadline:
		await physics_frame
		if office._task < 0: return true
	_check(false, "cut worker timeout")
	return false

func _windows(office: Tower, radius: float, shatter: bool) -> void:
	# The office asset now has four independent lights per frame. Verify
	# the adjacent light remains hittable even after this one is lost.
	var adjacent := FROM + Vector3.RIGHT * 1.58
	var neighbor := office.sweep_ball(adjacent, TRAVEL, R)
	_check(not neighbor.is_empty() and neighbor.part.kind == 2, "adjacent pane")
	if neighbor.is_empty(): return
	var first := office.sweep_ball(FROM, TRAVEL, R)
	_check(not first.is_empty() and first.part.kind == 2, "hit real curtain wall glass")
	if first.is_empty(): return
	_check(first.part != neighbor.part, "mullion separates independent surfaces")
	var at: Vector3 = first.at
	_check(at.distance_to(first.center + Vector3.BACK * R) < EPS, "offset to ball centre")
	_check(office.sweep_ball(FROM, Vector3.ZERO, R).is_empty(), "stationary probe")
	office.set_frame(true)
	var seen := office.sweep_ball(FROM, TRAVEL, R)
	_check(not seen.is_empty() and seen.part == first.part, "inspection mode must not change ball collisions")
	office.set_frame(false)
	# Re-cut the same pane. The second worker edits a pre-existing volume.
	# Sweeps must see the last published spans until the main thread commits.
	for offset: float in [0., .88]:
		var start := FROM + Vector3.UP * offset
		var hit := office.sweep_ball(start, TRAVEL, R)
		_check(not hit.is_empty() and hit.part == first.part, "intact area of pane")
		if hit.is_empty(): return
		var started := office.detonate(hit.at, hit.normal, radius)
		_check(started and office._task >= 0, "queued cut")
		if not started: return
		var pending := office.sweep_ball(start, TRAVEL, R)
		var pick_pending := office.ray(start,Vector3.BACK)
		_check(pick_pending.get("part")==first.part,"player can aim during a cut")
		_check(not pending.is_empty() and pending.part == first.part and
				at.distance_to(pending.at - Vector3.UP * offset) < EPS, "pending cut uses previous surface")
		if offset > 0.:
			_check(office.ray(FROM,Vector3.BACK).get("part")!=first.part,"picker sees the prior opening")
			_check(office.sweep_ball(FROM, TRAVEL, R).is_empty(), "published hole stays open during next cut")
		if not await _wait_for_cut(office): return
		_check(office.sweep_ball(start, TRAVEL, R).is_empty(), "small ball passes through committed hole")
		var other := office.sweep_ball(adjacent, TRAVEL, R)
		_check(other.get("part")==neighbor.part and neighbor.part.fraction==1., "adjacent pane intact")
		if shatter and offset > 0.:
			_check(not first.part.alive and first.part.fraction==0., "failed glass below residual threshold")
			_check(office.ray(FROM,Vector3.BACK).get("part")!=first.part, "no stale pane after shatter")
		else:
			_check(first.part.alive and first.part.fraction < 1., "partial edit retains surrounding glass")
		_check(not office.sweep_ball(FROM, TRAVEL, .95).is_empty(), "large ball cannot fit through hole")
	# Probe thin surviving pieces excluded by the compact proxy budget.
	# Independent voxel DDA discards samples hidden behind window trim.
	var pane: Tower.Part = first.part
	if not pane.alive or not pane.vox: return
	var proxies := pane.vox.boxes()
	var samples := 0
	for span in pane.spans:
		if span in proxies: continue
		# A merged span centre can lie exactly on the neighbouring cell's
		# edge, where a point ray and a finite sphere legitimately disagree.
		var start := pane.pos + span.position + pane.vox._h * .5
		start.z = FROM.z
		var ray := office.ray(start, Vector3.BACK)
		if ray.is_empty() or ray.part != pane: continue
		var pick := office.sweep_ball(start, TRAVEL, .005)
		_check(not pick.is_empty() and pick.part == pane and
				ray.at.distance_to(pick.at) < EPS, "small surviving span agrees with voxel DDA")
		samples += 1
	_check(samples > 0, "expected exposed fragments outside compact proxy set")
	print("WINDOW spans=", pane.spans.size(), " extra probes=", samples, " fraction=", pane.fraction)

func _moving(office: Tower) -> void:
	# Dislodge the upper block through normal gameplay and query an intact
	# higher window in its current frame. No specific collapse trajectory required.
	var start := Vector3(-2.36, 34.12, -14.)
	var intact := office.sweep_ball(start, TRAVEL, R)
	_check(not intact.is_empty(), "upper pane")
	if intact.is_empty(): return
	for x: float in [-2., -9.2]:
		var hit := office.ray(Vector3(x, 5.24, -28), Vector3.BACK)
		if hit.is_empty() or not office.detonate(hit.at, hit.normal, 4.6):
			_check(false, "release fixture hit")
			return
		if not await _wait_for_cut(office): return
	var unit := office.unit_of[intact.part.cell]
	if office.material_network and office._island_mode:
		_check(office._standing.has(unit),"Local loss instantly released a connected upper window")
		# Follow the actual handoff, regardless of the duration of the
		# suspended phase. Allow one integration step after publication.
		for i in 810:
			await physics_frame
			if not office._standing.has(unit):
				print("HANDOFF tick=",i)
				break
		await physics_frame
	else:
		for i in 18: await physics_frame
	print("PANE owner=",unit.quadrant," retained=",office._standing.has(unit)," releases=",office.releases," address=",intact.part.cell," alive=",intact.part.alive," lost=",office.crushed_units)
	var installed := preload("res://office/site_plan.gd").new()
	installed.tower = office
	var anchor := {"id":intact.part.id,"local":intact.rest_local,"n":intact.normal}
	for cluster in office.clusters:
		if cluster == office.fixed or not cluster.units.has(unit): continue
		var deck := cluster.deck(unit)
		var pose := deck.pose
		var body := deck.body as RigidBody3D
		# Approach the same material point along its current normal. A deck
		# transform alone no longer follows the middle of a bending span.
		var material: Vector3 = intact.rest_local
		var point: Vector3 = pose * intact.part.deformed_point(material)
		var normal: Vector3 = pose.basis * (intact.part.surface_basis(material) * intact.normal)
		var path := -normal * TRAVEL.length()
		var origin := point + normal * R - path * float(intact.fraction)
		var swept := office.sweep_ball(origin, path, R)
		var attached := installed._location(anchor)
		_check(attached and attached.at.distance_to(point)<EPS and attached.n.distance_to(normal)<EPS,
				"Mounted charge must follow its moving member")
		_contact(swept, intact.fraction, point, normal, "moving pane")
		if swept.is_empty(): return
		_check(swept.part == intact.part and material.distance_to(swept.rest_local) < EPS, "retain local address")
		var spin := body.angular_velocity.cross(point - body.position)
		_check(spin.length() > EPS, "rotating fixture")
		var expected := body.linear_velocity + spin
		# The moving pane can now also be on an interior fold. Check
		# the point velocity of its rotating slab relative to the deck.
		if office._folds.has(intact.part.cell):
			var fold: Tower.LocalFold = office._folds[intact.part.cell]
			var speed := (fold.axis*fold.omega).cross(fold.slab.frame*material-fold.pin)
			if intact.part.plate.active:
				speed = intact.part.plate.tangent(intact.part.frame*material)*speed
			expected += pose.basis*speed
		_check(expected.distance_to(swept.velocity) < EPS, "velocity at contact")
		print("MOVING local=", swept.local, " world=", swept.at, " velocity=", swept.velocity)
		return
	_check(false, "upper pane never released")

func _run() -> void:
	_analytical()
	# The lower storey must be able to land and return a reaction
	# before the upper facade loses its remaining suspension.
	var ground := StaticBody3D.new()
	var pad := CollisionShape3D.new()
	var slab := BoxShape3D.new()
	slab.size = Vector3(440.,1.,440.)
	pad.shape = slab
	pad.position.y = -.5
	ground.add_child(pad)
	root.add_child(ground)
	var office := Tower.new()
	root.add_child(office)
	await physics_frame
	# Keep the original impact sequence. At 1.58 m width its second
	# cut leaves less than 57% material. A separate, smaller pair
	# exercises the surviving voxel spans on a fresh copy.
	await _windows(office,.56,true)
	office.queue_free()
	await physics_frame
	office = Tower.new()
	root.add_child(office)
	await physics_frame
	await _windows(office,.40,false)
	await _moving(office)
	office.queue_free()
	await physics_frame
	print("SWEEP checks=", checks, " failures=", failures)
	quit(int(failures != 0))
