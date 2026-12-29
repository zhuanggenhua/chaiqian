extends Node3D

const SUN_FROM: Vector3 = Vector3(-0.64, 0.92, -0.47)
const PAVING: Texture2D = preload("res://city/paving.res")
const LEAF: Texture2D = preload("res://city/leaf.res")
const WOOD: ArrayMesh = preload("res://city/trunk.res")
const CROWN: ArrayMesh = preload("res://city/crown.res")
const DISTRICT: ArrayMesh = preload("res://city/district.res")
const SKYLINE: ArrayMesh = preload("res://city/skyline.res")
const Works = preload("res://city/street_works.gd")
const PLOT_SIZE := Vector2(44, 32)

class StreetPart:
	var batch: MultiMesh
	var poses: Array[Transform3D]
	var feet: Array[Transform3D]
	var hidden: Array[bool] = []

var _props: Array[StreetPart] = []
var _last_eye: Vector3 = Vector3.INF
var _low_view: bool = false
var _perimeter: MeshInstance3D
var _frontage: MeshInstance3D
var _roadsigns: MeshInstance3D
var _plot: MeshInstance3D
@onready var _cannon: Node3D = get_node_or_null("../Cannon")

func _ready() -> void:
	_light()
	var district: ShaderMaterial = ShaderMaterial.new()
	district.shader = preload("res://city/district.gdshader")
	district.set_shader_parameter("scan", PAVING)
	_mesh("Neighbourhood", DISTRICT, district, true)
	_mesh("Skyline", SKYLINE, district, false)
	var road: ShaderMaterial = ShaderMaterial.new()
	road.shader = preload("res://city/ground.gdshader")
	road.set_shader_parameter("scan", PAVING)
	_mesh("Ground", _surroundings(), road, false)
	var plane := PlaneMesh.new()
	plane.size = PLOT_SIZE
	_plot = _mesh("WorkPlot", plane, road, false)
	_verges()
	var works: Works = Works.new()
	var finish: ShaderMaterial = ShaderMaterial.new()
	finish.shader = preload("res://city/street_works.gdshader")
	finish.set_shader_parameter("scan", PAVING)
	_perimeter = _mesh("SiteBoundary", works.perimeter(), finish, true)
	_frontage = _mesh("StreetFront", works.frontage(), finish, true)
	_roadsigns = _mesh("Wayfinding", works.roadsigns(), finish, true)
	if _cannon:
		_cannon.visibility_changed.connect(_open_access)
	_open_access()

# Give the work plot and its replacement slab identical edges and a single
# owner. The eight outer rectangles share vertices, including at the corners.
func _surroundings() -> ArrayMesh:
	var half_size := PLOT_SIZE * 0.5
	var xs := [-800.0, -half_size.x, half_size.x, 800.0]
	var zs := [-800.0, -half_size.y, half_size.y, 800.0]
	var points := PackedVector3Array()
	var normals := PackedVector3Array()
	var indices := PackedInt32Array()
	for z: int in 4:
		for x: int in 4:
			points.append(Vector3(xs[x], 0.0, zs[z]))
			normals.append(Vector3.UP)
			if x == 3 or z == 3 or (x == 1 and z == 1): continue
			var i := z * 4 + x
			indices.append_array(PackedInt32Array([i, i+1, i+5, i, i+5, i+4]))
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = points
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_INDEX] = indices
	var ground := ArrayMesh.new()
	ground.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return ground

var _campus := 0
var _yards: Array[Rect2] = []
var _plots_changed := false

func set_campus(layout: int,pitch: float,side: float) -> void:
	_campus = layout
	var surface := $Ground.material_override as ShaderMaterial
	surface.set_shader_parameter("campus", Vector3(layout,pitch,side))
	_yards.clear()
	if layout:
		var width := 19.5 if layout==2 else side-3.
		_yards.append(Rect2(-width, -pitch*(2. if layout==2 else 1.)-16., 2.*width, pitch*(2. if layout==2 else 1.)+32.))
		if layout==1: _yards.append(Rect2(side-17.,-18.,34.,36.))
	_plots_changed = true
	_last_eye = Vector3.INF
	_process(0.)

var _village := false
var _renewed := false

func set_renewed(on: bool) -> void:
	_renewed = on
	_plot.visible = not on
	_last_eye = Vector3.INF
	_process(0.)

func set_village(enabled: bool) -> void:
	if _village==enabled: return
	_village = enabled
	var light_dir := Vector3(-.28,1.,.79) if enabled else SUN_FROM
	$Sun.position = light_dir*180.
	$Sun.look_at(Vector3.ZERO)
	$Daylight.environment.sky.sky_material.set_shader_parameter("daylight",light_dir.normalized())
	_last_eye = Vector3.INF
	_process(0.)

