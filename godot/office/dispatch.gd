extends CanvasLayer
## Two views over the live site. Only real Button hit regions handle input.
const Firm = preload("res://office/firm.gd")
const Plate = preload("res://office/equipment_plate.gd")
const INK := Color("#182120")
const PANEL := Color("#182221fa")
const SOFT := Color("#2a3634")
const MUTED := Color("#b3c1bb")
const LIGHT := Color("#fffaf0")
const GREEN := Color("#83efc0")
const GOLD := Color("#ff975f")
const PAPER := Color("#fff8e7")
const PRINT := Color("#52605b")
const RED := Color("#ae3a27")
const CENTER := HORIZONTAL_ALIGNMENT_CENTER
const RIGHT := HORIZONTAL_ALIGNMENT_RIGHT
const TITLES := ["拆旧办公楼","只拆楼上","钢球炮车作业","榕安里 · 握手楼"]
const TRAITS := ["定点破拆","精细切割","远程拆除"]
const GUIDE := ["限 8 枚，点选楼体安装，再手动起爆。","沿外墙拖动切割，保留一层沿街店面。","限 14 发，在路面架设炮车，蓄力发射。","限 10 发，拆除 12 个分区并控制邻损。"]
const TERMS := ["拆除构件计价，落物造成的破坏也算。","切割或爆破碰到店铺红框，每次扣 ¥%d。"%Firm.SHOP_FINE,"钢球反弹和落物破坏均计入收入。","侧倒撞楼、流弹、飞石损坏邻楼均扣款。"]
const NOTES := ["点楼体安装，再点拆除，起爆时消耗库存。","沿墙面拖出切割线，松开后沿线逐段钻进。","按住蓄力，松开发射。可借地面反弹打击底层。"]

var game
var firm: Firm
var stages := preload("res://hud/stages.gd").new()
var shop := false
var selected := 0
var canvas := Control.new()
var buttons := {}
var regular := SystemFont.new()
var bold := SystemFont.new()
var digits := SystemFont.new()
var _hover := ""
var _focus := ""
var _toast := ""
var _left := Vector2.ZERO
var _right := Vector2.ZERO
var _main := ""
var _main_id := ""
var _secondary := ""
var _secondary_id := ""

func setup(owner_game: Node) -> void:
	game = owner_game
	firm = game.firm
	layer = 12
	name = "Dispatch"
	hide()
	add_child(canvas)
	canvas.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	canvas.mouse_filter = Control.MOUSE_FILTER_STOP
	canvas.name = "Company"
	regular.font_names = ["Microsoft YaHei UI","Microsoft YaHei","PingFang SC","Noto Sans CJK SC"]
	bold.font_names = regular.font_names
	bold.font_weight = 720
	digits.font_names = ["Bahnschrift","Segoe UI","Arial"]
	digits.font_weight = 720
	canvas.draw.connect(_draw)
	add_child(stages)
	stages.setup(self)
	canvas.resized.connect(_layout)
	for id: String in ["jobs","fleet","row0","row1","row2","row3","sign","resume","start","cancel","buy","practice","lab","batch","back","stages"]:
		var button := Button.new()
		button.name = id
		button.focus_mode = Control.FOCUS_NONE
		button.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
		button.modulate = Color.TRANSPARENT
		canvas.add_child(button)
		buttons[id] = button
		button.pressed.connect(_click.bind(id))
		button.mouse_entered.connect(_over.bind(id))
		button.mouse_exited.connect(_over.bind(""))
		button.button_down.connect(_press.bind(id))
		button.button_up.connect(_press.bind(""))

func _over(id: String) -> void:
	_hover = id
	canvas.queue_redraw()

func _press(id: String) -> void:
	_focus = id
	canvas.queue_redraw()

func select_stage(index: int) -> void:
	canvas.hide()
	show()
	stages.show()
	stages.show_orders(index)

func contracts() -> void:
	open(false,firm.current())

func open(fleet: bool,index: int,msg := "") -> void:
	stages.hide()
	canvas.show()
	shop = fleet
	selected = Firm.TOOLS[index] if fleet else index
	_hover = ""
	_focus = ""
	_toast = msg
	show()
	game.view_site(Firm.VILLAGE if _village_shop() else selected,shop)
	_layout()

