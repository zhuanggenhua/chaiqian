extends RefCounted
## Incremental response about the gravity-loaded equilibrium. An anchored
## floor has six DOFs before handoff to Jolt. Vertical dead load itself is
## already in Tower.evaluate; integrate changes in the support line only.
const Structure = preload("res://office/structure.gd")
const Law = preload("res://office/material_link.gd")

class Support:
	static var compose_rotation := "--linear-turn" not in OS.get_cmdline_user_args()
	var unit: Structure.Unit
	var below: Support
	var pivot: Vector3
	var pose := Transform3D.IDENTITY
	var previous_pose := Transform3D.IDENTITY
	var offset := Vector3.ZERO
	var turn := Vector3.ZERO
	var velocity := Vector3.ZERO
	var spin := Vector3.ZERO
	var force := Vector3.ZERO
	var moment := Vector3.ZERO
	var section := 1.
	var eccentric := Vector3.ZERO
	var axial_load := 0.
	var contact_step := -100
	# Pending local damage travels with the structural DOF. Its Jolt
	# carrier may be adopted by a different Cluster during handoff.
	var impact_work := 0.
	var impact_at := Vector3.ZERO
	var impact_axis := Vector3.ZERO
	var _sample_step := -1
	var _dv := Vector3.ZERO
	var _dw := Vector3.ZERO
	var flexure := 0.
	var bearing := 0.
	var closure := 0.
	var demand := 0.
	var crush := 0.
	var tile: PhysicsBody3D
	var resident := false
	var mount_origin: Vector3
	var budget := 0.
	var proxy := Transform3D.IDENTITY
	var last_fit := Transform3D.IDENTITY

	func _init(u: Structure.Unit) -> void:
		unit = u
		pivot = Vector3(-5.6 if (u.quadrant&1)==0 else 5.6,(u.level+1)*Structure.H,
			-5.6 if (u.quadrant&2)==0 else 5.6)

	func speed_at(point: Vector3) -> Vector3:
		return velocity+spin.cross(point-(pivot+offset))

	# Jolt has already integrated the contact over the step. Apply its
	# impulse once in the same mass frame used by advance(), even during
	# hit stop or manual time scaling.
	func impulse_at(at: Vector3,j: Vector3) -> void:
		var dv := j/maxf(1.,unit.mass)
		# Small contacts transmit their impulse through the same frame;
		# one step that crosses the intact strip's elastic travel also
		# requires the two-way contact solver for subsequent impacts.
		var arm := at-pivot-offset
		var dw := arm.cross(dv)/18.
		var step := Engine.get_physics_frames()
		if step!=_sample_step:
			_sample_step = step
			_dv = Vector3.ZERO
			_dw = Vector3.ZERO
		_dv += dv
		_dw += dw
		var surface := _dv+_dw.cross(arm)
		if maxf(surface.length_squared(),_dv.length_squared())>pow(.036*Engine.physics_ticks_per_second,2.):
			contact_step = step
		velocity += dv
		spin += dw

	func load_at(at: Vector3,f: Vector3,t: Vector3) -> void:
		force += f
		moment += (at-pivot-offset).cross(f)+t

	# The lower member receives the opposite force and couple at the
	# shared point. The lowest bank closes its reaction into the ground.
	func transmit(dt: float) -> void:
		var base := pivot-Vector3.UP*Structure.H
		var end := pose*base
		var origin := below.pose*base if below else base
		var mid := .5*(end+origin)
		var relative := speed_at(mid)
		var angle := turn
		var rate := spin
		if below:
			relative -= below.speed_at(mid)
			angle -= below.turn
			rate -= below.spin
		var m := maxf(1.,unit.mass)
		var factor := m*maxf(.18,section)
		# Backward prediction of relative strain, including the P-delta
		# couple on a damaged bearing. Common motion produces no drag.
		# A high reaction during unloading cannot do new crushing work.
		closure = maxf(0.,-relative.y*dt)
		var e := end-origin+dt*relative
		e.y += crush
		var reaction := -factor*Vector3(1050.*e.x,2450.*e.y,1050.*e.z)
		var torque := -factor*14500.*(angle+dt*rate)+eccentric
		bearing = maxf(0.,reaction.y)
		flexure = (torque-eccentric).slide(Vector3.UP).length()
		load_at(mid,reaction,torque)
		if below: below.load_at(mid,-reaction,-torque)

	func advance(dt: float) -> void:
		previous_pose = pose
		var inverse := 1./maxf(1.,unit.mass)
		velocity += dt*inverse*force
		spin += (dt*inverse/18.)*moment
		offset += dt*velocity
		_rotate_world(dt*spin)
		force = Vector3.ZERO
		moment = Vector3.ZERO
		_publish_pose()

	# spin and contact couples are in world space. A finite increment
	# therefore multiplies the previous rotation on the left. Keep the
	# logarithm for the bearing solver and for the transfer diagnostics.
	func _rotate_world(step: Vector3) -> void:
		if not compose_rotation or turn==Vector3.ZERO or step==Vector3.ZERO:
			turn += step
			return
		var cross := step.cross(turn)
		if cross==Vector3.ZERO:
			turn += step
			return
		var a := turn.length()
		var b := step.length()
		if a+b<.005:
			# Second-order logarithm near zero avoids an ill-conditioned
			# axis normalisation on an almost unloaded seat.
			turn += step+.5*cross
			return
		var current := Quaternion(turn/a,a)
		var increment := Quaternion(step/b,b)
		var q := (increment*current).normalized()
		var v := Vector3(q.x,q.y,q.z)
		var sn := v.length()
		turn = v*((2.*atan2(sn,q.w)/sn) if sn>1.e-8 else 2.)

	func _publish_pose() -> void:
		var angle := turn.length()
		var basis := Basis(turn/angle,angle) if angle>.000001 else Basis.IDENTITY
		pose = Transform3D(basis,pivot+offset-basis*pivot)
		unit.motion = pose

	# Native and script paths consume the same ordered manifold. No shared
	# state changes unless a compatible kernel returns the full result.
	func ground_contact_native(kernel: Object,points: PackedVector3Array,height: float,friction: float,levels := PackedFloat32Array()) -> bool:
		if not kernel or points.is_empty() or (levels and levels.size()!=points.size()): return false
		var surface := Vector3(height,friction,int(not levels.is_empty()))
		var packet := PackedVector3Array([
			Vector3(-67,points.size(),int(compose_rotation)),pivot,offset,turn,velocity,spin,
			pose.basis.x,pose.basis.y,pose.basis.z,pose.origin,
			surface,Vector3(height-surface.x,friction-surface.y,0.)])
		packet.append_array(points)
		if levels:
			var packed := levels.to_byte_array()
			if packed.size()%12: packed.resize(packed.size()+12-packed.size()%12)
			packet.append_array(packed.to_vector3_array())
		var out: PackedVector3Array = kernel.solve(packet)
		if out.size()!=packet.size() or out[0].x!=67. or out[0].y!=points.size(): return false
		velocity = out[4]
		spin = out[5]
		if out[0].z>0.:
			offset = out[2]
			turn = out[3]
			pose = Transform3D(Basis(out[6],out[7],out[8]),out[9])
			unit.motion = pose
		return true

	# Separate position recovery from a projected contact manifold. Impulses
	# are divided by the support mass, so the normal and both friction
	# directions use the same inertia / mass = 18 m^2 as impulse_at().
	func ground_contact(points: PackedVector3Array, height: float, friction: float, levels := PackedFloat32Array()) -> void:
		var contacts := PackedVector3Array()
		var impulses := PackedVector3Array()
		impulses.resize(points.size())
		for local in points:
			contacts.append(pose*local-pivot-offset)
		for sweep in 6:
			for k in points.size():
				var i := k if sweep%2==0 else points.size()-1-k
				var r := contacts[i]
				var seat: float = height if levels.is_empty() else levels[i]
				if pivot.y+offset.y+r.y>seat+.001: continue
				var last := impulses[i]
				var relative := velocity+spin.cross(r)
				var normal := maxf(0.,last.y-relative.y/(1.+(r.x*r.x+r.z*r.z)/18.))
				var change := Vector3.UP*(normal-last.y)
				velocity += change
				spin += r.cross(change)/18.
				# Invert the 2x2 tangent effective mass before projecting
				# onto the disk. Sliding in X and Z shares one Coulomb limit.
				relative = velocity+spin.cross(r)
				var xx := 1.+(r.y*r.y+r.z*r.z)/18.
				var zz := 1.+(r.x*r.x+r.y*r.y)/18.
				var xz := -r.x*r.z/18.
				var inv := 1./(xx*zz-xz*xz)
				var slip := Vector2(zz*relative.x-xz*relative.z,xx*relative.z-xz*relative.x)*inv
				var tangent := (Vector2(last.x,last.z)-slip).limit_length(normal*friction)
				change = Vector3(tangent.x-last.x,0.,tangent.y-last.z)
				velocity += change
				spin += r.cross(change)/18.
				impulses[i] = Vector3(tangent.x,normal,tangent.y)
		# Split penetration impulses must never grant friction or kick
		# a body back into the air. Re-evaluate the corners after rotation.
		for sweep in 6:
			var depth := 0.
			for k in points.size():
				var i := k if sweep%2==0 else points.size()-1-k
				var point := pose*points[i]
				var gap := point.y-(height if levels.is_empty() else levels[i])
				if gap>=0.: continue
				var lever := (point-pivot-offset).cross(Vector3.UP)
				depth = maxf(depth,-gap)
				var d := -gap/(1.+lever.length_squared()/18.)
				offset.y += d
				_rotate_world(lever*(d/18.))
				_publish_pose()
			if depth<.0001: break

