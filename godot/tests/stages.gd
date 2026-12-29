extends "res://tests/career.gd"
## Validate level selection, retries and next-level via real controls.
func _run() -> void:
	if DisplayServer.get_name()=="headless" and "--opening-replay" in OS.get_cmdline_user_args():
		get_tree().root.size = Vector2i(1600,900)
	gun = game.cannon
	var sheet = game.desk.stages
	var balance: int = game.firm.cash
	await wait_for(1.35)
	check(sheet.is_visible_in_tree() and game.firm.path.is_empty(),"Stage select on launch")
	await take("00-select")
	if "--opening-replay" in OS.get_cmdline_user_args():
		await _opening_replay()
		if _opening_trace: _film_report()
		finish()
		return
	if "--campus-controls" in OS.get_cmdline_user_args():
		await _campus_controls()
		finish()
		return
	if "--office-film" in OS.get_cmdline_user_args():
		if "--block" in OS.get_cmdline_user_args(): await _block_film()
		else: await _office_film()
		_film_report()
		finish()
		return
	if "--sections" in OS.get_cmdline_user_args():
		await section_walkthrough()
		finish()
		return
	if "--bare" in OS.get_cmdline_user_args():
		await bare_shots()
		finish()
		return
	if "--plans" in OS.get_cmdline_user_args():
		await blueprints()
		finish()
		return
	if "--office" in OS.get_cmdline_user_args():
		click(sheet.rows[2].get_global_rect().get_center())
		await wait_for(.55)
		click(sheet.launch.get_global_rect().get_center())
		await wait_for(.8)
		check(job.stage==2 and job.stock[2]==-1 and game.tower.arcade_ball,"Arcade office")
		click(game.cam.unproject_position(gun.home))
		await wait_for(.6)
		await office_round()
		finish()
		return
	if "--challenges" in OS.get_cmdline_user_args():
		click(sheet.rows[4].get_global_rect().get_center())
		await wait_for(1.5)
		await take("01-rules")
		click(sheet.launch.get_global_rect().get_center())
	else:
		click(sheet.rows[3].get_global_rect().get_center())
		await wait_for(.55)
		click(sheet.launch.get_global_rect().get_center())
		await wait_for(.65)
		check(job.stage==3 and not job.career and job.stock[2]==-1,"Open village without shop")
		await take("01-site")
		if "--salvage" in OS.get_cmdline_user_args():
			await salvage_test()
			finish()
			return
		if "--rally" in OS.get_cmdline_user_args():
			await rally()
			finish()
			return
		if "--detail" in OS.get_cmdline_user_args():
			await detail()
			finish()
			return
		if "--miss" in OS.get_cmdline_user_args():
			await run_route("wild")
			check(job.state=="lost" and job.credited==0 and sheet.best[3]==0,"No record on failure")
			hud_click("retry")
			await wait_for(.65)
			check(job.stage==3 and job.fine==0 and job.stock[2]==-1,"Retry same challenge")
			# Open with the two shots that used to topple the tower. Jolt contact costs can put
			# a fully demolished building on either side of the income goal.
			await run_route("middle")
			var tw = game.tower
			var net: int = job.paid-tw.neighbors.total-job.expenses
			var clears: bool = net>=3600
			var expected := net+ceili(job.time)*10 if clears else 0
			check(tw.releases>0 and not tw.falling() and not tw.impacts_pending() and not tw.neighbors.pending(),"Comparison must finish falling")
			check(job.cash==net and job.state==("won" if clears else "lost"),"Compare actual claims against target")
			check(sheet.best[3]==expected and job.credited==expected,"Comparison score")
			if failed:
				finish()
				return
			hud_click("retry")
			await wait_for(.65)
			check(job.stage==3 and job.fine==0 and job.stock[2]==-1 and sheet.best[3]==expected,"Retry preserves best")
		# Exercise the low-claims route on every run, even after a win.
		var prior: int = sheet.best[3]
		await run_route("guard")
		check(job.state=="won" and sheet.best[3]==maxi(prior,job.cash+ceili(job.time)*10),"Arcade score")
		if failed:
			finish()
			return
		hud_click("next")
	await wait_for(.7)
	check(job.stage==4 and job.time==65 and game.tower.releases==0 and not job._challenge().is_empty(),"Next with fresh objective")
	await take("12-bank")
	if "--short" in OS.get_cmdline_user_args():
		finish()
		return
	await run_route("bank")
	check(job.state=="won" and game.tower.rebound_shots.size()>=2 and sheet.best[4]>0,"Bank challenge")
	if failed:
		finish()
		return
	hud_click("next")
	await wait_for(.7)
	check(job.stage==5 and job.time==45 and job.stock[2]==5,"Final round")
	await run_route("clean")
	check(job.state=="won" and job.fine<=500 and sheet.best[5]>0,"Limited claims")
	hud_click("desk")
	await wait_for(.75)
	check(sheet.is_visible_in_tree() and game.firm.cash==balance and game.firm.count_done()==0,"No company payment")
	await take("13-record")
	print("STAGES best=",sheet.best)
	finish()

func office_round() -> void:
	print("RALLY_VIEW viewport=",get_viewport().get_visible_rect()," rig=",gun.rig.position," close=",gun.close_view)
	await take("office-aim")
	for i in range(gun.shots,40):
		if job.state!="active" or job.settling: break
		if i==2:
			key(KEY_V)
			await wait_for(.45)
		var x: float = [-2.,-9.2,9.3,3.2,8.9,3.2,-9.,-3.][i%8]
		var y := 6.2 if i<2 else 12.5+float(i%4)*2.1+floori(i/8.)*4.
		# Keep the original 24 shots as a checkpoint. If a stack
		# survived the landing there is still time to continue play.
		if i==24: print("OFFICE checkpoint shots=",gun.shots," net=",job.cash," seconds=",job.time)
		if i>=24:
			y = 5.4+3.6*((i-24)/4)
		check(get_viewport().get_visible_rect().has_point(game.cam.unproject_position(Vector3(x,y,gun.face))),"Visible office aim")
		await shoot(x,y,"office"+str(i))
		if i==1: await wait_for(3.)
		print("OFFICE section=",game.tower.supports," margin=",game.tower.reserve," release=",game.tower.releases,
			" cut_m3=",game.tower.cut_volume," shot_m3=",game.tower.projectile_volume," salvage=",game.tower.salvage," removed=",game.tower.crushed_units," net=",job.cash)
		if i<2: check(game.tower.fixed and game.tower.fixed.units.size()>=48,"Local hits released the entire office")
		if game.tower.falling(): await wait_for(1.4)
	await wait_for(6.)
	await take("office-end")
	print("RALLY_OFFICE shots=",gun.shots," net=",job.cash," state=",job.state)
	check(job.state=="won","Office within timer")

func section_walkthrough() -> void:
	var sheet = game.desk.stages
	for index in [0,3]:
		if index!=0 and "--office-only" in OS.get_cmdline_user_args(): break
		click(sheet.rows[index].get_global_rect().get_center())
		await wait_for(.5)
		click(sheet.launch.get_global_rect().get_center())
		await wait_for(.8)
		var tw = game.tower
		if index==3:
			click(game.cam.unproject_position(gun.home))
			await wait_for(.8)
			await _site_shot(Vector3(-1.64,2.16,gun.face))
			await wait_for(.68)
			await _site_shot(Vector3(1.66,2.08,gun.face))
			await wait_for(1.4)
			check(gun.shots==2 and tw.fixed and tw.fixed.units.size()>=14,"Two shots must leave at least half the building standing")
			await take("street-two-shots")
			hud_click("blast")
			await wait_for(.35)
		var pts := [Vector3(-2.,5.24,-10.31),Vector3(-9.2,5.24,-10.31)]
		if index==3: pts = [Vector3(3.15,2.5,gun.face)]
		var installed := 0
		for at: Vector3 in pts:
			install_near(game.cam.unproject_position(at))
			installed += 1
			await wait_for(.5)
			check(job.charges.marked.size()==installed,"Mount only on observed surface")
		await take("placed"+str(index))
		hud_click("ignite")
		await await_tool()
		await wait_for(.29)
		await take("open"+str(index))
		await wait_for(.94)
		await take("drop"+str(index))
		if index==0:
			check(tw.initial_span>4 and tw.fixed and tw.fixed.units.size()>=48,"Initial loss must stay local")

		await wait_for(1.55)
		await take("part"+str(index))
		await wait_for(3.)
		await take("rest"+str(index))
		print("WORK feedback=",tw.load_updates," compression=",tw.compression_work," posts=",tw.crushed_posts," stroke=",tw.peak_shortening," landings=",tw.landing_strokes," strand=",tw.strand_work," cracked=",tw.cracked_ties," hinge=",tw.hinge_work," set=",tw.peak_set)
		print("PROG span=",tw.initial_span," fold=",tw.max_fold," torn=",tw.torn_ties," edge=",tw.edge_cuts," diff=",tw.peak_lag," splits=",tw.splits," secondary=",tw.pile.secondary_count)
		print("SECTION stage=",index," released=",tw.releases," fixed=",tw.fixed.units.size() if tw.fixed else 0," progress=",tw.crushed_units," units=",tw.units.size()," shots=",gun.shots," amount=",job.cash," fine=",job.fine)
		check(tw.releases and tw.fixed and tw.fixed.units.size()>=tw.units.size()/2 and tw.crushed_units>0,"Only affected sections should fall")
		if index==0 and "--seam" in OS.get_cmdline_user_args():
			await inspect_seam()
			return
		if index==0 or job.cash<job.JOBS[job.job].goal:
			check(job.state=="active" and not job.settling,"Remaining sections must still be playable")
		if job.state=="active" and not job.settling:
			var more := Vector3(6.,15.,-10.31) if index==0 else Vector3(-3.23,2.45,gun.face)
			install_near(game.cam.unproject_position(more))
			await wait_for(.45)
			await take("resume"+str(index))
			check(job.charges.marked.size()==1,"Remaining structure can receive a new charge")
			hud_click("ignite")
			await await_tool()
			await wait_for(1.45)
			await take("further"+str(index))
			await wait_for(3.3)
		if job.settling: await wait_receipt()
		await take("after"+str(index))
		hud_click("desk")
		await wait_for(.75)

func zoom_to(point: Vector3,steps: int) -> void:
	for step in steps:
		var p: Vector2 = game.cam.unproject_position(point)
		motion(p)
		var wheel := InputEventMouseButton.new()
		wheel.position = p
		wheel.global_position = p
		wheel.button_index = MOUSE_BUTTON_WHEEL_UP
		wheel.pressed = true
		get_viewport().push_input(wheel,true)
		await wait_for(.08)

func inspect_seam() -> void:
	# Stay in the playable camera and inspect a damaged upper lip well
	# above the initial cut. Verify that several distinct meshes exist.
	var tw = game.tower
	var loss := 0.
	var count := 0
	var at := Vector3.ZERO
	for u in tw.fixed.units:
		if u.level<4 or u.level>13: continue
		for id in u.ids:
			var slab = tw.floors[id]
			if not slab.alive or not slab.patch: continue
			count += 1
			if slab.pos.z<-6. and 1.-slab.fraction>loss:
				loss = 1.-slab.fraction
				at = slab.pos
	print("SEAM exposed=",count," deepest=",loss," at=",at)
	check(tw.edge_cuts>0 and count>1 and loss>0.,"A tear must remove real slab geometry on the standing side")
	if loss<=0.: return
	at.z = -10.46
	at.x = signf(at.x)*1.68
	await zoom_to(at,10)
	for step in 18:
		var drag := InputEventMouseMotion.new()
		drag.position = game.cam.unproject_position(at)
		drag.relative = Vector2(-8.,1.)
		drag.button_mask = MOUSE_BUTTON_MASK_RIGHT
		get_viewport().push_input(drag,true)
		await wait_for(.04)
	motion(game.cam.unproject_position(at))
	await wait_for(.36)
	await take("seam")
	await zoom_to(at,4)
	await wait_for(.5)
	await take("lip")

func bare_shots() -> void:
	var sheet = game.desk.stages
	for n in [6,7]:
		click(sheet.rows[n].get_global_rect().get_center())
		await wait_for(.6)
		click(sheet.launch.get_global_rect().get_center())
		await wait_for(.65)
		var plan = game.tower.plan
		if not plan:
			check(false,"Missing site")
			return
		var targets := [Vector3(-3.26,11.08,-3.26),Vector3(3.26,11.08,-3.26),Vector3(-3.26,11.08,3.26)]
		if n==6: targets = [Vector3(-3.26,2.32,5.6),Vector3(0,2.32,5.6),Vector3(3.26,2.32,5.6)]
		await wait_for(.35)
		check(not plan.marked and plan.cost==0 and not job.started,"Empty blueprint and free planning")
		hud_click("trial")
		await wait_for(.5)
		# Status and the dynamic charge instructions must intercept clicks.
		click(Vector2(50,128))
		click(game.contract_hud._panels.instructions.get_global_rect().get_center())
		check(not gun.charging and gun.shots==0,"HUD clicks leaked to the gun")
		var pixel: Vector2 = game.cam.unproject_position(targets[0])
		button(pixel,true)
		check(gun.charging,"Start charge with valid aim")
		game.cam.rotate_object_local(Vector3.UP,PI)
		button(pixel,false)
		click(pixel)
		check(not gun.charging and gun.shots==0 and not gun.preview,"Stale shot on invalid ray")
		plan.camera(game)
		for i in [0,2]:
			var point: Vector3 = targets[i]
			if n==6: point.y = -2.15
			var pt: Vector2 = game.cam.unproject_position(point)
			motion(pt)
			button(pt,true)
			await wait_for(.24 if n==7 and i==0 else 1.08)
			button(pt,false)
			await wait_for(4.7)
			await take("bare%d-%d"%[n,i])
			print("BARE stage=",n," shots=",gun.shots," paid=",plan.cost," fine=",job.fine," entered=",plan.entered," cuts=",game.tower.projectile_cuts," progress=",plan.progress())
			if n==7 and i==0:
				check(plan.entered==0 and game.tower.projectile_cuts==0,"Short charge entered courtyard")
		check(gun.shots==2 and plan.cost==360+job.fine,"Per shot billing")
		check(job.state=="active" and plan.progress()<plan.goal and sheet.best[n]==0,"Two bare shots cleared a contract")
		if n==7:
			# Another short attempt and a wall claim consume the last funds.
			for k in 3:
				if job.settling or job.state!="active": break
				var miss: Vector2 = game.cam.unproject_position(targets[1])
				motion(miss)
				button(miss,true)
				await wait_for(.25)
				button(miss,false)
				await wait_for(3.)
			await wait_receipt()
			await take("overrun")
			print("BARE budget state=",job.state," cost=",plan.cost," fine=",job.fine)
			check(job.state=="lost" and plan.cost>plan.budget and sheet.best[n]==0,"Overrun cannot earn a record")
			hud_click("retry")
			await wait_for(.7)
			check(job.state=="active" and game.tower.plan.editing and not game.tower.plan.marked and not job.fine,"Retry empty drawing")
		hud_click("desk")
		await wait_for(.7)

func _site_shot(point: Vector3,hold_time := 1.08) -> void:
	var screen: Vector2 = game.cam.unproject_position(point)
	motion(screen)
	button(screen,true)
	await wait_for(hold_time)
	button(screen,false)

