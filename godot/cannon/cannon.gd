extends Node3D
## One tool owns the deployed rig, firing gesture, live balls and predicted arc.
const Rig = preload("res://cannon/rig.gd")
const Ball = preload("res://cannon/ball.gd")
const PAD := AABB(Vector3(-23.,0.,-36.),Vector3(54.,0.,9.))
const HOME := Vector3(21,0,-32)
const COURT := AABB(Vector3(-8.,0.,14.),Vector3(16.,0.,7.))
const ALLEY := Vector3(-4.8,0.,17.)
const CHARGE_TIME := .94
const MIN_SPEED := 12.
const MAX_SPEED := 49.
const GOLD := Color("#ffbf55")
const MINT := Color("#81fadd")

var game
var rig := Rig.new()
var balls: Array[Ball] = []
var deployed := false
var valid := true
var charging := false
var power := 0.
var charge_seconds := CHARGE_TIME
var direction := Vector3.BACK
var shots := 0
var full_shots := 0
var bounces := 0
var cooldown := 0.
var preview: Array[Vector3] = []
var _next_preview := 0.
var _target := Vector3(0,10,-11)
var aim_pos := Vector2.ZERO
var _last_contact := Vector3.ZERO
var _ping := 0.
var _ricochet := false
var close_view := false
var tracked := false
var bank_index := -1
var metal_bank := false
var risk := false
var village := false
var pad := PAD
var home := HOME
var face := -11.5

func _ready() -> void:
	game = get_parent()
	add_child(rig)
	process_physics_priority = 3
	clear(false)

func clear(enabled: bool) -> void:
	for b in balls: b.queue_free()
	balls.clear()
	visible = enabled
	set_physics_process(enabled)
	deployed = false
	close_view = false
	tracked = false
	valid = true
	cancel()
	cooldown = 0.
	shots = 0
	full_shots = 0
	bounces = 0
	_ping = 0.
	village = enabled and game.tower.village
	pad = COURT if village else PAD
	home = ALLEY if village else HOME
	face = 5.6 if village else -11.5
	rig.position = home
	_target = Vector3(0,7,face)
	_aim()

func cancel() -> void:
	charging = false
	risk = false
	preview.clear()
	power = 0.
	_next_preview = 0.

func relocate() -> void:
	cancel()
	if close_view: toggle_camera()
	if tracked: wide_camera()
	deployed = false
	valid = true
	tracked = false

func wide_camera() -> void:
	game.follow = false
	game._manual = false
	game.aim = Vector3(0,9.35,6.) if village else Vector3(6.,22.,-9.)
	game.yaw = PI-.105 if village else -.49
	game.pitch = .09 if village else .125
	game.distance = 50. if village else 91.
	game._view()

func toggle_camera() -> void:
	close_view = not close_view
	if not close_view:
		wide_camera()
		return
	game.follow = false
	game._manual = false
	if village:
		game.aim = Vector3(0.,7.5,5.6)
		game.pitch = .035
		game.yaw = PI + clampf(-rig.position.x*.018,-.145,.145)
		game.distance = 29.5
		game._view()
		return
	var target := Vector3(0.,8.,-11.)
	var left := 1. if rig.position.x>0. else -1.
	game.aim = rig.position.lerp(target,.51)+Vector3.UP*1.5
	game.pitch = .165
	game.yaw = (.58 if game.tower.arcade_ball else -.58)*left
	game.distance = clampf(rig.position.distance_to(target)*1.13,34.,51.)
	game._view()

func _aim() -> void:
	direction = (_target-rig.pivot()).normalized()
	var flat := Vector3(direction.x,0,direction.z).normalized()
	if flat.is_zero_approx(): flat = Vector3.BACK
	var angle := clampf(asin(direction.y),deg_to_rad(-25. if game.tower and game.tower.site_id==6 else -8.),deg_to_rad(84.))
	direction = flat*cos(angle)+Vector3.UP*sin(angle)
	rig.aim(direction)

