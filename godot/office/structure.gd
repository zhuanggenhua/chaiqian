extends Node3D
## Rest-space member catalogue. Native office ownership follows the material graph.
## Only affected members acquire voxels. Whole units can change unit_of
## without rewriting vertex positions or uploading thousands of matrices.
const Web = preload("res://office/slab_web.gd")
const Volume = preload("res://voxel.gd")
const Facade = preload("res://office/facade.gdshader")
const Tenement = preload("res://village/tenement.gd")
const Plate = preload("res://office/plate_field.gd")
const H := 3.6
const TRANSFER_OFFICE: int = -2
var balance_site: bool = false
enum Surface { CONCRETE, GLASS, STEEL }
signal material_break(at: Vector3,normal: Vector3,material: int,energy: float)
signal loose_brick(pose: Transform3D,size: Vector3,seed_id: int)
var material_loss := PackedInt32Array([0,0,0])
var broken_glass := 0

class PanelPose:
	var frame := Transform3D.IDENTITY

# Cut meshes are immutable. There are no mesh edits, skeletons or per-surface
# overrides for MeshInstance3D to track. Keep the displayed resource alive
# through the RID change, even if several physics steps rewrite this panel.
class SurfacePatch extends GeometryInstance3D:
	var mesh: ArrayMesh
	var displayed: ArrayMesh
	var breach: Vector4
	var queued := false

	func publish(skin: ShaderMaterial, section: ShaderMaterial) -> void:
		for i in mesh.get_surface_count():
			mesh.surface_set_material(i,section if mesh.surface_get_name(i)=="cut" else skin)
		set_base(mesh.get_rid())
		displayed = mesh
		set_instance_shader_parameter(&"breach",breach)
		queued = false

class Part:
	# Child plates use their own mesh, seat and rotation, outside the
	# four shared shader lanes. Their local voxel origin never changes.
	var branch := false
	var rim := PackedInt32Array()
	var centroid := Vector3.ZERO
	var plate: Plate
	var id: int
	var cell: int
	var role: int
	var kind: int
	var material: int
	# Infill belongs to the mineral damage account but releases brickwork,
	# never concrete mullions or reinforcement.
	var masonry := false
	var fitting := false
	var glass_share := 1.
	var pos: Vector3
	var size: Vector3
	var bounds: AABB
	# Current loss of length along the post axis. All source dimensions,
	# voxel coordinates and patch geometry remain in the original frame.
	var shortening := 0.
	# Pivot a connected post around its upper face. Keep the bridge
	# between decks separate from permanent shortening at a free foot.
	var panel_pose: PanelPose
	var wall: WallAnchor
	var frame := Transform3D.IDENTITY:
		get:
			var base := panel_pose.frame if panel_pose else frame
			return wall.mount(base) if wall and wall.held else base
		set(value):
			wall = null
			panel_pose = null
			frame = value
	var fitted := false
	var fit_loss := 0.
	var proxy_angle := 0.
	var proxy_fitted := false
	var code: Color
	var index: int
	var vox: Volume
	var alive := true
	var fraction := 1.0
	var section := 1.0
	var shapes: Array[AABB] = []
	# Worker commits replace shapes. Until the compound is rebuilt the
	# previous array still owns the server's indices and local centres.
	var mounted_boxes: Array[AABB] = []
	var spans: Array[AABB] = []
	# Footprint in material space. Changing the post's own section or
	# rotating the carrier does not require casting the same nine rays.
	var sampled_count := -1
	var bearing_above := -1.
	var bearing_below := -1.
	var patch: GeometryInstance3D
	var mass: float
	var value: float

	func loss() -> float:
		return fit_loss if fitted else shortening

	func axial_scale() -> float:
		return 1.-loss()/size.y

	# Keep length out of the rotation. This lets queries rotate a world
	# ray or sphere into the member frame without rescaling its distance.
	func deformed_point(rest_local: Vector3) -> Vector3:
		if plate and plate.active: return plate.project(frame*rest_local if fitted else rest_local)
		var delta := loss()
		if delta!=0.:
			rest_local.y = pos.y+.5*delta+(rest_local.y-pos.y)*axial_scale()
		return frame*rest_local if fitted else rest_local

	func rest_point(local: Vector3) -> Vector3:
		if plate and plate.active: local = plate.unproject(local)
		if fitted: local = frame.affine_inverse()*local
		var delta := loss()
		if delta!=0.:
			local.y = pos.y+(local.y-pos.y-.5*delta)/axial_scale()
		return local

	# Visible bounds and voxel spans are in the unrotated member frame.
	func visible_bounds() -> AABB:
		var shift := Vector3.UP*loss()
		return AABB(bounds.position+shift,size-shift)

	func deformed_span(box: AABB) -> AABB:
		var scale_y := axial_scale()
		box.position.y = .5*loss()+box.position.y*scale_y
		box.size.y *= scale_y
		return box

	func mounted_normal(normal: Vector3) -> Vector3:
		if wall and wall.held: return (frame.basis.inverse().transposed()*normal).normalized()
		return frame.basis*normal

	func surface_basis(rest: Vector3) -> Basis:
		if plate and plate.active: return plate.tangent(frame*rest).orthonormalized()*frame.basis
		return frame.basis

	# The centre and the tangent belong to one material sample. Keep
	# the same orthonormalisation as surface_basis (proxy uses x/z).
	func surface_pose(rest: Vector3) -> Transform3D:
		var mount := frame
		if plate and plate.active:
			if plate.grid and (fitted or mount==Transform3D.IDENTITY):
				var sample := plate._grid_sample(mount*rest)
				return Transform3D(sample.basis.orthonormalized()*mount.basis,sample.origin)
			return Transform3D(surface_basis(rest),deformed_point(rest))
		var delta := loss()
		if delta!=0.:
			rest.y = pos.y+.5*delta+(rest.y-pos.y)*axial_scale()
		return Transform3D(mount.basis,mount*rest if fitted else rest)

	func patch_transform() -> Transform3D:
		if plate: return Transform3D(Basis.IDENTITY,pos)
		return Transform3D(frame.basis*Basis.from_scale(Vector3(1.,axial_scale(),1.)),deformed_point(pos))

# A floor strip and the parts fitted to it share a single material
# frame. Reject the entire strip before testing individual window spans.
class WallAnchor:
	var held := false
	var released := false
	var anchor := Vector3.ZERO
	var soffit := 0.
	var damage := 0

	# Top attachment and lower pin are independent. After pullout keep
	# the last plastic offset on the top frame, so the panel cannot snap
	# back to its rest pose or follow the departing floor.
	func detach_foot() -> void:
		released = true

	# Tensile strain of the longer diagonal, plus local buckling from
	# closure. Out-of-plane motion first rotates a pane while motion
	# along the frame racks it. Resolve in the local slab coordinates.
	static func pane_strain(dim: Vector3,slip_per_height: Vector3) -> float:
		var axis := 0 if dim.x>dim.z else 2
		var shift := slip_per_height*dim.y
		var diagonal := Vector3(absf(shift.x),dim.y-shift.y,absf(shift.z))
		diagonal[axis] += dim[axis]
		var gauge := sqrt(dim[axis]*dim[axis]+dim.y*dim.y)
		return maxf(diagonal.length()/maxf(.001,gauge)-1.,.46*slip_per_height.y)

	# The bottom rail follows the lower floor. Its top is stationary
	# in the folded slab frame. The shader uses the identical affine map.
	func mount(base: Transform3D) -> Transform3D:
		base.basis.y -= anchor
		base.origin += anchor*soffit
		return base

class Strip:
	# A query may cast many rays in one input event. The material-space
	# boxes change only at publication. Never cache the current wall pose.
	var pick_boxes := PackedVector3Array()
	var pick_parts: Array[Part] = []
	var pick_frame_only := false
	var pick_valid := false
	func prepare_pick(bare: bool) -> void:
		if pick_valid and bare==pick_frame_only: return
		pick_boxes.clear()
		pick_parts.clear()
		pick_frame_only = bare
		for p in parts:
			if not p.alive or (bare and p.role>1): continue
			pick_boxes.append(Vector3(pick_parts.size(),int(p.role==2),p.spans.size() if p.vox else 1))
			pick_parts.append(p)
			if p.vox:
				for box in p.spans:
					pick_boxes.append(p.pos+box.position)
					pick_boxes.append(p.pos+box.end)
			else:
				pick_boxes.append(p.bounds.position)
				pick_boxes.append(p.bounds.end)
		pick_valid = true
	var wall := WallAnchor.new()
	var bounds: AABB
	var parts: Array[Part] = []

class Unit:
	var spall_table := PackedVector3Array()
	var remnant := false
	var strips := {}
	var plate: Plate
	var flex_revision := 0
	var proxy_flex := false
	var mounted_valid := false
	var proxy_geometry := PackedVector3Array()
	var proxy_members: Array[Part] = []
	var proxy_rows := PackedInt32Array()
	var wall_dirty := false
	var plate_bound := 0.
	var leaves: Array[Part] = []
	var divided := false
	var folds: Array[Part] = []
	var retired := false
	var tile_dirty := false
	var wall_pieces := 0
	var level: int
	var quadrant: int
	var ids: Array[int] = []
	var parts: Array[Part] = []
	var draw: MultiMeshInstance3D
	var mesh_key := Vector3.ZERO
	var member_batch := PackedVector3Array()
	# Derived only from the uncut member order. Validate it against live
	# material and both floor endpoints before using the compact path.
	var rest_ids: Array[int] = []
	var flat_proxy := false
	var post_epoch := 0.
	var post_layout := PackedVector3Array()
	var end_changed := false
	# The frame solver may take multiple substeps before one draw. Keep
	# collision queries, cable anchors and pickups on the newest sample.
	var buffered := false
	var pending := false
	var motion := Transform3D.IDENTITY:
		get: return motion if pending else draw.transform
		set(value):
			if not buffered:
				draw.transform = value
				return
			if not pending and draw.transform==value: return
			motion = value
			pending = true
	func publish_motion() -> void:
		if pending:
			if not retired and draw.transform!=motion: draw.transform = motion
			pending = false
	var envelope: AABB
	var bounds: AABB
	var center: Vector3
	var mass: float
	var live: int
	func weigh() -> void:
		center = Vector3.ZERO
		mass = 0.0
		live = 0
		for p in parts:
			if p.alive:
				var m := p.mass*p.fraction
				var point := p.pos+p.centroid
				center += (p.deformed_point(point) if p.fitted or p.shortening>0. else point)*m
				mass += m
				live += 1
		center /= maxf(mass, .001)