func _village_shop() -> bool:
	return shop and firm.signed_job==Firm.VILLAGE and selected==Firm.TOOLS[Firm.VILLAGE]

func _click(id: String) -> void:
	if not visible: return
	match id:
		"jobs","back": contracts()
		"fleet": open(true,selected)
		"row0","row1","row2","row3": open(shop,int(id.right(1)))
		"sign","resume":
			if firm.accept(selected): open(true,selected)
		"cancel":
			firm.withdraw()
			open(false,selected,"委托已退回，已购设备保留")
		"buy":
			if firm.buy(selected):
				open(true,selected,"%s已%s   ·   Lv.%d"%[Firm.EQUIPMENT[selected],"入库" if firm.levels[selected]==1 else "升级",firm.levels[selected]])
		"start": game.start_contract()
		"practice": game.start_practice(Firm.VILLAGE if _village_shop() else selected)
		"lab": game.start_lab()
		"stages": select_stage(stages.selected)
		"batch":
			if firm.next_batch(): open(false,0,"新委托已到，资金和设备全部保留")

func _place(id: String,r: Rect2,caption: String) -> void:
	var b: Button = buttons[id]
	b.accessibility_name = caption
	b.position = r.position
	b.size = r.size
	b.show()

func _layout() -> void:
	if not visible or not firm or buttons.is_empty(): return
	for b: Button in buttons.values(): b.hide()
	var w := canvas.size.x
	var y := roundf((canvas.size.y-900.)*.5)
	_left = Vector2(40,y+152)
	_right = Vector2(w-(600 if shop else 488),y+122)
	_place("jobs",Rect2(312,0,146,78),"专项合同")
	_place("fleet",Rect2(458,0,146,78),"设备中心")
	_place("practice",Rect2(40,canvas.size.y-76,154,48),"自由练习")
	_place("lab",Rect2(206,canvas.size.y-76,122,48),"试验场")
	_place("stages",Rect2(340,canvas.size.y-76,148,48),"返回主线" if stages.campaign else "自由挑战")
	for i in (Firm.EQUIPMENT.size() if shop else Firm.JOBS.size()):
		_place("row%d"%i,Rect2(_left+Vector2(0,66+i*112),Vector2(385,106)),Firm.EQUIPMENT[i] if shop else Firm.JOBS[i].title)
	_main = ""
	_main_id = ""
	_secondary = ""
	_secondary_id = ""
	var signed_id := firm.signed_job
	var ready := firm.ready(Firm.VILLAGE if _village_shop() else selected)
	if shop:
		var block := firm.purchase_block(selected)
		var action := ("采购" if firm.levels[selected]==0 else "升级")+"   "+_money(firm.price(selected))
		if ready:
			_main_id = "start"
			_main = "进场施工   ›"
			_secondary_id = "buy" if block.is_empty() else ""
			_secondary = action if block.is_empty() else block
		else:
			_main_id = "buy" if block.is_empty() else ""
			_main = action if block.is_empty() else block
			_secondary_id = "back"
			_secondary = "返回委托"
	elif signed_id==selected:
		_main_id = "start" if ready else "resume"
		_main = "进场施工   ›" if ready else "前往采购   ›"
		_secondary_id = "cancel"
		_secondary = "退回委托"
	elif not firm.unlocked(selected):
		_main = "首单验收后开放"
	elif signed_id>=0:
		_main_id = "back"
		_main = "返回已接委托  %02d"%(signed_id+1)
	elif firm.count_done()==Firm.JOBS.size():
		_main_id = "batch"
		_main = "接下一批   ›"
		_secondary_id = "sign"
		_secondary = "重做本单"
	else:
		_main_id = "sign"
		_main = "接受委托   ›" if firm.best[selected]==0 else "重做本单   ›"
	if _main_id: _place(_main_id,_primary_rect(),_main)
	if _secondary_id: _place(_secondary_id,_secondary_rect(),_secondary)
	canvas.queue_redraw()

func _primary_rect() -> Rect2:
	var w := 560 if shop else 448
	var sx := 280 if shop else (202 if _secondary else 28)
	return Rect2(_right+Vector2(sx,573),Vector2(w-28-sx,58))

