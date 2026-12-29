extends RefCounted
## Persistent invoices belong to a tender batch. A replay can improve one invoice,
## but only moving to a new batch creates new payable contracts.
const SAVE := "user://shunchai-office-v1.json"
const START := 1800
const JOBS := [
	{"title":"南街办公楼","goal":5100,"stock":[-1,0],"seconds":150},
	{"title":"沿街保留区","goal":1550,"stock":[3,3],"seconds":90},
	{"title":"钢球炮车","goal":4200,"stock":[0,0,-1],"seconds":150},
	{"title":"握手楼","goal":3600,"stock":[0,0,6],"seconds":95}
]
const VILLAGE := 3
const TOOLS := [0,1,2,2]
const EQUIPMENT := ["局部爆破器","切割钻","钢球炮车"]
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
var levels := [0,0,0]
var best := [0,0,0,0]
var signed_job := -1
var batch := 1
var archive := 0
var path := ""
var warning := ""
var _read_only := false

static func required_units(stage: int) -> int:
	return 10 if stage==4 else 12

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
		1: return "保留区零扣款"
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

func purchase_block(id: int) -> String:
	if not unlocked(id): return "先验收南街办公楼"
	if levels[id]>=3: return "已升至最高等级"
	if cash<price(id): return "资金不足"
	# Protect outstanding equipment orders even if the next job barely passes.
	if levels[id]>0 and count_done()<JOBS.size():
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
	for invoice in best: archive += int(invoice)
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
	if not data is Dictionary or not _valid_number(data.get("v"),1,2): return false
	if not data.get("levels") is Array or data.levels.size()!=EQUIPMENT.size(): return false
	var legacy: bool = data.v==1
	if not data.get("best") is Array or data.best.size()!=(3 if legacy else JOBS.size()): return false
	if legacy: data.best.append(0)
	if not _valid_number(data.get("signed"),-1,2 if legacy else JOBS.size()-1) or not _valid_number(data.get("batch"),1,1000000) or not _valid_number(data.get("archive"),0,1000000000000): return false
	var balance := START+int(data.archive)
	for id in EQUIPMENT.size():
		if not _valid_number(data.levels[id],0,3): return false
		for tier in int(data.levels[id]): balance -= int(PRICES[id][tier])
	for id in JOBS.size():
		if not _valid_number(data.best[id],0,1000000): return false
		if data.best[id]>0 and (data.levels[TOOLS[id]]==0 or data.best[id]<JOBS[id].goal): return false
		balance += int(data.best[id])
	if balance<0: return false
	if data.batch==1 and data.best[0]==0 and (data.signed>0 or data.levels[1]>0 or data.levels[2]>0): return false
	if data.batch>1 and data.levels.min()==0: return false
	for id in EQUIPMENT.size(): levels[id] = int(data.levels[id])
	for id in JOBS.size():
		best[id] = int(data.best[id])
	cash = balance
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
	var record := {"v":2,"levels":levels,"best":best,"signed":signed_job,"batch":batch,"archive":archive}
	file.store_string(JSON.stringify(record))
	file.flush()
	var status := file.get_error()
	file.close()
	if status==OK and DirAccess.rename_absolute(ProjectSettings.globalize_path(tmp),ProjectSettings.globalize_path(path))==OK:
		warning = ""
