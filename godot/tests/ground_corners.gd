extends SceneTree
const T = preload("res://office/tower.gd")
var failed := 0
var checked := 0
var accepted := 0
var error := 0.

func _initialize() -> void:
	call_deferred("_run")

func _run() -> void:
	seed(344567)
	var t := T.new()
	root.add_child(t)
	t.set_physics_process(false)
	t._ground_plane = AABB(Vector3(-4.,-1.,-3.),Vector3(8.,1.,6.))
	var p := T.Part.new()
	p.pos = Vector3(.4,6.2,-.5)
	p.size = Vector3(6.,1.,6.)
	p.plate = T.Plate.new()
	p.plate.grid.resize(25)
	for j in 256:
		if j%16==0:
			p.spans = []
			for i in 36:
				var a := Vector3(i%6-3,-.5,floori(i/6.)-3.)
				if randf()>.3: p.spans.append(AABB(a,Vector3.ONE))
		p.plate.active = (j&1)!=0
		p.fitted = (j&2)!=0
		p.fit_loss = randf_range(0.,.6)
		p.shortening = randf_range(0.,.6)
		p.frame = Transform3D(Basis(Vector3.BACK,randf_range(-.3,.3)),Vector3.UP*randf())
		for i in 25:
			p.plate.grid[i] = Vector3(randf(),randf(),randf())-Vector3.ONE*.5
		var pose := Transform3D(Basis(Vector3.RIGHT,randf_range(-1.,1.)),Vector3.DOWN*randf_range(2.,7.))
		var top := randf_range(.5,3.)
		var rows := t._project_corners(p,pose,top)
		if not rows:
			failed += 1
			break
		var k := int(rows[0].z)
		for box in p.spans:
			for i in 8:
				checked += 1
				var local := p.deformed_point(p.pos+box.get_endpoint(i))
				var point := pose*local
				if point.y>top+.001 or absf(point.x)>4. or absf(point.z)>3.: continue
				accepted += 1
				if k+1>=rows.size():
					failed += 1
					continue
				if local!=rows[k] or point!=rows[k+1]: failed += 1
				error = maxf(error,maxf(local.distance_to(rows[k]),point.distance_to(rows[k+1])))
				k += 2
		if k!=int(rows[0].z)+int(rows[0].y)*2: failed += 1
	print("GROUND_CORNERS calls=",t.native_corner_queries," checked=",checked," accepted=",accepted," max_error=",error," mismatches=",failed)
	var ok := t.native_corner_queries==256 and accepted>0 and failed==0
	t.queue_free()
	await process_frame
	quit(int(not ok))
