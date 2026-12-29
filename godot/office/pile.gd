extends Node3D
## Persistent break-off bodies managed separately from the structural solver.
const Body = preload("res://office/cluster_body.gd")
var kernel
var native_hits := 0
var native_draws := 0
var _draw_events := PackedVector3Array([Vector3(-23,0,0)])

static func _key(id: int) -> Vector3:
	return Vector3(id&4194303,(id>>22)&4194303,(id>>44)&1048575)

var _bulk_draw := not "--legacy-draw" in OS.get_cmdline_user_args()
var _whole_pages := "--whole-pages" in OS.get_cmdline_user_args()
var _pages_checked := false
var _recycle := not "--legacy-pile" in OS.get_cmdline_user_args()
var _detailed_hits := "--legacy-pile-contacts" not in OS.get_cmdline_user_args()
var reciprocal_reports := false
var support_conditioning := "--unconditioned-bed" not in OS.get_cmdline_user_args()
var _bed_registered := false
var _jolt
var _jolt_space: RID
var _try_native := Engine.has_singleton("OfficeJolt") and "--stock-bed" not in OS.get_cmdline_user_args()
var _bed_fraction := 0.
var _predict_bed := "--reactive-bed" not in OS.get_cmdline_user_args()
var _bearing_next := {}
var swept_bearings := 0
var shock_bearings := 0
var _shock := "--no-bearing-shock" not in OS.get_cmdline_user_args()
var _slop := float(ProjectSettings.get_setting_with_override("physics/jolt_physics_3d/simulation/penetration_slop"))
var _predictive_distance := float(ProjectSettings.get_setting_with_override("physics/jolt_physics_3d/simulation/speculative_contact_distance"))
var conditioned_contacts := 0
var conditioned_live := 0
var conditioned_peak := 0
var _audit_bed := "--audit-rest" in OS.get_cmdline_user_args()
var _small_manifolds := "--narrow-chips" in OS.get_cmdline_user_args()
var _stage_bodies := "--legacy-pile-stage" not in OS.get_cmdline_user_args()
var _fast_support := "--legacy-pile-support" not in OS.get_cmdline_user_args()
var _profile := "--pile-profile" in OS.get_cmdline_user_args()
var _prepared_us := 0
var _spawn_us := 0
var _tail_us := 0
var _probe_us := 0
var _support_calls := 0
var _tail_rays := 0
var _tail_culled := 0
var _returning: Array[Piece] = []
var reused := 0
var uploads := 0
var draw_us := 0
var render_ticks := 0

func _track(p: Piece,visible_piece: bool,retired := false) -> void:
	if not kernel or p.grid: return
	_draw_events.append(_key(p.get_instance_id()))
	_draw_events.append(_key(p.batch.get_instance_id()) if _bulk_draw or visible_piece else Vector3.ZERO)
	_draw_events.append(p.size)
	if _bulk_draw:
		_draw_events[0].x = -35
		_draw_events.append(Vector3(p.slot,-1 if retired else int(visible_piece),p.detail.a))
		_draw_events.append(Vector3(p.detail.r,p.detail.g,p.detail.b))
	else: _draw_events.append(Vector3(p.slot,0,0))
	_draw_pending = true
var _blows := PackedVector3Array()
var _receivers: Array[Piece] = []
var _pool: Array[Piece] = []
# A caller can keep the array or a Piece and read Node3D directly on a
# later physics_frame. In that case keep the ordinary continuous path.
var pool: Array[Piece]:
	get:
		_expose_nodes()
		return _pool
	set(value):
		_expose_nodes()
		_pool = value

func active_count() -> int:
	return _pool.size()

func has_fast_piece(min_height: float,speed_squared: float) -> bool:
	if _lazy: _snapshot_request(0,-5)
	for piece in _pool:
		if piece.position.y>min_height and _motion(piece)[1].length_squared()>speed_squared:
			return true
	return false

var secondary_count := 0
var dense_splits := 0
var saturated_splits := 0
var recovered := 0
var deposited := 0
var neighbors
signal parked(piece: Piece)
signal unparked(piece: Piece)

const Structure = preload("res://office/structure.gd")
const Geometry = preload("res://office/pile_mesh.gd")
var _direct_bed := "--queued-bed" not in OS.get_cmdline_user_args() and "--wave-bed" not in OS.get_cmdline_user_args()
var _wave_bed := "--wave-bed" in OS.get_cmdline_user_args()
const MAX_ACTIVE := 632
const PER_TICK := 13
# Keep headroom for new structural debris. Slabs still visibly divide at
# release, only extra impact fractures compete for these slots.
const FRAGMENT_BUDGET := 320
const BATCH := 128
const STONE := 0
const PIER := 1
const METAL := 2
const BRICK := 3
const MAX_WALL_SAMPLES := 92
const MAX_AUTO_SPLITS := 232
var wall_samples := 0
var loose_samples := 0
var brick_splits := 0

const ContactBody = preload("res://office/contact_body.gd")
class Piece extends ContactBody:
	# Node mass belongs to the material and is used by fracture and tools.
	# Only the solver's inertia changes while opposing contacts are loaded.
	var solver_mass := 0.
	var spawn_order := 0
	var born := 0.
	var size: Vector3
	var material: int
	var rows_on_x := false
	var tier: int
	var reach: float
	var detail: Color
	var batch: MultiMesh
	var slot: int
	var age := 0.
	var quiet := 0.
	var strength := 0.
	var rolling := 0.
	var division := -1.
	var split_contact := Vector3.ZERO
	var split_age: float
	var split_speed := INF
	var proxy: AABB
	var settled := false
	var support_id := 0
	var support_birth: int = 0
	var lost_support := false
	var grid: Structure.Volume
	var contacts: Array[AABB] = []
	var shapes: Array[BoxShape3D] = []
	var pivot: Vector3
	var tint := Color.TRANSPARENT
	var volume := 0.
	var solid: BoxShape3D
	var compact := false
	var direct_wall := false
	var wall_velocity: Vector3
	var wall_spin: Vector3
	var wall_asleep := false
	# A wall may be registered after a native piece has entered Jolt.
	# Keep that piece in the same space and restore its node pose without
	# reapplying the solver velocity or waking a sleeping body.
	func wall_state(state: PhysicsDirectBodyState3D) -> void:
		set_ignore_transform_notification(true)
		global_transform = state.transform
		set_ignore_transform_notification(false)
		wall_velocity = state.linear_velocity
		wall_spin = state.angular_velocity
		wall_asleep = state.sleeping
	func sync() -> void:
		batch.set_instance_transform(slot,transform.scaled_local(size))

class WallPiece extends Piece:
	func _integrate_forces(state: PhysicsDirectBodyState3D) -> void:
		read_manifold(state)

var _birth := 0
var _changes := PackedVector3Array([Vector3.ZERO])
var _clock := 0.
var _attach: Array[Piece] = []
var _batching := false

func _change(p: Piece,command: Vector3) -> void:
	_changes.append(_key(p.get_instance_id()))
	_changes.append(command)

var _reserve: Array[Piece] = []
var _unissued := 0
var _impacts: Array[Piece] = []
var _poll := PackedVector3Array([Vector3(-32,0,0)])
var _sample: Callable
var _last_poll := -1
var _stream := false
var _snapshot := false
var _lazy := false
var _exposed := false
var _lazy_frame := Transform3D.IDENTITY

func _expose_nodes() -> void:
	_exposed = true
	if not _lazy: return
	_snapshot_request(0,-6)
	_lazy = false
	set_notify_transform(false)

# Node velocities are only launch values on the compact path. Read the
# latest Jolt sample for interactive hits and daughter momentum. Newborn
# pieces use the launch velocity until their first physics callback.
func _snapshot_request(id: int,op: int) -> PackedVector3Array:
	return kernel.solve(PackedVector3Array([Vector3(-33,0,op),_key(id),Vector3.ZERO]))

func _motion(p: Piece) -> PackedVector3Array:
	if p.compact:
		var rows := _snapshot_request(p.get_instance_id(),-1)
		if rows[0].x==1.: return rows
	if p.direct_wall:
		return PackedVector3Array([Vector3(1,int(p.wall_asleep),0),p.wall_velocity,p.wall_spin])
	return PackedVector3Array([Vector3(0,int(p.sleeping),0),p.linear_velocity,p.angular_velocity])
# The order probe examines raw Jolt contacts, including harmless taps.
var _raw_events := "--order-pile" in OS.get_cmdline_user_args() or "--raw-pile-events" in OS.get_cmdline_user_args()
var stream_hits := 0
var staged := 0
var activated := 0
var activation_us := 0
var step_us := 0

static func _id(v: Vector3) -> int:
	return int(v.x) | (int(v.y)<<22) | (int(v.z)<<44)

# Flush exactly once per Jolt step, before any tower changes its shape
# map. Keep only material impacts. Quiet debris never enters this loop.
func read_impacts() -> Array[Piece]:
	if not _stream: return _pool
	var tick := Engine.get_physics_frames()
	if _last_poll==tick: return _impacts
	_last_poll = tick
	for p in _impacts:
		if not is_instance_valid(p): continue
		p.contact = false
		p.strike_speed = 0.
		p.contact_speed = 0.
		p.max_impulse = 0.
	_impacts.clear()
	var rows: PackedVector3Array = kernel.solve(_poll)
	var origin := global_position
	# Jolt already integrated every manifold. Publish only events which
	# can reach at least one consumer (split, ground sound, building hit).
	# Protected walls use read_manifold directly and never take this path.
	stream_hits += rows.size()/8
	for i in range(0,rows.size(),8):
		var speed := rows[i+1].x
		if not _raw_events and speed<=3.5: continue
		var p := instance_from_id(_id(rows[i])) as Piece
		if not p or p.settled or p.is_queued_for_deletion(): continue
		var at := rows[i+2]-origin
		if not _raw_events and speed<=p.split_speed and (speed<=4.8 or at.y>=.73) and rows[i+4].x<8.: continue
		# Tower._accept_strike checks the distance from the launch pose.
		if _lazy: _snapshot_request(p.get_instance_id(),-5)
		p.contact = true
		p.contact_speed = speed
		p.max_impulse = rows[i+1].y
		p.hit_at = at
		p.hit_normal = rows[i+3]
		if (p.armed or p.grid) and rows[i+4].x>0.:
			p.strike_speed = rows[i+4].x
			p.strike_impulse = rows[i+4].y
			p.strike_approach = rows[i+4].z
			p.strike_normal = rows[i+5]
			p.strike_shape = int(rows[i+1].z)
			p.strike_id = _id(rows[i+6])
			p.strike_at = rows[i+7]
		_impacts.append(p)
	# Jolt listeners can run in different orders. Preserve the same
	# order used by pool iteration, independent of ObjectID allocation.
	if _impacts.size()>1: _impacts.sort_custom(_earlier)
	return _impacts

