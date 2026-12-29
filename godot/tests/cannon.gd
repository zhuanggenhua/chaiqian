extends "res://tests/contracts.gd"
## Inputs only. Run the normal main scene with -- --gun-test.
var gun
var cursor := 0
var release_at := -1.
var worst := 0.
var phase := "entry"
var peak_phase := ""
var previous := 0
var contacts := {}
var chained := false
var slow_frames := 0
var long_frames := 0
var peak_pieces := 0
var _timing_only := "--timing-only" in OS.get_cmdline_user_args()
var peak_draws := 0
var peak_primitives := 0

func _process(dt: float) -> void:
	super(dt)
	peak_pieces = maxi(peak_pieces,game.tower.pile.pool.size())
	if not _timing_only:
		peak_draws = maxi(peak_draws,RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_DRAW_CALLS_IN_FRAME))
		peak_primitives = maxi(peak_primitives,RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_PRIMITIVES_IN_FRAME))
	if samples.size()>previous:
		previous = samples.size()
		if samples[-1]>16.667: slow_frames += 1
		if samples[-1]>33.333: long_frames += 1
		if samples[-1]>worst:
			worst = samples[-1]
			peak_phase = phase
	if release_at<0. and game.tower.releases>0:
		release_at = t
		print("Loss of support t=",snappedf(t,.01),"s")
	while cursor<game.tower.history.size():
		var item: Dictionary = game.tower.history[cursor]
		cursor += 1
		if item.event in ["projectile_cut","cluster_cut","rubble_cut"]:
			print("t=%.3f %s shot=%d removed=%d bounce=%d at=%s"%[t,item.event,item.shot,item.removed,item.bounce,item.point])
			if item.event=="projectile_cut":
				if item.bounce>contacts.get(item.shot,999): chained = true
				contacts[item.shot] = item.bounce
		elif item.event=="crumble":
			print("t=%.3f crumble floor=%d segment=%d shock=%.2f"%[t,item.level,item.quadrant,item.shock])

func key(code: Key) -> void:
	var ev := InputEventKey.new()
	ev.keycode = code
	ev.pressed = true
	get_viewport().push_input(ev,true)
	ev.pressed = false
	get_viewport().push_input(ev,true)

func snap(label: String) -> void:
	phase = label
	if output and DisplayServer.get_name()!="headless": await take(label)
	var tw = game.tower
	var largest := 0
	var units := 0
	var top := 0.
	for g in tw.clusters:
		if g==tw.fixed: continue
		units += g.units.size()
		largest = maxi(largest,g.units.size())
		for u in g.units:
			top = maxf(top,(g.pose*u.center).y)
	var pile_top := 0.
	var stacked := 0
	var settled := 0
	for piece in tw.pile.pieces:
		pile_top = maxf(pile_top,piece.position.y)
		var motion: PackedVector3Array = tw.pile._motion(piece)
		if motion[0].y>0. or piece.freeze or motion[1].length_squared()<.32:
			settled += 1
			if piece.position.y>.9: stacked += 1
	print("PILE ",label," t=%.3f"%t," units=",units," largest=",largest," top=%.2f"%top," crumbled=",tw.crushed_units," members=",tw.pile.deposited," recuts=",tw.pile.secondary_count," pieces=",tw.pile.pieces.size()," settled=",settled," stacked=",stacked," pile_top=%.2f"%pile_top)
	print("%s %.3fs shots=%d full=%d flying=%d bounce=%d hits=%d bank=%d falling=%d cash=%d state=%s"%[label,t,gun.shots,gun.full_shots,gun.balls.size(),gun.bounces,game.tower.projectile_cuts,game.tower.projectile_rebound_cuts,game.tower.debris_cuts,job.cash,job.state])

func can_shoot() -> bool:
	return job.state=="active" and not job.settling and job.tool==2 and job.time>0. and job.stock[2]!=0

func shoot(x: float,y: float,label: String,duration: float=1.06) -> void:
	if not can_shoot(): return
	phase = label
	var p: Vector2 = game.cam.unproject_position(Vector3(x,y,gun.face))
	motion(p)
	await wait_for(.18)
	if not can_shoot(): return
	var before: int = gun.shots
	var stock: int = job.stock[2]
	button(p,true)
	await wait_for(duration)
	if not can_shoot():
		button(p,false)
		check(gun.shots==before and not gun.charging,"Settlement cancels charge without firing")
		return
	check(gun.charging,"Expected active charge at "+str(p))
	if label=="bank" or label=="pierce": await snap(label+"-hold")
	print("launch ",label," direction=",gun.direction," power=",gun.power," pixel=",p)
	button(p,false)
	check(gun.shots==before+1,"Release should fire exactly once")
	check(job.stock[2]==stock-int(stock>0),"Each shot must spend one ball from finite stock")
	await wait_for(.09)
	if label=="bank" or label=="pierce": await snap(label+"-launch")
	await wait_for(.39)
	await snap(label+"-flight")

