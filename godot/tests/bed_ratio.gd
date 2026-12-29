extends SceneTree
## 4.6.1 Jolt --fixed-fps 90 --script res://tests/bed_ratio.gd
## A comparison, not an alternate production physics path. No pose/velocity
## writes after insertion. The gameplay mass is always RigidBody3D.mass.
## Jolt computes box inertia from the separate solver mass on the server.
const HZ := 90
const VELOCITY := "physics/jolt_physics_3d/simulation/velocity_steps"
const POSITION := "physics/jolt_physics_3d/simulation/position_steps"
var failures := 0
var sandbox: SubViewport

func _initialize() -> void:
	call_deferred("_run")

func _box(b: CollisionObject3D,size: Vector3) -> void:
	var box := BoxShape3D.new()
	box.size = size
	var node := CollisionShape3D.new()
	node.shape = box
	b.add_child(node)

func _make(size: Vector3,mass: float,layer: int) -> RigidBody3D:
	var b := RigidBody3D.new()
	_box(b,size)
	b.mass = mass
	b.collision_layer = layer
	b.collision_mask = 5
	b.max_contacts_reported = 320 if layer==1 else 112
	b.continuous_cd = layer==1
	var mat := PhysicsMaterial.new()
	mat.friction = .63 if layer==1 else .88
	mat.bounce = .015 if layer==1 else .025
	b.physics_material_override = mat
	return b

func _bearing(b: RigidBody3D,other: PhysicsBody3D) -> bool:
	var s := PhysicsServer3D.body_get_direct_state(b.get_rid())
	for i in s.get_contact_count():
		if s.get_contact_collider(i)==other.get_rid() and s.get_contact_local_normal(i).y>.9:
			return true
	return false

func _mass(b: RigidBody3D,target: float) -> void:
	PhysicsServer3D.body_set_param(b.get_rid(),PhysicsServer3D.BODY_PARAM_MASS,target)

func _compliance(state: PhysicsDirectBodyState3D,point: Vector3,normal: Vector3) -> float:
	var moment := (point-state.transform.origin).cross(normal)
	return state.inverse_mass+moment.dot(state.inverse_inertia_tensor*moment)

func _contact_target(chip: RigidBody3D,deck: RigidBody3D,scale: float) -> float:
	var lower := PhysicsServer3D.body_get_direct_state(chip.get_rid())
	var upper := PhysicsServer3D.body_get_direct_state(deck.get_rid())
	var target := chip.mass
	# Effective normal mass at the actual contact. Multiplying the lower
	# body's mass and inertia by k divides contact compliance by k.
	for i in upper.get_contact_count():
		if upper.get_contact_collider(i)!=chip.get_rid(): continue
		var n := upper.get_contact_local_normal(i)
		if n.y<=.9: continue
		var a := _compliance(lower,upper.get_contact_collider_position(i),n)
		var b := _compliance(upper,upper.get_contact_local_position(i),n)
		target = maxf(target,minf(deck.mass,scale*a/(b*lower.inverse_mass)))
	return target

func _bottom(b: RigidBody3D,size: Vector3) -> float:
	var t := b.basis
	return b.position.y-.5*(absf(t.x.y)*size.x+absf(t.y.y)*size.y+absf(t.z.y)*size.z)