func blueprints() -> void:
	var sheet = game.desk.stages
	for n in [6,7]:
		if job.stage!=n:
			click(sheet.rows[n].get_global_rect().get_center())
			await wait_for(.6)
			click(sheet.launch.get_global_rect().get_center())
		await wait_for(.6)
		check(job.stage==n,"Plan scene")
		var plan = game.tower.plan
		if not plan: return
		await take("edit"+str(n))
		check(not plan.marked and not plan.cost and not job.started,"Each site opens with no preinstalled devices")
		var points := [Vector3(-1.12,1.83,5.58),Vector3(1.72,1.65,5.58)]
		if n==7: points = [Vector3(-2.95,11.08,2.77),Vector3(3.24,11.08,-3.46),Vector3(2.85,11.08,2.95),Vector3(-2.81,11.08,-2.9)]
		var last := Vector2.INF
		for pos: Vector3 in points:
			var pixel := surface_near(job,game.cam.unproject_position(pos))
			check(pixel.is_finite(),"Visible host on the selected building")
			if not pixel.is_finite(): return
			click(pixel)
			last = pixel
			print("MOUNT ",pos," n=",plan.marked.size()," info=",job.info," eye=",game.cam.position)
			await wait_for(.26)
		var saved: Array = plan.marked.duplicate()
		click(last)
		check(plan.marked.size()==points.size()-1,"Click again to detach")
		hud_click("undo")
		check(plan.marked==saved and saved.size()==points.size(),"Undo restores exact contact")
		await wait_for(.6)
		check(not job.started and not game.tower.removed and plan.cost==saved.size()*110,"Editing does not cut anything")
		await take("mount"+str(n))
		if n==6 and saved:
			var shell: MeshInstance3D = plan._cases.front()
			check(shell.mesh.get_aabb().size.z>.1 and shell.mesh==plan._cases.back().mesh,"Placed devices use real shared geometry")
			await zoom_to(shell.position,12)
			for step in 14:
				var orbit := InputEventMouseMotion.new()
				orbit.position = game.cam.unproject_position(shell.position)
				orbit.relative = Vector2(-7,1)
				orbit.button_mask = MOUSE_BUTTON_MASK_RIGHT
				get_viewport().push_input(orbit,true)
				await wait_for(.038)
			motion(game.cam.unproject_position(shell.position))
			await wait_for(.65)
			await take("close")
			click(game.cam.unproject_position(shell.transform*Vector3(.2,0,.14)))
			check(plan.marked.size()==1,"Select the outer end of the 3D case close up")
			hud_click("undo")
			await wait_for(.28)
			check(plan.marked==saved,"Undo restores the mounted case")
			key(KEY_V)
			await wait_for(.63)
		hud_click("trial")
		await wait_for(.55)
		if n==6:
			await _site_shot(Vector3(-3.59,1.55,5.6))
			await wait_for(.48)
			await take("bank")
			check(gun.bounces>0 and not plan.busy() and plan.marked==saved,"Ricochet cannot trigger ignition")
			hud_click("trial")
			await wait_for(.57)
			plan = game.tower.plan
			check(plan.editing and plan.marked==saved and gun.shots==0 and not job.fine,"Recover drawing only")
			hud_click("trial")
			await wait_for(.44)
		if n==7:
			# A central hit can send the rebound into the back neighbour.
			# Land in the clear strip on the near half of the roof instead.
			await _site_shot(Vector3(.23,11.08,2.4))
			for attempt in 55:
				await wait_for(.1)
				if plan.roof_hit: break
			await wait_for(.33)
			await take("entry")
			check(plan.roof_hit and not job.settling and not job.charges.busy(),"Courtyard shot must enter from above; ignition stays manual")
		hud_click("ignite")
		await wait_for(.36)
		await take("blast"+str(n))
		await await_tool()
		print("PLAN installed=",saved," history=",game.tower.history.size()," blast=",job.blast," cuts=",game.tower.removed)
		check(not plan.marked and job.uses==saved.size()+gun.shots,"Single use per mount")
		var cuts: Array = []
		for event: Dictionary in game.tower.history:
			if event.event=="cut": cuts.append(event.point)
		for mount: Dictionary in saved:
			check(str(mount.local) in cuts,"Damage must originate on the chosen surface")
		await wait_for(1.)
		await take("fall"+str(n))
		for k in 52:
			await wait_for(.31)
			if k in [2,10,27,41]:
				print("PLAN k=",k," entered=",plan.entered," roof=",plan.roof_hit," cuts=",game.tower.projectile_cuts," release=",game.tower.releases," crushed=",plan.progress()," fixed=",game.tower.fixed.units.size() if game.tower.fixed else 0," cost=",plan.cost," falling=",game.tower.falling()," balls=",gun.balls.size())
			if job.state!="active": break
		await wait_for_claims()
		await wait_for(.5)
		await take("bill"+str(n))
		print("PLAN end=",job.state," entered=",plan.entered," crushed=",plan.progress()," cost=",plan.cost," record=",sheet.best[n]," claims=",game.tower.neighbors.costs)
		check(plan.progress()>=plan.goal and (n==6 or plan.roof_hit),"Stage objectives")
		check(job.state=="won" and sheet.best[n]==plan.cost,"Record actual cost")
		if job.state=="won":
			sheet.record(n,plan.cost+1)
			check(sheet.best[n]==plan.cost,"Discard higher cost")
			hud_click("next")
		else:
			hud_click("desk")
		await wait_for(.65)

func detail() -> void:
	click(game.cam.unproject_position(gun.home))
	await wait_for(.65)
	await take("02-aim")
	var i := 0
	for target_pos: Vector3 in [Vector3(-10,8.,gun.face),Vector3(-10,8.,gun.face),Vector3(-1.65,7.,gun.face),Vector3(1.65,8.,gun.face)]:
		var q: Vector2 = game.cam.unproject_position(target_pos)
		motion(q)
		await wait_for(.25)
		button(q,true)
		await wait_for(1.08)
		await take("power"+str(i))
		button(q,false)
		await wait_for(.78)
		await take("impact"+str(i))
		await wait_for(1.2)
		await take("damage"+str(i))
		i+=1
	for step in 7:
		var wheel := InputEventMouseButton.new()
		wheel.position = get_viewport().get_visible_rect().size*.5
		wheel.global_position = wheel.position
		wheel.button_index = MOUSE_BUTTON_WHEEL_UP
		wheel.pressed = true
		get_viewport().push_input(wheel,true)
		await wait_for(.15)
		if step%2==0: await take("zoom"+str(step))
	check(job.fine>0 and game.tower.removed>0,"Neighbor and target damage")

func salvage_test() -> void:
	# Fixture for the post-clearance inspection only. Force a known
	# shortfall and remove the four quadrants through the voxel worker.
	# All cleanup shots, impacts and the verdict use the normal game path.
	var tw = game.tower
	click(game.cam.unproject_position(gun.home))
	await wait_for(.7)
	tw.neighbors.total = 9800
	job.fine = tw.neighbors.total
	job.started = true
	for side in [-1.,1.]:
		for front in [-1.,1.]:
			if not tw.fixed: break
			job._cut(Vector3(3.*side,2.,3.*front),Vector3.UP,4.0,false)
			await await_tool()
	for i in 100:
		if tw.clusters.is_empty(): break
		await wait_for(.1)
	check(tw.clusters.is_empty(),"Building reduced to rubble")
	tw.pile.recovered += 3
	var base: int = job.paid
	for i in 180:
		if job.state!="active" or job.salvaging: break
		base = job.paid
		tw.neighbors.total = base-3480
		job.fine = tw.neighbors.total
		await wait_for(.08)
	await wait_for(.35)
	check(job.salvaging and job.cleanup==0 and job.cash==3480,"Past splits must not earn a second payment")
	for i in 12:
		for tick in 140:
			if not job.settling: break
			await wait_for(.1)
		if job.state!="active" or job.settling: break
		var aim: Vector2 = game.cam.unproject_position(Vector3((i%5-2)*1.2,1.25+float(i%3)*.4,7.))
		motion(aim)
		button(aim,true)
		await wait_for(1.)
		button(aim,false)
		await wait_for(1.3)
		print("RALLY_CLEANUP costs=",tw.neighbors.costs," fine=",job.fine," state=",job.state," hits=",tw.pile_hits," recovered=",tw.pile.recovered-job.recovery_start," net=",job.cash)
	await wait_for(4.)
	check(job.state=="won" and job.cleanup>=120 and job.cleanup<=720 and job.cash==job.paid-job.fine and job.paid==base+job.cleanup,"Earn missing amount on real splits")
	if failed: return
	hud_click("retry")
	await wait_for(.8)
	check(job.cleanup==0 and not job.salvaging,"Reset on retry")
	job.started = true
	job.time = .15
	await wait_for(1.4)
	check(job.state=="lost" and job.credited==0 and job.time==0.,"Expiry without income")

func rally() -> void:
	var peak := 0
	var reserve: float = game.tower.reserve
	click(game.cam.unproject_position(gun.home))
	await wait_for(.8)
	await take("ready")
	# The same two metal and two masonry contacts are used in both captures.
	for shot in [[-3.65,1.62,.22],[-3.65,1.62,1.02],[-1.64,5.75,.24],[1.64,5.75,1.02],[.0,8.,.17],[-3.,7.6,.25],[1.2,7.35,.19],[-1.64,2.4,1.02],[1.64,2.4,1.02],[-4.9,2.2,1.02],[5.52,2.16,1.02]]:
		if job.state!="active" or job.settling: break
		var pos: Vector2 = game.cam.unproject_position(Vector3(shot[0],shot[1],gun.face))
		motion(pos)
		await wait_for(.105)
		button(pos,true)
		await wait_for(shot[2])
		if gun.shots in [1,3]: await take("hold"+str(gun.shots+1))
		var before: int = game.tower.removed
		var charge: float = gun.power
		button(pos,false)
		peak = maxi(peak,gun.balls.size())
		await wait_for(.34)
		print("RALLY n=",gun.shots," charge=",charge," cut=",game.tower.removed-before," alive=",gun.balls.size()," bounces=",gun.bounces," paid=",job.paid," claims=",job.fine," m3=",game.tower.cut_volume," support=",game.tower.reserve)
		await take("impact"+str(gun.shots))
		if gun.shots<5: await wait_for(1.25)
		if gun.shots==2:
			check(game.tower.removed==0 and job.paid==0 and gun.bounces>=2,"Steel rebound without splash through metal")
			check(is_equal_approx(reserve,game.tower.reserve),"No hidden support damage")
		if gun.shots==4:
			await take("wall")
			check(job.paid>0 and game.tower.projectile_cuts>0,"Brick strike pays")
		if gun.shots==7: check(job.stock[2]==-1 and game.tower.fixed,"Keep firing past six on main street")
	if can_shoot() and game.tower.fixed:
		# The pile may now screen the lower windows. Use the actual visible
		# facade on the remaining side rather than repeatedly firing into it.
		hud_click("blast")
		for height in [5.8,9.2,12.]:
			if job.state!="active" or job.settling or not game.tower.fixed or not job.stock[0]: break
			for x in [-3.1,3.1]:
				if job.charges.marked.size()>=job.stock[0]: break
				var point: Vector2 = game.cam.unproject_position(Vector3(x,height,gun.face))
				var surface := surface_near(job,point)
				if surface.is_finite(): click(surface)
			if job.charges.marked:
				hud_click("ignite")
				await await_tool()
				await wait_for(3.6)
	for i in 14:
		await wait_for(.75)
		if i in [1,4,9]: await take("fall"+str(i))
		if job.state!="active": break
	await take("end")
	check(gun.shots>=7 and peak>=2,"Multiple balls on a live street")
	check(job.state=="won" and job.cash>=job.JOBS[job.job].goal,"Recovery after a missed opening")
	print("RALLY_END peak=",peak," shots=",gun.shots," state=",job.state," net=",job.cash," paid=",job.paid," claims=",job.fine," removed=",game.tower.removed)
	await wait_for(1.2)

# Optional, continuous replay of the first contract. Use real controls for
# the camera and every installation. The tower decides when and how to fail.
var _chain_events := {}
var _observed: FilmTower
var _film_window := ""
var _film_samples: Array[Array] = []
var _film_tick := 0
var _block_tick := 0
var _film_events := {}

# Sample the same material line on floors 9 and 16 even at roof setbacks.
# The average of the three top slab normals is measured independently
# from this chord. A translating stack can have drift but zero inclination.
const FilmTower = preload("res://office/tower.gd")
var _trace_at := 0.
var _trace_lines := PackedStringArray()
var _upper: Array[FilmTower.Unit] = []
var _peak_chord := -1.
var _peak_pair := ""
var _supported_drift := 0.

# Follow the original material axis at three heights, even if a
# lateral tear disqualifies a bay from the legacy two-chord statistic.
# Count only uninterrupted vertical lines, weight by surviving mass.
func _centreline(tw: FilmTower,spans: int) -> void:
	var low := Vector3.ZERO
	var mid := Vector3.ZERO
	var high := Vector3.ZERO
	var weight := 0.
	var intact := 0.
	for q in tw.strands:
		var cap := _upper[7*tw.strands+q]
		if not cap: continue
		intact += cap.mass
		if not (spans & (1<<q)): continue
		var point := cap.bounds.get_center()
		weight += cap.mass
		point.y = 16.*FilmTower.H
		high += (cap.draw.transform*point-point)*cap.mass
		point.y = 12.*FilmTower.H
		mid += (_upper[3*tw.strands+q].draw.transform*point-point)*cap.mass
		point.y = 9.*FilmTower.H
		low += (_upper[q].draw.transform*point-point)*cap.mass
	if weight<=0.: return
	var base := Vector3.UP*3.*FilmTower.H+(mid-low)/weight
	var roof := Vector3.UP*4.*FilmTower.H+(high-mid)/weight
	var axis := base+roof
	_trace_lines.append("AXIS frame=%d spans=%x mass=%.3f roof_x=%.3f roof_z=%.3f tilt=%.3f bend=%.3f"%[
		Engine.get_process_frames(),spans,weight/intact,high.x/weight,high.z/weight,
		rad_to_deg(axis.angle_to(Vector3.UP)),rad_to_deg(base.angle_to(roof))])

var _front_trace := "--front-trace" in OS.get_cmdline_user_args()
var _arc_trace := "--arc-trace" in OS.get_cmdline_user_args()
var _arc_nodes: Array[FilmTower.Unit] = []
var _arc_masses := PackedFloat32Array()

class ArcTotals:
	var retained := 0.
	var spans := 0
	var lower := Vector3.ZERO
	var upper := Vector3.ZERO
	var squared := 0.
	var peak := 0.

	func add(q: int,a: Vector3,b: Vector3,angle: float,weight: float) -> void:
		lower += a*weight
		upper += b*weight
		squared += angle*angle*weight
		peak = maxf(peak,angle)
		retained += weight
		spans |= 1<<q

	func line(label: String,sample: String,original: float) -> String:
		var result := "%s %s spans=%x mass=%.3f"%[label,sample,spans,retained/maxf(.001,original)]
		if retained>0.:
			result += " tilt=%.3f bend=%.3f rms=%.3f peak=%.3f"%[
				rad_to_deg((lower+upper).angle_to(Vector3.UP)),rad_to_deg(lower.angle_to(upper)),
				sqrt(squared/retained),peak]
		return result

