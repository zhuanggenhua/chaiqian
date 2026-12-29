extends RefCounted
## The four public-facing sites. Local front is +Z. Distances are in metres.
const INOX := "c6ced2"
const FRAME := "343d44"
const RUBBER := "171f25"
const CREAM := "efe6d2"
const JADE := "265c54"
const BRONZE := "644331"
const GLOW := "ffe4b2"
const CROWN := preload("res://city/crown.res")
const LEAVES := preload("res://city/leaf.res")
var _foliage: StandardMaterial3D
var _kit

func build(k, stage: int) -> void:
	_kit = k
	if stage != 2:
		_street(stage)
	match stage:
		0: _metro()
		1: _arcade()
		2: _terminal()
		5: _canteen()

func _b(x: float, y: float, z: float, w: float, h: float, d: float, col: String, mat: String = "paint") -> void:
	_kit.box(Vector3(x,y,z), Vector3(w,h,d), col, mat)

func _post(x: float, z: float, bottom: float, top: float, radius: float, col: String, mat: String = "steel") -> void:
	_kit.tube(Vector3(x,bottom,z), Vector3(x,top,z), radius, col, mat)

func _sign(text: String, x: float, y: float, z: float, h: float, col: String = "ffffff") -> void:
	_kit.sign(text, Vector3(x,y,z), h, col)

func _street(stage: int) -> void:
	_kit.phase(0)
	_b(0,.01,-2.0,38,.12,22,"b7b4aa","concrete")
	_b(0,.005,11,38,.06,4,"505860","asphalt")
	for i in 38:
		_b(-18.5+i,.08,8.9,.985,.12,.28,"d4d1c5","concrete")
	for i in 10:
		_b(-17.8+i*3.95,.043,12.5,2.5,.013,.13,"efeae0")
	for i in 7:
		_b(-11+i*.72,.045,10.7,.4,.014,2.6,"ebe9dc")
	for i in 3:
		_b(0,.08,7.58+i*.125,38,.017,.064,"dec178","tile")
	for s: float in [-1.,1.]:
		_b(s*15.55,.09,-2.0,4.6,.08,17,"829551","foliage")
		_b(s*13.23,.14,-2.0,.16,.14,17,"c0bdb1","concrete")
	_kit.phase(4)
	for x: float in [-14.7,14.7]:
		for z: float in [-9.,-3.,3.]:
			_kit.tree(Vector3(x,.13,z), 5.3+absf(z)*.18)
	for x: float in [-6.9,-5.4,5.4,6.9]:
		_post(x,8.38,.08,.81,.086,INOX)
		_post(x,8.38,.66,.72,.09,"e5a137")
		_post(x,8.38,.08,.17,.14,FRAME)
	if stage != 1:
		for s: float in [-1.,1.]:
			_bench(s*10.55,3.8)
			_hedge(s*10.55,2.72,4.1)

func _bench(x: float, z: float) -> void:
	for s: float in [-1.,1.]:
		_b(x+s*.86,.29,z,.1,.43,.55,FRAME,"steel")
		_kit.beam(Vector3(x+s*.86,.42,z-.2),Vector3(x+s*.86,1,z-.31),.07,.07,FRAME)
	for i in 5:
		_b(x,.525,z-.22+i*.11,2.35,.07,.092,"af7649","wood")
	for i in 3:
		_b(x,.68+i*.14,z-.19-i*.025,2.35,.115,.05,"b98054","wood")

func _hedge(x: float, z: float, length: float) -> void:
	_b(x,.29,z,length,.43,.84,"8e9187","concrete")
	_b(x,.49,z,length+.06,.085,.9,"c2bfb1","concrete")
	_b(x,.54,z,length-.16,.05,.72,"483b2e","concrete")
	_planting(Vector3(x,.56,z),length-.14)

# Fit only the existing leafy crown into each bed. Underplanting along the lip
# hides gaps between taller stems without repeating an identical silhouette.
func _planting(origin: Vector3, length: float, along_z: bool = false, plant_size: float = 1.) -> void:
	if not _foliage:
		_foliage = StandardMaterial3D.new()
		_foliage.albedo_texture = LEAVES
		_foliage.vertex_color_use_as_albedo = true
		_foliage.cull_mode = BaseMaterial3D.CULL_DISABLED
		_foliage.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA_SCISSOR
		_foliage.alpha_scissor_threshold = .32
	var crowns := MultiMesh.new()
	crowns.transform_format = MultiMesh.TRANSFORM_3D
	crowns.use_colors = true
	crowns.mesh = CROWN
	var count := ceili(length/.45)
	crowns.instance_count = count*2
	var bounds: AABB = CROWN.get_aabb()
	var axis := Vector3.BACK if along_z else Vector3.RIGHT
	var front := Vector3.RIGHT*signf(origin.x) if along_z else Vector3.BACK
	for i in count:
		var phase := origin.x*1.33+i*2.61
		var offset := (i+.5)*length/count-length*.5
		for layer in 2:
			var h := (.67+.092*cos(phase)+.084*sin(i*.59)) if layer==0 else .39+.105*sin(phase)
			var size := Vector3(.83,h,.79) if layer==0 else Vector3(.58,h,.51)
			var pivot := axis*(offset+.064*sin(phase))+front*(layer*.36-.13+.052*cos(phase))
			pivot.y = h*.42
			var basis := Basis(Vector3.UP,phase+layer*1.047).scaled(size/bounds.size)
			crowns.set_instance_transform(i*2+layer,Transform3D(basis,pivot-basis*bounds.get_center()))
			var tint := Color("a5bc8b").lerp(Color("e8e29b"),.46+.4*sin(phase+layer*2.1))
			crowns.set_instance_color(i*2+layer,tint)
	var shrubs := MultiMeshInstance3D.new()
	shrubs.multimesh = crowns
	shrubs.material_override = _foliage
	shrubs.position = origin
	shrubs.scale = Vector3.ONE*plant_size
	_kit.prop(shrubs)

