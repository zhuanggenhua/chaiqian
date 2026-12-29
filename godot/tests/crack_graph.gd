extends SceneTree
## godot --path godot --headless --script res://tests/crack_graph.gd
const Graph = preload("res://office/crack_graph.gd")
const Grid = preload("res://voxel.gd")
var checks := 0
var failures := 0

class Slab:
	var alive := true
	var rim := PackedInt32Array()

func check(ok: bool,label: String) -> void:
	checks += 1
	if not ok:
		failures += 1
		push_error(label)

func _whole(floors: Array) -> void:
	var ids: Array[int] = []
	var seats := {}
	var loads := {}
	for i in range(112,128):
		ids.append(i)
		seats[i] = 1.
		loads[i] = .6
	var whole := Graph.solve(ids,floors,seats,loads)
	check(whole.groups==[PackedInt32Array(ids)] and whole.keep==whole.groups and not whole.detach,
		"An intact storey was split at its old quadrant boundaries")
	check(is_equal_approx(whole.margin[112],.4) and whole.capacity[127]==16.,"Unbalanced intact storey")
	var cuts := {}
	for i in 4:
		cuts[Vector2i(113+4*i,114+4*i)] = 0.
		cuts[Vector2i(116+i,120+i)] = 0.
	for id in [112,113,116,117]: seats[id] = 0.
	var quarter := Graph.solve(ids,floors,seats,loads,cuts)
	check(quarter.groups.size()==4 and quarter.keep.size()==3,"Cut edges were silently reconnected")
	check(quarter.detach==[PackedInt32Array([112,113,116,117])],"Detached unsupported quarter incorrectly")
	check(quarter.capacity[116]==0. and quarter.margin[116]<0.,"Unsupported group retained credit")
	ids.reverse()
	check(Graph.solve(ids,floors,seats,loads,cuts)==quarter,"Traversal order changed partition")
	# The stepped footprint leaves a seam between *consecutive* ids.
	var wrap := Graph.solve([115,116],floors,seats,loads)
	check(wrap.groups.size()==2 and wrap.detach==[PackedInt32Array([116])],"Row wrap joined distant slabs")
	check(not Graph.solve([],floors,{},{}).groups,"Empty graph")
	check(not Graph.solve([-1,999],floors,{},{}).groups,"Invalid id dereferenced")
	var clone := floors.duplicate()
	clone[113] = null
	var post := Graph.solve([112,113,114],clone,{113:1.,114:1.},{112:.1,113:.2})
	check(post.groups.size()==3 and post.detach==[PackedInt32Array([112])],"Remnant post lent lateral capacity")

func _edge(floors: Array) -> void:
	var slab := Grid.new(Vector3(6.48,.34,5.23),.172)
	slab.finish = Grid.Finish.SLAB
	slab.fracture(Vector3(-3.24,0.,-.35),Vector3(3.24,0.,.27),.14,1.,77)
	var islands := slab.slab_islands()
	check(islands.size()>=2,"Missing diagonal voxel separation")
	var a = floors[113]
	var b = floors[114]
	a.rim = islands[0].edge
	b.rim = PackedInt32Array([65535 ^ a.rim[1],65535,65535,65535])
	var separate := Graph.solve([113,114],floors,{113:1.},{113:.3,114:.2})
	check(separate.groups.size()==2 and separate.detach==[PackedInt32Array([114])],
		"Nonoverlapping edge samples carried load")
	b.rim[0] = a.rim[1]
	var joined := Graph.solve([113,114],floors,{113:1.},{113:.3,114:.2})
	check(joined.groups.size()==1 and not joined.detach,"Matching rim samples did not transfer spare reaction")
	a.rim = PackedInt32Array()
	b.rim = PackedInt32Array()
	b.alive = false
	check(Graph.solve([113,114],floors,{113:1.},{114:.2}).groups.size()==2,"Removed panel still transferred force")
	b.alive = true

