extends RefCounted
## A mount stores only a stable part id and a point on its mesh. Restoring a
## construction plan never restores dynamic bodies, damage or a previous bill.
const LIMITS := [1200,1250]
const TARGETS := [6,8]
const SHOT := 180
const CHARGE := 110
const Case = preload("res://office/charge_case.gd")
var _cases: Array[MeshInstance3D] = []
var tower: Node3D
var court := false
var editing := false
var marked: Array[Dictionary] = []
var _history: Array[Array] = []
var drawing: Array[Dictionary] = []
var _pending: Array[Dictionary] = []
var budget: int
var goal: int
var cost := 0
var entered := 0
var roof_hit := false
var wind_down := 0.
# Arcade cleanup only. A parked fragment is a real mounting surface until
# its next fracture. Never carry a rigid body identity to a replayed plan.
var loose_mounts := false
var _held := {}
var _held_pos := Vector2.INF
var _held_time := 0.
var _preview_source := {}
var _preview_target := {}

func setup(owner: Node3D,level: int) -> void:
	tower = owner
	editing = true
	court = level==7
	budget = LIMITS[level-6]
	goal = TARGETS[level-6]

func camera(game: Node,menu := false) -> void:
	game.follow = false
	game._manual = false
	game._cut_in = 0.
	game.yaw = PI-.056 if court else PI-.18
	game.pitch = 1.36 if court else .18
	game.distance = (39.5 if court else 23.8) if not menu else (40. if court else 31.)
	game.aim = Vector3(0,10.8,3.6) if court else Vector3(0,5.5,5.3)
	game._view()
	if menu:
		game.aim += game.cam.global_basis.x*(-3.1)
		game._view()

func start(game: Node) -> void:
	camera(game)
	var gun: Node = game.cannon
	gun.deployed = true
	gun.close_view = true
	gun.rig.position = Vector3(0,0,18.) if court else Vector3(-2.2,0,17.)
	gun.point(game.cam.unproject_position(Vector3(0,10.8,0) if court else Vector3(-2.2,2.45,5.6)))

func count() -> int:
	return marked.size() if editing else drawing.size()

func submit() -> void:
	drawing = marked.duplicate()
	_history.clear()
	editing = false

func can_undo() -> bool:
	return not _history.is_empty()

func undo() -> void:
	if _history: marked.assign(_history.pop_back())

func _remember() -> void:
	if _history.size()>=48: _history.pop_front()
	_history.append(marked.duplicate())

func _fragment(record: Dictionary) -> Node3D:
	var p := instance_from_id(record.piece_id) as Node3D
	if not p or p.get_parent()!=tower.pile or p.spawn_order!=record.spawn or p.is_queued_for_deletion(): return null
	return p

func _location(mount: Dictionary) -> Dictionary:
	if mount.has("piece_id"):
		var p := _fragment(mount)
		if not p: return {}
		return {"at":p.transform*mount.local,"n":p.basis*mount.n,"basis":p.basis,"loose":true}
	var part: RefCounted = tower.parts[mount.id]
	var unit: RefCounted = tower.unit_of[part.cell]
	if unit.retired or not part.alive or not is_instance_valid(unit.draw): return {}
	if part.vox:
		# Use published spans. The worker owns the mutable grid during a cut.
		var supported := false
		for span: AABB in part.spans:
			if span.grow(.025).has_point(mount.local-part.pos):
				supported = true
				break
		if not supported: return {}
	var pose: Transform3D = unit.motion
	var b: Basis = pose.basis*part.surface_basis(mount.local)
	return {"at":pose*part.deformed_point(mount.local),"n":b*mount.n,"basis":b}

func _remove_lost() -> void:
	for i in range(marked.size()-1,-1,-1):
		if _location(marked[i]).is_empty():
			marked.remove_at(i)
			_history.clear()

func _screen(cam: Camera3D,face: Dictionary) -> Vector2:
	if not face or not cam.is_position_in_frustum(face.at): return Vector2.INF
	if not tower.frame_only and face.n.dot(cam.global_position-face.at)<0.: return Vector2.INF
	return cam.unproject_position(face.at)

