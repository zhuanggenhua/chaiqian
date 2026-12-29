extends SceneTree
## Accounting only. The full site and Jolt routes are in stages.gd.
const Order = preload("res://office/work_order.gd")
const Structure = preload("res://office/structure.gd")
const Body = preload("res://office/contact_body.gd")

var errors := 0
var assertions := 0

func check(ok: bool, reason: String) -> void:
	assertions += 1
	if ok: return
	errors += 1
	push_error(reason)

func _initialize() -> void:
	var job := Order.new()
	var tw := Structure.new()
	job.game = {"tower":tw}
	job.stage = 0
	job.started = true
	var moving := Structure.Cluster.new()
	var body := Body.new()
	moving.body = body
	tw.clusters.append(moving)
	var u := Structure.Unit.new()
	u.buffered = true
	u.pending = true
	u.motion = Transform3D.IDENTITY
	moving.units.append(u)
	tw.units.append(u)
	for i in 2:
		var slab := Structure.Part.new()
		slab.pos = Vector3.UP*(20.+i*10.)
		slab.size = Vector3(5.,.25,4.+i*4.)
		tw.floors.append(slab)
		tw.unit_of.append(u)
		u.ids.append(i)
	job._start_balance_survey()
	check(job.balance_total_m2==60.,"Real plate areas")
	var cut := Vector2.ONE*1.e6
	check(Order.balance_value(1.e6,Vector2.ZERO,0.,60.)<=Order.JOBS[0].goal*.05,"Facade cap")
	check(Order.balance_value(1.e6,cut,0.,60.)<Order.JOBS[0].goal,"No full payment for cuts in a standing building")
	var initial := Order.balance_value(1.e6,cut,0.,60.)
	check(initial<=Order.JOBS[0].goal*.13,"Material prepayment must not overshadow clearance")
	check(Order.balance_value(1.e6,cut,1.,60.)>initial,"Every new cleared square metre pays during advance recovery")
	tw.floors[0].fraction = .75
	for i in 4: job._balance_survey()
	check(job.balance_work_m2==5. and job.balance_landed_m2==0.,"Only removed material counts above the debris bed")
	u.motion = Transform3D(Basis.IDENTITY,Vector3.DOWN*17.)
	body.sleeping = false
	body.bearing = false
	for i in 4: job._balance_survey()
	check(job.balance_work_m2==5.,"Free fall")
	body.bearing = true
	body.linear_velocity = Vector3.DOWN*5.
	for i in 4: job._balance_survey()
	check(job.balance_work_m2==5.,"Transient collision")
	body.linear_velocity = Vector3.ZERO
	job._balance_survey()
	body.bearing = false
	job._balance_survey()
	body.bearing = true
	job._balance_survey()
	check(job.balance_work_m2==5.,"Rocking support has not settled")
	for i in 4: job._balance_survey()
	check(job.balance_work_m2==20. and job.balance_landed_m2==20.,"Settled area replaces cut advance, high plate still hanging")
	tw.floors[0].alive = false
	for i in 4: job._balance_survey()
	check(job.balance_work_m2==20.,"A later secondary split cannot repay the same plate")
	tw.floors[1].alive = false
	job._balance_survey()
	check(job.balance_work_m2==60. and job.clearance==100,"Real destruction earns full cleared area")
	var full := Order.balance_value(1.e6,cut,job.balance_work_m2,job.balance_total_m2)
	check(full==Order.balance_value(0.,Vector2.ZERO,60.,60.),"Equal clearances pay equally for manual and chain damage")
	check(full==Order.OFFICE_BID,"No duplicate advance on a completed job")
	var half := Order.balance_value(0.,Vector2.ZERO,30.,60.)
	check(half==Order.CLEARANCE_BID and full>half,"Contract then salvage")
	check(half*2>full,"Marginal clearance becomes less profitable")
	var past := -1
	for step in 101:
		var price := Order.balance_value(1.e6,cut,step,100.)
		check(price>past and price<=full,"Increasing, bounded schedule")
		past = price
	body.free()
	tw.free()
	job.free()
	print("OFFICE_TARIFF checks=",assertions," errors=",errors)
	quit(int(errors>0))
