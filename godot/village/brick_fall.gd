extends MultiMeshInstance3D
## Broken infill stays on site. A separate small Jolt pool keeps these
## cosmetic secondary bricks from billing the building that shed them.
const CAP := 56
const DIM := Vector3(.263,.128,.165)
const TONES := [Color("#98583a"),Color("#ac7754"),Color("#7e4d36"),Color("#a68d70"),Color("#c1af94")]
static var _cube: BoxMesh
var _shape := BoxShape3D.new()
var _bodies: Array[RigidBody3D] = []
var _random := RandomNumberGenerator.new()

static func solid() -> BoxMesh:
	if not _cube:
		_cube = BoxMesh.new()
		var clay := ShaderMaterial.new()
		clay.shader = preload("res://village/brick_cores.gdshader")
		clay.set_shader_parameter("scan",preload("res://office/mineral.webp"))
		_cube.material = clay
	return _cube

static func batch(count: int) -> MultiMesh:
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_colors = true
	mm.mesh = solid()
	mm.instance_count = count
	return mm

func _ready() -> void:
	_random.seed = 31319
	multimesh = batch(CAP)
	multimesh.visible_instance_count = 0
	_shape.size = DIM
	_shape.margin = .009
	set_physics_process(false)

func release(at: Vector3,n: Vector3,area: float) -> void:
	var amount := mini(CAP-_bodies.size(),clampi(ceili(area*2.8),2,12))
	if amount<=0: return
	var across := Vector3.RIGHT if n.y>.9 else Vector3.UP.cross(n).normalized()
	for i in amount:
		var b := RigidBody3D.new()
		b.mass = .11
		b.collision_layer = 16
		b.collision_mask = 1|4
		b.angular_damp = .76
		PhysicsServer3D.body_add_shape(b.get_rid(),_shape.get_rid())
		b.position = at+n*_random.randf_range(.18,.53)+across*_random.randf_range(-.56,.56)
		b.position.y = maxf(.18,b.position.y+_random.randf_range(-.44,.53))
		b.linear_velocity = n*_random.randf_range(.86,3.)+across*_random.randf_range(-1.7,1.7)+Vector3.UP*_random.randf_range(.32,2.53)
		b.angular_velocity = Vector3(_random.randf_range(-7.,8.),_random.randf_range(-6.,6.),_random.randf_range(-8.,7.))
		b.sleeping_state_changed.connect(set_physics_process.bind(true))
		add_child(b)
		var slot := _bodies.size()
		_bodies.append(b)
		multimesh.set_instance_transform(slot,b.transform.scaled_local(DIM))
		multimesh.set_instance_color(slot,TONES[slot%TONES.size()])
	multimesh.visible_instance_count = _bodies.size()
	set_physics_process(true)

func _physics_process(_dt: float) -> void:
	var active := false
	for i in _bodies.size():
		var piece := _bodies[i]
		if piece.sleeping: continue
		multimesh.set_instance_transform(i,piece.transform.scaled_local(DIM))
		active = true
	set_physics_process(active)