func _open_access() -> void:
	# Keep the whole deployment pad and the first ground bounce unobstructed.
	_frontage.visible = _perimeter.visible and not (_cannon and _cannon.visible) \
			and (_last_eye == Vector3.INF or not Works.blocks_front(_last_eye))

func _mesh(label: String, mesh: Mesh, material: Material, casts: bool) -> MeshInstance3D:
	var item: MeshInstance3D = MeshInstance3D.new()
	item.name = label
	item.mesh = mesh
	item.material_override = material
	if not casts:
		item.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(item)
	return item

func _noise() -> ImageTexture:
	var texels: PackedByteArray = []
	texels.resize(256 * 256)
	var state: int = 4821
	for i: int in texels.size():
		state = (1664525 * state + 1013904223) & 0xffffffff
		texels[i] = state >> 24
	var image: Image = Image.create_from_data(256, 256, false, Image.FORMAT_R8, texels)
	image.generate_mipmaps()
	return ImageTexture.create_from_image(image)

func _light() -> void:
	var cloud: ShaderMaterial = ShaderMaterial.new()
	cloud.shader = preload("res://city/day.gdshader")
	cloud.set_shader_parameter("field", _noise())
	cloud.set_shader_parameter("daylight", SUN_FROM.normalized())
	var sky: Sky = Sky.new()
	sky.sky_material = cloud
	sky.radiance_size = Sky.RADIANCE_SIZE_256
	sky.process_mode = Sky.PROCESS_MODE_QUALITY
	var env: Environment = Environment.new()
	env.background_mode = Environment.BG_SKY
	env.sky = sky
	env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	env.ambient_light_sky_contribution = 0.74
	env.ambient_light_color = Color("#e0e5eb")
	env.ambient_light_energy = 0.62
	env.tonemap_mode = Environment.TONE_MAPPER_ACES
	env.tonemap_exposure = 1.0
	env.tonemap_white = 4.0
	var desktop: bool = RenderingServer.get_current_rendering_method() == "forward_plus"
	if desktop:
		env.ssao_enabled = true
		env.ssao_radius = 1.60
		env.ssao_intensity = 1.78
		env.ssao_power = 1.35
		env.ssao_light_affect = 0.40
	env.fog_enabled = true
	env.fog_mode = Environment.FOG_MODE_DEPTH
	env.fog_light_color = Color("#d1dce6")
	env.fog_light_energy = 0.95
	env.fog_depth_begin = 91.0
	env.fog_depth_end = 796.0
	env.fog_depth_curve = 1.43
	env.fog_density = 1.0
	env.fog_sky_affect = 0.0
	var atmosphere: WorldEnvironment = WorldEnvironment.new()
	atmosphere.name = "Daylight"
	atmosphere.environment = env
	add_child(atmosphere)
	var sun: DirectionalLight3D = DirectionalLight3D.new()
	sun.name = "Sun"
	sun.light_color = Color("#fff1e0")
	sun.light_energy = 1.82
	sun.position = SUN_FROM * 180.0
	sun.directional_shadow_mode = DirectionalLight3D.SHADOW_PARALLEL_2_SPLITS
	sun.directional_shadow_max_distance = 188.0
	sun.directional_shadow_split_1 = 0.60
	sun.directional_shadow_blend_splits = true
	sun.shadow_bias = 0.027
	sun.shadow_normal_bias = 0.67
	sun.shadow_enabled = desktop
	add_child(sun)
	sun.look_at(Vector3.ZERO)

func _instances(label: String, mesh: Mesh, mat: Material, poses: Array[Transform3D],
		feet: Array[Transform3D] = []) -> void:
	var batch: MultiMesh = MultiMesh.new()
	batch.transform_format = MultiMesh.TRANSFORM_3D
	batch.mesh = mesh
	batch.instance_count = poses.size()
	for i: int in poses.size():
		batch.set_instance_transform(i, poses[i])
	var group: MultiMeshInstance3D = MultiMeshInstance3D.new()
	group.name = label
	group.multimesh = batch
	group.material_override = mat
	add_child(group)
	var part: StreetPart = StreetPart.new()
	part.batch = batch
	part.poses = poses
	part.feet = feet if not feet.is_empty() else poses
	part.hidden.resize(poses.size())
	_props.append(part)

