extends RefCounted

# Disconnected compound floors, deliberately independent of the art replay.
const FLOORS: int = 16
const STEPS: int = 540

var bodies: Array[RID] = []
var shapes: Array[RID] = []
var world: World3D

func _box(body: RID, center: Vector3, size: Vector3) -> void:
	var shape: RID = PhysicsServer3D.box_shape_create()
	shapes.append(shape)
	PhysicsServer3D.shape_set_data(shape, size * 0.5)
	PhysicsServer3D.shape_set_margin(shape, 0.0)
	PhysicsServer3D.body_add_shape(body, shape, Transform3D(Basis.IDENTITY, center))

func _body(center: Vector3, mode: PhysicsServer3D.BodyMode) -> RID:
	var id: RID = PhysicsServer3D.body_create()
	bodies.append(id)
	PhysicsServer3D.body_set_mode(id, mode)
	PhysicsServer3D.body_set_param(id, PhysicsServer3D.BODY_PARAM_FRICTION, 0.6)
	PhysicsServer3D.body_set_param(id, PhysicsServer3D.BODY_PARAM_BOUNCE, 0.0)
	PhysicsServer3D.body_set_state(id, PhysicsServer3D.BODY_STATE_TRANSFORM, Transform3D(Basis.IDENTITY, center))
	return id

func _build(boxes: Array) -> void:
	world = World3D.new()
	var floor_id: RID = _body(Vector3(0, -0.5, 0), PhysicsServer3D.BODY_MODE_STATIC)
	_box(floor_id, Vector3.ZERO, Vector3(200, 1, 200))
	PhysicsServer3D.body_set_space(floor_id, world.space)
	var counts: PackedInt32Array = []
	counts.resize(256)
	for k: int in FLOORS:
		var origin: Vector3 = Vector3(0, 3.6 * k + 1.8, 0)
		var body: RID = _body(origin + Vector3.UP * (3 + 0.12 * k), PhysicsServer3D.BODY_MODE_RIGID)
		for b: Array in boxes:
			var cell: int = int(b[7])
			if (cell >> 4) != k or counts[cell] >= 2:
				continue
			counts[cell] += 1
			_box(body, Vector3(b[0], b[1], b[2]) - origin, Vector3(b[3], b[4], b[5]))
		PhysicsServer3D.body_set_param(body, PhysicsServer3D.BODY_PARAM_MASS, 100.0)
		PhysicsServer3D.body_set_param(body, PhysicsServer3D.BODY_PARAM_CENTER_OF_MASS, Vector3.ZERO)
		PhysicsServer3D.body_set_param(body, PhysicsServer3D.BODY_PARAM_LINEAR_DAMP_MODE, PhysicsServer3D.BODY_DAMP_MODE_REPLACE)
		PhysicsServer3D.body_set_param(body, PhysicsServer3D.BODY_PARAM_ANGULAR_DAMP_MODE, PhysicsServer3D.BODY_DAMP_MODE_REPLACE)
		PhysicsServer3D.body_set_param(body, PhysicsServer3D.BODY_PARAM_LINEAR_DAMP, 0.0)
		PhysicsServer3D.body_set_param(body, PhysicsServer3D.BODY_PARAM_ANGULAR_DAMP, 0.0)
		PhysicsServer3D.body_set_state(body, PhysicsServer3D.BODY_STATE_CAN_SLEEP, false)
		PhysicsServer3D.body_set_state(body, PhysicsServer3D.BODY_STATE_LINEAR_VELOCITY, Vector3(0.15 * (k % 3 - 1), 0, 0.28 * (k % 2 * 2 - 1)))
		PhysicsServer3D.body_set_state(body, PhysicsServer3D.BODY_STATE_ANGULAR_VELOCITY, Vector3(0, 0, 0.03 * (k % 2 * 2 - 1)))
		PhysicsServer3D.body_set_space(body, world.space)

func _clear() -> void:
	for id: RID in bodies:
		PhysicsServer3D.free_rid(id)
	for id: RID in shapes:
		PhysicsServer3D.free_rid(id)
	bodies.clear()
	shapes.clear()
	world = null

func run(tree: SceneTree, boxes: Array, runs: int, summarize: Callable) -> Dictionary:
	if Engine.physics_ticks_per_second != 90:
		return {}
	var solver: String = ProjectSettings.get_setting("physics/3d/physics_engine")
	if solver != "Jolt Physics":
		return {}
	var results: Array[Dictionary] = []
	var samples: PackedFloat64Array = []
	var transforms: Array[Transform3D] = []
	transforms.resize(FLOORS)
	var shape_count: int = 0
	for run_id: int in runs + 1:
		await tree.physics_frame
		_build(boxes)
		shape_count = shapes.size() - 1
		var times: PackedFloat64Array = []
		times.resize(STEPS)
		var start: int = Engine.get_physics_frames()
		var frames: int = Engine.get_process_frames()
		var last: int = Time.get_ticks_usec()
		for step: int in STEPS:
			await tree.physics_frame
			for k: int in FLOORS:
				transforms[k] = PhysicsServer3D.body_get_state(bodies[k + 1], PhysicsServer3D.BODY_STATE_TRANSFORM)
			var now: int = Time.get_ticks_usec()
			times[step] = (now - last) * 0.001
			last = now
		var advanced: int = Engine.get_physics_frames() - start
		_clear()
		if advanced != STEPS or Engine.get_process_frames() - frames != STEPS or transforms[0].origin.y > 3.0:
			push_error("Unexpected physics advancement or no contact")
			return {}
		if run_id == 0:
			continue
		var heights: PackedFloat64Array = []
		for pose: Transform3D in transforms:
			if not pose.is_finite():
				return {}
			heights.append(pose.origin.y)
		var summary: Dictionary = summarize.call(times)
		summary["final_heights"] = heights
		results.append(summary)
		samples.append_array(times)
	return {"summary": summarize.call(samples), "runs": results, "step_ms": samples,
		"solver": solver, "dynamic_bodies": FLOORS, "dynamic_shapes": shape_count,
		"hz": 90, "steps": STEPS, "warmup_runs": 1, "timing": "physics_frame interval including 16 pose reads"}
