extends RefCounted
## Geometry is batched by joint, not by material or individual fastener.
## Each batch is built once; subsequent placements share immutable meshes.

const ENAMEL := Color("db592899")
const PAINT := Color("ad402099")
const EDGE := Color("f2a16999")
const CHARCOAL := Color("242c3499")
const BLACK := Color("12192299")
const TAPE := Color("15191f00")
const IRON := Color("535f6a55")
const STEEL := Color("a9b8bd55")
const CHROME := Color("dce5e955")
const TIRE := Color("20222acf")
const TREAD := Color("313439cf")
const RED := Color("ef201aff")
const LIGHT := Color("fff0bdff")
const AMBER := Color("ff7905ff")
const X := Vector3.RIGHT
const Y := Vector3.UP
const F := Vector3.FORWARD

var _v := PackedVector3Array()
var _n := PackedVector3Array()
var _c := PackedColorArray()
var _idx := PackedInt32Array()
var _paint := ShaderMaterial.new()


func build() -> Array[ArrayMesh]:
	_paint.shader = preload("res://cannon/rig_paint.gdshader")
	_paint.set_shader_parameter("wear", preload("res://office/steel-wear.webp"))
	_carrier()
	var batches: Array[ArrayMesh] = [_finish()]
	_turntable()
	batches.append(_finish())
	_cradle()
	batches.append(_finish())
	_barrel()
	batches.append(_finish())
	for s: float in [-1., 1.]:
		var foot := X * (s * 1.14)
		_cyl(foot, foot + F * .65, .089, PAINT, 12)
		_cyl(foot + F * .54, foot + F * .67, .10, IRON, 12)
		_cyl(foot - X * .10, foot + X * .10, .115, STEEL, 12)
	batches.append(_finish())
	for s: float in [-1., 1.]:
		var pin := X * (s * 1.14)
		_cyl(pin, pin - F, .055, CHROME, 12)
	batches.append(_finish())
	return batches


func _finish() -> ArrayMesh:
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = _v
	arrays[Mesh.ARRAY_NORMAL] = _n
	arrays[Mesh.ARRAY_COLOR] = _c
	arrays[Mesh.ARRAY_INDEX] = _idx
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	mesh.surface_set_material(0, _paint)
	_v = PackedVector3Array()
	_n = PackedVector3Array()
	_c = PackedColorArray()
	_idx = PackedInt32Array()
	return mesh


func _quad(a: Vector3, b: Vector3, c: Vector3, d: Vector3, n1: Vector3, n2: Vector3, tint: Color) -> void:
	var i := _v.size()
	_v.append(a)
	_v.append(b)
	_v.append(c)
	_v.append(d)
	_n.append(n1)
	_n.append(n2)
	_n.append(n2)
	_n.append(n1)
	for j in 4:
		_c.append(tint)
	# Godot uses clockwise front faces. Disk centers have only one triangle.
	if a != b:
		_idx.append(i)
		_idx.append(i + 2)
		_idx.append(i + 1)
	if c != d:
		_idx.append(i)
		_idx.append(i + 3)
		_idx.append(i + 2)


func _box(pos: Vector3, size: Vector3, color: Color, frame := Basis.IDENTITY) -> void:
	for i in 3:
		var u := (i + 1) % 3
		var v := (i + 2) % 3
		var b := frame[v] * size[v] * .5
		for side in [-1., 1.]:
			var normal: Vector3 = side * frame[i]
			var center := pos + normal * size[i] * .5
			var a: Vector3 = frame[u] * size[u] * .5 * side
			_quad(center-a-b, center+a-b, center+a+b, center-a+b, normal, normal, color)


func _strut(a: Vector3, b: Vector3, width: float, depth: float, tint: Color) -> void:
	_box((a + b)*.5, Vector3(width, depth, a.distance_to(b)), tint, Basis.looking_at(b-a, Y))


func _cyl(a: Vector3, b: Vector3, radius: float, tint: Color, count := 16) -> void:
	var length := a.distance_to(b)
	_lathe(a, (b-a)/length, [[0.,0.,tint], [0.,radius,tint], [length,radius,tint], [length,0.]], count)


