extends MeshInstance3D
## The projectile follows the same sweep through intact panels, voxel cuts
## and falling assemblies. No extra Jolt proxies for the thousands of windows.
const R := .56
const GRAVITY := Vector3(0,-18,0)
const MAX_AGE := 7.5
const MAX_HITS := 14
const MAX_BOUNCES := 9
static var shell: SphereMesh
static var band: TorusMesh

var age := 0.
var bounces := 0
var cuts := 0
var full := false
var velocity := Vector3.ZERO
var serial := 0
var trail: Array[Vector3] = []
var waiting := false
var through_top := false
var travelled := 0.

func _init() -> void:
	if not shell:
		shell = SphereMesh.new()
		shell.radius = R
		shell.height = 2.*R
		shell.radial_segments = 24
		shell.rings = 12
		var steel := StandardMaterial3D.new()
		steel.albedo_color = Color("#384654")
		steel.metallic = .65
		steel.roughness = .31
		shell.material = steel
		band = TorusMesh.new()
		band.inner_radius = R-.061
		band.outer_radius = R+.008
		band.rings = 24
		band.ring_segments = 8
		var paint := StandardMaterial3D.new()
		paint.albedo_color = Color("#ff931c")
		paint.emission_enabled = true
		paint.emission = Color("#ffa825")
		paint.emission_energy_multiplier = 1.7
		band.material = paint
	mesh = shell
	for axis: Vector3 in [Vector3.ZERO,Vector3.FORWARD*PI*.5]:
		var ring := MeshInstance3D.new()
		ring.mesh = band
		ring.rotation = axis
		add_child(ring)

# Broad sheet metal returns the ball. Thin trim still tears off with the
# wall. Preview and flight must agree even when a wall has already opened.
static func hard_face(tower,hit: Dictionary) -> bool:
	if not tower.arcade_ball or not hit.has("part") or hit.part.material!=2: return false
	var s: Vector3 = hit.part.size
	return s.y>.58 and maxf(s.x,s.z)>.9

static func bank(relative: Vector3,n: Vector3,ground: bool,elasticity: float) -> Vector3:
	var normal := n*relative.dot(n)
	return (relative-normal)*(.91 if ground else .81)-normal*elasticity

static func sweep(tower: Node,p: Vector3,motion: Vector3) -> Dictionary:
	var hit: Dictionary = tower.sweep_ball(p,motion,R)
	if motion.y<0. and p.y+motion.y<=R:
		var f := maxf(0.,(R-p.y)/motion.y)
		if hit.is_empty() or hit.fraction>f:
			var center := p+motion*f
			center.y = R
			return {"fraction":f,"center":center,"at":center-Vector3.UP*R,"normal":Vector3.UP,"velocity":Vector3.ZERO}
	return hit

func step(tool: Node,dt: float) -> bool:
	var tower = tool.game.tower
	age += dt
	if age>=MAX_AGE or bounces>=MAX_BOUNCES or cuts>=MAX_HITS: return false
	if absf(position.x)>49. or absf(position.z)>49. or position.y>85.: return false
	# A full shot that pierced the skin waits for the corresponding cut to
	# commit before sampling the same face. Other balls remain independent.
	if waiting:
		if tower.projectiles_pending(): return true
		waiting = false
	if trail.is_empty() or position.distance_squared_to(trail.back())>.08:
		trail.append(position)
		if trail.size()>15: trail.pop_front()
	rotate_object_local(Vector3.RIGHT,dt*velocity.length()*.43)
	var remaining := dt
	for _pass in 4:
		if remaining<.000001: break
		var motion := (velocity+GRAVITY*(remaining*.5))*remaining
		var hit := sweep(tower,position,motion)
		if tower.plan and tower.plan.court and not through_top and motion.y<0.:
			var lip: float = tower.kit.front.bounds.end.y
			if position.y>=lip and position.y+motion.y*float(hit.get("fraction",1.))<=lip:
				var crossing: Vector3 = position+motion*((lip-position.y)/motion.y)
				if absf(crossing.x)<6.4 and absf(crossing.z)<6.4:
					through_top = true
					tower.plan.entered += 1
		if hit.is_empty():
			velocity += GRAVITY*remaining
			position += motion
			travelled += motion.length()
			break
		var elapsed: float = remaining*hit.fraction
		velocity += GRAVITY*elapsed
		remaining -= elapsed
		travelled += motion.length()*hit.fraction
		var n: Vector3 = hit.normal.normalized()
		position = hit.at+n*(R+.005)
		var relative: Vector3 = velocity-hit.velocity
		var approach := -relative.dot(n)
		if approach<=.01: return false
		var loose: bool = hit.get("pile",false)
		var neighbor := hit.has("neighbor")
		# Courtyard entry is a scoring condition. Contact always uses the
		# struck member's own material, even through an opening in a wall.
		var ground := not hit.has("part") and not loose and not neighbor
		var glass: bool = hit.has("part") and hit.part.material==1
		var steel: bool = hit.get("material",-1)==2 if loose else (hit.has("part") and hit.part.material==2)
		var power := clampf((.7*approach+.3*relative.length())/46.,0.,1.)
		# Ignore tiny contacts inside the same chipped edge. Once the ball
		# has left that surface it can hit the same member again.
		if approach>3. and travelled>.16:
			var pierce: bool = hit.has("part") and hit.part.role>=2 and (glass or (full and not steel)) and approach>17. and cuts==0
			if neighbor:
				tower.neighbors.ball_hit(hit,serial,bounces,approach)
			elif hard_face(tower,hit):
				tool.impact(self,hit,power*.35)
				tower.material_break.emit(hit.at,n,2,power*.36)
			elif not ground:
				if tower.plan and not loose and through_top: tower.plan.roof_hit = true
				var radius := .51+2.98*power
				if full: radius *= 1.20
				# A narrower breach in the alley leaves the choice of the
				# next support to the player, even at maximum charge.
				if tower.village:
					radius *= .38 if cuts==0 else .215
				if tower.contract_front and not loose:
					radius *= .66 if full else .42
					pierce = false
				elif tower.arcade_ball and not loose:
					# Radius is local to the surface. Do not carry a large
					# cladding hole through the load path behind it.
					hit.core_scale = .67 if hit.part.role==2 else .89
					radius *= (.90 if tower.village else .47) if full else (.54 if tower.village else .35)
					if glass: hit.core_scale = .26
				if tower.plan: radius *= .68
				hit.bounce = bounces
				hit.shot = serial
				hit.speed = approach
				if tower.projectile_hit(hit.at,n,radius,hit):
					cuts += 1
					tower.debris.burst(hit.at,n,power,hit.velocity,hit.get("material",-1)==3 or (hit.has("part") and hit.part.masonry))
					tool.impact(self,hit,power)
					if pierce:
						velocity *= .84 if glass else .73
						waiting = true
			tool.game.fx.ball_impact(hit.at,n,power,ground,glass)
			travelled = 0.
			if waiting: break
		var rebound := .77 if ground else (.82 if steel else (.43 if glass else (.39 if loose else .66)))
		velocity = (bank(relative,n,ground,rebound)+Vector3(hit.velocity)).limit_length(56.)
		# Loose aggregate takes up most of the tangential energy. A ball
		# can still skip into another fragment or a nearby wall.
		if loose and tower.arcade_ball: velocity *= .32
		bounces += 1
		tool.bounces += 1
		if bounces>=MAX_BOUNCES or cuts>=MAX_HITS: return false
		if ground and (velocity.length_squared()<17. or velocity.y<.64): return false
	return true
