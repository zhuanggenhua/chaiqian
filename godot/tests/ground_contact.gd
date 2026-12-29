extends SceneTree
## Compare both solvers from the same pre-contact state, without replaying
## a whole collapse. Includes coincident contacts and the >16 point path.
const Frame = preload("res://office/floor_frame.gd")
const Structure = preload("res://office/structure.gd")
var cases := 0
var mismatches := 0
var exact := 0
var contacts := 0
var dv := 0.
var dw := 0.
var drift := 0.
var angle := 0.
var pose_error := 0.

func _initialize() -> void:
	seed(344567)
	var kernel: Object = ClassDB.instantiate("OfficeKernel")
	if not kernel:
		push_error("Missing OfficeKernel")
		quit(1)
		return
	var probe: PackedVector3Array = kernel.solve(PackedVector3Array([Vector3(-67,0,0)]))
	if probe.size()!=1 or probe[0]!=Vector3(67,1,0):
		push_error("Missing -67 support solver")
		quit(1)
		return
	var unit := Structure.Unit.new()
	unit.draw = MultiMeshInstance3D.new()
	var original := Frame.Support.compose_rotation
	for mode in 2:
		Frame.Support.compose_rotation = mode==1
		for count: int in [1,2,3,4,8,13,16,17,32,63,128,257]:
			for i in 32:
				_compare(kernel,unit,count,i)
	Frame.Support.compose_rotation = original
	unit.draw.free()
	print("GROUND_CONTACT cases=",cases," contacts=",contacts," exact=",exact," mismatches=",mismatches,
			" dv=",dv," dw=",dw," offset=",drift," turn=",angle," pose=",pose_error)
	quit(int(mismatches!=0))

func _compare(kernel: Object,unit: Structure.Unit,n: int,index: int) -> void:
	var a := Frame.Support.new(unit)
	var b := Frame.Support.new(unit)
	var height := randf_range(-.2,.2)
	var friction: float = [0.,.63,.9,1.][index%4]
	a.pivot = Vector3(randf_range(-12.,12.),randf_range(3.,58.),randf_range(-10.,10.))
	a.offset = Vector3(.3,height-a.pivot.y-.021,-.7)
	var scale: float = [.0,.001,.12,1.1][index%4]
	a.turn = Vector3(randf()-.5,randf()-.5,randf()-.5)*scale
	a.velocity = Vector3(randf_range(-6.,6.),randf_range(-20.,2.),randf_range(-6.,6.))
	a.spin = Vector3(randf()-.5,randf()-.5,randf()-.5)
	b.pivot = a.pivot
	b.offset = a.offset
	b.turn = a.turn
	b.velocity = a.velocity
	b.spin = a.spin
	a._publish_pose()
	b._publish_pose()
	var points := PackedVector3Array()
	var levels := PackedFloat32Array()
	for i in n:
		var point := a.pivot+Vector3(randf_range(-3.,3.),0.,randf_range(-2.,2.))
		if i%5==4: point = points[i-1]
		points.append(point)
		if index&4:
			var surface := (a.pose*point).y+randf_range(-.01,.04)
			levels.append(levels[i-1] if i%5==4 else surface)
	a.ground_contact(points,height,friction,levels)
	cases += 1
	contacts += n
	if not b.ground_contact_native(kernel,points,height,friction,levels):
		mismatches += 1
		return
	dv = maxf(dv,a.velocity.distance_to(b.velocity))
	dw = maxf(dw,a.spin.distance_to(b.spin))
	drift = maxf(drift,a.offset.distance_to(b.offset))
	angle = maxf(angle,a.turn.distance_to(b.turn))
	pose_error = maxf(pose_error,a.pose.origin.distance_to(b.pose.origin))
	for j in 3:
		pose_error = maxf(pose_error,a.pose.basis[j].distance_to(b.pose.basis[j]))
	if a.velocity==b.velocity and a.spin==b.spin and a.pose==b.pose and a.offset==b.offset and a.turn==b.turn:
		exact += 1
	if not b.velocity.is_finite() or not b.spin.is_finite() or not b.pose.is_finite() or not b.turn.is_finite() or not b.offset.is_finite():
		mismatches += 1
		return
	if a.velocity.distance_to(b.velocity)>1.e-5 or a.spin.distance_to(b.spin)>1.e-5 or a.offset.distance_to(b.offset)>2.e-5 or a.turn.distance_to(b.turn)>2.e-5 or a.pose.origin.distance_to(b.pose.origin)>.0002:
		mismatches += 1
