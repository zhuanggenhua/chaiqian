extends RefCounted
## The case and carrier are the same assets used on a job. The cutting drill
## follows the red shell, black grips and silver auger of equipment_plate.gd.

const Carrier = preload("res://cannon/rig.gd")
const Case = preload("res://office/charge_case.gd")
const DARK := "27343a"
const RUBBER := "161e22"
const RED := "c63125"
const SILVER := "b6c1c2"
const STEEL := "637175"
const CASE_X := -7.4
const DRILL_X := -4.7
const BENCH := .96
const Z := 6.45
var k: Variant


func build(kit: Variant,levels: Array) -> void:
	k = kit
	_cabinet(CASE_X,"386965")
	_cabinet(DRILL_X,"924638")
	if levels[0] > 0:
		k.phase(3)
		_case()
		for i: int in range(1,levels[0]):
			_pack(Vector3(CASE_X-.619,BENCH+.068,.225-i*.235+Z),"39776e")
	if levels[1] > 0:
		k.phase(4)
		_drill()
		for i: int in range(1,levels[1]):
			_pack(Vector3(DRILL_X+.618,BENCH+.068,.225-i*.235+Z),RED)
	if levels[2] > 0:
		k.phase(5)
		var rig := Carrier.new()
		rig.position = Vector3(5,0,7)
		rig.rotation.y = -1.83
		k.prop(rig)
		for i: int in range(1,levels[2]):
			_ammo_rack(Vector3(2.82+i*1.54,.0785,9.852))


func _cabinet(x: float,color: String) -> void:
	for dx: float in [-.821,.821]:
		for dz: float in [-.311,.311]:
			var c := Vector3(x+dx,.094,Z+dz)
			k.tube(c-Vector3.BACK*.046,c+Vector3.BACK*.046,.094,RUBBER,"rubber")
			k.tube(c-Vector3.BACK*.049,c+Vector3.BACK*.049,.044,STEEL)
			k.box(c+Vector3.UP*.104,Vector3(.053,.124,.131),STEEL,"steel")
	k.box(Vector3(x,.548,Z),Vector3(1.949,.714,.877),DARK,"steel")
	for i: int in 4:
		var y := .315+i*.166
		k.box(Vector3(x,y,Z+.451),Vector3(1.862,.153,.046),color)
		k.box(Vector3(x,y+.045,Z+.477),Vector3(1.813,.039,.033),RUBBER)
		k.box(Vector3(x,y+.059,Z+.496),Vector3(1.813,.018,.026),SILVER,"steel")
		k.box(Vector3(x-.763,y-.029,Z+.476),Vector3(.153,.044,.012),"dedfcb")
	for y: float in [.436,.568,.7]:
		k.box(Vector3(x+.98,y,Z),Vector3(.018,.036,.546),STEEL,"steel")
	k.box(Vector3(x,.912,Z),Vector3(2.089,.071,.985),"b1936a","wood")
	k.box(Vector3(x,.954,Z),Vector3(1.991,.012,.859),"344142","rubber")
	k.box(Vector3(x,1.017,Z-.46),Vector3(2.08,.142,.032),STEEL,"steel")


func _case() -> void:
	var unit := MeshInstance3D.new()
	unit.mesh = Case.mesh()
	unit.position = Vector3(CASE_X,BENCH+.173,Z-.085)
	k.prop(unit)
	var p := unit.position+Vector3(0,.238,.082)
	for s: float in [-1.,1.]:
		var a := p+Vector3.RIGHT*s*.18
		var b := a-Vector3.RIGHT*s*.031+Vector3.UP*.033
		k.beam(a-Vector3.UP*.078,a+Vector3.UP*.009,.039,.048,DARK)
		k.beam(a.lerp(b,-.16),a.lerp(b,1.08),.046,.042,DARK)
		k.tube(a-Vector3.BACK*.021,a+Vector3.BACK*.021,.024,DARK)
		k.tube(b-Vector3.BACK*.022,b+Vector3.BACK*.022,.023,DARK)
		k.tube(a-Vector3.UP*.056,a-Vector3.UP*.056+Vector3.BACK*.029,.012,SILVER)
	var grip := p+Vector3.UP*.033
	k.tube(grip-Vector3.RIGHT*.151,grip+Vector3.RIGHT*.151,.026,RUBBER,"rubber")
	for i: int in range(-5,6):
		var q := grip+Vector3.RIGHT*i*.02
		k.tube(q,q+Vector3.RIGHT*.008,.028,DARK,"rubber")


