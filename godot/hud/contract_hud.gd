extends CanvasLayer
const Plan = preload("res://office/site_plan.gd")
## The 3D scene can only receive clicks outside these matching controls.
## All visuals read the same immutable snapshot of the current work order.
signal action(key: String)

const CONTRACT := preload("res://hud/contract.tscn")
const EquipmentPlate := preload("res://office/equipment_plate.gd")
const INK := Color("#182120")
const PLATE := Color("#102026ed")
const PAPER := Color("#fff8e7")
const TYPE := Color("#fffaf0")
const QUIET := Color("#b3c1bb")
const AMBER := Color("#ff975f")
const LINE := Color("#454d4e")
const TEAL := Color("#83efc0")
const RED := Color("#ff8d73")
const APPROVED := Color("#117054")
const FAILED := Color("#b23d22")
const CENTER := HORIZONTAL_ALIGNMENT_CENTER
const RIGHT := HORIZONTAL_ALIGNMENT_RIGHT
const MENU := ["reset", "slow", "frame", "lab", "desk"]
const BILL_WIDTH := 392
const BAR_Y := 51

var _canvas: Control
var _buttons: Dictionary = {}
var _panels: Dictionary = {}
var _data: Dictionary = {}
var _plain: SystemFont
var _bold: SystemFont
var _digits: SystemFont
var _plate: StyleBoxFlat
var _receipt: StyleBoxFlat
var _tiles: Dictionary = {}
var _hover := ""
var _held := ""
var _hint := ""
var _cash_glow := 0.
var _stamp_ink := 0.
var _survey := false
var _invoice_rows: Array = []


func _sheet(bg: Color) -> StyleBoxFlat:
	var s := StyleBoxFlat.new()
	s.bg_color = bg
	s.set_corner_radius_all(9)
	s.shadow_size = 8
	s.shadow_color = Color("#17170b50")
	s.shadow_offset = Vector2(0, 3)
	return s


func _font(families: PackedStringArray, weight: int) -> SystemFont:
	var font := SystemFont.new()
	font.font_names = families
	font.font_weight = weight
	return font


func _ready() -> void:
	layer = 9
	var families: PackedStringArray = ["Microsoft YaHei UI", "Microsoft YaHei", "PingFang SC", "Noto Sans CJK SC"]
	_plain = _font(families, 400)
	_bold = _font(families, 700)
	_digits = _font(["Bahnschrift", "Segoe UI", "Arial"], 700)
	_plate = _sheet(PLATE)
	_receipt = _sheet(PAPER)
	_canvas = CONTRACT.instantiate()
	add_child(_canvas)
	_canvas.draw.connect(_paint)
	for id: String in ["objective","challenge","instructions"]:
		var guard := Control.new()
		guard.name = id
		guard.mouse_filter = Control.MOUSE_FILTER_STOP
		guard.hide()
		_canvas.add_child(guard)
	for id: String in ["trial","undo","ignite"]:
		var action_button := Button.new()
		action_button.name = id
		action_button.focus_mode = Control.FOCUS_NONE
		action_button.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
		_canvas.add_child(action_button)
	for child: Control in _canvas.get_children():
		var key := String(child.name)
		if child is Button:
			_buttons[key] = child
			child.self_modulate.a = 0.
			child.pressed.connect(_press.bind(key))
			child.mouse_entered.connect(_highlight.bind(key))
			child.mouse_exited.connect(_highlight.bind(""))
			child.button_down.connect(_hold.bind(key))
			child.button_up.connect(_hold.bind(""))
		else:
			_panels[key] = child
	# Keep the catalogue illustrations on separate canvas items. The
	# frequent cash, timer and power redraws never invalidate their geometry.
	for i in 3:
		var icon: Control = _buttons[["blast", "drill", "cannon"][i]].get_node("Equipment")
		icon.draw.connect(_paint_equipment.bind(icon, i))
	_canvas.resized.connect(_layout)
	_layout()
	set_process(false)


func _press(key: String) -> void:
	match key:
		"survey":
			_survey = not _survey
			_layout()
		"retry":
			action.emit("reset")
		"cannon":
			action.emit("cannon" if _data.tool!=2 or _data.placed else "deploy")
		"desk", "return", "upgrade":
			# Let the button finish dispatch before changing screens.
			call_deferred("_leave", "upgrade" if key == "upgrade" else "desk")
		_:
			action.emit(key)


func _leave(key: String) -> void:
	_survey = false
	_hover = ""
	_held = ""
	action.emit(key)


func _highlight(key: String) -> void:
	_hover = key
	_canvas.queue_redraw()


func _hold(key: String) -> void:
	_held = key
	_canvas.queue_redraw()


func _move(key: String, center: Vector2) -> void:
	var b: Button = _buttons[key]
	b.position = (center - b.size * 0.5).round()


func _panel(key: String, rect: Rect2) -> void:
	var surface: Control = _panels[key]
	surface.position = rect.position.round()
	surface.size = rect.size