# A raised landing gives a real descending flight and keeps it above the old site datum.
func _metro() -> void:
	_kit.phase(1)
	_b(0,.59,2.68,8.8,1.04,2.64,"afafa8","concrete")
	_b(0,1.135,2.68,8.83,.05,2.64,"d6d4c9","tile")
	_b(0,.13,-4,8.8,.12,10.75,"373e42","asphalt")
	for i in 6:
		var rise := (6-i)*.156
		_b(0,.07+rise*.5,4.17+i*.34,8.87+i*.29,rise,.34,"9f9e98","concrete")
		_b(0,.074+rise,4.18+i*.34,8.9+i*.29,.03,.35,"cccac1","concrete")
		_b(0,.094+rise,4.3+i*.34,8.87+i*.29,.009,.032,"786c56","rubber")
	for s: float in [-1.,1.]:
		_b(s*4.16,.72,-3.22,.48,1.31,12.4,"999b95","concrete")
		_b(s*4.95,.39,-3.22,1.14,.64,12.42,"92948f","concrete")
		_b(s*4.95,.72,-3.22,1.18,.09,12.47,"c7c6bc","concrete")
	_kit.phase(2)
	_b(0,3.05,-9.33,8.8,5.96,.26,"2e494d","glass")
	_b(0,.72,-9.46,8.9,1.32,.18,"999b95","concrete")
	_b(0,5.81,-9.56,9.55,.51,.22,FRAME,"steel")
	for i in 6:
		_b(-4.21+i*1.684,3.48,-9.47,.12,4.34,.19,FRAME,"steel")
	for i in 19:
		_b(-4.17+i*.464,4.78,-9.57,.074,1.57,.155,"799297","steel")
	for i in 15:
		_b(0,1.6+i*.05,-9.56,8.52,.027,.09,"718488","steel")
	for s: float in [-1.,1.]:
		_b(s*4.14,3.44,3.69,.46,4.56,.48,FRAME,"steel")
		for i in 6:
			var z := 2.6-i*2.36
			_b(s*4.19,3.56,z,.29,4.38,.16,FRAME,"steel")
			_b(s*4.29,3.54,z,.11,4.35,.08,"8f989b","steel")
			if i < 5:
				var p := Vector3(s*4.22,1.36,z)
				_kit.quad(p,p+Vector3.UP*4.27,p+Vector3(0,4.27,-2.36),p+Vector3(0,0,-2.36),"8dbfbf","clear")
				_b(s*4.235,2.18,z-1.18,.028,.07,2.35,"aecfd1","glass")
				_b(s*4.24,5.28,z-1.18,.04,.15,2.35,"4d7075","glass")
		_planting(Vector3(s*4.94,.765,-3.22),12.28,true)
	for i in 8:
		_b(0,1.094-i*.121,1.21-i*.31,2.8,.126,.31,"807f77","concrete")
		_b(0,1.162-i*.121,1.33-i*.31,2.75,.012,.036,"e7c54b")
	for s: float in [-1.,1.]:
		var x := 2.5*s
		_b(x,1.11,1.75,1.78,.11,.75,"939996","steel")
		for i in 7:
			_b(x,1.062-i*.135,1.21-i*.31,1.47,.18,.315,"505755","steel")
			_b(x,1.157-i*.135,1.33-i*.31,1.45,.013,.04,"e0b338")
		for side: float in [-.84,.84]:
			var a := Vector3(x+side,1.55,1.85)
			var b := Vector3(x+side,.47,-.64)
			_kit.beam(a,b,.16,1.08,INOX)
			_kit.beam(a+Vector3.UP*.6,b+Vector3.UP*.6,.15,.095,RUBBER,"rubber")
			_kit.ball(a,Vector3(.1,.59,.35),RUBBER,"rubber")
			_kit.ball(a+Vector3.BACK*.05,Vector3(.115,.51,.3),INOX,"steel")
	_kit.phase(3)
	for i in 7:
		var z := 4.25-i*2.3
		_b(0,5.77,z,9.41,.28,.15,"666f71","steel")
		if i < 6:
			for j in 6:
				var a := Vector3(-4.56+j*1.52,5.87,z)
				_kit.quad(a,a+Vector3.RIGHT*1.52,a+Vector3(1.52,0,-2.3),a+Vector3(0,0,-2.3),"7ebebe","clear")
	for i in 7:
		_b(-4.56+i*1.52,5.85,-2.65,.085,.17,13.9,INOX,"steel")
	for s: float in [-1.,1.]:
		_b(s*4.63,5.82,-2.65,.23,.49,14.1,FRAME,"steel")
		_b(s*3.42,5.59,-2.65,.075,.064,13.64,"e5ffff","light")
	_b(0,5.83,4.33,9.55,.51,.22,"414a51","steel")
	_b(0,5.15,3.72,8.07,1.02,.36,"162731","steel")
	_b(0,4.625,3.74,7.88,.045,.22,"e4faff","light")
	_kit.phase(4)
	_b(-3.36,5.14,3.925,.63,.62,.045,"098b81")
	_sign("2",-3.36,5.14,3.96,.51)
	_sign("号线",-2.58,5.14,3.94,.32)
	_sign("南 街 站",0,5.25,3.94,.54)
	_sign("NANJIE",0,4.87,3.94,.19)
	_sign("A 入口",2.92,5.15,3.94,.43)
	_kit.sign("南街站  NANJIE    2号线",Vector3(4.76,5.8,-1.55),.32,"f5ffff",PI*.5)
	for x: float in [-3.91,-1.43,1.43,3.91]:
		for i in 7:
			var z := 3.92+i*.33
			var y := 1.16-i*.155
			_post(x,z,y-.05,y+.95,.034,INOX)
			_post(x,z,y-.025,y+.045,.071,"8d9292")
		for h: float in [.48,.95]:
			_kit.tube(Vector3(x,h+1.16,3.92),Vector3(x,h+.23,5.96),.044,INOX)
			_kit.tube(Vector3(x,h+.23,5.96),Vector3(x,h+.23,6.34),.044,INOX)
			_kit.tube(Vector3(x,h+1.16,3.92),Vector3(x,h+1.16,2.78),.044,INOX)
	_b(-6.8,2.37,4.9,.95,4.6,.44,FRAME,"steel")
	_b(-6.8,4.19,4.9,1.02,1.02,.5,"098b81")
	_sign("A",-6.8,4.22,5.18,.74)
	for i in 3:
		_sign("南街站"[i],-6.8,3.18-i*.61,5.15,.48)
	_b(-6.8,1.32,5.13,.74,.055,.03,"5bf5d4","light")
	for x: float in [6.1,7.68]:
		_post(x,3,.08,2.74,.069,INOX)
	_b(6.89,1.75,3,1.55,2.24,.19,FRAME,"steel")
	_b(6.89,1.66,3.11,1.39,1.8,.034,"e1e5df","light")
	_sign("线网示意图",6.89,2.71,3.14,.15)
	for i in 3:
		var a := Vector3(6.33,1.12+i*.56,3.14)
		var b := Vector3(7.47,2.36-i*.69,3.14)
		_kit.beam(a,b,.034,.024,["20775f","e19c49","3578ac"][i])
		for j in 6:
			_kit.ball(a.lerp(b,j*.2),Vector3(.034,.034,.02),"484f52")