func _bottleneck(floors: Array) -> void:
	var ids := [113,114,115]
	var seats := {113:1.}
	var loads := {113:.3,114:.24,115:.26}
	var neck := {Vector2i(113,114):.25}
	var result := Graph.solve(ids,floors,seats,loads,neck)
	check(result.groups.size()==1 and result.detach==[PackedInt32Array([114,115])]
		and result.keep==[PackedInt32Array([113])],"Narrow neck either bridged or dropped its support")
	check(result.capacity[114]==.25 and result.demand[115]==.5 and result.margin[115]<0.,
		"Deficient side did not respect the shared edge budget")
	check(not Graph.solve(ids,floors,seats,loads).detach,"Unrestricted section lost support")
	var total := Graph.solve(ids,floors,{113:.4},loads)
	check(total.detach==total.groups and total.margin[115]<0.,"Full group overload ignored")
	var loop := Graph.solve([112,113,116,117],floors,{112:1.},{117:.7},
		{Vector2i(112,113):.4,Vector2i(112,116):.4})
	check(not loop.detach,"Two routes around a damaged slab failed to combine")

func _enumerate(floors: Array) -> void:
	# Check each possible cut of the staggered centre against a brute-force
	# pressure balance. The minimum deficient set is the intersection of
	# all equally limiting cuts. These cells straddle all four quadrants.
	var ids := [113,117,118,119,121,122]
	var rng := RandomNumberGenerator.new()
	rng.seed = 7531
	var edges: Array[Vector2i] = []
	for i in ids.size():
		for j in range(i+1,ids.size()):
			var step: int = ids[j]-ids[i]
			if step==4 or (step==1 and ids[i]%4!=3): edges.append(Vector2i(i,j))
	for trial in 100:
		var seats := {}
		var loads := {}
		var cuts := {}
		for id in ids:
			seats[id] = rng.randi_range(0,8)/8.
			loads[id] = rng.randi_range(1,8)/8.
		for pair in edges:
			cuts[Vector2i(ids[pair.x],ids[pair.y])] = rng.randi_range(0,8)/8.
		var worst := 0.
		var failing := 0
		for mask in 1<<ids.size():
			var deficit := 0.
			for i in ids.size():
				if mask & (1<<i): deficit += loads[ids[i]]-seats[ids[i]]
			for pair in edges:
				if ((mask>>pair.x)^(mask>>pair.y)) & 1:
					deficit -= cuts[Vector2i(ids[pair.x],ids[pair.y])]
			if deficit>worst:
				worst = deficit
				failing = mask
			elif deficit==worst:
				failing &= mask
		var result := Graph.solve(ids,floors,seats,loads,cuts)
		var found := 0
		for group in result.detach:
			for id in group: found |= 1<<ids.find(id)
		check(found==failing,"Pressure mismatch in case %d, expected %d, found %d"%[trial,failing,found])
		var coverage := 0
		for group in result.keep+result.detach:
			for id in group: coverage += 1<<ids.find(id)
		check(coverage==(1<<ids.size())-1,"Missing or duplicated members")

func _timing(floors: Array) -> void:
	var ids := range(112,128)
	var seats := {}
	var loads := {}
	for id in ids:
		seats[id] = 1.
		loads[id] = .5
	for count in [0,3,7]:
		for i in count: seats[ids[i]] = 0.
		var begin := Time.get_ticks_usec()
		for i in 250: Graph.solve(ids,floors,seats,loads)
		print("CRACK_GRAPH missing=",count," mean_us=",(Time.get_ticks_usec()-begin)/250.)

func _initialize() -> void:
	var floors: Array = []
	floors.resize(256)
	for i in range(112,128): floors[i] = Slab.new()
	_whole(floors)
	_edge(floors)
	_bottleneck(floors)
	_enumerate(floors)
	_timing(floors)
	print("CRACK_GRAPH checks=",checks," failures=",failures)
	quit(int(failures!=0))
