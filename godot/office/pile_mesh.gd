extends RefCounted
## Rock faces slope between two chipped edges. Unit-size meshes are reused
## in MultiMeshes. Red marks unbroken cladding, green is exposed steel.
var rng := RandomNumberGenerator.new()
var st := SurfaceTool.new()
const STEEL := Color(0.,1.,1.)

func make(skin: ShaderMaterial,variant: int) -> ArrayMesh:
	rng.seed = variant*569+189
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	if variant<10:
		_slab(variant)
	elif variant<13:
		_girder()
	elif variant<17:
		_brick()
	else:
		_post()
	st.index()
	var arrays := st.commit_to_arrays()
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES,arrays)
	mesh.surface_set_material(0,skin)
	mesh.shadow_mesh = _shadow(arrays)
	return mesh

# Flat normals and chipped-face colors split vertices on the visible mesh.
# The opaque depth passes need only their positions. Keep the exact same
# corners, winding and triangle order, including every rod and flange.
func _shadow(arrays: Array) -> ArrayMesh:
	var positions: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var source: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
	var indices := PackedInt32Array()
	indices.resize(source.size())
	var unique: Dictionary[Vector3,int] = {}
	var vertices := PackedVector3Array()
	for i in source.size():
		var p := positions[source[i]]
		if not unique.has(p):
			unique[p] = vertices.size()
			vertices.append(p)
		indices[i] = unique[p]
	var out := []
	out.resize(Mesh.ARRAY_MAX)
	out[Mesh.ARRAY_VERTEX] = vertices
	out[Mesh.ARRAY_INDEX] = indices
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES,out)
	return mesh

func _tri(a: Vector3,b: Vector3,c: Vector3,paint: Color) -> void:
	var n := (c-a).cross(b-a).normalized()
	if n.is_zero_approx(): return
	for p: Vector3 in [a,b,c]:
		st.set_color(paint)
		st.set_normal(n)
		st.add_vertex(p)

func _quad(a: Vector3,b: Vector3,c: Vector3,d: Vector3,paint: Color) -> void:
	_tri(a,b,c,paint)
	_tri(c,d,a,paint)

func _slab(variant: int) -> void:
	var top: Array[Vector3] = []
	var bottom: Array[Vector3] = []
	var middle: Array[Vector3] = []
	var fractures := 24
	var lhs := rng.randf_range(.29,.46)
	var rhs := rng.randf_range(.39,.67)
	var axis := Vector3.RIGHT.rotated(Vector3.UP,variant*.67)
	var across := axis.rotated(Vector3.UP,1.36)
	# Intersect the source rectangle with two independent oblique breaks.
	# Radial sampling keeps the cap watertight through reflex corners.
	for j in fractures:
		var t := (j+rng.randf_range(-.19,.19))*TAU/fractures
		var normal := Vector3(cos(t),0.,sin(t))
		var d := .51/maxf(absf(normal.x),absf(normal.z))
		d = minf(d,lhs/maxf(.01,axis.dot(normal)))
		d = minf(d,rhs/maxf(.01,across.dot(normal)))
		# Damage follows the two cracks. Preserve the broad bearing faces
		# elsewhere, so stacked plates meet across their visible footprint.
		var cut := maxf(d*normal.dot(axis)/lhs,d*normal.dot(across)/rhs)
		var damage := smoothstep(.72,1.,cut)
		var tooth := rng.randf_range(.07,.25)*damage
		var tip := normal*d*(rng.randf_range(.963,1.)-tooth*.39)
		var lip := .5+.5*sin(3.*t+variant)
		top.append(tip*(1.-tooth*lip)+Vector3.UP*(.49-tooth*.52*lip))
		bottom.append(tip*(1.-tooth*(1.-lip))-Vector3.UP*(.49-tooth*.42*(1.-lip)))
		middle.append(tip+Vector3.UP*rng.randf_range(-.34,.34))
	_cap(top,1.,variant)
	_cap(bottom,-1.,variant+3)
	for j in fractures:
		var k := (j+1)%fractures
		_quad(top[j],middle[j],middle[k],top[k],Color(.28,0.,rng.randf_range(.68,.97)))
		_quad(middle[j],bottom[j],bottom[k],middle[k],Color(.13,0.,rng.randf_range(.69,.97)))
	if variant%4!=1:
		# Exposed reinforcement projects through the same broken edge.
		for j in rng.randi_range(3,6):
			var lateral := rng.randf_range(-.28,.28)
			var p := axis*(lhs*.35)+Vector3.UP*rng.randf_range(-.16,.21)+across*lateral
			var q := p+axis*(lhs*.72+.13)
			var r := q+Vector3.UP*rng.randf_range(-.51,.86)+axis*rng.randf_range(.06,.22)+across*rng.randf_range(-.08,.08)
			_wire([p,q,r],Vector3.UP*.063,across*.011)
	if variant==3 or variant==7:
		# Part of the steel mullion and its glazing bars survives on the rim.
		var end := -axis*.47
		_profile(end-across*.41,end+across*.44,axis*.031)
		for i: float in [-.35,.06,.4]:
			var anchor := end+across*i
			_profile(anchor,anchor+Vector3.UP*rng.randf_range(.8,1.7)-axis*rng.randf_range(.13,.35),across*.019)

func _profile(p: Vector3,q: Vector3,w: Vector3) -> void:
	var h := Vector3.UP*.23
	_quad(p-h,p+h,q+h,q-h,STEEL)
	for d: Vector3 in [h,-h]:
		_quad(p+d-w,p+d+w,q+d+w,q+d-w,STEEL)