static func _earlier(a: Piece,b: Piece) -> bool:
	return a.spawn_order<b.spawn_order

class Release:
	var pose: Transform3D
	var size: Vector3
	var material: int
	var v: Vector3
	var w: Vector3
	var energy: float
	var seed_id: int
	var carried_mass := 0.
	var separated := false
	var slab_code := Color.TRANSPARENT
	var strike := Vector3.ZERO

# Only the tail of an exceptionally dense collapse uses ballistic settling.
# No ballistic proxy is allowed to become a static support. Once there is
# room in the live set, Jolt takes over and resolves its final placement.
class Drift:
	var piece: Piece
	var radius: float
	var v: Vector3
	var w: Vector3
	var floor_y: float
	var xz: Vector2
	var frames := 0
	var touched := false
	var dt := 0.
	var rotation: Basis

# A conservative bound for skipping high ballistic sweeps. One value
# tracks moving debris, the other keeps the tallest parked piece so far.
var _ceiling := 0.
var _parked_top := 0.
var _pieces: Array[Piece] = []
var pieces: Array[Piece]:
	get:
		_expose_nodes()
		return _pieces
	set(value):
		_expose_nodes()
		_pieces = value
var peak_active := 0
var max_ms := 0.
var fallback_count := 0
var _requests: Array[Release] = []
var prioritize_slabs := false
var structural: Array[Release] = []
var _drift: Array[Drift] = []
var _rng := RandomNumberGenerator.new()
var _surface := PhysicsMaterial.new()
var _batches: Array[MultiMesh] = []
var _holes: Dictionary = {}
var _shapes: Dictionary = {}
var _draw_pending := false
var _support_query := PhysicsShapeQueryParameters3D.new()
# Collision bit 8 belongs exclusively to parked rubble. A conservative
# high-water mark shared by all the plots in one space bounds ray hits.
# Waking or retiring a piece can only make this bound more generous.
class Coverage:
	var top := 0.
	var users := 0
	# Negative broad-phase test only. Jolt still resolves the exact box,
	# normal and material for every potential support. Removing the tallest
	# fragment must lower the bound again, including after RID reuse.
	var heights: Dictionary[Vector2i,float] = {}
	var columns: Dictionary[Vector2i,Dictionary] = {}
	var occupied: Dictionary[int,Rect2i] = {}
	var intervals: Dictionary[int,AABB] = {}
	static func cell(at: Vector3) -> Vector2i:
		return Vector2i(floori(at.x*.5),floori(at.z*.5))
	func add(id: int,box: AABB) -> void:
		var bounds := box.grow(.02)
		var y := bounds.end.y
		intervals[id] = bounds
		top = maxf(top,y)
		var tile := Rect2i(cell(bounds.position),Vector2i.ZERO)
		tile.end = cell(bounds.end)+Vector2i.ONE
		occupied[id] = tile
		for z in range(tile.position.y,tile.end.y):
			for x in range(tile.position.x,tile.end.x):
				var key := Vector2i(x,z)
				if not columns.has(key): columns[key] = {}
				columns[key][id] = y
				heights[key] = maxf(heights.get(key,-INF),y)
	func remove(id: int) -> void:
		if not occupied.has(id): return
		var tile := occupied[id]
		occupied.erase(id)
		intervals.erase(id)
		for z in range(tile.position.y,tile.end.y):
			for x in range(tile.position.x,tile.end.x):
				var key := Vector2i(x,z)
				var items := columns[key]
				var previous: float = items[id]
				items.erase(id)
				if items.is_empty():
					columns.erase(key)
					heights.erase(key)
				elif previous>=heights[key]:
					heights[key] = items.values().max()
	# A shelf high up on the facade is not a continuous column of
	# rubble. Test the full swept ray against occupied world bounds
	# before dispatching any Jolt queries into a dense compound pile.
	func crosses(point: Vector3,depth: float) -> bool:
		var key := cell(point)
		if not columns.has(key): return false
		for id: int in columns[key]:
			var box := intervals[id]
			var hi := box.end
			var lo := box.position
			if point.y>hi.y+.001 or point.y+depth<lo.y: continue
			if point.x>=lo.x and point.x<=hi.x and point.z>=lo.z and point.z<=hi.z: return true
		return false
	func highest(box: AABB) -> float:
		var lo := cell(box.position)
		var hi := cell(box.end)
		if (hi.x-lo.x+1)*(hi.y-lo.y+1)>64: return top
		var result := -INF
		for z in range(lo.y,hi.y+1):
			for x in range(lo.x,hi.x+1):
				result = maxf(result,heights.get(Vector2i(x,z),-INF))
		return result
static var _coverage_by_space: Dictionary[RID,Coverage] = {}
var _coverage: Coverage
var _space_id: RID
var _floor_query := PhysicsRayQueryParameters3D.new()
var _review := 0
var _wake_review := 0
var support_losses := 0
var resettled := 0
var _lost_supports: Dictionary[int,bool] = {}
static var _rock_meshes: Array[ArrayMesh] = []


func _enter_tree() -> void:
	if _pages_checked and _whole_pages: RenderingServer.frame_pre_draw.connect(_publish_pending)
	if _fast_support:
		_space_id = get_world_3d().space
		if not _coverage_by_space.has(_space_id): _coverage_by_space[_space_id] = Coverage.new()
		_coverage = _coverage_by_space[_space_id]
		_coverage.users += 1
		# A reparented site's parked bodies may now be in another space.
		for p in _pieces:
			if p.settled:
				_coverage.add(p.get_instance_id(),global_transform*p.transform*p.proxy)

func _ready() -> void:
	_support_query.collision_mask = 1|8
	_floor_query.collision_mask = 8
	_surface.friction = .88
	_surface.bounce = .025
	# Only transform and INSTANCE_CUSTOM are per piece. The immutable rock
	# shapes and their common material can survive switching contracts.
	if _rock_meshes.is_empty():
		var skin := ShaderMaterial.new()
		skin.shader = preload("res://office/pile_surface.gdshader")
		skin.set_shader_parameter("mineral",preload("res://office/mineral.webp"))
		skin.set_shader_parameter("worn",preload("res://office/steel-wear.webp"))
		for variant in 19:
			_rock_meshes.append(Geometry.new().make(skin,variant))
	for mesh in _rock_meshes:
		_batches.append(_make_batch(mesh))

# Prebuild the RID and invariant data outside the active space.
# The actual box, mass and initial velocities remain instance-specific.
func _prepare_piece(surface := false) -> Piece:
	var p := Piece.new() if _stream else WallPiece.new()
	p.contact_kernel = kernel
	p.site_origin = global_position
	p.loose_contact = true
	p.physics_material_override = _surface
	p.linear_damp = .17
	p.angular_damp = .66
	if _stage_bodies:
		p.collision_layer = 4
		p.collision_mask = 5
	if _stream:
		p.compact = _snapshot and not surface
		if p.compact: PhysicsServer3D.body_set_state_sync_callback(p.get_rid(),Callable())
		PhysicsServer3D.body_set_force_integration_callback(p.get_rid(),_sample,-p.get_instance_id() if p.compact else p.get_instance_id())
	return p

func prepare_stream() -> void:
	if not kernel or neighbors or _stream or not kernel.has_method("sample_loose"): return
	_stream = true
	_sample = Callable(kernel,"sample_loose")
	if "--node-pile" not in OS.get_cmdline_user_args():
		_snapshot = _snapshot_request(0,-3)[0].x==1.
	# The compact pages renderer and the physics decisions both read
	# kernel poses. Legacy rendering and rotated sites still use nodes.
	if _snapshot and _bulk_draw and not _exposed and is_inside_tree() and "--lazy-pile" in OS.get_cmdline_user_args():
		_lazy_frame = global_transform
		if _lazy_frame.basis==Basis.IDENTITY:
			var request := PackedVector3Array([Vector3(-33,0,-4),Vector3.ZERO,_lazy_frame.origin])
			_lazy = kernel.solve(request)[0].x==1.
			if _lazy: set_notify_transform(true)
	_prebuild(128)

func _prebuild(count: int) -> void:
	var started := Time.get_ticks_usec()
	for i in count: _reserve.append(_prepare_piece())
	_unissued += count
	_prepared_us += Time.get_ticks_usec()-started

# Retained buildings may be registered after Tower._ready(), even
# on a native office. The compact stream does not contain the wall
# manifold, so switch both future pieces and already issued RIDs.
func protect_walls(protection) -> void:
	neighbors = protection
	if not _stream: return
	if _lazy: _expose_nodes()
	for p in _reserve: p.free()
	_reserve.clear()
	_unissued = 0
	for p in _pieces:
		_restore_inertia(p)
		if p.compact:
			var current := _motion(p)
			p.wall_velocity = current[1]
			p.wall_spin = current[2]
			p.wall_asleep = current[0].y>0.
			_snapshot_request(p.get_instance_id(),-2)
			p.compact = false
			p.direct_wall = true
			PhysicsServer3D.body_set_state_sync_callback(p.get_rid(),p.wall_state)
		p.wall_ids = protection.by_id
		p.age = _clock-p.born
		p.max_contacts_reported = 4
		PhysicsServer3D.body_set_force_integration_callback(p.get_rid(),p.read_manifold)
	_stream = false
	_snapshot = false
	_impacts.clear()
	_changes.resize(1)

func _make_batch(mesh: ArrayMesh) -> MultiMesh:
	var mm := MultiMesh.new()
	mm.mesh = mesh
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_custom_data = true
	mm.instance_count = BATCH
	mm.visible_instance_count = 0
	var draw := MultiMeshInstance3D.new()
	draw.multimesh = mm
	add_child(draw)
	_holes[mm] = []
	return mm

