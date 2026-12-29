extends SceneTree
## Godot 4.6.1 --headless --path godot --fixed-fps 90 --script res://tests/bed_handoff.gd
## Isolate the transition from a loaded, static Jolt contact to a dynamic
## one. No fracture, scripted impulses, velocity clamping or pose correction.
const HZ := 90
const LOAD_TICKS := 36
const OBSERVE := 24
var failures := 0

func _initialize() -> void:
	call_deferred("_run")

func _box(body: CollisionObject3D,size: Vector3) -> void:
	var shape := BoxShape3D.new()
	shape.size = size
	var node := CollisionShape3D.new()
	node.shape = shape
	body.add_child(node)

func _trial(mode: String,mass: float,tilt: float,deck_first: bool,lose_base: bool) -> void:
	var fixture := Node3D.new()
	var base := StaticBody3D.new()
	_box(base,Vector3(30,1,30))
	base.position.y = -.5
	fixture.add_child(base)
	var chip := RigidBody3D.new()
	var size := Vector3(.42,.18,.38)
	_box(chip,size)
	chip.mass = mass
	chip.rotation = Vector3(tilt,0.,tilt*.7)
	var height := chip.basis.y.y*size.y+absf(chip.basis.x.y)*size.x+absf(chip.basis.z.y)*size.z
	chip.position.y = .5*height
	chip.freeze = mode!="dynamic"
	chip.collision_layer = 12 if chip.freeze else 4
	chip.collision_mask = 5
	if not chip.freeze: chip.max_contacts_reported = 112
	var stone := PhysicsMaterial.new()
	stone.friction = .88
	stone.bounce = .025
	chip.physics_material_override = stone
	var deck := RigidBody3D.new()
	_box(deck,Vector3(2.4,.32,2.4))
	deck.position.y = height+.16+.002
	deck.mass = 6.
	deck.collision_layer = 1
	deck.collision_mask = 5
	deck.max_contacts_reported = 320
	deck.continuous_cd = true
	var slab := PhysicsMaterial.new()
	slab.friction = .63
	slab.bounce = .015
	deck.physics_material_override = slab
	if deck_first: fixture.add_child(deck)
	fixture.add_child(chip)
	if not deck_first: fixture.add_child(deck)
	root.add_child(fixture)
	var loaded := 0
	var estimated := 0.
	var before_peak := 0.
	# Contacts and gravity establish the load naturally. The reported impulse
	# is Godot's collision estimate, not a readout of Jolt's cached lambda.
	for i in LOAD_TICKS:
		await physics_frame
		before_peak = maxf(before_peak,chip.linear_velocity.length())
		if i<LOAD_TICKS-5: continue
		var s := PhysicsServer3D.body_get_direct_state(deck.get_rid())
		var support := 0.
		for j in s.get_contact_count():
			if s.get_contact_collider(j)==chip.get_rid() and s.get_contact_local_normal(j).y>.9:
				support += absf(s.get_contact_impulse(j).y)
		estimated += support
		if support>0.: loaded += 1
	var old := chip.global_position
	var deck_y := deck.global_position.y-.16
	var deck_speed := deck.linear_velocity.length()
	var start_v := chip.linear_velocity.length()
	var rid := chip.get_rid()
	var space := PhysicsServer3D.body_get_space(rid)
	# Pile._reseat reactivates a fragment when its lower support disappears.
	# Keep a matching control with the support still present.
	if lose_base: base.free()
	if mode=="reinsert": PhysicsServer3D.body_set_space(rid,RID())
	if chip.freeze: chip.freeze = false
	if mode=="reinsert": PhysicsServer3D.body_set_space(rid,space)
	if mode!="dynamic":
		chip.collision_layer = 4
		chip.max_contacts_reported = 112
	if chip.freeze or not space.is_valid() or PhysicsServer3D.body_get_space(rid)!=space: failures += 1
	var peak := 0.
	var peak_w := 0.
	var first := 0.
	var first_dx := 0.
	var when := 0
	for i in OBSERVE:
		await physics_frame
		var v := chip.linear_velocity.length()
		if i==0:
			first = v
			first_dx = chip.global_position.distance_to(old)
		if v>peak:
			peak=v
			when=i+1
		peak_w=maxf(peak_w,chip.angular_velocity.length())
	print("BED_HANDOFF mode=",mode," mass=",mass," tilt=",tilt," deck_first=",deck_first," lose_base=",lose_base," loaded=",loaded,
		" estimate=",snappedf(estimated/5.,.0001)," deck_v=",snappedf(deck_speed,.0001),
		" deck_start=",snappedf(deck_y,.0001)," deck_end=",snappedf(deck.global_position.y-.16,.0001),
		" prior_peak=",snappedf(before_peak,.001)," before=",snappedf(start_v,.001),
		" first_v=",snappedf(first,.001)," first_dx=",snappedf(first_dx,.0001),
		" peak_v=",snappedf(peak,.001)," peak_w=",snappedf(peak_w,.001)," tick=",when)
	if not is_finite(peak) or (mode!="dynamic" and loaded==0): failures += 1
	fixture.queue_free()
	await process_frame
	await physics_frame

func _run() -> void:
	if ProjectSettings.get_setting("physics/3d/physics_engine")!="Jolt Physics" or Engine.physics_ticks_per_second!=HZ:
		push_error("Expected 90 Hz Jolt")
		quit(1)
		return
	for lose_base in [false,true]:
		for deck_first in [false,true]:
			for tilt in [0.,.012]:
				for mass in [.000071,.00071,.0071,.071,.71]:
					for mode in ["dynamic","release","reinsert"]:
						await _trial(mode,mass,tilt,deck_first,lose_base)
	print("BED_HANDOFF_END failures=",failures)
	quit(int(failures!=0))