func point(pos: Vector2) -> void:
	var cam: Camera3D = game.cam
	var eye := cam.project_ray_origin(pos)
	var ray := cam.project_ray_normal(pos)
	aim_pos = pos
	if deployed and game.tower.plan:
		var plane := Plane(Vector3.UP,10.8) if game.tower.plan.court else Plane(Vector3.BACK,5.6)
		var pt = plane.intersects_ray(eye,ray)
		valid = pt!=null
		if not valid:
			preview.clear()
			risk = false
			return
		_target = pt
		_aim()
		if game.tower.plan.court:
			# High branch of the ballistic arc, accounting for the barrel
			# length. Short charges fall short of the selected landing point.
			var diff: Vector3 = pt-rig.pivot()
			var across := diff*Vector3(1,0,1)
			var v := 32.
			var g := -Ball.GRAVITY.y
			var d := across.length()
			var a := 1.4
			for step in 4:
				var run := d-Rig.REACH*cos(a)
				var rise := diff.y+Ball.R-Rig.REACH*sin(a)
				var delta := pow(v,4)-g*(g*run*run+2.*rise*v*v)
				if delta<0. or run<.1: break
				a = atan2(v*v+sqrt(delta),g*run)
				direction = across.normalized()*cos(a)+Vector3.UP*sin(a)
			rig.aim(direction)
		_next_preview = 0.
		return
	if not deployed:
		var at = Plane(Vector3.UP,0).intersects_ray(eye,ray)
		valid = at!=null and pad.grow(.45).has_point(at)
		if at!=null:
			rig.position = at.clamp(pad.position,pad.end)
		_target = Vector3(0,7,face)
	else:
		var target: Dictionary = game.tower.ray(eye,ray)
		if village:
			var side: Dictionary = game.tower.neighbors.ray(eye,ray)
			if side and (not target or eye.distance_squared_to(side.at)<eye.distance_squared_to(target.at)):
				target = side
				# A few pixels of recoil at the corner can move the ray
				# through a gap onto the far shop. Preserve the front-plane
				# aim there. The ball can still hit and damage the shop.
				if game.tower.arcade_ball and game.tower.fixed and ray.z<-.65 and side.at.z<face-.5:
					var front = Plane(Vector3.BACK,face).intersects_ray(eye,ray)
					if front!=null and absf(front.x)<=face+.1 and front.y>=0. and front.y<=25.2:
						target = {}
		if target:
			_target = target.at
		else:
			# Outside the building silhouette continue aiming on its front
			# plane, including the strip below its base for bank shots.
			var plane := Plane(Vector3.BACK,face) if absf(ray.z)>.45 else Plane(cam.global_basis.z,Vector3.ZERO)
			var at = plane.intersects_ray(eye,ray)
			if at==null: return
			_target = at
	_aim()
	_next_preview = 0.

func deploy() -> void:
	if not valid:
		rig.position = home
		_aim()
	valid = true
	deployed = true
	if (village or game.tower.arcade_ball) and not game._manual:
		game.start_dolly()
		toggle_camera()
		game.end_dolly()
	_aim()
	_next_preview = 0.

func press(pos: Vector2) -> void:
	point(pos)
	if not deployed:
		if valid: deploy()
		else: game.order.message("请点选路面标线内的炮位，或按空格就位")
		return
	if game.tower.plan and not valid: return
	if cooldown>0. or charging or balls.size()>=8:
		game.order.message("正在装填")
		return
	game.order.info_time = 0.
	charging = true
	power = 0.
	_next_preview = 0.

func speed() -> float:
	return lerpf(MIN_SPEED,32. if game.tower.plan and game.tower.plan.court else MAX_SPEED,power if charging else 1.)

func fire(pos: Vector2) -> bool:
	if not charging: return false
	if game.tower.plan or pos.distance_squared_to(aim_pos)>1.: point(pos)
	if game.tower.plan and not valid:
		cancel()
		return false
	var ball := Ball.new()
	shots += 1
	ball.name = "Shot%d"%shots
	ball.serial = shots
	ball.full = power>=1.
	if ball.full: full_shots += 1
	add_child(ball)
	ball.position = rig.muzzle()
	ball.velocity = direction*speed()
	balls.append(ball)
	rig.recoil()
	game.fx.cannon_fire(ball.position,direction,power)
	game.jolt(.23+.32*power,0.,ball.position)
	cooldown = .29
	cancel()
	return true

func impact(ball: Ball,hit: Dictionary,w: float) -> void:
	_last_contact = hit.at
	_ping = .32
	_ricochet = ball.bounces>0
	game.order.last_point = hit.at
	game.jolt(.23+.55*w,.042 if w>.48 else 0.,hit.at)

func _physics_process(dt: float) -> void:
	cooldown = maxf(0.,cooldown-dt)
	if charging: power = minf(1.,power+dt/charge_seconds)
	_ping -= dt
	for i in range(balls.size()-1,-1,-1):
		var b := balls[i]
		if not b.step(self,dt):
			balls.remove_at(i)
			b.queue_free()

