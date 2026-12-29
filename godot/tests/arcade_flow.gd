extends SceneTree
## Exercise real scene selection, physical clicks and the arcade scoreboard.
## --path godot --script res://tests/arcade_flow.gd --fixed-fps 90
## Add -- --no-mcp --center-gap to compare the recorded three-click opening.
const Driver = preload("res://tests/contracts.gd")
const Structure = preload("res://office/structure.gd")
var game
var job
var failed := false
var output := ""

func _initialize() -> void:
	call_deferred("_run")

func check(ok: bool,what: String) -> void:
	if ok: return
	failed = true
	push_error(what)

func move(p: Vector2) -> void:
	var e := InputEventMouseMotion.new()
	e.position = p
	e.global_position = p
	root.push_input(e,true)

func click(p: Vector2) -> void:
	move(p)
	for down in [true,false]:
		var e := InputEventMouseButton.new()
		e.button_index = MOUSE_BUTTON_LEFT
		e.position = p
		e.global_position = p
		e.pressed = down
		root.push_input(e,true)

func press(k: Key) -> void:
	for down in [true,false]:
		var e := InputEventKey.new()
		e.keycode = k
		e.pressed = down
		root.push_input(e,true)

func wait_for(seconds: float) -> void:
	await create_timer(seconds).timeout

# crushed_units is a payout for retiring every cell of an original
# four-cell group. A partial fall must leave recoverable material, but
# need not retire a whole group. Check contacts and accounting separately.
func check_partial_fall(start_count: int) -> void:
	var tw = game.tower
	var standing: int = tw.fixed.units.size() if tw.fixed else 0
	var complete := 0
	for group in tw._removed_cells:
		if tw._removed_cells[group]==tw._original_masks[group]: complete += 1
	print("PARTIAL standing=",standing," releases=",tw.releases," work=",tw.contact_work,
		" groups=",complete," cut_groups=",tw._removed_cells.size()," coarse=",tw.core_volume)
	check(tw.crushed_units==complete,"Only complete original groups pay retirement credit")
	check(standing*2>=start_count and standing<start_count and tw.releases>0,"Partial release must leave a standing load path")
	# A dismantled bay can arrive as loose concrete before its supporting
	# carrier ever hits the ground. Measure those impacts on the actual
	# receiving bodies, independent of carrier-only crush work.
	var on_site := 0.
	for p in tw.pile.pieces:
		if p.material not in [tw.pile.STONE,tw.pile.PIER] or not p.settled: continue
		if not is_instance_id_valid(p.support_id): continue
		if tw.pile._find_support(p): on_site += p.volume
	print("BEARING verified_m3=",on_site," deck_work=",tw.contact_work)
	check(on_site>0. and tw.escaped_units==0,"Released material must make physical contact on site")
	check(tw.core_volume>0. and visible_fragment().is_finite(),"Partial drop leaves usable rubble on site")

func describe(label: String) -> void:
	var tw = game.tower
	var blocks := 0
	for p in tw.pile.pieces:
		if p.settled and p.split_speed<INF: blocks += 1
	print("ARCADE ",label," cash=",job.cash," time=",job.time," uses=",job.uses," state=",job.state,
			" settling=",job.settling," grounded=",tw.fixed.units.size() if tw.fixed else 0,
			" released=",tw.releases," crushed=",tw.crushed_units," falling=",tw.falling()," pieces=",tw.pile.pieces.size(),
			" coarse=",tw.core_count," coarse_m3=",tw.core_volume," recoverable=",blocks," recovered=",tw.pile.recovered," splits=",tw.pile.secondary_count)
	print("PACE ",label," uses=",job.uses," progress=",snappedf(100.*job.cash/job.JOBS[job.job].goal,.1),
			" manual_m3=",snappedf(job.direct_volume,.01)," all_m3=",snappedf(tw.cut_volume,.01),
			" facade_m2=",snappedf(job.facade_area,.01)," core_m2=",snappedf(job.core_area,.01),
			" recovered_credit=",job.cleanup," ordinary_rate=",floori(tw.salvage)+job.cleanup)

func snapshot(label: String) -> void:
	describe(label)
	if output and DisplayServer.get_name()!="headless":
		await RenderingServer.frame_post_draw
		check(root.get_texture().get_image().save_png(output.path_join(label+".png"))==OK,"Full viewport capture")