func _mark(p: Piece) -> void:
	if _whole_pages and not _pages_checked:
		# Each mesh keeps its writer for its entire lifetime, including
		# births, sleep and reuse. A previous DLL still needs slot writes.
		_pages_checked = true
		_whole_pages = false
		if _bulk_draw and kernel:
			var ack: PackedVector3Array = kernel.solve(PackedVector3Array([Vector3(-35,-1,0)]))
			_whole_pages = ack.size()==1 and ack[0]==Vector3(-35,1,BATCH)
		if _whole_pages:
			_draw_events[0].y = 1
			RenderingServer.frame_pre_draw.connect(_publish_pending)
	var variant: int
	match p.material:
		BRICK: variant = _rng.randi_range(13,16)
		METAL: variant = _rng.randi_range(10,12)
		PIER: variant = _rng.randi_range(17,18)
		_: variant = _rng.randi_range(0,9)
	var mm := _batches[variant]
	if mm.visible_instance_count==BATCH and _holes[mm].is_empty():
		mm = _make_batch(mm.mesh)
		_batches[variant] = mm
	p.batch = mm
	if _holes[mm].is_empty():
		p.slot = mm.visible_instance_count
		mm.visible_instance_count += 1
	else:
		p.slot = _holes[mm].pop_back()
	var code := (.5 if p.rows_on_x else 1.) if p.material==BRICK else 0.
	p.detail = Color(_rng.randf(),_rng.randf(),code,p.tier*.5)
	if not _whole_pages:
		mm.set_instance_custom_data(p.slot,p.detail)
		p.sync()

func detached_brick(pose: Transform3D,size: Vector3,seed_id: int) -> void:
	if loose_samples>=32: return
	deposit(pose,size,BRICK,Vector3.DOWN,pose.basis.x*1.2,1.,seed_id)
	loose_samples += 1

# Eject pieces around the ball's entry, keeping the path of the penetrating
# shot clear. They enter the same hit, gravity and damage budget as slabs.
func brick_burst(at: Vector3,normal: Vector3,strength: float,drift: Vector3) -> void:
	var n := normal.normalized()
	var right := (Vector3.UP if absf(n.y)<.85 else Vector3.RIGHT).cross(n).normalized()
	var up := n.cross(right)
	var rng := RandomNumberGenerator.new()
	rng.seed = hash(at.snapped(Vector3.ONE*.07))
	var count := 2+roundi(strength*3.)
	for i in count:
		var angle := (i+rng.randf_range(-.19,.19))*TAU/count
		var radial := right*cos(angle)+up*sin(angle)
		var dir := (radial+n*rng.randf_range(.4,1.1)).normalized()
		var point := at+radial*(.31+.35*strength)+n*.21
		var dims := Vector3(rng.randf_range(.24,.67),rng.randf_range(.1,.15),rng.randf_range(.18,.31))
		var pose := Transform3D(Basis(radial, n, radial.cross(n)),point)
		var v := drift*.43+dir*rng.randf_range(2.2,4.+7.*strength)
		deposit(pose,dims,BRICK,v,radial.cross(dir)*7.,strength*7.,rng.randi())

# A voxel run is a storage primitive. Connectivity, not the number of
# rows in the scan, determines how many bodies leave a torn slab.
var aggregate := "--voxel-strips" not in OS.get_cmdline_user_args()
var rafts := 0
var joined_boxes := 0
var plate_breaks := 0
var plate_volume := 0.
var plate_released := 0.
var handoff_peak := 0
var fresh_breaks := 0
var fracture_intact := "--box-slab-split" not in OS.get_cmdline_user_args()

func deposit_plate(grid: Structure.Volume,world: Transform3D,v: Vector3,w: Vector3,weight: float,code: Color,mesh: ArrayMesh=null,tier := 0) -> void:
	var groups := grid.slab_islands()
	for island in groups:
		var cells: int = island.count
		var central: Vector3 = island.center
		var volume := cells*grid._h.x*grid._h.y*grid._h.z
		var mass := weight*float(cells)/grid.count
		var local_grid: Structure.Volume = grid if groups.size()==1 else Structure.Web.subset(grid,island.spans)
		var pose := world.translated_local(central)
		var motion := v+w.cross(pose.origin-world.origin)
		var p := _prepare_piece(true)
		_birth += 1
		p.spawn_order = _birth
		p.material = STONE
		p.tier = tier
		p.grid = local_grid
		p.pivot = central
		if neighbors: p.wall_ids = neighbors.by_id
		p.volume = volume
		p.tint = code
		p.mass = mass
		p.center_of_mass_mode = RigidBody3D.CENTER_OF_MASS_MODE_CUSTOM
		p.center_of_mass = Vector3.ZERO
		for box: AABB in (Structure.Web.contacts(grid,island.spans) if Structure.Web.pack_contacts else island.spans):
			var centered := AABB(box.position-central,box.size)
			p.proxy = centered if not p.contacts else p.proxy.merge(centered)
			p.contacts.append(centered)
			var shape: BoxShape3D = _shapes.get(box.size)
			if not shape:
				shape = BoxShape3D.new()
				shape.size = box.size
				shape.margin = minf(.012,box.size[box.size.min_axis_index()]*.1)
				_shapes[box.size] = shape
			p.shapes.append(shape)
			PhysicsServer3D.body_add_shape(p.get_rid(),shape.get_rid(),Transform3D(Basis.IDENTITY,centered.get_center()))
		p.size = p.proxy.size
		# Swept query only. The actual Jolt body uses the occupied boxes.
		p.solid = BoxShape3D.new()
		p.solid.size = p.size
		p.reach = (p.proxy.size*.5+p.proxy.get_center().abs()).length()
		p.split_age = 0.
		var span := maxf(p.size.x,p.size.z)
		if span>1.15:
			p.split_speed = 6.
			p.strength = (10.+4.*fposmod(code.g,1.))*sqrt(minf(1.,8.*p.size.y/span))
		p.transform = pose
		var surface := Structure.SurfacePatch.new()
		if mesh and groups.size()==1:
			surface.mesh = mesh
		else:
			if kernel: local_grid.prepare_native(kernel)
			surface.mesh = local_grid.mesh()
		# Detail 31 is a structural floor in both views. Detached plates
		# keep their exact cut mesh but no longer fetch the deformation field.
		var tower := get_parent() as Structure
		if tower and tower.rigid_skin and roundi(fposmod(code.r,1.)*32.)==31:
			surface.publish(tower.rigid_skin,tower.rigid_cut)
		else:
			surface.publish(get_parent().skin,get_parent().cut_mat)
		surface.set_instance_shader_parameter("patch_id",Vector4(code.r,code.g,code.b,code.a))
		surface.set_instance_shader_parameter("plate_row",-1)
		surface.position = -central
		p.add_child(surface)
		_pieces.append(p)
		_activate(p,motion,w)
		rafts += 1
		joined_boxes += p.contacts.size()
		plate_volume += volume
		deposited += 1

# Both children share the same crack in the rest grid. The long bend
# follows the contact lever, the kinks vary with material and old cuts.
# Index by grid row, not by span: separate strips on either side of an
# old hole must resume at exactly the same place.
func _break_profile(p: Piece,axis: int) -> PackedFloat32Array:
	var grid := p.grid
	var across := 2-axis
	var step := grid._h[axis]
	var fraction := clampf(p.division,.21,.79) if p.division>0. else .5
	var width := p.size[axis]
	var cut := p.proxy.position[axis]+fraction*width+p.pivot[axis]
	var pivot := p.pivot[across]+clampf(p.split_contact[across],p.proxy.position[across],p.proxy.end[across])
	var seed_value := TAU*fposmod(p.tint.g,1.)+1.83*p.tier+.017*grid.count
	var skew := (fraction-.5)*signf(p.split_contact[across]-p.proxy.get_center()[across])
	var slope := clampf(.36*cos(seed_value)+.88*skew,-.57,.57)
	var teeth := minf(width*.125,step*1.62)
	var lower := p.proxy.position[axis]+p.pivot[axis]+step
	var upper := p.proxy.end[axis]+p.pivot[axis]-step
	var profile := PackedFloat32Array()
	profile.resize(grid._n[across])
	for row in profile.size():
		var x := grid._start[across]+(row+.5)*grid._h[across]-pivot
		var grain := sin(seed_value+3.35*x)+.46*sin(2.*seed_value+9.7*x)
		var line := cut+slope*x+teeth*grain*smoothstep(.0,step*3.,absf(x))
		profile[row] = grid._start[axis]+snappedf(clampf(line,lower,upper)-grid._start[axis],step)
	return profile

func _cut_ratio(p: Piece,pt: Vector3) -> float:
	var axis := 2 if p.grid and p.size.z>p.size.x else 0
	return clampf(.5+(pt[axis]-p.proxy.get_center()[axis])/p.size[axis],0.,1.)

func _break_plate(p: Piece,v: Vector3,w: Vector3) -> void:
	var grid := p.grid
	var axis := 0 if p.size.x>=p.size.z else 2
	var cross_axis := 2-axis
	var parts := [[],[]]
	var step := grid._h[axis]
	var profile := _break_profile(p,axis)
	for box: AABB in grid.spans():
		var a := box.position
		var b := box.end
		var cells := roundi(box.size[cross_axis]/grid._h[cross_axis])
		var first := roundi((a[cross_axis]-grid._start[cross_axis])/grid._h[cross_axis])
		var row := 0
		while row<cells:
			var begin := a
			begin[cross_axis] += row*grid._h[cross_axis]
			var end := b
			var mark := profile[first+row]
			row += 1
			while row<cells and profile[first+row]==mark: row += 1
			end[cross_axis] = a[cross_axis]+row*grid._h[cross_axis]
			for i in 2:
				var low := begin
				var high := end
				if i: low[axis] = maxf(low[axis],mark)
				else: high[axis] = minf(high[axis],mark)
				if high[axis]-low[axis]>step*.5: parts[i].append(AABB(low,high-low))
	var root := p.transform.translated_local(-p.pivot)
	var vel := v+w.cross(root.origin-p.position)
	var total := 0
	for group: Array in parts:
		if not group: continue
		var half := Structure.Web.loose_section(grid,group)
		total += half.count
		half.spans()
		deposit_plate(half,root,vel,w,p.mass*half.count/grid.count,p.tint,null,p.tier+1)
	if total!=grid.count: push_error("Detached plate lost occupied material")
	plate_released += p.volume
	plate_breaks += 1