class Cut:
	var p: Part
	var origin: Vector3
	var radius: float
	var tear := Vector3.ZERO
	var deleted := 0
	var grid: Volume
	var surface: ArrayMesh
	var proxies: Array[AABB] = []
	var pack_mesh := false
	var mesher
	var native_surface := false
	var native_stamp := false
	var recover := false
	var recover_bays: bool = false
	var coarse: Array[AABB] = []

	# Columns break across their shaft. Plates split in the floor plane.
	# A coarse shard needs unbroken material through its whole thickness
	# before this cut, and none left afterwards. Never fill an old hole.
	func _recover_section() -> void:
		var n: Vector3i = grid._n
		var h: Vector3 = grid._h
		var old: Volume = p.vox
		var mask: PackedByteArray
		mask.resize(n.x*n.y*n.z)
		var order: Vector3i = Vector3i(1,0,2) if p.role==0 else Vector3i(0,2,1)
		if p.role==1 and p.id%2: order = Vector3i(2,0,1)
		var a: int = order.x
		var b: int = order.y
		var c: int = order.z
		var stride: Vector3i = Vector3i(1,n.x*n.z,n.x)
		for y: int in n.y:
			for z: int in n.z:
				var cell: int = grid._base+y*grid._stride.y+z*grid._stride.z
				var dst: int = y*stride.y+z*stride.z
				for x: int in n.x:
					if not grid._solid[cell+x] and (not old or old._solid[cell+x]):
						mask[dst+x] = 1
		# Sweep full-depth runs with staggered lengths. All accepted
		# cells are consumed once. Edge slivers stay in the fines budget.
		var across: int = stride[a]
		var down: int = stride[b]
		for row: int in n[b]:
			for start: int in n[a]:
				var at: int = row*down+start*across
				if not mask[at]: continue
				var length: float = 1.52+float((p.id*7+at*11)%13)*.089
				var width: int = mini(n[a]-start,maxi(1,roundi(length/h[a])))
				var depth: int = mini(n[b]-row,roundi(1.53/h[b])) if p.role==1 else n[b]-row
				var best: int = 0
				var rows: int = 0
				var cols: int = 0
				for j: int in depth:
					for i: int in width:
						var id: int = at+i*across+j*down
						for k: int in n[c]:
							if not mask[id+k*stride[c]]:
								width = i
								break
						if i>=width: break
					if width==0: break
					if width*(j+1)>best and (j+1)*h[b]>=.42 and width*h[a]>=.58:
						best = width*(j+1)
						rows = j+1
						cols = width
				if not best: continue
				var low: Vector3i = Vector3i.ZERO
				low[a] = start
				low[b] = row
				var span: Vector3i = n
				span[a] = cols
				span[b] = rows
				coarse.append(AABB(grid._start+Vector3(low)*h,Vector3(span)*h))
				for j: int in rows:
					for i: int in cols:
						for k: int in n[c]: mask[at+i*across+j*down+k*stride[c]] = 0

	# Only coarse pieces contained in the exact positive occupancy
	# difference can leave a cut. The rest is fine aggregate. This runs
	# on the same worker, BEFORE the slab is partitioned into children.
	func keep_core() -> void:
		if not recover or not deleted or radius<1.45 or (p.vox and p.vox==grid): return
		if recover_bays:
			_recover_section()
			return
		var h := grid._h
		var n := grid._n
		var old := p.vox
		var span := Vector3(.54,1.63,.53) if p.role==0 else Vector3(1.61,.56,.96)
		if p.role==1 and p.id%2: span = Vector3(span.z,span.y,span.x)
		var width := Vector3i((span/h).round()).max(Vector3i.ONE).min(n)
		if deleted<width.x*width.y*width.z: return
		var low := Vector3i(((origin-grid._start)/h-Vector3(width)*.5).round()).clamp(Vector3i.ZERO,n-width)
		# Whole rows, including the inside of the piece, must be newly empty.
		for y in range(low.y,low.y+width.y):
			for z in range(low.z,low.z+width.z):
				var index := grid._base+y*grid._stride.y+z*grid._stride.z+low.x
				for k in range(index,index+width.x):
					if grid._solid[k] or (old and not old._solid[k]): return
		coarse.append(AABB(grid._start+Vector3(low)*h,Vector3(width)*h))

	# Same single-owner contract as prepare_surface. Nothing is written
	# through p.vox while physics is still using its published spans.
	# The byte header identifies the operation to an older DLL, which
	# rejects negative grid dimensions and takes the legacy fallback.
	func stamp(pitch: float) -> bool:
		if not mesher or p.masonry: return false
		var old := p.vox
		# Web.subset keeps the entire original slab envelope, including
		# empty cells. Occupancy alone cannot recover its lip partitions.
		if old and old._split_slab and old._bounds_min==Vector3i.ZERO and old._bounds_max==old._n-Vector3i.ONE:
			grid = old.duplicate_grid()
			deleted = grid.carve(origin,radius)
			return true
		var dims: Vector3i = old._n if old else Vector3i((p.size/pitch-Vector3.ONE*.00001).ceil()).max(Vector3i.ONE)
		var pane := p.material==Surface.GLASS
		var packet := PackedVector3Array([Vector3(-131,int(pane),int(p.role==1)),Vector3(dims),p.size,origin,Vector3.ZERO]).to_byte_array()
		packet.encode_double(48,radius)
		if old: packet.append_array(old._solid)
		var data: PackedByteArray = mesher.surface(packet)
		if data.size()<80 or data.decode_s32(0)!=-131: return false
		var changed := data.decode_s32(4)
		var count := data.decode_s32(8)
		var n := data.decode_s32(44)
		var plane := (dims.x+2)*(dims.z+2)
		var length := plane*(dims.y+2)
		var total := dims.x*dims.y*dims.z
		if changed<0 or count<0 or count+changed!=(old.count if old else total): return false
		var extra := data.size()-(80+length+plane+dims.y*4+n*24)
		if changed and count and (n<=0 or (extra!=0 and extra!=28)): return false
		native_stamp = true
		deleted = changed
		if not deleted:
			grid = old
			return true
		# Start with the small shell used by duplicate_grid(). The worker
		# has already filled the padded occupancy and all derived fields.
		grid = Volume.new(p.size,p.size.length())
		grid._n = dims
		grid._h = p.size/Vector3(dims)
		grid._stride = Vector3i(1,plane,dims.x+2)
		grid._base = plane+dims.x+3
		grid._total = total
		grid.count = count
		grid.fraction = float(count)/total
		grid.framed_glass = pane
		grid.finish = old.finish if old else (Volume.Finish.POST if p.role==0 else (Volume.Finish.SLAB if p.role==1 else Volume.Finish.PLAIN))
		grid._split_slab = old._split_slab if old else false
		grid._straight = data.decode_s32(12)
		grid.bearing = float(data.decode_s32(16))/(dims.x*dims.z)
		grid._bounds_min = Vector3i(data.decode_s32(20),data.decode_s32(24),data.decode_s32(28))
		grid._bounds_max = Vector3i(data.decode_s32(32),data.decode_s32(36),data.decode_s32(40))
		if not count:
			grid._solid.resize(length)
			grid._solid.fill(0)
			grid._layers.resize(dims.y)
			grid._layers.fill(0)
			grid._punctured.resize(plane)
			grid._punctured.fill(1)
			grid._bounds_max = dims-Vector3i.ONE
			return true
		if extra==28:
			rim = data.slice(80,96).to_int32_array()
			centroid = data.slice(96,108).to_vector3_array()[0]
		var cursor := 80+extra
		grid._solid = data.slice(cursor,cursor+length)
		cursor += length
		grid._punctured = data.slice(cursor,cursor+plane)
		cursor += plane
		grid._layers = data.slice(cursor,cursor+dims.y*4).to_int32_array()
		cursor += dims.y*4
		var boxes := data.slice(cursor).to_vector3_array()
		grid._spans.resize(n)
		for i in n: grid._spans[i] = AABB(boxes[2*i],boxes[2*i+1])
		for i in mini(n,8): grid._boxes.append(grid._spans[data.decode_s32(48+i*4)])
		if grid._split_slab: grid._fit_lips()
		return true

	var seat := Vector3.ZERO
	var web := false
	var rim := PackedInt32Array()
	var centroid := Vector3.ZERO
	var children: Array[Cut] = []
	# Separate the actual voxel components before making surfaces. Small
	# splinters stay on the parent mesh but cannot bridge two bearings.
	func partition() -> void:
		if not web or not grid.count: return
		if native_stamp and rim.size()==4: return
		grid.spans()
		var groups := grid.slab_islands()
		var index := Web.seat_index(groups,seat,grid._total) if groups.size()>1 else 0
		var hub: Dictionary = groups[index]
		rim = hub.edge
		centroid = hub.center
		if groups.size()<2 or p.branch: return
		var retained: Array = hub.spans.duplicate()
		for i in groups.size():
			if i==index: continue
			var data: Dictionary = groups[i]
			if data.count<grid._total*.055:
				retained.append_array(data.spans)
				continue
			var leaf := Cut.new()
			leaf.grid = Web.subset(grid,data.spans)
			leaf.centroid = data.center
			leaf.rim = data.edge
			leaf.origin = origin
			leaf.radius = radius
			leaf.pack_mesh = pack_mesh
			leaf.mesher = mesher
			leaf.proxies = leaf.grid.boxes()
			leaf.prepare_surface()
			children.append(leaf)
		if children:
			grid = Web.subset(grid,retained)


	func prepare_surface() -> void:
		if Web.pack_contacts and grid.finish==Volume.Finish.SLAB: Web.prepare_contacts(grid)
		# Each RD job builds its own private resource. The dummy renderer's
		# mesh RID allocator is not concurrent. On non-RD backends workers
		# supply only arrays and apply_cut creates the mesh on the main thread.
		if mesher: native_surface = grid.prepare_native(mesher)
		if pack_mesh:
			surface = grid.mesh()
			if surface and surface.get_surface_count():
				# ArrayMesh has packed its own copy. Keep the authoritative
				# occupancy and spans, drop transient triangles on this worker.
				grid._skin = []
				grid._cut = []
		else: grid.prepare_mesh()

