extends Control
## South Street contracts. Choose the scene and the equipment independently.
const Firm = preload("res://office/firm.gd")
const Structure = preload("res://office/structure.gd")
const JOBS := Firm.JOBS
var blast := 5.45
const BIT := 2.6
const LENGTH := 16.
const SHOP := AABB(Vector3(-13.,0.,-12.4),Vector3(26.,4.1,2.15))
const GOLD := Color("#ffbc55")
const RED := Color("#ff6252")
const MINT := Color("#65eccb")
var game
var hud
var active := false
var job := 0
var stock: Array = []
var tool := 0
var state := "active"
var cash := 0
var fine := 0
var time := 0.
var started := false
var stroke := {}
const Plan = preload("res://office/site_plan.gd")
var charges: Plan
var expenses := 0
var path: Array[Vector3] = []
var head := Vector3.ZERO
var delay := 0.
var wait_left := 0.
var last_point := Vector3.ZERO
var flare := ""
var fade := 0.
var info := ""
var info_time := 0.
var paid := 0
var uses := 0
var hud_time := 0.
# Practice bookkeeping never joins the persistent ledger.
const Stages = preload("res://hud/stages.gd")
var stage := -1
var career := false
var settling := false
var credited := 0
var reward := 0
var previous := 0
var proceeds := [0,0,0,0]
var claims: Array[Dictionary] = []
var quiet := 0.
const CLEANUP_LIMIT := 720
var work_credit := 0
var cleanup := 0
# First contract. Strip-out, saw cuts and processing loose material have
# separate allowances. Clearing an original bay earns the removal fee.
const POST_RATE: float = 65.
const SLAB_RATE: float = 21.
const STRIP_RATE: float = .48
const CLEARANCE_PER_M2: float = 1.25
const RECOVERY_RATE := 40
var concrete_cut: Vector2 = Vector2.ZERO
var direct_volume := 0.
var facade_area: float = 0.
var _outer: Dictionary[int,bool] = {}
var core_area: float = 0.
var salvaging := false
var recovery_start := 0
var village := false
var company_cash := 0
var finished := 0

func setup(owner_game: Node, panel: CanvasLayer) -> void:
	game = owner_game
	hud = panel
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	hud.action.connect(command)

func begin(index: int, contracted := false, level_index := -1) -> void:
	if contracted and not game.firm.ready(index): return
	stage = level_index
	career = contracted
	active = true
	job = posmod(index,JOBS.size())
	village = job==Firm.VILLAGE
	game.site(job,stage)
	game.tower.arcade_ball = stage>=2
	if stage in [3,4,5]: game.tower.neighbors.rates.debris = .40
	if stage==3:
		game.tower.neighbors.rates.bounce = .64
	quiet = 0.
	work_credit = 0
	cleanup = 0
	direct_volume = 0.
	concrete_cut = Vector2.ZERO
	game.tower.recover_bays = stage==0
	game.tower.pile.prioritize_slabs = stage==0
	facade_area = 0.
	# Reuse the free-edge catalogue, including roof setbacks. Indexing
	# the original members does not turn on inter-building collisions.
	if stage==0 and game.tower._curtain_members.is_empty(): game.tower._index_curtains()
	_outer.clear()
	core_area = 0.
	if stage==0:
		for p: Structure.Part in game.tower._curtain_members: _outer[p.cell] = true
	salvaging = false
	recovery_start = 0
	claims.clear()
	settling = false
	credited = 0
	reward = 0
	var spec: Dictionary = game.firm.terms(job) if career else JOBS[job]
	previous = game.firm.best[job] if career else proceeds[job]
	if stage>=0:
		spec = Stages.terms(stage)
		previous = game.desk.stages.best[stage]
	company_cash = game.firm.cash if career else int(proceeds.reduce(func(a,b): return a+b,0))
	finished = game.firm.count_done() if career else JOBS.size()-proceeds.count(0)
	blast = game.firm.blast_radius(game.firm.levels[0] if career else 1)
	# The unlimited opening tool makes a local hole. Campaign
	# equipment and the multi-site stress test keep their own ranges.
	if stage==0: blast = 5.2
	if stage in [2,3,4,5]: blast = 3.45
	game.cannon.charge_seconds = game.firm.charge_seconds(game.firm.levels[2] if career else 1)
	state = "active"
	time = spec.seconds
	stock = spec.stock.duplicate()
	tool = Firm.TOOLS[job]
	paid = 0
	cash = 0
	fine = 0
	started = false
	uses = 0
	info = ""
	info_time = 0.
	fade = 0.
	wait_left = 0.
	path.clear()
	stroke = {}
	expenses = 0
	charges = game.tower.plan if game.tower.plan else Plan.new()
	charges.tower = game.tower
	charges.loose_mounts = stage==0
	game.hud_on = true
	game.hud.visible = false
	game.marks.visible = false
	game.lab_button.visible = false
	game.follow = false
	game._site_close = false
	game._site_zoom = false
	game._site_manual = false
	game._manual = false
	game.aim = Vector3(0.,26.,0.)
	game.yaw = .28
	game.pitch = .04
	game.distance = 86.
	game.cannon.clear(job>=2)
	if job>=2: game.cannon.wide_camera()
	if game.tower.plan: game.tower.plan.start(game)
	game._view()
	hud.visible = true
	visible = true
	refresh()
	queue_redraw()

