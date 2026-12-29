extends SceneTree
## Multiple edits between draws keep the newest physical grid and a live
## displayed mesh. Exercise a second owner, a pause and retirement.
const T = preload("res://office/tower.gd")
var failures := 0

func check(ok: bool, label: String) -> void:
	if ok: return
	failures += 1
	push_error(label)

func _initialize() -> void:
	call_deferred("_run")

func cut(t: T, p: T.Part, offset: float, radius := .41) -> void:
	var job := T.Cut.new()
	job.p = p
	job.origin = Vector3(offset,0,0)
	job.radius = radius
	job.mesher = t.surface_kernel
	t._edits.append(job)
	t._carve(0)
	t._edits.clear()
	check(job.deleted>0,"No change to solid cells")
	t.apply_cut(job)

func _run() -> void:
	var t := T.new()
	t._surface_stream = true
	root.add_child(t)
	t.set_physics_process(false)
	if not t.material_network:
		push_error("Missing native material network")
		quit(1)
		return
	var p := t.floors[113]
	cut(t,p,-2.)
	var panel := p.patch as T.SurfacePatch
	if not panel:
		push_error("Missing cut panel")
		quit(1)
		return
	var before := panel.get_base()
	var first := p.vox.count
	check(before==panel.mesh.get_rid(),"First cut was not visible")
	cut(t,p,-1.)
	cut(t,p,1.)
	check(p.vox.count<first and panel.mesh!=panel.displayed,"Stale solid data")
	check(p.patch==panel and panel.get_base()==before and t._surface_queue.size()==1,"Duplicate or early submission")
	var owner := Node3D.new()
	t.add_child(owner)
	panel.reparent(owner)
	var pose := panel.transform
	paused = true
	RenderingServer.frame_pre_draw.emit()
	paused = false
	check(panel.get_parent()==owner and panel.transform==pose,"Transfer lost the new owner or pose")
	check(panel.get_base()==panel.mesh.get_rid() and panel.mesh==panel.displayed,"Paused hit kept an old mesh")
	check(panel.mesh.get_surface_count()==2,"Missing skin or cut section")
	for i in panel.mesh.get_surface_count():
		var mat := t.cut_mat if panel.mesh.surface_get_name(i)=="cut" else t.skin
		check(panel.mesh.surface_get_material(i)==mat,"Wrong material after transfer")
	var released := panel.mesh
	var grid := p.vox
	cut(t,p,2.)
	cut(t,p,0.,p.size.length()+1.)
	t.publish_motion()
	check(not p.patch and t._retired==1 and t._merged==1 and t._sent==1,"Retired skin submitted or updates lost")
	t.pile.deposit_plate(grid,Transform3D.IDENTITY,Vector3.ZERO,Vector3.ZERO,4.,p.code,released)
	for i in released.get_surface_count():
		var mat := t.rigid_cut if released.surface_get_name(i)=="cut" else t.rigid_skin
		check(released.surface_get_material(i)==mat,"Rigid slab lost its cut or shader")
	t.set_frame(true)
	check(t.rigid_skin.get_shader_parameter("frame_only") and t.rigid_cut.get_shader_parameter("frame_only"),"Rigid frame view")
	t.set_frame(false)
	t.free()
	print("SURFACE_STREAM_TEST failures=",failures)
	quit(int(failures!=0))
