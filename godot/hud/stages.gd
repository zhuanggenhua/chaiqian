extends Control
## Both selectors preview the actual site. Only commissions use company cash.
const Board = preload("res://hud/commission_board.gd")
const Plan = preload("res://office/site_plan.gd")
const Firm = preload("res://office/firm.gd")
const Plate = preload("res://office/equipment_plate.gd")
const SAVE := "user://shunchai-stages.cfg"
const NAMES := ["南街旧址","留下底商","空场试炮","握手楼","折返球","街坊公约","临街旧厂","天井内楼"]
const OUTCOMES := [
	"已交地。轨道建设处将另请施工队建地铁口。",
	"沿街铺面已交回商户，楼上改造队明早进场。",
	"已交地。公交公司接手建设停车场。",
	"榕安里打通了消防通道，隔壁送来一面锦旗。",
	"反弹作业通过验收，匝道施工队可以进场了。",
	"场地已移交街道办，社区食堂由街道筹建。",
	"厂区腾出了装卸位，冷链车不用再占道排队。",
	"内楼让出了采光井，老街最后一份委托已交付。"
]
const TASKS := [
	"让楼体失衡，借倒塌清场","拖动切割，避开红框",
	"按住蓄力，松开发射","限时拆除，避开邻楼",
	"拆除 %d 个分区，2 发造成反弹破坏","拆除 %d 个分区，邻损不超过 ¥500",
	"避开卷帘门反弹，拆除 %d 个分区","高抛入井命中，拆除 %d 个分区"
]
const EXTRA := 4
const LIGHT := Color("#fff9ee")
const INK := Color("#101e23")
const MINT := Color("#74f2cd")
const HOT := Color("#ff8757")
const DIM := Color("#b4c7cb")
var owner_desk
var selected := 0
var rows: Array[Button] = []
var launch := Button.new()
var company := Button.new()
var arcade_btn := Button.new()
var shop_btn := Button.new()
var goods: Array[Button] = []
var buy_btn := Button.new()
var back_btn := Button.new()
var quote := Button.new()
var base_btn := Button.new()
var visit_btn := Button.new()
var campaign := true
var shopping := false
var complete := false
var product := 0
var board := Board.new()
var _return_order := 0
var _practice_order := 0
var best := [0,0,0,0,0,0,0,0]
var _path := ""
var _paper := StyleBoxFlat.new()

static func terms(index: int) -> Dictionary:
	var spec: Dictionary = Firm.JOBS[mini(3,index)].duplicate(true)
	spec.title = NAMES[index]
	if index>=2 and index<6: spec.stock[0] = 4
	if index==3:
		spec.stock[2] = -1
		spec.seconds = 90
	if index==4: spec.seconds = 65
	if index==5:
		spec.seconds = 45
		spec.stock[2] = 5
	if index>=6:
		spec.seconds = 90 if index==6 else 70
		spec.goal = Plan.LIMITS[index-6]
	return spec

func setup(desk: CanvasLayer) -> void:
	owner_desk = desk
	hide()
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_paper.bg_color = Color("#102026f5")
	_paper.set_corner_radius_all(18)
	_paper.shadow_size = 14
	_paper.shadow_color = Color("#07131655")
	if not desk.firm.path.is_empty():
		_path = SAVE
		var records := ConfigFile.new()
		if FileAccess.file_exists(_path):
			if records.load(_path)==OK:
				for i in best.size():
					var score = records.get_value("high",str(i),0)
					if score is int and score>0: best[i] = score
			else: _path = ""
	selected = desk.firm.pending()
	_return_order = selected
	_practice_order = resume_index()
	board.setup(self,desk.firm)
	for i in NAMES.size():
		var b := Button.new()
		rows.append(b)
		_bind(b,NAMES[i],select.bind(i))
	_bind(launch,"开工",confirm)
	_bind(company,"专项合同",desk.contracts)
	_bind(arcade_btn,"自由挑战",change_mode)
	_bind(shop_btn,"设备与设施",toggle_shop)
	_bind(quote,"查看设备",toggle_shop)
	_bind(base_btn,"公司基地",base_visit)
	_bind(visit_btn,"看建成后",review)
	_bind(buy_btn,"确认购置",purchase)
	_bind(back_btn,"返回委托",toggle_shop)
	for i in Firm.EQUIPMENT.size()+Firm.FACILITY_NAMES.size():
		var b := Button.new()
		goods.append(b)
		_bind(b,board.item_name(i),choose.bind(i))
	resized.connect(_layout)
	_layout()

func resume_index() -> int:
	# A lower cost is better in the last two stages. Only zero means unplayed.
	return maxi(0,best.find(0))

