extends RefCounted
## Survey coordinates are metres. One opaque surface per construction phase.
const FINISH = preload("res://renewal/finish.gdshader")
const PAVING = preload("res://city/paving.res")
const WOOD = preload("res://city/trunk.res")
const CANOPY = preload("res://city/crown.res")
const LEAF = preload("res://city/leaf.res")
const SURFACES := ["paint","steel","concrete","asphalt","glass","rubber","wood","light","tile","brick","foliage","clear"]
class Batch:
	var pos := PackedVector3Array()
	var norm := PackedVector3Array()
	var tint := PackedColorArray()
	var ids := PackedInt32Array()
	func face(a: Vector3,b: Vector3,c: Vector3,d: Vector3,col: Color) -> void:
		var i := pos.size()
		var normal := (c-a).cross(b-a).normalized()
		if normal.is_zero_approx(): normal = (d-a).cross(c-a).normalized()
		pos.append(a)
		pos.append(b)
		pos.append(c)
		pos.append(d)
		for j in 4:
			norm.append(normal)
			tint.append(col)
		ids.append(i)
		ids.append(i+1)
		ids.append(i+2)
		ids.append(i)
		ids.append(i+2)
		ids.append(i+3)
	func bake(root: Node3D,mat: Material) -> void:
		if not pos: return
		var arrays := []
		arrays.resize(Mesh.ARRAY_MAX)
		arrays[Mesh.ARRAY_VERTEX] = pos
		arrays[Mesh.ARRAY_NORMAL] = norm
		arrays[Mesh.ARRAY_COLOR] = tint
		arrays[Mesh.ARRAY_INDEX] = ids
		var mesh := ArrayMesh.new()
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES,arrays)
		var part := MeshInstance3D.new()
		part.mesh = mesh
		part.set_meta("construction",mat is ShaderMaterial)
		part.material_override = mat
		part.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_DOUBLE_SIDED
		root.add_child(part)
var root := Node3D.new()
var groups := {}
var _batches := {}
var _slot := 0
var _font: Font
var _cache := {}
var _trunk: StandardMaterial3D
var _leaves: StandardMaterial3D
func _init(font: Font=null) -> void:
	_font = font
	phase(0)
func phase(index: int) -> void:
	_slot = index
	if groups.has(index): return
	var node := Node3D.new()
	node.name = "Assembly%d"%index
	groups[index] = node
	root.add_child(node)
	_batches[index] = [Batch.new(),Batch.new()]
func prop(node: Node3D) -> void:
	groups[_slot].add_child(node)
func _color(hex: String,mat: String) -> Color:
	var key := hex+mat
	if _cache.has(key): return _cache[key]
	var tint := Color.from_string(hex,Color.WHITE)
	tint.a = maxi(0,SURFACES.find(mat))/255.
	_cache[key] = tint
	return tint
func quad(a: Vector3,b: Vector3,c: Vector3,d: Vector3,hex: String,mat: String="paint") -> void:
	_batches[_slot][int(mat=="clear")].face(a,b,c,d,_color(hex,mat))
func _block(p: Vector3,x: Vector3,y: Vector3,z: Vector3,hex: String,mat: String) -> void:
	var b: Batch = _batches[_slot][int(mat=="clear")]
	var t := _color(hex,mat)
	var l := p-x
	var r := p+x
	b.face(l-y+z,l+y+z,r+y+z,r-y+z,t)
	b.face(r-y-z,r+y-z,l+y-z,l-y-z,t)
	b.face(l-y-z,l+y-z,l+y+z,l-y+z,t)
	b.face(r-y+z,r+y+z,r+y-z,r-y-z,t)
	b.face(l+y+z,l+y-z,r+y-z,r+y+z,t)
	b.face(l-y-z,l-y+z,r-y+z,r-y-z,t)
func box(center: Vector3,size: Vector3,hex: String,mat: String="paint",rotation:=Vector3.ZERO) -> void:
	var b := Basis.from_euler(rotation)
	_block(center,b.x*size.x*.5,b.y*size.y*.5,b.z*size.z*.5,hex,mat)
