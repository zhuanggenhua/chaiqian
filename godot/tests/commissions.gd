extends "res://tests/playthrough.gd"
## Run the main scene with -- --commissions-test --no-mcp [--frames=DIR].
## --mechanics runs one close look at a local hit, a restart and a full handover.
## --show-load adds the local hit and restart to the eight-job film.
## --menu-tour checks locked jobs, the store and free challenges only.
## --short-tour stops after purchasing the sorting yard for the fourth job.
## --resume-log=PATH replays consecutive invoices from earlier captures
## up to the first planning site. Only the in-memory test company is writable.

var _sheet
var _firm
var _short := "--short-tour" in OS.get_cmdline_user_args()

func take(label: String) -> void:
	await super(label)
	if label=="play-street-loss":
		await wait_for(1.6)

func _run() -> void:
	gun = game.cannon
	_sheet = game.desk.stages
	_firm = game.firm
	var first := 0
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--resume-log="):
			if not _restore_capture(arg.trim_prefix("--resume-log=")):
				check(false,"Invalid earlier capture, cannot resume")
				finish()
				return
			first = _firm.pending()
			_sheet.select(first)
	if DisplayServer.get_name()=="headless":
		get_tree().root.size = Vector2i(1600,900)
		output = ""
	await wait_for(2.2)
	check(_firm.path.is_empty() and _sheet._path.is_empty(),"Commissions must use in-memory saves")
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--load-case="):
			await _probe(arg.trim_prefix("--load-case="))
			finish()
			return
	if "--mechanics" in OS.get_cmdline_user_args():
		var balance: int = _firm.cash
		await take("play-brief-01")
		await _compare_strikes()
		await _row_opening()
		if not failed: await _invoice(0,balance-_firm.claims_paid)
		if not failed: await take("play-brief-02")
		await wait_for(1.7)
		print("MECHANICS passed=",not failed)
		finish()
		return
	if "--views" in OS.get_cmdline_user_args():
		if not failed: await _views()
		print("COMMISSION_VIEWS passed=",not failed)
		finish()
		return
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--check-site="):
			var index := int(arg.get_slice("=",1))-1
			for n in index: _firm.invoice(n,6000 if n<6 else 900)
			if index>0:
				_firm.buy(1)
				_firm.build(0)
			if index>1: _firm.buy(2)
			if index>2: _firm.build(1)
			_sheet.select(index)
			await wait_for(.55)
			await _tap(_sheet.launch,.7)
			if index in [3,5]:
				check(game.renewal.mode=="dispute" and not job.active,"No dispatch during a protest")
				var before: int = _firm.cash
				click(Vector2(800,412))
				await wait_for(.2)
				check(not job.active and _firm.cash==before,"No tools during coordination")
				await _tap(game.renewal.back,.48)
				check(_sheet.is_visible_in_tree() and _sheet.selected==index and _firm.cash==before,"Postpone without accepting")
				await _tap(_sheet.launch,.7)
			await _negotiate(index)
			if index!=1: await _clear_street()
			match index:
				0: await _row_opening()
				1: await _shopfront()
				2: await _cannon_demo()
				3,4,5: await _village_order(index)
			print("MEASURE stage=",index+1," ratio=",job.clearance," cash=",job.cash," result=",job.state," uses=",job.uses," fine=",job.fine)
			if "--low-only" in OS.get_cmdline_user_args():
				check(index in [0,2] and job.uses>0,"Low strikes reach the structure")
			else: check(job.state=="won","Measured site not accepted")
			finish()
			return
	if first==0:
		check(_firm.cash==_firm.START and _firm.invoices.count(0)==8,"Expected an empty company ledger")
		check(_firm.available(0) and not _firm.available(1),"The first job opens the campaign")
	if "--menu-tour" in OS.get_cmdline_user_args():
		if not failed: await _menu_tour()
		print("COMMISSION_MENU passed=",not failed)
		finish()
		return
	for stage in range(first,4 if _short else 8):
		if failed: break
		await _brief(stage)
		if failed or (_short and stage==3): break
		var balance: int = _firm.cash
		var claims: int = _firm.claims_paid
		if stage==0:
			await _tap(_sheet.launch,.7)
			await take("play-sidewalk")
			await _clear_street()
			if "--show-load" in OS.get_cmdline_user_args(): await _compare_strikes()
			await _row_opening()
		else:
			await _tap(_sheet.launch,.7)
			await _negotiate(stage)
			check(job.active and job.career and job.stage==stage and job.state=="active","Start the selected commission")
			check(job.time==_sheet.terms(stage).seconds+15 and not job.started,"Dispatch room grants exactly 15 extra seconds")
			check(_firm.cash==balance and job.uses==0 and job.fine==0,"Opening the site must not charge a fee")
			if failed: break
			if stage!=1: await _clear_street()
			match stage:
				1: await _shopfront()
				2: await _cannon_demo()
				3,4,5: await _village_order(stage)
				6,7: await _planned_order(stage)
		if not failed: await _invoice(stage,balance-(_firm.claims_paid-claims))
	if not failed:
		check(_firm.invoices.count(0)==(5 if _short else 0),"One paid invoice per completed commission")
		check(_firm.levels==[0,1,1] and _firm.facilities==[true,true],"Keep purchases across job changes")
		check(_sheet.best.count(0)==8 and _firm.count_done()==0,"Separate challenge and special contract records")
		await take("play-company-ready" if _short else "play-company-complete")
		await wait_for(1.8)
		if not failed and not _short: await _upgrade_cannon()
	print("COMMISSIONS passed=",not failed," short=",_short," invoices=",_firm.invoices," company=",_firm.cash)
	finish()

