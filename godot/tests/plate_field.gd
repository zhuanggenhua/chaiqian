extends SceneTree
## godot --headless --path godot --script res://tests/plate_field.gd
## Independent of the tower solver. Supply four arbitrary sloping deck poses,
## keep all of them in the nominally supported cluster and test the actual
## material map used by mounted equipment, picking, moving balls and cuts.
const Structure = preload("res://office/structure.gd")
const EDGES = [[0,1],[0,2],[1,3],[2,3]]
var checks := 0
var failures := 0
var t := Structure.new()
var bay: Array[Structure.Unit] = []
var worst := 0.

func _initialize() -> void:
	call_deferred("_test")

func check(ok: bool,label: String) -> void:
	checks += 1
	if not ok:
		push_error(label)
		failures += 1

func update_edges(mask: int) -> void:
	t.begin_flex()
	for i in EDGES.size():
		if not mask&(1<<i): continue
		var a := bay[EDGES[i][0]]
		var b := bay[EDGES[i][1]]
		t.flex_edge(a,b,a.draw.transform,b.draw.transform,1.)
	t.end_flex()

func point(q: int,rest: Vector3) -> Vector3:
	var u := bay[q]
	return u.draw.transform*t.floors[u.ids.front()].deformed_point(rest)

func _test() -> void:
	root.add_child(t)
	t.build()
	t.fixed = Structure.Cluster.new()
	t.fixed.units.assign(t.units)
	t.clusters.append(t.fixed)
	bay.resize(4)
	for level in [15,5]: # Also exercise the two-storey setback.
		for u in t.units:
			if u.level==level:
				bay[u.quadrant] = u
				var rot := Basis(Vector3.BACK,.037*float(u.quadrant-1))
				var center := u.center
				var move := Vector3(.12,-.3,-.02)*float(u.quadrant)
				u.draw.transform = Transform3D(rot,center-rot*center+move)
		update_edges(15)
		var hub := Vector3(0.,(level+1)*Structure.H-.17,0.)
		for q in 4:
			var axis := Vector3(10. if q&1 else -10.,0.,0.)
			var other := Vector3(0.,0.,7. if q&2 else -7.)
			for site in [hub,hub+axis,hub+axis*.25,hub+other,hub+other*.25]:
				var across := q^(2 if site.x!=0. else 1)
				worst = maxf(worst,point(q,site).distance_to(point(across,site)))
			worst = maxf(worst,point(q,hub).distance_to(point(q^3,hub)))
			var sample := hub+axis*.23+other*.15
			var f := t.floors[bay[q].ids.front()]
			var back := f.rest_point(f.deformed_point(sample))
			check(back.distance_to(sample)<.0001,"Lost material point on a folded slab")
		check(worst<.0001,"Bent edges or shared central node separated")
		check(bay[0].flex_revision>0,"No change to slab collision proxies")
		var last := bay[0].flex_revision
		update_edges(15)
		check(last==bay[0].flex_revision,"Identical input needlessly invalidated the proxy")
		var steps := Vector3.RIGHT
		var base := hub+Vector3.FORWARD*7.
		var curve := (point(0,base-steps*2.)+point(0,base-steps*4.))*.5-point(0,base-steps*3.)
		check(curve.length()>.0001,"Half-span moved rigidly")
		if level==15: update_edges(0)
	var window := Vector3(2.36,19.72,-10.31)
	var probe := point(1,window)
	var from := probe+Vector3.FORWARD*2.
	var engine = preload("res://office/native_frame.gd").create()
	if engine:
		for j in range(-36,37):
			var eye := from+Vector3(j*.26,sin(j*.31)*1.91,0)
			t.surface_kernel = null
			var expected := t.ray(eye,Vector3.BACK)
			t.surface_kernel = engine
			var actual := t.ray(eye,Vector3.BACK)
			check(actual.get("part")==expected.get("part"),"Native ray part %d"%j)
			if expected and actual:
				check(expected.at.distance_to(actual.at)<.001 and expected.normal.dot(actual.normal)>.999,"Native ray point %d"%j)
	var ray := t.ray(from,Vector3.BACK)
	var ball := t.sweep_ball(from,Vector3.BACK*4.,.01)
	check(ray and ray.part.material==Structure.Surface.GLASS and ray.part.cell==82,"Ray missed inset glass in a supported bay")
	check(ball and ray and ball.part==ray.part and ray.at.distance_to(ball.at)<.005,"Sweep and picking disagree on a folded surface")
	if ray:
		var deck := t.unit_of[ray.part.cell]
		var marked: Vector3 = deck.draw.transform*ray.part.deformed_point(ray.rest_local)
		check(marked.distance_to(ray.at)<.0001 and ray.at.distance_to(probe)<.01,"Mark drifted away from bent face")
		check(t.request_cut(ray.at,.38),"Could not queue cut on moving supported window")
		while t._task>=0:
			t.finish_cut()
			await physics_frame
		check(t.ray(from,Vector3.BACK).get("part")!=ray.part,"Picking hit removed glass")
		var hole := t.sweep_ball(from,Vector3.BACK*3.,.01)
		check(ray.part.vox!=null and hole.get("part")!=ray.part,"Probe hit already removed material")
	var seam := Vector3(0.,21.4,-7.)
	update_edges(14)
	check(point(0,seam).distance_to(point(1,seam))>.05,"Torn edge still glued")
	check(point(2,Vector3(0.,21.4,7.)).distance_to(point(3,Vector3(0.,21.4,7.)))<.0001,"Unrelated seam broke")
	update_edges(0)
	for q in 4:
		check(point(q,seam).distance_to(bay[q].draw.transform*seam)<.0001,"Residual displacement after complete release")
	t.queue_free()
	await physics_frame
	print("PLATE checks=",checks," failures=",failures," worst_edge=",worst)
	quit(int(failures>0))