func update_preview(dt: float) -> void:
	if not deployed or game._is_drag or cooldown>0. or not valid:
		preview.clear()
		return
	_next_preview -= dt
	if _next_preview>0.: return
	_next_preview = .046 if charging else .115
	preview.clear()
	var v := direction*speed()
	var p := rig.muzzle()
	var sky: bool = game.tower.plan and game.tower.plan.court
	var h := .057 if sky else (.031 if village else .073)
	bank_index = -1
	metal_bank = false
	risk = false
	for i in (88 if sky else (54 if village else 30)):
		var move := (v+Ball.GRAVITY*(h*.5))*h
		var hit := Ball.sweep(game.tower,p,move)
		if hit:
			preview.append(hit.center)
			if hit.has("neighbor"):
				risk = true
				break
			var road: bool = not hit.has("part") and not hit.get("pile",false)
			if bank_index<0 and (road or Ball.hard_face(game.tower,hit)):
				bank_index = preview.size()-1
				metal_bank = not road
				p = hit.center+hit.normal*.005
				v += Ball.GRAVITY*(h*hit.fraction)
				v = Ball.bank(v-hit.velocity,hit.normal,road,.77 if road else .82)+hit.velocity
				continue
			break
		p += move
		v += Ball.GRAVITY*h
		preview.append(p)

func _project(at: Vector3) -> Vector2:
	return game.cam.unproject_position(at)

func _ring(canvas: Control,at: Vector3,r: float,tint: Color) -> void:
	if game.cam.is_position_behind(at): return
	var p := _project(at)
	canvas.draw_arc(p,r,0,TAU,44,Color("#122033bb"),4.,true)
	canvas.draw_arc(p,r,0,TAU,44,tint,1.9,true)

func draw_on(canvas: Control) -> void:
	var cam: Camera3D = game.cam
	var col := Color("#ff6543") if risk else (Color("#fff6c2") if power>=1. else (GOLD if charging else MINT))
	if not deployed:
		var outline := PackedVector2Array()
		for pos: Vector3 in [pad.position,Vector3(pad.end.x,0,pad.position.z),pad.end,Vector3(pad.position.x,0,pad.end.z)]:
			if cam.is_position_behind(pos): return
			outline.append(_project(pos))
		if absf(cam.position.y)>.1:
			canvas.draw_colored_polygon(outline,Color(MINT,.105))
		outline.append(outline[0])
		canvas.draw_polyline(outline,Color("#101a2aaa"),4.,true)
		canvas.draw_polyline(outline,MINT,1.75,true)
		var p := _project(rig.pivot())
		var text := "点击架设" if valid else "移入标线内"
		var tint := MINT if valid else Color("#ff8567")
		canvas.draw_line(p+Vector2(0,-26),p+Vector2(0,-48),tint,1.7,true)
		canvas.draw_rect(Rect2(p+Vector2(-60,-78),Vector2(120,30)),Color("#0b1725ed"))
		canvas.draw_string(game.marks.base_font,p+Vector2(-60,-57),text,HORIZONTAL_ALIGNMENT_CENTER,120,16,tint)
	elif preview:
		for i in preview.size()-1:
			if cam.is_position_behind(preview[i]): continue
			var pt := _project(preview[i])
			canvas.draw_circle(pt,3.8,Color("#121f32a8"),true,-1,true)
			canvas.draw_circle(pt,2.25,MINT if not risk and bank_index>=0 and i>=bank_index else col,true,-1,true)
		if bank_index>=0:
			_ring(canvas,preview[bank_index],9. if metal_bank else 6.,MINT)
			if metal_bank and not risk and not cam.is_position_behind(preview[bank_index]):
				canvas._hint(_project(preview[bank_index]),"弹回",MINT)
		_ring(canvas,preview.back(),10.,col)
		if risk and game.order.claims.is_empty() and not cam.is_position_behind(preview.back()):
			canvas._hint(_project(preview.back()),"邻楼  ·  赔偿风险",col)
	for b in balls:
		for j in range(1,b.trail.size()):
			if cam.is_position_behind(b.trail[j-1]) or cam.is_position_behind(b.trail[j]): continue
			var f := float(j)/b.trail.size()
			canvas.draw_line(_project(b.trail[j-1]),_project(b.trail[j]),Color(MINT if b.bounces>0 else GOLD,.79*f),3.5*f,true)
		if not cam.is_position_behind(b.position):
			var radius := _project(b.position).distance_to(_project(b.position+cam.global_basis.x*Ball.R))
			if radius<12.: _ring(canvas,b.position,radius+2.,Color(GOLD,.83))
	if _ping>0.:
		_ring(canvas,_last_contact,11.+(.32-_ping)*72.,Color(MINT if _ricochet else GOLD,_ping/.32))