func leave() -> void:
	game.cannon.clear(false)
	charges = null
	active = false
	stroke = {}
	path.clear()
	hud.visible = false
	visible = false
	game.hud_on = true
	game.hud.visible = true
	game.marks.visible = true
	game.lab_button.visible = true

func command(key: String) -> void:
	if not active: return
	if key in ["undo","ignite"]:
		if state!="active" or settling or time<=0. or charges.busy() or path or stroke: return
		if key=="undo" and (stage<6 or charges.editing): charges.undo()
		if key=="ignite" and not charges.editing: charges.ignite(self)
		if stage>=6: charges.tick(self,0.)
		refresh()
		queue_redraw()
		return
	if stage>=6:
		var plan := charges
		if key=="trial" and plan.editing:
			plan.submit()
			plan.tick(self,0.)
			plan.start(game)
			refresh()
			return
		if key in ["reset","trial"]:
			var drawing := (plan.marked if plan.editing else plan.drawing).duplicate()
			game._reset(true,stage)
			game.start_stage(stage)
			charges.marked.assign(drawing)
			charges.tick(self,0.)
			refresh()
			return
		if key in ["cannon","deploy","move","lab","camera","blast","drill"]:
			if key=="camera": plan.camera(game)
			return
	if stage>=0:
		if key=="desk" or (key=="next" and stage==Stages.NAMES.size()-1):
			game.open_stages(stage)
			return
		if key in ["prevjob","nextjob","lab","upgrade"] or (key=="cannon" and job<2): return
		if key in ["next","reset"]:
			if key=="next" and state!="won": return
			var go := stage+int(key=="next")
			game._reset(go>=3,go if go>=6 else -1)
			game.start_stage(go)
			return
	if key in ["desk","upgrade"] or (career and key=="next"):
		game.open_office(key=="upgrade")
		return
	if career and (key in ["lab","prevjob","nextjob"] or (key=="cannon" and job<2)): return
	if settling and key not in ["reset","slow","frame","camera"]: return
	match key:
		"camera":
			if stage==0: game.site_detail()
			elif job>=2 and game.cannon.deployed: game.cannon.toggle_camera()
		"cannon","move","deploy":
			if job<2:
				if key=="cannon":
					game._reset()
					begin(2)
				return
			if state!="active" or time<=0.: return
			if tool!=2:
				tool = 2
				stroke = {}
			elif key=="deploy" and not game.cannon.deployed: game.cannon.deploy()
			elif key!="deploy": game.cannon.relocate()
			info_time = 0.
		"reset","next","nextjob","prevjob":
			if career and not game.firm.accept(job): return
			var next_job := posmod(job+(0 if key=="reset" else (-1 if key=="prevjob" else 1)),JOBS.size())
			game._reset(next_job==Firm.VILLAGE)
			begin(next_job,career)
			return
		"lab":
			leave()
			game._reset()
			game._refresh()
			return
		"slow","frame":
			game.action(key)
		"blast","drill":
			var wanted := 0 if key=="blast" else 1
			if state=="active" and stock[wanted]!=0:
				game.cannon.cancel()
				tool = wanted
				stroke = {}
				info_time = 0.
	refresh()
	queue_redraw()

