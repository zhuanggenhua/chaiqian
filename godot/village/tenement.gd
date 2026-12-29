extends RefCounted
## Dismantled tenement. Every wall return, sill, balcony and demolition
## placard belongs to a real panel in the same rest space as the column grid.
## The source is in metres. The shared member catalogue stores centimetres.
const STORIES := 7
const H := 3.6
const BAY := 2.8
const HALF := 5.6
const TILE := 0
const BAND := 1
const PLASTER := 2
const DARK := 4
const SILL := 5
const PIPE := 6
const SHOP := 7
const SHUTTER := 8
const SIGN := 9
const GRILLE := 10
const FLASHING := 11
const GRIT := 12
const RUST := 13
const ZINC := 14
const FAN := 15
const VENT := 16
const HOARDING := 17
const BLADE := 18
const CONCRETE := 1
const GLASS := 2
const STEEL := 3
const SKIN := 2
const Quarters = preload("res://village/quarters.gd")

static var _panels: Array = []
static var _built := 0
var _level := 0
var _face := 0

static func fit_out(tower: Node3D) -> void:
	Quarters.new().install(tower,H)

static func prime_draws(stub: Node3D) -> void:
	Quarters.prime(stub)

static func panels() -> Array:
	while not prepare(): pass
	return _panels

static func prepare() -> bool:
	if _built<STORIES:
		var design := new()
		design._generate(_built)
		_built += 1
	return _built==STORIES

func _panel(at: Vector3, size: Vector3, surface: int, detail: int, role := SKIN, index := -1, seed := -1.) -> void:
	var i := clampi(floori(at.x/BAY)+2,0,3)
	var j := clampi(floori(at.z/BAY)+2,0,3)
	var id := _level*16+(index if index>=0 else i+4*j)
	if seed<0.:
		seed = float((_panels.size()*193+id*31)%991)/991.
	_panels.push_back([id,role,surface,detail,at.x*100,at.y*100,at.z*100,size.x*100,size.y*100,size.z*100,seed])

# Each wall uses the same right/up/out frame. No rotation is approximated
# for voxel hits. The thin axis of a side wall really is X in the physics data.
func _wall(x: float, y: float, z: float, width: float, height: float, depth: float,
		detail := TILE, surface := CONCRETE, seed := -1.) -> void:
	var pos := Vector3(x,_level*H+y,z)
	var size := Vector3(width,height,depth)
	match _face:
		1:
			pos = Vector3(z,pos.y,-x)
			size = Vector3(depth,height,width)
		2: pos = Vector3(-x,pos.y,-z)
		3:
			pos = Vector3(-z,pos.y,x)
			size = Vector3(depth,height,width)
	_panel(pos,size,surface,detail,SKIN,-1,seed)

func _frame() -> void:
	for j in 4:
		for i in 4:
			var id := i+j*4
			var pos := Vector3((i-1.5)*3.28,_level*H+1.69,(j-1.5)*3.28)
			_panel(pos,Vector3(.43,3.38,.43),CONCRETE,TILE,0,id)
			pos = Vector3((i-1.5)*BAY,(_level+1)*H-.11,(j-1.5)*BAY)
			_panel(pos,Vector3(2.798,.22,2.798),CONCRETE,TILE,1,id)
	# Party walls create a dark room behind each real, open window.
	for side: float in [-1.,1.]:
		_panel(Vector3(side*1.64,_level*H+1.69,0),Vector3(.15,3.38,10.66),CONCRETE,PLASTER)
		_panel(Vector3(side*3.62,_level*H+1.69,-.25),Vector3(3.82,3.38,.14),CONCRETE,PLASTER)
	_panel(Vector3(0,_level*H+1.69,-.25),Vector3(3.12,3.38,.14),CONCRETE,PLASTER)

func _window(center: float, span: float, aperture: float, keep_glass: bool) -> void:
	var post := (span-aperture)*.5
	var y := 1.80
	var z := 5.46
	for side: float in [-1.,1.]:
		_wall(center+side*(span-post)*.5,1.69,z,post,3.38,.22)
	_wall(center,.445,z,aperture,.89,.22)
	_wall(center,3.045,z,aperture,.67,.22)
	_wall(center,.871,z+.12,aperture+.12,.068,.22,SILL)
	if keep_glass:
		_wall(center,y,5.432,aperture-.014,1.815,.054,GRILLE,GLASS)
		_wall(center,1.765,5.575,.057,1.86,.074,PIPE,STEEL)
		_wall(center,2.31,5.586,aperture,.046,.07,PIPE,STEEL)
	elif (_level+_face)%3==0:
		_wall(center,1.0,5.455,aperture,.074,.061,RUST,STEEL)

