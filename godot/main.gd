extends Node3D
const Tower = preload("res://office/tower.gd")
const Street = preload("res://village/street.gd")
const Trial = preload("res://tests/trial.gd")
const WorkOrder = preload("res://office/work_order.gd")
const ContractHud = preload("res://hud/contract_hud.gd")
const Dispatch = preload("res://office/dispatch.gd")
var order: WorkOrder
var contract_hud: ContractHud
var firm := preload("res://office/firm.gd").new()
const Visit = preload("res://renewal/visit.gd")
var renewal: Visit
var desk: Dispatch
var lab_button: Button
const RADII := [1.48,4.6,8.1]
const AIM := Vector3(0,27.,0)
@onready var tower: Tower = $Office
@onready var cam: Camera3D = $Camera3D
@onready var fx = $Blast
@onready var cannon = $Cannon
@onready var marks = $Sites/Marks
@onready var hud = $HUD
var mode := 1
var sites: Array[Dictionary] = []
var queue: Array[Dictionary] = []
var hud_on := true
var aim := AIM
var yaw := .60
var pitch := -.08
var distance := 96.
var stabilizer := 0.
var follow := false
var slow := false
var bench
var notice := ""
var mouse_pos := Vector2(-500,-500)
var _interval := 0.
var _ui_time := 0.
var _hint_time := 0.
var _picking := false
var _playing := false
var _fps := 0.
var _ticks := 0
var _alarm := 0.
var _last_fps := 0
var _is_drag := false
var _releases := 0
var _orbit := 0.
var _spare: Tower.Catalogue
var _spare_ready := false
var _street_ready := false
var street: Node3D
var _hit_stop := 0.
var _hit_lock := 0.
var _phase := 0.
var _pulse := 0.
var _lean := Vector2.ZERO
var _cut_in := 0.
var _start_pose: Transform3D
var _dolly_target: Transform3D
var _manual := false
var feedback_count := 0
const DEFAULT_FOV := 48.

# With a positive user cap and no VSync, wait only for the spare time
# left AFTER the simulation due on this frame. A post-present sleep in
# front of a two-tick frame would charge both ticks to the same deadline.
var _pace_hz := 0
var _deadline := 0.

func _pace_submission() -> void:
	if Engine.max_fps or DisplayServer.window_get_vsync_mode()!=DisplayServer.VSYNC_DISABLED:
		_stop_pacing()
		return
	var now := Time.get_ticks_usec()
	var period := 1000000./_pace_hz
	if now-_deadline>period: _deadline = now
	var spare := int(_deadline)-now
	if spare>0: OS.delay_usec(spare)
	_deadline += period

func _stop_pacing() -> void:
	if not _pace_hz: return
	if not Engine.max_fps: Engine.max_fps = _pace_hz
	_pace_hz = 0
	get_tree().process_frame.disconnect(_pace_submission)

func _ready() -> void:
	# Release templates disable arbitrary --script paths. Exercise the same
	# PCK and native listener with the three bundled headless fixtures.
	if DisplayServer.get_name()=="headless" and get_tree().get_script()==null:
		var fixture := OS.get_environment("CQ_BED_SUITE")
		if fixture in ["office_jolt","bed_live","bed_replay"]:
			var tree := get_tree()
			tree.set_script(load("res://tests/"+fixture+".gd"))
			queue_free()
			if not tree.has_method("_run"):
				push_error("Cannot start bundled physics fixture")
				tree.quit(1)
			else:
				tree.call_deferred("_run")
			return
	renewal = Visit.new()
	order = WorkOrder.new()
	contract_hud = ContractHud.new()
	desk = Dispatch.new()
	lab_button = Button.new()
	_held_input = ImpactInput.new()
	if Engine.max_fps>0 and DisplayServer.get_name()!="headless" and DisplayServer.window_get_vsync_mode()==DisplayServer.VSYNC_DISABLED and not OS.has_feature("movie") and not "--fixed-fps" in OS.get_cmdline_args():
		_pace_hz = Engine.max_fps
		Engine.max_fps = 0
		get_tree().process_frame.connect(_pace_submission)
		print("FRAME_PACE hz=",_pace_hz)
	_bind_tower()
	_held_input.process_mode = Node.PROCESS_MODE_WHEN_PAUSED
	add_child(_held_input)
	marks.camera = cam
	marks.sites = sites
	hud.action.connect(action)
	add_child(contract_hud)
	$Sites.add_child(order)
	order.setup(self,contract_hud)
	var args := OS.get_cmdline_user_args()
	var test := "--playthrough" in args or "--stages-test" in args or "--village-test" in args or "--career-test" in args or "--exercise" in args or "--gun-test" in args or get_tree().get_script()!=null
	firm.open("" if test or "--commissions-test" in args else firm.SAVE)
	add_child(desk)
	desk.setup(self)
	add_child(renewal)
	renewal.setup(self)
	if "--arcade" in args or "--playthrough" in args or "--stages-test" in args:
		desk.stages.free_select()
	hud.add_child(lab_button)
	lab_button.position = Vector2(26,254)
	lab_button.size = Vector2(139,39)
	lab_button.text = "返回委托  [L]"
	lab_button.add_theme_font_override("font",marks.base_font)
	lab_button.focus_mode = Control.FOCUS_NONE
	lab_button.pressed.connect(_return_to_jobs)
	order.leave()
	_view()
	if DisplayServer.get_name()!="headless": _prime_draws()
	_last_fps = Time.get_ticks_usec()
	var lab := "--lab" in OS.get_cmdline_user_args()
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--trial="):
			lab = true
			bench = Trial.new()
			add_child(bench)
			bench.begin(self,arg.get_slice("=",1))
	if not lab:
		if ("--block" in args or "--chain" in args) and not "--stages-test" in args: start_block("--chain" in args)
		elif "--village" in args: start_practice(3)
		elif "--cannon" in args or "--gun-test" in args: start_practice(2)
		elif "--practice" in args or "--exercise" in args: start_practice(0)
		elif "--company" in args: open_office(false,true)
		else: open_stages(desk.stages.selected,true)
	if "--commissions-test" in args:
		add_child(preload("res://tests/commissions.gd").new())
	elif "--playthrough" in args:
		add_child(preload("res://tests/playthrough.gd").new())
	elif "--stages-test" in args:
		add_child(preload("res://tests/stages.gd").new())
	elif "--village-test" in args:
		add_child(preload("res://tests/village.gd").new())
	elif "--career-test" in args:
		add_child(preload("res://tests/career.gd").new())
	if "--exercise" in OS.get_cmdline_user_args():
		add_child(preload("res://tests/contracts.gd").new())
	if "--gun-test" in OS.get_cmdline_user_args():
		add_child(preload("res://tests/cannon.gd").new())
	_refresh()

