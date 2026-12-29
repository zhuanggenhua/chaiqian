extends RefCounted
## Catalogue art. All coordinates are in a 420 × 220 drawing, with light from above.

const INK := Color("0a1119")
const RUBBER := Color("202934")
const GRAPHITE := Color("374653")
const IRON := Color("62778b")
const STEEL := Color("b0c4d0")
const SILVER := Color("ecf5f6")

const TEAL_HIGHLIGHT := Color("b9d5cf")
const TEAL_PAINT := Color("428c83")
const TEAL_SHADE := Color("306966")
const TEAL_EDGE := Color("1e494e")
const RED_HIGHLIGHT := Color("ffb4a0")
const RED_PAINT := Color("cc4436")
const RED_SHADE := Color("9e322d")
const RED_EDGE := Color("722323")
const ORANGE_HIGHLIGHT := Color("ffb484")
const ORANGE_PAINT := Color("ee7031")
const ORANGE_SHADE := Color("bc4725")
const ORANGE_EDGE := Color("782f20")

var _c: Control
var _frame: Transform2D
var _detail: bool


static func paint(c: Control, id: int, box: Rect2) -> void:
	var unit: float = minf(box.size.x / 420.0, box.size.y / 220.0)
	if unit <= 0.0 or id < 0 or id > 2:
		return
	var art := new()
	art._c = c
	art._detail = unit > 0.44
	art._frame = Transform2D(Vector2.RIGHT * unit, Vector2.DOWN * unit,
			box.get_center() - Vector2(210, 110) * unit)
	c.draw_set_transform_matrix(art._frame)
	match id:
		0: art._remote()
		1: art._drill()
		2: art._carrier()
	c.draw_set_transform(Vector2.ZERO)


func _pose(x: float, y: float, angle: float = 0.0) -> void:
	_c.draw_set_transform_matrix(_frame * Transform2D(angle, Vector2(x, y)))


func _fill(points: PackedVector2Array, light: Color, dark: Color) -> void:
	if dark.a == 0.0 or light == dark:
		_c.draw_colored_polygon(points, light)
		return
	var hi: float = points[0].y
	var lo: float = hi
	for p: Vector2 in points:
		hi = minf(p.y, hi)
		lo = maxf(p.y, lo)
	var colors := PackedColorArray()
	for p: Vector2 in points:
		colors.append(light.lerp(dark, (p.y - hi) / (lo - hi)))
	_c.draw_polygon(points, colors)


func _face(xy: PackedFloat32Array, light: Color, dark: Color = Color.TRANSPARENT) -> void:
	var points := PackedVector2Array()
	for i in range(0, xy.size(), 2):
		points.append(Vector2(xy[i], xy[i+1]))
	_fill(points, light, dark)


func _panel(x: float, y: float, w: float, h: float, light: Color,
		dark: Color = Color.TRANSPARENT, bevel: float = 0.0) -> void:
	var b: float = bevel
	if b > 0.0:
		_face([x+b,y, x+w-b,y, x+w,y+b, x+w,y+h-b, x+w-b,y+h, x+b,y+h, x,y+h-b, x,y+b], light, dark)
	elif dark.a == 0.0:
		_c.draw_rect(Rect2(x,y,w,h), light)
	else:
		_face([x,y, x+w,y, x+w,y+h, x,y+h], light, dark)


func _oval(x: float, y: float, rx: float, ry: float, light: Color,
		dark: Color = Color.TRANSPARENT) -> void:
	var points := PackedVector2Array()
	var count: int = 36 if _detail else 16
	for i in count:
		points.append(Vector2(x, y) + Vector2.from_angle(TAU * i / count) * Vector2(rx, ry))
	_fill(points, light, dark)


func _shadow(x: float, y: float, w: float, h: float) -> void:
	for s: float in [1.0, 0.85, 0.65, 0.48]:
		_oval(x, y, w*s, h*s, Color(0.015, 0.03, 0.045, 0.19))


func _bolts(x: float, y: float, rx: float, ry: float, count: int, r: float) -> void:
	if not _detail:
		return
	for i in count:
		var p: Vector2 = Vector2(x, y) + Vector2.from_angle(TAU * i / count) * Vector2(rx, ry)
		_c.draw_circle(p + Vector2.DOWN, r + 0.5, INK, true, -1.0, true)
		_c.draw_circle(p, r, SILVER, true, -1.0, true)