func visible_fragment(require_mount := true) -> Vector2:
	var tw = game.tower
	var batch = tw.pick_batch()
	var bounds := root.get_visible_rect().grow(-24.)
	for p in tw.pile.pieces:
		if not p.collision_layer or not game.cam.is_position_in_frustum(p.position): continue
		if require_mount and (not p.settled or p.split_speed==INF): continue
		var center: Vector2 = game.cam.unproject_position(p.position)
		if not bounds.has_point(center): continue
		var hit: Dictionary = job.pick(center,batch)
		if not hit.has("piece_id") or (require_mount and not job.charges.can_mount(hit)): continue
		# Re-read through the same unbatched ray that receives a real click.
		hit = job.pick(center)
		if hit.has("piece_id") and (not require_mount or job.charges.can_mount(hit)): return center
	return Vector2.INF

func use_charge(pos: Vector2,on_pile := false) -> void:
	move(pos)
	await wait_for(.14)
	click(pos)
	await wait_for(.21)
	if job.charges.marked.is_empty():
		print("NOT_PLACED ",job.info," at=",pos)
		return
	if on_pile:
		check(job.charges.marked.front().has("piece_id"),"Click picked a settled fragment")
		await snapshot("rubble-mounted")
		press(KEY_Z)
		check(job.charges.marked.is_empty(),"Can undo the rubble charge")
		click(pos)
		await wait_for(.14)
		check(job.charges.marked.size()==1,"Can reinstall on the same material")
	var before: int = job.uses
	# A secondary impact can reach the target in the gap between
	# mounting and ignition. The receipt locks the tool at that point.
	if job.settling or job.state!="active":
		check(job.cash>=job.JOBS[job.job].goal,"Premature inspection during placement")
		if job.state=="active":
			press(KEY_SPACE)
			await process_frame
		check(job.uses==before and not job.charges.busy(),"An unspent charge fired during inspection")
		print("INSPECTION_LOCK uses=",before," paid=",job.cash)
		return
	print("ARMED slots=",job.charges.marked.size()," paused=",paused," ticks=",game._hold_ticks," settling=",job.settling," busy=",job.charges.busy())
	press(KEY_SPACE)
	for i in 360:
		await process_frame
		if not paused and not job.charges.busy() and game.tower._task<0: break
	check(job.uses==before+1 and not job.charges.marked,"Ignition should spend exactly one charge")

func check_fragment_edge(center: Vector2) -> void:
	# Compare real off-centre clicks with the projected reticle. Never put a
	# charge on a hidden face just because its world centre is nearby.
	var batch = game.tower.pick_batch()
	var sample_points := [center]
	for p in game.tower.pile.pieces:
		if not p.settled or p.split_speed==INF or not game.cam.is_position_in_frustum(p.position): continue
		sample_points.append(game.cam.unproject_position(p.position))
	for point: Vector2 in sample_points:
		for i in 80:
			var direction: Vector2 = [Vector2.LEFT,Vector2.RIGHT,Vector2.UP,Vector2.DOWN][i%4]
			var where := point+direction*(1+floori(i*.25))
			var ray: Dictionary = job.pick(where,batch)
			if not ray.has("piece_id") or job.charges.can_mount(ray): continue
			var raw: Dictionary = job.pick(where)
			if not raw.has("piece_id") or job.charges.can_mount(raw): continue
			var expected: Dictionary = job.charges.resolve_aim(game.cam,where,raw,true)
			if not expected.has("piece_id") or not job.charges.can_mount(expected): continue
			var patch: Vector2 = game.cam.unproject_position(expected.at)
			check(patch.distance_to(where)<=6.01 and job.pick(patch).get("piece_id",-1)==expected.piece_id,"Assisted point is independently visible")
			click(where)
			check(job.charges.marked.size()==1 and job.charges.marked.front().get("piece_id",-1)==expected.piece_id,"Preview and click agree on exposed fragment")
			press(KEY_Z)
			print("FRAGMENT_EDGE click=",where," projected=",patch," offset=",where.distance_to(patch))
			return
	check(false,"Did not find an exposed rubble edge for the selection test")

func _invoice_facade() -> int:
	# Simulate a complete cut report for the actual facade catalogue.
	# This is an accounting test, independent of live collateral damage.
	var reports: Array = []
	for p: Structure.Part in game.tower._curtain_members.keys():
		var edit := Structure.Cut.new()
		edit.p = p
		edit.grid = Structure.Volume.new(p.size,.4)
		edit.deleted = edit.grid._total
		reports.append(edit)
	job._measure_cut(job.charges,game.tower.cut_volume,reports)
	return reports.size()