class Cluster:
	var units: Array[Unit] = []
	var center: Vector3
	var mass: float
	var lo := 16
	var hi := -1
	var body: PhysicsBody3D
	var prev_v := Vector3.ZERO
	var pose := Transform3D.IDENTITY
	var moment := Vector3.ZERO
	var peak_level := -1
	var peak_torque := 0.
	var fatigue := 0.0
	var work := 0.0
	# A solver contact may occur while the worker owns a cut. Retain
	# the strongest impact in the assembly frame until we can partition.
	var landed := false
	var shock := 0.
	var local_impact := 0.
	var impact_point := Vector3.ZERO
	var impact_normal := Vector3.UP
	var shock_point := Vector3.ZERO
	var shock_normal := Vector3.UP
	var last_grind := Vector3(0,200,0)
	var collision_count := 0
	var shape_parts: Array[Part] = []
	# Quantized post lengths of the shapes most recently sent to Jolt.
	var lengths := PackedFloat32Array()
	# Snapshot after any contact-driven recentering, once per physics
	# step. All strips on a deck see the same incoming state.
	var frame_center := Vector3.ZERO
	var frame_v := Vector3.ZERO
	var frame_spin := Vector3.ZERO
	var frame_inertia := Basis.IDENTITY
	var inverse_mass := 0.
	var asleep := false

	func sample_body() -> void:
		var rigid := body as RigidBody3D
		frame_center = rigid.position
		frame_v = rigid.linear_velocity
		frame_spin = rigid.angular_velocity
		frame_inertia = rigid.get_inverse_inertia_tensor()
		inverse_mass = 1./rigid.mass
		asleep = rigid.sleeping

	var frame_force := Vector3.ZERO
	var frame_torque := Vector3.ZERO
	# A connected office stack owns one rigid body per floor. Ordinary
	# compounds, including all static geometry, remain their own leaf.
	var decks: Array[Cluster] = []

	func physical() -> Array[Cluster]:
		if not decks.is_empty(): return decks
		return [self]

	func deck(u: Unit) -> Cluster:
		if decks.is_empty(): return self
		var index := u.level-lo
		if index>=0 and index<decks.size() and u in decks[index].units: return decks[index]
		for child in decks:
			if u in child.units: return child
		return null

	func measure() -> void:
		center = Vector3.ZERO
		lo = 16
		hi = -1
		mass = 0.
		for u in units:
			mass += u.mass
			center += u.center*u.mass
			lo = mini(lo, u.level)
			hi = maxi(hi, u.level)
		center /= maxf(mass,.001)
	func sync() -> void:
		if not decks.is_empty():
			var bottom := decks[0]
			for child in decks:
				child.sync()
				if child.lo<bottom.lo: bottom = child
			body = bottom.body
			pose = bottom.pose
			return
		pose = body.transform.translated_local(-center)
		for u in units:
			u.motion = pose

var _buffer_poses := "--direct-poses" not in OS.get_cmdline_user_args()
var units: Array[Unit] = []
var parts: Array[Part] = []
var unit_of: Array[Unit] = []
var columns: Array[Part] = []
var floors: Array[Part] = []
var clusters: Array[Cluster] = []
var fixed: Cluster
var mat: ShaderMaterial
var skin: ShaderMaterial
var cut_mat: ShaderMaterial
var rigid_skin: ShaderMaterial
var rigid_cut: ShaderMaterial
var frame_only := false
var village := false
var _edits: Array[Cut] = []
var worker_mesh := false
# A/B switch keeps the reference path executable on the same asset.
var native_cuts := not "--legacy-cuts" in OS.get_cmdline_user_args()
var urgent_cuts := not "--normal-cut-workers" in OS.get_cmdline_user_args()
var _cut_profile := "--cut-profile" in OS.get_cmdline_user_args()
var cut_wait_us := 0
var cut_apply_us := 0
var cut_weigh_us := 0
var cut_native_count := 0
var cut_reused := 0
var _task := -1
var _submitted_at := -1
var fixed_commit := false
var surface_kernel
var native_surfaces := 0
var blast_origin: Vector3
var blast_radius: float
var start_usec: int
var removed := 0
var edited := 0
var openings := 0
var salvage := 0.0
# Track real removed volume, independent of voxel resolution. Retiring an
# entire bay for the rubble simulation does not count as a second cut.
var cut_volume := 0.
var arcade_ball := false
## Main campaign office. Only the shopfront's through-saw works in a plane.
## All other impacts use each part's full three-dimensional rest distance.
var contract_front := false
var site_id := -1

# Prepare only immutable source values ahead of a reset. Every playthrough
# consumes its own catalogue. No physics RID, live voxel or node is shared.
class Catalogue:
	var columns: Array[Part] = []
	var floors: Array[Part] = []
	var unit_of: Array[Unit] = []
	var units: Array[Unit] = []
	var parts: Array[Part] = []
	var batches := {}

	# Retain the office's panel IDs per bay, windows, floor heights and
	# roof setbacks. The open storey exposes the actual transfer columns.
	# Each changed box is shared by picking, cuts, Jolt and the renderer.
	static func stepped_office() -> Array:
		var layout: Array = []
		for source: Array in preload("res://office/panels.json").data:
			var level: int = int(source[0]) >> 4
			var member: int = int(source[1])
			if level==4 and member>1:
				continue
			var row: Array = source.duplicate()
			if level>4 or (level==4 and member==1):
				row[4] += 155.
				row[6] -= 80.
			if member==0 and level<4:
				row[7] = 96.
				row[9] = 96.
			if member==1 and level==4:
				# A thicker deck with a matching shorter post, no overlap.
				row[5] -= 8.
				row[8] += 16.
			elif member==0 and level==4:
				row[5] -= 8.
				row[8] -= 16.
			layout.append(row)
		return layout

	func _init() -> void:
		columns.resize(256)
		floors.resize(256)
		unit_of.resize(256)

	func prepare(budget := 0, residential := false, custom: Array=[]) -> bool:
		var data: Array = Tenement.panels() if residential else preload("res://office/panels.json").data
		if custom: data = custom
		var stop := mini(parts.size()+budget,data.size()) if budget>0 else data.size()
		for index in range(parts.size(),stop):
			var row: Array = data[index]
			var p := Part.new()
			p.id = parts.size()
			p.cell = int(row[0])
			p.role = mini(2, int(row[1]))
			p.kind = int(row[2])
			# Some aluminium shop and spandrel panels use the same atlas as
			# steel trim. Detail 3 has a mineral facing in facade.gdshader.
			p.material = Surface.GLASS if p.kind==2 else (Surface.STEEL if p.kind==3 and int(row[3])!=3 else Surface.CONCRETE)
			p.fitting = not residential and p.role==2 and p.kind==3 and int(row[3])==0
			p.pos = Vector3(row[4],row[5],row[6])*.01
			p.size = Vector3(row[7],row[8],row[9])*.01
			p.bounds = AABB(p.pos-p.size*.5,p.size)
			if p.role == 0: columns[p.cell] = p
			if p.role == 1: floors[p.cell] = p
			p.mass = 2.0 if p.role==0 else (7.0 if p.role==1 else minf(.18,p.size.x*p.size.y*p.size.z*.36))
			# Prices are per original member, independent of grid density.
			p.value = [30.,65.,2.][p.role]
			var seed_id := (44*43+p.cell*37+p.kind*13+(29 if p.pos.z<0 else 17)+(59 if p.pos.x<0 else 7))%97
			var detail := 30+p.role if p.role<2 else int(row[3])
			p.code = Color(float(p.kind)+float(detail)/32.,seed_id/97.,maxf(p.size.x,p.size.z),p.size.y)
			if residential:
				p.code.g = row[10]
				var depth := minf(p.size.x,p.size.z)
				p.masonry = p.role==2 and p.material==Surface.CONCRETE and detail in [Tenement.TILE,Tenement.PLASTER] and p.size.y>.25 and depth>=.10 and depth<=.30
			var q := (((p.cell >> 1)&1)+((p.cell >> 2)&2)) if residential else p.cell&15
			var key := (p.cell>>4)*4+q if residential else p.cell
			if not batches.has(key):
				var unit := Unit.new()
				unit.level = p.cell>>4
				unit.quadrant = q
				unit.bounds = p.bounds
				batches[key] = unit
				units.push_back(unit)
			var u: Unit = batches[key]
			unit_of[p.cell] = u
			if p.role==0: u.ids.append(p.cell)
			elif not residential:
				var strip: Strip = u.strips.get(p.cell)
				if not strip:
					strip = Strip.new()
					strip.bounds = p.bounds
					u.strips[p.cell] = strip
				strip.bounds = strip.bounds.merge(p.bounds)
				strip.parts.append(p)
			p.index = u.parts.size()
			u.bounds = u.bounds.merge(p.bounds)
			u.parts.append(p)
			parts.append(p)
		return parts.size()==data.size()

	# This asset stores one glass box across multiple real window
	# frames. Use existing metal mullion centre lines, keep the original
	# first ID and append only the extra panes. Never split door leaves.
	func separate_windows() -> void:
		for source in parts.size():
			var pane := parts[source]
			if pane.material!=Surface.GLASS: continue
			var axis := 0 if pane.size.x>pane.size.z else 2
			var normal := 2-axis
			var unit := unit_of[pane.cell]
			var strip: Strip = unit.strips[pane.cell]
			var seams: Array[float] = [pane.bounds.position[axis],pane.bounds.end[axis]]
			for bar in strip.parts:
				if bar.kind!=3 or roundi(fposmod(bar.code.r,1.)*32.)!=4: continue
				if bar.size[axis]>=bar.size[normal] or absf(bar.pos[normal]-pane.pos[normal])>.18: continue
				if absf(bar.pos.y-pane.pos.y)>.05 or bar.size.y<pane.size.y*.9: continue
				if bar.pos[axis]>seams[0]+.08 and bar.pos[axis]<seams[1]-.08:
					seams.append(bar.pos[axis])
			if seams.size()==2: continue
			seams.sort()
			var center := pane.pos
			var size := pane.size
			var mass := pane.mass
			var price := pane.value
			for i in seams.size()-1:
				var glass := pane
				if i:
					glass = Part.new()
					glass.cell = pane.cell
					glass.role = pane.role
					glass.material = pane.material
					glass.kind = pane.kind
					glass.code = pane.code
					glass.id = parts.size()
					glass.index = unit.parts.size()
					parts.append(glass)
					unit.parts.append(glass)
					strip.parts.append(glass)
				glass.size = size
				glass.size[axis] = seams[i+1]-seams[i]
				glass.pos = center
				glass.pos[axis] = (seams[i]+seams[i+1])*.5
				glass.bounds = AABB(glass.pos-glass.size*.5,glass.size)
				glass.glass_share = glass.size[axis]/size[axis]
				glass.value = price*glass.glass_share
				glass.mass = mass*glass.glass_share
				glass.code.b = glass.size[axis]

