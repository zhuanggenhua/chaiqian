extends MultiMeshInstance3D
## These are visual fittings. Only structural panels can be scored,
## weighed or hit. Every fitting follows a real wall or its floor below.
const PLAIN := 0
const FABRIC := 1
const WOOD := 2
const WALLPAPER := 3
const DRAWING := 4
const CALENDAR := 5
const DOOR := 6
const PHOTO := 7
const WHITE := Color("e6dbbd")
const WOODWORK := Color("944e2a")
const DARK := Color("47362a")
const METAL := Color("b6babc")
const ROSE := Color("d85862")
const JADE := Color("5aa597")
const OCHRE := Color("cb9854")
const TEAL := Color("388aa0")
const BLUE := Color("28526c")
const LEAF := Color("7e9b52")
const ACCENTS := [JADE,ROSE,BLUE,OCHRE,LEAF,TEAL]
static var _cube: BoxMesh

class Attachment:
	var panel
	var batch: MultiMeshInstance3D
	var from: int
	var to: int
	var last := Transform3D.IDENTITY
	var fraction := 1.
	var feet := PackedVector3Array()
	var loose: RigidBody3D
	var offset := Vector3.ZERO
	var carry := Vector3.ZERO

	func supported() -> bool:
		if not panel.alive or not batch.visible: return false
		if not feet.is_empty() and batch.transform.basis.y.y<.56: return false
		if fraction==panel.fraction: return true
		fraction = panel.fraction
		# Remove thin wall coverings as soon as the backing is opened.
		# Only published spans are read; a worker may own the voxel grid.
		if feet.is_empty(): return false
		for local in feet:
			var contact := false
			for box: AABB in panel.spans:
				if box.has_point(local):
					contact = true
					break
			if not contact: return false
		return true

var _anchors: Array[Attachment] = []
var _rest: Array[Transform3D] = []
var _paint: Array[Color] = []
var _base := Vector3.ZERO

static func source() -> BoxMesh:
	if not _cube:
		var fabric := ShaderMaterial.new()
		fabric.shader = preload("res://village/quarters.gdshader")
		fabric.set_shader_parameter("grain",preload("res://office/mineral.webp"))
		_cube = BoxMesh.new()
		_cube.material = fabric
	return _cube

static func _batch(count: int) -> MultiMesh:
	var data := MultiMesh.new()
	data.transform_format = MultiMesh.TRANSFORM_3D
	data.use_custom_data = true
	data.mesh = source()
	data.instance_count = count
	return data

static func prime(stub: Node3D) -> void:
	var example := MultiMeshInstance3D.new()
	example.multimesh = _batch(1)
	example.multimesh.set_instance_transform(0,Transform3D.IDENTITY)
	example.multimesh.set_instance_custom_data(0,Color(.1,.1,.1,1.))
	stub.add_child(example)

func _attach(tower, panel, origin: Vector3, footprint := Vector2.ZERO) -> void:
	var link := Attachment.new()
	link.panel = panel
	link.batch = tower.unit_of[panel.cell].draw
	link.from = _rest.size()
	_base = origin
	if footprint!=Vector2.ZERO:
		for x in [-.46,.46]:
			for z in [-.46,.46]:
				var pt := origin+Vector3(x*footprint.x,-.026,z*footprint.y)
				# Rooms are laid out so all four corners land on a single slab.
				assert(panel.bounds.has_point(pt))
				link.feet.append(pt-panel.pos)
	_anchors.append(link)

func _piece(at: Vector3, size: Vector3, tint: Color, surface := PLAIN, slant := 0.) -> void:
	var axes := Basis(Vector3.BACK,slant)*Basis.from_scale(size)
	_rest.append(Transform3D(axes,_base+at))
	var data := tint.srgb_to_linear()
	data.a = float(surface)
	_paint.append(data)
	_anchors.back().to = _rest.size()

