extends RefCounted
## One opaque surface per independently hidden street section. All measurements
## are metres. Local +Z is the outside of each run, facing the pedestrian.

const METAL: Color = Color("394448")
const RIM: Color = Color("bec8c3")
const PRECAST: Color = Color("7b7b71")
const HEDGE: Color = Color("38672f33")
const TAPE: Color = Color("25292b66")
const LAMP: Color = Color("fff4c9aa")
const LETTERS: Color = Color("f2f1e7dd")
const BLUE: Color = Color("145297")
const STRUT: Color = Color("778283")
const EDGE: float = 23.7
const FRONT: float = -23.3
const OPEN_END: float = -3.7
const GATE: float = 16.6
const BACK: float = 21.8
const CAP: float = 3.14
# Ground-floor envelope including the shop canopies in panels.json.
const HALF_WIDTH: float = 13.5
const SHOP: float = -12.16

var _st: SurfaceTool = SurfaceTool.new()
var _frame: Transform3D
var _font: SystemFont = SystemFont.new()


func _init() -> void:
	_font.font_names = ["Microsoft YaHei UI", "Microsoft YaHei", "Noto Sans CJK SC", "PingFang SC"]
	_font.font_weight = 500


static func blocks_front(eye: Vector3) -> bool:
	if eye.z > FRONT + .3 or absf(eye.x) <= GATE - .2:
		return false
	# Earliest fraction from a shop corner that can clear both the setback
	# and the gate opening. Only hide the wings when the ray is still low.
	var along: float = (SHOP - FRONT - .3) / (SHOP - eye.z)
	var across: float = (GATE - .2 - HALF_WIDTH) / (absf(eye.x) - HALF_WIDTH)
	return maxf(along, across) * eye.y < CAP


static func blocks_perimeter(eye: Vector3) -> bool:
	return (absf(eye.x) > EDGE - .3 and eye.y * (EDGE - .3 - HALF_WIDTH) < CAP * (absf(eye.x) - HALF_WIDTH)) \
			or (eye.z > BACK - .3 and eye.y * (BACK - .3 - 11.) < CAP * (eye.z - 11.))


func perimeter() -> ArrayMesh:
	_st.begin(Mesh.PRIMITIVE_TRIANGLES)
	_run(Vector3(0, 0, BACK), 0., 2. * EDGE, 6)
	for side: float in [-1., 1.]:
		_run(Vector3(EDGE * side, 0, (BACK + OPEN_END) * .5), side * PI * .5,
				BACK - OPEN_END, 3, false)
		_words("顺拆工程" if side > 0. else "拒绝白拆", Vector3(0, 1.63, .12), 6.3, 1.35)
	return _finish()


func frontage() -> ArrayMesh:
	_st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for side: float in [-1., 1.]:
		_run(Vector3(EDGE * side, 0, (FRONT + OPEN_END) * .5), side * PI * .5,
				OPEN_END - FRONT, 2, false)
		_run(Vector3((EDGE + GATE) * .5 * side, 0, FRONT), PI, EDGE - GATE, 1)
		_words("顺拆工程" if side > 0. else "楼倒款到", Vector3(0, 1.63, .12), 6.07, 1.43)
	return _finish()


func roadsigns() -> ArrayMesh:
	_st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for side: float in [-1., 1.]:
		_frame = Transform3D(Basis(Vector3.UP, PI if side < 0. else 0.),
				Vector3(35.6, 0, 12.8) * side)
		# Cantilever on the outside kerb. Two rails continue behind the plate.
		_box(Vector3(5, .35, -.32), Vector3(.68, .70, .68), PRECAST)
		_box(Vector3(5, 4.1, -.32), Vector3(.31, 7.7, .31), STRUT)
		_box(Vector3(0, 6.86, 0), Vector3(7.16, 3.2, .17), RIM)
		for x: float in [-2.68, 0., 2.68]:
			_box(Vector3(x, 6.86, -.13), Vector3(.16, 2.9, .11), STRUT)
		for y: float in [6.2, 7.52]:
			_box(Vector3(1, y, -.26), Vector3(8, .21, .21), STRUT)
		_box(Vector3(0, 6.86, .095), Vector3(6.97, 3.00, .04), BLUE)
		_words("南 街", Vector3(-1.7, 7.5, .157), 2.44, .93)
		_words("滨江路", Vector3(1.47, 7.5, .157), 3.2, .93)
		_arrow(-1.7, PI * .5)
		_arrow(1.47, 0.)
	return _finish()


