extends Node3D
## World-space dust, ejecta and sound. Adapted from three/src/avenue-impact.js
## and impact.js. Decorative shards never participate in structural collision.

const NOISE = preload("res://fx/turbulence.png")
const DUST_SHADER = preload("res://fx/plume.gdshader")
const CHIP_SHADER = preload("res://fx/debris.gdshader")
const BOOM = preload("res://fx/explode.ogg")
const BREAK = preload("res://fx/collapse.ogg")
const SLAB = preload("res://fx/collapseB.ogg")
const GRIT = preload("res://fx/rattle.ogg")
const CLOUD_CAP := 176
const CHIP_CAP := 192
const REST_CAP := 38
enum Kind { FIRE, JET, SKIRT, CREST, CEMENT }
enum Ejecta { MIXED, GLASS, CONCRETE, STEEL }

class Cloud:
	var origin: Vector3
	var speed: Vector3
	var width: float
	var life: float
	var age: float
	var alpha: float
	var seed: float
	var kind: int
	var depth: float
	var pose: Transform3D

class Chip:
	var p: Vector3
	var speed: Vector3
	var axis: Vector3
	var spin: float
	var rotation: Basis
	var size: Vector3
	var tint: Color
	var glow: float
	var spark := false
	var rest := 0.0

var _rng := RandomNumberGenerator.new()
var _clouds: Array[Cloud] = []
var _cloud_kernel
var _cloud_rows := PackedVector3Array()
var _chips: Array[Chip] = []
var _plumes: MultiMeshInstance3D
var _rubble: MultiMeshInstance3D
var _light: OmniLight3D
var _voices: Array[AudioStreamPlayer3D] = []
var _sites: Array[Vector4] = []
var _clock := 0.0
var _flash := 0.0
var _flash_duration := 0.22
var _energy := 0.0
var _reserve := 22.0
var _ground_credit := 4.0
var _next_crack := 0.0
var _next_boom := 0.0
var _next_grit := 0.0
var _next_ball_sound := 0.0
var _impact_credit := 6.0
var _break_credit := Vector3(3., 3., 2.)
var _moving := false

func _ready() -> void:
	_cloud_kernel = preload("res://office/native_frame.gd").create()
	if _cloud_kernel: _cloud_rows.resize(1+ceili(CLOUD_CAP*16./3.))
	top_level = true
	global_transform = Transform3D.IDENTITY
	_plumes = _batch(_cloud_hull(), DUST_SHADER, CLOUD_CAP, false)
	_rubble = _batch(_shard(), CHIP_SHADER, CHIP_CAP, true)
	_light = OmniLight3D.new()
	_light.light_color = Color("#ffbd79")
	_light.shadow_enabled = false
	_light.visible = false
	add_child(_light)
	for i in 8:
		var voice := AudioStreamPlayer3D.new()
		voice.unit_size = 46.0
		voice.max_distance = 240.0
		voice.max_db = -4.0
		add_child(voice)
		_voices.append(voice)
	clear_all()

# Circumscribe the unit disk so no ray inside the volume is clipped.
# Vertices at 45, 135, 225 and 315 degrees also allow the near-eye
# fallback in the shader to expand the very same mesh to a full square.
func _cloud_hull() -> ArrayMesh:
	const SIDES := 12
	var vertices := PackedVector3Array()
	var uv := PackedVector2Array()
	var indices := PackedInt32Array()
	var radius := .5 / cos(PI / SIDES)
	for i in SIDES:
		var point := Vector2.from_angle((i+.5)*TAU/SIDES)*radius
		vertices.append(Vector3(point.x, point.y, 0.))
		uv.append(Vector2(.5+point.x, .5-point.y))
		if i>=2: indices.append_array(PackedInt32Array([0,i,i-1]))
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = vertices
	arrays[Mesh.ARRAY_TEX_UV] = uv
	arrays[Mesh.ARRAY_INDEX] = indices
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return mesh

func _batch(mesh: Mesh, shader: Shader, cap: int, shadows: bool) -> MultiMeshInstance3D:
	var material := ShaderMaterial.new()
	material.shader = shader
	material.set_shader_parameter(&"turbulence", NOISE)
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_custom_data = true
	mm.mesh = mesh
	mm.instance_count = cap
	mm.visible_instance_count = 0
	mm.custom_aabb = AABB(Vector3(-160, -8, -160), Vector3(320, 150, 320))
	var node := MultiMeshInstance3D.new()
	node.multimesh = mm
	node.material_override = material
	if not shadows:
		node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(node)
	return node

