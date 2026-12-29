extends "res://tests/cannon.gd"
## Exercise the regular company menu, tools, inspections and accounting.
## All test companies run in memory, without touching the player's profile.
var showcase := "--showcase" in OS.get_cmdline_user_args()

var fall_times: Array[float] = []
var peak_active := 0
var peak_physics := 0.
var peak_contacts := 0
var pile_ms := 0.
var split_ms := 0.
var apply_ms := 0.
var peak_setup := 0.
var _measure := false
var _frames_by_stage := {}
var _gpu_by_stage := {}
var _render_frames := {}

func _ready() -> void:
	super()
	_measure = DisplayServer.get_name()!="headless" and not output and not "--timing-only" in OS.get_cmdline_user_args()
	if _measure: RenderingServer.viewport_set_measure_render_time(get_viewport().get_viewport_rid(),true)

func _print_window(label: String,values: Array) -> void:
	if values.is_empty(): return
	values.sort()
	var missed := 0
	for ms in values:
		if ms>16.667: missed += 1
	print(label," frames=",values.size()," median=",values[values.size()/2]," p95=",values[ceili(values.size()*.95)-1]," p99=",values[ceili(values.size()*.99)-1]," worst=",values[-1]," over16=",missed)

func _process(dt: float) -> void:
	super(dt)
	if job.active and game.tower.releases and job.state=="active" and not samples.is_empty():
		fall_times.append(samples[-1])
		if _measure:
			var index: int = job.stage+1
			if not _frames_by_stage.has(index):
				_frames_by_stage[index] = []
				_gpu_by_stage[index] = []
				_render_frames[index] = []
			_frames_by_stage[index].append(samples[-1])
			var viewport := get_viewport().get_viewport_rid()
			var gpu := RenderingServer.viewport_get_measured_render_time_gpu(viewport)
			if gpu>0.: _gpu_by_stage[index].append(gpu)
			_render_frames[index].append(RenderingServer.viewport_get_measured_render_time_cpu(viewport))
		pile_ms = maxf(pile_ms,game.tower.pile.max_ms)
		split_ms = maxf(split_ms,game.tower.max_split_ms)
		apply_ms = maxf(apply_ms,game.tower.max_apply_ms)
		peak_active = maxi(peak_active,game.tower.pile.pool.size())
		peak_physics = maxf(peak_physics,Performance.get_monitor(Performance.TIME_PHYSICS_PROCESS)*1000.)
		if not _timing_only:
			peak_contacts = maxi(peak_contacts,PhysicsServer3D.get_process_info(PhysicsServer3D.INFO_COLLISION_PAIRS))
			peak_setup = maxf(peak_setup,RenderingServer.get_frame_setup_time_cpu())
	if not _timing_only and not samples.is_empty() and samples[-1]>20.:
		print("FRAME %.3f t=%.2f office=%s job=%d state=%s"%[samples[-1],t,game.desk.visible,job.job,job.state])

func finish() -> void:
	for index in _frames_by_stage:
		_print_window("STAGE %02d WALL"%index,_frames_by_stage[index])
		_print_window("STAGE %02d GPU"%index,_gpu_by_stage[index])
		_print_window("STAGE %02d RENDER_CPU"%index,_render_frames[index])
	if not fall_times.is_empty():
		fall_times.sort()
		print("FALL frames=",fall_times.size()," median=",fall_times[fall_times.size()/2]," p95=",fall_times[ceili(fall_times.size()*.95)-1]," p99=",fall_times[ceili(fall_times.size()*.99)-1]," worst=",fall_times[-1]," physics=",peak_physics," pairs=",peak_contacts," active=",peak_active," setup_cpu=",peak_setup," pile=",pile_ms," split=",split_ms," apply=",apply_ms," draws=",peak_draws)
	super()

func office_click(id: String) -> void:
	var b: Button = game.desk.buttons[id]
	check(b.is_visible_in_tree() and not b.disabled,"Unavailable menu action "+id)
	if not b.is_visible_in_tree(): return
	click(b.get_global_rect().get_center())
	await wait_for(1.45 if showcase else .58)