# Each profile point stores axial distance, radius and outgoing material.
# A reversed profile makes the inner surface of the open bore.
func _lathe(origin: Vector3, axis: Vector3, profile: Array, count := 32) -> void:
	var u := axis.cross(Y if absf(axis.y)<.9 else X).normalized()
	var v := axis.cross(u)
	for row in range(profile.size() - 1):
		var p: Array = profile[row]
		var q: Array = profile[row+1]
		var along: float = q[0] - p[0]
		var slope: float = q[1] - p[1]
		var start: Vector3 = origin + axis*p[0]
		var end: Vector3 = origin + axis*q[0]
		var ra := u
		for j in count:
			var t := TAU*(j+1)/count
			var rb := u*cos(t) + v*sin(t)
			var na := (ra*along - axis*slope).normalized()
			var nb := (rb*along - axis*slope).normalized()
			if count <= 8:
				na = (na+nb).normalized()
				nb = na
			_quad(start+ra*p[1], start+rb*p[1], end+rb*q[1], end+ra*q[1], na, nb, p[2])
			ra = rb


func _wheel(center: Vector3, outward: Vector3) -> void:
	_lathe(center, outward, [[-.18,0.,TIRE],[-.18,.36,TIRE],[-.14,.436,TIRE],
		[.14,.436,TIRE],[.18,.36,TIRE],[.18,.255,STEEL],[.19,.23,IRON],
		[.156,.20,IRON],[.156,.138,PAINT],[.208,.100,ENAMEL],[.208,0.]], 24)
	for j in 24:
		var tread := Basis(X, TAU*j/24.)
		_box(center+tread.y*.437, Vector3(.298,.038,.071), TREAD, tread*Basis(Y,.18))
	for j in 6:
		var hub := center + Basis(X, TAU*j/6.).y*.158
		_cyl(hub+outward*.158, hub+outward*.19, .026, CHROME, 6)


func _carrier() -> void:
	_box(Vector3(0,.64,0), Vector3(1.75,.36,4.5), CHARCOAL)
	_box(Vector3(0,.88,0), Vector3(1.93,.20,4.54), STEEL)
	_box(Vector3(0,1.01,0), Vector3(1.90,.08,4.30), IRON)
	for side: float in [-1.,1.]:
		var x := X * side
		_box(x*.98+Y*.80, Vector3(.12,.33,1.64), PAINT)
		_box(x*1.05+Y*.82, Vector3(.03,.25,1.24), CHARCOAL)
		for i in 9:
			_box(x*1.076+Y*.82+F*(i-4)*.136, Vector3(.03,.21,.057), IRON, Basis(X,.29))
		for sign_z: float in [-1.,1.]:
			var front := F * sign_z
			var step := x*.726 + front*1.686 + Y*1.068
			_box(step, Vector3(.316,.048,.786), CHARCOAL)
			for i in 8:
				_box(step+Y*.03+front*(i-3.5)*.091, Vector3(.279,.024,.034), IRON)
			_wheel(x*1.076 + front*1.30 + Y*.452, x)
			_box(x*1.068 + front*1.30 + Y*.976, Vector3(.516,.09,.94), CHARCOAL)
			_box(x*1.325 + front*1.30 + Y*.96, Vector3(.032,.115,.94), ENAMEL)
			# Four load pads carry the chassis with the wheels still touching.
			var foot := x*1.49 + front*1.938
			_box(foot+Y*.056, Vector3(.428,.112,.46), CHARCOAL)
			_cyl(foot+Y*.11, foot+Y*.62, .083, CHROME, 10)
			_box(foot+Y*.67, Vector3(.258,.606,.25), IRON)
			_box(foot+Y*.415, Vector3(.266,.098,.267), BLACK)
			_box(foot+Y*.98, Vector3(.273,.052,.264), IRON)
			_box(x*1.10 + front*1.938 + Y*.65, Vector3(.776,.207,.206), IRON)
			_box(x*.772 + front*2.267 + Y*.766, Vector3(.25,.17,.098), BLACK)
			_box(x*.772 + front*2.317 + Y*.766, Vector3(.184,.094,.034), LIGHT if sign_z>0 else RED)
		var bumper := F * (side*2.272) + Y*.755
		_box(bumper, Vector3(1.20,.262,.05), EDGE)
		for i in 5:
			_box(bumper+F*(side*.028)+X*(i-2)*.226, Vector3(.113,.263,.028), BLACK, Basis(F,.318))
		var hatch := F * (side*1.69) + Y*1.066
		_box(hatch, Vector3(1.048,.039,.793), CHARCOAL)
		_box(hatch+Y*.018, Vector3(.962,.037,.711), IRON)
		_box(hatch+Y*.044, Vector3(.37,.029,.091), BLACK)
		for i in [-1.,1.]:
			for j in [-1.,1.]:
				var screw: Vector3 = hatch + X*i*.423 + F*j*.301
				_cyl(screw+Y*.035,screw+Y*.055, .027, STEEL, 6)
	_lathe(Vector3.ZERO, Y, [[1.05,0.,BLACK],[1.05,.94,BLACK],[1.12,.94,STEEL],
		[1.12,.98,IRON],[1.20,.98,IRON],[1.20,0.]], 32)


