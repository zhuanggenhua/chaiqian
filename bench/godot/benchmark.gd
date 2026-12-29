extends Node3D

const FRAMES: int = 180
const RUNS: int = 3
const SIZE: Vector2i = Vector2i(1600, 900)
const COLORS: Array[Color] = [Color("#b3ada1"), Color("#567182"), Color("#354e61"), Color("#677078")]
const JOLT = preload("res://stack.gd")

var input_dir: String
var output_dir: String
var meshes: Array[MultiMesh] = []
var buffers: Array[PackedFloat32Array] = []

func _ready() -> void:
	OS.low_processor_usage_mode = false
	OS.low_processor_usage_mode_sleep_usec = 0
	var args: PackedStringArray = OS.get_cmdline_user_args()
	for arg: String in args:
		if arg.begins_with("--input="):
			input_dir = arg.trim_prefix("--input=").replace("\\", "/")
		if arg.begins_with("--out="):
			output_dir = arg.trim_prefix("--out=").replace("\\", "/")
	if not input_dir.is_absolute_path() or not output_dir.is_absolute_path():
		_fail("Pass -- --input=<absolute trace directory> --out=<absolute output directory> [--jolt]")
		return
	if DirAccess.make_dir_recursive_absolute(output_dir) != OK:
		_fail("Cannot create output directory")
		return
	var trace: Variant = JSON.parse_string(FileAccess.get_file_as_string(input_dir.path_join("trace.json")))
	if not trace is Dictionary or trace.get("frames") != FRAMES or not trace.get("boxes") is Array:
		_fail("Expected a 180-frame South Street trace")
		return
	var boxes: Array = trace.boxes
	if boxes.size() != 3921 or trace.get("fps") != 30:
		_fail("Expected the 16-storey office trace, 3,921 members at 30 Hz")
		return
	for b: Array in boxes:
		if b.size() < 8 or int(b[6]) < 0 or int(b[6]) > 3 or int(b[7]) < 0 or int(b[7]) >= 256:
			_fail("Invalid material or cell in trace")
			return
	var headless: bool = DisplayServer.get_name() == "headless"
	if args.has("--jolt"):
		if not headless:
			_fail("Use --headless --fixed-fps 90 for the Jolt benchmark")
			return
		var result: Dictionary = await JOLT.new().run(get_tree(), boxes, RUNS, stats)
		_save("jolt", result, boxes.size())
		return
	if headless or get_viewport().get_visible_rect().size != Vector2(SIZE):
		_fail("Replay requires the hardware renderer at 1600x900")
		return
	if DisplayServer.window_get_vsync_mode() != DisplayServer.VSYNC_DISABLED or Engine.max_fps != 0:
		_fail("Replay requires --disable-vsync --max-fps 0")
		return
	_set_stage()
	if not _prepare_frames(boxes):
		_fail("Invalid poses.bin length")
		return
	_save("render", await _replay(), boxes.size())

func _fail(message: String) -> void:
	push_error(message)
	get_tree().quit(1)

func _save(name_tag: String, result: Dictionary, count: int) -> void:
	if result.is_empty():
		_fail("No valid result")
		return
	result["engine"] = Engine.get_version_info().string
	result["box_count"] = count
	result["trace_sha256"] = FileAccess.get_sha256(input_dir.path_join("trace.json"))
	var file: FileAccess = FileAccess.open(output_dir.path_join(name_tag + ".json"), FileAccess.WRITE)
	if not file or not file.store_string(JSON.stringify(result, "\t")):
		_fail("Cannot write result JSON")
		return
	file.close()
	print(name_tag, " ", result.summary)
	get_tree().quit(0)

static func stats(samples: PackedFloat64Array) -> Dictionary:
	var ordered: PackedFloat64Array = samples.duplicate()
	ordered.sort()
	var count: int = ordered.size()
	var total: float = 0.0
	for ms: float in ordered:
		total += ms
	return {"count": count, "mean_ms": total / count,
		"median_ms": (ordered[floori((count - 1) * 0.5)] + ordered[floori(count * 0.5)]) * 0.5,
		"p95_ms": ordered[ceili(count * 0.95) - 1], "max_ms": ordered[-1]}

func _set_stage() -> void:
	var camera: Camera3D = Camera3D.new()
	camera.fov = 50.0
	camera.near = 0.1
	camera.far = 500.0
	camera.position = Vector3(40, 24, -78)
	add_child(camera)
	camera.look_at(Vector3(0, 28.5, 0))
	camera.make_current()
	var env: Environment = Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color("#b8cedf")
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color.WHITE
	env.ambient_light_energy = 0.52
	env.reflected_light_source = Environment.REFLECTION_SOURCE_DISABLED
	camera.environment = env
	var sun: DirectionalLight3D = DirectionalLight3D.new()
	# Calibrate the Compatibility sun against the same lit and shaded
	# floor in the Three.js render. The two light energy scales differ.
	sun.light_energy = 0.37
	sun.position = Vector3(40, 65, -35)
	sun.shadow_enabled = true
	sun.directional_shadow_mode = DirectionalLight3D.SHADOW_ORTHOGONAL
	sun.directional_shadow_max_distance = 160.0
	add_child(sun)
	sun.look_at(Vector3.ZERO)
	var ground: MeshInstance3D = MeshInstance3D.new()
	var plane: PlaneMesh = PlaneMesh.new()
	plane.size = Vector2(200, 200)
	var floor_mat: StandardMaterial3D = StandardMaterial3D.new()
	floor_mat.albedo_color = Color("#85898c")
	floor_mat.roughness = 0.85
	plane.material = floor_mat
	ground.mesh = plane
	add_child(ground)