# Defer the deformed geometry query until a bracket will actually be drawn
# or a click has hit its projected center / case.
func _occluded(cam: Camera3D,face: Dictionary,p: Vector2,batch=null) -> bool:
	if tower.frame_only: return false
	var eye := cam.project_ray_origin(p)
	var dir := cam.project_ray_normal(p)
	var distance := eye.distance_to(face.at)
	var hit: Dictionary = tower.ray(eye,dir,distance,batch)
	if hit and eye.distance_to(hit.at)+.15<distance: return true
	if tower.neighbors:
		var wall: Dictionary = tower.neighbors.ray(eye,dir)
		if wall and eye.distance_squared_to(wall.at)<eye.distance_squared_to(face.at): return true
	return false

# A compact RID publishes its velocity/sleep flag directly to the
# pile stream. Its Node cache still holds launch state.
func _at_rest(p) -> bool:
	return p.settled or tower.pile._motion(p)[0].y>0.

const PAD_OFFSET := .154
const PAD_WIDTH := .19

static func _case_basis(normal: Vector3,turned: bool) -> Basis:
	var fit := Basis.looking_at(-normal,Vector3.FORWARD if absf(normal.y)>.9 else Vector3.UP)
	return Basis(fit.y,-fit.x,fit.z) if turned else fit

# Keep a legal original pose, including the existing edge tolerance.
# A narrow end face can instead carry the case across the other tangent.
# Both pads and the transverse span must fit on this very same picked box.
static func _fragment_roll(proxy: AABB,point: Vector3,normal: Vector3) -> int:
	var contact := proxy.grow(.02)
	for turn in 2:
		var fit := _case_basis(normal,turn==1)
		if fit.y.abs().dot(proxy.size)<=PAD_WIDTH: continue
		var pad := fit.x*PAD_OFFSET
		if not contact.has_point(point-pad) or not contact.has_point(point+pad): continue
		if turn==1:
			var side := fit.y*(PAD_WIDTH*.5)
			if not contact.has_point(point-side) or not contact.has_point(point+side): continue
		return turn
	return -1

func can_mount(hit: Dictionary) -> bool:
	if hit.has("piece_id"):
		if not loose_mounts: return false
		var p := _fragment(hit)
		if not p or not _at_rest(p) or p.split_speed==INF: return false
		if p.material!=tower.pile.STONE and p.material!=tower.pile.PIER: return false
		# The box that was actually picked can be smaller than the render
		# mesh. Require enough solid material at both fastening points.
		var n: Vector3 = p.basis.transposed()*hit.normal
		return _fragment_roll(hit.get("support_box",p.proxy),hit.local,n)>=0
	if not hit.has("part") or hit.part.material!=tower.Surface.CONCRETE: return false
	# Fit the prop's two rear pads in the plane of the picked face.
	var part: RefCounted = hit.part
	var unit: RefCounted = tower.unit_of[part.cell]
	var n: Vector3 = (unit.motion.basis*part.surface_basis(hit.get("rest_local",hit.local))).inverse()*hit.normal
	var up := Vector3.FORWARD if absf(n.y)>.9 else Vector3.UP
	var fit := Basis.looking_at(-n,up)
	var offset: Vector3 = hit.get("rest_local",hit.local)-part.pos
	for side: float in [-1.,1.]:
		var delta := fit.x*.154*side
		delta.y /= part.axial_scale()
		var pad := offset+delta
		if (pad.abs()-part.size*.5).max(Vector3.ZERO).length_squared()>.0004: return false
		if part.vox:
			var seated := false
			for span: AABB in part.spans:
				if span.grow(.025).has_point(pad):
					seated = true
					break
			if not seated: return false
	return fit.y.abs().dot(part.visible_bounds().size)>.19