func deposit(pose: Transform3D,size: Vector3,material: int,velocity: Vector3,spin: Vector3,energy: float,seed_id: int,carried_mass := 0.,separated := false,slab_code := Color.TRANSPARENT,strike := Vector3.ZERO) -> void:
	if not size.is_finite() or size[size.min_axis_index()]<=.001: return
	var r := Release.new()
	r.pose = pose.orthonormalized()
	r.size = size
	r.material = material
	r.v = velocity
	r.w = spin
	r.energy = maxf(0.,energy)
	r.seed_id = seed_id
	r.carried_mass = carried_mass
	r.separated = separated
	if fracture_intact and material==STONE and carried_mass>0. and slab_code.a>0. and minf(size.x,size.z)>maxf(.85,size.y*2.) and maxf(size.x,size.z)>2.25:
		r.slab_code = slab_code
		r.strike = strike
	# A queue of thin edges from a previously damaged slab must not
	# conceal the following storeys as they leave the structural model.
	if prioritize_slabs and (not structural.is_empty() or _requests.size()>=24) and material in [STONE,PIER] and size.x*size.y*size.z>=.20:
		structural.append(r)
	else:
		_requests.append(r)
	deposited += 1

func _release(r: Release) -> void:
	_rng.seed = r.seed_id*32749+1097
	# Work with the longest dimension along X and thinnest along Y.
	# Restoring a column's orientation also restores its true world centre.
	var dims := r.size
	var pose := r.pose
	var b := pose.basis
	var a := dims.max_axis_index()
	if a==1:
		pose.basis = Basis(b.y,-b.x,b.z)
		dims = Vector3(dims.y,dims.x,dims.z)
	elif a==2:
		pose.basis = Basis(b.z,b.y,-b.x)
		dims = Vector3(dims.z,dims.y,dims.x)
	if dims.z<dims.y:
		b = pose.basis
		pose.basis = Basis(b.x,b.z,-b.y)
		dims = Vector3(dims.x,dims.z,dims.y)
	# Long plates can settle intact and carry further debris. Separation
	# alone is not an impact. Use the same onset as a subsequent strike.
	var split := r.material==STONE and dims.x>2.25 and r.energy>6.
	# A panel still falling after its connection tears has not yet
	# delivered that potential energy to its own section. Let the next
	# contact fracture it at the actual impact point.
	if prioritize_slabs and r.v.y<0. and dims.z>dims.y*2. and r.material==STONE:
		split = false
	if r.material==BRICK:
		split = dims.x>1.42 and r.energy>5.
	if r.material==PIER and dims.x>2. and r.energy>4.:
		split = _rng.randf()<.44 and _pool.size()<FRAGMENT_BUDGET
	# A loose fitting was already separated by exact occupied volume.
	# Preserve it through admission. Its next impact can still split it.
	if split and not r.separated:
		if r.slab_code.a>0.:
			var point := pose.affine_inverse()*r.strike
			_break_intact(pose,dims,r.v,r.w,r.carried_mass,r.slab_code,point,.5+point.x/dims.x,0)
		else:
			_divide(pose,dims,r.material,r.v,r.w,r.energy,0,a==1,-1.,r.carried_mass)
	else:
		_spawn(pose,dims,r.material,r.v,r.w,0,a==1,r.carried_mass,r.slab_code)

# Give both complementary sections their own exact occupied collision
# spans and the release velocity at their respective centroids. No scatter
# impulse is added at the seam. The old box still costs one RID until it
# has actually failed, and this first split still produces only two RIDs.
func _break_intact(pose: Transform3D,size: Vector3,v: Vector3,w: Vector3,mass: float,code: Color,point: Vector3,division: float,tier: int) -> void:
	for section in Structure.Web.fresh_sections(size,point,division,code.g):
		deposit_plate(section,pose,v,w,mass*section.fraction,code,null,tier)
	fresh_breaks += 1
	plate_breaks += 1

func _divide(pose: Transform3D,dims: Vector3,kind: int,v: Vector3,w: Vector3,energy: float,tier: int,rows_on_x: bool,division := -1.,carried_mass: float = 0.) -> void:
	var f := _rng.randf_range(.337,.656)
	if division>0.: f = division
	elif kind==BRICK:
		# Thin joints separate before the brick body. Preserve total volume,
		# changing the split position to the nearest usable joint.
		var pitch := .105 if rows_on_x else .255
		f = clampf(snappedf(f*dims.x,pitch)/dims.x,.29,.71)
	var edge := -.5
	for half in 2:
		var frac := f if half==0 else 1.-f
		var width := dims.x*frac
		var at := pose.translated_local(Vector3((edge+.5*frac)*dims.x,0,0))
		var size := Vector3(width,dims.y,dims.z)
		edge += frac
		var turned := size.z>size.x
		if turned:
			var m := at.basis
			at.basis = Basis(m.z,m.y,-m.x)
			size = Vector3(size.z,size.y,size.x)
		var scatter := clampf(.13*energy,.19,2.1)
		var spin := w
		if kind==STONE or kind==PIER:
			# Equal opposite impulses through the cut centres leave
			# angular momentum unchanged. No random torques on concrete.
			scatter = .13*sqrt(maxf(0.,energy*energy-36.))
		else:
			spin += pose.basis*Vector3(_rng.randf_range(-.74,.74),_rng.randf_range(-.66,.66),_rng.randf_range(-.81,.81))*scatter
		var drift := v+w.cross(at.origin-pose.origin)
		drift += pose.basis.x*scatter*(-1. if half==0 else 1.)*(1.-frac)
		_spawn(at,size,kind,drift,spin,tier,rows_on_x!=turned,carried_mass*frac)

func _spawn(pose: Transform3D,size: Vector3,kind: int,v: Vector3,w: Vector3,tier: int,rows_on_x: bool,carried_mass := 0.,slab_code := Color.TRANSPARENT) -> void:
	var started := Time.get_ticks_usec() if _profile else 0
	var p: Piece
	if _reserve:
		p = _reserve.pop_back()
		if p.spawn_order>0:
			reused += 1
			p.split_speed = INF
			p.division = -1.
			p.contact = false
			p.strike_speed = 0.
			p.strike_impulse = 0.
			p.contact_speed = 0.
			p.max_impulse = 0.
			p.support_id = 0
			p.rolling = 0.
			p.quiet = 0.
			p.age = 0.
		else:
			staged += 1
			_unissued -= 1
	else:
		p = _prepare_piece()
	_birth += 1
	p.spawn_order = _birth
	p.lost_support = false
	p.support_birth = 0
	p.material = kind
	p.tint = slab_code
	p.split_contact = Vector3.ZERO
	p.rows_on_x = rows_on_x
	p.size = size
	p.volume = size.x*size.y*size.z
	p.tier = tier
	# Size, tier and material never change. Both impact and direct shots
	# use these limits until the two daughters get their own thresholds.
	p.split_age = .033 if kind==BRICK else .066
	if tier<2 and kind!=METAL and size.x>(.42 if kind==BRICK else 1.45):
		p.split_speed = 3.5 if kind==BRICK else 6.
	p.reach = size.length()*.51
	p.strength = _rng.randf_range(8.6,15.3)*(1. if kind==STONE else 1.24)
	if kind==BRICK: p.strength *= .35
	# Bending resistance per impact speed falls as the clear span to
	# thickness ratio grows. Thick chips retain their bulk resistance.
	if kind==STONE and size.z>size.y:
		p.strength *= sqrt(minf(1.,8.*size.y/size.x))
	var dims := (size*Vector3(.89,.978,.89)).snapped(Vector3(.04,.02,.04)).max(Vector3.ONE*.055)
	# A plate that can become two exact grids cannot start out smaller
	# than its children. Growing at the instant of fracture injects energy.
	if slab_code.a>0.: dims = size
	var shape: BoxShape3D = _shapes.get(dims)
	if not shape:
		shape = BoxShape3D.new()
		shape.size = dims
		shape.margin = minf(.018,dims.y*.10)
		_shapes[dims] = shape
	p.solid = shape
	PhysicsServer3D.body_add_shape(p.get_rid(),shape.get_rid())
	p.proxy = AABB(-dims*.5,dims)
	var density := 1.35 if kind==METAL else .66
	if kind==BRICK: density = .49
	p.mass = carried_mass if carried_mass>0. else clampf(size.x*size.y*size.z*density,.022 if kind==BRICK else .09,8.)
	# Clamp a contact already below grade before inserting into Jolt.
	pose.origin.y = maxf(pose.origin.y,_extent(pose.basis,dims)*.93)
	if neighbors:
		p.wall_ids = neighbors.by_id
		pose.origin = neighbors.clearance(pose,dims)
	p.transform = pose
	_mark(p)
	_track(p,true)
	_pieces.append(p)
	if (prioritize_slabs and _direct_bed) or (_pool.size()<MAX_ACTIVE and (_drift.is_empty() or (prioritize_slabs and size.x*size.y*size.z>=.20))):
		_activate(p,v,w)
	else:
		# Tail pieces are visible through their batch. Keep their RIDs
		# out of the physics space until the actual handoff to Jolt.
		p.armed = false
		p.collision_mask = 0
		p.collision_layer = 0
		var d := Drift.new()
		d.piece = p
		d.radius = .51*dims.length()
		d.v = v.limit_length(30.)
		d.w = w.limit_length(4.)
		_drift.append(d)
		fallback_count += 1
	if _profile: _spawn_us += Time.get_ticks_usec()-started

func _exit_tree() -> void:
	if _jolt:
		_jolt.disconnect_space(_jolt_space)
		_jolt = null
		_jolt_space = RID()
	if RenderingServer.frame_pre_draw.is_connected(_publish_pending):
		RenderingServer.frame_pre_draw.disconnect(_publish_pending)
	if _lazy: _expose_nodes()
	if _coverage:
		_coverage.users -= 1
		if not _coverage.users: _coverage_by_space.erase(_space_id)
		else:
			for p in _pieces:
				if p.settled: _coverage.remove(p.get_instance_id())
		_coverage = null
	if _profile and deposited:
		print("PILE_PROFILE stage=",_stage_bodies," fast=",_fast_support," pre_us=",_prepared_us,
			" spawn_us=",_spawn_us," act_us=",activation_us," probes=",_support_calls,
			" probe_us=",_probe_us," tail_us=",_tail_us," rays=",_tail_rays,
			" culled=",_tail_culled," step_us=",step_us," draw_us=",draw_us)

func _notification(what: int) -> void:
	if what==NOTIFICATION_TRANSFORM_CHANGED and _lazy and global_transform!=_lazy_frame:
		_expose_nodes()
	if what==NOTIFICATION_PREDELETE:
		# Unattached tail pieces do not participate in Node's teardown.
		for d in _drift:
			d.piece.free()
		for p in _reserve: p.free()
		for p in _returning: p.free()