func message(s: String) -> void:
	info = s
	info_time = 1.6
	refresh()

func _qualifies() -> bool:
	match job:
		0: return game.tower.debris_cuts>=game.firm.target(job)
		1: return fine==0
		Firm.VILLAGE: return fine<=game.firm.target(job)
		_: return game.tower.projectile_rebound_cuts>=game.firm.target(job)

func _remark() -> String:
	if state=="won":
		if village and fine>0: return "拆一栋，顺手给隔壁整了个外立面。"
		if fine>0: return "这回店租归咱们交。"
		if career and game.firm.batch%2==0: return Firm.RUSH_QUIPS[job]
		return Firm.QUIPS[job]
	return Firm.REWORK[job] if fine>0 or job!=1 else "店是保住了，尾款没保住。"

func refresh() -> void:
	if not active: return
	var notice := info if info_time>0. else ""
	if salvaging and not settling and notice.is_empty() and cash<JOBS[job].goal:
		notice = "补拆废墟  ·  还差 ¥%d"%(JOBS[job].goal-cash)
	var blueprint := {}
	if stage>=6:
		var plan = game.tower.plan
		blueprint = {"edit":plan.editing,"cost":plan.cost,"budget":plan.budget,"progress":plan.progress(),"goal":plan.goal,"nodes":plan.count(),"roof_hit":plan.roof_hit,"shots":game.cannon.shots,"entered":plan.entered}
	hud.present({"plan":blueprint,"stage":stage,"strain":clampf(1.-game.tower.reserve/game.tower.intact_reserve,0.,1.),
		"can_undo":charges.can_undo(),"dismantled":game.tower.crushed_units,"required":Firm.required_units(stage) if village and stage in [-1,4,5] else 0,
		"installed":charges.marked.size(),"busy":charges.busy(),"expenses":expenses,
		"partial":game.tower.releases>0 and game.tower.fixed!=null,"released":game.tower.fixed==null,"started":started,"notice":notice,
		"banks":game.tower.rebound_shots.size(),"challenge":_challenge(),"job":job,"gross":paid,"costs":game.tower.neighbors.costs if village else {},
		"title":Stages.NAMES[stage] if stage>=0 else JOBS[job].title,"goal":JOBS[job].goal,"cash":cash,
		"career":career,"credited":credited,"best":previous,"settling":settling,
		"quip":_remark(),"reward":reward,
		"objective":game.firm.objective(job),
		"fine":fine,"seconds":ceili(time),"tool":tool,"stock":stock,"state":state,
		"message":info,"bonus":ceili(time)*10 if state=="won" else 0,
		"slow":game.slow,"frame":game.tower.frame_only,
		"placed":game.cannon.deployed,"charging":game.cannon.charging,"power":game.cannon.power,
		"angle":roundi(rad_to_deg(asin(game.cannon.direction.y))),
		"company_cash":company_cash,"finished":finished,
		"has_pile":game.tower.pile.deposited>0})

func pick(pos: Vector2,batch=null) -> Dictionary:
	var cam: Camera3D = game.cam
	return game.tower.ray(cam.project_ray_origin(pos),cam.project_ray_normal(pos),9999.,batch)