func open_stages(index: int,initial := false) -> void:
	order.leave()
	_is_drag = false
	hud.hide()
	marks.hide()
	lab_button.hide()
	if not initial: reset_stage(index)
	desk.select_stage(index)

func reset_stage(index: int) -> void:
	site(mini(index,3),index,true)

func start_stage(index: int) -> void:
	if renewal.visiting(): return
	if index<0 or index>=desk.stages.rows.size(): return
	if desk.stages.campaign and (desk.stages.shopping or not firm.available(index)): return
	desk.hide()
	order.begin(mini(index,3),desk.stages.campaign,index)

func open_office(upgrade := false,initial := false) -> void:
	order.leave()
	if not initial: _reset((order.job if upgrade else firm.current())==3)
	_is_drag = false
	hud.visible = false
	marks.visible = false
	lab_button.visible = false
	desk.open(upgrade,order.job if upgrade else firm.current())

func view_site(index: int,shop: bool,stage := -1) -> void:
	renewal.close()
	site(index,stage)
	renewal.prepare_site(stage if desk.stages.campaign else -1)
	if stage>=6:
		tower.plan.camera(self,true)
		return
	if index==3:
		yaw = PI-.124
		pitch = .095
		distance = 46.
		aim = Vector3(0,12.2,2)
		_view()
		aim += cam.global_basis.x*(3. if shop else .85)
		_view()
		return
	yaw = [.57,.23,-.49][index]
	pitch = [.25,.095,.31][index]
	distance = [112.,105.,114.][index]
	aim = Vector3(0,26.,0)
	_view()
	aim += cam.global_basis.x*(11. if shop else 3.)
	_view()

func start_contract() -> void:
	if not desk.visible or not firm.ready(firm.signed_job): return
	desk.hide()
	order.begin(firm.signed_job,true)

func start_practice(index: int) -> void:
	desk.hide()
	order.begin(index)

# All plots share a single World3D. Fracture geometry stays in each
# building's rest coordinates. Only the pick/contact/FX boundary translates.
var block: Array[Tower] = []
var _firing: Tower

func _block_monitor(enabled: bool) -> void:
	var monitor := hud.get_node("Monitor")
	monitor.get_node("Asset").text = "BLOCK   03" if enabled else "OFFICE  01"
	monitor.get_node("LevelTitle").text = "楼间撞击" if enabled else "最弱楼层"
	monitor.get_node("MarginTitle").text = "撞损体素" if enabled else "承载余量"

# Derived from the office envelope, metres: 26.99 wide by 23.155
# deep including parapets. Each road has its own clear walk on both sides.
const OFFICE_PITCH := 37.5
const SIDE_PITCH := 44.0
var row_site := false
var block_step := 0
var _hold_ticks := 0
var _fixed_impact := "--legacy-hit-scale" not in OS.get_cmdline_user_args()

# Only collect events during our own impact stop. Replay them through
# the normal viewport before simulation resumes, including GUI picking.
class ImpactInput extends Node:
	var pending: Array[InputEvent] = []
	func _input(event: InputEvent) -> void:
		if get_parent()._hold_ticks<=0: return
		if event is InputEventKey or event is InputEventMouse or event is InputEventScreenTouch or event is InputEventScreenDrag:
			# Callers can reuse an event for the release. Snapshot it here
			# so the pause cannot turn a press/release pair into two releases.
			pending.append(event.duplicate() as InputEvent)
			get_viewport().set_input_as_handled()

var _held_input: ImpactInput

# Pause whole physics ticks on impact. Scaling a fraction of a render
# frame used to change the contact solver and the release order.
func _block_hold() -> void:
	if _hold_ticks>0:
		if not get_tree().paused: get_tree().paused = true
		_hold_ticks -= 1
		if _hold_ticks==0:
			get_tree().paused = false
			get_tree().physics_frame.disconnect(_block_hold)
			var events := _held_input.pending
			_held_input.pending = []
			for event in events: get_viewport().push_input(event,true)


# Configure the carrier type before Tower enters the tree. The support
# and curtain contact paths can each be isolated for replay comparisons.
func _configure_plot(plot: Tower) -> void:
	var options := OS.get_cmdline_user_args()
	plot._seat_reactions = "--legacy-seats" not in options
	plot._curtain_contact = "--legacy-curtains" not in options