func _compare_strikes() -> void:
	await _probe("upper")
	key(KEY_R)
	await wait_for(.95)
	check(job.uses==0 and not job.started,"Restart clears damage without a payout")
	await _clear_street()

func _structure_state(label: String) -> Dictionary:
	var tw = game.tower
	var high := 0
	var lowered := 0
	var far_damage := 0.
	var high_damage := 0.
	var span := 0
	var roof := 0.
	for g in tw.clusters:
		if g!=tw.fixed: span = maxi(span,g.hi-g.lo+1)
		for u in g.units:
			if u.retired: continue
			for id in u.ids:
				var part = tw.floors[id]
				if not part or not part.alive: continue
				var y: float = (u.motion*part.pos).y
				roof = maxf(roof,y)
				if part.pos.y>26.:
					high += 1
					if part.pos.y-y>1.: lowered += 1
	for slab in tw.floors:
		if not slab: continue
		var loss: float = 1.-slab.fraction if slab.alive else 1.
		if slab.pos.z>0.: far_damage += loss
		if slab.pos.y>26.: high_damage += loss
	print("COHESION ",label," rear=%.2f high_loss=%.2f roof=%.1f"%[far_damage,high_damage,roof]," live_top=",high," falling_top=",lowered," span=",span," breaks=",tw.crushed_units," chips=",tw.secondary_cuts," releases=",tw.releases," cash=",job.cash," state=",job.state)
	return {"high":high,"loss":high_damage,"rear":far_damage,"roof":roof,"lowered":lowered}

