extends "res://tests/arcade_flow.gd"
## Compare equal opportunity budgets in the first office contract.
## --headless --path godot --fixed-fps 90 --script res://tests/strategy_probe.gd
## -- --no-mcp --strategy=repeat  (or spread / mixed) [--slots=8] [--watch=8]
## A skipped slot is free. Fired charges use the ordinary challenge tariff.
const ROUTES := {
	"repeat":[Vector2(-2,5.24)],
	"spread":[Vector2(-2,5.24),Vector2(-9.2,5.24),Vector2(3.25,5.24),Vector2(9.45,5.24)],
	"mixed":[Vector2(-2,5.24),Vector2(-9.2,5.24),Vector2(3.25,16),Vector2(9.45,22),
		Vector2(-3.25,12),Vector2(-9.45,22),Vector2(3.25,5.24),Vector2(9.45,12)]
}
const SLOT_TICKS := 225 # 2.5 s in game physics time, including the mounting step
var route := "repeat"
var slots := 8
var watch := 8.
var last_cash := 0
var mounted_at := Vector3.INF

func _ticks(n: int) -> void:
	for i in n: await physics_frame

# ImpactInput defers commands until the last hit-stop tick. Sending input
# during the stop and polling immediately miscounts a queued mount as a
# rejected click, then ignites two charges in the next slot.
func _ready_for_input() -> bool:
	for i in 45:
		if not paused and not game._hold_ticks: return job.state=="active" and not job.settling
		await physics_frame
	return false

func _eligible(hit: Dictionary,aim: Vector2) -> bool:
	if not hit.has("part") or not job.charges.can_mount(hit): return false
	if absf(hit.at.x-aim.x)>3.25 or absf(hit.at.y-aim.y)>3.: return false
	return true

# Same field of view and snap rules as the player. A hole can reveal a
# second member in depth, but never excuse hitting the next floor/bay.
func _pick_near(aim: Vector2) -> Vector2:
	var batch = game.tower.pick_batch()
	var bounds := root.get_visible_rect().grow(-12.)
	for depth in [-10.31,-2.6,5.2,10.31]:
		var target: Vector2 = game.cam.unproject_position(Vector3(aim.x,aim.y,depth))
		for radius in range(0,69,4):
			for axis: Vector2 in [Vector2.LEFT,Vector2.RIGHT,Vector2.UP,Vector2.DOWN,
					Vector2(.707,.707),Vector2(.707,-.707),Vector2(-.707,.707),Vector2(-.707,-.707)]:
				if radius==0 and axis!=Vector2.LEFT: continue
				var point := target+axis*radius
				if not bounds.has_point(point) or not _eligible(job.pick(point,batch),aim): continue
				if _eligible(job.pick(point),aim): return point
	return Vector2.INF

func _try_slot(aim: Vector2) -> String:
	mounted_at = Vector3.INF
	if job.charges.busy(): return "busy"
	if not await _ready_for_input(): return "busy"
	# Camera tracking and the idle view can move by a few pixels. Choose
	# the final surface on the click frame, after moving into the region.
	move(game.cam.unproject_position(Vector3(aim.x,aim.y,-10.31)))
	await _ticks(10)
	if not await _ready_for_input(): return "busy"
	var point := _pick_near(aim)
	if not point.is_finite(): return "no_visible_mount"
	var hit: Dictionary = job.pick(point)
	if not _eligible(hit,aim): return "moved"
	click(point)
	if job.charges.marked.is_empty(): return "rejected"
	check(job.charges.marked.size()==1 and job.charges.marked[0].get("id",-1)==hit.part.id,"Actual click changed target")
	mounted_at = hit.at
	await _ticks(12)
	if not await _ready_for_input():
		check(job.settling or job.state!="active","Input blocked for half a second with a live charge")
		return "closed"
	if job.charges.marked.is_empty(): return "lost"
	var before: int = job.uses
	press(KEY_SPACE)
	check(job.uses==before+1 and job.charges.marked.is_empty(),"One use per ignition")
	return "fired" if job.uses==before+1 else "lost"