func _secondary_rect() -> Rect2:
	return Rect2(_right+Vector2(28,573),Vector2(240 if shop else 162,58))

func _money(n: int) -> String:
	var s := str(n)
	var i := s.length()-3
	while i>0:
		s = s.insert(i,",")
		i -= 3
	return "¥"+s

func _txt(p: Vector2,s: String,sz: int,col: Color=LIGHT,weight: int=1,w: float=-1,align: HorizontalAlignment=HORIZONTAL_ALIGNMENT_LEFT) -> void:
	var font: Font = [regular,bold,digits][weight]
	canvas.draw_string(font,p,s,align,w,sz,col)

func _box(p: Vector2,w: float,h: float,col: Color) -> void:
	canvas.draw_rect(Rect2(p,Vector2(w,h)),col)

func _plate(p: Vector2,w: float,h: float,col: Color) -> void:
	var style := StyleBoxFlat.new()
	style.set_corner_radius_all(6)
	style.bg_color = col
	style.shadow_color = Color("#0b13154d")
	style.shadow_offset = Vector2(0,6)
	style.shadow_size = 14
	canvas.draw_style_box(style,Rect2(p,Vector2(w,h)))

func _stripes(p: Vector2,n: int,sz: float,col: Color) -> void:
	for i in n:
		var d := sz*.64
		var a := p+Vector2(i*2*d+sz*.45,0)
		canvas.draw_colored_polygon([a,a+Vector2(d,0),a+Vector2(d-sz*.45,sz),a+Vector2(-sz*.45,sz)],col)

func _button(id: String,label: String,r: Rect2,primary: bool) -> void:
	var bg := GOLD if primary else SOFT
	if id.is_empty(): bg = Color("#45504d") if shop else Color("#e0dece")
	elif id==_focus: bg = bg.darkened(.19)
	elif id==_hover: bg = bg.lightened(.18)
	canvas.draw_rect(r,bg)
	var fg := INK if primary else LIGHT
	if id.is_empty(): fg = MUTED if shop else PRINT
	_txt(r.position+Vector2(0,r.size.y*.5+7),label,20 if primary else 17,fg,1,r.size.x,CENTER)

func _draw() -> void:
	if not visible or not firm: return
	var w := canvas.size.x
	_box(Vector2.ZERO,w,canvas.size.y,Color("#1021291a"))
	_box(Vector2.ZERO,w,78,PANEL)
	_box(Vector2.ZERO,264,78,GOLD)
	canvas.draw_colored_polygon([Vector2(264,0),Vector2(296,0),Vector2(264,78)],GOLD)
	_stripes(Vector2(28,24),2,30,INK)
	_txt(Vector2(116,51),"顺拆工程",31,INK)
	for id: String in ["jobs","fleet"]:
		var active := (id=="fleet")==shop
		var p: Vector2 = buttons[id].position
		if id==_hover: _box(p,146,78,SOFT)
		if active: _box(p+Vector2(8,74),130,4,GOLD)
		_txt(p+Vector2(0,47),buttons[id].accessibility_name,21,GOLD if active else LIGHT,1,146,CENTER)
	_txt(Vector2(w-576,46),"第 %02d 批    /    已验收  %d  单"%[firm.batch,firm.count_done()],17,MUTED)
	_box(Vector2(w-337,23),1,32,PRINT)
	_txt(Vector2(w-307,46),"可用资金",17,MUTED)
	_txt(Vector2(w-229,51),_money(firm.cash),33,GREEN,2,188,RIGHT)
	_draw_list()
	if shop: _draw_shop()
	else: _draw_contract()
	_button(_main_id,_main,_primary_rect(),true)
	if _secondary: _button(_secondary_id,_secondary,_secondary_rect(),false)
	for id: String in ["practice","lab","stages"]:
		_button(id,buttons[id].accessibility_name,buttons[id].get_rect(),false)

	var toast := firm.warning if firm.warning else _toast
	if toast:
		var tw := maxf(404,regular.get_string_size(toast,HORIZONTAL_ALIGNMENT_LEFT,-1,18).x+56)
		var pt := Vector2(w-tw-40,canvas.size.y-76)
		_plate(pt,tw,48,INK)
		_txt(pt+Vector2(0,31),toast,18,GOLD if firm.warning else GREEN,1,tw,CENTER)

