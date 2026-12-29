extends RefCounted
## One material interface between two independent Jolt floor diaphragms.
## The rest positions are coincident material points in building space.
## All coefficients are game units. No elapsed-time fracture schedule.
const Law = preload("res://office/material_link.gd")
const Structure = preload("res://office/structure.gd")
var row := -1
var seats := PackedVector3Array([Vector3.ZERO,Vector3.ZERO,Vector3.ZERO,Vector3.ZERO])
var hinge := Law.Hinge.new()
var low := 0
var high := 0
var point := Vector3.ZERO
var area := 0.
var polar := 1.
var torsion := 0.
var axial_set := 0.
var slip_set := Vector3.ZERO
var slip_travel := 0.
var impact_loss := 0.
var bruises := Vector4.ZERO

# A corner strike spends only the local cover. Distance is in the
# material plane, so changing a deck's RID or tilt cannot move the scar.
func strike_at(energy: float,mass: float,contact: Vector3) -> float:
	if broken or energy<=0.: return maxf(0.,energy)
	var total := 0.
	var sum := 0.
	var weights := Vector4.ZERO
	for i in 4:
		var seat := seats[i]
		if seat.y<=0.: continue
		var d := contact-point-seat
		d.y = 0.
		total += seat.y
		weights[i] = seat.y/pow(1.+d.length_squared()/(3.6*3.6),2.)
		sum += weights[i]
	if sum<=0.: return energy
	var resistance := maxf(1.,mass)*(16.+18.*area)
	var used := 0.
	var damaged := 0.
	for i in 4:
		if weights[i]<=0.: continue
		var capacity := resistance*seats[i].y/total
		var work := minf(energy*weights[i]/sum,capacity*(1.-bruises[i]))
		used += work
		bruises[i] = minf(1.,bruises[i]+work/capacity)
		damaged += bruises[i]*seats[i].y
	impact_loss = damaged/total
	return maxf(0.,energy-used)

# Only measured closing work in the incident slab can bruise the two
# attachments next to it. Return any excess to the impacted deck. A
# broken or saturated interface cannot consume the same pulse again.
func strike(energy: float,mass: float) -> float:
	if broken or energy<=0.: return maxf(0.,energy)
	var resistance := maxf(1.,mass)*(16.+18.*area)
	var available := (1.-impact_loss)*resistance
	impact_loss = minf(1.,impact_loss+energy/resistance)
	return maxf(0.,energy-available)

var shortening := 0.
var shear := 0.
var bend := 0.
var work := 0.
var demand := 0.
var broken := false
var released := false
var speed := 0.
var at := Vector3.ZERO

func step(lower: Structure.Cluster,upper: Structure.Cluster,dt: float) -> void:
	if broken: return
	var a := lower.body as RigidBody3D
	var b := upper.body as RigidBody3D
	var pa := lower.pose*point
	var pb := upper.pose*point
	at = (pa+pb)*.5
	if area<.01:
		broken = true
		return
	var frame := lower.pose.basis
	var inv := frame.transposed()
	var ra := at-a.position
	var rb := at-b.position
	var gap := inv*(pb-pa)
	var wa := a.angular_velocity
	var wb := b.angular_velocity
	var rate := inv*(b.linear_velocity+wb.cross(rb)-a.linear_velocity-wa.cross(ra))
	var relative := inv*upper.pose.basis
	var turn := Vector3.UP.cross(relative.y)
	# Swing-twist about the floor normal. Removing pure bending avoids
	# false twist under a large diagonal tilt.
	torsion = atan2(relative.z.x-relative.x.z,relative.x.x+relative.z.z)
	var torsional := .24+.76*polar
	bend = atan2(turn.length(),relative.y.y)
	shortening = maxf(0.,-gap.y)
	var slide := Vector3(gap.x,0.,gap.z)
	shear = slide.length()
	speed = rate.length()
	var solid := clampf(area*(1.-.72*impact_loss),.04,1.)
	var limit := .066+.115*solid
	var advance := maxf(axial_set,shortening-limit)
	var excess := slide-slip_set
	var drift := excess-excess.limit_length(.085+.095*solid)
	var ax_loss := .20+.33*solid
	var sh_loss := .19+.30*solid
	var old := hinge.spent
	var axis := turn.normalized()*bend
	var ia := a.get_inverse_inertia_tensor()
	var ib := b.get_inverse_inertia_tensor()
	var inertia := 1./maxf(.0001,maxf(frame.x.dot(ia*frame.x+ib*frame.x),frame.z.dot(ia*frame.z+ib*frame.z)))
	var torque := hinge.moment(axis,inertia*1250.*solid,solid)
	# Compression and sliding yield independently. An opening under tension
	# can exhaust the connection without first crushing the section.
	var inverse_mass := 1./a.mass+1./b.mass
	# Each direction has its own relative point inverse mass, including
	# rotational compliance at the two off-centre bearings.
	var ay := ra.cross(frame.y)
	var by := rb.cross(frame.y)
	var compliance := inverse_mass+ay.dot(ia*ay)+by.dot(ib*by)
	var axial := 4400.*solid
	var k := axial/compliance
	work += k*limit*(advance-axial_set)+hinge.spent-old
	axial_set = advance
	slip_set += drift
	slip_travel += drift.length()
	var strain := Vector3(slide.x-slip_set.x,gap.y+axial_set,slide.z-slip_set.z)
	demand = maxf((gap.y+axial_set)/(.11+.21*solid),axial_set/ax_loss)
	demand = maxf(demand,slip_travel/sh_loss)
	demand = maxf(demand,hinge.travel/(.11+.26*solid))
	demand = maxf(demand,absf(torsion)/(.22+.31*solid*sqrt(torsional)))
	# Impact reduces the remaining strain budget. A contact sample
	# alone cannot split an undeformed, co-moving pair.
	demand *= 1.+1.5*impact_loss
	if hinge.broken or demand>=1.:
		broken = true
		return
	if a.sleeping and b.sleeping: return
	# Backward Euler prediction at the interface. Relative motion only:
	# a translating or rotating intact stack generates no artificial drag.
	# X and Z share the shear frequency but each has its own lever arm.
	var lateral := 1750.*solid
	var ax := ra.cross(frame.x)
	var bx := rb.cross(frame.x)
	var az := ra.cross(frame.z)
	var bz := rb.cross(frame.z)
	var kx := lateral/(inverse_mass+ax.dot(ia*ax)+bx.dot(ib*bx))
	var kz := lateral/(inverse_mass+az.dot(ia*az)+bz.dot(ib*bz))
	work += absf(drift.x*strain.x)*kx
	work += absf(drift.z*strain.z)*kz
	var denom := 1.+lateral*dt*dt
	var force := frame*Vector3(-kx*(strain.x+dt*rate.x)/denom,
		-k*(strain.y+dt*rate.y)/(1.+axial*dt*dt),
		-kz*(strain.z+dt*rate.z)/denom)
	var spin := inv*(wb-wa)
	torque.y = -torsion*inertia*650.*solid*torsional
	torque = frame*((torque-spin*inertia*solid*dt*1100.)/(1.+dt*dt*1100.*solid))
	# Apply at a shared world point, including equal and opposite couples.
	# Both the net force and net angular impulse are zero for the pair.
	a.apply_force(-force,ra)
	b.apply_force(force,rb)
	a.apply_torque(-torque)
	b.apply_torque(torque)
