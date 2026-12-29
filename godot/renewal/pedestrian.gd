extends Node3D
## A jointed, clothed pedestrian. The shoe contact phase drives the stride.
const Kit = preload("res://renewal/kit.gd")
const SHIRTS := ["d9412e","e9e4d9","285f97","da9629","b1c2bf","ad7377"]
const PANTS := ["32415a","504c48","232c35","47566a","252b3c","483c38"]
const STRAP := "29272c"
const SKIN := "c78d68"
const HAIR := "251d1b"
var gait := 0.
var direction := 1.
var claimed := false
var alarm := false
var pace := 1.3
var torso: Node3D
var arm: Array[Node3D] = []
var elbow: Array[Node3D] = []
var leg: Array[Node3D] = []
var knee: Array[Node3D] = []
var foot: Array[Node3D] = []
var _mesh: Kit
var _segments := 0

# Profile entries contain height, half-width, half-depth, front offset.
func _form(rows: Array,hex: String) -> void:
	var last := PackedVector3Array()
	for row in rows:
		var now := PackedVector3Array()
		for i in 13:
			var a := TAU*i/12.
			now.append(Vector3(cos(a)*row[1],row[0],sin(a)*row[2]+row[3]))
			if last and i: _mesh.quad(last[i-1],last[i],now[i],now[i-1],hex)
		last = now

func _new() -> int:
	_segments += 1
	_mesh.phase(_segments)
	return _segments

func _joint(index: int,parent: Node3D,at: Vector3) -> Node3D:
	var joint: Node3D = _mesh.groups[index]
	_mesh.root.remove_child(joint)
	parent.add_child(joint)
	joint.position = at
	return joint

func dress(i: int,resident := false) -> void:
	_mesh = Kit.new()
	gait = i*1.756
	var shirt: String = SHIRTS[i%6]
	var pants: String = PANTS[i%6]
	var upper := _new()
	_form([[-.04,0,0,0],[0,.167,.121,-.01],[.14,.155,.117,0],[.34,.19,.141,.01],[.49,.218,.12,.005],[.536,.152,.09,0],[.56,.084,.068,0]],shirt)
	_form([[.50,.073,.06,0],[.615,.063,.075,.025],[.643,.06,.07,.04]],SKIN)
	_form([[.573,.03,.04,.054],[.595,.068,.082,.045],[.68,.095,.105,.032],[.747,.092,.118,.015],[.810,.066,.084,.01],[.825,0,0,0]],SKIN)
	_form([[.64,.071,.072,-.036],[.718,.101,.103,-.021],[.776,.10,.125,.004],[.827,.073,.084,.006],[.851,.018,.025,.012],[.854,0,0,0]],HAIR)
	_mesh.ball(Vector3(0,.67,.134),Vector3(.016,.026,.019),SKIN)
	if resident:
		_mesh.ball(Vector3(0,.627,.118),Vector3(.026,.005,.008),"724134")
		for s: float in [-1.,1.]:
			_mesh.beam(Vector3(.023*s,.718,.128),Vector3(.061*s,.728,.112),.007,.008,HAIR,"paint")
		if i%3==1:
			for s: float in [-1.,1.]:
				var lens := Vector3(.043*s,.702,.134)
				for n: int in 12:
					var a := n*TAU/12
					var b := (n+1)*TAU/12
					_mesh.tube(lens+Vector3(cos(a)*.033,sin(a)*.024,0),lens+Vector3(cos(b)*.033,sin(b)*.024,0),.003,STRAP,"paint",5)
				_mesh.beam(lens+Vector3(.033*s,0,0),Vector3(.095*s,.705,.013),.006,.005,STRAP)
			_mesh.beam(Vector3(-.012,.706,.134),Vector3(.012,.706,.134),.006,.005,STRAP)
	for side in [-1.,1.]:
		_mesh.ball(Vector3(.093*side,.68,.011),Vector3(.017,.032,.018),SKIN)
		_mesh.ball(Vector3(.041*side,.703,.128),Vector3(.012,.005,.006),HAIR)
		_mesh.beam(Vector3(0,.558,.08),Vector3(.09*side,.51,.104),.037,.012,shirt,"paint")
	if i%3==0:
		for s in [-1.,1.]:
			_mesh.beam(Vector3(.12*s,.52,-.104),Vector3(.14*s,.5,.11),.032,.025,STRAP,"paint")
			_mesh.beam(Vector3(.14*s,.5,.11),Vector3(.166*s,.18,.05),.024,.018,STRAP,"paint")
		_mesh.ball(Vector3(0,.28,-.172),Vector3(.16,.226,.096),"373940")
		_mesh.ball(Vector3(0,.21,-.252),Vector3(.127,.12,.052),"50515b")
	elif i%3==1:
		_mesh.ball(Vector3(0,.792,.015),Vector3(.114,.082,.131),"ede6da")
		_mesh.ball(Vector3(0,.756,.151),Vector3(.10,.01,.074),"d8d4cb")
	else:
		_mesh.ball(Vector3(0,.645,-.1),Vector3(.071,.155,.055),HAIR)
		_mesh.beam(Vector3(-.149,.502,.115),Vector3(.16,.05,.113),.02,.018,STRAP,"paint")
		_mesh.ball(Vector3(.184,.016,.01),Vector3(.066,.12,.13),"824526")
	var ids := []
	for s in [-1.,1.]:
		ids.append(_new())
		_form([[.07,.045,.076,0],[-.065,.091,.11,0],[-.27,.078,.084,0],[-.412,.066,.072,0],[-.45,.062,.063,0]],pants)
		ids.append(_new())
		_form([[.048,.061,.066,0],[-.115,.076,.079,-.014],[-.29,.059,.056,0],[-.373,.059,.059,0],[-.403,.044,.048,0]],pants)
		ids.append(_new())
		_form([[-.076,0,0,.05],[-.075,.063,.15,.064],[-.045,.067,.15,.064]],"d9d4bf")
		_form([[-.045,.067,.15,.064],[-.012,.063,.143,.06],[.04,.051,.077,-.016],[.062,0,0,0]],"f7f4e9" if i%2==0 else "2a2930")
		ids.append(_new())
		_form([[.064,0,0,0],[.027,.068,.075,0],[-.108,.072,.077,0],[-.202,.063,.069,0]],shirt)
		_form([[-.19,.051,.058,0],[-.29,.046,.05,0],[-.319,.036,.044,0]],SKIN)
		ids.append(_new())
		_form([[.037,.043,.05,0],[-.085,.047,.053,0],[-.235,.029,.034,0],[-.27,.032,.045,0],[-.345,.027,.036,0],[-.36,0,0,0]],SKIN)
	_mesh.finish()
	torso = _joint(upper,self,Vector3.ZERO)
	for s in [-1.,1.]:
		leg.append(_joint(ids.pop_front(),self,Vector3(.093*s,0,0)))
		knee.append(_joint(ids.pop_front(),leg.back(),Vector3(0,-.428,0)))
		foot.append(_joint(ids.pop_front(),knee.back(),Vector3(0,-.413,0)))
		arm.append(_joint(ids.pop_front(),torso,Vector3(.198*s,.465,0)))
		elbow.append(_joint(ids.pop_front(),arm.back(),Vector3(0,-.297,0)))
		arm.back().rotation.z = s*.09
	_mesh.root.free()
	_mesh = null
	scale = Vector3.ONE*(.955+.014*(i%6))


