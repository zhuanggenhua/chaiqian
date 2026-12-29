extends RefCounted
## The eight campaign invoices survive new tender batches. Both lines of
## business use the same equipment and pay only improvements on a replay.
const Plan = preload("res://office/site_plan.gd")
const SAVE := "user://shunchai-office-v1.json"
const VERSION := 4
const START := 1800
const JOBS := [
	{"title":"南街办公楼","goal":5100,"stock":[-1,0],"seconds":150},
	{"title":"只拆楼上","goal":1550,"stock":[3,3],"seconds":90},
	{"title":"钢球炮车","goal":4200,"stock":[0,0,-1],"seconds":150},
	{"title":"握手楼","goal":3600,"stock":[0,0,6],"seconds":95}
]
const VILLAGE := 3
const CLEARANCE := [0,67,0,85,85,85]
const SHOP_LABEL := "一楼店铺 · 勿拆"
const SHOP_FINE := 450
const TOOLS := [0,1,2,2]
const EQUIPMENT := ["局部爆破器","切割钻","钢球炮车"]
const RENT := [240,480,750]
const FACILITY_NAMES := ["调度室","分拣场"]
const FACILITY_COST := [1800,2000]
const FACILITY_AFTER := [0,2]
# Each row pays for acquisition, then two permanent upgrades.
const PRICES := [[800,950,1700],[1500,800,1300],[2800,1250,2100]]
const CLIENTS := ["南街资产处","旺铺管理处","城投设备科","榕安村股份社"]
const NOTES := [
	"会议室先拆。下午那场会就有理由取消了。",
	"楼可以没，楼下的店不能停。租约还有九年。",
	"钢球记得收回来，财务按固定资产入的账。",
	"只拆中间这栋。隔壁说连墙皮都算祖产。"
]
const QUIPS := ["楼拆完了，会议改线上了。","店保住了，房东说该涨租了。","钢球没丢，发票找不着了。","楼拆了，邻居群终于安静了。"]
const REWORK := ["请在原址复核一下已拆除的原址。","扣了店租，房东说还有物业费。","领导说再来一次，他刚才没录上。","邻居的报价单比咱们的合同还长。"]
const RUSH_NOTES := [
	"工期压缩了。开工仪式照常举行。",
	"楼下那家照相馆，还要给我们拍竣工照。",
	"客户点名要看反弹。说是上次没拍清楚。",
	"街坊都签字了。签的是旁边那两栋不拆。"
]
const RUSH_QUIPS := ["仪式刚剪完彩，竣工照也拍了。","竣工照已寄出，地址填的原址。","拍清楚了，客户说手机没点录制。","新门牌已经做好了，旧墙也算保住了。"]

var cash := START
var claims_paid := 0
var levels := [0,0,0]
var best := [0,0,0,0]
var invoices := [0,0,0,0,0,0,0,0]
var facilities := [false,false]
var signed_job := -1
var batch := 1
var archive := 0
var path := ""
var warning := ""
var _read_only := false

static func required_units(stage: int) -> int:
	return 10 if stage==4 else 12

func pending() -> int:
	var next := invoices.find(0)
	return next if next>=0 else invoices.size()-1

# Claims are debited once on impact. Retrying a contract never rolls them back.
# The rental option on every main job keeps a company with no cash playable.
func compensate(amount: int) -> int:
	var debit := clampi(amount,0,cash)
	if debit:
		cash -= debit
		claims_paid += debit
		_save()
	return debit

func available(index: int) -> bool:
	return index>=0 and index<=pending()

func rent(index: int) -> int:
	if index<0 or index>=invoices.size(): return 0
	var tool: int = TOOLS[mini(index,VILLAGE)]
	return RENT[tool] if levels[tool]==0 else 0

func invoice(index: int,score: int) -> Dictionary:
	# The site settles once the physical objective has actually passed.
	# Never charge rent in advance or reduce an already paid invoice.
	var bill := {"total":0,"credit":0,"extra":0,"rent":0,"gross":0}
	if not available(index) or score<=0: return bill
	var gross := score
	if index>=6:
		var budget: int = Plan.LIMITS[index-6]
		if score>budget: return bill
		gross = 4000+budget-score
	elif score<JOBS[mini(index,VILLAGE)].goal: return bill
	var extra := floori(gross*.1) if facilities[1] else 0
	var fee := rent(index)
	var total := gross+extra-fee
	var credit := maxi(0,total-int(invoices[index]))
	if credit>0:
		invoices[index] = total
		cash += credit
		_save()
	return {"total":total,"credit":credit,"extra":extra,"rent":fee,"gross":gross}