var _fields: Array[Plate] = []
var _plate_image: Image
var _plate_texture: ImageTexture
var _field_live := false

func begin_flex() -> void:
	if village: return
	for u in units:
		u.plate.edge = Vector2.ZERO
		u.plate.rim = Vector2.ZERO

func flex_edge(u: Unit,v: Unit,pa: Transform3D,pb: Transform3D,weight: float, lane := -1) -> void:
	if village or u.retired or v.retired or weight<=0.: return
	var across := u.quadrant^v.quadrant
	if u.level!=v.level or across<1 or across>2: return
	var axis := across-1
	var strength := clampf(weight,0.,1.)
	# The two ties on a side meet different panels. The surviving
	# inner strip may still carry the hub after the outer lip opens.
	if lane!=1:
		u.plate.edge[axis] = strength
		v.plate.edge[axis] = strength
	if lane!=0:
		u.plate.rim[axis] = strength
		v.plate.rim[axis] = strength
	u.plate.pose = pa
	v.plate.pose = pb

func end_flex() -> void:
	if village: return
	var live := false
	for u in units:
		var plate := u.plate
		if not plate.active and plate.edge.is_zero_approx() and plate.rim.is_zero_approx(): continue
		var q := u.quadrant
		var key := u.level*strands+q
		var hub := Vector3(0.,(u.level+1)*H-.17,0.)
		var extent := Vector3(13. if q&1 else -13.,0.,10.5 if q&2 else -10.5)
		if plate.resolve(_fields[key-q+(q^1)],_fields[key-q+(q^2)],_fields[key-q+(q^3)],hub,extent):
			u.flex_revision += 1
		if plate.margin>u.plate_bound:
			u.plate_bound = plate.margin+.15
			u.envelope = u.envelope.merge(u.bounds.grow(u.plate_bound))
			u.draw.multimesh.custom_aabb = u.envelope
		live = live or plate.active
	if live or _field_live: _field_dirty = true
	_field_live = live

var _field_dirty := false
var _post_draw := {}
var _column_queue := PackedVector3Array([Vector3(-24,0,0)])
var _column_refs: Array[Part] = []
var native_columns := 0
var _surface_stream := "--surface-stream" in OS.get_cmdline_user_args() or "--immediate-patches" in OS.get_cmdline_user_args()
var _batch_skin := "--immediate-patches" not in OS.get_cmdline_user_args()
var _surface_queue: Array[SurfacePatch] = []
var _sent := 0
var _merged := 0
var _retired := 0
var _publish_us := 0
var _peak_publish_us := 0

func _publish_surfaces() -> void:
	if not _surface_queue: return
	var at := Time.get_ticks_usec()
	for panel in _surface_queue:
		if not is_instance_valid(panel) or panel.is_queued_for_deletion():
			_retired += 1
			continue
		panel.publish(skin,cut_mat)
		_sent += 1
	_surface_queue.clear()
	var us := Time.get_ticks_usec()-at
	_publish_us += us
	_peak_publish_us = maxi(_peak_publish_us,us)

# Physics and hit queries keep their original tick rate. The renderer
# consumes just the last committed positions once per displayed frame.
func publish_motion() -> void:
	if _surface_queue: _publish_surfaces()
	if _buffer_poses and not village:
		for u in units:
			if u.pending: u.publish_motion()

func _process(_delta: float) -> void:
	publish_motion()
	if _post_draw:
		for post: Part in _post_draw:
			var owner := unit_of[post.cell]
			if not post.alive or owner.retired: continue
			if material_network and not owner.remnant and not post.patch and not post.vox and _post_draw[post]==2:
				_column_queue.append(owner.mesh_key)
				_column_queue.append(Vector3(post.cell,post.index,int(post.plate!=null and post.plate.active)))
				_column_refs.append(post)
			else: _draw_post(post)
		if _column_refs:
			var result: PackedVector3Array = surface_kernel.solve(_column_queue)
			var submitted := int(result[0].x)
			native_columns += submitted
			if submitted!=_column_refs.size():
				for k in _column_refs.size():
					if result[2*k+2].z<0.: _draw_post(_column_refs[k])
			_column_refs.clear()
			_column_queue.resize(1)
		_post_draw.clear()
	if not _plate_texture or not _field_dirty: return
	_field_dirty = false
	if surface_kernel:
		_upload_surface()
		return
	for u in units:
		if u.retired: continue
		var row := u.level*strands+u.quadrant
		u.plate.pose = u.motion
		u.plate.publish(_plate_image,row)
		if u.wall_dirty:
			u.wall_dirty = false
			for id in u.ids:
				var wall: WallAnchor = u.strips[id].wall
				var lane := (id&1)|((id>>1)&2)
				var d := wall.anchor if wall.held else Vector3.ZERO
				_plate_image.set_pixel(22+lane,row,Color(d.x,d.y,d.z,wall.soffit))
		if not u.folds: continue
		for slab in u.folds:
			if slab.alive:
				var lane := (slab.cell&1)|((slab.cell>>1)&2)
				Plate._pack(_plate_image,10+3*lane,row,slab.frame)
	# The rendering thread can still be consuming the previous upload next tick.
	_plate_texture.update(_plate_image.duplicate())

# The native packet is also large enough for the 26 x 64 RGBAF result.
# Rails change on a physics tick. Fold poses can also change on handoff.
const SURFACE_BYTES := 26*64*16
var _upload := PackedVector3Array()
func _upload_surface() -> void:
	var byte_count := field_columns*strands*16*16
	if _upload.is_empty():
		_upload.resize(ceili(byte_count/12.))
		_upload[0] = Vector3(-16,0,0)
	for u in units:
		if u.retired: continue
		var i := 1+25*(u.level*strands+u.quadrant)
		u.plate.pose = u.motion
		_upload[i] = u.plate.pose.origin
		if u.wall_dirty:
			u.wall_dirty = false
			for id in u.ids:
				var wall: WallAnchor = u.strips[id].wall
				var r := i+17+2*lanes[id]
				_upload[r] = wall.anchor if wall.held else Vector3.ZERO
				_upload[r+1] = Vector3(wall.soffit,0,0)
		for slab in u.folds:
			if not slab.alive: continue
			var f := slab.frame
			var j := i+1+4*lanes[slab.cell]
			_upload[j] = f.basis.x
			_upload[j+1] = f.basis.y
			_upload[j+2] = f.basis.z
			_upload[j+3] = f.origin
	var packet: PackedVector3Array = surface_kernel.solve(_upload)
	var immutable := packet.to_byte_array()
	immutable.resize(byte_count)
	_plate_texture.update(Image.create_from_data(field_columns,strands*16,false,Image.FORMAT_RGBAF,immutable))

var catalogue: Catalogue
var material_network := true
var strands := 4
var lanes := PackedInt32Array()
var field_columns := 26
var individual_bays := "--office-cells" in OS.get_cmdline_user_args()

# Partition the original materials once, before allocation of draw and
# collision resources. Cache IDs and poses by material, never by world sign.
func _assemble_net() -> void:
	var layout := PackedVector3Array([Vector3(-20,0,0)])
	var spans := PackedInt32Array()
	spans.resize(16)
	for id in columns.size():
		if columns[id]: spans[id&15] |= 1<<(id>>4)
	for i in 16:
		var score := Vector3.ZERO
		for d: int in [1,4]:
			if (d==1 and i%4==3) or (d==4 and i>=12): continue
			if spans[i]!=spans[i+d]: continue
			# Keep the setback as a free hinge. Compare the common strip
			# stiffness over the whole stack, not just the offset lobby.
			for l in 16:
				var id := 16*l+i
				if not columns[id]: continue
				var length := columns[id].pos.distance_squared_to(columns[id+d].pos)
				var width := floors[id].size.z if d==1 else floors[id].size.x
				score[1 if d==1 else 2] += width/maxf(.01,length)
		layout.append(Vector3.ZERO if individual_bays else score)
	var map: PackedVector3Array
	if material_network:
		for p in columns: layout.append(p.pos if p else Vector3.ZERO)
		if balance_site:
			# Older installed kernels also accept the original 273 rows.
			var flags: PackedVector3Array = surface_kernel.solve(PackedVector3Array([Vector3(-62,0,0),Vector3.ZERO]))
			if flags[1].z==529.:
				for p in columns: layout.append(p.size if p else Vector3.ZERO)
		map = surface_kernel.solve(layout)
	else:
		map.append(Vector3(4,0,0))
		for i in 16: map.append(Vector3(((i>>1)&1)+((i>>2)&2),(i&1)|((i>>1)&2),0))
	strands = int(map[0].x)
	assert(strands>=1 and strands<=16)
	lanes.resize(256)
	units = []
	units.resize(strands*16)
	for id in 256:
		if not unit_of[id]: continue
		var q := int(map[1+(id&15)].x)
		var slot := (id>>4)*strands+q
		lanes[id] = int(map[1+(id&15)].y)
		var u := units[slot]
		if not u:
			u = Unit.new()
			u.level = id>>4
			u.quadrant = q
			u.bounds = columns[id].bounds
			units[slot] = u
		u.ids.append(id)
		u.strips[id] = unit_of[id].strips[id]
		unit_of[id] = u
	while units.has(null): units.erase(null)
	for p in parts:
		var u := unit_of[p.cell]
		p.index = u.parts.size()
		u.parts.append(p)
		u.bounds = u.bounds.merge(p.bounds)
	if "--office-film" in OS.get_cmdline_user_args():
		print("MATERIAL cells=",unit_of.size()-unit_of.count(null)," carriers=",units.size()," width=",strands)


