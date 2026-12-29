extends RigidBody3D

# The pavement is finite. Nothing below its underside can return to
# the playable area. Retire lost fragments after draining wall contacts.
const BELOW_SITE := -4.
const FRAGMENT_SPEED := 34.

# Translation from material coordinates to the shared Jolt world. Strike
# positions stay in world space until the receiving tower is identified.
var site_origin := Vector3.ZERO
# A single maximum-speed chip cannot represent a broad side impact.
# Keep the normal impulse of every loaded point on a foreign fixed tile.
# The collector belongs to this body's block and is drained before cuts.
var foreign_tiles: Dictionary
var pressure := PackedVector3Array()
var contact_kernel
var loose_contact := false
var contact := false
var hit_at := Vector3.ZERO
var hit_normal := Vector3.UP
var contact_speed := 0.0
var max_impulse := 0.0
# The peak normal impact belongs to a single point on this body. Keep
# the independent speed and impulse maxima above for existing callers.
var bearing := false
var bearing_at := Vector3.ZERO
var crush_speed := 0.0
var crush_impulse := 0.0
var crush_at := Vector3.ZERO
var crush_normal := Vector3.UP
# Jolt reports the relative velocity at each contact *before* resolution,
# including angular motion. A floor or a stack at rest can have a large
# impulse, but it must never produce repeated damage.
var strike_speed := 0.0
var strike_impulse := 0.
var strike_approach := 0.0
var strike_at: Vector3
var strike_normal: Vector3
var strike_id: int
var strike_shape: int
var launched_at: Vector3
var armed := true
# Protected walls are tracked independently. A fragment can chip its own
# tower, lose the arming flag, and still hit a neighbour later in flight.
var wall_ids: Dictionary = {}
var wall_hits: Dictionary = {}

func read_manifold(state: PhysicsDirectBodyState3D) -> void:
	# Apply the same energy ceiling after a solver impulse as at spawn.
	# A chip squeezed between two heavy bodies can otherwise fly far above
	# the site and delay inspection while Jolt integrates the entire arc.
	if loose_contact:
		var v := state.linear_velocity
		if v.length_squared()>FRAGMENT_SPEED*FRAGMENT_SPEED:
			state.linear_velocity = v.limit_length(FRAGMENT_SPEED)
	var contacts := state.get_contact_count()
	var cross_site := not loose_contact and not foreign_tiles.is_empty()
	if contacts and cross_site and (not contact_kernel or not wall_ids.is_empty()):
		for i in ordered_contacts(state,contacts):
			var tile := state.get_contact_collider_id(i)
			if not foreign_tiles.has(tile): continue
			var axis := state.get_contact_local_normal(i)
			var j := absf(axis.dot(state.get_contact_impulse(i)))
			if j<.001: continue
			var relative := state.get_contact_local_velocity_at_position(i)-state.get_contact_collider_velocity_at_position(i)
			var closing := -relative.dot(axis)
			if closing<=.01: continue
			# Store the integer tile handle, never round a Godot ObjectID.
			pressure.append(Vector3(foreign_tiles[tile],state.get_contact_collider_shape(i),closing))
			pressure.append(state.get_contact_collider_position(i))
			pressure.append(-axis*j)
	contact = contacts>0
	max_impulse = 0.0
	contact_speed = 0.0
	strike_speed = 0.0
	# Loose pieces need impact data, never a load-bearing reaction. Keep
	# their contact path short even when hundreds are airborne together.
	if loose_contact:
		if not contact: return
	else:
		crush_speed = 0.0
		crush_impulse = 0.0
		crush_at = Vector3.ZERO
		crush_normal = Vector3.UP
		bearing = false
	# Protected neighbours need every distinct wall, not only the best
	# contact. Those sites use the full per-wall collector below.
	if contact_kernel and wall_ids.is_empty():
		if contact:
			var r: PackedVector3Array = contact_kernel.contacts(state,int(loose_contact)+2*int(armed)+4*int(cross_site))
			if r:
				if cross_site:
					for j in range(9,r.size(),2):
						var index := int(r[j].x)
						var tile := state.get_contact_collider_id(index)
						if foreign_tiles.has(tile):
							pressure.append(Vector3(foreign_tiles[tile],state.get_contact_collider_shape(index),r[j].y))
							pressure.append(state.get_contact_collider_position(index))
							pressure.append(r[j+1])
				contact_speed = r[0].x
				max_impulse = r[0].y
				hit_at = r[1]-site_origin
				hit_normal = r[2]
				if not loose_contact:
					bearing = r[3].x>0.
					if bearing: bearing_at = r[4]-site_origin
					crush_speed = r[3].y
					crush_impulse = r[3].z
					if crush_speed>0.:
						crush_at = r[5]-site_origin
						crush_normal = r[6]
				if r[7].x>0.:
					var i := int(r[0].z)
					strike_speed = r[7].x
					strike_impulse = r[7].y
					strike_approach = r[7].z
					strike_normal = r[8]
					strike_at = state.get_contact_collider_position(i)
					strike_id = state.get_contact_collider_id(i)
					strike_shape = state.get_contact_collider_shape(i)
		return
	_script_contacts(state,contacts)