# Track one material axis per original carrier at three elevations.
# Broken seams and rigid pieces no longer attached to the next floor
# cannot count as a bent column. Read motion even between draw commits.
func _arc_measure(tw: FilmTower,low: int,mid: int,high: int) -> void:
	var stride := tw.strands
	if _arc_nodes.is_empty():
		_arc_nodes.resize(16*stride)
		_arc_masses.resize(16*stride)
		for u in tw.units:
			if u.remnant: continue
			var index := u.level*stride+u.quadrant
			_arc_nodes[index] = u
			_arc_masses[index] = u.mass
	var original := 0.
	var total := ArcTotals.new()
	var legacy := ArcTotals.new()
	var crossing := ArcTotals.new()
	for q in stride:
		var top := (high-1)*stride+q
		var cap := _arc_nodes[top]
		if not cap: continue
		original += _arc_masses[top]
		var first := (low-1)*stride+q
		var connected := true
		var crossed := false
		for i in range(first,top+1,stride):
			var u := _arc_nodes[i]
			if not u or u.retired or u.remnant:
				connected = false
				break
			if i==first: continue
			var previous := _arc_nodes[i-stride]
			if tw._standing.has(u):
				var seat: FilmTower.FloorFrame.Support = tw._standing[u]
				if seat.below and seat.below.unit==previous and seat.section>0.: continue
			else:
				var seam: FilmTower.StoreyLink = tw._seams.get(u)
				if seam and not seam.broken and not tw._standing.has(previous): continue
			# A material joint can outlive the transfer of either end.
			# 'released' only opens collision contact. A steel tether
			# still carries tension until the joint itself breaks.
			var joint: FilmTower.StoreyLink = tw._cross_joint.get(u)
			if tw._crossings.get(u)!=previous or not joint or joint.broken or joint.area<.01:
				connected = false
				break
			crossed = true
		if not connected: continue
		var p := cap.bounds.get_center()
		p.y = high*FilmTower.H
		var end := cap.motion*p
		p.y = mid*FilmTower.H
		var centre := _arc_nodes[(mid-1)*stride+q].motion*p
		p.y = low*FilmTower.H
		var start := _arc_nodes[first].motion*p
		var a := centre-start
		var b := end-centre
		if a.is_zero_approx() or b.is_zero_approx(): continue
		var angle := rad_to_deg(a.angle_to(b))
		var weight := minf(_arc_masses[top],cap.mass)
		total.add(q,a,b,angle,weight)
		if crossed: crossing.add(q,a,b,angle,weight)
		else: legacy.add(q,a,b,angle,weight)
	check((legacy.spans & crossing.spans)==0 and (legacy.spans | crossing.spans)==total.spans
			and is_equal_approx(total.retained,legacy.retained+crossing.retained),"Arc spans lost or double counted")
	# Same top-floor reference mass in all three rows. Added spans include
	# every path that needed at least one crossing, once per material axis.
	var sample := "frame=%d t=%.3f floors=%d/%d/%d"%[Engine.get_process_frames(),t,low,mid,high]
	_trace_lines.append(total.line("ARC_LINE",sample,original))
	_trace_lines.append(legacy.line("ARC_LEGACY",sample,original))
	_trace_lines.append(crossing.line("ARC_CROSS",sample,original))

# A centreline can disappear at a torn storey while its detached roof
# still crosses the street. Track surviving slab proxies independently,
# against the original plane of the next parcel. Crossing a plane is not
# a collision. Only the receiving tower's contact log confirms a hit.
func _trace_front(tw: FilmTower) -> void:
	var sign_z := 1. if "--reverse" in OS.get_cmdline_user_args() else -1.
	var distance := INF
	for peer: FilmTower in tw.peers:
		var dz := sign_z*(peer.position.z-tw.position.z)
		if dz>0.: distance = minf(distance,dz)
	if not is_finite(distance): return
	var far := -INF
	var edges := Vector3(-INF,-INF,-INF)
	var alive := Vector3i.ZERO
	for slab in tw.floors:
		if not slab: continue
		far = maxf(far,-sign_z*slab.pos.z+slab.size.z*.5)
		if not slab.alive: continue
		var u := tw.unit_of[slab.cell]
		if u.retired or u.level<13: continue
		var k := u.level-13
		alive[k] += 1
		var pose := u.draw.transform
		var boxes := slab.shapes
		for i in maxi(1,boxes.size()):
			var dim := boxes[i].size if boxes else slab.size
			var p := slab.pos+boxes[i].get_center() if boxes else slab.pos
			var at := pose*slab.deformed_point(p)
			var z := (pose.basis*slab.surface_basis(p)).transposed().z.abs()
			edges[k] = maxf(edges[k],sign_z*at.z+.5*z.dot(dim))
	var gaps := Vector3.ONE*(distance-far)-edges
	_trace_lines.append("FRONT frame=%d t=%.3f slab_clearance_m=%s alive=%s"%[
		Engine.get_process_frames(),t,str(gaps),str(alive)])

func _trace_office(tw: FilmTower) -> void:
	_trace_at = (floorf(t*10.)+1.)*.1
	if _front_trace and tw.peers: _trace_front(tw)
	if _arc_trace and tw.material_network:
		_arc_measure(tw,4,8,12)
		_arc_measure(tw,6,9,12)
		_arc_measure(tw,9,12,16)
	if _upper.is_empty():
		_upper.resize(8*tw.strands)
		for u in tw.units:
			if u.level>=8: _upper[tw.strands*(u.level-8)+u.quadrant] = u
	var live := [0,0,0]
	var spans := 0
	var summary := PackedStringArray()
	var shifts := PackedVector3Array()
	var normals := PackedVector3Array()
	var chords := PackedVector3Array()
	for q in tw.strands:
		var cap := _upper[7*tw.strands+q]
		if not cap:
			chords.append(Vector3.ZERO)
			shifts.append(Vector3.ZERO)
			normals.append(Vector3.ZERO)
			summary.append("-")
			continue
		var point := cap.bounds.get_center()
		point.y = 16.*FilmTower.H
		var below := point-Vector3.UP*(7.*FilmTower.H)
		var chord := cap.draw.transform*point-_upper[q].draw.transform*below
		var shift := Vector3.ZERO
		var normal := Vector3.ZERO
		var continuous := true
		for k in 8:
			var u := _upper[tw.strands*k+q]
			if u.retired:
				continuous = false
				continue
			if k>0 and (not tw.fixed or u not in tw.fixed.units):
				var seam = tw._seams.get(u)
				if not seam or seam.broken: continuous = false
			if k>=5:
				live[k-5] |= 1<<q
				var rest := Vector3(point.x,(9+k)*FilmTower.H,point.z)
				shift += u.draw.transform*rest-rest
				normal += u.draw.transform.basis.y
		shift /= 3.
		shifts.append(shift)
		normals.append(normal)
		chords.append(chord)
		if not continuous:
			summary.append("-")
			continue
		spans |= 1<<q
		if tw.fixed and cap in tw.fixed.units:
			_supported_drift = maxf(_supported_drift,Vector2(shift.x,shift.z).length())
		summary.append("%.3f,%.3f,%.3f,%.2f,%.2f"%[shift.x,shift.y,shift.z,
			rad_to_deg(normal.angle_to(Vector3.UP)),rad_to_deg(chord.angle_to(Vector3.UP))])
	# Each pair must still be connected laterally on an upper floor. Reject
	# single plates and disconnected stacks even if their rotations are large.
	_centreline(tw,spans)
	var paired := {}
	for tie in tw._ties:
		if tie.source.level<13: continue
		var a := tie.source.quadrant
		var b := tie.neighbor.quadrant
		var pair := (1<<a)|(1<<b)
		if (spans&pair)!=pair or paired.has(pair): continue
		paired[pair] = true
		var angle := rad_to_deg((chords[a]+chords[b]).angle_to(Vector3.UP))
		if angle<=_peak_chord: continue
		_peak_chord = angle
		var delta := (shifts[a]+shifts[b])*.5
		_peak_pair = "frame=%d t=%.3f q=%d%d tilt=%.2f drift=%.3f split_y=%.3f"%[
			Engine.get_process_frames(),t,a,b,rad_to_deg((normals[a]+normals[b]).angle_to(Vector3.UP)),
			Vector2(delta.x,delta.z).length(),absf(shifts[a].y-shifts[b].y)]
	_trace_lines.append("TRACE frame=%d t=%.3f live=%x%x%x spans=%x pairs=%x q=%s"%[
		Engine.get_process_frames(),t,live[0],live[1],live[2],spans,paired.size(),"/".join(summary)])

func _film_mark(label: String) -> void:
	var tw = _observed if _observed else game.tower
	if label in ["ignite","followup","rest"]:
		# Count surviving original parts, including those passed to a
		# secondary body. Removed owners retain their catalogue entries.
		var whole := 0
		var held := 0
		var panes := 0
		var glass := 0
		var remaining := 0.
		var original := 0.
		for part in tw.parts:
			if part.role!=2 or (part.cell>>4)<8: continue
			whole += 1
			var intact: bool = part.alive and not tw.unit_of[part.cell].retired
			if intact: held += 1
			if part.material==FilmTower.Surface.GLASS:
				glass += 1
				original += part.glass_share
				if intact:
					panes += 1
					remaining += part.glass_share*part.fraction
		print("UPPER_WALL ",label," frame=",Engine.get_process_frames()," attached=",held,"/",whole," glass=",panes,"/",glass," shed=",tw.skin_lost," glass_equiv=%.2f/%.2f"%[remaining,original])
	print("FILM_MARK ",label," frame=",Engine.get_process_frames()," simulation=",snappedf(t,.001),
		" fixed=",tw.fixed.units.size() if tw.fixed else 0," released=",tw.releases,
		" split=",tw.splits," crushed=",tw.crushed_units," secondary=",tw.pile.secondary_count," state=",job.state)

# Sum elapsed wall time between consecutive callbacks. The first physics
# signal includes server synchronization and rigid-body state callbacks.
var _tracing := "--frame-trace" in OS.get_cmdline_user_args()
var _opening_trace := _tracing and "--opening-replay" in OS.get_cmdline_user_args()
var _draw_end := 0
var _step_clock := 0
var _idle_clock := 0
var _draw_start := 0
# Split the intervals external to game physics. Includes worker waits,
# engine notifications and pacing. None is a pure Jolt duration.
var _timings := PackedInt64Array([0,0,0,0,0,0,0,0,0])
var _sim_since_draw := false

func _start_sample() -> void:
	if not _tracing: return
	print("OUTPUT current=",DisplayServer.window_get_current_screen()," size=",DisplayServer.window_get_size()," raster=",get_viewport().get_texture().get_size()," vsync=",DisplayServer.window_get_vsync_mode())
	for screen in DisplayServer.get_screen_count():
		print("SCREEN id=",screen," hz=",DisplayServer.screen_get_refresh_rate(screen)," size=",DisplayServer.screen_get_size(screen))
	print("POOL workers=",ProjectSettings.get_setting_with_override("threading/worker_pool/max_threads"))
	print("PACING queue=",ProjectSettings.get_setting_with_override("rendering/rendering_device/vsync/frame_queue_size")," wall=",Time.get_unix_time_from_system())
	_timings.fill(0)
	_draw_end = Time.get_ticks_usec()
	_idle_clock = _draw_end
	_step_clock = _draw_end
	process_physics_priority = 10000
	get_tree().physics_frame.connect(_before_sim)
	get_tree().process_frame.connect(_before_idle)
	RenderingServer.frame_pre_draw.connect(_start_draw)
	RenderingServer.frame_post_draw.connect(_end_draw)

func _before_sim() -> void:
	_step_clock = Time.get_ticks_usec()
	_timings[0] += _step_clock-_draw_end
	_timings[7 if _sim_since_draw else 6] += _step_clock-_draw_end
	_sim_since_draw = true

# A turning point in the first bending mode can look stationary for
# several render frames. Measure travel on every physics tick, across
# all supported carriers. No position, force or sleep state is written.
var _rest_track := false
var _quiet_from := 0
var _rest_pose := {}
var _travel := 0.
var _quiet_speed := 0.
var _last_report := -1
func _report_free_motion(plot: FilmTower,detail := false) -> void:
	for g in plot.clusters:
		if g==plot.fixed: continue
		for d in g.physical():
			var b = d.body
			if d.shock>1. or d.fatigue>=1. or (not b.sleeping and (b.linear_velocity.length_squared()>2. or b.angular_velocity.length_squared()>.04)):
				print("FREE_MOTION tick=",game.block_step," plot=",plot.name," lo=",d.lo," hi=",d.hi,
					" ids=",d.units[0].ids," position=",b.position," v=",b.linear_velocity," w=",b.angular_velocity,
					" shapes=",d.shape_parts.size()," contact=",b.contact," mass=",d.mass," sleeping=",b.sleeping,
					" work=",d.work," shock=",d.shock," fatigue=",d.fatigue)

				if detail:
					print("FREE_CENTER local=",d.center," unit=",d.units[0].center," tensor=",b.get_inverse_inertia_tensor()," pose=",d.pose)
					for p in d.units[0].parts:
						if p.alive: print("FREE_PART role=",p.role," pos=",p.pos," centroid=",p.centroid," size=",p.size," mass=",p.mass*p.fraction," boxes=",p.mounted_boxes," foot=",plot._feet.has(p))
					var rid: RID = b.get_rid()
					for k in PhysicsServer3D.body_get_shape_count(rid):
						var sh := PhysicsServer3D.body_get_shape(rid,k)
						var pose := PhysicsServer3D.body_get_shape_transform(rid,k)
						print("FREE_SHAPE local=",pose," world=",b.transform*pose," half=",PhysicsServer3D.shape_get_data(sh))

var _trace_bearing := "--bearing-trace" in OS.get_cmdline_user_args()
var _trace_peak := "--peak-bearing" in OS.get_cmdline_user_args()
var _survey_rest := "--rest-audit" in OS.get_cmdline_user_args()
var _corner_origin := {}
var _corner_max := 0.
var _corner_speed := 0.
var _corner_count := 0
var _corner_changed := false

# A roof may rotate about a nearly stationary seat. Revisit all eight
# original material corners through a full low-frequency sway period.
# Kept separate from the normal frame-time workload.
func _survey_corners() -> void:
	var count := 0
	var first := _corner_count==0
	for site: FilmTower in game.block:
		if not site.fixed or not site._strained: continue
		for u in site.fixed.units:
			var node: FilmTower.FloorFrame.Support = site._standing[u]
			count += 1
			if not _corner_origin.has(node):
				if not first: _corner_changed = true
				_corner_origin[node] = node.pose
			var origin: Transform3D = _corner_origin[node]
			for i in 8:
				var corner: Vector3 = u.bounds.get_endpoint(i)
				var point := node.pose*corner
				_corner_speed = maxf(_corner_speed,node.speed_at(point).length_squared())
				_corner_max = maxf(_corner_max,point.distance_squared_to(origin*corner))
				_corner_count += 1
	if count!=_corner_origin.size(): _corner_changed = true