func _extent(b: Basis,dims: Vector3) -> float:
	return .5*(absf(b.x.y)*dims.x+absf(b.y.y)*dims.y+absf(b.z.y)*dims.z)

func _restore_inertia(p: Piece,keep_live := false) -> void:
	if p.solver_mass==0.: return
	PhysicsServer3D.body_set_param(p.get_rid(),PhysicsServer3D.BODY_PARAM_MASS,p.mass)
	p.solver_mass = 0.
	conditioned_live -= 1
	if keep_live: _snapshot_request(p.get_instance_id(),-10)

func _connect_jolt() -> void:
	if not _try_native or _jolt or _bed_registered or not support_conditioning or not prioritize_slabs or not _stream or not is_inside_tree(): return
	var service = Engine.get_singleton("OfficeJolt")
	var space := get_world_3d().space
	if not service.connect_space(space):
		_try_native = false
		push_warning("Native office contact listener unavailable on this physics server")
		return
	_jolt = service
	_jolt_space = space
	_jolt.set_options(space,true,"--no-native-merge" not in OS.get_cmdline_user_args())

func finish_native_step() -> void:
	if not _jolt: _connect_jolt()
	if _jolt: _jolt.finish_step(_jolt_space)

func native_bed_stats() -> Dictionary:
	return _jolt.counters(_jolt_space) if _jolt else {}

func tag_deck(body: RID, released: bool) -> void:
	if released and not _jolt: _connect_jolt()
	if _jolt: _jolt.tag(body,2 if released else 0)

func _enable_conditioning() -> void:
	_connect_jolt()
	if _jolt: return
	# For a load M and a supporting piece m between two opposing
	# normal constraints the scalar residual after n sweeps is
	# (M/(M+m))^n. Halve it each step, keeping the support finite.
	var n := maxi(1,int(ProjectSettings.get_setting_with_override("physics/jolt_physics_3d/simulation/velocity_steps")))
	_bed_fraction = pow(2.,1./n)-1.
	var ack: PackedVector3Array = kernel.solve(PackedVector3Array([Vector3(-33,0,-9),Vector3.ZERO,Vector3(_bed_fraction,0,0)]))
	_bed_registered = ack[0].x==1.
	if not _bed_registered:
		support_conditioning = false
		push_error("Office extension missing support inertia stream")

static func _inverse_at(s: PhysicsDirectBodyState3D,point: Vector3,axis: Vector3) -> float:
	var lever := (point-s.transform.origin).cross(axis)
	return s.inverse_mass+lever.dot(s.inverse_inertia_tensor*lever)

# Compute this only on a change of overburden. Contact arms on thin,
# off-centre pieces make a centre-mass ratio alone insufficient. Use
# the current inertia to reconstruct the unconditioned response.
func _bearing_mass(p: Piece,load_mass: float) -> float:
	var own := PhysicsServer3D.body_get_direct_state(p.get_rid())
	if not own or own.inverse_mass<=0.: return p.mass
	var target := p.mass
	var rid := RID()
	var above: PhysicsDirectBodyState3D
	for i in own.get_contact_count():
		var n := own.get_contact_local_normal(i)
		if n.y>=-.55: continue
		var other := own.get_contact_collider(i)
		if rid!=other:
			rid = other
			above = PhysicsServer3D.body_get_direct_state(other)
		if not above or above.inverse_mass<=0.: continue
		var local := _inverse_at(own,own.get_contact_local_position(i),n)/own.inverse_mass
		var upper := _inverse_at(above,own.get_contact_collider_position(i),n)
		target = maxf(target,minf(load_mass,_bed_fraction*local/upper))
	return target

func _set_bearing(p: Piece,requested: float,predicted := false) -> void:
	var ack: PackedVector3Array = kernel.solve(PackedVector3Array([Vector3(-33,0,-12 if predicted else -11),_key(p.get_instance_id()),Vector3(p.mass/requested,0,0)]))
	if predicted:
		if ack[0].x!=1.: return
		swept_bearings += 1
	if requested<=p.mass:
		_restore_inertia(p)
		return
	if p.solver_mass==0.:
		conditioned_live += 1
		conditioned_contacts += 1
		conditioned_peak = maxi(conditioned_peak,conditioned_live)
	p.solver_mass = requested
	PhysicsServer3D.body_set_param(p.get_rid(),PhysicsServer3D.BODY_PARAM_MASS,requested)

# The broad phase only finds candidates. Require an existing upward
# reaction and a corner actually crossing an occupied bottom face
# during the next step. Never load a flying chip or a hole in a slab.
func _incoming_bearing(p: Piece,upper: PhysicsDirectBodyState3D,chip: Piece,index: int,dt: float) -> void:
	if chip.solver_mass>0. or chip.mass>=p.mass or chip.settled: return
	var lower := PhysicsServer3D.body_get_direct_state(chip.get_rid())
	if not lower or lower.inverse_mass<=0. or lower.sleeping: return
	if chip.max_contacts_reported==0:
		_snapshot_request(chip.get_instance_id(),-13)
		return
	var supported := false
	var grounded := false
	for j in lower.get_contact_count():
		if lower.get_contact_local_normal(j).y>.55:
			supported = true
			if lower.get_contact_collider_object(j) is StaticBody3D:
				grounded = true
				break
	if not supported: return
	var axis := upper.transform.basis.y
	if axis.y<.85: return
	var inv := upper.transform.affine_inverse()
	var rel := inv*lower.transform
	var travel := inv.basis*(upper.linear_velocity-lower.linear_velocity)*dt
	if travel.y>=0.: return
	var box := chip.contacts[index] if chip.grid else chip.proxy
	var target := chip.mass
	var response := 0.
	# Stock Godot exposes body mass, not per-pair contact settings.
	# Never project an impact mass onto a moving or freely supported
	# fragment. Only a quiet foot directly on a static foundation qualifies.
	var on_floor := grounded and _shock and not chip.grid and -travel.y>_predictive_distance and (
		lower.linear_velocity.length()+lower.angular_velocity.length()*chip.reach)*dt<_slop
	var bounds := rel*box
	for face: AABB in p.contacts if p.grid else [p.proxy]:
		if bounds.end.y<face.position.y+travel.y or bounds.end.y>face.position.y+_slop: continue
		for j in 8:
			var corner := box.get_endpoint(j)
			var tip := rel*corner
			var fraction := (tip.y-face.position.y)/travel.y
			if fraction<0. or fraction>1.: continue
			var hit := tip-travel*fraction
			if hit.x<face.position.x or hit.x>face.end.x or hit.z<face.position.z or hit.z>face.end.z: continue
			var local := _inverse_at(lower,lower.transform*corner,axis)/lower.inverse_mass
			var load := _inverse_at(upper,upper.transform*hit,axis)
			if on_floor: response = maxf(response,local/load)
			target = maxf(target,minf(p.mass,_bed_fraction*local/load))
	if response>0.:
		var result: PackedVector3Array = kernel.solve(PackedVector3Array([
			Vector3(-65,_slop,_predictive_distance),Vector3(response/chip.mass,1.,-travel.y)]))
		if result[0].x==65. and result[0].y>0.:
			# Godot changes all pairs of this chip, including its support.
			# Never reverse the mass hierarchy of the original pair.
			var weight := minf(p.mass,chip.mass/result[0].y)
			if weight>target:
				target = weight
				shock_bearings += 1
	if target>chip.mass:
		_bearing_next[chip] = maxf(target,_bearing_next.get(chip,0.))

func _activate(p: Piece,v: Vector3,w: Vector3) -> void:
	var started := Time.get_ticks_usec()
	if p.settled:
		if _coverage: _coverage.remove(p.get_instance_id())
		_track(p,true)
		_lost_supports[p.spawn_order] = true
		_wake_review = _pieces.size()
		unparked.emit(p)
		p.settled = false
		p.support_id = 0
	if not _stage_bodies or p.collision_layer!=4: p.collision_layer = 4
	if not _stage_bodies or p.collision_mask!=5: p.collision_mask = 5
	if not _stage_bodies or p.freeze: p.freeze = false
	if not _stage_bodies or p.sleeping or p.compact or p.direct_wall: p.sleeping = false
	_ceiling = maxf(_ceiling,p.position.y+p.reach)
	p.armed = true
	p.launched_at = p.position
	p.age = 0.
	p.quiet = 0.
	p.rolling = 0.
	p.born = _clock
	p.strike_speed = 0.
	# Reserve the full manifold for launch and incoming motion. A moving
	# counterpart also publishes the hit to a slow receiver in this kernel.
	var reports := 4 if neighbors else 2
	if _stream and _detailed_hits:
		var falling := sqrt(v.length_squared()+19.62*maxf(0.,p.position.y-p.reach))
		var fast := falling+w.length()*p.reach>=8.
		# Equal-depth contacts can arrive in worker-dependent order. Keep
		# the whole impact patch for both fragment classes before sorting.
		# The dense replay filled 320 slots on 37 body-steps. Preserve
		# the complete impact patch before the material reducer runs.
		if p.split_speed<INF or fast: reports = 96 if _small_manifolds else 512
		else: reports = 16 if _small_manifolds else 112
	if p.max_contacts_reported!=reports: p.max_contacts_reported = reports
	if _stream:
		if support_conditioning and prioritize_slabs and not _bed_registered and not _jolt: _enable_conditioning()
		var incident := p.compact and prioritize_slabs
		var reciprocal := reciprocal_reports and prioritize_slabs and not _raw_events
		_change(p,Vector3(p.reach,p.mass if incident or _bed_registered else 0.,reports if reciprocal else 0))
	if _audit_bed and v.y>12.:
		print("BED_IN id=",p.spawn_order," raw=",v," mass=",p.mass," size=",p.size," material=",p.material)
	if _swept_plates: p.continuous_cd = prioritize_slabs and p.size.x>=1.5
	p.linear_velocity = v.limit_length(Body.FRAGMENT_SPEED)
	p.angular_velocity = w.limit_length(6.)
	if p.direct_wall:
		p.wall_velocity = p.linear_velocity
		p.wall_spin = p.angular_velocity
		p.wall_asleep = false
	# Publish a fully configured body once. No live broadphase edits
	# for layers, velocity, contacts or material on its birth tick.
	if not p.is_inside_tree():
		if _batching: _attach.append(p)
		else: add_child(p)
	if _jolt and p.is_inside_tree(): _jolt.tag(p.get_rid(),3 if p.grid else 1)
	activated += 1
	activation_us += Time.get_ticks_usec()-started
	_pool.append(p)
	peak_active = maxi(peak_active,_pool.size())

