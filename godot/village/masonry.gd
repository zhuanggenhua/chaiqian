extends RefCounted
## Only a breached neighbour acquires this shell. Faces keep the missing
## horizontal brick runs. Their complement is shared by rendering, the
## steel-ball sweep, Jolt and ray picking, including the cavity behind it.
const ROW := .174
const WIDTH := .245
const DEPTH := .286
const SLAB := .178
const COURSE := 3.24
const NORMALS := [Vector3.BACK,Vector3.RIGHT,Vector3.FORWARD,Vector3.LEFT,Vector3.UP]

class Face:
	var frame: Transform3D
	var span: Vector2
	var rows := {}
	var cuts: Array[Vector3] = []

	func _init(box: AABB,n: Vector3) -> void:
		var x := Vector3.RIGHT if n.y>.5 else Vector3.UP.cross(n)
		var y := n.cross(x)
		span = Vector2(x.abs().dot(box.size),y.abs().dot(box.size))
		frame = Transform3D(Basis(x,y,n),box.get_center()+n*box.size*.5-(x*span.x+y*span.y)*.5)

	# Add a broken run, merging neighbouring holes and charging only
	# the newly removed length to the missing-area measurement.
	func erase_run(row: int,left: float,right: float) -> float:
		left = clampf(left,0.,span.x)
		right = clampf(right,0.,span.x)
		if right<=left: return 0.
		var runs: Array = rows.get(row,[])
		var i := 0
		var old := 0.
		while i<runs.size() and runs[i].y<left-.045: i += 1
		while i<runs.size() and runs[i].x<=right+.045:
			left = minf(left,runs[i].x)
			right = maxf(right,runs[i].y)
			old += runs[i].y-runs[i].x
			runs.remove_at(i)
		runs.insert(i,Vector2(left,right))
		rows[row] = runs
		return maxf(0.,right-left-old)*minf(ROW,span.y-row*ROW)

	func cut(point: Vector3,radius: float) -> float:
		var center := Vector2(point.x,point.y).clamp(Vector2.ZERO,span)
		# A shot reaching a room tears the loose reveals outwards. The
		# second shell still hits the real interior wall or slab first.
		if point.z<-.18:
			for cut_at in cuts:
				var d := center.distance_to(Vector2(cut_at.x,cut_at.y))
				if d<cut_at.z: radius = maxf(radius,minf(2.04,cut_at.z+.265-d*.18))
		var area := 0.
		var first := maxi(0,floori((center.y-radius)/ROW))
		var last := mini(ceili(span.y/ROW),ceili((center.y+radius)/ROW))
		for row in range(first,last):
			var dy := (row+.5)*ROW-center.y
			if absf(dy)>=radius: continue
			var half := sqrt(maxf(.0,radius*radius-dy*dy))
			var phase := WIDTH*.5*(row&1)
			var left := snappedf(center.x-half-phase+.145*sin(row*5.21),WIDTH)+phase
			var right := snappedf(center.x+half-phase+.125*cos(row*4.29),WIDTH)+phase
			area += erase_run(row,left,right)
		if area>.0001: cuts.append(Vector3(center.x,center.y,radius))
		return area

	func _panel(out: Array[AABB],lining: Array[Transform3D],x0: float,x1: float,y0: float,y1: float) -> void:
		if x1-x0<.001 or y1-y0<.001: return
		out.append(frame*AABB(Vector3(x0,y0,-DEPTH),Vector3(x1-x0,y1-y0,DEPTH)))
		# The room side is shaded plaster. A grazing view through a
		# breach must not show the bright exterior tiles of the next wall.
		var p := Vector3((x0+x1)*.5,(y0+y1)*.5,-DEPTH+.011)
		lining.append(frame*Transform3D(Basis.from_scale(Vector3(x1-x0,y1-y0,.024)),p))

	func collect(out: Array[AABB],lining: Array[Transform3D],rims: Array[Transform3D]) -> void:
		if rows.is_empty():
			_panel(out,lining,0.,span.x,0.,span.y)
			return
		var levels := rows.keys()
		levels.sort()
		# Preserve uninterrupted tile fields and collider faces away
		# from the damaged bay. Only its local reveals need brick rows.
		var low := span.x
		var high := 0.
		for runs: Array in rows.values():
			low = minf(low,maxf(0.,runs.front().x-.24))
			high = maxf(high,minf(span.x,runs.back().y+.24))
		_panel(out,lining,0.,low,0.,span.y)
		_panel(out,lining,high,span.x,0.,span.y)
		var y := 0.
		for row: int in levels:
			var y0 := row*ROW
			var y1 := minf(y0+ROW,span.y)
			_panel(out,lining,low,high,y,y0)
			var x := low
			for run: Vector2 in rows[row]:
				_panel(out,lining,x,run.x,y0,y1)
				for side in 2:
					var sign_x := -1. if side==0 else 1.
					var edge := run[side]
					if edge<.08 or edge>span.x-.08: continue
					# The broken ends retain half bricks, with pale mortar
					# above and below. Their backs reach the inner plaster.
					var noise := sin(15.*row+side)
					var w := WIDTH*(.71+.17*((row+side)%4))
					var at := Vector3(edge+sign_x*(w*.5-.021),y0+ROW*.5,-DEPTH*.46)
					var basis := Basis.from_euler(Vector3(noise*.18,.16*cos(row*3.27),.14*noise))
					var size := Vector3(w,ROW-.014,DEPTH+.075+.04*noise)
					rims.append(frame*Transform3D(basis.scaled_local(size),at))
				x = run.y
			_panel(out,lining,x,high,y0,y1)
			y = y1
		_panel(out,lining,low,high,y,span.y)