func _sample_rest() -> void:
	var moving := false
	var peak_squared := 0.
	var trace: bool = _trace_peak and game.block_step%Engine.physics_ticks_per_second<5
	var sample := ""
	for site: FilmTower in game.block:
		if site.falling() or site.impacts_pending(): moving = true
		if not site.fixed or not site._strained: continue
		for u in site.fixed.units:
			var node: FilmTower.FloorFrame.Support = site._standing[u]
			if not _rest_pose.has(node): _rest_pose[node] = node.offset
			if _trace_bearing and game.block_step > 900 and game.block_step % 6 == 0:
				print("BEARING ",game.block_step," ",site.name," ",u.level," ",u.quadrant," ",node.offset," ",node.velocity," ",node.turn," ",node.spin," ",node.axial_load," ",node.section," ",node.closure," ",node.force," ",node.moment)
			# The floor pivot can be motionless while the far edge sweeps an arc.
			var reach: float = u.bounds.get_center().distance_to(node.pivot)+.5*u.bounds.size.length()
			var speed := node.velocity.length()+reach*node.spin.length()
			if trace and speed*speed>peak_squared:
				sample = str(site.name," ",u.level," ",u.quadrant," ",node.offset," ",node.velocity," ",node.turn," ",node.spin," ",node.axial_load," ",node.section," ",node.closure," ",node.force," ",node.moment)
			peak_squared = maxf(peak_squared,speed*speed)
			_travel = maxf(_travel,node.offset.distance_squared_to(_rest_pose[node]))
	if trace: print("PEAK_BEARING ",game.block_step," ",sample)
	_quiet_speed = maxf(_quiet_speed,peak_squared)
	if _last_report<0 or game.block_step-_last_report>=Engine.physics_ticks_per_second:
		_last_report = game.block_step
		if moving and "--free-motion" in OS.get_cmdline_user_args():
			for site: FilmTower in game.block:
				if site.falling(): _report_free_motion(site)
		print("SWAY tick=",game.block_step," speed=",sqrt(peak_squared)," travel=",sqrt(_travel)," quiet_ticks=",game.block_step-_quiet_from)
	if moving or _travel>.03*.03 or peak_squared>.03*.03:
		_rest_pose.clear()
		_quiet_from = game.block_step
		_travel = 0.
		_quiet_speed = 0.

var _track_remains := "--watch-remains" in OS.get_cmdline_user_args()
var _bed_path := OS.get_environment("CQ_CAPTURE_BED")
var _bed_tick := -1
var _prev_meter := -1
func _trace_remains(tw: FilmTower) -> void:
	if int(t)==_prev_meter or not tw or not tw.pile or t<30.: return
	_prev_meter = int(t)
	var types := [0,0,0,0]
	for p in tw.pile.pieces: types[p.material] += 1
	var high := 0
	var attached := 0
	var high_floor := 0.
	var peak_v := 0.
	var peak_w := 0.
	var falling := 0
	var asleep := 0
	var peak_loc := Vector3.ZERO
	var fastest: RigidBody3D
	var low := 0.
	for g in tw.clusters:
		if g==tw.fixed: continue
		for d in g.physical():
			var b := d.body as RigidBody3D
			var v := b.linear_velocity.length()
			var w := b.angular_velocity.length()
			if v>peak_v:
				peak_loc = b.position
				fastest = b
			low = minf(low,b.position.y)
			peak_v = maxf(peak_v,v)
			peak_w = maxf(peak_w,w)
			if b.sleeping: asleep += 1
			elif v>1.41 or w>.20: falling += 1
			for u: FilmTower.Unit in d.units:
				if u.level<8: continue
				for id in u.ids:
					if not tw.floors[id].alive: continue
					high += 1
					if tw.columns[id].alive: attached += 1
					high_floor += tw.floors[id].fraction
	if _audit_rest and fastest:
		var rid := fastest.get_rid()
		var bottom := INF
		for i in PhysicsServer3D.body_get_shape_count(rid):
			var shape := PhysicsServer3D.body_get_shape(rid,i)
			var half: Vector3 = PhysicsServer3D.shape_get_data(shape)
			var pose := fastest.global_transform*PhysicsServer3D.body_get_shape_transform(rid,i)
			bottom = minf(bottom,(pose*AABB(-half,half*2.)).position.y)
		print("BED_DRIVER t=",int(t)," id=",fastest.get_instance_id()," v=",fastest.linear_velocity," w=",fastest.angular_velocity,
			" bottom=",bottom," mask=",fastest.collision_mask," reduced_hits_live=",tw.pile._snapshot_request(0,-8)[0])
	print("REM t=",int(t)," top=",high," post=",attached," area=",snappedf(high_floor,.1)," asleep=",asleep," fast=",falling," v=",snappedf(peak_v,.01)," w=",snappedf(peak_w,.01)," pos=",peak_loc," low=",snappedf(low,.01)," ties=",tw.rods.links.size()," plates=",tw.folded_seats," holes=",tw.web_breaches," wings=",tw.loose_wings," fit=",tw.loose_fittings," groups=",tw.pile.rafts," runs=",tw.pile.joined_boxes," split=",tw.pile.plate_breaks," qty=",types," live=",tw.pile.active_count()," queue=",tw.pile.structural.size()+tw.pile._requests.size()," tail=",tw.pile._drift.size()," pending=",tw.impacts_pending()," falling=",tw.falling()," front=",tw.front.running()," edges=",tw._edge_queue.size()," strikes=",tw._strikes.size()," peel=",tw._peeling.size()," strips=",tw.domains.strips.size()," webs=",tw.domains.fracture_jobs.size()," contacts=",tw.pile.peak_active)

var _watch_launches := "--watch-launches" in OS.get_cmdline_user_args()
var _audit_rest := "--audit-rest" in OS.get_cmdline_user_args()
var _quiet_ticks := {}
var _fast_sample := {}
var _raw_peak := 0.
var _rest_jumps := 0
var _quiet_samples := 0
var _measuring_bed := false
var _rest_peak := 0.
var _rest_top := 0.
var _launches := {}
func _watch_debris(tw: FilmTower) -> void:
	if not tw or not tw.pile: return
	for piece in tw.pile._pool:
		var small := maxf(piece.size.x,piece.size.z)<1.5
		if not _audit_rest and small: continue
		var id: int = piece.spawn_order
		var v: Vector3 = tw.pile._motion(piece)[1]
		if _audit_rest:
			var ticks := int(_quiet_ticks.get(id,0))
			_raw_peak = maxf(_raw_peak,v.length())
			if v.length_squared()>1600. and not _fast_sample.has(id):
				_fast_sample[id] = true
				print("BED_FAST t=",t," id=",id," age=",tw.pile._clock-piece.born," mass=",piece.mass,
					" launch=",piece.launched_at," v=",v," size=",piece.size," quiet=",ticks)
			if ticks>45:
				_quiet_samples += 1
				if v.length_squared()>144.:
					_rest_jumps += 1
					print("REST_JUMP t=",t," id=",id," mass=",piece.mass," at=",piece.position," v=",v)
					var raw := PhysicsServer3D.body_get_direct_state(piece.get_rid())
					if raw:
						print("REST_CONTACT age=",tw.pile._clock-piece.born," quiet=",ticks," pos=",raw.transform.origin," velocity=",raw.linear_velocity," count=",raw.get_contact_count())
						for idx in mini(6,raw.get_contact_count()):
							print("REST_PAIR normal=",raw.get_contact_local_normal(idx)," impulse=",raw.get_contact_impulse(idx)," point_v=",raw.get_contact_local_velocity_at_position(idx)," other_v=",raw.get_contact_collider_velocity_at_position(idx))
			_quiet_ticks[id] = ticks+1 if v.length_squared()<.01 else 0
			if _measuring_bed:
				_rest_peak = maxf(_rest_peak,v.length())
				_rest_top = maxf(_rest_top,v.y)
		if small: continue
		if v.y>12. and (not _launches.has(id) or _launches[id].y<=12.):
			print("FLIGHT t=",t," id=",id," rid=",piece.get_instance_id()," size=",piece.size," mass=",piece.mass," at=",piece.position," from=",piece.launched_at," prev=",_launches.get(id)," v=",v," tier=",piece.tier)
			var state := PhysicsServer3D.body_get_direct_state(piece.get_rid())
			if state:
				var peak := 0.
				var row := ""
				for i in state.get_contact_count():
					var hit := state.get_contact_impulse(i).length_squared()
					if hit<=peak: continue
					peak = hit
					var other = state.get_contact_collider_object(i)
					row = str(other.name if other else "world"," mass=",other.mass if other is RigidBody3D else -1," v=",state.get_contact_collider_velocity_at_position(i)," n=",state.get_contact_local_normal(i)," impulse=",sqrt(peak))
				print("SOURCE id=",id," ",row)
		_launches[id] = v

func _physics_process(_dt: float) -> void:
	if _route_name and Engine.get_physics_frames()%6==0 and game and game.tower:
		_sample_band(game.tower)
	if not _bed_path.is_empty() and game and game.tower and game.tower.releases>100:
		if _bed_tick<0: _bed_tick=Engine.get_physics_frames()
		if Engine.get_physics_frames()-_bed_tick>=315:
			preload("res://tests/bed_snapshot.gd").capture(game.tower,_bed_path)
			_bed_path = ""
	if _track_remains and game and game.tower: _trace_remains(game.tower)
	if (_watch_launches or _audit_rest) and game and game.tower: _watch_debris(game.tower)
	if _rest_track: _sample_rest()
	elif _survey_rest and _corner_count>0: _survey_corners()
	if not _tracing or not _step_clock: return
	_draw_end = Time.get_ticks_usec()
	_timings[1] += _draw_end-_step_clock

func _before_idle() -> void:
	_idle_clock = Time.get_ticks_usec()
	_timings[0] += _idle_clock-_draw_end
	_timings[8] += _idle_clock-_draw_end
	_sim_since_draw = false

func _start_draw() -> void:
	_draw_start = Time.get_ticks_usec()
	_timings[4] = _draw_start-stamp-_timings[3]

var _presented: Array[Vector2i] = []
var _last_present := 0
func _end_draw() -> void:
	_draw_end = Time.get_ticks_usec()
	if _last_present and _film_window=="collapse":
		_presented.append(Vector2i(Engine.get_process_frames(),_draw_end-_last_present))
	_last_present = _draw_end
	_timings[5] = _draw_end-_draw_start

var _detail_pass := "--detail-pass" in OS.get_cmdline_user_args()
var _inspected := false

func _process(dt: float) -> void:
	super(dt)
	if _detail_pass and not _inspected and game._site_close:
		_inspected = true
		key(KEY_V)
		print("DETAIL t=",t," focus=",game.aim," follow=",game._site_zoom)
		check(game._site_zoom,"Camera inspection")
	if _film_window.is_empty() or samples.is_empty(): return
	var tw = _observed if _observed else game.tower
	if _opening_trace:
		_film_window = "collapse" if tw.releases and job.state=="active" else ("ready" if job.state=="active" else "survey")
	var viewport := get_viewport().get_viewport_rid()
	var tick := Engine.get_physics_frames()
	var steps: int = game.block_step-_block_tick if _observed else tick-_film_tick
	var held := tick-_film_tick-steps
	_block_tick = game.block_step
	# GPU and CPU submission use the last completed viewport. The physics
	# monitor is sampled periodically by Godot, not a per-frame stopwatch.
	# Detailed counters represent aggregate work across the block.
	# Worker CPU times may overlap, so do not add them to wall time.
	if _observed:
		for peer: FilmTower in game.block:
			if peer==tw: continue
			for i in peer.tick_cost.size(): tw.tick_cost[i] += peer.tick_cost[i]
			peer.tick_cost.fill(0)
	_film_samples.append([Engine.get_process_frames(),_film_window,t,samples[-1],steps,
		Performance.get_monitor(Performance.TIME_PHYSICS_PROCESS)*1000.,
		RenderingServer.viewport_get_measured_render_time_cpu(viewport) if _measure else 0.,
		RenderingServer.viewport_get_measured_render_time_gpu(viewport) if _measure else 0.,
		tw.pile.active_count(),tw.releases,tw.splits,tw.crushed_units,tw.pile.secondary_count]+Array(tw.tick_cost))
	if _tracing:
		_timings[2] = stamp-_idle_clock
		_film_samples.back().append_array(Array(_timings))
		_timings.fill(0)
		_timings[3] = Time.get_ticks_usec()-stamp
	tw.tick_cost.fill(0)
	_film_tick = tick
	if _opening_trace: return
	if _film_window=="collapse" and t>=_trace_at: _trace_office(tw)
	if _observed:
		var unstable := 0
		var live_debris := 0
		for site: FilmTower in game.block:
			live_debris += site.pile.active_count()
			if site.releases>0 and site.crushed_units<=32: unstable += 1
			var phase := int(site.incoming_hits>0) | (2*int(site.releases>0)) | (4*int(site.crushed_units>0)) | (8*int(site.crushed_units>=32)) | (16*int(site.storey_work>0.))
			if phase!=_chain_events.get(site,0):
				_chain_events[site] = phase
				print("CHAIN frame=",Engine.get_process_frames()," plot=",site.name," hits=",site.incoming_hits," impulse=",site.incoming_impulse," released=",site.releases," crushed=",site.crushed_units," work=",site.storey_work)
		_film_samples.back().append_array([unstable,live_debris,held])
	var events := {"release":tw.releases>0, "split":tw.splits>0, "crush":tw.crushed_units>0,
		"secondary":tw.pile.secondary_count>0,"free":not tw.fixed,"receipt":job.state!="active"}
	for label in events:
		if events[label] and not _film_events.has(label):
			_film_events[label] = true
			_film_mark(label)

func _film_report() -> void:
	_film_window = ""
	print("TRACE_KEY live=F14,F15,F16 spans=F9-F16 pairs=bit_at_pair_mask q=dx,dy,dz,tilt_deg,chord_deg")
	for line in _trace_lines: print(line)
	print("TRACE_PEAK chord=%.2f %s supported_drift=%.4f"%[_peak_chord,_peak_pair,_supported_drift])
	var windows := {}
	var csv: FileAccess
	for arg in OS.get_cmdline_user_args():
		if not arg.begins_with("--film-csv="): continue
		var output := arg.trim_prefix("--film-csv=")
		if _presented:
			var post := FileAccess.open(output.get_basename()+"_post.csv",FileAccess.WRITE)
			if post:
				post.store_line("frame,frame_post_draw_us")
				for entry in _presented: post.store_line("%d,%d"%[entry.x,entry.y])
		csv = FileAccess.open(output,FileAccess.WRITE)
		check(csv!=null,"Writable film timing CSV")
		if csv: csv.store_line("frame,phase,simulation_s,wall_ms,physics_steps,physics_monitor_ms,render_cpu_ms,gpu_ms,active_pile,releases,splits,crushed,secondary,contacts_us,publish_us,proxies_us,storeys_us,folds_us,cuts_us,feet_us,ties_us,packet_us,kernel_us,loads_us,tears_us,bridges_us,support_us,field_us,refit_us,collect_us,prepare_us,graph_us,advance_us,air_us,members_us,cut_commit_us,cut_relink_us,cut_retire_us,reevaluate_us,risk_transfer_us,risk_motion_us"+(",sync_us,simulation_us,idle_us,monitor_us,queue_us,draw_us,begin_sync_us,interstep_sync_us,end_sync_us" if _tracing else "")+(",unstable_sites,block_debris,held_ticks" if _observed else ""))
	for row in _film_samples:
		if csv: csv.store_csv_line(PackedStringArray(row.map(str)))
		for label in ["all",row[1]]:
			if not windows.has(label): windows[label] = [[],0.,0.,0.]
			var sample: Array = windows[label]
			sample[0].append(row[3])
			for j in range(1,4): sample[j] = maxf(sample[j],row[j+4])
	if csv: csv.close()
	for label in windows:
		var sample: Array = windows[label]
		_print_window("FILM "+label,sample[0])
		print("FILM_PEAK ",label," physics_monitor=",sample[1]," render_cpu=",sample[2]," gpu=",sample[3])