# Shop fronts sit behind the public arcade. Every upper window has a glazed
# fanlight, an independent stone archivolt and a short pierced balustrade.
func _arcade() -> void:
	_kit.phase(1)
	_b(0,.17,-2.72,25.7,.2,14.56,"a69f90","concrete")
	_b(0,.28,-2.72,25.72,.03,14.57,"d4c6b3","tile")
	_b(0,.135,4.79,25.8,.13,.46,"aaa69a","concrete")
	_kit.phase(2)
	_b(0,2.16,-5.55,25,3.75,8.8,"a9a08d","brick")
	_b(0,7.85,-3.05,25,7.76,13.9,"dacdb6","concrete")
	for s: float in [-1.,1.]:
		_b(s*12.36,2.12,-.06,.29,3.77,2.68,CREAM,"concrete")
		for i in 5:
			var z := -8.5+i*2.49
			for y: float in [6.,9.83]:
				_b(s*12.54,y,z,.16,2.46,1.63,CREAM,"concrete")
				_b(s*12.65,y,z,.08,2.18,1.41,"48615c","glass")
				_b(s*12.7,y,z,.08,2.17,.069,JADE,"wood")
				_b(s*12.7,y+.34,z,.08,.066,1.4,JADE,"wood")
				_b(s*12.68,y-1.21,z,.42,.13,1.87,"fcf3e4","concrete")
		_b(s*12.69,6.08,2.97,.39,11.16,.46,CREAM,"concrete")
	for i in 6:
		var x := -12.5+i*5.
		_b(x,2.15,3.71,.63,3.8,.62,CREAM,"concrete")
		_b(x,.74,3.71,.72,.94,.74,"8c897d","concrete")
		_b(x,1.24,3.71,.79,.09,.79,"aaa599","concrete")
		_b(x,3.56,3.71,.84,.27,.83,"f6eddb","concrete")
		_b(x,7.77,3.94,.37,7.74,.33,"f1e9d6","concrete")
		for y: float in [4.18,7.44,7.98,11.27]:
			_b(x,y,3.99,.59,.19,.43,"f6ecda","concrete")
		_kit.tube(Vector3(x+.23,4,3.94),Vector3(x+.23,11.73,3.94),.053,"937b63")
	_kit.phase(3)
	# Carry the same plaster, windows and downpipes around the back street.
	for i in 5:
		var rear := -10.+i*5.
		_b(rear,1.45,-10.04,2.13,2.58,.19,JADE,"wood")
		_b(rear,2.81,-10.39,2.59,.112,.95,"8a826f","steel")
		_b(rear,.151,-10.33,2.44,.159,.74,"aba395","concrete")
		_post(rear+2.32,-10.08,.16,11.69,.072,"8c8575")
		for s: float in [-1.,1.]:
			_b(rear+s*.51,1.96,-10.15,.82,1.04,.05,"4d6360","glass")
			_b(rear+s*.151,1.36,-10.19,.046,.4,.046,INOX,"steel")
			for y: float in [5.91,9.71]:
				var rx := rear+s*1.06
				_b(rx,y,-10.06,1.65,2.17,.19,CREAM,"concrete")
				_b(rx,y,-10.18,1.43,1.95,.07,"43645e","glass")
				_b(rx,y,-10.24,.072,1.96,.056,JADE,"wood")
				_b(rx,y+.31,-10.24,1.45,.081,.056,JADE,"wood")
				_b(rx,y-1.11,-10.22,1.76,.114,.39,"f3e9d2","concrete")
	for y: float in [3.85,7.65,11.46]:
		_b(0,y,-2.99,25.86,.3,14.47,"b29f83","concrete")
		_b(0,y+.14,-2.99,26.01,.11,14.66,CREAM,"concrete")
		_b(0,y-.2,4.1,25.87,.115,.26,"fcf3e4","concrete")
	for i in 10:
		var x := -11.25+i*2.5
		_arch(x,4.1)
		_arch(x,7.9)
		_b(x,12.53,3.97,2.54,.16,.44,CREAM,"concrete")
		_b(x-1.24,12.09,3.95,.29,.85,.38,"ddccb2","concrete")
		for j in 7:
			_post(x-.94+j*.314,3.96,11.71,12.48,.061,CREAM,"concrete")
			_post(x-.94+j*.314,3.96,11.91,12.21,.107,"d8c9af","concrete")
	_b(0,11.78,-3.1,25.05,.17,13.61,"978f80","concrete")
	_b(0,12.31,4.07,4.76,1.36,.45,"e0d3b9","concrete")
	_kit.quad(Vector3(-2.43,12.97,4.29),Vector3(0,14.14,4.29),Vector3(2.43,12.97,4.29),Vector3(0,12.97,4.29),CREAM,"concrete")
	for s: float in [-1.,1.]:
		_kit.beam(Vector3(s*2.65,12.95,4.17),Vector3(0,14.19,4.17),.59,.22,"ccb799","concrete")
		_b(s*2.23,12.48,4.25,.3,1.36,.37,"fbf2e0","concrete")
		_b(s*12.42,12.06,-3.22,.27,.67,13.99,CREAM,"concrete")
		_b(s*12.42,12.47,-3.22,.37,.16,14.04,"b7a38b","concrete")
		_b(s*6.1,12.48,-5,7.3,1.32,4.6,"bbad94","concrete")
		_b(s*6.1,13.19,-5,7.67,.18,4.87,"8e8877","concrete")
	_kit.tube(Vector3(0,12.96,4.28),Vector3(0,12.96,4.48),.54,"b6a78e","concrete",24)
	_kit.tube(Vector3(0,12.96,4.48),Vector3(0,12.96,4.51),.44,CREAM,"concrete",24)
	_sign("南",0,12.96,4.53,.57,"745e45")
	for i in 5:
		_shop(-10+i*5,i)
	_kit.phase(4)
	for x: float in [-9.13,-6.78,4.16,9.2]:
		_b(x,4.56,4.35,.88,.63,.5,"ded8c8","steel")
		_b(x,4.17,4.35,.84,.085,.52,"7e7972","steel")
		_kit.tube(Vector3(x+.13,4.56,4.58),Vector3(x+.13,4.56,4.63),.247,"595d58")
		for j in 7:
			_b(x+.13,4.36+j*.067,4.65,.46,.016,.03,"cccabb","steel")
	for x: float in [-12.23,-7.25,-2.25,2.75,7.75,12.26]:
		_b(x,3.6,4.35,.064,.07,1.09,BRONZE,"wood")
		_post(x,4.8,3.12,3.59,.018,"5f4833")
		_kit.ball(Vector3(x,2.87,4.8),Vector3(.36,.39,.36),"c53023")
		for y: float in [2.49,3.23]:
			_post(x,4.8,y-.034,y+.035,.18,"ddab57")
		_post(x,4.8,2.16,2.47,.04,"c54727","wood")
	for s: float in [-1.,1.]:
		_hedge(s*9.6,6.04,3.25)
		_bench(s*4.,6.17)

