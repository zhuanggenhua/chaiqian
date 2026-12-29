extends SceneTree
## Godot 4.6.1 --headless --path godot --fixed-fps 90 --script res://tests/bed_live.gd
## Exercise the installed OfficeKernel and Pile with the geometry from
## bed_ratio. Only the initial poses are prescribed. No injected forces,
## mass corrections, manual wake-ups or velocity writes in the test.
const Pile = preload("res://office/pile.gd")
const Native = preload("res://office/native_frame.gd")
const HZ := 90
const SLOP := "physics/jolt_physics_3d/simulation/penetration_slop"
const CHIP := Vector3(.42,.18,.38)
const SLAB := Vector3(2.4,.32,2.4)
var failures := 0
var cases := 0
var label := ""
var sandbox: SubViewport
var use_native := Engine.has_singleton("OfficeJolt") and "--stock-bed" not in OS.get_cmdline_user_args()
var merge := use_native and "--no-native-merge" not in OS.get_cmdline_user_args() and "--unconditioned-bed" not in OS.get_cmdline_user_args()
var modified_total := 0

func _initialize() -> void:
	call_deferred("_run")

func _check(ok: bool,why: String) -> void:
	if ok: return
	failures += 1
	push_error("%s %s"%[label,why])

func _piece(pile: Pile,dims: Vector3,mass: float,pose: Transform3D) -> Pile.Piece:
	var p := pile._prepare_piece()
	pile._birth += 1
	p.spawn_order = pile._birth
	p.material = Pile.STONE
	p.split_speed = INF
	p.size = dims
	p.volume = dims.x*dims.y*dims.z
	p.reach = dims.length()*.51
	p.solid = BoxShape3D.new()
	p.solid.size = dims
	p.proxy = AABB(-dims*.5,dims)
	PhysicsServer3D.body_add_shape(p.get_rid(),p.solid.get_rid())
	p.mass = mass
	p.transform = pose
	pile._mark(p)
	pile._track(p,true)
	pile._pieces.append(p)
	pile._activate(p,Vector3.ZERO,Vector3.ZERO)
	return p

func _state(body: PhysicsBody3D) -> PhysicsDirectBodyState3D:
	return PhysicsServer3D.body_get_direct_state(body.get_rid())

func _server_mass(p: Pile.Piece) -> float:
	return PhysicsServer3D.body_get_param(p.get_rid(),PhysicsServer3D.BODY_PARAM_MASS)

func _contact(a: PhysicsDirectBodyState3D,b: PhysicsBody3D) -> bool:
	for i in a.get_contact_count():
		if a.get_contact_collider(i)==b.get_rid(): return true
	return false

func _extent(t: Basis,half: Vector3,n: Vector3) -> float:
	return absf(t.x.dot(n))*half.x+absf(t.y.dot(n))*half.y+absf(t.z.dot(n))*half.z

# Exact SAT for the three untapered OBBs at Jolt's sampled poses. This
# measures the box envelopes, not the internal rounded contact margins.
# The minimum translation distance uses radii minus centre separation,
# which also handles containment. An exterior corner is not penetration.
func _sat(a: Transform3D,sa: Vector3,b: Transform3D,sb: Vector3) -> float:
	var axes: Array[Vector3] = [a.basis.x,a.basis.y,a.basis.z,b.basis.x,b.basis.y,b.basis.z]
	for i in 3:
		for j in 3:
			var cross_axis := a.basis[i].cross(b.basis[j])
			if cross_axis.length_squared()>0.: axes.append(cross_axis)
	var offset := b.origin-a.origin
	var depth := INF
	for axis in axes:
		var n := axis.normalized()
		var overlap := _extent(a.basis,sa*.5,n)+_extent(b.basis,sb*.5,n)-absf(offset.dot(n))
		if overlap<=0.: return 0.
		depth = minf(depth,overlap)
	return depth

func _validate_sat() -> void:
	var t := Transform3D.IDENTITY
	var unit := Vector3.ONE
	_check(_sat(t,unit,t.translated(Vector3.RIGHT),unit)==0.,"touching faces")
	_check(is_equal_approx(_sat(t,unit,t.translated(Vector3.UP*.75),unit),.25),"known overlap")
	_check(is_equal_approx(_sat(t,unit*3.,t,unit),2.),"contained box")
	var rail := Vector3(4.,1.,.2)
	var turn := Transform3D(Basis(Vector3.UP,PI/4.),Vector3.ZERO)
	_check(_sat(turn,rail,turn.translated(turn.basis.z*.3),rail)==0.,"separate oblique rails")