func _probe(which: String) -> void:
	if not job.active:
		await _tap(_sheet.launch,.7)
		await _clear_street()
	var before := _structure_state("start")
	var carried := false
	var path := [Vector2(-8,40)] if which=="upper" else [Vector2(-8,3.8),Vector2(6,3.8),Vector2(0,4.),Vector2(9,6.)]
	if which=="middle": path = [Vector2(-8,21),Vector2(5,21),Vector2(0,21)]
	for slot in path.size():
		var pt: Vector2 = path[slot]
		if carried or job.state!="active" or job.settling: break
		var pos := surface_near(job,target(pt.x,pt.y))
		if not pos.is_finite(): break
		var hit: Dictionary = job.pick(pos)
		if not hit.has("part"): break
		print("CONTACT slot=",slot," at=",hit.at)
		click(pos)
		if not job.charges.marked: break
		if not slot:
			await wait_for(.35)
			if which=="upper": await take("play-load-target")
		hud_click("ignite")
		await await_tool()
		_structure_state("strike%d"%slot)
		for n in 4:
			await wait_for(.32)
			var sample := _structure_state("after%d.%d"%[slot,n])
			if which=="upper" and n==2:
				check(sample.rear<.01 and sample.loss>0. and sample.loss<before.high*.05 and sample.high>=before.high*.96,"Local contact must not slice the back of the building")
				await take("play-load-upper")
			if which=="foot" and not carried and sample.lowered>=.75*before.high and sample.loss<.05*before.high:
				carried = true
				await take("play-load-fall")
			if which=="foot" and not slot and n==3:
				check(sample.loss<.01 and job.cash<job.JOBS[0].goal,"The first strike does not damage distant floors or cash out")
				await take("play-load-foot")
	for n in (8 if which=="upper" else 12):
		await wait_for(.35)
		var sample := _structure_state("tail%d"%n)
		if which=="foot":
			if not carried and sample.lowered>=.75*before.high and sample.loss<.05*before.high:
				carried = true
				await take("play-load-fall")
			if n==11: await take("play-load-rest")
	if which=="foot": check(carried,"Most of the upper structure drops before it fragments")
	check(job.uses>0,"Probe must make contact")

func _negotiate(stage: int) -> void:
	if game.renewal.mode!="dispute": return
	check(stage in [3,5] and not job.active and game.renewal.proceed.is_visible_in_tree(),"Residents block dispatch")
	var balance: int = _firm.cash
	await take("play-residents-%02d"%(stage+1))
	await wait_for(1.9)
	await _tap(game.renewal.proceed,3.3)
	check(job.active and _firm.cash==balance and not job.started,"Residents left before dispatch")

func _wait_receipt() -> void:
	for n in 45:
		if job.state!="active" or failed: break
		await wait_for(.3)
		if n%5==0: print("LOAD_WAIT ",n," survey=",job.clearance," landed=",job.balance_landed_m2," cash=",job.cash," pending=",job.settling)

func _row_opening() -> void:
	await _probe("foot")
	await _wait_receipt()
	print("ROW_END ratio=",job.clearance," cash=",job.cash," state=",job.state)

func _yard_check() -> void:
	var visit = game.renewal
	check(visit.mode=="base" and visit.yard.root.is_visible_in_tree(),"Visit the actual yard")
	for i in 5:
		var group: Node3D = visit.yard.groups[visit.PHASES[i]]
		check(group.is_visible_in_tree()==visit._owns(i),"Yard displays owned equipment only "+str(i))

func _views() -> void:
	# Static art review only. The normal tour has to earn each invoice on site.
	var visit = game.renewal
	await _tap(_sheet.base_btn,.7)
	_yard_check()
	await take("play-base-empty")
	await _tap(visit.back,.35)
	for i in 8:
		if failed: return
		_firm.invoice(i,6000 if i<6 else 950)
		_sheet.select(i)
		# The archived post-construction artwork has no player-facing route.
		visit.review(i)
		await wait_for(.7)
		check(visit.mode=="review" and visit.scene_id==i,"Open a paid plot")
		await take("play-new-%02d"%(i+1))
		await _tap(visit.back,.35)
	await _tap(_sheet.shop_btn,.35)
	for i in 5:
		if failed: return
		await _tap(_sheet.goods[i],.45)
		await take("play-quote-"+str(i))
		await _tap(_sheet.buy_btn,1.5)
		await take("play-owned-"+str(i))
	await _tap(_sheet.base_btn,1.45)
	_yard_check()
	await take("play-yard-all")
	await _tap(visit.back,.3)
	check(_sheet.shopping,"Return from base to the chosen item")

