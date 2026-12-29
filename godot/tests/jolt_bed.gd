extends SceneTree
## --headless --path godot --fixed-fps 90 --script res://tests/jolt_bed.gd
## Native Jolt only. No tower scripts, damage, kinematic drive, velocity
## correction, custom sleeping, injected impulses or contact callbacks.
const STEPS := 150
const HEIGHT := .40
const HALF := .17
var failures := 0

func _initialize() -> void:
	call_deferred("_run")

func _box(body: CollisionObject3D,size: Vector3,offset := Vector3.ZERO) -> void:
	var shape := BoxShape3D.new()
	shape.size = size
	var node := CollisionShape3D.new()
	node.shape = shape
	node.position = offset
	body.add_child(node)

func _case(mask: int,report: bool,compound: bool) -> void:
	var fixture := Node3D.new()
	var floor_body := StaticBody3D.new()
	floor_body.position.y = -.25
	_box(floor_body,Vector3(30,.5,30))
	fixture.add_child(floor_body)
	var deck := RigidBody3D.new()
	deck.collision_layer = 1
	deck.collision_mask = mask
	deck.max_contacts_reported = 320 if report else 0
	deck.mass = 6.48*5.23*.34*2.4
	deck.continuous_cd = true
	deck.position.y = HEIGHT+HALF+1.
	deck.linear_damp_mode = RigidBody3D.DAMP_MODE_REPLACE
	deck.angular_damp_mode = RigidBody3D.DAMP_MODE_REPLACE
	deck.linear_damp = .021
	deck.angular_damp = .082
	var concrete := PhysicsMaterial.new()
	concrete.friction = .63
	concrete.bounce = .015
	deck.physics_material_override = concrete
	if compound:
		for x in 8:
			for z in 6:
				_box(deck,Vector3(6.48/8.,2.*HALF,5.23/6.),
					Vector3((x-3.5)*6.48/8.,0,(z-2.5)*5.23/6.))
	else:
		_box(deck,Vector3(6.48,2.*HALF,5.23))
	fixture.add_child(deck)
	var stone := PhysicsMaterial.new()
	stone.friction = .88
	stone.bounce = .025
	var bed: Array[RigidBody3D] = []
	for x in 4:
		for z in 3:
			var block := RigidBody3D.new()
			block.collision_layer = 4
			block.collision_mask = 5
			block.max_contacts_reported = 320 if report else 0
			block.mass = 1.30*HEIGHT*1.36*2.4
			block.physics_material_override = stone
			block.position = Vector3((x-1.5)*1.48,HEIGHT*.5,(z-1.)*1.59)
			block.linear_damp = .17
			block.angular_damp = .66
			_box(block,Vector3(1.30,HEIGHT,1.36))
			bed.append(block)
			fixture.add_child(block)
	root.add_child(fixture)
	await physics_frame
	var samples: Array[int] = []
	var contacts := 0
	var supported := 0
	var peak := 0.
	var max_spin := 0.
	var min_gap := INF
	var initial := Time.get_ticks_usec()
	for i in STEPS:
		await physics_frame
		var now := Time.get_ticks_usec()
		samples.append(now-initial)
		initial = now
		var gap := deck.position.y-HALF
		min_gap = minf(gap,min_gap)
		var state := PhysicsServer3D.body_get_direct_state(deck.get_rid())
		contacts = maxi(contacts,state.get_contact_count())
		for block in bed:
			peak = maxf(peak,block.linear_velocity.length())
			max_spin = maxf(max_spin,block.angular_velocity.length())
		if i>=STEPS-45 and absf(gap-HEIGHT)<.04: supported += 1
	samples.sort()
	print("JOLT_BED mask=",mask," report=",report," shapes=",deck.get_child_count(),
		" soffit_y=",snappedf(deck.position.y-HALF,.001)," min_y=",snappedf(min_gap,.001),
		" support_ticks=",supported,"/45 peak_v=",snappedf(peak,.001),
		" peak_w=",snappedf(max_spin,.001)," reports=",contacts,
		" us50=",samples[STEPS/2]," us95=",samples[floori(STEPS*.95)]," usMax=",samples.back())
	if (mask==5 and supported!=45) or (mask==1 and min_gap>.08) or (report!=(contacts>0)):
		failures += 1
	fixture.queue_free()
	await process_frame
	await physics_frame

func _run() -> void:
	if ProjectSettings.get_setting("physics/3d/physics_engine")!="Jolt Physics" or Engine.physics_ticks_per_second!=90:
		push_error("Jolt, 90 Hz required")
		quit(1)
		return
	for compound in [false,true]:
		for report in [false,true]:
			for mask in [1,5]:
				await _case(mask,report,compound)
	print("JOLT_BED failures=",failures)
	quit(int(failures!=0))
