extends Node3D
## A turntable on fixed outriggers. +X is the elevation axle, -Z the bore.
## Only the sleeve slides when fired. Placement and ball physics belong to the tool.

const Parts = preload("res://cannon/rig_parts.gd")
const HEIGHT := 2.34
const REACH := 2.50
const JACK_FOOT := Vector3(0, 1.31, -.58)
const JACK_PIN := Vector3(0, -.08, -.90)

static var _parts: Array[ArrayMesh] = []
var _turn: MeshInstance3D
var _cradle: MeshInstance3D
var _slide: MeshInstance3D
var _sleeve: MeshInstance3D
var _rod: MeshInstance3D
var _time := 0.0


func _init() -> void:
	if _parts.is_empty():
		_parts = Parts.new().build()
	_mount(self, 0, "Carrier")
	_turn = _mount(self, 1, "Turntable")
	_cradle = _mount(_turn, 2, "Trunnions")
	_cradle.position.y = HEIGHT
	_slide = _mount(_cradle, 3, "Barrel")
	_sleeve = _mount(_turn, 4, "Hydraulics")
	_rod = _mount(_turn, 5, "Pistons")
	_elevate(0.0)
	set_process(false)


func _mount(parent: Node3D, index: int, label: String) -> MeshInstance3D:
	var piece := MeshInstance3D.new()
	piece.name = label
	piece.mesh = _parts[index]
	parent.add_child(piece)
	return piece


func pivot() -> Vector3:
	return _cradle.global_position


func muzzle() -> Vector3:
	return _slide.to_global(Vector3.FORWARD * REACH)


func aim(direction: Vector3) -> void:
	if direction.is_zero_approx():
		return
	var local := global_basis.inverse() * direction
	var planar := Vector2(local.x, local.z).length()
	if planar > .00001:
		_turn.rotation.y = atan2(-local.x, -local.z)
	_elevate(atan2(local.y, planar))


func _elevate(angle: float) -> void:
	_cradle.rotation.x = angle
	# Rotate both hydraulic rams around the lateral pin. Their ends stay seated
	# even at vertical aim, where a look-at using world up becomes singular.
	var pin := _cradle.transform * JACK_PIN
	var diff := pin - JACK_FOOT
	var basis_x := Basis(Vector3.RIGHT, atan2(diff.y, -diff.z))
	_sleeve.transform = Transform3D(basis_x, JACK_FOOT)
	_rod.transform = Transform3D(basis_x, pin)
	# The sliding part extends back into the fixed barrel of the ram.
	_rod.scale.z = maxf(.04, diff.length() - .50)


func recoil() -> void:
	_time = 0.0
	set_process(true)


func _process(delta: float) -> void:
	_time += delta
	if _time >= .42:
		_slide.position.z = 0.0
		set_process(false)
		return
	# Fast stroke and a damped return, independent of render frame rate.
	var t := _time / .046
	_slide.position.z = .30 * t * exp(1.0 - t)