func _restore_capture(file: String) -> bool:
	if not _firm.path.is_empty() or not FileAccess.file_exists(file) or _short: return false
	var start: int = _firm.pending()
	var count := start
	if start not in [0,5]: return false
	for line in FileAccess.get_file_as_string(file).split("\n"):
		var event := line.split(" ",false)
		if not event or event[0] not in ["COMMISSION","PURCHASE","PEDESTRIAN"]: continue
		var data := {}
		for token in event:
			if "=" in token: data[token.get_slice("=",0)] = int(token.get_slice("=",1))
		if event[0]=="PEDESTRIAN":
			if data.get("stage")!=count+1 or data.get("paid")!=_firm.compensate(game.renewal.pedestrians.COST): return false
		elif event[0]=="PURCHASE":
			var id := int(data.get("item",-1))
			if id<0 or id>4: return false
			var old: int = _firm.cash
			var ok: bool = _firm.buy(id) if id<3 else _firm.build(id-3)
			if not ok or data.get("paid")!=old-_firm.cash: return false
		else:
			if data.get("stage")!=count+1 or not data.has("gross"): return false
			var invoice: Dictionary = _firm.invoice(count,data.gross)
			if invoice.credit<=0 or invoice.credit!=data.get("credit") or invoice.extra!=data.get("extra"): return false
			count += 1
		if _firm.cash!=data.get("balance"): return false
		if count==6: break
	if count<=start or count<5 or _firm.levels!=[0,1,1] or _firm.facilities!=[true,true]: return false
	print("COMMISSION_RESUME invoices=",_firm.invoices," company=",_firm.cash)
	return true

func _tap(control: Button, seconds: float) -> void:
	if failed: return
	check(control.is_visible_in_tree() and not control.disabled,"Unavailable action "+control.accessibility_name)
	if failed: return
	var p := control.get_global_rect().get_center()
	motion(p)
	await wait_for(.18)
	click(p)
	await wait_for(seconds)

func _menu_tour() -> void:
	check(_sheet.campaign and _sheet.selected==0 and _sheet.launch.is_visible_in_tree(),"Default entry offers 01")
	await take("play-ui-01")
	await _tap(_sheet.rows[1],.55)
	check(_sheet.selected==1 and _sheet.launch.disabled,"Preview 02 before it unlocks")
	if failed: return
	await take("play-ui-lock")
	click(_sheet.launch.get_global_rect().get_center())
	key(KEY_ENTER)
	await wait_for(.3)
	check(not job.active and _sheet.is_visible_in_tree(),"Locked jobs must reject both mouse and keyboard")
	if failed: return
	await _tap(_sheet.rows[0],.45)
	await _tap(_sheet.shop_btn,.45)
	await _tap(_sheet.goods[3],.65)
	if failed: return
	await take("play-ui-catalog")
	await _tap(_sheet.shop_btn,.45)
	await _tap(_sheet.arcade_btn,.5)
	check(not _sheet.campaign and _sheet.is_visible_in_tree(),"Switch to free challenges")
	if failed: return
	await take("play-ui-arcade")
	await _tap(_sheet.arcade_btn,.45)
	check(_sheet.campaign and _sheet.selected==0 and _firm.cash==_firm.START,"Return to the original unpaid brief")
	if "--first-job" in OS.get_cmdline_user_args() and not failed:
		await _first_job()

func _clear_for_tutorial() -> void:
	await _clear_street()
	for i in 75:
		if not game.renewal.pedestrians.clearing: break
		check(game.contract_hud._hint.is_empty(),"No firing or cutting prompt during evacuation")
		await wait_for(.1)
	await wait_for(1.2)
	check(not game.renewal.pedestrians.clearing,"Pedestrians have left")