func _arch(x: float, base: float) -> void:
	var y := base+2.16
	var center := Vector3(x,y,4.011)
	_b(x,y-.77,3.97,2.07,1.56,.08,"48736c","glass")
	for i in 12:
		var a := PI*i/12.
		var b := PI*(i+1)/12.
		var p := center+Vector3(cos(a),sin(a),0)*1.035
		var q := center+Vector3(cos(b),sin(b),0)*1.035
		_kit.quad(center,q,p,center,"43645e","glass")
		_kit.beam(p+Vector3.BACK*.067,q+Vector3.BACK*.067,.16,.16,CREAM,"concrete")
		if i%3 == 0:
			_kit.beam(center+Vector3.BACK*.016,p+Vector3.BACK*.016,.035,.044,JADE,"wood")
	for dx: float in [-1.03,1.03]:
		_b(x+dx,y-.89,4.08,.155,1.81,.2,CREAM,"concrete")
		_b(x+dx,y,4.1,.25,.16,.23,"fbf4e7","concrete")
	for i in 3:
		_b(x-.53+i*.53,y-.77,4.041,.061,1.57,.056,JADE,"wood")
	for h: float in [.0,.68,1.49]:
		_b(x,y-h,4.04,1.96,.072,.064,JADE,"wood")
	_b(x,y+1.01,4.14,.2,.3,.19,"fcf1d8","concrete")
	_b(x,base+.65,4.12,2.11,.13,.33,"f2ead7","concrete")
	_b(x,base+.32,3.96,1.95,.5,.09,"a69a83","concrete")
	for i in 6:
		_post(x-.8+i*.32,4.11,base+.02,base+.61,.057,CREAM,"concrete")
		_post(x-.8+i*.32,4.11,base+.26,base+.46,.096,CREAM,"concrete")

func _shop(x: float, index: int) -> void:
	var color: String = ["843829","215653","4c372c","38556b","b45a27"][index]
	var nameplate: String = ["荣记饼家","青禾茶行","南街书局","永兴钟表","陈记糖水"][index]
	_b(x,2.03,1.19,4.97,3.56,.26,"463a31","wood")
	for s: float in [-1.,1.]:
		_b(x+s*1.51,1.6,1.39,1.53,2.34,.12,"4a6566","glass")
		for j in 3:
			_b(x+s*1.51,.69+j*.48,1.64,1.45,.059,.47,"ba8958","wood")
			if index==3 and j>0:
				for i in 3:
					var face := Vector3(x+s*1.51-.448+i*.448,.936+j*.48,1.73)
					_kit.tube(face,face+Vector3.BACK*.05,.19,"bfa571")
					face.z += .064
					_kit.tube(face-Vector3.BACK*.016,face,.166,CREAM)
					_kit.beam(face,face+Vector3(.054*i-.04,.11,.018),.021,.021,FRAME)
					_kit.beam(face,face+Vector3(-.106,-.01*i,.018),.021,.021,FRAME)
			elif index==2:
				for i in 12:
					var h := .272+.06*cos(i*3.7+j)
					_b(x+s*1.51-.605+i*.109,.72+j*.48+h*.5,1.66,.096,h,.26,["c79165","685044","739893","eac594","944f41"][(i+j)%5],"wood")
			else:
				for i in 5:
					var u := x+s*1.51-.53+i*.257
					var h := .25+.075*cos(i+j)
					var col: String = [color,"c6a263","e3d4b5"][(i+j)%3]
					if index==1:
						_post(u,1.66,.72+j*.48,.72+j*.48+h,.104,col)
						_post(u,1.66,.72+j*.48+h,.755+j*.48+h,.108,"dbba73")
					else:
						_b(u,.72+j*.48+h*.5,1.6,.21,h,.18,col)
		_b(x+s*.34,1.61,1.41,.64,2.43,.07,"334947","glass")
		_b(x+s*.11,1.57,1.5,.04,.46,.06,"d6b773","steel")
	_b(x,3.16,3.87,4.4,.83,.29,color,"wood")
	for h: float in [2.81,3.51]:
		_b(x,h,4.026,4.28,.027,.036,"d9b77d","steel")
	_sign(nameplate,x,3.17,4.05,.535,"fff1bf")
	for s: float in [-1.,1.]:
		_b(x+s*1.7,3.64,2.6,.78,.05,.19,GLOW,"light")