func start_block(row := false) -> void:
	row_site = row
	block_step = 0
	desk.hide()
	order.leave()
	_reset(false,-1,true)
	block.append(tower)
	_block_monitor(true)
	var offsets := [Vector3(2.5,0,-OFFICE_PITCH),Vector3(SIDE_PITCH,0,2.)]
	if row: offsets[1] = Vector3(-1.5,0,-2.*OFFICE_PITCH)
	$District.set_campus(2 if row else 1,OFFICE_PITCH,SIDE_PITCH)
	for offset: Vector3 in offsets:
		var peer := Tower.new()
		peer.name = "Office%d"%(1+block.size())
		peer.position = offset
		_configure_plot(peer)
		add_child(peer)
		block.append(peer)
		peer.impact.connect(func(p,n,e): _contact(p+offset,n,e))
		peer.material_break.connect(func(p,n,m,e): fx.material_break(p+offset,n,m,e))
		peer.completed.connect(_completed.bind(peer))
	for a in block:
		for b in block:
			if a!=b: a.peers.append(b)
		a.fixed_commit = true
		a.connect_tiles()
		a.set_physics_process(false)
	aim = Vector3(12.,26.,-14.)
	yaw = -2.22
	pitch = .29
	distance = 119.
	if row:
		aim = Vector3(0,27,-OFFICE_PITCH)
		distance = 111.
		yaw = -1.77
	_manual = true
	_view()
	_show("街区试验  ·  左键布点  空格起爆  右键旋转")
	_refresh()

func _pick(origin: Vector3,dir: Vector3) -> Dictionary:
	if not block: return tower.ray(origin,dir)
	var limit := 9999.
	var closest := {}
	for plot in block:
		var hit := plot.ray(origin-plot.position,dir,limit)
		if not hit: continue
		hit.at += plot.position
		var depth := origin.distance_to(hit.at)
		if depth>=limit: continue
		hit.plot = plot
		limit = depth
		closest = hit
	return closest

func _completed(plot: Tower) -> void:
	if not block or plot==_firing:
		_firing = null
		_after()

func start_lab() -> void:
	desk.hide()
	site(0)
	order.leave()
	_home()
	_refresh()

func _return_to_jobs() -> void:
	_reset(order.job==3)
	order.begin(order.job)

func _prime_draws() -> void:
	# Submit the actual mesh layouts once inside an opaque floor. This
	# lets the driver build the fracture and particle pipelines at startup.
	var stub := Node3D.new()
	add_child(stub)
	stub.position = tower.floors[0].pos
	stub.scale = Vector3.ONE*.01
	var sample := Tower.Volume.new(Vector3.ONE,.25)
	sample.carve(Vector3(.49,.41,.5),.65)
	var surface := sample.mesh()
	Street.prime_draws(stub,surface)
	Tower.Tenement.prime_draws(stub)
	# A plain window and a mineral cut use different vertex layouts.
	# Slabs and posts carry an additional UV2 stream (chipped rim / steel).
	# Warm both Forward+ pipelines before the first handoff.
	var slab := Tower.Volume.new(Vector3(1.,.31,1.),.15)
	slab.finish = Tower.Volume.Finish.SLAB
	slab.carve(Vector3(.4,0.,.42),.48)
	var section := slab.mesh()
	for patch: ArrayMesh in [surface,section]:
		for i in patch.get_surface_count():
			patch.surface_set_material(i,tower.cut_mat if patch.surface_get_name(i)=="cut" else tower.skin)
	for geo: Mesh in [surface,section,tower.debris.meshes[0]]:
		var instance := MeshInstance3D.new()
		instance.mesh = geo
		stub.add_child(instance)
	if tower.rigid_skin:
		# Warm the rigid handoff on the same chipped UV2 and cut layouts.
		var rigid := MeshInstance3D.new()
		rigid.mesh = section
		for i in section.get_surface_count():
			rigid.set_surface_override_material(i,tower.rigid_cut if section.surface_get_name(i)=="cut" else tower.rigid_skin)
		stub.add_child(rigid)
	fx.prime_draws(stub)
	if tower.rods: tower.rods.prime_draws(stub)
	await RenderingServer.frame_post_draw
	stub.queue_free()

func _bind_tower() -> void:
	tower.impact.connect(_contact)
	tower.material_break.connect(fx.material_break)
	tower.completed.connect(_completed.bind(tower))

func _contact(at: Vector3,n: Vector3,energy: float) -> void:
	if order and order.active and energy>.4: renewal.hazard(at,energy*1.3)
	fx.crush(at,n,energy)
	if energy>.64 and tower.releases>0 and at.y<4.5:
		jolt(energy*.97,.067,at)
	else: jolt(energy*.33,0.,at)

# Keep the office solver on whole physics ticks during hit stop.
# UI, aiming and camera vibration continue on the real clock.
func jolt(strength: float,hold: float,at: Vector3) -> void:
	if desk.visible or (order.active and order.state!="active"): return
	if strength>=stabilizer:
		_lean = Vector2(clampf((at-aim).dot(cam.global_basis.x)/9.,-1.,1.),1.)
		_phase = 0.
	stabilizer = maxf(stabilizer,strength)
	if hold<=0. or _hit_lock>0. or slow or cannon.charging or _is_drag: return
	_hit_stop = hold
	_hit_lock = .53
	_pulse = strength
	feedback_count += 1

func stop_accents() -> void:
	_hit_stop = 0.
	_hit_lock = 0.
	_cut_in = 0.
	_pulse = 0.
	Engine.time_scale = .30 if slow else 1.

