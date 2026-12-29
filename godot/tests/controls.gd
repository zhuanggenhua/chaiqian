extends SceneTree
## Run with --headless --fixed-fps 90 --script res://tests/controls.gd.
var failed := false

func _initialize() -> void:
	call_deferred("_test")

func check(ok: bool, message: String) -> void:
	if not ok:
		push_error(message)
		failed = true

func key(code: Key) -> void:
	var input := InputEventKey.new()
	input.keycode = code
	input.pressed = true
	root.push_input(input)
	input.pressed = false
	root.push_input(input)

func click() -> void:
	var input := InputEventMouseButton.new()
	input.button_index = MOUSE_BUTTON_LEFT
	input.position = root.get_visible_rect().size*.5
	input.pressed = true
	root.push_input(input, true)
	input.pressed = false
	root.push_input(input, true)

func _test() -> void:
	if change_scene_to_file(ProjectSettings.get_setting("application/run/main_scene"))!=OK:
		quit(1)
		return
	await scene_changed
	await process_frame
	var game = current_scene
	if game.order.active or game.desk.visible: key(KEY_L)
	key(KEY_1)
	click()
	check(game.sites.size()==1 and game.sites[0].radius==game.RADII[0], "Light click")
	key(KEY_BACKSPACE)
	check(game.sites.is_empty(), "Undo")
	key(KEY_3)
	click()
	key(KEY_SPACE)
	for i in 4:
		await process_frame
		if game.tower._task>=0: break
	check(game.tower._task>=0 or game.tower.removed>0, "Mouse to detonator")
	key(KEY_R)
	await physics_frame
	check(game.tower.removed==0 and game.sites.is_empty() and game.tower._task<0,"Reset while firing")
	key(KEY_F)
	key(KEY_H)
	key(KEY_T)
	check(game.tower.frame_only and not game.hud_on and game.slow, "Inspect")
	key(KEY_T)
	key(KEY_H)
	var original_steps := Engine.max_physics_steps_per_frame
	var rate := Engine.physics_ticks_per_second
	key(KEY_D)
	check(game.queue.size()==2 and not game.tower.frame_only, "Demo after inspection")
	# Headless frames can run faster than the voxel worker's wall time.
	# Keep the same 230 free simulation steps and bound the worker wait.
	var deadline := Time.get_ticks_msec()+3000
	var available := 230
	while available>0 and Time.get_ticks_msec()<deadline:
		await physics_frame
		if game.tower.releases>0: break
		if game.tower._task<0: available -= 1
	check(game.tower.releases>0 and game.follow, "Demo releases simulated body")
	await process_frame
	await process_frame
	check(Engine.max_physics_steps_per_frame==mini(original_steps,4) and Engine.physics_ticks_per_second==rate,"Step budget changed the solver rate")
	key(KEY_R)
	await process_frame
	await process_frame
	check(Engine.max_physics_steps_per_frame==original_steps,"Retry left the catch-up limit active")
	# --fixed-fps can run hundreds of simulated frames in a single audio
	# callback. Let the mixer consume the stops from R in wall-clock time.
	var buffer_seconds := AudioServer.get_time_since_last_mix()+AudioServer.get_time_to_next_mix()
	var drained := Time.get_ticks_usec()+ceili(1e6*maxf(.16,AudioServer.get_output_latency()+buffer_seconds*6.))
	while Time.get_ticks_usec()<drained: await process_frame
	check(game.tower.dynamic_count()==0 and not game.follow and game.tower.reserve>0., "Restart from collapse")
	print("CONTROLS passed=",not failed)
	quit(int(failed))