# Only a low, distant orbit can put a tree or a streetlight between the
# camera and the building. Move just the obstructing instances below grade.
func _process(_delta: float) -> void:
	var camera: Camera3D = get_viewport().get_camera_3d()
	if not camera:
		return
	var eye: Vector3 = camera.global_position
	if _last_eye.distance_squared_to(eye) < 0.04:
		return
	_last_eye = eye
	var axis: Vector2 = Vector2(eye.x, eye.z)
	var distance_xz: float = maxf(axis.length(), 1.0)
	# At grade the fences can cross the line of sight to the ground floor.
	# Keep the camera free to move within the parcel, including after a fall.
	_perimeter.visible = not _renewed and not _village and not _campus and not Works.blocks_perimeter(eye)
	_open_access()
	_roadsigns.visible = not _renewed and not _campus and not _village and (absf(eye.x) < 31.0 or eye.y > maxf(10.0, (absf(eye.x) - 13.0) * .54))
	var low: bool = distance_xz > 46.0 and eye.y * 50.0 < 15.0 * distance_xz
	if not low and not _low_view and not _plots_changed:
		return
	_plots_changed = false
	_low_view = low
	axis /= distance_xz
	for part: StreetPart in _props:
		for i: int in part.poses.size():
			var foot: Vector3 = part.feet[i].origin
			var point: Vector2 = Vector2(foot.x, foot.z)
			var along: float = point.dot(axis)
			var width: float = 7.0 + 18.0 * maxf(0.0, 1.0 - along / distance_xz)
			var hidden: bool = low and along > 39.0 and along < distance_xz + 7.0 \
					and absf(point.cross(axis)) < width and eye.y * (along - 7.0) < 14.0 * distance_xz
			for yard in _yards:
				if yard.has_point(point): hidden = true
			if hidden != part.hidden[i]:
				var pose: Transform3D = part.poses[i]
				if hidden:
					pose.origin.y -= 50.0
				part.batch.set_instance_transform(i, pose)
				part.hidden[i] = hidden

func _verges() -> void:
	var trees: Array[Transform3D] = []
	var posts: Array[Transform3D] = []
	var fixtures: Array[Transform3D] = []
	var braces: Array[Transform3D] = []
	for bank: int in 4:
		var edge: Basis = Basis(Vector3.UP, bank * PI * 0.5)
		for x: int in [-72, -59, -47, -18, -6, 7, 17, 48, 60, 73]:
			var n: int = trees.size()
			var size: float = 0.94 + 0.16 * sin(14.157 * n)
			var tree: Basis = Basis(Vector3.UP, n * 2.39996).scaled(Vector3.ONE * size)
			trees.append(Transform3D(tree, edge * Vector3(x, -0.03, 63 + sin(n * 1.36) * 5.0)))
		for x: int in [-61, -15, 18, 64]:
			var foot: Vector3 = Vector3(x, 0, 84.6)
			posts.append(Transform3D(edge, edge * (foot + Vector3.UP * 4.94)))
			var arm: Basis = edge * Basis(Vector3.RIGHT, 1.41)
			braces.append(Transform3D(arm, edge * (foot + Vector3(0, 9.85, 0.91))))
			fixtures.append(Transform3D(edge, edge * (foot + Vector3(0, 10.0, 2.09))))
	var bark: StandardMaterial3D = StandardMaterial3D.new()
	bark.albedo_color = Color("#615041")
	bark.vertex_color_use_as_albedo = true
	bark.roughness = 0.93
	_instances("Bark", WOOD, bark, trees)
	var foliage: StandardMaterial3D = StandardMaterial3D.new()
	foliage.albedo_texture = LEAF
	foliage.vertex_color_use_as_albedo = true
	foliage.albedo_color = Color("#e3ecda")
	foliage.cull_mode = BaseMaterial3D.CULL_DISABLED
	foliage.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA_SCISSOR
	foliage.alpha_scissor_threshold = 0.32
	foliage.roughness = 0.85
	_instances("Leaves", CROWN, foliage, trees)
	var metal: StandardMaterial3D = StandardMaterial3D.new()
	metal.albedo_color = Color("#566069")
	metal.roughness = 0.56
	metal.metallic = 0.42
	var post: CylinderMesh = CylinderMesh.new()
	post.bottom_radius = 0.114
	post.top_radius = 0.078
	post.radial_segments = 8
	post.height = 9.84
	_instances("LampPosts", post, metal, posts)
	var tube: CylinderMesh = CylinderMesh.new()
	tube.bottom_radius = 0.058
	tube.top_radius = 0.05
	tube.radial_segments = 8
	tube.height = 1.91
	_instances("LampArms", tube, metal, braces, posts)
	var housing: BoxMesh = BoxMesh.new()
	housing.size = Vector3(0.53, 0.20, 1.29)
	_instances("StreetLights", housing, metal, fixtures, posts)
	_parked()

func _parked() -> void:
	var enamel: ShaderMaterial = ShaderMaterial.new()
	enamel.shader = preload("res://city/paint.gdshader")
	var poses: Array[Transform3D] = []
	for bank: int in 4:
		var edge: Basis = Basis(Vector3.UP, bank * PI * 0.5)
		for x: int in [-64, -55, 51, 60, 69]:
			if (x - bank) % 3 == 0:
				continue
			var yaw: float = PI if x < 0 else 0.0
			var at: Vector3 = Vector3(x, 0.01, 38.0 if x < 0 else 86.9)
			poses.append(Transform3D(edge * Basis(Vector3.UP, yaw), edge * at))
	_instances("Parking", preload("res://city/parked.res"), enamel, poses)
