extends Node
## Opt-in measurement driver attached to the normal game only for --trial=.
## Timed runs never copy pixels or encode an image.
var game
var mode: String
var output: String
var t := -1.3
var last := 0
var shot := -1
var started := false
var stats: Array = []
var captures := [0., .53, .89, 1.35, 2.25, 3.5, 4.65, 5.6, 6.45, 7.5, 9.6, 11.8, 14.9]
var finished := false

func begin(scene: Node,what: String) -> void:
	game = scene
	mode = what
	for s in OS.get_cmdline_user_args():
		if s.begins_with("--out="): output = s.trim_prefix("--out=")
	assert(output.is_absolute_path())
	DirAccess.make_dir_recursive_absolute(output)
	if mode in ["clean","film"]: game.action("hide")
	if mode=="near":
		game.action("hide")
		game.pitch = .126
		game.yaw = .36
		game.aim = Vector3(2.,14.,-10.4)
		game.distance = 11.
		game._view()
		captures = [0.,.55,1.5,2.7,4.,5.]
	if mode=="start": captures=[0.]
	if mode=="nearfilm":
		game.action("hide")
		game.pitch=.12
		game.yaw=.48
		game.aim=Vector3(1.9,14.22,-10.34)
		game.distance=9.2
		game._view()
	print("OFFICE ", RenderingServer.get_video_adapter_name()," ",RenderingServer.get_current_rendering_driver_name()," ",RenderingServer.get_current_rendering_method()," ",game.get_viewport().size," ",ProjectSettings.get_setting("physics/3d/physics_engine"))

func _capture(i: int) -> void:
	await RenderingServer.frame_post_draw
	var image: Image = game.get_viewport().get_texture().get_image()
	var path := output.path_join("view-%02d.png"%i)
	if image.save_png(path)!=OK: get_tree().quit(2)

func _process(dt: float) -> void:
	if finished: return
	t += dt
	var now := Time.get_ticks_usec()
	if t<0.:
		last = now
		return
	var tower = game.tower
	var metrics: Viewport = game.get_viewport()
	var draws: int = metrics.get_render_info(Viewport.RENDER_INFO_TYPE_VISIBLE,Viewport.RENDER_INFO_DRAW_CALLS_IN_FRAME)
	var faces: int = metrics.get_render_info(Viewport.RENDER_INFO_TYPE_VISIBLE,Viewport.RENDER_INFO_PRIMITIVES_IN_FRAME)
	if last and started:
		stats.append([t,(now-last)*.001,draws,faces,tower.dynamic_count(),tower.splits,tower.removed,Engine.get_physics_frames(),tower._task>=0])
	last = now
	if not started:
		started = true
		if mode=="stress":
			game.action("heavy")
			for h: float in [46.,33.,19.,6.]:
				for x: float in [7.8,-7.8]:
					game.place(tower.ray(Vector3(x,h,-28.),Vector3.BACK),game.mode)
			assert(game.sites.size()==8)
			game.action("fire")
		elif mode not in ["near","nearfilm","start"]:
			game.preset()
		elif mode in ["near","nearfilm"]:
			game.place(tower.ray(Vector3(2.,14.25,-24),Vector3.BACK),0)
			game._begin(.4)
	if mode in ["clean","marks","near","start"] and shot+1<captures.size() and t>=captures[shot+1]:
		shot += 1
		_capture(shot)
	if t>(.25 if mode=="start" else (5.3 if mode in ["near","nearfilm"] else 15.5)):
		_finish()

func _finish() -> void:
	finished = true
	var tower = game.tower
	var ordered: Array[float] = []
	var total := 0.
	var slow := 0
	var worst := []
	for f: Array in stats:
		total += f[1]
		if f[1]>16.67: slow += 1
		if worst.is_empty() or f[1]>worst[1]: worst=f
		ordered.append(f[1])
	ordered.sort()
	var n := ordered.size()
	var summary := {"frames":n,"avg_fps":1000.*n/total,"p95_ms":ordered[ceili(.95*n)-1],"p99_ms":ordered[ceili(.99*n)-1],
		"max_ms":ordered[-1],"peak_frame":worst,"over_16ms":slow,"released":tower.releases,"fractures":tower.splits,
		"impacts":tower.crushes,"active_peak":tower.peak_bodies,"max_tilt":tower.max_tilt,"voxels":tower.removed,
		"max_joint_angle":tower.max_fold,"critical_level":tower.critical_level+1,"critical_margin":tower.critical_margin,
		"secondary_cuts":tower.secondary_cuts,"panels_lost":tower.broken_panels,"jolt_debris":tower.debris.pool.size(),
		"max_commit_ms":tower.max_apply_ms,"max_request_ms":tower.max_request_ms,"max_split_ms":tower.max_split_ms}
	print("RESULT ",JSON.stringify(summary))
	var file := FileAccess.open(output.path_join("trial.json"),FileAccess.WRITE)
	file.store_string(JSON.stringify({"mode":mode,"summary":summary,"gpu":RenderingServer.get_video_adapter_name(),"engine":Engine.get_version_info().string,
		"size":str(game.get_viewport().size),"driver":RenderingServer.get_current_rendering_driver_name(),"renderer":RenderingServer.get_current_rendering_method(),
		"events":tower.history,"columns":["elapsed_s","frame_ms","draws","triangles","bodies","splits","removed","physics_tick","worker"],"frames":stats}))
	file.close()
	# Stop the impact producer first. Otherwise contacts can restart audio
	# on the very last physics tick while the audio thread drains.
	game.set_process(false)
	game.set_physics_process(false)
	tower.set_physics_process(false)
	await game.fx.drain_for_exit()
	get_tree().quit()
