extends SceneTree
const Grid = preload("res://voxel.gd")
const Native = preload("res://office/native_frame.gd")
var tests := 0
var failures := 0
var biggest := 0.
func check(ok: bool,why: String) -> void:
	tests += 1
	if ok: return
	if failures<5: push_error(why)
	failures += 1

func compare(a: Array,b: Array,what: String) -> void:
	check(a.size()==b.size(),what+" surface")
	if not a or not b: return
	check(a[Mesh.ARRAY_INDEX]==b[Mesh.ARRAY_INDEX],what+" topology")
	for i in [Mesh.ARRAY_VERTEX,Mesh.ARRAY_NORMAL,Mesh.ARRAY_TEX_UV,Mesh.ARRAY_TEX_UV2]:
		if a[i]==null:
			check(b[i]==null,what+" optional channel")
			continue
		check(a[i].size()==b[i].size(),what+" count")
		if a[i].size()!=b[i].size(): continue
		var largest := 0.
		for j in a[i].size():
			largest = maxf(largest,a[i][j].distance_to(b[i][j]))
		biggest = maxf(biggest,largest)
		check(largest<.0001,what+" channel %d max %s"%[i,largest])

func _concrete_seam(k) -> void:
	# A deliberately planar input has no staircase or carve jitter to
	# disguise a planar surface. Both daughters still need matching lips.
	var web = preload("res://office/slab_web.gd")
	var slab := Grid.new(Vector3(4.,.4,2.),.1)
	slab.finish = Grid.Finish.SLAB
	var lips: Array[Dictionary] = []
	for half in 2:
		var box := AABB(slab._start+Vector3.RIGHT*2.*half,Vector3(2.,.4,2.))
		var piece: Grid = web.subset(slab,[box])
		check(piece.prepare_native(k),"Planar fracture rejected")
		var lip := {}
		var low := INF
		var high := -INF
		var cut: PackedVector3Array = piece._cut[Mesh.ARRAY_VERTEX]
		var detail: PackedVector2Array = piece._cut[Mesh.ARRAY_TEX_UV2]
		for i in cut.size():
			if detail[i].y>1.5: continue
			lip[cut[i]] = true
			low = minf(low,cut[i].x)
			high = maxf(high,cut[i].x)
		check(high-low>.022 and high-low<.042,"Missing chips or excessive deviation from collision surface")
		var skin: PackedVector3Array = piece._skin[Mesh.ARRAY_VERTEX]
		var flags: PackedVector2Array = piece._skin[Mesh.ARRAY_TEX_UV2]
		var open := 0
		for i in skin.size():
			if flags[i].x>.5 and not lip.has(skin[i]):
				# Arithmetic order can differ for adjacent face axes.
				var common := false
				for candidate: Vector3 in lip:
					if candidate.distance_squared_to(skin[i])<1.e-10:
						common = true
						break
				if not common: open += 1
		check(open==0,"Exterior facing detached from concrete section")
		lips.append(lip)
	check(lips[0]==lips[1],"Opposite sides of the same seam no longer fit")

func _initialize() -> void:
	var k = Native.create()
	if not k:
		quit(1)
		return
	check(k.surface(PackedByteArray([0])).is_empty(),"invalid packet")
	_concrete_seam(k)
	var rng := RandomNumberGenerator.new()
	rng.seed = 62319
	for f in 4:
		var size: Vector3 = [Vector3(2.5,3.,.09),Vector3(3.,2.5,.27),Vector3(.74,3.2,.74),Vector3(6.48,.34,5.23)][f]
		for i in 12:
			var grid := Grid.new(size,.11)
			grid.finish = f as Grid.Finish
			if i%2==0: grid.carve(size*Vector3(rng.randf()-.5,rng.randf()-.5,rng.randf()-.5),rng.randf_range(.35,.97))
			else: grid.fracture(-size*.44,size*.38,.14,.82,i*73)
			if grid.count==0 or grid.count==grid._total: continue
			var candidate: Grid = grid.duplicate_grid()
			check(candidate.prepare_native(k),"native rejected valid member")
			grid.prepare_mesh()
			var label := "%s/%s "%[f,i]
			compare(grid._skin,candidate._skin,label+"skin")
			compare(grid._cut,candidate._cut,label+"cut")
	print("NATIVE_SURFACE checks=",tests," max_error=",biggest," failures=",failures)
	quit(int(failures>0))