func _first_job() -> void:
	# Exercise the rental route through the actual board and input controls.
	var hud = game.contract_hud
	await _tap(_sheet.launch,.7)
	check(job.active and job.stage==0 and job.career and _firm.cash==_firm.START,"Start without buying equipment or paying upfront")
	check("疏导" in hud._hint,"First action points to the street control")
	await take("play-ui-start")
	await _clear_for_tutorial()
	check("装炸弹" in hud._hint,"Placement prompt after clearing street")
	var point := surface_near(job,target(-8.,40.))
	check(point.is_finite(),"A visible surface is available")
	if failed: return
	motion(point)
	await wait_for(.2)
	click(point)
	await wait_for(.4)
	check(job.charges.marked.size()==1 and "起爆" in hud._hint and not hud._buttons.ignite.disabled,"Show how to fire the installed charge")
	await take("play-ui-armed")
	hud_click("undo")
	await wait_for(.3)
	check(job.charges.marked.is_empty() and not job.started and _firm.cash==_firm.START,"Uninstall costs nothing")
	hud_click("desk")
	await wait_for(.5)
	check(_sheet.selected==0 and _firm.invoices[0]==0,"Leaving the site keeps 01 available")
	# Fixture only for previewing the second job. The full tour earns it.
	_firm.invoice(0,_firm.JOBS[0].goal)
	await _tap(_sheet.rows[1],.5)
	await take("play-ui-shops")
	await _tap(_sheet.launch,.65)
	await _clear_for_tutorial()
	check(job.stage==1 and job.tool==1 and job.target_clearance==67 and "楼上" in hud._hint,"Cut upper floors and protect storefronts")
	await take("play-ui-cut")
	hud_click("blast")
	await ignite_at(target(-3.,3.))
	await wait_for(.36)
	check(job.fine==_firm.SHOP_FINE and job.cash==job.paid-job.fine,"One hit in the marked shop deducts exactly once")
	await take("play-ui-fine")
	hud_click("desk")
	await wait_for(.7)

func _upgrade_cannon() -> void:
	var paid: Array = _firm.invoices.duplicate()
	var before: int = _firm.cash
	var price: int = _firm.price(2)
	await _tap(_sheet.rows[2],1.)
	await _tap(_sheet.shop_btn,.5)
	await _tap(_sheet.goods[2],1.45)
	if failed: return
	await take("play-upgrade-quote")
	await _tap(_sheet.buy_btn,1.45)
	check(_firm.levels[2]==2 and before-_firm.cash==price,"Upgrade the owned cannon once")
	if failed: return
	await take("play-upgrade-owned")
	await _tap(_sheet.shop_btn,.65)
	await _tap(_sheet.launch,.7)
	check(job.career and job.stage==2 and job.active and is_equal_approx(gun.charge_seconds,.78),"Load the upgraded charge time on site")
	check(job.previous==paid[2] and _firm.invoices==paid and _firm.cash==before-price,"Reopening a paid job keeps both the invoice and the upgrade")
	print("COMMISSION_UPGRADE level=",_firm.levels[2]," price=",price," charge_seconds=",gun.charge_seconds)
	if failed: return
	hud_click("desk")
	await wait_for(.65)
	check(_sheet.is_visible_in_tree() and _sheet.selected==2 and _firm.cash==before-price,"Exit without adding a replay credit")
	if failed: return
	check(not game.renewal.visiting() and _sheet.launch.is_visible_in_tree(),"Paid jobs return to the demolition selector")
	await _tap(_sheet.base_btn,2.)
	_yard_check()
	await take("play-yard-final")
	await wait_for(2.)

