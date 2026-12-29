extends SceneTree
## godot --headless --path godot --script res://tests/voxel_test.gd

const Volume = preload("res://voxel.gd")
const PILLAR: Vector3 = Vector3(0.69, 3.26, 0.69)
const SLAB: Vector3 = Vector3(6.48, 0.34, 5.23)
var _failed: int = 0
var _checks: int = 0

func _expect(test: bool, label: String) -> void:
	_checks += 1
	if not test:
		_failed += 1
		push_error(label)

func _geometry(solid: Volume, size: Vector3, surfaces: int) -> void:
	var shape: ArrayMesh = solid.mesh()
	_expect(shape != null and shape.get_surface_count() == surfaces, "Surface count")
	if not shape:
		return
	for i: int in shape.get_surface_count():
		var arrays: Array = shape.surface_get_arrays(i)
		var vertices: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		var normals: PackedVector3Array = arrays[Mesh.ARRAY_NORMAL]
		var indices: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
		var uv: PackedVector2Array = arrays[Mesh.ARRAY_TEX_UV]
		var skin: bool = i == 0
		_expect(shape.surface_get_name(i) == ("skin" if skin else "cut"), "Surface name")
		for j: int in vertices.size():
			var p: Vector3 = vertices[j]
			var n: Vector3 = normals[j]
			var d: int = n.abs().max_axis_index()
			_expect(p.is_finite() and (p.abs() - size * 0.5).max(Vector3.ZERO).length() < 0.0001, "Bounds")
			_expect(n.is_normalized() and uv[j].is_finite(), "Normal and UV")
			if skin:
				_expect(absf(p[d] * signf(n[d]) - size[d] * 0.5) < 0.0001, "Exterior plane")
				_expect(uv[j].is_equal_approx(uv[j].clamp(Vector2.ZERO, Vector2.ONE)), "Original UV domain")
		for j: int in range(0, indices.size(), 3):
			var a: Vector3 = vertices[indices[j]]
			var b: Vector3 = vertices[indices[j + 1]]
			var c: Vector3 = vertices[indices[j + 2]]
			_expect((b - a).cross(c - a).dot(normals[indices[j]]) < -0.00000001, "Winding")

func _proxies(solid: Volume, size: Vector3, through: bool) -> void:
	var proxies: Array[AABB] = solid.boxes()
	_expect(not proxies.is_empty() and proxies.size() <= 8, "Proxy count")
	var volume: float = 0.0
	for i: int in proxies.size():
		var box: AABB = proxies[i]
		_expect(box.has_volume() and AABB(-size * 0.5, size).grow(0.0001).encloses(box), "Proxy bounds")
		if through:
			_expect(not box.has_point(Vector3.ZERO), "Through-cut blocked")
		for j: int in i:
			_expect(not proxies[j].intersects(box.grow(-0.00001)), "Proxy overlap")
		volume += box.get_volume()
	var coverage: float = volume / (size.x * size.y * size.z * solid.fraction)
	print("Proxy coverage ", coverage, " boxes ", proxies.size())
	_expect(coverage >= 0.85 and coverage < 1.0001, "Insufficient collision coverage")

func _diagonal_gap() -> void:
	# Two columns, four layers. The lower notch leaves the right column;
	# the upper notch leaves the left one. A corner contact cannot bear load.
	for gap: int in [0, 1]:
		var bar: Volume = Volume.new(Vector3(0.2, 0.4, 0.1), 0.1)
		_expect(bar.carve(Vector3(-0.05, -0.05, 0), 0.045) == 1, "First offset cut")
		_expect(bar.carve(Vector3(0.05, 0.05 + gap * 0.1, 0), 0.045) == 1, "Second offset cut")
		_expect(bar.bearing == (0.0 if gap == 0 else 0.5), "Load path through staggered notches")