func _balcony() -> void:
	# Recess the doorway, maintain the cast-in-place solid low wall, and
	# project the outer edge past the facade. Open towards the alley.
	var cx := 3.59
	_wall(cx,3.087,4.04,3.99,.586,.21,PLASTER)
	_wall(2.03,1.397,4.04,.87,2.794,.21,PLASTER)
	_wall(4.69,1.397,4.04,1.8,2.794,.21,PLASTER)
	_wall(cx,-.105,5.974,3.99,.206,.748,SILL)
	_wall(cx,.468,6.238,3.99,.936,.185,TILE)
	_wall(cx,.98,6.238,4.04,.088,.236,SILL)
	_wall(1.69,.452,5.88,.191,.904,.744,TILE)
	_wall(5.495,.452,5.88,.191,.904,.744,TILE)
	_wall(cx,3.155,5.45,3.99,.45,.236,TILE)
	_wall(cx,.169,6.345,3.99,.198,.032,BAND)
	if _level in [2,5]:
		for j in 11:
			_wall(1.78+j*.363,1.997,6.215,.027,2.04,.04,DARK,STEEL)
		for y: float in [1.35,2.59]:
			_wall(cx,y,6.218,3.82,.04,.05,DARK,STEEL)
		_wall(cx,2.995,5.92,3.88,.077,.736,ZINC,STEEL)

func _shops() -> void:
	for side: float in [-1.,1.]:
		var cx := side*3.59
		_wall(cx,1.47,5.302,3.85,2.94,.14,SHUTTER,STEEL)
		for x: float in [1.71,5.314]:
			_wall(x*side,1.69,5.45,.505,3.38,.26)
		_wall(cx,3.04,5.57,3.94,.774,.28,DARK,STEEL)
		_wall(cx,3.04,5.72,3.87,.713,.04,SHOP,STEEL,.65 if side<0 else .464)
		_wall(cx,2.568,5.85,3.87,.111,.899,ZINC,STEEL)
		_wall(side*1.121,1.69,5.43,.602,3.38,.274,TILE)
	_wall(0,2.922,5.43,1.647,.916,.274,TILE)
	_wall(0,1.23,4.376,1.66,2.46,.129,SHUTTER,STEEL)
	_wall(0,.081,5.301,1.72,.162,1.554,SILL)

func _roof() -> void:
	for wall in 4:
		_face = wall
		for x: float in [-2.8,2.8]:
			_wall(x,4.035,5.475,5.596,.87,.217,TILE)
			_wall(x,4.51,5.483,5.6,.08,.224,SILL)
			_wall(x,4.331,5.59,5.59,.158,.028,BAND)
	_face = 0
	_wall(-.01,4.85,-.86,3.24,2.5,3.6,PLASTER)
	_wall(-.01,6.167,-.86,3.63,.16,4.016,SILL)
	_wall(-.01,6.26,-.86,3.67,.04,4.064,RUST,STEEL)
	_wall(.53,4.624,.971,1.034,2.032,.065,SHUTTER,STEEL)
	_wall(-.871,5.072,.972,.87,.854,.064,GRILLE,GLASS)
	for x: float in [-4.88,-2.19]:
		for z: float in [-4.88,-.93]:
			_wall(x,4.748,z,.072,2.296,.072,DARK,STEEL)
	_wall(-3.532,5.94,-2.916,3.059,.1,4.304,ZINC,STEEL)

func _generate(floor_index: int) -> void:
	_level = floor_index
	_frame()
	for wall in 4:
		_face = wall
		if wall==0 and _level==0:
			_shops()
		else:
			_window(-3.59,3.996,2.437,(_level+wall*2)%5==0)
			_window(0.,3.181,1.045,wall==0 and _level in [1,4])
			if wall==0: _balcony()
			else: _window(3.59,3.996,1.903,(_level+wall)%4==2)
		for cx: float in [-2.8,2.8]:
			_wall(cx,3.234,5.587,5.6,.243,.04,BAND)
		if wall==0 or wall==2:
			_wall(-1.534,1.8,5.746,.121,3.6,.122,PIPE,STEEL)
			_wall(-1.534,.62,5.756,.157,.113,.161,RUST,STEEL)
			_wall(-1.573,2.87,5.704,.179,.092,.223,DARK,STEEL)
	_face = 0
	if _level==3:
		# The marker is a destructible member, visible in perspective
		# and subject to the same punctures and spall as other cladding.
		_wall(.05,1.794,5.854,3.167,3.148,.046,SIGN,STEEL)
	if _level==STORIES-1: _roof()
