extends RefCounted
## One relative rotational degree of freedom per separated lip.
const S = preload("res://office/structure.gd")
const Steel = preload("res://office/reinforcement.gd")
const Web = preload("res://office/slab_web.gd")
var slab: S.Part
var anchor: S.Part
var wire: Steel.Bridge
var pin: Vector3
var axis: Vector3
var arm: Vector3
var inertia := 0.
var omega := 0.
var angle := 0.
var reaction := Vector3.ZERO
var last_velocity := Vector3.ZERO
var sampled := false
var peak := 0.
var loaded := false
var broken := false
var plastic := 0.
var moment := 0.

func _init(u: S.Unit,parent: S.Part,piece: S.Part,bars: Steel,line: Vector3,spin: Vector3) -> void:
	slab = piece
	anchor = parent
	var a := anchor.centroid
	var b := slab.centroid
	var normal := (b-a).slide(Vector3.UP).normalized()
	axis = normal.cross(Vector3.UP)
	if line.length_squared()>.01:
		var trace := line.slide(Vector3.UP).normalized()
		if absf(trace.dot(axis))>.42: axis = trace*signf(trace.dot(axis))
	if axis.is_zero_approx(): axis = Vector3.RIGHT
	var lip := Web.near(anchor.spans,(a+b)*.5)
	var tip := Web.near(slab.spans,lip)
	lip = Web.near(anchor.spans,tip)
	pin = parent.pos+(lip+tip)*.5
	arm = parent.pos+b-pin
	if axis.dot(arm.cross(Vector3.UP))<0.: axis = -axis
	# Integrate the actual disconnected shape about the hinge line.
	var integral := 0.
	for box in piece.spans:
		var offset := piece.pos+box.get_center()-pin
		var size := box.size
		var parallel := size*axis
		integral += box.get_volume()*(offset.cross(axis).length_squared()+
				(size.length_squared()-parallel.length_squared())/12.)
	inertia = maxf(.02,piece.mass*integral/piece.bounds.get_volume())
	omega = spin.dot(axis)
	var ta := parent.pos+Web.near(anchor.spans,lip-normal*.29+Vector3.UP*.12)
	var tb := parent.pos+Web.near(piece.spans,tip+normal*.75+Vector3.UP*.12)
	bars.attach(u,u,parent,piece,ta,tb,axis,.74+.21*fposmod(parent.code.g,1.))
	wire = bars.links.back()
	wire.strength = .55+.36*sqrt(piece.fraction)
	wire.gauge = ta.distance_to(tb)+.012

func traction(f: Vector3,world: Basis) -> void:
	var local := world.transposed()*f
	var r := slab.frame*wire.rb-anchor.frame*pin
	moment += r.cross(local).dot(anchor.frame.basis*axis)
	loaded = true

func step(dt: float,pose: Transform3D,speed: Vector3,gravity: float) -> void:
	if not anchor.alive or not slab.alive or wire.failed:
		broken = true
		return
	var relative_g := Vector3.DOWN*gravity
	if sampled: relative_g -= (speed-last_velocity)/dt
	last_velocity = speed
	sampled = true
	# Free fall cancels weight. Contact and angular acceleration load
	# the unsupported side of the cut in the local material frame.
	var base := anchor.frame
	var rotated := Basis(axis,angle)*arm
	var f := (pose.basis*base.basis).transposed()*relative_g*(slab.mass*slab.fraction)
	var drive := rotated.cross(f).dot(axis)
	var elastic := clampf(angle-plastic,-.065,.065)
	plastic = angle-elastic
	var resistance := -inertia*16.*wire.strength*elastic
	omega += (drive+moment+resistance)/inertia*dt
	angle += omega*dt
	peak = maxf(peak,absf(angle))
	reaction = -(pose.basis*base.basis*axis)*(moment+resistance)
	moment = 0.
	if absf(plastic)>1.12+.49*wire.strength or absf(omega)>12.:
		broken = true
		return
	var r := Basis(axis,angle)
	var local := base*Transform3D(r,pin-r*pin)
	if anchor.plate and anchor.plate.active:
		var root := base*pin
		local.origin += anchor.plate.project(root)-root
	slab.frame = local
	if slab.patch: slab.patch.transform = slab.patch_transform()

func speed_at(rest: Vector3) -> Vector3:
	return (anchor.frame.basis*axis*omega).cross(slab.frame*rest-anchor.frame*pin)