func _draw_list() -> void:
	var p := _left
	_plate(p,385,402 if shop else 514,PANEL)
	_txt(p+Vector2(24,42),"设备清单" if shop else "工程片区",24)
	_txt(p+Vector2(183,41),"采购  /  升级" if shop else "本批委托   %02d"%Firm.JOBS.size(),16,MUTED,0,177,RIGHT)
	for i in (Firm.EQUIPMENT.size() if shop else Firm.JOBS.size()):
		var id := "row%d"%i
		var q: Vector2 = buttons[id].position
		var active := i==selected
		var owned: bool = firm.levels[Firm.TOOLS[i]]>0
		var locked := not firm.equipment_available(i) if shop else not firm.unlocked(i)
		var fg := INK if active else (MUTED if locked else LIGHT)
		_box(q,385,106,GOLD if active else (Color("#3d4a45") if _hover==id else SOFT))
		if shop:
			_box(q+Vector2(13,19),96,68,INK)
			Plate.paint(canvas,i,Rect2(q+Vector2(17,26),Vector2(88,54)))
		else:
			_txt(q+Vector2(20,70),"%02d"%(i+1),46,fg,2)
			_box(q+Vector2(88,23),1,60,Color(fg,.3))
		var x := 125 if shop else 109
		_txt(q+Vector2(x,44),Firm.EQUIPMENT[i] if shop else Firm.JOBS[i].title,22,fg)
		var note: String = TRAITS[i] if shop else Firm.CLIENTS[i]+"    "+_money(Firm.JOBS[i].goal)
		_txt(q+Vector2(x,77),note,16,INK if active else MUTED,0)
		var state := "未开放" if locked else "可接单"
		if shop and not locked: state = "Lv.%d"%firm.levels[i] if owned else "待采购"
		if not shop and firm.best[i]>0: state = "已验收"
		if not shop and firm.signed_job==i: state = "已接单"
		_txt(q+Vector2(284,44),state,16,fg if active or locked else GREEN,1,78,RIGHT)
	p.y += 423 if shop else 535
	_plate(p,385,106,PANEL)
	var title := "施工准备" if firm.signed_job>=0 else "公司进度"
	_txt(p+Vector2(23,38),title,18,GOLD)
	var note := "完成首单后开放切割钻和钢球炮车" if not firm.equipment_available(1) else "主线与专项合同共用设备和资金"
	if firm.signed_job>=0: note = "已接单    %02d  %s"%[firm.signed_job+1,Firm.JOBS[firm.signed_job].title]
	elif firm.count_done()==Firm.JOBS.size(): note = "本批验收完毕，下一批工期更紧" if firm.batch<5 else "本批验收完毕，现可承接下一批"
	elif selected==Firm.VILLAGE: note = "按 4 可直接练习，邻损不计入公司账本"
	elif firm.count_done()>0 or firm.batch>1: note = "全部验收后，可保留设备进入下一批"
	_txt(p+Vector2(23,76),note,17,LIGHT,0)

