extends SceneTree
## Fixed-work script cost in isolation. Run pile_test.gd -- --stress for
## the companion test with advancing Jolt contacts, sleep and reactivation.
const Pile = preload("res://office/pile.gd")
const DT := 1./90.
var failures := 0

func _initialize() -> void:
	call_deferred("_run")

func check(ok: bool,message: String) -> void:
	if ok: return
	failures += 1
	push_error(message)

func _inspect_meshes() -> void:
	var full := 0
	var shadow := 0
	var triangles := 0
	for mesh in Pile._rock_meshes:
		check(mesh.shadow_mesh!=null,"Missing welded shadow mesh")
		if not mesh.shadow_mesh: continue
		var a := mesh.surface_get_arrays(0)
		var b := mesh.shadow_mesh.surface_get_arrays(0)
		var x: PackedVector3Array = a[Mesh.ARRAY_VERTEX]
		var y: PackedVector3Array = b[Mesh.ARRAY_VERTEX]
		var ia: PackedInt32Array = a[Mesh.ARRAY_INDEX]
		var ib: PackedInt32Array = b[Mesh.ARRAY_INDEX]
		full += x.size()
		shadow += y.size()
		triangles += ia.size()/3
		check(ia.size()==ib.size(),"Shadow triangle count changed")
		for i in mini(ia.size(),ib.size()):
			check(x[ia[i]]==y[ib[i]],"Silhouette or winding changed")
	check(full>shadow and shadow>0,"No vertex sharing in the depth pass")
	print("PILE_MESH vertices=%d shadow=%d triangles=%d"%[full,shadow,triangles])

func _stats(values: PackedInt64Array) -> String:
	values.sort()
	var n := values.size()
	return "%d/%d/%d"%[values[n/2],values[int(.95*n)],values[int(.99*n)]]

func _case(n: int) -> void:
	var pile := Pile.new()
	root.add_child(pile)
	if n==632: _inspect_meshes()
	pile.set_physics_process(false)
	pile.set_process(false)
	pile._rng.seed = 17
	pile.deposited = n
	for i in n:
		var pos := Vector3(i%20*3.,1.+(i/400)*9.,(i/20)%20*3.)
		pile._spawn(Transform3D(Basis(Vector3.RIGHT,i*.15),pos),Vector3(2.1,.3,1.7),
			i%4,Vector3(1.2,-2.,1.),Vector3(.2,1.2,.08),0,false)
	for j in pile.pool.size():
		var p := pile.pool[j]
		p.contact = j%3==0
		p.contact_speed = (4. if j%2==0 else 6.3) if p.contact else 0.
		p.strength = 24.
		p.age = 1.
	# No await in the sample loop. Jolt velocities remain identical while
	# the production scripts process active contacts and advance overflow.
	var physics := PackedInt64Array()
	var draw := PackedInt64Array()
	for frame in 300:
		var start := Time.get_ticks_usec()
		pile._physics_process(DT)
		var mid := Time.get_ticks_usec()
		pile._process(DT)
		var end := Time.get_ticks_usec()
		if frame>=16:
			physics.append(mid-start)
			draw.append(end-mid)
	check(pile.pool.size()==632 and pile._drift.size()==n-632,"Density fixture changed")
	check(pile.pieces.size()==n and not pile.secondary_count,"Unexpected fixture fracture")
	for p in pile.pool:
		check(is_equal_approx(p.age,1.+300.*DT),"Skipped a body tick")
	for d in pile._drift:
		check(d.frames==300 and d.touched,"Deferred body did not reach the road")
	print("PILE_SCRIPT count=%d median/p95/p99 physics_us=%s draw_us=%s"%[n,_stats(physics),_stats(draw)])
	pile.free()

func _run() -> void:
	_case(632)
	_case(952)
	print("PILE_DENSITY failures=",failures)
	quit(int(failures>0))
