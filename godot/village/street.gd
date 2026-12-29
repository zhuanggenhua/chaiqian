extends Node3D
## Source of truth for the surrounding easements, collision boxes and
## rendered buildings. +Z opens onto the evacuated demolition yard.
const House = preload("res://village/tenement.gd")
const Masonry = preload("res://village/masonry.gd")
const Bricks = preload("res://village/brick_fall.gd")
const COURSE := Masonry.COURSE
const LOTS := [
	# name, left, back, width, depth, storeys, tile variant
	["西巷 7 号", -18.82, -5.86, 11.42, 12.2, 6, 0],
	["东巷 9 号", 7.42, -5.76, 12.13, 11.29, 8, 1],
	["后街 2 号", -5.88, -19.55, 11.6, 11.95, 8, 2],
	["后街 1 号", -19.52, -19.76, 12.29, 12.26, 7, 3],
	["后街 3 号", 7.21, -19.48, 12.84, 11.61, 6, 0],
	["西巷 5 号", -22.14, 8.15, 8.71, 10.42, 4, 1],
	["东巷 6 号", 14.57, 7.84, 8.38, 11.15, 5, 2]
]

static func plots() -> Array[Dictionary]:
	var all: Array[Dictionary] = []
	for lot in LOTS:
		var box := AABB(Vector3(lot[1],0.,lot[2]),Vector3(lot[3],lot[5]*COURSE+.86,lot[4]))
		all.append({"name":lot[0],"box":box})
	for i in LOTS.size():
		all.append({"name":LOTS[i][0],"box":_headroom(all[i].box,i)})
	return all

static func _headroom(envelope: AABB, block: int) -> AABB:
	var start := envelope.position
	start.y = envelope.end.y
	start.z += 1.27 if block%2 else envelope.size.z-4.32
	start.x += 1.17 if block%3 else envelope.size.x-4.36
	return AABB(start,Vector3(3.13,1.91,3.08))

