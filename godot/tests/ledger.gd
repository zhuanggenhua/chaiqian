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
	# JSON tables are decoded as floats. Check the raw shape here, then
	# verify the restored integer balances after opening the file again.
	check(record.v==Firm.VERSION and record.best.size()==4 and record.invoices.size()==8,"Write upgraded record")
	var reopened := Firm.new()
	reopened.open(path)
	check(reopened.warning.is_empty() and reopened.ready(3) and reopened.cash==company.cash and reopened.best==company.best,"Restore village after migration")
	check(reopened.invoices.count(0)==8 and reopened.facilities==[false,false],"Legacy company has no campaign payments")
	# The four-contract version allowed the cannon to be bought before
	# the drill. Neither an unpaid job nor these holes count as campaign wins.
	file = FileAccess.open(path,FileAccess.WRITE)
	file.store_string(JSON.stringify({"v":2,"levels":[2,0,1],"best":[5100,0,4200,3600],"signed":1,"batch":1,"archive":0}))
	file.close()
	company = Firm.new()
	company.open(path)
	check(company.warning.is_empty() and company.signed_job==1 and company.cash==10150,"Read v2 out-of-order invoices")
	check(company.pending()==0 and company.facilities==[false,false] and company.rent(0)==0,"v2 has no campaign income or facilities")
	check(company.invoice(0,5100).credit==5100 and company.signed_job==1,"Campaign settlement preserves the signed tender")
	reopened = Firm.new()
	reopened.open(path)
	check(reopened.cash==15250 and reopened.best==[5100,0,4200,3600] and reopened.pending()==1,"Reopen v2 migration with no double payment")
	check(reopened.signed_job==1 and not reopened.ready(1) and reopened.buy(1) and reopened.ready(1),"Continue signed tender after v2 migration")
	# Do not reinterpret a newer or malformed save as a valid older company.
	for version in [1,1.5,Firm.VERSION+1]:
		record.v = version
		check_invalid(path,record,"version %s"%version)
	record.v = Firm.VERSION
	record.invoices[1] = 1600
	check_invalid(path,record,"skipped campaign invoice")
	record.invoices[1] = 0
	record.facilities[1] = true
	check_invalid(path,record,"premature facility")
	record.facilities[1] = 1
	check_invalid(path,record,"non-boolean facility")
	record.erase("invoices")
	check_invalid(path,record,"missing campaign ledger")

func check_invalid(path: String,record: Dictionary,label: String) -> void:
	var invalid := JSON.stringify(record)
	var file := FileAccess.open(path,FileAccess.WRITE)
	file.store_string(invalid)
	file.close()
	var company := Firm.new()
	company.open(path)
	company.accept(0)
	company.invoice(0,5100)
	check(not company.warning.is_empty() and FileAccess.get_file_as_string(path)==invalid,"Preserve incompatible save: "+label)