# One finite strip between two neighbouring slab patches. Use relative
# transverse displacement and relative slope as independent deformation
# modes. A cracked strip retains bridging force until pullout or hinge
# exhaustion. All plastic history lives on this strip across releases.
class Strip:
	var hinge := Law.Hinge.new()
	var slip := Vector3.ZERO
	var travel := 0.
	var cracked := false
	var broken := false
	var spent := 0.
	var force := Vector3.ZERO
	var torque := Vector3.ZERO
	var bend := 0.
	var direction := Vector3.ZERO
	var neck := 0.
	var shear := 0.

	func solve(a: Basis,b: Basis,delta: Vector3,speed: Vector3,spin: Vector3,
			mass: float,strength: float,dt: float) -> void:
		var inv := b.transposed()
		var gap := inv*delta
		var q := (inv*a).get_rotation_quaternion()
		var angle := Vector3(q.x,q.y,q.z)
		if q.w<0.: angle = -angle
		bend = 2.*atan2(angle.length(),absf(q.w))
		angle = angle.normalized()*bend
		shear = absf(gap.y)
		var stiffness := 78.*strength
		var rigidity := 410.*mass*strength
		var old := hinge.spent
		var moment := hinge.moment(angle,rigidity,strength)
		spent += hinge.spent-old
		var elastic := gap-slip
		if elastic.length()>.036*strength or bend>.036: cracked = true
		var limit := .034+.010*strength
		var excess := elastic-elastic.limit_length(limit)
		slip += excess
		travel += excess.length()
		spent += excess.length()*stiffness*limit*mass
		var ductility := .85+2.05*strength
		if travel>=ductility or hinge.broken or strength<.02:
			broken = true
			return
		var residual := 1.-.72*travel/ductility if cracked else 1.
		var predicted := gap-slip+inv*speed*dt
		force = -(b*predicted.limit_length(limit))*mass*stiffness*residual
		torque = (b*moment-spin*dt*rigidity)*residual
		# The axial component acts along the chord of a sagging span,
		# pulling a surviving wing sideways. Yield consumes neck travel.
		# Use the chord midpoint for both forces, so its couple about
		# the common application point is zero.
		var chord := delta+(a*direction+b*direction)*2.8
		var extension := chord.length()-5.6
		if extension>neck:
			var plastic := maxf(0.,extension-neck-.13)
			neck += plastic
			spent += plastic*mass*8.*strength
			if neck>.64*strength:
				broken = true
				return
			var axis := chord.normalized()
			var traction := clampf((extension-neck+dt*axis.dot(speed))*63.,0.,8.)
			force -= axis*traction*mass*strength