# Editable attachments are grouped by building, but never share physics
# with the target. Keep the backed openings after a grille/glass loss.
class Block:
	var bounds: AABB
	var poses: Array[Transform3D] = []
	var codes: Array[Color] = []
	var hardware: Dictionary = {}
	var attachments: Dictionary = {}
	var shell: Array[int] = []
	var penthouse: Array[int] = []
	var inserts := {}
	var removed: Dictionary = {}
	var frame := Transform3D.IDENTITY
	var node: MultiMeshInstance3D

	func add(p: Vector3, size: Vector3, id := House.TILE, kind := House.CONCRETE,
			breakable := false, seed := -1., angles := Basis.IDENTITY) -> void:
		var at := frame*p
		var basis := frame.basis*angles
		var index := poses.size()
		poses.append(Transform3D(basis*Basis.from_scale(size),at))
		if seed < 0.: seed = float((index*197+113)%997)/997.
		codes.append(Color(float(kind)+id/32.,seed,maxf(size.x,size.z),size.y))
		var extent := (basis.x.abs()*size.x+basis.y.abs()*size.y+basis.z.abs()*size.z)
		var region := AABB(at-.5*extent,extent)
		if breakable: hardware[index] = region
		if breakable or (bounds.has_volume() and extent[extent.max_axis_index()]<=5.94):
			attachments[index] = region

	func finish(cube: BoxMesh, caption: String) -> MultiMeshInstance3D:
		var mesh := MultiMesh.new()
		mesh.transform_format = MultiMesh.TRANSFORM_3D
		mesh.use_custom_data = true
		mesh.mesh = cube
		mesh.instance_count = poses.size()
		for i in poses.size():
			mesh.set_instance_transform(i,poses[i])
			mesh.set_instance_custom_data(i,codes[i])
		node = MultiMeshInstance3D.new()
		node.name = caption
		node.layers |= 1 << 7
		node.multimesh = mesh
		return node

	func _hide(index: int) -> void:
		if removed.has(index): return
		removed[index] = true
		node.multimesh.set_instance_transform(index,Transform3D(Basis.from_scale(Vector3.ZERO),poses[index].origin))

	func impact(at: Vector3, radius: float,deep := false) -> void:
		if not bounds.grow(radius+1.25).has_point(at): return
		var accessories := attachments if deep else hardware
		for index: int in accessories:
			if removed.has(index): continue
			if index in penthouse: continue
			var region: AABB = accessories[index]
			if at.distance_squared_to(at.clamp(region.position,region.end)) > radius*radius: continue
			_hide(index)

	func _insert(slot: int) -> MultiMeshInstance3D:
		if not inserts.has(slot):
			var draw := MultiMeshInstance3D.new()
			node.add_child(draw)
			inserts[slot] = draw
		return inserts[slot]

	func breach(house: Masonry,roof: bool) -> void:
		# Retire the old solid without touching the immutable prewarmed
		# catalogue. Each large breach then costs two multimesh draws per
		# affected house, regardless of its number of individual bricks.
		for index: int in (penthouse if roof else shell): _hide(index)
		impact(house.mouth,house.reach+.045,true)
		var slot := 2 if roof else 0
		var exterior := MultiMesh.new()
		exterior.transform_format = MultiMesh.TRANSFORM_3D
		exterior.use_custom_data = true
		exterior.mesh = node.multimesh.mesh
		exterior.instance_count = house.skin_count
		for i in house.skin_count:
			var box := house.parts[i]
			var dims := box.size
			# Recess the tile finish just behind the trim. Leave floor
			# openings and stepped brick courses at their measured size.
			if is_equal_approx(dims.x,Masonry.DEPTH): dims.x -= .019
			elif is_equal_approx(dims.z,Masonry.DEPTH): dims.z -= .019
			elif is_equal_approx(dims.y,Masonry.DEPTH): dims.y -= .019
			exterior.set_instance_transform(i,Transform3D(Basis.from_scale(dims),box.get_center()))
			exterior.set_instance_custom_data(i,Color(1.,.52,maxf(dims.x,dims.z),dims.y))
		var cover := _insert(slot)
		cover.layers = 1|(1<<7)
		cover.multimesh = exterior
		var rooms := house.parts.size()-house.skin_count
		var clay := Bricks.batch(rooms+house.rim.size()+house.lining.size())
		for i in rooms:
			var box := house.parts[house.skin_count+i]
			clay.set_instance_transform(i,Transform3D(Basis.from_scale(box.size),box.get_center()))
			clay.set_instance_color(i,Color("#36322d") if i==0 else Color("#696257"))
		for i in house.rim.size():
			clay.set_instance_transform(rooms+i,house.rim[i])
			clay.set_instance_color(rooms+i,Bricks.TONES[(i*7+slot)%Bricks.TONES.size()])
		for i in house.lining.size():
			var next := rooms+house.rim.size()+i
			clay.set_instance_transform(next,house.lining[i])
			clay.set_instance_color(next,Color("#46443f"))
		_insert(slot+1).multimesh = clay

	func repair() -> void:
		for index: int in removed:
			node.multimesh.set_instance_transform(index,poses[index])
		removed.clear()
		for draw: MultiMeshInstance3D in inserts.values():
			node.remove_child(draw)
			draw.queue_free()
		inserts.clear()

var _blocks: Array[Block] = []
var _last_eye := Vector3.INF
static var _cubes := {}
static var _prepared: Array[Block] = []
static var _ground: PlaneMesh

static func _soil() -> PlaneMesh:
	if not _ground:
		var paving := ShaderMaterial.new()
		paving.shader = preload("res://village/court.gdshader")
		paving.set_shader_parameter("scan",preload("res://city/paving.res"))
		_ground = PlaneMesh.new()
		_ground.size = Vector2(24.03,44.)
		_ground.material = paving
	return _ground

