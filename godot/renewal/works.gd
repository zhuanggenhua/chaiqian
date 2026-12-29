extends RefCounted
## Non-interactive street dressing stays outside the existing picking/cannon lane.
const Kit = preload("res://renewal/kit.gd")
const Excavator = preload("res://renewal/excavator.gd")
const JOBS := ["南街站  |  轨道交通建设", "沿街商户通道    保持畅通", "公交场站建设工程", "榕安里消防通道改造", "东环高架配套工程","榕安里社区配餐中心","东港冷链  ·  厂区改造","西巷社区微更新"]
const ORANGE := "da4a27"
const IVORY := "e8e0c9"
const POST := "585d5a"
var k
var street := false
var front := 1.

func build(kit,stage: int) -> void:
	k = kit
	street = stage>=3
	front = 1. if street else -1.
	if not street:
		_apron(stage)
		_plant(stage)
	else:
		for side: float in [-1.,1.]:
			k.box(Vector3(10.6*side,.017,7.25),Vector3(5.88,.087,1.36),"9a9184","tile")
			for i in 4: _barrier(Vector3((8.06+i*1.48)*side,0,7.97),i)
			for i in 7:
				k.box(Vector3((7.9+i*.86)*side,.031,9.18),Vector3(.44,.02,1.92),"dfdbc3")
		_board(stage,Vector3(-11.2,0,10.9))
		if stage!=7:
			_bin(Vector3(11.47,0,13.5))
			_fogger(Vector3(-11.4,0,15.5))
		if stage==4 or stage==6:
			_pack(Vector3(11.46,0,17.5))
			for i in 6: _barrier(Vector3(-10.6+i*1.5,0,19.5),i)
		if stage==3 or stage==5:
			for x: float in [-12.2,12.4]:
				k.tree(Vector3(x,.0,18.5),5.9)
				_planter(Vector3(x,0,18.5))
	k = null

func _board(stage: int,at: Vector3) -> void:
	for x: float in [-1.75,1.75]:
		k.box(at+Vector3(x,.17,0),Vector3(.46,.34,1.12),"908e84","concrete")
		k.tube(at+Vector3(x,0,0),at+Vector3(x,3.24,0),.061,"797973")
		k.beam(at+Vector3(x,.3,-.48),at+Vector3(x,2.28,0),.044,.052,POST)
	k.box(at+Vector3(0,2.36,0),Vector3(4.84,1.63,.12),IVORY,"steel")
	k.box(at+Vector3(0,2.72,.078*front),Vector3(4.77,.84,.05),"116191" if stage%2==0 else "247263")
	k.sign(JOBS[stage],at+Vector3(0,2.74,.118*front),.299,"ffffff",0. if street else PI)
	k.sign("施工区域   行人请绕行",at+Vector3(0,1.935,.084*front),.273,"ab361d",0. if street else PI)
	for side: float in [-1.,1.]:
		var foot := at+Vector3(2.09*side,.0,.47)
		k.box(foot+Vector3(0,.044,0),Vector3(.51,.087,.51),POST,"rubber")
		k.tube(foot,foot+Vector3.UP*.76,.107,ORANGE)
		k.tube(foot+Vector3.UP*.45,foot+Vector3.UP*.61,.113,IVORY)

func _apron(stage: int) -> void:
	var z := -14.35 if stage==1 else -20.10
	k.box(Vector3(0,.017,z-.24),Vector3(44,.085,1.85),"9e9c93","tile")
	for i in 22:
		k.box(Vector3(-21+i*2.,.075,z-1.17),Vector3(1.985,.15,.19),"ccc9b7","concrete")
	for i in 29:
		if i in [12,13,14,15,16]: continue
		_barrier(Vector3(-21+i*1.5,.01,z+.76),i)
	_board(stage,Vector3(17.1 if stage!=1 else -17.6,0,-22.8))
	for i in 4:
		for side: float in [-1.,1.]:
			var at := Vector3(side*(20.+i),0,-26.)
			k.box(at,Vector3(.52,.032,3.45),IVORY)
	if stage==1:
		for j in 3:
			var x := -8.4+j*8.4
			for i in 5:
				k.box(Vector3(x-3.28+i*1.64,3.06,-13.94),Vector3(1.64,.15,3.65),"267c72" if j!=1 else "ae4a32")
				k.box(Vector3(x-3.28+i*1.64,2.9,-15.72),Vector3(1.64,.37,.08),IVORY)
			k.sign(["便民市场","商户临时通道","请从此侧通行"][j],Vector3(x,2.90,-15.8),.261,"234944",PI)
			for sign_x in [-3.84,3.84]:
				var p := Vector3(x+sign_x,0,-15.54)
				k.tube(p,p+Vector3.UP*3.04,.045,"7e8989")
				k.beam(p+Vector3.UP*1.9,p+Vector3(0,3.03,1.0),.045,.045,"a5b1ae")
	else:
		for i in 6:
			var at := Vector3(-20.9+i*.41,.22,-10.)
			k.tube(at-Vector3.BACK*2.3,at+Vector3.BACK*2.3,.184,"926646")
			k.tube(at+Vector3.BACK*2.302,at+Vector3.BACK*2.31,.153,"352925")
	for x in [-29.,29.]:
		for zt in [-20.,-11.,-2.,7.,16.]:
			k.tree(Vector3(signf(x)*24.14,0,zt),7.6+sin(zt))
	for i in 3: _pack(Vector3(-18.9,.0,5.9+i*3.3))
	_bin(Vector3(17.14,0,-1.8))
	if stage==0: _bin(Vector3(17.14,0,1.51))
	_fogger(Vector3(17.7,0,-8.3))
	if stage==2:
		for i in 4:
			_pack(Vector3(18.2,0,4.6+i*2.88))