func _turntable() -> void:
	_cyl(Y*1.20, Y*1.33, 1.05, PAINT, 32)
	for side: float in [-1.,1.]:
		var x := X*side
		var anchor := x*.918
		var center := anchor + Y*2.34
		_box(anchor+Y*1.31, Vector3(.367,.18,1.62), CHARCOAL)
		_strut(anchor+Y*1.34-F*.61, center, .243,.364, STEEL)
		_strut(anchor+Y*1.34+F*.328, center, .243,.60, PAINT)
		_strut(anchor+x*.13+Y*1.34-F*.61, center+x*.13, .042,.112, CHROME)
		_cyl(center-x*.12, center+x*.145, .316, IRON, 24)
		_cyl(center+x*.146, center+x*.18, .231, CHARCOAL, 20)
		_cyl(center+x*.18, center+x*.20, .124, IRON, 16)
		_cyl(center+x*.20, center+x*.24, .083, CHROME, 6)
		_box(x*1.119+Y*1.324+F*.58, Vector3(.26,.17,.284), BLACK)
		for i in 6:
			var bolt := center+x*.175+Basis(X, TAU*i/6.).y*.181
			_cyl(bolt, bolt+x*.038, .025, STEEL, 6)
	# Rear equipment cabinet and warning beacon rotate with the yoke.
	_box(Vector3(-.862,1.614,.74), Vector3(.51,.564,.43), ENAMEL)
	_box(Vector3(-.862,1.626,.96), Vector3(.427,.392,.036), CHARCOAL)
	for j in 4:
		_box(Vector3(-.862,1.547+j*.065,.987), Vector3(.34,.024,.04), IRON)
	_lathe(Vector3(-.862,1.89,.74), Y, [[0.,0.,BLACK],[0.,.105,BLACK],[.066,.105,AMBER],
		[.066,.086,AMBER],[.212,.076,AMBER],[.23,0.]], 12)


func _cradle() -> void:
	for s: float in [-1.,1.]:
		var x := X * s
		_cyl(x*.60, x*.92, .201, IRON)
		_box(x*.736 + F*.364, Vector3(.151,.306,1.438), CHARCOAL)
		_box(x*.818 + F*.607, Vector3(.05,.103,.752), STEEL)
		var pin := x*.732+F*.90-Y*.08
		_cyl(pin, pin+x*.5, .137, ENAMEL)
		_cyl(pin+x*.48, pin+x*.553, .079, IRON, 8)


func _barrel() -> void:
	# Dark interior, flared rim, breech cap and stepped sleeves on a single shell.
	_lathe(Vector3.ZERO, F, [
		[-.64,0.,IRON],[-.64,.414,CHARCOAL],[-.595,.468,PAINT],[-.49,.642,ENAMEL],
		[-.414,.73,CHARCOAL],[-.31,.73,PAINT],[-.28,.713,ENAMEL],[.36,.714,PAINT],
		[.41,.742,PAINT],[1.40,.758,ENAMEL],[1.48,.784,ENAMEL],[1.745,.784,BLACK],
		[1.765,.801,TAPE],[2.106,.801,BLACK],[2.12,.827,PAINT],[2.183,.864,ENAMEL],
		[2.39,.864,EDGE],[2.436,.84,IRON],[2.464,.836,STEEL],[2.50,.813,IRON],
		[2.50,.649,CHARCOAL],[2.465,.617,BLACK],[2.30,.617,BLACK],[2.255,.607,Color("080b1199")],
		[.58,.607,BLACK],[.58,0.]], 40)
	for j in 16:
		var rim := F*2.50 + Basis(F,TAU*j/16.).x*.733
		_cyl(rim, rim+F*.028, .034, CHROME, 6)
		var rear := -F*.643 + Basis(F,TAU*j/16.).x*.346
		_cyl(rear, rear-F*.032, .029, STEEL, 6)
	for j in 8:
		var rail := Basis(F,TAU*(j+.5)/8.)
		_box(rail.y*.737 + F*.912, Vector3(.122,.098,.90), ENAMEL, rail)
	_cyl(-F*.638, -F*.701, .278, CHARCOAL, 24)
	_cyl(-F*.698, -F*.733, .185, PAINT, 12)