func finish_office() -> void:
	await shoot(-2.,6.2,"lower")
	await wait_for(.6)
	await shoot(-9.2,6.2,"edge")
	await wait_for(.6)
	await snap("04-damage")
	var upper: Array[Vector2] = [Vector2(-4.,25.),Vector2(12.,25.),Vector2(7.,26.),Vector2(9.,29.),Vector2(-9.,26.),Vector2(0.,31.),Vector2(12.,31.)]
	var index: int = 0
	for pt: Vector2 in [Vector2(9.,6.),Vector2(-7.,19.),Vector2(-10.,17.),Vector2(-7.,21.),Vector2(-9.,17.),Vector2(-6.,18.),Vector2(-9.,26.),Vector2(-9.,15.),Vector2(-9.,14.),Vector2(-8.,17.)]:
		if not can_shoot() or not game.tower.fixed: break
		var aim: Vector2 = pt
		# Wait for the second drop to reach the ledger, then lift the aim
		# clear of the accumulated rubble if more work is still needed.
		if game.tower.releases>=2:
			for step in 40:
				if not can_shoot() or not game.tower.falling(): break
				await wait_for(.1)
			if not can_shoot(): break
			aim = upper[index%upper.size()]
			index += 1
		await shoot(aim.x,aim.y,"support"+str(gun.shots))
		await wait_for(.6)

func survey() -> void:
	var bill := int(job.company_cash)
	var before := int(game.tower.pile.secondary_count)
	var taps := int(game.tower.pile_hits)
	var panel = game.contract_hud
	var btn: Button = panel._buttons.survey
	click(btn.get_rect().get_center())
	await wait_for(1.6)
	check(panel.is_surveying(),"Inspect the cleared lot")
	await snap("09-yard")
	if "--detail" in OS.get_cmdline_user_args():
		# Inspect one of the fragments through the normal orbit/zoom
		# controls. Keep the centre of the working area on screen.
		for i in 3:
			var wheel := InputEventMouseButton.new()
			wheel.position = Vector2(800,450)
			wheel.button_index = MOUSE_BUTTON_WHEEL_UP
			wheel.pressed = true
			get_viewport().push_input(wheel,true)
			wheel.pressed = false
			get_viewport().push_input(wheel,true)
			await wait_for(.17)
		await wait_for(.7)
		await snap("09-detail")
	var target_pos := Vector2.ZERO
	# A surviving bay keeps the camera high. Find a visible fragment
	# through the live picking ray rather than assuming a centred heap.
	var bounds: Rect2 = get_viewport().get_visible_rect().grow(-92.)
	for piece: Node3D in game.tower.pile.pieces:
		if not game.cam.is_position_in_frustum(piece.global_position): continue
		var pos: Vector2 = game.cam.unproject_position(piece.global_position)
		if not bounds.has_point(pos): continue
		var hit: Dictionary = job.pick(pos)
		if not hit.get("pile",false): continue
		target_pos = pos
		break
	check(target_pos!=Vector2.ZERO,"The rubble must still be selectable")
	if target_pos!=Vector2.ZERO:
		click(target_pos)
		await wait_for(.38)
		await snap("10-rehit")
		check(game.tower.pile_hits>taps,"Survey click must reach the pile")
		await wait_for(1.5)
	click(btn.get_rect().get_center())
	await wait_for(.5)
	check(not panel.is_surveying() and job.company_cash==bill,"No duplicate settlement")
	print("SURVEY before=",before," after=",game.tower.pile.secondary_count," hits=",game.tower.pile_hits-taps," paid=",bill," after_payment=",job.company_cash)
	await snap("11-invoice")

