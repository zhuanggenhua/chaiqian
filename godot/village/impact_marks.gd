extends Node3D
## Render the exposed ochre infill, plaster edge and cracks on the
## retained wall. Decals only affect retained-building geometry on layer 8.
const SIZE := 128
const MAX_MARKS := 64
static var _skin: ImageTexture
var _rng := RandomNumberGenerator.new()
var _scars: Array[Decal] = []

func _ready() -> void:
	_rng.seed = 1974
	if DisplayServer.get_name()!="headless" and not _skin:
		_skin = _spalled_mortar()

func _spalled_mortar() -> ImageTexture:
	var image := Image.create(SIZE,SIZE,false,Image.FORMAT_RGBA8)
	var noise := FastNoiseLite.new()
	noise.frequency = .09
	noise.seed = 431
	for y in SIZE:
		for x in SIZE:
			var p := (Vector2(x,y)-Vector2.ONE*SIZE*.5)/SIZE
			var d := p.length()
			if d>.498: continue
			var edge := noise.get_noise_2d(x,y)
			var grit := _rng.randf_range(-.1,.1)
			var r := d+.092*edge+.1*grit
			var color: Color
			if r<.135:
				color = Color("#332d28")
			elif r<.241:
				var offset := 6 if (y/7)%2 else 0
				color = Color("#745747") if y%7 and (x+offset)%13 else Color("#a0907e")
			elif r<.28:
				color = Color("#b4a28a")
			elif r<.31:
				color = Color("#544943")
			else:
				var crack := absf(sin(p.angle()*4.5+edge*.53+.9))
				if crack>.083: continue
				color = Color("#413632")
			color *= clampf(.86+edge*.45+grit*1.6,.53,1.24)
			color.a = 1.-smoothstep(.41,.50,d)
			image.set_pixel(x,y,color)
	image.generate_mipmaps()
	return ImageTexture.create_from_image(image)

func strike(at: Vector3,n: Vector3,radius: float) -> void:
	if not _skin or n.is_zero_approx(): return
	var mark: Decal
	var min_size := INF
	var smallest := 0
	for i in _scars.size():
		var prior := _scars[i]
		if at.distance_squared_to(prior.position)<.032*prior.size.x*prior.size.x:
			if prior.size.x>=radius*2.35: return
			mark = prior
			break
		if prior.size.x<min_size:
			smallest = i
			min_size = prior.size.x
	if not mark:
		if _scars.size()>=MAX_MARKS:
			if min_size>=radius*2.35: return
			mark = _scars[smallest]
		else:
			mark = Decal.new()
			mark.cull_mask = 1 << 7
			mark.texture_albedo = _skin
			mark.normal_fade = .25
			mark.upper_fade = .3
			mark.lower_fade = .3
			add_child(mark)
			_scars.append(mark)
	var axis := n.normalized()
	var u := (Vector3.UP if absf(axis.y)<.96 else Vector3.BACK).cross(axis).normalized()
	if _rng.randf()>.5: u = -u
	mark.basis = Basis(u,axis,u.cross(axis)).rotated(axis,_rng.randf_range(-.12,.12))
	mark.size = Vector3(radius*2.35,.96,radius*_rng.randf_range(1.83,2.86))
	mark.position = at