func _after() -> void:
	if tower.releases>_releases:
		_releases = tower.releases
		_alarm = 2.4
		follow = not _manual and not tower.plan and (not tower.fixed or not order.active)
		if not cannon.tracked: _orbit = yaw
		jolt(.70,.072,aim)
		_show("失稳  ·  楼组脱离")
	if queue.is_empty(): _playing = false
	_picking = true

func _show(text: String) -> void:
	notice = text
	_hint_time = 1.5

func start_dolly() -> void:
	_start_pose = cam.transform

func end_dolly() -> void:
	_dolly_target = cam.transform
	cam.transform = _start_pose
	_cut_in = .36

func _view() -> void:
	var offset := Vector3(sin(yaw)*cos(pitch),sin(pitch),-cos(yaw)*cos(pitch))
	cam.position = aim+offset*distance
	cam.position.y = maxf(1.0,cam.position.y)
	cam.look_at(aim)
	cam.fov = DEFAULT_FOV-_pulse*1.25
	if stabilizer>.003:
		var size := stabilizer*(.24 if cannon.charging or _is_drag else 1.)
		cam.rotate_object_local(Vector3.RIGHT,size*(cos(_phase*58.)*.012+sin(_phase*109.)*.004))
		cam.rotate_object_local(Vector3.UP,size*(sin(_phase*79.)*.008-_lean.x*.004))
		cam.rotate_object_local(Vector3.BACK,size*sin(_phase*53.)*.005)

func site(index: int,stage := -1,rebuild := false) -> void:
	var layout := stage if stage>=6 else -1
	var flags := OS.get_cmdline_user_args()
	var individual := "--office-cells" in flags or (stage==0 and not desk.stages.campaign and "--grouped-office" not in flags)
	if stage==0 and not desk.stages.campaign and individual and "--stock-office" not in flags:
		layout = Tower.TRANSFER_OFFICE
	if rebuild or block or tower.village!=(index==3) or tower.site_id!=layout or tower.individual_bays!=individual:
		_reset(index==3,layout,false,individual)

func _reset(village := false, layout := -1, campus := false, individual := false) -> void:
	_cancel_block_hold()
	_firing = null
	for plot in block:
		plot.peers.clear()
		if plot!=tower:
			remove_child(plot)
			plot.queue_free()
	if block:
		_block_monitor(false)
		$District.set_campus(0,OFFICE_PITCH,SIDE_PITCH)
	block.clear()
	cannon.clear(false)
	slow = false
	stop_accents()
	_manual = false
	feedback_count = 0
	follow = false
	_releases = 0
	_alarm = 0.
	_playing = false
	queue.clear()
	sites.clear()
	marks.hover = {}
	fx.clear_all()
	remove_child(tower)
	tower.queue_free()
	tower = Tower.new()
	if individual: tower.individual_bays = true
	if campus: _configure_plot(tower)
	tower.village = village
	tower.site_id = layout
	fx.courtyard = village
	$District.set_village(village)
	if village:
		if not street:
			street = Street.new()
			add_child(street)
		else:
			street.restore()
		street.visible = true
	else:
		if street: street.hide()
		tower.catalogue = _spare
		_spare = null
		_spare_ready = false
	tower.name = "Office"
	add_child(tower)
	if village: tower.configure_neighbors(Street.plots()).damaged.connect(order.damaged)
	_bind_tower()
	_home()
	_show("楼体已复原")

func _home() -> void:
	aim = AIM
	yaw = .60
	pitch = -.08
	distance = 96.
	stabilizer = 0.
	_view()
	_picking = true

func place(hit: Dictionary,kind: int) -> void:
	if hit.is_empty() or _playing: return
	if sites.size()>=8:
		_show("一次最多布置 8 处")
		return
	sites.append(site_anchor(hit,kind))
	marks.queue_redraw()

func site_anchor(hit: Dictionary,kind: int) -> Dictionary:
	var i := hit.duplicate()
	i.radius = RADII[kind]
	if i.has("part") and not i.get("pile",false):
		var deck_pose: Transform3D = i.get("plot",tower).unit_of[i.part.cell].motion
		i.rest_normal = (deck_pose.basis*i.part.surface_basis(i.get("rest_local",i.local))).inverse()*i.normal
	return i

func preset() -> void:
	if tower.removed or _playing or tower._task>=0: _reset()
	_home()
	if tower.frame_only: tower.set_frame(false)
	_hint_time = 0.
	sites.clear()
	for x: float in [-2.,-9.2]:
		place(tower.ray(Vector3(x,5.24,-28),Vector3.BACK),1)
	_begin(.39)

func _begin(delay: float) -> void:
	if sites.is_empty():
		_show("请先点选楼体布点")
		return
	_playing = true
	queue.assign(sites)
	_interval = delay
	_refresh()
	marks.queue_redraw()
	marks.hover = {}

# A secondary cut from the preceding tick may own the contact map.
# Drain all sites before publishing it. The normal physics callback
# recognises an already drained tick. A fresh cut still gets a full step.
func prepare_site_input(plot: Tower) -> void:
	if plot._task<0 or not block or not Engine.is_in_physics_frame(): return
	for peer in block: peer.collect_block_contacts()
	plot.prepare_input()

func _advance_queue(dt: float) -> void:
	_interval -= dt
	if queue.is_empty() or _interval>0.: return
	var target: Tower = queue.front().get("plot",tower)
	prepare_site_input(target)
	if target._task<0: _fire()