func _mount(hit: Dictionary) -> Dictionary:
	if hit.has("piece_id"):
		var p := _fragment(hit)
		var n: Vector3 = p.basis.transposed()*hit.normal
		var record := {"piece_id":hit.piece_id,"spawn":hit.spawn,"local":hit.local,"n":n}
		if _fragment_roll(hit.get("support_box",p.proxy),hit.local,n)==1: record.turned = true
		return record
	var pose: Transform3D = tower.unit_of[hit.part.cell].motion
	var rest: Vector3 = hit.get("rest_local",hit.local)
	return {"id":hit.part.id,"local":rest,"n":(pose.basis*hit.part.surface_basis(rest)).inverse()*hit.normal}

# While a damaged facade moves under a stationary cursor, keep the actual
# point the player just aimed at. Never search nearby glass for hidden posts.
func aim_contact(game: Node,elapsed: float) -> void:
	_held_time -= elapsed
	if game._is_drag or _held_pos.distance_squared_to(game.mouse_pos)>4.:
		_held = {}
	if game._is_drag or game._picking: return
	var hit: Dictionary = game.marks.hover
	if not (hit.has("part") or (loose_mounts and hit.has("piece_id"))) or not can_mount(hit): return
	_held = _mount(hit)
	_held_pos = game.mouse_pos
	_held_time = .20

func held_contact(cam: Camera3D,mouse: Vector2) -> Dictionary:
	if not _held or _held_time<=0. or _held_pos.distance_squared_to(mouse)>4.: return {}
	var face := _location(_held)
	if not face: return {}
	var target := _screen(cam,face)
	var loose := _held.has("piece_id")
	if not target.is_finite() or target.distance_squared_to(mouse)>(36. if loose else 81.): return {}
	# Raycast through the current camera. Losing the face or being covered
	# by a fragment cancels the placement, even during this short window.
	var ray: Dictionary = tower.ray(cam.project_ray_origin(target),cam.project_ray_normal(target))
	if loose:
		if ray.get("piece_id",-1)!=_held.piece_id or ray.get("spawn",-1)!=_held.spawn: return {}
	elif not ray.has("part") or ray.part.id!=_held.id: return {}
	if not can_mount(ray): return {}
	if ray.at.distance_squared_to(face.at)>.0225: return {}
	return ray

func resolve_aim(cam: Camera3D,mouse: Vector2,hit: Dictionary,preview := false) -> Dictionary:
	if not loose_mounts or hit.is_empty() or can_mount(hit): return hit
	# Reuse the last published pick for the HUD. A click always uses a
	# fresh ray, even if a moving object occupied the same screen pixel.
	if preview and is_same(_preview_source,hit): return _preview_target
	var target := {}
	if hit.has("piece_id"):
		if _held.has("piece_id"): target = held_contact(cam,mouse)
		if not target: target = _loose_contact(cam,mouse,hit)
	elif hit.has("part"):
		target = held_contact(cam,mouse)
		if not target: target = _edge_contact(cam,mouse,hit)
	if not target: target = hit
	if preview:
		_preview_source = hit
		_preview_target = target
	return target

func _loose_contact(cam: Camera3D,mouse: Vector2,hit: Dictionary) -> Dictionary:
	# A jagged heap often has a steel offcut or a chipped corner under
	# the cursor. Consider visible neighbours inside one cursor diameter,
	# never a second layer hidden under the first or behind the building.
	var p := _fragment(hit)
	# The centre pixel can have been crossed by an offcut after hover.
	# Only the newly raycast destination must be at rest. Never mount
	# on the moving obstruction or on an occluded piece behind it.
	if not p: return {}
	var batch = tower.pick_batch()
	for radius: float in [3.,6.]:
		for axis: Vector2 in [Vector2.UP,Vector2.DOWN,Vector2.LEFT,Vector2.RIGHT,
				Vector2(.707,.707),Vector2(-.707,.707),Vector2(.707,-.707),Vector2(-.707,-.707)]:
			var pixel := mouse+axis*radius
			var ray: Dictionary = tower.ray(cam.project_ray_origin(pixel),cam.project_ray_normal(pixel),9999.,batch)
			if not ray.has("piece_id") or ray.at.distance_squared_to(hit.at)>.81: continue
			if can_mount(ray): return ray
	return {}