func check_campaign(path: String) -> void:
	var company := Firm.new()
	company.path = path
	check(company.pending()==0 and company.available(0) and not company.available(1),"Only the first job opens")
	check(not company.available(-1) and not company.available(8),"Invalid stage never opens")
	check(not company.has_method("build") and not company.buy(1),"No advance purchases")
	check(company.equipment_available(0) and not company.equipment_available(2),"Only the first tool is sold initially")
	check(company.rent(0)==240 and company.rent(1)==480 and company.rent(7)==750,"Only primary equipment is rented")
	check(company.invoice(1,1800).credit==0 and company.invoice(0,5099).credit==0 and company.cash==Firm.START,"No skipped, short or prepaid invoices")
	var bill := company.invoice(0,5100)
	check(bill=={"gross":5100,"rent":240,"extra":0,"total":4860,"credit":4860} and company.cash==6660,"Rent deducted once")
	check(company.pending()==1 and not company.available(2) and company.count_done()==0,"Campaign advances independently")
	check(company.invoice(0,5100).credit==0 and company.cash==6660,"No repeat rent or payment")
	check(company.invoice(1,1550).credit==1070 and company.facilities==[false,false],"Rent drill without owning the blast tool")
	check(company.invoice(2,4200).credit==3450 and company.cash==11180,"Rent cannon for the third job")
	# Emulate a paid pre-removal save. Reopen with the real loader to
	# reconstruct both sunk costs without reintroducing construction.
	company.facilities = [true,true]
	company._save()
	company = Firm.new()
	company.open(path)
	check(company.warning.is_empty() and company.cash==7380 and company.facilities==[true,true],"Honour paid legacy facilities")
	bill = company.invoice(3,3609)
	check(bill.extra==360 and bill.rent==750 and bill.credit==3219,"Round down gross premium before rent")
	check(company.invoice(3,3600).credit==0 and company.invoices[3]==3219,"A worse replay cannot erase an invoice")
	for index in [4,5]:
		check(company.invoice(index,3600).credit==3210,"Advance through street challenges")
	check(company.invoice(6,1201).credit==0 and not company.available(7),"Reject over-budget plan")
	bill = company.invoice(6,1200)
	check(bill.gross==4000 and bill.credit==3650 and company.pending()==7,"Budget job gives contractor fee")
	bill = company.invoice(6,1001)
	check(bill.gross==4199 and bill.extra==419 and bill.total==3868 and bill.credit==218,"Cheaper plan pays only improved value")
	check(company.invoice(6,1150).credit==0 and company.invoice(7,1250).credit==3650,"Cost records prefer cheaper plans")
	check(company.pending()==7 and company.invoices.count(0)==0,"Complete campaign stays on final job")
	check(company.buy(2) and company.rent(7)==0 and company.invoice(7,1250).credit==750,"Owned cannon removes rent on replay")
	check(not company.unlocked(2) and company.equipment_available(2),"Main campaign purchases independent of old tender locks")
	var reopened := Firm.new()
	reopened.open(path)
	check(reopened.warning.is_empty() and reopened.invoices==company.invoices and reopened.pending()==7,"Campaign progress persists")
	check(reopened.cash==company.cash and reopened.facilities==[true,true] and reopened.levels==[0,0,1],"Reconstruct both building costs, cannon purchase and rent")
	check(reopened.invoice(7,1250).credit==0 and reopened.cash==company.cash,"Reload does not pay twice")
	check(reopened.buy(0) and reopened.buy(1),"Share purchased tools with tenders")
	for id in Firm.JOBS.size():
		check(reopened.accept(id) and reopened.settle(id,Firm.JOBS[id].goal)==Firm.JOBS[id].goal,"Specialist tender still payable")
	var balance := reopened.cash
	check(reopened.next_batch() and reopened.cash==balance and reopened.invoices==company.invoices,"Batch only archives the four specialist jobs")
	var final_company := Firm.new()
	final_company.open(path)
	check(final_company.cash==balance and final_company.batch==2 and final_company.invoices==company.invoices,"Retain campaign across archived batches")

func check_low_funds(path: String) -> void:
	var company := Firm.new()
	company.path = path
	check(company.buy(0) and company.rent(0)==0 and company.invoice(0,5100).credit==5100,"First machine may be owned")
	check(company.buy(0) and company.buy(0) and company.buy(2) and company.cash==650,"No mandatory reserve on rental route")
	check(not company.buy(1) and company.cash==650,"Reject unaffordable orders")
	check(company.available(1) and company.rent(1)==480 and company.invoice(1,1550).credit==1070,"Keep playing without drill purchase")
	var reopened := Firm.new()
	reopened.open(path)
	check(reopened.cash==1720 and reopened.pending()==2 and reopened.buy(1),"Recover purchasing power from a rented job")

func _initialize() -> void:
	var folder := OS.get_environment("TEMP")
	if folder.is_empty(): folder = OS.get_environment("TMPDIR")
	if folder.is_empty(): folder = "/tmp"
	var project := ProjectSettings.globalize_path("res://").simplify_path().trim_suffix("/").get_base_dir()
	if OS.get_name()=="Windows": project = project.replace("\\","/").to_lower()
	var output := folder.path_join("CodexTests/%s-%s/flow"%[project.get_file(),project.sha256_text().left(12)])
	if DirAccess.make_dir_recursive_absolute(output)!=OK:
		push_error("Cannot prepare ledger fixture directory")
		quit(1)
		return
	var path := output.path_join("ledger.json")
	var company := Firm.new()
	company.path = path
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
	var v3: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(path))
	v3.v = 3
	v3.erase("claims_paid")
	var legacy := Firm.new()
	check(legacy._restore(v3) and legacy.cash==company.cash and legacy.claims_paid==0,"v3 saves do not owe any claims")
	legacy.path = path
	var money := legacy.cash
	check(legacy.compensate(350)==350 and legacy.cash==money-350,"Physical contact debits the live account")
	var payout := Firm.new()
	payout.open(path)
	check(payout.cash==money-350 and payout.claims_paid==350 and payout.levels==company.levels,"Claim persists after reopening")
	check(payout.compensate(money)==money-350 and payout.cash==0 and payout.compensate(350)==0,"Account does not overdraw")
	check(payout.available(0) and payout.invoice(0,5100).credit>0,"A depleted firm can continue the main line")
	check_campaign(path)
	check_low_funds(path)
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