func begin_use(pos: Vector2) -> void:
	if state!="active" and hud.is_surveying() and game.tower.pile.deposited>0:
		var loose := pick(pos)
		if loose.get("pile",false):
			game.tower.disturb(loose.at,loose.normal,3.35)
		return
	if settling or state!="active" or path or charges.busy() or time<=0.: return
	if charges.editing or tool==0:
		charges.edit(self,pos)
		if stage>=6: charges.tick(self,0.)
		refresh()
		queue_redraw()
		return
	if stock[tool]==0: return
	if tool==2:
		game.cannon.press(pos)
		refresh()
		return
	var hit := pick(pos)
	if hit.is_empty():
		message("请瞄准楼体或落下的构件")
		return
	stroke = hit
	game.follow = false
	head = hit.at
	queue_redraw()

func drag(pos: Vector2) -> void:
	if stroke.is_empty(): return
	var cam: Camera3D = game.cam
	var plane := Plane(stroke.normal,stroke.at)
	var p = plane.intersects_ray(cam.project_ray_origin(pos),cam.project_ray_normal(pos))
	if p!=null:
		head = stroke.at+(p-Vector3(stroke.at)).limit_length(LENGTH)
		queue_redraw()

func finish_use(pos: Vector2) -> void:
	if charges.editing: return
	if tool==2:
		if state=="active" and not settling and stock[2]!=0 and time>0. and game.cannon.fire(pos): _spend()
		return
	if stroke.is_empty(): return
	drag(pos)
	var from: Vector3 = stroke.at
	stroke = {}
	var length := from.distance_to(head)
	if length<1.:
		message("请拖出一条切割线")
		queue_redraw()
		return
	var n := ceili(length/2.25)
	for i in n+1:
		var point := from.lerp(head,float(i)/n)
		if point.y>=0.: path.append(point)
	if path.is_empty(): return
	_spend()
	for p in path:
		if _charge_if_needed(p,BIT): break
	delay = 0.
	queue_redraw()

func _spend() -> void:
	started = true
	uses += 1
	info_time = 0.
	if stock[tool]>0: stock[tool] -= 1
	if stock[tool]==0:
		for i in stock.size():
			if stock[i]!=0:
				tool = i
				break
	refresh()

func _charge_if_needed(at: Vector3,r: float) -> bool:
	if not _protected(at,r): return false
	fine += 450
	message("侵入保护区，扣除 450")
	return true

func _protected(at: Vector3,r: float) -> bool:
	return job==1 and at.distance_squared_to(at.clamp(SHOP.position,SHOP.end))<=r*r

func _measure_cut(owner_plan: Plan,before: float,edits: Array) -> void:
	# completed is emitted only for tool cuts, after the voxel worker has
	# published the new material fractions and before any later impacts.
	if not active or charges!=owner_plan or state!="active": return
	direct_volume += maxf(0.,game.tower.cut_volume-before)
	# Only newly removed concrete earns cutting fees. Veneers and glass
	# are measured on one elevation and never also paid by volume.
	for edit: Structure.Cut in edits:
		if edit.deleted<=0: continue
		var size: Vector3 = edit.p.size
		var fraction: float = float(edit.deleted)/edit.grid._total
		if edit.p.role<2:
			concrete_cut[edit.p.role] += edit.p.bounds.get_volume()*fraction
		if game.tower._curtain_members.has(edit.p):
			facade_area += size.y*maxf(size.x,size.z)*fraction
		elif not _outer.has(edit.p.cell):
			if edit.p.role==1: core_area += 2.*size.x*size.z*fraction
			if edit.p.role==0: core_area += 2.*size.y*(size.x+size.z)*fraction

static func opening_value(area: float,cut: Vector2,cleared_m2: float,salvage: int) -> int:
	var target: float = JOBS[0].goal
	var strip: float = minf(target*.05,area*STRIP_RATE)
	# The advance on partially cut concrete tapers as the allowance is
	# consumed. The balance is paid per square metre actually dismantled.
	var allowance: float = target*.50
	var raw: float = cut.dot(Vector2(POST_RATE,SLAB_RATE))
	var advance: float = raw/sqrt(1.+pow(raw/allowance,2.))
	return floori(strip+advance+CLEARANCE_PER_M2*cleared_m2)+mini(salvage,CLEANUP_LIMIT)

