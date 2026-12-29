extends SceneTree
## Compare a native reported hit to the other side of that same Jolt contact.
const Pile = preload("res://office/pile.gd")
var failures := 0

func _initialize() -> void:
	call_deferred("_run")

func verify(ok: bool, what: String) -> void:
	if ok: return
	push_error(what)
	failures += 1

func _body(x: float, speed: float, deck: bool, kernel: Object) -> RigidBody3D:
	var b := RigidBody3D.new()
	b.mass = 1.2 if deck else 1.
	b.gravity_scale = 0.
	b.position.x = x
	b.collision_layer = 1 if deck else 4
	b.collision_mask = 5
	b.max_contacts_reported = 96
	b.linear_velocity.x = speed
	var box := CollisionShape3D.new()
	box.shape = BoxShape3D.new()
	b.add_child(box)
	root.add_child(b)
	PhysicsServer3D.body_set_force_integration_callback(b.get_rid(),
		Callable(kernel,"sample_released" if deck else "sample_loose"),b.get_instance_id())
	return b

func _case(deck: bool, reduce: bool) -> Vector3:
	var kernel = preload("res://office/native_frame.gd").create()
	var receiver := _body(0.,0.,false,kernel)
	var key := Pile._key(receiver.get_instance_id())
	var dt := 1./Engine.physics_ticks_per_second
	for i in 36:
		await physics_frame
		kernel.solve(PackedVector3Array([Vector3(-33,dt,int(i==0)),key,Vector3(1,0,96 if reduce else 0)]))
	verify((receiver.max_contacts_reported==0)==reduce,"Unexpected receiver configuration")
	var source := _body(-1.5,11.,deck,kernel)
	var result := Vector3.ZERO
	for i in 14:
		await physics_frame
		var rows: PackedVector3Array = kernel.solve(PackedVector3Array([Vector3(-32,0,0)]))
		for j in range(0,rows.size(),8):
			if rows[j]!=key: continue
			verify(result.is_zero_approx(),"Duplicate receiver")
			verify(rows[j+3].x>.99 and rows[j+5].x>.99,"Wrong normal")
			verify(rows[j+6]==Pile._key(source.get_instance_id()) and rows[j+1].z==0,"Wrong sender or shape")
			verify(absf(rows[j+2].x+.5)<.15 and absf(rows[j+7].x+.5)<.15,"Wrong contact points")
			result = rows[j+4]
		kernel.solve(PackedVector3Array([Vector3(-33,dt,0),Vector3.ZERO]))
	verify(result.x>10. and result.y>0. and absf(result.z)<.1,"Missing impact or reversed approach")
	verify(receiver.max_contacts_reported==96 and receiver.linear_velocity.x>1.,"Did not rearm")
	print("RECIPROCAL deck=",deck," reduced=",reduce," impact=",result)
	receiver.free()
	source.free()
	await physics_frame
	return result

func _run() -> void:
	for deck: bool in [false,true]:
		var full := await _case(deck,false)
		var reduced := await _case(deck,true)
		verify(full.is_equal_approx(reduced),"Lost impulse or approach speed")
	quit(int(failures!=0))
