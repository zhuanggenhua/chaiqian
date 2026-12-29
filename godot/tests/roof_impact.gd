extends SceneTree
## A shock on a small roof that loses its storey connection must remain
## on that roof only. No timers, arbitrary speed caps or settlement bypass.
const T = preload("res://office/tower.gd")
var failures := 0
func check(ok: bool,reason: String) -> void:
	if not ok:
		push_error(reason)
		failures += 1

func _initialize() -> void:
	call_deferred("_run")

func _run() -> void:
	var t := T.new()
	root.add_child(t)
	t.set_physics_process(false)
	var u := t.unit_of[250]
	var below := t.unit_of[234]
	var keep: Array[T.Unit] = t.fixed.units.duplicate()
	keep.erase(u)
	keep.erase(below)
	t._refresh_tiles(keep)
	t._standing.erase(u)
	t._standing.erase(below)
	var stack := T.Cluster.new()
	stack.units.assign([below,u])
	stack.measure()
	t.clusters.append(stack)
	t._mount(stack,Transform3D.IDENTITY,Vector3.ZERO,Vector3.ZERO)
	var d := stack.deck(u)
	var b := d.body as T.Body
	var dt := 1./90.
	var start := t.salvage
	d.prev_v = Vector3(4.,-26.,3.)
	b.linear_velocity = d.prev_v+Vector3.DOWN*dt*9.81
	t._shock_on_leaf(stack,d,b,dt)
	check(d.local_impact==0.,"Free flight was treated as an impact")
	b.linear_velocity += Vector3(-73.,24.,-109.)
	t._shock_on_leaf(stack,d,b,dt)
	check(d.local_impact>100. and stack.deck(below).local_impact==0.,"Lost the roof impulse")
	t._split(stack,15,-1,0.,b.position)
	var roof: T.Cluster = t._parents[d]
	check(roof.units.size()==1 and roof.shock>100. and d.local_impact==0.,"Split lost or duplicated shock")
	check(t._check_motion(roof,dt) and u.retired and not below.retired,"Unloaded neighbour was crushed")
	var bottom: T.Cluster = t.clusters.back()
	var v := bottom.body as T.Body
	v.linear_velocity = Vector3.DOWN
	v.position.y = -3.
	bottom.sync()
	check(not t._lost_leaf(bottom),"A partly visible floor disappeared")
	v.position.y = -85.
	bottom.sync()
	start = t.salvage
	var deposited: int = t.pile.deposited
	check(t._lost_leaf(bottom),"Out-of-world leaf blocked the order")
	check(t.salvage==start and t.pile.deposited==deposited and t.escaped_units==1 and t.crushed_units==1,
			"Out-of-bounds removal incorrectly credited salvage or rubble")
	check(not t.falling() and not t.dynamic_count(),"A lost body still reports motion")
	print("ROOF_IMPACT failures=",failures)
	t.queue_free()
	await physics_frame
	quit(int(failures>0))
