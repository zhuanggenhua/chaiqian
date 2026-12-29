extends SceneTree
## --headless --fixed-fps 90 --script res://tests/cannon_controls.gd
## Drive the main viewport. Never call the tool's fire or placement methods.
const Ball = preload("res://cannon/ball.gd")
const Contracts = preload("res://tests/contracts.gd")
var game
var gun
var job
var checks := 0
var failures := 0

func _initialize() -> void:
	call_deferred("_run")

func check(ok: bool, label: String) -> void:
	checks += 1
	if not ok:
		failures += 1
		push_error(label)

func key(code: Key) -> void:
	var e := InputEventKey.new()
	e.keycode = code
	for down: bool in [true, false]:
		e.pressed = down
		root.push_input(e, true)

func move(p: Vector2, held := false) -> void:
	var e := InputEventMouseMotion.new()
	e.position = p
	e.global_position = p
	if held: e.button_mask = MOUSE_BUTTON_MASK_LEFT
	root.push_input(e, true)

func button(p: Vector2, down: bool) -> void:
	var e := InputEventMouseButton.new()
	e.position = p
	e.global_position = p
	e.button_index = MOUSE_BUTTON_LEFT
	e.pressed = down
	if down: e.button_mask = MOUSE_BUTTON_MASK_LEFT
	root.push_input(e, true)

func click(p: Vector2) -> void:
	move(p)
	button(p, true)
	button(p, false)

func screen(point: Vector3) -> Vector2:
	return game.cam.unproject_position(point)

func _change_while_flying(code: Key, label: String) -> void:
	check(not gun.balls.is_empty(), label + " needs a live shot")
	var sent: Array = gun.balls.duplicate()
	key(code)
	await process_frame
	await process_frame
	check(gun.balls.is_empty() and not gun.charging and not gun.deployed, label + " clears tool")
	check(gun.shots == 0 and gun.preview.is_empty(), label + " clears counters and arc")
	for b in sent:
		check(not is_instance_valid(b), label + " frees projectile")
	for child in gun.get_children():
		check(not child is Ball, label + " leaves no untracked mesh")

func _placement() -> void:
	key(KEY_3)
	await process_frame
	check(job.active and job.job == 2 and job.tool == 2 and gun.visible, "3 enters cannon job")
	key(KEY_1)
	key(KEY_2)
	check(job.tool == 2, "other tools are unavailable")
	click(screen(Vector3(0, 20, -10)))
	check(not gun.valid and not gun.deployed and not job.started, "reject off-pad point")
	var spot: Vector3 = gun.HOME + Vector3.LEFT * 3.
	click(screen(spot))
	check(gun.deployed and gun.rig.position.distance_to(spot) < .01, "place on road")
	check(gun.shots == 0 and not gun.charging and not job.started, "placement costs no shot or time")
	key(KEY_C)
	check(not gun.deployed, "C reopens placement")
	key(KEY_SPACE)
	check(gun.deployed and gun.shots == 0 and not job.started, "Space deploys without firing")

func _charging() -> void:
	var low := screen(Vector3(3, 8, -11.5))
	var high := screen(Vector3(-6, 34, -11.5))
	move(low)
	var before: Vector3 = gun.direction
	button(low, true)
	for i in 6: await physics_frame
	check(gun.charging and gun.power > 0. and gun.power < .3, "press starts charge")
	move(high, true)
	check(gun.direction.y > before.y + .1, "move while held changes elevation")
	var slow: Button = game.contract_hud.get_node("Contract/slow")
	var hud := slow.get_global_rect().get_center()
	move(hud, true)
	check(root.gui_get_hovered_control() == slow, "actual HUD receives pointer")
	button(hud, false)
	check(not gun.charging and gun.shots == 0 and not job.started and not game.slow, "release over HUD cancels")
	move(high)
	button(high, true)
	for i in 4: await physics_frame
	key(KEY_C)
	button(high, false)
	check(not gun.deployed and not gun.charging and gun.balls.is_empty(), "relocation cancels held shot")
	key(KEY_SPACE)
	button(high, true)
	for i in 5: await physics_frame
	button(high, false)
	check(job.uses == 1 and job.started and gun.balls.size() == 1, "weak release fires once")
	if gun.balls.is_empty(): return
	var weak: Ball = gun.balls.front()
	var weak_speed := weak.velocity.length()
	check(not weak.full and weak_speed < gun.MAX_SPEED * .5, "tap fires weak shot")
	click(high)
	check(gun.shots == 1 and job.uses == 1 and not gun.charging, "reload blocks duplicate shots")
	await _change_while_flying(KEY_R, "reset")
	check(job.job == 2 and not job.started and job.uses == 0 and gun.visible, "retry stays on fresh cannon job")
	key(KEY_SPACE)
	move(low)
	button(low, true)
	move(high, true)
	for i in ceili(gun.CHARGE_TIME * Engine.physics_ticks_per_second) + 5: await physics_frame
	check(gun.charging and gun.power == 1. and gun.shots == 0 and not gun.preview.is_empty(), "hold at cap until release")
	var expected: Vector3 = gun.direction
	button(high, false)
	check(gun.balls.size() == 1 and gun.full_shots == 1 and job.uses == 1, "full release fires once")
	if gun.balls.is_empty(): return
	var full: Ball = gun.balls.front()
	check(full.full and full.velocity.is_equal_approx(expected * gun.MAX_SPEED), "full launch follows latest aim")
	print("LAUNCH weak=", weak_speed, " full=", full.velocity.length(), " direction=", expected)
	var origin := full.position
	key(KEY_C)
	for i in 3: await physics_frame
	check(not gun.deployed and is_instance_valid(full) and gun.balls.has(full) and full.position != origin,
			"C does not erase an already fired ball")
	await _change_while_flying(KEY_PAGEUP, "switch job")
	check(job.job == 1 and not gun.visible and job.uses == 0 and not job.started, "job switch clears input")

