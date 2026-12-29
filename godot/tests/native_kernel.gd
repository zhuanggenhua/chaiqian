extends SceneTree
const Frame = preload("res://office/native_frame.gd")
const START := 1+64*13
var failures := 0

func check(ok: bool,label: String) -> void:
	if ok: return
	failures += 1
	push_error(label)

func pair() -> PackedVector3Array:
	var packet := PackedVector3Array()
	packet.resize(START+14)
	packet[0] = Vector3(1./90.,1,0)
	for i in [1,53]:
		packet[i] = Vector3.RIGHT
		packet[i+1] = Vector3.UP
		packet[i+2] = Vector3.BACK
		packet[i+4] = Vector3(0,-1.8 if i==1 else 1.8,0)
		packet[i+7] = Vector3(.01,0,0)
		packet[i+8] = Vector3.RIGHT*.00045
		packet[i+9] = Vector3.UP*.00045
		packet[i+10] = Vector3.BACK*.00045
	packet[START] = Vector3(0,4,0)
	packet[START+2] = Vector3(1,1,0)
	for i in 4:
		packet[START+3+i] = Vector3(2.8 if i&1 else -2.8,1,2.8 if i&2 else -2.8)
	return packet

func _initialize() -> void:
	var k = Frame.create()
	if not k:
		quit(1)
		return
	var p := PackedVector3Array()
	p.resize(17)
	p[0] = Vector3(-1,3,0)
	p[1] = Vector3(.6,.2,0)
	p[2] = Vector3(-1,0,0)
	var result: PackedVector3Array = k.solve(p)
	check(result[0].z==1 and p[0].z==0,"Cut or copy-on-write failed")
	p = pair()
	for i in [1,53]:
		p[i+6] = Vector3(.1,.2,.3)
		p[i+5] = Vector3(2,-7,3)+p[i+6].cross(p[i+4])
	result = k.solve(p)
	check(result[12].length()<.01 and result[13].length()<.01,"Rigid motion produced work")
	p = pair()
	p[56] = Vector3(.05,-.24,0)
	p[57] += p[56]
	p[START+3].y = 0.
	result = k.solve(p)
	var moment := result[13]+result[65]+p[5].cross(result[12])+p[57].cross(result[64])
	check((result[12]+result[64]).length()<.01 and moment.length()<.1,"Unbalanced wrench")
	var permanent := result[START+5].y
	var work := result[START+1].x
	check(permanent>0. and work>0. and result[START+7].z>0.,"Missing local crush")
	result = k.solve(pair())
	check(result[START+5].y==permanent and result[START+1].x>=work,"Damage healed after unloading")
	p = pair()
	p[56] = Vector3(0,1,0)
	result = k.solve(p)
	check(result[START+2].z==1 and result[12].is_zero_approx(),"Failed section pushed across gap")
	result = Frame.create().solve(pair())
	check(result[START+1].x==0.,"Independent towers shared state")
	p = PackedVector3Array([Vector3(-2,0,0),Vector3.ZERO,Vector3.RIGHT*1.6,Vector3(1,.8,0)])
	result = k.solve(p)
	check(result[2].x>0 and result[2].z>0,"No steel work")
	p[3].z = result[2].y
	p[2] = Vector3.RIGHT
	result = k.solve(p)
	check(result[2].x==0 and result[2].z==0,"Slack steel pushed")
	p[2] *= 4
	result = k.solve(p)
	check(result[2].x==0 and result[3].x==1,"Steel did not release")
	p = PackedVector3Array([Vector3(-3,0,0),Vector3(17,.8,0),Vector3(-.4,9,.5),Vector3(.1,6,0)])
	result = k.solve(p)
	check(result[1].x>9 and result[1].y<.4,"Off-centre impact ignored")
	print("NATIVE_KERNEL failures=",failures," residual_moment=",moment.length()," permanent=",permanent)
	quit(int(failures>0))