func _run() -> void:
	gun = game.cannon
	await wait_for(.4)
	click(game.desk.stages.company.get_global_rect().get_center())
	await wait_for(.35)
	var firm = game.firm
	await wait_for(2.8 if showcase else 1.35)
	check(game.desk.visible and not job.active and firm.path.is_empty(),"Expected a fresh test office")
	await take("01-office")
	await office_click("sign")
	check(firm.signed_job==0 and game.desk.shop and not firm.ready(0),"Accepted, awaiting equipment")
	await take("02-supply")
	await office_click("buy")
	await take("03-owned")
	check(firm.cash==1000 and firm.ready(0),"Purchasing the starter kit")
	await office_click("start")
	check(job.active and job.career and job.job==0,"Construction started")
	key(KEY_3)
	key(KEY_PAGEDOWN)
	check(job.job==0 and not gun.visible,"No equipment bypass")
	motion(target(-2.,5.24))
	await wait_for(.4)
	await take("04-ready")
	await first_order()
	await wait_for(.75)
	await take("06-acceptance")
	if showcase: await wait_for(1.55)
	check(job.state=="won" and job.reward==600 and job.credited==job.cash+ceili(job.time)*10+job.reward and firm.cash==1000+job.credited,"First invoice")
	if failed:
		finish()
		return
	var paid: int = firm.cash
	hud_click("upgrade")
	await wait_for(1.6 if showcase else .88)
	await take("07-upgrade")
	await office_click("buy")
	check(firm.levels[0]==2 and firm.cash==paid-950,"Permanent upgrade")
	await take("08-upgraded")
	await office_click("jobs")
	check(game.desk.selected==1,"Next unsigned job")
	await take("09-street")
	await office_click("sign")
	await office_click("buy")
	await take("10-bit")
	await office_click("start")
	check(job.job==1 and job.tool==1 and job.career and is_equal_approx(job.blast,5.9),"New order uses upgrade")
	for y: float in [34.,24.,14.]:
		if job.state!="active" or job.settling: break
		var a := target(-8.,y)
		var b := target(8.,y)
		motion(a)
		button(a,true)
		for k in 8:
			motion(a.lerp(b,(k+1.)/8.),true)
			await wait_for(.055)
		if y==34.:
			await take("11-line")
			await wait_for(.5)
		button(b,false)
		await await_tool()
		await wait_for(.38)
	if job.state=="active" and not job.settling: hud_click("blast")
	for p: Vector2 in [Vector2(3.,44.),Vector2(-8.,44.),Vector2(-3.,19.)]:
		if job.state!="active" or job.settling: break
		await ignite_at(target(p.x,p.y))
		await wait_for(.75)
	await wait_for(1.9)
	await wait_receipt()
	await wait_for(.58)
	await take("12-street-bill")
	if showcase: await wait_for(1.55)
	check(job.state=="won" and job.fine==0 and job.reward==450 and firm.count_done()==2,"Second order protected")
	if failed:
		finish()
		return
	hud_click("return")
	await wait_for(1.6 if showcase else .65)
	await office_click("sign")
	await take("13-cannon")
	await office_click("buy")
	await office_click("start")
	check(job.job==2 and job.career and not gun.deployed,"Commissioned a rig")
	click(game.cam.unproject_position(gun.HOME))
	await wait_for(.4)
	key(KEY_V)
	await wait_for(.55)
	await shoot(4.,-1.3,"bank",.76)
	await wait_for(.95)
	key(KEY_V)
	await shoot(-6.,23.,"pierce")
	await wait_for(.64)
	await finish_office()
	await wait_for(3.6)
	await take("14-impact")
	await wait_for(6.)
	await wait_receipt()
	await wait_for(.85)
	await take("15-invoice")
	print("COMPANY_CANNON shots=",gun.shots," m3=",game.tower.projectile_volume," net=",job.cash," state=",job.state)
	if showcase: await wait_for(1.8)
	check(job.state=="won" and job.reward==800 and firm.count_done()==3 and firm.signed_job==-1,"All three tenders paid")
	if not failed:
		paid = firm.cash
		hud_click("return")
		await wait_for(1.6 if showcase else 1.)
		await take("16-village")
		check(game.desk.selected==3 and not game.desk.buttons.batch.visible,"Last site required")
		await office_click("sign")
		await office_click("start")
		await run_route("middle")
		check(job.state=="won" and firm.count_done()==4 and firm.cash==paid+job.credited,"Village invoice")
		if failed:
			finish()
			return
		paid = firm.cash
		hud_click("return")
		await wait_for(1.)
		await office_click("batch")
		check(firm.batch==2 and firm.cash==paid and firm.levels==[2,1,1] and firm.count_done()==0,"Continue to next tender")
		await take("17-new")
		await wait_for(.8)
	print("CAREER batch=",firm.batch," cash=",firm.cash," levels=",firm.levels," archive=",firm.archive," over16=",slow_frames," over33=",long_frames," failed=",failed)
	finish()

func assist_route(which: String) -> void:
	var cost: int = job.expenses
	var before: int = job.uses
	var balls: int = gun.shots
	var bombs: int = job.stock[0]
	hud_click("blast")
	check(job.tool==0 and gun.deployed,"Switching tools must not move the rig")
	for x: float in [-2.7,2.7]:
		var p: Vector2 = game.cam.unproject_position(Vector3(x,2.2,gun.face))
		if not install_near(p): return
	check(job.charges.marked.size()==2 and job.uses==before and job.expenses==cost,"Install two bombs without immediate billing")
	await take(which+"-installed")
	hud_click("ignite")
	await await_tool()
	check(job.stock[0]==bombs-2 and job.uses==before+2 and job.expenses==cost+220,"One bill per bomb")
	check(balls==gun.shots,"Ignition cannot count as a cannon shot")
	if job.state=="active" and not job.settling:
		hud_click("cannon")
		check(job.tool==2 and gun.deployed,"Return to the existing cannon")

