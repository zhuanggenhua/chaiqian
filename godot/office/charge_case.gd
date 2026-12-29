extends "res://cannon/rig_parts.gd"
## Closed game prop. Reuse the equipment shader's vertex-coded finishes
## and batch all relief into one surface. The wall is local Z = 0.

const JADE := Color("39736b99")
const FOREST := Color("22524f99")
const GASKET := Color("101c21cf")
const GUARD := Color("233237cf")
const RIDGE := Color("3e5154cf")
const HAZARD := Color("ff602799")
const REFLECTOR := Color("ffdfab99")
const LENS := Color("ff1813ff")
const HOTSPOT := Color("ff8572ff")
const Z := Vector3.BACK
static var _shared: ArrayMesh


static func mesh() -> ArrayMesh:
	if not _shared:
		_shared = new()._case_mesh()
	return _shared


func _case_mesh() -> ArrayMesh:
	_paint.shader = preload("res://cannon/rig_paint.gdshader")
	_paint.set_shader_parameter("wear", preload("res://office/steel-wear.webp"))
	# Design grid, 600 x 340. A black gasket sits in the step between lips.
	_panel(Vector3(0, 0, 48), Vector3(566, 298, 88), 40, 10, FOREST, 3)
	_panel(Vector3(0, 0, 80), Vector3(582, 314, 20), 40, 5, JADE, 3)
	_panel(Vector3(0, 0, 96), Vector3(576, 308, 18), 39, 3, GASKET, 3)
	_panel(Vector3(0, 0, 111), Vector3(582, 314, 18), 40, 4, FOREST, 3)
	_panel(Vector3(0, 0, 130), Vector3(560, 296, 46), 34, 12, JADE, 3)
	for side: float in [-1., 1.]:
		_guards(side)
		_band(side)
		# Rear contact pads and grip ridges are visible on loose sections.
		_panel(Vector3(164*side, 0, 6), Vector3(84, 254, 12), 15, 4, GUARD)
		_box(Vector3(0, 89*side, 5), Vector3(196, 12, 6), GUARD)
		# Raised clasp overlapping the seam. Two narrow highlights on its rim.
		_box(Vector3(78*side, 155, 92), Vector3(76, 15, 78), GASKET)
		_box(Vector3(78*side, 163, 102), Vector3(62, 10, 46), IRON)
		for edge: float in [-1., 1.]:
			_box(Vector3(78*side + edge*21, 168, 102), Vector3(6, 4, 39), STEEL)
		_cyl(Vector3(62*side, -153, 96), Vector3(121*side, -153, 96), 15, RIDGE, 8)
		_cyl(Vector3(83*side, -153, 96), Vector3(100*side, -153, 96), 16, IRON, 8)
	_faceplate()
	for i: int in _v.size():
		_v[i] *= .001
	return _finish()


func _guards(side: float) -> void:
	# Continuous rubber over the short edges, with four thicker boots.
	_panel(Vector3(268*side, 0, 87), Vector3(56, 261, 144), 16, 11, GUARD)
	for sign_y: float in [-1., 1.]:
		var corner := Vector3(249*side, 123*sign_y, 86)
		_panel(corner, Vector3(102, 94, 172), 31, 10, GUARD, 3)
		_panel(corner + Z*81, Vector3(76, 68, 16), 20, 5, RIDGE)
		var inset := corner + Z*89
		_cyl(inset - Z*2, inset + Z*2, 13, GASKET, 8)
		_cyl(inset + Z, inset + Z*4, 8, STEEL, 6)
	for i: int in range(-2, 3):
		_box(Vector3(295*side, i*28, 86), Vector3(10, 9, 96), RIDGE)
		_box(Vector3(265*side, i*28, 161), Vector3(33, 10, 8), RIDGE)


func _band(side: float) -> void:
	var center := Vector3(166*side, 0, 150)
	_panel(center, Vector3(65, 285, 25), 13, 6, FOREST)
	_panel(center + Z*10, Vector3(45, 267, 19), 9, 4, HAZARD)
	_box(center + Vector3(0, 74, 20), Vector3(44, 23, 2), REFLECTOR)
	_box(center + Vector3(0, 50, 20), Vector3(44, 8, 2), REFLECTOR)
	for sign_y: float in [-1., 1.]:
		_box(Vector3(166*side, 154*sign_y, 102), Vector3(45, 10, 39), HAZARD)


func _faceplate() -> void:
	_panel(Vector3(0, 17, 153), Vector3(245, 159, 16), 24, 6, FOREST)
	_panel(Vector3(0, 17, 160), Vector3(228, 141, 14), 18, 4, GASKET)
	# The same lightning pictogram used on the equipment card.
	_quad(Vector3(-75, 69, 168), Vector3(-32, 69, 168), Vector3(-65, 9, 168),
			Vector3(-100, 9, 168), Z, Z, HAZARD)
	_quad(Vector3(-69, 28, 168), Vector3(-29, 28, 168), Vector3(-82, -39, 168),
			Vector3(-82, -39, 168), Z, Z, HAZARD)
	_panel(Vector3(51, 36, 168), Vector3(106, 55, 14), 16, 5, IRON)
	_panel(Vector3(51, 36, 174), Vector3(94, 42, 6), 11, 2, BLACK)
	_panel(Vector3(51, 36, 177), Vector3(84, 32, 6), 10, 2, LENS)
	_box(Vector3(51, 44, 180), Vector3(67, 4, 1), HOTSPOT)
	for i: int in 3:
		_box(Vector3(51, -i*14, 168), Vector3(89, 6, 5), RIDGE)
	_box(Vector3(0, -96, 154), Vector3(226, 39, 6), FOREST)
	for i: int in 6:
		var a := Vector3(-106 + i*36, -110, 158)
		var across := X*23.
		var up := X*12. + Y*28.
		_quad(a, a + up, a + up + across, a + across, Z, Z, REFLECTOR if i==0 else HAZARD)


func _panel(center: Vector3, size: Vector3, radius: float, bevel: float, tint: Color, steps: int = 2) -> void:
	# Traverse the rounded rectangle counterclockwise. Shared radial normals
	# smooth each corner; independent bevel normals leave a sharp parting line.
	var half_depth := size.z*.5
	var cap := Z*half_depth
	var wall := Z*(half_depth - bevel)
	var prev := Vector3.ZERO
	var old_normal := Vector3.ZERO
	for i: int in 4*(steps+1)+1:
		var corner := (i/(steps+1))%4
		var span := i%(steps+1)
		var angle := (corner + float(span)/steps)*PI*.5
		var normal := Vector3(cos(angle), sin(angle), 0)
		var pos := center + Vector3((size.x*.5-radius)*(1. if corner==0 or corner==3 else -1.),
				(size.y*.5-radius)*(1. if corner<2 else -1.), 0) + normal*radius
		if i>0:
			var a := prev - old_normal*bevel
			var b := pos - normal*bevel
			_quad(prev-wall, pos-wall, pos+wall, prev+wall, old_normal, normal, tint)
			_quad(a-cap, b-cap, pos-wall, prev-wall, (old_normal-Z).normalized(), (normal-Z).normalized(), tint)
			_quad(prev+wall, pos+wall, b+cap, a+cap, (old_normal+Z).normalized(), (normal+Z).normalized(), tint)
			_quad(a+cap, b+cap, center+cap, center+cap, Z, Z, tint)
			_quad(b-cap, a-cap, center-cap, center-cap, -Z, -Z, tint)
		prev = pos
		old_normal = normal