# Prepare a batch per material present. No file IO, transposition or sorting
# is timed. Both renderers transfer the entire instance list every frame.
func _prepare_frames(boxes: Array) -> bool:
	var raw: PackedByteArray = FileAccess.get_file_as_bytes(input_dir.path_join("poses.bin"))
	var stride: int = 12 * boxes.size()
	if raw.size() != stride * FRAMES * 4:
		return false
	var poses: PackedFloat32Array = raw.to_float32_array()
	for kind: int in COLORS.size():
		var offsets: PackedInt32Array = []
		for i: int in boxes.size():
			if int(boxes[i][6]) == kind:
				offsets.append(i * 12)
		if offsets.is_empty():
			continue
		var mat: StandardMaterial3D = StandardMaterial3D.new()
		mat.albedo_color = COLORS[kind]
		mat.metallic = 0.38 if kind == 1 or kind == 2 else 0.0
		mat.roughness = 0.27 if kind == 1 or kind == 2 else 0.85
		var cube: BoxMesh = BoxMesh.new()
		cube.material = mat
		var mm: MultiMesh = MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		mm.mesh = cube
		mm.instance_count = offsets.size()
		mm.custom_aabb = AABB(Vector3(-200, -100, -200), Vector3(400, 300, 400))
		var node: MultiMeshInstance3D = MultiMeshInstance3D.new()
		node.multimesh = mm
		add_child(node)
		meshes.append(mm)
		for frame: int in FRAMES:
			var data: PackedFloat32Array = []
			data.resize(offsets.size() * 12)
			var dst: int = 0
			for off: int in offsets:
				var src: int = frame * stride + off
				# Input columns [X,Y,Z,translation] to three Godot rows.
				for row: int in 3:
					data[dst] = poses[src + row]
					data[dst + 1] = poses[src + row + 3]
					data[dst + 2] = poses[src + row + 6]
					data[dst + 3] = poses[src + row + 9]
					dst += 4
			buffers.append(data)
	return true

func _apply(frame: int) -> void:
	for kind: int in meshes.size():
		meshes[kind].buffer = buffers[kind * FRAMES + frame]

func _replay() -> Dictionary:
	var view: Viewport = get_viewport()
	var samples: PackedFloat64Array = []
	var draws: PackedInt32Array = []
	var primitives: PackedInt32Array = []
	var shadow_draws: PackedInt32Array = []
	var shadow_primitives: PackedInt32Array = []
	var tree: SceneTree = get_tree()
	await tree.process_frame
	for frame: int in FRAMES:
		_apply(frame)
		await tree.process_frame
	# Drain the warmup first. Each timed run includes one synchronous
	# readback at the end only. Callback percentiles exclude that readback.
	if not _sync(view):
		return {}
	var runs: Array[Dictionary] = []
	var synced_ms: float = 0.0
	for i: int in RUNS:
		var start: int = Time.get_ticks_usec()
		var last: int = start
		for frame: int in FRAMES:
			_apply(frame)
			await tree.process_frame
			var now: int = Time.get_ticks_usec()
			samples.append((now - last) * 0.001)
			last = now
			draws.append(view.get_render_info(Viewport.RENDER_INFO_TYPE_VISIBLE, Viewport.RENDER_INFO_DRAW_CALLS_IN_FRAME))
			primitives.append(view.get_render_info(Viewport.RENDER_INFO_TYPE_VISIBLE, Viewport.RENDER_INFO_PRIMITIVES_IN_FRAME))
			shadow_draws.append(view.get_render_info(Viewport.RENDER_INFO_TYPE_SHADOW, Viewport.RENDER_INFO_DRAW_CALLS_IN_FRAME))
			shadow_primitives.append(view.get_render_info(Viewport.RENDER_INFO_TYPE_SHADOW, Viewport.RENDER_INFO_PRIMITIVES_IN_FRAME))
		if not _sync(view):
			return {}
		var end: int = Time.get_ticks_usec()
		var run: Dictionary = stats(samples.slice(i * FRAMES, (i + 1) * FRAMES))
		run["sync_tail_ms"] = (end - last) * 0.001
		run["synced_mean_ms"] = (end - start) * 0.001 / FRAMES
		synced_ms += (end - start) * 0.001
		runs.append(run)
	# PNG captures are replayed separately, outside every timed interval.
	for frame: int in [0, 45, 90, 150]:
		_apply(frame)
		await RenderingServer.frame_post_draw
		var img: Image = view.get_texture().get_image()
		if not img or img.get_size() != SIZE or img.save_png(output_dir.path_join("frame-%03d.png" % frame)) != OK:
			return {}
		await tree.process_frame
	var summary: Dictionary = stats(samples)
	summary["synced_mean_ms"] = synced_ms / (RUNS * FRAMES)
	return {"summary": summary, "runs": runs, "frame_ms": samples,
		"visible_draw_calls": draws, "visible_triangles": primitives,
		"shadow_draw_calls": shadow_draws, "shadow_triangles": shadow_primitives,
		"adapter": RenderingServer.get_video_adapter_name(),
		"driver": RenderingServer.get_current_rendering_driver_name(),
		"renderer": RenderingServer.get_current_rendering_method(),
		"size": [SIZE.x, SIZE.y], "vsync": DisplayServer.window_get_vsync_mode(),
		"warmup_frames": FRAMES, "poses_sha256": FileAccess.get_sha256(input_dir.path_join("poses.bin"))}

func _sync(view: Viewport) -> bool:
	var image: Image = view.get_texture().get_image()
	return image != null and image.get_size() == SIZE and image.get_pixel(8, 8).b > 0.3