func _fire() -> void:
	var shot: Dictionary = queue.pop_front()
	sites.pop_front()
	var where: Vector3 = _site_point(shot)
	var plot: Tower = shot.get("plot",tower)
	var local := where-plot.position
	if plot.detonate(local,shot.normal,shot.radius):
		_firing = plot
		fx.blast(where,shot.normal,shot.radius)
		plot.debris.burst(local,shot.normal,clampf(shot.radius/7.,.14,1.),Vector3.ZERO)
		stabilizer = maxf(stabilizer,minf(.73,shot.radius*.096))
	elif queue.is_empty(): _playing=false
	_interval = .64
	marks.queue_redraw()

func _site_point(site: Dictionary) -> Vector3:
	if site.get("pile",false): return site.at
	var plot: Tower = site.get("plot",tower)
	var pose: Transform3D = plot.unit_of[site.part.cell].motion
	if site.has("rest_normal"): site.normal = pose.basis*(site.part.surface_basis(site.get("rest_local",site.local))*site.rest_normal)
	var point: Vector3 = site.part.deformed_point(site.rest_local) if site.has("rest_local") else site.local
	return plot.position+pose*point

func action(key: String) -> void:
	match key:
		"light","normal","heavy":
			mode = ["light","normal","heavy"].find(key)
			_picking = true
		"undo":
			if not _playing and sites: sites.pop_back()
		"fire":
			if not _playing: _begin(0.)
		"demo":
			if block:
				start_block()
				for x: float in [-2.,-9.2]: place(_pick(Vector3(x,5.24,-11.3),Vector3.BACK),1)
				_begin(.39)
			else: preset()
		"reset":
			if block: start_block(row_site)
			else: _reset()
		"slow":
			slow = not slow
			stop_accents()
		"frame":
			tower.set_frame(not tower.frame_only)
			for plot in block:
				if plot!=tower: plot.set_frame(tower.frame_only)
			_picking = true
		"hide":
			hud_on = not hud_on
			marks.visible = hud_on
			if hud: hud.set_hud(hud_on)
	_refresh()
	marks.queue_redraw()

func _notification(what: int) -> void:
	if what==NOTIFICATION_APPLICATION_FOCUS_OUT and is_node_ready():
		cannon.cancel()
		order.stroke = {}
		_is_drag = false

func _input(event: InputEvent) -> void:
	# Keep inspection available even while the selected tool has GUI focus.
	if event is InputEventKey and event.keycode==KEY_V and event.pressed and not event.echo and order.active and order.stage==0 and not desk.visible:
		order.command("camera")
		get_viewport().set_input_as_handled()
		return
	if _cut_in>0. and event is InputEventMouseButton and event.pressed:
		_cut_in = 0.
		_view()
	# A stroke may finish over the HUD, where unhandled input has no release.
	if order.active and (cannon.charging or not order.stroke.is_empty()) and event is InputEventMouseButton and event.button_index==MOUSE_BUTTON_LEFT and not event.pressed:
		if get_viewport().gui_get_hovered_control()!=null:
			cannon.cancel()
			order.stroke = {}
		else:
			order.finish_use(event.position)
		get_viewport().set_input_as_handled()