static func _cube(palette: int) -> BoxMesh:
	if not _cubes.has(palette):
		var material := ShaderMaterial.new()
		material.shader = preload("res://village/walls.gdshader")
		material.set_shader_parameter("stone_tex",preload("res://office/mineral.webp"))
		material.set_shader_parameter("metal_tex",preload("res://office/steel-wear.webp"))
		material.set_shader_parameter("signs_tex",preload("res://office/T_shop_names.png"))
		material.set_shader_parameter("palette",palette)
		var source := BoxMesh.new()
		source.material = material
		_cubes[palette] = source
	return _cubes[palette]

static func prime_draws(stub: Node3D, sample: ArrayMesh) -> void:
	var cube := _cube(0)
	var boxes := MultiMesh.new()
	boxes.transform_format = MultiMesh.TRANSFORM_3D
	boxes.use_custom_data = true
	boxes.mesh = cube
	boxes.instance_count = 1
	boxes.set_instance_transform(0,Transform3D.IDENTITY)
	boxes.set_instance_custom_data(0,Color(1.,.74,1.,1.))
	var item := MultiMeshInstance3D.new()
	item.multimesh = boxes
	stub.add_child(item)
	var clay := MultiMeshInstance3D.new()
	clay.multimesh = Bricks.batch(1)
	clay.multimesh.set_instance_transform(0,Transform3D.IDENTITY)
	clay.multimesh.set_instance_color(0,Bricks.TONES[0])
	stub.add_child(clay)
	var damaged := MeshInstance3D.new()
	damaged.mesh = sample
	damaged.material_override = cube.material
	stub.add_child(damaged)
	var court := MeshInstance3D.new()
	court.mesh = _soil()
	court.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	stub.add_child(court)

# One storey or one adjacent lot per idle frame. Only plain geometry is
# shared. Active windows, transforms and impact history belong to the site.
static func prepare() -> bool:
	if not House.prepare(): return false
	if _prepared.size()<LOTS.size():
		var i := _prepared.size()
		var block := Block.new()
		block.bounds = plots()[i].box
		_tenement(block,i)
		_cube(LOTS[i][6])
		_prepared.append(block)
	return _prepared.size()==LOTS.size()

func _ready() -> void:
	add_to_group("village_facade")
	while not prepare(): pass
	for i in LOTS.size():
		var block := Block.new()
		var source := _prepared[i]
		block.bounds = source.bounds
		block.poses = source.poses
		block.codes = source.codes
		block.hardware = source.hardware
		block.attachments = source.attachments
		block.shell = source.shell
		block.penthouse = source.penthouse
		_blocks.append(block)
		add_child(block.finish(_cube(LOTS[i][6]),LOTS[i][0]))
	_yard()

func damage(at: Vector3, radius: float) -> void:
	if not is_visible_in_tree(): return
	for block in _blocks:
		block.impact(at,radius)

func breach(index: int,house: Masonry) -> void:
	if not is_visible_in_tree() or index>=2*LOTS.size(): return
	_blocks[index%LOTS.size()].breach(house,index>=LOTS.size())

func restore() -> void:
	_last_eye = Vector3.INF
	for block in _blocks:
		block.repair()
		block.node.visible = true

func _process(_dt: float) -> void:
	if not is_visible_in_tree(): return
	var camera := get_viewport().get_camera_3d()
	if camera==null: return
	var eye := camera.global_position
	if eye.distance_squared_to(_last_eye)<.04: return
	_last_eye = eye
	# Look through the near wall only when orbiting behind it. Keep side
	# walls visible for the entire default shot and avoid touching collisions.
	for block in _blocks:
		var wall := block.bounds.grow(.18)
		var blocked := wall.has_point(eye)
		for x: float in [-3.65,3.65]:
			if blocked: break
			blocked = wall.intersects_segment(eye,Vector3(x,2.8,4.85))!=null
		if block.node.visible==blocked:
			block.node.visible = not blocked

