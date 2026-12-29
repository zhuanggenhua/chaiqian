extends SceneTree
## Compare both readers against the very same Jolt manifold, including
## the material identity and weighted point used to split a parked slab.
const T = preload("res://office/tower.gd")
const Pile = preload("res://office/pile.gd")
var failures: int = 0

func _initialize() -> void:
	call_deferred("_run")

func check(condition: bool,message: String) -> void:
	if condition: return
	push_error(message)
	failures += 1

func _box(body: CollisionObject3D,size: Vector3,at: Vector3) -> void:
	var shape: BoxShape3D = BoxShape3D.new()
	shape.size = size
	var collider: CollisionShape3D = CollisionShape3D.new()
	collider.shape = shape
	collider.position = at
	body.add_child(collider)

func _pad(t: T,x: float,birth: int) -> Pile.Piece:
	var p: Pile.Piece = Pile.Piece.new()
	p.spawn_order = birth
	p.size = Vector3(1.8,.5,2.)
	p.grid = T.Volume.new(p.size,.25)
	p.position = Vector3(x,.25,0.)
	p.freeze = true
	for z: float in [-.51,.51]:
		_box(p,Vector3(1.8,.5,.98),Vector3(0.,0.,z))
	t.pile.add_child(p)
	t.pile._park(p)
	return p

func _measure(b: T.Body) -> Dictionary:
	var state: PhysicsDirectBodyState3D = PhysicsServer3D.body_get_direct_state(b.get_rid())
	var expected: Dictionary = {}
	for i: int in state.get_contact_count():
		var p: Pile.Piece = state.get_contact_collider_object(i) as Pile.Piece
		if not p or not p.settled: continue
		var normal: Vector3 = state.get_contact_local_normal(i)
		var amount: float = state.get_contact_impulse(i).dot(normal)
		if normal.y<.55 or amount<=0.: continue
		if not expected.has(p): expected[p] = [0.,Vector3.ZERO,0]
		expected[p][0] += amount
		expected[p][1] += state.get_contact_collider_position(i)*amount
		expected[p][2] += 1
	return expected

func _run() -> void:
	var t: T = T.new()
	root.add_child(t)
	# The production work order selects this mode after Tower._ready.
	t.recover_bays = true
	t.set_physics_process(false)
	t.pile.set_physics_process(false)
	var args: PackedStringArray = OS.get_cmdline_user_args()
	var native: bool = "--script-bed-seats" not in args and "--deck-stream" not in args and "--body-contacts" not in args and "--check-deck-contacts" not in args
	check((t._bed_kernel!=null)==native,"Unexpected seat stream negotiation")
	var peer: T
	if "--bed-peer" in args:
		peer = T.new()
		peer.position.x = -80.
		root.add_child(peer)
		peer.set_physics_process(false)
		peer.pile.set_physics_process(false)
		t.peers.append(peer)
		peer.peers.append(t)
		t.connect_tiles()
		peer.connect_tiles()
		native = false
	var left: Pile.Piece = _pad(t,69.,(1<<36)+17)
	var right: Pile.Piece = _pad(t,71.,(1<<36)+18)
	var b: T.Body = t._moving_body(16.,1,true)
	b.position = Vector3(70.,.94,0.)
	b.linear_velocity = Vector3.DOWN*2.
	_box(b,Vector3(4.,.4,2.),Vector3.ZERO)
	t._listen_released(b)
	t.add_child(b)
	var key: int = b.get_instance_id()
	var measured: int = 0
	var peak: int = 0
	var recycled: bool = false
	for tick: int in 32:
		await physics_frame
		var reference: Dictionary = _measure(b)
		if reference.is_empty(): continue
		var cursor: int = t._bed_offsets.get(key,-1)
		if native:
			check(cursor>=0,"Missing native seat group")
			if cursor<0: break
			check(int(t._bed_rows[cursor].x)==reference.size(),"Repeated or missing seat")
			for p: Pile.Piece in reference:
				cursor += 1
				var amount: Vector3 = t._bed_rows[cursor+2]
				check(T._bed_id(t._bed_rows[cursor])==p.get_instance_id(),"Wrong piece or contact order")
				check(T._bed_id(t._bed_rows[cursor+1])==p.spawn_order,"Lost pooled identity")
				check(is_equal_approx(amount.x+amount.y,reference[p][0]),"Wrong impulse")
				check(t._bed_rows[cursor+3].is_equal_approx(reference[p][1]),"Wrong split point")
				cursor += 3
		var sum: float = 0.
		for p: Pile.Piece in reference:
			sum += reference[p][0]
			peak = maxi(peak,reference[p][2])
		if native and measured==3 and reference.has(left) and reference.has(right):
			# A different material occupies this pooled Node after sampling.
			# Its new birth must not inherit the previous support reaction.
			t.pile.unparked.emit(left)
			left.spawn_order += 1<<36
			t.pile.parked.emit(left)
			sum -= reference[left][0]
			recycled = true
		var before: float = t.bearing_impulse
		t._sample_rubble_seat(b)
		check(is_equal_approx(t.bearing_impulse-before,sum),"Replayed, stale or missing deck reaction")
		if native: check(not t._bed_offsets.has(key),"Consumed group was retained")
		measured += 1
		if measured>6 and reference.has(left) and reference.has(right): break
	check(measured>6 and peak>1,"Fixture did not exercise a compound seat")
	check(not native or (recycled and t.bed_samples>0),"Missing pooled seat coverage")
	check(native or t.bed_samples==0,"Fallback path also consumed native reactions")
	check(t._deck_seats.has(key) and t._deck_seats[key].has(left.spawn_order),"Missing re-registered support")
	b.sleeping = true
	var wakes: int = t.bearing_wakes
	t.pile._retire(left)
	check(t.bearing_wakes==wakes+1 and not b.sleeping,"Retiring a loaded piece did not wake its deck")
	check(t._deck_seats.has(key) and t._deck_seats[key].has(right.spawn_order),"Lost neighbouring seat")
	t.pile._retire(right)
	check(not t._deck_seats.has(key),"Retired seat survived teardown")
	print("BED_CONTACTS native=",native," steps=",measured," contacts_per_piece=",peak," samples=",t.bed_samples," failures=",failures)
	if peer: peer.queue_free()
	t.queue_free()
	await physics_frame
	quit(int(failures>0))