func prime_draws(parent: Node3D) -> void:
	for src: MultiMeshInstance3D in [_plumes,_rubble]:
		var sample := MultiMeshInstance3D.new()
		sample.multimesh = src.multimesh.duplicate()
		sample.material_override = src.material_override
		sample.cast_shadow = src.cast_shadow
		sample.multimesh.set_instance_transform(0,Transform3D.IDENTITY)
		sample.multimesh.visible_instance_count = 1
		parent.add_child(sample)

func _shard() -> ArrayMesh:
	# Irregular chipped perimeter with oblique broken ends. Flat normals
	# keep small changes in orientation legible through the dust.
	var ring := PackedVector3Array([
		Vector3(-0.52, -0.17, -0.13), Vector3(-0.23, 0.13, -0.49),
		Vector3(0.36, -0.05, -0.38), Vector3(0.48, 0.16, 0.23),
		Vector3(0.06, -0.18, 0.45), Vector3(-0.44, 0.11, 0.34)])
	var surface := SurfaceTool.new()
	surface.begin(Mesh.PRIMITIVE_TRIANGLES)
	for i in ring.size():
		var a := ring[i]
		var b := ring[(i + 1) % ring.size()]
		surface.add_vertex(a)
		surface.add_vertex(b)
		surface.add_vertex(Vector3(-0.11, 0.42, 0.18))
		surface.add_vertex(b)
		surface.add_vertex(a)
		surface.add_vertex(Vector3(0.25, -0.49, -0.09))
	surface.generate_normals()
	return surface.commit()

func clear_all() -> void:
	_rng.seed = 4400
	_clouds.clear()
	_chips.clear()
	_sites.clear()
	_clock = 0.0
	_moving = false
	_flash = 0.0
	_next_crack = 0.0
	_next_boom = 0.0
	_next_grit = 0.0
	_next_ball_sound = 0.0
	_impact_credit = 6.0
	_break_credit = Vector3(3., 3., 2.)
	_reserve = 22.0
	_ground_credit = 4.0
	_light.visible = false
	_rubble.visible = false
	_plumes.visible = false
	_rubble.multimesh.visible_instance_count = 0
	_plumes.multimesh.visible_instance_count = 0
	for voice in _voices:
		voice.stop()
		voice.stream = null

# Test shutdown only, after the last measured frame. A normal retry uses
# clear_all() and keeps its voice pool. During shutdown, retire the pool
# before yielding so a late contact cannot allocate a new playback.
func drain_for_exit() -> void:
	var playbacks: Array[int] = []
	for voice in _voices:
		if voice.has_stream_playback():
			playbacks.append(voice.get_stream_playback().get_instance_id())
	clear_all()
	for voice in _voices: voice.queue_free()
	_voices.clear()
	# stop() schedules a fade on the audio thread. A fixed-fps simulation
	# timer can expire before the driver mixes even one buffer.
	var started := Time.get_ticks_usec()
	var settle := started+ceili(1e6*maxf(.16,AudioServer.get_output_latency()+.1))
	while true:
		await get_tree().process_frame
		var now := Time.get_ticks_usec()
		if now<settle: continue
		while playbacks and not is_instance_id_valid(playbacks.back()): playbacks.pop_back()
		if not playbacks: return
		if now>settle+1000000:
			push_error("Impact audio playback still live after mixer shutdown")
			return

func _play(cue: AudioStream, at: Vector3, db: float, priority := false) -> void:
	# Reserve two voices for player detonations even during a collapse.
	var selected: AudioStreamPlayer3D
	for i in range(0 if cue == BOOM else 2, _voices.size()):
		var voice := _voices[i]
		if not voice.playing:
			selected = voice
			break
		# A long trailing rumble must not swallow the next shot.
		if priority and (not selected or voice.get_playback_position() > selected.get_playback_position()):
			selected = voice
	if selected:
		selected.stream = cue
		selected.position = at
		selected.volume_db = db
		selected.play()

var courtyard := false