func _edge_contact(cam: Camera3D,mouse: Vector2,hit: Dictionary) -> Dictionary:
	var part: RefCounted = hit.part
	if part.material!=tower.Surface.GLASS and part.material!=tower.Surface.CONCRETE: return {}
	var rest: Vector3 = hit.get("rest_local",hit.local)
	var b: Basis = tower.unit_of[part.cell].motion.basis*part.surface_basis(rest)
	var normal: int = (b.inverse()*hit.normal).abs().max_axis_index()
	var local: Vector3 = rest-part.pos
	var axis := -1
	var nearest := .6
	for i in 3:
		if i==normal: continue
		var edge: float = part.size[i]*.5-absf(local[i])
		if edge<nearest and edge<part.size[i]*.22:
			nearest = edge
			axis = i
	if axis<0: return {}
	var along := b[axis]*signf(local[axis])
	if part.material==tower.Surface.CONCRETE: along = -along
	var delta := cam.unproject_position(hit.at+along)-cam.unproject_position(hit.at)
	if delta.length()*nearest>8.: return {}
	for step: float in [1.,2.5,4.,5.,6.,7.,8.]:
		var pixel := mouse+delta.normalized()*step
		var ray: Dictionary = tower.ray(cam.project_ray_origin(pixel),cam.project_ray_normal(pixel))
		if ray.has("part") and ray.at.distance_squared_to(hit.at)<=.36 and can_mount(ray): return ray
	return {}

func edit(job: Control,mouse: Vector2) -> void:
	var cam: Camera3D = job.game.cam
	for i in range(marked.size()-1,-1,-1):
		var face := _location(marked[i])
		var center := _screen(cam,face)
		if not center.is_finite(): continue
		var picked := center.distance_to(mouse)<18.
		if not picked and i<_cases.size():
			var shell := _cases[i]
			var inv := shell.global_transform.affine_inverse()
			picked = shell.visible and shell.get_aabb().intersects_ray(inv*cam.project_ray_origin(mouse),inv.basis*cam.project_ray_normal(mouse))!=null
		if picked and not _occluded(cam,face,center):
			_remember()
			marked.remove_at(i)
			job.info_time = 0.
			return
	if editing:
		if (marked.size()+1)*CHARGE+(SHOT if court else 0)>budget:
			job.message("需预留一发钢球" if court else "预算不足")
			return
	elif job.stock[0]>=0 and marked.size()>=job.stock[0]:
		job.message("炸弹已全部安装")
		return
	var eye := cam.project_ray_origin(mouse)
	var dir := cam.project_ray_normal(mouse)
	var hit: Dictionary = tower.ray(eye,dir)
	hit = resolve_aim(cam,mouse,hit)
	if not can_mount(hit):
		if hit.has("piece_id") and loose_mounts:
			job.message("请选择已停稳的大块混凝土")
			return
		job.message("玻璃无法安装" if hit.has("part") and hit.part.material==tower.Surface.GLASS else "请选择有足够空间的墙面或楼板")
		return
	var wall: Dictionary = tower.neighbors.ray(eye,dir) if tower.neighbors else {}
	if wall and eye.distance_squared_to(wall.at)<eye.distance_squared_to(hit.at):
		job.message("邻楼遮挡")
		return
	if court and (dir.y>-.45 or hit.at.y<10.65):
		job.message("仅屋面可安装")
		return
	_remember()
	marked.append(_mount(hit))
	_held = {}
	job.info_time = 0.

func busy() -> bool:
	return not _pending.is_empty()

