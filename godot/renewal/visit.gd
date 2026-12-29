extends CanvasLayer
## All three views share the project's world, sun, camera, company ledger and controls.
const Kit = preload("res://renewal/kit.gd")
const Depot = preload("res://renewal/depot.gd")
const Civic = preload("res://renewal/civic.gd")
const Infra = preload("res://renewal/infra.gd")
const StreetLife = preload("res://renewal/street_life.gd")
const Works = preload("res://renewal/works.gd")
const Residents = preload("res://renewal/residents.gd")
const TITLES := ["南街站 · 地铁新出口","南街 · 骑楼商街","公交首末站","榕安里 · 消防通道","东环高架匝道","榕安里 · 社区食堂","东港冷链 · 装卸区","西巷 · 采光庭院"]
const EYES := [Vector3(12,6.8,20),Vector3(11,8.5,28),Vector3(16,10.5,27),Vector3(5,8,27),Vector3(12,13,25),Vector3(6,3.6,19),Vector3(12,9,27),Vector3(8,10,25)]
const LOOK := [Vector3(0,2.5,1.5),Vector3(0,5,0),Vector3(0,3,1),Vector3(0,3,0),Vector3(0,4,-1),Vector3(0,2.25,2.3),Vector3(0,4,0),Vector3(0,3,0)]
const LOT := [Vector3(-7.4,1.15,6.45),Vector3(-4.7,1.13,6.45),Vector3(5,1.5,7),Vector3(-9.3,2.78,-3.35),Vector3(9.3,2,-3.1)]
const OFFSET := [Vector3(.735,.63,1.39),Vector3(.87,.63,1.33),Vector3(6.8,3,6.7),Vector3(14.7,6.3,14.6),Vector3(11.1,8.05,15.25)]
const PHASES := [3,4,5,1,2]
const DARK := Color("#0f2224f2")
const PAPER := Color("#fff9ee")
const AMBER := Color("#ff9a63")
const MINT := Color("#89f3cd")
var game
var sheet
var district
var pedestrians := StreetLife.new()
var yard: Kit
var parcel: Kit
var field: Node3D
var field_id := -2
var mode := ""
var scene_id := -1
var tour := -1
var preview_id := -1
var panel := Control.new()
var proceed := Button.new()
var back := Button.new()
var inspect := Button.new()
var earlier := Button.new()
var from_shop := false
var elapsed := 0.
var _assembly := -1
var _drag := false
var _angle := 0.
var _zoom := 1.
var _pitch := 0.
var _eye := Vector3.ZERO
var _at := Vector3.ZERO
var _limits := {}
var _shade := StyleBoxFlat.new()
var _camera_moves := false
var residents: Residents
var _agreements := {}
var _leaving := false
var _pullback := 0.
var _street_view := Transform3D.IDENTITY
var _brief_view := Transform3D.IDENTITY

func setup(owner_game: Node) -> void:
	game = owner_game
	district = game.get_node("District")
	sheet = game.desk.stages
	layer = 14
	add_child(panel)
	panel.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	panel.hide()
	panel.draw.connect(_paint)
	panel.resized.connect(_layout)
	_shade.bg_color = DARK
	_shade.set_corner_radius_all(8)
	for b: Button in [proceed,back,inspect,earlier]:
		b.focus_mode = Control.FOCUS_NONE
		b.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
		b.self_modulate.a = 0.
		panel.add_child(b)
		b.mouse_entered.connect(panel.queue_redraw)
		b.mouse_exited.connect(panel.queue_redraw)
	proceed.pressed.connect(_next)
	back.pressed.connect(_return)
	inspect.pressed.connect(_tour.bind(1))
	earlier.pressed.connect(_tour.bind(-1))
	pedestrians.setup(game)
	set_process(false)

func visiting() -> bool:
	return mode!=""

func needs_coordination(stage: int) -> bool:
	# The board is first laid out before this layer receives its game reference.
	return stage in [3,5] and game!=null and not _agreements.has(stage) and game.firm.invoices[stage]==0

func dispute(stage: int) -> void:
	if visiting() or not needs_coordination(stage) or not game.firm.available(stage): return
	if not sheet.is_visible_in_tree() or not sheet.campaign or sheet.selected!=stage or sheet.shopping: return
	# Keep the actual pre-work street, including its perimeter and intact homes.
	# The desk remains open so no physics or tool input can start during the meeting.
	mode = "dispute"
	scene_id = stage
	_camera_moves = false
	_leaving = false
	_pullback = 0.
	_brief_view = game.cam.transform
	game.cannon.cancel()
	residents = Residents.new()
	residents.name = "Residents"
	residents.setup(game.desk.bold,stage)
	game.add_child(residents)
	sheet.hide()
	panel.show()
	_layout()
	var target := residents.position+Vector3(0,.89,.1)
	_look(target+Vector3(.28,.52,5.14),target)
	_street_view = game.cam.transform
	set_process(true)