func _puff(kind: int, p: Vector3, v: Vector3, width: float, life: float, alpha: float, delay: float) -> void:
	# In a narrow courtyard the camera is close to the pressure front.
	# Shorten the wake and keep the dust at the foot of the falling bays.
	if courtyard and kind in [Kind.CREST,Kind.SKIRT,Kind.CEMENT]:
		width *= .62
		life *= .72
		v *= .58
		alpha *= .68 if kind==Kind.CREST else .84
	var c: Cloud
	if _clouds.size() == CLOUD_CAP:
		c = _clouds.front()
		for old in _clouds:
			if old.age / old.life > c.age / c.life:
				c = old
	else:
		c = Cloud.new()
		_clouds.append(c)
	c.origin = p
	c.speed = v
	c.width = width
	c.life = life
	c.age = -delay
	c.alpha = alpha
	c.kind = kind
	c.seed = _rng.randf()

func _flash_at(at: Vector3, reach: float, energy: float, duration: float) -> void:
	_light.position = at
	_light.omni_range = reach
	_energy = energy
	_light.light_energy = _energy
	_light.visible = true
	_flash_duration = duration
	_flash = duration

func cannon_fire(at: Vector3, direction: Vector3, power: float) -> void:
	var w := clampf(power, 0.0, 1.0)
	var n := direction.normalized() if not direction.is_zero_approx() else Vector3.UP
	var across := n.cross(Vector3.BACK if absf(n.y) > 0.92 else Vector3.UP).normalized()
	var p := at + n * .18
	_flash_at(p + n * .57, 4.6 + 3.0*w, 12.0 + 24.0*w, .125)
	_play(BOOM, p, -12.0 + 4.0*w, true)
	# Short hot core, then expanding gas. All origins stay at the firing pose
	# when the articulated barrel recoils or aims elsewhere.
	_puff(Kind.FIRE, p, n * (6.0 + 4.0*w), 2.1 + w, .145, 1., 0.)
	_puff(Kind.FIRE, p + n*.57, n * (10.0 + 7.0*w), 1.3 + .7*w, .105, .94, .018)
	_puff(Kind.JET, p, n * (6.0 + 5.0*w), 1.3 + .5*w, .52, .73, .038)
	for i in 3:
		var wing := across.rotated(n, TAU*i/3.0 + .34)
		_puff(Kind.CEMENT, p + wing*.32, (n*2.5 + wing*1.9)*(1.0+w),
			1.72 + 1.25*w, .86 + .33*w, .54, .052 + i*.023)
	for i in int(6 + 6*w):
		if _chips.size() == CHIP_CAP:
			_chips.pop_front()
		var c := Chip.new()
		var radial := across.rotated(n, _rng.randf()*TAU)
		c.p = p + radial * _rng.randf_range(.15, .52)
		c.speed = (n + radial * _rng.randf_range(.13,.76)) * _rng.randf_range(7., 12. + 7.*w)
		c.axis = n.cross(radial)
		c.rotation = Basis.looking_at(c.speed, c.axis)
		c.size = Vector3(.073,.073,_rng.randf_range(.23,.48))
		c.glow = _rng.randf_range(.17,.39)
		c.spark = true
		_chips.append(c)
	_moving = true

func ball_impact(at: Vector3, normal: Vector3, strength: float, ground: bool, glass: bool) -> void:
	# Independent of the slab crush budget. Bursts of contacts may shed cosmetic
	# effects without suppressing any of the ball's actual damage or rebounds.
	var w := clampf(strength, 0., 1.)
	if _impact_credit < 1.0 or (ground and w < .045):
		return
	_impact_credit -= 1.0
	var n := Vector3.UP if ground or normal.is_zero_approx() else normal.normalized()
	var p := at + n * .13
	if _clock >= _next_ball_sound:
		var cue := SLAB if ground else (GRIT if glass else BREAK)
		_play(cue, at, -17.0 + 7.0*w)
		_next_ball_sound = _clock + .15
	if ground:
		for i in 3:
			var radial := Vector3.FORWARD.rotated(Vector3.UP, TAU*i/3.0 + at.x)
			_puff(Kind.SKIRT, p, radial*(2.6 + 5.3*w), 1.8 + 2.2*w, .68 + .3*w, .69, .0)
		_puff(Kind.CREST, p, Vector3.UP * (1.2 + w), 1.6 + 2.2*w, 1.14, .60, .03)
		_eject(p, n, int(2 + 4*w), .39 + .42*w, false, Ejecta.CONCRETE)
	elif glass:
		_puff(Kind.CEMENT, p, n*1.5, 1.65 + w, .39, .31, .0)
		_eject(p, n, int(8 + 9*w), 1.28 + 1.59*w, false, Ejecta.GLASS)
	else:
		_puff(Kind.JET, p, n*(4.0 + 6.0*w), 1.1 + .7*w, .48, .8, .0)
		_puff(Kind.CEMENT, p, n*(1.7 + 1.2*w), 2.3 + 2.4*w, 1.06, .69, .018)
		_eject(p, n, int(5 + 9*w), 1.05 + 1.48*w, false, Ejecta.CONCRETE)