func _run() -> void:
	# Match the project's logical play area. Headless otherwise creates a
	# square stretched viewport that changes all edge and fragment picks.
	if DisplayServer.get_name()=="headless":
		root.size = Vector2i(1600,900)
		root.content_scale_mode = Window.CONTENT_SCALE_MODE_DISABLED
		await process_frame
	if change_scene_to_file(ProjectSettings.get_setting("application/run/main_scene"))!=OK:
		quit(1)
		return
	await scene_changed
	await wait_for(.52)
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--frames="): output = arg.trim_prefix("--frames=")
	game = current_scene
	job = game.order
	var sheet = game.desk.stages
	check(sheet.is_visible_in_tree() and game.firm.path.is_empty(),"Arcade entry in memory")
	click(sheet.rows[0].get_global_rect().get_center())
	await wait_for(.46)
	click(sheet.launch.get_global_rect().get_center())
	await wait_for(.56)
	check(job.stage==0 and job.tool==0 and job.stock[0]==-1,"Unlimited first tool on first contract")
	await snapshot("intact")
	var start_distance: float = game.distance
	var start_focus: Vector3 = game.aim
	move(Vector2(800,450))
	press(KEY_V)
	check(game._site_manual and game.distance<start_distance and game.aim.is_finite(),"Inspection did not move in")
	press(KEY_V)
	check(not game._site_manual and is_equal_approx(start_distance,game.distance) and game.aim.is_equal_approx(start_focus) and not game._manual,"Inspection did not restore tracking")
	if "--edge-only" in OS.get_cmdline_user_args() or DisplayServer.get_name()=="headless":
		var view := root.get_visible_rect().size
		# Reproject the two original picks from the headless 1600-square view
		# through the real camera, including its current vertical FOV.
		var edge := view*.5+Vector2(-86,-86)*(view.y/1600.)
		var pane := view*.5+Vector2(-134,-88)*(view.y/1600.)
		var raw: Dictionary = job.pick(edge)
		var feedback: Dictionary = job.charges.resolve_aim(game.cam,edge,raw,true)
		check(not job.charges.can_mount(raw) and job.charges.can_mount(feedback),"Preview snaps to visible adjacent member")
		click(edge)
		check(job.charges.marked.size()==1 and job.charges.marked.front().id==feedback.part.id,"Preview and click agree on the actual member")
		press(KEY_Z)
		click(pane)
		check(not job.charges.marked and not job.started,"Middle of the window is not a mount")
		print("ARCADE_EDGE passed=",not failed," view=",view," cursor=",edge)
	if "--facade-invoice" in OS.get_cmdline_user_args():
		var member_count := _invoice_facade()
		await wait_for(.32)
		var goal: int = job.JOBS[0].goal
		check(member_count>0 and job.facade_area>0. and job.concrete_cut==Vector2.ZERO,"Cladding counted as concrete")
		check(job.cash>0 and job.cash<=goal*.05 and job.state=="active" and not job.settling,"Facade invoice can complete the contract")
		print("FACADE members=",member_count," m2=",job.facade_area," concrete=",job.concrete_cut," cash=",job.cash," goal=",goal," active=",job.state)
		press(KEY_ESCAPE)
		await wait_for(.4)
		game.set_process(false)
		game.set_physics_process(false)
		game.tower.set_physics_process(false)
		await game.fx.drain_for_exit()
		quit(int(failed))
		return
	if "--edge-only" in OS.get_cmdline_user_args():
		quit(int(failed))
		return
	if "--center-gap" in OS.get_cmdline_user_args():
		await _center_gap()
		return
	if "--two-sides" in OS.get_cmdline_user_args() or "--same-side" in OS.get_cmdline_user_args():
		await _front_run("--two-sides" in OS.get_cmdline_user_args())
		await _receipt(sheet)
		return
	var start_count: int = game.tower.fixed.units.size()
	var aims := [Vector2(-2.,5.24),Vector2(-9.2,5.24),Vector2(3.25,5.24),Vector2(9.45,5.24),Vector2(-4.,16.),Vector2(7.,18.),Vector2(-9.,22.),Vector2(4.,27.),Vector2(3.,14.),Vector2(-6.,22.)]
	for i in aims.size():
		if job.state!="active" or job.settling: break
		if i==2:
			for step in 90:
				if not game.tower.falling() and visible_fragment().is_finite(): break
				await wait_for(.1)
			await snapshot("partial-rest")
			check(job.uses==2 and job.cash>0 and job.state=="active" and not job.settling and job.cash<job.JOBS[0].goal,"Still below goal after two hits")
			await physics_frame # Direct space queries require a Jolt synchronization point.
			check_partial_fall(start_count)
			var loose := visible_fragment()
			check(loose.is_finite(),"A retained concrete piece is available for another action")
			if loose.is_finite():
				if "--fragment-edge" in OS.get_cmdline_user_args(): check_fragment_edge(loose)
				var pile = game.tower.pile
				var count: int = pile.pieces.size()
				var split_before: int = pile.recovered
				var earned: int = job.cleanup
				var piece: Dictionary = job.pick(loose)
				var wrong := piece.duplicate()
				wrong.spawn += 1
				check(not job.charges.can_mount(wrong),"A stale fragment birth ID must not resolve")
				await use_charge(loose,true)
				await wait_for(.85)
				await snapshot("rubble-broken")
				check(pile.recovered>split_before and pile.pieces.size()>=count,"Breaking a fragment returns daughter pieces")
				check(job.cleanup>earned and job.cleanup-earned==(pile.recovered-split_before)*40,"Only real follow-up splits pay")
		var p := Driver.surface_near(job,game.cam.unproject_position(Vector3(aims[i].x,aims[i].y,-10.31)))
		if not p.is_finite(): continue
		await use_charge(p)
		await wait_for(1.2 if i==0 else 5.7 if i==1 else 2.)
		await snapshot("hit"+str(i+1))
		if i==0:
			check(job.cash>0 and not job.settling and job.state=="active" and game.tower.fixed,"First operation earns without ending the level")
	await _work_inwards()
	await _receipt(sheet)