func _layout() -> void:
	if _data.is_empty(): return
	var w := _canvas.size.x
	var y := _canvas.size.y - 58.
	var job: int = _data.job
	var placed: bool = _data.placed
	var career: bool = _data.get("career", false)
	var live: bool = _data.state == "active"
	var working: bool = live and not _data.get("settling", false)
	var billing := not live and not _survey
	var arcade: bool = _data.stage>=0
	var campaign: bool = arcade and career
	var practice := not career and not arcade and not _survey
	var open := not _survey and (live or not career)
	_panels.status.visible = live
	_panel("status", Rect2(24,24,285,79))
	_buttons.prevjob.visible = practice and live
	_buttons.nextjob.visible = practice and live
	_move("prevjob",Vector2(341,50))
	_move("nextjob",Vector2(381,50))
	_buttons.desk.accessibility_name = "回总览" if campaign else ("选关" if arcade else "回公司")
	_buttons.survey.visible = not live
	_buttons.survey.accessibility_name = "返回验收单" if _survey else "勘查现场"
	_panels.survey_hint.visible = _survey and _data.has_pile

	# Compact the toolbar whenever practice-only controls are omitted.
	_panels.menu.visible = open
	var right := w - 30.
	for i in range(MENU.size() - 1, -1, -1):
		var key: String = MENU[i]
		var button: Button = _buttons[key]
		button.visible = practice if key == "lab" else open
		button.size = Vector2(44,42)
		if button.visible:
			button.position = Vector2(right - button.size.x, BAR_Y - 21)
			right -= button.size.x + 6
	_panel("menu", Rect2(right, 24, w - 24 - right, 54))
	_move("survey", Vector2(right - (69 if open else 57), BAR_Y))
	_panel("survey_hint", Rect2(right - 340, 24, 198, 54))

	_panels.tools.visible = live
	var plans: bool = _data.stage>=6
	var edit: bool = plans and _data.plan.edit
	var assist: bool = _data.stage>=2 and not plans
	var installed: int = _data.installed
	var width := 268 if job==1 else (192 if placed else 142)
	if assist: width += 130
	if plans: width = 246
	var left := 24.
	_panel("tools",Rect2(left,y-36,width if working else 166,72))
	_buttons.blast.visible = working and (job < 2 or assist)
	_buttons.blast.accessibility_name = "安装炸弹  1"
	_buttons.drill.visible = working and job == 1
	_buttons.cannon.visible = working and job >= 2 and not plans
	_buttons.camera.visible = _buttons.cannon.visible and placed
	for key: String in ["blast","drill","cannon"]:
		_buttons[key].size = Vector2(126,60)
		var slot := 1 if key=="drill" or (assist and key=="blast") else 0
		_move(key, Vector2(left+70+slot*130,y))
	_buttons.camera.size = Vector2(46,60)
	_move("camera", Vector2(left+width-29, y))
	_buttons.cannon.accessibility_name = "切换炮车  3" if _data.tool!=2 else ("重新选位  C" if placed else "架设炮车  空格")
	var manual: bool = not plans and (_data.tool==0 or installed>0 or _data.can_undo)
	_buttons.undo.visible = working and (edit or manual)
	_buttons.trial.visible = working and plans
	_buttons.ignite.visible = working and (manual or (plans and not edit and installed>0))
	_buttons.trial.accessibility_name = "开始施工" if edit else "改方案"
	_buttons.undo.accessibility_name = "撤销  Z"
	_buttons.ignite.accessibility_name = "起爆 × %d   E"%installed if installed else "起爆   E"
	if _data.stage==0 and not career and installed>0:
		_buttons.ignite.accessibility_name = "起爆   "+_money(-installed*Plan.CHARGE)+"   E"
	_buttons.ignite.disabled = _data.busy or installed==0
	_buttons.undo.disabled = _data.busy or not _data.can_undo
	var edge := w-24.
	for key: String in ["ignite","trial","undo"]:
		var button: Button = _buttons[key]
		if not button.visible: continue
		button.size = Vector2(164 if key=="ignite" or (key=="trial" and edit) else 116,60)
		button.position = Vector2(edge-button.size.x,y-30)
		edge = button.position.x-10.
	var metered: bool = _data.stage==0 and not career and _data.expenses>0
	var show_damage: bool = not (career and _data.stage in [0,2]) and (_data.partial or _data.released)
	_panels.objective.visible = live and (metered or plans or job==3 or show_damage or _data.fine>0 or _data.get("target_clearance",0)>0)
	if plans:
		_panel("objective",Rect2(24,110,285 if _data.stage==7 else 210,42))
	elif metered:
		_panel("objective",Rect2(24,110,208,38))
	else:
		_panel("objective",Rect2(24,110,285 if _data.fine>0 and _data.stage!=5 else 180,38))
	_panels.challenge.visible = live and _data.required>0
	_panel("challenge",Rect2(24,156,285 if _data.stage in [4,5] else 180,40))
	var hint_w := 280. if _data.charging else minf(380.,_bold.get_string_size(_hint,HORIZONTAL_ALIGNMENT_LEFT,-1,17).x+38.)
	var hint_y := y if (edge-left-width)>=hint_w+32 else y-68
	_panel("instructions",Rect2(roundf((w-hint_w)*.5),hint_y-22,hint_w,44))
	_panels.bill.visible = billing
	if campaign and billing:
		_layout_invoice(w)
		_canvas.queue_redraw()
		return
	_buttons.retry.visible = billing
	_buttons.retry.accessibility_name = "重新施工"
	_buttons.next.accessibility_name = "下一单"
	_buttons["return"].accessibility_name = "回公司"
	_buttons.next.visible = billing and not career and _data.state == "won"
	_buttons.upgrade.visible = billing and career
	_buttons["return"].visible = billing and career
	var x := w - 24 - BILL_WIDTH
	var top := 94.
	var height := (444 if career else 370)+(144 if job==3 else 0)
	if arcade:
		height = 346
		if _data.fine>0 and not plans: height += 36
		if _data.expenses>0: height += 36
	_panel("bill", Rect2(x, top, BILL_WIDTH, height))
	var buttons_y := top + height - 68
	_buttons.retry.size.x = 90 if career else (168 if _buttons.next.visible else 348)
	_buttons.next.size.x = 168
	_buttons["return"].size.x = 130
	_buttons.retry.position = Vector2(x + 22, buttons_y)
	_buttons.next.position = Vector2(x + 202, buttons_y)
	_buttons.upgrade.position = Vector2(x + 120, buttons_y)
	_buttons["return"].position = Vector2(x + 240, buttons_y)
	_canvas.queue_redraw()


