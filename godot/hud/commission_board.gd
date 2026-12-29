extends RefCounted
## A site brief and a parts counter over the same live scene. Buttons belong to
## the selector: their actual hit rectangles are also the drawing rectangles.
const Firm = preload("res://office/firm.gd")
const Plate = preload("res://office/equipment_plate.gd")
const Plan = preload("res://office/site_plan.gd")
const TITLES := ["地铁口腾地","老街加固","公交场站","打通消防巷","高架匝道","社区食堂","厂区改造","天井采光"]
const CLIENTS := ["南街轨道建设处","南街商户联会","公交三公司","榕安里居委会","市路桥公司","榕安街道办","东港冷链园","西巷业主委员会"]
const BRIEFS := [
	"地铁新出口要占用旧办公楼的地块。清出场地，拆下的混凝土按量结算。",
	"沿街铺面照常营业。只拆上层，别碰一楼的红框。",
	"公交车没地方过夜。用钢球炮车拆掉旧楼，腾出停车场。",
	"巷子太窄，消防车开不进来。拆中间那栋，碰坏两侧民宅要赔。",
	"高架匝道从这里穿过。路桥公司要求试验反弹工法，打到楼体才算。",
	"拆掉危楼建社区食堂。街坊同意借道，前提是邻楼赔款不超过五百。",
	"冷库缺一个装卸口。拆掉临街车间，钢架和卷帘门会把钢球弹回来。",
	"院子中间的加盖挡住了日照。四面是住户，只能从天井上方进球。"
]
const WORK := [
	"点楼体装炸弹。楼板破损或落稳后计价。",
	"拆上层 %d%%，伤到底商每次扣 ¥450。",
	"按住蓄力，松开发射。楼板落稳也计价。",
	"拆除 %d%%，扣除邻损后验收。",
	"拆除 %d%%，至少两发反弹破坏。",
	"拆除 %d%%，邻损不超 ¥500。",
	"拆除 %d 个分区，可撤回布置重做。",
	"拆除 %d 个分区，必须高抛入井命中。"
]
const DARK := Color("#122528fa")
const INK := Color("#192b2b")
const PAPER := Color("#fff8e8")
const MUTED := Color("#b1c3c2")
const PRINT := Color("#52615c")
const DIM := Color("#304448")
const GREEN := Color("#80edc3")
const PAID := Color("#137555")
const HOT := Color("#ffa16c")
const WARN := Color("#a13e25")
const RIGHT := HORIZONTAL_ALIGNMENT_RIGHT
const MID := HORIZONTAL_ALIGNMENT_CENTER
var notice := ""
var site: Control
var firm: Firm
var top := 0.
var left := 0.
var right := 0.
var tool := 0
var detail := StyleBoxFlat.new()

func setup(control: Control,ledger: Firm) -> void:
	site = control
	firm = ledger
	detail.bg_color = DARK
	detail.shadow_color = Color("#0b181d40")
	detail.shadow_size = 15
	detail.shadow_offset = Vector2(0,6)
	detail.set_corner_radius_all(9)

func item_name(id: int) -> String:
	return Firm.EQUIPMENT[id] if id<3 else Firm.FACILITY_NAMES[id-3]

func _place(b: Button,r: Rect2,label: String,locked := false) -> void:
	b.position = r.position
	b.size = r.size
	b.accessibility_name = label
	b.disabled = locked
	b.mouse_default_cursor_shape = Control.CURSOR_ARROW if locked else Control.CURSOR_POINTING_HAND

func money(amount: int) -> String:
	return site.owner_desk._money(amount)

func _blocked(id: int) -> String:
	return firm.purchase_block(id) if id<3 else firm.build_block(id-3)

func price(id: int) -> int:
	return firm.price(id) if id<3 else Firm.FACILITY_COST[id-3]