func _finish_coordination(dt: float) -> void:
	# Require the actual group to finish walking before opening the work order.
	if not _leaving or residents.visible: return
	_pullback += dt
	var progress := smoothstep(0.,.42,_pullback)
	game.cam.transform = _street_view.interpolate_with(_brief_view,progress)
	if _pullback<.42: return
	var stage := scene_id
	_agreements[stage] = true
	close()
	game.start_stage(stage)

func prepare_site(stage: int) -> void:
	if field_id!=stage:
		if field:
			field.hide()
			field.queue_free()
			field = null
		field_id = stage
		if stage>=0:
			var kit := Kit.new(game.desk.bold)
			Works.new().build(kit,stage)
			field = kit.finish()
			field.name = "Works%d"%stage
			game.add_child(field)
	if field: field.show()

func start_work(stage: int) -> void:
	prepare_site(stage)
	pedestrians.start(stage)

func end_work() -> void:
	pedestrians.stop()

func hazard(point: Vector3,radius: float) -> void:
	pedestrians.hazard(point,radius)

func sweep(dt: float) -> void:
	pedestrians.tick(dt)

func _enter(which: String) -> void:
	mode = which
	elapsed = 0.
	_assembly = -1
	_angle = 0.
	_zoom = 1.
	_pitch = 0.
	_drag = false
	_camera_moves = which!="shop"
	set_process(true)
	game.tower.hide()
	if game.street: game.street.hide()
	if field: field.hide()
	district.set_renewed(true)
	district.set_village(true)
	if which!="shop":
		sheet.hide()
		panel.show()
		_layout()
	else:
		sheet.show()
		panel.hide()

func close() -> void:
	if mode=="": return
	if residents:
		residents.hide()
		residents.queue_free()
		residents = null
		_leaving = false
	mode = ""
	panel.hide()
	set_process(false)
	if yard: yard.root.hide()
	if parcel:
		parcel.root.hide()
		parcel.root.queue_free()
		parcel = null
		_limits.clear()
	game.tower.show()
	if game.street: game.street.visible = game.tower.village
	district.set_renewed(false)
	district.set_village(game.tower.village)
	if field: field.show()

func _owns(i: int) -> bool:
	return game.firm.levels[i]>0 if i<3 else game.firm.facilities[i-3]

func _pave(kit: Kit, tint: String) -> void:
	var size: Vector2 = district.PLOT_SIZE
	kit.box(Vector3(0,-.095,0),Vector3(size.x,.19,size.y),tint,"concrete")

func _stock(preview: int) -> void:
	if not yard:
		yard = Kit.new(game.desk.bold)
		_pave(yard,"8b8880")
		var levels: Array = game.firm.levels.map(func(v): return maxi(1,v))
		Depot.new().build(yard,levels,[true,true])
		game.add_child(yard.finish())
		yard.root.name = "CompanyYard"
	yard.root.show()
	for id in PHASES.size():
		var group: Node3D = yard.groups[PHASES[id]]
		_reveal(group,1. if _owns(id) or id==preview else 0.)

func preview(id: int) -> void:
	_enter("shop")
	preview_id = id
	_stock(id)
	_look(LOT[id]+OFFSET[id],LOT[id])

func install(id: int) -> void:
	if mode!="shop" or not _owns(id): return
	elapsed = 0.
	_assembly = PHASES[id]
	if id<3 and game.firm.levels[id]>1:
		yard.root.hide()
		yard.root.queue_free()
		_limits.clear()
		yard = null
	_stock(-1)
	_reveal(yard.groups[_assembly],0.)

func base(shop: bool) -> void:
	from_shop = shop
	tour = -1
	_enter("base")
	_stock(-1)
	_look(Vector3(15.5,15.8,34),Vector3(0,1.7,0))