func _layout_invoice(w: float) -> void:
	var won: bool = _data.state=="won"
	var plan: Dictionary = _data.plan
	_invoice_rows.clear()
	if plan:
		_invoice_rows.append(["成本 / 预算",_money(plan.cost)+" / "+_money(plan.budget)])
		if won:
			_invoice_rows.append(["工程款（含节约）",_money(_data.invoice.gross)])
		else:
			_invoice_rows.append(["拆除分区","%d / %d"%[plan.progress,plan.goal]])
	else:
		_invoice_rows.append(["拆除净收入",_money(_data.cash)])
		if won: _invoice_rows.append(["时间奖","+"+_money(_data.bonus)])
		else: _invoice_rows.append(["目标收入",_money(_data.goal)])
	if won:
		var bill: Dictionary = _data.invoice
		if bill.rent>0: _invoice_rows.append(["设备租金",_money(-bill.rent)])
		else: _invoice_rows.append(["自有设备","免租"])
		if bill.extra>0: _invoice_rows.append(["分拣加成","+"+_money(bill.extra)])
		if _data.best>0:
			_invoice_rows.append(["本单净额",_money(bill.total)])
			_invoice_rows.append(["历史已领",_money(_data.best)])
	else:
		if _data.fine>0:
			_invoice_rows.append(["其中店铺扣款" if _data.job==1 else "其中邻楼赔偿",_money(_data.fine)])
		if _data.get("target_clearance",0)>0:
			_invoice_rows.append(["拆除率","%d%% / %d%%"%[_data.clearance,_data.target_clearance]])
		elif _data.required>0:
			_invoice_rows.append(["拆除分区","%d / %d"%[_data.dismantled,_data.required]])
	if _data.get("affected",0)>0:
		_invoice_rows.append(["行人赔偿已扣 ×%d"%_data.affected,_money(-_data.public_claims)])
	var rect := Rect2(w-24-BILL_WIDTH,94,BILL_WIDTH,310+32*_invoice_rows.size())
	_panel("bill",rect)
	var last: bool = _data.stage==7
	var start := Vector2(rect.position.x+22.,rect.end.y-68.)
	var primary := start+Vector2(180,0)
	_buttons.upgrade.hide()
	_buttons.retry.show()
	_buttons.retry.accessibility_name = "返工" if not won else ("改方案" if plan else "重试")
	_buttons.next.visible = won
	_buttons.next.accessibility_name = ("回总览" if last else "下一单")
	_buttons["return"].visible = not won
	_buttons["return"].accessibility_name = "回总览"
	# Use the exact button rectangles when drawing and hit-testing.
	_buttons.retry.position = start if won else primary
	_buttons["return"].position = start
	_buttons.next.position = primary
	for key: String in ["retry","return","next"]:
		_buttons[key].size.x = 168


func is_surveying() -> bool:
	return _survey


func present(data: Dictionary) -> void:
	if _data == data: return
	var changed: bool = _data.is_empty() or data.stage != _data.stage or data.job != _data.job or data.state != _data.state or data.placed != _data.placed or data.get("career") != _data.get("career")
	var reflow: bool = changed or data.get("plan",{}).get("edit",false)!=_data.get("plan",{}).get("edit",false) or data.get("settling") != _data.get("settling")
	reflow = reflow or data.tool!=_data.tool or data.installed!=_data.installed or data.busy!=_data.busy
	reflow = reflow or data.charging!=_data.charging or data.can_undo!=_data.can_undo
	reflow = reflow or data.partial!=_data.partial or data.released!=_data.released or (data.fine>0)!=(_data.fine>0)
	reflow = reflow or (data.expenses>0)!=(_data.expenses>0)
	if changed: _survey = false
	if changed or data.seconds > _data.seconds:
		_cash_glow = 0.
		_stamp_ink = 0. if data.state == "active" else 1.
	else:
		if data.cash > _data.cash: _cash_glow = 1.
	# The work order owns its mutable stock array.
	_data = data.duplicate(true)
	if not is_node_ready(): return
	var hint := _message()
	if reflow or _hint!=hint:
		_hint = hint
		_layout()
	_panels.instructions.visible = data.state=="active" and not data.settling and (data.charging or not _hint.is_empty())
	_panels.survey_hint.visible = _survey and _data.has_pile
	_buttons.blast.disabled = int(_data.stock[0]) == 0 or _data.charging
	_buttons.drill.disabled = int(_data.stock[1]) == 0
	for key: String in ["blast", "drill"]:
		var b: Button = _buttons[key]
		b.get_node("Equipment").modulate.a = .38 if b.disabled else 1.
	_canvas.queue_redraw()
	set_process(_animating())


func _animating() -> bool:
	return _stamp_ink > 0. or _cash_glow > 0.


func _process(dt: float) -> void:
	var fade := 3.5 * dt / Engine.time_scale
	_cash_glow = maxf(0., _cash_glow - fade)
	_stamp_ink = maxf(0., _stamp_ink - fade * 1.5)
	_canvas.queue_redraw()
	if not _animating():
		set_process(false)