func _wall(room: int, level: int) -> void:
	var wide := room!=0
	var color: Color = ACCENTS[(room+level+1)%ACCENTS.size()].lerp(Color("807964"),.24)
	var w := 3.49 if wide else 2.95
	var plaster: Color = [Color("beb29b"),Color("afb6ab"),Color("bdb49f")][(level+room+1)%3]
	_piece(Vector3(0.,1.614,.017),Vector3(w,3.2,.034),plaster)
	_piece(Vector3(0.,.629,.047),Vector3(w,1.232,.031),color,WALLPAPER)
	_piece(Vector3(0.,1.26,.062),Vector3(w,.048,.031),WHITE)
	_piece(Vector3(0.,.072,.068),Vector3(w,.144,.052),DARK,WOOD)
	if not wide:
		_piece(Vector3(.044,1.142,.076),Vector3(1.21,2.284,.124),BLUE,DOOR)
		_piece(Vector3(-.402,.944,.151),Vector3(.111,.052,.067),METAL)
		_piece(Vector3(.04,2.455,.064),Vector3(1.201,.31,.079),DARK)
		return
	if level==3 and room<0:
		var x := .217
		_piece(Vector3(x,2.011,.069),Vector3(1.753,1.211,.017),WHITE,DRAWING,-.016)
		for sign_x in [-1.,1.]:
			_piece(Vector3(x+sign_x*.65,2.624,.086),Vector3(.13,.089,.018),Color("dbc478"),PLAIN,sign_x*.25)
	elif (room<0 and level in [1,5]) or (room>0 and level==6):
		for side in [-1.,1.]:
			_piece(Vector3(.613*side,2.156+side*.035,.064),Vector3(.875,.669,.026),WHITE,PHOTO,-.026*side)
	elif (room<0 and level==2) or (room>0 and level in [1,4]):
		var x := .874 if room<0 else -.574
		_piece(Vector3(x,1.971,.08),Vector3(.685,1.012,.024),WHITE,CALENDAR,-.036)
		_piece(Vector3(x,2.491,.096),Vector3(.698,.061,.041),DARK,WOOD)
	elif level!=2:
		# Lighter patch left behind by a removed picture, two strips of tape.
		_piece(Vector3(-.376,1.993,.04),Vector3(1.145,.817,.012),plaster.lightened(.18))
		for side in [-1.,1.]:
			_piece(Vector3(-.376+side*.562,2.374,.063),Vector3(.169,.059,.01),OCHRE,PLAIN,.68*side)
	_piece(Vector3(1.322,1.431,.09),Vector3(.181,.174,.066),WHITE)

func _cupboard(color: Color, stripped := false) -> void:
	# Cloth wardrobe. Tubular uprights, a gap in the curtain, exposed
	# shelves and the soft bag left on top are separate volumes.
	_piece(Vector3(0.,.964,0.),Vector3(1.326,1.828,.548),DARK,WOOD)
	for s in [-1.,1.]:
		_piece(Vector3(.67*s,.962,.017),Vector3(.046,1.924,.629),METAL)
		if not stripped or s<0.:
			_piece(Vector3(.403*s,1.017,.329),Vector3(.506,1.747,.055),color,FABRIC,s*.039)
	for y in [.145,.792,1.318,1.902]:
		_piece(Vector3(0.,y,.296),Vector3(1.367,.042,.075),WHITE)
	_piece(Vector3(0.,.91,.281),Vector3(.41,.153,.083),OCHRE)
	if not stripped:
		_piece(Vector3(-.125,2.075,.028),Vector3(.86,.314,.441),WOODWORK,WOOD)
		_piece(Vector3(-.125,2.084,.028),Vector3(.119,.321,.463),WHITE)

func _bed(color: Color) -> void:
	for x in [-.624,.624]:
		for z in [-.9,.9]:
			_piece(Vector3(x,.15,z),Vector3(.08,.30,.08),DARK,WOOD)
	_piece(Vector3(0.,.323,0.),Vector3(1.423,.164,2.034),WOODWORK,WOOD)
	_piece(Vector3(0.,.583,-.973),Vector3(1.416,.66,.068),WOODWORK,WOOD)
	_piece(Vector3(0.,.493,.025),Vector3(1.387,.18,1.929),WHITE)
	_piece(Vector3(.004,.594,.386),Vector3(1.409,.062,1.244),color,FABRIC)
	_piece(Vector3(.006,.427,.992),Vector3(1.407,.34,.057),color,FABRIC)
	for x in [-.331,.331]:
		_piece(Vector3(x,.642,-.611),Vector3(.59,.136,.373),ROSE if x<0. else WHITE,FABRIC,x*.08)

func _shelf() -> void:
	for x in [-.313,.313]:
		for z in [-.154,.154]:
			_piece(Vector3(x,.586,z),Vector3(.037,1.172,.037),METAL)
	for y in [.184,.498,.815,1.147]:
		_piece(Vector3(0.,y,0.),Vector3(.671,.048,.376),WHITE)
	for i in 5:
		_piece(Vector3(-.217+.079*i,.644,.055),Vector3(.066,.246,.212),ACCENTS[i],PLAIN,.052)
	_piece(Vector3(.099,1.243,-.012),Vector3(.357,.141,.241),WOODWORK,WOOD)