# Paired charging islands share a continuous photovoltaic roof. One free berth
# leaves its floor markings, plug, hose and protective kerbs in plain view.
func _terminal() -> void:
	_kit.phase(0)
	_b(0,.005,0,38,.09,26,"525c60","asphalt")
	for i in 5:
		var x := -9.6+4.8*i
		_b(x,.057,-1.85,.13,.014,14.87,"f7f8e5")
		if i < 4:
			_b(x+2.4,.058,-9.27,4.72,.014,.15,"f9f8e6")
			_b(x+2.4,.058,5.6,4.74,.014,.13,"f9f8e6")
			_b(x+2.4,.058,-1.82,3.02,.01,13.8,"48665d","asphalt")
	_b(0,.064,6.16,21.1,.012,.12,"fff6e3")
	for i in 9:
		_b(-15.+3.9*i,.064,10.1,2.15,.012,.13,"edca65")
	for x: float in [-10.,2.]:
		_b(x,.065,8.,2.7,.014,.16,"f6efe0")
		for d: float in [-1.,1.]:
			_kit.beam(Vector3(x+.48,.064,8.+d*.55),Vector3(x+1.6,.064,8),.21,.015,"f6efe0","paint")
	for s: float in [-1.,1.]:
		_b(s*16.,.13,-3.9,4.1,.16,17.5,"7e8d50","foliage")
		_b(s*13.96,.175,-3.9,.16,.24,17.5,"bebeb3","concrete")
	_kit.phase(1)
	for i in 5:
		var x := -9.6+4.8*i
		_b(x,.19,-4.15,.97,.28,8.68,"242426","concrete")
		for j in 11:
			_b(x,.2,-8.29+.81*j,.985,.265,.41,"efbe38")
		_b(x,.36,-4.15,1.01,.07,8.73,"a8a8a0","concrete")
		for s: float in [-1.,1.]:
			_post(x+s*.34,-.13,.38,1.24,.073,"edbc44")
			for h: float in [.71,1.01]:
				_post(x+s*.34,-.13,h,h+.12,.079,RUBBER)
	_kit.phase(2)
	for i in 5:
		var x := -9.6+4.8*i
		for z: float in [-6.5,-2.1]:
			_b(x,2.56,z,.27,4.38,.39,"bac2c6","steel")
			_b(x,.54,z,.46,.29,.58,"707a81","steel")
			for s: float in [-1.,1.]:
				_kit.beam(Vector3(x,3.81,z),Vector3(x,4.8,z+1.06*s),.24,.22,"b6bebb")
		_b(x,4.77,-4.3,.23,.31,10.43,INOX,"steel")
		for s: float in [-1.,1.]:
			_b(x+s*.37,4.58,-4.29,.06,.05,7.33,"f2fffb","light")
		_charger(x)
	_kit.phase(3)
	for i in 7:
		_b(0,4.97,-9.5+1.74*i,20.44,.145,.11,"909c9f","steel")
	for i in 18:
		for j in 5:
			_b(-9.52+1.12*i,5.114,-8.48+2.09*j,1.086,.086,2.04,"233d58","glass")
	for i in 19:
		_b(-10.08+1.12*i,5.1,-4.3,.047,.157,10.5,INOX,"steel")
	for i in 11:
		_b(0,5.162,-9.524+1.045*i,20.13,.016,.026,"96acb3","steel")
	_b(0,4.86,1.01,20.64,.64,.18,"e6e9e9","steel")
	_b(0,4.55,1.07,20.6,.08,.12,"137f86")
	_sign("南街公交首末站",0,4.89,1.125,.375,"0c525b")
	for i in 4:
		var x := -7.2+i*4.8
		_b(x,4.84,1.128,1.34,.48,.05,"166872")
		_sign("A0%d"%(i+1),x,4.85,1.18,.36)
	_kit.phase(4)
	_bus(-7.2,3.91,"17   东 港","128493")
	_bus(-2.4,4.58,"26   榕安里","117f94")
	_bus(7.2,7.56,"62   南 街","296ba0")
	for x: float in [-15.5,15.5]:
		for z: float in [-10.,-5.,.2]:
			_kit.tree(Vector3(x,.14,z),5.8+.48*cos(z))
	_b(-12.02,1.78,3,2.82,1.91,.2,"13363e","steel")
	_b(-12.02,2.47,3.13,2.69,.38,.08,"147778")
	_sign("公交三公司",-12.02,2.48,3.19,.25)
	for i in 3:
		_sign(["17   东   港","26   榕安里","62   南   街"][i],-12.02,2.02-i*.45,3.14,.24,"ace4c5")
	for s: float in [-1.,1.]:
		_post(-12.02+s*1.36,3,.06,2.83,.075,INOX)