func _surface_material(shader: Shader) -> ShaderMaterial:
	var material := ShaderMaterial.new()
	material.shader = shader
	material.set_shader_parameter("stone_tex",preload("res://office/mineral.webp"))
	material.set_shader_parameter("metal_tex",preload("res://office/steel-wear.webp"))
	material.set_shader_parameter("signs_tex",preload("res://office/T_shop_names.png"))
	return material

func build() -> void:
	balance_site = site_id==TRANSFER_OFFICE and not village and individual_bays
	worker_mesh = RenderingServer.get_rendering_device()!=null
	mat = _surface_material(preload("res://village/walls.gdshader") if village else Facade)
	if site_id==6: mat.set_shader_parameter("palette",1)
	skin = mat.duplicate()
	skin.set_shader_parameter("patch",true)
	cut_mat = skin.duplicate()
	cut_mat.set_shader_parameter("section",true)
	if not village:
		rigid_skin = _surface_material(preload("res://office/rigid_slab.gdshader"))
		rigid_cut = rigid_skin.duplicate()
		rigid_cut.set_shader_parameter("section",true)
	var cube := BoxMesh.new()
	cube.material = mat
	material_network = material_network and not village and surface_kernel!=null
	if not village and DisplayServer.get_name()!="headless":
		cube.subdivide_width = 2
		cube.subdivide_depth = 2
	if village or not catalogue or balance_site: catalogue = Catalogue.new()
	var custom: Array = load("res://village/site_kit.gd").panels(site_id==7) if site_id>=6 else []
	if balance_site: custom = Catalogue.stepped_office()
	catalogue.prepare(0,village,custom)
	if balance_site:
		for p: Part in catalogue.parts:
			if p.role==0: p.mass *= p.size.x*p.size.z*p.size.y/(.69*.69*3.26)
			elif p.role==1: p.mass *= p.size.y/.34
	assert(custom or catalogue.parts.size()==(Tenement.panels().size() if village else 3921))
	if not village: catalogue.separate_windows()
	columns = catalogue.columns
	floors = catalogue.floors
	unit_of = catalogue.unit_of
	units = catalogue.units
	parts = catalogue.parts
	catalogue = null
	if not village: _assemble_net()
	if material_network:
		field_columns = 51
	if not village and DisplayServer.get_name()!="headless":
		# Allocate only after topology fixes the actual row count.
		# A queued replacement of the provisional 26x64 texture can race
		# the first 51-column upload on a separate render thread.
		_plate_image = Image.create(field_columns,strands*16,false,Image.FORMAT_RGBAF)
		_plate_image.fill(Color(0.,0.,0.,0.))
		_plate_texture = ImageTexture.create_from_image(_plate_image)
		for surface: ShaderMaterial in [mat,skin,cut_mat]:
			surface.set_shader_parameter("plate_data",_plate_texture)
	if not village: _fields.resize(strands*16)
	for u in units:
		if not village:
			u.plate = Plate.new()
			_fields[u.level*strands+u.quadrant] = u.plate
		var mm := MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		mm.use_custom_data = true
		mm.mesh = cube
		mm.instance_count = u.parts.size()
		u.envelope = u.bounds
		mm.custom_aabb = u.bounds
		for p in u.parts:
			if p.role!=0:
				p.plate = u.plate
				if p.plate:
					# Preserve the original material and detail bits.
					p.code.r += 4.*(1+lanes[p.cell])
			mm.set_instance_transform(p.index,Transform3D(Basis.from_scale(p.size),p.pos))
			mm.set_instance_custom_data(p.index,p.code)
		u.draw = MultiMeshInstance3D.new()
		u.buffered = _buffer_poses and not village
		u.draw.multimesh = mm
		# Remnants have their own upload path. Stable carriers own the
		# same MultiMesh across cracks, handoff and all physics substeps.
		var id := mm.get_instance_id()
		u.mesh_key = Vector3(id&4194303,(id>>22)&4194303,(id>>44)&1048575)
		if _plate_image: u.draw.set_instance_shader_parameter("plate_row",u.level*strands+u.quadrant)
		add_child(u.draw)
		u.weigh()
	if village and site_id<6: Tenement.fit_out(self)

func set_frame(value: bool) -> void:
	frame_only = value
	for m: ShaderMaterial in [mat,skin,cut_mat]:
		m.set_shader_parameter("frame_only",value)
	if rigid_skin:
		rigid_skin.set_shader_parameter("frame_only",value)
		rigid_cut.set_shader_parameter("frame_only",value)
	for p in parts:
		if p.patch: p.patch.visible = not value or p.role<2

# The deck transforms map the original building coordinates to the
# current scene. Both endpoint centres stay on their own slab as it
# rotates. No geometry is rebuilt and voxel grids stay in rest space.
func fit_post(p: Part,rel: Transform3D) -> void:
	if not p or p.role!=0 or not p.alive: return
	var top := p.pos+Vector3.UP*(p.size.y*.5)
	var base := rel*(top-Vector3.UP*p.size.y)
	var seat := floors[p.cell]
	if seat and seat.fitted:
		top = seat.frame*top
	if p.cell>=16:
		var other := floors[p.cell-16]
		if other and other.fitted:
			base = rel*(other.frame*(p.pos-Vector3.UP*(p.size.y*.5)))
	var axis := top-base
	var length := axis.length()
	if length<.001 or not is_finite(length): return
	var turn := Basis(Quaternion(Vector3.UP,axis/length))
	var offset := top-turn*(p.pos+Vector3.UP*(p.size.y*.5))
	length = minf(length,p.size.y+.065)
	if p.fitted and absf(p.fit_loss-(p.size.y-length))<.00001 and p.frame.basis.is_equal_approx(turn) and p.frame.origin.is_equal_approx(offset): return
	p.frame = Transform3D(turn,offset)
	p.fit_loss = p.size.y-length
	p.fitted = true
	_update_post(p)

func clear_post_fit(p: Part) -> void:
	if not p or not p.fitted: return
	p.frame = Transform3D.IDENTITY
	p.fit_loss = 0.
	p.fitted = false
	if p.alive: _update_post(p)

# amount includes elastic recovery. Never permit a singular inverse.
func shorten_post(p: Part,amount: float) -> void:
	if not p or p.role!=0 or not p.alive or not is_finite(amount): return
	var length := clampf(amount,0.,maxf(0.,p.size.y-.001))
	if p.fitted and unit_of[p.cell].remnant:
		# The frozen difference between the original and the new carrier
		# is permanent. Only the additional stroke belongs to this contact.
		if length==p.shortening: return
		p.fit_loss = minf(p.size.y-.001,p.fit_loss+length-p.shortening)
		p.shortening = length
		_update_post(p)
		return
	if p.shortening==length and not p.fitted: return
	p.shortening = length
	if p.fitted:
		clear_post_fit(p)
	else:
		_update_post(p)

func _update_post(p: Part) -> void:
	var u := unit_of[p.cell]
	var box := p.visible_bounds()
	if p.fitted:
		# Conservative broad phase for a sheared post protruding from
		# the original floor. Grow in small batches, not every frame.
		var rotated := p.frame*box
		if not u.envelope.encloses(rotated):
			u.envelope = u.envelope.merge(rotated.grow(.12))
			u.draw.multimesh.custom_aabb = u.envelope
	# Physics, rays and the broad phase already see this frame. Avoid
	# uploading intermediate post transforms on catch-up substeps.
	if village: _draw_post(p)
	elif _plate_image: _post_draw[p] = 1

func _draw_post(p: Part) -> void:
	if p.patch:
		p.patch.transform = p.patch_transform()
	elif not p.vox:
		var box := p.visible_bounds()
		var u := unit_of[p.cell]
		var pose := Transform3D(p.frame.basis*Basis.from_scale(box.size),p.deformed_point(p.pos))
		u.draw.multimesh.set_instance_transform(p.index,pose)

func hide_part(p: Part, retire_batch := false) -> void:
	salvage += p.value*p.fraction
	p.alive = false
	if p.plate:
		var strip: Strip = unit_of[p.cell].strips.get(p.cell)
		if strip: strip.pick_valid = false
	if balance_site and p.role==0:
		# Both faces cache the intersection with this post.
		if floors[p.cell]: floors[p.cell].bearing_below = -1.
		if p.cell>=16 and floors[p.cell-16]: floors[p.cell-16].bearing_above = -1.
	p.sampled_count = -1
	p.bearing_above = -1.
	p.bearing_below = -1.
	p.fraction = 0.
	p.section = 0.
	if p.patch:
		p.patch.queue_free()
		p.patch = null
	if not retire_batch and not p.branch:
		unit_of[p.cell].draw.multimesh.set_instance_transform(p.index,Transform3D(Basis.from_scale(Vector3.ZERO),p.pos))

