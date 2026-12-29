extends Node
# Exercise the real camera, UI and mouse routing in project.godot.
var game
var job
var output := ""
var failed := false
var t := 0.
var samples: Array[float] = []
var stamp := 0

func _ready() -> void:
	game = get_parent()
	job = game.order
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--frames="): output = arg.trim_prefix("--frames=")
	call_deferred("_run")

func _process(dt: float) -> void:
	t += dt
	var us := Time.get_ticks_usec()
	if t>1. and stamp: samples.append((us-stamp)*.001)
	stamp = us

func check(ok: bool,label: String) -> void:
	if not ok:
		failed = true
		push_error(label)

func wait_for(seconds: float) -> void:
	await get_tree().create_timer(seconds).timeout

func await_tool() -> void:
	for step in 1200:
		if job.path.is_empty() and not job.charges.busy() and game.tower._task<0: return
		await get_tree().process_frame
	check(false,"Worker did not finish")

func take(label: String) -> void:
	if output: print("CAPTURE ",label," frame=",Engine.get_process_frames())
	print("JOB ",job.job," ",label," ",job.state," cash=",job.cash," fine=",job.fine," stock=",job.stock," uses=",job.uses," releases=",game.tower.releases," splits=",game.tower.splits," removed=",game.tower.removed)
	if output:
		await RenderingServer.frame_post_draw
		var im := get_viewport().get_texture().get_image()
		check(im.save_png(output.path_join(label+".png"))==OK,"save failed")

func motion(p: Vector2,down: bool=false) -> void:
	var e := InputEventMouseMotion.new()
	e.position = p
	e.global_position = p
	if down: e.button_mask = MOUSE_BUTTON_MASK_LEFT
	get_viewport().push_input(e,true)

func button(p: Vector2,down: bool) -> void:
	var e := InputEventMouseButton.new()
	e.position = p
	e.global_position = p
	e.button_index = MOUSE_BUTTON_LEFT
	e.pressed = down
	get_viewport().push_input(e,true)

func click(p: Vector2) -> void:
	motion(p)
	button(p,true)
	button(p,false)

func hud_click(id: String) -> void:
	var control: Button = game.contract_hud._buttons[id]
	check(control.is_visible_in_tree() and not control.disabled,"Unavailable control "+id)
	if not control.is_visible_in_tree() or control.disabled: return
	click(control.get_global_rect().get_center())

func wait_receipt() -> void:
	for step in 120:
		if not job.settling: return
		await wait_for(.1)
	check(not job.settling,"Inspection timed out")

func target(x: float,y: float) -> Vector2:
	return game.cam.unproject_position(Vector3(x,y,-10.31))

# Glass and loose rubble cannot host charges. Search near the original
# screen target, using the same published surface as the actual click.
static func surface_near(order: Control,point: Vector2) -> Vector2:
	var camera: Camera3D = order.game.cam
	var bounds := order.get_viewport().get_visible_rect()
	var neighbors = order.game.tower.neighbors
	var batch = order.game.tower.pick_batch()
	# Scale the search to the actual camera. A high-resolution test
	# viewport can cover the entire old 48px search with a steel shutter.
	for step in range(0,maxi(49,ceili(bounds.size.y*.092)),2):
		for axis: Vector2 in [Vector2.LEFT,Vector2.RIGHT,Vector2.UP,Vector2.DOWN]:
			if step==0 and axis!=Vector2.LEFT: continue
			var p := point+axis*step
			if not bounds.has_point(p): continue
			var hit: Dictionary = order.pick(p,batch)
			if not order.charges.can_mount(hit): continue
			if neighbors:
				var eye := camera.project_ray_origin(p)
				var wall: Dictionary = neighbors.ray(eye,camera.project_ray_normal(p))
				if wall and eye.distance_squared_to(wall.at)<eye.distance_squared_to(hit.at): continue
			return p
	return Vector2.INF

func install_near(point: Vector2) -> bool:
	var p := surface_near(job,point)
	check(p.is_finite() and job.tool==0,"Select a visible solid member with the blast tool")
	if not p.is_finite() or job.tool!=0: return false
	var hit: Dictionary = job.pick(p)
	var count: int = job.charges.marked.size()
	click(p)
	var correct: bool = job.charges.marked.size()==count+1 and job.charges.marked.back().id==hit.part.id
	check(correct,"Mount the bomb on the clicked member")
	return correct

func ignite_at(point: Vector2) -> void:
	var before: int = job.uses
	var stock: int = job.stock[0]
	var removed: int = game.tower.removed
	if not install_near(point): return
	check(job.uses==before and job.stock[0]==stock,"Reserve stock only when fired")
	if before==0:
		await wait_for(.25)
		check(job.cash==0 and job.fine==0 and game.tower.removed==removed,"Installation alone must not cut or pay")
		if job.job==0: await take("01-installed")
	hud_click("ignite")
	await await_tool()
	check(job.charges.marked.is_empty() and job.uses==before+1 and job.stock[0]==stock-int(stock>0),"Charge exactly once per installed bomb")
	if job.stock[0]!=0: check(job.tool==0,"Keep the blast tool selected for the next installation")