func _charger(x: float) -> void:
	_b(x,1.47,-.94,.69,2.12,.53,"e9ae32","steel")
	_b(x,1.71,-.65,.56,1.16,.07,"2b363c","rubber")
	_b(x,2.03,-.61,.39,.29,.024,"649595","light")
	_b(x,2.43,-.94,.76,.16,.59,"edd693","paint")
	for s: float in [-1.,1.]:
		_b(x+s*.37,1.47,-.93,.15,.37,.16,FRAME,"rubber")
		var last := Vector3(x+s*.24,1.05,-.8)
		for i in 9:
			var t := (i+1)/9.
			var p := Vector3(x+s*(.24+.19*t+.26*sin(PI*t)),1.05+.44*t-.8*sin(PI*t),-.8-.16*t)
			_kit.tube(last,p,.033,RUBBER,"rubber",7)
			last = p
		_kit.beam(last,last+Vector3(s*.08,.22,.02),.095,.11,"677883")

func _bus(x: float, nose: float, route: String, accent: String) -> void:
	var body := "eef0ea"
	var glass := "182932"
	var z := nose-5.27
	# Body, undercarriage, continuous window belt, moulded roof and HVAC pack.
	_b(x,.62,z,2.15,.79,10.14,RUBBER,"rubber")
	_b(x,.97,z,2.45,.42,10.23,body,"steel")
	_b(x,2.04,z,2.46,1.81,10.26,glass,"glass")
	_b(x,2.97,z,2.39,.17,10.21,"243039","steel")
	_b(x,3.07,z,2.21,.14,10.05,body,"steel")
	_b(x,3.27,z-1.2,1.88,.3,4.36,"c4cdd2","steel")
	_b(x,3.415,z-1.2,1.62,.05,4.,body,"steel")
	_b(x,.807,z-5.129,2.41,1.033,.066,accent,"steel")
	_b(x,.92,z-5.17,1.96,.67,.044,body,"steel")
	_b(x,.724,z-5.21,.514,.165,.032,"3aaf62")
	for i in 5:
		_b(x,.944+i*.056,z-5.21,1.41,.026,.027,FRAME,"rubber")
	for s: float in [-1.,1.]:
		_b(x+s*1.091,.9,z-5.19,.142,.546,.048,"a72a1d","glass")
		_b(x+s*1.091,.96,z-5.22,.136,.106,.023,"f19a36","glass")
	_kit.sign(route.substr(0,2),Vector3(x,2.54,z-5.16),.248,"ffaf48",PI)
	for i in 3:
		_post(x,z-2.45+i*1.28,3.435,3.469,.51,FRAME)
		for j in 5:
			_b(x,3.49,z-2.82+i*1.28+j*.18,.87,.032,.044,"8a9396","steel")
	for s: float in [-1.,1.]:
		for dz: float in [-4.64,-.21,4.43]:
			var w := .92 if dz< -4. else (1.39 if dz>4. else 4.91)
			_b(x+1.134*s,.54,z+dz,.19,.5,w,accent,"steel")
		for axle: float in [-3.21,3.02]:
			var hub := Vector3(x+s*1.047,.561,z+axle)
			var outward := Vector3.RIGHT*s
			_kit.tube(hub,hub+outward*.2,.515,RUBBER,"rubber",20)
			_kit.tube(hub+outward*.2,hub+outward*.228,.329,"9fa9ad","steel",18)
			_kit.tube(hub+outward*.228,hub+outward*.247,.162,"4d565b")
			for i in 8:
				var p := hub+outward*.232+Vector3(0,cos(i*PI/4.),sin(i*PI/4.))*.238
				_kit.tube(p,p+outward*.01,.046,"31393d","rubber",6)
			for i in 10:
				var a := i*PI/10.
				var b := (i+1)*PI/10.
				var c := hub+outward*.171
				_kit.beam(c+Vector3(0,sin(a),cos(a))*.571,c+Vector3(0,sin(b),cos(b))*.571,.089,.083,accent)
		var side := x+s*1.232
		for j in 9:
			_b(side,2.025,z-4.99+j*1.25,.04,1.79,.093,"1a2125","rubber")
		_b(side,2.61,z,.045,.047,10.13,"505858","steel")
		_b(side,1.17,z,.061,.093,10.13,accent,"steel")
		_b(side,2.89,z,.051,.061,10.21,accent,"steel")
		for j in 6:
			_b(side,.87,z-4.97+j*.12,.05,.38,.052,"59686b","steel")
		_kit.sign("南 街 公 交",Vector3(side+s*.039,.977,z+.5),.24,accent,s*PI*.5)
		# Angled cheek joins the windscreen to the side glass.
		_kit.beam(Vector3(side,1.99,nose-.17),Vector3(x+s*1.065,1.99,nose),.084,1.92,glass,"glass")
		_kit.beam(Vector3(side,.72,nose-.17),Vector3(x+s*1.065,.72,nose),.09,.84,body)
		_kit.beam(Vector3(side,2.77,nose-.14),Vector3(x+s*1.49,2.84,nose+.17),.078,.064,FRAME)
		_kit.beam(Vector3(x+s*1.49,2.84,nose+.17),Vector3(x+s*1.49,2.49,nose+.21),.062,.071,FRAME)
		_b(x+s*1.49,2.37,nose+.21,.17,.41,.114,RUBBER,"rubber")
		_b(x+s*1.49,2.37,nose+.27,.124,.29,.017,INOX,"glass")
	# The passenger doors are set forward of the front axle and between axles.
	for offset: float in [-1.57,4.32]:
		var dx := x+1.278
		_b(dx,1.56,z+offset,.06,2.5,1.33,RUBBER,"rubber")
		for s: float in [-1.,1.]:
			_b(dx+.039,1.57,z+offset+s*.308,.025,2.13,.53,"394d54","glass")
			_b(dx+.064,1.23,z+offset+s*.308,.024,.034,.491,"e8c45c")
	_b(x,1.99,nose-.064,2.15,1.92,.147,glass,"glass")
	_b(x,2.7,nose+.024,1.94,.339,.029,"141818","rubber")
	_sign(route,x,2.703,nose+.05,.226,"ffaf48")
	_b(x,.76,nose-.064,2.14,.643,.147,body,"steel")
	_b(x,.407,nose-.05,2.24,.25,.17,accent,"steel")
	_b(x,.48,nose+.044,.514,.165,.032,"3aaf62")
	for s: float in [-1.,1.]:
		_kit.beam(Vector3(x+.71*s,1.22,nose+.032),Vector3(x+.71*s-.44,1.66,nose+.032),.026,.034,RUBBER)
		_kit.beam(Vector3(x+.71*s-.61,1.63,nose+.049),Vector3(x+.71*s-.11,1.75,nose+.049),.035,.027,RUBBER)
		_kit.beam(Vector3(x+.56*s,1.038,nose+.041),Vector3(x+1.07*s,1.22,nose+.025),.058,.057,"d6ffff","light")
		_b(x+s*.852,.695,nose+.031,.414,.185,.048,FRAME,"rubber")
		for i in 2:
			_kit.tube(Vector3(x+s*(.77+.155*i),.69,nose+.056),Vector3(x+s*(.77+.155*i),.69,nose+.073),.062,"d5f7ff","light")

