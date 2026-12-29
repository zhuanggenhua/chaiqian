extends "res://tests/bed_replay.gd"
## Set CQ_REPLAY_BED to the existing captured bed.bin in the project's
## test directory. Run --headless --script res://tests/bed_native_export.gd.
## Writes a little-endian fixture for native/tests/jolt_replay.cpp next to it.
## Share the production replay's validation and exception semantics.

var nonunit := 0

func _vec(file: FileAccess, v: Vector3) -> void:
	file.store_float(v.x)
	file.store_float(v.y)
	file.store_float(v.z)

func _rigid(file: FileAccess, t: Transform3D) -> void:
	_vec(file, t.origin)
	var q := t.basis.orthonormalized().get_rotation_quaternion()
	for component in [q.x, q.y, q.z, q.w]:
		file.store_float(component)

func _run() -> void:
	var data := _read_bed()
	if data.is_empty():
		quit(1)
		return
	var source := OS.get_environment("CQ_REPLAY_BED").simplify_path()
	var path := source.get_base_dir().path_join("bed_jolt.bin")
	if source.to_lower()==path.to_lower():
		push_error("Refusing to overwrite the source fixture")
		quit(1)
		return
	var ids := {}
	for i in data.size(): ids[data[i][18]] = i
	var file := FileAccess.open(path,FileAccess.WRITE)
	if not file:
		push_error("Cannot create native replay fixture")
		quit(1)
		return
	file.store_buffer("CQJ1".to_ascii_buffer())
	file.store_32(data.size())
	var ld: float = ProjectSettings.get_setting("physics/3d/default_linear_damp")
	var ad: float = ProjectSettings.get_setting("physics/3d/default_angular_damp")
	var margin: float = ProjectSettings.get_setting("physics/jolt_physics_3d/collisions/collision_margin_fraction")
	for x in [ld,ad,margin,BoxShape3D.new().margin]:
		file.store_float(x)
	var moving := 0
	var decks := 0
	var exceptions := 0
	var omitted := 0
	for row: Array in data:
		var flags := int(row[0]) | (int(row[1])<<1) | (int(row[10])<<2) | (int(row[15])<<3)
		if row[11]>0: flags |= 16
		if not row[1]:
			moving += 1
			if row[0]: decks += 1
		file.store_32(flags)
		file.store_float(row[2])
		_rigid(file,row[3])
		_vec(file,row[4])
		_vec(file,row[5])
		file.store_float(row[6]+(ld if row[8]==0 else 0.))
		file.store_float(row[7]+(ad if row[9]==0 else 0.))
		file.store_float(row[12])
		file.store_float(row[13])
		_vec(file,row[16])
		_vec(file,row[17])
		file.store_32(row[14].size())
		for box: Array in row[14]:
			var t: Transform3D = row[3]
			t.origin = Vector3.ZERO
			t.basis = Basis.from_scale(t.basis.get_scale())
			t = t * box[0]
			_rigid(file,t)
			var scale := t.basis.get_scale().abs()
			if not scale.is_equal_approx(Vector3.ONE): nonunit += 1
			_vec(file,box[1]*.5)
			_vec(file,scale)
			file.store_float(box[2])
			count += 1
		var excluded: Array[int] = []
		for id in row[19]:
			if ids.has(id): excluded.append(ids[id])
			else: omitted += 1
		file.store_32(excluded.size())
		for i in excluded: file.store_32(i)
		exceptions += excluded.size()
	file.flush()
	var status := file.get_error()
	file.close()
	if status!=OK: push_error("Incomplete native replay fixture")
	print("BED_EXPORT bodies=",data.size()," live=",moving," decks=",decks,
		" boxes=",count," scaled=",nonunit," exception_links=",exceptions," omitted_links=",omitted,
		" linear=",ld," angular=",ad," margin_fraction=",margin," path=",path)
	quit(int(status!=OK))