func _restored(state: PhysicsDirectBodyState3D,mass: float,size := CHIP) -> bool:
	var dims := size*size
	var moments := Vector3(dims.y+dims.z,dims.x+dims.z,dims.x+dims.y)*(mass/12.)
	var ratio := moments*state.inverse_inertia
	return is_equal_approx(state.inverse_mass*mass,1.) and ratio.distance_to(Vector3.ONE)<.001

func _trial(mass: float,tilt: float,gap: float,action: String,baseline: bool) -> void:
	label = "case=%d mass=%s tilt=%s gap=%s action=%s baseline=%s"%[cases,mass,tilt,gap,action,baseline]
	cases += 1
	var start_errors := failures
	var site := Node3D.new()
	if sandbox: sandbox.add_child(site)
	else: root.add_child(site)
	var ground := StaticBody3D.new()
	var floor_box := BoxShape3D.new()
	floor_box.size = Vector3(30,1,30)
	PhysicsServer3D.body_add_shape(ground.get_rid(),floor_box.get_rid())
	ground.position.y = -.5
	site.add_child(ground)
	var pile := Pile.new()
	if baseline: pile.support_conditioning = false
	pile.kernel = Native.create()
	pile.prioritize_slabs = true
	site.add_child(pile)
	pile.prepare_stream()
	pile.deposited = 1
	var expected := pile.support_conditioning
	var turn := Basis.from_euler(Vector3(tilt,0.,tilt*.7))
	var half := pile._extent(turn,CHIP)
	var chip := _piece(pile,CHIP,mass,Transform3D(turn,Vector3.UP*half))
	var deck := _piece(pile,SLAB,6.,Transform3D(Basis.IDENTITY,Vector3.UP*(2.*half+.16+gap)))
	var actual := chip.mass
	var native: bool = pile._jolt!=null
	_check(native==(use_native and expected),"unexpected OfficeJolt selection")
	_check(pile._stream and pile._bed_registered==(expected and not native),"native stream registration")
	if native: pile.finish_native_step()
	var initial := pile.native_bed_stats()
	if native:
		_check(initial.get("enabled",false) and initial.get("tags",0)==2,"missing native tags")
		_check(initial.get("merge",false)==merge and (initial.get("merged",0)>0)==merge,"unexpected manifold flags")
	var low := 2.*half+gap
	var depth := Vector3.ZERO
	var deepest := Vector3.ZERO
	var side := 0.
	var peak := 0.
	var load := 0
	var touched := 0
	var floor_hit := 0
	var bearing_clearance := INF
	var upward := 0.
	var scaled := 0
	var active_mass := actual
	var airborne := 0
	var wrong_mass := 0
	var inertia_ok := false
	var sample_ticks := 36 if gap<1. else 64
	if gap>1.: sample_ticks = ceili(HZ*sqrt(2.*gap/9.81))+36
	if action=="hold": sample_ticks += HZ*2
	# Leave both callbacks and the entire stream decision loop running.
	# A quiet chip can park before the upper plate is removed.
	for tick in sample_ticks:
		await physics_frame
		# Pile's own _physics_process also calls this, as do other piles
		# sharing the world. The listener must advance exactly once.
		if native: pile.finish_native_step()
		var lower := _state(chip)
		var upper := _state(deck)
		if native:
			for p in [chip,deck]:
				var body: Pile.Piece = p
				var state := lower if body==chip else upper
				if body.solver_mass!=0. or not is_equal_approx(_server_mass(body),body.mass) or (not body.freeze and not _restored(state,body.mass,body.size)):
					wrong_mass += 1
		var contact := _contact(upper,chip) or _contact(lower,deck)
		if contact: touched += 1
		if contact and _contact(lower,ground): load += 1
		if _contact(upper,ground): floor_hit += 1
		if not touched and gap>=1.:
			airborne += 1
			# Parked supports are static (inverse mass is necessarily zero).
			# Check their stored mass separately from the falling body.
			var retained := _restored(lower,actual) or (chip.settled and chip.freeze and is_equal_approx(_server_mass(chip),actual))
			if not retained or not _restored(upper,deck.mass,SLAB):
				wrong_mass += 1
		var pose := upper.transform
		depth = Vector3(_sat(pose,deck.solid.size,lower.transform,chip.solid.size),
			_sat(lower.transform,chip.solid.size,ground.global_transform,floor_box.size),
			_sat(pose,deck.solid.size,ground.global_transform,floor_box.size))
		deepest = deepest.max(depth)
		low = minf(low,pose.origin.y-pile._extent(pose.basis,SLAB))
		var here := lower.transform.origin
		# Height of the actual bottom face at the support, not the
		# minimum height of a corner 1.7 m from the support.
		var normal := pose.basis.y
		if normal.y>.1:
			var underside := pose.origin-normal*(SLAB.y*.5)
			bearing_clearance = minf(bearing_clearance,(underside-here).dot(normal)/normal.y)
		else:
			bearing_clearance = -INF
		upward = maxf(upward,lower.linear_velocity.y)
		side = maxf(side,Vector2(here.x,here.z).length())
		peak = maxf(peak,lower.linear_velocity.length())
		if chip.mass!=actual or deck.mass!=6.: wrong_mass += 1
		if chip.solver_mass>0.:
			scaled += 1
			active_mass = maxf(active_mass,chip.solver_mass)
			inertia_ok = inertia_ok or _restored(lower,chip.solver_mass)
	var parked_at_load := chip.settled
	var stats := pile.native_bed_stats()
	var modified := int(stats.get("modified",0))-int(initial.get("modified",0))
	modified_total += modified
	if native:
		_check(stats.get("connected",false) and stats.get("enabled",false),"native listener lost")
		_check(int(stats.get("steps",0))-int(initial.get("steps",0))==sample_ticks,"wrong native step count")
		_check(scaled==0 and pile.conditioned_live==0,"whole-body scaling in native mode")
	if chip.settled:
		_check(chip.solver_mass==0. and is_equal_approx(_server_mass(chip),actual),"stale mass on automatic park")
	_check(wrong_mass==0 and is_equal_approx(actual,mass),"material or free-flight mass changed")
	_check(load>0 and touched>0 and (gap<1. or airborne>0),"contact setup")
	if expected:
		if mass<.1:
			if native: _check(modified>0,"native contact settings never modified")
			else: _check(scaled>0 and inertia_ok,"opposed contacts did not condition both mass and inertia")
		if gap<=1.: _check(floor_hit==0,"plate reached floor")
		# An eccentric landing can tip the free edge into the ground,
		# or into Jolt's speculative contact band. Inspect both pairs.
		_check(bearing_clearance>0. and deepest.z<=.005,"load crossed the support or penetrated the floor")
		_check(deepest.x<CHIP.y/6. and deepest.y<CHIP.y/6.,"excessive transient overlap")
		if action=="hold": _check(depth.x<.01 and depth.y<.01,"persistent interpenetration")
		_check(side<.5*minf(CHIP.x,CHIP.z),"chip escaped the loaded patch")
	if not expected: _check(scaled==0,"baseline was conditioned")
	var start := _state(chip).transform.origin
	var restore := -1
	var speed := 0.
	var drop := 0.
	if action=="hold":
		# The support remains in place. Collect the persistent overlap
		# separately from the early unloading and flight checks.
		restore = 0
	elif action=="retire" or action=="park":
		pile._pool.erase(chip)
		if action=="retire": pile._retire(chip)
		else: pile._park(chip)
		_check(chip.solver_mass==0. and is_equal_approx(_server_mass(chip),actual),"lifecycle retained solver mass")
		_check(pile.conditioned_live==0,"lifecycle counter leak")
		_check(chip.settled and chip.freeze if action=="park" else not chip.is_inside_tree(),"wrong lifecycle state")
		restore = 0
		await physics_frame
		await physics_frame
	else:
		if action=="loss":
			site.remove_child(ground)
		else:
			pile._pool.erase(deck)
			pile._retire(deck)
		for tick in 36:
			await physics_frame
			var state := _state(chip)
			speed = maxf(speed,state.linear_velocity.length())
			drop = start.y-state.transform.origin.y
			var parked_ok := chip.settled and chip.freeze and is_equal_approx(_server_mass(chip),actual)
			if restore<0 and chip.solver_mass==0. and (parked_ok or _restored(state,actual)):
				restore = tick+1
		if action=="loss":
			ground.free()
			_check(drop>0. and not chip.freeze,"did not fall after support loss")
		_check(restore>0 and restore<=2 and chip.solver_mass==0. and pile.conditioned_live==0 and is_equal_approx(_server_mass(chip),actual),"mass not restored on unloading")
	_check(is_finite(peak) and is_finite(speed),"nonfinite state")
	print("BED_LIVE ",label," conditioning=",expected," slop=",snappedf(ProjectSettings.get_setting(SLOP),.00001),
		" jolt=",native," merge=",stats.get("merge",false)," modified=",modified,
		" load=",load," contact=",touched," air=",airborne,
		" ticks=",sample_ticks," floor=",floor_hit," low=",snappedf(low,.0001)," side=",snappedf(side,.0001),
		" plate_chip_max=",snappedf(deepest.x,.00001)," plate_chip_end=",snappedf(depth.x,.00001),
		" chip_floor_max=",snappedf(deepest.y,.00001)," chip_floor_end=",snappedf(depth.y,.00001),
		" plate_floor_max=",snappedf(deepest.z,.00001)," plate_floor_end=",snappedf(depth.z,.00001),
		" scaled=",scaled," top_mass=",snappedf(active_mass,.000001)," entries=",pile.conditioned_contacts," predicted=",pile.swept_bearings,
		" shock=",pile.shock_bearings,
		" peak=",snappedf(peak,.001)," upward=",snappedf(upward,.001)," bearing=",snappedf(bearing_clearance,.00001)," release=",snappedf(speed,.001)," drop=",snappedf(drop,.0001),
		" restore=",restore," wrong=",wrong_mass," parked_at_load=",parked_at_load," parked=",chip.settled,
		" live=",pile.conditioned_live," solver=",chip.solver_mass," failures=",failures-start_errors)
	site.queue_free()
	await process_frame
	await physics_frame