func _plant(stage: int) -> void:
	var digger := Kit.new()
	var machine = Excavator.new()
	machine.build(digger)
	var vehicle := digger.finish()
	vehicle.rotation.y = PI if stage!=1 else 0.
	vehicle.position = [Vector3(-17,0,-16.32),Vector3(16.9,0,-18.53),Vector3(-16.7,0,-16.55)][stage]
	k.prop(vehicle)

func _planter(at: Vector3) -> void:
	k.box(at+Vector3.UP*.23,Vector3(1.64,.46,1.64),"b3b1a7","concrete")
	k.box(at+Vector3.UP*.48,Vector3(1.52,.065,1.52),"54483b","concrete")
	for j in 7:
		var a := TAU*j/7.
		k.ball(at+Vector3(cos(a)*.48,.59,sin(a)*.48),Vector3(.29,.28,.32),"5a7633","foliage")

func _barrier(at: Vector3,i: int) -> void:
	var c := ORANGE if i%2==0 else IVORY
	k.box(at+Vector3.UP*.157,Vector3(1.435,.31,.46),c)
	k.box(at+Vector3.UP*.427,Vector3(1.401,.48,.21),c)
	k.box(at+Vector3.UP*.667,Vector3(1.427,.18,.23),c)
	for s in [-1.,1.]:
		k.beam(at+Vector3(-.691,.29,.233*s),at+Vector3(.691,.29,.233*s),.023,.074,c)
		for j in 3:
			k.box(at+Vector3(-.45+j*.45,.65,.118*s),Vector3(.273,.105,.014),IVORY if i%2==0 else ORANGE,"paint",Vector3(0,0,.21))
	k.tube(at+Vector3(0,.747,0),at+Vector3(0,.79,0),.072,"454649","rubber",8)

func _pack(at: Vector3) -> void:
	for i in 6:
		k.box(at+Vector3(0,.052+i*.13,0),Vector3(3.5,.12,1.92),"b7aba1","concrete")
	for side in [-1.,1.]:
		k.box(at+Vector3(side,.43,0),Vector3(.061,.86,1.95),"524e41","steel")
	k.box(at+Vector3(0,.87,0),Vector3(3.69,.18,2.08),"456b50","foliage")
	for i in 14:
		var a := at+Vector3(-1.79+i*.27,.93,0)
		k.beam(a+Vector3.BACK,a-Vector3.BACK,.21,.07+sin(i*17.)*.05,"53836b","foliage")

func _bin(at: Vector3) -> void:
	k.box(at+Vector3.UP*.64,Vector3(4.61,1.11,2.23),"395a55","steel")
	for s in [-1.,1.]:
		k.box(at+Vector3(0,1.27,1.115*s),Vector3(4.8,.156,.128),"659086","steel")
		for j in 8:
			k.beam(at+Vector3(-2.22+j*.63,.15,1.12*s),at+Vector3(-2.22+j*.63,1.25,1.12*s),.112,.11,"47716d")
	for j in 47:
		var p := at+Vector3(sin(j*22.14)*1.87,1.19+.17*cos(j*1.23),cos(j*4.71)*.86)
		k.box(p,Vector3(.64,.23,.31),"a5927a" if j%3 else "8e604b","concrete",Vector3(.03*j,.638*j,.84*j))

func _fogger(at: Vector3) -> void:
	k.box(at+Vector3.UP*.55,Vector3(1.78,.57,1.24),"539aaa","steel")
	var center := at+Vector3.UP*1.91
	for s in [-1.,1.]:
		k.beam(at+Vector3(0,.5,.63*s),center+Vector3(0,0,.63*s),.16,.18,"466b82")
		for x in [-.54,.54]:
			var axle := at+Vector3(x,.31,s*.52)
			k.tube(axle,axle+Vector3.BACK*s*.2,.30,"2c2929","rubber")
			k.tube(axle,axle+Vector3.BACK*s*.22,.145,"adb3b9")
	var axis := Vector3(-.84,.52,0)
	k.tube(center-axis*.91,center+axis*.93,.566,"e5e5dd","paint",24)
	for s in [-1.,1.]:
		k.tube(center+axis*.85*s,center+axis*.96*s,.591,"446887","steel",24)
		k.tube(center+axis*.955*s,center+axis*.968*s,.515,"29353e","rubber",24)
		for j in 9:
			var a: Vector3 = center+axis*.97*s
			var u := Vector3(.52,-.84,0)*cos(j*PI/9.)+Vector3.BACK*sin(j*PI/9.)
			k.tube(a-u*.51,a+u*.51,.009,"adbbc2","steel",5)
