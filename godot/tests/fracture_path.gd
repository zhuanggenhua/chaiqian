extends SceneTree
## godot --path godot --headless --script res://tests/fracture_path.gd
const Volume = preload("res://voxel.gd")
const SIZE := Vector3(6.48,.34,5.23)
const START := Vector3(-3.24,0.,-.15)
const END := Vector3(3.24,0.,.15)
var checks := 0
var failures := 0

func check(ok: bool,label: String) -> void:
	checks += 1
	if not ok:
		failures += 1
		push_error(label)

func _slab() -> Volume:
	var p := Volume.new(SIZE,.15)
	p.finish = Volume.Finish.SLAB
	return p

func _worker(p: Volume) -> void:
	p.fracture(START,END,.16,1.,113,1)
	p.spans()
	p.prepare_mesh()

func _path() -> void:
	var p := _slab()
	var original := p.count
	var before := p.spans()
	var mesh := p.mesh()
	check(p.fracture(START,END,.16,0.,113)==0 and p.count==original,"No travel removed matter")
	check(p.fracture(START,END,.16,.4,113,-2)==0,"Invalid axis accepted")
	check(p.fracture(START,END,.16,NAN,113)==0,"Non-finite advance")
	check(p.fracture(START,START,.16,1.,113)==0,"Empty path")
	var first := p.fracture(START,END,.16,.32,113)
	check(first>0 and p.count==original-first,"First opening did not remove a measured volume")
	check(p.ray(START+Vector3.UP,Vector3.DOWN)<0.,"Crack did not penetrate depth")
	check(p.ray(END+Vector3.UP,Vector3.DOWN)>0.,"Crack ran ahead of the tip")
	check(mesh.get_surface_count()==1 and p.mesh().get_surface_count()==2,"Staged cut left stale surfaces")
	check(before.size()==1 and p.spans().size()>1,"Old shape snapshot mutated")
	check(p.fracture(START,END,.16,.32,113)==0,"Repaid a previous cut")
	var copy: Volume = p.duplicate_grid()
	check(copy._skin.is_empty() and copy._cut.is_empty() and copy._spans.is_empty() and copy._boxes.is_empty(),"Carried mutable mesh snapshot")
	check(copy.count==p.count and copy._solid==p._solid and copy.finish==p.finish and copy.fraction==p.fraction,"Lost voxel metadata")
	var clone_worker := WorkerThreadPool.add_task(_worker.bind(copy))
	for i in 20:
		check(p.ray(END+Vector3.UP,Vector3.DOWN)>0.,"Editing the worker copy changed a live query")
	WorkerThreadPool.wait_for_task_completion(clone_worker)
	check(p.count==original-first and p.ray(END+Vector3.UP,Vector3.DOWN)>0.,"Detached worker changed source grid")
	var second := p.fracture(START,END,.16,.69,113)
	var third := p.fracture(START,END,.16,1.,113)
	check(copy._solid==p._solid and copy._layers==p._layers and copy._punctured==p._punctured and copy._straight==p._straight,"Detached worker lost history")
	check(second>0 and third>0 and p.count==original-first-second-third,"Propagation or volume mismatch")
	check(p.fracture(START,END,.16,.15,113)==0,"Damage on a receding tip")
	var full := _slab()
	var id := WorkerThreadPool.add_task(_worker.bind(full))
	WorkerThreadPool.wait_for_task_completion(id)
	check(full._solid==p._solid and full._layers==p._layers and full.bearing==p.bearing,"Worker and sequential paths differ")
	var variation := _slab()
	variation.fracture(START,END,.16,1.,114)
	check(variation._solid!=p._solid,"Unrelated members share one path")
	# Every sampled section has a through-gap, the centreline changes
	# course and some cuts have two disjoint branches in a single row.
	var fork := false
	var low := INF
	var high := -INF
	var complete := true
	for x in p._n.x:
		var in_gap := false
		var intervals := 0
		var width := 0
		var sum := 0.
		for z in p._n.z:
			var pt := p._start+p._h*Vector3(x+.5,.5,z+.5)
			var cut := p.ray(pt+Vector3.UP,Vector3.DOWN)<0.
			if cut:
				sum += pt.z
				width += 1
				if not in_gap: intervals += 1
			in_gap = cut
		if width==0: complete = false
		fork = fork or intervals>=2
		low = minf(low,sum/maxi(1,width))
		high = maxf(high,sum/maxi(1,width))
	check(complete,"Gap in a fully developed crack")
	check(fork and high-low>.5,"Expected an uneven branched crack")
	var total := 0.
	for span in p.spans(): total += span.get_volume()
	check(absf(total-SIZE.x*SIZE.y*SIZE.z*p.fraction)<.0001,"Proxy accounting lost material")
	var coverage := 0.
	for box in p.boxes(): coverage += box.get_volume()
	check(coverage>total*.8 and p.boxes().size()<=8,"Compound lost too much intact area")
	var removed := p.carve(Vector3.UP*.11,.72)
	check(removed>0 and full.carve(Vector3.UP*.11,.72)==removed,"Follow-up hit on the crack")
	var other := _slab()
	other.carve(Vector3.UP*.11,.72)
	other.fracture(START,END,.16,1.,113)
	check(other._solid==p._solid and other.count==p.count,"Existing opening appeared solid again")
	print("SLAB stages=",Vector3i(first,second,third)," fork=",fork," variation=",high-low," coverage=",coverage/total)