func _film_turn(yaw: float,pitch: float,seconds: float,detail := false,step_orbit := false) -> void:
	var center := get_viewport().get_visible_rect().get_center()
	var down := InputEventMouseButton.new()
	down.button_index = MOUSE_BUTTON_RIGHT
	down.pressed = true
	down.position = center
	get_viewport().push_input(down,true)
	var from := Vector2(game.yaw,game.pitch)
	var zoomed := 0
	var start := t
	# A right-drag suppresses hit-stop. Releasing the button on an
	# arbitrary draw can otherwise change the set of simulated holds
	# even when every charge is scheduled on an exact block tick.
	var first: int = game.block_step if step_orbit else 0
	var span := roundi(seconds*Engine.physics_ticks_per_second)
	var elapsed := 0.
	while elapsed<seconds:
		if step_orbit:
			await get_tree().physics_frame
			elapsed = seconds if game.block_step-first>=span else float(game.block_step-first)/Engine.physics_ticks_per_second
		else:
			await get_tree().process_frame
			elapsed = t-start
		var angle := from.lerp(Vector2(yaw,pitch),smoothstep(0.,seconds,elapsed))
		var orbit := InputEventMouseMotion.new()
		orbit.position = center
		orbit.relative = (angle-Vector2(game.yaw,game.pitch))/Vector2(.005,.004)
		orbit.button_mask = MOUSE_BUTTON_MASK_RIGHT
		get_viewport().push_input(orbit,true)
		# Optional close pass uses the player's wheel focus and orbit.
		# No lens override, crop, pose write or change to simulation time.
		if detail and zoomed<10 and elapsed/seconds>.32+.064*zoomed:
			var wheel := InputEventMouseButton.new()
			wheel.position = center*Vector2(.845,.88)
			wheel.button_index = MOUSE_BUTTON_WHEEL_UP
			motion(wheel.position)
			wheel.pressed = true
			get_viewport().push_input(wheel,true)
			wheel.pressed = false
			get_viewport().push_input(wheel,true)
			zoomed += 1
	down.pressed = false
	get_viewport().push_input(down,true)
	motion(center)

# Deliberately use the first contract's camera, aim resolver and unlimited
# small tool. The block lab's heavy bank cannot represent this interaction.
# Sagitta of three adjacent floor centres in the moving frame of their
# chord. A straight leaning tower has zero sagitta. Exclude loose debris,
# open shafts and the end storeys to avoid measuring the cut itself.
func _storey_bow(tw: FilmTower) -> float:
	var result := 0.
	for i in range(16*4,mini(16*12,tw.floors.size()-16)):
		if not tw.columns[i] or not tw.columns[i].alive or not tw.columns[i+16] or not tw.columns[i+16].alive: continue
		var points := PackedVector3Array()
		for j in [i-16,i,i+16]:
			var slab := tw.floors[j]
			if not slab or not slab.alive: break
			var unit: FilmTower.Unit = tw.unit_of[j]
			if not tw._standing.has(unit): break
			var centre := tw.columns[i].pos
			centre.y = slab.pos.y
			points.append(unit.motion*slab.deformed_point(centre))
		if points.size()!=3: continue
		var axis := (points[2]-points[0]).normalized()
		if axis.is_zero_approx(): continue
		result = maxf(result,(points[1]-points[0]).slide(axis).length())
	return result

func _opening_sample(label: String) -> void:
	var tw: FilmTower = game.tower
	var retired: int = 0
	var drops: Array[float] = []
	var carried: float = 0.
	var removed: Vector3 = Vector3.ZERO
	var rooted: float = 0.
	for m: int in tw._removed_cells.values():
		while m:
			retired += 1
			m &= m-1
	for p: FilmTower.Part in tw.parts:
		var v: float = p.bounds.get_volume()
		removed[p.role] += v*((0. if p.branch else 1.)-p.fraction)
		if p.role==1 and p.alive:
			var u: FilmTower.Unit = tw.unit_of[p.cell]
			var drop: float = p.pos.y-(u.motion*p.pos).y
			if drop>.2: drops.append(drop)
			if drop>1.: carried += v*p.fraction
			if tw._standing.has(u): rooted = maxf(rooted,drop)
	drops.sort()
	var stacked: int = 0
	var stable: int = 0
	var coarse: float = 0.
	var visible: float = 0.
	var queued: float = 0.
	for request in tw.pile._requests+tw.pile.structural:
		queued += request.size.x*request.size.y*request.size.z
	for piece in tw.pile.pieces:
		visible += piece.volume
		if piece.settled:
			stable += 1
			if piece.support_id and instance_from_id(piece.support_id) is RigidBody3D: stacked += 1
			coarse += piece.volume
	if label=="survey" and tw.kernel and OS.has_environment("CQ_DIRECT_CONTACTS"):
		print("SITE_VIEW ",tw.kernel.solve(PackedVector3Array([Vector3(-66,0,0),Vector3.ZERO,Vector3.ZERO])))
	print("SITE ",label," score=",job.cash," fixed=",tw.fixed.units.size() if tw.fixed else 0,
		" retired=",retired," loose=",tw.clusters.size()-int(tw.fixed!=null),
		" drop=",drops.size()," max=",snappedf(drops.back(),.01) if drops else 0.,
		" supported=",snappedf(rooted,.01)," volume=",removed," low=",snappedf(carried,.1),
		" heap=",stable," stacks=",stacked," m3=",snappedf(coarse,.1)," work=",snappedf(tw.contact_work,.01),
		" core=",snappedf(tw.core_volume,.1)," escaped=",tw.escaped_units," seated=",tw.bearing_steps,
		" impulse=",snappedf(tw.bearing_impulse,.1)," wakes=",tw.bearing_wakes," broken=",tw.bearing_splits,
		" lost=",tw.pile.support_losses," resettled=",tw.pile.resettled," cleared=",snappedf(tw.cleared_bay_area,.1)," hanging=",tw.hanging_seats,
		" flex_sections=",tw.front.sections," fresh_breaks=",tw.pile.fresh_breaks,
		" pulse_count=",tw.pile.pulse_count," pulse_peak=",tw.pile.pulse_peak," pulse_work=",tw.pile.pulse_work,
		" cap_members=",tw.stream_members," bridge_rows=",tw.rods.bridge_rows if tw.rods else 0,
		" bridge_verified=",tw.rods.bridge_verified if tw.rods else 0,
		" swept_bearings=",tw.pile.swept_bearings,
		" landings=",tw.landing_strokes," crush_feet=",tw.crushed_posts," stroke_work=",tw.compression_work," unseated=",tw.unseated_pairs,
		" shock_bearings=",tw.pile.shock_bearings," pressure_pairs=",tw.pile.conditioned_contacts,
		" native_bed=",tw.pile.native_bed_stats(),
		" native_floor=",tw.native_ground_contacts,
		" corner_batches=",tw.native_corner_queries,
		" mid_bow=",snappedf(_storey_bow(tw),.0001)," cap_bends=",tw.cap_bends," pane_fail=",tw.panes_racked," bed_wakes=",tw.pile.bed_wakes," sockets=",tw.rods.exposed_peak," mid_layers=",tw.mid_layers," mid_panels=",tw.mid_count," steel_peak=",tw.rods.peak," steel_ticks=",tw.rods.frames_under_load," ruptures=",tw.rods.ruptured," anchor_loss=",tw.rods.lost_anchor,
		" recessed=",tw.rods.recessed_anchors," rim_peak=",tw.rods.rim_peak," retired_m2=",snappedf(tw.retired_bay_area,.1),
		" visible_m3=",snappedf(visible,.1)," waiting_m3=",snappedf(queued,.1)," bulk=",tw.pile.structural.size()," wait=",tw.pile._requests.size()," tail=",tw.pile._drift.size())

var _route_name := ""
var _watch_panels := false
var _replay_hold_at := -1
var _replay_hold_for := 0.
var _band_tick := -1
var _band_prev := Vector3.ZERO
var _band_centres := PackedVector3Array()
var _chord_prev := Vector3.ZERO
var _moving_until := -1
var _stem_lost := {}
const _STEM_ROOTS := [84,87,149,150]
const _RouteBody := preload("res://office/contact_body.gd")

# Each probe belongs to the very same three original floors throughout.
# Record all three rigid body identities and the two intervening posts.
# A broken post terminates its series. Reassignment after an island split
# starts a new interval for reversal analysis, never a new target member.
func _sample_stems(tw: FilmTower,tick: int,decks: Dictionary) -> void:
	if _stem_lost.size()==_STEM_ROOTS.size(): return
	for start: int in _STEM_ROOTS:
		if _stem_lost.has(start): continue
		var centres := PackedVector3Array()
		var bound := 0
		var bearing := 0
		var on_pile := 0
		var ids := PackedStringArray()
		for level in 3:
			var id: int = start+level*16
			var u := tw.unit_of[id]
			var p := tw.floors[id]
			var col := tw.columns[id]
			if not p or not p.alive or p.fraction<.6 or not u or u.retired: break
			if level and (not col or not col.alive or col.fraction<.5): break
			centres.append(u.motion*p.deformed_point(p.pos))
			var body := decks.get(u) as _RouteBody
			if body:
				ids.append(str(body.get_instance_id()))
				if body.bearing: bearing |= 1<<level
				if tw._deck_seats.has(body.get_instance_id()): on_pile |= 1<<level
			else:
				ids.append("fixed" if tw._standing.has(u) else "unbound")
				if tw._standing.has(u): bound += 1
		if centres.size()!=3:
			_stem_lost[start] = true
			print("BALANCE_BREAK tick=",tick," root=",start)
			continue
		var axis := centres[2]-centres[0]
		var span := axis.length()
		var offset := centres[1].distance_to((centres[0]+centres[2])*.5)
		var lean := rad_to_deg(atan2(axis.x,axis.y))
		var pitch := rad_to_deg(atan2(axis.z,axis.y))
		print("BALANCE_STEM tick=",tick," root=",start," use=",job.uses,
			" lean=",snappedf(lean,.001)," pitch=",snappedf(pitch,.001),
			" span=",snappedf(span,.001)," skew=",snappedf(offset,.001)," y=",snappedf(centres[0].y,.001),
			" fixed=",bound," support=",bearing," pile=",on_pile," bodies=",",".join(ids))

# The manifold bearing flag also includes unloaded contacts. Check the
# impulse on that same face, except where a resting seat is already known.
func _band_contact(tw: FilmTower,body: _RouteBody) -> bool:
	if tw._deck_seats.has(body.get_instance_id()): return true
	if not body.bearing: return false
	if body.sleeping: return true
	var state := PhysicsServer3D.body_get_direct_state(body.get_rid())
	if not state: return false
	for i in state.get_contact_count():
		var n := state.get_contact_local_normal(i)
		if n.y>.55 and state.get_contact_impulse(i).dot(n)>0.: return true
	return false

# Return the first newly supported bay on the original shaft. An intact
# standing socket lets us follow the post but cannot certify a landing.
func _band_support(tw: FilmTower,start: int,decks: Dictionary,lower_seats := PackedInt32Array()) -> int:
	for id in range(start,-1,-16):
		# A full-site sample visits levels bottom up. Only use a cached
		# result after proving the socket to that exact lower bay is live.
		if id!=start and not lower_seats.is_empty(): return lower_seats[id]
		var u := tw.unit_of[id]
		var slab := tw.floors[id]
		if not u or u.retired or u.remnant or not slab or not slab.alive: break
		var body := decks.get(u) as _RouteBody
		if body and _band_contact(tw,body): return id
		var post := tw.columns[id]
		if not post or not post.alive or post.section<=0.: break
		var foot: FilmTower.Foot = tw._feet.get(post)
		if foot:
			# Read the last solved stroke. Calling reaction() would advance
			# the compression history and change the next physics step.
			if foot.law.broken or foot.law.shortening<=foot.law.permanent: break
			if (foot.support and foot.support.retired) or (foot.seat_part and not foot.seat_part.alive): break
			if foot.landing:
				var normal := foot.support.motion.basis*foot.normal if foot.support else foot.normal
				if normal.y>.55: return id
				break
		if id<16 or (tw._socket_loss and tw._socket_loss[id]>=1.): break
		var lower := tw.unit_of[id-16]
		if not lower: break
		if foot:
			if foot.support!=lower: break
			continue
		var node: FilmTower.FloorFrame.Support = tw._standing.get(u)
		if node and node.section>0. and node.below and node.below.unit==lower: continue
		# After contact release, the remaining steel only carries tension.
		# Any later compression must be observed on the body itself.
		var seam: FilmTower.StoreyLink = tw._seams.get(u)
		var below := decks.get(lower) as _RouteBody
		if seam and not seam.broken and not seam.released and seam.area>=.01 and body and below:
			if seam.high==body.get_instance_id() and seam.low==below.get_instance_id(): continue
		var crossing: FilmTower.StoreyLink = tw._cross_joint.get(u)
		if tw._crossings.get(u)!=lower or not crossing or crossing.broken or crossing.released or crossing.area<.01: break
	return -1

# One sample per original slab, shared by every overlapping 3/4-bay
# window in check_rocking.py. Missing IDs and broken edges are gaps.
# Coordinates are integer mm. Bits 1/2 are direct/path support, 4/8
# are live edges to id+1/id+4, 16 is the original frame solver.
func _sample_panels(tw: FilmTower,tick: int,decks: Dictionary) -> void:
	var edges := PackedByteArray()
	edges.resize(tw.floors.size())
	for tie in tw._ties:
		var a := tie.id
		var b := tie.across
		if not tie.strip or tie.strip.broken: continue
		if tie.source!=tw.unit_of[a] or tie.neighbor!=tw.unit_of[b]: continue
		if b-a==1: edges[a] |= 4
		elif b-a==4: edges[a] |= 8
	var seats := PackedInt32Array()
	seats.resize(tw.floors.size())
	seats.fill(-1)
	var cells := PackedStringArray()
	for id in tw.floors.size():
		var u := tw.unit_of[id]
		var slab := tw.floors[id]
		if not u or u.retired or u.remnant or not slab or not slab.alive: continue
		var flags := 16 if tw._standing.has(u) else 0
		seats[id] = _band_support(tw,id,decks,seats)
		if seats[id]>=0: flags |= 2
		if seats[id]==id: flags |= 1
		if (id&3)!=3 and (edges[id]&4 or tw.unit_of[id+1]==u) and tw.domains._edge(tw.floors,id,1)>0.: flags |= 4
		if (id&12)!=12 and (edges[id]&8 or tw.unit_of[id+4]==u) and tw.domains._edge(tw.floors,id,4)>0.: flags |= 8
		var point := (u.motion*slab.deformed_point(slab.pos))*1000.
		cells.append("%d,%d,%d,%d,%d"%[id,roundi(point.x),roundi(point.y),roundi(point.z),flags])
	print("PANELS tick=",tick," use=",job.uses," data=",";".join(cells))