func apply_cut(job: Cut) -> void:
	if job.native_surface: native_surfaces += 1
	var p := job.p
	if job.deleted==0 and not p.branch and not job.children: return
	if p.role<2: unit_of[p.cell].tile_dirty = true
	p.rim = job.rim
	p.centroid = job.centroid
	var split_volume := 0.
	for child in job.children: split_volume += child.grid.fraction
	cut_volume += maxf(0.,p.fraction-job.grid.fraction-split_volume)*p.bounds.get_volume()
	removed += job.deleted
	material_loss[p.material] += job.deleted
	if job.deleted: edited += 1
	if not p.vox and not p.branch: openings += 1
	p.vox = job.grid
	for chip in p.vox.loose:
		var pose := unit_of[p.cell].motion.translated_local(p.pos+chip.get_center())
		loose_brick.emit(pose,chip.size,p.id)
	# A second cut on the same member changes mesh data, not scene
	# ownership. Keep the instance RID, its parent and transform history.
	var patch := p.patch if native_cuts and p.vox.count else null
	if patch: p.patch = null
	hide_part(p,patch!=null)
	if p.material==Surface.GLASS and not p.vox.count: broken_glass += 1
	if not p.vox.count: return
	p.section = p.vox.bearing
	p.fraction = p.vox.fraction
	salvage -= p.value*p.fraction
	p.alive = true
	p.shapes = job.proxies
	p.spans = job.grid.spans()
	var mesh: ArrayMesh = job.surface if job.surface else p.vox.mesh()
	if not mesh or mesh.get_surface_count()==0:
		if patch: patch.queue_free()
		return
	if patch: cut_reused += 1
	var breach := Vector4(job.origin.x,job.origin.y,job.origin.z,job.radius)
	if _surface_stream and material_network and not village:
		var panel := patch as SurfacePatch if patch else SurfacePatch.new()
		panel.mesh = mesh
		panel.breach = breach
		p.patch = panel
		if not patch or not _batch_skin:
			panel.publish(skin,cut_mat)
		elif panel.queued:
			_merged += 1
		else:
			# Keep hit tests, dimensions and ownership on the current tick.
			# Pre-draw also runs if an impact pauses the tree before _process.
			if not _surface_queue and not RenderingServer.frame_pre_draw.is_connected(_publish_surfaces):
				RenderingServer.frame_pre_draw.connect(_publish_surfaces)
			_surface_queue.append(panel)
			panel.queued = true
	else:
		for s in mesh.get_surface_count():
			mesh.surface_set_material(s,cut_mat if mesh.surface_get_name(s)=="cut" else skin)
		p.patch = patch if patch else MeshInstance3D.new()
		p.patch.mesh = mesh
		p.patch.set_instance_shader_parameter("breach",breach)
	if not patch:
		if _plate_image and p.plate:
			var u := unit_of[p.cell]
			p.patch.set_instance_shader_parameter("plate_row",u.level*strands+u.quadrant)
			p.patch.extra_cull_margin = 2.
		p.patch.set_instance_shader_parameter("patch_id",Vector4(p.code.r,p.code.g,p.code.b,p.code.a))
		if village: p.patch.set_instance_shader_parameter("part_size",p.size)
	# The solver can advance while the worker is carving the original grid.
	p.patch.transform = p.patch_transform()
	p.patch.visible = not frame_only or p.role<2
	if not patch: unit_of[p.cell].draw.add_child(p.patch)

# Keep the exact published spans during a worker cut. A single packet
# covers every .7 m chord through a flexed slab, including both wall pins.
func _native_ray(u: Unit,pose: Transform3D,origin: Vector3,step: Vector3,t: float,stop: float,
		sectors: Array[Strip],undos: Array[Transform3D]) -> Dictionary:
	var rows := PackedVector3Array([Vector3(-14,t,stop),origin,step])
	if material_network: rows.append_array(u.plate.grid)
	else:
		for frame: Transform3D in [u.plate.dx,u.plate.dz,u.plate.corner]:
			rows.append(frame.basis.x)
			rows.append(frame.basis.y)
			rows.append(frame.basis.z)
			rows.append(frame.origin)
	var candidates: Array[Part] = []
	for k in sectors.size():
		var strip := sectors[k]
		var head := rows.size()
		rows.append(Vector3.ZERO)
		var base := undos[k]
		var wall := strip.wall.mount(strip.parts[0].frame).affine_inverse() if strip.wall.held else base
		for undo: Transform3D in [base,wall]:
			rows.append(undo.basis.x)
			rows.append(undo.basis.y)
			rows.append(undo.basis.z)
			rows.append(undo.origin)
		strip.prepare_pick(frame_only)
		rows.append_array(strip.pick_boxes)
		rows[head] = Vector3(rows.size(),candidates.size(),0)
		candidates.append_array(strip.pick_parts)
	var result: PackedVector3Array = surface_kernel.solve(rows)
	if result[0].x<0.: return {}
	var part := candidates[int(result[0].x)]
	var rest := result[1]
	var local := part.deformed_point(rest)
	return {"at":pose*local,"local":local,"rest_local":rest,"part":part,
		"normal":pose.basis*(part.surface_basis(rest)*result[2]),"fraction":result[0].y}

# Inverse-map short chords through a bent bay. Unbent members and
# columns retain the analytical fast paths below. Ray and sweep share
# the same published voxel spans, including while a cut is in flight.
func _flex_query(u: Unit,pose: Transform3D,origin: Vector3,step: Vector3,radius: float,limit: float) -> Dictionary:
	var bounds := u.bounds.grow(u.plate_bound+radius+.01)
	var end := origin+step*limit
	var entry: Variant = origin if bounds.has_point(origin) else bounds.intersects_segment(origin,end)
	if entry==null: return {}
	var leave: Variant = end if bounds.has_point(end) else bounds.intersects_segment(end,origin)
	if leave==null: return {}
	var length := step.length()
	var t := origin.distance_to(entry)/length
	var stop := minf(limit,origin.distance_to(leave)/length)
	var strips := u.strips.values()
	# Limit curved inverse mapping to candidate panels. Transform their
	# strip boxes once per ray, not once per sample along the whole bay.
	var sectors: Array[Strip] = []
	var undos: Array[Transform3D] = []
	for strip: Strip in strips:
		var member := strip.parts[0]
		var aabb := (member.frame*strip.bounds if member.fitted else strip.bounds).grow(radius+u.plate.margin+.01)
		if strip.wall.held: aabb = aabb.grow(strip.wall.anchor.length()*3.6)
		if not aabb.has_point(origin) and aabb.intersects_segment(origin,end)==null: continue
		sectors.append(strip)
		undos.append(member.frame.affine_inverse() if member.fitted else Transform3D.IDENTITY)
	if sectors.is_empty(): return {}
	if radius==0. and surface_kernel and t<stop:
		return _native_ray(u,pose,origin,step,t,stop,sectors,undos)
	var from := u.plate.unproject(entry)
	var result := {}
	while t<stop:
		var next := minf(t+.7/length,stop)
		if next<=t: break
		var to := u.plate.unproject(origin+step*next)
		var delta := to-from
		var ray_length := delta.length()
		var broad := AABB(from,delta).abs().grow(radius+.0001)
		var closest := 1.
		for slot in sectors.size():
			var strip := sectors[slot]
			var member := strip.parts[0]
			var start := from
			var travel := delta
			var scan := broad
			if member.fitted:
				var undo := undos[slot]
				start = undo*from
				travel = undo.basis*delta
				scan = AABB(start,travel).abs().grow(radius+.0001)
			if not strip.wall.held and not scan.intersects(strip.bounds): continue
			var slab_scan := scan
			var slab_start := start
			var slab_travel := travel
			var wall_scan := scan
			var wall_start := start
			var wall_travel := travel
			if strip.wall.held:
				var warp := strip.wall.mount(member.frame).affine_inverse()
				wall_start = warp*from
				wall_travel = warp.basis*delta
				wall_scan = AABB(wall_start,wall_travel).abs().grow(radius+.0001)
			for p in strip.parts:
				if strip.wall.held:
					scan = wall_scan if p.role==2 else slab_scan
					start = wall_start if p.role==2 else slab_start
					travel = wall_travel if p.role==2 else slab_travel
				if not p.alive or (radius==0. and frame_only and p.role>1): continue
				if not scan.intersects(p.bounds): continue
				var hit := {}
				var offset := start-p.pos
				var region := AABB(scan.position-p.pos,scan.size)
				for i in (p.spans.size() if p.vox else 1):
					var box := p.spans[i] if p.vox else AABB(-.5*p.size,p.size)
					if not box.intersects(region): continue
					if radius>0.:
						var candidate := _sweep_box(offset,travel,radius,box,closest)
						if not candidate: continue
						hit = candidate
						hit.span = box
						closest = candidate.fraction
					else:
						var point: Variant = box.intersects_ray(offset,travel)
						if point==null: continue
						var dist := offset.distance_to(point)
						if strip.wall.held and p.role==2: dist *= ray_length/maxf(.000001,travel.length())
						if dist>closest*ray_length: continue
						var rel: Vector3 = point-box.get_center()
						var axis := (box.size*.5-rel.abs()).min_axis_index()
						var n := Vector3.ZERO
						n[axis] = signf(rel[axis])
						hit = {"at":point,"normal":n}
						closest = dist/maxf(ray_length,.000001)
				if hit.is_empty(): continue
				var rest: Vector3 = hit.at+p.pos
				var fraction := lerpf(t,next,closest)
				# The inverse chord is only a candidate. Radius is measured
				# in world units. Solve the material point and impact time
				# together on a face, retaining rounded edge/corner normals.
				if radius>0. and absf(hit.normal[hit.normal.abs().max_axis_index()])>.999999:
					var axis: int = hit.normal.abs().max_axis_index()
					var trial := rest
					var time := fraction
					var span: AABB = hit.span
					for refine in 4:
						var jac := u.plate.tangent(p.frame*trial)*p.frame.basis
						if absf(jac.determinant())<.00001: break
						var inv := jac.inverse()
						var travel_dir := inv*step
						if absf(travel_dir[axis])<.00001: break
						var gap := origin+step*time-p.deformed_point(trial)-p.surface_basis(trial)*(hit.normal as Vector3)*radius
						if gap.length_squared()<1.e-10:
							if time>=0. and time<=limit and span.grow(.00001).has_point(trial-p.pos):
								rest = trial
								fraction = time
							break
						var off := inv*gap
						var advance := -off[axis]/travel_dir[axis]
						time += advance
						trial += off+travel_dir*advance
						trial[axis] = rest[axis]
				var local := p.deformed_point(rest)
				var normal: Vector3 = pose.basis*(p.surface_basis(rest)*hit.normal)
				result = {"at":pose*local,"local":local,"rest_local":rest,"part":p,
					"normal":normal,"fraction":fraction}
		if result: break
		t = next
		from = to
	return result