func _remote() -> void:
	_shadow(213, 189, 155, 22)
	_pose(77, 81, -0.068)
	# Recessed carry handle and a bevelled case with moulded corner guards.
	_face([40,-12, 40,-38, 55,-53, 188,-53, 199,-42, 199,-10,
			177,-10, 177,-32, 63,-32, 63,-12], IRON, INK)
	_face([40,-12, 40,-38, 52,-49, 180,-49, 193,-36, 193,-10,
			173,-10, 173,-32, 60,-32, 60,-12], GRAPHITE, INK)
	_panel(69,-51,95,19,GRAPHITE,INK,4)
	if _detail:
		for i in 10:
			_panel(74+i*9,-49,3,13,IRON,RUBBER)
	_face([0,10, 26,-14, 39,-19, 252,-19, 267,-7, 267,90, 238,111, 0,106], IRON, INK)
	_face([24,0, 47,-17, 221,-17, 202,0], TEAL_HIGHLIGHT, TEAL_PAINT)
	_face([236,7, 265,-8, 265,88, 236,108], TEAL_SHADE, TEAL_EDGE)
	_panel(0,0,241,115,RUBBER,INK,12)
	_panel(5,2,231,106,TEAL_HIGHLIGHT,TEAL_SHADE,11)
	_panel(8,6,225,95,TEAL_PAINT,TEAL_SHADE,9)
	for x: int in [0,213]:
		_panel(x,-1,28,115,IRON,INK,7)
		_panel(x+1,3,26,108,GRAPHITE,INK,6)
		if _detail:
			for i in 6:
				_panel(x+2,29+i*10,23,5,INK,GRAPHITE)
			for y: int in [14,98]:
				_oval(x+14,y,4,4,STEEL,IRON)
				_panel(x+12,y-1,4,2,INK)
	_panel(40,14,69,67,TEAL_SHADE,TEAL_HIGHLIGHT,7)
	_panel(41,16,67,63,INK,GRAPHITE,6)
	_face([75,22, 91,22, 77,43, 93,43, 62,74, 70,52, 56,52], TEAL_HIGHLIGHT, TEAL_PAINT)
	_panel(41,85,67,9,RUBBER)
	for i in 4:
		var x: int = 44 + i*16
		_face([x,94, x+6,85, x+13,85, x+7,94], TEAL_PAINT)
	# A single red dome and a status lamp remain legible at list scale.
	_oval(166,60,40,39,TEAL_EDGE,TEAL_PAINT)
	_oval(166,56,39,38,SILVER,GRAPHITE)
	_oval(166,56,34,33,INK,IRON)
	_oval(166,56,30,29,INK)
	_oval(161,58,27,26,Color("ba2816"),Color("650f10"))
	_oval(158,52,26,25,Color("ff9368"),Color("bc1c12"))
	_oval(158,53,24,22,Color("ff5435"),Color("e11d13"))
	_oval(151,39,10,3,Color("ffb89e"))
	_panel(114,14,20,10,INK,RUBBER,3)
	_panel(117,16,14,5,Color("b4fff4"),Color("2ddbba"))


