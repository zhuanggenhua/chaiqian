extends RefCounted
## An internal edge of the four-panel diaphragm. The remaining unbroken
## panels share the parent body. This mode represents relative rotation
## alone, so a rigid translation/turn never causes a new hinge.
const Law = preload("res://office/material_link.gd")
const Structure = preload("res://office/structure.gd")
var slab: Structure.Part
var shared: Structure.PanelPose
var members: Array[Structure.Part] = []
var hinge := Law.Hinge.new()
var axis: Vector3
var pin: Vector3
var length: float
var omega := 0.
var angle := 0.
var applied := 0.
var impulse := 0.
var displayed := 0.
var crack_step := 0
var torn := false
var strength: float
var lever := Vector3.ZERO

func _init(p: Structure.Part,u: Structure.Unit,along_x: bool,loaded_side := 0.) -> void:
	slab = p
	# Preserve this material pin for the life of the fold, including after
	# ownership changes. A force on an edge supplies its own lever sign.
	var component := Vector3.AXIS_X if along_x else Vector3.AXIS_Z
	var side := signf(loaded_side)
	if not side: side = signf(p.pos[component]-u.center[component])
	if not side and p.rim:
		var i := 0 if along_x else 2
		var difference := 0
		for bit in 16: difference += ((p.rim[i]>>bit)&1)-((p.rim[i+1]>>bit)&1)
		side = signf(difference)
	if not side: side = 1. if p.pos[component]>=0. else -1.
	lever[component] = side
	axis = lever.cross(Vector3.UP)
	length = p.size.x if along_x else p.size.z
	# Oblique hinge through the loaded strip. Keep original material coordinates.
	var grain := fposmod(p.code.g,1.)
	pin = p.pos-lever*length*(.405+.084*grain)
	axis = axis.rotated(Vector3.UP,(grain-.5)*.57)
	for part in u.parts:
		if part.cell==p.cell and part.role!=0: members.append(part)
	strength = clampf(p.fraction*(.72+.28*fposmod(p.code.g,1.)),.15,1.)

# The member's displacement along the moving support line gives a signed
# demand. Two samples on the same edge must not count as two external loads.
func strain(height: float) -> void:
	if absf(height)>absf(applied): applied = height

func advance(dt: float) -> bool:
	if torn: return false
	var section := minf(strength,slab.fraction)
	var moment := hinge.moment(axis*angle,185.*section,section).dot(axis)
	# Angular acceleration about a line support. Resolve the external
	# bearing displacement against the elastic AND permanent rotation.
	var target := clampf(applied/length,-.65,.65)
	var k := 340. if absf(applied)>.001 else 0.
	omega += impulse
	omega += dt*(moment+k*(target-angle)-(k+185.*section)*omega*dt)/(1.+dt*dt*k)
	impulse = 0.
	applied = 0.
	angle += omega*dt
	torn = hinge.broken or absf(angle)>.32*section+.068
	if absf(angle-displayed)<.0006 and not torn: return false
	displayed = angle
	var r := Basis(axis,angle)
	var frame := Transform3D(r,pin-r*pin)
	return publish(frame)

func receive(packet: PackedVector3Array,j: int) -> bool:
	var x := packet[j]
	angle = x.x
	omega = x.y
	torn = x.z>0.
	impulse = 0.
	applied = 0.
	var state := packet[j+2]
	hinge.rest = axis*state.x
	hinge.travel = state.y
	hinge.spent = state.z
	hinge.broken = packet[j+1].y>0.
	if packet[j+1].x==0.: return false
	displayed = angle
	return publish(Transform3D(Basis(packet[j+3],packet[j+4],packet[j+5]),packet[j+6]))

func publish(frame: Transform3D) -> bool:
	# Walls, windows and the slab share one frame until _freeze()
	# assigns an independent frame to the separated material.
	if not shared:
		shared = Structure.PanelPose.new()
		for p in members:
			if p.branch: continue
			p.panel_pose = shared
			p.fitted = true
	shared.frame = frame
	return true

func speed_at(rest: Vector3) -> Vector3:
	return (axis*omega).cross(slab.frame*rest-pin)