# Only share between synchronous queries, never across a physics step or
# publication. In particular a released strip must not keep its old owner.
class RaySet:
	var boxes := PackedVector3Array([Vector3.ZERO,Vector3.ZERO,Vector3.ZERO])
	var poses: Array[Transform3D] = []
	func add(pose: Transform3D,bounds: AABB) -> void:
		poses.append(pose)
		var inv := pose.affine_inverse()
		boxes.append(inv.basis.x)
		boxes.append(inv.basis.y)
		boxes.append(inv.basis.z)
		boxes.append(inv.origin)
		boxes.append(bounds.position)
		boxes.append(bounds.end)
	func bounds_at(index: int) -> AABB:
		var begin := 3+index*6+4
		return AABB(boxes[begin],boxes[begin+1]-boxes[begin])
	func query(solver,eye: Vector3,aim: Vector3,limit: float,loose := false) -> PackedVector3Array:
		boxes[0] = Vector3(-15,limit,int(loose))
		boxes[1] = eye
		boxes[2] = aim
		return solver.solve(boxes)

class PickBatch:
	var bays := RaySet.new()
	var debris := RaySet.new()
	var owners: Array[Unit] = []
	var pieces: Array = []

func pick_batch() -> PickBatch:
	if not surface_kernel: return null
	var batch := PickBatch.new()
	for stack in clusters:
		for g in stack.physical():
			for u in g.units:
				batch.bays.add(u.motion if stack==fixed else g.pose,u.envelope)
				batch.owners.append(u)
	return batch

func ray(origin: Vector3,dir: Vector3,limit := 9999.,batch: PickBatch=null) -> Dictionary:
	var closest := limit
	var result := {}
	dir = dir.normalized()
	if batch:
		var near := batch.bays.query(surface_kernel,origin,dir,limit)
		for k in int(near[0].x):
			var item := near[k+1]
			if item.y>closest+.001: break
			var pose := batch.bays.poses[int(item.x)]
			var inverse := pose.affine_inverse()
			var hit := _ray_unit(batch.owners[int(item.x)],pose,inverse*origin,inverse.basis*dir,closest)
			if hit:
				result = hit
				closest = hit.depth
	else:
		for stack in clusters:
			for g in stack.physical():
				for u in g.units:
					var pose := u.motion if stack==fixed else g.pose
					var inverse := pose.affine_inverse()
					var eye := inverse*origin
					var aim := inverse.basis*dir
					if u.envelope.intersects_segment(eye,eye+aim*closest)==null: continue
					var hit := _ray_unit(u,pose,eye,aim,closest)
					if hit:
						result = hit
						closest = hit.depth
	result.erase("depth")
	return result

func _ray_unit(u: Unit,pose: Transform3D,eye: Vector3,aim: Vector3,closest: float) -> Dictionary:
	var result := {}
	var flex := u.plate!=null and u.plate.active
	if flex:
		var contact := _flex_query(u,pose,eye,aim,0.,closest)
		if contact and contact.fraction<closest:
			closest = contact.fraction
			result = contact
	for p in u.parts:
		if not p.alive or (frame_only and p.role>1) or (flex and p.plate!=null): continue
		var start := eye
		var direction := aim
		if p.fitted:
			var undo := p.frame.affine_inverse()
			start = undo*eye
			direction = undo.basis*aim
		var scaled := p.fitted or p.shortening>0.
		var bounds := p.visible_bounds() if scaled else p.bounds
		var pt: Variant = bounds.intersects_ray(start,direction)
		if pt==null: continue
		var dist := start.distance_to(pt)
		var stretch := direction.length() if p.wall and p.wall.held else 1.
		if dist>=closest*stretch: continue
		if p.vox:
			if _task<0 and not scaled:
				dist = p.vox.ray(start-p.pos,direction)
			else:
				# The worker may own the grid. Published spans are
				# immutable for the entire duration of a query.
				dist = closest
				for span in p.spans:
					var box := p.deformed_span(span) if scaled else span
					var point = box.intersects_ray(start-p.pos,direction)
					if point!=null: dist = minf(dist,(start-p.pos).distance_to(point))
			if dist<0 or dist>=closest*stretch: continue
		dist /= stretch
		closest = dist
		var at := eye+aim*dist
		var rest := p.rest_point(at) if scaled else at
		var local := (rest-p.pos)/p.size
		var side := local.abs().max_axis_index()
		var normal := Vector3.ZERO
		normal[side] = signf(local[side])
		result = {"at":pose*at,"normal":pose.basis*p.mounted_normal(normal),"local":at,"rest_local":rest,"part":p}
	if result: result.depth = closest
	return result

# Conservative advancement against the rounded box, not a ray through a
# cubically inflated AABB. Each supporting plane gives a lower bound on
# the true time of impact, including at edges and corners.
static func _sweep_box(start: Vector3,motion: Vector3,radius: float,box: AABB,limit: float=1.) -> Dictionary:
	var fraction := 0.
	for iteration in 18:
		var center := start+motion*fraction
		var at := center.clamp(box.position,box.end)
		var delta := center-at
		var distance := delta.length()
		var normal := delta/maxf(.000001,distance)
		if distance<.000001:
			# An overlap can result from a rotating member. Only collide
			# if travelling farther into the closest surface.
			var arm := center-box.get_center()
			var side := (box.size*.5-arm.abs()).min_axis_index()
			normal = Vector3.ZERO
			normal[side] = 1. if arm[side]>=0. else -1.
			at[side] = box.end[side] if normal[side]>0. else box.position[side]
		var approach := -normal.dot(motion)
		if approach<=.000001: return {}
		if distance<=radius+.00001:
			return {"fraction":fraction,"at":at,"normal":normal}
		fraction += (distance-radius)/approach
		if fraction>limit+.000001: return {}
		fraction = minf(fraction,limit)
	return {}

# Sweeps use the last committed, complete voxel spans, never p.vox while
# a worker is editing it. Inspection mode only affects picking, not physics.
func sweep_ball(start: Vector3,motion: Vector3,radius: float) -> Dictionary:
	if radius<=0. or not is_finite(radius) or not start.is_finite() or not motion.is_finite() or motion.is_zero_approx(): return {}
	var closest := 1.
	var result := {}
	for stack in clusters:
		for g in stack.physical():
			for u in g.units:
				var pose := u.motion if stack==fixed else g.pose
				var inverse := pose.affine_inverse()
				var origin := inverse*start
				var step := inverse.basis*motion
				var sweep := AABB(origin,step*closest).abs().grow(radius+.0001)
				if not u.envelope.intersects(sweep): continue
				var flex := u.plate!=null and u.plate.active
				if flex:
					var contact := _flex_query(u,pose,origin,step,radius,closest)
					if contact and contact.fraction<closest:
						closest = contact.fraction
						result = contact
						result.center = start+motion*closest
						result.moving = stack!=fixed
						result.velocity = Vector3.ZERO
						if stack!=fixed:
							var moving := g.body as RigidBody3D
							result.velocity = moving.linear_velocity+moving.angular_velocity.cross(result.at-moving.position)
				for p in u.parts:
					if not p.alive or (flex and p.plate!=null): continue
					var from := origin
					var displacement := step
					var broad := sweep
					if p.fitted:
						var undo := p.frame.affine_inverse()
						from = undo*origin
						displacement = undo.basis*step
						broad = AABB(from,displacement*closest).abs().grow(radius+.0001)
					var scaled := p.fitted or p.shortening>0.
					var bounds := p.visible_bounds() if scaled else p.bounds
					if not bounds.intersects(broad): continue
					var hit := {}
					if not p.vox:
						hit = _sweep_box(from,displacement,radius,bounds,closest)
					else:
						var local := AABB(broad.position-p.pos,broad.size)
						for span in p.spans:
							var box := p.deformed_span(span) if scaled else span
							if not box.intersects(local): continue
							var candidate := _sweep_box(from-p.pos,displacement,radius,box,closest)
							if candidate:
								hit = candidate
								hit.at += p.pos
								closest = hit.fraction
					if hit.is_empty(): continue
					closest = hit.fraction
					var point: Vector3 = p.frame*hit.at
					var rest := p.rest_point(point) if scaled else point
					var at := pose*point
					var velocity := Vector3.ZERO
					if stack!=fixed:
						var body := g.body as RigidBody3D
						velocity = body.linear_velocity+body.angular_velocity.cross(at-body.position)
						# A bent post moves with both ends. Interpolate the
						# two point velocities for the ball's relative rebound.
						if p.role==0 and p.fitted and p.cell>=16 and stack!=g:
							var lower := stack.deck(unit_of[p.cell-16])
							if lower:
								var base := lower.body as RigidBody3D
								var other := base.linear_velocity+base.angular_velocity.cross(at-base.position)
								velocity = velocity.lerp(other,clampf((p.bounds.end.y-rest.y)/p.size.y,0.,1.))
					result = {"fraction":closest,"at":at,"normal":pose.basis*p.mounted_normal(hit.normal),
						"center":start+motion*closest,"part":p,"local":point,"velocity":velocity,"moving":stack!=fixed,
						"rest_local":rest}
	return result

# The two lips were joined in building coordinates when the tie broke.
# Keep that plane, even if its moving half travels before the worker runs.
var _dust_only := "--dust-only" in OS.get_cmdline_user_args()
var recover_bays: bool = false

# The opening tool has a radial falloff. Brittle finishes reach the edge
# of its envelope. Structural material requires a residual damage fraction
# before a voxel is severed, even with direct line of sight.
const CORE_THRESHOLD := .24

static func _chord(box: AABB,a: Vector3,b: Vector3) -> float:
	var from: Variant = box.intersects_segment(a,b)
	if from==null: return 0.
	var to: Variant = box.intersects_segment(b,a)
	if to==null: return 0.
	return (from as Vector3).distance_to(to)