func _trial(mode: String,mass: float,tilt: float,lose_base: bool,gap: float) -> void:
	var sub := 4 if mode=="sub4" else 1
	Engine.physics_ticks_per_second = sub*HZ
	var fixture := Node3D.new()
	var base := StaticBody3D.new()
	_box(base,Vector3(30,1,30))
	base.position.y = -.5
	fixture.add_child(base)
	var size := Vector3(.42,.18,.38)
	var chip := _make(size,mass,4)
	chip.rotation = Vector3(tilt,0.,tilt*.7)
	var height := chip.basis.y.y*size.y+absf(chip.basis.x.y)*size.x+absf(chip.basis.z.y)*size.z
	chip.position.y = .5*height
	fixture.add_child(chip)
	var slab := Vector3(2.4,.32,2.4)
	var deck := _make(slab,6.,1)
	deck.position.y = height+.16+gap
	fixture.add_child(deck)
	sandbox.add_child(fixture)
	var original := chip.mass
	var solver := original
	var peak_mass := original
	var ticks := 0
	var changes := 0
	var loaded := 0
	var low := height+gap
	var ground := 0.
	var escape := 0.
	var speed := 0.
	var floor_contacts := 0
	var scaled_check := false
	# For two opposing scalar constraints the iteration residual is
	# (M/(M+m))^N. Compare one half reduction per step vs equal masses.
	var n: int = ProjectSettings.get_setting(VELOCITY)
	var scale := 1. if mode=="equal" else pow(2.,1./n)-1.
	var start := Time.get_ticks_usec()
	for i in sub*HZ:
		await physics_frame
		var both := _bearing(chip,base) and _bearing(deck,chip)
		if both: loaded += 1
		if solver>original:
			var current := PhysicsServer3D.body_get_direct_state(chip.get_rid())
			scaled_check = scaled_check or (is_equal_approx(current.inverse_mass*solver,1.) and
				absf(current.inverse_inertia.x*solver*(size.y*size.y+size.z*size.z)/12.-1.)<.001)
		if mode in ["half","equal","point","onset"]:
			var target := maxf(original,deck.mass*scale) if both else original
			if both and mode=="point": target = _contact_target(chip,deck,scale)
			if both and mode=="onset":
				target = _contact_target(chip,deck,scale) if solver==original else solver
			if not is_equal_approx(solver,target) or (not both and solver!=original):
				solver = target
				_mass(chip,solver)
				changes += 1
		if solver>original: ticks += 1
		if chip.mass!=original: failures += 1
		peak_mass = maxf(peak_mass,solver)
		low = minf(low,_bottom(deck,slab))
		ground = minf(ground,_bottom(chip,size))
		escape = maxf(escape,Vector2(chip.position.x,chip.position.z).length())
		speed = maxf(speed,chip.linear_velocity.length())
		if _bearing(deck,base): floor_contacts += 1
	var cost := Time.get_ticks_usec()-start
	var end_y := _bottom(deck,slab)
	var prev := chip.position
	var settled := chip.sleeping and deck.sleeping
	# Keep the removed body alive until the last reported contacts drain.
	var removed: PhysicsBody3D = base if lose_base else deck
	fixture.remove_child(removed)
	if solver!=original: _mass(chip,original)
	# Removing a static support need not wake a sleeping Jolt island.
	if chip.sleeping: chip.sleeping = false
	if lose_base and deck.sleeping: deck.sleeping = false
	var restored := -1
	var after := 0.
	var inertia_ratio := 0.
	for i in sub*36:
		await physics_frame
		var state := PhysicsServer3D.body_get_direct_state(chip.get_rid())
		inertia_ratio = state.inverse_inertia.x*original*(size.y*size.y+size.z*size.z)/12.
		if restored<0 and is_equal_approx(state.inverse_mass*original,1.) and absf(inertia_ratio-1.)<.001:
			restored = i+1
		after = maxf(after,chip.linear_velocity.length())
	var drop := prev.y-chip.position.y
	if restored!=1 or not is_finite(speed) or (ticks>1 and not scaled_check) or (lose_base and drop<=0.): failures += 1
	print("RATIO mode=",mode," gap=",gap," tilt=",tilt," mass=",mass," loss=",lose_base," steps=",n," top_mass=",snappedf(peak_mass,.000001),
		" load=",loaded," scaled=",ticks," min_y=",snappedf(low,.0001)," end_y=",snappedf(end_y,.0001),
		" changes=",changes," sleep=",settled,
		" under=",snappedf(ground,.0001)," floor=",floor_contacts," escape=",snappedf(escape,.0001),
		" speed=",snappedf(speed,.001)," unload=",snappedf(after,.001)," restore=",restored,
		" inertia=",snappedf(inertia_ratio,.0001)," drop=",snappedf(drop,.0001)," us=",cost)
	removed.free()
	fixture.queue_free()
	await process_frame
	await physics_frame

func _run() -> void:
	if ProjectSettings.get_setting("physics/3d/physics_engine")!="Jolt Physics" or Engine.physics_ticks_per_second!=HZ:
		quit(1)
		return
	var v: int = ProjectSettings.get_setting(VELOCITY)
	var p: int = ProjectSettings.get_setting(POSITION)
	for mode in ["native","iter4","sub4","half","equal","point","onset"]:
		# Jolt reads solver settings at space creation. Emit settings_changed
		# before constructing the new world. No project settings are saved.
		var factor := 4 if mode=="iter4" else 1
		ProjectSettings.set_setting(VELOCITY,v*factor)
		ProjectSettings.set_setting(POSITION,p*factor)
		ProjectSettings.settings_changed.emit()
		sandbox = SubViewport.new()
		sandbox.world_3d = World3D.new()
		root.add_child(sandbox)
		await process_frame
		await physics_frame
		# Quasi-static, then an independent one-metre drop challenge.
		for gap in [.002,1.]:
			for loss in [false,true]:
				for tilt in [0.,.012]:
					for mass in [.000071,.00071,.0071,.071,.71]:
						await _trial(mode,mass,tilt,loss,gap)
		sandbox.queue_free()
		await process_frame
	Engine.physics_ticks_per_second = HZ
	print("RATIO_END failures=",failures)
	quit(int(failures!=0))
