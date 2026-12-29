extends RefCounted
## Company yard, in metres. Permanent improvements occupy groups 1 and 2.
## Only the assets on the benches / parking bay belong to groups 3, 4 and 5.

const Office = preload("res://renewal/depot_office.gd")
const Screen = preload("res://renewal/depot_screen.gd")
const Tools = preload("res://renewal/depot_tools.gd")
const GOLD := "e4ae41"
const WHITE := "deded0"
const DARK := "344148"
const STEEL := "899897"
const WALL := "7c939b"
const NAVY := "255270"
var k: Variant


func build(kit: Variant,levels: Array,facilities: Array) -> void:
	k = kit
	k.phase(0)
	_pavement()
	_boundary()
	_workshop()
	_storage()
	Tools.new().build(k,levels)
	if facilities[0]:
		k.phase(1)
		Office.new().build(k)
	if facilities[1]:
		k.phase(2)
		Screen.new().build(k)
	k.phase(0)


func _pavement() -> void:
	# Stencil corners remain visible on the empty pads and after purchase.
	_mark_pad(Vector3(-9.75,0,-3.62),Vector2(14.76,9.1))
	_mark_pad(Vector3(10.06,0,-4.02),Vector2(17.69,15.66))
	_mark_pad(Vector3(4.87,0,7.651),Vector2(6.93,5.735))
	_mark_pad(Vector3(-6.05,0,6.633),Vector2(6.012,2.756))
	for i: int in 15:
		k.box(Vector3(-.457,.007,-11.18+i*1.677),Vector3(.10,.013,.84),WHITE)
	for z: float in [-7.35,1.05,9.52]:
		for d: float in [-1.,1.]:
			var p := Vector3(-.45+d*.87,.022,z)
			k.beam(p,p+Vector3(.278,0,.389*d),.089,.014,WHITE,"paint")
			k.beam(p,p+Vector3(-.278,0,.389*d),.089,.014,WHITE,"paint")
			k.beam(p,p+Vector3(0,0,.879*d),.098,.014,WHITE,"paint")
	# A slotted drain runs across the apron at the entrance.
	k.box(Vector3(0,.008,11.917),Vector3(38.86,.014,.308),STEEL,"steel")
	for i: int in 167:
		k.box(Vector3((i-83)*.232,.017,11.917),Vector3(.125,.009,.227),DARK,"steel")
	for i: int in 3:
		var x := -15.8+i*11.306
		k.tube(Vector3(x,0,2.82),Vector3(x,.022,2.82),.379,"65655e","steel",24)
		k.tube(Vector3(x,.022,2.82),Vector3(x,.027,2.82),.31,DARK,"steel",24)
		for j: int in range(-2,3):
			k.box(Vector3(x+.075*j,.03,2.82),Vector3(.032,.01,.427),"73736f","steel")
	for i: int in 7:
		k.box(Vector3(-2.628+i*.729,.012,10.539),Vector3(.382,.018,.941),WHITE)


func _mark_pad(p: Vector3,size: Vector2) -> void:
	for d: float in [-1.,1.]:
		var z := size.y*.5*d
		var x := size.x*.5*d
		k.box(p+Vector3(0,.01,z),Vector3(size.x,.014,.082),GOLD)
		k.box(p+Vector3(x,.01,0),Vector3(.082,.014,size.y-.08),GOLD)
		for e: float in [-1.,1.]:
			var corner := p+Vector3(size.x*.5*e,.023,z)
			k.box(corner-Vector3.RIGHT*.491*e,Vector3(1.15,.012,.192),WHITE)
			k.box(corner-Vector3.BACK*.534*d,Vector3(.194,.012,.887),WHITE)
		for i: int in 5:
			var a := p+Vector3(x-d*.272,.019,(i-2)*.401)
			k.beam(a,a+Vector3(d*.235,0,.219),.089,.012,GOLD,"paint")


func _boundary() -> void:
	for side: float in [-1.,1.]:
		_fence(Vector3(side*19.773,0,-13.716),Vector3(side*19.773,0,13.716),10)
		_mast(Vector3(18.971*side,0,-12.561))
		_mast(Vector3(19.039*side,0,4.856))
		for j: int in 4:
			k.tree(Vector3(20.826*side,0,-11.634+j*5.813),5.36+1.13*sin(j*1.11))
		for j: int in 3:
			var x := side*(4.3+2.693*j)
			_barrier(Vector3(x,0,13.485))
	_fence(Vector3(-19.773,0,-13.716),Vector3(19.773,0,-13.716),14)
	for x: float in [-15.13,-4.3,2.88,8.325,14.68]:
		k.tree(Vector3(x,0,-14.949),6.123+1.273*cos(x))
	for x: float in [-2.339,2.339]:
		_bollard(Vector3(x,0,13.5))