func wait_for_claims() -> void:
	# A fragment can still be airborne after the input sequence has ended.
	# Observe the real ledger, without forcing a result or dropping a claim.
	if job.state!="active" or not job.settling: return
	var start: float = t
	var start_fine: int = job.fine
	for step in 160:
		if not job.settling or job.state!="active": break
		await wait_for(.25)
	print("LATE_CLAIMS stage=",job.stage+1," seconds=",t-start," fine_before=",start_fine," final=",job.fine," state=",job.state)
	check(not job.settling,"Neighbour inspection did not complete")

func _finish_remnant() -> bool:
	# A bank shot can remove just one wing. When the dust clears, aim at
	# a visible surviving unit instead of firing through an empty bay.
	var fixed = game.tower.fixed
	if not fixed or job.stock[0]==0 or job.time<1.: return false
	var candidates: Array[Vector3] = []
	for unit in fixed.units:
		if unit.retired or not unit.live: continue
		candidates.append(unit.motion*unit.center)
	candidates.sort_custom(func(a: Vector3,b: Vector3): return a.y<b.y)
	for at: Vector3 in candidates:
		var p := surface_near(job,game.cam.unproject_position(at))
		if not p.is_finite(): continue
		var hit: Dictionary = job.pick(p)
		if not hit.has("part") or hit.at.y>at.y+3.: continue
		var before: int = job.expenses
		hud_click("blast")
		# Reuse the normal click-and-ignite input pair. Waiting after
		# placement can let a late impact destroy the selected surface.
		await ignite_at(p)
		check(job.expenses==before+job.charges.CHARGE,"Charge for the remnant once")
		print("REMAINING_SITE point=",hit.at," stock=",job.stock," expense=",job.expenses)
		await wait_for(.65)
		if job.tool!=2 and job.state=="active" and not job.settling: hud_click("cannon")
		return true
	return false