func _lips() -> void:
	for i in 8:
		var grid := _slab()
		var a := Vector3(0.,.17,-2.615) if i&1 else START
		var b := Vector3(.50,.17,2.615) if i&1 else END
		grid.carve(a*.7,.38)
		grid.fracture(a,b,.185,1.,i)
		var clear := true
		var shapes := grid.boxes()
		for j in shapes.size():
			var box := shapes[j]
			for k in j:
				if shapes[k].intersects(box.grow(-.0001)): clear = false
			var lo := Vector3i(((box.position-grid._start)/grid._h).round())
			var hi := Vector3i(((box.end-grid._start)/grid._h).round())
			for y in range(lo.y,hi.y):
				for z in range(lo.z,hi.z):
					for x in range(lo.x,hi.x):
						if not grid._solid[grid._base+y*grid._stride.y+z*grid._stride.z+x]: clear = false
		check(clear and shapes.size()<=8 and not shapes.is_empty(),"Compound crossed a torn lip or overlapped")

func _members() -> void:
	var column := Volume.new(Vector3(.69,3.26,.69),.09)
	column.finish = Volume.Finish.POST
	var a := Vector3(-.345,0.,0.)
	var b := Vector3(.345,.12,0.)
	column.fracture(a,b,.08,.29,342,2)
	check(column.bearing>0. and column.bearing<1.,"Partial section must retain a load path")
	column.fracture(a,b,.08,1.,342,2)
	check(column.bearing==0. and column.fraction>.70,"Severed column still transmitting load")
	var pane := Volume.new(Vector3(.08,2.8,5.07),.12)
	pane.framed_glass = true
	var left := Vector3(.04,1.4,-1.)
	var right := Vector3(.04,-1.4,1.)
	var removed := pane.fracture(left,right,.12,.5,71)
	check(removed>0 and pane.ray(left+Vector3.RIGHT,Vector3.LEFT)<0.,"Vertical glazing was not cut")
	check(pane.ray(right+Vector3.RIGHT,Vector3.LEFT)>0.,"Whole window disappeared on first hit")
	check(pane.fracture(left,right,.12,1.,71)>0 and pane.loose.is_empty(),"Glass debris classified as bricks")

func _initialize() -> void:
	_path()
	_lips()
	_members()
	print("FRACTURE_PATH checks=",checks," failures=",failures)
	quit(int(failures>0))
