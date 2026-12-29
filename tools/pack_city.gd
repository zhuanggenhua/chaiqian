extends SceneTree

# Called by export_city.py. The temporary stream contains numeric arrays
# only. No editor imports or external textures are required at runtime.
func _read(file: FileAccess, n: int, template: Variant, stride: int) -> Variant:
	var buffer: PackedByteArray = var_to_bytes(template)
	buffer.encode_u32(4, n)
	buffer.append_array(file.get_buffer(n * stride))
	return bytes_to_var(buffer)

func _write(asset: Resource, title: String) -> bool:
	var path: String = "res://city/" + title + ".res"
	return ResourceSaver.save(asset, path, ResourceSaver.FLAG_COMPRESS) == OK

func _initialize() -> void:
	var file: FileAccess = FileAccess.open(OS.get_cmdline_user_args()[0], FileAccess.READ)
	if not file:
		quit(1)
		return
	for label: String in ["district", "skyline", "trunk", "crown", "parked"]:
		var n: int = file.get_32()
		var count: int = file.get_32()
		var arrays: Array = []
		arrays.resize(Mesh.ARRAY_MAX)
		arrays[Mesh.ARRAY_VERTEX] = _read(file, n, PackedVector3Array(), 12)
		arrays[Mesh.ARRAY_NORMAL] = _read(file, n, PackedVector3Array(), 12)
		arrays[Mesh.ARRAY_COLOR] = _read(file, n, PackedColorArray(), 16)
		arrays[Mesh.ARRAY_TEX_UV] = _read(file, n, PackedVector2Array(), 8)
		if label == "district" or label == "skyline":
			arrays[Mesh.ARRAY_TEX_UV2] = _read(file, n, PackedVector2Array(), 8)
		arrays[Mesh.ARRAY_INDEX] = _read(file, count, PackedInt32Array(), 4)
		var mesh: ArrayMesh = ArrayMesh.new()
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
		if mesh.get_surface_count() != 1 or not _write(mesh, label):
			quit(1)
			return
	if file.get_position() != file.get_length():
		quit(1)
		return
	file.close()
	var sources: Dictionary = {"leaf": "gz-lab/avenue/Leaf.png", "paving": "src/surfaces/paving.webp"}
	for label: String in sources:
		var path: String = ProjectSettings.globalize_path("res://").path_join("../three/" + str(sources[label]))
		var image: Image = Image.load_from_file(path)
		if not image:
			quit(1)
			return
		var limit: int = 512 if label == "paving" else 1024
		if image.get_width() > limit:
			image.resize(limit, limit, Image.INTERPOLATE_LANCZOS)
		image.generate_mipmaps()
		var texture: PortableCompressedTexture2D = PortableCompressedTexture2D.new()
		texture.keep_compressed_buffer = true
		texture.create_from_image(image, PortableCompressedTexture2D.COMPRESSION_MODE_LOSSY, false, 0.88)
		if not _write(texture, label):
			quit(1)
			return
	quit()