func build_block(id: int) -> String:
	if id<0 or id>=facilities.size(): return "无此设施"
	if facilities[id]: return "已启用"
	if invoices[FACILITY_AFTER[id]]==0: return "主线 %02d 验收后开放"%(FACILITY_AFTER[id]+1)
	if cash<FACILITY_COST[id]: return "资金不足"
	return ""

func build(id: int) -> bool:
	if not build_block(id).is_empty(): return false
	facilities[id] = true
	cash -= FACILITY_COST[id]
	_save()
	return true

func count_done() -> int:
	return JOBS.size()-best.count(0)

func unlocked(id: int) -> bool:
	return id>=0 and id<JOBS.size() and (id==0 or batch>1 or best[0]>0)

func current() -> int:
	if signed_job>=0: return signed_job
	var open := best.find(0)
	return open if open>=0 else 0

func terms(id: int) -> Dictionary:
	var spec: Dictionary = JOBS[id].duplicate(true)
	spec.seconds -= mini(batch-1,4)*10
	if id==0: spec.stock[0] = 8
	if id==2: spec.stock[2] = 14
	if id==VILLAGE: spec.stock[2] = 10
	if id==1: spec.stock[1] += maxi(0,levels[1]-1)
	return spec

func target(id: int) -> int:
	return [mini(batch+1,8),0,mini(batch,4),500][id]

func objective(id: int) -> String:
	match id:
		0: return "落物连锁 %d 次"%target(id)
		1: return "店铺零扣款"
		VILLAGE: return "邻损不超 ¥500"
		_: return "反弹破坏 %d 次"%target(id)

func premium(id: int) -> int:
	return int([600,450,800,1300][id])+mini(batch-1,4)*100

func blast_radius(level: int) -> float:
	return 5.45+.45*maxi(0,level-1)

func charge_seconds(level: int) -> float:
	return .94-.16*maxi(0,level-1)

func stat(id: int,level: int) -> String:
	match id:
		0: return "作用半径  %.2f m"%blast_radius(level)
		1: return "切割次数  %d 次"%(2+level)
		_: return "满蓄力  %.2f 秒"%charge_seconds(level)

func accept(id: int) -> bool:
	if not unlocked(id) or signed_job not in [-1,id]: return false
	signed_job = id
	_save()
	return true

func withdraw() -> void:
	signed_job = -1
	_save()

func price(id: int) -> int:
	return int(PRICES[id][levels[id]]) if levels[id]<3 else 0

func equipment_available(id: int) -> bool:
	return id>=0 and id<EQUIPMENT.size() and (invoices[0]>0 or unlocked(id))

func purchase_block(id: int) -> String:
	if not equipment_available(id): return "首单验收后开放"
	if levels[id]>=3: return "已升至最高等级"
	if cash<price(id): return "资金不足"
	# The original four tenders require owned equipment. Campaign sites
	# offer rentals, so their next job can always be played without cash.
	if invoices[0]==0 and levels[id]>0 and count_done()<JOBS.size():
		var reserve := 0
		for j in 3:
			if unlocked(j) and levels[j]==0: reserve += price(j)
		if cash-price(id)<reserve: return "需预留设备款 ¥%d"%reserve
	return ""

func buy(id: int) -> bool:
	if not purchase_block(id).is_empty(): return false
	cash -= price(id)
	levels[id] += 1
	_save()
	return true

func ready(id: int) -> bool:
	return unlocked(id) and signed_job==id and levels[TOOLS[id]]>0 and (id!=1 or levels[0]>0)

func settle(id: int,amount: int) -> int:
	if not ready(id) or amount<int(JOBS[id].goal): return 0
	var credit := maxi(0,amount-int(best[id]))
	cash += credit
	best[id] += credit
	signed_job = -1
	_save()
	return credit