func _cut(at: Vector3,normal: Vector3,radius: float,drilling: bool,loose := false) -> bool:
	var previous_splits: int = game.tower.pile.recovered if loose else 0
	var previous_volume: float = game.tower.cut_volume
	if not game.tower.detonate(at,normal,radius): return false
	if stage==0 and game.tower._task>=0:
		# The worker updates the cut objects. The queue itself is cleared
		# before completed, so retain only a shallow copy until publication.
		game.tower.completed.connect(_measure_cut.bind(charges,previous_volume,game.tower._edits.duplicate()),CONNECT_ONE_SHOT)
	if loose and stage==0:
		# Only a new split during this exact tool use pays. Simply waking a
		# settled piece, automatic contacts and old demolition earn nothing.
		cleanup = mini(CLEANUP_LIMIT,cleanup+(game.tower.pile.recovered-previous_splits)*RECOVERY_RATE)
	if drilling:
		game.fx.crush(at,normal,.41)
		game.stabilizer = .09
	else:
		game.fx.blast(at,normal,radius)
		game.tower.debris.burst(at,normal,.73,Vector3.ZERO)
		game.jolt(.62,.035,at)
	last_point = at
	return true

func _end(result: String,reason: String) -> void:
	game.cannon.cancel()
	settling = false
	if result=="won":
		var amount := cash+ceili(time)*10
		if career:
			reward = game.firm.premium(job) if _qualifies() else 0
			credited = game.firm.settle(job,amount+reward)
			company_cash = game.firm.cash
			finished = game.firm.count_done()
		elif stage>=0:
			if stage>=6: amount = game.tower.plan.cost
			game.desk.stages.record(stage,amount)
			credited = amount
		elif amount>previous:
			if previous==0: finished += 1
			credited = amount-previous
			company_cash += credited
			proceeds[job] = amount
	state = result
	info = reason
	stroke = {}
	path.clear()
	game.slow = false
	game.stop_accents()
	if village: game.tower.neighbors.locked = true
	refresh()
	queue_redraw()

func damaged(event: Dictionary) -> void:
	if not active or not village or state!="active": return
	fine = game.tower.neighbors.total
	quiet = 0.
	if game.tower.plan: game.tower.plan.wind_down = 0.
	hud_time = 0.
	var at: Vector3 = event.at
	if event.cost>55:
		game.fx.crush(at,event.normal,clampf(event.cost*.0008,.14,.5))
		game.jolt(.34,.026,at)
	# Merge simultaneous hits from a spray of glass at one address.
	for claim in claims:
		if claim.kind==event.kind and claim.name==event.name and claim.age<.45:
			claim.cost += event.cost
			claim.age = 0.
			return
	claims.push_front({"age":0.,"name":event.name,"kind":event.kind,"at":at,"cost":event.cost})
	if claims.size()>3:
		# A small chip should not erase a fresh, expensive wall impact.
		var least := 1
		for i in range(2,claims.size()):
			if claims[i].cost*(1.5-claims[i].age)<claims[least].cost*(1.5-claims[least].age): least = i
		claims.remove_at(least)

func _enough_removed() -> bool:
	return game.tower.crushed_units>=Firm.required_units(stage)

func _challenge() -> String:
	if stage==4 and game.tower.rebound_shots.size()<2: return "反弹破坏未满 2 发"
	if stage==5 and fine>500: return "邻损超过 ¥500"
	return ""

