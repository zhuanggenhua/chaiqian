extends MultiMeshInstance3D
## Non-physical fines clinging to exposed faces of a *settled* plate.
## The parent piece owns the slots, including across a second impact.
const LIMIT := 6144
const S = preload("res://office/structure.gd")
var structure: S
var cursor := 0
var resting := {}
var pending: Array[int] = []
var cells := {}
var holes: Array[int] = []
var rng := RandomNumberGenerator.new()

func _ready() -> void:
	var material := StandardMaterial3D.new()
	material.vertex_color_use_as_albedo = true
	material.roughness = .96
	material.cull_mode = BaseMaterial3D.CULL_DISABLED
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	st.set_material(material)
	var rim := [Vector3(-.45,.09,-.17),Vector3(-.19,.19,-.51),Vector3(.42,.07,-.36),
		Vector3(.52,.05,.14),Vector3(.11,.15,.47),Vector3(-.36,.12,.29)]
	for i in 6:
		var a: Vector3 = rim[i]
		var b: Vector3 = rim[(i+1)%6]
		# Flat load face with angular shoulders, not a double pyramid.
		var c := b*.57+Vector3(.11,.57,.03)
		var d := a*.57+Vector3(.11,.57,.03)
		for p: Vector3 in [a,b,c,c,d,a,d,c,Vector3(.09,.68,.01),b,a,Vector3(-.09,-.27,.05)]:
			var light := clampf(.63+p.y*.72,.42,1.)
			st.set_color(Color(light,light,light))
			st.add_vertex(p)
	st.generate_normals()
	multimesh = MultiMesh.new()
	multimesh.transform_format = MultiMesh.TRANSFORM_3D
	multimesh.use_colors = true
	multimesh.mesh = st.commit()
	multimesh.instance_count = LIMIT
	multimesh.visible_instance_count = 0
	structure = get_parent() as S
	if structure and structure.village: structure = null
	set_process(structure!=null)

func attached(p: RigidBody3D) -> void:
	if p.material==2 or absf(p.basis.y.y)<.63: return
	pending.append(p.get_instance_id())
	set_process(true)

func detached(p: RigidBody3D) -> void:
	var id := p.get_instance_id()
	pending.erase(id)
	_clear(id)

func _clear(id: int) -> void:
	if not cells.has(id): return
	for slot: int in cells[id]:
		multimesh.set_instance_transform(slot,Transform3D(Basis.from_scale(Vector3.ZERO),Vector3.ZERO))
		holes.append(slot)
	cells.erase(id)

# Sample the *actual* loaded face of each surviving span. The centre
# of a slab's bounding box is often in a hole after a second impact.
func _surface(grid: S.Volume,point: Vector3,side: float) -> float:
	var x := floori((point.x-grid._start.x)/grid._h.x)
	var z := floori((point.z-grid._start.z)/grid._h.z)
	if x<0 or z<0 or x>=grid._n.x or z>=grid._n.z: return INF
	var base := grid._base+x+z*grid._stride.z
	for i in grid._n.y:
		var y := grid._n.y-i-1 if side>0. else i
		if grid._solid[base+y*grid._stride.y]:
			return grid._start.y+(y+(.94 if side>0. else .06))*grid._h.y
	return INF