# Give Jolt complete control until a genuine stationary support is under
# this box. Sleeping contacts on moving floors are not static supports.
func _support(p: Piece) -> int:
	if not _profile: return _find_support(p)
	var started := Time.get_ticks_usec()
	var result := _find_support(p)
	_support_calls += 1
	_probe_us += Time.get_ticks_usec()-started
	return result

func _find_support(p: Piece) -> int:
	if _lazy: _snapshot_request(p.get_instance_id(),-5)
	p.support_birth = 0
	var cast := p.global_transform.translated(Vector3.DOWN*.089)
	if p.grid:
		for i in p.contacts.size():
			var id := _probe_foot(p,p.shapes[i],cast.translated_local(p.contacts[i].get_center()))
			if id: return id
		return 0
	return _probe_foot(p,p.solid,cast)

func _probe_foot(p: Piece,shape: BoxShape3D,cast: Transform3D) -> int:
	_support_query.shape = shape
	_support_query.transform = cast
	var layer_below := 0
	for candidate in get_world_3d().direct_space_state.intersect_shape(_support_query,10):
		var base = candidate.collider
		if base is StaticBody3D:
			p.support_birth = 0
			return base.get_instance_id()
		if base is Piece and base.settled and base.position.y+.017<p.position.y:
			layer_below = base.get_instance_id()
			p.support_birth = base.spawn_order
	return layer_below

var _support_tick := 0

# A frozen chip is useful as a resting surface but cannot absorb an
# impact. Give that contact patch back its actual mass before a heavy
# falling fragment reaches it. Support loss is propagated by _activate.
var _mobile_bed := "--fixed-bed" not in OS.get_cmdline_user_args()
var _swept_plates := "--discrete-plates" not in OS.get_cmdline_user_args()
var _bed_query := PhysicsShapeQueryParameters3D.new()
var _bed_box := BoxShape3D.new()
var bed_wakes := 0

static func _sweeps_support(contact: AABB,travel: Vector3,support: AABB) -> bool:
	var expanded := AABB(support.position-contact.size*.5,support.size+contact.size)
	var from := contact.get_center()
	return expanded.has_point(from) or expanded.intersects_segment(from,from+travel)!=null

func _mobilise_bed(dt: float) -> void:
	var predictive := _predict_bed and _bed_registered
	if not _mobile_bed or not prioritize_slabs or (_parked_top<=0. and not predictive): return
	var space := get_world_3d().direct_space_state
	_bed_query.collision_mask = 8
	if not _bed_query.shape:
		_bed_box.margin = .001
		_bed_query.shape = _bed_box
	var contacts := {}
	for p: Piece in _pool:
		if p.mass<.85 or not p.is_inside_tree(): continue
		var state := PhysicsServer3D.body_get_direct_state(p.get_rid())
		if not state or state.sleeping: continue
		var v := state.linear_velocity
		if v.y>=-3.: continue
		var pose := state.transform
		var travel := v*dt*2.
		var height := pose.origin.y+travel.y-p.reach-global_position.y
		if height>_parked_top and (not predictive or height>_parked_top+1.): continue
		# Jolt intersect_shape ignores query.motion. Query the whole
		# two-step sweep, then test the occupied spans against its path.
		# Scale only the reusable query box, never a shared collider.
		var inverse := pose.affine_inverse()
		var delta := inverse.basis*travel
		var swept := p.proxy.merge(AABB(p.proxy.position+delta,p.proxy.size))
		_bed_query.transform = pose.translated_local(swept.get_center()).scaled_local(swept.size)
		_bed_query.margin = p.reach*state.angular_velocity.length()*dt*2.
		# Keep the original parked-body query separate so that active
		# contacts cannot displace any sleeping candidates from its result.
		if predictive and pose.basis.y.y>=.85:
			_bed_query.collision_mask = 4
			for hit in space.intersect_shape(_bed_query,64 if p.grid else 16):
				var chip := hit.collider as Piece
				if chip and chip!=p and chip.get_parent()==self:
					_incoming_bearing(p,state,chip,hit.shape,dt)
			_bed_query.collision_mask = 8
		if _parked_top<=0. or height>_parked_top: continue
		for hit in space.intersect_shape(_bed_query,64 if p.grid else 16):
			var chip := hit.collider as Piece
			if chip and chip.settled and chip.get_parent()==self and chip.mass<p.mass:
				if contacts.has(chip.spawn_order): continue
				var box := chip.contacts[hit.shape] if chip.grid else chip.proxy
				var bounds := ((inverse*chip.global_transform)*box).grow(_bed_query.margin)
				if p.grid:
					var bearing := false
					for contact in p.contacts:
						if _sweeps_support(contact,delta,bounds):
							bearing = true
							break
					if not bearing: continue
				elif not _sweeps_support(p.proxy,delta,bounds): continue
				contacts[chip.spawn_order] = chip
	var ids := contacts.keys()
	ids.sort()
	for id in ids:
		_activate(contacts[id],Vector3.ZERO,Vector3.ZERO)
		bed_wakes += 1

func _review_support() -> void:
	if _pieces.is_empty(): return
	# A support may leave the world and its body may be recycled in one
	# step. Recheck the actual dependants before the background sweep.
	# New losses during this pass propagate upwards on the next step.
	if not _lost_supports.is_empty():
		var wake_limit := MAX_ACTIVE
		if prioritize_slabs and _pool.size()>=MAX_ACTIVE:
			wake_limit = _pool.size()+8
		var lost := _lost_supports
		_lost_supports = {}
		for p: Piece in _pieces:
			if not p.settled or not lost.has(p.support_birth): continue
			if _pool.size()>=wake_limit:
				_lost_supports[p.support_birth] = true
				continue
			_reseat(p)
	if _wake_review>0: _wake_review -= 57
	elif _support_tick%4!=0: return
	# A missing support or another shot through a lower layer can unseat
	# the top of an already quiet stack. Back-pressure limits Jolt wakes.
	var probes := 5
	for i in mini(57,_pieces.size()):
		if _review>=_pieces.size(): _review = 0
		var p := _pieces[_review]
		_review += 1
		if not p.settled: continue
		var lower := instance_from_id(p.support_id)
		if lower is StaticBody3D and lower.is_inside_tree() and not p.grid: continue
		if lower is Piece and lower.settled and lower.spawn_order==p.support_birth: continue
		if _pool.size()>=MAX_ACTIVE: break
		_reseat(p)
		probes -= 1
		if probes==0: break

func _reseat(p: Piece) -> void:
	p.support_id = _support(p)
	if p.support_id: return
	p.lost_support = true
	support_losses += 1
	_activate(p,Vector3.ZERO,Vector3.ZERO)

func _park(p: Piece) -> void:
	if _jolt: _jolt.tag(p.get_rid(),0)
	_restore_inertia(p)
	if p.lost_support:
		resettled += 1
		p.lost_support = false
	if p.compact: _snapshot_request(p.get_instance_id(),-2)
	if _stream: _change(p,Vector3.LEFT)
	_track(p,false)
	p.armed = false
	p.max_contacts_reported = 0
	p.collision_layer = 4|8
	if not _stage_bodies or p.collision_mask!=5: p.collision_mask = 5
	p.freeze = true
	if not _whole_pages and not p.grid: p.sync()
	p.settled = true
	if _coverage:
		_coverage.add(p.get_instance_id(),p.global_transform*p.proxy)
	_parked_top = maxf(_parked_top,p.position.y+p.reach)
	parked.emit(p)

func _retire(p: Piece) -> void:
	if _jolt: _jolt.tag(p.get_rid(),0)
	_restore_inertia(p)
	if p.compact: _snapshot_request(p.get_instance_id(),-2)
	if _stream and not p.settled: _change(p,Vector3.LEFT)
	_track(p,false,true)
	if p.settled:
		if _coverage: _coverage.remove(p.get_instance_id())
		_wake_review = _pieces.size()
		_lost_supports[p.spawn_order] = true
		unparked.emit(p)
		p.settled = false
	_pieces.erase(p)
	if p.grid:
		if p.is_inside_tree(): remove_child(p)
		p.queue_free()
		return
	if not _whole_pages:
		p.batch.set_instance_transform(p.slot,Transform3D(Basis.from_scale(Vector3.ZERO),Vector3.ZERO))
	_holes[p.batch].append(p.slot)
	remove_child(p)
	# Never alias a daughter and its parent in the same Jolt manifold
	# or publication packet. Keep escaped and crushed bodies off-space
	# until the last contact set was drained on the following step.
	var recycled := _returning.size()+_reserve.size()
	if _stage_bodies: recycled -= _unissued
	if _stream and _recycle and recycled<128:
		PhysicsServer3D.body_clear_shapes(p.get_rid())
		p.solid = null
		p.freeze = false
		p.batch = null
		_returning.append(p)
	else: p.queue_free()

func _crush(p: Piece,impulse: Vector3,energy: float) -> void:
	var v := impulse
	var w := Vector3.ZERO
	if not p.freeze:
		if p.compact or p.direct_wall:
			var motion := _motion(p)
			v += motion[1]
			w = motion[2]
		else:
			v += p.linear_velocity
			w = p.angular_velocity
	_retire(p)
	secondary_count += 1
	if p.grid:
		_break_plate(p,v,w)
		return
	if p.tint.a>0. and p.material==STONE:
		_break_intact(p.transform,p.size,v,w,p.mass,p.tint,p.split_contact,p.division,p.tier+1)
		return
	if p.material==BRICK: brick_splits += 1
	_divide(p.transform,p.size,p.material,v,w,energy,p.tier+1,p.rows_on_x,p.division,p.mass)

var _clear_time := 0.