# The entrance consists of real openings and single-sided glass sheets so the
# serving counter and dining furniture remain visible from the street.
func _canteen() -> void:
	_kit.phase(1)
	_b(0,.195,-1.78,17.24,.25,13.16,"b9af9d","concrete")
	_b(0,.328,-1.78,17.25,.03,13.16,"e2cfb0","tile")
	_b(0,.136,5.07,17.35,.13,.54,"b3ab99","concrete")
	_b(0,.253,4.86,17.34,.088,.35,"d3c6aa","concrete")
	_kit.beam(Vector3(0,.294,4.79),Vector3(0,.05,7.15),3.13,.109,"c9c2b5","concrete")
	for s: float in [-1.,1.]:
		for z: float in [4.79,5.98,7.1]:
			var y := .351-.104*(z-4.8)
			_post(s*1.47,z,y-.06,y+.81,.034,INOX)
		_kit.tube(Vector3(s*1.47,1.16,4.79),Vector3(s*1.47,.92,7.1),.041,INOX)
	_kit.phase(2)
	_b(0,2.35,-8.2,17.14,4.04,.27,"e9dfcc","tile")
	_b(0,2.35,-5.6,16.93,4.04,.15,"e6dcc4","tile")
	for s: float in [-1.,1.]:
		_b(s*8.48,2.34,-5.38,.23,4.06,5.5,"d6b88c","brick")
		for z: float in [-2.68,.37,3.87]:
			_b(s*8.45,2.33,z,.23,4.03,.231,BRONZE,"steel")
		for x: float in [1.78,5.04,8.32]:
			_b(x*s,2.32,3.87,.24,4.01,.29,BRONZE,"steel")
			_b(x*s,.64,3.87,.33,.61,.37,"9e8f7d","concrete")
		_b(s*5.04,2.34,-2.53,.28,4.05,.28,"e7dac4","concrete")
		_b(s*5.04,3.82,-2.53,.52,.22,.52,"eecc92","wood")
	for z: float in [-5.2,-2.53,.37,3.87]:
		_b(0,4.12,z,16.94,.35,.31,"e3d5bf","concrete")
	_kit.phase(3)
	_b(0,4.37,-1.75,17.81,.31,13.77,"dfdac6","concrete")
	_b(0,4.56,-1.75,17.51,.094,13.57,"aaa392","concrete")
	for s: float in [-1.,1.]:
		_b(s*8.73,4.7,-1.75,.26,.52,13.62,"97694f","steel")
		_b(s*8.45,2.04,.54,.09,3.39,6.57,"84a0a8","clear")
		_b(s*8.49,.5,.54,.16,.31,6.58,BRONZE,"steel")
		_b(s*8.49,3.48,.54,.16,.082,6.58,BRONZE,"steel")
		for j in 4:
			var x := s*(2.59+1.64*j)
			var p := Vector3(x-.82,.48,3.88)
			_kit.quad(p,p+Vector3.UP*3.38,p+Vector3(1.64,3.38,0),p+Vector3.RIGHT*1.64,"b1d0c8","clear")
			_b(x,.482,3.88,1.66,.27,.15,BRONZE,"steel")
			_b(x,3.29,3.88,1.66,.075,.15,BRONZE,"steel")
			_b(x+s*.817,2.09,3.88,.068,3.51,.13,BRONZE,"steel")
			_b(x,1.22,3.89,1.6,.056,.023,"e8c885","steel")
		# Open sliding doors leave an unobstructed line of sight.
		_b(s*1.459,1.73,3.95,.61,2.83,.04,"8cbca9","clear")
		_b(s*1.16,1.73,3.95,.07,2.83,.09,"744b34","steel")
		_post(s*1.28,4.02,1.26,2.1,.026,"c6975c")
		_b(s*5.42,4.97,-5.18,2.29,.78,1.28,"c4c5ba","steel")
		for j in 7:
			_b(s*5.42,4.71+j*.083,-4.526,2.08,.044,.05,"545f5d","steel")
		for j in 12:
			_b(s*(7.46+j*.088),2.06,4.03,.058,3.44,.09,"986949","wood")
	_b(0,3.44,3.9,3.45,.56,.15,"a5754e","wood")
	_b(0,4.25,5.025,17.93,1.23,.45,"805638","steel")
	_b(0,4.89,5.03,18.11,.13,.56,"a87854","steel")
	_b(0,3.64,5.035,18.09,.109,.54,"c9a170","steel")
	_b(0,3.76,4.42,17.42,.22,1.42,"c79567","wood")
	_b(0,3.64,4.92,17.52,.04,.067,GLOW,"light")
	_b(0,4.73,-8.41,17.41,.45,.25,"986e56","steel")
	_b(0,1.38,-8.39,2.55,2.49,.18,BRONZE,"steel")
	_b(0,2.81,-8.8,3.03,.146,1.38,"9d704e","steel")
	_b(0,.177,-8.77,2.94,.212,.87,"a59f90","concrete")
	for s: float in [-1.,1.]:
		_b(s*.61,1.83,-8.51,1.01,1.17,.066,"54666b","glass")
		_b(s*.163,1.2,-8.51,.058,.41,.11,INOX,"steel")
		_post(s*7.91,-8.46,.19,4.53,.076,"a49683")
		for i in 3:
			var x := s*(2.86+1.88*i)
			_b(x,2.21,-8.37,1.59,1.32,.16,BRONZE,"steel")
			_b(x,2.21,-8.47,1.41,1.17,.06,"526568","glass")
			_b(x,2.21,-8.53,.066,1.17,.074,BRONZE,"steel")
			_b(x,2.48,-8.53,1.42,.068,.074,BRONZE,"steel")
	for j in 11:
		_post(-7.52+1.5*j,4.52,3.63,3.673,.068,GLOW,"light")
	_kit.phase(4)
	_sign("榕 安 里  社 区 食 堂",0,4.28,5.3,.805,"fff6e2")
	_sign("午餐  11:00 – 13:30     晚餐  17:00 – 19:00",0,3.45,3.99,.14,"fff3d7")
	for s: float in [-1.,1.]:
		for j in 14:
			_b(s*(5.7+j*.205),4.26,5.28,.085,.96,.096,"b78053","wood")
		_hedge(s*5.15,5.77,4.6)
		for x: float in [2.63,6.3]:
			for z: float in [-1.13,1.97]:
				_table(x*s,z)
				_lamp(x*s,z)
	for x: float in [-6.42,-3.21,0.,3.21,6.42]:
		_counter(x,["主食","热菜","小炒","汤粥","结算"][roundi(x/3.21)+2])
	for j in 6:
		_b(0,4.11,-4.2+j*1.36,16.5,.068,.062,"f7eee1","steel")
		_b(0,4.008,-4.2+j*1.36,15.6,.06,.068,GLOW,"light")