func _work_inwards() -> void:
	for height: float in [5.3,10.,16.,22.,28.,34.]:
		for x: float in [-3.25,3.25,-9.75,9.75]:
			if job.settling or job.state!="active": return
			var p := Driver.surface_near(job,game.cam.unproject_position(Vector3(x,height,-2.6)))
			if not p.is_finite(): continue
			await use_charge(p,job.pick(p).has("piece_id"))
			await wait_for(2.)

# Reproduce the player's third click BETWEEN the two openings. The
# --two-sides route uses a different third point above the first opening.
func _center_gap() -> void:
	var view: Vector2 = root.get_visible_rect().size
	var points: Array[Vector2] = [Vector2(714,714),Vector2(866,692),Vector2(790,719)]
	# A pixel across the seam used to change a partial collapse into
	# a complete loss. Keep both sides of the aim snap in regression.
	var args := OS.get_cmdline_user_args()
	if "--gap-east" in args: points[0].x += 1.
	if "--gap-diagonal" in args: points[0] += Vector2.ONE
	var goal: int = job.JOBS[0].goal
	var intact: int = game.tower.fixed.units.size()
	# Observed in Rubble Trouble NY, first job, not production score targets.
	var reference: Array[int] = [220,430,500]
	var reference_goal: float = 1100.
	var income: Array[int] = []
	for i: int in points.size():
		var p: Vector2 = view*.5+(points[i]-Vector2(800,450))*(view.y/900.)
		move(p)
		await wait_for([.16,.17,.18][i])
		click(p)
		await wait_for([.2,.23,.2][i])
		check(job.charges.marked.size()==1,"One placement in the scanned opening")
		press(KEY_SPACE)
		await wait_for([2.3,2.4,1.45][i])
		await snapshot(["left","right","center-1.45s"][i])
		income.append(job.cash)
		check(job.uses==i+1 and job.state=="active" and not job.settling,"Still working after each opening")
		var progress: float = float(job.cash)/goal
		var expected: float = reference[i]/reference_goal
		check(job.concrete_cut.length_squared()>0. and job.cash>0 and job.cash<goal,"Local work pays while the structure remains")
		if i<2:
			check(game.tower.fixed and game.tower.fixed.units.size()==intact,"Both gaps still have support")
		print("GAP use=",i+1," net=",income[i]," delta=",income[i]-(income[i-1] if i else 0),
				" reference_pct=",snappedf(expected*100.,.1)," actual_pct=",snappedf(progress*100.,.1))
	var measured: Vector3 = Vector3(job.direct_volume,job.facade_area,job.core_area)
	await wait_for(3.1)
	await snapshot("center-4.55s")
	for i: int in 130:
		if not game.tower.falling() and not game.tower.impacts_pending(): break
		await wait_for(.1)
	await snapshot("center-rest")
	check(measured==Vector3(job.direct_volume,job.facade_area,job.core_area),"Secondary impacts cannot bill manual work")
	check(job.expenses==job.uses*job.Plan.CHARGE,"Every ignited charge has the same price")
	check(job.cash==job.balance_value(job.facade_area,job.concrete_cut,job.balance_work_m2,job.balance_total_m2)-job.expenses,"Settlement pays only measured work net of equipment")
	check(not game.tower.falling() and not game.tower.impacts_pending(),"Remainder comes to rest")
	check(job.state=="active" and job.uses==3 and game.tower.fixed and game.tower.fixed.units.size()*2>=intact,"Remainder still supports the next action")
	check_partial_fall(intact)
	game.set_process(false)
	game.set_physics_process(false)
	game.tower.set_physics_process(false)
	await game.fx.drain_for_exit()
	print("ARCADE_GAP passed=",not failed)
	quit(int(failed))

