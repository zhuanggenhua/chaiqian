extends SceneTree
## --headless --path godot --script res://tests/fragment_roll.gd
const Plan = preload("res://office/site_plan.gd")
const Pile = preload("res://office/pile.gd")

class Site extends Node3D:
	var pile := Pile.new()
	var cam := Camera3D.new()
	var frame_only := false
	var neighbors = null
	func pick_batch():
		return null
	func ray(eye: Vector3,dir: Vector3,_limit := 9999.,batch=null) -> Dictionary:
		return pile.ray(eye,dir,batch)

class Job extends Control:
	var game: Site
	var info_time := 0.
	var error_text := ""
	func message(value: String) -> void:
		error_text = value

var failures := 0
var checks := 0

func check(ok: bool,label: String) -> void:
	checks += 1
	if not ok:
		failures += 1
		push_error(label)

func _initialize() -> void:
	call_deferred("_run")

func _park(pile: Pile,pose: Transform3D,size: Vector3,material: int) -> Pile.Piece:
	pile._spawn(pose,size,material,Vector3.ZERO,Vector3.ZERO,0,false)
	var p: Pile.Piece = pile.pool.pop_back()
	pile._park(p)
	return p

func _run() -> void:
	var site := Site.new()
	root.add_child(site)
	site.add_child(site.pile)
	site.add_child(site.cam)
	var job := Job.new()
	job.game = site
	site.add_child(job)
	var plan := Plan.new()
	plan.setup(site,6)
	var pose := Transform3D(Basis.from_euler(Vector3(.34,.71,-.24)),Vector3(0,4,0))
	# The real pile shape snaps to 1.80 x .78 x .24. Its end face is
	# too narrow along Z for horizontal pads, but has enough height.
	var piece := _park(site.pile,pose,Vector3(2.,.8,.27),Pile.STONE)
	var end := Vector3.RIGHT*piece.proxy.size.x*.5
	var normal := pose.basis.x
	var point := pose*end
	site.cam.position = point+normal*3.
	site.cam.look_at(point,pose.basis.y)
	var pixel := site.cam.unproject_position(point)
	var hit := site.ray(site.cam.project_ray_origin(pixel),site.cam.project_ray_normal(pixel))
	check(hit.get("piece_id",0)==piece.get_instance_id(),"End face must be visible on the original ray")
	check(not plan.can_mount(hit),"Planning stages must keep loose mounts disabled")
	plan.loose_mounts = true
	check(plan.can_mount(hit),"Narrow concrete end should admit a quarter turn")
	var target := plan.resolve_aim(site.cam,pixel,hit,true)
	check(is_same(target,hit),"A legal turn must preserve the original ray and position")
	plan.edit(job,pixel)
	check(plan.marked.size()==1 and job.error_text.is_empty(),"Preview and click should agree")
	if plan.marked:
		var mount := plan.marked[0]
		check(mount.get("turned",false) and mount.local.distance_to(end)<.001,"Quarter turn shifted the picked point")
		plan.sync_cases(site)
		var shell := plan._cases[0]
		check(shell.basis.x.dot(pose.basis.y)>.9999 and shell.basis.z.dot(normal)>.9999,"Visual pose must use the same two pads and keep the normal")
		check(shell.position.distance_to(point+normal*.006)<.001,"Case moved through the surface")
		var location := plan._location(mount)
		check(location.at.distance_to(point)<.001 and location.n.dot(normal)>.9999,"Tool effect point changed")
		plan.undo()
		check(plan.marked.is_empty() and plan.cost==0,"Undo must preserve the budget")
	for side: float in [-1.,1.]:
		var opposite := site.pile.ray(pose.origin+normal*3.*side,-normal*side)
		check(plan.can_mount(opposite) and plan._mount(opposite).get("turned",false),"Both end faces can turn")
		var edge := site.pile.ray(point+normal*3.+pose.basis.y*.345*side,-normal)
		check(not edge.is_empty() and not plan.can_mount(edge),"A missing end pad must reject the turn")
		var corner := site.pile.ray(point+normal*3.+pose.basis.z*.10*side,-normal)
		check(not corner.is_empty() and not plan.can_mount(corner),"Missing transverse clearance must reject the turn")
	var wide := site.pile.ray(pose.origin+pose.basis.z*3.,-pose.basis.z)
	check(plan.can_mount(wide) and not plan._mount(wide).get("turned",false),"A wide surface must retain the original orientation")
	var stale := hit.duplicate()
	stale.spawn += 1
	check(not plan.can_mount(stale),"A recycled piece cannot reuse an old hit")
	piece.settled = false
	piece.freeze = false
	piece.sleeping = false
	check(not plan.can_mount(hit),"A moving piece cannot be mounted")
	piece.freeze = true
	piece.settled = true
	var blocker := _park(site.pile,Transform3D(pose.basis,point+normal*1.5),Vector3.ONE,Pile.METAL)
	plan.edit(job,pixel)
	check(plan.marked.is_empty() and not job.error_text.is_empty(),"An opaque offcut must block the mount behind it")
	check(site.ray(site.cam.position,-normal).get("piece_id",0)==blocker.get_instance_id(),"The obstruction must be the frontmost hit")
	site.free()
	print("FRAGMENT_ROLL checks=",checks," failures=",failures)
	quit(int(failures>0))