func layout() -> void:
	var w := site.size.x
	var h := site.size.y
	left = maxf(36.,floorf((w-1800)*.5))
	right = w-left-512
	top = roundf((h-900)*.5)+110
	var i: int = site.selected
	tool = Firm.TOOLS[mini(i,3)]
	_place(site.company,Rect2(500,0,146,76),"专项合同")
	_place(site.arcade_btn,Rect2(646,0,146,76),"自由挑战")
	_place(site.base_btn,Rect2(500 if site.shopping else 792,0,150,76),"公司基地")
	_place(site.visit_btn,Rect2(w-left-140,top,140,44),"看建成后")
	_place(site.shop_btn,Rect2(304,0,196,76),"返回委托" if site.shopping else "设备与设施")
	if site.shopping:
		for k in site.goods.size():
			_place(site.goods[k],Rect2(left+14,top+69+105*k+(41 if k>=3 else 0),328,94),item_name(k))
		var id: int = site.product
		var reason := _blocked(id)
		var title := "建设" if id>=3 else ("购入" if firm.levels[id]==0 else "升级")
		_place(site.back_btn,Rect2(left+14,top+650,328,54),"返回委托")
		_place(site.buy_btn,Rect2(w-left-270,h-105,248,62),reason if reason else title+"   "+money(price(id)),not reason.is_empty())
		return
	var step: float = (w-2*left+6.)/site.rows.size()
	for n in site.rows.size():
		_place(site.rows[n],Rect2(left+floorf(n*step),h-104,floorf(step)-6,76),"%02d  %s"%[n+1,site.NAMES[n]])
	var lock := not firm.available(i)
	var text := "查看专项合同" if site.complete else ("重新施工" if firm.invoices[i]>0 else ("接单布置" if i>=6 else "接单开工"))
	if not site.complete and firm.invoices[i]==0 and firm.rent(i)>0: text = "租用并布置" if i>=6 else "租用并开工"
	if site.owner_desk.game.renewal.needs_coordination(i): text = "先与住户协调"
	if lock: text = "先验收第 %02d 单"%i
	_place(site.launch,Rect2(left+25,top+555,414,60),text,lock)
	_place(site.quote,Rect2(left+26,top+393,412,86),"查看"+item_name(tool))

func _rect(x: float,y: float,w: float,h: float,c: Color) -> void:
	site.draw_rect(Rect2(x,y,w,h),c)

func _t(value: String,x: float,y: float,px: int,c: Color,w: float,face:=1,align:=HORIZONTAL_ALIGNMENT_LEFT) -> void:
	site._txt(value,x,top+y,px,c,w,face,align)

func _line(x: float,y: float,w: float,c: Color) -> void:
	_rect(x,top+y,w,1,c)

func _btn(b: Button) -> void:
	var r := b.get_rect()
	if b==site.visit_btn:
		site.draw_rect(r,DIM if b.is_hovered() else DARK)
		site._txt(b.accessibility_name,r.position.x,r.get_center().y,17,GREEN if b.is_hovered() else PAPER,r.size.x,1,MID)
		return
	var bg := DIM if b.disabled else (GREEN if b.is_hovered() else HOT)
	if b.button_pressed: bg = bg.darkened(.15)
	site.draw_rect(r,bg)
	site._txt(b.accessibility_name,r.position.x,r.get_center().y,22,MUTED if b.disabled else INK,r.size.x,1,MID)

func _stripe(x: float,y: float) -> void:
	for k in 3:
		var p := Vector2(x+k*15,y)
		site.draw_colored_polygon([p,p+Vector2(10,0),p+Vector2(0,28),p+Vector2(-10,28)],HOT)

func paint() -> void:
	var w := site.size.x
	_rect(0,0,w,76,DARK)
	_stripe(46,24)
	site._txt("顺拆工程",103,38,30,PAPER,161)
	_rect(273,22,1,32,PRINT)
	for b: Button in [site.shop_btn,site.company,site.arcade_btn,site.base_btn]:
		if not b.visible: continue
		var r := b.get_rect()
		var accent: bool = b==site.shop_btn
		if b.is_hovered(): site.draw_rect(r,DIM)
		site._txt(("‹   " if site.shopping and accent else "")+b.accessibility_name,r.position.x,38,19,HOT if accent else PAPER,r.size.x,1,MID)
		if accent and site.shopping: _rect(r.position.x+24,72,r.size.x-48,4,HOT)
	var perks := ""
	if firm.facilities[0]: perks = "调度  +15 秒"
	if firm.facilities[1]: perks += "      分拣  +10%"
	if w>=1480 or site.shopping:
		site._txt(perks,950 if not site.shopping else 710,38,17,GREEN,w-(1280 if not site.shopping else 1040),1,RIGHT)
	_rect(w-302,22,1,32,PRINT)
	site._txt("可用资金",w-274,38,17,MUTED,90)
	site._txt(money(firm.cash),w-193,38,30,GREEN,156,2,RIGHT)
	if site.shopping:
		_shop()
	else:
		site.draw_style_box(detail,Rect2(left,top,464,640))
		if site.complete: _closeout()
		else: _brief()
		_btn(site.launch)
		if site.visit_btn.visible: _btn(site.visit_btn)
		_route()
	if firm.warning:
		site.draw_style_box(detail,Rect2(w-566,top,525,52))
		_t(firm.warning,w-548,26,17,HOT,500)

