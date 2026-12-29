extends SceneTree
## Run with --headless --path godot --script res://tests/native_cut.gd
## Append -- --bench-cut for alternating measurements on the same office.
const Tower = preload("res://office/tower.gd")
const Native = preload("res://office/native_frame.gd")
const Volume = preload("res://voxel.gd")
var checks := 0
var failures := 0

func check(ok: bool,label: String) -> void:
	checks += 1
	if ok: return
	failures += 1
	if failures<=6: push_error(label)

func _initialize() -> void:
	call_deferred("_run")

func _run() -> void:
	var k = Native.create()
	if not k:
		quit(1)
		return
	# Re-cutting a void can never produce another coarse piece. Hold
	# the original grid unchanged, as collision queries still own it.
	for kind in [0,1]:
		var part := Tower.Part.new()
		part.role = kind
		part.size = Vector3(.71,3.6,.77) if not kind else Vector3(6.34,.28,5.35)
		part.material = Tower.Surface.CONCRETE
		var pitch := .09 if not kind else .15
		for cutting in [1.85,2.6]:
			var job := Tower.Cut.new()
			job.p = part
			job.mesher = k
			job.recover = true
			job.radius = cutting
			check(job.stamp(pitch),"Coarse cut failed")
			job.keep_core()
			check(job.coarse.size()==int(not part.vox),"Missing or duplicated coarse piece")
			for chunk in job.coarse:
				check(AABB(-part.size*.5,part.size).grow(.00001).encloses(chunk),"Fragment outside part")
				check(chunk.get_volume()<=part.size.x*part.size.y*part.size.z*(1.-job.grid.fraction),"Unaccounted fragment volume")
			part.vox = job.grid
	var rng := RandomNumberGenerator.new()
	rng.seed = 23451
	for role in 4:
		for j in 40:
			var p := Tower.Part.new()
			p.size = [Vector3(.71,3.6,.77),Vector3(6.34,.28,5.35),Vector3(3.42,2.71,.09),Vector3(.19,3.6,2.35)][role]
			p.role = role
			p.material = Tower.Surface.GLASS if role==2 else Tower.Surface.CONCRETE
			var pitch := .09 if role==0 else (.15 if role==1 else .12)
			if j%2: pitch *= .65
			var ref := Volume.new(p.size,pitch)
			if role==0: ref.finish = Volume.Finish.POST
			if role==1: ref.finish = Volume.Finish.SLAB
			ref.framed_glass = role==2
			for pass_id in 4:
				var job := Tower.Cut.new()
				job.mesher = k
				job.radius = rng.randf_range(.14,1.1) if pass_id!=3 else 8.1
				job.origin = p.size*Vector3(rng.randf()-.5,rng.randf()-.5,rng.randf()-.5)
				job.p = p
				var snapshot := p.vox._solid if p.vox else PackedByteArray()
				var deleted := ref.carve(job.origin,job.radius)
				var label := "%d/%d/%d "%[role,j,pass_id]
				check(job.stamp(pitch),label+"kernel did not accept a sphere")
				check(deleted==job.deleted,label+"deleted cells")
				check(not p.vox or p.vox._solid==snapshot,label+"edited the published grid")
				if not deleted or not job.grid: continue
				var g := job.grid
				check(g._solid==ref._solid,label+"occupancy")
				check(g.count==ref.count and g.fraction==ref.fraction and g.bearing==ref.bearing,label+"bearing")
				check(g.spans()==ref.spans(),label+"query spans")
				check(g.boxes()==ref.boxes(),label+"collision proxies")
				if not g.count: break
				check(g._straight==ref._straight and g._layers==ref._layers and g._punctured==ref._punctured,label+"load path")
				check(g._bounds_min==ref._bounds_min and g._bounds_max==ref._bounds_max,label+"damage bounds")
				if role==1:
					var groups := ref.slab_islands()
					check(g.slab_islands()==groups,label+"slab components")
					check((not job.rim.is_empty())==(groups.size()==1),label+"slab fast path")
					if job.rim:
						check(job.rim==groups[0].edge,label+"extreme fibres")
						check(job.centroid.distance_squared_to(groups[0].center)<1.e-10,label+"first moment")
				p.vox = g
	_wing_recut(k)
	if "--bench-cut" in OS.get_cmdline_user_args() and not failures: await _benchmark(k,1)
	if "--bench-cut-pair" in OS.get_cmdline_user_args() and not failures: await _benchmark(k,2)
	print("NATIVE_CUT checks=",checks," failures=",failures)
	quit(int(failures>0))