# These events come from actual loss of a member, independently of weapon
# effects. A whole floor may shed glass in one tick. Reserve bursts by
# material, leaving room for the player's next shot in both MultiMeshes.
func material_break(at: Vector3, normal: Vector3, material: int, energy: float) -> void:
	if material<0 or material>2 or energy<=0. or _break_credit[material]<1.:
		return
	var room := CHIP_CAP - 28 - _chips.size()
	if room<3: return
	_break_credit[material] -= 1.
	var w := clampf(energy,.12,1.)
	var n := normal.normalized() if not normal.is_zero_approx() else Vector3.UP
	var p := at + n*.12
	p.y = maxf(.13,p.y)
	match material:
		0:
			_eject(p,n,mini(room,int(4+5*w)),1.35+1.9*w,false,Ejecta.CONCRETE)
			if _clouds.size()<CLOUD_CAP-18:
				_puff(Kind.CEMENT,p,n*(2.+3.7*w),1.55+2.65*w,1.15+.55*w,.46+.18*w,.014)
		1:
			_eject(p,n,mini(room,int(8+7*w)),1.52+1.9*w,false,Ejecta.GLASS)
		2:
			_eject(p,n,mini(room,int(7+5*w)),1.16+1.48*w,false,Ejecta.STEEL)

func blast(at: Vector3, normal: Vector3, radius: float) -> void:
	var r := clampf(radius, 1.0, 8.0)
	var n := normal.normalized() if not normal.is_zero_approx() else Vector3.UP
	var across := n.cross(Vector3.BACK if absf(n.y) > 0.92 else Vector3.UP).normalized()
	var p := at + n * (0.11 * r)
	_flash_at(at + n * (0.33 * r), 4.0 + 2.25 * r, 3.0 * r * r, .22)
	if _clock >= _next_boom:
		_play(BOOM, p, -7.0 + r * 0.45)
		_next_boom = _clock + 0.11
	_puff(Kind.FIRE, p, n * r, 1.2 * r, 0.19, 1.0, 0.0)
	for i in 7:
		var tangent := across.rotated(n, TAU * i / 7.0 + _rng.randf_range(-0.16, 0.16))
		var axis := tangent * _rng.randf_range(0.58, 1.32) + n * _rng.randf_range(0.3, 1.45)
		var port := p + tangent * r * _rng.randf_range(0.06, 0.28)
		_puff(Kind.FIRE, port, (axis + Vector3.UP * 0.44) * r * 1.65,
			r * _rng.randf_range(0.39, 0.76), _rng.randf_range(0.27, 0.51), 0.93, 0.013 * i)
		if i % 2 == 0:
			_puff(Kind.CEMENT, port, axis * (r * 1.52), r * 1.12,
				_rng.randf_range(1.8, 2.7), 0.52, 0.12 + i * 0.031)
	# Open slots between the jets leave the split and moving floors visible.
	for j in range(-2, 3):
		var port := p + across * (j * 0.19 * r)
		var jet := (n + across * (j * 0.36) + Vector3.UP * _rng.randf_range(-0.2, 0.38)).normalized()
		_puff(Kind.JET, port, jet * (r * _rng.randf_range(2.3, 3.7)),
			r * _rng.randf_range(0.23, 0.42), 0.89, 0.68, 0.032 * absi(j))
	if at.y < r * 0.64:
		_front(Vector3(at.x, 0.0, at.z), clampf(r / 7.0, 0.3, 1.0))
	_eject(p, n, int(13 + 7 * r), r, true)