func _text(value: String, x: float, y: float, px: int, color: Color, width: float, face: Font = null, align: int = HORIZONTAL_ALIGNMENT_LEFT) -> void:
	var font := face if face else _plain
	var baseline := (font.get_ascent(px) - font.get_descent(px)) * .5
	_canvas.draw_string(font, Vector2(x, y + baseline).round(), value, align, width, px, color)


func _money(amount: int) -> String:
	var digits := str(absi(amount))
	for i in range(digits.length() - 3, 0, -3):
		digits = digits.insert(i, ",")
	return ("-¥" if amount < 0 else "¥") + digits


func _tint(key: String, resting: Color, amount: float = 0.15) -> Color:
	if _buttons[key].disabled: return resting
	if key == _held: return resting.darkened(.21)
	if key == _hover: return resting.lightened(amount)
	return resting


func _tile(r: Rect2, color: Color) -> void:
	if not _tiles.has(color):
		var tile := StyleBoxFlat.new()
		tile.bg_color = color
		tile.set_corner_radius_all(5)
		_tiles[color] = tile
	_canvas.draw_style_box(_tiles[color], r)


func _stripes(at: Vector2, size: Vector2, ink: Color) -> void:
	# Print a diagonal hazard band entirely inside the sheet.
	var pitch := size.y * 1.85
	for i in floori((size.x - size.y) / pitch):
		var p := at + Vector2(i * pitch, 0.)
		_canvas.draw_colored_polygon([p + Vector2(size.y, 0), p + Vector2(pitch, 0),
			p + Vector2(pitch - size.y, size.y), p + Vector2(0, size.y)], ink)


func _timer(p: Vector2, ink: Color) -> void:
	_canvas.draw_arc(p, 8., 0., TAU, 32, ink, 1.8, true)
	_canvas.draw_polyline([p + Vector2(0, -5), p, p + Vector2(4, 2)], ink, 1.8, true)


func _status() -> void:
	var r: Rect2 = _panels.status.get_rect()
	_canvas.draw_style_box(_plate,r)
	for key: String in ["prevjob","nextjob"]:
		var b: Button = _buttons[key]
		if b.visible:
			var c := b.get_rect().get_center()
			_tile(b.get_rect(),_tint(key,INK))
			var d := 4. if key=="prevjob" else -4.
			_canvas.draw_polyline([c+Vector2(d,-7),c-Vector2(d,0),c+Vector2(d,7)],TYPE,2.2,true)
	if _data.stage>=6:
		var p: Dictionary = _data.plan
		var shade := RED if p.cost>p.budget else TEAL
		_text(_money(p.cost),39,52,25,shade,95,_digits)
		_text("/ "+_money(p.budget),135,52,18,QUIET,90,_digits)
		_text("布置" if p.edit else "%d:%02d"%[_data.seconds/60,_data.seconds%60],228,52,18,TYPE,68,_bold,CENTER)
		_canvas.draw_rect(Rect2(39,77,255,7),LINE)
		_canvas.draw_rect(Rect2(39,77,255.*minf(1.,float(p.cost)/p.budget),7),shade)
		_tile(_panels.objective.get_rect(),PLATE)
		_text("拆除  %d / %d"%[p.progress,p.goal],40,131,18,TYPE,113,_bold)
		if _data.stage==7:
			_text("井内命中" if p.roof_hit else "待入井",153,131,16,TEAL if p.roof_hit else AMBER,76,_bold)
		if _data.fine>0:
			_text("赔%d"%_data.fine,_panels.objective.get_rect().end.x-78,131,15,RED,66,_bold,RIGHT)
		return
	var value: int = _data.cash
	var tint := RED if value<0 else TEAL.lerp(TYPE,_cash_glow)
	var basic: bool = _data.stage==0 and not _data.career
	var number := _money(value)
	var px := 24
	if basic:
		while px>14 and _digits.get_string_size(number,HORIZONTAL_ALIGNMENT_LEFT,-1,px).x>89.: px -= 1
	_text(number,39,51,px,tint,117,_digits)
	_text("/  "+_money(_data.goal),132,51,16,QUIET,95,_digits)
	_timer(Vector2(223,51),TYPE)
	var seconds: int = _data.seconds
	_text("%d:%02d"%[seconds/60,seconds%60],237,51,20,RED if seconds<15 else TYPE,65,_digits)
	_canvas.draw_rect(Rect2(39,77,255,7),LINE)
	_canvas.draw_rect(Rect2(39,77,255.*clampf(float(value)/_data.goal,0.,1.),7),TEAL)
	if _panels.objective.visible:
		# A rising warning meter reads remaining stability, independently of earnings.
		_tile(_panels.objective.get_rect(),PLATE)
		if basic:
			# The cash bar stops at zero. Keep the area and fees readable
			# when the player is in the red and another action costs money.
			_text("清场 %d%%"%_data.clearance,36,129,15,TYPE,81,_bold)
			_text("费用 "+_money(_data.expenses),117,129,15,AMBER,103,_bold,RIGHT)
		elif _data.get("target_clearance",0)>0:
			var done: bool = _data.clearance>=_data.target_clearance
			var goal_label := "楼上已拆" if _data.stage==1 else "拆除率"
			_text(goal_label+"  %d%% / %d%%"%[_data.clearance,_data.target_clearance],37,129,16,TEAL if done else TYPE,161,_bold)
		else:
			var fraction := clampf(_data.strain,0.,1.)
			for i in 7:
				var c := QUIET if i<6 else TYPE
				if i<roundi(fraction*7.): c = RED if fraction>.74 else AMBER
				_canvas.draw_rect(Rect2(39+i*12,124,8,11),c if i<roundi(fraction*7.) else LINE)
			var condition := "危险" if fraction>.74 else ("受损" if fraction>.02 else "稳固")
			if _data.partial: condition = "局部倒塌"
			if _data.released: condition = "倒塌"
			_text(condition,128,129,14,TEAL if _data.released else TYPE,64,_bold)
		if _data.fine>0 and _data.stage!=5:
			_text("赔",199,129,14,RED,23,_bold)
			_text(_money(-_data.fine),216,130,18,RED,78,_digits,RIGHT)
	if _panels.challenge.visible:
		_tile(_panels.challenge.get_rect(),PLATE)
		if _data.get("target_clearance",0)>0:
			_text("附加条款",39,176,16,TYPE,116,_bold)
		else:
			var goal: int = _data.required
			_text("拆除  %d / %d"%[_data.dismantled,goal],39,176,16,TEAL if _data.dismantled>=goal else TYPE,116,_bold)
		if _data.stage in [4,5]:
			var missing: bool = not _data.challenge.is_empty()
			var task: String = ("反弹  %d / 2"%mini(2,_data.banks)) if _data.stage==4 else ("邻损  ¥%d / 500"%_data.fine)
			_text(task,153,176,16,(RED if _data.stage==5 else AMBER) if missing else TEAL,141,_bold,RIGHT)