func _settle_tail(dt: float) -> void:
	if _drift.is_empty():
		_clear_time = 0.
		return
	# During a fall the contact budget keeps fresh impacts responsive.
	# Once releases stop, a packed layer may stay in contact indefinitely.
	# Continue handing the remaining real bodies to Jolt in small batches.
	# Never promote a ballistic sample to a static support.
	if prioritize_slabs and _requests.is_empty() and structural.is_empty():
		_clear_time += dt
	else:
		_clear_time = 0.
	# Transfer the same suffix, last-born first. No queries are interleaved
	# with these insertions. Only untouched entries need a ballistic step.
	var room := maxi(0,MAX_ACTIVE-_pool.size())
	if _clear_time>2.: room = maxi(room,mini(3,2*MAX_ACTIVE-_pool.size()))
	for i in mini(_drift.size(),mini(14,room)):
		var d: Drift = _drift.pop_back()
		_activate(d.piece,d.v,d.w)
	if _drift.is_empty(): return
	var space := get_world_3d().direct_space_state
	var base := global_position
	var drag := exp(-5.*dt)
	var gravity := 9.81*dt
	var turn := 5.5*dt
	var protected := neighbors!=null
	# A probe is valid for at most 9 physics steps. Bound the full
	# downward travel to the next probe, even when hit-stop ends now.
	# If no layer-8 collider could be reached, the ray's result is dead.
	# Wall deflections can change velocity suddenly so always probe them.
	var span := 9.*maxf(dt,1./Engine.physics_ticks_per_second)
	var top := _coverage.top if _coverage and not protected and Engine.time_scale<=1. else INF
	for i in range(_drift.size()-1,-1,-1):
		var d := _drift[i]
		var p := d.piece
		var pose := p.transform
		var pos := pose.origin
		var v := d.v
		v.y -= gravity
		pose.origin += v*dt
		if d.touched:
			var up := pose.basis.y
			if up.y<0.: up = -up
			var axis := up.cross(Vector3.UP)
			if axis.length_squared()>.001:
				pose.basis = pose.basis.rotated(axis.normalized(),minf(turn,up.angle_to(Vector3.UP)))
			v *= drag
		elif d.w.length_squared()>.0001:
			# Free spin is constant until deflection or ground contact.
			if d.dt!=dt or protected:
				d.rotation = Basis(d.w.normalized(),d.w.length()*dt)
				d.dt = dt
			pose.basis = d.rotation*pose.basis
		if protected:
			d.v = v
			pose.origin = neighbors.deflect(d,pose)
			v = d.v
		var xz := Vector2(pos.x,pos.z)
		if d.frames%9==0 or d.xz.distance_squared_to(xz)>.49:
			var start := base+pos
			if pos.y-d.radius-span*(maxf(0.,-v.y)+9.81*span)>top:
				d.floor_y = 0.
				if _profile: _tail_culled += 1
			else:
				_floor_query.from = start+Vector3.UP*.29
				_floor_query.to = start+Vector3.DOWN*(pos.y+.3)
				var result := space.intersect_ray(_floor_query)
				d.floor_y = result.position.y if result else 0.
				if _profile: _tail_rays += 1
			d.xz = xz
		d.frames += 1
		if v.y<=0.:
			var rest := d.floor_y+_extent(pose.basis,p.proxy.size)
			if pose.origin.y<=rest:
				pose.origin.y = rest
				d.touched = true
				v.y = 0.
				d.w = Vector3.ZERO
		d.v = v
		p.transform = pose

func _process(_dt: float) -> void:
	# In the whole-page path a late park, birth or retirement must make
	# this frame even during hit-stop. Flush at the last pre-draw barrier.
	# The dummy backend and explicitly stepped fixtures have no such draw.
	if _whole_pages and _pages_checked and is_processing() and DisplayServer.get_name()!="headless": return
	_publish_pending()

func _publish_pending() -> void:
	if not _draw_pending: return
	_draw_pending = false
	if kernel:
		var start := Time.get_ticks_usec()
		var result: PackedVector3Array = kernel.solve(_draw_events)
		if _bulk_draw: uploads += int(result[0].z)
		render_ticks += 1
		draw_us += Time.get_ticks_usec()-start
		_draw_events.resize(1)
		native_draws += int(result[0].x)
		if result[0].y: push_error("Expired debris slot")
		return
	for p in _pool:
		if not p.grid: p.batch.set_instance_transform(p.slot,p.transform.scaled_local(p.size))
	for d in _drift:
		var p := d.piece
		p.batch.set_instance_transform(p.slot,p.transform.scaled_local(p.size))

# Equivalent speed from normal work per unit mass, J * closing_speed / (2m).
# Use impulse from the same contact, never the peak from another face.
# A tiny fast chip can spall the surface without dividing the whole raft.
func _fracture_speed(p: Piece) -> float:
	if not p.grid: return p.contact_speed
	if p.strike_speed<=0. or p.strike_impulse<=0.: return 0.
	var incoming := minf(p.contact_speed,p.strike_speed)
	return sqrt(incoming*minf(incoming,p.strike_impulse/p.mass))

# A grazing corner can be fastest while a different point carries the
# impulse. Keep the grid cut, its lever and its work on the same contact.
# strike_at is world-space, hit_at already has the site origin removed.
func _break_point(p: Piece) -> Vector3:
	return p.to_local(p.strike_at) if p.grid else p.transform.affine_inverse()*p.hit_at

func _contact_fracture(dt: float) -> void:
	_receivers.clear()
	_blows.resize(1)
	_blows[0] = Vector3(-3,0,0)
	for p in read_impacts():
		if _stream: p.age = _clock-p.born
		if not p.contact or p.contact_speed<=p.split_speed or p.age+dt<=p.split_age: continue
		var speed := _fracture_speed(p)
		if speed<=p.split_speed: continue
		var pose := p.transform
		var flat := absf(pose.basis.y.dot(p.strike_normal if p.grid else p.hit_normal)) if p.material==STONE else .41
		var arm := _cut_ratio(p,_break_point(p))-.5
		var pitch := .105 if p.rows_on_x else .255
		_receivers.append(p)
		_blows.append(Vector3(speed,flat,p.tier))
		_blows.append(Vector3(arm,p.strength,fposmod(p.strength*3.73,1.)))
		_blows.append(Vector3(pitch/p.size.x,p.split_speed,p.material))
	if not _receivers: return
	native_hits += _receivers.size()
	var result: PackedVector3Array = kernel.solve(_blows)
	for i in _receivers.size():
		var p := _receivers[i]
		var response := result[i*3+1]
		if response.x>p.rolling:
			p.rolling = response.x
			if _stream: _change(p,Vector3(0,p.rolling,0))
			p.division = response.y
			if p.grid or p.tint.a>0.: p.split_contact = _break_point(p)

func _physics_process(dt: float) -> void:
	finish_native_step()
	if not deposited:
		# The first 128 are ready even for an immediate shot. Spread
		# remaining RID preparation over aiming time and stop at first
		# release. Never delay actual debris if the player shoots early.
		if _stage_bodies and _stream and _reserve.size()<MAX_ACTIVE:
			_prebuild(mini(8,MAX_ACTIVE-_reserve.size()))
		return
	_draw_pending = true
	var stamp := Time.get_ticks_usec()
	# Spread new contacts over the landing, avoiding a second burst of
	# split bodies just as the first mass hits the ground.
	handoff_peak = maxi(handoff_peak,_requests.size()+structural.size())
	var budget := 6 if _pool.size()>FRAGMENT_BUDGET else PER_TICK
	var probes := 7 if _pool.size()>FRAGMENT_BUDGET else 14
	if prioritize_slabs and (_direct_bed or _wave_bed):
		probes = maxi(probes,_pool.size()/20)
		budget = maxi(budget,2*_requests.size()+PER_TICK)
	_batching = _stream
	_support_tick += 1
	_ceiling = _parked_top
	_review_support()
	_mobilise_bed(dt)
	if kernel: _contact_fracture(dt)
	if _returning:
		if _stream: _reserve.append_array(_returning)
		else:
			for previous in _returning: previous.free()
		_returning.clear()
	# Restrict work per physics tick. Heavy impacts retain their peak while
	# a previous fracture is consuming the current tick's allowance.
	var decisions: PackedVector3Array
	var visits := _pool.size()
	if _stream:
		_changes[0] = Vector3(-33,dt,(_changes.size()-1)/2)
		_changes.resize(maxi(_changes.size(),maxi(MAX_ACTIVE,_pool.size())+1))
		decisions = kernel.solve(_changes)
		_changes.resize(1)
		visits = int(decisions[0].x)
		if visits<0 or int(decisions[0].z)!=_pool.size():
			push_error("Rubble activation stream out of sync")
			return
		_ceiling = maxf(_ceiling,decisions[0].y)
	_clock += dt
	for row in visits:
		var entry := decisions[row+1] if _stream else Vector3(_pool.size()-1-row,0,0)
		var i := int(entry.x) if _stream else visits-1-row
		var p := _pool[i]
		if _bed_registered and entry.y>=2.:
			var requested := _bearing_mass(p,entry.y-2.) if entry.y>2. else p.mass
			_set_bearing(p,requested)
		if entry.y<0. or (not _stream and p.position.y<Body.BELOW_SITE and p.wall_hits.is_empty()):
			_pool.remove_at(i)
			_retire(p)
			continue
		if not _stream:
			_ceiling = maxf(_ceiling,p.position.y+p.reach)
			p.age += dt
		else: p.age = entry.z
		# Off-axis loading of a slab concentrates force on the edge. A
		# broad face and already divided members resist the next split.
		if not kernel and p.contact and p.contact_speed>p.split_speed and p.age>p.split_age:
			var flat := absf(p.basis.y.dot(p.strike_normal if p.grid else p.hit_normal)) if p.material==STONE else .41
			var blow := _fracture_speed(p)*(1.22-.51*flat)/(1.+.55*p.tier)
			if blow>p.strength and blow>p.rolling:
				p.rolling = blow
				p.split_contact = _break_point(p)
				p.division = _cut_ratio(p,p.split_contact)
		# A deferred impact loses its energy. Never fracture settled slabs
		# merely because a dynamic-body slot became available later.
		if p.rolling>0.:
			p.rolling = maxf(0.,p.rolling-dt*28.)
			# Preserve a head-on fracture while a dense collapse is still
			# airborne. Reserve at least two primary releases per step.
			var dense := _pool.size()>=FRAGMENT_BUDGET
			var saturated := _pool.size()>=MAX_ACTIVE
			var room := not dense or (p.rolling>1.24*p.strength and p.tier==0 and budget>=6 and _pool.size()<MAX_ACTIVE-1)
			if kernel and dense:
				# Reserve four spawns for primary debris. A daughter that
				# does not fit yet goes to the existing swept handoff queue.
				room = budget>=6 and p.rolling>p.strength*(1.10 if saturated else 1.) and _drift.size()<BATCH
			var can_fracture := (prioritize_slabs and _direct_bed and p.grid!=null) or secondary_count<MAX_AUTO_SPLITS
			if p.rolling>p.strength and budget>=2 and can_fracture and room and p.split_speed<INF:
				if dense: dense_splits += 1
				if saturated: saturated_splits += 1
				_pool.remove_at(i)
				_crush(p,Vector3.ZERO,p.rolling)
				budget -= 2
				continue
		var probe := entry.y==1.
		if not _stream:
			var asleep := p.wall_asleep if p.direct_wall else p.sleeping
			var v := p.wall_velocity if p.direct_wall else p.linear_velocity
			var w := p.wall_spin if p.direct_wall else p.angular_velocity
			if asleep or (p.age>.38 and v.length_squared()<.058 and w.length_squared()<.042):
				p.quiet += dt
				probe = (asleep and p.quiet>=0.) or p.quiet>.46
			else: p.quiet = 0.
		# The first touching patch of a compound can be far from its
		# centroid. Require the complete Jolt body to reach equilibrium.
		if p.grid and not p.sleeping: probe = false
		if probe and probes>0:
			p.support_id = _support(p)
			probes -= 1
			if p.support_id:
				_pool.remove_at(i)
				_park(p)
			else:
				p.quiet = -.16
				if _stream: _change(p,Vector3(0,0,p.quiet))
	for chip: Piece in _bearing_next:
		if chip.is_inside_tree() and not chip.settled and chip.solver_mass==0.:
			_set_bearing(chip,_bearing_next[chip],true)
	_bearing_next.clear()
	var tail_start := Time.get_ticks_usec() if _profile else 0
	# Serve the mass-carrying stream before debris waiting for spare
	# contacts. Small cut-offs retain their own budget and birth order.
	for i: int in (structural.size() if prioritize_slabs and (_direct_bed or _wave_bed) else mini(6,structural.size())):
		_release(structural.pop_front())
	_settle_tail(dt)
	if _profile: _tail_us += Time.get_ticks_usec()-tail_start
	while not _requests.is_empty() and budget>=2:
		_release(_requests.pop_front())
		budget -= 2
	# Finish the whole activation packet before the next Jolt step.
	# No space queries or graphics updates interleaved with insertion.
	_batching = false
	if _attach:
		var start := Time.get_ticks_usec()
		for p in _attach:
			add_child(p)
			if _jolt: _jolt.tag(p.get_rid(),3 if p.grid else 1)
		_attach.clear()
		activation_us += Time.get_ticks_usec()-start
	var elapsed := Time.get_ticks_usec()-stamp
	step_us += elapsed
	max_ms = maxf(max_ms,elapsed*.001)

