extends Node3D
## Pre-work meeting. These households stand on the public pavement, beyond
## the deployment rectangle, and never join StreetLife's pedestrian list.
const Walker = preload("res://renewal/pedestrian.gd")
const Kit = preload("res://renewal/kit.gd")
const MESSAGE := "先落实安置，再交房"
const HALF := 2.24
const STEPS := 64
const EXIT_TIME := 2.3
var _people: Array[Walker] = []
var _cloth := MeshInstance3D.new()
var _mesh := ArrayMesh.new()
var _cloth_mat := StandardMaterial3D.new()
var _letters: Array[Label3D] = []
var _hands: Array[Node3D] = []
var _time := 0.
var _exit := -1.
var _roll := 0.
var _turned := false
var _update := 0.
var _indices := PackedInt32Array()
var _tints := PackedColorArray()
var _hems := PackedFloat32Array([0.,.027,.06,.25,.5,.75,.94,.973,1.])


func setup(font: Font,stage: int) -> void:
	position = Vector3(3.45,0,22.35)
	rotation.y = .055
	for i: int in 3:
		var person := Walker.new()
		var outfit: int = [2,4,3][i] if stage==3 else [5,1,2][i]
		person.dress(outfit,true)
		person.position = Vector3((i*2.-1.)*1.88,0,0) if i<2 else Vector3(-.19,0,-.28)
		person.scale = Vector3.ONE*[1.,1.026,1.055][i]
		add_child(person)
		_people.append(person)
	_cloth_mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	_cloth_mat.vertex_color_use_as_albedo = true
	_cloth_mat.vertex_color_is_srgb = true
	_cloth_mat.roughness = .94
	_cloth.mesh = _mesh
	_cloth.material_override = _cloth_mat
	_cloth.custom_aabb = AABB(Vector3(-2.34,.31,-.1),Vector3(4.68,1.4,.86))
	add_child(_cloth)
	var stride := _hems.size()
	for i: int in STEPS+1:
		for j: int in stride:
			var edge := j==0 or j==stride-1 or i==0 or i==STEPS
			var seal := j==1 or j==stride-2
			_tints.append(Color("8e1615") if edge else (Color("e5432c") if seal else Color("b5191e")))
			if i and j:
				var n := i*stride+j
				_indices.append_array(PackedInt32Array([n-stride,n-stride-1,n-1,n-stride,n-1,n]))
	for i: int in MESSAGE.length():
		var letter := Label3D.new()
		letter.text = MESSAGE.substr(i,1)
		if font: letter.font = font
		letter.font_size = 96
		letter.pixel_size = .398/96.
		letter.outline_size = 0
		letter.alpha_cut = Label3D.ALPHA_CUT_DISCARD
		letter.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		letter.modulate = Color("fff9de")
		_cloth.add_child(letter)
		_letters.append(letter)
	for i: int in 4:
		# Fingers hook over the top seam while the palm stays behind it.
		var hand := Kit.new()
		for j: int in 4:
			var tip := Vector3((j-1.5)*.015,.008,.016)
			var end := tip+Vector3(0,-.042+.004*absf(j-1.5),.005)
			hand.tube(tip+Vector3.FORWARD*.034,tip,.009,Walker.SKIN,"paint",7)
			hand.tube(tip,end,.009,Walker.SKIN,"paint",7)
			hand.ball(end,Vector3(.009,.011,.009),Walker.SKIN)
		var fingers := hand.finish()
		_cloth.add_child(fingers)
		_hands.append(fingers)
	_pose()


func depart() -> void:
	if _exit<0.: _exit = 0.


func _process(delta: float) -> void:
	if not visible or _people.is_empty(): return
	_time += delta
	if _exit>=0.:
		_exit += delta
		if _exit>=EXIT_TIME:
			hide()
			set_process(false)
			return
		_roll = smoothstep(.0,.49,_exit)
		if _exit>=.52:
			if not _turned:
				_turned = true
				_cloth.hide()
				for p: Walker in _people:
					p.leave_banner()
					p.alarm = true
			for i: int in 3:
				var p := _people[i]
				var turn := smoothstep(.52,.79,_exit)
				var old_x := p.position.x
				p.step(delta*turn)
				p.position.x = lerpf(old_x,p.position.x,turn)
				p.rotation.y = turn*PI*.5
				p.position.z += (p.position.x-old_x)*tan(.055)
			return
	_update -= delta
	if _update<=0. or _exit>=0.:
		_update = .032
		_pose()


func _point(x: float,v: float) -> Vector3:
	# Stretch between four top-edge pins. Wind is strongest at the free hem.
	var sag := clampf(1.-pow(x/1.6,2.),0.,1.)
	var pulse := sin(_time*1.68+.3*x)
	var corner := maxf(0.,absf(x)-2.16)
	var h := 1.36+.014*pulse-.098*sag-.32*_roll-.19*corner
	var folds := .018*sin(x*12.-v*2.3+_time)+.009*sin(x*23.+v*2.4)
	var gust := (.035+.034*sin(x*4.5+_time*2.66))*v
	var z := .405-.055*_roll+(folds*(.46+v)+gust+.021*sag)*(1.-_roll)
	var breadth := lerpf(.644,.054,_roll)
	return Vector3(x,h-v*breadth+.016*v*sin(5.*x+_time)*(1.-_roll),z)


func _pose() -> void:
	var vertices := PackedVector3Array()
	var normals := PackedVector3Array()
	for i: int in STEPS+1:
		var x := (i*2./STEPS-1.)*HALF
		for v: float in _hems:
			var at := _point(x,v)
			vertices.append(at)
			var across := _point(x+.01,v)-at
			var down := _point(x,v+.02)-at
			normals.append(down.cross(across).normalized())
	var data := []
	data.resize(Mesh.ARRAY_MAX)
	data[Mesh.ARRAY_VERTEX] = vertices
	data[Mesh.ARRAY_NORMAL] = normals
	data[Mesh.ARRAY_COLOR] = _tints
	data[Mesh.ARRAY_INDEX] = _indices
	_mesh.clear_surfaces()
	_mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES,data)
	for i: int in _letters.size():
		var letter := _letters[i]
		var x := (i-4.)*.407
		var tilt := _point(x+.16,.5)-_point(x-.16,.5)
		letter.position = _point(x,.5)+Vector3.BACK*.047
		letter.rotation = Vector3(0,-atan2(tilt.z,tilt.x),atan2(tilt.y,tilt.x))
		letter.scale.y = maxf(.015,1.-_roll*1.35)
		letter.visible = _roll<.72
	for i: int in 2:
		var p := _people[i]
		var a := _point(p.position.x-.28,0.)
		var b := _point(p.position.x+.28,0.)
		_hands[2*i].position = a
		_hands[2*i+1].position = b
		var inset := Vector3.FORWARD*.024
		p.hold_banner((a+inset-p.position)/p.scale.x,(b+inset-p.position)/p.scale.x,sin(_time*2.+i))
	var wave := sin(_time*3.5)
	_people[2].hold_banner(Vector3(-.22,.97,.267),
		Vector3(.386+.064*wave,1.744-.61*_roll,.285),wave)
