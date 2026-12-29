extends SceneTree
const Frame = preload("res://office/native_frame.gd")
const Tower = preload("res://office/tower.gd")
var failures := 0

func check(valid: bool,label: String) -> void:
	if valid: return
	failures += 1
	push_error(label)

func _initialize() -> void:
	call_deferred("_test")

func _test() -> void:
	var k = Frame.create()
	if not k:
		quit(1)
		return
	# Sixteen disjoint material addresses. Exercise the very last
	# two nodes and their actual edge, including the corner at x=1.
	var rows := PackedVector3Array()
	rows.resize(17)
	rows[0] = Vector3(-20,0,0)
	var layout: PackedVector3Array = k.solve(rows)
	check(layout[0].x==16,"Disjoint graph got compressed")
	_test_moment(k)
	_test_anchors(k)
	for i in 16: check(layout[i+1].x==i,"Carrier alias")
	var spec := PackedVector3Array([Vector3(-19,0,0),Vector3(254,255,509),
		Vector3(6.5,57.43,7.875),Vector3.LEFT,Vector3(254,255,0),Vector3(6.5,1,5.25)])
	k.solve(spec)
	var start := 1+256*13
	var poses := PackedVector3Array()
	poses.resize(1+30*256)
	poses[0] = Vector3(-22,0,0)
	rows.clear()
	rows.resize(start+19)
	rows[0] = Vector3(1./90.,0,-1)
	for id in [254,255]:
		var j := 1+13*int(id)
		var n := 1+4*int(id)
		rows[j] = Vector3.RIGHT
		rows[j+1] = Vector3.UP
		rows[j+2] = Vector3.BACK
		if id==255: rows[j+3] = Vector3.DOWN*.02
		for c in 4: poses[n+c] = rows[j+c]
		rows[j+4] = Vector3(6.5,57.43,7.875)
		rows[j+7] = Vector3(.1,0,0)
		rows[j+12] = Vector3(1,10,0)
	rows[start] = Vector3(-510,1,1)
	rows[start+1] = Vector3(65535,0,0)
	var frame: PackedVector3Array = k.solve(rows)
	check(frame[start+15].x==-1 and frame[0].y>0,"Intact edge created a tear event or did no work")
	var grid: PackedVector3Array = k.solve(poses)
	var index := 1+4*256+254*26+1+18
	check(absf(grid[index].y-grid[index+26].y+.02)<.0001,"Open gap at shared corner")
	# A non-midpoint sample on a joint must agree under rotation.
	var turn := Basis(Vector3.UP,.27)
	var pin := Vector3(6.5,57.43,7.875)
	var origin := pin-turn*pin
	var a := 1+4*255
	poses[a] = turn.x
	poses[a+1] = turn.y
	poses[a+2] = turn.z
	poses[a+3] = origin
	grid = k.solve(poses)
	var first := Tower.Plate.new()
	var other := Tower.Plate.new()
	first.grid = grid.slice(index-18,index+7)
	other.grid = grid.slice(index+8,index+33)
	var mid := pin+Vector3.BACK*1.7
	check(first.project(mid).distance_to(turn*other.project(mid)+origin)<.0001,"Rotated edge opened between its endpoints")
	rows[start] = Vector3(-510,0,0)
	frame = k.solve(rows)
	check(frame[start+15].x==0 and frame[start+16].x==-1 and frame[start+2].y==1,"Tear event chain lost last edge")
	grid = k.solve(poses)
	check(absf(grid[index].y-grid[index+26].y+.02)>.01,"Torn corner rewelded")
	# A normal project build must initialise real occupied sites, not
	# synthetic entries for the holes at the two upper setbacks.
	var t := Tower.new()
	root.add_child(t)
	t.set_physics_process(false)
	check(t.material_network and t.strands>4,"Legacy partition active on native office")
	var mass := 0.
	var seen := {}
	for u in t.units:
		var mask := 0
		mass += u.mass
		for id in u.ids:
			var flag := 1<<t.lanes[id]
			check(not seen.has(id) and t.unit_of[id]==u and not (mask&flag),"Duplicate owner or lane")
			seen[id] = true
			mask |= flag
	check(seen.size()==244 and is_equal_approx(mass,t.fixed.mass),"Lost material or mass")
	print("MATERIAL_NET cells=",seen.size()," carriers=",t.units.size()," max=256 failures=",failures)
	t.queue_free()
	await physics_frame
	quit(int(failures>0))

