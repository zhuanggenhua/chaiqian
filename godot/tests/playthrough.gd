extends "res://tests/stages.gd"
## Main scene, mouse and keyboard only. Run with -- --playthrough --no-mcp.
## --from-second skips the opening, --from-third tests 03 to 08. --frames=DIR is optional.

func take(label: String) -> void:
	# Shared drivers also take their own construction snapshots.
	if not label.begins_with("play-") or label.ends_with("-flight"): return
	await super(label)

func _run() -> void:
	gun = game.cannon
	if DisplayServer.get_name()=="headless":
		get_tree().root.size = Vector2i(1600,900)
		output = ""
	await wait_for(1.35)
	var sheet: Control = game.desk.stages
	var first := 0
	if "--from-second" in OS.get_cmdline_user_args(): first = 1
	if "--from-third" in OS.get_cmdline_user_args(): first = 2
	check(game.firm.path.is_empty() and sheet._path.is_empty(),"Gameplay tests require in-memory records")
	check(sheet.is_visible_in_tree() and sheet.selected==0 and sheet.best.count(0)==8,"New players start at 01")
	if not failed and first==0:
		await take("play-select")
		await _check_menu(sheet)
		if not failed: await _check_opening(sheet)
	elif not failed:
		key(KEY_2 if first==1 else KEY_3)
		key(KEY_ENTER)
		await wait_for(.6)
	if not failed and first<2:
		_check_street_start()
		if not failed: await _lose_street(sheet)
		if not failed: await _win_street(sheet)
		if not failed:
			key(KEY_SPACE)
			await wait_for(.65)
	if not failed: await _enter_cannon(sheet)
	if not failed: await _street_challenges(sheet)
	if not failed:
		await blueprints()
		check(sheet.is_visible_in_tree() and sheet.selected==7,"Final next button returns to 08 in the selector")
		check(sheet.best.count(0)==first and sheet.resume_index()==0,"All played stages recorded")
		check(game.firm.cash==game.firm.START and game.firm.count_done()==0,"Arcade results do not pay the company")
		if not failed: await take("play-complete")
	print("PLAYTHROUGH passed=",not failed," start=",first+1," best=",sheet.best," company=",game.firm.cash)
	finish()

func _check_menu(sheet: Control) -> void:
	# Pick a challenge with no matching company job, then try both ways back.
	key(KEY_6)
	for via_button: bool in [true,false]:
		await wait_for(.35)
		click(sheet.company.get_global_rect().get_center())
		await wait_for(.45)
		check(not sheet.visible and game.desk.canvas.is_visible_in_tree(),"Company opened from challenge")
		if via_button: await office_click("stages")
		else: key(KEY_ESCAPE)
		await wait_for(.3)
		check(sheet.is_visible_in_tree() and sheet.selected==5,"Company return should preserve 06")
		if failed: return
	key(KEY_1)
	await wait_for(.4)
	key(KEY_ENTER)
	await wait_for(.55)
	check(job.stage==0 and job.active and not job.started,"Enter first job with no running timer")
	if failed: return
	var clock_before: float = job.time
	if not install_near(target(-2.,5.24)): return
	await wait_for(.25)
	check(job.charges.marked.size()==1 and not job.started,"Placement alone must not start billing")
	await take("play-armed")
	hud_click("undo")
	await wait_for(.2)
	check(job.charges.marked.is_empty() and job.time==clock_before and job.uses==0 and job.cash==0,"Free undo before ignition")
	if not install_near(target(-2.,5.24)): return
	key(KEY_R)
	await wait_for(.35)
	check(not job.started and job.charges.marked.is_empty() and game.tower.fixed.units.size()==244,"Retry restores a clean opening site")
	key(KEY_ESCAPE)
	await wait_for(.45)
	check(sheet.is_visible_in_tree() and sheet.selected==0 and sheet.best[0]==0,"Leaving unplayed 01 keeps the selection")
	print("PLAY_MENU preserved=06 undo_uses=",job.uses," timer=",job.time)

func _check_opening(sheet: Control) -> void:
	await _opening_replay()
	if failed: return
	var receipt: int = job.credited
	check(receipt==job.cash+ceili(job.time)*10 and sheet.best[0]==receipt,"Record the first score and time bonus once")
	check(sheet.resume_index()==1 and job.inspection_elapsed<=job.CHAIN_SECONDS+.2,"02 is next after a bounded inspection")
	if not game.contract_hud.is_surveying():
		await take("play-first-win")
		hud_click("survey")
		await wait_for(.5)
	check(game.contract_hud.is_surveying() and game.tower.pile.deposited>0,"Survey retains the actual debris")
	hud_click("survey")
	await wait_for(.3)
	check(not game.contract_hud.is_surveying() and job.credited==receipt and sheet.best[0]==receipt,"Survey preserves the invoice")
	print("PLAY_FIRST uses=",job.uses," net=",job.cash," score=",receipt," seconds=",job.time)
	hud_click("next")
	await wait_for(.6)

func _check_street_start() -> void:
	check(job.stage==1 and job.active and job.state=="active" and not job.started and not job.settling,"Start 02 with a fresh timer")
	check(job.tool==1 and job.stock==[3,3] and job.time==90. and job.uses==0,"Street has both tools")
	check(job.fine==0 and job.cash==0 and job.charges.marked.is_empty() and game.tower.pile.pieces.is_empty(),"Street has no previous damage or income")