func ignite(job: Control) -> void:
	if editing or busy(): return
	_remove_lost()
	if not marked:
		job.message("请先在楼体上安装炸弹")
		return
	# Latch every live contact at the same instant. Subsequent worker commits
	# must not cancel another charge or redirect it to a different floor.
	for mount in marked: _pending.append(_location(mount))
	var total := marked.size()
	marked.clear()
	_history.clear()
	job.started = true
	job.uses += total
	job.info_time = 0.
	if job.stage<6:
		if job.stage in [2,3,4,5] or (job.stage==0 and not job.career):
			job.expenses += total*CHARGE
		if job.stock[0]>0:
			job.stock[0] -= total
			if not job.stock[0] and not job.tool:
				for i: int in job.stock.size():
					if job.stock[i]!=0:
						job.tool = i
						break
	process(job)

func process(job: Control) -> void:
	if marked: _remove_lost()
	if not busy() or tower._task>=0: return
	# The contact list was frozen at ignition. Leave this frame's Jolt
	# handoff and mesh upload alone, then consume the next contact in
	# the same order. Never delay a physics step or discard a charge.
	# In a fixed-commit site _transfer_frame is a physics tick.
	# Comparing it to the draw count misses catch-up steps.
	if not tower.village and tower._transfer_frame==tower._edit_clock(): return
	var contact: Dictionary = _pending.pop_front()
	var radius: float = minf(job.blast,job.BIT) if contact.get("loose",false) else job.blast
	job._charge_if_needed(contact.at,radius)
	job._cut(contact.at,contact.n,radius,false,contact.get("loose",false))

func progress() -> int:
	return tower.crushed_units

func tick(job: Control,dt: float) -> void:
	var gun: Node = job.game.cannon
	cost = count()*CHARGE+gun.shots*SHOT+job.fine
	job.stock[2] = maxi(0,(budget-cost)/SHOT)
	if editing or not job.started or busy(): return
	var done := progress()>=goal and (not court or roof_hit)
	if not (done or job.time<=0. or cost>budget or (job.stock[2]==0 and not marked)): return
	if not job.settling:
		job.settling = true
		gun.cancel()
		job.hud_time = 0.
	if gun.balls or tower.impacts_pending() or tower.falling() or tower.neighbors.pending():
		wind_down = 0.
		return
	wind_down += dt
	if wind_down<.86: return
	if cost>budget:
		job._end("lost","赔偿后超出预算")
	elif done:
		job._end("won","拆除达标")
	else:
		job._end("lost","时间到" if job.time<=0. else "余款不足一炮")

# All cases share a static indexed mesh. The rear face sits on the
# picked plane, including after the part moves to a new Jolt compound.
func sync_cases(_game: Node) -> void:
	if not marked and not _cases: return
	while _cases.size()>marked.size():
		var old: MeshInstance3D = _cases.pop_back()
		old.queue_free()
	for i in marked.size():
		var mount := marked[i]
		var face := _location(mount)
		if _cases.size()<=i:
			var shell := MeshInstance3D.new()
			shell.mesh = Case.mesh()
			tower.add_child(shell)
			_cases.append(shell)
		var marker := _cases[i]
		marker.visible = not face.is_empty()
		if not marker.visible: continue
		var orientation: Basis = face.basis
		marker.transform = Transform3D(orientation*_case_basis(mount.n,mount.get("turned",false)),face.at+face.n*.006)

func draw(canvas: Control) -> void:
	# A slim bracket keeps the device selectable from a distant office view.
	var cam: Camera3D = canvas.game.cam
	var batch
	for mount in marked:
		var face := _location(mount)
		var p := _screen(cam,face)
		if not p.is_finite(): continue
		var width := p.distance_to(cam.unproject_position(face.at+cam.global_basis.x))
		if width>48. and not tower.frame_only: continue
		if not batch and marked.size()>1: batch = tower.pick_batch()
		if _occluded(cam,face,p,batch): continue
		for side: float in [-1.,1.]:
			var end := Vector2(maxf(11.,width*.34)*side,0)
			var top := p+end+Vector2.UP*7
			var bottom := p+end+Vector2.DOWN*7
			var delta := Vector2.LEFT*side*4.
			var path := PackedVector2Array([top+delta,top,bottom,bottom+delta])
			canvas.draw_polyline(path,Color("#121e24"),4.,true)
			canvas.draw_polyline(path,Color("#8affdd"),2.,true)
