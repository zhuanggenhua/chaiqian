extends SceneTree
## Compare the same motion, material payload and geometry on the real renderer.
## The dummy backend has no MultiMesh storage and cannot certify readback.
const Pile = preload("res://office/pile.gd")
const Native = preload("res://office/native_frame.gd")
var bad := 0
var reads := 0

func _initialize() -> void:
	_run.call_deferred()

func _fixture(bulk: bool,count: int) -> Pile:
	var pile := Pile.new()
	pile.kernel = Native.create()
	pile._bulk_draw = bulk
	root.add_child(pile)
	pile.set_process(false)
	pile.set_physics_process(false)
	pile._rng.seed = 421
	for i in count:
		var p := Pile.Piece.new()
		p.size = Vector3(.13+i*.002,.54,.39)
		p.material = i%4
		p.tier = i%3
		p.transform = Transform3D(Basis.from_euler(Vector3(.17,i*.008,.83)),Vector3(i,4,1))
		pile._mark(p)
		pile._track(p,true)
		pile.pool.append(p)
	return pile

func _verify(pile: Pile) -> void:
	for p in pile.pool:
		reads += 1
		var pose := p.batch.get_instance_transform(p.slot)
		var detail := p.batch.get_instance_custom_data(p.slot)
		if not pose.is_equal_approx(p.transform.scaled_local(p.size)) or not detail.is_equal_approx(p.detail):
			if bad<2: print("MISMATCH ",p.slot," ",pose," ",detail," expected ",p.transform.scaled_local(p.size)," ",p.detail)
			bad += 1

func _run() -> void:
	if DisplayServer.get_name()=="headless":
		print("PILE_UPLOAD requires a renderer")
		quit(2)
		return
	for count in [32,160,632]:
		var modes := [_fixture(false,count),_fixture(true,count)]
		var times := [[],[]]
		for step in 92:
			for n in 2:
				var mode := (step+n)%2
				var pile: Pile = modes[mode]
				for p in pile.pool: p.position.y += .02
				pile._draw_pending = true
				var start := Time.get_ticks_usec()
				pile._process(0.)
				if step>=12: times[mode].append(Time.get_ticks_usec()-start)
			await RenderingServer.frame_post_draw
			if step in [11,67,91]:
				for pile in modes: _verify(pile)
		for mode in 2:
			var pile: Pile = modes[mode]
			var park: Pile.Piece = pile.pool.front()
			pile._track(park,false)
			var dead: Pile.Piece = pile.pool.pop_back()
			pile._track(dead,false,true)
			dead.batch.set_instance_transform(dead.slot,Transform3D(Basis.from_scale(Vector3.ZERO),Vector3.ZERO))
			pile._process(0.)
			await RenderingServer.frame_post_draw
			_verify(pile)
			if dead.batch.get_instance_transform(dead.slot).basis.x.length()>0.: bad += 1
			pile._track(park,true)
			pile._track(dead,true)
			dead.sync()
			dead.batch.set_instance_custom_data(dead.slot,dead.detail)
			pile.pool.append(dead)
			pile._process(0.)
			await RenderingServer.frame_post_draw
			_verify(pile)
			times[mode].sort()
			print("UPLOAD count=",count," bulk=",mode," median_us=",times[mode][40]," p95=",times[mode][76]," pages=",pile.uploads)
			for p in pile.pool: p.free()
			pile.pool.clear()
			pile.free()
	print("UPLOAD reads=",reads," errors=",bad)
	quit(1 if bad else 0)
