extends RefCounted
## Two storeys of modular site offices behind the open gallery. The stair
## runs down the east wall so that the gallery does not hide the ground floor.

const BLUE := "215683"
const TRIM := "337eba"
const FRAME := "c1cdd0"
const WHITE := "e6e5de"
const DARK := "364651"
const RAIL := "8fabb5"
const X := -10.4
const EAST := -4.5
const FRONT := -1.35
const LANDING := 3.16
var k: Variant


func build(kit: Variant) -> void:
	k = kit
	k.box(Vector3(X,.09,-4.2),Vector3(12.13,.18,6.1),"868786","concrete")
	for level: int in 2:
		var y := .22 + 2.94 * level
		k.box(Vector3(X,y+1.43,-4.23),Vector3(11.8,2.86,5.76),WHITE)
		for bay: int in 4:
			var x := X + (bay - 1.5) * 2.95
			_bay(x,y,bay % 2 == 0,level == 1)
			for i: int in 4:
				k.box(Vector3(x-.885+.59*i,y+1.47,FRONT+.004),Vector3(.015,2.82,.012),"b5b9b9")
		for i: int in 11:
			k.box(Vector3(EAST+.006,y+1.43,-6.63+i*.48),Vector3(.018,2.81,.019),"bcc6c8")
		_condenser(y+2.10,-6.566)
		_condenser(y+1.47 if level==0 else y+1.83,-2.142)
		# Facade units drain to the back corner.
		k.box(Vector3(X,y-.05,-.675),Vector3(12,.11,1.48),"abafb0","concrete")
		k.box(Vector3(X,y-.11,.065),Vector3(12.06,.23,.15),BLUE)
		k.box(Vector3(X,y-.036,.145),Vector3(12,.054,.026),TRIM)
		k.box(Vector3(X,y-.05,-4.23),Vector3(11.95,.17,5.94),BLUE)
	for i: int in 5:
		var x := X + (i - 2) * 2.95
		k.box(Vector3(x,3.17,FRONT+.03),Vector3(.11,5.98,.115),BLUE)
		k.box(Vector3(x,3.02,.03),Vector3(.106,6.04,.106),TRIM)
		for y: float in [.24,LANDING]:
			k.beam(Vector3(x,y+2.29,.03),Vector3(x,y+2.84,-.52),.075,.075,BLUE)
		if i > 0:
			_rail(Vector3(x-2.95,LANDING,0),Vector3(x,LANDING,0),3)
	for z: float in [-7.11,-4.23,-1.35]:
		k.box(Vector3(EAST,3.11,z),Vector3(.125,6.05,.133),BLUE)
	for y: float in [.28,LANDING+.05]:
		for s: float in [-1.,1.]:
			k.beam(Vector3(EAST+.06,y,-4.23-1.37*s),Vector3(EAST+.06,y+2.74,-4.23+1.37*s),.072,.067,BLUE)
		k.box(Vector3(-16.30,y+1.35,-7.11),Vector3(.14,2.95,.13),BLUE)
	_rail(Vector3(-16.31,LANDING,FRONT),Vector3(-16.31,LANDING,.0),2)
	_stairs()
	_roof()
	for x: float in [-16.43,-4.35]:
		k.tube(Vector3(x,.33,.21),Vector3(x,6.08,.21),.059,FRAME)
		k.tube(Vector3(x,.34,.21),Vector3(x,.17,.4),.06,FRAME)
		for y: float in [.85,2.62,3.73,5.63]:
			k.box(Vector3(x,y,.14),Vector3(.17,.055,.27),DARK)
	k.box(Vector3(X,6.36,.535),Vector3(7.3,.9,.085),BLUE)
	k.box(Vector3(X,5.957,.585),Vector3(7.3,.088,.035),"f0b03c")
	for x: float in [-13.45,-7.35]:
		k.beam(Vector3(x,6.65,.5),Vector3(x,6.20,-.64),.045,.06,DARK)
	k.sign("顺拆工程   项目调度室",Vector3(X,6.405,.59),.50)


func _bay(x: float, y: float, door: bool, upper: bool) -> void:
	var w := 1.28 if door else 2.29
	var cx := x + (.558 if door else 0.0)
	k.box(Vector3(cx,y+1.53,-1.30),Vector3(w+.095,1.39,.10),DARK)
	for j: int in 2:
		var px := cx + (j-.5)*w*.5
		var pane := "2c4657" if upper == (j == 1) else "38566a"
		k.box(Vector3(px,y+1.53,-1.23),Vector3(w*.5,1.31,.046),pane,"glass")
	for i: int in 3:
		k.box(Vector3(cx+(i-1)*w*.5,y+1.53,-1.195),Vector3(.055,1.38,.068),FRAME,"steel")
	for yy: float in [.86,1.83,2.2]:
		k.box(Vector3(cx,y+yy,-1.193),Vector3(w+.066,.048,.067),FRAME,"steel")
	if upper and not door:
		var pane := Vector3(cx+w*.25,y+2.015,-1.108)
		var angle := Vector3(-.485,0,0)
		k.box(pane,Vector3(w*.5,.366,.033),DARK,"steel",angle)
		k.box(pane+Vector3(0,.011,.022),Vector3(w*.5-.054,.303,.023),"415968","glass",angle)
		for s: float in [-1.,1.]:
			var catch := pane+Vector3((w*.25-.042)*s,-.124,.051)
			k.beam(catch,catch+Vector3(0,-.055,-.137),.017,.017,RAIL)
	k.box(Vector3(cx,y+.818,-1.19),Vector3(w+.17,.048,.22),WHITE)
	if not door:
		return
	var dx := x-.758
	k.box(Vector3(dx,y+1.108,-1.268),Vector3(1.014,2.218,.15),BLUE)
	k.box(Vector3(dx,y+1.072,-1.19),Vector3(.877,2.13,.055),"97b5c5")
	k.box(Vector3(dx,y+1.546,-1.147),Vector3(.601,.797,.048),"324d5b","glass")
	k.box(Vector3(dx+.282,y+.96,-1.102),Vector3(.157,.045,.063),DARK,"steel")
	k.box(Vector3(dx,y+2.47,-1.18),Vector3(.62,.073,.198),"f3f6ee","light")
	if not upper:
		k.box(Vector3(dx,.094,.28),Vector3(1.64,.175,.575),"c2bfad","concrete")
		k.box(Vector3(dx,.185,.445),Vector3(1.64,.013,.072),"eab331")