func _unhandled_input(event: InputEvent) -> void:
	if renewal.handle(event): return
	if event is InputEventKey and event.pressed and not event.echo and event.keycode in [KEY_B,KEY_N] and (desk.visible or not order.active):
		start_block(event.keycode==KEY_N)
		return
	if desk.visible:
		if event is InputEventKey and event.pressed and not event.echo:
			if desk.stages.visible:
				if desk.stages.shopping:
					if event.keycode==KEY_ESCAPE: desk.stages.toggle_shop()
					elif event.keycode in [KEY_UP,KEY_DOWN]: desk.stages.choose(posmod(desk.stages.product+(1 if event.keycode==KEY_DOWN else -1),desk.stages.goods.size()))
					return
				if event.keycode==KEY_ESCAPE and not desk.stages.campaign: desk.stages.change_mode()
				if event.keycode>=KEY_1 and event.keycode<=KEY_8: desk.stages.select(event.keycode-KEY_1)
				elif event.keycode in [KEY_SPACE,KEY_ENTER]: desk.stages.confirm()
				elif event.keycode in [KEY_UP,KEY_DOWN]: desk.stages.select(posmod(desk.stages.selected+(1 if event.keycode==KEY_DOWN else -1),desk.stages.rows.size()))
				elif event.keycode==KEY_L: start_lab()
				return
			match event.keycode:
				KEY_L: start_lab()
				KEY_3: start_practice(2)
				KEY_4: start_practice(3)
				KEY_ESCAPE:
					if desk.shop: desk.contracts()
					else: desk.select_stage(desk.stages.selected)
		return
	if event is InputEventKey and event.pressed and not event.echo:
		if event.keycode==KEY_ESCAPE:
			if order.active and order.stage>=0: open_stages(order.stage)
			else: open_office()
			return
		if order.active:
			if order.state=="active" and event.keycode in [KEY_Z,KEY_BACKSPACE,KEY_E]:
				order.command("ignite" if event.keycode==KEY_E else "undo")
				return
			if order.state=="active" and event.keycode in [KEY_SPACE,KEY_ENTER] and (tower.plan or order.tool==0):
				order.command("trial" if tower.plan and tower.plan.editing else "ignite")
				return
			if event.keycode in [KEY_SPACE,KEY_ENTER] and order.state!="active":
				order.command("next" if order.state=="won" else "reset")
				return
			var commands := {KEY_1:"blast",KEY_2:"drill",KEY_3:"cannon",KEY_C:"move",KEY_SPACE:"deploy",KEY_V:"camera",KEY_R:"reset",KEY_T:"slow",KEY_F:"frame",KEY_L:"lab",KEY_PAGEUP:"prevjob",KEY_PAGEDOWN:"nextjob"}
			if commands.has(event.keycode): order.command(commands[event.keycode])
			if event.keycode==KEY_D and not order.career and order.stage<0:
				order.command("lab")
				preset()
			return
		if event.keycode==KEY_L:
			_return_to_jobs()
			return
		var keys := {KEY_1:"light",KEY_2:"normal",KEY_3:"heavy",KEY_R:"reset",KEY_SPACE:"fire",KEY_H:"hide",KEY_T:"slow",KEY_F:"frame",KEY_BACKSPACE:"undo",KEY_D:"demo"}
		if keys.has(event.keycode): action(keys[event.keycode])
	if event is InputEventMouseButton:
		mouse_pos = event.position
		if event.button_index in [MOUSE_BUTTON_RIGHT,MOUSE_BUTTON_MIDDLE]:
			_is_drag = event.pressed
			if _is_drag:
				_manual = true
				_cut_in = 0.
				cannon.cancel()
				if cannon.deployed and tower.releases: cannon.tracked = true
		if not event.pressed: return
		_picking = true
		if event.button_index == MOUSE_BUTTON_LEFT and not _playing:
			if order.active:
				order.begin_use(mouse_pos)
				return
			var hit := _pick(cam.project_ray_origin(mouse_pos),cam.project_ray_normal(mouse_pos))
			place(hit,mode)
			_refresh()
		if event.button_index in [MOUSE_BUTTON_WHEEL_UP,MOUSE_BUTTON_WHEEL_DOWN]:
			follow = false
			_manual = true
			_cut_in = 0.
			var toward: bool = event.button_index==MOUSE_BUTTON_WHEEL_UP
			var target := clampf(distance*(.838 if toward else 1.193),4.,175.)
			var hit := _pick(cam.position,cam.project_ray_normal(mouse_pos))
			if toward and not hit.is_empty(): aim = aim.lerp(hit.at,.212)
			distance = target
			_view()
	if event is InputEventMouseMotion:
		mouse_pos = event.position
		_picking = true
		if order.active and not order.stroke.is_empty():
			order.drag(mouse_pos)
			return
		_is_drag = bool(event.button_mask & (MOUSE_BUTTON_MASK_RIGHT|MOUSE_BUTTON_MASK_MIDDLE))
		if not _is_drag and cannon.visible and order.tool==2 and order.state=="active" and not order.charges.editing:
			cannon.point(mouse_pos)
			return
		if event.button_mask & MOUSE_BUTTON_MASK_RIGHT:
			follow = false
			yaw += event.relative.x*.005
			pitch = clampf(pitch+event.relative.y*.004,-.7,1.46)
			_view()
		if event.button_mask & MOUSE_BUTTON_MASK_MIDDLE:
			follow = false
			aim += (cam.basis.y*event.relative.y-cam.basis.x*event.relative.x)*distance*.001
			aim.y = clampf(aim.y,1.,65.)
			_view()

func _refresh() -> void:
	if order.active or desk.visible: return
	if not hud: return
	var title := "准备布点"
	if tower.releases: title = "楼组断裂  %02d"%tower.splits
	elif tower.removed: title = "结构仍有支撑"
	if _playing: title = "正在起爆"
	elif _hint_time>0.: title = notice
	elif sites: title = "按空格起爆"
	if block:
		var total := 0
		var contacts := 0
		var cut := 0
		var moving := 0
		for plot in block:
			total += plot.removed
			contacts += plot.incoming_hits
			cut += plot.incoming_removed
			moving += plot.dynamic_count()
		hud.update_panel({"mode":mode,"count":sites.size(),"cross":contacts,"loss":cut,"voxels":total,
			"bodies":moving,"fps":_fps,"slow":slow,"frame":tower.frame_only,"status":title})
		return
	hud.update_panel({"mode":mode,"count":sites.size(),"level":(tower.critical_level if _alarm>0 else tower.worst)+1,"margin":100.*(tower.critical_margin if _alarm>0 else tower.reserve),
		"voxels":tower.removed,"bodies":tower.dynamic_count(),"fps":_fps,"slow":slow,"frame":tower.frame_only,"status":title})

# Keep the placement view stationary until the upper storeys move.
# Track the live centreline, not a preset time in the first contract.
var _site_close := false
var _site_side := 0.
var _site_zoom := false
var _site_from := Vector3.ZERO
var _site_start := 0.
var _site_manual := false
var _prior_manual := false

func site_detail() -> void:
	follow = false
	if _site_close and not _site_manual and not _manual:
		_site_zoom = not _site_zoom
		return
	if _site_manual:
		_manual = _prior_manual
		aim = _site_from
		distance = _site_start
	else:
		_prior_manual = _manual
		_manual = true
		_site_from = aim
		_site_start = distance
		var hit := _pick(cam.position,cam.project_ray_normal(mouse_pos))
		aim = hit.at if hit.has("at") else Vector3(0.,9.,0.)
		distance = 32.
	_site_manual = not _site_manual
	_view()
	_picking = true