func _inspection(dt: float) -> void:
	var tower = game.tower
	if not started: return
	# Only retired floor sections count towards the contract. A
	# missed shot cannot be hidden by reaching the revenue target first.
	var enough := _enough_removed()
	if stage==3:
		# The street score is a race for material, not a height inspection.
		# Keep the live damage window open until every risky shot resolves.
		var cleared: bool = enough and tower.clusters.is_empty()
		var need: int = JOBS[job].goal-cash
		var recoverable: bool = need<=CLEANUP_LIMIT-cleanup and cleanup<CLEANUP_LIMIT
		if not settling and (time<=0. or need<=0 or (cleared and (not salvaging or not recoverable))):
			settling = true
			game.cannon.cancel()
			hud_time = 0.
		if not settling: return
		if not game.cannon.balls.is_empty() or tower.impacts_pending() or tower.falling() or tower.neighbors.pending():
			quiet = 0.
			return
		quiet += dt
		if quiet<.82: return
		if cash>=JOBS[job].goal:
			_end("won","净收入达标")
		elif time<=0. or (cleared and not recoverable):
			_end("lost","时间到" if time<=0. else "邻损扣款后，净收入不足")
		else:
			if cleared and not salvaging:
				salvaging = true
				recovery_start = game.tower.pile.recovered
				message("补拆大块废墟，追回差额")
			settling = false
			quiet = 0.
		return
	var empty: bool = stock[2]==0 and stock[0]==0
	var closed: bool = empty or time<=0. or (stage==5 and fine>500) or (enough and cash>=JOBS[job].goal and _challenge().is_empty()) or (not tower.fixed and enough and tower.clusters.is_empty())
	if not closed and not settling: return
	if not settling:
		game.cannon.cancel()
		settling = true
		hud_time = 0.
	if not game.cannon.balls.is_empty() or tower.impacts_pending() or tower.falling() or tower.neighbors.pending():
		quiet = 0.
		return
	quiet += dt
	if quiet<.82: return
	if stage==5 and fine>500:
		_end("lost",_challenge())
	elif enough and not _challenge().is_empty() and closed:
		_end("lost",_challenge())
	elif enough and cash>=JOBS[job].goal:
		_end("won","拆除分区和净收入均已达标")
	elif not closed:
		settling = false
		quiet = 0.
	elif not enough:
		_end("lost","工具用尽，拆除分区不足" if empty else "已超时，拆除分区不足")
	else:
		_end("lost","邻损扣款后，净收入不足" if fine>0 else "拆除收入未达标")

func tick(dt: float) -> void:
	if state!="active":
		# The settlement fixes the cash award, but post-settlement physics
		# may still fracture pieces. Keep the two live counters accurate.
		hud_time -= dt
		if hud_time<=0.:
			hud_time = .12
			refresh()
		return
	for claim in claims: claim.age += dt/Engine.time_scale
	while claims and claims.back().age>1.45: claims.pop_back()
	info_time -= dt
	hud_time -= dt
	delay -= dt
	if stage==0 and game.tower.releases and not settling:
		charges.aim_contact(game,dt/Engine.time_scale)
	charges.process(self)
	charges.sync_cases(game)
	if path and delay<=0. and game.tower._task<0:
		var at: Vector3 = path.pop_front()
		_cut(at,game.cam.global_basis.z,BIT,true)
		delay = .085
	if started and not settling: time = maxf(time-dt/Engine.time_scale,0.)
	if stage>=6:
		var plan = game.tower.plan
		plan.tick(self,dt)
		if not plan.editing and not settling and state=="active":
			game.cannon.update_preview(dt)
		if hud_time<=0.:
			hud_time = .022 if game.cannon.charging else .08
			refresh()
		queue_redraw()
		return
	if tool==2 and not settling:
		if time>0. and stock[2]!=0: game.cannon.update_preview(dt)
		else: game.cannon.cancel()
	var gross := floori(game.tower.salvage+.00001)
	if stage==0:
		gross = opening_value(facade_area,concrete_cut,game.tower.cleared_bay_area,cleanup)
	elif stage==2:
		# The training contract pays for clearing a section even when a
		# chain of impacts finishes it without another direct cut.
		gross += game.tower.crushed_units*48
	elif stage==3:
		# Material credit is an advance on a retired unit, never a second
		# payment. Work on standing sections still earns after a first fall.
		work_credit = maxi(work_credit,mini(2100,floori(game.tower.cut_volume*124.)))
		if salvaging:
			cleanup = mini(CLEANUP_LIMIT,(game.tower.pile.recovered-recovery_start)*40)
		var cleared_value: int = game.tower.crushed_units*230 + mini(1420,floori(game.tower.cut_volume*72.))
		gross = maxi(work_credit,cleared_value)+cleanup
	elif village:
		work_credit = maxi(work_credit,mini(1160,roundi(game.tower.lost_support*180.)))
		gross = maxi(work_credit,game.tower.crushed_units*280)+mini(1420,floori(gross*.39))
	if gross!=paid or cash!=gross-fine-expenses:
		var change := gross-fine-expenses-cash
		paid = gross
		cash += change
		if change!=0:
			flare = "%+d"%change
			fade = .88
		hud_time = 0.
	if charges.busy():
		queue_redraw()
		return
	if village:
		_inspection(dt)
		if state!="active": return
	elif cash>=JOBS[job].goal and path.is_empty():
		# Freeze the bonus on reaching target. Keep counting secondary impacts
		# until the fall settles. The receipt must not hide the actual collapse.
		if not settling:
			settling = true
			stroke = {}
			wait_left = 0.
			game.cannon.cancel()
			hud_time = 0.
		wait_left += dt
		if stage==0 and not game.tower.pile.structural.is_empty(): return
		if wait_left>=.45 and game.cannon.balls.is_empty() and not game.tower.impacts_pending() and not game.tower.falling():
			_end("won","委托金额已达标")
			return
	elif path.is_empty() and not game.tower.impacts_pending():
		if time<=0. and not game.tower.falling() and game.cannon.balls.is_empty():
			_end("lost","施工时间已结束")
			return
		if stock.count(0)==stock.size() and (tool!=2 or game.cannon.balls.is_empty()):
			wait_left += dt
			var moving := false
			for g in game.tower.clusters:
				if g==game.tower.fixed: continue
				for floor_group in g.physical():
					if floor_group.body.linear_velocity.length_squared()>.25:
						moving = true
						break
				if moving: break
			if wait_left>1.2 and not moving and not game.tower.falling():
				_end("lost","工具耗尽，收入未达标")
				return
	if hud_time<=0.:
		hud_time = .022 if game.cannon.charging else .08
		refresh()
	if fade>0.: fade -= dt
	queue_redraw()