func _drill() -> void:
	var p := Vector3(DRILL_X-.226,BENCH+.275,Z)
	var x := Vector3.RIGHT
	var y := Vector3.UP
	var z := Vector3.BACK
	# Rounded-over motor housing. The last rings taper into the gearbox.
	var profile := [Vector2(-.194,.059),Vector2(-.18,.077),Vector2(-.14,.082),
		Vector2(-.126,.093),Vector2(.146,.093),Vector2(.166,.084),
		Vector2(.176,.072),Vector2(.209,.063)]
	var colors := [RUBBER,DARK,"8b271e",RED,"e64732","932e22",STEEL]
	for i: int in profile.size()-1:
		var a: Vector2 = profile[i]
		var b: Vector2 = profile[i+1]
		for j: int in 16:
			var v := _profile(j)
			var u := _profile(j+1)
			k.quad(p+x*a.x+v*a.y,p+x*b.x+v*b.y,p+x*b.x+u*b.y,p+x*a.x+u*a.y,colors[i])
			if i == 0:
				var back := p+x*a.x
				k.quad(back,back+v*a.y,back+u*a.y,back,DARK)
			if i == profile.size()-2:
				var front := p+x*b.x
				k.quad(front,front+u*b.y,front+v*b.y,front,STEEL)
	k.tube(p-x*.198,p-x*.183,.061,DARK,"rubber",16)
	for d: float in [-1.,1.]:
		for i: int in 5:
			var q := p+x*(-.108+i*.014)+z*d*.071
			k.beam(q-y*.031,q+y*.031+x*.014,.006,.009,RUBBER,"rubber")
		var dial := p+x*.073
		k.tube(dial+z*.063*d,dial+z*.087*d,.038,DARK,"steel",20)
		k.tube(dial+z*.087*d,dial+z*.095*d,.027,STEEL,"steel",20)
		k.box(dial+z*.098*d,Vector3(.012,.046,.007),RUBBER,"rubber",Vector3(0,0,-.43))
		for i: int in range(-1,2):
			var mark := dial+y.rotated(z,i*.61)*.045+z*.071*d
			k.box(mark,Vector3(.005,.009,.006),SILVER,"steel",Vector3(0,0,i*.61))
		for side: float in [-1.,1.]:
			var bolt := p+x*.126+y*.034*side
			k.tube(bolt+z*.068*d,bolt+z*.074*d,.008,DARK)
			k.tube(bolt+z*.073*d,bolt+z*.075*d,.0045,SILVER,"steel",6)
		k.box(p+z*.072*d-x*.008,Vector3(.037,.059,.004),"902920")
		for i: int in range(-1,2):
			k.box(p+z*.075*d-x*.008+y*.012*i,Vector3(.025,.004,.003),SILVER)
	# Rear rubber handle, switch and slide-in battery.
	k.beam(p-x*.117-y*.056,p-x*.152-y*.222,.081,.061,RUBBER,"rubber")
	for i: int in 5:
		var grip := p-x*(.131+.003*i)-y*(.122+.015*i)
		k.box(grip,Vector3(.063,.006,.086),DARK,"rubber",Vector3(0,0,-.208))
	k.box(p-x*.078-y*.102,Vector3(.041,.044,.046),RED)
	k.box(p-x*.131-y*.213,Vector3(.164,.034,.121),"932e22")
	_pack(p-x*.131-y*.232,RED,.63)
	# Side handle clamps onto the first collar.
	var handle := p+x*.208
	k.tube(handle,handle-y*.247,.026,DARK)
	k.tube(handle-y*.127,handle-y*.255,.036,RUBBER,"rubber")
	for i: int in 8:
		var q := handle-y*(.129+i*.019)
		k.tube(q,q-y*.013,.049 if i == 0 or i == 7 else .038,DARK,"rubber")
	var collar_x := .187
	for width: float in [.058,.024,.038,.01,.016]:
		var steel := width < .028
		k.tube(p+x*collar_x,p+x*(collar_x+width),.052 if steel else .063,
			STEEL if steel else DARK,"steel",16)
		collar_x += width
	var shank := p+x*collar_x
	k.tube(shank,shank+x*.362,.016,STEEL)
	# Two continuous spiral flutes meet the carbide tip.
	for side: float in [-1.,1.]:
		for i: int in 64:
			var dir := y.rotated(x,i*PI/5.33333)*side
			var next := y.rotated(x,(i+1)*PI/5.33333)*side
			var a := shank + x*(.025+.005*i)
			var b := a+x*.005
			k.quad(a+dir*.015,a+dir*.024,b+next*.024,b+next*.015,SILVER,"steel")
			k.quad(a+dir*.024,a+dir*.024+x*.006,b+next*.024+x*.006,b+next*.024,SILVER,"steel")
		k.beam(shank+x*.344+y*side*.016,shank+x*.377,.019,.011,SILVER)


func _profile(i: int) -> Vector3:
	var a := TAU*i/16
	return Vector3(0,clampf(cos(a)*1.12,-1,1),clampf(sin(a)*1.03,-.762,.762))


func _pack(p: Vector3,tint: String,scale: float = 1.) -> void:
	k.box(p,Vector3(.243,.136,.19)*scale,RUBBER,"rubber")
	k.box(p+Vector3.UP*.045*scale,Vector3(.254,.034,.191)*scale,tint)
	k.box(p+Vector3.BACK*.096*scale,Vector3(.153,.036,.01)*scale,tint)
	for i: int in 3:
		k.box(p+Vector3(.028*i-.034,0,.103)*scale,Vector3(.016,.013,.003)*scale,"87d9cb","light")


func _ammo_rack(p: Vector3) -> void:
	k.box(p,Vector3(1.36,.157,.76),DARK,"steel")
	for side: float in [-1.,1.]:
		k.box(p+Vector3(0,.083,.284*side),Vector3(1.39,.107,.091),"bc5a2f")
		k.box(p+Vector3(.625*side,.091,0),Vector3(.091,.131,.714),STEEL,"steel")
	for i: int in 3:
		k.ball(p+Vector3((i-1)*.375,.255,0),Vector3.ONE*.181,"636666","steel")