func crush(at: Vector3, normal: Vector3, strength: float) -> void:
	# Adjacent contacts from one dropping slab share an emitter. Test the
	# vertical separation independently so the floor above keeps its own jet.
	var w := clampf(strength, 0.0, 1.0)
	var ground := at.y < 0.84
	# Floor-to-floor contacts must not consume the last bank of dust
	# before the upper block reaches the street. Limit light skids first.
	if w < 0.08 or (not ground and _reserve < 7.0):
		return
	if ground and _ground_credit < (1.0 if w >= .55 else 2.6):
		return
	for s in _sites:
		if (s.y < .84) != ground: continue
		if absf(at.y - s.y) < 1.35 and at.distance_squared_to(Vector3(s.x, s.y, s.z)) < pow(2.0 + w * 3.5, 2):
			return
	_sites.append(Vector4(at.x, at.y, at.z, _clock + 0.16 + w * 0.16))
	var n := normal.normalized() if not normal.is_zero_approx() else Vector3.UP
	if ground:
		_ground_credit -= 1.
		n = Vector3.UP
		_front(Vector3(at.x, 0.0, at.z), w)
	else:
		_reserve -= 2.
		var width := 2.25 + 5.1 * w
		for j in 3:
			var dir := Vector3.FORWARD.rotated(Vector3.UP, TAU * j / 3.0 + at.x)
			dir = (dir + n * 0.82 + Vector3.UP * 0.23).normalized()
			_puff(Kind.CEMENT, at + dir * 0.28, dir * (width * 1.39),
				width * (1.0 - j * 0.1), 1.63 + 1.42 * w, 0.44 + 0.29 * w, 0.041 * j)
	if w > 0.34 and _clock >= _next_crack:
		_play(SLAB if ground else BREAK, at, -15.0 + 6.0 * w)
		_next_crack = _clock + 0.34
	_eject(at, n, int(4 + 10 * w), 0.65 + 1.65 * w, false)

func _front(at: Vector3, weight: float) -> void:
	var out := at.normalized() if at.length_squared() > 0.05 else Vector3.FORWARD
	var width := 4.6 + 12.8 * weight
	var rays := 4 if weight>.59 else (3 if weight>.34 else 2)
	for j in rays:
		var f := j * (2.0 / float(rays-1)) - 1.0
		var dir := out.rotated(Vector3.UP, f * 1.24 + _rng.randf_range(-0.19, 0.19))
		var velocity := dir * (6.3 + 21.0 * weight) * _rng.randf_range(0.81, 1.12) * (1.0 - .22*f*f)
		var p := at + out.cross(Vector3.UP) * (width * f * 0.27) + Vector3.UP * 0.16
		var size := width * _rng.randf_range(0.84, 1.21)
		var delay := _rng.randf_range(0.02, 0.105)
		_puff(Kind.SKIRT, p, velocity, size, 1.98 + weight*1.6, 0.97, delay)
		_puff(Kind.CREST, p, velocity * 0.85 + Vector3.UP * (size * 0.24),
			size, 3.5 + 2.18 * weight, 0.72 + 0.24 * weight, delay + 0.10)
		# The fast front uncovers a slower, denser wake along the pavement.
		if weight>.46 and j%2==0:
			_puff(Kind.CREST, p, velocity*.29 + Vector3.UP*1.6,
				size*.82, 3.8 + 2.32*weight, .78, delay+.26)

func _eject(at: Vector3, n: Vector3, count: int, r: float, hot: bool, material := Ejecta.MIXED) -> void:
	var tangent := n.cross(Vector3.BACK if absf(n.y) > 0.94 else Vector3.UP).normalized()
	var limit := CHIP_CAP if hot or material != Ejecta.MIXED else CHIP_CAP - 42
	for i in count:
		if _chips.size() >= limit:
			if not hot and material == Ejecta.MIXED:
				break
			_chips.pop_front()
		var c := Chip.new()
		var radial := tangent.rotated(n, _rng.randf() * TAU)
		c.p = at + radial * _rng.randf_range(0.02, 0.45) * r
		c.p.y = maxf(c.p.y, 0.21)
		var axis := radial * _rng.randf_range(0.21, 1.18) + n * _rng.randf_range(0.32, 1.32)
		c.speed = (axis + Vector3.UP * 0.17) * _rng.randf_range(2.6, 5.5 + 1.72 * r)
		c.axis = (radial + Vector3.UP * 0.39).normalized()
		c.spin = _rng.randf_range(3.1, 17.4)
		c.rotation = Basis(c.axis, _rng.randf() * TAU)
		var glass := material == Ejecta.GLASS or (material == Ejecta.MIXED and i % 5 == 1)
		var scale_m := 0.064 + pow(_rng.randf(), 2.4) * minf(0.64, 0.125 * r)
		if not hot and i % 7 == 0:
			scale_m += 0.12 * r
		c.size = Vector3(1.12, 0.12 if glass else 0.61, 0.79) * scale_m
		c.tint = Color(_rng.randf(), _rng.randf(), 1.0 if glass else 0.0, 0.0)
		if material == Ejecta.STEEL:
			c.tint.b = 2.
			if i%5 == 0:
				c.size = Vector3(1.94,.19,.42) * (scale_m+.16)
			else:
				c.spark = true
				c.glow = _rng.randf_range(.19,.44)
				c.size = Vector3(.066,.066,_rng.randf_range(.35,.89))
				c.speed = (axis + Vector3.UP*.23) * _rng.randf_range(9.0,17.5)
				c.axis = n.cross(radial)
				c.rotation = Basis.looking_at(c.speed,c.axis)
				c.spin = 0.
		elif hot and i % 4 == 0:
			c.glow = _rng.randf_range(0.15, 0.63)
			c.size = Vector3(0.065, 0.061, 0.21)
			c.speed *= 1.52
		elif glass:
			c.size = Vector3(1.6,.08,.86) * (scale_m+.085)
			c.speed *= 1.23
		_chips.append(c)
		_moving = true