func _track_site(dt: float) -> void:
	if _manual or _is_drag or order.stroke or not order.started: return
	if not _site_close and tower.releases==0: return
	var top := 0.
	var mass := 0.
	var middle := Vector3.ZERO
	var descent := 0.
	var upper := 0.
	var waist := Vector3.ZERO
	var belt := 0.
	for u: Tower.Unit in tower.units:
		if u.retired or u.mass<=0.: continue
		var point := u.motion*u.center
		top = maxf(top,point.y)
		middle += point*u.mass
		mass += u.mass
		if u.level>=5 and u.level<=10:
			waist += point*u.mass
			belt += u.mass
		if u.level>=8:
			descent += (u.center.y-point.y)*u.mass
			upper += u.mass
	if not _site_close:
		if not order.settling and (upper<=0. or descent<upper*3.6): return
		var lean := middle/maxf(.001,mass)
		var side := lean.dot(cam.basis.x)
		_site_side = yaw+(.72 if side>=0. else -.72)
		_site_close = true
	if mass>0.: middle /= mass
	var fall := clampf(1.-top/54.,0.,1.)
	var heap := tower.pile_moment/maxf(.001,tower.pile_mass)
	var focus := middle.lerp(heap,fall*fall)
	focus.y = maxf(3.1,top*.385)
	var range_to_site := lerpf(57.,43.,fall)
	if tower.balance_site:
		# Keep both the pivot and the roof in the shot until the wing
		# comes down. Reserve depth for the nearer edge of the slab.
		focus.y = maxf(3.1,top*.48)
		range_to_site = maxf(range_to_site,13.+(.54*top+1.)/tan(deg_to_rad(DEFAULT_FOV*.5)))
	# Track surviving storeys in material coordinates while the crown
	# rotates past the base. After landing, open back up to the heap.
	var inspection := smoothstep(10.,25.,top) if _site_zoom else 0.
	if belt>0.: focus = focus.lerp(waist/belt,inspection*.86)
	var a := 1.-exp(-dt*(4.+inspection*4.))
	aim = aim.lerp(focus,a)
	pitch = lerpf(pitch,.14+.42*fall,a)
	yaw = rotate_toward(yaw,_site_side,dt*.53)
	distance = lerpf(distance,lerpf(range_to_site,32.,inspection),1.-exp(-dt*3.8))
	_view()
	_picking = true

func _track(dt: float) -> void:
	var center := tower.pile_moment
	var mass := tower.pile_mass
	var top := 0.
	for group in tower.clusters:
		for g in group.physical():
			center += g.body.position*g.mass
			mass += g.mass
			for u in g.units: top = maxf(top,(u.motion*u.center).y)
	center /= maxf(1.,mass)
	center.y = maxf(4.8,top*.485)
	var drop := clampf(1.-top/(26. if tower.village else 56.),0.,1.)
	if tower.village:
		if cannon.charging: return
		# Keep a plumb reference on both sides. Avoid orbiting behind
		# another house when the collapse accelerates towards the viewer.
		yaw = rotate_toward(yaw,_orbit,dt*.43)
		center.x = clampf(center.x,-4.,4.)
		center.z = clampf(center.z,0.,12.)
		center.y = maxf(3.25,top*.51)
		aim = aim.lerp(center,1.-exp(-dt*3.6))
		distance = lerpf(distance,39.-drop*12.,1.-exp(-dt*2.45))
		pitch = lerpf(pitch,.19+.62*drop,1.-exp(-dt*2.8))
		return
	if cannon.visible:
		if cannon.charging: return
		# Turn toward a profile of the fall. With the camera directly
		# in front of the lean, the roof hides every failing seam.
		yaw = rotate_toward(yaw,_orbit,dt*.41)
		center = center.lerp(cannon.rig.pivot(),.12*(1.-drop))
		aim = aim.lerp(center,1.-exp(-dt*2.3))
		distance = lerpf(distance,86.-drop*28.,1.-exp(-dt*1.7))
		pitch = lerpf(pitch,.085+.47*drop*drop,1.-exp(-dt*2.1))
		return
	aim = aim.lerp(center,1.-exp(-dt*3.8))
	distance = lerpf(distance,85.-drop*27.,1.-exp(-dt*1.8))
	pitch = lerpf(pitch,-.08+.405*drop,1.-exp(-dt*2.3))

# Keep the 90 Hz material solver, but return to drawing before eight
# consecutive catch-up steps turn an isolated stall into another one.
# Four steps cover a 30 FPS recording plus one late physics step.
var _prior_step_limit := 0

func _active_collapse(plot: Tower) -> bool:
	return plot.domains.live>0 or (plot.releases>0 and not plot.clusters.is_empty() and
			(plot.clusters.size()>1 or not plot.fixed))

func _office_step_limit(busy: bool) -> void:
	if busy:
		if _prior_step_limit==0 and Engine.max_physics_steps_per_frame>4:
			_prior_step_limit = Engine.max_physics_steps_per_frame
			Engine.max_physics_steps_per_frame = 4
	elif _prior_step_limit:
		Engine.max_physics_steps_per_frame = _prior_step_limit
		_prior_step_limit = 0

func _cancel_block_hold() -> void:
	if _held_input: _held_input.pending.clear()
	if _hold_ticks>0:
		_hold_ticks = 0
		get_tree().physics_frame.disconnect(_block_hold)
		get_tree().paused = false

func _exit_tree() -> void:
	_cancel_block_hold()
	_stop_pacing()
	_office_step_limit(false)

var _overlap_reactions := "--serial-reactions" not in OS.get_cmdline_user_args()