func _menu_icon(key: String, p: Vector2, tint: Color) -> void:
	_canvas.draw_set_transform(p)
	match key:
		"reset":
			_canvas.draw_arc(Vector2.ZERO, 7.8, -2.56, 2.56, 28, tint, 1.9, true)
			_canvas.draw_polyline([Vector2(-7, -10), Vector2(-7, -4), Vector2(-1, -4)], tint, 1.9, true)
		"slow":
			_timer(Vector2(0, 1), tint)
			_canvas.draw_line(Vector2(-3, -10), Vector2(3, -10), tint, 1.8, true)
		"frame":
			_canvas.draw_polyline([Vector2(0,-10), Vector2(9,-5), Vector2(9,5), Vector2(0,10),
				Vector2(-9,5), Vector2(-9,-5), Vector2(0,-10)], tint, 1.7, true)
			_canvas.draw_polyline([Vector2(-9, -5), Vector2.ZERO, Vector2(9, -5)], tint, 1.7, true)
			_canvas.draw_line(Vector2.ZERO, Vector2(0, 10), tint, 1.7, true)
		"lab":
			_canvas.draw_polyline([Vector2(-3,-9), Vector2(-3,-3), Vector2(-9,8), Vector2(9,8),
				Vector2(3,-3), Vector2(3,-9)], tint, 1.7, true)
			_canvas.draw_line(Vector2(-5,-9), Vector2(5,-9), tint, 1.7, true)
			_canvas.draw_line(Vector2(-5,2), Vector2(5,2), tint, 1.7, true)
		"camera":
			_canvas.draw_rect(Rect2(-9,-8,18,14), tint, false, 1.7)
			_canvas.draw_circle(Vector2(0,-1), 4, tint, false, 1.7, true)
			_canvas.draw_rect(Rect2(-4,-11,8,3), tint)
	_canvas.draw_set_transform(Vector2.ZERO)


func _menu() -> void:
	_canvas.draw_style_box(_plate, _panels.menu.get_rect())
	for key: String in MENU:
		var b: Button = _buttons[key]
		if not b.visible: continue
		var r := b.get_rect()
		var active: bool = (key == "slow" and _data.slow) or (key == "frame" and _data.frame)
		_tile(r, _tint(key, TEAL if active else INK))
		if key=="desk":
			for i in 4:
				_canvas.draw_rect(Rect2(r.position+Vector2(12+(i%2)*12,11+(i/2)*12),Vector2(8,8)),TYPE)
		else: _menu_icon(key,r.get_center(),INK if active else TYPE)
		if key == _hover:
			var tip := Rect2(minf(_canvas.size.x-154,r.get_center().x-65),89,130,36)
			_tile(tip,INK)
			_text(b.accessibility_name,tip.position.x,tip.get_center().y,16,TYPE,130,_bold,CENTER)

func _paint_equipment(icon: Control, idx: int) -> void:
	EquipmentPlate.paint(icon, idx, Rect2(Vector2.ZERO, icon.size))