# Keep bent reinforcement visible edge-on. A closed diamond profile costs
# four quads per segment and stays in the host's single MultiMesh pass.
func _wire(points: Array,u: Vector3,v: Vector3) -> void:
	var ring := [u,v,-u,-v]
	for i in points.size()-1:
		var a: Vector3 = points[i]
		var b: Vector3 = points[i+1]
		for j in 4:
			var s: Vector3 = ring[j]
			var t: Vector3 = ring[(j+1)%4]
			_quad(a+s,a+t,b+t,b+s,STEEL)
	var tip: Vector3 = points.back()
	_quad(tip+u,tip+v,tip-u,tip-v,STEEL)

# Short broken infill panels. Both faces retain irregular flakes of
# render. The zigzag middle arris exposes the red core at the sides.
func _brick() -> void:
	var top: Array[Vector3] = []
	var bottom: Array[Vector3] = []
	var middle: Array[Vector3] = []
	for side in 4:
		for i in 4:
			var k := rng.randf_range(.27,.42) if i==0 else rng.randf_range(.39,.51)
			var p := Vector3(k,0.,-.395+i*.223).rotated(Vector3.UP,-side*PI*.5)
			middle.append(p+Vector3.UP*rng.randf_range(-.25,.21))
			top.append(p*rng.randf_range(.67,1.02)+Vector3.UP*.49)
			bottom.append(p*rng.randf_range(.80,1.05)-Vector3.UP*.49)
	for i in 16:
		var j := (i+1)%16
		var paint := Color(1.,0.,rng.randf_range(.81,1.))
		_tri(Vector3.UP*.5,top[i],top[j],paint)
		_tri(Vector3.DOWN*.5,bottom[j],bottom[i],paint)
		_quad(top[i],middle[i],middle[j],top[j],Color(.25,0.,rng.randf_range(.63,.97)))
		_quad(middle[i],bottom[i],bottom[j],middle[j],Color(.19,0.,rng.randf_range(.72,.93)))

# A column has a squared profile, damaged end grain and bars running along
# its length, unlike the much flatter slab mesh.
func _post() -> void:
	var left: Array[Vector3] = []
	var right: Array[Vector3] = []
	var core: Array[Vector3] = []
	for i in 12:
		var angle := TAU*i/12.+PI*.25
		var p := Vector3(0.,cos(angle),sin(angle))
		p *= .48/maxf(absf(p.y),absf(p.z))
		left.append(p*rng.randf_range(.78,1.)-Vector3.RIGHT*rng.randf_range(.36,.51))
		right.append(p*rng.randf_range(.48,.96)+Vector3.RIGHT*rng.randf_range(.24,.49))
		core.append(p+Vector3.RIGHT*rng.randf_range(-.02,.23))
	for i in 12:
		var j := (i+1)%12
		var paint := Color(.16,0.,rng.randf_range(.56,.98))
		_tri(Vector3.LEFT*.43,left[i],left[j],paint)
		_tri(Vector3.RIGHT*.315,right[j],right[i],paint)
		_quad(left[i],core[i],core[j],left[j],Color(.85,0.,.92))
		_quad(core[i],right[i],right[j],core[j],Color(.62,0.,rng.randf_range(.63,.92)))
	for y: float in [-.275,.275]:
		for z: float in [-.315,.315]:
			var a := Vector3(.125,y,z)
			var b := Vector3(.48,y,z)
			var c := b+Vector3(rng.randf_range(.025,.16),rng.randf_range(-.24,.37),rng.randf_range(-.40,.23))
			var d := c+Vector3(.037,rng.randf_range(-.39,.43),rng.randf_range(-.29,.29))
			_wire([a,b,c,d],Vector3.UP*.048,Vector3.BACK*.048)

func _cap(edge: Array[Vector3],sign_y: float,variant: int) -> void:
	var n := edge.size()
	var tilt := rng.randf_range(.17,.37)
	var rim := rng.randf_range(.727,.908)
	var crease := (variant*3)%n
	var shade := rng.randf_range(.61,.98)
	var hub := sign_y*Vector3.UP*.45
	for i in n:
		var j := (i+crease)%n
		var k := (j+1)%n
		var a := edge[j]
		var b := edge[k]
		var start := hub.lerp(a,rim)
		var finish := hub.lerp(b,rim)
		# Loaded corner breaks away, exposing two dark vertical faults.
		var shift := Vector3.DOWN*tilt*sign_y if i<4 else Vector3.ZERO
		var segment := Color(.92 if i>=4 else .58,0.,shade)
		if i==0: _quad(hub,start,start+shift,hub+shift,Color(0.,0.,.41))
		if i==3: _quad(hub,finish,finish+shift,hub+shift,Color(.04,0.,.43))
		_tri(hub+shift,start+shift,finish+shift,segment)
		_quad(start+shift,finish+shift,b,a,Color(.55 if i<4 else .82,0.,rng.randf_range(.56,.94)))

func _girder() -> void:
	# Thin bent profiles remain recognisable even after masonry disintegrates.
	var y := rng.randf_range(.08,.31)
	var z := rng.randf_range(-.24,.24)
	var a := Vector3(-.5,-y*.5,0.)
	var b := Vector3(rng.randf_range(-.21,.21),y,z)
	var c := Vector3(.5,-y*.5,0.)
	for span in [[a,b],[b,c]]:
		var p: Vector3 = span[0]
		var q: Vector3 = span[1]
		var h := Vector3.UP*.42
		var w := Vector3.BACK*.47
		_quad(p-h,p+h,q+h,q-h,STEEL)
		for d: Vector3 in [h,-h]:
			_quad(p+d-w,p+d+w,q+d+w,q+d-w,STEEL)
			for s: Vector3 in [w,-w]:
				_quad(p+d+s,p+d*.79+s,q+d*.79+s,q+d+s,STEEL)