func _folded_table() -> void:
	_piece(Vector3(0.,.691,0.),Vector3(.952,1.382,.043),Color("bec0b9"))
	for x in [-.337,.337]:
		_piece(Vector3(x,.631,.064),Vector3(.042,1.132,.057),DARK)
	for y in [.191,1.05]:
		_piece(Vector3(0.,y,.064),Vector3(.712,.044,.057),DARK)

func install(tower, height: float) -> void:
	# The room walls sit on a different subdivision from the slab. Follow
	# the exact panel in each case, including when a fracture separates them.
	for wall in tower.parts:
		if wall.role!=2 or not is_equal_approx(wall.pos.z,-.25) or not is_equal_approx(wall.size.z,.14): continue
		var level: int = wall.cell>>4
		if level==0: continue
		var room := int(signf(wall.pos.x))
		_attach(tower,wall,Vector3(wall.pos.x,level*height,wall.bounds.end.z))
		_wall(room,level)
	for level in range(1,7):
		var base := level*height
		var slab := (level-1)*16
		var left = tower.floors[slab+8]
		var right = tower.floors[slab+11]
		var near = tower.floors[slab+12]
		if level in [1,3,5]:
			_attach(tower,left,Vector3(-3.913,base,1.407),Vector2(1.423,2.034))
			_bed(ACCENTS[level])
		if level in [1,4,6]:
			_attach(tower,near,Vector3(-3.974,base,3.488),Vector2(1.392,.666))
			_cupboard(TEAL if level==1 else OCHRE,level==4)
		if level in [1,4]:
			_attach(tower,near,Vector3(-3.792,base,3.898),Vector2(.952,.043))
			_folded_table()
		if level in [2,3,5]:
			_attach(tower,right,Vector3(3.623,base,1.311),Vector2(1.392,.666))
			_cupboard(LEAF if level==3 else ROSE,level!=2)
		if level in [1,2,4,6]:
			_attach(tower,tower.floors[slab+13],Vector3(-2.376,base,4.074),Vector2(.671,.376))
			_shelf()
	multimesh = _batch(_rest.size())
	for i in _rest.size():
		multimesh.set_instance_transform(i,_rest[i])
		multimesh.set_instance_custom_data(i,_paint[i])
	_paint.clear()
	cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	name = "搬迁遗留物"
	tower.add_child(self)

var released := 0

func _drop(link: Attachment) -> void:
	# One light body per furnishing, reusing all the visible parts in the
	# existing batch. Plaster and wallpaper still go with their backing.
	var bounds := _rest[link.from]*AABB(-Vector3.ONE*.5,Vector3.ONE)
	for j in range(link.from+1,link.to):
		bounds = bounds.merge(_rest[j]*AABB(-Vector3.ONE*.5,Vector3.ONE))
	link.offset = bounds.get_center()
	var body := RigidBody3D.new()
	var proxy := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = (bounds.size*.86).max(Vector3.ONE*.08)
	proxy.shape = box
	body.add_child(proxy)
	body.mass = .026
	body.collision_layer = 0
	body.collision_mask = 1|4
	body.angular_damp = .85
	body.linear_damp = .31
	body.transform = link.batch.transform.translated_local(link.offset)
	body.linear_velocity = link.carry
	body.angular_velocity = Vector3(.76,0.,-.53 if link.offset.x>0. else .53)
	add_child(body)
	link.loose = body
	released += 1

func _process(dt: float) -> void:
	visible = not get_parent().frame_only
	for i in range(_anchors.size()-1,-1,-1):
		var link := _anchors[i]
		var pose := link.batch.transform
		if not link.loose:
			if not link.feet.is_empty() and dt>0.:
				link.carry = ((pose*link.panel.pos-link.last*link.panel.pos)/dt).limit_length(13.)
			if not link.supported():
				if not link.feet.is_empty():
					_drop(link)
				else:
					for j in range(link.from,link.to):
						multimesh.set_instance_transform(j,Transform3D(Basis.from_scale(Vector3.ZERO),Vector3.ZERO))
					_anchors.remove_at(i)
					continue
		if link.loose:
			if link.loose.position.y < -4.:
				link.loose.queue_free()
				for j in range(link.from,link.to):
					multimesh.set_instance_transform(j,Transform3D(Basis.from_scale(Vector3.ZERO),Vector3.ZERO))
				_anchors.remove_at(i)
				continue
			pose = link.loose.transform.translated_local(-link.offset)
		if pose==link.last: continue
		for j in range(link.from,link.to):
			multimesh.set_instance_transform(j,pose*_rest[j])
		link.last = pose
	if _anchors.is_empty():
		visible = false
		set_process(false)