func _drag_cut(x: float,end_x: float,y: float) -> void:
	var start: Vector2 = target(x,y)
	var end: Vector2 = target(end_x,y)
	var before: int = job.stock[1]
	motion(start)
	button(start,true)
	for step: int in 8:
		motion(start.lerp(end,(step+1.)/8.),true)
		await wait_for(.036)
	button(end,false)
	await await_tool()
	await wait_for(.38)
	check(job.stock[1]==before-1,"Drag should consume one drill use at height "+str(y))

func _await_bill() -> void:
	for step: int in 200:
		if job.state!="active": break
		await wait_for(.1)
	await wait_for(.5)
	print("PLAY_STREET state=",job.state," stock=",job.stock," uses=",job.uses," net=",job.cash,
		" fine=",job.fine," score=",job.credited," seconds=",job.time," settling=",job.settling)
	check(job.state!="active","Street inspection did not finish")

func _lose_street(sheet: Control) -> void:
	hud_click("blast")
	await ignite_at(target(-3.,3.))
	await wait_for(.36)
	check(job.fine==450 and job.stock==[2,3] and job.cash==job.paid-450,"Shop damage should deduct once")
	check(game.contract_hud._panels.objective.visible,"The penalty is visible before structural collapse")
	if job.career and job.affected>0:
		await take("play-person-claim")
		await wait_for(1.45)
	# One shop fine is recoverable. A second intrusion cannot be offset
	# by even a complete clearance, so this checks an actual loss.
	var followups := [Vector2(4.,40.),Vector2(6.,24.)]
	if job.career: followups = [Vector2(4.,40.),Vector2(7.,3.)]
	for point: Vector2 in followups:
		if failed: return
		await ignite_at(target(point.x,point.y))
		await wait_for(.15)
	check(job.stock==[0,3] and job.tool==1,"Empty blast stock switches to drill")
	if job.career: check(job.fine==900,"Two separate shop breaches count twice")
	for y: float in [15.,22.,29.]:
		if failed: return
		await _drag_cut(-9.,-7.,y)
	await _await_bill()
	check(job.state=="lost" and job.stock==[0,0] and job.credited==0 and sheet.best[1]==0,"Exhaustion cannot record a losing score")
	if failed: return
	await take("play-street-loss")
	hud_click("retry")
	await wait_for(.6)
	_check_street_start()

func _win_street(sheet: Control) -> void:
	for y: float in [34.,24.,14.]:
		if failed or job.state!="active" or job.settling: break
		await _drag_cut(-8.,8.,y)
	if failed: return
	if job.state=="active" and not job.settling: hud_click("blast")
	for point: Vector2 in [Vector2(3.,44.),Vector2(-8.,44.),Vector2(-3.,19.)]:
		if failed or job.state!="active" or job.settling: break
		await ignite_at(target(point.x,point.y))
		await wait_for(.75)
	await _await_bill()
	check(job.state=="won" and job.fine==0 and job.cash>=job.JOBS[1].goal,"Pass 02 without damaging the protected shop")
	check(sheet.best[1]==job.credited and job.credited==job.cash+ceili(job.time)*10,"Retry records only the winning score")
	if not failed: await take("play-street-win")

func _enter_cannon(sheet: Control) -> void:
	var scores: Array = sheet.best.duplicate()
	check(job.stage==2 and job.tool==2 and job.stock==[4,0,-1] and job.cash==0 and not gun.deployed,"Advance to the unfired cannon")
	if failed: return
	key(KEY_SPACE)
	await wait_for(.6)
	check(gun.deployed and not job.started and gun.shots==0,"Positioning does not fire")
	await shoot(-2.,6.2,"play-cannon")
	check(gun.shots==1 and job.started and job.stock[2]==-1,"Fire one unlimited shot through the viewport")
	await wait_for(.7)
	await take("play-cannon")
	await office_round()
	if failed: return
	check(game.tower.projectile_volume>0 and sheet.best[2]==job.credited,"Cannon cut volume and record")
	scores[2] = job.credited
	await take("play-cannon-win")
	hud_click("next")
	await wait_for(.7)
	check(job.stage==3 and job.stock[2]==-1 and job.time==90,"Next opens the village")
	key(KEY_ESCAPE)
	await wait_for(.55)
	check(sheet.is_visible_in_tree() and sheet.selected==3 and sheet.best==scores,"Esc preserves 04 and prior scores")
	key(KEY_ENTER)
	await wait_for(.65)

func _street_challenges(sheet: Control) -> void:
	for stage: int in [3,4,5]:
		check(job.stage==stage and job.uses==0 and job.cash==0 and job.fine==0,"Fresh street site %d"%(stage+1))
		if failed: return
		await run_route(["guard","bank","clean"][stage-3])
		if failed: return
		if stage==5 and job.state=="lost" and job.fine>500:
			# A valid loss on the direct route must not count. Try the
			# rebound approach from 05 through the real retry button.
			print("PLAY_CLAIM_LOSS fine=",job.fine," score=",job.credited," next=bank")
			check(job.credited==0 and sheet.best[5]==0 and not job._challenge().is_empty(),"Over-budget damage rejects 06")
			if failed: return
			hud_click("retry")
			await wait_for(.7)
			check(job.stage==5 and job.stock==[4,0,5] and job.time==45. and job.fine==0 and job.uses==0,"Retry clears claims and restores the 06 allowance")
			if failed: return
			await run_route("bank")
		check(job.state=="won" and sheet.best[stage]==job.credited and job._challenge().is_empty(),"Street %d paid after claims"%(stage+1))
		if failed: return
		hud_click("next")
		await wait_for(.7)
	check(job.stage==6 and game.tower.plan.editing,"06 opens the first planning site")