func run_route(which: String) -> void:
	var plan := [[-1.64,2.16],[1.66,2.08],[-5.17,2.1],[4.2,1.68],[-4.8,1.64],[4.3,2.2],[-4.4,3.1],[3.42,3.2],[-2.7,3.],[2.,3.]]
	if job.stage>=3:
		match which:
			"bank": plan = [[-1.62,-.75],[1.64,-.75]]
			"guard": plan = plan.slice(0,2)
			"wild": plan = [[-10.,6.],[10.,6.],[-10.,11.],[10.,10.]]+plan.slice(0,2)
			# The low-claims challenge needs an intact neighbour on one
			# side. Reuse the partial-clear route, not the full-clear one.
			"middle","clean": plan = [[0.,2.3],[-3.7,2.3]]
			"east": plan = [[0.,2.3],[3.7,2.3]]
			"offset": plan = [[-1.62,-.75],[1.66,2.08]]
		if job.career and which in ["guard","clean"]:
			plan.push_front([3.1 if which=="guard" else -3.1,12.4])
	else:
		if which=="waste": plan.fill([0.,13.2])
		if which=="side": plan = [[4.6,2.3],[1.7,2.2],[4.5,5.5],[-4.,1.7],[-1.5,2.2],[0.,2.3]]+plan.slice(6)
		if which=="wild": plan = [[-10.,6.],[10.,-.65],[-10.,12.],[10.,14.]]+plan
		if which=="low": plan = [[-1.64,2.4],[1.64,2.4],[-4.9,2.2],[4.9,2.1],[-1.,2.],[4.,2.]]+plan.slice(6)
	await wait_for(.4)
	click(game.cam.unproject_position(gun.home))
	check(gun.deployed,"Placed via pad")
	await wait_for(.5)
	await take(which+"-04-aim")
	for i in plan.size():
		if not can_shoot() or not game.tower.fixed: break
		var shot: Array = plan[i]
		# In career mode avoid firing through an already empty facade.
		# Aim at the visible remnant using the existing camera controls.
		if job.career and game.tower.releases>=2 and i>=3:
			if job.cash>=job.JOBS[job.job].goal and job._enough_removed(): break
			var left = game.tower.fixed.units
			var u = left[(i-3)%left.size()]
			var pt: Vector3 = u.center
			shot = [pt.x,pt.y+.2]
		var p: Vector2 = game.cam.unproject_position(Vector3(shot[0],shot[1],gun.face))
		motion(p)
		await wait_for(.26)
		if not can_shoot(): break
		var before: int = gun.shots
		var stock: int = job.stock[2]
		button(p,true)
		await wait_for(.082 if which=="waste" else 1.06)
		if not can_shoot():
			button(p,false)
			check(gun.shots==before and not gun.charging,"Inspection cancels an unfinished shot")
			break
		if gun.charging: await take(which+"-05-hold"+str(i))
		print("SHOT ",i+1," pixel=",p," power=",gun.power," risk=",gun.risk," point=",gun._target)
		button(p,false)
		check(gun.shots==before+1 and job.stock[2]==stock-int(stock>0),"Village shot and stock must agree")
		await wait_for(.55)
		await take(which+"-06-hit"+str(i))
		await wait_for(.56)
		if i==1: check(game.tower.fixed!=null and game.tower.fixed.hi>0,"Two shots cannot level the village")
		if job.career and job.stage<0 and game.tower.releases>=2 and game.tower.falling():
			for step in 60:
				if not can_shoot() or not game.tower.falling(): break
				await wait_for(.1)
		print("LOSS ",i+1," floor=",game.tower.worst," m3=",game.tower.cut_volume," area=",game.tower.supports," support=",game.tower.reserve," remaining=",job.stock[2]," removed=",game.tower.removed," loss=",job.fine)
	if job.stage>=3 and can_shoot() and which!="wild": await assist_route(which)
	if which=="wild": check(job.fine>0,"Deliberate misses must pay compensation")
	await wait_for(.74)
	await take(which+"-07-lean")
	await wait_for(.95)
	await take(which+"-08-contact")
	await wait_for(1.4)
	await take(which+"-09-land")
	for i in (800 if which=="wild" and job.stage==3 else 125):
		if job.state!="active": break
		# Residual claims can put a two-bank run below the net goal.
		# Spend remaining ammunition via the normal controls if still short.
		if which in ["bank","clean","guard","east","offset"] and i in [16,37,58,79] and can_shoot() and (job.cash<job.JOBS[job.job].goal or (job.career and not job._enough_removed())):
			if gun.balls.is_empty() and not game.tower.falling() and not game.tower.impacts_pending():
				if job.stage in [4,5] and job._challenge().is_empty() and await _finish_remnant(): continue
				await shoot(-2.1 if gun.shots%2==0 else 2.1,4.4+gun.shots,which+"-finish")
		if i%8==0:
			var high := 0.
			var kinetic := 0.
			var flying := 0
			for group in [game.tower.pile.pool,game.tower.debris.pool]:
				var rubble := is_same(group,game.tower.pile.pool)
				for body in group:
					var compact: bool = rubble and body.direct_wall
					if body.wall_asleep if compact else body.sleeping: continue
					var speed: float = (body.wall_velocity if compact else body.linear_velocity).length()
					kinetic = maxf(kinetic,speed)
					if speed>body.FRAGMENT_SPEED+1. or (i>=40 and body.position.y>1.5 and not body.contact):
						print("FLIGHT_RISK pool=","pile" if rubble else "debris"," id=",body.get_instance_id(),
							" at=",body.position," velocity=",body.wall_velocity if compact else body.linear_velocity)
					if body.position.y>1.5:
						high = maxf(high,speed)
						if not body.contact: flying += 1
			print("INSPECT t=%.2f quiet=%.2f active=%d balls=%d max=%.2f high=%.2f airborne=%d fine=%d"%[t,job.quiet,game.tower.pile.pool.size(),gun.balls.size(),kinetic,high,flying,job.fine])
		await wait_for(.125)
	await wait_for_claims()
	await wait_for(.6)
	await take(which+"-10-invoice")
	var tw = game.tower
	check(job.cash==job.paid-job.fine-job.expenses and job.fine==tw.neighbors.total,"Net after tool costs and actual claims")
	var released: int = tw.get_node("搬迁遗留物").released
	if tw.crushed_units>0: check(released>0,"Furnishings released on collapse")
	print("FURNITURE ",released)
	print("VILLAGE ",which," shots=",gun.shots," state=",job.state," gross=",job.paid," fine=",job.fine," net=",job.cash," bank=",tw.rebound_shots.size()," split=",tw.splits," direction=",tw.last_direction," units=",tw.crushed_units," fixed=",tw.fixed.hi if tw.fixed else -1," groups=",tw.clusters.size()," events=",tw.neighbors.events.size()," costs=",tw.neighbors.costs," pending=",tw.neighbors.pending()," feedback=",game.feedback_count," debris=",tw.pile.pieces.size()," peak_draws=",peak_draws," 16ms=",slow_frames," 33ms=",long_frames)
	if job.state!="active" and showcase:
		await wait_for(1.9)
		hud_click("survey")
		await wait_for(1.1)
		await take(which+"-11-survey")
		await wait_for(1.2)
		hud_click("survey")
		await wait_for(.65)
