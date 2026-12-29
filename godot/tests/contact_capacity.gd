extends SceneTree
## Win64 Jolt. One point per separate rounded support keeps the two
## test manifolds dense without relying on compound shape pair ordering.
const Native = preload("res://office/native_frame.gd")
const ContactTest = preload("res://tests/native_contacts.gd")

class WideDeck extends ContactTest.Witness:
	var observed := 0

	func read_manifold(state: PhysicsDirectBodyState3D) -> void:
		if observed: return
		var count := state.get_contact_count()
		if count < max_contacts_reported: return
		observed = count
		# Compare the actual synchronous stream and reduction to the same
		# GDScript reference used by native_contacts, on this exact step.
		super(state)

func _initialize() -> void:
	call_deferred("_run")

func _run() -> void:
	var kernel = Native.create()
	if not kernel or not kernel.has_method("contacts"):
		push_error("OfficeKernel contact reducer unavailable")
		quit(1)
		return
	var pin := SphereShape3D.new()
	pin.radius = .2
	var slab := BoxShape3D.new()
	slab.size = Vector3(11.,.6,11.)
	var decks: Array[WideDeck] = []
	for capacity in [384,385]:
		var origin := Vector3(12.*decks.size(),0.,0.)
		for x in range(-10,11):
			for z in range(-10,11):
				var support := StaticBody3D.new()
				PhysicsServer3D.body_add_shape(support.get_rid(),pin.get_rid())
				support.position = origin+Vector3(.5*x,-.2,.5*z)
				root.add_child(support)
		var deck := WideDeck.new()
		deck.contact_kernel = kernel
		deck.armed = true
		deck.max_contacts_reported = capacity
		PhysicsServer3D.body_add_shape(deck.get_rid(),slab.get_rid())
		deck.position = origin+Vector3.UP*.29
		deck.linear_velocity = Vector3.DOWN*6.
		decks.append(deck)
		root.add_child(deck)
	for tick in 15:
		await physics_frame
		if decks[0].observed and decks[1].observed: break
	var failures := 0
	for deck in decks:
		print("CONTACT_CAPACITY limit=",deck.max_contacts_reported," observed=",deck.observed,
			" batches=",deck.batches," failures=",deck.failures)
		if deck.observed!=deck.max_contacts_reported or deck.batches!=1 or deck.failures:
			failures += 1
	quit(int(failures!=0))