func _brief(stage: int) -> void:
	check(_sheet.is_visible_in_tree() and _sheet.campaign and _sheet.selected==stage,"Show commission %02d"%(stage+1))
	check(_firm.available(stage) and _firm.pending()==stage,"Unlock only after acceptance")
	if failed: return
	if stage==0:
		check(_firm.rent(0)==240 and _firm.levels[0]==0,"First site rents the tool")
	await take("play-brief-%02d"%(stage+1))
	if stage==0:
		await _tap(_sheet.base_btn,2.)
		_yard_check()
		await take("play-base-empty")
		await _tap(game.renewal.back,.7)
		return
	await wait_for(1.7)
	if stage>3: return
	await _tap(_sheet.shop_btn,.5)
	var shopping: Array = [[1,3],[2],[4]][stage-1]
	for id: int in shopping:
		await _tap(_sheet.goods[id],1.45)
		if failed: return
		var before: int = _firm.cash
		var price: int = _firm.price(id) if id<3 else _firm.FACILITY_COST[id-3]
		await take("play-quote-"+str(id))
		await _tap(_sheet.buy_btn,2.15)
		check(before-_firm.cash==price,"Debit the listed price exactly once")
		if id<3:
			check(_firm.levels[id]==1 and _firm.rent(stage)==0,"Purchased equipment replaces the rental")
		else:
			check(_firm.facilities[id-3],"Facility was not built")
		if failed: return
		print("PURCHASE item=",id," paid=",price," balance=",_firm.cash)
		await take("play-owned-"+str(id))
	if stage in [1,3]:
		await _tap(_sheet.base_btn,2.)
		_yard_check()
		await take("play-yard-%02d"%(stage+1))
		await _tap(game.renewal.back,.7)
	await _tap(_sheet.back_btn,1.45)
	check(_sheet.selected==stage and _sheet.launch.is_visible_in_tree(),"Return directly to the selected job")

func _check_street_start() -> void:
	check(job.stage==1 and job.career and job.state=="active" and not job.started,"Fresh shopfront contract")
	check(job.tool==1 and job.stock==[3,3] and job.time==105. and job.uses==0,"Retry restores stock and dispatch time")
	check(job.fine==0 and job.cash==0 and job.charges.marked.is_empty(),"No old charges or penalties")

func _clear_street() -> void:
	var life = game.renewal.pedestrians
	if life.alert.is_visible_in_tree():
		await _tap(life.alert,1.35)
		check(life.evacuating,"Clear the public footpath")

func _shopfront() -> void:
	_check_street_start()
	if not failed and not _short:
		var before: int = _firm.cash
		var old_claims: int = _firm.claims_paid
		await _lose_street(_sheet)
		var loss: int = _firm.claims_paid-old_claims
		check(loss>=350 and _firm.cash==before-loss and _firm.invoices[1]==0 and not _firm.available(2),"Retry preserves injury compensation without paying the failed invoice")
	if not failed: await _clear_street()
	for y: float in [34.,24.,14.]:
		if failed or job.state!="active" or job.settling: break
		await _drag_cut(-8.,8.,y)
		print("ROW_SAW y=",y," ratio=",job.clearance," cash=",job.cash)
	if failed: return
	# A hanging floor may be one frame short of the survey plane when
	# the last cut completes. Do not place a charge on its former location.
	for followup in 3:
		for step in 50:
			if job.state!="active" or job.settling or job._enough_removed(): break
			if step>6 and not game.tower.falling() and not game.tower.impacts_pending(): break
			await wait_for(.1)
		if job.state!="active" or job.settling or job._enough_removed(): break
		if job.tool!=0: hud_click("blast")
		var fixed = game.tower.fixed
		if not fixed: break
		var chosen := Vector2.INF
		var best_height := 0.
		for u in fixed.units:
			if u.retired or u.level==0 or not u.live: continue
			var pos: Vector2 = game.cam.unproject_position(u.motion*u.center)
			var hit: Dictionary = job.pick(pos)
			if not hit.has("part") or hit.at.y<best_height or not job.charges.can_mount(hit): continue
			if job._protected(hit.at,job.blast): continue
			chosen = pos
			best_height = hit.at.y
		if not chosen.is_finite(): break
		await ignite_at(chosen)
	await _await_bill()
	check(job.fine==0 and job.cash>=job.JOBS[1].goal,"Preserve the shops and earn the minimum")