func _fence(a: Vector3,b: Vector3,count: int) -> void:
	k.beam(a+Vector3.UP*.173,b+Vector3.UP*.173,.287,.346,"888b87","concrete")
	for i: int in count+1:
		var p := a.lerp(b,float(i)/count)
		k.box(p+Vector3.UP*1.132,Vector3(.134,2.264,.134),DARK,"steel")
		k.box(p+Vector3.UP*2.264,Vector3(.164,.046,.164),STEEL,"steel")
		if i == count:
			break
		var q := a.lerp(b,float(i+1)/count)
		for y: float in [.497,1.976]:
			k.beam(p+Vector3.UP*y,q+Vector3.UP*y,.069,.081,STEEL)
		for j: int in range(1,14):
			k.box(p.lerp(q,j/14.)+Vector3.UP*1.235,Vector3(.024,1.834,.024),STEEL,"steel")


func _mast(p: Vector3) -> void:
	k.box(p+Vector3.UP*.279,Vector3(.552,.558,.552),"979588","concrete")
	k.tube(p+Vector3.UP*.524,p+Vector3.UP*1.91,.146,DARK)
	k.tube(p+Vector3.UP*1.9,p+Vector3.UP*7.46,.084,STEEL)
	k.box(p+Vector3.UP*7.39,Vector3(1.577,.084,.113),DARK,"steel")
	for s: float in [-1.,1.]:
		var a := p+Vector3(.494*s,7.661,0)
		var rot := Vector3(.543,s*.32,0)
		k.box(a,Vector3(.578,.438,.182),DARK,"steel",rot)
		k.box(a+Basis.from_euler(rot).z*.091,Vector3(.521,.381,.027),"ffefc6","light",rot)
		k.beam(a,a-Vector3.UP*.281,.054,.069,STEEL)


func _barrier(p: Vector3) -> void:
	var profile := [Vector2(.338,0),Vector2(.338,.153),Vector2(.141,.425),Vector2(.105,.824)]
	for d: float in [-1.,1.]:
		for i: int in 3:
			var a: Vector2 = profile[i]
			var b: Vector2 = profile[i+1]
			var start := p + Vector3(0,a.y,a.x*d)
			var end := p + Vector3(0,b.y,b.x*d)
			var x := Vector3.RIGHT*1.146
			k.quad(start-x,end-x,end+x,start+x,GOLD if i else "aaa598","concrete")
			for s: float in [-1.,1.]:
				k.quad(start+x*s,end+x*s,p+x*s+Vector3.UP*b.y,p+x*s+Vector3.UP*a.y,"a39d8e","concrete")
	k.box(p+Vector3.UP*.819,Vector3(2.299,.018,.214),GOLD,"concrete")


func _bollard(p: Vector3) -> void:
	k.tube(p,p+Vector3.UP*.071,.153,DARK)
	k.tube(p,p+Vector3.UP*.919,.092,GOLD,"paint")
	for y: float in [.239,.609]:
		k.tube(p+Vector3.UP*y,p+Vector3.UP*(y+.16),.094,DARK,"rubber")