func _message() -> String:
	if _data.notice!="": return _data.notice
	if _data.stage in [0,1]:
		if _data.get("clearing",false): return ""
		if not _data.started and _data.get("pedestrians",false):
			return "先点右上角「疏导行人」，避免误伤"
		if _data.installed>0 and not _data.busy:
			return "点右下角「起爆」 · 再点炸弹可收回"
		if _data.stage==1:
			if not _data.started and _data.tool==1: return "拖动切割楼上，避开一楼店铺"
			if _data.get("target_clearance",0)>0 and _data.cash>=_data.goal and _data.clearance<_data.target_clearance:
				return "收入达标，继续拆楼上至 %d%%"%_data.target_clearance
			if _data.get("target_clearance",0)>0 and _data.cash<_data.goal and _data.clearance>=_data.target_clearance:
				return "楼上已拆够，净收入还差 "+_money(_data.goal-_data.cash)
		if _data.stage==0 and _data.career:
			if not _data.started: return "点楼体装炸弹，再点「起爆」"
			if _data.get("uses",0)==1 and _data.cash<_data.goal: return "等楼板落稳再看收入，未达标就继续拆"
	if _data.stage>=6:
		var plan: Dictionary = _data.plan
		if plan.edit:
			if _data.installed>0: return "再点炸弹可拆除"
			return "点屋顶安装炸弹" if _data.stage==7 else "点楼体安装炸弹"
		if plan.shots==0:
			return "蓄力高抛，从天井命中" if _data.stage==7 else "卷帘门会反弹钢球"
	elif _data.tool==0:
		if _data.stage==0 and not _data.career:
			if _data.installed>0: return "已装 %d 枚，点炸弹可拆回"%_data.installed
			if not _data.started: return "点楼体安装，起爆扣 ¥%d / 枚"%Plan.CHARGE
			if _data.clearance>=50 and _data.cash<_data.goal: return "已清过半，余量按回收价结算"
			return ""
		if _data.stage>=2: return "点楼体安装炸弹   ¥%d / 枚"%Plan.CHARGE
		if _data.installed>0: return "再点炸弹可拆除"
		if not _data.started: return "点楼块安装炸弹" if _data.stage==0 else "点楼体安装炸弹"
	elif not _data.started:
		if _data.tool==1: return "拖动切割"
		if _data.placed:
			if _data.stage==2 and _data.career: return "瞄准楼体，按住蓄力，松开发射"
			return "按住蓄力，松开发射"
	return ""


func _instructions() -> void:
	if not _panels.instructions.visible: return
	var box: Rect2 = _panels.instructions.get_rect()
	var y := box.get_center().y
	_tile(box,PLATE)
	if _data.charging:
		var x := box.position.x
		_canvas.draw_rect(Rect2(x+14,y-5,136,10),LINE)
		_canvas.draw_rect(Rect2(x+14,y-5,136*_data.power,10),TEAL if _data.power>=1 else AMBER)
		_text("%d%%"%roundi(_data.power*100.),x+156,y,18,TYPE,55,_digits,CENTER)
		_text("%d°"%_data.angle,x+218,y,18,QUIET,54,_digits,CENTER)
		return
	_text(_hint,box.position.x,y,17,TYPE,box.size.x,_bold,CENTER)


func _tools() -> void:
	var r: Rect2 = _panels.tools.get_rect()
	_canvas.draw_style_box(_plate,r)
	var y := r.get_center().y
	if _data.settling:
		_text("核算邻损…" if _data.job==3 else "统计连锁收益…",r.position.x,y,18,TEAL,r.size.x,_bold,CENTER)
		return
	_instructions()
	for id: String in ["undo","trial","ignite"]:
		var control: Button = _buttons[id]
		if not control.visible: continue
		var box := control.get_rect()
		var primary: bool = id=="ignite" or (id=="trial" and _data.plan.edit)
		var shade := AMBER if id=="ignite" else (TEAL if primary else PLATE)
		_tile(box,_tint(id,LINE if control.disabled else shade))
		var ink := QUIET if control.disabled else (INK if primary else TYPE)
		_text(control.accessibility_name,box.position.x,y,19,ink,box.size.x,_bold,CENTER)
	if _data.stage>=6:
		var p: Dictionary = _data.plan
		var label := "炸弹 × %d    ¥%d / 枚"%[p.nodes,Plan.CHARGE] if p.edit else "已发 %d 球    ¥%d / 发"%[p.shots,Plan.SHOT]
		_text(label,r.position.x,y,18,TYPE,r.size.x,_bold,CENTER)
		return
	for i in 3:
		var key: String = ["blast","drill","cannon"][i]
		var b: Button = _buttons[key]
		if not b.visible: continue
		var box := b.get_rect()
		var on: bool = _data.tool==i
		_tile(box,_tint(key,Color("#e6f4ee") if on else Color("#3d4d52")))
		var n: int = _data.stock[i]
		if i==0 and n>=0: n = maxi(0,n-_data.installed)
		if i==0 and _data.stage==0 and not _data.career:
			_text(_money(Plan.CHARGE),box.position.x+71,y,18,INK if on else TYPE,54,_digits,CENTER)
		else:
			_text(str(n) if n>=0 else "∞",box.position.x+81,y,23,INK if on else TYPE,39,_bold,CENTER)
		if key==_hover:
			_tile(Rect2(box.position.x,y-78,148,38),INK)
			_text(b.accessibility_name,box.position.x,y-59,16,TYPE,148,_bold,CENTER)
	if _buttons.camera.visible:
		var cam: Rect2 = _buttons.camera.get_rect()
		_tile(cam,_tint("camera",Color("#334449")))
		_menu_icon("camera",cam.get_center(),TYPE)
		if _hover=="camera":
			_tile(Rect2(cam.position.x-43,y-78,132,38),INK)
			_text("切换视角  V",cam.position.x-43,y-59,16,TYPE,132,_bold,CENTER)

func _bill_row(x: float, y: float, key: String, amount: String, strong := false) -> void:
	_text(key, x, y, 17 if strong else 16, INK, 184, _bold if strong else _plain)
	_text(amount, x+184, y, 24 if strong else 21, INK, 164, _digits, RIGHT)