static func _tenement(b: Block, id: int) -> void:
	var box := b.bounds
	var top := box.size.y-.86
	var center := box.get_center()
	center.y = 0.
	b.shell.append(b.poses.size())
	b.add(center+Vector3.UP*(top*.5),Vector3(box.size.x-.42,top,box.size.z-.42),House.PLASTER)
	for wall in 4:
		var outward := Basis(Vector3.UP,wall*PI*.5)
		var span := box.size.x if wall%2==0 else box.size.z
		var depth := box.size.z if wall%2==0 else box.size.x
		b.frame = Transform3D(outward,center+outward.z*(.5*depth))
		_face(b,id,wall,span,top,LOTS[id][5])
	b.frame = Transform3D.IDENTITY
	var room := _headroom(box,id)
	var dimensions := room.size+Vector3.UP*.86
	var hub := room.get_center()-Vector3.UP*.43
	b.penthouse.append(b.poses.size())
	b.add(hub,dimensions)
	b.penthouse.append(b.poses.size())
	b.add(hub+Vector3.UP*1.42,Vector3(3.53,.14,3.48),House.SILL)
	b.add(hub+Vector3(.4,-.31,1.57),Vector3(1.08,2.15,.09),House.SHUTTER,House.STEEL)
	b.add(hub+Vector3(-.81,.28,1.558),Vector3(.82,.61,.073),House.GRILLE,House.GLASS,true)
	var shelter := Vector3(box.end.x-3.45 if id%3 else box.position.x+3.36,top,center.z)
	if id%3!=2:
		for x: float in [-2.31,2.31]:
			for z: float in [-2.63,2.63]:
				b.add(shelter+Vector3(x,1.1-.052*z,z),Vector3(.079,2.2-.104*z,.079),House.DARK,House.STEEL)
		b.add(shelter+Vector3.UP*2.22,Vector3(5.24,.115,6.05),House.ZINC,House.STEEL,true,.125*id,Basis(Vector3.RIGHT,.104))
	else:
		for i in 4:
			b.add(shelter+Vector3(-2+i*1.24,.93,.77),Vector3(.047,1.86,.047),House.DARK,House.STEEL)
		b.add(shelter+Vector3(-.12,1.86,.77),Vector3(4.2,.049,.049),House.PIPE,House.STEEL)

