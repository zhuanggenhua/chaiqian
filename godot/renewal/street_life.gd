extends RefCounted
## A public footpath outside the work area. Only physical hits and the
## in-game blast radius count, never a click or a predicted trajectory.
const Walker = preload("res://renewal/pedestrian.gd")
const COST := 350
var game
var walkers: Array[Walker] = []
var alert := Button.new()
var layer := Control.new()
var stage := -1
var evacuating := false
var clearing := false
var _extent := 0.
var _last := {}
var _toast := 0.
var _anchor := Vector3.ZERO
var _notice := ""
var _charge := ""
var _colour := Color("#ffe5bd")

func setup(owner: Node) -> void:
	game = owner
	game.contract_hud.add_child(layer)
	layer.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	layer.mouse_filter = Control.MOUSE_FILTER_IGNORE
	layer.add_child(alert)
	alert.focus_mode = Control.FOCUS_NONE
	alert.accessibility_name = "疏导行人"
	alert.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	alert.self_modulate.a = 0.
	alert.size = Vector2(224,48)
	alert.pressed.connect(clear_path)
	alert.mouse_entered.connect(layer.queue_redraw)
	alert.mouse_exited.connect(layer.queue_redraw)
	layer.draw.connect(_paint)
	layer.hide()

func start(index: int) -> void:
	stop()
	if index<0: return
	stage = index
	_extent = 12.85 if stage>=3 else 21.6
	if not walkers:
		for i in 6:
			var w := Walker.new()
			w.dress(i)
			game.add_child(w)
			walkers.append(w)
	for i in walkers.size():
		var p := walkers[i]
		p.visible = true
		p.claimed = false
		p.alarm = false
		p.direction = 1. if i%2==0 else -1.
		p.pace = 1.02+i*.103
		var z := 7.08 if stage>=3 else (-14.35 if stage==1 else -20.1)
		var x: float = [-.203,.28,-.77,.91,-.5,.63][i]*_extent
		if stage>=3:
			# The deployment lane stays clear. Both shopfronts retain a walkway.
			x = (-1. if i%2==0 else 1.)*(7.85+floori(i/2.)*1.95)
			z = 7.19+floori(i/2.)*.21
		p.position = Vector3(x,.065,z-.47*(i%2))
		p.step(0.)
	layer.show()
	alert.show()
	layer.queue_redraw()

func stop() -> void:
	stage = -1
	_toast = 0.
	evacuating = false
	clearing = false
	_last.clear()
	for p in walkers: p.hide()
	layer.hide()

func clear_path() -> void:
	if stage<0 or game.order.state!="active" or evacuating: return
	evacuating = true
	clearing = true
	for p in walkers:
		p.direction = 1. if p.position.x>0. else -1.
		p.alarm = true
	alert.hide()
	_toast = 2.1
	_notice = "正在疏导，可先装炸弹，等人离开再起爆" if stage==0 else "正在疏导，请等行人离场"
	_colour = Color("#ffe5bd")
	layer.queue_redraw()

func _bill(p: Walker) -> void:
	if p.claimed: return
	p.claimed = true
	var job = game.order
	var amount: int = game.firm.compensate(COST)
	job.affected += 1
	job.public_claims += amount
	job.company_cash = game.firm.cash
	job.hud_time = 0.
	_anchor = p.position
	_charge = "−¥%d"%amount
	_notice = "行人受伤   −¥%d     公司余额  ¥%d"%[amount,job.company_cash]
	_colour = Color("#ff956c")
	_toast = 3.25
	if "--commissions-test" in OS.get_cmdline_user_args():
		print("PEDESTRIAN stage=",stage+1," paid=",amount," balance=",job.company_cash," frame=",Engine.get_process_frames())
	layer.queue_redraw()

func hazard(point: Vector3,radius: float) -> void:
	if stage<0 or not game.order.active or game.order.state!="active" or point.y>radius+4.: return
	for p in walkers:
		if not p.visible: continue
		var at := p.position
		at.y += clampf(point.y-at.y,.16,1.6)
		var dist := at.distance_to(point)
		if dist<=radius+.24: _bill(p)
		if dist<radius+3.8:
			p.alarm = true
			p.direction = signf(p.position.x) if stage>=3 else (1. if p.position.x>point.x else -1.)

func tick(dt: float) -> void:
	if stage<0: return
	if game.order.state!="active":
		layer.hide()
		return
	var live := 0
	for p in walkers:
		if not p.visible: continue
		live += 1
		p.step(dt)
		if absf(p.position.x)>_extent:
			if p.alarm:
				p.hide()
			else:
				p.position.x = _extent*signf(p.position.x)
				p.direction = -signf(p.position.x)
		elif stage>=3 and absf(p.position.x)<7.6:
			p.direction = signf(p.position.x)
	for ball in game.cannon.balls:
		var id: int = ball.get_instance_id()
		var at: Vector3 = ball.position
		var old: Vector3 = _last.get(id,at)
		if minf(at.y,old.y)<2.4 and at.distance_squared_to(old)>.000001:
			for p in walkers:
				if not p.visible: continue
				var near := Geometry3D.get_closest_point_to_segment(p.position+Vector3.UP,old,at)
				if near.distance_squared_to(p.position+Vector3.UP)<1.55: hazard(near,.56)
		_last[id] = at
	if not live and alert.visible: alert.hide()
	# Clearance follows the last walker, not a fixed message timeout.
	if clearing and not live:
		clearing = false
		if _toast<=0. or _colour.g>.8:
			_notice = "通道已清空"
			_colour = Color("#91eacc")
			_toast = 1.1
	if _toast>0.:
		_toast -= dt/Engine.time_scale
		layer.queue_redraw()
		if clearing and _toast<=0.:
			_notice = "正在疏导，请等行人离场"
			_colour = Color("#ffe5bd")
			_toast = .5
	if not live and _toast<=0.: layer.hide()

func _paint() -> void:
	if stage<0: return
	var x := layer.size.x-250
	if alert.visible:
		alert.position = Vector2(x,93)
		var r := alert.get_rect()
		layer.draw_rect(r,Color("#243935f0") if not alert.is_hovered() else Color("#35534ef0"))
		layer.draw_rect(Rect2(x,93,4,48),Color("#ffae66"))
		layer.draw_string(game.desk.bold,Vector2(x+4,124),"疏导行人   ·   误伤赔 ¥350",HORIZONTAL_ALIGNMENT_CENTER,216,16,Color("#ffdfb9"))
	if _toast>0.:
		var r := Rect2(layer.size.x*.5-194,108,388,46)
		layer.draw_rect(r,Color("#152421f2"))
		layer.draw_string(game.desk.bold,r.position+Vector2(0,30),_notice,HORIZONTAL_ALIGNMENT_CENTER,r.size.x,18,_colour)
		if _colour.g<.75:
			var xy: Vector2 = game.cam.unproject_position(_anchor+Vector3.UP*(2.2+3.25-_toast))
			layer.draw_string_outline(game.desk.bold,xy-Vector2(55,0),_charge,HORIZONTAL_ALIGNMENT_CENTER,110,20,5,Color("#281e1a"))
			layer.draw_string(game.desk.bold,xy-Vector2(55,0),_charge,HORIZONTAL_ALIGNMENT_CENTER,110,20,_colour)