func _drill() -> void:
	_shadow(146, 191, 113, 17)
	_pose(50, 87, -0.18)
	# Rubber grip, trigger, battery and forward support handle.
	_face([16,13, 85,20, 81,41, 64,48, 61,87, 17,87, 24,47], GRAPHITE, INK)
	_face([28,33, 54,34, 44,77, 20,77], IRON, RUBBER)
	_face([61,33, 88,32, 82,49, 69,49, 71,42, 61,41], RED_PAINT, RED_SHADE)
	_panel(4,76,82,16,RED_SHADE,RED_EDGE,5)
	_panel(-4,82,102,31,GRAPHITE,INK,6)
	_panel(-2,86,92,18,INK,RUBBER,3)
	_panel(4,88,50,13,RED_PAINT,RED_SHADE,2)
	_panel(68,91,14,5,Color("85edce"))
	_panel(158,12,24,77,STEEL,INK,6)
	_panel(152,41,34,63,GRAPHITE,INK,6)
	_panel(148,35,42,10,IRON,INK,4)
	_panel(151,96,36,9,GRAPHITE,INK,3)
	if _detail:
		for i in 5:
			_panel(155,50+i*9,27,4,INK,GRAPHITE)
	# Fluted steel bit, with a continuous bright bevel on the leading edge.
	_face([194,-11, 330,-11, 350,0, 330,11, 194,11], SILVER, IRON)
	_panel(200,-7,131,5,SILVER)
	_face([331,-11, 350,0, 331,11, 336,0], STEEL, GRAPHITE)
	for i in 6:
		var x: int = 216+i*19
		_face([x,-11, x+8,-11, x+20,11, x+12,11], RUBBER, IRON)
		_face([x+8,-11, x+12,-11, x+24,11, x+20,11], SILVER, STEEL)
	_panel(160,-23,49,46,IRON,INK,8)
	_panel(192,-19,26,38,STEEL,GRAPHITE,5)
	_panel(198,-18,13,36,IRON,INK)
	_panel(213,-15,6,30,SILVER,IRON)
	_panel(149,-30,39,60,GRAPHITE,INK,7)
	_panel(164,-28,15,56,IRON,INK)
	_panel(165,-24,13,7,STEEL,IRON)
	# Motor shell and vented rear cap.
	_panel(-4,-34,142,70,GRAPHITE,INK,13)
	_panel(12,-39,148,73,RED_HIGHLIGHT,RED_EDGE,11)
	_face([15,-26, 25,-35, 150,-35, 160,-25, 160,21, 146,30,
			113,30, 103,20, 53,20, 42,30, 15,30], RED_PAINT, RED_SHADE)
	_face([15,-26, 26,-36, 149,-36, 155,-29, 53,-29, 43,-20, 15,-20], RED_HIGHLIGHT, RED_PAINT)
	_panel(3,-28,24,57,GRAPHITE,INK,6)
	for i in 4:
		var x: int = 36+i*11
		_face([x,-13, x+7,-13, x+1,9, x-6,9], INK, GRAPHITE)
	_panel(83,-18,56,31,RED_SHADE,RED_HIGHLIGHT,5)
	_panel(84,-17,54,28,RUBBER,GRAPHITE,4)
	for x: int in [92,106,120]:
		_face([x,-11, x+7,-11, x+13,-3, x+7,5, x,5, x+6,-3], RED_HIGHLIGHT, RED_PAINT)
	_panel(116,24,33,7,STEEL,IRON,2)
	_panel(78,-45,46,7,IRON,INK,2)


func _wheel(x: float, y: float) -> void:
	_oval(x+8,y-3,28,29,IRON,INK)
	_oval(x,y,28,29,GRAPHITE,INK)
	if _detail:
		for i in 18:
			var v: Vector2 = Vector2.from_angle(TAU*i/18)
			_c.draw_line(Vector2(x,y)+v*25, Vector2(x+5,y-2)+v*29, RUBBER, 3.0, true)
	_oval(x,y,23,24,INK,RUBBER)
	_oval(x,y,16,17,SILVER,IRON)
	_oval(x,y,13,14,GRAPHITE,INK)
	_bolts(x,y,10,11,6,1.4)
	_oval(x,y,7,7,ORANGE_HIGHLIGHT,ORANGE_SHADE)
	_oval(x-1,y-1,4,4,ORANGE_SHADE,ORANGE_EDGE)


func _jack(x: float, y: float) -> void:
	_panel(x-14,y+39,29,8,IRON,INK,2)
	_panel(x-4,y+16,9,23,SILVER,IRON)
	_panel(x-8,y,17,29,ORANGE_PAINT,ORANGE_SHADE,2)
	_panel(x+4,y,5,29,ORANGE_SHADE,ORANGE_EDGE)
	_panel(x-9,y+23,19,6,RUBBER,INK)
	_panel(x-9,y-2,19,5,STEEL,IRON)