func _exercise() -> void:
	var pillar: Volume = Volume.new(PILLAR, 0.1)
	var original: int = pillar.count
	_expect(original == 7 * 33 * 7 and pillar.fraction == 1.0 and pillar.bearing == 1.0, "Rest grid")
	_expect(is_equal_approx(pillar.ray(Vector3(0, 3, 0), Vector3.DOWN * 3), 1.37), "Ray entry")
	_expect(pillar.ray(Vector3.ZERO, Vector3.RIGHT) == 0.0, "Starts in solid")
	_expect(pillar.ray(Vector3.ZERO, Vector3.ZERO) == -1.0, "Zero direction")
	_expect(pillar.ray(Vector3.ONE, Vector3.UP) == -1.0, "Miss")
	_expect(pillar.carve(Vector3.ZERO, 0.0) == 0 and pillar.carve(Vector3.ONE * 3, 1) == 0, "No-op")
	_geometry(pillar, PILLAR, 1)
	var notch: Vector3 = Vector3(0.35, 0, 0)
	var lost: int = pillar.carve(notch, 0.32)
	_expect(lost > 0 and pillar.count == original - lost, "Local loss")
	_expect(pillar.bearing > 0 and pillar.bearing < pillar.fraction, "Local weakening")
	_expect(pillar.carve(notch, 0.32) == 0, "Repeat hit")
	_geometry(pillar, PILLAR, 2)
	_expect(pillar.carve(Vector3.ZERO, 0.72) > 0 and pillar.bearing == 0 and pillar.fraction > 0.3, "Severed waist")
	_expect(pillar.ray(Vector3.ZERO, Vector3.RIGHT) == -1.0, "Passes through waist")
	_expect(pillar.ray(Vector3.ZERO, Vector3.UP) > 0.3, "Interior hit")
	_proxies(pillar, PILLAR, true)
	_geometry(pillar, PILLAR, 2)
	var remaining: int = pillar.count
	_expect(pillar.carve(Vector3.ZERO, 6) == remaining, "Full deletion")
	_expect(not pillar.count and pillar.fraction == 0.0 and pillar.bearing == 0.0, "Empty")
	_expect(pillar.mesh() == null and pillar.boxes().is_empty(), "No ghost surfaces or colliders")
	_expect(pillar.carve(Vector3.ZERO, 1) == 0 and pillar.ray(Vector3.ZERO, Vector3.UP) == -1.0, "No repeat hit")
	var slab: Volume = Volume.new(SLAB, 0.15)
	var task: int = WorkerThreadPool.add_task(_cut_worker.bind(slab))
	WorkerThreadPool.wait_for_task_completion(task)
	_geometry(slab, SLAB, 2)
	_proxies(slab, SLAB, true)
	_expect(slab.ray(Vector3.UP, Vector3.DOWN) == -1.0, "Floor opening")
	_expect(is_equal_approx(slab.ray(Vector3(2.5, 1, 0), Vector3.DOWN), 0.83), "Intact floor")
	for item: Vector3 in [Vector3(3.4, 2.05, 0.08), Vector3(0.075, 2.7, 0.13)]:
		var panel: Volume = Volume.new(item, 0.14)
		_expect(panel.carve(Vector3.ZERO, 0.43) > 0, "Thin member")
		_expect(panel.ray(Vector3.BACK, Vector3.FORWARD) < 0, "Thin member cut")
		_geometry(panel, item, 2)
		_proxies(panel, item, true)

func _cut_worker(solid: Volume) -> void:
	solid.carve(Vector3.ZERO, 1.12)
	solid.boxes()
	solid.prepare_mesh()

func _bench(size: Vector3, pitch: float, point: Vector3, radius: float) -> void:
	var sample_count: int = 32
	var totals: PackedInt64Array = PackedInt64Array([0, 0, 0, 0])
	for i: int in range(-2, sample_count):
		var start: int = Time.get_ticks_usec()
		var solid: Volume = Volume.new(size, pitch)
		solid.carve(point, radius)
		var carved: int = Time.get_ticks_usec()
		solid.boxes()
		var proxies: int = Time.get_ticks_usec()
		solid.prepare_mesh()
		var baked: int = Time.get_ticks_usec()
		solid.mesh()
		if i >= 0:
			totals[3] += Time.get_ticks_usec() - baked
			totals[2] += baked - proxies
			totals[1] += proxies - carved
			totals[0] += carved - start
	for i: int in totals.size():
		totals[i] = roundi(float(totals[i]) / sample_count)
	print(size, " mean us (init+carve, boxes, prepare, submit) ", totals)

func _initialize() -> void:
	_diagonal_gap()
	_exercise()
	_bench(PILLAR, 0.10, Vector3(0.23, 0, 0), 0.45)
	_bench(SLAB, 0.15, Vector3.ZERO, 1.12)
	_bench(SLAB, 0.15, Vector3(7.6, 0, 0), 8.0)
	_bench(Vector3(3.4, 2.05, 0.08), 0.14, Vector3.ZERO, 0.75)
	print("Voxel tests: ", _checks, " checks, ", _failed, " failures")
	quit(int(_failed > 0))