func _route() -> void:
	var y := site.size.y-104
	_rect(0,y-20,site.size.x,124,Color("#0e1a20db"))
	for i in site.rows.size():
		var b: Button = site.rows[i]
		var r := b.get_rect()
		var x := r.position.x
		var on: bool = i==site.selected and not site.complete
		var done: bool = firm.invoices[i]>0
		var active := firm.available(i)
		var fg := INK if on else (PAPER if active else MUTED)
		site.draw_rect(r,PAPER if on else (DIM.lightened(.11) if b.is_hovered() else (DIM if active else Color("#203134"))))
		_rect(x,y,r.size.x,4,PAID if done and on else (GREEN if done else (HOT if active else PRINT)))
		site._txt("%02d"%(i+1),x+14,y+40,23,PAID if on else (GREEN if done else fg),38,2)
		site._txt(site.NAMES[i],x+54,y+40,19,fg,r.size.x-84)
		var pos := Vector2(r.end.x-20,y+39)
		if done:
			site.draw_polyline([pos+Vector2(-7,0),pos+Vector2(-2,5),pos+Vector2(7,-6)],PAID if on else GREEN,2.6,true)
		elif not active:
			site.draw_arc(pos-Vector2(0,2),5.,PI,TAU,12,fg,1.8,true)
			site.draw_rect(Rect2(pos-Vector2(7,2),Vector2(14,10)),fg)

func _brief() -> void:
	var i: int = site.selected
	var spec: Dictionary = site.terms(i)
	var x := left+26
	var done: bool = firm.invoices[i]>0
	var locked := not firm.available(i)
	if i==1: site.owner_desk.draw_protection(site)
	_t("街区更新   /   %02d 号委托"%(i+1),x,38,18,HOT,269)
	_t("已交付" if done else ("待开放" if locked else "可接单"),x+280,38,17,MUTED if locked else GREEN,132,1,RIGHT)
	_rect(left,top+75,464,295,PAPER)
	_t(TITLES[i],x,117,34,INK,218)
	_t(CLIENTS[i],x+218,120,18,PRINT,194,0,RIGHT)
	var lines: PackedStringArray = BRIEFS[i].split("。",true,1)
	_t(lines[0]+"。",x,167,19,INK,412,0)
	_t(lines[1],x,197,19,INK,412,0)
	_line(x,225,412,Color("#cccebf"))
	_t("施工预算" if i>=6 else "验收净收入",x,253,16,PRINT,150)
	_t(money(spec.goal),x,292,33,INK,185,2)
	_t("施工时限",x+232,253,16,PRINT,153)
	var seconds := int(spec.seconds)+(15 if firm.facilities[0] else 0)
	_t("%02d:%02d"%[floori(seconds/60.),seconds%60],x+232,292,33,INK,154,2)
	var task: String = WORK[i]
	if i>=6: task = task%Plan.TARGETS[i-6]
	elif i not in [0,2]: task = task%Firm.CLEARANCE[i]
	_t(task,x,338,18,WARN if i in [1,5] else PAID,412)
	var b: Button = site.quote
	site.draw_rect(b.get_rect(),DIM.lightened(.1) if b.is_hovered() else DIM)
	Plate.paint(site,tool,Rect2(x+7,top+404,115,64))
	var fee := firm.rent(i)
	var status := "租金 "+money(fee)+"  ·  验收时扣" if fee else "自有  Lv.%d    免租"%firm.levels[tool]
	_t(Firm.EQUIPMENT[tool],x+136,418,21,PAPER,170)
	_t(status,x+136,454,16,MUTED,212,0)
	_t("购置 "+money(price(tool))+"  ›" if fee else "管理  ›",x+271,418,16,HOT,124,1,RIGHT)
	var notes := "每剩 1 秒奖 ¥10"
	if i>=6: notes = "底款 ¥4,000，节省的预算归公司"
	elif i==1: notes = "切割 %d 次，现场另配 3 枚炸弹"%(3+maxi(0,firm.levels[1]-1))
	elif i>=2:
		var balls := "钢球 %d 发"%spec.stock[2] if spec.stock[2]>0 else "钢球不限量"
		notes = balls+"，炸弹 %d 枚，每枚 ¥%d"%[spec.stock[0],Plan.CHARGE]
	if done: notes = "已结 "+money(firm.invoices[i])+"，重做只补差额"
	elif not locked and i in [1,3] and not firm.facilities[0 if i==1 else 1]:
		notes = "可建调度室  +15 秒   ·   切割 %d 次，炸弹 3 枚"%(3+maxi(0,firm.levels[1]-1)) if i==1 else "可建分拣场  +10%   ·   炸弹 4 枚，每枚 ¥110"
	_t(notes,x,517,17,GREEN if done or notes.begins_with("可建设") else MUTED,413,0)