func review(stage: int) -> void:
	if game.firm.invoices[stage]<=0: return
	if parcel: close()
	scene_id = stage
	_enter("review")
	parcel = Kit.new(game.desk.bold)
	_pave(parcel,"9c9991")
	if stage in [0,1,2,5]: Civic.new().build(parcel,stage)
	else: Infra.new().build(parcel,stage)
	var district_node := parcel.finish()
	district_node.name = "Redevelopment%d"%stage
	game.add_child(district_node)
	_look(EYES[stage],LOOK[stage])
	for i in parcel.groups: _reveal(parcel.groups[i],1.)
	panel.queue_redraw()

func _reveal(node: Node3D,ratio: float) -> void:
	node.visible = ratio>0.
	if ratio<=0.: return
	var cap := .25
	if _limits.has(node): cap = _limits[node]
	else:
		for part in node.get_children():
			if part.get_meta("construction",false): cap = maxf(cap,part.mesh.get_aabb().end.y)
		_limits[node] = cap
	for part in node.get_children():
		if part.get_meta("construction",false):
			part.set_instance_shader_parameter("built_to",500. if ratio>=1. else cap*ratio)
		else:
			part.visible = ratio>=.98 or (part is Label3D and part.position.y+.3<cap*ratio)

func _look(eye: Vector3,target: Vector3) -> void:
	_at = target
	_eye = eye
	_zoom = 1.
	_angle = 0.
	_pitch = 0.
	elapsed = 0.
	_move()

func _move() -> void:
	var v := _eye-_at
	var radius := v.length()*_zoom
	var azimuth := atan2(v.x,v.z)+_angle
	if _camera_moves:
		azimuth += .11*sin(minf(elapsed*.56,PI*.5))-.055
	var elevation := clampf(asin(v.normalized().y)+_pitch,.04,1.36)
	var offset := Vector3(sin(azimuth)*cos(elevation),sin(elevation),cos(azimuth)*cos(elevation))*radius
	var target := _at
	if mode=="shop":
		var basis := Basis.looking_at(-offset)
		target -= (basis.x*.20+basis.y*.064)*radius
	game.cam.position = target+offset
	game.cam.look_at(target)

func _process(dt: float) -> void:
	if mode=="dispute":
		_finish_coordination(dt)
		return
	var previous := elapsed
	elapsed += dt
	if mode=="shop" and _assembly>=0:
		var p := minf(elapsed/(1.3 if _assembly<=2 else .65),1.)
		_reveal(yard.groups[_assembly],p)
		if p>=1.: _assembly = -1
	if _camera_moves and previous<3.: _move()

func _tour(step: int) -> void:
	if mode=="base":
		for j in 6:
			tour = posmod(tour+1+step,6)-1
			if tour<0 or _owns(tour): break
		if tour<0: _look(Vector3(15.5,15.8,34),Vector3(0,1.7,0))
		else: _look(LOT[tour]+OFFSET[tour],LOT[tour])
		_layout()
	elif mode=="review":
		for j in range(1,9):
			var id := posmod(scene_id+j*step,8)
			if game.firm.invoices[id]:
				review(id)
				break

func _next() -> void:
	if mode=="dispute":
		if _leaving: return
		_leaving = true
		residents.depart()
		_layout()
	elif mode=="base":
		sheet.show()
		sheet.shopping = true
		sheet.choose(tour if tour>=0 else sheet.product)
	else: _return()

func _return() -> void:
	if mode=="dispute":
		if _leaving: return
		# No job or fee has been committed. Reuse this intact preview.
		sheet.show()
		sheet.select(scene_id)
	elif mode=="base" and from_shop:
		sheet.show()
		sheet.choose(sheet.product)
	else:
		var index: int = sheet.selected
		game.open_stages(index)

func handle(event: InputEvent) -> bool:
	if mode=="": return false
	if mode=="dispute":
		if event is InputEventKey and event.pressed and not event.echo:
			if event.keycode==KEY_ESCAPE: _return()
			elif event.keycode in [KEY_ENTER,KEY_SPACE]: _next()
		return true
	if event is InputEventKey and event.pressed and not event.echo:
		if mode=="shop": return false
		if event.keycode==KEY_ESCAPE: _return()
		elif event.keycode in [KEY_ENTER,KEY_SPACE]: _next()
		elif event.keycode==KEY_RIGHT: _tour(1)
		elif event.keycode==KEY_LEFT: _tour(-1)
		return true
	if event is InputEventMouseButton:
		if event.button_index in [MOUSE_BUTTON_LEFT,MOUSE_BUTTON_RIGHT]: _drag = event.pressed
		elif event.pressed and event.button_index in [MOUSE_BUTTON_WHEEL_UP,MOUSE_BUTTON_WHEEL_DOWN]:
			_zoom = clampf(_zoom*(.9 if event.button_index==MOUSE_BUTTON_WHEEL_UP else 1.11),.56,1.5)
			_move()
	elif event is InputEventMouseMotion and _drag:
		_drag = (event.button_mask & (MOUSE_BUTTON_MASK_LEFT|MOUSE_BUTTON_MASK_RIGHT))!=0
		if _drag:
			_angle -= event.relative.x*.006
			_pitch += event.relative.y*.004
			_move()
	return mode!="shop"

