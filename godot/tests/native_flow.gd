extends SceneTree
## Compare the native diaphragm against the full reference graph,
## including saturated edges that separate nonrectangular islands.
const Native = preload("res://office/native_frame.gd")
const S = preload("res://office/structure.gd")
const Graph = preload("res://office/crack_graph.gd")
var errors := 0
var checks := 0

func check(condition: bool,why: String) -> void:
	checks += 1
	if condition: return
	if errors<5: push_error(why)
	errors += 1

func _initialize() -> void:
	var kernel = Native.create()
	if not kernel:
		quit(1)
		return
	var rng := RandomNumberGenerator.new()
	rng.seed = 37345861
	for sample in 320:
		var floors: Array[S.Part] = []
		var ids: Array[int] = []
		var areas := {}
		var loads := {}
		var cuts := {}
		var rows := PackedVector3Array()
		rows.resize(73)
		rows[0] = Vector3(-11,0,0)
		for i in 16:
			var slab := S.Part.new()
			floors.append(slab)
			if rng.randf()<.11: continue
			ids.append(i)
			var q := (i&2)/2+(i&8)/4
			var base := 9+i*4
			var x := rng.randf()*.44 if rng.randf()>.27 else 0.
			var z := rng.randf()*.44 if rng.randf()>.27 else 0.
			areas[i] = rng.randf() if rng.randf()>.22 else 0.
			loads[i] = rng.randf_range(.025,.85)
			cuts[Vector2i(i,i+1)] = x
			cuts[Vector2i(i,i+4)] = z
			rows[1+q*2].x += loads[i]
			rows[base] = Vector3(q+1,areas[i],loads[i])
			rows[base+2] = Vector3(x,z,0.)
			rows[base+3].z = 1.
		var reference := Graph.solve(ids,floors,areas,loads,cuts)
		var result: PackedVector3Array = kernel.solve(rows)
		check(int(result[0].x)==reference.detach.size(),"component count")
		for i in int(result[0].x):
			check(Graph._ids(0,int(result[12+4*i].x)) in reference.detach,"wrong detached cell set")
		for id in ids:
			var point := result[9+id*4]
			check(absf(reference.margin[id]-point.x)<.00005*maxf(1.,absf(reference.margin[id])),"margin")
			check(absf(reference.capacity[id]-point.z)<.00005 and absf(reference.demand[id]-point.y)<.00005,"force balance")
	var proxy := PackedVector3Array([Vector3(-12,0,-1),Vector3.ZERO,Vector3.RIGHT,Vector3.UP,Vector3.BACK,Vector3(4,1,3)])
	check(kernel.solve(proxy)[0].x==1,"initial commit")
	proxy[0].z = 0
	for i in 2:
		proxy[1].x += .001
		check(kernel.solve(proxy)[0].x==0,"redundant commit")
	proxy[1].x += .0011
	check(kernel.solve(proxy)[0].x==1,"lost cumulative motion")
	proxy[2] = Vector3.RIGHT.rotated(Vector3.UP,.002)
	check(kernel.solve(proxy)[0].x==1,"lost corner motion")
	proxy[0].z = -1
	check(kernel.solve(proxy)[0].x==1,"stale shape after remount")
	# Verify actual PhysicsServer basis layout and centering, not just
	# the solver's internal copy. Leave the test RID outside the space.
	var rid := PhysicsServer3D.body_create()
	var box := BoxShape3D.new()
	PhysicsServer3D.body_add_shape(rid,box.get_rid())
	var frame := Basis(Vector3(1,2,3).normalized(),.62)
	var center := Vector3(3.,4.,9.)
	var batch := PackedVector3Array([Vector3(-12,2,-1),Vector3.ONE,frame.x,frame.y,frame.z,box.size])
	check(kernel.refit_body(rid,center,batch)==1,"missing native submit")
	check(PhysicsServer3D.body_get_shape_transform(rid,0).is_equal_approx(Transform3D(frame,Vector3.ONE-center)),"transposed proxy")
	check(batch[0].x==-12,"caller memory overwritten")
	batch[0].z = 0
	check(kernel.refit_body(rid,center,batch)==0,"unnecessary native submit")
	# The compressed compound has a skipped slot and two voxel
	# boxes sharing a single shortened member. Verify actual RID slots.
	PhysicsServer3D.body_add_shape(rid,box.get_rid())
	PhysicsServer3D.body_add_shape(rid,box.get_rid())
	var grouped_boxes := PackedVector3Array([
		Vector3(-17,2,-1),Vector3(3,0,0),
		Vector3(1,0,0),Vector3.ZERO,Vector3.RIGHT,Vector3.UP,Vector3.BACK,Vector3.ZERO,Vector3.ZERO,Vector3.ONE,
		Vector3(2,1,.5),Vector3(7,3,0),frame.x,frame.y,frame.z,Vector3(4,6,7),
		Vector3(1,6,9),Vector3(1,2,3),Vector3(1,8,9),Vector3(1,2,3)])
	var applied: int = kernel.refit_body(rid,center,grouped_boxes)
	check(applied==((2<<32)|2),"two voxels on one post")
	check(PhysicsServer3D.body_get_shape_transform(rid,0).is_equal_approx(Transform3D(frame,Vector3.ONE-center)),"ignored slot moved")
	for slot in [1,2]:
		var local := Vector3(1,7.25+(2*slot-3)*5./6.,9)
		var expected := Transform3D(frame,frame*local+Vector3(4,6,7)-center)
		check(PhysicsServer3D.body_get_shape_transform(rid,slot).is_equal_approx(expected),"incorrect post shortening")
	grouped_boxes[0].z = 0
	check(kernel.refit_body(rid,center,grouped_boxes)==2<<32,"unchanged compound resubmitted")
	grouped_boxes[10].x = 4
	check(kernel.refit_body(rid,center,grouped_boxes)==-1,"truncated compound accepted")
	PhysicsServer3D.free_rid(rid)
	# Isolate the translational curvature contribution from the two
	# ordinary elastic joints by subtracting independent pair solves.
	var three := PackedVector3Array()
	var base := 1+64*13
	three.resize(base+28)
	three[0] = Vector3(1./90.,2,0)
	var bend := Vector3(.04,-.02,.06)
	var total := Vector3.ZERO
	var moment := Vector3.ZERO
	for i in 3:
		var k := 1+i*52
		three[k] = Vector3.RIGHT
		three[k+1] = Vector3.UP
		three[k+2] = Vector3.BACK
		three[k+3] = bend if i==1 else Vector3.ZERO
		three[k+4] = Vector3(-6.5,1.8+i*3.6,-5.25)+three[k+3]
		three[k+7] = Vector3(.01,0.,0.)
		three[k+8] = Vector3.RIGHT*.001
		three[k+9] = Vector3.UP*.001
		three[k+10] = Vector3.BACK*.001
	for i in 2:
		three[base+i*14] = Vector3(i*4,i*4+4,0)
		three[base+i*14+1] = Vector3(-6.5,3.6*(1+i),-5.25)
		three[base+i*14+2] = Vector3(1.,1.,0.)
	var all: PackedVector3Array = Native.create().solve(three)
	var correction := all[64]
	for i in 2:
		var pair := three.slice(0,base+14)
		pair[0].y = 1.
		for m in 14: pair[base+m] = three[base+14*i+m]
		correction -= Native.create().solve(pair)[64]
	check(correction.dot(bend)<-.01 and absf(correction.y)<.001,"missing shear curvature")
	for i in 3:
		var k := 1+i*52
		total += all[k+11]
		moment += all[k+12]+three[k+4].cross(all[k+11])
	print("MOMENT ",moment," F ",total," shift ",correction)
	check(total.length()<.01 and moment.length()<.1,"curvature momentum")
	# Loading the same crushed joint again does no further plastic work.
	var axial := three.slice(0,base+14)
	axial[0].y = 1
	axial[56] = Vector3.DOWN*.245
	var plastic = Native.create()
	var first: PackedVector3Array = plastic.solve(axial)
	var repeat: PackedVector3Array = plastic.solve(axial)
	check(first[base+12].y>0 and repeat[base+12].y==0,"compression work counted twice")
	# Compare native edge assembly with a preassembled shifted hinge.
	for bits in [0,1,2,3]:
		var raw := axial.slice(0,base)
		raw.resize(base+19)
		raw[0] = Vector3(1./90.,0,-1)
		raw[56] = Vector3(.05,-.02,.01)
		raw[base] = Vector3(0,4,0)
		raw[base+1] = Vector3(0,3.6,0)
		raw[base+2] = Vector3(.8,.75,1)
		raw[base+3] = Vector3.RIGHT
		raw[base+4] = Vector3(100,100,255)
		raw[base+17] = Vector3(1,2,1.65)
		raw[base+18] = Vector3(6.5,bits,5.25)
		var compact := raw.slice(0,base+14)
		compact[0].z = 1
		compact[base+4] = Vector3(.375,50.,float(bits))
		compact[base+13] = raw[base+17]
		var point := Vector3(0,3.6,-5.25*.25)
		for i in 2:
			var frame_i := Basis(Vector3.BACK,.018*(i+1)) if bits&(1<<i) else Basis.IDENTITY
			for j in 3:
				raw[base+5+i*6+j] = frame_i[j]
				compact[base+5+i*3+j] = frame_i[j]
			compact[base+1+i] = frame_i*point
			if bits&(1<<i):
				var w := Vector3(.3,.02,.1)
				raw[base+10+6*i] = w
				compact[base+11] += w.cross(frame_i*raw[base+1])*(1 if i==0 else -1)
				compact[base+12] += w*(1 if i==0 else -1)
		var packed: PackedVector3Array = Native.create().solve(raw)
		var assembled: PackedVector3Array = Native.create().solve(compact)
		var cached = Native.create()
		cached.solve(PackedVector3Array([Vector3(-19,0,0),raw[base],raw[base+1],raw[base+3],raw[base+17],Vector3(6.5,1,5.25)]))
		var live := raw.duplicate()
		live[13] = Vector3(15,100,0)
		live[65] = Vector3(15,100,0)
		live[base] = Vector3(-1,.8,.75)
		live[base+1] = Vector3(255,bits,0)
		for j in [2,3,4,17,18]: live[base+j] = Vector3.ZERO
		var hydrated: PackedVector3Array = cached.solve(live)
		live[13] = Vector3.ZERO
		check(cached.solve(live)[base+18].x<0.,"stale owner supplied a reaction")
		for j in [12,13,64,65,base,base+1,base+2,base+9,base+10]:
			check(hydrated[j].is_equal_approx(packed[j]),"cached geometry parity %d/%d"%[bits,j])
			check(packed[j].is_equal_approx(assembled[j]),"section parity %d/%d"%[bits,j])
	# Probes share a material snapshot only within a synchronous batch.
	# Exercise arbitrary axes, interpenetrating boxes, inner origins and
	# clipped endpoints against Godot's own analytical ray test.
	var probe_batch := S.RaySet.new()
	var boxes: Array[AABB] = []
	for i in 40:
		var point := Vector3(rng.randf_range(-5,5),rng.randf_range(-5,5),rng.randf_range(-5,5))
		var probe_frame := Transform3D(Basis.from_euler(Vector3(rng.randf(),rng.randf(),rng.randf())),point)
		var probe_box := AABB(-Vector3.ONE,2.*Vector3.ONE)
		probe_batch.add(probe_frame,probe_box)
		boxes.append(probe_box)
	for i in 320:
		var origin := Vector3(rng.randf_range(-7,7),rng.randf_range(-7,7),rng.randf_range(-7,7))
		var dir := Vector3(rng.randf()-.5,rng.randf()-.5,rng.randf()-.5).normalized()
		var closest := rng.randf_range(.25,16.)
		var result := probe_batch.query(kernel,origin,dir,closest,true)
		var sorted_hits := probe_batch.query(kernel,origin,dir,closest)
		var last := -1.
		var expected := -1
		for j in int(sorted_hits[0].x):
			var entry := sorted_hits[j+1].y
			check(entry>=last and entry<=closest,"front-to-back bound")
			last = entry
		for j in boxes.size():
			var inv := probe_batch.poses[j].affine_inverse()
			var eye := inv*origin
			if boxes[j].has_point(eye): continue
			var at = boxes[j].intersects_ray(eye,inv.basis*dir)
			if at!=null and eye.distance_to(at)<closest:
				closest = eye.distance_to(at)
				expected = j
		check((int(result[1].x) if result[0].x else -1)==expected,"nearest loose fragment")
		if expected>=0:
			check((probe_batch.poses[expected]*result[2]).distance_to(origin+dir*closest)<.0001,"local contact transform")
	print("NATIVE_FLOW checks=",checks," failures=",errors)
	quit(int(errors>0))