# Count existing solid material on the path to the closest face. Published
# spans contain holes, so a later action can reach through a new opening.
# Work in each member's rest frame, including compressed and tilted floors.
static func _crossed(p: Part,a: Vector3,b: Vector3) -> float:
	var bounds := AABB(-p.size*.5,p.size)
	var depth := _chord(bounds,a,b)
	if depth<=0. or not p.vox: return depth
	var solid := 0.
	for span in p.spans: solid += _chord(span,a,b)
	return minf(depth,solid)

func _surface_damage() -> void:
	var core: Array[Cut] = []
	for job in _edits:
		if job.p.role<2: core.append(job)
	# Keep the pre-cut snapshot for all recipients of this one action.
	for job in core:
		var part := job.p
		var half := part.size*.5
		var face := job.origin.clamp(-half,half)
		var at := unit_of[part.cell].motion*part.deformed_point(part.pos+face)
		for other in core:
			if other==job: continue
			var p := other.p
			var local := unit_of[p.cell].motion.affine_inverse()*at
			var target := p.rest_point(local)-p.pos
			job.radius -= 2.*_crossed(p,other.origin,target)
			if job.radius<=0.: break
		if job.radius<=0. or job.origin.distance_to(face)>job.radius+.23:
			_edits.erase(job)

func request_cut(at: Vector3,radius: float,target: Unit=null, core_scale := 1.,lip: Unit=null,lip_axis := Vector3.ZERO,tear_grain := -1.,surface_load := false,stroke := false) -> bool:
	if _task>=0: return false
	if lip and (village or not target or target.retired): return false
	start_usec = Time.get_ticks_usec()
	blast_origin = at
	blast_radius = radius
	for stack in clusters:
		for g in stack.physical():
			if target and not target in g.units and (not lip or lip not in g.units): continue
			for u in g.units:
				if lip and u!=target and u!=lip: continue
				var pose := u.motion if stack==fixed else g.pose
				var local := target.motion.affine_inverse()*at if lip else pose.affine_inverse()*at
				var reach := radius
				var row := contract_front and stroke and stack==fixed and not target and not lip
				if row: local.z = clampf(local.z,u.envelope.position.z,u.envelope.end.z)
				if lip:
					# Asymmetric pullout. The other lip can remain almost whole.
					var grain := tear_grain if tear_grain>=0. else fposmod((u.level+target.quadrant*13)*.381966,1.)
					reach *= .38+.75*(grain if u==lip else 1.-grain)
				if not u.envelope.grow(reach*1.24+.23).has_point(local): continue
				var material_point := u.plate.unproject(local) if not lip and u.plate and u.plate.active else local
				for p in u.parts:
					if not p.alive or (lip and p.role==0): continue
					var probe := local if not p.plate else material_point
					var v := (p.frame.affine_inverse()*probe if p.fitted and not lip else probe)-p.pos
					if row: v.z = 0.
					var size := p.size
					if p.fitted or p.shortening>0.:
						v.y -= .5*p.loss()
						size.y -= p.loss()
					var r := reach*core_scale if p.role<2 else reach
					if surface_load and p.role<2: r *= 1.-CORE_THRESHOLD
					if p.material==Surface.GLASS: r *= 1.24
					elif p.material==Surface.STEEL: r *= .64
					if (v.abs()-size*.5).max(Vector3.ZERO).length_squared() > (r+.23)*(r+.23): continue
					var job := Cut.new()
					job.recover = not village and not target and p.role<2 and not p.branch and not _dust_only
					job.recover_bays = recover_bays and job.recover
					job.pack_mesh = worker_mesh
					job.mesher = surface_kernel
					# Snapshot the material point before dispatch. The rest-space
					# sphere is inscribed in the inverse-scaled ellipsoid. This
					# conservatively undercuts along Y during compression only.
					if p.fitted or p.shortening>0.: v.y /= p.axial_scale()
					job.origin = v
					job.radius = r
					job.p = p
					if lip and lip_axis!=Vector3.ZERO:
						job.tear = lip_axis if u==lip else -lip_axis
					elif lip:
						# The local normal points into this face of the torn floor.
						var axis := Vector3.AXIS_X if absf(local.x)<absf(local.z) else Vector3.AXIS_Z
						job.tear[axis] = signf(u.center[axis])
					_edits.append(job)
	if surface_load: _surface_damage()
	if _edits.is_empty(): return false
	# Godot allows just one low-priority worker on a default pool of four.
	# A large group must be ready at the next physics boundary. Ordinary
	# secondary edits retain the low quota to leave space for Jolt.
	var urgent := urgent_cuts and native_cuts and not village and surface_kernel!=null and _edits.size()>=64
	_submitted_at = Engine.get_physics_frames()
	_task = WorkerThreadPool.add_group_task(_carve,_edits.size(),mini(4,_edits.size()),urgent,"Local fracture")
	return true

func _carve(i: int) -> void:
	var job := _edits[i]
	var p := job.p
	var pitch := .09 if p.role==0 else (.15 if p.role==1 else .12)
	var tearing := not job.tear.is_zero_approx()
	if job.radius<2.1 and not tearing: pitch *= .65
	if native_cuts and not village and not tearing and job.stamp(pitch):
		if job.deleted: _finish_stamp(job,p)
		return
	job.grid = (p.vox.duplicate_grid() if job.recover_bays else p.vox) if p.vox else Volume.new(p.size,pitch)
	if not p.vox:
		if p.material==Surface.GLASS: job.grid.framed_glass = true
		elif p.masonry: job.grid.finish = Volume.Finish.BRICK
		elif p.role==0: job.grid.finish = Volume.Finish.POST
		elif p.role==1: job.grid.finish = Volume.Finish.SLAB
	if tearing:
		# Follow the tear into the surviving side of this particular lip.
		var half := p.size*.5
		var entry := job.origin.clamp(-half,half)
		var path := job.tear
		if p.role==1:
			path += job.tear.cross(Vector3.UP)*sin(float(p.id)*2.17)*.57
		else:
			path += Vector3.DOWN*.83
		var end := (entry+path*job.radius*1.46).clamp(-half,half)
		job.deleted = job.grid.fracture(entry,end,.12+.082*job.radius,1.,p.id*413)
	else:
		job.deleted = job.grid.carve(job.origin,job.radius)
	_finish_stamp(job,p)

func _finish_stamp(job: Cut,p: Part) -> void:
	if job.recover: job.keep_core()
	# A small hole leaves a crazed pane. When too little of the glass
	# survives, the rest drops out of the frame. Clear the actual grid
	# so that sweeps, picking and the accounting all see the opening.
	if job.deleted and p.material==Surface.GLASS and job.grid.fraction<.57 and job.grid.count:
		job.deleted += job.grid.carve(Vector3.ZERO,p.size.length()+.3)
	if job.deleted and job.grid.count:
		if not village and p.role==1:
			job.web = true
			job.seat = (columns[p.cell].pos-p.pos)*Vector3(1.,0.,1.)
			job.partition()
		job.grid.spans()
		if p.role<2: job.proxies = job.grid.boxes()
		job.prepare_surface()

func _weigh_cut(_g: Cluster,u: Unit) -> void:
	u.weigh()

func finish_cut() -> Array[Cluster]:
	var dirty: Array[Cluster] = []
	if _task<0: return dirty
	if fixed_commit:
		if Engine.get_physics_frames()<=_submitted_at: return dirty
	elif not WorkerThreadPool.is_group_task_completed(_task): return dirty
	var start := Time.get_ticks_usec()
	WorkerThreadPool.wait_for_group_task_completion(_task)
	cut_wait_us = Time.get_ticks_usec()-start
	_task = -1
	var count := _edits.size()
	cut_native_count = 0
	var changed := {}
	var weights := [0.,0.,0.]
	var points := [Vector3.ZERO,Vector3.ZERO,Vector3.ZERO]
	var normals := [Vector3.UP,Vector3.UP,Vector3.UP]
	for e in _edits:
		if e.native_stamp: cut_native_count += 1
		if e.deleted:
			var u := unit_of[e.p.cell]
			var k := e.p.material
			var removed_fraction := e.p.fraction-e.grid.fraction
			if removed_fraction>weights[k]:
				weights[k] = removed_fraction
				var pos := e.origin.clamp(-.5*e.p.size,.5*e.p.size)
				points[k] = u.motion*e.p.deformed_point(e.p.pos+pos)
				var direction := e.origin-pos
				if direction.is_zero_approx(): direction = e.origin
				direction.y *= e.p.axial_scale()
				if direction.is_zero_approx(): direction = Vector3.UP
				normals[k] = u.motion.basis*(e.p.surface_basis(e.p.pos+pos)*direction.normalized())
			apply_cut(e)
			changed[u] = true
	_edits.clear()
	for k in 3:
		if weights[k]>.025:
			material_break.emit(points[k],normals[k],k,clampf(sqrt(weights[k]),.15,1.))
	cut_apply_us = Time.get_ticks_usec()-start-cut_wait_us
	for g in clusters:
		for u in g.units:
			if changed.has(u):
				_weigh_cut(g,u)
				if not g in dirty: dirty.append(g)
	cut_weigh_us = Time.get_ticks_usec()-start-cut_wait_us-cut_apply_us
	if _cut_profile and count>=24:
		print("CUT_PROFILE frame=",Engine.get_process_frames()," step=",Engine.get_physics_frames()," edits=",count," native=",cut_native_count," wait_us=",cut_wait_us," apply_us=",cut_apply_us," weigh_us=",cut_weigh_us," reused=",cut_reused)
	return dirty

func _exit_tree() -> void:
	if RenderingServer.frame_pre_draw.is_connected(_publish_surfaces):
		RenderingServer.frame_pre_draw.disconnect(_publish_surfaces)
	if _surface_queue: _publish_surfaces()
	if _surface_stream and "--cut-profile" in OS.get_cmdline_user_args():
		print("SURFACE_STREAM plot=",name," reused=",cut_reused," published=",_sent," merged=",_merged," retired=",_retired," us=",_publish_us," peak_us=",_peak_publish_us)
	if _task>=0:
		WorkerThreadPool.wait_for_group_task_completion(_task)
		_task = -1