func _wing_recut(k) -> void:
	var p := Tower.Part.new()
	p.size = Vector3(6.,.4,4.)
	p.role = 1
	var source := Volume.new(p.size,.2)
	source.finish = Volume.Finish.SLAB
	p.vox = Tower.Web.subset(source,[AABB(-p.size*.5,Vector3(3.,.4,4.))])
	var before := p.vox._solid.duplicate()
	var ref: Volume = p.vox.duplicate_grid()
	var job := Tower.Cut.new()
	job.mesher = k
	job.p = p
	job.origin = Vector3(-1.55,0,.26)
	job.radius = .37
	var n := ref.carve(job.origin,job.radius)
	check(job.stamp(.2) and job.deleted==n and n>0,"wing recut count")
	if not job.grid: return
	check(job.grid.spans()==ref.spans() and job.grid.boxes()==ref.boxes(),"wing recut spans and contact boxes")
	check(job.grid.slab_islands()==ref.slab_islands(),"wing recut slab components")
	check(p.vox._solid==before,"wing recut overwrote live grid")
	check(job.grid._bounds_min==ref._bounds_min and job.grid._bounds_max==ref._bounds_max and job.grid._punctured==ref._punctured,"wing recut envelope")

func _benchmark(k,count: int) -> void:
	var baseline: Array[int] = []
	var candidate: Array[int] = []
	var expected := []
	for i in 24:
		var towers: Array[Tower] = []
		var points: Array[Vector3] = []
		var use_native := (i%4) in [0,3]
		for lane in count:
			var t := Tower.new()
			t.position = Vector3(48.*lane,0.,0.)
			root.add_child(t)
			t.set_physics_process(false)
			t.surface_kernel = k
			t.native_cuts = use_native
			t.fixed_commit = true
			towers.append(t)
			var sign_z := -1. if lane else 1.
			var hit := t.ray(Vector3(-9.2,5.24,-11.3*sign_z),Vector3.BACK*sign_z)
			points.append(hit.at)
		var start := Time.get_ticks_usec()
		var edits := PackedInt32Array()
		for lane in count:
			var t := towers[lane]
			var submitted := t.request_cut(points[lane],8.1)
			check(submitted,"Missing initial cut")
			edits.append(t._edits.size())
			# Force same-frame backpressure for both paths, independent of
			# render cadence. This benchmark measures the whole worker job.
			t._submitted_at -= 1
		for t in towers: t.finish_cut()
		var elapsed := Time.get_ticks_usec()-start
		var geometry := []
		var wait := 0
		var submit := 0
		var refresh := 0
		for lane in count:
			var t := towers[lane]
			var slots := 0
			var faces := 0
			var boxes := 0
			for p in t.parts:
				if p.patch:
					slots += 1
					boxes += p.shapes.size()
					for surface in p.patch.mesh.get_surface_count():
						faces += p.patch.mesh.surface_get_array_index_len(surface)/3
			geometry.append([t.removed,t.edited,edits[lane],slots,faces,boxes,t.cut_volume])
			if t.native_cuts: check(t.cut_native_count==edits[lane],"Not all spheres native")
			wait += t.cut_wait_us
			submit += t.cut_apply_us
			refresh += t.cut_weigh_us
			t.free()
		if i==0: expected=geometry
		check(expected==geometry,"Office cut changed: "+str(geometry))
		if i>=4: (candidate if use_native else baseline).append(elapsed)
		print("CUT_SAMPLE i=",i," native=",use_native," usec=",elapsed," wait=",wait," submit=",submit," refresh=",refresh," geometry=",geometry)
		await process_frame
	baseline.sort()
	candidate.sort()
	print("CUT_MEDIAN_US old=",(baseline[4]+baseline[5])*.5," new=",(candidate[4]+candidate[5])*.5)