# Follow four original, adjacent floor bays on storey 12. A disappearing
# member never hands its label to the fastest chip or the next intact slab.
# Angle is signed elevation of the chord. Span and internal deviations let
# the analysis reject a torn row rather than mistake a falling end for roll.
func _sample_band(tw: FilmTower) -> void:
	var tick := Engine.get_physics_frames()
	var decks := {}
	if tw.releases:
		for g in tw.clusters:
			if g==tw.fixed: continue
			for d in g.physical():
				if not is_instance_valid(d.body): continue
				for u in d.units: decks[u] = d.body
	_sample_stems(tw,tick,decks)
	if _watch_panels: _sample_panels(tw,tick,decks)
	var pts := PackedVector3Array()
	var rooted := 0
	var seats := 0
	var mask := 0
	for id in range(180,184):
		var u := tw.unit_of[id]
		var p := tw.floors[id]
		if not u or u.retired or not p or not p.alive: continue
		mask |= 1 << (id-180)
		pts.append(u.motion*p.deformed_point(p.pos))
		if tw._standing.has(u):
			rooted += 1
		elif tw._deck_seats:
			for g in tw.clusters:
				if g==tw.fixed: continue
				var d := g.deck(u)
				if not d or not u in d.units: continue
				if is_instance_valid(d.body) and tw._deck_seats.has(d.body.get_instance_id()): seats += 1
				break
	if mask!=15:
		if mask!=_prior_mask: print("BALANCE_GAP tick=",tick," mask=",mask)
		_prior_mask = mask
		return
	_prior_mask = mask
	var rigid := 0
	var supporting := 0
	var speed := -1.
	var elapsed := 6.*get_physics_process_delta_time()
	for i in 4:
		var seat := _band_support(tw,180+i,decks)
		if seat==180+i: rigid += 1
		if seat>=0: supporting += 1
		if tick==_band_tick+6 and _band_centres.size()==4 and elapsed>0.:
			speed = maxf(speed,pts[i].distance_to(_band_centres[i])/elapsed)
	_band_centres = pts
	var chord := pts[3]-pts[0]
	var signed_angle := rad_to_deg(atan2(chord.y,Vector2(chord.x,chord.z).length()))
	var residual := maxf(pts[1].distance_to(pts[0].lerp(pts[3],1./3.)),pts[2].distance_to(pts[0].lerp(pts[3],2./3.)))
	var centre := (pts[0]+pts[1]+pts[2]+pts[3])*.25
	var origin := (tw.floors[180].pos+tw.floors[183].pos)*.5
	if tick==_band_tick+6 and residual<.8 and absf(chord.length()-19.5)<1.:
		# The player sees a whole moving storey well before the last seat
		# lets go. Do not fire through that movement. Six ticks at 90 Hz.
		if centre.distance_to(_band_prev)>.025 or chord.distance_to(_chord_prev)>.045:
			_moving_until = tick+45
	_band_prev = centre
	_chord_prev = chord
	_band_tick = tick
	# Same storey, perpendicular chord through 181. Reject loss of an
	# endpoint as a gap, even if a neighbouring bay remains in view.
	var cross_row := PackedVector3Array()
	for id in [177,181,185,189]:
		var u := tw.unit_of[id]
		var p := tw.floors[id]
		if not u or u.retired or not p or not p.alive: break
		cross_row.append(u.motion*p.deformed_point(p.pos))
	var side := ""
	if cross_row.size()==4:
		var arm := cross_row[3]-cross_row[0]
		var pitch := rad_to_deg(atan2(arm.y,Vector2(arm.x,arm.z).length()))
		var depth_error := maxf(cross_row[1].distance_to(cross_row[0].lerp(cross_row[3],1./3.)),
			cross_row[2].distance_to(cross_row[0].lerp(cross_row[3],2./3.)))
		side = " pitch=%.3f depth=%.3f bend=%.3f"%[pitch,arm.length(),depth_error]
	print("BALANCE_ROW tick=",tick," use=",job.uses," angle=",snappedf(signed_angle,.001),
		" span=",snappedf(chord.length(),.001)," skew=",snappedf(residual,.001),
		" drop=",snappedf(origin.y-centre.y,.001)," dx=",snappedf(centre.x-origin.x,.001),
		" dz=",snappedf(centre.z-origin.z,.001),
		" fixed=",rooted," bearing=",seats," pile_contacts=",tw.bearing_steps,side,
		" rigid=",rigid," supporting=",supporting," speed=",snappedf(speed,.001))

var _prior_mask := 15

# These paths are screen targets only. They never touch damage, strength,
# velocity, time scale or scoring. Hit locations come from the player pick.
func _route_target(route: String,index: int) -> Vector3:
	var x: float = [-9.75,-3.25,3.25,9.75][index%4]
	if route=="base":
		return Vector3(x,[3.5,7.1,4.8][(index/4)%3],-10.31)
	if route=="mid":
		var level: float = [16.03,21.5,14.3,25.1,17.9,10.7][(index/4)%6]
		return Vector3(x,level,-10.31)
	var lane: Vector2 = [Vector2(9.75,16.03),Vector2(9.75,10.7),Vector2(3.25,16.03),
		Vector2(9.75,17.9),Vector2(3.25,10.7),Vector2(9.75,7.1),Vector2(3.25,17.9),
		Vector2(-3.25,14.3),Vector2(-3.25,10.7),Vector2(3.25,7.1)][index%10]
	return Vector3(lane.x,lane.y,-10.31)

# Use right-drag to inspect the open arcade at eye level. A column hidden
# behind another member never counts as a direct hit: the same rendered
# surface has to be under the player cursor. Stop tracking a member once
# it has become a loose fragment. The usual screen re-aim handles debris.
func _orbit_pick(tw: FilmTower,index: int) -> Vector2:
	var views := [.42,.89,1.32,1.82,2.28,2.68,3.22,3.73,4.23,4.67,5.16,5.72]
	var yaw: float = views[index%views.size()]
	yaw = game.yaw+wrapf(yaw-game.yaw,-PI,PI)
	var pitch := -.116
	if tw.releases>64: pitch = .16
	await _film_turn(yaw,pitch,.82)
	await wait_for(.18)
	if job.state!="active" or job.settling: return Vector2.INF
	var bounds := get_viewport().get_visible_rect().grow(-32.)
	var batch = tw.pick_batch()
	var best := Vector2.INF
	var nearest := INF
	var bias := Vector3(sin(yaw),0.,-cos(yaw))*8.
	for id in range(64,80):
		var part := tw.columns[id]
		var u := tw.unit_of[id]
		if not part or not part.alive or not u or u.retired: continue
		for fraction: float in [0.,.27,-.27]:
			var local := part.pos+Vector3.UP*(part.size.y*fraction)
			var aim := u.motion*part.deformed_point(local)
			var point: Vector2 = game.cam.unproject_position(aim)
			if not bounds.has_point(point): continue
			var hit: Dictionary = job.pick(point,batch)
			if hit.get("part")!=part or not job.charges.can_mount(hit): continue
			var score := Vector2(aim.x-bias.x,aim.z-bias.z).length()+absf(fraction)
			if score>=nearest: continue
			var current: Dictionary = job.pick(point)
			if current.get("part")!=part or not job.charges.can_mount(current): continue
			nearest = score
			best = point
	if best.is_finite(): return best
	var face := Vector3(bias.x,16.03,bias.z)
	return surface_near(job,game.cam.unproject_position(face))

func _route_report(tw: FilmTower,label: String) -> void:
	print(label," route=",_route_name," t=",t," count=",job.uses," state=",job.state,
		" gross=",job.paid," cost=",job.expenses," net=",job.cash," credit=",job.credited,
		" cleared=",tw.cleared_bay_area," percent=",job.clearance," retired=",tw.retired_bay_area,
		" landed=",job.balance_landed_m2," work_m2=",job.balance_work_m2," total_m2=",job.balance_total_m2,
		" fixed=",tw.fixed.units.size() if tw.fixed else 0," releases=",tw.releases,
		" crushed=",tw.crushed_units," contact_work=",tw.contact_work," seats=",tw.bearing_steps,
		" lost=",tw.pile.support_losses," resettled=",tw.pile.resettled,
		" split=",tw.pile.secondary_count," manual=",tw.pile.recovered," left=",job.time)

# Delay only the replay driver's next action. Run on the physics clock
# with the tree's pause state, so impact stops do not consume the hold.
func _opening_hold() -> void:
	_replay_hold_at = -1
	print("ROUTE_HOLD start=",Engine.get_physics_frames()," use=",job.uses," seconds=",_replay_hold_for)
	await get_tree().create_timer(_replay_hold_for,false,true).timeout
	print("ROUTE_HOLD end=",Engine.get_physics_frames()," use=",job.uses)

func _opening_replay() -> void:
	var sheet = game.desk.stages
	click(sheet.rows[0].get_global_rect().get_center())
	await wait_for(.46)
	click(sheet.launch.get_global_rect().get_center())
	await wait_for(.56)
	check(job.stage==0 and job.stock[0]==-1 and job.tool==0,"First job tool")
	var tw = game.tower
	var count: int = tw.fixed.units.size()
	print("OPEN_MODEL cells=",count," strands=",tw.strands)
	if _opening_trace:
		_film_tick = Engine.get_physics_frames()
		_start_sample()
		_film_window = "ready"
		tw.tick_cost.fill(0)
	if "--grouped-office" not in OS.get_cmdline_user_args():
		check(count==244 and tw.strands==16,"Cell replay requires the full 244 independent carriers")
	var route: String = "inside"
	var goal: int = job.JOBS[0].goal
	check(job.balance_value(1.e6,Vector2.ZERO,0.,1.)<=goal*.05,"Stripping every facade cannot clear the job")
	check(job.balance_value(1.e6,Vector2.ONE*1.e6,0.,1.)<goal,"No clearance credit for exposed or mobile bays")
	for arg: String in OS.get_cmdline_user_args():
		if arg.begins_with("--entry="): route = arg.get_slice("=",1)
		elif arg.begins_with("--hold-at="): _replay_hold_at = int(arg.get_slice("=",1))
		elif arg.begins_with("--hold-for="): _replay_hold_for = float(arg.get_slice("=",1))
		elif arg=="--watch-panels": _watch_panels = true
	if _replay_hold_at<1 or not is_finite(_replay_hold_for) or _replay_hold_for<=0.: _replay_hold_at = -1
	if _watch_panels or _replay_hold_at>0: _route_name = route
	if route.begins_with("corner") or route=="stop-after-opening":
		var corner: int = int(route.trim_prefix("corner"))
		var sign_x: float = 1. if corner&1 else -1.
		var sign_z: float = 1. if corner&2 else -1.
		if route!="stop-after-opening": game.yaw = atan2(sign_x,-sign_z)
		game._view()
		await wait_for(.3)
		var height := 3.4
		for arg: String in OS.get_cmdline_user_args():
			if arg.begins_with("--corner-height="): height = float(arg.get_slice("=",1))
		var aim: Vector2 = surface_near(job,game.cam.unproject_position(Vector3(12.8*sign_x,height,10.3*sign_z)))
		if route=="stop-after-opening":
			var view_size := get_viewport().get_visible_rect().size
			aim = view_size*.5+Vector2(-86.,264.)*(view_size.y/900.)
		check(aim.is_finite(),"Missing corner")
		if not aim.is_finite(): return
		print("CORNER ",corner," ",job.pick(aim).get("at"))
		click(aim)
		print("CORNER_INSTALL 1 mounted=",job.charges.marked.size()," hint=",job.info)
		await wait_for(.2)
		key(KEY_SPACE)
		await wait_for(.4)
		await await_tool()
		var uses := 1
		if job.uses==_replay_hold_at: await _opening_hold()
		if "--repeat-corner" in OS.get_cmdline_user_args():
			for off: Vector3 in [Vector3(9.*sign_x,4.,10.3*sign_z),Vector3(12.8*sign_x,5.,6.*sign_z)]:
				await wait_for(2.)
				var next := surface_near(job,game.cam.unproject_position(off))
				check(next.is_finite(),"No adjacent corner material")
				if not next.is_finite(): return
				print("CORNER_MORE ",corner," ",job.pick(next).get("at"))
				click(next)
				print("CORNER_INSTALL ",uses+1," mounted=",job.charges.marked.size()," hint=",job.info)
				await wait_for(.2)
				print("CORNER_IGNITE mounted=",job.charges.marked.size()," uses=",job.uses," hold=",game._hold_ticks)
				key(KEY_SPACE)
				await wait_for(.4)
				await await_tool()
				uses += 1
				print("CORNER_RESULT used=",job.uses," hint=",job.info)
				if job.uses==_replay_hold_at: await _opening_hold()
		for n in [2,8,22,45]:
			await wait_for(float(n))
			_opening_sample(route)
			check(job.uses==uses,"Expected %d accepted placements at this corner, got %d"%[uses,job.uses])
			check(job.state=="active" and tw.fixed and tw.fixed.units.size()*10>=count*9 and not tw.escaped_units and job.cash<goal,"Single corner propagated outside local bays")
		_route_name = ""
		return
	var compare := route in ["base","wing","mid","orbit"]
	var limit := 32
	if compare:
		_route_name = route
		for arg: String in OS.get_cmdline_user_args():
			if arg.begins_with("--route-limit="): limit = clampi(int(arg.get_slice("=",1)),1,48)
		_route_report(game.tower,"ROUTE_START")
	var targets := [Vector2(714,714),Vector2(866,692),Vector2(790,719)]
	if route=="alternate": targets = [Vector2(714,493),Vector2(714,714),Vector2(866,692)]
	var view := get_viewport().get_visible_rect().size
	var follow := [Vector3(8.8,15.,-10.31),Vector3(-7.,16.,-10.31),Vector3(2.5,22.,-10.31),Vector3(-8.,26.,-10.31),Vector3(7.,27.,-10.31)]
	if route=="alternate": follow[0] = Vector3(0.,4.,-10.4)
	var inside: Array[Vector3] = [Vector3(-3.25,5.3,-2.6),Vector3(3.25,5.3,-2.6),Vector3(-9.75,3.4,-2.6),Vector3(9.75,3.4,-2.6),Vector3(3.,11.,-2.6),Vector3(-3.,11.,-2.6)]
	if route=="inside": follow = inside.duplicate()
	follow.append_array(inside)
	for height: float in [9.,15.,21.,27.,33.]:
		for x: float in [-9.75,3.25,-3.25,9.75]: follow.append(Vector3(x,height,2.6))
	var revisit := 0
	for i in (limit*2 if compare else follow.size()+5):
		if job.state!="active" or job.settling: break
		if compare and job.uses>=limit: break
		var p := Vector2.INF
		# Let active progressive collapse finish before aiming again.
		# The target can move out from under the pointer during a stroke.
		var coasting := compare and Engine.get_physics_frames()<=_moving_until
		if coasting or (i>=3 and (tw.releases>count/4 or game._site_close)):
			if coasting: print("ROUTE_COAST start=",t," count=",job.uses)
			for wait_step in 110:
				if job.state!="active" or job.settling: break
				if not tw.falling() and not (compare and Engine.get_physics_frames()<=_moving_until): break
				await wait_for(.1)
			if coasting:
				print("ROUTE_COAST end=",t," count=",job.uses)
				_route_report(game.tower,"ROUTE_AFTER")
			if job.state!="active" or job.settling: break
		var loose := i==5 or i==8
		if route=="orbit":
			p = await _orbit_pick(game.tower,i)
			if job.state!="active" or job.settling: break
		elif compare:
			loose = false
			var aim_at := _route_target(route,i)
			var q: Vector2 = game.cam.unproject_position(aim_at)
			p = surface_near(job,q)
			if p.is_finite():
				var hit: Dictionary = job.pick(p)
				if not job.charges.can_mount(hit): p = Vector2.INF
				elif hit.has("piece_id"): loose = true
		elif i<3:
			p = view*.5+(Vector2(targets[i])-Vector2(800,450))*(view.y/900.)
			if route=="alternate": p = surface_near(job,p)
		elif loose:
			var batch = tw.pick_batch()
			for piece in tw.pile.pieces:
				if not piece.collision_layer or not piece.settled or piece.split_speed==INF: continue
				var q: Vector2 = game.cam.unproject_position(piece.position)
				if not get_viewport().get_visible_rect().grow(-24).has_point(q): continue
				var hit: Dictionary = job.pick(q,batch)
				if hit.has("piece_id") and job.charges.can_mount(hit) and job.pick(q).has("piece_id"):
					p = q
					break
			if not p.is_finite(): loose=false
		if not compare and i>=3 and not loose:
			p = surface_near(job,game.cam.unproject_position(follow[clampi(i-3-int(i>5)-int(i>8),0,follow.size()-1)]))
		# The upper storeys may now be a heap below the old screen targets.
		# Use only the remaining slots in the original route. Require a
		# visible, mountable face confirmed through the normal click ray.
		if i>=3 and not p.is_finite() and tw.releases>count/4 and "--fixed-aims" not in OS.get_cmdline_user_args():
			var batch = tw.pick_batch()
			for sample in 48:
				var slot := (sample+revisit)%48
				var point := view*Vector2(.22+.08*(slot%8),.74-.09*(slot/8))
				var face: Dictionary = job.pick(point,batch)
				if not job.charges.can_mount(face): continue
				var near: Dictionary = job.pick(point)
				if not job.charges.can_mount(near): continue
				if near.has("part") and near.part.role>=2: continue
				if near.has("piece_id") and job.cleanup>=job.CLEANUP_LIMIT: continue
				p = point
				loose = near.has("piece_id")
				revisit = (slot+1)%48
				print("OPEN_REAIM slot=",i," screen=",point," exposed=",near.at," loose=",loose)
				break
		if not p.is_finite(): continue
		motion(p)
		await wait_for(.17)
		click(p)
		await wait_for(.22)
		if job.settling or job.state!="active": break
		if job.charges.marked.is_empty():
			check(compare or i>2,"Missed a reference opening")
			continue
		var before: int = job.uses
		var recovered: int = tw.pile.recovered
		var aimed: Dictionary = job.charges._location(job.charges.marked[0]) if compare else job.pick(p)
		if compare: loose = aimed.get("loose",false)
		print("OPEN_INPUT t=",t," point=",p," at=",aimed.get("at")," radius=",minf(job.blast,job.BIT) if compare and loose else job.blast," loose=",loose)
		key(KEY_SPACE)
		await wait_for(.25)
		await await_tool()
		await wait_for(2.25 if compare else (6. if i==2 or i==3 or (i==0 and route=="alternate") else 2.25))
		_opening_sample(str(i+1))
		print("OPEN_RESULT t=",t," count=",job.uses," score=",job.cash," state=",job.state,
			" fixed=",tw.fixed.units.size() if tw.fixed else 0," pieces=",tw.pile.pieces.size(),
			" releases=",tw.releases," crushed=",tw.crushed_units," work=",tw.contact_work,
			" split=",tw.pile.secondary_count," recovered=",tw.pile.recovered)
		check(job.uses==before+1,"One accepted action per placement")
		if compare: _route_report(game.tower,"ROUTE_RESULT")
		if job.uses==_replay_hold_at: await _opening_hold()
		if compare: continue
		if loose: check(tw.pile.recovered>recovered,"Mounted loose block must fragment")
		if i<3:
			check(tw.fixed and tw.fixed.units.size()>=count/2 and job.state=="active","Early loss of the first office")
			check(job.cash==job.paid-job.expenses-job.fine and job.cash<goal,"Opening net income must include charges")
		if i==2 and route!="alternate":
			check(tw.releases>0 and tw.pile.pieces.size()>0 and tw.escaped_units==0,"No local release or usable debris")
	if compare and job.state=="active" and not job.settling:
		for step in 80:
			if job.state!="active" or job.settling: break
			await wait_for(.1)
	await wait_receipt()
	await wait_for(5.)
	_opening_sample("end")
	if "--watch-heap" in OS.get_cmdline_user_args() and job.state=="won":
		var receipt: int = job.credited
		click(game.contract_hud._buttons.survey.get_global_rect().get_center())
		await wait_for(.5)
		check(game.contract_hud.is_surveying(),"Cannot inspect the physical site")
		# The inspection clock starts while cut-offs are still being
		# published. Include that work and all admissions, then observe
		# two more seconds and sample the actual last frame.
		for i: int in 60:
			if i%5==0: print("HEAP t=",i," waiting=",tw.pile._requests.size()," tail=",tw.pile._drift.size()," active=",tw.pile.active_count()," peak=",tw.pile.peak_active)
			if tw.pile._requests.is_empty() and tw.pile.structural.is_empty() and tw.pile._drift.is_empty(): break
			await wait_for(1.)
		await wait_for(2.)
		if _audit_rest:
			_measuring_bed = true
			await wait_for(10.)
			print("BED_REST quiet_samples=",_quiet_samples," jumps=",_rest_jumps," survey_peak=",_rest_peak," survey_up=",_rest_top,
				" raw_peak=",_raw_peak," over40=",_fast_sample.size())
		_opening_sample("survey")
		check(job.credited==receipt,"Survey changed the receipt")
		check(tw.pile._requests.is_empty() and tw.pile.structural.is_empty(),"Unpublished debris in survey")
		check(tw.pile._drift.is_empty(),"Unresolved ballistic pieces in survey")
	if compare:
		_route_report(game.tower,"ROUTE_END")
		check(job.uses>0,"No accepted inputs in comparison")
	_route_name = ""
	if _detail_pass and not compare: check(_inspected,"Did not enter collapse view")
	print("OPEN_END state=",job.state," uses=",job.uses," score=",job.cash," credit=",job.credited)
	if not compare or job.state=="won":
		check(job.state=="won" and job.balance_work_m2>0. and job.credited>0,"Actual clearance required for settlement")
	check(tw.escaped_units==0,"Escaped material in opening replay")