func first_order() -> void:
	await ignite_at(target(-2.,5.24))
	await wait_for(.75)
	await take("02-first")
	check(job.cash>0 and job.state=="active" and job.uses==1,"First ignition pays for actual damage")
	await ignite_at(target(-9.2,5.24))
	await wait_for(3.1)
	await take("05-fold" if job.career else "03-fold")
	check(game.tower.releases>0 and game.tower.fixed!=null and game.tower.fixed.hi>0,"Local collapse leaves other office sections standing")
	await wait_for(1.1)
	if not job.career: await take("04-ground")
	# Aim through the current camera at the remaining facade. A loose
	# fragment crossing the ray is not a valid mounting surface.
	for at: Vector2 in [Vector2(3.25,5.24),Vector2(9.45,5.24),Vector2(-4.,16.),Vector2(7.,18.),Vector2(-9.,22.),Vector2(4.,27.),Vector2(3.,14.),Vector2(-6.,22.)]:
		if job.state!="active" or job.settling or job.stock[0]==0: break
		var q: Vector2 = target(at.x,at.y)
		if not job.pick(q).has("part"): continue
		await ignite_at(q)
		await wait_for(.75)
		for step in 30:
			if job.settling or not game.tower.falling(): break
			await wait_for(.1)
	await wait_receipt()

func _run() -> void:
	await wait_for(1.25)
	check(job.active and job.job==0 and not game.hud.visible,"Expected a live contract")
	motion(target(-2.,5.24))
	await wait_for(.18)
	await take("01-ready")
	await first_order()
	await take("05-won")
	check(job.state=="won" and job.credited==job.cash+ceili(job.time)*10,"First order incomplete")
	if failed:
		finish()
		return
	hud_click("next")
	await wait_for(.6)
	check(job.job==1 and job.tool==1 and job.cash==0,"Next must clear old order")
	await take("06-street")
	for y: float in [34.,24.,14.]:
		if job.state!="active" or job.settling: break
		var a := target(-8.,y)
		var b := target(8.,y)
		motion(a)
		button(a,true)
		for k in 8:
			motion(a.lerp(b,(k+1.)/8.),true)
			await wait_for(.036)
		if y==34.: await take("07-line")
		button(b,false)
		await await_tool()
		await wait_for(.38)
		await take("drill-"+str(int(y)))
	check(job.stock[1]<3 and job.cash>0,"A cut must consume a tool and earn money")
	if job.state=="active" and not job.settling: hud_click("blast")
	for p: Vector2 in [Vector2(3.,44.),Vector2(-8.,44.),Vector2(-3.,19.)]:
		if job.state!="active" or job.settling: break
		await ignite_at(target(p.x,p.y))
		await wait_for(.75)
	await wait_for(1.9)
	await wait_receipt()
	await take("08-end")
	check(job.state=="won" and job.fine==0,"Undamaged street should win")
	if "--showcase" in OS.get_cmdline_user_args():
		await wait_for(.9)
		finish()
		return
	hud_click("retry" if job.state!="active" else "reset")
	await wait_for(.22)
	hud_click("blast")
	await ignite_at(target(-3.,3.))
	await wait_for(.36)
	await take("09-fine")
	check(job.fine==450 and job.stock[0]==2,"Red zone should deduct exactly once")
	# Deliberately waste the remaining stock on tiny, separated strokes.
	for p: Vector2 in [Vector2(4.,40.),Vector2(6.,24.)]:
		await ignite_at(target(p.x,p.y))
		await wait_for(.15)
	check(job.stock==[0,3] and job.tool==1,"Switch back to the drill when the bombs run out")
	for y: float in [15.,22.,29.]:
		var start := target(-9.,y)
		var end := target(-7.,y)
		motion(start)
		button(start,true)
		motion(end,true)
		button(end,false)
		await await_tool()
		await wait_for(.12)
	await wait_for(1.45)
	await take("10-loss")
	check(job.state=="lost" and job.stock==[0,0],"Out of tools should fail")
	hud_click("retry")
	await wait_for(.2)
	check(job.fine==0 and job.cash==0 and job.stock==[3,3],"Restart should restore tool stock")
	hud_click("blast")
	await ignite_at(target(5.,25.))
	# Advance the last fraction of the timer independently of tool exhaustion.
	job.time = .09
	await wait_for(.22)
	check(job.state=="lost" and job.stock[0]>0,"Timeout should fail")
	hud_click("retry")
	await wait_for(.2)
	check(job.state=="active" and job.cash==0 and not job.started,"Loss retry")
	hud_click("lab")
	await wait_for(.16)
	check(not job.active and game.hud.visible,"Lab should remain available")
	click(Vector2(86,275))
	await wait_for(.18)
	check(job.active and job.job==1,"Return to contract")
	finish()

func finish() -> void:
	samples.sort()
	var sum := 0.
	for f in samples: sum += f
	print("INPUT failed=",failed," frames=",samples.size()," fps=",1000.*samples.size()/sum," p95=",samples[ceili(samples.size()*.95)-1]," p99=",samples[ceili(samples.size()*.99)-1]," max=",samples[-1])
	# The block driver advances all plots directly even when a tower
	# has disabled its own physics callback.
	game.set_process(false)
	game.set_physics_process(false)
	game.tower.set_physics_process(false)
	await game.fx.drain_for_exit()
	get_tree().quit(int(failed))
