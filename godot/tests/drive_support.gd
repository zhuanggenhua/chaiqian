extends SceneTree
## Before benchmarking the C++ path, compare the velocities sent to
## real RigidBody3D nodes. Tiny angular differences change later contacts.
const T = preload("res://office/tower.gd")

func _initialize() -> void:
	call_deferred("_run")

func _run() -> void:
	var t := T.new()
	root.add_child(t)
	t.set_physics_process(false)
	await physics_frame
	if not t.kernel or not t.kernel.has_method("drive_support"):
		push_error("Expected the current Win64 extension")
		quit(1)
		return
	var seat: T.FloorFrame.Support = t._standing[t.unit_of[0]]
	var a := seat.tile as T.Body
	var other: T.FloorFrame.Support = t._standing[t.unit_of[16]]
	var b := other.tile as T.Body
	assert(a!=b and b.custom_integrator)
	var corrections := 0
	var mismatches := 0
	var linear := 0.
	var angular := 0.
	var same: int = t.kernel.drive_support(a.get_instance_id(),seat.pose,seat.proxy,seat.mount_origin,1./90.)
	var bad: int = t.kernel.drive_support(0,seat.pose,seat.proxy,seat.mount_origin,1./90.)
	var shift := Vector3(12.32,-2.425,5.37)
	for i in 2048:
		var axis := Vector3(sin(i*.17),.8,cos(i*.48)).normalized()
		var basis := Basis(axis,i*.017)
		var last := Transform3D(basis,axis*1.3)
		var step := [0.,.00001,.00021,.03,.8,3.141,3.4,-.8][i%8] as float
		var next := Transform3D(Basis(Vector3(.9,.3,-.2).normalized(),step)*basis,last.origin+Vector3(.023,-.107,.017))
		var previous := last.translated_local(shift)
		previous.origin.x += .006 if i%3==1 else -.0018
		a.transform = previous
		b.transform = previous
		seat.pose = next
		seat.proxy = last
		seat.mount_origin = shift
		var dt := (1./90.)*(.045 if i%5==0 else 1.)
		T._sync_seat(seat,Vector3.ZERO,dt)
		var status: int = t.kernel.drive_support(b.get_instance_id(),next,last,shift,dt)
		if status==2: corrections += 1
		if a.transform!=b.transform or a.linear_velocity!=b.linear_velocity or a.angular_velocity!=b.angular_velocity or status<1:
			linear = maxf(linear,a.linear_velocity.distance_to(b.linear_velocity))
			angular = maxf(angular,a.angular_velocity.distance_to(b.angular_velocity))
			if mismatches<2: print("DRIVE_DIFF ",i," ",a.linear_velocity," ",b.linear_velocity," ",a.angular_velocity," ",b.angular_velocity)
			mismatches += 1
	print("DRIVE_SUPPORT cases=2048 mismatches=",mismatches," correction=",corrections," dv=",linear," dw=",angular," same=",same," invalid=",bad)
	t.queue_free()
	await physics_frame
	quit(int(mismatches!=0 or corrections!=683 or same!=0 or bad!=-1))