func _point(v: Vector3) -> Vector2:
	return game.cam.unproject_position(v)

func _hint(p: Vector2,label: String,color: Color) -> void:
	var font: Font = game.marks.base_font
	var width := ceilf(font.get_string_size(label,HORIZONTAL_ALIGNMENT_LEFT,-1,17).x)+26.
	var start := (p+Vector2(16,-47)).clamp(Vector2(10,78),size-Vector2(width+10,132))
	draw_rect(Rect2(start,Vector2(width,34)),Color("#171e21ef"))
	draw_rect(Rect2(start,Vector2(3,34)),color)
	draw_string(font,start+Vector2(0,23),label,HORIZONTAL_ALIGNMENT_CENTER,width,17,color)

func _stroke(a: Vector3,b: Vector3) -> void:
	var p := _point(a)
	var q := _point(b)
	var length := a.distance_to(b)
	var bad := false
	if stroke and length>=1.:
		var n := ceili(length/2.25)
		for i in n+1:
			var sample := a.lerp(b,float(i)/n)
			if sample.y>=0. and _protected(sample,BIT):
				bad = true
				break
	var color := RED if bad or (stroke and length<1.) else MINT
	draw_line(p,q,Color("#152136"),7.,true)
	draw_line(p,q,color,3.,true)
	for point in [p,q]:
		draw_circle(point,7.,Color("#152136"))
		draw_circle(point,4.,color)
	if stroke:
		var cost := "越界  -¥450" if bad else ("至少 1 m" if length<1. else "切割 ×1")
		_hint(q,"%.1f m    %s"%[length,cost],color)