func _rail(a: Vector3,b: Vector3,segments: int) -> void:
	for y: float in [.43,.97]:
		k.beam(a+Vector3.UP*y,b+Vector3.UP*y,.043,.045,RAIL)
	for i: int in segments+1:
		var post := a.lerp(b,float(i)/segments)
		k.box(post+Vector3.UP*.475,Vector3(.052,.994,.052),RAIL,"steel")


func _stairs() -> void:
	k.box(Vector3(-3.76,3.08,-.651),Vector3(1.416,.16,1.45),RAIL,"steel")
	_rail(Vector3(-4.5,LANDING,0),Vector3(-3.09,LANDING,0),1)
	_rail(Vector3(-3.09,LANDING,0),Vector3(-3.09,LANDING,-1.35),1)
	for x: float in [-4.337,-3.095]:
		for z: float in [-1.29,-.02]:
			k.box(Vector3(x,.069,z),Vector3(.304,.138,.304),"838581","concrete")
			k.box(Vector3(x,1.569,z),Vector3(.125,2.91,.125),RAIL,"steel")
		var a := Vector3(x,0,-6.18)
		var b := Vector3(x,LANDING,-1.35)
		k.beam(a,b,.15,.124,RAIL)
		_rail(a,b,5)
	for i: int in range(1,18):
		var z := -6.18 + i*4.83/18.0
		var y := i * LANDING/18.0
		k.box(Vector3(-3.714,y-.035,z),Vector3(1.18,.07,.27),"8496a0","steel")
		k.box(Vector3(-3.714,y,z-.118),Vector3(1.18,.023,.045),"dbc464")
	k.beam(Vector3(-3.1,.15,-1.29),Vector3(-3.1,3.01,-.02),.065,.065,RAIL)


func _condenser(y: float,z: float) -> void:
	var center := Vector3(EAST+.264,y,z)
	k.box(center,Vector3(.362,.614,1.034),"d9dbd6")
	for side: float in [-1.,1.]:
		var p := Vector3(EAST,y-.339,z+.374*side)
		k.box(p+Vector3.RIGHT*.244,Vector3(.493,.051,.053),DARK,"steel")
		k.beam(p+Vector3.DOWN*.331,p+Vector3.RIGHT*.391,.041,.04,RAIL)
	# Grille stands clear of the dark fan cavity.
	var hub := center + Vector3(.176,0,.135)
	k.tube(hub,hub+Vector3.RIGHT*.03,.253,DARK,"rubber",20)
	for i: int in range(-4,5):
		var h := sqrt(.25*.25-.053*.053*i*i)*2
		k.box(hub+Vector3(.043,.053*i,0),Vector3(.017,.017,h),FRAME)
	k.tube(hub,hub+Vector3.RIGHT*.054,.063,FRAME)
	k.box(center+Vector3(.187,.147,-.335),Vector3(.024,.076,.16),TRIM)
	k.tube(center+Vector3(0,-.094,-.51),center+Vector3(0,-.094,-.64),.034,WHITE)
	k.tube(center+Vector3(0,-.094,-.64),center+Vector3(-.29,-.265,-.64),.036,WHITE)


func _roof() -> void:
	var ridge := Vector3(X,6.779,-3.54)
	for side: float in [-1.,1.]:
		var eave := ridge+Vector3(0,-.734,3.99*side)
		var angle := atan(.734/3.99)*side
		k.box((ridge+eave)*.5,Vector3(12.81,.116,4.09),BLUE,"paint",Vector3(angle,0,0))
		k.box(eave,Vector3(12.85,.16,.137),TRIM)
		for i: int in 39:
			var offset := Vector3((i-19)*.334,.069,0)
			k.beam(ridge+offset,eave+offset,.046,.036,TRIM,"paint")
		for dx: float in [-5.94,5.94]:
			var a := ridge + Vector3.RIGHT*dx
			var b := eave + Vector3.RIGHT*dx
			var c := Vector3(a.x,b.y,a.z)
			k.quad(a,b,c.lerp(b,.01),c,WHITE)
			k.beam(a,b,.085,.095,TRIM)
	k.box(ridge+Vector3.UP*.074,Vector3(12.86,.106,.212),TRIM)
