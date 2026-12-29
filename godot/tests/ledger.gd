extends SceneTree
const Firm = preload("res://office/firm.gd")
var failed := false
var checks := 0

func check(ok: bool,what: String) -> void:
	checks += 1
	if not ok:
		push_error(what)
		failed = true

func check_legacy(path: String) -> void:
	# A company saved by the three-contract release must not lose its signed job,
	# equipment, paid invoices or completed batches when the new site is added.
	var file := FileAccess.open(path,FileAccess.WRITE)
	file.store_string(JSON.stringify({"v":1,"levels":[2,2,1],"best":[5150,1550,4200],"signed":2,"batch":2,"archive":10850}))
	file.close()
	var company := Firm.new()
	company.open(path)
	check(company.warning.is_empty() and company.batch==2 and company.archive==10850,"Read three-contract save")
	check(company.ready(2) and company.levels==[2,2,1] and company.cash==16700,"Keep signed job, equipment and accrued cash")
	check(company.best==[5150,1550,4200,0] and company.count_done()==3,"Only village invoice is empty")
	company.withdraw()
	check(company.current()==3 and not company.next_batch(),"Legacy company still owes the village job")
	check(company.accept(3) and company.ready(3),"Legacy cannon works at the new site")
	var record: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(path))
	check(record.v==2 and record.best.size()==4,"Write upgraded record")
	var reopened := Firm.new()
	reopened.open(path)
	check(reopened.warning.is_empty() and reopened.ready(3) and reopened.cash==company.cash and reopened.best==company.best,"Restore village after migration")
	# Do not reinterpret a newer or malformed save as a valid older company.
	for version in [1,1.5,3]:
		record.v = version
		var invalid := JSON.stringify(record)
		file = FileAccess.open(path,FileAccess.WRITE)
		file.store_string(invalid)
		file.close()
		reopened = Firm.new()
		reopened.open(path)
		reopened.accept(0)
		check(not reopened.warning.is_empty() and FileAccess.get_file_as_string(path)==invalid,"Preserve incompatible save v%s"%version)

func _initialize() -> void:
	var folder := OS.get_environment("TEMP")
	if folder.is_empty(): folder = OS.get_environment("TMPDIR")
	if folder.is_empty(): folder = "/tmp"
	var path := folder.path_join("shunchai-%d-%d.json"%[OS.get_process_id(),Time.get_ticks_usec()])
	var company := Firm.new()
	company.open(path)
	check(not company.accept(1) and not company.accept(3) and not company.buy(2),"Locked orders")
	check(company.accept(0) and not company.ready(0),"Must equip the first job")
	check(company.buy(0) and company.ready(0) and company.cash==1000,"First purchase")
	var restored := Firm.new()
	restored.open(path)
	check(restored.ready(0) and restored.cash==1000 and restored.warning=="","Resume after restart")
	company = restored
	check(company.settle(0,5099)==0 and company.signed_job==0,"Reject invalid invoice")
	check(company.settle(0,5100)==5100 and company.cash==6100,"First payment")
	check(company.accept(3) and not company.ready(3) and company.settle(3,3600)==0,"Village needs a cannon")
	company.withdraw()
	check(company.settle(0,5100)==0 and company.cash==6100,"Idempotence")
	check(company.accept(0) and company.settle(0,5150)==50 and company.cash==6150,"Replay credit")
	check(company.accept(1) and not company.accept(2),"Exclusive tender")
	company.withdraw()
	check(company.buy(0) and not company.buy(0),"Protect working capital")
	check(company.accept(1) and company.buy(1) and company.ready(1),"Drill acquired")
	check(company.buy(1) and company.terms(1).stock==[3,4],"Drill upgrade")
	check(company.settle(1,1550)==1550 and not company.next_batch(),"Finish two")
	check(company.accept(2) and company.buy(2) and company.ready(2),"Cannon acquired")
	check(company.settle(2,4200)==4200 and not company.next_batch() and company.current()==3,"Three invoices cannot advance the batch")
	var before := company.cash
	check(company.accept(3) and company.ready(3) and company.cash==before,"Village shares the cannon at no cost")
	check(company.terms(3).stock==[0,0,10] and company.terms(2).stock==[0,0,14] and company.terms(0).stock==[8,0],"Independent ammunition limits")
	check(company.settle(3,3599)==0 and company.ready(3) and company.cash==before,"Deduct damages before acceptance")
	check(company.settle(3,3600)==3600 and company.cash==before+3600 and company.count_done()==4,"Fourth invoice")
	check(company.next_batch() and company.batch==2 and company.archive==14500,"Archive all four invoices")
	check(company.best==[0,0,0,0] and company.cash==before+3600 and company.levels==[2,2,1],"Reset invoices, retain assets")
	check(company.count_done()==0 and company.terms(1).seconds==80 and company.unlocked(2) and company.unlocked(3) and company.terms(3).seconds==85,"New batch")
	check(company.buy(2) and company.buy(2) and not company.buy(2),"Maximum tier")
	check(company.accept(3) and company.ready(3) and company.terms(3).stock==[0,0,10],"Village available first on repeat batch")
	restored = Firm.new()
	restored.open(path)
	check(restored.cash==company.cash and restored.batch==2 and restored.levels==[2,2,3] and restored.ready(3) and restored.warning=="","Restore batch, levels and village")
	check_legacy(path)
	var bad := FileAccess.open(path,FileAccess.WRITE)
	bad.store_string("{")
	bad.close()
	restored = Firm.new()
	restored.open(path)
	restored.accept(0)
	check(not restored.warning.is_empty() and FileAccess.get_file_as_string(path)=="{","Retain damaged file")
	DirAccess.remove_absolute(path)
	print("LEDGER checks=",checks," failed=",failed)
	quit(int(failed))