func _closeout() -> void:
	var x := left+26
	_t("街区更新   /   竣工单",x,38,19,HOT,300)
	_t("08  /  08",x+272,38,20,GREEN,140,2,RIGHT)
	_rect(left,top+75,464,386,PAPER)
	_t("八处工地已交付",x,124,31,INK,412)
	_t("委托方已签收。重做任一单，结算只补差额。",x,174,17,PRINT,420,0)
	var total := 0
	for k in firm.invoices.size():
		total += int(firm.invoices[k])
		var sx := x+216*(k%2)
		var sy := 230.+floorf(k/2.)*57
		_line(sx,sy-28,196,Color("#c7ccbd"))
		_t(TITLES[k],sx,sy,17,INK,93)
		_t(money(firm.invoices[k]),sx+94,sy,18,PAID,102,2,RIGHT)
	_t("主线累计到账",x,507,19,MUTED,190)
	_t(money(total),x+180,507,32,GREEN,232,2,RIGHT)

func _shop() -> void:
	# The world behind the counter is the live depot. Keep the asset's
	# silhouette, mechanical joints and neighbouring equipment unobstructed.
	var id: int = site.product
	site.draw_style_box(detail,Rect2(left,top,356,720))
	_t("施工设备",left+21,34,22,PAPER,205)
	_t("公司设施",left+21,396,21,PAPER,195)
	_t("主线生效",left+202,396,16,MUTED,130,0,RIGHT)
	for i in site.goods.size():
		var b: Button = site.goods[i]
		var r := b.get_rect()
		var x := r.position.x+17.
		var y := r.get_center().y-top
		var fg := INK if i==id else PAPER
		var help := PRINT if i==id else MUTED
		var state := ""
		if i<3:
			state = "自有  Lv.%d"%firm.levels[i] if firm.levels[i] else "未购置"
			if not firm.equipment_available(i): state = "待开放"
		else:
			state = "已建成" if firm.facilities[i-3] else ("可建设" if firm.invoices[Firm.FACILITY_AFTER[i-3]] else "待开放")
		site.draw_rect(r,PAPER if i==id else (DIM.lightened(.1) if b.is_hovered() else DIM))
		if i==id: _rect(r.position.x,r.position.y,5,r.size.y,HOT)
		_t(item_name(i),x,y-15,21,fg,182)
		_t(state,x+172,y-15,16,PAID if i==id else GREEN,122,1,RIGHT)
		var hint: String = ["定点拆除","沿线切割","远程破拆","工期  +15 秒","回款  +10%"][i]
		if i==tool: hint = "本单主设备"
		_t(hint,x,y+18,16,help,175,0)
		if price(i) and not (i>=3 and firm.facilities[i-3]):
			_t(money(price(i)),x+174,y+18,18,fg,120,2,RIGHT)
	_btn(site.back_btn)
	var x := left+380.
	var width := site.size.x-left-x
	var y := site.size.y-205.
	site.draw_style_box(detail,Rect2(x,y,width,184))
	var owned: bool = firm.facilities[id-3] if id>=3 else firm.levels[id]>0
	var headline := item_name(id)
	if id<3 and owned: headline += "   Lv.%d"%firm.levels[id]
	var desc := ""
	var hint := ""
	if id>=3:
		var secs: int = site.terms(site.selected).seconds
		desc = "清运排班，工期从 %d 秒延长到 %d 秒。"%[secs,secs+15] if id==3 else "回收钢料，每 ¥1,000 验收款多收 ¥100。"
		hint = "一次建设，主线长期生效" if id==3 else "累计验收款达 ¥20,000 回本"
	else:
		var level: int = firm.levels[id]
		var remaining := 0
		for n in firm.invoices.size():
			if Firm.TOOLS[mini(n,3)]==id and firm.invoices[n]==0: remaining += 1
		var delta := remaining*int(Firm.RENT[id])-price(id)
		if level:
			desc = firm.stat(id,level)
			if level<3: desc += "    →    "+firm.stat(id,level+1)
			hint = "自有设备免租，专项合同可用"
		else:
			desc = "租金 %s / 单，买断后可升级。"%money(Firm.RENT[id])
			hint = "主线还用 %d 单，%s省 %s。"%[remaining,"买断" if delta>0 else "租用",money(absi(delta))] if remaining else "可用于专项合同"
	var state := "已在基地" if owned else "基地预览"
	site._txt(headline,x+25,y+40,28,PAPER,width-340)
	site._txt(state,x+width-277,y+40,17,GREEN if owned else HOT,248,1,RIGHT)
	site._txt(desc,x+25,y+90,19,PAPER,width-325,0)
	site._txt(notice if notice else hint,x+25,y+137,17,GREEN if notice else MUTED,width-325,0)
	if not _blocked(id) or _blocked(id)=="资金不足":
		var diff := firm.cash-price(id)
		site._txt(("付款后  " if diff>=0 else "还差  ")+money(absi(diff)),x+width-277,y+77,17,GREEN if diff>=0 else HOT,248,1,RIGHT)
	_btn(site.buy_btn)
