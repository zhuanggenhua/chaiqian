extends SceneTree
## godot --path godot --headless --script res://tests/slab_islands.gd
const Volume = preload("res://voxel.gd")
const SIZE := Vector3(6.48,.34,5.23)
var checks := 0
var failures := 0

func check(ok: bool, label: String) -> void:
	checks += 1
	if not ok:
		failures += 1
		push_error(label)

func _slab() -> Volume:
	var grid := Volume.new(SIZE,.172)
	grid.finish = Volume.Finish.SLAB
	return grid

func _address(grid: Volume, cell: Vector3i) -> int:
	return grid._base+cell.x+cell.y*grid._stride.y+cell.z*grid._stride.z

# Independent reference. Flood every occupied voxel through its six
# neighbours and keep the padded addressing used by the source grid.
func _labels(grid: Volume) -> PackedInt32Array:
	var labels := PackedInt32Array()
	labels.resize(grid._solid.size())
	var steps := [1,-1,grid._stride.z,-grid._stride.z,grid._stride.y,-grid._stride.y]
	var group := 0
	var queue := PackedInt32Array()
	queue.resize(grid.count)
	for index in labels.size():
		if not grid._solid[index] or labels[index]: continue
		group += 1
		labels[index] = group
		queue[0] = index
		var length := 1
		var cursor := 0
		while cursor<length:
			var slot := queue[cursor]
			cursor += 1
			for step: int in steps:
				var near := slot+step
				if labels[near] or not grid._solid[near]: continue
				labels[near] = group
				queue[length] = near
				length += 1
	return labels

func _sample_edges(grid: Volume, labels: PackedInt32Array, group: int) -> PackedInt32Array:
	var expected := PackedInt32Array([0,0,0,0])
	for bit in 16:
		var x := floori((bit+.5)*grid._n.x/16.)
		var z := floori((bit+.5)*grid._n.z/16.)
		for y in grid._n.y:
			if labels[_address(grid,Vector3i(0,y,z))]==group: expected[0] |= 1<<bit
			if labels[_address(grid,Vector3i(grid._n.x-1,y,z))]==group: expected[1] |= 1<<bit
			if labels[_address(grid,Vector3i(x,y,0))]==group: expected[2] |= 1<<bit
			if labels[_address(grid,Vector3i(x,y,grid._n.z-1))]==group: expected[3] |= 1<<bit
	return expected

func _audit(grid: Volume) -> Array[Dictionary]:
	var labels := _labels(grid)
	var cached := grid._spans.duplicate()
	var boxes := grid._boxes.duplicate()
	var solid := grid._solid.duplicate()
	var answer := grid.slab_islands()
	check(grid._spans==cached and grid._boxes==boxes and grid._solid==solid,"Read mutated source")
	check(answer.size()==Array(labels).max(),"Unexpected island count")
	var last := grid.count
	var seen := {}
	var total := 0
	var covered := 0.
	for item in answer:
		var count: int = item.count
		check(count>0 and count<=last,"Not sorted by surviving mass")
		last = count
		total += count
		var group := 0
		var exact := {}
		var proxy := {}
		var center := Vector3.ZERO
		var valid := true
		for kind in ["spans","boxes"]:
			var source: Array[AABB] = item[kind]
			var cells: Dictionary = exact if kind=="spans" else proxy
			for box in source:
				if kind=="boxes": covered += box.get_volume()
				var low := Vector3i(((box.position-grid._start)/grid._h).round())
				var high := low+Vector3i((box.size/grid._h).round())
				for y in range(low.y,high.y):
					for z in range(low.z,high.z):
						for x in range(low.x,high.x):
							var cell := Vector3i(x,y,z)
							var index := _address(grid,cell)
							if group==0: group = labels[index]
							if cells.has(index) or not group or labels[index]!=group: valid = false
							cells[index] = true
							if kind=="spans": center += grid._start+(Vector3(cell)+Vector3.ONE*.5)*grid._h
		check(valid and not seen.has(group),"Overlapping boxes, bridged gap or split connected set")
		seen[group] = true
		check(item.boxes.size()<=8 and not proxy.is_empty(),"Missing or excessive collision proxies")
		check(exact.size()==count and (center/count).distance_to(item.center)<.0001,"Mass or centroid")
		check(item.edge==_sample_edges(grid,labels,group),"Edge sample belongs to wrong island")
	check(total==grid.count,"Missing slab volume")
	if boxes:
		for box: AABB in boxes: covered -= box.get_volume()
		check(covered>=-.0001,"Separated proxies cover less than the original compound")
	return answer

func _timing(grid: Volume, phase: String) -> void:
	grid.spans()
	var start := Time.get_ticks_usec()
	for iteration in 100: grid.slab_islands()
	print("ISLAND ",phase," cells=",grid.count," spans=",grid._spans.size()," mean_us=",(Time.get_ticks_usec()-start)/100.)

func _worker(grid: Volume, output: Array[Dictionary]) -> void:
	grid.spans()
	output.assign(grid.slab_islands())

func _initialize() -> void:
	var slab := _slab()
	_audit(slab)
	var a := Vector3(-SIZE.x*.5,0.,-.62)
	var b := Vector3(SIZE.x*.5,0.,.85)
	slab.fracture(a,b,.135,.31,113)
	check(_audit(slab).size()==1,"Partial crack cut off a connected lip")
	_timing(slab,"tip")
	var exposed := slab.slab_islands()
	exposed[0].spans.clear()
	exposed[0].boxes.clear()
	check(slab._spans and slab._boxes,"Published arrays aliased source caches")
	slab.fracture(a,b,.135,1.,113)
	var broken := _audit(slab)
	check(broken.size()>=2,"Through crack left a bridge")
	_timing(slab,"through")
	check(_audit(slab)==broken,"Cached and uncached decomposition differ")
	var worker_answer: Array[Dictionary] = []
	var task := WorkerThreadPool.add_task(_worker.bind(slab.duplicate_grid(),worker_answer))
	slab.carve(Vector3.ZERO,20.)
	WorkerThreadPool.wait_for_task_completion(task)
	check(worker_answer==broken,"Independent cut snapshot lost its connected islands")
	check(_audit(slab).is_empty(),"Ghost shape after full removal")
	# A step in the thickness has only corner contact. One reconnected
	# layer changes the answer even if a top-down projection looks solid.
	for bridge in [false,true]:
		var small := Volume.new(Vector3(2,2,1),1.)
		small.carve(Vector3(-.5,.5,0.),.4)
		if not bridge: small.carve(Vector3(.5,-.5,0.),.4)
		check(_audit(small).size()==(1 if bridge else 2),"Diagonal touch or lost through-thickness bridge")
	for seed_id in 12:
		var sample := Volume.new(SIZE,[.172,.15,.115,.097][seed_id%4])
		sample.finish = Volume.Finish.SLAB
		sample.carve(Vector3(1.23,.36,-.85),.9)
		sample.fracture(a,b,.135,1.,seed_id)
		sample.fracture(Vector3(-.77,0.,-SIZE.z*.5),Vector3(1.21,0.,SIZE.z*.5),.135,1.,seed_id+177)
		sample.spans()
		_audit(sample)
	print("SLAB_ISLANDS checks=",checks," failures=",failures)
	quit(int(failures!=0))