# Resolve both arms against the actual hem pins. The two link lengths are
# measured to the elbow and palm, not to the tips of the sleeve meshes.
func hold_banner(left: Vector3,right: Vector3,breath: float) -> void:
	var hip := .91
	torso.position.y = hip+.006*breath
	torso.rotation = Vector3.ZERO
	for j: int in 2:
		var side := j*2.-1.
		leg[j].position.y = hip
		leg[j].rotation = Vector3(0,0,.128*side)
		knee[j].rotation = Vector3.ZERO
		foot[j].rotation = Vector3(0,.102*side,-.128*side)
		var target := (left if j==0 else right)-torso.position-arm[j].position
		var reach := clampf(target.length(),.045,.608)
		var axis := target.normalized()
		var bend := Vector3(side*.53,-1.,-.03).slide(axis).normalized()
		var along := (.297*.297-.314*.314+reach*reach)/(2.*reach)
		var joint := axis*along+bend*sqrt(maxf(.0,.297*.297-along*along))
		arm[j].quaternion = Quaternion(Vector3.DOWN,joint.normalized())
		var forearm := arm[j].basis.inverse()*(target-joint)
		elbow[j].quaternion = Quaternion(Vector3.DOWN,forearm.normalized())


func leave_banner() -> void:
	for j: int in 2:
		arm[j].rotation = Vector3(0,0,(j*2.-1.)*.09)
		elbow[j].rotation = Vector3.ZERO
		leg[j].rotation = Vector3.ZERO
		foot[j].rotation = Vector3.ZERO

func step(dt: float) -> void:
	var speed := 3.7 if alarm else pace
	var stride := 2.12 if alarm else 1.38
	gait = fposmod(gait+dt*speed*TAU/stride,TAU)
	position.x += speed*dt*direction
	rotation.y = direction*PI*.5
	var hip := .881+.018*cos(2.*gait)
	torso.position.y = hip
	torso.rotation = Vector3(.25 if alarm else .034,.105*sin(gait),.026*cos(gait))
	for j in 2:
		var a := gait+PI*j
		var phase := fposmod(a/TAU,1.)
		var swing := maxf(0.,-sin(a))
		var lead := (.25-phase)*stride if phase<.5 else (.5*smoothstep(.5,1.,phase)-.25)*stride
		var drop := hip-.077-swing*(.245 if alarm else .125)
		var reach := clampf(Vector2(lead,drop).length(),.21,.84)
		var flex := acos(clampf(reach/.841,-1.,1.))
		leg[j].position.y = hip
		leg[j].rotation.x = -atan2(lead,drop)-flex
		knee[j].rotation.x = 2.*flex
		foot[j].rotation.x = -leg[j].rotation.x-knee[j].rotation.x+.34*swing
		arm[j].rotation.x = (.63 if alarm else .33)*cos(a)+.145
		elbow[j].rotation.x = -1.14 if alarm else -.34-.12*sin(a)