func _report(n: int,result: String) -> void:
	var tower = game.tower
	var row := {"route":route,"slot":n,"result":result,"uses":job.uses,
		"expenses":job.expenses,"cash":job.cash,"delta":job.cash-last_cash,
		"credited":job.credited,"goal":job.JOBS[0].goal,"time":snappedf(job.time,.01),
		"state":job.state,"settling":job.settling,"falling":tower.falling(),
		"standing":tower.fixed.units.size() if tower.fixed else 0,"released":tower.releases,
		"cleared_m2":snappedf(tower.cleared_bay_area,.01),"direct_m3":snappedf(job.direct_volume,.01),
		"all_m3":snappedf(tower.cut_volume,.01),"pieces":tower.pile.pieces.size(),
		"retired_m2":snappedf(tower.retired_bay_area,.01),"advance_m2":snappedf(tower.metered_cut_area,.01),
		"old_tariff":job.opening_value(job.facade_area,job.concrete_cut,tower.retired_bay_area,job.cleanup),
		"cleanup":job.cleanup,"escaped":tower.escaped_units}
	check(tower.cleared_bay_area<=tower.retired_bay_area+tower.metered_cut_area+.01,
		"Cannot invoice more than the removed material")
	if mounted_at.is_finite() and result=="fired":
		row["xyz"] = [snappedf(mounted_at.x,.01),snappedf(mounted_at.y,.01),snappedf(mounted_at.z,.01)]
	print("STRATEGY ",JSON.stringify(row))
	last_cash = job.cash
	check(job.expenses==job.uses*job.Plan.CHARGE and job.paid-job.expenses==job.cash,"Only ignited charges cost money")
	check(job.uses<=n and tower.escaped_units==0,"Invalid budget or escaped unit")
	if job.state=="won": check(job.cash>=job.JOBS[0].goal and job.credited>=job.cash,"Unpaid win")

func _run() -> void:
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--strategy="): route = arg.trim_prefix("--strategy=")
		if arg.begins_with("--slots="): slots = arg.trim_prefix("--slots=").to_int()
		if arg.begins_with("--watch="): watch = arg.trim_prefix("--watch=").to_float()
	if route not in ROUTES or slots<1 or slots>32 or watch<0. or watch>60. or Engine.physics_ticks_per_second!=90:
		push_error("Expected repeat/spread/mixed, 1–32 slots, 0–60s watch, 90Hz")
		quit(1)
		return
	if DisplayServer.get_name()=="headless":
		root.size = Vector2i(1600,900)
		root.content_scale_mode = Window.CONTENT_SCALE_MODE_DISABLED
		await process_frame
	if change_scene_to_file(ProjectSettings.get_setting("application/run/main_scene"))!=OK:
		quit(1)
		return
	await scene_changed
	await wait_for(.52)
	game = current_scene
	job = game.order
	var sheet = game.desk.stages
	check(sheet.is_visible_in_tree() and game.firm.path.is_empty(),"Expected in-memory arcade")
	click(sheet.rows[0].get_global_rect().get_center())
	await wait_for(.46)
	click(sheet.launch.get_global_rect().get_center())
	await wait_for(.56)
	check(job.stage==0 and job.tool==0 and job.stock[0]==-1 and game.tower.individual_bays,"Expected first office contract")
	var aims: Array = ROUTES[route]
	var attempted := 0
	_report(0,"initial")
	for i in slots:
		if failed or job.state!="active" or job.settling: break
		var before: int = job.uses
		var start := Engine.get_physics_frames()
		var status := await _try_slot(aims[i%aims.size()])
		await _ticks(maxi(0,SLOT_TICKS-(Engine.get_physics_frames()-start)))
		check(job.uses==before+int(status=="fired"),"Deferred input changed the slot budget")
		attempted += 1
		_report(attempted,status)
	await _ticks(roundi(watch*90.))
	_report(attempted,"end")
	check(job.uses>0,"No valid ignition")
	game.set_process(false)
	game.set_physics_process(false)
	game.tower.set_physics_process(false)
	await game.fx.drain_for_exit()
	quit(int(failed))