# Drain every building's contacts before any one of them can edit
# a tile or transfer a shape index. Jolt publishes all pairs together.
func _physics_process(_dt: float) -> void:
	if not block:
		if _fixed_impact and tower and not tower.village: _queue_impact_hold()
		return
	block_step += 1
	_hit_lock = maxf(0.,_hit_lock-_dt/Engine.time_scale)
	for plot in block: plot.collect_block_contacts()
	# A render frame can contain zero to several physics ticks. Run
	# the block queue against the same clock as contact and fracture.
	_advance_queue(_dt)
	# Finish shared contact routing before dispatch. Only node-independent
	# packets run concurrently, with one writer per material graph.
	# Overlap earlier packets with main-thread contact sampling and
	# shape preparation of the next site. A packet owns only its site's
	# snapshot. Keep the barrier before any cross-site fracture commit.
	var first := -1
	var last := -1
	for i in block.size():
		if block[i].needs_frame():
			if first<0: first = i
			last = i
	# Only site zero may publish early. Later plots are allowed to
	# observe its updated poses, never the reverse. Their packet workers
	# own no Jolt objects and do not mutate the poses used by peer sweeps.
	var overlap := _overlap_reactions and first==0 and last>first
	for i in block.size():
		var plot: Tower = block[i]
		plot.prepare_tick(_dt)
		if plot.needs_frame(): plot._begin_worker(_dt,overlap or i<last)
	if overlap:
		block[0].join_frame()
		block[0].publish_reactions(_dt)
	for plot in block: plot.join_frame()
	# No fracture, contact remap, notification or shared topology change
	# until every worker has relinquished its material graph.
	for i in block.size(): block[i].finish_tick(_dt,overlap and i==0)
	# The last tower can retire a target on every earlier tower. Commit
	# routes at the district boundary before the next Jolt callback.
	for plot in block:
		if plot._deck_stream: plot.commit_deck_routes()
	_queue_impact_hold()

func _queue_impact_hold() -> void:
	if _hit_stop>0. and _hold_ticks==0 and not get_tree().paused:
		_hold_ticks = 1+maxi(1,roundi(_hit_stop*Engine.physics_ticks_per_second))
		_hit_stop = 0.
		get_tree().physics_frame.connect(_block_hold)

func _process(dt: float) -> void:
	var busy := false
	if not desk.visible and not tower.village:
		if block:
			for plot in block:
				if _active_collapse(plot):
					busy = true
					break
		else: busy = _active_collapse(tower)
	_office_step_limit(busy)
	if desk.visible and not _street_ready: _street_ready = Street.prepare()
	# Prepare the next clean building in small slices while the player
	# reads the contract or chooses equipment. Early retry fills any tail.
	if not _spare_ready and (desk.visible or (order.active and not order.started)):
		if not _spare: _spare = Tower.Catalogue.new()
		_spare_ready = _spare.prepare(72)
	if desk.visible: return
	var real_dt := dt / Engine.time_scale
	if order.active:
		renewal.sweep(dt)
		order.tick(dt)
	# A physics event can arrive just before a long render frame.
	# Only count frames that have actually used the impact time scale.
	if Engine.time_scale<.1: _hit_stop = maxf(0.,_hit_stop-real_dt)
	if not block: _hit_lock = maxf(0.,_hit_lock-real_dt)
	if _cut_in>0.:
		_cut_in = maxf(0.,_cut_in-real_dt)
		if cannon.charging or not cannon.deployed: _cut_in = 0.
		cam.transform = _start_pose.interpolate_with(_dolly_target,smoothstep(.0,1.,1.-_cut_in/.36))
	_phase += real_dt
	var previous_pulse := _pulse
	_pulse = move_toward(_pulse,0.,real_dt*3.6)
	Engine.time_scale = .30 if slow else (.045 if not block and (tower.village or not _fixed_impact) and _hit_stop>0. else 1.)
	var now := Time.get_ticks_usec()
	_ticks += 1
	if now-_last_fps>350000:
		_fps = _ticks*1000000./(now-_last_fps)
		_ticks = 0
		_last_fps = now
	_alarm -= dt
	_hint_time -= dt
	if not block: _advance_queue(dt)
	_ui_time -= dt
	if not tower.plan and cannon.visible and cannon.deployed and tower.releases and not tower.fixed and not cannon.tracked and not _manual and not _is_drag:
		cannon.tracked = true
		var lean := atan2(tower.last_direction.x,-tower.last_direction.z)
		var profile := angle_difference(yaw,lean)
		var offset := profile-PI*.44*signf(profile if absf(profile)>.01 else -1.)
		_orbit = yaw+clampf(offset,-.66,.66)
		if tower.village: _orbit = PI+(.54 if tower.last_direction.x>0. else -.54)
		follow = true
	if order.active and order.stage==0: _track_site(real_dt)
	elif follow: _track(dt)
	stabilizer *= exp(-9.*real_dt)
	if follow or stabilizer>.0001 or previous_pulse>0.: _view()
	if _ui_time<=0.:
		for site in sites: site.at = _site_point(site)
		_ui_time = .115*Engine.time_scale
		_refresh()
		if tower.releases: _picking = true
	if _picking:
		_picking = false
		marks.queue_redraw()
		marks.power = RADII[mode]
		if (cannon.visible and order.tool==2) or _is_drag or _playing or not hud_on or get_viewport().gui_get_hovered_control()!=null:
			marks.hover = {}
		else:
			marks.hover = _pick(cam.position,cam.project_ray_normal(mouse_pos))
	if sites or marks.hover or _is_drag or _playing: marks.queue_redraw()