func _draw_contract() -> void:
	var p := _right
	var spec := firm.terms(selected)
	_plate(p,448,660,PAPER)
	_box(p,448,9,GOLD)
	_stripes(p+Vector2(9,0),37,9,INK)
	_txt(p+Vector2(28,60),"工程委托书",21,INK)
	_txt(p+Vector2(190,60),"NS / %03d - %02d"%[firm.batch,selected+1],19,PRINT,2,230,RIGHT)
	_box(p+Vector2(28,81),392,2,INK)
	_txt(p+Vector2(28,139),TITLES[selected],32,INK)
	_txt(p+Vector2(28,179),"委托方    "+Firm.CLIENTS[selected],18,PRINT,0)
	_box(p+Vector2(28,211),392,100,Color("#eee8d8"))
	_txt(p+Vector2(46,242),"验收净收入",16,PRINT,0)
	_txt(p+Vector2(46,292),_money(spec.goal),39,INK,2)
	_box(p+Vector2(238,229),1,64,Color("#c9c5b7"))
	_txt(p+Vector2(261,242),"施工时限",16,PRINT,0)
	_txt(p+Vector2(261,292),"%02d:%02d"%[floori(spec.seconds/60.),int(spec.seconds)%60],38,INK,2)
	_txt(p+Vector2(28,346),GUIDE[selected],18,INK)
	_txt(p+Vector2(28,377),TERMS[selected],17,RED if selected in [1,Firm.VILLAGE] else PRINT,0)
	_txt(p+Vector2(28,409),"加奖    "+firm.objective(selected)+"    +"+_money(firm.premium(selected)),17,Color("#116449"))
	canvas.draw_dashed_line(p+Vector2(28,430),p+Vector2(420,430),Color("#9e9b90"),1.5,6.)
	_txt(p+Vector2(28,464),"甲 方 备 注",16,RED)
	_txt(p+Vector2(28,495),Firm.NOTES[selected] if firm.batch%2==1 else Firm.RUSH_NOTES[selected],17,INK,0)
	var device: int = Firm.TOOLS[selected]
	var status: String = "所需设备    "+Firm.EQUIPMENT[device]
	if firm.levels[device]==0: status += "    /    "+_money(firm.price(device))
	else: status += "    /    已入库"
	if firm.best[selected]>0: status = "最佳 "+_money(firm.best[selected])+"    重做只补差额"
	_txt(p+Vector2(28,545),status,17,PRINT)
	if selected==1: draw_protection(canvas)

func draw_protection(surface: Control) -> void:
	var bounds: AABB = game.order.SHOP
	var pts := PackedVector2Array()
	for delta in [Vector3.ZERO,Vector3.RIGHT*bounds.size.x,Vector3(bounds.size.x,bounds.size.y,0),Vector3.UP*bounds.size.y]:
		pts.append(game.cam.unproject_position(bounds.position+delta))
	surface.draw_colored_polygon(pts,Color(RED,.32))
	pts.append(pts[0])
	surface.draw_polyline(pts,Color("#ff6752"),3,true)
	var label := (pts[0]+pts[2])*.5
	surface.draw_rect(Rect2(label-Vector2(70,14),Vector2(140,28)),RED)
	surface.draw_string(bold,label+Vector2(-70,6),Firm.SHOP_LABEL,CENTER,140,16,LIGHT)

func _draw_shop() -> void:
	var p := _right
	var tier: int = firm.levels[selected]
	_plate(p,560,660,PANEL)
	_txt(p+Vector2(28,57),Firm.EQUIPMENT[selected],30,LIGHT)
	_txt(p+Vector2(322,54),"未购置" if tier==0 else "当前  Lv.%d"%tier,19,GOLD,1,210,RIGHT)
	var d := p+Vector2(28,88)
	_box(d,504,260,Color("#223639"))
	for i in 25: _box(d+Vector2(i*21,0),1,260,Color("#ffffff0d"))
	for i in 13: _box(d+Vector2(0,i*21),504,1,Color("#ffffff0d"))
	Plate.paint(canvas,selected,Rect2(d+Vector2(32,16),Vector2(440,228)))
	_txt(d+Vector2(13,244),"SC  /  %02d"%(selected+1),15,MUTED,2)
	_txt(p+Vector2(28,389),NOTES[selected],18,LIGHT,0)
	for i in 3:
		var x := 28+170*i
		_box(p+Vector2(x,420),164,4,GOLD if i<tier else PRINT)
		_txt(p+Vector2(x,451),"Lv.%d"%(i+1),18,GOLD if i<tier else MUTED,2)
		_txt(p+Vector2(x,481),firm.stat(selected,i+1),16,LIGHT if i<=tier else MUTED,0)
	_box(p+Vector2(28,505),504,1,PRINT)
	var notice := "升级款" if tier>0 else "首次购置"
	if tier<3:
		_txt(p+Vector2(28,546),notice+"    "+_money(firm.price(selected)),18,LIGHT)
		var balance := firm.cash-firm.price(selected)
		var caption := ("支付后余额    " if balance>=0 else "还差    ")+_money(absi(balance))
		_txt(p+Vector2(270,546),caption,17,GREEN if balance>=0 else GOLD,1,262,RIGHT)
	else: _txt(p+Vector2(28,546),"设备已满级，可在对应委托中使用",17,GREEN)

