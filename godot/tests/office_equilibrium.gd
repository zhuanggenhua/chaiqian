extends SceneTree
## An unloaded level has to sustain its own weight before any player input.
const T = preload("res://office/tower.gd")
func _initialize() -> void:
	call_deferred("_measure")

func _check_foot() -> bool:
	var col := T.Part.new()
	var slab := T.Part.new()
	col.size = Vector3(.96,3.26,.96)
	slab.size = Vector3(6.48,.34,5.23)
	if not is_equal_approx(T._footprint(col,slab,true),1.): return false
	slab.spans = [AABB(Vector3(-3.24,-.17,-2.615),Vector3(3.24,.34,5.23))]
	if not is_equal_approx(T._footprint(col,slab,true),.5): return false
	col.spans = [AABB(Vector3(0.,-1.63,-.48),Vector3(.48,3.26,.96))]
	if T._footprint(col,slab,true)!=0.: return false
	col.pos.x = -.24
	if not is_equal_approx(T._footprint(col,slab,true),.25): return false
	slab.spans = [AABB(Vector3(-3.24,-.17,-2.615),Vector3(6.48,.17,5.23))]
	if T._footprint(col,slab,true)!=0. or not is_equal_approx(T._footprint(col,slab,false),.5): return false
	var speed := Vector3(3.,-7.,4.)
	var force := T._friction(speed,Vector3.UP,.5,2.,.01)
	if force.y!=0. or force.dot(speed)>=0. or not is_equal_approx(force.length(),2.): return false
	if T._friction(speed,Vector3.UP,.5,0.,.01)!=Vector3.ZERO: return false
	var stop := T._friction(speed,Vector3.UP,.5,5000.,.01)
	return (speed.slide(Vector3.UP)+stop*.005).length()<.0001

func _measure() -> void:
	var t: T = T.new()
	t.individual_bays = true
	t.site_id = T.TRANSFER_OFFICE
	root.add_child(t)
	var peak: float = 0.
	var ok := _check_foot()
	print("FOOT_OVERLAP friction=",ok)
	for tick in 360:
		var lift: float = 0.
		var which: int = -1
		var spin: float = 0.
		for u in t._standing:
			var node: T.FloorFrame.Support = t._standing[u]
			if node.offset.length()>lift:
				lift = node.offset.length()
				which = u.ids[0]
			spin = maxf(spin,node.spin.length())
		peak = maxf(peak,lift)
		if tick<10 or tick%60==0 or t._standing.size()!=244:
			print("REST_TICK n=",tick," fixed=",t._standing.size()," body=",which," shift=",lift," spin=",spin," reserve=",t.reserve," worst=",t.worst," torn=",t.torn_ties)
		if t._standing.size()!=244 or not is_finite(peak) or t.torn_ties>0 or peak>.03:
			ok = false
			break
		await physics_frame
	print("REST_END ok=",ok," peak=",peak)
	t.queue_free()
	await physics_frame
	await physics_frame
	quit(int(not ok))