func _carrier() -> void:
	_shadow(205, 189, 180, 28)
	_jack(349,136)
	_oval(315,163,25,28,RUBBER,INK)
	_face([64,131, 126,112, 352,124, 291,146], STEEL, GRAPHITE)
	_face([291,146, 352,124, 352,150, 291,176], ORANGE_SHADE, ORANGE_EDGE)
	_face([64,131, 291,144, 291,176, 64,163], IRON, INK)
	_face([64,131, 291,144, 291,155, 64,142], ORANGE_HIGHLIGHT, ORANGE_SHADE)
	_face([299,146, 345,130, 345,146, 299,162], ORANGE_HIGHLIGHT, ORANGE_SHADE)
	for i in 4:
		var x: int = 301+i*11
		var y: int = 146-i*4
		_face([x,y, x+6,y-2, x+10,y+12, x+4,y+14], INK)
	_panel(345,129,8,9,SILVER,ORANGE_HIGHLIGHT,2)
	_panel(293,147,8,9,SILVER,ORANGE_HIGHLIGHT,2)
	_panel(144,148,64,22,ORANGE_SHADE,ORANGE_EDGE,3)
	_panel(147,150,58,16,RUBBER,INK)
	if _detail:
		for i in 8:
			var x: int = 150+i*7
			_face([x,164, x+4,152, x+7,152, x+3,164], IRON,GRAPHITE)
	_wheel(107,174)
	_wheel(244,182)
	_jack(60,144)
	_jack(293,158)
	# Orange slewing ring, equipment cabinet and beacon.
	_oval(195,126,67,13,IRON,INK)
	_oval(195,122,66,13,ORANGE_SHADE,ORANGE_EDGE)
	_oval(195,118,65,11,ORANGE_PAINT,ORANGE_SHADE)
	_panel(104,87,34,38,ORANGE_PAINT,ORANGE_SHADE,4)
	_panel(108,93,24,23,GRAPHITE,INK,3)
	for i in 4:
		_panel(111,96+i*5,18,2,IRON)
	_panel(113,73,14,15,ORANGE_HIGHLIGHT,Color("ff5604"),5)
	_panel(110,84,20,5,IRON,INK,2)
	# Raised tube with the rig's black sleeve, flared rim and bolted steel lip.
	_pose(184, 80, -0.293)
	_panel(-47,-19,28,38,IRON,INK,7)
	_oval(-26,0,16,33,ORANGE_HIGHLIGHT,ORANGE_SHADE)
	_panel(-30,-34,121,68,ORANGE_PAINT,ORANGE_EDGE,6)
	_panel(-28,-33,117,21,ORANGE_HIGHLIGHT,ORANGE_PAINT,5)
	_panel(-30,8,117,21,ORANGE_SHADE,ORANGE_EDGE)
	_panel(-27,-32,10,64,GRAPHITE,INK)
	_panel(13,-35,5,68,ORANGE_SHADE,ORANGE_EDGE)
	_panel(27,-28,49,5,SILVER,ORANGE_HIGHLIGHT,2)
	_panel(24,-12,53,7,ORANGE_PAINT,ORANGE_SHADE,2)
	_panel(27,13,49,6,ORANGE_SHADE,ORANGE_EDGE,2)
	_panel(78,-36,37,72,ORANGE_HIGHLIGHT,ORANGE_SHADE,3)
	_panel(89,-36,22,72,IRON,INK)
	_panel(89,-26,22,51,GRAPHITE,INK)
	_panel(110,-39,22,78,ORANGE_HIGHLIGHT,ORANGE_EDGE,3)
	_oval(130,0,22,40,SILVER,GRAPHITE)
	_oval(132,0,21,39,IRON,STEEL)
	_oval(132,0,16,31,INK,RUBBER)
	_oval(133,0,13,27,Color("050a0e"),INK)
	_bolts(132,0,18,35,16,1.35)
	_pose(0,0)
	# Tubular cradle and near-side pivot.
	_face([130,128, 153,77, 182,77, 215,133, 198,133, 167,95, 149,129], ORANGE_PAINT, ORANGE_SHADE)
	_face([131,127, 153,79, 158,82, 138,128], ORANGE_HIGHLIGHT, ORANGE_PAINT)
	_panel(127,125,27,8,IRON,INK,2)
	_panel(194,129,27,8,IRON,INK,2)
	_oval(166,83,21,22,ORANGE_HIGHLIGHT,ORANGE_SHADE)
	_oval(166,83,16,17,GRAPHITE,INK)
	_bolts(166,83,12,13,6,1.5)
	_oval(166,83,8,8,SILVER,IRON)
	_oval(165,83,5,5,IRON,GRAPHITE)