# Match the native manifold reduction. Keep the original Jolt index
# intact so all companion fields come from the same contact.
static func ordered_contacts(state: PhysicsDirectBodyState3D,count: int) -> Array:
	var ranks := []
	for i in count:
		var impulse := state.get_contact_impulse(i)
		ranks.append([-impulse.length_squared(),state.get_contact_local_position(i),
			state.get_contact_local_normal(i),impulse,state.get_contact_collider_position(i),
			state.get_contact_local_velocity_at_position(i),state.get_contact_collider_velocity_at_position(i),
			state.get_contact_local_shape(i),state.get_contact_collider_shape(i),state.get_contact_collider_id(i),i])
	ranks.sort_custom(func(a,b):
		for k in a.size()-1:
			if a[k]!=b[k]: return a[k]<b[k]
		return false)
	var indices := []
	for row in ranks: indices.append(row[-1])
	return indices

func _script_contacts(state: PhysicsDirectBodyState3D,contacts: int) -> void:
	var vertical := 0.
	var peak := 0.0
	for i in ordered_contacts(state,contacts):
		var normal := state.get_contact_local_normal(i)
		var local_v := state.get_contact_local_velocity_at_position(i)
		var dv := local_v-state.get_contact_collider_velocity_at_position(i)
		var speed := -dv.dot(normal)
		# Fragments need the fastest impact for secondary fracture. Slow
		# resting manifolds cannot trigger any damage, sound or dust.
		if loose_contact and speed<=1.5: continue
		var impulse := state.get_contact_impulse(i)
		if not loose_contact and normal.y>.55 and (not bearing or impulse.y>vertical):
			bearing = true
			bearing_at = state.get_contact_local_position(i)-site_origin
			vertical = impulse.y
		if not loose_contact and speed>0.0:
			# Ignore tangential friction. A non-closing support can transmit
			# a large impulse while doing no crushing work.
			var compression := absf(impulse.dot(normal))
			var score := speed*compression
			if score>peak:
				peak = score
				crush_speed = speed
				crush_impulse = compression
				crush_at = state.get_contact_local_position(i)-site_origin
				crush_normal = normal
		var j := impulse.length()
		if loose_contact and speed>contact_speed:
			hit_at = state.get_contact_local_position(i)-site_origin
			hit_normal = normal
		contact_speed = maxf(contact_speed,speed)
		if wall_ids and speed>1.5 and j>.0001:
			var wall: int = wall_ids.get(state.get_contact_collider_id(i),-1)
			if wall>=0 and (not wall_hits.has(wall) or wall_hits[wall].speed<speed):
				wall_hits[wall] = {"at":state.get_contact_collider_position(i),"normal":normal,"speed":speed}
		if armed and speed>maxf(strike_speed,3.25) and absf(impulse.dot(normal))>.0001:
			strike_speed = speed
			strike_impulse = absf(impulse.dot(normal))
			strike_approach = -local_v.dot(normal)
			strike_at = state.get_contact_collider_position(i)
			strike_normal = normal
			strike_id = state.get_contact_collider_id(i)
			strike_shape = state.get_contact_collider_shape(i)
		if j>=max_impulse:
			max_impulse = j
			if loose_contact: continue
			hit_at = state.get_contact_local_position(i)-site_origin
			hit_normal = normal