static func _face(b: Block, id: int, wall: int, span: float, top: float, stages: int) -> void:
	var front := wall==0
	var lane := (wall==1 and id in [0,3,5]) or (wall==3 and id in [1,4,6])
	var shop := front and id in [0,1,5,6]
	var plain := not front and not lane
	var bays := 3 if span<10.5 else 4
	var step := span/bays
	# An outer skin with a recessed strip per floor. Actual panes sit
	# in front of dark wall backing, their loss reveals a dark aperture.
	b.shell.append(b.poses.size())
	b.add(Vector3(0.,top*.5,-.146),Vector3(span-.036,top,.266),House.TILE)
	for floor_index in stages:
		var base := floor_index*COURSE
		if floor_index==0 and shop:
			_shop(b,id,span)
			continue
		if id in [0,2,3,6]:
			for band in bays:
				b.add(Vector3(step*(band+.5)-span*.5,base+COURSE-.18,.016),Vector3(step,.2,.062),House.BAND)
		for i in bays:
			var x := step*(i+.5)-span*.5
			var key := id*17+wall*37+i*11+floor_index*67
			var stair := i==1 and (front or lane)
			var width := step*(.39 if stair else (.563 if plain else .666))
			if plain and i==1: continue
			var at := Vector3(x,base+1.734,.034)
			var bars := key%5!=0 and not plain
			b.add(at,Vector3(width+.123,1.74,.098),House.DARK,House.STEEL)
			b.add(at+Vector3.BACK*.082,Vector3(width,1.62,.061),House.GRILLE if bars else House.VENT,House.GLASS,true)
			b.add(at+Vector3(0.,-.897,.042),Vector3(width+.241,.097,.305),House.SILL)
			if plain: continue
			if bars:
				b.add(at+Vector3(0.,.843,.136),Vector3(width+.115,.063,.38),House.ZINC,House.STEEL,true)
				for s: float in [-1.,1.]:
					b.add(at+Vector3(s*(width*.5+.03),0.,.217),Vector3(.044,1.746,.063),House.PIPE,House.STEEL,true)
				b.add(at+Vector3(0.,-.381,.224),Vector3(width+.096,.048,.052),House.PIPE,House.STEEL,true)
			if not stair and floor_index>0 and (key%4==1 or (id==1 and key%3==0)):
				var offset := at+Vector3(width*.231,-1.238,.239)
				b.add(offset,Vector3(.947,.62,.415),House.FAN,House.STEEL,true)
				b.add(offset+Vector3(0.,-.352,0.),Vector3(1.02,.071,.434),House.DARK,House.STEEL,true)
		if front and floor_index>0 and id in [0,4,6]:
			var cx := step*(1.03 if id!=0 else -.95)
			var width := step*1.894
			b.add(Vector3(cx,base-.043,.422),Vector3(width,.177,.898),House.SILL)
			b.add(Vector3(cx,base+.411,.788),Vector3(width,.79,.132),House.TILE)
			b.add(Vector3(cx,base+.844,.794),Vector3(width+.019,.096,.164),House.BAND)
			for sign_x: float in [-1.,1.]:
				b.add(Vector3(cx+sign_x*(width*.5-.07),base+.418,.394),Vector3(.14,.8,.812),House.TILE)
			if floor_index%3==1:
				b.add(Vector3(cx,base+2.827,.571),Vector3(width+.18,.066,1.225),House.ZINC,House.STEEL,true,.18,Basis(Vector3.RIGHT,.083))
	# Roof parapet, ceramic coping, and drain stack with oxidised straps.
	b.shell.append(b.poses.size())
	b.add(Vector3(0.,top+.397,-.12),Vector3(span-.028,.794,.212),House.TILE)
	b.shell.append(b.poses.size())
	b.add(Vector3(0.,top+.811,-.117),Vector3(span,.092,.29),House.SILL)
	var drain := -.5*span+.227
	for k in stages:
		b.add(Vector3(drain,(k+.5)*COURSE,.076),Vector3(.132,COURSE,.126),House.PIPE,House.STEEL)
		b.add(Vector3(drain,k*COURSE+.821,.064),Vector3(.181,.086,.254),House.RUST,House.STEEL)

static func _shop(b: Block, id: int, span: float) -> void:
	var width := (span-1.61)*.5
	for i in 2:
		var x := (width*.5+.791)*(-1 if i==0 else 1)
		b.add(Vector3(x,1.287,.055),Vector3(width-.29,2.574,.116),House.SHUTTER,House.STEEL,true)
		b.add(Vector3(x,2.78,.213),Vector3(width-.123,.816,.474),House.DARK,House.STEEL)
		var index := [4,11,8,3,7,9,14][id] as int
		b.add(Vector3(x,2.774,.473),Vector3(width-.166,.762,.066),House.SHOP,House.STEEL,true,(index+.5+i*.941)/16.)
		b.add(Vector3(x,2.23,.547),Vector3(width-.11,.093,1.13),House.ZINC,House.STEEL,true,.143*id,Basis(Vector3.RIGHT,.117))
	b.add(Vector3(0.,1.274,.038),Vector3(1.567,2.548,.117),House.DARK,House.STEEL)
	b.add(Vector3(0.,1.24,.099),Vector3(1.36,2.446,.053),House.GRILLE,House.GLASS,true)
	b.add(Vector3(0.,.091,.206),Vector3(1.656,.182,.663),House.SILL)
	# Side signs, meter box and separate sagging runs fixed over the shop.
	var side := -1. if id in [1,6] else 1.
	var x_edge := side*(span*.5-.51)
	var index: int = [4,11,8,3,7,9,14][id]+(1 if side>0. else 0)
	for y: float in [3.64,5.61]:
		b.add(Vector3(x_edge,y,.51),Vector3(.064,.072,.933),House.DARK,House.STEEL,true)
	b.add(Vector3(x_edge,4.613,1.014),Vector3(.816,2.41,.188),House.DARK,House.STEEL,true)
	b.add(Vector3(x_edge,4.613,1.118),Vector3(.743,2.354,.061),House.BLADE,House.STEEL,true,(index+.5)/16.)
	b.add(Vector3(-x_edge,3.767,.164),Vector3(.57,.742,.328),House.PIPE,House.STEEL,true)
	b.add(Vector3(-x_edge,3.911,.34),Vector3(.381,.171,.052),House.DARK,House.STEEL,true)
	for cable in 4:
		var prev := Vector3(-span*.5+.112,3.81+.092*cable,.292+.041*cable)
		for section in range(1,15):
			var t := section/14.
			var droop := absf(sin(t*TAU))*(.31+.207*sin(cable*12.1+id))
			var p := Vector3((t-.5)*(span-.224),3.81+.092*cable-.181*t-droop,.292+.041*cable)
			var d := p-prev
			var thickness := .061 if cable==0 else .031
			b.add((p+prev)*.5,Vector3(thickness,thickness,d.length()+.012),House.DARK,House.STEEL,true,.2,Basis.looking_at(d.normalized(),Vector3.UP))
			prev = p

