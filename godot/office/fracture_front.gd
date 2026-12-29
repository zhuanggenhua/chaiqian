extends RefCounted
## Material-space fracture fronts. A worker edits only a private occupancy
## snapshot. A later projectile, retirement or a second cut always wins.
const S = preload("res://office/structure.gd")

class Path:
	var p: S.Part
	var from: Vector3
	var to: Vector3
	var width: float
	var target := 0
	var stage := 0
	var pending := false
	var salt: int

class Step extends S.Cut:
	var path: Path
	var fraction: float
	var stage: int
	var glass: bool

	func advance() -> void:
		var ratio := .31 if stage==1 else (.64 if stage==2 else 1.)
		deleted = grid.fracture(path.from,path.to,path.width,ratio,path.salt)
		if not deleted or not grid.count: return
		partition()
		grid.spans()
		if not glass: proxies = grid.boxes()
		prepare_surface()

var paths := {}
var pending: Array[Path] = []
var tasks: Array[Step] = []
var _worker := -1
var advances := 0
var progressed := 0
var glass_cuts := 0
var through := 0
var displaced := 0
var max_ms := 0.

# A second eccentric blow can start a new crack in the remaining
# ligament. Never replace a path still owned by a worker, or restart a
# completed path for repeated contact on the same face.
func strike(part: S.Part,start: Vector3,end: Vector3,stage: int) -> void:
	var old: Path = paths.get(part)
	if old and old.stage==3 and not old.pending and stage==3:
		var mid := (start+end)*.5
		var along := (old.to-old.from).normalized()
		var across := (mid-old.from).slide(along).length()
		if across>old.width*4. or absf(along.dot((end-start).normalized()))<.7:
			for box: AABB in part.spans:
				if box.grow(old.width).intersects_segment(start,end)!=null:
					paths.erase(part)
					break
	request(part,start,end,stage)

func request(part: S.Part,start: Vector3,end: Vector3,stage: int) -> void:
	if not part.alive or stage<=0: return
	var path: Path = paths.get(part)
	if not path:
		path = Path.new()
		path.p = part
		path.salt = 1537*part.id+29
		path.width = .135 if part.role==1 else .102
		var half := part.size*.5
		path.from = start.clamp(-half,half)
		path.to = end.clamp(-half,half)
		paths[part] = path
	path.target = maxi(path.target,mini(stage,3))
	_queue(path)

func _queue(path: Path,continuation := false) -> void:
	if path.pending or path.target<=path.stage or not path.p.alive: return
	path.pending = true
	if continuation: pending.push_front(path)
	else: pending.append(path)

func _cut(index: int) -> void:
	tasks[index].advance()

func running() -> bool:
	return _worker>=0 or not pending.is_empty()

func close() -> void:
	if _worker>=0:
		WorkerThreadPool.wait_for_group_task_completion(_worker)
		_worker = -1
	tasks.clear()
	pending.clear()
	paths.clear()

func run(owner: Node) -> void:
	if not running() or owner._task>=0: return
	var stamp := Time.get_ticks_usec()
	if _worker>=0:
		if not owner.fixed_commit and not WorkerThreadPool.is_group_task_completed(_worker): return
		WorkerThreadPool.wait_for_group_task_completion(_worker)
		_worker = -1
		for job in tasks:
			var path := job.path
			var p := job.p
			path.pending = false
			if not p.alive: continue
			if p.fraction!=job.fraction:
				_queue(path)
				continue
			path.stage = job.stage
			if job.deleted:
				var u: S.Unit = owner.unit_of[p.cell]
				if u.retired: continue
				owner.apply_cut(job)
				advances += 1
				displaced += job.deleted
				if path.stage==2: progressed += 1
				if path.stage==3: through += 1
				if job.glass:
					glass_cuts += 1
				else:
					# Recompute real seat areas, mass and colliders only for
					# a moving slab. The uncut remainder remains in the bay.
					owner._refresh_slab(u)
			_queue(path,true)
		tasks.clear()
	# Keep these independent of the primary cut slot. Use a bounded
	# batch so simultaneous failures do not force a synchronous mesh pass.
	var batch := 6 if owner.recover_bays and pending.size()>12 else 2
	while pending and tasks.size()<batch:
		var path := pending.pop_front() as Path
		var p := path.p
		if not p.alive or owner.unit_of[p.cell].retired:
			path.pending = false
			continue
		var job := Step.new()
		job.pack_mesh = owner.worker_mesh
		job.mesher = owner.surface_kernel
		job.path = path
		job.p = p
		job.stage = path.stage+1
		job.fraction = p.fraction
		job.glass = p.material==S.Surface.GLASS
		job.grid = p.vox.duplicate_grid() if p.vox else S.Volume.new(p.size,.145 if job.glass else .172)
		job.grid.framed_glass = job.glass
		if not job.glass:
			job.grid.finish = S.Volume.Finish.SLAB
			job.web = p.role==1 and not owner.village
			if job.web: job.seat = (owner.columns[p.cell].pos-p.pos)*Vector3(1,0,1)
		job.origin = path.from.lerp(path.to,.18*job.stage)
		job.radius = path.width
		tasks.append(job)
	if tasks: _worker = WorkerThreadPool.add_group_task(_cut,tasks.size(),tasks.size(),false,"Crack advance")
	max_ms = maxf(max_ms,(Time.get_ticks_usec()-stamp)*.001)