func _workshop() -> void:
	# Low double-bay maintenance shed behind the proposed dispatch office.
	var c := Vector3(-10.176,0,-11.277)
	k.box(c+Vector3.UP*2.255,Vector3(15.647,4.51,4.363),WALL,"steel")
	k.box(c+Vector3.UP*.389,Vector3(15.741,.778,4.493),"8a8882","concrete")
	for d: float in [-1.,1.]:
		var ridge := c+Vector3.UP*5.198
		var edge := c+Vector3(0,4.482,2.595*d)
		var end := c+Vector3(0,4.482,0)
		k.box((ridge+edge)*.5,Vector3(16.378,.117,2.747),NAVY,"paint",Vector3(d*.269,0,0))
		k.box(edge,Vector3(16.476,.214,.113),"427696")
		for i: int in range(-22,23):
			var offset := Vector3(i*.361,.065,0)
			k.beam(ridge+offset,edge+offset,.046,.043,"4d7e94")
		for s: float in [-1.,1.]:
			var v := Vector3.RIGHT*7.825*s
			k.quad(ridge+v,edge+v,end+v,end+v,WALL)
			k.beam(ridge+v,edge+v,.084,.126,NAVY)
		for i: int in range(-8,9):
			k.box(c+Vector3(d*7.833,2.62,i*.252),Vector3(.051,3.641,.04),"607b87","steel")
	for i: int in 75:
		k.box(c+Vector3((i-37)*.206,2.616,2.19),Vector3(.045,3.672,.046),"678490","steel")
	for x: float in [-4.954,.209]:
		var p := c+Vector3(x,0,2.265)
		k.box(p+Vector3.UP*1.85,Vector3(4.394,3.7,.154),DARK)
		for i: int in 21:
			k.box(p+Vector3(0,.083+i*.169,.115),Vector3(4.016,.157,.048),"809097","steel")
		for i: int in 4:
			k.box(p+Vector3((i-1.5)*.881,2.448,.153),Vector3(.746,.252,.047),"304e60","glass")
		k.box(p+Vector3(0,3.635,.076),Vector3(4.544,.293,.409),NAVY)
		for d: float in [-1.,1.]:
			_bollard(p+Vector3(d*2.169,0,.46))
	var sign_pos := c+Vector3(5.182,3.21,2.367)
	k.box(sign_pos,Vector3(4.684,.896,.096),NAVY)
	k.sign("顺拆工程",sign_pos+Vector3.BACK*.055,.602)
	k.box(c+Vector3(4.,1.14,2.254),Vector3(1.32,2.28,.181),DARK)
	k.box(c+Vector3(4.,1.118,2.351),Vector3(1.193,2.162,.067),"50758c")
	k.box(c+Vector3(4.,1.597,2.396),Vector3(.812,.612,.042),"273e46","glass")
	k.box(c+Vector3(4.374,1.015,2.441),Vector3(.172,.041,.046),STEEL,"steel")


func _storage() -> void:
	_container(Vector3(-14.571,0,5.975),"337570","234d4d","周 转 料 具")
	_container(Vector3(15.361,0,6.795),"ae5434","863e2c","备 品 备 件")
	_container(Vector3(4.778,0,-11.866),"4b6473","364b59")
	for x: float in [-15.081,15.649]:
		var p := Vector3(x,0,9.91)
		for dx: float in [-1.739,1.739]:
			k.box(p+Vector3(dx,.097,0),Vector3(.229,.194,1.585),"a58560","wood")
		for row: int in 3:
			for i: int in 5-row:
				var a := p+Vector3(0,.343+.249*row,(i-2+row*.5)*.292)
				var b := a+Vector3.RIGHT*2.366
				k.tube(a-Vector3.RIGHT*2.366,b,.145,STEEL,"steel",10)
				k.tube(b,b+Vector3.RIGHT*.008,.114,DARK,"rubber",10)
		for dx: float in [-1.739,1.739]:
			for d: float in [-1.,1.]:
				k.beam(p+Vector3(dx,.154,.762*d),p+Vector3(dx,.982,.413*d),.065,.046,DARK)
			k.box(p+Vector3(dx,.981,0),Vector3(.068,.035,.859),DARK)


func _container(p: Vector3,color: String,trim: String,label: String = "") -> void:
	k.box(p+Vector3.UP*1.306,Vector3(6.024,2.529,2.357),color,"steel")
	for d: float in [-1.,1.]:
		for y: float in [.074,2.536]:
			k.box(p+Vector3(0,y,1.177*d),Vector3(6.094,.148,.107),trim,"steel")
		for i: int in range(-13,14):
			k.box(p+Vector3(.212*i,1.297,1.199*d),Vector3(.101,2.321,.082),trim,"steel")
		for i: int in range(-2,3):
			k.box(p+Vector3(0,2.578,d*(.593+i*.224)),Vector3(5.803,.043,.087),trim,"steel")
		k.box(p+Vector3(3.031,1.281,d*.564),Vector3(.074,2.267,1.114),trim,"steel")
		for j: int in 5:
			k.box(p+Vector3(3.086,.429+j*.432,d*.567),Vector3(.077,.311,1.024),color,"steel")
		for s: float in [-1.,1.]:
			var z := d*.576+.28*s
			k.tube(p+Vector3(3.14,.093,z),p+Vector3(3.14,2.485,z),.032,STEEL,"steel",8)
			k.box(p+Vector3(3.171,.884,z+d*.089),Vector3(.046,.046,.204),STEEL,"steel")
			k.box(p+Vector3(2.997*s,1.308,d*1.157),Vector3(.145,2.619,.153),trim,"steel")
	if not label.is_empty():
		k.box(p+Vector3(-1.47,1.596,1.258),Vector3(2.389,.561,.043),trim)
		k.sign(label,p+Vector3(-1.47,1.596,1.284),.294,WHITE)