func record(index: int,score: int) -> void:
	if index>=6:
		if score<=0 or (best[index]>0 and score>=best[index]): return
	elif score<=best[index]: return
	best[index] = score
	if _path.is_empty(): return
	var records := ConfigFile.new()
	for i in best.size(): records.set_value("high",str(i),best[i])
	if records.save(_path)!=OK: push_warning("无法写入闯关记录")

func _bind(b: Button, caption: String, cb: Callable) -> void:
	b.accessibility_name = caption
	b.focus_mode = Control.FOCUS_NONE
	b.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	b.self_modulate.a = 0
	add_child(b)
	b.pressed.connect(cb)
	b.mouse_entered.connect(queue_redraw)
	b.mouse_exited.connect(queue_redraw)
	b.button_down.connect(queue_redraw)
	b.button_up.connect(queue_redraw)

func free_select() -> void:
	campaign = false
	selected = _practice_order
	_layout()

func change_mode() -> void:
	if campaign:
		_return_order = selected
		free_select()
	else:
		_practice_order = selected
		campaign = true
		selected = _return_order
	show_orders(selected)

func show_orders(index: int) -> void:
	select(index)
	if campaign and index==7 and not owner_desk.firm.invoices.has(0):
		complete = true
		_layout()

func select(index: int) -> void:
	complete = false
	shopping = false
	board.notice = ""
	selected = index
	owner_desk.game.view_site(mini(index,3),false,index)
	_layout()

func confirm() -> void:
	if launch.disabled or shopping: return
	if complete: owner_desk.contracts()
	elif campaign and owner_desk.game.renewal.needs_coordination(selected):
		owner_desk.game.renewal.dispute(selected)
	else: owner_desk.game.start_stage(selected)

func toggle_shop() -> void:
	shopping = not shopping
	if shopping:
		choose(Firm.TOOLS[mini(3,selected)])
	else:
		owner_desk.game.view_site(mini(3,selected),false,selected)
		_layout()

func base_visit() -> void:
	owner_desk.game.renewal.base(shopping)

func review() -> void:
	if owner_desk.firm.invoices[selected]>0:
		owner_desk.game.renewal.review(selected)

func choose(id: int) -> void:
	product = id
	board.notice = ""
	if shopping: owner_desk.game.renewal.preview(id)
	_layout()

func purchase() -> void:
	if not shopping or buy_btn.disabled: return
	var company_firm: Firm = owner_desk.firm
	if product<3:
		if not company_firm.buy(product): return
		board.notice = board.item_name(product)+"  ·  已入库   Lv.%d"%company_firm.levels[product]
	else:
		if not company_firm.build(product-3): return
		board.notice = board.item_name(product)+"已投入使用"
	owner_desk.game.renewal.install(product)
	_layout()

func _layout() -> void:
	if rows.is_empty(): return
	for b: Button in rows: b.visible = not shopping
	for b: Button in goods: b.visible = shopping
	company.visible = not shopping
	arcade_btn.visible = not shopping
	launch.visible = not shopping
	launch.disabled = false
	shop_btn.visible = campaign
	base_btn.visible = campaign
	visit_btn.visible = campaign and not shopping and not complete and owner_desk.firm.invoices[selected]>0
	quote.visible = campaign and not shopping and not complete
	buy_btn.visible = shopping
	back_btn.visible = shopping
	if campaign:
		board.layout()
		queue_redraw()
		return
	var y := roundf((size.y-678)*.5)
	for i in rows.size():
		rows[i].position = Vector2(58,y+118+i*51+(33 if i>=EXTRA else 0))
		rows[i].size = Vector2(347,47)
	launch.position = Vector2(58,y+596)
	launch.size = Vector2(347,60)
	company.position = Vector2(size.x-195,36)
	company.size = Vector2(156,52)
	arcade_btn.position = Vector2(size.x-365,36)
	arcade_btn.size = Vector2(156,52)
	arcade_btn.accessibility_name = "返回主线"
	launch.accessibility_name = "开工"
	queue_redraw()

func _txt(s:String, x:float, y:float, px:int, c:Color, w:float, face:int=1, justify:=HORIZONTAL_ALIGNMENT_LEFT) -> void:
	var font:Font = [owner_desk.regular,owner_desk.bold,owner_desk.digits][face]
	draw_string(font,Vector2(x,roundf(y+(font.get_ascent(px)-font.get_descent(px))*.5)),s,justify,w,px,c)