func beam(a: Vector3,b: Vector3,width: float,depth: float,hex: String,mat: String="steel") -> void:
	var z := (b-a).normalized()
	if z.is_zero_approx(): return
	var x := (Vector3.BACK if absf(z.y)>.995 else Vector3.UP).cross(z).normalized()
	_block((a+b)*.5,x*(width*.5),z.cross(x)*(depth*.5),(b-a)*.5,hex,mat)
func tube(a: Vector3,b: Vector3,radius: float,hex: String,mat: String="steel",sides:=12) -> void:
	var z := (b-a).normalized()
	if z.is_zero_approx() or radius==0: return
	var x := (Vector3.BACK if absf(z.y)>.995 else Vector3.UP).cross(z).normalized()*radius
	var y := z.cross(x)
	var t := _color(hex,mat)
	var batch: Batch = _batches[_slot][int(mat=="clear")]
	var u := x
	for j in range(1,sides+1):
		var s := TAU*j/sides
		var v := x*cos(s)+y*sin(s)
		batch.face(a+u,b+u,b+v,a+v,t)
		batch.face(a,a+u,a+v,a,t)
		batch.face(b,b+v,b+u,b,t)
		u = v
func ball(center: Vector3,radii: Vector3,hex: String,mat: String="paint") -> void:
	var b: Batch = _batches[_slot][int(mat=="clear")]
	var col := _color(hex,mat)
	var last := PackedVector3Array()
	for j in 9:
		var p := PI*(j/8.-.5)
		var row := PackedVector3Array()
		for i in 13:
			var angle := TAU*i/12.
			row.append(center+radii*Vector3(cos(angle)*cos(p),sin(p),sin(angle)*cos(p)))
			if j and i: b.face(last[i-1],last[i],row[i],row[i-1],col)
		last = row
func sign(text: String,center: Vector3,height: float,hex: String="ffffff",yaw: float=0.) -> void:
	var label := Label3D.new()
	if _font: label.font = _font
	label.font_size = 72
	label.pixel_size = height/68.
	label.text = text
	label.outline_size = 0
	label.modulate = Color.from_string(hex,Color.WHITE)
	label.position = center+Basis(Vector3.UP,yaw).z*.008
	label.rotation.y = yaw
	label.alpha_cut = Label3D.ALPHA_CUT_DISABLED
	label.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC
	label.double_sided = false
	label.render_priority = 1
	prop(label)
func tree(pos: Vector3,height: float) -> void:
	if not _leaves:
		_trunk = StandardMaterial3D.new()
		_trunk.albedo_color = Color("#665445")
		_trunk.vertex_color_use_as_albedo = true
		_leaves = StandardMaterial3D.new()
		_leaves.albedo_texture = LEAF
		_leaves.vertex_color_use_as_albedo = true
		_leaves.albedo_color = Color("#d7e5be")
		_leaves.cull_mode = BaseMaterial3D.CULL_DISABLED
		_leaves.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA_SCISSOR
		_leaves.alpha_scissor_threshold = .33
	var size := height/maxf(.1,CANOPY.get_aabb().end.y)
	for i in 2:
		var part := MeshInstance3D.new()
		part.mesh = CANOPY if i else WOOD
		part.material_override = _leaves if i else _trunk
		part.transform = Transform3D(Basis(Vector3.UP,pos.x*1.53+pos.z).scaled(Vector3.ONE*size),pos)
		prop(part)
func finish() -> Node3D:
	var main := ShaderMaterial.new()
	main.shader = FINISH
	main.set_shader_parameter("scan",PAVING)
	var clear := StandardMaterial3D.new()
	clear.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	clear.cull_mode = BaseMaterial3D.CULL_DISABLED
	clear.albedo_color = Color(.46,.73,.82,.26)
	clear.roughness = .12
	for i in _batches:
		_batches[i][0].bake(groups[i],main)
		_batches[i][1].bake(groups[i],clear)
	_batches.clear()
	return root
