extends "res://tests/career.gd"
## In-memory company. Placement, shot and retry all use the real viewport.
var route := "middle"

func _run() -> void:
	gun = game.cannon
	await wait_for(.4)
	click(game.desk.stages.company.get_global_rect().get_center())
	await wait_for(.35)
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--route="): route = arg.trim_prefix("--route=")
	var firm = game.firm
	check(game.desk.visible and firm.path.is_empty(),"Expected isolated company")
	if failed:
		get_tree().quit(1)
		return
	# Only seed previous invoices. Use regular UI for every new transaction.
	firm.accept(0)
	firm.buy(0)
	firm.settle(0,6100)
	firm.accept(1)
	firm.buy(1)
	firm.settle(1,2300)
	firm.accept(2)
	firm.buy(2)
	firm.settle(2,5200)
	await wait_for(1.2)
	await office_click("row3")
	await take("01-village")
	await office_click("sign")
	await take("02-cannon")
	await office_click("start")
	check(job.job==3 and job.career and game.tower.village,"Village loaded")
	var balance: int = firm.cash
	await take("03-site")
	if route=="both":
		await run_route("wild")
		check(job.state=="lost" and job.fine>0 and job.credited==0 and firm.cash==balance,"Damage fails the contract")
		if failed:
			finish()
			return
		hud_click("retry")
		await wait_for(1.6 if showcase else .45)
		check(job.state=="active" and job.fine==0 and job.stock[2]==firm.terms(3).stock[2] and game.tower.neighbors.events.is_empty(),"Restore before retry")
		route = "middle"
	await run_route(route)
	check(job.state!="active" and game.feedback_count>0,"Receipt and impact feedback")
	if route=="middle": check(job.state=="won","Expected a controlled win")
	if route in ["wild","waste"]: check(job.state=="lost","Expected a failed inspection")
	check(game.tower.neighbors.total==job.fine and job.paid-job.fine==job.cash,"Net damage consistent")
	check(firm.cash==balance+job.credited,"Cash matches invoice")
	if job.state=="won":
		check(job._enough_removed() and job.cash>=job.JOBS[3].goal and firm.best[3]==job.credited,"Units and net")
		check(firm.count_done()==4 and job.credited==job.cash+job.reward+ceili(job.time)*10,"Receipt and ledger")
		hud_click("return")
		await wait_for(.9)
		await office_click("batch")
		await take("12-batch")
		check(firm.batch==2 and firm.count_done()==0 and firm.cash==balance+job.credited,"Next batch")
	finish()