func _yard() -> void:
	var base := MeshInstance3D.new()
	base.mesh = _soil()
	base.position = Vector3(0.,.012,0.)
	base.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(base)
	var ground := Block.new()
	var random := RandomNumberGenerator.new()
	random.seed = 4429
	for side: float in [-1.,1.]:
		# Surface fines accumulate by the fence. All visible large pieces
		# still come from actual contacts and the breakable building.
		for piece in 156:
			var z := random.randf_range(6.91,18.98)
			var x := 11.42+.109*(z-8.)-pow(random.randf(),2.)*1.25
			var w := random.randf_range(.039,.272)
			var tilt := Basis.from_euler(Vector3(random.randf_range(-.52,.61),random.randf()*PI,.369))
			ground.add(Vector3(x*side,w*.145,z),Vector3(w,w*.44,w*.782),House.GRIT,House.CONCRETE,false,.391,tilt)
		for i in 4:
			var c := Vector3(side*(11.88+.357*i),1.01,8.15+i*3.243)
			var axes := Basis(Vector3.UP,side*1.68)
			ground.add(c,Vector3(3.283,2.014,.083),House.HOARDING,House.STEEL,false,.5,axes)
			ground.add(c+Vector3.UP*.983,Vector3(3.283,.068,.127),House.PIPE,House.STEEL,false,.5,axes)
			for s: float in [-1.,1.]:
				ground.add(c+axes.x*s*1.587,Vector3(.084,2.14,.147),House.DARK,House.STEEL)
				ground.add(c+axes.x*s*1.587-Vector3.UP*.879,Vector3(.58,.26,.62),House.GRIT)
	# Suspended service wires connect protected corners across the
	# side alleys. Keep all lines outside the working volume of the target.
	for side: float in [-1.,1.]:
		var start := Vector3(side*13.9,5.75,6.34 if side<0 else 5.53)
		var end := Vector3(side*(13.54 if side<0 else 14.65),5.95,8.24)
		for cable in 4:
			var prev := start + Vector3.UP*cable*.124
			for n in range(1,9):
				var t := n/8.
				var next := start.lerp(end,t)+Vector3.UP*(cable*.124-4.*t*(1.-t)*(.51+.048*cable))
				var d := next-prev
				ground.add((next+prev)*.5,Vector3(.031,.031,d.length()+.021),House.DARK,House.STEEL,false,.2,Basis.looking_at(d.normalized(),Vector3.UP))
				prev = next
	var mesh := ground.finish(_cube(4),"施工围挡")
	mesh.layers = 1
	add_child(mesh)
