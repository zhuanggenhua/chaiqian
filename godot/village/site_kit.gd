extends Node3D
## The factory facade belongs to the destructible catalogue. Only the
## courtyard has an additional neighbour with its own damage account.
const House = preload("res://village/tenement.gd")
const Street = preload("res://village/street.gd")
const LEVELS := 3
var front: Street.Block

static func panels(courtyard: bool) -> Array:
	var rows := []
	for r in House.panels():
		if r[0]>=16*LEVELS: continue
		if courtyard or r[1]<House.SKIN:
			rows.append(r)
		elif r[0]>=12 and r[0]<16 and r[7]>r[9] and r[3]!=House.SHOP:
			# Reuse the street-facing loading doors, returns and canopy from
			# the four street-side cells of the existing ground floor.
			# Omit the retail lettering and the perpendicular side windows.
			rows.append(r)
	if courtyard:
		_rooftop(rows)
		return rows
	for floor_id in LEVELS:
		for side in 4:
			if floor_id==0 and side==0: continue
			for i in 4:
				var x := (i-1.5)*2.8
				var base := floor_id*3.6
				var cell: int = [12+i,15-4*i,3-i,4*i][side]+16*floor_id
				var sheets := [[0.,.54,2.798,1.08,.21,1,0],[0.,2.12,2.6,2.04,.07,2,4],[0.,3.27,2.798,.24,.23,1,0],
					[0.,2.12,.063,2.13,.12,3,13],[0.,2.1,2.72,.06,.12,3,13],[1.34,2.12,.12,2.19,.18,1,5],[0.,1.07,2.8,.13,.29,1,5]]
				for part in sheets:
					var rot := Basis(Vector3.UP,side*PI*.5)
					var pos := rot*Vector3(x+part[0],base+part[1],5.49)
					var dims := (rot*Vector3(part[2],part[3],part[4])).abs()
					rows.append([cell,2,part[5],part[6],pos.x*100.,pos.y*100.,pos.z*100.,dims.x*100.,dims.y*100.,dims.z*100.,(cell*13%29)/29.])
	return rows

# Keep the parapets and service boxes on their own roof tiles. Reuse
# the tenement materials, but never edit the shared seven-storey catalogue.
static func _cap(rows: Array,at: Vector3,dims: Vector3,finish: int,surface := House.CONCRETE) -> void:
	var i := clampi(floori(at.x/House.BAY)+2,0,3)
	var j := clampi(floori(at.z/House.BAY)+2,0,3)
	var cell := (LEVELS-1)*16+i+4*j
	rows.append([cell,House.SKIN,surface,finish,at.x*100.,(LEVELS*House.H+at.y)*100.,at.z*100.,dims.x*100.,dims.y*100.,dims.z*100.,cell/48.])

static func _rooftop(rows: Array) -> void:
	for side in 4:
		var rot := Basis(Vector3.UP,side*PI*.5)
		for x: float in [-2.74,2.74]:
			_cap(rows,rot*Vector3(x,.27,5.46),(rot*Vector3(5.46,.54,.19)).abs(),House.TILE)
			_cap(rows,rot*Vector3(x,.57,5.46),(rot*Vector3(5.46,.075,.25)).abs(),House.SILL)
	for x: float in [-4.46,4.46]:
		_cap(rows,Vector3(x,.29,-.79),Vector3(1.09,.58,1.42),House.PLASTER)
		_cap(rows,Vector3(x,.628,-.79),Vector3(1.23,.1,1.58),House.ZINC,House.STEEL)
		_cap(rows,Vector3(x,.126,1.12),Vector3(.142,.25,2.36),House.PIPE,House.STEEL)
		for z: float in [.32,1.89]:
			_cap(rows,Vector3(x,.16,z),Vector3(.32,.32,.13),House.RUST,House.STEEL)

func build(inner: bool) -> void:
	if not inner: return
	front = Street.Block.new()
	front.bounds = AABB(Vector3(-7.28,0.,6.81),Vector3(14.56,6*Street.COURSE+.86,5.6))
	Street._tenement(front,0)
	add_child(front.finish(Street._cube(2),"南廊"))

func damage(at: Vector3,radius: float) -> void:
	front.impact(at,radius)

func breach(index: int,shell) -> void:
	var base := Street.LOTS.size()*2
	if index==base or index==base+1: front.breach(shell,index>base)