func _draw() -> void:
	if not owner_desk: return
	if campaign:
		board.paint()
		return
	var y := rows[0].position.y-118.
	var spec := terms(selected)
	var tool: int = Firm.TOOLS[mini(selected,3)]
	draw_style_box(_paper,Rect2(36,y,390,678))
	for i in 3:
		var q := Vector2(63+i*12,y+36)
		draw_colored_polygon([q,q+Vector2(8,0),q+Vector2(0,24),q+Vector2(-8,24)],HOT)
	_txt("自由挑战",109,y+48,31,LIGHT,182)
	_txt("%02d  /  08"%(best.size()-best.count(0)),282,y+48,21,MINT,114,2,HORIZONTAL_ALIGNMENT_RIGHT)
	_txt("基础关    ·    不计入公司账本",65,y+96,15,DIM,255)
	_txt("街区挑战",65,y+337,15,HOT,180)
	for i in rows.size():
		var b := rows[i]
		var r := b.get_rect()
		var x := r.position.x
		var cy := r.get_center().y
		var current := i==selected
		if current or b.is_hovered():
			draw_rect(r,Color("#294047") if not current else Color("#e6f4ee"))
		var fg := INK if current else LIGHT
		_txt("%02d"%(i+1),x+12,cy,20,Color("#15866d") if current else DIM,42,2)
		_txt(NAMES[i],x+60,cy,21,fg,142)
		if best[i]>0:
			_txt(("¥" if i>=6 else "")+str(best[i]),x+197,cy,19,fg,85,2,HORIZONTAL_ALIGNMENT_RIGHT)
			draw_polyline([Vector2(x+297,cy),Vector2(x+303,cy+6),Vector2(x+314,cy-7)],Color("#15866d") if current else MINT,3,true)
		elif i<EXTRA:
			Plate.paint(self,Firm.TOOLS[i],Rect2(x+247,cy-21,83,42))
		else:
			var line := INK if current else MINT
			var c := Vector2(x+290,cy)
			if i>=6:
				_txt("¥",x+266,cy,22,line,45,2,HORIZONTAL_ALIGNMENT_CENTER)
			elif i==4:
				draw_polyline([c+Vector2(-32,-12),c+Vector2(-13,10),c+Vector2(9,-12),c+Vector2(22,1)],line,2.5,true)
				draw_circle(c+Vector2(24,3),5,HOT)
				draw_line(c+Vector2(-32,14),c+Vector2(32,14),DIM,2,true)
			else:
				draw_polyline([c+Vector2(-15,-12),c+Vector2(0,-17),c+Vector2(15,-12),c+Vector2(13,5),c+Vector2(0,16),c+Vector2(-13,5),c+Vector2(-15,-12)],line,2.5,true)
				draw_polyline([c+Vector2(-7,-1),c+Vector2(-2,4),c+Vector2(7,-6)],HOT,3,true)
	var objective: String = TASKS[selected]
	if selected>=EXTRA:
		objective = objective%(Plan.TARGETS[selected-6] if selected>=6 else Firm.required_units(selected))
	_txt(objective,62,y+575,18,LIGHT,342)
	var button := launch.get_rect()
	draw_rect(button,MINT.lightened(.2) if launch.is_hovered() else MINT)
	_txt("布置" if selected>=6 else "开工",74,button.get_center().y,23,INK,112)
	var stock: int = spec.stock[tool]
	var limit := ("× %d    "%stock if stock>0 else "∞    ")+"%d s"%spec.seconds
	if selected==0: limit = "¥%d / 枚    %d s"%[Plan.CHARGE,spec.seconds]
	_txt("%d s"%spec.seconds if selected>=6 else limit,152,button.get_center().y,19,INK,186,2,HORIZONTAL_ALIGNMENT_RIGHT)
	var center := button.get_center().y
	draw_polyline([Vector2(354,center),Vector2(382,center),Vector2(374,center-8),Vector2(382,center),Vector2(374,center+8)],INK,2.6,true)
	draw_style_box(_paper,company.get_rect())
	_txt("专项合同   ↗",company.position.x,62,18,MINT if company.is_hovered() else LIGHT,156,1,HORIZONTAL_ALIGNMENT_CENTER)
	draw_style_box(_paper,arcade_btn.get_rect())
	_txt("返回主线",arcade_btn.position.x,62,18,MINT if arcade_btn.is_hovered() else LIGHT,156,1,HORIZONTAL_ALIGNMENT_CENTER)
	var box := Rect2(size.x-310,size.y-111,272,75)
	draw_style_box(_paper,box)
	Plate.paint(self,tool,Rect2(box.position+Vector2(8,8),Vector2(100,56)))
	_txt("施工预算" if selected>=6 else "净收入目标",size.x-186,size.y-90,14,DIM,149)
	_txt(owner_desk._money(spec.goal),size.x-186,size.y-60,27,LIGHT,149,2)