var bounds: AABB
var faces: Array[Face] = []
var parts: Array[AABB] = []
var skin_count := 0
var lining: Array[Transform3D] = []
var rim: Array[Transform3D] = []
var area := 0.
var mouth: Vector3
var outward: Vector3
var reach: float

func _init(box: AABB) -> void:
	bounds = box
	for n: Vector3 in NORMALS: faces.append(Face.new(box,n))

func breach(at: Vector3,n: Vector3,radius: float) -> float:
	if bounds.size.y<=DEPTH or minf(bounds.size.x,bounds.size.z)<DEPTH*2.: return 0.
	var chosen := -1
	var best := INF
	for i in faces.size():
		var axis := faces[i].frame.basis.z
		var depth := absf(axis.dot(at-faces[i].frame.origin))
		# A floor hit from inside the room can widen an existing
		# opening. It must never punch a hole in the distant roof.
		if depth>.35 and faces[i].rows.is_empty(): continue
		var score := depth+(1.-axis.dot(n))*1.25
		if score<best:
			best = score
			chosen = i
	if chosen<0: return 0.
	var face := faces[chosen]
	var local := face.frame.affine_inverse()*at
	var removed := face.cut(local,radius)
	if removed<.0001: return 0.
	area += removed
	outward = face.frame.basis.z
	mouth = at-outward*local.z
	reach = face.cuts.back().z
	parts.clear()
	lining.clear()
	rim.clear()
	for f in faces: f.collect(parts,lining,rim)
	skin_count = parts.size()
	# Thin storey decks, a recessed central stair core and a room-depth
	# air gap. A ball can fly into the room and come back through the hole.
	var inset := minf(2.26,.335*minf(bounds.size.x,bounds.size.z))
	var inside := Vector3(inset,0,inset)
	parts.append(AABB(bounds.position+inside,bounds.size-inside*2.-Vector3.UP*DEPTH))
	var deck := Vector3(bounds.size.x-2.*DEPTH,SLAB,bounds.size.z-2.*DEPTH)
	for i in ceili(bounds.size.y/COURSE):
		var floor_y := i*COURSE
		if floor_y+SLAB>bounds.size.y-DEPTH: break
		parts.append(AABB(bounds.position+Vector3(DEPTH,maxf(.0,floor_y-SLAB),DEPTH),deck))
	# Expose a narrow, plastered partition inside the affected rooms.
	# Its position belongs to the first opening and survives widening.
	for f in faces:
		if f.cuts.is_empty() or f.frame.basis.z.y>.5: continue
		var u := f.cuts[0].x
		var x := u+(-1.19 if u>f.span.x*.5 else 1.19)
		if inset<=.62 or x<DEPTH or x>f.span.x-DEPTH: continue
		parts.append(f.frame*AABB(Vector3(x-.068,0.,-inset),Vector3(.136,f.span.y-DEPTH,inset-.62)))
	return removed