func _damage_labels() -> void:
	var font: Font = game.marks.base_font
	var places: Array[Rect2] = [Rect2(16,16,303,128)]
	for claim in claims:
		if game.cam.is_position_behind(claim.at): continue
		var p := _point(claim.at)
		var a := clampf((1.45-claim.age)*3.,0.,1.)
		var label := "−¥%d"%claim.cost
		var w := font.get_string_size(label,HORIZONTAL_ALIGNMENT_LEFT,-1,17).x+24.
		var q := (p-Vector2(.5*w,56+claim.age*38)).clamp(Vector2(12,98),size-Vector2(w+12,145))
		for offset in [0,-39,39,-78,78,-117,117,156,195,234]:
			var label_rect := Rect2(q+Vector2(0,offset),Vector2(w,33))
			if label_rect.position.y<84 or label_rect.end.y>size.y-102: continue
			if places.any(func(rect: Rect2): return rect.intersects(label_rect.grow(4))): continue
			places.append(label_rect)
			q = label_rect.position
			break
		draw_line(p,q+Vector2(.5*w,32.),Color(RED,a*.75),1.5,true)
		draw_circle(p,5.,Color(RED,a))
		draw_rect(Rect2(q,Vector2(w,33)),Color(Color("#982c1f"),.95*a))
		draw_string(font,q+Vector2(0,23),label,HORIZONTAL_ALIGNMENT_CENTER,w,17,Color(Color.WHITE,a))

func _draw() -> void:
	if not active or state!="active": return
	if village:
		_damage_labels()
	if settling: return
	var font: Font = game.marks.base_font
	if job==1:
		var base := SHOP.position
		var corners := PackedVector2Array()
		for delta: Vector3 in [Vector3.ZERO,Vector3(26,0,0),Vector3(26,4.1,0),Vector3(0,4.1,0)]:
			if game.cam.is_position_behind(base+delta):
				corners.clear()
				break
			corners.append(_point(base+delta))
		if corners.size()==4:
			draw_colored_polygon(corners,Color(1.,.18,.1,.15))
			corners.append(corners[0])
			draw_polyline(corners,RED,2.4,true)
			var label_at := (corners[0]+corners[2])*.5
			draw_rect(Rect2(label_at-Vector2(39,12),Vector2(78,24)),Color("#a32a28"))
			draw_string(font,label_at+Vector2(-36,5),"保 留 区",HORIZONTAL_ALIGNMENT_CENTER,72,14)
	charges.draw(self)
	if charges.editing: return
	if tool==2:
		game.cannon.draw_on(self)
	elif not stroke.is_empty():
		_stroke(stroke.at,head)
	elif path:
		_stroke(path.front(),path.back())
	elif game.marks.hover and not game._is_drag:
		var hit: Dictionary = game.marks.hover
		if stage==0: hit = charges.resolve_aim(game.cam,game.mouse_pos,hit,true)
		var at: Vector3 = hit.at
		var c := _point(at)
		var r := (blast if tool==0 else BIT)*c.distance_to(_point(at+game.cam.global_basis.x))
		var color := GOLD if tool==0 else MINT
		if tool==0 and not charges.can_mount(hit): color = RED
		if _protected(at,blast if tool==0 else BIT):
			color = RED
			_hint(c,"越界  -¥450" if tool==0 else "保留区",RED)
		if tool==1 or job==1:
			draw_circle(c,r,Color(color,.10))
			draw_arc(c,r,0,TAU,72,color,1.7,true)
		if stage==0 and hit.has("piece_id") and color==GOLD:
			# A short ring marks the actual exposed patch selected on a heap.
			# Red dots remain excluded. No extra panel over the building.
			draw_arc(c,8.,0.,TAU,20,Color(GOLD,.92),1.4,true)
		if tool==1 or charges.marked.is_empty():
			draw_circle(c,5.,Color("#152136"))
			draw_circle(c,3.,color)
	if fade>0. and not game.cam.is_position_behind(last_point) and (not village or claims.is_empty()):
		var pos := _point(last_point)+Vector2(-70,-42-65*(1.-fade))
		draw_string_outline(font,pos,flare,HORIZONTAL_ALIGNMENT_CENTER,140,26,6,Color("#0b1723"))
		draw_string(font,pos,flare,HORIZONTAL_ALIGNMENT_CENTER,140,26,RED if flare.begins_with("-") else MINT)
