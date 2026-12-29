extends "res://office/contact_body.gd"

# Register the manifold sampler directly. RigidBody3D still publishes the
# transform once through its state-sync callback. No pre/post script sync
# for a force integrator that only reads the contact stream.
var listening := false
var streamed := false
var listener_pending := false

func _ready() -> void:
	# Only a driven leaf can defer. Its observer would immediately return
	# from _sample. State sync and Jolt's contact reporting stay installed.
	if listener_pending and custom_integrator: return
	if not freeze and (not custom_integrator or max_contacts_reported>0): listen()

func listen() -> void:
	if listening: return
	PhysicsServer3D.body_set_force_integration_callback(get_rid(),_sample if custom_integrator or streamed else read_manifold)
	listening = true
	listener_pending = false

func _sample(state: PhysicsDirectBodyState3D) -> void:
	# While driven, reactions are sampled by the incoming body. Do not
	# enqueue its opposite impulse a second time on this side of the pair.
	if custom_integrator: return
	if streamed and armed and wall_ids.is_empty():
		contact_kernel.sample_deck(state,-get_instance_id() if contact else get_instance_id())
	else: read_manifold(state)

func accept_stream(r: PackedVector3Array,i: int,count: int) -> void:
	contact = count>=0
	if not contact:
		max_impulse = 0.
		contact_speed = 0.
		strike_speed = 0.
		crush_speed = 0.
		crush_impulse = 0.
		crush_at = Vector3.ZERO
		crush_normal = Vector3.UP
		bearing = false
		return
	contact_speed = r[i].x
	max_impulse = r[i].y
	hit_at = r[i+1]-site_origin
	hit_normal = r[i+2]
	bearing = r[i+3].x>0.
	if bearing: bearing_at = r[i+4]-site_origin
	crush_speed = r[i+3].y
	crush_impulse = r[i+3].z
	crush_at = r[i+5]-site_origin if crush_speed>0. else Vector3.ZERO
	crush_normal = r[i+6] if crush_speed>0. else Vector3.UP
	strike_speed = r[i+7].x
	if strike_speed>0.:
		strike_impulse = r[i+7].y
		strike_approach = r[i+7].z
		strike_normal = r[i+8]
		strike_at = r[i+9]
		var key := r[i+10]
		strike_id = int(key.x)|(int(key.y)<<22)|(int(key.z)<<44)
		strike_shape = int(r[i].z)
	if count>0: pressure.append_array(r.slice(i+11,i+11+count*3))