func _office_film() -> void:
	var sheet = game.desk.stages
	click(sheet.rows[0].get_global_rect().get_center())
	await wait_for(.45)
	click(sheet.launch.get_global_rect().get_center())
	await wait_for(.72)
	check(job.stage==0 and job.tool==0 and not job.started,"Open intact office")
	_film_tick = Engine.get_physics_frames()
	_start_sample()
	_film_window = "prepare"
	_film_mark("intact")
	var tw = game.tower
	var follow_up: Array[Vector3] = []
	for side in [1.,-1.]:
		await _film_turn(.05 if side>0 else PI-.05,.16, .4 if side>0 else 2.75)
		for x: float in [-9.2,-2.,2.,9.2]:
			var at := Vector3(x*side,5.24,-10.31*side)
			if side<0. and ("--banks" in OS.get_cmdline_user_args() or ("--waves" in OS.get_cmdline_user_args() and x<0.)):
				follow_up.append(at)
				continue
			if "--stepped" in OS.get_cmdline_user_args() and x*side>0.:
				at.y += 10.8
			if not install_near(game.cam.unproject_position(at)): return
			await wait_for(.18)
	await _film_turn(PI+.61,.19,.85)
	if "--wide" in OS.get_cmdline_user_args():
		var wheel := InputEventMouseButton.new()
		wheel.button_index = MOUSE_BUTTON_WHEEL_DOWN
		wheel.position = get_viewport().get_visible_rect().get_center()
		wheel.pressed = true
		get_viewport().push_input(wheel,true)
		wheel.pressed = false
		get_viewport().push_input(wheel,true)
	check(job.charges.marked.size()+follow_up.size()==8 and tw.releases==0,"All installations before ignition")
	_film_window = "ready"
	_film_mark("ready")
	await wait_for(1.5)
	_film_window = "collapse"
	_film_mark("ignite")
	hud_click("ignite")
	await await_tool()
	if follow_up:
		await wait_for(.95)
		for point in follow_up:
			if not install_near(game.cam.unproject_position(point)): return
			await wait_for(.24)
		_film_mark("followup")
		hud_click("ignite")
		if "--side-view" in OS.get_cmdline_user_args():
			await _film_turn(PI+1.36,.12,1.14,"--seam-view" in OS.get_cmdline_user_args())
		await await_tool()
	var start := t
	var quiet_since := t
	while t-start<36.:
		await get_tree().process_frame
		if tw.impacts_pending() or tw.falling(): quiet_since = t
		if "--wide" in OS.get_cmdline_user_args() and t-start>=5.:
			if tw.pile.has_fast_piece(3.,16.): quiet_since = t
		if t-start>=7. and t-quiet_since>1.: break
	_film_mark("rest")
	_film_window = "hold"
	await wait_for(2.35)
	var high := 0.
	for g in tw.clusters:
		for u in g.units: high = maxf(high,(u.draw.transform*u.center).y)
		if g!=tw.fixed: print("RESIDUAL lo=",g.lo," position=",g.body.position," velocity=",g.body.linear_velocity," shapes=",g.collision_count)
	print("RIFT commits=",tw.front.advances," extended=",tw.front.progressed," through=",tw.front.through," glass=",tw.front.glass_cuts," voxels=",tw.front.displaced," peak_ms=",tw.front.max_ms," skin=",tw.skin_started," cracked=",tw.skin_cracked," shed=",tw.skin_lost)
	print("BRIDGES attached=",tw.rods.started," peak_loaded=",tw.rods.peak," loaded_ticks=",tw.rods.frames_under_load," load=",tw.rods.peak_load," pullout=",tw.rods.ruptured," lost=",tw.rods.lost_anchor," work=",tw.rods.work," segments=",tw.rods.displayed)
	print("RESIDUE peak_dv=",sqrt(tw.peak_velocity_jump)," shocks=",tw.impulse_fractures," lost=",tw.escaped_units)
	print("PROXY changed=",tw.proxy_submitted," retained=",tw.proxy_skipped," graphs=",tw.domains.batches," meshes=",tw.native_surfaces)
	print("ARC posts=",tw.post_fits," folds=",tw.integrated_folds," bars=",tw.rods.native_segments," rails=",tw.rails_engaged," failed=",tw.rails_lost)
	print("PATCH peak=",tw.patch_peak," fixed_folds=",tw.braced_folds," fixed_angle_deg=",rad_to_deg(tw.braced_peak)," dense_splits=",tw.pile.dense_splits," saturated=",tw.pile.saturated_splits)
	print("NATIVE ticks=",tw.native_ticks," edges=",tw.native_edges," rods=",tw.native_steel," empty_retired=",tw.empty_decks," cut_graphs=",tw.Domains.Graph.native_cuts," catchup=",tw.catchup_ticks," held_edits=",tw.deferred_edits," columns=",tw.native_columns," submitted=",tw.pile.native_draws," blows=",tw.pile.native_hits," peak_us=",tw.native_peak," loss=",tw.native_damage)
	print("ISLANDS examined=",tw.domains.examined," bodies=",tw.domains.separated," cells=",tw.domains.released_cells," cross=",tw.domains.crossing," upper=",tw.domains.upper_cross," free_webs=",tw.domains.free_webs," concurrent=",tw.domains.peak_live," recut=",tw.domains.recut," contacts=",tw.domains.colliding," impact_breaks=",tw.domains.further_breaks," twist_deg=",rad_to_deg(tw.domains.peak_twist)," torsional_moment=",tw.domains.peak_torque," peak_ms=",tw.domains.peak_ms)
	print("DOMAINS separated=",tw.plate_splits," diagonal=",tw.oblique_wings," simultaneous=",tw.max_live_wings," swung=",tw.swinging_wings," steel20=",tw.retained_wings," peak_deg=",rad_to_deg(tw.max_swing)," loose=",tw.loose_wings," extensions=",tw.extensions," redirects=",tw.reroutes," seats=",tw.split_seats)
	print("PANEL refined=",tw.refined," opened=",tw.opened_cells," middle_open=",tw.peeled_mid," panes=",tw.broken_fins," peak_deg=",rad_to_deg(tw.hinge_peak)," mid_layers=",tw.mid_layers," cells=",tw.mid_count," frame=",tw.mid_frame," mask=",tw.mid_mask," height=",tw.mid_height," cuts=",tw.secondary_cuts," debris=",tw.debris_cuts," pile=",tw.pile.deposited)
	print("FRAME_PHYS support=",tw.supported_shift," tilt=",tw.supported_tilt," beam_shear=",tw.beam_shear," beam_bend=",tw.beam_bend," speed=",tw.carry_velocity," motion=",tw.carry_displacement," peak_ms=",tw.beam_peak_ms," feedback=",tw.load_updates)
	print("FLEX tick=",tw.first_yield_tick," drop=",tw.prebreak_drop," shear=",tw.prebreak_shear," bend=",tw.prebreak_bend," breaks=",tw.flex_breaks," work=",tw.flex_work," peak_ms=",tw.flex_peak_ms," cut_ms=",tw.peak_cut_ms)
	print("FILM_END height=",high," fold=",tw.max_fold," lag=",tw.peak_lag," remaining=",tw.dynamic_count()," uses=",job.uses)
	_film_mark("end")
	check(not tw.falling() and not tw.impacts_pending(),"Wait until landing")
	check(tw.releases>=4 and high<24. and tw.crushed_units>=32,"All office wings must descend")

# Exercise the player shortcuts, repeated resets and the return to the
# office. The film tests call the same start routine directly for timing.
func _campus_controls() -> void:
	var prior: Array[int] = []
	for action in [KEY_B,KEY_N,KEY_R,KEY_ESCAPE,KEY_N,KEY_B,KEY_ESCAPE]:
		key(action)
		await wait_for(.3)
		await get_tree().process_frame
		for id in prior:
			check(not is_instance_id_valid(id),"Previous plot survived the switch")
		prior.clear()
		var district = game.get_node("District")
		if action==KEY_ESCAPE:
			check(game.desk.visible and not game.block and district._campus==0,"Return did not restore the office")
			continue
		var row: bool = action==KEY_N or action==KEY_R
		check(game.block.size()==3 and not game.desk.visible,"Missing campus after shortcut")
		if game.block.size()!=3: return
		check(district._campus==(2 if row else 1) and game.row_site==row,"Wrong block after retry")
		var offset: Vector3 = game.block[2].position
		check(is_equal_approx(offset.z,-2.*game.OFFICE_PITCH) if row else is_equal_approx(offset.x,game.SIDE_PITCH),"Wrong third plot")
		for plot in game.block:
			prior.append(plot.get_instance_id())
			check(plot.peers.size()==2 and plot.fixed_commit and not plot.is_physics_processing(),"Duplicated block physics")
			check(plot._curtain_contact and plot._seat_reactions,"Missing office contacts")
	print("CAMPUS_CONTROLS switches=7 restored=",game.block.is_empty())

