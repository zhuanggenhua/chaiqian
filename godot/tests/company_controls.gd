extends SceneTree
## The headless fixture uses the same company buttons and viewport as F5.
var game
var check_count := 0
var failures := 0

func _initialize() -> void:
	call_deferred("_test")

func check(ok: bool,caption: String) -> void:
	check_count += 1
	if not ok:
		push_error(caption)
		failures += 1

func tap(control: Button) -> void:
	check(control.is_visible_in_tree() and not control.disabled,"Unavailable button "+str(control.name))
	if not control.is_visible_in_tree(): return
	var p := control.get_global_rect().get_center()
	var hover := InputEventMouseMotion.new()
	hover.position = p
	hover.global_position = p
	root.push_input(hover,true)
	for down in [true,false]:
		var ev := InputEventMouseButton.new()
		ev.button_index = MOUSE_BUTTON_LEFT
		ev.position = p
		ev.global_position = p
		ev.pressed = down
		root.push_input(ev,true)

func _test() -> void:
	if change_scene_to_file(ProjectSettings.get_setting("application/run/main_scene"))!=OK:
		quit(1)
		return
	await scene_changed
	await process_frame
	game = current_scene
	var firm = game.firm
	var desk = game.desk
	var ui = game.contract_hud._buttons
	var btn = desk.buttons
	tap(desk.stages.company)
	check(desk.visible and firm.path.is_empty(),"Test starts in an isolated company")
	if not firm.path.is_empty():
		quit(1)
		return
	tap(btn.row3)
	check(desk.selected==3 and not btn.sign.visible and not btn.batch.visible,"Village locked until first invoice")
	tap(btn.row2)
	check(not btn.sign.visible and not btn.buy.visible,"Locked contract")
	tap(btn.practice)
	check(not game.order.career and game.order.job==2,"Practice before purchase")
	tap(ui.desk)
	await process_frame
	check(firm.signed_job==-1 and firm.cash==1800,"No practice income")
	tap(btn.sign)
	tap(btn.buy)
	tap(btn.jobs)
	tap(btn.cancel)
	check(firm.signed_job==-1 and firm.cash==1000 and firm.levels[0]==1,"Withdrawal keeps equipment")
	tap(btn.sign)
	tap(btn.start)
	tap(ui.slow)
	check(game.slow and game.order.active,"Slow construction")
	tap(ui.desk)
	await process_frame
	check(desk.visible and firm.ready(0) and not game.slow and Engine.time_scale==1.,"Return from site")
	tap(btn.start)
	check(game.order.career and game.order.stock==[8,0] and not game.order.started,"Re-enter signed order")
	game.order.started = true
	game.order.time = .001
	for i in 6: await process_frame
	check(game.order.state=="lost" and firm.ready(0) and firm.cash==1000,"Failure does not pay or lose equipment")
	tap(ui.retry)
	check(game.order.state=="active" and game.order.career,"Retry still requires a signed order")
	tap(ui.desk)
	await process_frame
	# Seed only completed invoices here. Full construction is covered by --career-test.
	check(firm.settle(0,9000)==9000,"Initial invoice")
	tap(btn.jobs)
	tap(btn.sign)
	tap(btn.buy)
	tap(btn.buy)
	tap(btn.start)
	check(game.order.job==1 and game.order.stock==[3,4],"Purchased extra drill applied")
	tap(ui.desk)
	await process_frame
	check(firm.settle(1,2400)==2400,"Second invoice")
	tap(btn.jobs)
	tap(btn.row3)
	tap(btn.sign)
	check(firm.signed_job==3 and desk.shop and desk.selected==2 and not btn.row3.visible and not btn.start.visible,"Village sends the buyer to the cannon")
	var balance: int = firm.cash
	tap(btn.buy)
	check(firm.cash==balance-2800 and firm.ready(3) and btn.start.visible,"One cannon purchase for both contracts")
	tap(btn.jobs)
	tap(btn.cancel)
	tap(btn.row2)
	tap(btn.sign)
	check(btn.start.visible and firm.ready(2) and firm.cash==balance-2800,"Cannon contract reuses village equipment")
	tap(btn.buy)
	tap(btn.start)
	check(game.order.job==2 and is_equal_approx(game.cannon.charge_seconds,.78),"Purchased motor applied")
	tap(ui.desk)
	await process_frame
	tap(btn.practice)
	check(game.order.job==2 and not game.order.career and is_equal_approx(game.cannon.charge_seconds,.94),"Practice uses stock motor")
	tap(ui.desk)
	await process_frame
	check(firm.settle(2,4200)==4200,"Third invoice")
	tap(btn.jobs)
	check(desk.selected==3 and not btn.batch.visible and btn.sign.visible,"Fourth invoice required")
	balance = firm.cash
	tap(btn.sign)
	check(firm.ready(3) and desk.selected==2 and firm.cash==balance,"Return to village with upgraded cannon")
	tap(btn.start)
	check(game.order.job==3 and game.order.career and game.order.stock==[0,0,10] and is_equal_approx(game.cannon.charge_seconds,.78),"Village uses upgraded motor and ten rounds")
	tap(ui.desk)
	await process_frame
	check(firm.settle(3,3600)==3600 and firm.count_done()==4,"Fourth invoice")
	tap(btn.jobs)
	tap(btn.batch)
	check(firm.batch==2 and firm.count_done()==0 and firm.cash==balance+3600 and firm.levels==[1,2,2],"Keep funds and equipment across batches")
	tap(btn.row3)
	check(btn.sign.visible and not btn.batch.visible,"Village stays unlocked in new batch")
	print("COMPANY_CONTROLS checks=",check_count," failures=",failures)
	quit(int(failures!=0))