func _score(r: Rect2, won: bool) -> void:
	var top := r.position.y
	var x := r.position.x+22
	var shade := TEAL if won else RED
	_canvas.draw_style_box(_plate,r)
	_text("%02d   /   %s"%[_data.stage+1,_data.title],x,top+35,17,QUIET,205,_bold)
	_text("通关" if won else "未通过",x+202,top+35,20,shade,146,_bold,RIGHT)
	if _data.stage>=6:
		var p: Dictionary = _data.plan
		_text(_money(p.cost),x,top+87,41,TYPE,200,_digits)
		_text("预算 "+_money(p.budget),x+176,top+87,17,QUIET,172,_bold,RIGHT)
		_canvas.draw_rect(Rect2(x,top+117,348,1),LINE)
		_text("炸弹 ¥%d    钢球 ¥%d    邻损 ¥%d"%[p.nodes*Plan.CHARGE,p.shots*Plan.SHOT,_data.fine],x,top+147,17,TYPE,348,_bold)
		_text("拆除分区   %d / %d"%[p.progress,p.goal],x,top+188,18,TYPE,348,_bold)
		var low: int = mini(_data.best,p.cost) if _data.best>0 else p.cost
		_text("最低成本   "+_money(low) if won else _data.message,x,top+238,19,shade,348,_bold)
		_bill_buttons(won)
		return
	var total: int = _data.cash + _data.bonus if won else _data.cash
	_text(_money(total),x,top+90,44,TYPE,248,_digits)
	if won and total>_data.best: _text("新纪录",x+248,top+90,17,TEAL,100,_bold,RIGHT)
	_canvas.draw_rect(Rect2(x,top+128,348,1),LINE)
	if _data.fine>0:
		_text("店铺扣款" if _data.job==1 else "邻损",x,top+154,16,QUIET,106)
		_text(_money(-_data.fine),x+118,top+154,19,RED,230,_digits,RIGHT)
		top += 36
	if _data.expenses>0:
		_text("炸弹费用",x,top+154,16,QUIET,106)
		_text(_money(-_data.expenses),x+118,top+154,19,RED,230,_digits,RIGHT)
		top += 36
	_text("净收入",x,top+154,16,QUIET,106)
	_text(_money(_data.cash),x+118,top+154,19,TYPE,230,_digits,RIGHT)
	_text("时间奖" if won else "目标",x,top+190,16,QUIET,106)
	_text("+"+_money(_data.bonus) if won else _money(_data.goal),x+118,top+190,19,TYPE,230,_digits,RIGHT)
	_text("最佳   "+_money(maxi(_data.best,total)) if won else _data.message,x,top+240,17,shade,348,_bold)
	_bill_buttons(won)

func _bill_buttons(won: bool) -> void:
	for key: String in ["retry","next"]:
		var b: Button = _buttons[key]
		if not b.visible: continue
		var primary := not won or key=="next"
		var caption := ("改方案" if _data.stage>=6 else "重试") if key=="retry" else ("选关" if _data.stage==7 else "下一关")
		_tile(b.get_rect(),_tint(key,TEAL if primary else LINE))
		_text(caption,b.position.x,b.get_rect().get_center().y,18,INK if primary else TYPE,b.size.x,_bold,CENTER)

func _campaign_bill(r: Rect2, won: bool) -> void:
	var x := r.position.x+22.
	var y := r.position.y+129.
	for row: Array in _invoice_rows:
		var amount: String = row[1]
		var face := _bold if amount=="免租" else _digits
		_text(row[0],x,y,16,INK,155)
		_text(amount,x+155,y,19,FAILED if amount.begins_with("-") else INK,193,face,RIGHT)
		y += 32.
	_tile(Rect2(x,y-6,348,55),INK)
	_text("补差到账" if _data.best>0 and won else "实际到账",x+13,y+21,15,TYPE,70,_bold)
	_text(_money(_data.credited),x+85,y+21,23,TEAL if won else RED,117,_digits)
	_text("余额",x+196,y+21,15,QUIET,36)
	_text(_money(_data.company_cash),x+232,y+21,18,TYPE,103,_digits,RIGHT)
	var note: String = _data.quip if won else _data.message
	var long_note := _bold.get_string_size(note,HORIZONTAL_ALIGNMENT_LEFT,-1,16).x>348.
	_canvas.draw_multiline_string(_bold,Vector2(x,y+(65. if long_note else 75.)),note,
		CENTER,348,16,2,APPROVED if won else FAILED)
	for key: String in ["retry","return","next"]:
		var b: Button = _buttons[key]
		if not b.visible: continue
		var primary: bool = key==("next" if won else "retry")
		var rect := b.get_rect()
		_tile(rect,_tint(key,AMBER if primary else Color("#e7e1d1")))
		_text(b.accessibility_name,rect.position.x,rect.get_center().y,17,INK,rect.size.x,_bold,CENTER)