# Three independent nets. Only the selected building receives direct cuts.
# The adjacent plots must acquire damage through Jolt contacts alone.
func _block_film() -> void:
	# Include impact holds in wall timings. The real gameplay nodes pause.
	process_mode = Node.PROCESS_MODE_ALWAYS
	var chain := "--chain" in OS.get_cmdline_user_args()
	game.start_block(chain)
	var plots = game.block
	var probe
	for option in OS.get_cmdline_user_args():
		if option.begins_with("--order-trace="):
			probe = preload("res://tests/order_probe.gd").new()
			add_child(probe)
			probe.watch(game,option.trim_prefix("--order-trace="))
	print("BACKEND physics_thread=",ProjectSettings.get_setting_with_override("physics/3d/run_on_separate_thread"),
		" seat_reactions=",plots[0]._seat_reactions," sweep=",plots[0]._curtain_contact)
	var args := OS.get_cmdline_user_args()
	var reverse := "--reverse" in args
	var side := -1. if reverse else 1.
	var tw = plots[1] if reverse else plots[0]
	# Check authored geometry rather than nominal column spacing.
	var envelope: AABB = tw.parts[0].bounds
	for part in tw.parts: envelope = envelope.merge(part.bounds)
	for i in plots.size():
		for j in range(i+1,plots.size()):
			var delta: Vector3 = (plots[i].position-plots[j].position).abs()-envelope.size
			var clearance := Vector2(maxf(0.,delta.x),maxf(0.,delta.z)).length()
			print("PLOTS a=",i," b=",j," gap=",clearance," envelope=",envelope.size)
			check(clearance>=13.,"Office parcels intersect the access corridor")
	var first_tick := 0
	# Retain the original real-time stress test. A second replay uses
	# simulation ticks for both sites, independent of render stalls,
	# slow motion, and camera turns. Never skip a simulation tick.
	var paired := "--parallel-sites" in args and "--tick-sites" in args
	var timed := chain or paired
	_observed = tw
	if "--record-film" in args or OS.has_feature("movie") or "--write-movie" in OS.get_cmdline_args(): game.action("hide")
	if reverse:
		game.aim = Vector3(3.,25.,-13.)
		game.yaw = -1.09
		game.pitch = .24
		game._view()
	# A fixed idle time in physics steps keeps Jolt sleep/island history
	# independent of the startup frame, export overhead and movie rate.
	if timed:
		while game.block_step<roundi(1.1*Engine.physics_ticks_per_second):
			await get_tree().physics_frame
	else: await wait_for(1.1)
	_film_tick = Engine.get_physics_frames()
	_block_tick = game.block_step
	_start_sample()
	_film_window = "ready"
	_film_mark("intact")
	var spacing := 3.71 if paired else 5.5
	for option in args:
		if option.begins_with("--bank-seconds="):
			spacing = option.get_slice("=",1).to_float()
	# Additional fixed player inputs for measuring sensitivity, without
	# moving a plot, changing the tool, or targeting the receiving site.
	var strike_height := 5.24
	var partial := 0
	var inner := 2.
	var outer := 9.2
	var stagger := 0.
	for flag in args:
		if flag.begins_with("--first-outer="): outer = flag.get_slice("=",1).to_float()
		if flag.begins_with("--stagger="): stagger = flag.get_slice("=",1).to_float()
		if flag.begins_with("--first-height="): strike_height = flag.get_slice("=",1).to_float()
		if flag.begins_with("--office-inputs="): partial = flag.get_slice("=",1).to_int()
		if flag.begins_with("--first-inner="): inner = flag.get_slice("=",1).to_float()
	var single := "--one-bank" in args
	var staged := "--office-stages" in args
	var compare := "--office-compare" in args
	var notch := "--office-notch" in args
	if notch: check(compare,"Mid-level comparison requires --office-compare")
	var followup := 4
	for flag in args:
		if flag.begins_with("--office-followup="):
			followup = flag.get_slice("=",1).to_int()
			check(compare and followup in [1,2,3,4],"Use 1 to 4 follow-up placements with --office-compare")
	if compare: check(chain and not partial and not single and not staged,"Compare needs two full rounds on the primary office")
	if staged: check(chain and not partial and not single,"Office stages require two rounds on a single plot")
	if partial:
		check(single and chain and partial in [1,2,3,4],"Partial office test requires one bank and 1-4 inputs")
		print("PARTIAL_OFFICE placements=",partial)
	print("BANK y=",strike_height," inner=",inner," outer=",outer," stagger=",stagger," single=",single)
	for bank in [side,-side]:
		if single and bank!=side: break
		if timed and first_tick>0:
			# Sample the moving target at a fixed simulation step too.
			while game.block_step-first_tick < roundi(spacing*Engine.physics_ticks_per_second):
				await get_tree().physics_frame
			if compare:
				check(tw.fixed and tw.fixed.units.size()>=tw.units.size()/2,"Primary office collapsed before follow-up")
		var inboard := inner if bank==side else 2.
		var outboard := outer if bank==side else 9.2
		var sites := [-outboard,-inboard,inboard,outboard]
		if compare and bank!=side: sites.resize(followup)
		if partial: sites = sites.slice(0,partial)
		if staged:
			if bank==side: sites.resize(2)
			else:
				check(tw.fixed and tw.fixed.units.size()>=tw.units.size()/2,"Lost building before supplemental action")
				sites = [-7.5,-2.5,2.5,7.5]
		for x: float in sites:
			var height := strike_height+stagger*x/outboard if bank==side else 5.24
			# Change one player aim only. No direct calls into the
			# material or motion solvers, and no extra tool uses.
			if notch and bank==side and x==outboard: height = 7.*FilmTower.H+1.3
			var ray: Vector3 = Vector3(x*bank,height,-11.3*bank)+tw.position
			var aim: Vector3 = Vector3.BACK*bank
			if staged and bank!=side:
				ray = tw.position+Vector3(-14.,height,x)
				aim = Vector3.RIGHT
			var hit: Dictionary = game._pick(ray,aim)
			check(hit.get("plot")==tw,"Pick translated facade")
			if hit.get("plot")!=tw:
				_film_window = ""
				game._reset()
				await get_tree().physics_frame
				return
			game.place(hit,2)
			if staged or partial or compare: print("OFFICE_INPUT tick=",game.block_step," aim=",aim," picked=",hit.at)
		if not timed or first_tick==0:
			if timed:
				var trigger: int = game.block_step+roundi(.64*Engine.physics_ticks_per_second)
				while game.block_step<trigger: await get_tree().physics_frame
			else: await wait_for(.64)
			first_tick = game.block_step
		_film_window = "collapse"
		_film_mark("ignite")
		game.action("fire")
		# The trace limits observation only. Keep both banks, all direct
		# site inputs and the normal completion checks even for short traces.
		if "--parallel-sites" in args:
			# Independent direct strikes, same simulation world and clock.
			var other = plots[0] if reverse else plots[1]
			var bank_tick: int = first_tick if bank==side else first_tick+roundi(spacing*Engine.physics_ticks_per_second)
			# The original control shoots a fresh ray on each tick, even
			# after the preceding impact has moved the wall. Keep that
			# test. Also measure the actual four mounted contacts, using
			# exactly the same material-space anchor as the first site.
			var installed: Array[Dictionary] = []
			if paired and "--mounted-sites" in args:
				game.prepare_site_input(other)
				while other._task>=0: await get_tree().physics_frame
				for x: float in [-9.2,-2.,2.,9.2]:
					var mark: Dictionary = other.ray(Vector3(x*bank,5.24,11.3*bank),Vector3.FORWARD*bank)
					if mark.is_empty() or mark.get("pile",false) or not mark.has("part"):
						installed.append({})
						continue
					mark.plot = other
					mark.at += other.position
					installed.append(game.site_anchor(mark,2))
				print("SITE_MOUNTS bank=",bank," step=",game.block_step," count=",4-installed.count({}))
				check(game.block_step==bank_tick and not installed.has({}),"Missing material anchor at bank start")
			var ordinal := 0
			for x: float in [-9.2,-2.,2.,9.2]:
				var due := bank_tick+roundi(ordinal*.18*Engine.physics_ticks_per_second)
				if paired:
					while game.block_step<due: await get_tree().physics_frame
					game.prepare_site_input(other)
					while other._task>=0: await get_tree().physics_frame
					print("SITE_INPUT bank=",bank," index=",ordinal," due=",due," actual=",game.block_step)
					check(game.block_step==due,"Missed simultaneous input step")
				var hit: Dictionary
				if installed:
					hit = installed[ordinal]
					if hit: hit.at = game._site_point(hit)-other.position
				else:
					hit = other.ray(Vector3(x*bank,5.24,11.3*bank),Vector3.FORWARD*bank)
				while other._task>=0: await get_tree().physics_frame
				var accepted: bool = not hit.is_empty() and other.detonate(hit.at,hit.normal,game.RADII[2])
				if installed: check(accepted,"Mounted contact was not accepted")
				print("SITE_DISPATCH bank=",bank," index=",ordinal," actual=",game.block_step," hit=",not hit.is_empty()," accepted=",accepted)
				if not paired: await wait_for(.18)
				ordinal += 1
		if chain:
			await _film_turn(-1.53 if bank==side else -1.32,.17 if bank==side else .28,1.75)
		elif bank==side:
			await _film_turn(-1.48 if reverse else -1.76,.19,1.88,false,paired)
		else:
			await _film_turn(-1.85 if reverse else -1.22,.32,1.92,false,paired)
		while game._playing: await get_tree().process_frame
		if bank==side and not paired: await wait_for(.28 if chain else .68)
	if chain: await _film_turn(-1.93,.37,4.)
	else: await _film_turn(-2.19 if reverse else -.93,.52,2.9,false,paired)
	var start := t
	_quiet_from = game.block_step
	_rest_track = true
	# An extended diagnostic continues sampling past the same failing
	# 32 s timeout. It does not change the shipping gate.
	var limit := 75. if "--sway-tail" in args else 32.
	while t-start<limit:
		await get_tree().process_frame
		if t-start>=8. and game.block_step-_quiet_from>=ceili(3.9*Engine.physics_ticks_per_second): break
	_rest_track = false
	print("REST_WINDOW ticks=",game.block_step-_quiet_from," max_excursion_m=",sqrt(_travel)," peak_speed=",sqrt(_quiet_speed))
	check(t-start<32.,"Block did not settle")
	_film_mark("rest")
	_film_window = "hold"
	if _survey_rest:
		var first: int = game.block_step
		var quiet_end := first+12*Engine.physics_ticks_per_second
		_survey_corners()
		while game.block_step<quiet_end: await get_tree().physics_frame
		print("REST_CORNERS ticks=",game.block_step-first," samples=",_corner_count,
			" supports=",_corner_origin.size()," max_travel_m=",sqrt(_corner_max)," peak_mps=",sqrt(_corner_speed))
		check(not _corner_changed,"Support membership changed during rest")
		check(_corner_count>0 and _corner_origin.size()>0,"No loaded remnant to inspect")
		check(_corner_max<.05*.05 and _corner_speed<.05*.05,"Late corner motion on the loaded remnant")
		_survey_rest = false
	var transferred := 0
	for plot in plots:
		var direct: bool = plot==tw or ("--parallel-sites" in args and plot!=plots[2])
		if not direct: transferred += plot.incoming_removed
		if plot.falling() or plot.impacts_pending():
			print("RESIDUAL plot=",plot.name," moving=",plot.falling()," pending=",plot.impacts_pending(),
				" supported=",plot._supported_moving," seams=",plot._pending_seams.size(),
				" strikes=",plot._strikes.size()," edge=",plot._edge_queue.size()," margin=",plot.reserve)
			for support in plot._standing.values():
				if support.velocity.length_squared()>2. or support.spin.length_squared()>.04:
					print("MOVING level=",support.unit.level," section=",support.section," speed=",support.velocity," spin=",support.spin," offset=",support.offset," budget=",support.budget)
			_report_free_motion(plot,true)
			check(false,"Unsettled plot "+str(plot.name))
		if "--damage-trace" in args and plot._socket_loss:
			for story in 16:
				var damage: PackedFloat32Array = plot._socket_loss.slice(16*story,16*(story+1))
				if damage and Array(damage).max()>.1: print("LOSS ",plot.name," ",story," ",damage)
		print("FREE_PARTS plot=",plot.name," cells=",plot.disassembled_cells," pieces=",plot.disassembled_pieces," mass=",plot.disassembled_mass)
		print("PILE_COST plot=",plot.name," local_contacts=",plot.local_reactions," local_impulse=",plot.local_impulse," pages=",plot.pile.uploads," reused=",plot.pile.reused," ticks=",plot.pile.render_ticks," draw_us=",plot.pile.draw_us)
		print("STREAM plot=",plot.name," incident=",plot.incident_work," punch=",plot.punch_work," blows=",plot.pile.stream_hits," prepared=",plot.pile.staged," activated=",plot.pile.activated," activation_us=",plot.pile.activation_us," pile_us=",plot.pile.step_us," peak=",plot.pile.peak_active," tail=",plot.pile.fallback_count)
		print("BLOCK plot=",plot.name," direct=",direct," received=",plot.incoming_hits,
			" rubble=",plot.incoming_rubble," impulse=",plot.incoming_impulse," cross_removed=",plot.incoming_removed,
			" total_removed=",plot.removed," parallel=",plot.parallel_ticks," wait_us=",plot.worker_wait_us," points=",plot.manifold_count," work=",plot.storey_work," drift=",plot.supported_shift," releases=",plot.releases,
			" crushed=",plot.crushed_units," secondary=",plot.pile.secondary_count," standing=",plot.fixed.units.size() if plot.fixed else 0)
	if chain:
		var passive = plots[0] if reverse else plots[1]
		if compare:
			check(tw.crushed_units>=32 and tw.pile.secondary_count>0,"No major failure after follow-up")
			check(not plots[2].releases,"Distant office lost support")
		elif staged:
			check(tw.crushed_units>0 and tw.pile.secondary_count>0,"Supplemental action has no physical effect")
			check(not plots[2].releases,"Distant undamaged office released")
		elif partial:
			check(tw.removed>0 and tw.fixed and tw.fixed.units.size()>=tw.units.size()/2,"Local action removed most of the building")
			check(passive.fixed and passive.fixed.units.size()>=3*passive.units.size()/4,"Local action destabilized neighbour")
		elif "--expect-local" in args:
			check(passive.incoming_hits>0 and passive.incoming_removed>0 and passive.storey_work>0.,"Expected a load-bearing impact")
			check(passive.fixed and passive.fixed.units.size()>=3*passive.units.size()/4 and passive.crushed_units<8,"Local impact became a global collapse")
		elif "--expect-glance" in args:
			check(passive.incoming_hits>0 and passive.incoming_removed>0,"Missing incidental impact")
			check(passive.releases==0 and passive.crushed_units==0 and passive.storey_work==0.,"A glancing chip destabilized the neighbour")
		else:
			check(passive.incoming_hits>0 and passive.crushed_units>=32 and passive.storey_work>0. and passive.pile.secondary_count>0,"No major collision-driven failure")
	if "--parallel-sites" in args:
		check(plots[0].releases>0 and plots[1].releases>0,"Both strikes initiate independent failures")
	elif not partial and not staged and not compare:
		check(tw.releases>0 and transferred>0,"Passive neighbour loses material after impact")
	if probe: probe.finish()
	_film_mark("end")