func next_batch() -> bool:
	if count_done()!=JOBS.size() or signed_job>=0: return false
	for paid in best: archive += int(paid)
	best.fill(0)
	batch += 1
	_save()
	return true

func open(file_path: String) -> void:
	path = file_path
	if path.is_empty() or not FileAccess.file_exists(path): return
	var parser := JSON.new()
	if parser.parse(FileAccess.get_file_as_string(path))!=OK or not _restore(parser.data):
		_read_only = true
		warning = "存档无法读取，原件已保留。本次进度仅在内存中。"

func _valid_number(v: Variant,low: int,high: int) -> bool:
	return (v is int or v is float) and v>=low and v<=high and v==int(v)

func _restore(data: Variant) -> bool:
	if not data is Dictionary or not _valid_number(data.get("v"),1,VERSION): return false
	if not data.get("levels") is Array or data.levels.size()!=EQUIPMENT.size(): return false
	var legacy: bool = data.v==1
	if not data.get("best") is Array or data.best.size()!=(3 if legacy else JOBS.size()): return false
	if legacy: data.best.append(0)
	if not _valid_number(data.get("signed"),-1,2 if legacy else JOBS.size()-1) or not _valid_number(data.get("batch"),1,1000000) or not _valid_number(data.get("archive"),0,1000000000000): return false
	var balance := START+int(data.archive)
	var losses := 0
	if data.v>=4:
		if not _valid_number(data.get("claims_paid"),0,1100000000000): return false
		losses = int(data.claims_paid)
		balance -= losses
	# Older machines only know about the four tenders. Arcade high scores
	# are not money and are deliberately not imported into the company.
	var paid := [0,0,0,0,0,0,0,0]
	var built := [false,false]
	if data.v>=3:
		if not data.get("invoices") is Array or data.invoices.size()!=invoices.size(): return false
		if not data.get("facilities") is Array or data.facilities.size()!=facilities.size(): return false
		for i in paid.size():
			if not _valid_number(data.invoices[i],0,1000000): return false
			paid[i] = int(data.invoices[i])
			if paid[i]>0 and i>0 and paid[i-1]==0: return false
			balance += paid[i]
		for i in built.size():
			if not data.facilities[i] is bool: return false
			built[i] = data.facilities[i]
			if built[i]:
				if paid[FACILITY_AFTER[i]]==0: return false
				balance -= FACILITY_COST[i]
	for id in EQUIPMENT.size():
		if not _valid_number(data.levels[id],0,3): return false
		for tier in int(data.levels[id]): balance -= int(PRICES[id][tier])
	for id in JOBS.size():
		if not _valid_number(data.best[id],0,1000000): return false
		if data.best[id]>0 and (data.levels[TOOLS[id]]==0 or data.best[id]<JOBS[id].goal): return false
		balance += int(data.best[id])
	if balance<0: return false
	if data.batch==1 and data.best[0]==0:
		if data.signed>0: return false
		if paid[0]==0 and (data.levels[1]>0 or data.levels[2]>0): return false
	if data.batch>1 and data.levels.min()==0: return false
	for id in EQUIPMENT.size(): levels[id] = int(data.levels[id])
	for id in JOBS.size():
		best[id] = int(data.best[id])
	invoices = paid
	facilities = built
	cash = balance
	claims_paid = losses
	signed_job = int(data.signed)
	batch = int(data.batch)
	archive = int(data.archive)
	return true

func _save() -> void:
	if path.is_empty() or _read_only: return
	var tmp := path+".new"
	warning = "存档写入失败，退出后可能丢失进度。"
	var file := FileAccess.open(tmp,FileAccess.WRITE)
	if not file: return
	var record := {"v":VERSION,"levels":levels,"best":best,"signed":signed_job,"batch":batch,"archive":archive,
		"invoices":invoices,"facilities":facilities,"claims_paid":claims_paid}
	file.store_string(JSON.stringify(record))
	file.flush()
	var status := file.get_error()
	file.close()
	if status==OK and DirAccess.rename_absolute(ProjectSettings.globalize_path(tmp),ProjectSettings.globalize_path(path))==OK:
		warning = ""
