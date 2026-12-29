extends SceneTree
## Compare every inner/outer ligament combination against the original
## material map. Include a torn diagonal, arbitrary sloped plates, loose
## pieces and all branches of the collision proxy derivative.
const Native = preload("res://office/native_frame.gd")
const Plate = preload("res://office/plate_field.gd")
const EDGES = [[0,1],[0,2],[1,3],[2,3]]
const START := 1+64*13
var failures := 0
var worst := 0.
var checks := 0

func check(ok: bool,what: String) -> void:
	checks += 1
	if ok: return
	if failures<4: push_error(what)
	failures += 1

func _initialize() -> void:
	var k = Native.create()
	if not k:
		quit(1)
		return
	var poses := PackedVector3Array()
	poses.resize(1089)
	poses[0] = Vector3(-4,0,0)
	var plates: Array[Plate] = []
	for i in 4:
		var p := Plate.new()
		var b := Basis(Vector3(1.,.3,-.6).normalized(),(1-i)*.093)
		p.pose = Transform3D(b,Vector3(i*.31,-.73*i,i*.15))
		plates.append(p)
		poses[1+i*4] = b.x
		poses[2+i*4] = b.y
		poses[3+i*4] = b.z
		poses[4+i*4] = p.pose.origin
	var probes := [Vector3(1.4,3.,-2.7),Vector3(-4.,3.4,6.),Vector3(-7.,3.,3.),Vector3(8.,3.,7.),Vector3(0.,3.,0.)]
	var axes := Basis(Vector3.RIGHT,.15)
	var packet := PackedVector3Array()
	for mask in 256:
		packet.resize(START+14*8)
		var n := 0
		for p in plates:
			p.edge = Vector2.ZERO
			p.rim = Vector2.ZERO
		for i in 8:
			if not mask&(1<<i): continue
			var a: int = EDGES[i%4][0]
			var b: int = EDGES[i%4][1]
			var axis := (a^b)-1
			for j: int in [a,b]:
				if i<4: plates[j].edge[axis] = 1.
				else: plates[j].rim[axis] = 1.
			var index := START+14*n
			packet[index] = Vector3(a,b,i)
			packet[index+3] = Vector3.RIGHT
			packet[index+4] = Vector3(1,1,0)
			packet[index+13] = Vector3(0,0,int(i>=4))
			n += 1
		for slot in 4:
			packet[1+slot*13] = Vector3.RIGHT
			packet[2+slot*13] = Vector3.UP
			packet[3+slot*13] = Vector3.BACK
		packet[0] = Vector3(1./90.,0,n)
		packet.resize(START+14*n)
		k.solve(packet)
		var fields: PackedVector3Array = k.solve(poses)
		var upload := PackedVector3Array()
		upload.resize(ceili(26*64*16/12.))
		upload[0] = Vector3(-16,0,0)
		for i in 4:
			var origin := plates[i].pose.origin
			var j := 1+25*i
			upload[j] = origin
			upload[j+1] = axes.x
			upload[j+2] = axes.y
			upload[j+3] = axes.z
			upload[j+4] = origin
			upload[j+23] = origin
			upload[j+24] = Vector3(6.,0.,0.)
		var image_data: PackedByteArray = k.solve(upload).to_byte_array()
		image_data.resize(26*64*16)
		var texture := Image.create_from_data(26,64,false,Image.FORMAT_RGBAF,image_data)
		var scalar := Image.create(26,64,false,Image.FORMAT_RGBAF)
		scalar.fill(Color(0,0,0,0))
		for i in 4:
			var p := plates[i]
			p.resolve(plates[i^1],plates[i^2],plates[i^3],Vector3(0,3.43,0),Vector3(13,0,10.5))
			# Independent connectivity oracle, ignoring the outer rims.
			var reach := 1<<i
			for step in 3:
				for edge in 4:
					if not mask&(1<<edge): continue
					var both := (1<<int(EDGES[edge][0]))|(1<<int(EDGES[edge][1]))
					if reach&both: reach |= both
			var sum := Vector3.ZERO
			var count := 0
			var hub := Vector3(0,3.43,0)
			for other in 4:
				if reach&(1<<other):
					sum += plates[other].pose*hub
					count += 1
			check((p.pose*p.project(hub)).distance_to(sum/count)<.0001,"Torn corner picked up disconnected material")
			p.publish(scalar,i)
			Plate._pack(scalar,10,i,Transform3D(axes,p.pose.origin))
			var anchor := p.pose.origin
			scalar.set_pixel(25,i,Color(anchor.x,anchor.y,anchor.z,6.))
			for col in 26:
				var error_color := scalar.get_pixel(col,i)-texture.get_pixel(col,i)
				check(maxf(maxf(absf(error_color.r),absf(error_color.g)),maxf(absf(error_color.b),absf(error_color.a)))<.0001,"plate texture mismatch")
			var row := 257+i*13
			check(absf(p.margin-fields[row].y)<.0001,"Bound differs on mask "+str(mask))
			var points := PackedVector3Array([Vector3(-5,i,0)])
			for v in probes:
				points.append_array(PackedVector3Array([v,axes.x,axes.y,axes.z]))
			var projected: PackedVector3Array = k.solve(points)
			for j in probes.size():
				var v := 1+4*j
				var ref := p.proxy(probes[j],axes,Vector3.ZERO)
				var error := maxf(ref.origin.distance_to(projected[v]),maxf(ref.basis.x.distance_to(projected[v+1]),
					maxf(ref.basis.y.distance_to(projected[v+2]),ref.basis.z.distance_to(projected[v+3]))))
				worst = maxf(worst,error)
				check(error<.0001,"Proxy mismatch mask "+str(mask))
	# Drive a single strip. Deformation must remain local and the two
	# patches must move in opposite directions. Retiring a cell drops its DOF.
	var pair := PackedVector3Array()
	pair.resize(START+14)
	pair[0] = Vector3(1./90.,0,1)
	for i in [1,14]:
		pair[i] = Vector3.RIGHT
		pair[i+1] = Vector3.UP
		pair[i+2] = Vector3.BACK
		pair[i+7] = Vector3(.1,0,0)
		pair[i+12] = Vector3(15,0,0)
	pair[17] = Vector3(0,-.12,0)
	pair[START] = Vector3(0,1,22)
	pair[START+3] = Vector3.LEFT
	pair[START+4] = Vector3(1,5,0)
	pair[START+13] = Vector3(1,2,1)
	var result: PackedVector3Array = k.solve(pair)
	check(result[8].x==1 and result[21].x==2 and result[8].y*result[21].y<0,"Lost differential stroke")
	pair[13].x = 13
	pair[0].z = 0
	pair.resize(START)
	result = k.solve(pair)
	check(result[8].x!=1,"Detached patch kept an old deformation")
	print("NATIVE_FIELD checks=",checks," failures=",failures," worst_error=",worst)
	quit(int(failures!=0))
