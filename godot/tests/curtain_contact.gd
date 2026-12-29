extends SceneTree
## --headless --path godot --fixed-fps 90 --script res://tests/curtain_contact.gd -- --curtain-contact
const T = preload("res://office/tower.gd")
var failures := 0
var checks := 0

func check(ok: bool,why: String) -> void:
	checks += 1
	if not ok:
		push_error(why)
		failures += 1

func _initialize() -> void:
	call_deferred("_run")

func _run() -> void:
	var t := T.new()
	root.add_child(t)
	t.set_physics_process(false)
	var sender := T.new()
	sender.position = Vector3(4.,0.,42.)
	root.add_child(sender)
	sender.set_physics_process(false)
	sender.peers.append(t)
	var u := t.unit_of[16]
	var seat: T.FloorFrame.Support = t._standing[u]
	var glass: T.Part
	for p: T.Part in u.strips[16].parts:
		if p.material==T.Surface.GLASS and p.size.z<p.size.x and t._curtain_members.has(p):
			glass = p
			break
	if not glass:
		push_error("No free edge glazing registered")
		quit(1)
		return
	var d := T.Cluster.new()
	var slab := sender.floors[0]
	d.shape_parts.append(slab)
	d.units.append(sender.unit_of[0])
	d.center = slab.pos
	var body := sender._moving_body(40.,1)
	var shape := BoxShape3D.new()
	shape.size = slab.size
	PhysicsServer3D.body_add_shape(body.get_rid(),shape.get_rid())
	body.gravity_scale = 0.
	body.linear_damp = 0.
	body.angular_damp = 0.
	body.collision_mask = 0
	body.collision_layer = 0
	sender.add_child(body)
	await physics_frame
	var offset := sender.global_position-t.global_position
	var end := slab.pos+slab.size*Vector3(.5,.5,.5)
	d.pose = Transform3D(Basis.IDENTITY,glass.pos-end+Vector3.FORWARD*.15-offset)
	var now := d.pose.translated(Vector3.BACK*.30)
	body.position = now*slab.pos
	body.linear_velocity = Vector3.BACK*9.
	# The same witness sweeps through the centre of the same pane.
	# First perforate both leading corner trajectories.
	glass.vox = T.Volume.new(glass.size,.04)
	glass.vox.carve(Vector3.ZERO,.53)
	glass.spans = glass.vox.spans()
	check(not t._curtain_pair(d,body,now,offset,u),"Contact crossed a real voxel gap")
	check(t.curtain_hits==0 and seat.velocity==Vector3.ZERO,"An empty hole produced an impulse")
	glass.vox = null
	glass.spans.clear()
	# Cut the entire leading lip off the sending floor only. The same
	# index on the receiver remains pristine. Both need independent data.
	slab.vox = T.Volume.new(slab.size,.12)
	slab.vox.carve(Vector3.BACK*slab.size.z*.5,slab.size.x*.57)
	slab.vox.spans()
	slab.mounted_boxes = slab.vox.boxes()
	check(slab.mounted_boxes.size()>0 and not t.floors[0].vox,"Source cut not isolated")
	check(not t._curtain_pair(d,body,now,offset,u),"An absent sending lip struck a pane")
	check(t.curtain_hits==0,"Wrong tower supplied the occupied spans")
	t.floors[0].vox = slab.vox
	t.floors[0].mounted_boxes = slab.mounted_boxes
	slab.vox = null
	slab.mounted_boxes = []
	body.linear_velocity = Vector3.FORWARD*9.
	check(not t._curtain_pair(d,body,now,offset,u),"A separating body pushed the wall")
	body.linear_velocity = Vector3.BACK*9.
	sender._sweep_curtains(d,body)
	check(t.curtain_hits==1,"Missed an intact sender opposite a cut receiver")
	check(t._skin_fronts.has(glass) and t.curtain_hits==1,"Failed to damage the target pane")
	check(t.manifold_count==0 and t.storey_work==0.,"Skin hit recorded as a bearing")
	var velocity: Vector3 = PhysicsServer3D.body_get_state(body.get_rid(),PhysicsServer3D.BODY_STATE_LINEAR_VELOCITY)
	check(seat.velocity.z>0. and velocity.z<9.,"Missing reciprocal impulse")
	check((seat.velocity*seat.unit.mass+(velocity-Vector3.BACK*9.)*body.mass).length()<.0001,"Linear momentum mismatch")
	check(not t._curtain_pair(d,body,now,offset,u),"Spent pane resisted the same impact twice")
	for i in 40: t._step_cladding(1./90.)
	check(not glass.alive,"The broken pane remained in the site")
	print("CURTAIN_CHECK checks=",checks," failures=",failures," work=",t.curtain_work," impulse=",t.curtain_impulse)
	sender.peers.clear()
	sender.queue_free()
	t.queue_free()
	await physics_frame
	quit(int(failures>0))