func _far_first(a: Cloud, b: Cloud) -> bool:
	return a.depth > b.depth

func _native_clouds(dt: float,forward: Vector3) -> void:
	var count := 0
	for i in range(_clouds.size()-1,-1,-1):
		var c := _clouds[i]
		c.age += dt
		if c.age>=c.life:
			_clouds.remove_at(i)
			continue
		if c.age<0.: continue
		var j := 2+4*count
		_cloud_rows[j] = c.origin
		_cloud_rows[j+1] = c.speed
		_cloud_rows[j+2] = Vector3(c.width,c.age,c.age/c.life)
		_cloud_rows[j+3] = Vector3(c.seed,c.alpha,c.kind)
		count += 1
	if count:
		_cloud_rows[0] = Vector3(-13,count,CLOUD_CAP)
		_cloud_rows[1] = forward
		var poses: PackedVector3Array = _cloud_kernel.solve(_cloud_rows)
		_plumes.multimesh.buffer = poses.to_byte_array().slice(12,12+64*CLOUD_CAP).to_float32_array()
	_plumes.multimesh.visible_instance_count = count
	_plumes.visible = count>0

func _draw_clouds(dt: float) -> void:
	var camera := get_viewport().get_camera_3d()
	var forward := -camera.global_basis.z if camera else Vector3.FORWARD
	if _cloud_kernel:
		_native_clouds(dt,forward)
		return
	for i in range(_clouds.size() - 1, -1, -1):
		var c := _clouds[i]
		c.age += dt
		if c.age >= c.life:
			_clouds.remove_at(i)
			continue
		if c.age < 0.0:
			continue
		var t := c.age / c.life
		var width := c.width * (0.19 + 0.57 * (1.0 - exp(-c.age * 8.0)) + 0.8 * t)
		var rolling := c.kind == Kind.SKIRT
		var rising := c.kind == Kind.CREST
		var drag := 1.62 if rolling else (1.73 if rising else 2.75)
		var p := c.origin + c.speed * ((1.0 - exp(-c.age * drag)) / drag)
		var axis := Vector3.UP
		var height := width * (0.82 + 0.36 * c.seed)
		if rolling:
			p.y += 0.025 * width
			height *= .34
		else:
			var lift := (0.18 + 0.045 * width * smoothstep(0.16, 1.2, c.age)) if rising else 0.47
			p += Vector3(0.74, lift, -0.12) * c.age
			p.y = maxf(p.y, 0.18)
			if rising:
				height *= 0.52 + 0.31 * smoothstep(0.17, 1.22, c.age)
				# Backflow over the crest as the pressure front loses speed.
				var roll := clampf(c.age*(2.6+c.seed*.66),0.,PI)
				p -= c.speed * (.035 * (1.-cos(roll)))
				p.y += c.width * .061 * sin(roll)
			elif c.kind == Kind.JET:
				axis = c.speed.normalized()
				height *= 2.31 + c.seed
		var right := Vector3.RIGHT
		if absf(right.dot(axis)) > 0.96:
			right = Vector3.BACK
		var back := right.cross(axis).normalized()
		c.pose = Transform3D(Basis(axis.cross(back) * width, axis * height, back), p)
		c.depth = p.dot(forward)
	_clouds.sort_custom(_far_first)
	var batch := _plumes.multimesh
	var count := 0
	for c in _clouds:
		if c.age < 0.0:
			continue
		var t := c.age / c.life
		var fade := 1.0 - smoothstep(0.16, 1.0, t)
		# Preserve the initial ground shock. As the crest expands, its
		# suspended fines thin out before they drift across the survey view.
		if c.kind == Kind.CREST:
			fade *= 1.0 - .78 * smoothstep(.21, .68, t)
		if c.kind != Kind.FIRE:
			fade *= minf(1.0, c.age * (5.4 if c.kind == Kind.CREST else 22.0))
		batch.set_instance_transform(count, c.pose)
		batch.set_instance_custom_data(count, Color(c.seed, t, c.alpha * fade, c.kind))
		count += 1
	batch.visible_instance_count = count
	# An empty depth-reading pass can still trigger an opaque depth copy.
	_plumes.visible = count > 0