func _cannon_demo() -> void:
	check(job.tool==2 and job.stock==[4,0,-1] and not gun.deployed,"Deploy the purchased cannon on site")
	click(game.cam.unproject_position(gun.home))
	await wait_for(.6)
	check(gun.deployed and not job.started and gun.shots==0,"Positioning is free")
	if failed: return
	if gun.close_view: key(KEY_V)
	await wait_for(.65)
	if "--with-extra-charge" in OS.get_cmdline_user_args():
		hud_click("blast")
		await ignite_at(target(-6.,31.))
		await wait_for(.42)
		hud_click("cannon")
		await wait_for(.45)
		check(job.expenses==110 and can_shoot(),"One additional charge before firing")
		if failed: return
	var route := [Vector2(-6,25),Vector2(6,10),Vector2(-2,6.2),Vector2(-9.2,6.2),Vector2(9.3,6.2),Vector2(3,4),Vector2(6,7),Vector2(-6,6)]
	for n in 24:
		if failed or not can_shoot(): break
		var pt: Vector2 = route[n%route.size()]
		if "--low-only" in OS.get_cmdline_user_args(): pt.y = 5.
		await shoot(pt.x,pt.y,"play-cannon")
		await wait_for(1.2 if not game.tower.falling() else 2.)
		if not n: await take("play-cannon")
		print("ROW_BALL shot=",gun.shots," ratio=",job.clearance," cash=",job.cash," release=",game.tower.releases)
	if "--low-only" in OS.get_cmdline_user_args(): return
	await _wait_receipt()
	if "--with-extra-charge" in OS.get_cmdline_user_args():
		check(job.expenses==110 and job.paid-job.fine-job.cash==110,"An extra charge remains on the invoice")
	check(gun.shots>0 and game.tower.projectile_volume>0,"Hitting the building earns material credit")

func _village_order(stage: int) -> void:
	var resumed := Array(OS.get_cmdline_user_args()).any(func(a: String): return a.begins_with("--resume-log="))
	await run_route(["guard","bank","offset" if resumed else "clean"][stage-3])
	if failed: return
	for route: String in (["clean","bank","guard","east"] if resumed else ["offset","bank","guard","east"]):
		if stage!=5 or job.state!="lost" or failed: break
		check(job.credited==0 and _firm.invoices[5]==0 and not _firm.available(6),"Rejected work must not unlock 07")
		print("COMMISSION_REWORK fine=",job.fine," reason=",job.info," next=",route," frame=",Engine.get_process_frames())
		await wait_for(1.25)
		hud_click("retry")
		await wait_for(.7)
		check(job.stage==5 and job.stock==[4,0,5] and job.time==60. and job.fine==0,"Retry clears claims")
		if not failed: await run_route(route)
	check(job._challenge().is_empty(),"Meet the street challenge before claiming payment")