func _contact(p: Piece,at: Vector3,n: Vector3) -> Dictionary:
	var v := Vector3.ZERO
	if not p.freeze:
		if p.compact or p.direct_wall:
			var motion := _motion(p)
			v = motion[1]+motion[2].cross(at-p.position)
		else: v = p.linear_velocity+p.angular_velocity.cross(at-p.position)
	return {"at":at,"normal":n,"local":p.transform.affine_inverse()*at,"material":p.material,
		"velocity":v,"moving":not p.freeze,"pile":true}

func collect_boxes(batch: Structure.PickBatch) -> void:
	if _lazy: _snapshot_request(0,-5)
	for p in _pieces:
		if p.collision_layer==0: continue
		if p.grid:
			for box in p.contacts:
				batch.debris.add(p.transform,box)
				batch.pieces.append(p)
		else:
			batch.debris.add(p.transform,p.proxy)
			batch.pieces.append(p)

func ray(origin: Vector3,dir: Vector3,batch: Structure.PickBatch=null) -> Dictionary:
	if not origin.is_finite() or not dir.is_finite() or dir.is_zero_approx(): return {}
	# The aiming cursor runs between physics ticks. Read the last
	# synchronized Jolt poses and the exact box already used by sweep_ball.
	# This is also valid when the server is integrating on another thread.
	var aim := dir.normalized()
	var closest := 1500.
	if batch and kernel and batch.pieces.size()<16666:
		var hit := batch.debris.query(kernel,origin,aim,closest,true)
		if hit[0].x==0.: return {}
		var id := int(hit[1].x)
		var pose := batch.debris.poses[id]
		var piece: Piece = batch.pieces[id]
		var local := hit[2]
		var box := batch.debris.bounds_at(id)
		var relative := local-box.get_center()
		var index := (box.size*.5-relative.abs()).min_axis_index()
		var normal := Vector3.ZERO
		normal[index] = signf(relative[index])
		var pick := _contact(piece,pose*local,pose.basis*normal)
		pick.support_box = box
		pick.piece_id = piece.get_instance_id()
		pick.spawn = piece.spawn_order
		return pick
	if _lazy: _snapshot_request(0,-5)
	var best := {}
	for p in _pieces:
		if p.collision_layer==0: continue
		var delta := p.position-origin
		var distance := delta.dot(aim)
		if distance+p.reach<0. or distance-p.reach>=closest: continue
		if delta.cross(aim).length_squared()>p.reach*p.reach: continue
		var pose := p.transform
		var inv := pose.basis.transposed()
		var start := inv*(-delta)
		for box: AABB in (p.contacts if p.grid else [p.proxy]):
			if box.has_point(start): continue
			var point: Variant = box.intersects_ray(start,inv*aim)
			if point==null: continue
			var depth := start.distance_to(point)
			if depth>=closest: continue
			closest = depth
			var local: Vector3 = point
			var relative := local-box.get_center()
			var axis := (box.size*.5-relative.abs()).min_axis_index()
			var n := Vector3.ZERO
			n[axis] = signf(relative[axis])
			best = _contact(p,pose*local,pose.basis*n)
			best.support_box = box
			best.piece_id = p.get_instance_id()
			best.spawn = p.spawn_order
	return best

func sweep_ball(start: Vector3,motion: Vector3,radius: float) -> Dictionary:
	if radius<=0. or not start.is_finite() or not motion.is_finite() or motion.is_zero_approx(): return {}
	var best := {}
	var fraction := 1.
	if minf(start.y,start.y+motion.y)-radius>_ceiling: return {}
	if _lazy: _snapshot_request(0,-5)
	var length := motion.length()+radius
	for p in _pieces:
		var distance := length+p.reach
		if p.position.distance_squared_to(start)>distance*distance or p.collision_layer==0: continue
		var inv := p.transform.affine_inverse()
		for box: AABB in (p.contacts if p.grid else [p.proxy]):
			var c := Structure._sweep_box(inv*start,inv.basis*motion,radius,box,fraction)
			if not c: continue
			fraction = c.fraction
			best = _contact(p,p.transform*c.at,p.basis*c.normal)
			best.fraction = fraction
			best.center = start+motion*fraction
	return best

# A single strike has one finite work budget. Previously every exposed
# block received the full launch speed, even on the far side of the heap.
# Contour damage is local. Only released kinetic work is shared. A piece
# subdivided into identical daughters therefore receives the same net kick.
static func _pulse_share(radius: float, weighted_mass: float) -> float:
	if weighted_mass<=0.: return 0.
	# Reference patch of a single storey plate, using the game's stone
	# density, 20 cm thickness and a footprint proportional to tool size.
	var patch_mass := .66*.20*radius*radius
	return sqrt(patch_mass/(patch_mass+weighted_mass))

static func _pulse_speed(radius: float, dist: float) -> float:
	var x := clampf(1.-dist/radius,0.,1.)
	return (2.1+2.55*radius)*x*(2.-x)*.56

var pulse_count := 0
var pulse_peak := 0.
var pulse_work := 0.
func hit(at: Vector3,radius: float,direction: Vector3,selected: Piece=null) -> int:
	if not at.is_finite() or not direction.is_finite() or radius<=0.: return 0
	if _lazy: _snapshot_request(0,-5)
	var affected := 0
	var fractures := 0
	# Keep manual breakage available while the background admissions
	# use the regular contact slots. Limit additional wakes per action.
	var hit_limit := maxi(MAX_ACTIVE,_pool.size()+32) if prioritize_slabs else MAX_ACTIVE
	if selected: hit_limit = maxi(hit_limit,_pool.size()+3)
	var touched: Array[Piece] = []
	var local_points := PackedVector3Array()
	var ranges := PackedFloat32Array()
	var weighted_mass := 0.
	var full := _pulse_speed(radius,0.)
	for p: Piece in _pieces:
		if selected and p!=selected: continue
		var reach := radius+p.reach
		if at.distance_squared_to(p.position)>reach*reach or p.collision_layer==0: continue
		var pt := p.transform.affine_inverse()*at
		var dist := pt.distance_to(pt.clamp(p.proxy.position,p.proxy.end))
		if dist>radius: continue
		if p.grid:
			dist = INF
			for box in p.contacts:
				dist = minf(dist,pt.distance_to(pt.clamp(box.position,box.end)))
			if dist>radius: continue
		var exposure := _pulse_speed(radius,dist)/full
		if exposure<=0.: continue
		touched.append(p)
		local_points.append(pt)
		ranges.append(dist)
		weighted_mass += p.mass*exposure*exposure
	var share := _pulse_share(radius,weighted_mass)
	pulse_count += 1
	pulse_work += .5*weighted_mass*share*share*full*full
	for i in touched.size():
		var p := touched[i]
		var pt := local_points[i]
		var dist := ranges[i]
		var force := clampf(2.1+2.55*(radius-dist),1.,14.)
		var axis := p.position-at
		if axis.is_zero_approx(): axis = direction
		var kick := axis.normalized()*(_pulse_speed(radius,dist)*share)
		pulse_peak = maxf(pulse_peak,kick.length())
		if p.split_speed<INF and fractures<10 and force>(2.55 if p.material==BRICK else 3.) and _pool.size()<hit_limit-2:
			if not p.freeze: _pool.erase(p)
			if p.material!=BRICK: recovered += 1
			p.split_contact = pt
			p.division = _cut_ratio(p,pt)
			_crush(p,kick,force)
			fractures += 1
		elif p.freeze:
			if _pool.size()>=hit_limit: continue
			_activate(p,kick,Vector3.ZERO)
		else:
			p.sleeping = false
			p.quiet = 0.
			if _stream: _change(p,Vector3.ZERO)
			_restore_inertia(p,true)
			# Radial impulse acts through the mass centre. Tangential
			# motion and spin come from the actual contacts that follow.
			p.apply_central_impulse(kick*p.mass)
			if _stream and prioritize_slabs and (p.compact or reciprocal_reports): _snapshot_request(p.get_instance_id(),-7)
		affected += 1
	return affected