func _scatter(id: int,pose: Transform3D,s: Vector3,kind: int,grid: S.Volume,pivot: Vector3,part: S.Part=null) -> void:
	var up := (pose.basis*part.surface_basis(part.pos)).y if part else pose.basis.y
	if absf(up.y)<.73: return
	var side := signf(up.y)
	var points: Array[int] = []
	var area := s.x*s.z
	var count := clampi(3+int(area*1.55),3,49)
	if grid: count = mini(count,3+ceili(1.78*grid.count*grid._h.x*grid._h.z/grid._n.y))
	# Fines lodge on the low side of an inclined face. Break large heaps
	# into multiple fans with a few coarser pieces at the toe.
	var axes := pose.basis*part.surface_basis(part.pos) if part else pose.basis
	var down := Vector2(-axes.x.y,-axes.z.y).limit_length(.58)
	var edge := .447 if part or grid else .25
	var center := Vector2.ZERO
	var extent := minf(1.,minf(s.x,s.z))
	var scale_limit := minf(.83,extent*.78)
	for i in count*2:
		if points.size()>=count: break
		if i%12==0:
			center = (down*.52+Vector2(rng.randf_range(-.34,.34),rng.randf_range(-.31,.31))).limit_length(edge)
		var xz := center+Vector2(rng.randfn(0.,.107),rng.randfn(0.,.103))
		var pt := Vector3(clampf(xz.x,-edge,edge),.465*side,clampf(xz.y,-edge,edge))*s
		if grid:
			pt.y = _surface(grid,pt+pivot,side)-pivot.y
			if not is_finite(pt.y): continue
		var slot := multimesh.visible_instance_count
		if not holes.is_empty(): slot = holes.pop_back()
		elif slot<LIMIT: multimesh.visible_instance_count = slot+1
		else: break
		var size := minf(scale_limit,rng.randf_range(.31,.84) if i%12<4 else rng.randf_range(.063,.42))
		var tint := Color(.28,.255,.225).lerp(Color(.79,.765,.732),rng.randf())
		var scale_v := Vector3(size,size*rng.randf_range(.25,.71),size*rng.randf_range(.46,.95))
		if kind==3:
			tint = Color(.233,.057,.021).lerp(Color(.54,.181,.063),rng.randf())
			size = minf(size,s[s.min_axis_index()]*.85)
			scale_v = Vector3(size,size*.38,size*.72)
			if i%5==0: tint = Color(.48,.432,.374)
		elif i%12>4 and rng.randf()<.13:
			scale_v *= Vector3(1.42,.27,.72)
			tint = Color(.085,.192,.209).lerp(Color(.46,.66,.67),rng.randf())
		var base := Basis(Vector3.UP,rng.randf()*TAU).scaled_local(scale_v)
		if side<0.: base = base.rotated(Vector3.RIGHT,PI)
		var at := part.surface_pose(part.pos+pt) if part else Transform3D(Basis.IDENTITY,pt)
		multimesh.set_instance_transform(slot,pose*at*Transform3D(base,Vector3.ZERO))
		multimesh.set_instance_color(slot,tint)
		points.append(slot)
	if points: cells[id] = points

# Retained decks never pass through pile.parked. Accept only sleeping
# physical carriers with damaged concrete. Revoke on motion, re-cut or
# owner change before the next draw. This layer owns no contact or score.
func _decks() -> void:
	for id: int in resting.keys():
		var entry: Array = resting[id]
		var part: S.Part = entry[0]
		var unit: S.Unit = entry[1]
		if part.alive and not unit.retired and is_instance_valid(entry[2]) and entry[2].sleeping \
				and part.vox==entry[3] and structure.unit_of[part.cell]==unit and unit.motion==entry[4]:
			continue
		_clear(id)
		resting.erase(id)
	var total := structure.clusters.size()
	for i in mini(total,12):
		cursor %= total
		var cluster := structure.clusters[cursor]
		cursor += 1
		if cluster==structure.fixed: continue
		for deck in cluster.physical():
			var body := deck.body as RigidBody3D
			if not body or not body.sleeping: continue
			for unit in deck.units:
				if unit.retired: continue
				for cell in unit.ids:
					var part := structure.floors[cell]
					if not part or not part.alive or (not part.vox and part.code.g<1.): continue
					var key := part.get_instance_id()
					if resting.has(key): continue
					resting[key] = [part,unit,body,part.vox,unit.motion]
					rng.seed = cell*7919+873
					_scatter(key,unit.motion,part.size,0,part.vox,Vector3.ZERO,part)
					return

func _process(_dt: float) -> void:
	if structure: _decks()
	for i in mini(6,pending.size()):
		var id := pending.pop_front() as int
		if not is_instance_id_valid(id): continue
		var p = instance_from_id(id)
		if not p.settled: continue
		var s: Vector3 = p.size
		rng.seed = hash(p.position.snapped(Vector3.ONE*.1))
		_scatter(id,p.transform,s,p.material,p.grid,p.pivot)
	if pending.is_empty() and not structure: set_process(false)