func _bill() -> void:
	var r: Rect2 = _panels.bill.get_rect()
	var x := r.position.x + 22.
	var y := r.position.y
	var won: bool = _data.state == "won"
	var career: bool = _data.get("career", false)
	if _data.stage>=0 and not career:
		_score(r,won)
		return
	var stamp := APPROVED if won else FAILED
	var muted := Color("#645f54")
	var total: int = _data.cash + _data.bonus + _data.reward if won else maxi(0,_data.goal - _data.cash)
	var best: int = _data.get("best", 0)
	_canvas.draw_style_box(_receipt, r)
	_canvas.draw_rect(Rect2(r.position + Vector2(0,9), Vector2(r.size.x,9)), AMBER)
	_stripes(r.position + Vector2(0,9), Vector2(r.size.x,9), INK)
	var number: int = _data.stage+1 if _data.stage>=0 else _data.job+1
	_text("顺拆工程     /     %02d    %s" % [number, _data.title], x, y+44, 15, muted, 230, _bold)
	_text("施工验收单" if career else "练习成绩单", x, y+79, 27, INK, 200, _bold)

	# The stamp lands independently of the controls, which never shift.
	var lift := _stamp_ink * _stamp_ink
	_canvas.draw_set_transform(Vector2(x+293,y+67-lift*12.), -.11-lift*.06, Vector2.ONE*(1.+.17*lift))
	_canvas.draw_rect(Rect2(-51,-22,102,44), stamp, false, 2.6, true)
	_canvas.draw_rect(Rect2(-47,-18,94,36), stamp, false, 1., true)
	_text("验收通过" if won else "未达标", -45, 0, 19, stamp, 90, _bold, CENTER)
	_canvas.draw_set_transform(Vector2.ZERO)
	_canvas.draw_dashed_line(Vector2(x,y+108),Vector2(x+348,y+108),Color("#978f77"),1.,5.)
	if _data.stage>=0:
		_campaign_bill(r,won)
		return
	if _data.job==3:
		_bill_row(x,y+128,"拆除毛收入",_money(_data.gross))
		var line := 0
		for kind in ["direct","bounce","collapse","debris"]:
			var amount: int = _data.costs[kind]
			_text(["钢球直击","钢球反弹","楼体撞损","飞溅碎块"][line],x,y+155+line*26,16,muted,165)
			_text(_money(-amount),x+180,y+155+line*26,18,FAILED if amount else muted,168,_digits,RIGHT)
			line += 1
		y += 144
		_canvas.draw_rect(Rect2(x,y+109,348,1),Color("#b4ab97"))
	_bill_row(x, y+132, "施工净收入", _money(_data.cash))
	_bill_row(x, y+163, "时间奖金" if won else "合同目标", "+" + _money(_data.bonus) if won else _money(_data.goal))
	if career:
		if won: _bill_row(x, y+195, _data.objective, "+" + _money(_data.reward))
		else: _bill_row(x, y+195, "其中已扣款", _money(_data.fine))
		y += 32.
	_canvas.draw_rect(Rect2(x,y+183,348,1), Color("#b4ab97"))
	if not won and _data.dismantled<_data.required:
		_text("已拆分区   %d / %d"%[_data.dismantled,_data.required],x,y+205,17,FAILED,348,_bold)
	else: _bill_row(x, y+205, "本单合计" if won else "距离达标还差", _money(total), true)
	var quip: String = _data.get("quip", "")
	if quip.is_empty(): quip = _data.message
	if career:
		var detail: String = _data.message
		if won:
			detail = "上次最佳 %s · 重玩只补差额" % _money(best) if best > 0 else "首次通过 · 全额结算"
		_text(detail, x, y+235, 15, muted, 348)
		_tile(Rect2(x,y+255,348,42), INK)
		_text("实际到账", x+13, y+276, 16, TYPE, 112, _bold)
		_text(_money(_data.credited), x+125, y+277, 26, TEAL if won else RED, 209, _digits, RIGHT)
		_text("“%s”" % quip, x, y+320, 16, muted, 348, _bold, CENTER)
	else:
		_text("“%s”" % quip if won else _data.message, x, y+244, 15, muted, 348)
		_text("练习记录   %d / 4  ·  不计入公司账户" % _data.finished, x, y+272, 15, muted, 348)
	for key: String in ["retry", "next", "upgrade", "return"]:
		var b: Button = _buttons[key]
		if not b.visible: continue
		var button := b.get_rect()
		var primary := key == "return" or key == "next" or (not career and not won)
		_tile(button, _tint(key, AMBER if primary else Color("#e7e1d1")))
		var title := b.accessibility_name
		if key == "next" and _data.job == 3: title = "回到首单"
		if key == "retry": title = "重试" if career else "再来一次"
		_text(title, button.position.x, button.get_center().y, 17, INK, button.size.x, _bold, CENTER)


func _paint() -> void:
	if _data.is_empty(): return
	if _buttons.survey.visible:
		var r: Rect2 = _buttons.survey.get_rect()
		_canvas.draw_style_box(_plate, r)
		_canvas.draw_rect(r.grow(-4), _tint("survey", INK))
		var p := r.position + Vector2(22, 27)
		if _survey:
			_canvas.draw_polyline([p + Vector2(-1,-7), p + Vector2(-8,0), p + Vector2(-1,7)], AMBER, 2., true)
			_canvas.draw_line(p + Vector2(-8,0), p + Vector2(9,0), AMBER, 2., true)
		else:
			_canvas.draw_arc(p + Vector2(0, 5), 12, -2.66, -.48, 24, AMBER, 1.7, true)
			_canvas.draw_arc(p - Vector2(0, 5), 12, .48, 2.66, 24, AMBER, 1.7, true)
			_canvas.draw_circle(p, 3.8, AMBER, true, -1., true)
		_text(_buttons.survey.accessibility_name, r.position.x + 40, p.y, 15, TYPE, 85, _bold)
	if _panels.survey_hint.visible:
		var hint: Rect2 = _panels.survey_hint.get_rect()
		_canvas.draw_style_box(_plate, hint)
		_text("拨动残块不影响结算", hint.position.x, BAR_Y, 15, AMBER, hint.size.x, _bold, CENTER)
	if _survey: return
	if _panels.status.visible: _status()
	if _panels.menu.visible: _menu()
	if _panels.tools.visible: _tools()
	if _panels.bill.visible: _bill()