func _counter(x: float, title: String) -> void:
	_b(x,.88,-3.75,3.216,1.06,1.22,"b37f50","wood")
	_b(x,1.414,-3.74,3.214,.123,1.43,"f9e8c7","tile")
	_b(x,1.293,-3.12,3.214,.061,.084,GLOW,"light")
	_b(x,1.92,-3.52,3.15,.79,.03,"a4c7c5","clear")
	_b(x,3.54,-3.37,3.23,1.37,.28,"784932","wood")
	for i in 17:
		_b(x-1.49+i*.186,3.54,-3.21,.089,1.31,.079,"a5734f","wood")
	_sign(title,x,3.28,-3.12,.378,"fff3d3")
	_b(x,2.88,-3.39,3.2,.068,.48,GLOW,"light")
	for s: float in [-1.,1.]:
		_post(x+s*1.57,-3.51,1.46,2.33,.024,INOX)
	_b(x,2.33,-3.56,3.2,.062,.28,INOX,"steel")
	if title == "结算":
		_b(x,1.76,-3.36,.51,.42,.097,FRAME,"steel")
		_b(x,1.76,-3.301,.46,.37,.035,"54888c","light")
		_post(x,-3.36,1.41,1.7,.054,FRAME)
	else:
		for i in 5:
			_b(x-1.14+i*.56,1.501,-3.94,.526,.114,.7,INOX,"steel")
			_b(x-1.14+i*.56,1.559,-3.94,.422,.039,.57,["db9c42","d86929","749438","ddb869","a3482d"][i])
		for i in 8:
			_post(x+1.18,-3.27,1.47+i*.028,1.49+i*.028,.127,"f6ebd5")

func _lamp(x: float, z: float) -> void:
	_post(x,z,2.73,4.27,.014,"4a3e35")
	_post(x,z,2.64,2.81,.073,"bb4d27")
	for i in 12:
		var a := Vector3(cos(i*PI/6.),0,sin(i*PI/6.))
		var b := Vector3(cos((i+1)*PI/6.),0,sin((i+1)*PI/6.))
		var p := Vector3(x,2.7,z)
		var q := p-Vector3.UP*.171
		_kit.quad(p+a*.071,p+b*.071,q+b*.35,q+a*.35,"dc682b","steel")
	_post(x,z,2.501,2.53,.342,"ffd497","light")

func _table(x: float, z: float) -> void:
	_b(x,1.104,z,1.64,.093,.88,"d8a367","wood")
	_b(x,1.159,z,1.63,.022,.875,"f7deb2","tile")
	for s: float in [-1.,1.]:
		_b(x+s*.63,.392,z,.063,.048,.77,FRAME,"steel")
		for side: float in [-1.,1.]:
			_kit.beam(Vector3(x+s*.63,.39,z+side*.335),Vector3(x+s*.63,1.07,z-side*.335),.063,.063,FRAME)
			var cx := x+side*.369
			var cz := z+s*.703
			_b(cx,.808,cz,.488,.083,.435,"abb477" if side>0. else "e3cdaa","wood")
			_b(cx,1.042,cz+s*.209,.46,.368,.092,"debd91","wood")
			_kit.ball(Vector3(cx,1.22,cz+s*.209),Vector3(.23,.069,.046),"debd91","wood")
			for u: float in [-.179,.179]:
				for v: float in [-.162,.162]:
					_b(cx+u,.565,cz+v,.038,.455,.038,"9c6f4d","wood")
	_post(x,z,1.172,1.32,.088,"d6c8a5","tile")
	_planting(Vector3(x,1.312,z),.36,false,.32)
