extends SceneTree
## An interior contact should not advance one deck twice relative to
## its neighbours. Run the same transition through a live Jolt step.
const T = preload("res://office/tower.gd")
var failed := false

func _initialize() -> void:
	call_deferred("_run")

func check(ok: bool,msg: String) -> void:
	if not ok:
		failed = true
		push_error(msg)

func _run() -> void:
	var t := T.new()
	root.add_child(t)
	t.set_physics_process(false)
	await physics_frame
	var dt := 1./Engine.physics_ticks_per_second
	var unit := t.unit_of[96]
	var upper := t.unit_of[112]
	var middle: T.Body = t._standing[unit].tile
	var other: T.Body = t._standing[upper].tile
	var before := middle.position-other.position
	for i in 16: t.columns[i].section = 0.
	t._touching_rows[unit] = true
	var state := t.evaluate()
	for u: T.Unit in t._standing:
		var node: T.FloorFrame.Support = t._standing[u]
		node.velocity = Vector3.DOWN*9.
		node.force = Vector3.DOWN*t._gravity*maxf(1.,u.mass)
		node.advance(dt)
		T._sync_seat(node,Vector3.ZERO,dt)
	if t._single_step: t._release_dt = dt
	t._redistribute(state)
	t._release_dt = 0.
	check(not middle.custom_integrator and other.custom_integrator,"Expected mixed ownership")
	var start := (middle.position-other.position-before).length()
	await physics_frame
	var gap := (middle.position-other.position-before).length()
	var dv := middle.linear_velocity.distance_to(other.linear_velocity)
	print("PHASE start_m=",start," after_m=",gap," dv=",dv," endpoints=",middle.linear_velocity,"/",other.linear_velocity)
	check(start<.0001 and gap<.0001 and dv<.004,"Transition added displacement or gravity")
	var g: T.Cluster = t._owners[middle.get_instance_id()]
	check(t._cross_joint.has(unit) and t._cross_upper.has(unit),"Expected both load paths")
	g.work = 3.
	g.shock_normal = Vector3.RIGHT
	check(not t._check_motion(g,dt) and not unit.retired,"Attached bay treated as loose debris")
	t.queue_free()
	await physics_frame
	quit(int(failed))