func _burst() -> void:
	# High short shots clear the muzzle without hitting the office.
	var sky := screen(Vector3(18, 48, -11.5))
	for i in 8:
		click(sky)
		for tick in 28: await physics_frame
	check(gun.cooldown <= 0. and gun.balls.size() == 8, "eight simultaneous live shots after reload")

func _limit() -> void:
	key(KEY_3)
	key(KEY_SPACE)
	await _burst()
	click(screen(Vector3(18, 48, -11.5)))
	check(gun.shots == 8 and job.uses == 8 and not gun.charging, "reject ninth live shot")
	# Moving the base leaves existing trajectories alone. They must still
	# expire, release their mesh nodes and free a slot for the next launch.
	var old: Array = gun.balls.duplicate()
	key(KEY_C)
	await physics_frame
	check(not gun.deployed and gun.balls.size() == 8, "relocation cannot bypass projectile limit")
	for tick in ceili((Ball.MAX_AGE + .1) * Engine.physics_ticks_per_second):
		if gun.balls.is_empty(): break
		await physics_frame
	await process_frame
	await process_frame
	check(gun.balls.is_empty() and old.all(func(b): return not is_instance_valid(b)), "in-flight shots retire after relocation")
	key(KEY_SPACE)
	await _burst()
	check(gun.shots == 16 and job.uses == 16, "retired shots free their slots")
	await _change_while_flying(KEY_L, "lab")
	check(not job.active and not gun.visible and game.hud.visible, "lab input mode")
	key(KEY_L)
	check(job.active and job.job == 2 and gun.visible and gun.balls.is_empty(), "return to cannon job")

func _concurrent_pick() -> void:
	var glass := screen(Vector3(-2.,5.24,-10.31))
	var pane: Dictionary = job.pick(glass)
	check(pane.has("part") and pane.part.material==game.tower.Surface.GLASS and not job.charges.can_mount(pane),"Glass is not a mounting surface")
	click(glass)
	check(job.charges.marked.is_empty() and not job.started and job.uses==0 and game.tower.removed==0,"A glass click neither installs nor fires")
	for world: Vector3 in [Vector3(4.,37.,-10.3),Vector3(-4.,24.,-10.3)]:
		var p := Contracts.surface_near(job,screen(world))
		check(p.is_finite(),"Find a solid member in the viewport")
		if not p.is_finite(): return
		var hit: Dictionary = job.pick(p)
		var count: int = job.charges.marked.size()
		click(p)
		check(job.charges.marked.size()==count+1 and job.charges.marked.back().id==hit.part.id,"Mount follows the clicked member")
	check(job.uses==0 and job.charges.marked.size()==2 and game.tower._task<0,"Placement cannot cut the tower")
	key(KEY_E)
	check(game.tower._task>=0 and job.charges.busy(),"Second contact retained during a worker cut")
	var deadline := Time.get_ticks_msec()+3000
	while (job.charges.busy() or game.tower._task>=0) and Time.get_ticks_msec()<deadline:
		await process_frame
	var blasts: Array = game.tower.history.filter(func(e): return e.event=="cut")
	check(job.uses==2 and blasts.size()==2,"both clicks applied exactly once")
	if blasts.size()==2:
		check(blasts[0].point!=blasts[1].point and blasts[1].quantity>blasts[0].quantity,"Duplicate or empty second blast")
	key(KEY_R)
	await process_frame
	check(job.uses==0 and not job.charges.busy() and not job.charges.marked,"reset clears deferred blast")

func _run() -> void:
	if change_scene_to_file(ProjectSettings.get_setting("application/run/main_scene")) != OK:
		quit(1)
		return
	await scene_changed
	await process_frame
	game = current_scene
	gun = game.cannon
	job = game.order
	if game.desk.visible:
		click(game.desk.stages.company.get_global_rect().get_center())
		await process_frame
		click(game.desk.buttons.practice.get_global_rect().get_center())
		await process_frame
	await _concurrent_pick()
	await _placement()
	await _charging()
	await _limit()
	# Drain the prior job's mixer stops even when simulated time is accelerated.
	var period := AudioServer.get_time_since_last_mix() + AudioServer.get_time_to_next_mix()
	var end := Time.get_ticks_usec() + ceili(1e6 * maxf(.16, AudioServer.get_output_latency() + period * 6.))
	while Time.get_ticks_usec() < end: await process_frame
	print("CANNON_CONTROLS checks=", checks, " failures=", failures)
	quit(int(failures != 0))