func _draw_chips(dt: float) -> void:
	_moving = false
	var resting := 0
	var count := 0
	var batch := _rubble.multimesh
	var drag := exp(-dt * 0.45)
	for i in range(_chips.size() - 1, -1, -1):
		var c := _chips[i]
		var visible_size := c.size
		if c.rest > 0.0:
			c.rest += dt
			if c.rest < 0.22:
				_moving = true
				c.rotation = c.rotation.orthonormalized().slerp(Basis(Vector3.UP, TAU * c.tint.r), minf(1.0, 23.0 * dt)).orthonormalized()
			if c.size.x < 0.14:
				# Shed spent embers and grit first. Keep the large broken
				# silhouettes and stop updating their transforms once at rest.
				_moving = true
				if c.rest >= 0.52:
					_chips.remove_at(i)
					continue
				visible_size *= 1.0 - smoothstep(0.13, 0.52, c.rest)
				c.p.y = 0.4 * visible_size.y
			else:
				resting += 1
				if resting > REST_CAP:
					_chips.remove_at(i)
					continue
		else:
			_moving = true
			if c.spark and c.glow <= dt:
				_chips.remove_at(i)
				continue
			c.p += c.speed * dt + Vector3.DOWN * (4.905 * dt * dt)
			c.speed = (c.speed + Vector3.DOWN * (9.81 * dt)) * drag
			if c.spark:
				c.rotation = Basis.looking_at(c.speed,c.axis)
				visible_size.z *= minf(1.,c.glow*6.)
			else:
				c.rotation = (Basis(c.axis, c.spin * dt) * c.rotation).orthonormalized()
			var floor_y := 0.4 * c.size.y
			if c.p.y <= floor_y and c.speed.y < 0.0:
				if c.speed.y < -6.0 and _clock >= _next_grit:
					_play(GRIT, c.p, -16.0)
					_next_grit = _clock + 0.72
				c.p.y = floor_y
				c.speed *= Vector3(0.53, -0.24, 0.53)
				c.spin *= 0.44
				if c.speed.y < 0.87:
					c.rest = 0.001
					c.glow = 0.0
			c.glow = maxf(0.0, c.glow - dt)
			c.tint.a = minf(1.0, c.glow * 5.5)
		var xf := Transform3D(c.rotation.scaled_local(visible_size), c.p)
		batch.set_instance_transform(count, xf)
		batch.set_instance_custom_data(count, c.tint)
		count += 1
	batch.visible_instance_count = count
	_rubble.visible = count > 0

func _process(delta: float) -> void:
	_clock += delta
	_impact_credit = minf(6.0, _impact_credit + delta * 12.0)
	_break_credit = (_break_credit + Vector3(5.,7.,5.) * delta).min(Vector3(3.,3.,2.))
	_reserve = minf(22.0, _reserve + delta * 12.0)
	_ground_credit = minf(4., _ground_credit + delta * 2.65)
	for i in range(_sites.size() - 1, -1, -1):
		if _sites[i].w <= _clock:
			_sites.remove_at(i)
	if _flash > 0.0:
		_flash = maxf(0.0, _flash - delta)
		_light.light_energy = _energy * pow(_flash / _flash_duration, 2.6)
		_light.visible = _flash > 0.0
	if not _clouds.is_empty():
		_draw_clouds(delta)
	if _moving:
		_draw_chips(delta)