func _planned_order(stage: int) -> void:
	var plan = game.tower.plan
	check(plan!=null and plan.editing and plan.cost==0 and not plan.marked,"Start with an empty plan")
	if failed: return
	var points := [Vector3(-1.12,1.83,5.58),Vector3(1.72,1.65,5.58)]
	if stage==7:
		points = [Vector3(-2.95,11.08,2.77),Vector3(3.24,11.08,-3.46),Vector3(2.85,11.08,2.95),Vector3(-2.81,11.08,-2.9)]
	for pos: Vector3 in points:
		var p := surface_near(job,game.cam.unproject_position(pos))
		check(p.is_finite(),"No visible mounting surface")
		if failed: return
		click(p)
		await wait_for(.33)
	var saved: Array = plan.marked.duplicate()
	check(saved.size()==points.size() and plan.cost==points.size()*plan.CHARGE and not job.started,"Show projected cost before starting")
	if failed: return
	await take("play-drawing-%02d"%(stage+1))
	await wait_for(.7)
	hud_click("trial")
	await wait_for(.55)
	if stage==6:
		await _site_shot(Vector3(-3.59,1.55,5.6))
		await wait_for(.48)
		check(gun.bounces>0 and plan.marked==saved,"Rebound leaves the drawing intact")
		hud_click("trial")
		await wait_for(.57)
		plan = game.tower.plan
		check(plan.editing and plan.marked==saved and gun.shots==0 and job.career,"Drawing persists on revision without paying a new bill")
		hud_click("trial")
		await wait_for(.44)
	else:
		await _site_shot(Vector3(.23,11.08,2.4))
		for step in 55:
			await wait_for(.1)
			if plan.roof_hit: break
		await wait_for(.33)
		check(plan.roof_hit and not job.settling,"Enter the courtyard from above before ignition")
	if failed: return
	for attempt in 4:
		hud_click("ignite")
		await wait_for(.36)
		await await_tool()
		for step in 55:
			if job.state!="active" or job.settling: break
			await wait_for(.31)
		await wait_for_claims()
		await wait_for(.5)
		print("COMMISSION_PLAN stage=",stage+1," progress=",plan.progress()," cost=",plan.cost," fine=",job.fine," state=",job.state)
		if failed or job.state!="lost" or attempt==3: break
		check(job.credited==0 and _firm.invoices[stage]==0,"Over-budget drawings cannot earn a payment")
		if stage==6: check(not _firm.available(7),"Do not unlock the courtyard after an overrun")
		await wait_for(1.45)
		hud_click("retry")
		await wait_for(.7)
		plan = game.tower.plan
		check(plan.editing and plan.marked==saved and job.fine==0 and gun.shots==0 and job.career,"Rework must keep the drawing but discard the failed bill")
		if failed: return
		# Change the placement order through the edit controls before resubmitting.
		var pick := surface_near(job,game.cam.unproject_position(points[attempt%2]))
		check(pick.is_finite(),"Cannot pick saved mount for revision")
		if failed: return
		click(pick)
		await wait_for(.35)
		check(plan.marked.size()==saved.size()-1,"Select the saved case before reattaching")
		if failed: return
		click(pick)
		await wait_for(.55)
		check(plan.marked.size()==saved.size() and plan.cost==saved.size()*plan.CHARGE,"Revised drawing billed per mount")
		if failed: return
		saved = plan.marked.duplicate()
		hud_click("trial")
		await wait_for(.6)
		if stage==7:
			await _site_shot(Vector3(.23,11.08,2.4))
			for step in 55:
				if plan.roof_hit: break
				await wait_for(.1)
			check(plan.roof_hit,"Revised courtyard plan needs a new shot from above")
			if failed: return
	check(plan.progress()>=plan.goal and plan.cost<=plan.budget,"Deliver the required sections within budget")
	check(plan.cost==saved.size()*plan.CHARGE+gun.shots*plan.SHOT+job.fine,"Only the final drawing is billed")

func _invoice(stage: int, balance: int) -> void:
	check(job.active and job.career and job.stage==stage and job.state=="won","Commission failed %02d"%(stage+1))
	if failed: return
	var gross: int = job.cash+ceili(job.time)*10
	if stage>=6:
		var plan = game.tower.plan
		gross = 4000+plan.budget-plan.cost
	var extra := floori(gross*.1) if stage>=3 else 0
	var rent := 240 if stage==0 else 0
	var net := gross+extra-rent
	check(job.invoice.gross==gross and job.invoice.extra==extra and job.invoice.rent==rent,"Verify the receipt breakdown")
	check(job.credited==net and _firm.invoices[stage]==net and _firm.cash==balance+net,"Verify company credit and balance")
	print("COMMISSION stage=",stage+1," gross=",gross," extra=",extra," credit=",job.credited," balance=",_firm.cash)
	if failed: return
	await take("play-receipt-%02d"%(stage+1))
	await wait_for(1.85)
	hud_click("next")
	await wait_for(.84)
	check(not game.renewal.visiting() and _sheet.is_visible_in_tree() and _sheet.campaign and _sheet.selected==mini(stage+1,7),"Receipt leads directly to the next brief or final overview")
	check(_firm.cash==balance+net,"Leaving a receipt must not pay twice")