func _arrow(x: float, angle: float) -> void:
	var prior: Transform3D = _frame
	_frame = _frame * Transform3D(Basis(Vector3.BACK, angle), Vector3(x, 6.13, .155))
	_box(Vector3.ZERO, Vector3(.15, 1.02, .04), LETTERS)
	for side: float in [-1., 1.]:
		_box(Vector3(side * .198, .287, 0), Vector3(.15, .635, .04), LETTERS, side * PI * .25)
	_frame = prior


func _run(center: Vector3, yaw: float, length: float, bays: int, ends: bool = true) -> void:
	_frame = Transform3D(Basis(Vector3.UP, yaw), center)
	_box(Vector3(0, .18, 0), Vector3(length, .36, .54), PRECAST)
	_box(Vector3(0, .37, 0), Vector3(length, .32, .558), TAPE)
	_box(Vector3(0, 1.65, 0), Vector3(length, 2.27, .18), HEDGE)
	_box(Vector3(0, 2.81, 0), Vector3(length, .14, .28), METAL)
	_box(Vector3(0, 2.79, .143), Vector3(length, .044, .035), RIM)
	for i: int in range(bays + 1):
		if not ends and (i == 0 or i == bays):
			continue
		var x: float = (float(i) / bays - .5) * length
		_post(x)
	# Each side has two runs which meet at the removable street section.
	if not ends and center.z > OPEN_END:
		_post(length * .5 * signf(center.x))


func _post(x: float) -> void:
	_box(Vector3(x, 1.71, 0), Vector3(.28, 2.5, .39), METAL)
	_box(Vector3(x, .57, 0), Vector3(.37, .19, .46), METAL)
	_box(Vector3(x, 3., 0), Vector3(.26, .17, .26), LAMP)
	_box(Vector3(x, 3.105, 0), Vector3(.34, .07, .35), METAL)


func _words(caption: String, at: Vector3, width: float, height: float) -> void:
	# Bake flat glyph faces into the same batch. No viewport, per-letter draw
	# calls, downloaded font or individual 3D labels at runtime.
	var type: TextMesh = TextMesh.new()
	type.font = _font
	type.font_size = 72
	type.depth = 0.
	type.curve_step = 3.
	type.text = caption
	var bounds: AABB = type.get_aabb()
	if bounds.size.x <= 0. or bounds.size.y <= 0.:
		return
	var size: Vector3 = Vector3(width / bounds.size.x, height / bounds.size.y, 1.)
	var arrays: Array = type.surface_get_arrays(0)
	var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	_st.set_color(LETTERS)
	_st.set_normal(_frame.basis.z)
	for i: int in arrays[Mesh.ARRAY_INDEX]:
		_st.add_vertex(_frame * (at + (verts[i] - bounds.get_center()) * size))


func _box(center: Vector3, size: Vector3, tint: Color, turn: float = 0.) -> void:
	var axes: Basis = _frame.basis * Basis(Vector3.BACK, turn)
	_st.set_color(tint)
	for axis: int in 3:
		var i: int = (axis + 1) % 3
		var j: int = (axis + 2) % 3
		var b: Vector3 = axes[j] * size[j] * .5
		for side: float in [-1., 1.]:
			var a: Vector3 = axes[i] * size[i] * .5 * side
			var n: Vector3 = axes[axis] * side
			var p: Vector3 = _frame * center + n * size[axis] * .5
			_st.set_normal(n)
			for offset: Vector3 in [-a-b, a+b, a-b, -a-b, -a+b, a+b]:
				_st.add_vertex(p + offset)


func _finish() -> ArrayMesh:
	_st.index()
	return _st.commit()