func _hold(baseline: bool) -> void:
	for gap in [.002,1.]:
		for tilt in [0.,.012]:
			for mass in [.000071,.00071,.0071,.071,.71]:
				await _trial(mass,tilt,gap,"hold",baseline)

func _regression() -> void:
	for baseline in [true,false]:
		for gap in [.002,1.]:
			for tilt in [0.,.012]:
				for mass in [.000071,.00071,.0071,.071,.71]:
					for action in ["unload","loss"]:
						await _trial(mass,tilt,gap,action,baseline)
		for action in ["park","retire"]:
			await _trial(.000071,.012,.002,action,baseline)
		if "--hold-bed" in OS.get_cmdline_user_args(): await _hold(baseline)

func _compare_slop() -> void:
	# Jolt snapshots settings when creating its space. Compare in
	# independent worlds, without saving any project setting.
	var original: float = ProjectSettings.get_setting(SLOP)
	for slop in [original,.005]:
		ProjectSettings.set_setting(SLOP,slop)
		ProjectSettings.settings_changed.emit()
		sandbox = SubViewport.new()
		sandbox.world_3d = World3D.new()
		root.add_child(sandbox)
		await process_frame
		await physics_frame
		await _hold(false)
		sandbox.queue_free()
		await process_frame
		sandbox = null
	ProjectSettings.set_setting(SLOP,original)
	ProjectSettings.settings_changed.emit()

func _run() -> void:
	if merge and (not use_native or "--unconditioned-bed" in OS.get_cmdline_user_args()):
		push_error("--native-merge requires OfficeJolt contact conditioning")
		quit(1)
		return
	if Engine.physics_ticks_per_second!=HZ or ProjectSettings.get_setting("physics/3d/physics_engine")!="Jolt Physics" or not Native.create():
		push_error("Expected 90 Hz Jolt and OfficeKernel")
		quit(1)
		return
	_validate_sat()
	if "--slop-comparison" in OS.get_cmdline_user_args(): await _compare_slop()
	elif "--high-bed" in OS.get_cmdline_user_args():
		for gap in [3.6,10.8,21.6]:
			for tilt in [0.,.012]:
				for mass in [.000071,.00071,.0071,.071,.71]:
					await _trial(mass,tilt,gap,"hold",false)
	else: await _regression()
	if use_native and "--unconditioned-bed" not in OS.get_cmdline_user_args():
		_check(modified_total>0,"no native contacts modified in entire suite")
	print("BED_LIVE_END cases=",cases," failures=",failures," modified=",modified_total)
	quit(int(failures!=0))