# Screen positions from an actual first playthrough. Compare two separate
# openings to working along the same wall, then continue on the remnants.
func _front_run(opposite: bool) -> void:
	var points := [Vector2(714,714),Vector2(674,618),Vector2(866,692),Vector2(790,718),Vector2(786,541)]
	if opposite:
		points[1] = Vector2(866,692)
		points[2] = Vector2(674,618)
	var view := root.get_visible_rect().size
	for i in points.size():
		if job.settling or job.state!="active": break
		var where := view*.5+(Vector2(points[i])-Vector2(800,450))*(view.y/900.)
		await use_charge(where)
		await wait_for(2.35)
		await snapshot("facade"+str(i+1))
		if i<3:
			check(job.uses==i+1 and job.cash>0 and job.cash<job.JOBS[0].goal,"Opening remains playable")
			check(game.tower.fixed and game.tower.fixed.units.size()>=46,"At least half of the office still carries load")
			check(game.tower.core_count>0 and game.tower.core_volume<=game.tower.cut_volume,"Opening did not release tangible material")
			check(game.tower.pile.pieces.size()>0,"Opening already lost its debris")
		if i==3:
			await wait_for(8.)
			await snapshot("front-rest")
	for i in 6:
		if job.settling or job.state!="active": break
		var target := visible_fragment()
		if not target.is_finite(): break
		await use_charge(target,true)
		await wait_for(1.4)
		await snapshot("cleanup"+str(i+1))
	await _work_inwards()

func _receipt(sheet: Control) -> void:
	await wait_for(2.)
	for i in 180:
		if not job.settling: break
		await wait_for(.1)
	await snapshot("stop")
	print("ARCADE_GROUND steps=",game.tower.ground_contacts," escaped=",game.tower.escaped_units)
	check(game.tower.escaped_units==0,"A retained unit went through the pavement")
	check(job.state=="won" and job.cash>=job.JOBS[0].goal and game.tower.cleared_bay_area>0.,"Reach the goal by dismantling actual bays")
	check(job.credited==job.cash+ceili(job.time)*10 and sheet.best[0]==job.credited,"Final time bonus recorded exactly once")
	if job.state=="won":
		var receipt: int = job.credited
		click(game.contract_hud._buttons.survey.get_global_rect().get_center())
		await wait_for(.35)
		var found := visible_fragment(false)
		check(found.is_finite() and game.contract_hud.is_surveying(),"Win retains the physical site")
		if found.is_finite():
			var before: int = game.tower.pile_hits
			click(found)
			await wait_for(.45)
			check(game.tower.pile_hits>before and job.credited==receipt and sheet.best[0]==receipt,"Still interactive, no repeat payment")
		await snapshot("survey")
		click(game.contract_hud._buttons.survey.get_global_rect().get_center())
		await wait_for(.42)
		press(KEY_SPACE)
		await wait_for(.64)
		check(job.stage==1 and job.cash==0 and job.tool==1 and game.tower.pile.pieces.is_empty(),"Advance clears the site and changes tool")
		await snapshot("next")
		press(KEY_ESCAPE)
		await wait_for(.2)
		check(sheet.is_visible_in_tree() and sheet.best[0]==receipt,"Return to the same stage selector")
	game.set_process(false)
	game.set_physics_process(false)
	game.tower.set_physics_process(false)
	await game.fx.drain_for_exit()
	print("ARCADE_RESULT passed=",not failed)
	quit(int(failed))