func _run() -> void:
	gun = game.cannon
	await wait_for(1.25)
	print("Viewport ",get_viewport().get_visible_rect().size," CPU ",OS.get_processor_name()," physics Hz ",Engine.physics_ticks_per_second)
	if job.job!=2: key(KEY_3)
	await wait_for(.3)
	check(job.job==2 and gun.visible,"Cannon job")
	var pos: Vector2 = game.cam.unproject_position(gun.HOME)
	motion(pos)
	await wait_for(.32)
	await snap("01-place")
	click(pos)
	check(gun.deployed and not job.started and gun.shots==0,"Deployment must not fire")
	await wait_for(.4)
	key(KEY_V)
	await wait_for(.55)
	await shoot(4.,-1.3,"bank",.76)
	await wait_for(.36)
	await snap("02-skipped")
	await wait_for(.65)
	key(KEY_V)
	await shoot(-6.,23.,"pierce")
	await wait_for(.64)
	await snap("03-penetration")
	await finish_office()
	await wait_for(1.35)
	await snap("05-fold")
	await wait_for(1.8)
	await snap("06-contact")
	await wait_for(2.7)
	await snap("07-landing")
	await wait_for(3.15)
	for i in 15:
		if not can_shoot(): break
		await shoot((i%5)*4.-8.,21.+4.*floori(i/5.),"cleanup"+str(i))
		await wait_for(1.25)
	await wait_receipt()
	await snap("08-rest")
	var tw = game.tower
	if "--compare" in OS.get_cmdline_user_args() and output:
		# Historical 1600 x 900 settlement still. The old recorder did
		# not save the camera pose. Reproject its pavement intersections
		# for a diagnostic still, then restore the current follow view.
		var view: Transform3D = game.cam.transform
		game.follow = false
		game.stabilizer = 0.
		var eye := Vector3(-32.97234,61.96440,-111.48356)
		var sight := Vector3(sin(.49)*cos(.58388),-sin(.58388),cos(.49)*cos(.58388))
		game.cam.look_at_from_position(eye,eye+sight)
		await get_tree().process_frame
		await take("previous-camera")
		game.cam.transform = view
		game.follow = true
	if "--survey" in OS.get_cmdline_user_args() and job.state=="won":
		await survey()
	print("AFTERMATH concrete=",tw.concrete_members," glass=",tw.broken_glass," steel=",tw.bent_steel," vox_by_material=",tw.material_loss," motion_peak=",peak_pieces," draws_peak=",peak_draws," primitives_peak=",peak_primitives," recovered=",tw.recycled," company=",job.company_cash)
	print("HEAP fragments=",tw.pile.pieces.size()," peak=",tw.pile.peak_active," fallback=",tw.pile.fallback_count," peak_ms=",tw.pile.max_ms)
	print("CHAIN same_shot=",chained," frames_over_16ms67=",slow_frames," frames_over_33ms33=",long_frames)
	check(chained,"Expected another damaging hit after the same ball bounced")
	print("RESULT shots=",gun.shots," bounces=",gun.bounces," cuts=",tw.projectile_cuts," voxels=",tw.projectile_removed," rebound_cuts=",tw.projectile_rebound_cuts," rebound_voxels=",tw.projectile_rebound_removed," debris_cuts=",tw.debris_cuts," debris_voxels=",tw.debris_removed," rubble=",tw.rubble_cuts," cluster=",tw.cluster_cuts," splits=",tw.splits," cash=",job.cash," state=",job.state," bodies=",tw.peak_bodies," phase=",peak_phase," max_request_ms=",tw.max_request_ms," max_apply_ms=",tw.max_apply_ms," max_split_ms=",tw.max_split_ms)
	check(tw.projectile_rebound_removed>0,"No rebound damage")
	check(tw.projectile_removed>tw.projectile_rebound_removed,"No direct damage")
	# A bay may break up directly on the street. debris.gd separately
	# drives compound impacts into standing and moving floor sections.
	check(tw.releases>0 and tw.debris_removed>0 and tw.debris_fixed_cuts>0,"No secondary damage to standing sections")
	check(tw.debris_cuts==tw.cluster_cuts+tw.rubble_cuts and tw.rubble_cuts>0,"Account for actual debris contacts")
	check(tw.crushed_units>0 and tw.pile.secondary_count>0 and tw.pile.pieces.size()>tw.crushed_units,"Expected persistent secondary debris")
	check(tw.broken_glass>0 and tw.bent_steel>0 and tw.concrete_members>0,"Missing facade or structural material")
	check(job.finished==1 and job.company_cash==job.cash+ceili(job.time)*10,"Contract book must agree with settlement")
	check(job.state=="won","Cannon job incomplete")
	finish()