func _layout() -> void:
	if not panel.visible: return
	var w := panel.size.x
	var y := panel.size.y-90.
	if mode=="dispute":
		_button(back,Vector2(32,20),"‹  返回委托",not _leaving)
		_button(proceed,Vector2(w*.5+163,y-29),"协调安置并开工",not _leaving,224.)
		earlier.hide()
		inspect.hide()
		panel.queue_redraw()
		return
	_button(back,Vector2(32,20),"‹  返回采购" if mode=="base" and from_shop else "‹  返回委托",true)
	_button(proceed,Vector2(w-254,y),"采购与升级" if mode=="base" else ("回总览" if scene_id==7 else "下一单"),mode!="review",216.)
	var turn: bool = (mode=="review" and game.firm.invoices.count(0)<7) or (mode=="base" and (game.firm.levels.max() or game.firm.facilities.has(true)))
	_button(earlier,Vector2(w*.5-190,y),"‹   上一处",turn)
	_button(inspect,Vector2(w*.5+10,y),"下一处   ›",turn)
	panel.queue_redraw()

func _button(b: Button,p: Vector2,caption: String,active: bool,width:=180.) -> void:
	b.position = p
	b.size = Vector2(width,54)
	b.visible = active
	b.accessibility_name = caption

func _label(s: String,r: Rect2,px: int,tint: Color,alignment:=HORIZONTAL_ALIGNMENT_LEFT) -> void:
	var font: Font = game.desk.bold
	panel.draw_string(font,Vector2(r.position.x,r.get_center().y+(font.get_ascent(px)-font.get_descent(px))*.5),s,alignment,r.size.x,px,tint)

func _paint() -> void:
	var w := panel.size.x
	var h := panel.size.y
	if mode=="dispute":
		_paint_coordination(w,h)
		_paint_buttons()
		return
	var name_text: String = "回访  ·  "+TITLES[scene_id]
	if mode=="base": name_text = "顺拆工程  ·  公司基地" if tour<0 else sheet.board.item_name(tour)
	var status: String
	if mode=="base": status = "可用资金    "+sheet.board.money(game.firm.cash)
	else: status = "数月后    ·    已建成"
	var x := 237.
	panel.draw_style_box(_shade,Rect2(x,20,420,54))
	_label(name_text,Rect2(x+19,20,384,54),24,PAPER)
	panel.draw_style_box(_shade,Rect2(w-307,20,269,54))
	_label(status,Rect2(w-297,20,249,54),20,MINT,HORIZONTAL_ALIGNMENT_CENTER)
	_paint_buttons()
	_label_hint(h)

func _paint_coordination(w: float,h: float) -> void:
	var x := w*.5-412.
	var y := h-148.
	panel.draw_style_box(_shade,Rect2(x,y,824,112))
	var line := "消防巷该打通，可搬出来后我们住哪儿？" if scene_id==3 else "我们也盼着建食堂。能先把周转房定下来吗？"
	var note := "街道可提供周转房，公司无需付费。"
	if _leaving:
		line = "周转房落实了，我们同意交房。"
		note = "等住户离开后开工。"
	_label(line,Rect2(x+26,y+14,535,45),21,PAPER)
	_label(note,Rect2(x+26,y+57,535,39),17,MINT)

func _paint_buttons() -> void:
	for b: Button in [back,proceed,earlier,inspect]:
		if not b.visible: continue
		var rect := b.get_rect()
		var primary := b==proceed
		var bg := (AMBER if primary else DARK) if not b.is_hovered() else MINT
		panel.draw_rect(rect,bg)
		_label(b.accessibility_name,rect,20,DARK if primary or b.is_hovered() else PAPER,HORIZONTAL_ALIGNMENT_CENTER)

func _label_hint(h: float) -> void:
	panel.draw_style_box(_shade,Rect2(32,h-84,240,43))
	_label("拖动环视   ·   滚轮缩放",Rect2(32,h-84,240,43),16,PAPER,HORIZONTAL_ALIGNMENT_CENTER)