func _test_moment(k) -> void:
	# Three standing cells, only the highest moves. There is no
	# inter-storey displacement across the lowest joint. Its section
	# must still see the first moment of the roof's vertical load.
	var packet := PackedVector3Array()
	packet.resize(1+256*13)
	packet[0] = Vector3(1./90.,0,0)
	for level in 3:
		var j := 1+level*16*13
		packet[j] = Vector3.RIGHT
		packet[j+1] = Vector3.UP
		packet[j+2] = Vector3.BACK
		packet[j+8] = Vector3.UP*3.6*(level+1)
		packet[j+7] = Vector3(10.,1.,-1)
		packet[j+11] = Vector3(0,4,100)
		packet[j+12] = Vector3(1,10,100.*(3-level))
	for displacement: Vector3 in [Vector3.ZERO,Vector3.LEFT,Vector3.RIGHT,Vector3.FORWARD]:
		for level in 3:
			var j := 1+level*16*13
			packet[j+3] = displacement*.2 if level==2 else Vector3.ZERO
			packet[j+4] = packet[j+8]+packet[j+3]
		var result: PackedVector3Array = k.solve(packet)
		check(absf(result[9].y-20.*displacement.length())<.001,"Remote gravity moment lost or doubled")
		check(result[1+2*16*13+9].z>0. if displacement!=Vector3.ZERO else result[1+2*16*13+9].z==0.,"Incorrect end shear")
		check(result[1+16*13+9].z==0.,"Rigid segment took shear damage")
		var force := Vector3.ZERO
		var moment := Vector3.ZERO
		for level in 3:
			var j := 1+level*16*13
			force += result[j+11]
			moment += result[j+12]+packet[j+4].cross(result[j+11])
		check(force.length()<.01 and moment.length()<.01,"Internal reactions injected a rigid-body kick")

func _test_anchors(k) -> void:
	# Two material cells, one vertical socket. First crack the section,
	# then exhaust the exposed steel and unload to the original position.
	var start := 1+256*13
	var rows := PackedVector3Array()
	rows.resize(start+14)
	rows[0] = Vector3(1./90.,1,0)
	var lower := 1+13*4
	var upper := lower+16*13
	for j: int in [lower,upper]:
		rows[j] = Vector3.RIGHT
		rows[j+1] = Vector3.UP
		rows[j+2] = Vector3.BACK
		rows[j+7] = Vector3(.1,0,0)
		rows[j+8] = Vector3.RIGHT*.01
		rows[j+9] = Vector3.UP*.01
		rows[j+10] = Vector3.BACK*.01
		rows[j+12] = Vector3(1,10,0)
	rows[start] = Vector3(4,20,0)
	rows[start+2] = Vector3(1,1,0)
	rows[start+3] = Vector3.UP
	for gap: float in [.47,1.1,0.]:
		rows[upper+3] = Vector3.UP*gap
		rows[upper+4] = rows[upper+3]
		var r: PackedVector3Array = k.solve(rows)
		if gap==.47:
			check(r[start+2].y>=1 and r[start+2].z==0 and r[upper+11].y<0,"Steel unloaded at concrete failure")
		else:
			check(r[start+2].z>0 and r[upper+11].length()<.001,"Pulled out anchor reattached")
		check((r[upper+11]+r[lower+11]).length()<.001,"Unbalanced tether")
