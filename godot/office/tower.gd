extends "res://office/structure.gd"
## Game-scale section and fracture model. Jolt integrates all free motion.
## Support and split decisions use the surviving voxel sections and contact
## impulses, never a replay, fixed collapse plane, or animation timeline.
const Domains = preload("res://office/floor_domains.gd")
const Remnant = preload("res://office/remnant_mesh.gd")
var domains := Domains.new()
var _removed_cells := {}
var cleared_bay_area: float = 0.
var retired_bay_area: float = 0.
# The new owner of a plate may be a wing, a carrier, or the pile. None
# of these ownership changes imply that its material has been processed.
var slab_removed: Dictionary[int,float] = {}
var _cut_advances: Dictionary[int,float] = {}
var _unmeasured: Dictionary[int,bool] = {}
var metered_cut_area := 0.
var _legacy_invoice := "--transfer-invoice" in OS.get_cmdline_user_args()
var _original_masks := {}
const Reinforcement = preload("res://office/reinforcement.gd")
const Front = preload("res://office/fracture_front.gd")
const Suspension = preload("res://office/suspended_plate.gd")
var _hanging := {}
var _recheck_support := false
var plate_splits := 0
var retained_wings := 0
var swinging_wings := 0
var loose_wings := 0
var oblique_wings := 0
var max_swing := 0.
var max_live_wings := 0
var reroutes := 0
var extensions := 0
var split_seats := 0
var escaped_units := 0
var impulse_fractures := 0
var peak_velocity_jump := 0.

# Keep the seam cache coherent when a whole floor is shed without carving.
func hide_part(p: Part,retire_batch := false) -> void:
	if _bond_contacts and p.role<2 and not village: _bond_contacts.edit(unit_of[p.cell])
	if p.role==1: _cache_valid = false
	super.hide_part(p,retire_batch)

# A fitted interior object can follow the shared diaphragm until it
# loses its last mount. A racked wall has an independent lower pin:
# once the plate and post are gone it cannot follow another bay.
var loose_fittings := 0

func _drop_fittings(g: Cluster,u: Unit) -> bool:
	if village or u.retired: return false
	var dropped := false
	for id in u.ids:
		if floors[id].alive or columns[id].alive: continue
		var held := false
		for leaf in u.leaves:
			if leaf.cell==id and leaf.alive:
				held = true
				break
		if held: continue
		var has_frame := false
		for other in u.ids:
			if floors[other].alive or columns[other].alive:
				has_frame = true
				break
		var seat: FloorFrame.Support = _standing.get(u)
		var deck := g.deck(u) if not seat else null
		var body := deck.body as Body if deck else null
		if not seat and not body: continue
		var spin := seat.spin if seat else body.angular_velocity
		for p in u.parts:
			if not p.alive or p.cell!=id or not p.fitting: continue
			if has_frame and not (p.wall and p.wall.held): continue
			var point := p.pos
			var size := p.size
			if p.vox and p.spans:
				var box := p.spans[0]
				var offset := Vector3.ZERO
				var total := 0.
				for span in p.spans:
					box = box.merge(span)
					offset += span.get_center()*span.get_volume()
					total += span.get_volume()
				point += offset/maxf(total,.0000001)
				size = box.size
			var pose := u.motion*Transform3D(p.surface_basis(point),p.deformed_point(point))
			var volume := p.bounds.get_volume()*p.fraction
			size *= pow(volume/maxf(size.x*size.y*size.z,.0000001),1./3.)
			var v := seat.speed_at(pose.origin) if seat else body.linear_velocity+spin.cross(pose.origin-body.position)
			pile.deposit(pose,size,pile.METAL,v,spin,v.length(),p.id,p.mass*p.fraction)
			loose_fittings += 1
			dropped = true
			salvage -= p.value*p.fraction
			hide_part(p)
	return dropped

func _weigh_cut(g: Cluster,u: Unit) -> void:
	_drop_fittings(g,u)
	u.weigh()
	if g==fixed and _flight_rows.has(u) and u.live:
		if _strike and (_strike.kind!="projectile" or _strike.unit!=u): return
		if not _strike and blast_radius<=2.: return
		if not _air_hit or (not _strike and
				(u.motion*u.center).distance_squared_to(_hit_source)<(_air_hit.motion*_air_hit.center).distance_squared_to(_hit_source)):
			_air_hit = u

var _air_hit: Unit
func _kick_air() -> void:
	_sweep_epoch = -1
	var u := _air_hit
	_air_hit = null
	if not u or not _standing.has(u): return
	var node: FloorFrame.Support = _standing[u]
	var strike := _strike
	var mass := maxf(1.,u.mass)
	var amount := minf(mass*2.,blast_radius*30.)
	if strike:
		amount = minf(mass*5.5,5.*(strike.speed if strike.speed>0. else blast_radius*7.))
	var at := u.motion*strike.point if strike else _hit_source
	var normal := u.motion.basis*strike.normal if strike else _hit_n
	node.impulse_at(at,-normal*amount)
	if not contract_front:
		node.impact_work += amount/mass*minf(1.,blast_radius*.31) if strike else blast_radius*.52
	node.impact_at = u.motion.affine_inverse()*at
	node.impact_axis = u.motion.basis.transposed()*normal
	_touching_rows[u] = true

var core_count := 0
var core_volume := 0.

func _release_core(job: Cut,box: AABB) -> void:
	var part := job.p
	var u := unit_of[part.cell]
	var pt := part.pos+box.get_center()
	var pose := u.motion*Transform3D(part.surface_basis(pt),part.deformed_point(pt))
	var size := box.size
	size.y *= part.axial_scale()
	var v := Vector3.ZERO
	var w := Vector3.ZERO
	if _standing.has(u):
		var node: FloorFrame.Support = _standing[u]
		v = node.speed_at(pose.origin)
		w = node.spin
	else:
		for g in clusters:
			if g==fixed or not u in g.units: continue
			var b := g.deck(u).body as Body
			v = b.linear_velocity+b.angular_velocity.cross(pose.origin-b.position)
			w = b.angular_velocity
			break
	var ray := pose.origin-blast_origin
	var edge := 1.-minf(ray.length()/job.radius,1.)
	var direction := (ray.normalized()+_hit_n*.65).normalized()
	v += direction*(1.5+3.*edge)
	w += direction.cross(pose.basis.y)*2.4
	var mass := part.mass*box.get_volume()/part.bounds.get_volume()
	pile.deposit(pose,size,pile.PIER if part.role==0 else pile.STONE,v,w,v.length(),part.id,mass,recover_bays,
		part.code if recover_bays and part.role==1 else Color.TRANSPARENT,blast_origin)
	core_count += 1
	core_volume += box.get_volume()

func _meter_removed(id: int,requested: float) -> void:
	var old: float = _cut_advances.get(id,0.)
	var paid := minf(requested,slab_removed.get(id,0.))
	if paid<=old: return
	var span := floors[id].size
	var advance := (paid-old)*span.x*span.z*2./3.
	_cut_advances[id] = paid
	metered_cut_area += advance
	cleared_bay_area += advance

# An impact can remove concrete without retiring a persistent slab. Wait
# for the detached bay to take a new bearing below its old floor before
# accepting its measured cuts. The dismantling third remains payable only
# at retirement. An intact falling plate has no removed area to invoice.
func _measure_landed(d: Cluster) -> void:
	for unit in d.units:
		for id in unit.ids:
			if not _unmeasured.has(id): continue
			var original := floors[id].pos
			if original.y-(d.pose*original).y<H: continue
			_meter_removed(id,slab_removed[id])
			_unmeasured.erase(id)

var _saw_stroke := false
var _struck_web: Unit
var _contact_score := INF
var _frame_volume := 0.

func _load_struck_web() -> void:
	var seat := _struck_web
	_struck_web = null
	_contact_score = INF
	var volume := _frame_volume
	_frame_volume = 0.
	if not seat or not _standing.has(seat) or _flight_rows.has(seat): return
	# One impact per stroke, regardless of tessellation. The surviving web
	# can transmit shear into adjacent bearings. It cannot remove their slabs.
	var reach := 3.4 if _strike else 5.4
	var strength := clampf(blast_radius/(2.65 if _strike else 5.2),0.,1.15)
	var work := reach*strength*minf(1.,volume/(.55 if _strike else 2.))
	var mass := _full_mass/maxi(1,columns.size())
	_damage_ring(seat,seat.motion.affine_inverse()*_hit_source,work*mass*_gravity*.135)

func apply_cut(job: Cut) -> void:
	_cache_valid = false
	if contract_front and material_network and job.p.role<2 and job.deleted>0 and not job is Front.Step and not _saw_stroke and (not _strike or _strike.kind=="projectile"):
		var receiver := unit_of[job.p.cell]
		if _standing.has(receiver) and not _flight_rows.has(receiver):
			_frame_volume += job.p.bounds.get_volume()*float(job.deleted)/job.grid._total
			var nearest := job.p.bounds.get_center().distance_squared_to(receiver.motion.affine_inverse()*_hit_source)
			if nearest<_contact_score:
				_struck_web = receiver
				_contact_score = nearest
	if individual_bays and not village and job.p.role==1 and job.deleted>0:
		var id := job.p.cell
		var fraction := float(job.deleted)/job.grid._total
		slab_removed[id] = minf(1.,slab_removed.get(id,0.)+fraction)
		if not _legacy_invoice:
			if _strike or job is Front.Step: _unmeasured[id] = true
			else: _meter_removed(id,_cut_advances.get(id,0.)+fraction)
	for box in job.coarse: _release_core(job,box)
	super.apply_cut(job)
	var p := job.p
	if village or (not job.deleted and not job.children): return
	if _bond_contacts and p.role<2: _bond_contacts.edit(unit_of[p.cell])
	# The intact diaphragm can still redistribute through its full
	# membrane after a post cut. Switch to the floor-wide graph when
	# a slab or connection has actually lost material.
	if p.role==1 or (material_network and p.role==0): domains.change(p.cell)
	if p.role!=1: return
	var u := unit_of[p.cell]
	if _standing.has(u) and job is Front.Step: _recheck_support = true
	if not _standing.has(u) and u.ids.size()>1 and (u.remnant or job.children or not p.alive or (job is Front.Step and job.stage==3)):
		domains.fracture_jobs[u] = true
	if not p.alive: return
	if p.branch:
		var existing: Suspension = _hanging.get(p)
		if existing:
			existing.arm = p.pos+p.centroid-existing.pin
			existing.inertia = maxf(.02,p.mass*p.fraction*existing.arm.cross(existing.axis).length_squared())
		return
	var fold: LocalFold = _folds.get(p.cell)
	var path: Front.Path = front.paths.get(p)
	# A through crack can reach the next slab without freeing a mesh.
	# An unrelated impact on this panel must not advance the tip again.
	if _edge_front and job is Front.Step and job.stage==3 and path and job.path==path and fold:
		_extend_tip(p,path,fold)
	if not job.children: return
	if not _edge_front and path and fold and path.stage==3: _extend_tip(p,path,fold)
	u.divided = true
	_strained = true
	for child in job.children:
		var b := Part.new()
		b.id = parts.size()
		b.branch = true
		b.cell = p.cell
		b.role = 1
		b.material = p.material
		b.pos = p.pos
		b.size = p.size
		b.bounds = p.bounds
		b.kind = p.kind
		b.code = p.code
		b.code.r = fposmod(p.code.r,4.)
		b.mass = p.mass
		b.value = p.value
		b.fraction = 0.
		b.fitted = true
		b.frame = p.frame
		b.index = -1
		u.leaves.append(b)
		u.parts.append(b)
		u.spall_table.clear()
		parts.append(b)
		child.p = b
		super.apply_cut(child)
		var line := path.to-path.from if path else Vector3.ZERO
		var spin := fold.axis*fold.omega if fold else Vector3.ZERO
		var hanging := Suspension.new(u,p,b,rods,line,spin)
		_hanging[b] = hanging
		plate_splits += 1
		if absf(hanging.axis.x*hanging.axis.z)>.13: oblique_wings += 1
		# Bounds for loose patches track their own transform. Inflating
		# the entire floor by twice the slab diagonal makes every pointer
		# query walk dozens of empty, curved strips.
		_sweep_epoch = -1
		u.envelope = u.envelope.merge(b.frame*b.bounds)
		history.append({"event":"island","cell":p.cell,"fraction":b.fraction,"axis":str(hanging.axis)})
	max_live_wings = maxi(max_live_wings,_hanging.size())

func _extend_tip(p: Part,path: Front.Path,fold: LocalFold) -> void:
	var direction := (path.to-path.from).normalized()
	var tip := path.to+p.pos
	var axis := (path.to/p.size).abs().max_axis_index()
	var side := int(signf(path.to[axis]))
	if not side or axis==1: return
	var id := p.cell+side*(1 if axis==0 else 4)
	if id<0 or id>=floors.size() or (id>>4)!=(p.cell>>4): return
	var next := floors[id]
	if not next or not next.alive or front.paths.has(next) or unit_of[id].retired: return
	var start := tip-next.pos
	var half := next.size*.5
	if (start-start.clamp(-half,half)).length()>.15: return
	var energy := absf(fold.omega)*fold.length+fold.hinge.travel*4.
	if energy<.4: return
	# A weak crack arrests after one branch. A continuation needs a
	# further differential stroke on the neighbouring panel to run on.
	var offset := direction.rotated(Vector3.UP,(fposmod(next.code.g,1.)-.5)*.52)
	var finish := (start+offset*next.size.length()).clamp(-half,half)
	if start.distance_to(finish)<1.: return
	front.request(next,start,finish,1)
	extensions += 1
	var loaded: LocalFold = _folds.get(id)
	if loaded: loaded.strain(fold.angle*fold.length*.32)


# Transfer a connected subset of one or more physical floors without
# removing any materials. The old and new shapes never coexist in Jolt.
func _transfer_state(rows: PackedVector3Array) -> PackedVector3Array:
	if kernel: return kernel.solve(rows)
	var m := 0.
	var pivot := Vector3.ZERO
	var velocity := Vector3.ZERO
	var basis := Basis(rows[1],rows[2],rows[3])
	var inv := basis.transposed()
	for j in range(4,rows.size(),5):
		m += rows[j+4].x
		pivot += rows[j]*rows[j+4].x
		velocity += rows[j+1]*rows[j+4].x
	pivot /= maxf(.01,m)
	velocity /= maxf(.01,m)
	var inertia := Vector3.ZERO
	var angular := Vector3.ZERO
	for j in range(4,rows.size(),5):
		var arm := inv*(rows[j]-pivot)
		var dim := rows[j+3]
		var local := (Vector3.ONE*dim.length_squared()-dim*dim)/12.
		inertia += (local+Vector3.ONE*arm.length_squared()-arm*arm)*rows[j+4].x
		angular += (arm.cross(inv*(rows[j+1]-velocity))+local*(inv*rows[j+2]))*rows[j+4].x
	return PackedVector3Array([Vector3(m,0,0),velocity,pivot,basis*(angular/inertia.max(Vector3.ONE*.001))])

func _separate(cells: PackedInt32Array,whole := false,stage_tiles := false) -> Cluster:
	_cache_valid = false
	if village or _task>=0 or cells.is_empty(): return null
	var before := Time.get_ticks_usec()
	var from := {}
	var sources := {}
	var rows := PackedVector3Array()
	rows.resize(4)
	rows[0] = Vector3(-9,0,0)
	var fixed_changed := false
	var mask := 0
	for id in cells:
		var u := unit_of[id]
		if u.retired or (not floors[id].alive and not columns[id].alive): return null
		from[u] = int(from.get(u,0))+1
		if from[u]>=u.ids.size() and (not whole or _standing.has(u)): return null
		mask |= 1<<(((id>>1)&1)+((id>>2)&2))
		if _standing.has(u):
			sources[u] = fixed
			fixed_changed = true
		elif not sources.has(u):
			for carrier in clusters:
				if carrier!=fixed and u in carrier.units:
					sources[u] = carrier.deck(u)
					break
			if not sources.has(u): return null
		var base: FloorFrame.Support = _standing.get(u)
		var carrier: Cluster = sources[u]
		var body := carrier.body as Body
		var spin: Vector3 = base.spin if base else body.angular_velocity
		var pose := u.motion
		var fold: LocalFold = _folds.get(id)
		for p in u.parts:
			if p.cell!=id or not p.alive: continue
			var weight := p.mass*p.fraction
			var pos := pose*p.deformed_point(p.pos+p.centroid)
			var v := base.speed_at(pos) if base else body.linear_velocity+spin.cross(pos-body.position)
			var w := spin
			if fold and p.role!=0:
				var rate := pose.basis*fold.axis*fold.omega
				v += rate.cross(pos-pose*fold.pin)
				w += rate
			rows.append(pos)
			rows.append(v)
			rows.append(w)
			rows.append(p.size)
			rows.append(Vector3(weight,0,0))
	if rows.size()==4: return null
	var pose := unit_of[cells[0]].motion
	rows[1] = pose.basis.x
	rows[2] = pose.basis.y
	rows[3] = pose.basis.z
	var data := _transfer_state(rows)
	var m := data[0].x
	if m<=.01: return null
	var velocity := data[1]
	var omega := data[3]
	var child := Remnant.transfer(self,cells,pose)
	if not child: return null
	for p in child.parts:
		if _skin_fronts.has(p): _skin_fronts[p].unit = child
	for id in cells:
		if whole and _feet.has(columns[id]):
			var foot: Foot = _feet[columns[id]]
			foot.unit = child
			foot.sole = columns[id].frame*(columns[id].pos-Vector3.UP*.5*columns[id].size.y)
		else:
			_feet.erase(columns[id])
		_folds.erase(id)
		domains.change(id)
		for j in Domains.neighbors(id):
			if j in cells or domains.cut.get(Domains.edge(id,j),1.)<=0.: continue
			domains.sever(id,j)
			var p := floors[id]
			var q := floors[j]
			if not p.alive or not q or not q.alive or unit_of[j].retired: continue
			var local := (p.pos+q.pos)*.5
			var along := (p.pos-q.pos).normalized()
			var tangent := along.cross(Vector3.UP)
			# Retain only steel where the concrete edge has opened.
			var a := p.pos+Web.near(p.spans,local+along*.28-p.pos) if p.spans else local+along*.28
			var b := q.pos+Web.near(q.spans,local-along*.28-q.pos) if q.spans else local-along*.28
			var gap := (pose*p.deformed_point(a)).distance_to(unit_of[j].motion*q.deformed_point(b))
			if gap<2.25:
				rods.attach_bundle(child,unit_of[j],p,q,a,b,tangent,.61+.33*fposmod(p.code.g,1.))
		# Hold the peeling post at the surviving seat until it pulls out.
		if id>=16 and columns[id].alive and floors[id-16].alive and not unit_of[id-16].retired:
			var post := columns[id]
			var bottom := post.pos-Vector3.UP*post.size.y*.5
			rods.attach_bundle(unit_of[id-16],child,floors[id-16],post,
					Vector3(bottom.x,floors[id-16].pos.y,bottom.z),bottom+Vector3.UP*.35,Vector3.RIGHT*.48,.75)
	for i in range(_ties.size()-1,-1,-1):
		var tie := _ties[i]
		if tie.id in cells or tie.across in cells: _ties.remove_at(i)
	for bridge in rods.links:
		bridge.a = unit_of[bridge.left.cell]
		bridge.b = unit_of[bridge.right.cell]
	for foot: Foot in _feet.values():
		if foot.seat_part: foot.support = unit_of[foot.seat_part.cell]
	for queue in [_balls,_strikes,_spalls,_edge_queue]:
		for hit: Strike in queue:
			if hit.part: hit.unit = unit_of[hit.part.cell]
	for u: Unit in sources:
		if u.ids and _drop_fittings(sources[u],u): u.weigh()
		if _bond_contacts: _bond_contacts.edit(u)
		if u.remnant: domains.recut += 1
		if not u.ids:
			# The old compression line now terminates on a newly free
			# floor. Keep its top post attached by steel while opening.
			var deck: Cluster = sources[u]
			var parent: Cluster = _parents.get(deck)
			if u.remnant: domains.live -= 1
			u.retired = true
			u.draw.visible = false
			_ranges.erase(u)
			_proxies.erase(u)
			if parent:
				assert(parent.decks.front()==deck)
				parent.units.erase(u)
				parent.decks.pop_front()
				_pending_seams.erase(parent)
				if parent.decks:
					var ceiling := parent.decks[0].units[0]
					_forget_seam(ceiling)
					for k in ceiling.ids:
						if not columns[k].alive or not (k-16 in cells) or not floors[k-16].alive: continue
						var post := columns[k]
						var seat := floors[k-16]
						var root := post.pos-Vector3.UP*post.size.y*.5
						rods.attach_bundle(child,ceiling,seat,post,Vector3(root.x,seat.pos.y,root.z),root+Vector3.UP*.45,Vector3.RIGHT*.5,.8)
					parent.measure()
					_bind(parent,true)
				else: clusters.erase(parent)
			else:
				clusters.erase(deck)
			_unmount(deck)
		elif sources[u]!=fixed:
			var deck: Cluster = sources[u]
			# A previous cut can leave IDs whose entire contents are gone.
			# Releasing the last live cell must also retire that empty deck.
			# Use the normal cut transaction so both adjacent spans, credits
			# and Jolt shapes change ownership together.
			if u.live==0: _rebuild_moving(_parents.get(deck,deck))
			else: _rebuild(deck)
	if fixed_changed:
		if not stage_tiles: _refresh_tiles(fixed.units)
		_recheck_support = true
	var body := Cluster.new()
	body.units.append(child)
	body.measure()
	clusters.append(body)
	_mount(body,pose,velocity,omega)
	domains.live += 1
	domains.peak_live = maxi(domains.live,domains.peak_live)
	domains.separated += 1
	domains.released_cells += cells.size()
	if mask&(mask-1):
		domains.crossing += 1
		if child.level>=4: domains.upper_cross += 1
	domains.peak_ms = maxf(domains.peak_ms,(Time.get_ticks_usec()-before)*.001)
	history.append({"event":"domain","cells":cells,"mass":m,"spin":str(omega),"mask":mask})
	return body

# Split a second time when a contact has cut the residual web. A body
# with only two remaining wings can lose either one independently.
func _open_strip(tie: Tie) -> bool:
	var a := tie.source
	var b := tie.neighbor
	if tie.strip.broken or a.retired or b.retired or a.ids.size()<2 or b.ids.size()<2: return false
	if unit_of[tie.id]!=a or unit_of[tie.across]!=b: return false
	var fa: LocalFold = _folds.get(tie.id)
	var fb: LocalFold = _folds.get(tie.across)
	if not fa or not fb or not fa.slab.alive or not fb.slab.alive: return false
	var cells := domains.tongue(self,fa)
	if not tie.across in cells: cells = domains.tongue(self,fb)
	if not tie.across in cells or not tie.id in cells: return false
	# Continue the two diagonal fracture fronts on the new carrier.
	_crack_panel(fa,a,3)
	_crack_panel(fb,b,3)
	return _separate(cells)!=null

func _open_web(u: Unit) -> void:
	if u.retired or u.ids.size()<2 or _standing.has(u): return
	for id in u.ids:
		var fold: LocalFold = _folds.get(id)
		if not fold or not fold.slab.alive or fold.crack_step<3: continue
		var tongue := domains.tongue(self,fold)
		if tongue.size()>1 and _separate(tongue):
			domains.free_webs += 1
			return
	var graph := Domains.Graph.solve(u.ids,floors,{}, {},domains.cut)
	if graph.groups.size()<2: return
	var leaf := PackedInt32Array()
	var least := INF
	for region: PackedInt32Array in graph.groups:
		var capacity := 0.
		var live := true
		for id in region:
			if not floors[id].alive and not columns[id].alive: live = false
			capacity += floors[id].fraction+link_area(id)
		if live and capacity<least:
			least = capacity
			leaf = region
	if leaf and _separate(leaf):
		domains.free_webs += 1
		if graph.groups.size()>2: domains.fracture_jobs[u] = true

func _resplit(g: Cluster,at: Vector3,shock: float) -> bool:
	var u := g.units[0]
	if u.ids.size()<2: return false
	var nearest := -1
	var best := INF
	for id in u.ids:
		var p := floors[id]
		if not p.alive: continue
		var d := at.distance_squared_to(g.pose*p.deformed_point(p.pos+p.centroid))
		if d<best:
			nearest = id
			best = d
	if nearest<0: return false
	# Search for the cheapest separating path from the contact to the
	# far side. The impact can tear off several adjoining cells together.
	var seats := {}
	var loads := {}
	var edges := {}
	for id in u.ids:
		var p := floors[id]
		var dist := at.distance_to(g.pose*p.deformed_point(p.pos+p.centroid))
		var strength := p.fraction
		var compression := clampf(1.-dist/(p.size.length()+sqrt(best)),0.,1.)
		loads[id] = compression*shock*.46
		seats[id] = (.23+.52*strength)*(1.-compression)
		for k in Domains.neighbors(id):
			if k>id and k in u.ids:
				var pair := Vector2i(id,k)
				edges[pair] = domains.cut.get(pair,.32)*sqrt(strength*floors[k].fraction)
	var graph := Domains.Graph.solve(u.ids,floors,seats,loads,edges)
	var cells := PackedInt32Array() if contract_front else PackedInt32Array([nearest])
	for region: PackedInt32Array in graph.detach:
		if nearest in region and region.size()<u.ids.size():
			cells = region
			break
	if cells.is_empty():
		# The contact was resolved but did not open a separating crack.
		# Do not fall through to pulverising the entire island.
		g.work = 0.
		g.fatigue = 0.
		return true
	var group := _separate(cells)
	if not group: return false
	var share := group.mass/(group.mass+g.mass)
	group.work = shock*share
	g.work = shock*(1.-share)
	group.shock_point = group.pose.affine_inverse()*at
	g.fatigue = 0.
	_spall(group,at,clampf(shock*.15,.2,1.))
	return true

var _empty_pending := false
var empty_decks := 0

# Folds, failing supports and skin fragments can remove the last material
# during force accumulation. Retire only at the safe boundary, before the
# next broad phase, with no in-flight edits and no outstanding force pairs.
func _flush_empty_decks() -> void:
	if not _empty_pending or _task>=0: return
	_empty_pending = false
	for g: Cluster in clusters.duplicate():
		if g==fixed: continue
		for u in g.units:
			if u.live==0:
				empty_decks += 1
				_rebuild_moving(g)
				break

func _refresh_slab(u: Unit) -> void:
	_cache_valid = false
	u.weigh()
	if _standing.has(u):
		_recheck_support = true
		return
	if not u.live:
		_empty_pending = true
		return
	for group in clusters:
		if group!=fixed and u in group.units:
			_rebuild(group.deck(u))
			break

func _swing(dt: float,active: Dictionary) -> void:
	for wing: Suspension in _hanging.values():
		var p := wing.slab
		var u := unit_of[p.cell]
		if u.retired or not p.alive:
			_hanging.erase(p)
			continue
		var g: Cluster = active.get(u)
		var base: FloorFrame.Support = _standing.get(u)
		if not g and not base: continue
		var pose := u.motion
		var at := pose*wing.anchor.deformed_point(wing.pin)
		var speed := base.speed_at(at) if base else (g.body as Body).linear_velocity+(g.body as Body).angular_velocity.cross(at-g.body.position)
		var fold: LocalFold = _folds.get(p.cell)
		if fold: speed += pose.basis*fold.speed_at(wing.pin)
		var prev := wing.peak
		wing.step(dt,pose,speed,_gravity)
		if wing.broken:
			if _task>=0: continue
			_loosen(g if g else fixed,p,0,.62,at)
			var value := p.value*p.fraction
			recycled += value*.086
			salvage -= value*.914
			hide_part(p)
			_hanging.erase(p)
			u.tile_dirty = true
			_refresh_slab(u)
			loose_wings += 1
			continue
		if prev<.18 and wing.peak>=.18: swinging_wings += 1
		if wing.loaded and prev<.35 and wing.peak>=.35: retained_wings += 1
		max_swing = maxf(max_swing,wing.peak)
		_frame_load(u,g,at,Vector3.ZERO,wing.reaction)
		var reach := p.frame*p.bounds
		if not u.envelope.encloses(reach): u.envelope = u.envelope.merge(reach.grow(.12))
		if absf(wing.angle-p.proxy_angle)>.006:
			p.proxy_angle = wing.angle
			u.flex_revision += 1

var rods: Reinforcement
var front := Front.new()
const LocalFold = preload("res://office/local_fold.gd")
const FloorFrame = preload("res://office/floor_frame.gd")
const StoreyLink = preload("res://office/storey_link.gd")
const MaterialLink = preload("res://office/material_link.gd")
const ContactBody = preload("res://office/contact_body.gd")
const Body = preload("res://office/cluster_body.gd")
const Protection = preload("res://village/impact.gd")
var neighbors: Protection
signal impact(at: Vector3,normal: Vector3,energy: float)
signal completed
var worst := -1
var reserve := 1.
var intact_reserve := 1.
var rebound_shots := {}
var supports := 0.
var lost_support := 0.
var splits := 0
var crushes := 0
var _folds := {}
var _peeling: Array[LocalFold] = []
var refined := 0
var opened_cells := 0
var hinge_peak := 0.
var mid_layers := 0
var mid_frame := -1
var mid_count := 0
var mid_height := 0.
var mid_mask := 0
var peeled_mid := 0
var broken_fins := 0
var releases := 0
var peak_bodies := 0
var max_tilt := 0.
var max_fold := 0.
var critical_level := -1
var critical_margin := 0.
var last_direction := Vector3.ZERO
var _full_mass := 1.
var _drag_dust := 0.
var last_work_ms := 0.
var max_apply_ms := 0.
var max_request_ms := 0.
var max_split_ms := 0.
var history: Array = []
var materials := PhysicsMaterial.new()
var _box_cache := {}
var debris = preload("res://office/rubble.gd").new()
const PileStore = preload("res://office/pile.gd")
var pile = PileStore.new()
var bearing_steps: int = 0
var bearing_impulse: float = 0.
var bearing_wakes: int = 0
var bearing_splits: int = 0
var _deck_seats: Dictionary = {}
var _bed_kernel: Object
var _bed_request := PackedVector3Array([Vector3(-64,0,0)])
var _bed_rows := PackedVector3Array()
var _bed_offsets: Dictionary = {}
var bed_samples: int = 0

func _register_bed_piece(piece: PileStore.Piece) -> void:
	if not recover_bays or not peers.is_empty() or neighbors or _bed_kernel!=kernel: return
	_bed_kernel.solve(PackedVector3Array([Vector3(-63,1,int(piece.grid!=null)),
			_id_parts(piece.get_instance_id()),_id_parts(piece.spawn_order)]))

static func _bed_id(v: Vector3) -> int:
	return int(v.x)|(int(v.y)<<22)|(int(v.z)<<44)

func _publish_bed() -> void:
	_bed_offsets.clear()
	_bed_rows = _bed_kernel.solve(_bed_request)
	var i: int = 0
	while i+1<_bed_rows.size():
		var id: int = _bed_id(_bed_rows[i])
		var count: int = int(_bed_rows[i+1].x)
		if count<=0 or i+2+count*4>_bed_rows.size():
			push_error("Invalid rubble seat stream")
			_bed_offsets.clear()
			_bed_kernel = null
			return
		_bed_offsets[id] = i+1
		i += 2+count*4

# Jolt owns the contact. Keep its actual supporting fragments for sleep
# invalidation. An object reused by the pool is not the same material.
func _unseat_deck(piece: PileStore.Piece) -> void:
	if _bed_kernel:
		_bed_kernel.solve(PackedVector3Array([Vector3(-63,-1,0),
				_id_parts(piece.get_instance_id()),_id_parts(piece.spawn_order)]))
	for id: int in _deck_seats.keys():
		var deck: Body = instance_from_id(id) as Body
		if not deck or not deck.is_inside_tree():
			_deck_seats.erase(id)
			continue
		var seats: Dictionary = _deck_seats[id]
		if not seats.erase(piece.spawn_order): continue
		deck.sleeping = false
		bearing_wakes += 1
		if seats.is_empty(): _deck_seats.erase(id)

func _sample_rubble_seat(deck: Body) -> void:
	if deck.sleeping or deck.custom_integrator: return
	var id: int = deck.get_instance_id()
	_deck_seats.erase(id)
	if _bed_kernel and _bed_kernel==kernel and peers.is_empty() and not neighbors and deck.streamed and deck.listening and deck.armed and deck.wall_ids.is_empty():
		var cursor: int = _bed_offsets.get(id,-1)
		if cursor<0: return
		_bed_offsets.erase(id)
		var seats: Dictionary = {}
		for i: int in range(cursor+1,cursor+1+4*int(_bed_rows[cursor].x),4):
			var p: PileStore.Piece = instance_from_id(_bed_id(_bed_rows[i])) as PileStore.Piece
			# A preceding deck may already have crushed or woken this
			# piece. Its pooled object may even represent a different rock.
			if not p or not p.settled or p.spawn_order!=_bed_id(_bed_rows[i+1]): continue
			var amount: Vector3 = _bed_rows[i+2]
			_load_bed_piece(deck,p,amount.x+amount.y,_bed_rows[i+3],seats)
			bed_samples += 1
		if not seats.is_empty():
			_deck_seats[id] = seats
			bearing_steps += 1
		return
	# The script listener, older extensions and adjacent sites can see
	# foreign piles. Keep their original direct-state source of truth.
	var state: PhysicsDirectBodyState3D = PhysicsServer3D.body_get_direct_state(deck.get_rid())
	if not state: return
	var loads: Dictionary = {}
	var pressure := {}
	for i: int in state.get_contact_count():
		var piece: PileStore.Piece = state.get_contact_collider_object(i) as PileStore.Piece
		if not piece or not piece.settled: continue
		var normal: Vector3 = state.get_contact_local_normal(i)
		if normal.y<.55: continue
		var impulse: float = state.get_contact_impulse(i).dot(normal)
		if impulse<=0.: continue
		loads[piece] = loads.get(piece,0.)+impulse
		if piece.grid:
			pressure[piece] = pressure.get(piece,Vector3.ZERO)+state.get_contact_collider_position(i)*impulse
	if loads.is_empty(): return
	var seats: Dictionary = {}
	for p: PileStore.Piece in loads:
		_load_bed_piece(deck,p,loads[p],pressure.get(p,Vector3.ZERO),seats)
	if not seats.is_empty():
		_deck_seats[id] = seats
		bearing_steps += 1

func _load_bed_piece(deck: Body,p: PileStore.Piece,load_impulse: float,pressure: Vector3,seats: Dictionary) -> void:
	bearing_impulse += load_impulse
	# An impact can split the lower slab as well. Resting gravity
	# reactions cannot accumulate towards fracture. Never reapply Jolt's impulse.
	var approach: float = load_impulse/deck.mass
	var room: bool = pile.active_count()<pile.MAX_ACTIVE-2 or (pile.prioritize_slabs and pile._direct_bed and p.grid!=null)
	if approach>p.split_speed and deck.crush_speed>p.split_speed and room:
		if p.grid:
			p.split_contact = p.to_local(pressure/load_impulse)
			p.division = pile._cut_ratio(p,p.split_contact)
		pile._crush(p,Vector3.ZERO,minf(approach,deck.crush_speed))
		bearing_splits += 1
	else:
		seats[p.spawn_order] = true

var crushed_units := 0
var pile_hits := 0
var concrete_members := 0
var bent_steel := 0
var recycled := 0.
var pile_mass := 0.
var pile_moment := Vector3.ZERO
var _dust_delay := 0.
var _ground_delay := 0.
var secondary_cuts := 0
var broken_panels := 0
var _grit := 0.
var _recover := 0.0
var _hit_source := Vector3.ZERO
var _hit_n := Vector3.UP
var _joints: Array = []

# A hit follows the struck member through splits and rebuilds, even if
# another worker owns the current cut. Do not enqueue a stale world point.
class Strike:
	var kind: String
	var unit: Unit
	var point: Vector3
	var part: Part
	var rest: Vector3
	var normal: Vector3
	var radius: float
	var core_scale := 1.
	var lip: Unit
	var lip_axis := Vector3.ZERO
	var lip_cell := -1
	var opposite_cell := -1
	var tear_grain := -1.
	var tear_work := 0.
	var speed: float
	var moving: bool
	var external := false
	var bounce := 0
	var shot := 0

var peers: Array[Node] = []
var _targets_by_id := {}
var _tile_ids: Array[int] = []
var manifold_count := 0
var _seat_reactions := "--legacy-seats" not in OS.get_cmdline_user_args()
var _seat_motion := {}
var _motion_step := -1
var _legacy_impact := "--legacy-impact" in OS.get_cmdline_user_args()
var _reported_work := 0.
var _contact_packet := PackedVector3Array()
var _contact_seats: Array[FloorFrame.Support] = []
var _contact_sites: Array[Node] = []
var _contact_indices := PackedInt32Array()
var local_reactions := 0
var local_impulse := 0.
var _curtain_contact := "--curtain-contact" in OS.get_cmdline_user_args()
var _curtain_members := {}
var _curtain_units := {}
var _curtain_previous := {}
var _curtain_boxes := {}
var _pane_bounds := {}
var _filter_panes := "--unfiltered-windows" not in OS.get_cmdline_user_args()
var _audit_panes := "--check-windows" in OS.get_cmdline_user_args()
var _pane_rejected := 0
var _sender_us := 0
var _receiver_us := 0
var _prepare_us := 0
var _curtain_count := -1
var _curtain_bounds := AABB()
var _curtain_step := -1
var _observe_glazing := "--contact-cost" in OS.get_cmdline_user_args()
var _observe_edges := "--seam-trace" in OS.get_cmdline_user_args()
var _window_pairs := 0
var _window_rays := 0
var curtain_hits := 0
var curtain_work := 0.
var curtain_impulse := 0.

# Classify exterior strips from the actual free edges of each slab,
# including setbacks. The broad phase never constitutes a hit.
func _index_curtains() -> void:
	for u in units:
		for id in u.ids:
			var slab := floors[id]
			for side: Vector3 in [Vector3.RIGHT,Vector3.LEFT,Vector3.BACK,Vector3.FORWARD]:
				var free := true
				for other in Domains.neighbors(id):
					if floors[other] and side.dot(floors[other].pos-slab.pos)>0.:
						free = false
						break
				if not free: continue
				var limit := .5*side.abs().dot(slab.size-columns[id].size)
				for p in u.strips[id].parts:
					if p.role!=2 or side.dot(p.pos-slab.pos)<limit: continue
					_curtain_members[p] = true
					_curtain_units[u] = true

# Sample the actual rigid sweep between already integrated poses. Filter
# by both the old and new material frames before querying any window.
func _curtain_broadphase() -> void:
	# A pristine neighbour has never moved. As soon as loading begins,
	# use the previous/current pair for this physics tick only.
	var step := Engine.get_physics_frames() if _strained or not _filter_panes else -2
	var count := fixed.units.size() if fixed else 0
	if step==_curtain_step and _curtain_count==count: return
	_curtain_step = step
	_curtain_count = count
	_curtain_boxes.clear()
	_pane_bounds.clear()
	if not fixed: return
	for u: Unit in fixed.units:
		if not _curtain_units.has(u): continue
		var seat: FloorFrame.Support = _standing[u]
		var prior: Transform3D = _curtain_previous.get(u,seat.pose)
		var box := (seat.pose*u.envelope).merge(prior*u.envelope)
		_curtain_bounds = box if not _curtain_boxes else _curtain_bounds.merge(box)
		_curtain_boxes[u] = box

func _sweep_curtains(deck: Cluster,b: Body) -> void:
	if b.sleeping: return
	var now := b.transform.translated_local(-deck.center)
	if now==deck.pose: return
	var origin := global_position
	var bounds := deck.units[0].envelope
	var swept := (deck.pose*bounds).merge(now*bounds)
	var corners := PackedVector3Array()
	for peer in peers:
		if not peer.fixed or not peer._curtain_members: continue
		var stamp := Time.get_ticks_usec() if _observe_glazing else 0
		peer._curtain_broadphase()
		if _observe_glazing: _prepare_us += Time.get_ticks_usec()-stamp
		var offset: Vector3 = origin-peer.global_position
		var broad := AABB(swept.position+offset,swept.size)
		if not peer._curtain_bounds.intersects(broad): continue
		for u: Unit in peer._curtain_boxes:
			if not broad.intersects(peer._curtain_boxes[u]): continue
			if _observe_glazing: stamp = Time.get_ticks_usec()
			if corners.is_empty():
				corners = _curtain_corners(deck)
				if _observe_glazing:
					_sender_us += Time.get_ticks_usec()-stamp
					stamp = Time.get_ticks_usec()
			var hit: bool = peer._curtain_pair(deck,b,now,offset,u,corners)
			if _observe_glazing: _receiver_us += Time.get_ticks_usec()-stamp
			if hit: return

func _curtain_corners(deck: Cluster) -> PackedVector3Array:
	# Build once for the sender. Consecutive boxes can share a member.
	var points := PackedVector3Array()
	var previous: Part
	for slab in deck.shape_parts:
		if slab==previous or slab.role!=1 or not slab.alive: continue
		previous = slab
		# Probe only occupied lips. A cut-out does not regain the
		# original slab's corners or the area of a bounding box.
		for i in (slab.mounted_boxes.size() if slab.vox else 1):
			var box := slab.mounted_boxes[i] if slab.vox else AABB(-.5*slab.size,slab.size)
			var local := box.get_center()
			var center := slab.pos+local
			var basis: Basis
			var base: Vector3
			if _filter_panes and slab.plate and slab.plate.active and slab.plate.grid and (slab.fitted or slab.frame==Transform3D.IDENTITY):
				var frame := slab.frame
				var sample := slab.plate._grid_sample(frame*center)
				basis = sample.basis.orthonormalized()*frame.basis
				base = sample.origin
			else:
				basis = slab.surface_basis(center)
				base = slab.deformed_point(center)
			for j in 8:
				points.append(base+basis*(box.get_endpoint(j)-local))
	return points

func _pane_candidates(u: Unit,from: Transform3D,to: Transform3D,points: PackedVector3Array) -> PackedVector3Array:
	if not _filter_panes or not surface_kernel: return PackedVector3Array()
	var flex := u.plate!=null and u.plate.active
	if flex and (not material_network or u.plate.grid.size()!=25): return PackedVector3Array()
	if not _pane_bounds.has(u):
		var panes := PackedVector3Array()
		for strip: Strip in u.strips.values():
			var base := strip.parts[0]
			var wall := base.frame if base.fitted else Transform3D.IDENTITY
			if strip.wall.held: wall = strip.wall.mount(base.frame)
			for p in strip.parts:
				if not p.alive or not _curtain_members.has(p): continue
				var box := p.frame*p.bounds if p.fitted else p.bounds
				if flex and p.plate: box = wall*p.bounds
				panes.append(box.position)
				panes.append(box.end)
		_pane_bounds[u] = panes
	var rows := PackedVector3Array([Vector3(-57,points.size(),25 if flex else 0),
		from.basis.x,from.basis.y,from.basis.z,from.origin,to.basis.x,to.basis.y,to.basis.z,to.origin])
	rows.append_array(points)
	if flex: rows.append_array(u.plate.grid)
	rows.append_array(_pane_bounds[u])
	var result: PackedVector3Array = surface_kernel.solve(rows)
	if not result or result[0].z!=57.: return PackedVector3Array()
	if _observe_glazing: _pane_rejected += points.size()-int(result[0].x)
	return result

func _curtain_pair(deck: Cluster,b: Body,now: Transform3D,offset: Vector3,u: Unit,
		corners:=PackedVector3Array()) -> bool:
	if _observe_glazing: _window_pairs += 1
	var seat: FloorFrame.Support = _standing[u]
	var prior: Transform3D = _curtain_previous.get(u,seat.pose)
	var from := prior.affine_inverse()*deck.pose.translated(offset)
	var to := seat.pose.affine_inverse()*now.translated(offset)
	var hit := {}
	var earliest := 1.
	if not corners:
		_pane_bounds.erase(u)
		corners = _curtain_corners(deck)
	var kept := _pane_candidates(u,from,to,corners)
	var fast := not kept.is_empty() and not _audit_panes
	var next := 1
	for i in (int(kept[0].x) if fast else corners.size()):
		var rejected := false
		if _audit_panes and kept:
			rejected = next>int(kept[0].x) or int(kept[next].x)!=i
			if not rejected: next += 1
		var p := corners[int(kept[i+1].x) if fast else i]
		var start := from*p
		var move := to*p-start
		if move.is_zero_approx() or u.envelope.intersects_segment(start,start+move*earliest)==null: continue
		var length := move.length()
		if _observe_glazing: _window_rays += 1
		var sample := _ray_unit(u,seat.pose,start,move/length,length*earliest)
		if not sample or not _curtain_members.has(sample.part): continue
		if sample.depth<=.00001 or sample.depth>=length*earliest: continue
		if rejected: push_error("Pane filter missed occupied material at ",sample.at)
		earliest = sample.depth/length
		hit = sample
	if not hit: return false
	return _curtain_response(b,seat,hit,offset)

func _curtain_response(b: Body,seat: FloorFrame.Support,hit: Dictionary,offset: Vector3) -> bool:
	var p: Part = hit.part
	if not p.alive or not _curtain_members.has(p): return false
	var front_state: SkinDamage = _skin_fronts.get(p)
	if front_state and front_state.target>=1.: return false
	var at: Vector3 = hit.at
	var normal: Vector3 = hit.normal.normalized()
	var arm := at-offset-b.position
	var relative := b.linear_velocity+b.angular_velocity.cross(arm)-seat.speed_at(at)
	var speed := -relative.dot(normal)
	if speed<=0.: return false
	# Cap the impulse at both the closing momentum and the remaining
	# fracture energy. A thin pane cannot behave like a bearing wall.
	var lever := arm.cross(normal)
	var inv := 1./b.mass+lever.dot(b.get_inverse_inertia_tensor()*lever)
	var anchor := (at-seat.pivot-seat.offset).cross(normal)
	inv += (1.+anchor.length_squared()/18.)/maxf(1.,seat.unit.mass)
	var thickness := minf(p.size.x,p.size.z)
	var toughness := .5 if p.material==Surface.GLASS else (4. if p.material==Surface.STEEL else 2.)
	var capacity := p.mass*p.fraction*_gravity*thickness*toughness
	var left := capacity*(1.-front_state.target if front_state else 1.)
	if left<=0.: return false
	var work := minf(.5*speed*speed/inv,left)
	var pulse := 2.*work/(speed+sqrt(maxf(0.,speed*speed-2.*work*inv)))
	var impulse := normal*pulse
	b.apply_impulse(impulse,arm)
	_sweep_epoch = -1
	seat.impulse_at(at,-impulse)
	_strained = true
	_stress_skin(p,seat.unit,hit.rest_local,1.-(left-work)/capacity,work>=left)
	curtain_hits += 1
	curtain_work += work
	curtain_impulse += pulse
	return true

# The reported Jolt impulse is estimated separately for each manifold,
# against a kinematic target of infinite inertia. Account for the actual
# compliance of the receiving Support, including its eccentric load arm.
# Multiple manifold points cannot each spend the full closing speed.
static func _seat_impulse(speed: float,estimate: float,sender_inv: float,receiver_inv: float) -> float:
	if speed<=0. or estimate<=0.: return 0.
	return minf(estimate,speed/maxf(.000001,sender_inv+receiver_inv))

# The map belongs to this site's kernel. Slots are append-only and
# never reassigned; _drain_pressure still verifies live ownership. A
# release can therefore retire 80 seats without editing peers' kernels
# in the middle of their solve. Refresh once at the next local barrier.
var _deck_stream := false
var _released_sample := Callable()
var _check_decks := false
var _checked_decks := PackedVector3Array()
var _deck_callbacks := 0
var _deck_begins := 0
var _deck_ends := 0
var _deck_points := 0
var _deck_mismatches := 0
var _deck_routes_dirty := false
var _deck_retired := PackedVector3Array([Vector3(-49,-1,0)])
var _deck_request := PackedVector3Array([Vector3(-50,0,0)])

static func _id_parts(key: int) -> Vector3:
	return Vector3(key&4194303,(key>>22)&4194303,key>>44)

func _register_targets() -> void:
	if not _deck_stream: return
	var rows := PackedVector3Array([Vector3(-49,0,0)])
	# Preserve slot numbers but never register a retired key again.
	for key in _tile_ids:
		rows.append(_id_parts(key) if _targets_by_id.has(key) else Vector3.ZERO)
	kernel.solve(rows)
	_deck_routes_dirty = false

func _forget_target(key: int) -> void:
	if _targets_by_id.erase(key) and _deck_stream: _deck_retired.append(_id_parts(key))

func _listen_released(body: Body) -> void:
	if body.armed and not neighbors and body.wall_ids.is_empty():
		pile.tag_deck(body.get_rid(),true)
	# Only a released structural carrier is always armed. A driven seat
	# must leave the impulse to its striker. Protected walls still need
	# read_manifold's per-wall collection. Keep Node state sync installed.
	if _released_sample.is_valid() and body.armed and not neighbors and body.wall_ids.is_empty():
		PhysicsServer3D.body_set_force_integration_callback(body.get_rid(),_released_sample,body.get_instance_id())
		body.listening = true
		body.listener_pending = false
	elif not body.listening:
		body.listen()

func _check_released(state: PhysicsDirectBodyState3D,id: int) -> void:
	# Diagnostic only. Read the very same manifold twice, then queue one
	# copy for the ordinary collection barrier. No impulses are applied here.
	var carrier: Cluster = _owners.get(id)
	var body := carrier.body as Body if carrier and carrier!=fixed else null
	if not body: return
	kernel.sample_deck(state,-id if body.contact else id)
	var expected: PackedVector3Array = kernel.solve(_deck_request)
	kernel.sample_released(state,id)
	var actual: PackedVector3Array = kernel.solve(_deck_request)
	_deck_callbacks += 1
	if expected.to_byte_array()!=actual.to_byte_array():
		if not _deck_mismatches:
			push_error("Released contact stream mismatch at tick %d, body %d, rows %d/%d" % [Engine.get_physics_frames(),id,expected.size(),actual.size()])
		_deck_mismatches += 1
	if actual.size()>=2:
		var count := int(actual[1].x)
		if count<0: _deck_ends += 1
		else:
			if not body.contact: _deck_begins += 1
			_deck_points += count
		_checked_decks.append_array(actual)

# Publish every site's Jolt manifold before the first directed strike.
# A hit on another moving deck reads that deck's approach velocity to
# resolve the pair once. Draining one tower at a time exposes stale hits.
func _publish_decks() -> void:
	var timer := Time.get_ticks_usec() if _detail_trace else 0
	if _bed_kernel: _publish_bed()
	var r: PackedVector3Array = kernel.solve(_deck_request)
	if _checked_decks:
		r.append_array(_checked_decks)
		_checked_decks.clear()
	var i := 0
	while i+1<r.size():
		var key := r[i]
		var count := int(r[i+1].x)
		i += 2
		var id := int(key.x)|(int(key.y)<<22)|(int(key.z)<<44)
		var carrier: Cluster = _owners.get(id)
		if carrier and carrier!=fixed:
			var b := carrier.body as Body
			if b: b.accept_stream(r,i,count)
		if count>=0: i += 11+3*count
	if _detail_trace: tick_cost[16] += Time.get_ticks_usec()-timer

func connect_tiles() -> void:
	for peer in peers:
		for key: int in peer._tile_start:
			_targets_by_id[key] = _tile_ids.size()
			_tile_ids.append(key)
	_register_targets()
	for d: Cluster in _prepared.values():
		d.body.foreign_tiles = _targets_by_id
		if not d.body.freeze and not d.body.custom_integrator: d.body.max_contacts_reported = report_capacity

func _begin_contacts() -> void:
	var tick := Engine.get_physics_frames()
	if tick!=_motion_step:
		_motion_step = tick
		_seat_motion.clear()

func _drain_pressure(b: Body) -> void:
	if _legacy_impact or not kernel or not _native_manifold:
		_legacy_pressure(b)
		return
	if not b.pressure: return
	var rows := b.pressure
	var tensor := b.get_inverse_inertia_tensor()
	_contact_packet.resize(4)
	_contact_packet[0] = Vector3(-36,1./b.mass,0.)
	_contact_packet[1] = tensor.x
	_contact_packet[2] = tensor.y
	_contact_packet[3] = tensor.z
	_contact_seats.clear()
	_contact_sites.clear()
	_contact_indices.clear()
	var center := global_position+b.position
	for j in range(0,rows.size(),3):
		var id := _tile_ids[int(rows[j].x)]
		var site = self if _tile_start.has(id) else _recipient(id)
		if not site: continue
		var seat: FloorFrame.Support = site._tile_support(id,int(rows[j].y))
		if not seat: continue
		# Keep one reference state per receiver and per tick, including
		# impulses delivered by plots visited before the receiving plot.
		site._begin_contacts()
		if not site._seat_motion.has(seat):
			site._seat_motion[seat] = [seat.velocity,seat.spin]
		var before: Array = site._seat_motion[seat]
		var offset: Vector3 = rows[j+1]-site.global_position-seat.pivot-seat.offset
		var gain: Vector3 = seat.velocity-before[0]+(seat.spin-before[1]).cross(offset)
		var closing := rows[j].z-rows[j+2].normalized().dot(gain)
		if site!=self: site._reported_work += .5*rows[j+2].length()*maxf(0.,rows[j].z-1.2)
		if closing<=0.: continue
		_contact_packet.append(Vector3(rows[j].x,1./maxf(1.,seat.unit.mass),closing))
		_contact_packet.append(rows[j+1]-center)
		_contact_packet.append(offset)
		_contact_packet.append(rows[j+2])
		_contact_seats.append(seat)
		_contact_sites.append(site)
		_contact_indices.append(j)
	if _contact_seats:
		var result: PackedVector3Array = kernel.solve(_contact_packet)
		if result.size()!=_contact_packet.size() or result[0].z!=36.:
			push_error("Incompatible OfficeKernel contact packet. Rebuild native/build.ps1")
			_native_manifold = false
			_legacy_pressure(b)
			return
		for i in _contact_seats.size():
			var pulse := result[4+i*4].x
			if pulse<=0.: continue
			var j := _contact_indices[i]
			var site = _contact_sites[i]
			var seat := _contact_seats[i]
			var point: Vector3 = rows[j+1]-site.global_position
			var axis := rows[j+2].normalized()
			seat.impulse_at(point,axis*pulse)
			site._sweep_epoch = -1
			site._strained = true
			if site==self:
				local_reactions += 1
				local_impulse += pulse
			else:
				site.manifold_count += 1
				var inv := seat.pose.affine_inverse()
				site._impact_socket(seat.unit,inv*point,inv.basis*axis,pulse,result[4+i*4].y)
	b.pressure.clear()

func _legacy_pressure(b: Body) -> void:
	var rows := b.pressure
	var lost_v := Vector3.ZERO
	var lost_w := Vector3.ZERO
	var inv_mass := 0.
	var inv_tensor: Basis
	for j in range(0,rows.size(),3):
		var id := _tile_ids[int(rows[j].x)]
		if _seat_reactions and _tile_start.has(id):
			var seat := _tile_support(id,int(rows[j].y))
			if not seat: continue
			var point := rows[j+1]-global_position
			if not _seat_motion.has(seat):
				_seat_motion[seat] = [seat.velocity,seat.spin]
			var before: Array = _seat_motion[seat]
			var arm := point-b.position
			var offset := point-seat.pivot-seat.offset
			var axis := rows[j+2].normalized()
			var gain: Vector3 = seat.velocity-before[0]+(seat.spin-before[1]).cross(offset)
			var closing := rows[j].z-axis.dot(lost_v+lost_w.cross(arm)+gain)
			if closing<=0.: continue
			if inv_mass==0.:
				inv_mass = 1./b.mass
				inv_tensor = b.get_inverse_inertia_tensor()
			var moment := arm.cross(axis)
			var spin := inv_tensor*moment
			var sender := inv_mass+moment.dot(spin)
			# Support.impulse_at uses I = 18 M about the bay pivot.
			var receiver := (1.+offset.cross(axis).length_squared()/18.)/maxf(1.,seat.unit.mass)
			var pulse := _seat_impulse(closing,rows[j+2].length(),sender,receiver)
			if pulse<=0.: continue
			# The dynamic deck already took the Jolt reaction. These two
			# deltas are bookkeeping only, never applied to it again.
			lost_v += axis*(pulse*inv_mass)
			lost_w += spin*pulse
			_sweep_epoch = -1
			seat.impulse_at(point,axis*pulse)
			local_reactions += 1
			local_impulse += pulse
			_strained = true
			continue
		var other := _recipient(id)
		if other: other._receive_pressure(id,int(rows[j].y),rows[j+1],rows[j+2],rows[j].z)
	b.pressure.clear()

func _tile_support(tile: int,shape: int) -> FloorFrame.Support:
	if not fixed or shape<0 or not _tile_start.has(tile): return null
	var i: int = _tile_start[tile]+shape
	if i>=fixed.shape_parts.size(): return null
	var unit := unit_of[fixed.shape_parts[i].cell]
	var seat: FloorFrame.Support = _standing.get(unit)
	return seat if seat and seat.tile and seat.tile.get_instance_id()==tile else null

func _receive_pressure(tile: int,shape: int,point: Vector3,impulse: Vector3,speed: float) -> void:
	var seat := _tile_support(tile,shape)
	if not seat: return
	manifold_count += 1
	var local := point-global_position
	var inv := seat.pose.affine_inverse()
	_sweep_epoch = -1
	seat.impulse_at(local,impulse)
	_impact_socket(seat.unit,inv*local,inv.basis*impulse.normalized(),impulse.length(),speed)
	_strained = true

var incoming_hits := 0
var incoming_rubble := 0
var incoming_impulse := 0.
var storey_work := 0.
var punch_work := 0.
var incident_work := 0.
var _brittle_contact := "--brittle-contact" in OS.get_cmdline_user_args()
# Permanent shear cracking at the column/slab connection is independent
# of the amount of visible cover removed by the voxel cut.
var _socket_loss := PackedFloat32Array()
var _bearing_use := PackedFloat32Array()

func _impact_socket(unit: Unit,local: Vector3,normal: Vector3,impulse: float,speed: float) -> void:
	if not material_network or speed<=0. or impulse<=0.: return
	# Resolve normal work into diaphragm shear and slab punching. Keep
	# upward impacts local to the underside. Only a closing hit can load
	# an intact column line below. The two modes share a single budget.
	# Only work in excess of the reversible contact range can
	# damage a socket. Keep the full impulse for elastic vibration.
	const FREE_SPEED := 3.25
	var incident := .5*impulse*maxf(0.,speed-FREE_SPEED*FREE_SPEED/speed)
	if _legacy_impact or _brittle_contact: incident = .5*impulse*maxf(0.,speed-1.2)
	if incident<=0.: return
	var through := clampf(-normal.y,0.,1.)
	var down := incident*through*through
	incident_work += incident
	if not _legacy_impact:
		_patch_load(unit,local,incident,down)
		return
	if down>0.:
		var before := storey_work
		_transmit_punch(unit,local,down)
		punch_work += storey_work-before
	_damage_ring(unit,local,incident-down)

# Distribute work through the loaded slab footprint only. The material
# network redistributes gravity after a section yields. Unspent fracture
# work at a crushed joint is not another hit on a fresh ring of columns.
func _patch_load(unit: Unit,at: Vector3,incident: float,down: float) -> void:
	if not _socket_loss: _socket_loss.resize(columns.size())
	var closest := -1
	var distance := INF
	for i in unit.ids:
		if not columns[i]: continue
		var d := (columns[i].pos-at).slide(Vector3.UP).length_squared()
		if d<distance:
			distance = d
			closest = i
	if closest<0: return
	var ids := PackedInt32Array([closest])
	var normalized := 0.
	var weights := PackedFloat32Array()
	for step: int in [-4,-1,1,4]:
		var j := closest+step
		if j>>4!=closest>>4 or (absi(step)==1 and j>>2!=closest>>2): continue
		if not floors[j] or not floors[j].alive or not _standing.has(unit_of[j]): continue
		if not floors[closest].alive or domains.cut.get(Vector2i(mini(j,closest),maxi(j,closest)),.29)<=0.: continue
		ids.append(j)
	for id in ids:
		var dx := (columns[id].pos-at).abs()
		var size := floors[id].size
		# Linear shape functions. Project exterior skin contacts onto
		# the nearest bay so eave strikes still have a physical receiver.
		var weight := maxf(0.,1.-dx.x/size.x)*maxf(0.,1.-dx.z/size.z)
		weights.append(weight)
		normalized += weight
	if normalized==0.:
		weights[0] = 1.
		normalized = 1.
	for k in ids.size():
		var i := ids[k]
		if weights[k]<=0. or not columns[i].alive: continue
		var part := weights[k]/normalized
		var work := incident*part
		# Only compressive load crosses a bearing. Use its section
		# before the hit. A severed column cannot transmit another hit.
		var transfer := 0.
		if down>0. and i>=16 and floors[i-16].alive and _standing.has(unit_of[i-16]):
			transfer = .5*minf(1.,link_area(i))*down*part
		var spent := _load_joint(i,work-transfer)
		punch_work += spent*(down*part-transfer)/maxf(.0001,work-transfer)
		if transfer>0.: punch_work += _load_joint(i-16,transfer)

func _load_joint(id: int,work: float) -> float:
	if work<=0. or not columns[id].alive or _socket_loss[id]>=1.: return 0.
	var owner := unit_of[id]
	var ratio := _bearing_use[owner.level*strands+owner.quadrant]
	var capacity := maxf(1.,owner.mass/owner.ids.size())*_gravity*.135*sqrt(maxf(.01,1.-ratio*ratio))
	var old := _socket_loss[id]
	var spent := minf((1.-old)*capacity,work)
	_socket_loss[id] = minf(1.,old+spent/capacity)
	storey_work += spent
	_recheck_support = true
	domains.change(id)
	return spent

func _transmit_punch(unit: Unit,at: Vector3,work: float) -> void:
	var path := unit
	while path and work>.001:
		# Read the path before damage. A later hit cannot transmit
		# through a gap opened by this one.
		var next: Unit
		var area := 0.
		if path.level>0:
			for i in path.ids:
				var lower := unit_of[i-16]
				if not _standing.has(lower) or not floors[i-16].alive: continue
				var support := link_area(i)
				if support>0.:
					area += support
					next = lower
		var share := minf(.5,area/maxi(1,path.ids.size())*.5)
		var before := storey_work
		_damage_ring(path,at,work*(1.-share))
		work = (work-(storey_work-before))*.87
		path = next

func _damage_ring(unit: Unit,local: Vector3,work: float) -> void:
	if work<=.001: return
	if not _socket_loss: _socket_loss.resize(columns.size())
	# Flow the residual impulse through the local diaphragm. A saturated
	# socket may pass work through an uncut web, never across a void.
	var frontier := PackedInt32Array(unit.ids)
	var seen := 0
	for id in frontier: seen |= 1<<(id&15)
	for ring in 7:
		if work<.001 or not frontier: break
		var next := PackedInt32Array()
		var total := 0.
		var weights := PackedFloat32Array()
		for id in frontier:
			var post := columns[id]
			var offset := (post.pos-local).slide(Vector3.UP)
			var w := post.section/(1.+offset.length_squared()/18.) if post.alive and _socket_loss[id]<1. else 0.
			weights.append(w)
			total += w
			if not floors[id].alive: continue
			for step in [-4,-1,1,4]:
				var j: int = id+step
				if j>>4!=id>>4 or (absi(step)==1 and j>>2!=id>>2) or seen&(1<<(j&15)): continue
				if not _standing.has(unit_of[j]) or not floors[j].alive: continue
				if domains.cut.get(Vector2i(mini(id,j),maxi(id,j)),.29)<=0.: continue
				seen |= 1<<(j&15)
				next.append(j)
		var residual := work
		if total>0.:
			for lane in frontier.size():
				var id := frontier[lane]
				var owner := unit_of[id]
				# Axial load and transverse yielding share the concrete.
				# Evaluate the interaction against the last equilibrated
				# section, never against the partly updated manifold.
				var ratio := _bearing_use[owner.level*strands+owner.quadrant]
				var capacity := maxf(1.,owner.mass/owner.ids.size())*_gravity*.135*sqrt(maxf(.01,1.-ratio*ratio))
				var old := _socket_loss[id]
				var spent := minf((1.-old)*capacity,work*weights[lane]/total)
				if spent<=0.: continue
				_socket_loss[id] = minf(1.,old+spent/capacity)
				storey_work += spent
				residual -= spent
				_recheck_support = true
				domains.change(id)
		work = residual*.87
		frontier = next

var incoming_removed := 0
var _owners := {}

func _recipient(id: int) -> Node:
	for peer in peers:
		if peer._owners.has(id): return peer
	return null

var _tile_start := {}
# The static body is only a batched collision proxy. Supported office
# floors carry independent incremental states, including angular velocity.
var _standing := {}
var _ranges := {}
var _proxies := {}
var _strained := false
var _frame_was_active := false
var _overloaded := false
var supported_shift := 0.
var supported_tilt := 0.
var beam_shear := 0.
var beam_bend := 0.
var beam_peak_ms := 0.
var carry_velocity := 0.
var carry_displacement := 0.
# Physical bodies are distinct from the connected assemblies seen by
# the game. An intact office wing can have 16 independent floor poses.
var _parents := {}
var _seams := {}
var _proxy_frames := {}
var _visual_frames := {}
var _pending_seams := {}
var prebreak_drop := 0.
var prebreak_shear := 0.
var prebreak_bend := 0.
var flex_work := 0.
var peak_cut_ms := 0.
var flex_peak_ms := 0.
var flex_breaks := 0
var first_yield_tick := -1
var _flex_ticks := 0
var _balls: Array[Strike] = []
var _strikes: Array[Strike] = []
var _spalls: Array[Strike] = []
var _edge_queue: Array[Strike] = []
var _edge_front := "--edge-front" in OS.get_cmdline_user_args()
var _torn: Dictionary = {}
var edge_cuts := 0
var _edge_cooldown := 0.
var _strike: Strike
var _before_strike := 0
var _before_strike_volume := 0.
var projectile_volume := 0.
var _debris_delay := 0.
var projectile_cuts := 0
var projectile_removed := 0
var projectile_rebound_cuts := 0
var projectile_rebound_removed := 0
var debris_cuts := 0
var debris_removed := 0
var debris_fixed_cuts := 0
var debris_moving_cuts := 0
var rubble_cuts := 0
var cluster_cuts := 0

var kit
var plan

func _ready() -> void:
	if village: _seat_reactions = false
	if not village and _ground_test:
		# Locate the actual horizontal site box. Detached test towers
		# without terrain must remain able to fall in free space.
		for body in get_parent().get_children():
			if not body is StaticBody3D or not (body.collision_layer&1): continue
			for child in body.get_children():
				if not child is CollisionShape3D or child.disabled or not child.shape is BoxShape3D: continue
				var t: Transform3D = global_transform.affine_inverse()*child.global_transform
				if not t.basis.y.is_equal_approx(Vector3.UP): continue
				var size: Vector3 = child.shape.size
				var box: AABB = t*AABB(-size*.5,size)
				if box.size.x>=24. and box.size.z>=24. and absf(box.end.y)<.001:
					_ground_plane = box
	materials.friction = .63
	materials.bounce = .015
	add_child(debris)
	add_child(pile)
	pile.unparked.connect(_unseat_deck)
	if not village:
		kernel = NativeFrame.create()
		if kernel:
			var flags: PackedVector3Array = kernel.solve(PackedVector3Array([Vector3(-62,0,0),Vector3.ZERO]))
			_spatial_frame = flags[0].x==1.
		_deck_stream = kernel!=null and kernel.has_method("sample_deck") and "--deck-stream" in OS.get_cmdline_user_args()
		_check_decks = "--check-deck-contacts" in OS.get_cmdline_user_args()
		var direct: bool = kernel!=null and kernel.has_method("sample_released") and not _deck_stream and "--body-contacts" not in OS.get_cmdline_user_args()
		if direct or _check_decks or "--direct-deck-contacts" in OS.get_cmdline_user_args():
			if kernel and kernel.has_method("sample_released"):
				_released_sample = _check_released if _check_decks else Callable(kernel,"sample_released")
				_deck_stream = true
			else:
				push_warning("Direct deck sampling unavailable in this extension")
		if _deck_stream: get_tree().physics_frame.connect(_publish_decks)
		if direct and not _check_decks and not neighbors and "--script-bed-seats" not in OS.get_cmdline_user_args():
			var version: PackedVector3Array = kernel.solve(PackedVector3Array([Vector3(-63,0,0)]))
			if version.size()==1 and version[0]==Vector3(63,1,0):
				_bed_kernel = kernel
				pile.parked.connect(_register_bed_piece)
		pile.kernel = kernel
		# Only a single-site native stream owns both sides of every impact.
		pile.reciprocal_reports = direct and peers.is_empty() and not neighbors and "--full-bed-reports" not in OS.get_cmdline_user_args()
		pile.prepare_stream()
		debris.contact_kernel = kernel
		surface_kernel = kernel
		rods = Reinforcement.new()
		rods.kernel = kernel
		add_child(rods)
	debris.brick_burst.connect(pile.brick_burst)
	loose_brick.connect(pile.detached_brick)
	if DisplayServer.get_name()!="headless":
		var fines := preload("res://office/aggregate.gd").new()
		add_child(fines)
		pile.parked.connect(fines.attached)
		pile.unparked.connect(fines.detached)
	build()
	if site_id>=6:
		kit = load("res://village/site_kit.gd").new()
		add_child(kit)
		kit.build(site_id==7)
		plan = preload("res://office/site_plan.gd").new()
		plan.setup(self,site_id)
	fixed = Cluster.new()
	fixed.units.assign(units)
	fixed.measure()
	_full_mass = fixed.mass
	clusters.append(fixed)
	if not village:
		for u in units:
			for id in u.ids:
				var group := id & ~5
				_original_masks[group] = int(_original_masks.get(group,0)) | (1<<((id&1)+((id>>1)&2)))
			_standing[u] = FloorFrame.Support.new(u)
		for u in units:
			if material_network:
				var centre := Vector3.ZERO
				for id in u.ids: centre += floors[id].pos
				centre /= u.ids.size()
				centre.y = (u.level+1)*H
				_standing[u].pivot = centre
			if u.level>0: _standing[u].below = _standing.get(unit_of[u.ids[0]-16])
	_seat_bodies = _resident and material_network and _seat_reactions and not village and _stage_tiles
	_native_drive = _native_drive and kernel!=null and kernel.has_method("drive_support")
	_continuous_columns = _continuous_columns and _seat_bodies and _drive_seats and kernel!=null
	_mount(fixed,Transform3D.IDENTITY,Vector3.ZERO,Vector3.ZERO)
	_register_targets()
	if _seat_bodies and _drive_seats and _prebond: _bind_driven_pairs()
	if _curtain_contact and not village: _index_curtains()
	var initial := evaluate()
	if not village:
		# Create each strip once, including edges between supported bays.
		var present := {}
		for u in units: present[u] = u.level
		for u in units: _edge_ties(u,present,initial.paths)
		if kernel: _register_strips()
		if _bond_contacts and _seat_bodies and material_network and kernel:
			_bond_contacts.bind(_ties,_standing,floors,columns)
	if material_network: edge_start = 1+strands*16*BODY_STRIDE
	intact_reserve = maxf(.001,reserve)

var _native_manifold := true
var _native_spall := "--script-spall" not in OS.get_cmdline_user_args()

func _index_spall(u: Unit) -> void:
	var table := PackedVector3Array([Vector3.ZERO,Vector3.ZERO])
	for p in u.parts:
		table.append(p.bounds.position)
		table.append(p.bounds.end)
		var response := 1.84 if p.material==Surface.GLASS else (.36 if p.material==Surface.STEEL else .64)
		var chance := 2. if p.role<2 else fposmod(float(p.id)*.61803398,.999)
		table.append(Vector3(chance,response,0))
	u.spall_table = table

func _register_strips() -> void:
	if _native_spall:
		for u in units: _index_spall(u)
	var records := PackedVector3Array([Vector3(-19,0,0)])
	for tie in _ties:
		var size := floors[tie.id].size
		records.append(tie.address)
		records.append(tie.local)
		records.append(tie.strip.direction)
		records.append(tie.endpoints)
		records.append(Vector3(size.x,tie.scale,size.z))
	kernel.solve(records)

func _exit_tree() -> void:
	if _deck_stream and get_tree().physics_frame.is_connected(_publish_decks):
		get_tree().physics_frame.disconnect(_publish_decks)
	join_frame()
	if _check_decks:
		print("DECK_VERIFY plot=",name," callbacks=",_deck_callbacks," began=",_deck_begins,
			" ended=",_deck_ends," points=",_deck_points," mismatches=",_deck_mismatches)
	if _check_air: print("AIR_VERIFY plot=",name," shapes=",_air_count," mismatches=",_air_errors)
	if _check_equilibrium: print("LOAD_VERIFY plot=",name," rows=",_equilibrium_samples," mismatches=",_equilibrium_errors)
	if _cache_sections_checked: print("SECTION_VERIFY plot=",name," rows=",_reuse_checks," reused_levels=",_reused_levels," rebuilt_levels=",_edited_levels)
	if _proxy_trace: print("SEAL_FRONT plot=",name," cracked=",_seal_tips)
	if kernel and _proxy_trace:
		var trace: PackedVector3Array = kernel.solve(PackedVector3Array([Vector3(-61,0,0),Vector3.ZERO,Vector3.ZERO]))
		print("SOLVER plot=",name," mode=",int(trace[0].x)," solved=",int(trace[0].y)," failed=",int(trace[0].z),
				" redirects=",int(trace[1].x)," peak=",trace[1].y," iterations=",int(trace[1].z)," projections=",int(trace[2].x))
		var spatial_trace: PackedVector3Array = kernel.solve(PackedVector3Array([Vector3(-62,0,0),Vector3.ZERO]))
		print("SPATIAL plot=",name," enabled=",int(spatial_trace[0].x)," steps=",int(spatial_trace[0].y)," peak=",int(spatial_trace[0].z)," projections=",int(spatial_trace[1].x)," bridges=",int(spatial_trace[1].y))
	if _contact_front and _proxy_trace:
		print("CROSSINGS plot=",name," created=",_cross_created," steps=",_cross_steps," broken=",_cross_broken," live=",_crossings.size())
	if _bond_contacts:
		if _proxy_trace: print("BONDS plot=",name," pairs=",_bond_contacts.installed," restored=",_bond_contacts.restored," active=",_bond_contacts.active)
		_bond_contacts.clear()
	front.close()
	if _curtain_contact:
		print("REACTIONS plot=",name," estimated_work=",_reported_work," incident=",incident_work," absorbed=",storey_work," points=",manifold_count)
		print("CURTAIN plot=",name," hits=",curtain_hits," work=",curtain_work," impulse=",curtain_impulse)
	if _proxy_trace and not village:
		if _lazy_listener:
			print("LISTENERS plot=",name," deferred=",_deferred_listeners," attached=",_attached_listeners," driven=",driven_handoffs)
		print("FLIGHT plot=",name," peak=",flight_peak," steps=",flight_steps," contacts=",contact_transfers," now=",_flight_rows.size()," guards=",flight_guards)
		print("PROXY plot=",name," batch=",_stage_tiles," rebakes=",tile_batches,
				" refits=",tile_refits," poses=",proxy_submitted," skipped=",proxy_skipped,
				" leaves=",handoff_prepared," reused_carriers=",carrier_reuse,
				" packets=",drive_packets," peak_packet=",peak_packet," direct=",direct_transfers," post_updates=",post_updates," post_fallbacks=",post_restores)
	super()

func configure_neighbors(blocks: Array) -> Protection:
	neighbors = Protection.new()
	add_child(neighbors)
	if site_id==7:
		blocks.append({"name":"南廊","box":kit.front.bounds})
		blocks.append({"name":"南廊","box":kit.Street._headroom(kit.front.bounds,0)})
		kit.add_to_group("village_facade")
	neighbors.configure(blocks)
	debris.neighbors = neighbors
	pile.protect_walls(neighbors)
	return neighbors

func pick_batch() -> PickBatch:
	var batch := super()
	if batch and pile.deposited and not frame_only: pile.collect_boxes(batch)
	return batch

func ray(origin: Vector3,dir: Vector3,limit := 9999.,batch: PickBatch=null) -> Dictionary:
	var building := super(origin,dir,limit,batch)
	if pile.deposited==0 or frame_only: return building
	var loose := pile.ray(origin,dir,batch)
	if loose and origin.distance_squared_to(loose.at)<limit*limit and (not building or origin.distance_squared_to(loose.at)<origin.distance_squared_to(building.at)):
		return loose
	return building

func sweep_ball(start: Vector3,motion: Vector3,radius: float) -> Dictionary:
	var building := super(start,motion,radius)
	if building:
		var member: Part = building.part
		var owner := unit_of[member.cell]
		if _standing.has(owner):
			if _flight_rows.has(owner): building.moving = true
			# A kinematic facade can rebound a ball before it breaks free.
			var support: FloorFrame.Support = _standing[owner]
			building.velocity = support.speed_at(building.at)
			if member.role==0 and member.fitted and (support.below or not _flight_rows.has(owner)):
				var bottom := support.below.speed_at(building.at) if support.below else Vector3.ZERO
				var ratio := clampf((member.bounds.end.y-building.rest_local.y)/member.size.y,0.,1.)
				building.velocity = building.velocity.lerp(bottom,ratio)
		if member.branch and _hanging.has(member):
			var wing: Suspension = _hanging[member]
			building.velocity += unit_of[member.cell].motion.basis*wing.speed_at(building.rest_local)
		elif member.role!=0 and _folds.has(member.cell):
			var fold: LocalFold = _folds[member.cell]
			var local := fold.speed_at(building.rest_local)
			if member.plate.active: local = member.plate.tangent(member.frame*building.rest_local)*local
			building.velocity += unit_of[member.cell].motion.basis*local
	if neighbors:
		var protected := neighbors.sweep(start,motion,radius)
		if protected and (not building or protected.fraction<building.fraction):
			building = protected
	if pile.deposited==0 or radius<=0. or not is_finite(radius) or not start.is_finite() or not motion.is_finite() or motion.is_zero_approx():
		return building
	var loose := pile.sweep_ball(start,motion,radius)
	if loose and (not building or loose.fraction<building.fraction):
		return loose
	return building

func disturb(at: Vector3,n: Vector3,r: float) -> bool:
	if pile.deposited==0: return false
	var affected: int = pile.hit(at,r,-n)
	if affected<=0: return false
	pile_hits += 1
	impact.emit(at,n,clampf(r*.16,.14,.68))
	return true

func _shape(size: Vector3) -> BoxShape3D:
	if _box_cache.has(size): return _box_cache[size]
	var shape := BoxShape3D.new()
	shape.size = size
	shape.margin = .014
	_box_cache[size] = shape
	return shape

# Registry for supported leaves. Resident decks own the tile RID from
# the first tick. Legacy static tiles have a separate disabled carrier.
var _prepared := {}
# One dynamic body per structural leaf. The support network owns the
# velocity while grounded. One-way contacts still affect the incident
# body, and the equal reaction enters the network through the manifold.
var _hot_manifold := "--cold-manifold" not in OS.get_cmdline_user_args()
# Godot retains the deepest contacts on overflow. Equal-depth witnesses
# then depend on callback order, before the kernel can sort them. Set the
# same capacity at allocation and throughout both handoff paths.
# The paired-site pileup reached 322 samples on a single carrier.
var report_capacity := 96 if "--narrow-manifolds" in OS.get_cmdline_user_args() else 512
var _lazy_listener := "--eager-listener" not in OS.get_cmdline_user_args()
var _deferred_listeners := 0
var _attached_listeners := 0
var _continuous_columns := "--replace-columns" not in OS.get_cmdline_user_args()
var _native_posts := "--script-posts" not in OS.get_cmdline_user_args()
var post_updates := 0
var post_restores := 0
var _live_slots := "--remount-slots" not in OS.get_cmdline_user_args()
var _prebond := "--late-pairs" not in OS.get_cmdline_user_args()
var _resident := "--swap-carriers" not in OS.get_cmdline_user_args()
var _bond_contacts = preload("res://office/bond_contacts.gd").new() if "--all-contacts" not in OS.get_cmdline_user_args() else null
var _drive_seats := "--kinematic-seats" not in OS.get_cmdline_user_args()
var mode_changes := 0
var driven_handoffs := 0
var same_rid := 0
var shape_reuse := 0
var shape_patch := 0
var _ground_plane := AABB()
var ground_contacts := 0
var _ground_test := "--no-seat-ground" not in OS.get_cmdline_user_args()
var _separate_drive := "--catchup-drive" not in OS.get_cmdline_user_args()
var _log_loads := "--trace-failure" in OS.get_cmdline_user_args()
var _seat_bodies := false
var handoff_peak_ms := 0.
var handoff_mount_ms := 0.
var handoff_units := 0
var handoff_prepared := 0
var _handoff_paths: Array[Bearing] = []
var _handoff_mobile := PackedByteArray()
var _stage_tiles := "--legacy-proxies" not in OS.get_cmdline_user_args()
var _proxy_trace := "--proxy-trace" in OS.get_cmdline_user_args()
var _batch_refit := false
var _patch_slots := _stage_tiles and "--clear-slots" not in OS.get_cmdline_user_args()
var _copy_boxes := "--copy-boxes" in OS.get_cmdline_user_args()
var retained_slots := 0
var _retain_cut_boxes := "--replace-cut-boxes" not in OS.get_cmdline_user_args()
var retained_cut_boxes := 0
var replaced_boxes := 0
var local_shape_edits := 0
var _tile_shapes := {}
var _tile_poses := {}
var _prime_posts := _stage_tiles and "--cold-handoff" not in OS.get_cmdline_user_args()
var _post_spares: Array[BoxShape3D] = []
var _unused_links: Array[StoreyLink] = []
var fitted_spares := 0
var tile_batches := 0
var tile_refits := 0
var carrier_reuse := 0

func _moving_body(mass: float,span: int,deck := false) -> Body:
	var moving := Body.new()
	moving.contact_kernel = kernel
	# Only registered decks have an owner for batched delivery. A free
	# impactor must still expose its own manifold and reaction immediately.
	moving.streamed = deck and _deck_stream
	moving.foreign_tiles = _targets_by_id
	moving.site_origin = global_position
	if neighbors: moving.wall_ids = neighbors.by_id
	moving.collision_mask = _free_mask()
	moving.continuous_cd = not village
	moving.mass = maxf(1.,mass)
	moving.center_of_mass_mode = RigidBody3D.CENTER_OF_MASS_MODE_CUSTOM
	moving.center_of_mass = Vector3.ZERO
	# A remnant may lie on a single upward contact behind dozens
	# of side contacts, even on the single-office site.
	moving.max_contacts_reported = (96 if village else report_capacity) if neighbors or peers or _seat_bodies or span>3 else 6
	moving.linear_damp_mode = RigidBody3D.DAMP_MODE_REPLACE
	moving.angular_damp_mode = RigidBody3D.DAMP_MODE_REPLACE
	moving.linear_damp = .021
	moving.angular_damp = .082
	moving.physics_material_override = materials
	return moving

func _live_leaf(u: Unit,state: FloorFrame.Support) -> Body:
	var d := Cluster.new()
	d.units.append(u)
	d.measure()
	var b := _moving_body(d.mass,1,true)
	if _drive_seats:
		# A driven deck is a dynamic body for its whole life. One-way
		# response lets Jolt stop the incident body, and the frame solver
		# applies the matching reaction once through _drain_pressure.
		b.custom_integrator = true
		b.collision_mask = 0
	else:
		b.freeze_mode = RigidBody3D.FREEZE_MODE_KINEMATIC
		b.freeze = true
	# Deferring the empty callback must not toggle contact reporting.
	# Jolt also uses that setting to choose its manifold reduction mode.
	if not _drive_seats or not _hot_manifold: b.max_contacts_reported = 0
	elif _lazy_listener:
		b.listener_pending = true
		_deferred_listeners += 1
	state.resident = true
	state.mount_origin = d.center
	d.body = b
	_prepared[u] = d
	if _prime_posts:
		if u.level>0: _unused_links.append(StoreyLink.new())
		for id in u.ids:
			var spare := BoxShape3D.new()
			spare.margin = .014
			_post_spares.append(spare)
	return b

# Both sides of a driven socket have mask zero. Set up the collision
# exception once, while the pair is already inert. A falling stack may
# inherit a pair only if it connects the very same two live bodies. An
# exposed cut must be collidable BEFORE the next Jolt step.
var _wired_below := {}
var _wired_above := {}
var inherited_pairs := 0
var exposed_pairs := 0

func _bind_driven_pairs() -> void:
	for upper: Unit in fixed.units:
		var node: FloorFrame.Support = _standing[upper]
		if not node.below: continue
		var lower := node.below.unit as Unit
		if _wired_above.has(lower) or lower.quadrant!=upper.quadrant: continue
		var a := node.below.tile
		var b := node.tile
		a.add_collision_exception_with(b)
		b.add_collision_exception_with(a)
		_wired_below[upper] = lower
		_wired_above[lower] = upper

func _open_socket(upper: Unit) -> void:
	var lower: Unit = _wired_below[upper]
	var a: Body = _prepared[lower].body
	var b: Body = _prepared[upper].body
	a.remove_collision_exception_with(b)
	b.remove_collision_exception_with(a)
	_wired_above.erase(lower)
	_wired_below.erase(upper)
	exposed_pairs += 1

func _unwire(u: Unit) -> void:
	if _wired_below.has(u): _open_socket(u)
	if _wired_above.has(u): _open_socket(_wired_above[u])

func _inherit_sockets(g: Cluster) -> void:
	for i in range(1,g.units.size()):
		var u := g.units[i]
		var lower := g.units[i-1]
		if _wired_below.get(u)!=lower or _seams.has(u): continue
		var link := _unused_links.pop_back() as StoreyLink if _unused_links else StoreyLink.new()
		link.low = _prepared[lower].body.get_instance_id()
		link.high = _prepared[u].body.get_instance_id()
		_seams[u] = link
		_wired_below.erase(u)
		_wired_above.erase(lower)
		inherited_pairs += 1

func _leave_support(u: Unit,state: FloorFrame.Support) -> void:
	var key := state.tile.get_instance_id()
	_owners.erase(key)
	_tile_start.erase(key)
	_forget_target(key)
	for other in peers: other._forget_target(key)
	if not state.resident:
		_tile_shapes.erase(u)
		_tile_poses.erase(u)
		fixed.body.remove_child(state.tile)
		state.tile.queue_free()
	state.tile = null

func _prepare_leaf(u: Unit) -> void:
	if _prepared.has(u): return
	if not _prepared:
		_batch_refit = _stage_tiles and kernel!=null and kernel.has_method("refit_static") and "--live-refits" not in OS.get_cmdline_user_args()
	var d := Cluster.new()
	d.units.append(u)
	d.measure()
	var b := _moving_body(d.mass,1,true)
	b.process_mode = Node.PROCESS_MODE_DISABLED
	d.body = b
	_append_shapes(d,u,b.get_rid(),d.center)
	if _prime_posts:
		if u.level>0: _unused_links.append(StoreyLink.new())
		for p in d.shape_parts:
			if p.role!=0: continue
			var spare := BoxShape3D.new()
			spare.margin = .014
			_post_spares.append(spare)
	add_child(b)
	_prepared[u] = d

# Stock ownerless shape resources, never resize a shared or previously
# mounted box. Publish the exact fitted size to the common shape cache.
func _post_shape(size: Vector3) -> BoxShape3D:
	if _box_cache.has(size): return _box_cache[size]
	if _post_spares.is_empty(): return _shape(size)
	var spare: BoxShape3D = _post_spares.pop_back()
	spare.size = size
	_box_cache[size] = spare
	fitted_spares += 1
	return spare

# A precut post or a missing foot changes the shape index map. Use the
# ordinary rebuild in that case. Otherwise refit only deformed members in
# the dormant body before the whole compound enters Jolt in a single step.
func _refit_prepared(d: Cluster,u: Unit,posts_only := false) -> bool:
	# Broken cladding can change the centre and mass without changing
	# the physical topology. Reuse the dormant compound in that case,
	# translating even straight posts by the full centroid change.
	var shifted := d.center!=u.center
	if u.leaves: return false
	for p in d.shape_parts:
		if not p.alive or p.vox or _feet.has(p) or unit_of[p.cell]!=u: return false
	if d.mass!=u.mass: d.body.mass = maxf(1.,u.mass)
	var rid := d.body.get_rid()
	var index := 0
	if posts_only:
		# A live tile with the current plate revision already has all
		# slab transforms. Only the columns can differ. Replacing a
		# shape resets its local pose, even on an unchanged slot.
		var cache: Array = _tile_shapes.get(u,[])
		var poses: Array = _tile_poses.get(u,[])
		for p in d.shape_parts:
			if p.role==0 and (p.fitted or p.shortening>0. or p.proxy_fitted):
				var loss := p.fit_loss if p.fitted else p.shortening
				var shape := _post_shape(p.size-Vector3.UP*loss).get_rid()
				var pose := Transform3D(p.frame.basis,p.frame*(p.pos+Vector3.UP*(.5*loss))-u.center)
				var replace: bool = index>=cache.size() or cache[index]!=shape
				if replace: PhysicsServer3D.body_set_shape(rid,index,shape)
				if replace or index>=poses.size() or poses[index]!=pose:
					PhysicsServer3D.body_set_shape_transform(rid,index,pose)
			index += 1
		return true
	if kernel and (u.plate.active or shifted) and d.shape_parts:
		# A prepared leaf has only uncut boxes. Calculate every slab
		# Jacobian and submit the new transforms in one native call.
		_sample_points.resize(1+5*d.shape_parts.size())
		_sample_points[0] = Vector3(-12,u.level*strands+u.quadrant,-1)
		for p in d.shape_parts:
			var off := 1+5*index
			if not shifted and p.role==0 and not p.fitted and p.shortening<=0.:
				_sample_points[off+4] = Vector3.LEFT
			else:
				var frame := p.frame
				_sample_points[off] = frame*p.pos if p.plate else p.deformed_point(p.pos)
				_sample_points[off+1] = frame.basis.x
				_sample_points[off+2] = frame.basis.y
				_sample_points[off+3] = frame.basis.z
				var size := p.size
				if p.loss()!=0.:
					size = p.visible_bounds().size
					PhysicsServer3D.body_set_shape(rid,index,_post_shape(size).get_rid())
				if p.plate and u.plate.active: size.z = -size.z
				_sample_points[off+4] = size
			index += 1
		return kernel.refit_body(rid,u.center,_sample_points)>=0
	for p in d.shape_parts:
		if shifted or p.fitted or p.shortening>0. or (p.role!=0 and u.plate.active):
			var pose := Transform3D(p.surface_basis(p.pos),p.deformed_point(p.pos)-u.center)
			if p.loss()!=0.:
				PhysicsServer3D.body_set_shape(rid,index,_post_shape(p.visible_bounds().size).get_rid())
			# Replacing a shape resets its local transform in Jolt.
			PhysicsServer3D.body_set_shape_transform(rid,index,pose)
		index += 1
	return true

# A new notch near the start of a slab may shift the voxel mesher's
# entire enumeration. Keep surviving spans in their existing Jolt slots.
# Only the order of the plate proxies changes. Never change voxel spans,
# the visible mesh, the holes in a slab or a post's fragmentation order.
static func _match_plate_slots(old: Array[AABB],fresh: Array[AABB]) -> Array[AABB]:
	var limit := mini(old.size(),fresh.size())
	if limit<2 or is_same(old,fresh): return fresh
	var at := 0
	while at<limit and old[at]==fresh[at]: at += 1
	if at==limit: return fresh
	var slots: Dictionary[AABB,int] = {}
	for i in range(at,limit):
		if slots.has(old[i]): return fresh
		slots[old[i]] = i
	var mapped: Array[AABB] = []
	var claimed := PackedByteArray()
	for i in range(at,fresh.size()):
		var j := int(slots.get(fresh[i],-1))
		if j<0: continue
		if not mapped:
			mapped = fresh.duplicate()
			claimed.resize(fresh.size())
		if claimed[j]&1: return fresh
		mapped[j] = fresh[i]
		claimed[j] |= 1
		claimed[i] |= 2
	if not mapped: return fresh
	var write := at
	for i in range(at,fresh.size()):
		if claimed[i]&2: continue
		while claimed[write]&1: write += 1
		mapped[write] = fresh[i]
		write += 1
	return mapped

func _append_shapes(g: Cluster,u: Unit,rid: RID,center: Vector3,prior: Array[Part]=[],begin := 0,end := 0,transfer := false) -> void:
	u.mounted_valid = false
	u.post_layout.clear()
	var bent := u.plate!=null and u.plate.active
	var pairs := u.ids.size()*2
	var slot := 0
	# A kinematic tile must stay in space. Keep shape resources and local
	# poses on the producer side to avoid blocking physics-server reads.
	var cache := transfer or (_patch_slots and _seat_reactions and not village and g==fixed)
	var shapes: Array = _tile_shapes.get(u,[]) if cache else []
	var poses: Array = _tile_poses.get(u,[]) if cache else []
	for lane in pairs+u.leaves.size():
		var p: Part
		if lane>=pairs: p = u.leaves[lane-pairs]
		elif lane&1: p = floors[u.ids[lane>>1]]
		else: p = columns[u.ids[lane>>1]]
		if not p.alive or _feet.has(p): continue
		var old_boxes := p.mounted_boxes
		var cut := p.vox!=null and not is_same(old_boxes,p.shapes)
		var aligned := cache and begin+slot<end and prior[begin+slot]==p and (slot==0 or prior[begin+slot-1]!=p)
		# The native stamp's array may also be retained by the worker.
		# Allocate only when the plate's slot order actually changes.
		if _retain_cut_boxes and cut and aligned and p.role==1:
			p.shapes = _match_plate_slots(old_boxes,p.shapes)
		p.mounted_boxes = p.shapes
		for index in p.mounted_boxes.size() if p.vox else 1:
			var local := p.pos
			var axes := Basis.IDENTITY
			var size := p.size
			if p.vox:
				var box := p.mounted_boxes[index]
				local += box.get_center()
				var sample := p.surface_pose(local)
				axes = sample.basis
				local = sample.origin
				size = box.size*Vector3(1,p.axial_scale(),1)
			elif p.fitted or p.shortening>0. or (bent and p.role!=0):
				var sample := p.surface_pose(local)
				local = sample.origin
				axes = sample.basis
				size = p.visible_bounds().size
			# Keep a rest-length box even on an edited post. Stretch is
			# carried in its Y axis and never requires replacing the instance.
			if _continuous_columns and p.role==0:
				size.y = p.mounted_boxes[index].size.y if p.vox else p.size.y
				axes.y *= maxf(.01/size.y,p.axial_scale())
			var shape := _shape(size).get_rid()
			var pose := Transform3D(axes,local-center)
			if cache and slot<shapes.size() and begin+slot<end:
				# A new shape instance loses its Jolt subshape user data.
				# Keep the instance only if the same part owns this slot.
				# set_shape resets the pose, so always restore it afterwards.
				# Godot's Jolt adapter cooks the entire compound once for
				# set_shape and once again for set_shape_transform. An
				# unchanged rest box keeps its original subshape identity.
				# Equal dimensions alone cannot establish material identity.
				var retained: bool = aligned and prior[begin+slot]==p and shapes[slot]==shape
				if cut and retained:
					retained = _retain_cut_boxes and index<old_boxes.size() and old_boxes[index]==p.mounted_boxes[index]
					if retained: retained_cut_boxes += 1
				if not retained:
					replaced_boxes += 1
					PhysicsServer3D.body_set_shape(rid,slot,shape)
					PhysicsServer3D.body_set_shape_transform(rid,slot,pose)
				else:
					retained_slots += 1
					if slot>=poses.size() or poses[slot]!=pose:
						PhysicsServer3D.body_set_shape_transform(rid,slot,pose)
			else:
				PhysicsServer3D.body_add_shape(rid,shape,pose)
			if cache:
				if slot<shapes.size(): shapes[slot] = shape
				else: shapes.append(shape)
				if slot<poses.size(): poses[slot] = pose
				else: poses.append(pose)
			g.shape_parts.append(p)
			slot += 1
	for tail in range(end-begin-1,slot-1,-1):
		PhysicsServer3D.body_remove_shape(rid,tail)
	if cache:
		shapes.resize(slot)
		poses.resize(slot)
		_tile_shapes[u] = shapes
		_tile_poses[u] = poses

# Retain every untouched tile and its broad-phase contacts. The fixed
# root is a stationary coordinate origin, not the new mass centroid.
func _occupied_slots(u: Unit) -> int:
	var count := 0
	for id in u.ids:
		var post := columns[id]
		var slab := floors[id]
		if post.alive and not _feet.has(post):
			count += post.shapes.size() if post.vox else 1
		if slab.alive and not _feet.has(slab):
			count += slab.shapes.size() if slab.vox else 1
	for leaf in u.leaves:
		if leaf.alive and not _feet.has(leaf):
			count += leaf.shapes.size() if leaf.vox else 1
	return count

# The handoff already computed a dense mask in the same material order.
# Keep the old shape records in contiguous runs. The per-RID slots and
# contact indices do not move; only their offsets in the flat table do.
func _compact_handoff_tiles(left: Array[Unit],mobile: PackedByteArray) -> bool:
	for u in left:
		if u.tile_dirty: return false
	var prior := fixed.shape_parts
	var packed: Array[Part] = []
	var first := 0
	var begin := 0
	var end := 0
	for u in fixed.units:
		var support: FloorFrame.Support = _standing[u]
		if mobile[u.level*strands+u.quadrant]:
			_leave_support(u,support)
			continue
		var span: Vector2i = _ranges[u]
		if end!=span.x:
			if end>begin: packed.append_array(prior.slice(begin,end))
			begin = span.x
		end = span.y
		var count := end-span.x
		if span.x!=first:
			_tile_start[support.tile.get_instance_id()] = first
			_ranges[u] = Vector2i(first,first+count)
		first += count
	if end>begin: packed.append_array(prior.slice(begin,end))
	assert(first==packed.size())
	fixed.shape_parts = packed
	fixed.units = left
	fixed.measure()
	fixed.collision_count = first
	return true

func _refresh_tiles(left: Array[Unit]) -> void:
	var mobile := _handoff_mobile
	if mobile and _seat_bodies and _patch_slots and _compact_handoff_tiles(left,mobile): return
	var same := _patch_slots and is_same(left,fixed.units)
	var sparse := same and _retain_cut_boxes and _seat_reactions and _seat_bodies
	var changed: Array[Unit] = []
	if same:
		for u in left:
			if u.tile_dirty:
				changed.append(u)
				if not sparse: break
				var old: Vector2i = _ranges[u]
				if old.y-old.x!=_occupied_slots(u): sparse = false
		if not changed:
			fixed.measure()
			return
	var prior := fixed.shape_parts
	fixed.shape_parts = []
	# Same ownership and cardinality allow local edits of the flat
	# hit-index table. Any span length change takes the full remap.
	for u: Unit in changed if sparse else fixed.units:
		var support: FloorFrame.Support = _standing[u]
		var tile := support.tile
		var key := tile.get_instance_id()
		if not same and (bool(mobile[u.level*strands+u.quadrant]) if mobile else u not in left):
			_leave_support(u,support)
			continue
		var first := fixed.shape_parts.size()
		if not sparse: _tile_start[key] = first
		if u.tile_dirty:
			# Jolt 4.6 rebuilds a registered compound on every slot edit.
			# Clear and fill large topology changes between two steps outside
			# the space. Preserve tile identity and its contact index order.
			var rid := tile.get_rid()
			var old_span: Vector2i = _ranges[u]
			var stage := _stage_tiles and not _seat_reactions and old_span.y-old_span.x>=4 and tile.is_inside_tree()
			var space := tile.get_world_3d().space if stage else RID()
			if stage: PhysicsServer3D.body_set_space(rid,RID())
			var center := support.mount_origin if support.resident else support.pivot
			if _patch_slots and _seat_reactions and _tile_shapes.has(u):
				_append_shapes(fixed,u,rid,center,prior,old_span.x,old_span.y)
			else:
				if not _patch_slots:
					_tile_shapes.erase(u)
					_tile_poses.erase(u)
				PhysicsServer3D.body_clear_shapes(rid)
				_append_shapes(fixed,u,rid,center)
			if stage:
				PhysicsServer3D.body_set_space(rid,space)
				tile_batches += 1
			if support.resident:
				var leaf: Cluster = _prepared[u]
				leaf.shape_parts = fixed.shape_parts.slice(first)
			if sparse:
				assert(old_span.y-old_span.x==fixed.shape_parts.size()-first)
				for j in old_span.y-old_span.x:
					prior[old_span.x+j] = fixed.shape_parts[first+j]
				local_shape_edits += 1
			_proxies[u] = u.flex_revision
			u.tile_dirty = false
		else:
			var span: Vector2i = _ranges[u]
			for i in range(span.x,span.y): fixed.shape_parts.append(prior[i])
		if not sparse: _ranges[u] = Vector2i(first,fixed.shape_parts.size())
	if sparse: fixed.shape_parts = prior
	fixed.units = left
	fixed.measure()
	fixed.collision_count = fixed.shape_parts.size()

# A driven leaf already has a live compound, manifold callback and RID.
# A clean edge exchanges only the owner and the integration boundary.
# Do not run the mount/rebuild path for these leaves. The complete slow
# path remains mandatory for shifted COMs, cuts and exposed bearings.
var _resident_transfer := "--mount-all" not in OS.get_cmdline_user_args()
var direct_transfers := 0
# Driven seats have mask 0 and receive their reaction from the frame.
# After transfer Jolt must solve the deck and layer-4 debris together,
# otherwise a deck is treated as infinite mass by a trapped fragment.
func _free_mask() -> int:
	# Protected streets also track loose spalls (layer 2) for claims.
	# Both kinds of debris must be able to push back on a falling floor.
	return (1|2|4) if village else (1|4)

var _packet_drive := "--single-drive" not in OS.get_cmdline_user_args()
var _drive_changes := PackedVector3Array([Vector3(-51,0,0)])
var peak_packet := 0
var drive_packets := 0

func _queue_drive(body: Body,v: Vector3,w: Vector3,pose: Transform3D) -> void:
	_drive_changes.append(_id_parts(body.get_instance_id()))
	_drive_changes.append(v)
	_drive_changes.append(w)
	_drive_changes.append(pose.basis.x)
	_drive_changes.append(pose.basis.y)
	_drive_changes.append(pose.basis.z)
	_drive_changes.append(pose.origin)

func _commit_drives() -> void:
	if _drive_changes.size()<=1: return
	_drive_changes[0].z = _free_mask()
	var result: PackedVector3Array = kernel.solve(_drive_changes)
	if result.size()!=_drive_changes.size() or result[0].y*7+1!=_drive_changes.size():
		# The native preflight is all-or-nothing. A missing binding on a
		# different platform must not strand the still-valid carriers.
		push_error("Rejected release transaction")
		_packet_drive = false
		for i in range(1,_drive_changes.size(),7):
			var key := _drive_changes[i]
			var id := int(key.x)|(int(key.y)<<22)|(int(key.z)<<44)
			var body := instance_from_id(id) as Body
			if not body: continue
			body.custom_integrator = false
			body.collision_mask = _free_mask()
			body.linear_velocity = _drive_changes[i+1]
			body.angular_velocity = _drive_changes[i+2]
			body.transform = Transform3D(Basis(_drive_changes[i+3],_drive_changes[i+4],_drive_changes[i+5]),_drive_changes[i+6])
	else:
		peak_packet = maxi(peak_packet,int(result[0].y))
		drive_packets += 1
	_drive_changes.resize(1)

# A support advanced in finish_tick has a predicted end pose, but the
# Jolt step for this interval is still pending. Give it the start pose
# and the integrated momentum less the gravity Jolt will supply itself.
# A cut before the structural solve transfers the current state as-is.
var _single_step := "--predict-twice" not in OS.get_cmdline_user_args()
var _release_dt := 0.

func _transfer_pose(node: FloorFrame.Support) -> Transform3D:
	return node.previous_pose if _release_dt>0. else node.pose

func _transfer_velocity(node: FloorFrame.Support,center: Vector3) -> Vector3:
	var velocity := node.speed_at(node.pose*center)
	if _release_dt>0.: velocity.y += _gravity*_release_dt
	return velocity

func _transfer_leaf(d: Cluster,u: Unit) -> bool:
	if u.tile_dirty or d.mass!=u.mass or _proxies.get(u,-1)!=u.flex_revision or not d.shape_parts: return false
	var body := d.body as Body
	if not body or not body.custom_integrator or body.max_contacts_reported!=report_capacity: return false
	if not body.listening and not body.listener_pending: return false
	if d.center!=u.center and d.center!=(u.center*u.mass)/maxf(.001,u.mass): return false
	if _feet:
		for id in u.ids:
			if _feet.has(columns[id]): return false
	var live: FloorFrame.Support = _standing[u]
	# Register on the original RID while still driven, before either the
	# immediate release or its native packet can expose a contact.
	if body.listener_pending:
		_attached_listeners += 1
	_listen_released(body)
	if _wired_below: _unwire(u)
	_prepared.erase(u)
	_tile_shapes.erase(u)
	_tile_poses.erase(u)
	d.pose = _transfer_pose(live)
	u.motion = d.pose
	d.prev_v = _transfer_velocity(live,d.center)
	# No deferred layers. This leaf can strike its neighbour on the
	# very next integration, including the second step of a frame.
	if _packet_drive and kernel and _handoff_paths:
		_queue_drive(body,d.prev_v,live.spin,d.pose.translated_local(d.center))
	else:
		body.custom_integrator = false
		body.collision_mask = _free_mask()
		body.linear_velocity = d.prev_v
		body.angular_velocity = live.spin
		body.transform = d.pose.translated_local(d.center)
	d.collision_count = d.shape_parts.size()
	_owners[body.get_instance_id()] = d
	_ranges[u] = Vector2i(0,d.collision_count)
	_retire_post_rows(u)
	direct_transfers += 1
	handoff_units += 1
	handoff_prepared += 1
	same_rid += 1
	shape_reuse += 1
	carrier_reuse += 1
	driven_handoffs += 1
	return true

func _retire_post_rows(u: Unit) -> void:
	if not _live_slots or not u.mounted_valid:
		u.mounted_valid = false
		return
	for k in range(u.proxy_members.size()-1,-1,-1):
		if u.proxy_members[k].role!=0: continue
		u.proxy_geometry[u.proxy_rows[k]].y = 0.
		u.proxy_members.remove_at(k)
		u.proxy_rows.remove_at(k)

func _mount(g: Cluster,pose: Transform3D,v: Vector3,w: Vector3,handoff := false) -> void:
	# A complete release skips the subset update in _refresh_tiles.
	if not fixed and _tile_shapes and not _seat_bodies:
		_tile_shapes.clear()
		_tile_poses.clear()
	if g!=fixed and not village and g.units.size()>1:
		if handoff and _wired_below: _inherit_sockets(g)
		for u in g.units:
			# Keep the entire dormant carrier even when material was
			# lost. _refit_prepared needs its OLD centre until the poses
			# have been rebased; update mass properties before activation.
			var floor_group: Cluster = _prepared.get(u) if handoff else null
			if not floor_group or (not _stage_tiles and (floor_group.center!=u.center or floor_group.mass!=u.mass)):
				floor_group = Cluster.new()
				floor_group.units.append(u)
				floor_group.measure()
			# A handoff takes velocity from the live support, not the
			# parent cluster. Each stock link is pristine and single-use.
			var resident_leaf := handoff and _resident_transfer and _seat_bodies and _stage_tiles and _continuous_columns and not neighbors
			if not resident_leaf or not _transfer_leaf(floor_group,u):
				# A slot edit or a new bearing is an ordering barrier. Publish
				# preceding intact deck commands before touching its neighbour.
				if _drive_changes.size()>1: _commit_drives()
				_mount(floor_group,pose,v if handoff else v+w.cross(pose.basis*(u.center-g.center)),w,handoff)
			if handoff and g.decks and _unused_links and not _seams.has(u):
				_seams[u] = _unused_links.pop_back()
			g.decks.append(floor_group)
		if _drive_changes.size()>1: _commit_drives()
		_bind(g,false,handoff)
		return
	var ready := false
	var staged: Cluster
	var resident := false
	if g==fixed:
		g.body = StaticBody3D.new()
		g.body.physics_material_override = materials
	else:
		if handoff and not village:
			var u := g.units[0]
			var live: FloorFrame.Support = _standing[u]
			pose = _transfer_pose(live)
			w = live.spin
			handoff_units += 1
			staged = _prepared.get(u)
			if _wired_below: _unwire(u)
			_prepared.erase(u)
		elif _stage_tiles and not village and g.units.size()==1:
			# A direct detach can follow a cut without a gravity handoff.
			# Take the old dormant RID rather than leaving two bodies for
			# this leaf. The caller already supplied its pose and momentum.
			var u := g.units[0]
			if _prepared.has(u) and (not fixed or u not in fixed.units):
				staged = _prepared[u]
				if _wired_below: _unwire(u)
				_prepared.erase(u)
		var moving: Body
		if staged:
			moving = staged.body
			if handoff: handoff_prepared += 1
			resident = _seat_bodies and (moving.freeze or moving.custom_integrator)
			if resident:
				var unit := g.units[0]
				same_rid += 1
				var origin := staged.center
				if staged==g and (g.mass!=unit.mass or g.center!=unit.center): g.measure()
				ready = origin==g.center and not unit.tile_dirty and _proxies.get(unit,-1)==unit.flex_revision
				if ready:
					for id in unit.ids:
						var post := columns[id]
						if _feet.has(post) or (not _continuous_columns and (post.fitted or post.shortening>0.)):
							ready = false
							break
				if ready: shape_reuse += 1
				moving.mass = maxf(1.,g.mass)
				if moving.max_contacts_reported!=report_capacity: moving.max_contacts_reported = report_capacity
			else:
				ready = _refit_prepared(staged,g.units[0])
			if staged==g and _stage_tiles:
				carrier_reuse += 1
				if g.center!=g.units[0].center or g.mass!=g.units[0].mass: g.measure()
			if resident:
				# An edited compound is already live. Reuse the same slots
				# exactly as for an in-place cut, retaining shape user data.
				var unit := g.units[0]
				if not ready and not _continuous_columns and not unit.tile_dirty and _standing.has(unit) and unit.center==_standing[unit].mount_origin and _refit_prepared(staged,unit,_proxies.get(unit,-1)==unit.flex_revision):
					shape_patch += 1
					ready = true
				if not ready and _patch_slots and _tile_shapes.has(unit):
					var prior := staged.shape_parts
					staged.shape_parts = []
					_append_shapes(staged,unit,moving.get_rid(),g.center,prior,0,prior.size(),true)
					shape_patch += 1
					ready = true
				_tile_shapes.erase(unit)
				_tile_poses.erase(unit)
			if not ready:
				PhysicsServer3D.body_clear_shapes(moving.get_rid())
				moving.mass = maxf(1.,g.mass)
			if neighbors:
				moving.wall_ids = neighbors.by_id
				moving.max_contacts_reported = 96 if village else report_capacity
		else:
			moving = _moving_body(g.mass,g.units.size(),true)
		if handoff and not village:
			var source: FloorFrame.Support = _standing[g.units[0]]
			v = _transfer_velocity(source,g.center)
		if resident:
			if moving.custom_integrator:
				if moving.listener_pending:
					_attached_listeners += 1
				_listen_released(moving)
				moving.custom_integrator = false
				moving.collision_mask = _free_mask()
				driven_handoffs += 1
			else:
				moving.freeze = false
				mode_changes += 1
				_listen_released(moving)
		elif _released_sample.is_valid():
			_listen_released(moving)
		moving.linear_velocity = v
		moving.angular_velocity = w
		g.body = moving
	g.body.transform = pose.translated_local(g.center)
	g.pose = pose
	g.prev_v = v
	var rid := g.body.get_rid()
	if not ready or staged!=g: g.shape_parts.clear()
	var n := 0
	for u in g.units:
		var first := n
		var center := g.center
		if g==fixed and not village:
			# Separate small compounds let Jolt update one supported pose
			# without re-cooking all 488 shapes of the static tower.
			var state: FloorFrame.Support = _standing[u]
			# A moved StaticBody3D is teleported. Its surface velocities
			# do not enter Jolt's GetPointVelocity or impulse estimate.
			var tile: PhysicsBody3D
			if _seat_reactions:
				if _seat_bodies:
					tile = _live_leaf(u,state)
				else:
					var moving_tile := AnimatableBody3D.new()
					moving_tile.sync_to_physics = false
					tile = moving_tile
				_targets_by_id[tile.get_instance_id()] = _tile_ids.size()
				_tile_ids.append(tile.get_instance_id())
				_deck_routes_dirty = true
			else:
				tile = StaticBody3D.new()
			tile.physics_material_override = materials
			state.tile = tile
			center = state.mount_origin if state.resident else state.pivot
			tile.transform = state.pose.translated_local(center)
			if not state.resident: tile.transform = tile.transform.translated(-g.center)
			state.proxy = state.pose
			_owners[tile.get_instance_id()] = g
			_tile_start[tile.get_instance_id()] = first
			if not state.resident:
				g.body.add_child(tile)
				_prepare_leaf(u)
			rid = tile.get_rid()
		elif not village and not handoff and _standing.has(u) and (not fixed or u not in fixed.units):
			# Directly remounted decks must receive moving shape updates
			# too. Only a normal handoff needs the standing state later.
			_standing.erase(u)
		if ready:
			# A transfer changes the origin and the owner, not the material
			# coordinates of the mounted boxes. The plate slots still have
			# the same last-submitted native poses. Retire column rows from
			# this projection as moving posts are tracked by _fit_interface.
			if resident and staged==g: _retire_post_rows(u)
			else: u.mounted_valid = false
			g.shape_parts = staged.shape_parts
		else: _append_shapes(g,u,rid,center)
		if g==fixed and _seat_bodies:
			var leaf: Cluster = _prepared[u]
			leaf.shape_parts = g.shape_parts.slice(first)
			add_child(leaf.body)
			u.tile_dirty = false
		n = g.shape_parts.size()
		if not village:
			_ranges[u] = Vector2i(first,n)
			_proxies[u] = u.flex_revision
			if _stage_tiles and staged: u.tile_dirty = false
	if n==0 and g!=fixed:
		# A small isolated remnant with no remaining columns or floors.
		PhysicsServer3D.body_add_shape(rid,_shape(Vector3.ONE*.48).get_rid())
	g.collision_count = n
	_owners[g.body.get_instance_id()] = g
	if not staged: add_child(g.body)
	elif not resident: g.body.process_mode = Node.PROCESS_MODE_INHERIT
	# All new leaves already know their pose. Avoid repeating 16
	# RigidBody transform readbacks in _bind on a fresh handoff.
	for u in g.units: u.motion = pose
	if g==fixed and not village:
		for u in g.units:
			var state: FloorFrame.Support = _standing.get(u)
			if state:
				u.motion = state.pose
				_proxies[u] = u.flex_revision

# The same bodies survive partitioning. No velocity reconstruction,
# pose snapping or loss of angular momentum at a newly opened joint.
func _bind(g: Cluster,preserve := false,handoff := false) -> void:
	g.collision_count = 0
	for i in g.decks.size():
		var d := g.decks[i]
		_parents[d] = g
		g.collision_count += d.collision_count
		if not preserve and i>0: _connect_floor(g.decks[i-1],d)
	if g.decks.size()==1:
		var leaf := g.decks[0]
		if leaf.local_impact>g.shock:
			g.shock = leaf.local_impact
			g.shock_point = leaf.impact_point
			g.shock_normal = leaf.impact_normal
		leaf.local_impact = 0.
	if handoff:
		g.body = g.decks[0].body
		g.pose = g.decks[0].pose
	else: g.sync()

func _connect_floor(a: Cluster,b: Cluster) -> void:
	var u := b.units[0]
	var link: StoreyLink = _seams.get(u)
	if not link or (not link.released and (link.low!=a.body.get_instance_id() or link.high!=b.body.get_instance_id())):
		b.body.add_collision_exception_with(a.body)
		a.body.add_collision_exception_with(b.body)
	if not link:
		link = StoreyLink.new()
		_seams[u] = link
	link.low = a.body.get_instance_id()
	link.high = b.body.get_instance_id()
	# On handoff these same, committed footprints have just been
	# measured by evaluate(). Reuse only for that release transaction.
	if _handoff_paths:
		var path := _handoff_paths[u.level*strands+u.quadrant]
		link.point = path.neutral if path.area>.01 else u.center
		link.point.y = u.level*H
		link.area = path.area/maxf(1.,u.ids.size())
		link.polar = path.polar
		if kernel: _seats(link,u,a.units[0])
		_check_new_pair(link,a,b)
		return
	var center := Vector3.ZERO
	var sum := 0.
	for id in u.ids:
		if unit_of[id-16]!=a.units[0]: continue
		var area := link_area(id)
		center += columns[id].pos*area
		sum += area
	if u.divided and u.ids.size()==4 and a.units[0].ids.size()==4:
		var path := Bearing.new()
		_bearing_web(u,path)
		sum = path.area
		center = path.neutral*sum
		split_seats += 1
	link.point = center/sum if sum>.01 else u.center
	link.point.y = u.level*H
	link.area = sum/maxf(1.,u.ids.size())
	link.polar = _polar(u,link.point,sum) if sum<u.ids.size()-.001 or u.ids.size()<4 else 1.

	if kernel: _seats(link,u,a.units[0])
	_check_new_pair(link,a,b)

var unseated_pairs := 0
func _release_contact(link: StoreyLink,a: Cluster,b: Cluster) -> void:
	if link.released: return
	a.body.remove_collision_exception_with(b.body)
	b.body.remove_collision_exception_with(a.body)
	link.released = true

func _check_new_pair(link: StoreyLink,a: Cluster,b: Cluster) -> void:
	if link.released or not material_network or not kernel: return
	if link.area>=.01:
		for seat in link.seats:
			if seat.y>0.: return
	# An empty socket has no contact model, including its very first
	# integration interval. Topology still retires via the normal solve.
	_release_contact(link,a,b)
	unseated_pairs += 1

# Normalize the polar second moment of the remaining supports about
# their actual pressure centroid. Two seats near a hinge resist less
# torsion than an intact ring, even under the same compression.
func _polar(u: Unit,pivot: Vector3,area: float) -> float:
	if area<.01: return 0.
	var polar := 0.
	for id in u.ids:
		var arm := columns[id].pos-pivot
		polar += (arm.x*arm.x+arm.z*arm.z)*link_area(id)
	return clampf(polar/(area*17.453125),0.,1.)

func _forget_seam(u: Unit) -> void:
	if _seams.has(u): _release_rails(u)
	_seams.erase(u)
	_proxy_frames.erase(u)
	_visual_frames.erase(u)

func _unmount(g: Cluster) -> void:
	if g.decks:
		for d in g.decks:
			_forget_seam(d.units[0])
			_unmount(d)
		g.decks.clear()
		_pending_seams.erase(g)
		g.body = null
		return
	if g==fixed and not village:
		for u in g.units:
			var state: FloorFrame.Support = _standing.get(u)
			if state and state.tile: _leave_support(u,state)
		for tile in g.body.get_children():
			_owners.erase(tile.get_instance_id())
			_tile_start.erase(tile.get_instance_id())
	_owners.erase(g.body.get_instance_id())
	pile.tag_deck(g.body.get_rid(),false)
	_parents.erase(g)
	for i in range(_joints.size()-1,-1,-1):
		var link: Dictionary = _joints[i]
		if link.a==g or link.b==g: _unlink(i)
	remove_child(g.body)
	g.body.queue_free()
	g.body = null

func _unlink(i: int) -> void:
	var pin: PinJoint3D = _joints[i].pin
	remove_child(pin)
	pin.queue_free()
	_joints.remove_at(i)

# A changing seat or a cut normally replaces just one physical floor.
func _rebuild(g: Cluster,batch_parent := false) -> void:
	if g.decks:
		var changed := {}
		var topology := false
		for d: Cluster in g.decks.duplicate():
			var u := d.units[0]
			if u.retired or u not in g.units:
				_forget_seam(u)
				g.decks.erase(d)
				_unmount(d)
				topology = true
			elif not is_equal_approx(d.mass,u.mass) or u.tile_dirty:
				changed[d] = true
				_rebuild(d,true)
		g.measure()
		if g.decks: _forget_seam(g.decks[0].units[0])
		# Re-price a shared seat once, after both children have committed.
		if not topology:
			for i in range(1,g.decks.size()):
				var lower := g.decks[i-1]
				var upper := g.decks[i]
				if changed.has(lower) or changed.has(upper): _connect_floor(lower,upper)
		_bind(g,not topology)
		return
	var parent: Cluster = _parents.get(g)
	var v := Vector3.ZERO
	var w := Vector3.ZERO
	var locked := _neighbors_of(g)
	var old := g.center
	g.measure()
	if g!=fixed:
		var body: Body = g.body
		w = body.angular_velocity
		var arm_velocity := w.cross(g.pose.basis*(g.center-old))
		v = body.linear_velocity + arm_velocity
		g.prev_v += arm_velocity
	# The shape list is a property of this carrier. Recreating a node on
	# every chip loses its force accumulator and invalidates contact IDs.
	if not village and g!=fixed and g.units.size()==1 and locked.is_empty():
		var body := g.body as Body
		var u := g.units[0]
		var rid := body.get_rid()
		body.mass = maxf(1.,g.mass)
		body.transform = g.pose.translated_local(g.center)
		body.linear_velocity = v
		PhysicsServer3D.body_clear_shapes(rid)
		g.shape_parts.clear()
		g.lengths.clear()
		_append_shapes(g,u,rid,g.center)
		g.collision_count = g.shape_parts.size()
		if not g.collision_count:
			PhysicsServer3D.body_add_shape(rid,_shape(Vector3.ONE*.48).get_rid())
		_ranges[u] = Vector2i(0,g.collision_count)
		_proxies[u] = u.flex_revision
	else:
		_unmount(g)
		_mount(g,g.pose,v,w)
	if not village and g!=fixed: g.units[0].tile_dirty = false
	if batch_parent: _proxy_frames.erase(g.units[0])
	if parent and not batch_parent:
		_parents[g] = parent
		parent.measure()
		_proxy_frames.erase(g.units[0])
		var index := parent.decks.find(g)
		if index>0: _connect_floor(parent.decks[index-1],g)
		if index+1<parent.decks.size(): _connect_floor(g,parent.decks[index+1])
		parent.body = parent.decks[0].body
	_reconnect(locked)

func _neighbors_of(g: Cluster) -> Array:
	return _joints.filter(func(link: Dictionary) -> bool: return link.a==g or link.b==g)

func _reconnect(links: Array) -> void:
	# Retain only seams whose two endpoints still belong to living bodies.
	for link: Dictionary in links:
		var id: int = link.id
		if id<16 or link_area(id)<=.04: continue
		var a: Cluster
		var b: Cluster
		for group in clusters:
			if group==fixed: continue
			if unit_of[id-16] in group.units: a = group
			if unit_of[id] in group.units: b = group
		if a and b and a!=b: _pin(a,b,id,link.seam,link.hinge)

# Vertical paths in the column plus samples of its actual bearing footprint
# on the slab below. A hole elsewhere in that slab has much less effect.
# A seat transmits through the material that still connects to its own
# column. A hanging lip has mass, but its tensile tie cannot carry a pier.
func link_area(id: int) -> float:
	var area := _bearing_fraction(id)
	if balance_site and area>0.:
		var pier: Part = columns[id]
		area *= pier.size.x*pier.size.z/(.69*.69)
	return area

# Both slab samples describe coverage fractions, irrespective of the
# column width. Apply the cross-section multiplier only after clipping.
func _bearing_fraction(id: int) -> float:
	var area := _seat_area(id)
	if _socket_loss: area *= 1.-_socket_loss[id]
	if balance_site and area>0.:
		var cap := floors[id]
		if not cap or not cap.alive: return 0.
		var column := columns[id]
		if column.vox or cap.vox:
			if cap.bearing_below<0.: cap.bearing_below = _footprint(column,cap,false)
			return minf(area,cap.bearing_below)*sqrt(cap.fraction)
		return area
	if village or area<=0. or not unit_of[id].divided: return area
	var slab := floors[id]
	if not slab.alive: return 0.
	if not slab.vox: return area
	if slab.bearing_below>=0.: return minf(area,slab.bearing_below)*sqrt(slab.fraction)
	var post := columns[id]
	var hits := 0
	for x in range(-1,2):
		for z in range(-1,2):
			var point := (post.pos-slab.pos)*Vector3(1,0,1)+Vector3(.24*x,0,.24*z)
			for box in slab.spans:
				if box.has_point(point):
					hits += 1
					break
	slab.bearing_below = hits/9.
	return minf(area,slab.bearing_below)*sqrt(slab.fraction)

# The cut worker tiles the remaining material with disjoint boxes. On
# a common face their XZ overlaps therefore add without double-counting.
# A surviving layer further inside the slab cannot fill a missing face.
static func _footprint(post: Part,slab: Part,above: bool) -> float:
	var p_face := -.5*post.size.y if above else .5*post.size.y
	var s_face := .5*slab.size.y if above else -.5*slab.size.y
	var post_spans := post.spans
	if post_spans.is_empty():
		post_spans = [AABB(-.5*post.size,post.size)]
	var slab_spans := slab.spans
	if slab_spans.is_empty():
		slab_spans = [AABB(-.5*slab.size,slab.size)]
	var offset := post.pos-slab.pos
	var total := 0.
	for a in post_spans:
		if absf((a.position.y if above else a.end.y)-p_face)>.0001: continue
		var lo := a.position+offset
		var hi := a.end+offset
		for b in slab_spans:
			if absf((b.end.y if above else b.position.y)-s_face)>.0001: continue
			var dx := minf(hi.x,b.end.x)-maxf(lo.x,b.position.x)
			if dx<=0.: continue
			var dz := minf(hi.z,b.end.z)-maxf(lo.z,b.position.z)
			if dz>0.: total += dx*dz
	return clampf(total/(post.size.x*post.size.z),0.,1.)

func _seat_area(id: int) -> float:
	var p := columns[id]
	if not p or not p.alive or p.section<=0.: return 0.
	if id<16: return p.section
	var slab := floors[id-16]
	if not slab or not slab.alive: return 0.
	if balance_site and (p.vox or slab.vox):
		if slab.bearing_above<0.: slab.bearing_above = _footprint(p,slab,true)
		return minf(p.section,slab.bearing_above)*sqrt(slab.fraction)
	if not slab.vox: return p.section
	if slab.bearing_above>=0. and slab.sampled_count==slab.vox.count:
		return minf(p.section,slab.bearing_above)*sqrt(slab.fraction)
	slab.sampled_count = slab.vox.count
	var footprint := 0
	for x in range(-1,2):
		for z in range(-1,2):
			var from := p.pos-slab.pos+Vector3(.24*x,0.,.24*z)
			if slab.vox.ray(from,Vector3.DOWN)>=0.: footprint += 1
	slab.bearing_above = float(footprint)/9.
	return minf(p.section,slab.bearing_above)*sqrt(slab.fraction)

# Four bays share only their common edges. Work in rest space while the
# worker is idle. Cache each bearing footprint once even if a cut needs
# several passes to find all unsupported paths.

const MAX_SPAN := 16
class Bearing:
	var unit: Unit
	var area := 0.
	var polar := 1.
	var offset := Vector3.ZERO
	var neutral := Vector3.ZERO
	var demand := 0.
	var edges := Vector2.ONE
	var credit := 0.
	var margin := 1.

# Reactions on the still-fixed part, indexed by the actual receiving
# floor. Never add them to the moving mass as well.
var _reactions := {}
var _solved := {}
var _seat_samples := PackedFloat32Array()
var load_updates := 0

func _receive(u: Unit,vertical: float) -> void:
	if vertical<=0. or not u or u.retired: return
	_reactions[u] = float(_reactions.get(u,0.))+vertical/_gravity

# A disconnected concrete island may spend only its own bearings.
# Limit each component's contribution by its tributary load. Sum the
# actual reactions with their own lever arms instead of recentering.
func _bearing_web(u: Unit,path: Bearing,standing_only := false) -> void:
	var groups := Web.domains(u.ids,floors)
	var pressure := Vector3.ZERO
	var tributary := Vector3.ZERO
	var mass := 0.
	var sum := 0.
	var boundary := Vector2.ZERO
	for group in groups:
		var area := 0.
		var center := Vector3.ZERO
		var load := 0.
		var rim := Vector2.ZERO
		for id in group:
			var area_i := 0. if standing_only and id>=16 and not _standing.has(unit_of[id-16]) else link_area(id)
			var slab := floors[id]
			var m := slab.mass*slab.fraction
			tributary += (slab.pos+slab.centroid)*m
			for leaf in u.leaves:
				if leaf.alive and leaf.cell==id:
					var w := leaf.mass*leaf.fraction
					tributary += (leaf.pos+leaf.centroid)*w
					m += w
			load += m
			area += area_i
			center += columns[id].pos*area_i
			if (id&3) in [1,2]: rim.x += .5*Web.overlap(slab.rim,PackedInt32Array(),int((id&3)==1))
			if ((id>>2)&3) in [1,2]: rim.y += .5*Web.overlap(slab.rim,PackedInt32Array(),2+int(((id>>2)&3)==1))
		mass += load
		if area<=.001: continue
		var usable := minf(area,load/floors[group[0]].mass) if groups.size()>1 else area
		pressure += center*(usable/area)
		sum += usable
		boundary += rim*minf(1.,area)
	path.area = sum
	path.edges = boundary
	if sum>.001:
		path.neutral = pressure*Vector3(1,0,1)/sum
		path.offset = (tributary/maxf(.001,mass))*Vector3(1,0,1)-path.neutral

# Per-carrier ownership from the rooted three-dimensional support graph.
# Keep the original projection available for controlled A/B replays.
var _island_mode := "--legacy-span" not in OS.get_cmdline_user_args()
var peak_overhang := 0
var _net_packet := PackedVector3Array()
var _steel_paths := "--no-steel-paths" not in OS.get_cmdline_user_args()
var _net_owner_count := 0
var _incremental_sections := "--full-sections" not in OS.get_cmdline_user_args()
var _level_loss := PackedFloat64Array()
var _net_height := 0
var _net_members := PackedInt32Array()
var _cache_sections_checked := "--check-sections" in OS.get_cmdline_user_args()
var _reuse_checks := 0
var _reused_levels := 0
var _edited_levels := 0
var _net_loss := 0.
var _joint_cuts_plate := "--joint-cuts-plate" in OS.get_cmdline_user_args()

# Loss of a ground path and first contact are separate events. A bay
# suspended above a real void is already integrated with full gravity
# and the moving frame's link reactions. Interior contacts can create
# several independent bands. Their boundary links retain their plastic
# history and have exactly one owner even when both sides are in flight.
var _free_span := "--instant-drive" not in OS.get_cmdline_user_args()
var _flight_rows := {}
var _touching_rows := {}
var flight_peak := 0
var flight_steps := 0
var contact_transfers := 0
var _audit_transfer := "--audit-transfer" in OS.get_cmdline_user_args()
var _contact_front := "--span-contact" not in OS.get_cmdline_user_args()
var _free_above := "--keep-preload" not in OS.get_cmdline_user_args()
var _contact_bands := "--prefix-contact" not in OS.get_cmdline_user_args() and _free_above and _contact_front
var _crossings := {}
var _cross_joint := {}
var _cross_upper := {}
var _cross_created := 0
var _cross_steps := 0
var _cross_broken := 0

func _resolve_air_rows(mobile: PackedByteArray,paths: Array[Bearing],starts: PackedInt32Array,height: int) -> void:
	var flying := {}
	var runs: Array[Vector2i] = []
	starts.fill(height)
	if _contact_bands:
		# A contact in the middle of a shaft must not activate the
		# free material below it. Evaluate every socket in this step.
		var recent := Engine.get_physics_frames()-1
		for k in mobile.size():
			if not mobile[k]: continue
			var u := paths[k].unit
			var node: FloorFrame.Support = _standing[u]
			if node.axial_load<0. and u.live and not _touching_rows.has(u) and node.contact_step<recent:
				flying[u] = true
			else:
				starts[u.quadrant] = mini(starts[u.quadrant],u.level)
	for q in (0 if _contact_bands else strands):
		var level := 0
		while level<height:
			var index := level*strands+q
			if not mobile[index]:
				level += 1
				continue
			var lo := level
			var air := lo>0 and paths[index].area==0.
			var last := lo-1
			while level<height and mobile[level*strands+q]:
				var path := paths[level*strands+q]
				if level!=lo and path.area<=0.: break
				var node: FloorFrame.Support = _standing[path.unit]
				# Empty rows have no contact geometry. They must retire via
				# _spans rather than wait forever for a swept collision.
				if not path.unit.live or node.axial_load>=0. or _touching_rows.has(path.unit) or node.contact_step>=Engine.get_physics_frames()-1:
					air = false
					last = level
				level += 1
			# Only the loaded prefix needs bidirectional collision response.
			# The first still-suspended joint continues across integrators.
			if _contact_front and (_free_above or (lo>0 and paths[index].area==0.)) and last>=lo and last+1<level:
				starts[q] = mini(starts[q],lo)
				index = (last+1)*strands+q
				air = true
			if not air:
				starts[q] = mini(starts[q],lo)
				continue
			runs.append(Vector2i(index,level*strands+q))
			for k in range(index,level*strands+q,strands): flying[paths[k].unit] = true
	var risks := _air_risks(flying,mobile)
	if _contact_bands:
		for u: Unit in risks:
			flying.erase(u)
			starts[u.quadrant] = mini(starts[u.quadrant],u.level)
		for u: Unit in flying: mobile[u.level*strands+u.quadrant] = 0
	for span in runs:
		var last := span.x-strands
		for k in range(span.x,span.y,strands):
			if risks.has(paths[k].unit):
				last = k if _contact_front else span.y
				if last==span.y: break
		for k in range(span.x,span.y,strands):
			if k>last: mobile[k] = 0
			else:
				flying.erase(paths[k].unit)
				starts[k%strands] = mini(starts[k%strands],paths[k].unit.level)
	_flight_rows = flying
	if _audit_transfer and mobile.count(1)>=8:
		var rows: Array[String] = []
		for k in mobile.size():
			if not mobile[k]: continue
			var u := paths[k].unit
			var node: FloorFrame.Support = _standing[u]
			var cause := "pending"
			if not u.live: cause = "empty"
			elif node.axial_load>=0.: cause = "preload"
			elif risks.has(u): cause = "sweep"
			elif node.contact_step>=Engine.get_physics_frames()-1: cause = "hit"
			elif _touching_rows.has(u): cause = "demand"
			elif u.level==0: cause = "base"
			elif paths[k].area>0. and not mobile[k-strands]: cause = "socket"
			rows.append("%d.%d.%s"%[u.quadrant,u.level,cause])
		print("AIR_TRANSFER frame=",Engine.get_physics_frames()," plot=",name," count=",rows.size()," "," ".join(rows))
	flight_peak = maxi(flight_peak,flying.size())
	if flying: _strained = true
	_touching_rows.clear()

# Local broad-phase snapshot. The exterior office at rest can share
# its bounds for the entire run. Once strained, contacts or frame
# integration invalidate it before the next cross-site query.
var _sweep_epoch := -1
var _sweep_dt := 0.
var _sweep_region := AABB()
var _sweep_boxes: Array[AABB] = []
var _sweep_reuse := "--uncached-sweep" not in OS.get_cmdline_user_args()
var _fine_flight := "--broad-flight" not in OS.get_cmdline_user_args()
var _member_sweep := "--envelope-only" not in OS.get_cmdline_user_args()
var _pair_sweep := "--all-receivers" not in OS.get_cmdline_user_args()
var _air_query := PackedVector3Array()
var _air_units: Array[Unit] = []
var flight_guards := 0
var _native_air := "--script-air-boxes" not in OS.get_cmdline_user_args()
var _native_tangent := "--script-tangent" not in OS.get_cmdline_user_args()
var _check_air := "--check-air-boxes" in OS.get_cmdline_user_args()
var _air_material := PackedVector3Array()
var _air_count := 0
var _air_errors := 0

func _sweep_support(node: FloorFrame.Support,dt: float) -> AABB:
	var box := node.pose*node.unit.envelope
	var radius := (box.get_center()-node.pivot-node.offset).length()+.5*box.size.length()
	# Also cover the previous drive pose. Jolt integrates from there to
	# the target, not from the deformed pose at the following tick.
	var target := box
	target.position += dt*node.velocity
	var swept := box.merge(target).merge(node.proxy*node.unit.envelope)
	return swept.grow(radius*node.spin.length()*dt+_gravity*dt*dt+.001)

# Draw envelopes only grow over the lifetime of a bay. They still
# contain removed floors and prior deformation. Test the swept live
# shapes before promoting a whole chain of hinges on a broad-phase hit.
func _sweep_material(node: FloorFrame.Support,dt: float) -> AABB:
	if not _native_air or not kernel: return _script_material(node,dt)
	var u := node.unit
	_air_material.resize(12)
	var fused := _native_tangent and material_network and not u.remnant and u.plate!=null and u.plate.active and u.plate.grid.size()==25
	_air_material[0] = Vector3(-60 if fused else -58,u.level*strands+u.quadrant,Engine.physics_ticks_per_second)
	_air_material[1] = node.pose.basis.x
	_air_material[2] = node.pose.basis.y
	_air_material[3] = node.pose.basis.z
	_air_material[4] = node.pose.origin
	_air_material[5] = node.proxy.basis.x
	_air_material[6] = node.proxy.basis.y
	_air_material[7] = node.proxy.basis.z
	_air_material[8] = node.proxy.origin
	_air_material[9] = dt*node.velocity
	_air_material[10] = node.pivot+node.offset
	var rate := Vector3(node.spin.length(),_gravity,0)
	rate.z = _gravity-rate.y
	_air_material[11] = rate
	var cells := u.ids.size()*2
	for k in cells+u.leaves.size():
		var p: Part
		if k>=cells: p = u.leaves[k-cells]
		elif k&1: p = floors[u.ids[k>>1]]
		else: p = columns[u.ids[k>>1]]
		if not p.alive or _feet.has(p): continue
		# A cut can change the live shape list before its Jolt compound
		# is committed. Do not sweep the previous mounted boxes here.
		for i in p.shapes.size() if p.vox else 1:
			var at := p.pos
			var size := p.size
			if p.vox:
				at += p.shapes[i].get_center()
				size = p.shapes[i].size
			if p.role==0: size.y = maxf(.01,size.y*p.axial_scale())
			var sample: Transform3D
			if fused and p.plate==u.plate and (p.fitted or p.frame==Transform3D.IDENTITY):
				sample = p.frame
				sample.origin = sample*at
				size.x = -size.x
			else:
				sample = p.surface_pose(at)
			_air_material.append(sample.basis.x)
			_air_material.append(sample.basis.y)
			_air_material.append(sample.basis.z)
			_air_material.append(sample.origin)
			_air_material.append(size)
	if _air_material.size()==12: return _sweep_support(node,dt)
	var batch: PackedVector3Array = kernel.solve(_air_material)
	if not batch or batch[0].x!=58.: return _script_material(node,dt)
	var boxes := int(batch[0].y)
	var bounds := AABB(batch[1],batch[2])
	if not bounds.has_volume(): bounds = _sweep_support(node,dt)
	if _check_air:
		var base := _air_query.size()
		var expected := _script_material(node,dt)
		_air_count += boxes
		if bounds!=expected or (_member_sweep and _air_query.slice(base)!=batch.slice(3,3+3*boxes)):
			if not _air_errors: push_error("Sweep mismatch at %d, slot %d, reference %s, native %s"%[Engine.get_physics_frames(),u.level*strands+u.quadrant,expected,bounds])
			_air_errors += 1
		_air_query.resize(base)
	if _member_sweep: _air_query.append_array(batch.slice(3,3+3*boxes))
	return bounds

func _script_material(node: FloorFrame.Support,dt: float) -> AABB:
	var u := node.unit
	var total := AABB()
	var shift := dt*node.velocity
	var pivot := node.pivot+node.offset
	for k in u.ids.size()*2+u.leaves.size():
		var p: Part
		if k>=u.ids.size()*2: p = u.leaves[k-u.ids.size()*2]
		elif k&1: p = floors[u.ids[k>>1]]
		else: p = columns[u.ids[k>>1]]
		if not p.alive or _feet.has(p): continue
		for i in p.shapes.size() if p.vox else 1:
			var at := p.pos
			var size := p.size
			if p.vox:
				at += p.shapes[i].get_center()
				size = p.shapes[i].size
			if p.role==0: size.y = maxf(.01,size.y*p.axial_scale())
			var shape := Transform3D(p.surface_basis(at),p.deformed_point(at))
			var box := AABB(-.5*size,size)
			var now := (node.pose*shape)*box
			var reach := (now.get_center()-pivot).length()+.5*now.size.length()
			var next := now
			next.position += shift
			var bounds := now.merge(next).merge((node.proxy*shape)*box)
			bounds = bounds.grow(reach*node.spin.length()*dt+_gravity*dt*dt+.001)
			if _member_sweep:
				_air_query.append(Vector3(u.level*strands+u.quadrant,0,0))
				_air_query.append(bounds.position)
				_air_query.append(bounds.end)
			total = total.merge(bounds) if total.has_volume() else bounds
	return total if total.has_volume() else _sweep_support(node,dt)

func _peer_region(dt: float) -> AABB:
	var epoch := Engine.get_physics_frames() if _strained else -2
	if epoch==_sweep_epoch and dt==_sweep_dt: return _sweep_region
	_sweep_boxes.clear()
	_sweep_region = AABB()
	for target: FloorFrame.Support in _standing.values():
		var box := _sweep_support(target,dt)
		_sweep_region = _sweep_region.merge(box) if _sweep_boxes else box
		_sweep_boxes.append(box)
	_sweep_epoch = epoch
	_sweep_dt = dt
	return _sweep_region

func _air_risks(flying: Dictionary,mobile := PackedByteArray()) -> Dictionary:
	if not _detail_trace: return _scan_risks(flying,mobile)
	var mark := Time.get_ticks_usec()
	var found := _scan_risks(flying,mobile)
	tick_cost[26 if mobile else 27] += Time.get_ticks_usec()-mark
	return found

func _scan_risks(flying: Dictionary,mobile: PackedByteArray) -> Dictionary:
	var risk := {}
	if not flying: return risk
	var dt := 1./Engine.physics_ticks_per_second
	_air_query.resize(1)
	_air_query[0] = Vector3(-52,int(_fine_flight and _pair_sweep),0)
	_air_units.clear()
	var whole := AABB()
	for u: Unit in _standing:
		if not u.live: continue
		var node: FloorFrame.Support = _standing[u]
		var on_move := flying.has(u)
		# The other side of this pair already enters the two-way world
		# in this very transaction. Its own live collision mask requests
		# the manifold and _drain_pressure returns the frame reaction.
		if mobile and not on_move and mobile[u.level*strands+u.quadrant]: continue
		var bounds := _sweep_support(node,dt)
		_air_query.append(Vector3(u.level*strands+u.quadrant,int(on_move),int(node.below!=null and node.section>0.)))
		_air_query.append(bounds.position)
		_air_query.append(bounds.end)
		_air_units.append(u)
		if not on_move: continue
		if _ground_plane.has_volume() and bounds.intersects(_ground_plane): risk[u] = true
		whole = whole.merge(bounds) if whole.has_volume() else bounds
	# Include every supported neighbour. Independent sockets can meet
	# even when neither floor has yet had an ordinary Jolt callback.
	for other in peers:
		if not other.fixed: continue
		var shift: Vector3 = other.global_position-global_position
		if _sweep_reuse:
			var region: AABB = other._peer_region(dt)
			region.position += shift
			if not whole.intersects(region.grow(.001)): continue
			for local: AABB in other._sweep_boxes:
				var box := AABB(local.position+shift,local.size)
				if not whole.intersects(box): continue
				_air_query.append(Vector3(-1,0,0))
				_air_query.append(box.position)
				_air_query.append(box.end)
		else:
			for target: FloorFrame.Support in other._standing.values():
				var box := _sweep_support(target,dt)
				box.position += shift
				if not whole.intersects(box): continue
				_air_query.append(Vector3(-1,0,0))
				_air_query.append(box.position)
				_air_query.append(box.end)
	var result: PackedVector3Array = kernel.solve(_air_query)
	if result.is_empty() or result[0].x!=52.: return flying.duplicate()
	if result[0].y and _fine_flight:
		var escaped := false
		_air_query[0].z = int((_air_query.size()-1)/3)
		for k in _air_units.size():
			var unit := _air_units[k]
			# The grown carrier envelopes include fitted posts, folded
			# panels and detached leaves. Narrow-test every candidate on
			# both sides, never unrelated rows across the whole building.
			if not result[1+3*k].z and (_pair_sweep or flying.has(unit)): continue
			var box := _sweep_material(_standing[unit],dt)
			if _pair_sweep and result[1+3*k].z>0.:
				var lo := _air_query[2+3*k]
				var hi := _air_query[3+3*k]
				escaped = escaped or box.position.min(lo)!=lo or box.end.max(hi)!=hi
			_air_query[2+3*k] = box.position
			_air_query[3+3*k] = box.end
		# A newly released lip can briefly extend past the previous
		# draw envelope. Fall back to the full receiver pass for it.
		if escaped:
			for k in _air_units.size():
				if result[1+3*k].z or flying.has(_air_units[k]): continue
				var box := _sweep_material(_standing[_air_units[k]],dt)
				_air_query[2+3*k] = box.position
				_air_query[3+3*k] = box.end
		_air_query[0].y = 0.
		result = kernel.solve(_air_query)
		if result.is_empty() or result[0].x!=52.: return flying.duplicate()
	if result[0].y:
		for k in _air_units.size():
			if result[1+3*k].z>0.: risk[_air_units[k]] = true
		flight_guards += int(result[0].y)
	return risk

func _watch_air_rows() -> void:
	if not _flight_rows: return
	flight_steps += 1
	var risks := _air_risks(_flight_rows)
	for u: Unit in _flight_rows:
		var node: FloorFrame.Support = _standing.get(u)
		if not node: continue
		if risks.has(u) or node.contact_step>=Engine.get_physics_frames()-1 or node.demand>node.budget:
			_touching_rows[u] = true
			contact_transfers += 1
			_recheck_support = true

# Scratch entries live only until the fracture step consumes them.
# Callers keeping evaluate() results retain independent snapshots.
var _scratch_paths: Array[Bearing] = []
var _reuse_paths := "--allocate-paths" not in OS.get_cmdline_user_args()
var _check_equilibrium := "--check-equilibrium" in OS.get_cmdline_user_args()
var _retain_equilibrium := (_check_equilibrium or "--native-bearings" in OS.get_cmdline_user_args()) and "--explicit-bearings" not in OS.get_cmdline_user_args()
var _native_equilibrium := false
var _spatial_frame := false
var _equilibrium_samples := 0
var _equilibrium_errors := 0
func _net_support(height: int,reaction_only: bool,transient := false,after_handoff := false) -> Dictionary:
	var timer := Time.get_ticks_usec() if _detail_trace else 0
	var rows := height*strands
	if not _bearing_use: _bearing_use.resize(16*strands)
	var begin := 1+4*rows
	# Repeated overload checks can reuse static sections and seam
	# overlaps until an actual material edit, ownership change or tear.
	var layout_changed := _net_packet.size()!=begin+48*height or _net_height!=height
	var rebuild := not reaction_only or layout_changed or _net_owner_count!=fixed.units.size() or not domains.dirty.is_empty()
	# Dynamic reactions and steel adjacency are refreshed independently.
	# For a voxel edit only the changed floor and the floor bearing on it
	# lose their material rows. Transferring a pier invalidates its level
	# and the bearing footprint immediately above, even without a cut.
	var reuse_levels := _incremental_sections and not layout_changed and transient and rebuild
	var changed := 0
	if rebuild:
		_net_height = height
		_level_loss.resize(height)
		_net_members.resize(height)
		var owned := PackedInt32Array()
		owned.resize(height)
		for u in fixed.units:
			for id in u.ids: owned[u.level] |= 1 << (id&15)
		for l in height:
			if not reuse_levels or domains.dirty.has(l) or owned[l]!=_net_members[l] or (l>0 and owned[l-1]!=_net_members[l-1]):
				changed |= 1 << l
				_level_loss[l] = 0.
				_edited_levels += 1
			else: _reused_levels += 1
		_net_members = owned
		_net_packet.resize(begin+48*height)
		var code := (-53 if _free_above and _contact_front else -26) if _island_mode else -25
		_net_packet[0] = Vector3(code,height,_full_mass/(columns.size()-columns.count(null)))
		for l in height:
			if changed & (1<<l):
				for j in range(begin+16*l,begin+16*l+16): _net_packet[j] = Vector3(-1,0,0)
		_net_owner_count = fixed.units.size()
		domains.dirty.clear()
	# The second solve of a release transaction updates the remaining
	# structure before the next Jolt step. The contact-band sweep needs
	# only the surviving Unit identities. Keep the caller's pre-release
	# paths intact and skip constructing a second, discarded snapshot.
	var settle_only := after_handoff and transient and _contact_bands and not _audit_transfer and _handoff_paths.size()>=rows
	var paths: Array[Bearing] = []
	if settle_only:
		paths = _handoff_paths
	else:
		paths.resize(rows)
		if transient and _scratch_paths.size()<rows: _scratch_paths.resize(rows)
	for u in fixed.units:
		var k := u.level*strands+u.quadrant
		if not settle_only:
			var path: Bearing = _scratch_paths[k] if transient else null
			if not path:
				path = Bearing.new()
				if transient: _scratch_paths[k] = path
			else:
				path.polar = 1.
			path.unit = u
			paths[k] = path
		_net_packet[1+4*k] = Vector3(u.mass,_reactions.get(u,0.),_standing[u].demand)
		if balance_site:
			var arm: Vector3 = u.center-columns[u.ids[0]].pos
			_net_packet[3+4*k] = Vector3(arm.x,-81.,arm.z)
		if not rebuild: continue
		_net_packet[2+4*k] = Vector3.ZERO
		var retained := not (changed & (1<<u.level))
		if retained and not _cache_sections_checked: continue
		for id in u.ids:
			var area := link_area(id) if id<16 or _standing.has(unit_of[id-16]) else 0.
			var f := floors[id]
			var web := f.fraction if f.alive else 0.
			# Punching a support does not erase intact horizontal concrete.
			# The voxel rim and the strip state own slab connectivity.
			if _joint_cuts_plate and _socket_loss: web *= 1.-_socket_loss[id]
			if retained:
				_reuse_checks += 1
				var at := begin+16*height+2*id
				var x := Vector3(f.rim[0],f.rim[1],f.rim[2]) if f.rim else Vector3(65535,65535,65535)
				var z := float(f.rim[3]) if f.rim else 65535.
				if _net_packet[begin+id]!=Vector3(area,web,0.) or _net_packet[at]!=x or _net_packet[at+1].x!=z:
					push_error("Stale structural section %d"%id)
				continue
			_level_loss[u.level] += 1.-area
			_net_packet[begin+id] = Vector3(area,web,0.)
			var k_rim := begin+16*height+2*id
			if f.rim:
				_net_packet[k_rim] = Vector3(f.rim[0],f.rim[1],f.rim[2])
				_net_packet[k_rim+1] = Vector3(f.rim[3],.29,.29)
			else:
				_net_packet[k_rim] = Vector3(65535,65535,65535)
				_net_packet[k_rim+1] = Vector3(65535,.29,.29)
	if rebuild:
		for pair: Vector2i in domains.cut:
			if pair.x>=16*height: continue
			var r := begin+16*height+2*pair.x+1
			_net_packet[r][1 if pair.y-pair.x==1 else 2] = domains.cut[pair]
	if rebuild and _island_mode and _steel_paths:
		# The steel survives an open web. Never add its area to the
		# concrete cut or count it as a foundation. A slack strand can
		# extend freely under the suspended side's dynamic gravity.
		for bar in rods.links:
			if bar.failed or bar.strength<=0. or bar.a.level!=bar.b.level: continue
			if not _standing.has(bar.a) or not _standing.has(bar.b): continue
			var a := 2+4*(bar.a.level*strands+bar.a.quadrant)
			var b := 2+4*(bar.b.level*strands+bar.b.quadrant)
			_net_packet[a].x = int(_net_packet[a].x) | (1<<bar.b.quadrant)
			_net_packet[b].x = int(_net_packet[b].x) | (1<<bar.a.quadrant)
	if rebuild:
		for l in height: lost_support += _level_loss[l]
		_net_loss = lost_support
	else: lost_support = _net_loss
	var result: PackedVector3Array = kernel.solve(_net_packet)
	_native_equilibrium = _retain_equilibrium and _gravity==9.81 and int(result[0].z)==strands
	domains.batches += 1
	var starts := PackedInt32Array()
	for q in strands: starts.append(int(result[4+4*q].z))
	var mobile := PackedByteArray()
	if _island_mode: mobile.resize(rows)
	var overhang := 0
	for u in fixed.units:
		var k := u.level*strands+u.quadrant
		var i := 1+4*k
		var stats := result[i]
		var neutral := result[i+1]
		if _island_mode: mobile[k] = int(neutral.y)
		var offset := result[i+2]
		var load := result[i+3]
		var base: FloorFrame.Support = _standing[u]
		var carried := base.demand
		_bearing_use[k] = clampf((stats.y-carried)/maxf(.01,stats.x),0.,1.)
		base.section = stats.x/u.ids.size()
		base.budget = load.x
		base.axial_load = _gravity*load.y
		base.eccentric = offset.cross(Vector3.DOWN)*maxf(0.,base.axial_load)
		if not settle_only:
			var path := paths[k]
			path.area = stats.x
			path.demand = stats.y
			path.margin = stats.z
			if _island_mode: neutral.y = 0.
			path.neutral = neutral
			path.offset = offset
			if path.area<u.ids.size()-.001: path.polar = _polar(u,path.neutral,path.area)
			path.credit = base.budget-maxf(0.,path.area-path.demand+carried)
		if base.axial_load<0.:
			overhang += 1
			_strained = true
		if not base.eccentric.is_zero_approx(): _strained = true
	var moved := PackedInt32Array()
	var detached: Array[PackedInt32Array] = []
	for l in (0 if settle_only else height):
		for i in 16:
			var bits := int(result[begin+l*16+i].x)
			if not bits: break
			var status := result[begin+l*16+i]
			if not status.z: continue
			var cells := Domains.Graph._ids(l*16,bits)
			var partial := not bool(status.y)
			var alive := PackedInt32Array()
			for id in cells:
				if floors[id].alive or columns[id].alive: alive.append(id)
			if not alive: continue
			if partial and not moved: moved = alive
			elif alive.size()>1: detached.append(alive)
	var transfer := mobile
	if _detail_trace: tick_cost[18] += Time.get_ticks_usec()-timer
	if _island_mode and _free_span and _seat_bodies and _drive_seats:
		transfer = mobile.duplicate()
		_resolve_air_rows(transfer,paths,starts,height)
	peak_overhang = maxi(peak_overhang,overhang)
	var weakest := int(result[0].x)
	if weakest<0: return {}
	var weak := paths[weakest]
	worst = weak.unit.level
	reserve = result[0].y
	supports = result[1+4*weakest].x
	if settle_only: return {}
	return {"level":worst,"bay":weak.unit.quadrant,"margin":reserve,"area":supports,
		"offset":weak.offset,"stress":1.-reserve,"paths":paths,"starts":starts,"mobile":mobile,"transfer":transfer,"moved":moved,"detached":detached}

func evaluate(reaction_only := false,transient := false,after_handoff := false) -> Dictionary:
	_solved = _reactions.duplicate()
	_overloaded = false
	worst = -1
	reserve = 1.
	lost_support = 0.
	supports = 0.
	if not fixed:
		_flight_rows.clear()
		reserve = 0.
		return {}
	var height := fixed.hi+1
	if material_network: return _net_support(height,reaction_only,transient and _reuse_paths,after_handoff)
	var paths: Array[Bearing] = []
	if kernel and not _seat_samples: _seat_samples.resize(floors.size())
	paths.resize(height*strands)
	var starts := PackedInt32Array([height,height,height,height])
	var carried := PackedFloat32Array([0.,0.,0.,0.])
	var mean_mass := _full_mass/units.size()
	# The seven-storey tenement has lighter, more crowded piers than
	# the office, and carries infill absent from the low-rise kits.
	var floor_load := .24 if village and not kit else .14
	for u in fixed.units:
		var path := Bearing.new()
		path.unit = u
		paths[u.level*strands+u.quadrant] = path
		var center := Vector3.ZERO
		var neutral := Vector3.ZERO
		for id in u.ids:
			var area := link_area(id)
			if not village and id>=16 and not _standing.has(unit_of[id-16]): area = 0.
			if kernel: _seat_samples[id] = area
			var pos := columns[id].pos*Vector3(1,0,1)
			lost_support += 1.-area
			path.area += area
			neutral += pos*area
			center += pos
		center /= maxf(1.,u.ids.size())
		if path.area>.01:
			path.neutral = neutral/path.area
			path.offset = center-path.neutral
		if u.divided: _bearing_web(u,path,not village)
		if not village and path.area<u.ids.size()-.001:
			path.polar = _polar(u,path.neutral,path.area)
	# The mass above an exposed setback differs from that over a full
	# column of floors. Recompute it from the bays that actually remain.
	var weakest: Bearing
	for index in range(paths.size()-1,-1,-1):
		var path := paths[index]
		if not path: continue
		var u := path.unit
		var q := u.quadrant
		carried[q] += float(_reactions.get(u,0.))
		var eccentricity := path.offset.length()/(2.8 if village else 5.8)
		path.demand = minf(.86,.52*u.ids.size())+floor_load*carried[q]/mean_mass+.16*minf(1.,eccentricity)
		if not village and _standing.has(u):
			var state: FloorFrame.Support = _standing[u]
			state.section = path.area/maxf(1.,u.ids.size())
			# Change of the gravity couple when the pressure centroid
			# moves away from its original axis. Complete cuts release below.
			state.eccentric = path.offset.cross(Vector3.DOWN)*_gravity*(carried[q]+u.mass)
			path.demand += state.demand
			if not state.eccentric.is_zero_approx(): _strained = true
		carried[q] += u.mass
		# Only the capacity left over after carrying its own bay can
		# pass through a shared edge. A suspended bay lends nothing.
		path.credit = .245*clampf((path.area-path.demand)/maxf(.01,4.-path.demand),0.,1.)
	# Re-price the remaining edge capacity after a cut or load change.
	for tie in _ties:
		if not village: break
		var index := tie.neighbor.level*strands+tie.neighbor.quadrant
		if index>=paths.size() or not paths[index]: continue
		tie.share = clampf(_gravity*.5*paths[index].credit/(2.15*tie.demand),0.,1.)
	# Resolve all failing paths together. A failed bay withdraws its
	# credit at and above the break, including from the floor just cut.
	# Re-evaluate an entire damaged storey in material coordinates. A
	# partial failing domain can cross several batches. Only whole vertical
	# runs use the legacy cached stack handoff.
	var moved := PackedInt32Array()
	var solved_levels := {}
	var detached: Array[PackedInt32Array] = []
	if not village:
		for level: int in domains.dirty:
			if level>=height: continue
			var failed_mask := 0
			var groups: Array[PackedInt32Array] = []
			var margins := {}
			var batch := PackedVector3Array()
			if kernel:
				batch = domains.solve_plate(self,kernel,paths,level,_standing,_seat_samples)
				if batch[0].z==0. and batch[0].y==0.: continue
				failed_mask = int(batch[0].y)
				for n in int(batch[0].x):
					groups.append(Domains.Graph._ids(level*16,int(batch[12+n*4].x)))
			else:
				var result := domains.standing(self,paths,level)
				if not result.groups: continue
				groups = result.detach
				margins = result.margin
				for component in groups:
					for id in component: failed_mask |= 1<<(id&15)
			for component in groups:
				if component.size()>1: detached.append(component)
			solved_levels[level] = true
			for k in range(level*4,level*4+4):
				var path := paths[k]
				if not path: continue
				var u := path.unit
				var state: FloorFrame.Support = _standing[u]
				var pending := 0
				var live := 0
				var lowest := 1.
				for id in u.ids:
					if not floors[id].alive and not columns[id].alive: continue
					live += 1
					if failed_mask & (1<<(id&15)): pending += 1
					lowest = minf(lowest,batch[9+4*(id&15)].x if kernel else margins[id])
				# Aggregate demand is still measured at this elastic node.
				# Only its own residual material may carry vertical load.
				state.budget = maxf(0.,path.area-path.demand+state.demand)
				path.margin = lowest
				if pending==live:
					starts[u.quadrant] = mini(starts[u.quadrant],level)
				if pending>0 or live==0: path.margin = minf(-.0001,lowest)
				if path.margin<reserve:
					weakest = path
					reserve = path.margin
			for component in groups:
				if moved: break
				# A crack can surround all of one owner and part of the next.
				# Keep that region intact until the first owner's stack has
				# handed off. Splitting the partial side here would cut the
				# only sound ligament at exactly the old quadrant boundary.
				var delayed := false
				for id in component:
					if starts[unit_of[id].quadrant]==level:
						delayed = true
						break
				if delayed: continue
				for id in component:
					var owner := unit_of[id]
					if starts[owner.quadrant]<=level: continue
					if owner.ids.size()>1 and (floors[id].alive or columns[id].alive): moved.append(id)
				# Dead slabs with attached posts have no transferable web.
				if not moved:
					for id in component:
						var owner := unit_of[id]
						if not floors[id].alive and not columns[id].alive: continue
						if starts[owner.quadrant]>level and owner.ids.size()==1:
							starts[owner.quadrant] = level
	if kernel and not village:
		var graph := PackedVector3Array()
		graph.resize(3+paths.size()*4)
		graph[0] = Vector3(-10,reserve,0)
		graph[1] = Vector3(starts[0],starts[1],starts[2])
		graph[2].x = starts[3]
		for i in paths.size():
			var path := paths[i]
			var base := 3+i*4
			if not path:
				graph[base+1].z = -1
				continue
			var state: FloorFrame.Support = _standing[path.unit]
			graph[base] = Vector3(path.area,path.demand,path.credit)
			graph[base+1] = Vector3(path.edges.x,path.edges.y,float(not solved_levels.has(path.unit.level)))
			graph[base+2].x = state.demand
		graph = kernel.solve(graph)
		for i in 4: starts[i] = int(graph[1+i/3][i%3])
		for i in paths.size():
			var result := graph[6+i*4]
			if result.z<=0.: continue
			var path := paths[i]
			path.margin = result.x
			_standing[path.unit].budget = result.y
		if graph[0].x>=0.:
			weakest = paths[int(graph[0].x)]
			reserve = graph[0].y
	else:
		var changed := true
		while changed:
			changed = false
			for path in paths:
				if not path: continue
				var u := path.unit
				var q := u.quadrant
				if starts[q]<=u.level or solved_levels.has(u.level): continue
				var capacity := path.area
				for neighbor in [q^1,q^2]:
					var other := paths[u.level*strands+neighbor]
					if other and starts[neighbor]>u.level:
						var axis: int = (neighbor^q)-1
						capacity += other.credit*minf(path.edges[axis],other.edges[axis])
				# Plastic compression must start at the same residual capacity
				# as the support graph. Recompute on each pass so a departing
				# neighbour withdraws its share before the next physical step.
				if not village:
					var state: FloorFrame.Support = _standing.get(u)
					if state: state.budget = maxf(0.,capacity-path.demand+state.demand)
				path.margin = 1.-minf(3.,path.demand/maxf(.01,capacity))
				if path.margin<=0.:
					starts[q] = u.level
					changed = true
				if path.margin<reserve:
					weakest = path
					reserve = path.margin
	if not weakest: return {}
	worst = weakest.unit.level
	supports = weakest.area
	return {"level":worst,"bay":weakest.unit.quadrant,"margin":reserve,"area":supports,
		"offset":weakest.offset,"stress":1.-reserve,"paths":paths,"starts":starts,"moved":moved,"detached":detached}

func detonate(at: Vector3,n: Vector3,r: float,surface_load := false,through_saw := false) -> bool:
	if _task>=0: return false
	var loose := disturb(at,n,r)
	if not request_cut(at,r,null,1.,null,Vector3.ZERO,-1.,surface_load,through_saw):
		# Even a pile-only hit must return before its completion signal.
		# Callers await completed after an accepted detonation.
		if loose: _complete_loose.call_deferred()
		return loose
	_saw_stroke = through_saw
	_hit_source = at
	_hit_n = n
	max_request_ms = maxf(max_request_ms,(Time.get_ticks_usec()-start_usec)*.001)
	return true

func _complete_loose() -> void:
	completed.emit()

func impacts_pending() -> bool:
	return _task>=0 or front.running() or not (domains.strips.is_empty() and domains.fracture_jobs.is_empty() and _peeling.is_empty() and _balls.is_empty() and _strikes.is_empty() and _spalls.is_empty() and _edge_queue.is_empty())

func projectiles_pending() -> bool:
	return not _balls.is_empty() or (_strike!=null and _strike.kind=="projectile")

func projectile_hit(at: Vector3,normal: Vector3,radius: float,hit: Dictionary={}) -> bool:
	if not at.is_finite() or not normal.is_finite() or not is_finite(radius) or radius<=0.: return false
	if hit.get("pile",false): return disturb(at,normal,radius)
	var strike := Strike.new()
	strike.kind = "projectile"
	strike.bounce = int(hit.get("bounce",0))
	strike.shot = int(hit.get("shot",0))
	strike.speed = float(hit.get("speed",0.))
	strike.moving = hit.get("moving",false)
	strike.radius = radius
	strike.core_scale = hit.get("core_scale",1.)
	strike.point = at
	strike.normal = normal
	if hit.has("part") and hit.has("local"):
		strike.unit = unit_of[hit.part.cell]
		if _flight_rows.has(strike.unit): strike.moving = true
		strike.part = hit.part
		strike.rest = hit.get("rest_local",hit.part.rest_point(hit.local))
		strike.point = hit.local
		strike.normal = strike.unit.motion.basis.inverse()*normal
	if _task<0 and _balls.is_empty(): return _start_strike(strike)
	_balls.append(strike)
	return true

func _start_strike(strike: Strike) -> bool:
	if strike.lip_cell>=0 and not _resolve_lips(strike): return false
	if strike.unit and strike.unit.retired:
		if strike.kind=="projectile":
			return disturb(strike.unit.motion*strike.point,strike.unit.motion.basis*strike.normal,strike.radius)
		return false
	var pose := strike.unit.motion if strike.unit else Transform3D.IDENTITY
	if strike.part: strike.point = strike.part.deformed_point(strike.rest)
	# A ball can penetrate several touching members, but a contact chip
	# belongs to the receiving compound alone.
	if not request_cut(pose*strike.point,strike.radius,null if strike.kind=="projectile" else strike.unit,strike.core_scale,strike.lip,strike.lip_axis,strike.tear_grain): return false
	max_request_ms = maxf(max_request_ms,(Time.get_ticks_usec()-start_usec)*.001)
	_strike = strike
	_before_strike = removed
	_before_strike_volume = cut_volume
	_hit_source = blast_origin
	_hit_n = pose.basis*strike.normal
	return true

func _record_strike() -> void:
	var amount := removed-_before_strike
	if amount<=0: return
	if _strike.kind=="impact":
		secondary_cuts += 1
		if _strike.lip: edge_cuts += 1
	elif _strike.kind=="projectile":
		projectile_cuts += 1
		projectile_removed += amount
		projectile_volume += maxf(0.,cut_volume-_before_strike_volume)
		if _strike.bounce>0:
			projectile_rebound_cuts += 1
			rebound_shots[_strike.shot] = true
			projectile_rebound_removed += amount
	else:
		debris_cuts += 1
		debris_removed += amount
		if _strike.kind=="rubble": rubble_cuts += 1
		else: cluster_cuts += 1
		if _strike.moving: debris_moving_cuts += 1
		else: debris_fixed_cuts += 1
		var pose := _strike.unit.motion
		impact.emit(pose*_strike.point,pose.basis*_strike.normal,clampf(_strike.radius*.28,.17,.68))
	if _strike.external: incoming_removed += amount
	history.append({"event":_strike.kind+"_cut","point":str(blast_origin),"quantity":removed,
		"removed":amount,"speed":_strike.speed,"moving_target":_strike.moving,"bounce":_strike.bounce,"shot":_strike.shot,
		"level":worst+1,"area":supports,"lost":lost_support,"margin":reserve})

var _collected_tick := -1

func collect_block_contacts() -> void:
	if _collected_tick==Engine.get_physics_frames(): return
	var timer := Time.get_ticks_usec() if _detail_trace else 0
	_collected_tick = Engine.get_physics_frames()
	_collect_contacts()
	if _detail_trace: tick_cost[16] += Time.get_ticks_usec()-timer

func _collect_contacts() -> void:
	var trace := _observe_glazing
	var opened := Time.get_ticks_usec() if trace else 0
	var window_us := 0
	var pressure_us := 0
	var stamp := 0
	var points := 0
	# Drain before _step_fractures, even on worker frames and immediately
	# before a body can be split or remounted. No voxel reads here.
	if _seat_reactions: _begin_contacts()
	for g in clusters:
		if g!=fixed:
			for d in g.physical():
				if neighbors and d.body.wall_hits: neighbors.collect(d.body,false)
				if d.body.pressure:
					if trace:
						points += d.body.pressure.size()/3
						stamp = Time.get_ticks_usec()
					_drain_pressure(d.body)
					if trace: pressure_us += Time.get_ticks_usec()-stamp
				_capture_contact(d.body,false)
				if _curtain_contact and peers:
					if trace: stamp = Time.get_ticks_usec()
					_sweep_curtains(d,d.body)
					if trace: window_us += Time.get_ticks_usec()-stamp
	var decks_us := Time.get_ticks_usec()-opened if trace else 0
	for b: Body in debris.pool:
		if neighbors and b.wall_hits: neighbors.collect(b,true)
		if b.armed: _capture_contact(b,true)
	var landing := 0.
	var where := Vector3.ZERO
	for b: ContactBody in pile.read_impacts():
		if neighbors and b.wall_hits: neighbors.collect(b,true)
		if b.armed and b.strike_speed>0.: _capture_contact(b,true)
		if _ground_delay<=0. and b.contact and b.hit_at.y<.73 and b.contact_speed>landing:
			landing = b.contact_speed
			where = b.hit_at
	if landing>4.8:
		impact.emit(where,Vector3.UP,clampf(landing*.076,.51,.97))
		_ground_delay = .11
	if trace:
		var total := Time.get_ticks_usec()-opened
		if total>=50 or points or _window_pairs:
			print("CONTACT_COST site=",name," tick=",Engine.get_physics_frames()," total=",total," windows=",window_us,
				" loads=",pressure_us," decks=",decks_us," points=",points," rx_pairs=",_window_pairs," rx_rays=",_window_rays,
				" culled=",_pane_rejected," sender=",_sender_us," receiver=",_receiver_us," broad=",_prepare_us)
		_sender_us = 0
		_receiver_us = 0
		_prepare_us = 0
		_pane_rejected = 0
		_window_pairs = 0
		_window_rays = 0

static func fragment_bite(mass: float,speed: float,impulse: float) -> float:
	var transmitted := minf(mass*speed,impulse)
	return clampf(.11+.105*sqrt(maxf(0.,transmitted)),.14,.92)

func _capture_contact(b: ContactBody,small: bool) -> void:
	var speed := b.strike_speed
	if speed<=0.: return
	b.strike_speed = 0.
	if peers and not _owners.has(b.strike_id):
		var peer := _recipient(b.strike_id)
		if peer: peer._accept_strike(b,small,speed,true)
		return
	_accept_strike(b,small,speed,false)

func _accept_strike(b: ContactBody,small: bool,speed: float,external: bool) -> void:
	var target: Cluster = _owners.get(b.strike_id)
	var index := b.strike_shape+int(_tile_start.get(b.strike_id,0))
	if not target or b.strike_shape<0 or index>=target.shape_parts.size(): return
	if small:
		# Fragments spawned against a wall can overlap at birth. Require
		# flight, a meaningful normal velocity and one impact per launch.
		if speed<8. or b.launched_at.distance_squared_to(b.position)<1.44: return
		b.armed = false
		if b.collision_layer==2 and not neighbors: b.max_contacts_reported = 0
	elif target!=fixed:
		# Dynamic pairs can report both sides of the same contact. Keep
		# the striker with the greater incoming normal velocity.
		var other := target.body as Body
		if other.strike_id==b.get_instance_id() and other.strike_speed>0.:
			if other.strike_approach>b.strike_approach: return
			other.strike_speed = 0.
	var strike := Strike.new()
	strike.kind = "rubble" if small else "cluster"
	strike.speed = speed
	strike.unit = unit_of[target.shape_parts[index].cell]
	strike.moving = target!=fixed or _flight_rows.has(strike.unit)
	var pose := strike.unit.motion
	if target!=fixed:
		pose = target.body.transform.translated_local(-target.center)
	var inverse := pose.affine_inverse()
	var local_at := b.strike_at-global_position
	strike.point = inverse*local_at
	if external:
		strike.external = true
		incoming_hits += 1
		incoming_rubble += int(small)
		# Static proxies have no Jolt DOFs. Return only the normal impact
		# momentum to the incremental support. A free body already received
		# the reciprocal impulse from Jolt. Never kick it a second time.
		var impulse := minf(b.mass*speed,b.strike_impulse)
		incoming_impulse += impulse
		if target==fixed and _standing.has(strike.unit) and (small or not b.foreign_tiles.has(b.strike_id)):
			var seat: FloorFrame.Support = _standing[strike.unit]
			_sweep_epoch = -1
			seat.impulse_at(local_at,-b.strike_normal*impulse)
			# A loose chip spends most of its energy on the local cut.
			# Bound its contribution to global sway by J²/(2M) of the
			# receiving bay. Manifold loads from decks use closing work.
			var closing := minf(speed,impulse/maxf(1.,strike.unit.mass)) if small else speed
			_impact_socket(strike.unit,strike.point,inverse.basis*(-b.strike_normal),impulse,closing)
			_strained = true
	if not village:
		strike.part = target.shape_parts[index]
		strike.rest = strike.part.rest_point(strike.point)
	strike.normal = inverse.basis*b.strike_normal
	if small:
		# A fast splinter can break a pane but cannot take the same
		# bite out of a post as a slab. Bound contact impulse by the
		# incoming fragment momentum in case a manifold squeezes it.
		strike.radius = clampf(.32+speed*.047,.65,1.33)
		strike.core_scale = minf(1.,fragment_bite(b.mass,speed,b.strike_impulse)/strike.radius)
	else:
		strike.radius = clampf(.6+.063*sqrt(speed*minf(b.mass,80.)),1.1,2.4)
		if material_network:
			# The swept footprint breaks the cladding. Concrete loss is
			# volumetric: scale its radius by the cube root of the work
			# actually delivered through this manifold point. A glancing
			# touch cannot spend the whole deck's momentum on each pier.
			var available := speed*minf(b.mass,80.)
			var fraction := clampf(b.strike_impulse/available,0.,1.)
			strike.core_scale = pow(fraction,1./3.)
	_queue_strike(strike)

func _queue_strike(strike: Strike) -> void:
	# Coalesce neighbouring strikes and reserve a bounded amount of
	# fracture work per tick. Keep the most energetic points in a pileup.
	var weakest := 0
	for i in _strikes.size():
		var prior := _strikes[i]
		if prior.unit==strike.unit and prior.point.distance_to(strike.point)<prior.radius+strike.radius:
			if prior.radius<strike.radius: _strikes[i] = strike
			return
		if prior.radius<_strikes[weakest].radius: weakest = i
	if _strikes.size()<5: _strikes.append(strike)
	elif _strikes[weakest].radius<strike.radius: _strikes[weakest] = strike

# Use the compression point on the breaking interface, or the actual
# Jolt contact on impact. Damaged members retain their own rest frame.
func _mark_cover(u: Unit,p: Part) -> void:
	p.code.g += 1.
	if p.patch:
		p.patch.set_instance_shader_parameter("patch_id",Vector4(p.code.r,p.code.g,p.code.b,p.code.a))
	else:
		u.draw.multimesh.set_instance_custom_data(p.index,p.code)

func _spall_candidates(u: Unit,near: Vector3,radius: float,direct: bool) -> PackedVector3Array:
	if u.spall_table.size()!=2+3*u.parts.size(): _index_spall(u)
	u.spall_table[0] = Vector3(-37,radius,int(direct))
	u.spall_table[1] = near
	return kernel.solve(u.spall_table)

func _spall(g: Cluster,where: Vector3,w: float,level: int = -1) -> void:
	var near := g.pose.affine_inverse()*where
	var radius := 4.5+w*9.1
	var emitted := false
	for u in g.units:
		if level>=0 and absi(u.level-level)>1: continue
		near = u.motion.affine_inverse()*where
		if level<0 and not u.bounds.grow(radius).has_point(near): continue
		if _native_spall and kernel and not village:
			var direct := level<0 or u.level==level
			var events := _spall_candidates(u,near,radius,direct)
			if events.size()!=u.spall_table.size() or events[0].z!=37. or events[0].y>u.parts.size():
				push_error("Incompatible OfficeKernel cover packet. Rebuild native/build.ps1")
				_native_spall = false
			else:
				for i in range(1,1+int(events[0].y)):
					var row := events[i]
					var p := u.parts[int(row.x)]
					if not p.alive: continue
					if row.y==0.:
						if p.code.g<1.: _mark_cover(u,p)
					else:
						var hit := direct and row.z<1.15+w*(3.3 if p.material==Surface.GLASS else 1.85)
						_stress_skin(p,u,near,maxf(.24,w*row.y),hit)
				continue
		var changed := false
		for p in u.parts:
			if not p.alive: continue
			var distance := near.distance_to(near.clamp(p.bounds.position,p.bounds.end))
			var falloff := clampf(1.-distance/radius,0.,1.)
			if level>=0 and u.level!=level: falloff *= .72
			if falloff<=0.: continue
			var response := falloff*(1.84 if p.material==Surface.GLASS else (.36 if p.material==Surface.STEEL else .64))
			if p.role<2 or fposmod(float(p.id)*.61803398,.999)>response:
				# Keep the original variation in the fractional component.
				# Compressing a seam also marks surfaces that survived it.
				if falloff>.16 and p.code.g<1.: _mark_cover(u,p)
				continue
			if not village:
				# A rotating joint opens a local crack. Only a direct strike
				# or a dislodged anchor can eject an entire wall panel.
				# A near miss can craze glass but cannot remove an entire
				# strip several storeys from the actual contact.
				var radius_hit := 1.15+w*(3.3 if p.material==Surface.GLASS else 1.85)
				var hit := (level<0 or u.level==level) and distance<radius_hit
				_stress_skin(p,u,near,maxf(.24,w*falloff),hit)
				continue
			if p.masonry: _shed_bricks(g,u,p,w,where)
			hide_part(p)
			broken_panels += 1
			if p.material==Surface.GLASS: broken_glass += 1
			changed = true
			if not emitted and p.kind==2:
				var port := u.motion*p.pos
				material_break.emit(port,(port-g.body.position).normalized(),Surface.GLASS,maxf(w,.37))
				emitted = true
		if changed: u.weigh()
	if w>.32 and _grit<=0.:
		var out := where-g.body.position
		out.y = .55
		debris.burst(where,out.normalized(),w,g.prev_v)
		_grit = .093
	# In contracts an opened seam can crack cladding. Material loss inside
	# the frame is already handled by the receiving contact and slab web.
	if contract_front or (balance_site and level>=0): return
	if secondary_cuts+_spalls.size()<18 and (w>.52 or level>0) and _spalls.size()<2:
		# Buckling and self-chipping follow the breaking face. Otherwise
		# a stale world-space cut can hit an unrelated falling section.
		var strike := Strike.new()
		strike.kind = "impact"
		strike.point = near
		strike.radius = 1.35+w*1.92
		strike.moving = g!=fixed
		var closest := strike.radius*strike.radius
		for u in g.units:
			near = u.motion.affine_inverse()*where
			var d := near.distance_squared_to(near.clamp(u.bounds.position,u.bounds.end))
			if d<closest:
				closest = d
				strike.point = near
				strike.unit = u
		if strike.unit: _spalls.append(strike)

static func clearance_share(removed_fraction: float) -> float:
	# One third for dismantling the bay, two thirds for processing its
	# material. This is a contract rate, independent of floor and tool.
	return (1.+2.*clampf(removed_fraction,0.,1.))/3.

func _retire_unit(unit: Unit,credit := true) -> void:
	if _bond_contacts: _bond_contacts.edit(unit)
	_cache_valid = false
	for p in unit.folds: _folds.erase(p.cell)
	for leaf in unit.leaves: _hanging.erase(leaf)
	if _skin_fronts:
		for p in unit.parts:
			_skin_fronts.erase(p)
			_moving_skin.erase(p)
	unit.retired = true
	if _cross_joint.has(unit): _drop_crossing(unit)
	if _cross_upper.has(unit): _drop_crossing(_cross_upper[unit])
	unit.draw.visible = false
	if village:
		crushed_units += 1
		return
	# A completely carved unit bypasses _mount. Release its unused
	# disabled carrier as soon as the old tile has left the fixed body.
	if _prepared.has(unit):
		if _wired_below: _unwire(unit)
		var spare: Cluster = _prepared[unit]
		_prepared.erase(unit)
		spare.body.queue_free()
		_standing.erase(unit)
		_tile_shapes.erase(unit)
		_tile_poses.erase(unit)
		_ranges.erase(unit)
	_proxies.erase(unit)
	if unit.remnant: domains.live -= 1
	if not credit: return
	# One credit per original set of four, only after all its cells
	# have actually been destroyed. Transferring a cell pays nothing.
	for id in unit.ids:
		var group := id & ~5
		var mask := int(_removed_cells.get(group,0))
		var after := mask | (1<<((id&1)+((id>>1)&2)))
		if mask!=after:
			_unmeasured.erase(id)
			var span: Vector3 = floors[id].size
			retired_bay_area += span.x*span.z
			var rate := clearance_share(slab_removed.get(id,0.)) if individual_bays and not _legacy_invoice else 1.
			var prepaid: float = _cut_advances.get(id,0.)*2./3.
			cleared_bay_area += span.x*span.z*maxf(0.,rate-prepaid)
		_removed_cells[group] = after
		if after==_original_masks[group] and mask!=after: crushed_units += 1

# A completely carved floor cannot form a rigid bridge, even for one
# step. Empty units have already paid their cut value and leave no rubble.
func _spans(source: Array[Unit],limit := MAX_SPAN) -> Array[Cluster]:
	var groups: Array[Cluster] = []
	var span: Cluster
	for u in source:
		if u.live==0:
			_retire_unit(u)
			continue
		if not span or span.units.size()>=limit or span.units.back().level+1!=u.level:
			span = Cluster.new()
			groups.append(span)
		span.units.append(u)
	for g in groups: g.measure()
	return groups

# A follow-up strike can also cut all the way through a falling group.
# Preserve rigid point velocities on each side of a newly opened gap.
func _rebuild_moving(g: Cluster) -> void:
	for u in g.units:
		if u.live: continue
		if g.decks:
			var kept := {}
			# Detach all children from the obsolete span first. A mass
			# refit must not relink a neighbour retired in this pass.
			# _bind establishes only the surviving adjacencies below.
			for d in g.decks: _parents.erase(d)
			for d in g.decks:
				if d.units[0].live:
					kept[d.lo] = d
					if not is_equal_approx(d.mass,d.units[0].mass):
						_proxy_frames.erase(d.units[0])
						_rebuild(d)
				else:
					_forget_seam(d.units[0])
					_unmount(d)
			g.decks.clear()
			g.body = null
			_pending_seams.erase(g)
			clusters.erase(g)
			for span in _spans(g.units):
				clusters.append(span)
				for item in span.units: span.decks.append(kept[item.level])
				_forget_seam(span.units[0])
				_bind(span)
			return
		var body := g.body as Body
		var v := body.linear_velocity
		var w := body.angular_velocity
		var locked := _neighbors_of(g)
		_unmount(g)
		clusters.erase(g)
		for span in _spans(g.units):
			clusters.append(span)
			_mount(span,g.pose,v+w.cross(g.pose.basis*(span.center-g.center)),w)
		_reconnect(locked)
		return
	_rebuild(g)

# Sum the residual mass inside the impulse footprint and its first
# moment. A distant source is not a material point of the receiving body.
# The outer skin has a wider fracture radius than the mechanical load.
static func _distributed_kick(g: Cluster,source: Vector3,radius: float) -> Vector4:
	if g.mass<=0. or radius<=0.: return Vector4.ZERO
	var point := g.pose.affine_inverse()*source
	var inv_radius_sq := 1./(radius*radius)
	var moment := Vector3.ZERO
	var load := 0.
	for unit in g.units:
		for p in unit.parts:
			if not p.alive: continue
			if p.spans:
				var density := p.mass/p.bounds.get_volume()
				for span: AABB in p.spans:
					var center := p.deformed_point(p.pos+span.get_center())
					var weight := density*span.get_volume()*maxf(0.,1.-center.distance_squared_to(point)*inv_radius_sq)
					load += weight
					moment += (center-g.center)*weight
			else:
				var center := p.deformed_point(p.pos)
				var weight := p.mass*p.fraction*maxf(0.,1.-center.distance_squared_to(point)*inv_radius_sq)
				load += weight
				moment += (center-g.center)*weight
	if load<=0.: return Vector4.ZERO
	var arm := g.pose.basis*(moment/load)
	return Vector4(arm.x,arm.y,arm.z,load/g.mass)

func _complete(changed: Array[Cluster]) -> void:
	if _air_hit: _kick_air()
	if _struck_web: _load_struck_web()
	_saw_stroke = false
	var start := Time.get_ticks_usec()
	var state := evaluate() if fixed and fixed in changed else {}
	_last_evaluate_us = Time.get_ticks_usec()-start
	if state: _recheck_support = false
	# Read voxel occupancy only on the main thread after worker commit.
	for part: Part in _feet.keys():
		var foot: Foot = _feet[part]
		var area := part.section if foot.landing else link_area(part.cell)
		if area<foot.area:
			foot.law.capacity *= area/maxf(.001,foot.area)
			foot.area = area
			if area<=.01: foot.law.broken = true
	if _strike: _record_strike()
	else: history.append({"event":"cut","point":str(blast_origin),"quantity":removed,"level":worst+1,"area":supports,"lost":lost_support,"margin":reserve})
	for g in changed:
		if g==fixed:
			_redistribute(state)
		else:
			_rebuild_moving(g)
			if not g.body: continue
			if _strike and _strike.kind=="projectile":
				_transfer_ball_impulse(g)
			elif not _strike and g.units.size()>1 and blast_radius>2.0:
				var affected := g
				if g.decks:
					var distance := INF
					for d in g.decks:
						var length := d.body.position.distance_squared_to(_hit_source)
						if length<distance:
							distance = length
							affected = d
				var body: Body = affected.body
				var impulse := minf(affected.mass*2.,blast_radius*30.)
				if village:
					# A single carrier here can span several storeys. A nick to
					# cladding on one corner must not kick every other floor.
					var reaction := _distributed_kick(affected,_hit_source,blast_radius)
					if reaction.w<=0.: continue
					var arm := Vector3(reaction.x,reaction.y,reaction.z)
					body.apply_impulse(-_hit_n*impulse*reaction.w,arm)
					affected.work += blast_radius*.52*reaction.w
				else:
					body.apply_impulse(-_hit_n*impulse,_hit_source-body.position)
					if not contract_front: affected.work += blast_radius*.52
	last_work_ms = (Time.get_ticks_usec()-start_usec)*.001
	peak_cut_ms = maxf(peak_cut_ms,last_work_ms)
	peak_bodies = maxi(peak_bodies,dynamic_count())
	var direct := _strike==null
	_strike = null
	if direct: completed.emit()

# Commit the graph in one pass. Resident decks keep their space,
# collision RID and contact geometry across changes of authority. A bridge over a missing seat falls
# with the intact post, while a buckled post breaks into loose pieces.
func _redistribute(state: Dictionary={},settle := true) -> void:
	_sweep_epoch = -1
	if not fixed: return
	if not state: state = evaluate()
	if reserve>0.:
		if village: _rebuild(fixed)
		else: _refresh_tiles(fixed.units)
		return
	if not village and state.get("moved",PackedInt32Array()):
		# Residual support uses committed units, never collision proxies.
		# Stage the tile edits until the final owner set is known. A
		# recursive pass always publishes them before this tick returns.
		if _separate(state.moved,false,settle):
			_strained = true
			# Recompute the pressure on the newly exposed support before
			# announcing completion. Bound extra topology work per tick.
			_recheck_support = true
			if settle:
				var residual := evaluate()
				if residual and reserve<=0.: _redistribute(residual,false)
				else: _refresh_tiles(fixed.units)
			return
	# A negative local margin need not sever a vertical path. Do not
	# rebuild every unchanged tile and re-solve the very same graph.
	if material_network and Array(state.starts).min()>=fixed.hi+1:
		# A red section with no cut cannot consume the entire physics
		# step. Otherwise pending rubble strikes and tears starve forever.
		state.no_transfer = true
		for u in fixed.units:
			if u.tile_dirty:
				_refresh_tiles(fixed.units)
				break
		return
	if not village: _handoff_paths = state.paths
	var handoff_start := Time.get_ticks_usec()
	if not village: _transfer_frame = _edit_clock()
	var mount_total := 0
	var count_before := handoff_units
	var reused_before := same_rid
	var mode_before := mode_changes
	var driven_before := driven_handoffs
	var shapes_before := shape_reuse
	var patches_before := shape_patch
	var starts: PackedInt32Array = state.starts
	var paths: Array[Bearing] = state.paths
	var left: Array[Unit] = []
	var height := fixed.hi+1
	var mobile: PackedByteArray = state.get("transfer",state.get("mobile",PackedByteArray()))
	# Separated rows in one bay are separate transactions. Never include a
	# rooted floor in a moving cluster just because a lower neighbour failed.
	var heads := PackedInt32Array()
	if not mobile:
		mobile.resize(height*strands)
		for u in fixed.units:
			if u.level>=starts[u.quadrant]: mobile[u.level*strands+u.quadrant] = 1
	for u in fixed.units:
		if not mobile[u.level*strands+u.quadrant]: left.append(u)
	for q in strands:
		for level in range(starts[q],height):
			var k := level*strands+q
			if mobile[k] and (level==0 or not mobile[k-strands]): heads.append(k)
	# Snapshot the lower boundary before _mount retires the upper seat.
	# A live suspended connection cannot also be a ground reaction.
	var below_front: Array[Unit] = []
	if _contact_bands and not village:
		for head in heads:
			var link := paths[head]
			var upper := link.unit
			if upper.level==0 or link.area<=.01 or _crossings.has(upper): continue
			var support: FloorFrame.Support = _standing[upper]
			if not support.below: continue
			var lower := support.below.unit as Unit
			if not _flight_rows.has(lower) or lower.retired or lower.quadrant!=upper.quadrant: continue
			_add_crossing(upper,lower,link)
			below_front.append(upper)
	critical_level = worst
	critical_margin = reserve
	if not village and left:
		_handoff_mobile = mobile
		_refresh_tiles(left)
		_handoff_mobile = PackedByteArray()
	else:
		_unmount(fixed)
		fixed.units = left
		if left:
			fixed.measure()
			_mount(fixed,Transform3D.IDENTITY,Vector3.ZERO,Vector3.ZERO)
		else:
			clusters.erase(fixed)
			fixed = null
	# Build connections only after all the new bodies exist. Adjacent
	# moving bays still share their floor edges, including full releases.
	var released := {}
	var carriers := {}
	for head in heads:
		var q := head%strands
		@warning_ignore("integer_division")
		var bottom := head/strands
		var path := paths[head]
		var foot := path.unit
		if _log_loads and _standing.has(foot):
			var s: FloorFrame.Support = _standing[foot]
			print("UNSEAT tick=",Engine.get_physics_frames()," plot=",name," q=",q," level=",bottom," m=",path.margin," area=",path.area," budget=",s.budget," static=",path.demand-s.demand," incremental=",s.demand," crush=",s.crush," flex=",s.flexure," hit=",debris_fixed_cuts," force=",_reactions.get(foot,0.)," r=",s.offset," w=",s.spin)
		var seam := foot.bounds.get_center()
		seam.y = bottom*H+.3
		var arm := seam*Vector3(1,0,1)
		if not village:
			# A common unsupported edge has no fixed reaction. Do not
			# launch four quarters in opposite directions on a full loss.
			if material_network:
				var total := Vector3.ZERO
				var count := 0
				for i in strands:
					if not mobile[bottom*strands+i] and paths[bottom*strands+i]:
						total += paths[bottom*strands+i].unit.center
						count += 1
				if count: arm -= total*Vector3(1,0,1)/count
				else: arm = Vector3.ZERO
			else:
				if starts[q^1]<=bottom: arm.x = 0.
				if starts[q^2]<=bottom: arm.z = 0.
		var dir := (arm+path.offset).normalized()
		if state.bay==q: last_direction = dir
		for id in foot.ids:
			var p := columns[id]
			if not p.alive: continue
			var area := link_area(id)
			# With no seat the post travels with the floor. With a
			# surviving seat it carries load until its stroke is spent.
			if area>.01 or p.section>.05: continue
			_shed_post(p,foot.motion,Vector3.ZERO)
		foot.weigh()
		releases += 1
		if "--office-film" in OS.get_cmdline_user_args():
			print("SEAT q=",q," level=",bottom," area=",path.area," demand=",path.demand," extra=",_standing[foot].demand if not village else 0.)
		history.append({"event":"bay_release","bay":q,"level":bottom,"direction":str(dir),"area":path.area,"margin":path.margin})
		# Keep the contact order for every surviving section.
		var column: Array[Unit] = []
		for k in range(bottom,height):
			if not mobile[k*strands+q]: break
			var upper := paths[k*strands+q]
			if upper: column.append(upper.unit)
		for u in column: released[u] = bottom
		var stamp := Time.get_ticks_usec()
		_release_column(column,dir,seam,path,carriers)
		mount_total += Time.get_ticks_usec()-stamp
	if village:
		for u: Unit in released: _edge_ties(u,released,paths)
	else:
		_strained = true
		if _bond_contacts: _bond_contacts.handoff(released)
		for upper in below_front:
			var lower := _crossings[upper] as Unit
			_pair_crossing(_cross_joint[upper],_standing[lower].tile,carriers[upper])
		# The hanging end no longer follows a stale kinematic floor.
		# Keep the steel bridging each surviving socket across the new
		# moving/standing boundary until extension exhausts its travel.
		for u in left:
			var base: FloorFrame.Support = _standing[u]
			if not base.below or not released.has(base.below.unit): continue
			var lower := base.below.unit as Unit
			base.below = null
			if _contact_front and (_flight_rows.has(u) or (_spatial_frame and base.axial_load<0.)) and carriers.has(lower) and not lower.retired and lower.quadrant==u.quadrant and paths[u.level*strands+u.quadrant].area>.01:
				var joint := _add_crossing(u,lower,paths[u.level*strands+u.quadrant])
				# _unwire removed the old exception in _mount. Bind
				# the actual new endpoint before the first Jolt step.
				_pair_crossing(joint,carriers[lower],base.tile)
				continue
			for id in u.ids:
				if not released.has(unit_of[id-16]) or link_area(id)<=.01: continue
				var post := columns[id]
				var sole := post.pos-Vector3.UP*.5*post.size.y
				var slab := floors[id-16]
				rods.attach_bundle(unit_of[id-16],u,slab,post,Vector3(sole.x,slab.pos.y,sole.z),
						sole+Vector3.UP*.35,Vector3.RIGHT*.48,.75)
	evaluate(false,true,true)
	if not village:
		_handoff_paths = []
		if material_network and fixed and released: _recheck_support = true
		# A common loss surface can cut across the entire old batch
		# boundary. Retain its coherent concrete as ONE new moving body.
		for group: PackedInt32Array in state.get("detached",[]):
			var owners := {}
			var ok := true
			for id in group:
				var u := unit_of[id]
				if u.retired or not floors[id].alive or (not _standing.has(u) and released.get(u,-1)!=u.level):
					ok = false
					break
				owners[u] = int(owners.get(u,0))+1
			if not ok or owners.size()<2: continue
			var transferred := false
			for u: Unit in owners:
				if _standing.has(u):
					if owners[u]>=u.ids.size(): ok = false
				else: transferred = true
			if ok and transferred: _separate(group,true)
		var ms := (Time.get_ticks_usec()-handoff_start)*.001
		handoff_peak_ms = maxf(handoff_peak_ms,ms)
		handoff_mount_ms = maxf(handoff_mount_ms,mount_total*.001)
		if "--office-film" in OS.get_cmdline_user_args():
			print("HANDOFF frame=",Engine.get_process_frames()," units=",handoff_units-count_before," ms=",ms," columns_ms=",mount_total*.001," ready=",handoff_prepared," resident=",same_rid-reused_before," clean=",shape_reuse-shapes_before," patched=",shape_patch-patches_before," registered=",handoff_units-count_before-same_rid+reused_before," modes=",mode_changes-mode_before," driven=",driven_handoffs-driven_before," inherited=",inherited_pairs," exposed=",exposed_pairs," plot=",name," tick=",Engine.get_physics_frames()," airborne=",_flight_rows.size())

# The upper section hangs from intact floor edges until their relative
# movement exhausts the connection. No per-floor timers or animated poses.
class Tie:
	var row := -1
	var address := Vector3.ZERO
	var endpoints := Vector3.ZERO
	var reduced_mass := 0.
	var strip: FloorFrame.Strip
	var source: Unit
	var neighbor: Unit
	var local: Vector3
	var strength: float
	var strand := MaterialLink.Strand.new()
	var pullout := 0.
	var id: int
	var across: int
	var scale := 1.
	var share := 1.
	var demand := .1
	var grain := 0.
	var outer := false
	var rim_step := 0
var _ties: Array[Tie] = []
var torn_ties := 0
var peak_lag := 0.
var initial_span := 0

class Foot:
	var unit: Unit
	var support: Unit
	var seat_part: Part
	var sole: Vector3
	var anchor: Vector3
	var normal := Vector3.UP
	var law := MaterialLink.Compression.new()
	var hinge := MaterialLink.Hinge.new()
	var area := 0.
	var landing := false
	var transmitted := false

# Plastic state is keyed by the actual member so a remount or split
# does not restore the height or fracture budget of a yielding post.
var _feet := {}
var crushed_posts := 0
var compression_work := 0.
var hinge_work := 0.
var strand_work := 0.
var peak_shortening := 0.
var peak_set := 0.
var cracked_ties := 0
var contact_work := 0.

func _shed_post(p: Part,pose: Transform3D,velocity: Vector3) -> void:
	var fragments: Array[AABB] = p.shapes
	if not p.vox: fragments = [AABB(-p.size*.5,p.size)]
	for box in fragments:
		if box.get_volume()<=.004: continue
		var at := p.deformed_point(p.pos+box.get_center())
		var dim := box.size*Vector3(1,p.axial_scale(),1)
		pile.deposit(pose.translated_local(at),dim,pile.PIER,velocity,Vector3.ZERO,velocity.length(),p.id)
	hide_part(p)

func _seat(u: Unit,p: Part,area: float,unit_load: float) -> Foot:
	var foot := Foot.new()
	foot.unit = u
	foot.area = area
	foot.sole = p.pos-Vector3.UP*.5*p.size.y
	if u.remnant: foot.sole = p.frame*foot.sole
	foot.anchor = foot.sole
	foot.law.travel = p.size.y*(.074+.115*area)
	foot.law.capacity = unit_load*area
	foot.law.permanent = minf(p.shortening,foot.law.travel)
	_feet[p] = foot
	return foot

func _release_column(column: Array[Unit],dir: Vector3,seam: Vector3,path: Bearing,carriers: Dictionary) -> void:
	for g in _spans(column):
		clusters.append(g)
		initial_span = maxi(initial_span,g.units.size())
		if g.lo==path.unit.level and not _crossings.has(path.unit) and (not material_network or not _island_mode or (path.area>0. and path.demand>0.)):
			# A suspended post has no bearing. Recreating one against an
			# already falling neighbour would mint an enormous reaction
			# from the zero demand in the gravity packet.
			# Transfer the same seat areas used by evaluate() into a
			# distributed reaction, including its eccentric bending moment.
			var unit_load := g.mass*_gravity/maxf(path.demand,.01)
			if _spatial_frame and not village:
				# Contact ownership can cover one floor even when this
				# pier was carrying the reactions of many floors.
				var prior: FloorFrame.Support = _standing[path.unit]
				unit_load = maxf(g.mass*_gravity,prior.axial_load)/maxf(path.demand,.01)
			for id in path.unit.ids:
				if material_network and _island_mode and id>=16 and not _standing.has(unit_of[id-16]): continue
				var area := link_area(id)
				if area<=.01: continue
				var foot := _seat(path.unit,columns[id],area,unit_load)
				if id>=16:
					foot.support = unit_of[id-16]
					foot.seat_part = floors[id-16]
		_mount(g,Transform3D.IDENTITY,Vector3.ZERO,Vector3.ZERO,true)
		if not village:
			for d in g.physical():
				var u := d.units[0]
				var state: FloorFrame.Support = _standing[u]
				carriers[u] = d.body
				if state.impact_work>0.:
					# The impulse is already in prev_v. Only the matching
					# local damage history crosses the ownership boundary.
					if g.decks.size()>1:
						d.local_impact = state.impact_work
						d.impact_point = state.impact_at
						d.impact_normal = state.impact_axis
					else:
						g.work += state.impact_work
						g.shock_point = state.impact_at
						g.shock_normal = state.impact_axis
					state.impact_work = 0.
				_standing.erase(u)
				carry_velocity = maxf(carry_velocity,d.prev_v.length())
				carry_displacement = maxf(carry_displacement,state.offset.length())
		# Entering Jolt across a still-intact mixed joint is not itself
		# an impact. The material event belongs to the actual rupture.
		if g.lo==path.unit.level and not _crossings.has(path.unit):
			seam = g.pose*seam
			if not (contract_front or balance_site): _spall(g,seam,.58,g.lo)
			if not balance_site: impact.emit(seam,dir,.69)

var _gravity: float = ProjectSettings.get_setting("physics/3d/default_gravity",9.81)

func _react(g: Cluster,point: Vector3,force: Vector3,level: int) -> void:
	if not g or g==fixed or force.is_zero_approx(): return
	var b := g.body as Body
	var arm := point-b.position
	b.apply_force(force,arm)
	var moment := arm.cross(force)
	g.moment += moment
	if moment.length_squared()>g.peak_torque:
		g.peak_torque = moment.length_squared()
		g.peak_level = level

# Once a compressible end replaces its collision shape there is no
# corresponding Jolt contact callback. Deliver the first loaded contact
# to the same damage queue, in the receiving floor's material frame.
func _transmit(foot: Foot,g: Cluster,below: Cluster,at: Vector3,n: Vector3,reaction: float) -> void:
	var b := g.body as Body
	var v := b.linear_velocity+b.angular_velocity.cross(at-b.position)
	if below:
		var other := below.body as Body
		v -= other.linear_velocity+other.angular_velocity.cross(at-other.position)
	elif foot.support and _standing.has(foot.support):
		var support: FloorFrame.Support = _standing[foot.support]
		v -= support.speed_at(at)
	var closing := -v.dot(n)
	if closing<=3.25: return
	foot.transmitted = true
	var hit := Strike.new()
	hit.kind = "cluster"
	hit.speed = closing
	hit.moving = below!=null
	hit.unit = foot.support
	hit.point = foot.anchor
	hit.normal = foot.normal
	var share := minf(g.mass,reaction/_gravity)
	hit.radius = clampf(.6+.063*sqrt(closing*minf(share,80.)),.6,2.4)
	_queue_strike(hit)

# Removing the rigid toe also removes its Jolt friction constraint.
# Use the tangential point mass of BOTH participants. Cap friction by the
# instantaneous compressive reaction and by the impulse to arrest slip.
static func _friction(v: Vector3,normal: Vector3,inv_mass: float,limit: float,dt: float) -> Vector3:
	var slip := v.slide(normal)
	if inv_mass<=0. or dt<=0. or limit<=0.: return Vector3.ZERO
	return (-slip/(inv_mass*dt)).limit_length(limit)

func _toe_friction(foot: Foot,g: Cluster,below: Cluster,at: Vector3,n: Vector3,load: float,dt: float) -> Vector3:
	var a := g.body as Body
	var arm := at-a.position
	var v := a.linear_velocity+a.angular_velocity.cross(arm)
	var b := below.body as Body if below else null
	var lever := Vector3.ZERO
	if b:
		lever = at-b.position
		v -= b.linear_velocity+b.angular_velocity.cross(lever)
	elif foot.support and _standing.has(foot.support):
		v -= (_standing[foot.support] as FloorFrame.Support).speed_at(at)
	var tangent := v.slide(n).normalized()
	if tangent.is_zero_approx(): return Vector3.ZERO
	var spin := arm.cross(tangent)
	var inverse := 1./a.mass+spin.dot(a.get_inverse_inertia_tensor()*spin)
	if b:
		spin = lever.cross(tangent)
		inverse += 1./b.mass+spin.dot(b.get_inverse_inertia_tensor()*spin)
	elif foot.support:
		inverse += (1.+(at-foot.support.motion*foot.support.center).cross(tangent).length_squared()/18.)/maxf(1.,foot.support.mass)
	return _friction(v,n,inverse,load*materials.friction,dt)

func _step_feet(active: Dictionary,dt := 1./90.) -> void:
	var dirty := {}
	var forces := []
	for part: Part in _feet.keys():
		var foot: Foot = _feet[part]
		var g: Cluster = active.get(foot.unit)
		if not g or not part.alive:
			_feet.erase(part)
			continue
		var below: Cluster = active.get(foot.support) if foot.support else null
		var base := below.pose if below else (foot.support.motion if foot.support else Transform3D.IDENTITY)
		var n := base.basis*foot.normal
		var at := g.pose*foot.sole
		var anchor := base*foot.anchor
		var gap := anchor-at
		# A support can disappear, or an unloaded end can slide off.
		# Neither case shatters the post. Restore its collision geometry.
		var missing: bool = (foot.support and foot.support.retired) or (foot.seat_part and not foot.seat_part.alive)
		if missing or gap.slide(n).length()>part.size.x*.85 or gap.dot(n)< -.45:
			if _task<0:
				_feet.erase(part)
				shorten_post(part,foot.law.permanent)
				dirty[g] = true
			continue
		var before := foot.law.spent
		var reaction := foot.law.reaction(gap.dot(n))
		# A settled contact is a single episode. Re-arm only after
		# unloading and opening a real gap larger than the contact slop.
		if foot.landing and reaction<=0. and gap.dot(n)<foot.law.permanent-.005:
			foot.transmitted = false
		if foot.landing and foot.support and not foot.transmitted and reaction>0.:
			_transmit(foot,g,below,at,n,reaction)
		compression_work += foot.law.spent-before
		peak_shortening = maxf(peak_shortening,foot.law.shortening)
		shorten_post(part,foot.law.shortening)
		if foot.law.broken:
			# Defer topology only while the carve worker owns member data.
			if _task>=0: continue
			_feet.erase(part)
			var b := g.body as Body
			_shed_post(part,g.pose,b.linear_velocity+b.angular_velocity.cross(at-b.position))
			foot.unit.weigh()
			crushed_posts += 1
			dirty[g] = true
			continue
		if reaction<=0.: continue
		if not below and village: _receive(foot.support,n.y*reaction)
		var torque := Vector3.ZERO
		if not foot.landing:
			# Original connected ends resist bending during yield. A
			# fresh contact with the street cannot form a rigid joint.
			var axis := Vector3.UP.cross(base.basis.inverse()*g.pose.basis.y)
			var angle := atan2(axis.length(),n.dot(g.pose.basis.y))
			var previous := foot.hinge.spent
			var sound := 1.-foot.law.permanent/foot.law.travel
			torque = base.basis*foot.hinge.moment(axis.normalized()*angle,foot.law.capacity*H*sound,foot.area)
			hinge_work += foot.hinge.spent-previous
			peak_set = maxf(peak_set,foot.hinge.rest.length())
		var contact := n*reaction
		if balance_site and foot.landing:
			contact += _toe_friction(foot,g,below,at,n,reaction,dt)
		if not below and foot.support and _standing.has(foot.support):
			_standing[foot.support].load_at(at,-contact,-torque)
		forces.append([g,below,at,contact,foot.unit.level,torque])
	for g: Cluster in dirty:
		if not village and not g.units[0].live:
			_empty_pending = true
			continue
		_rebuild(g)
	# Replacing a Jolt body clears accumulated forces. Submit the pairs
	# to the final bodies once all centres of mass have been recomputed.
	for pair: Array in forces:
		_react(pair[0],pair[2],pair[3],pair[4])
		_react(pair[1],pair[2],-pair[3],pair[4]-1)
		var torque: Vector3 = pair[5]
		if not torque.is_zero_approx():
			(pair[0].body as Body).apply_torque(torque)
			pair[0].moment += torque
			if pair[1]:
				(pair[1].body as Body).apply_torque(-torque)
				pair[1].moment -= torque

func _edge_ties(u: Unit,released: Dictionary,paths: Array[Bearing]) -> void:
	var base: int = released[u]
	for id in u.ids:
		var slab := floors[id]
		if not slab or not slab.alive: continue
		for shift in [0,2]:
			var row := (id>>int(shift))&3
			if material_network:
				if row==3: continue
			elif row!=1 and row!=2: continue
			var across := id+(1<<int(shift)) if material_network else id^(3<<int(shift))
			var other := unit_of[across]
			if not other or other==u: continue
			if not material_network and released.has(other):
				if other.quadrant<u.quadrant: continue
			elif not material_network and (not fixed or other not in fixed.units): continue
			var seat := floors[across]
			if not seat or not seat.alive: continue
			var tie := Tie.new()
			tie.source = u
			tie.neighbor = other
			tie.local = (seat.pos+slab.pos)*.5
			tie.demand = maxf(.1,paths[base*strands+u.quadrant].demand)
			tie.id = id
			tie.across = across
			tie.scale = clampf((u.level-base)*.38,.12,1.)
			tie.outer = ((id>>(2-int(shift)))&3) in [0,3]
			tie.grain = fposmod(sin(float(id)*3.71+shift)*871.27,1.)
			if village:
				tie.scale *= .72+.49*tie.grain
			else:
				tie.strip = FloorFrame.Strip.new()
				tie.strip.direction = (slab.pos-seat.pos).normalized()
				tie.address = Vector3(u.level*strands+u.quadrant,other.level*strands+other.quadrant,id*2+int(shift==0))
				tie.endpoints = Vector3(id,across,1.+tie.grain if tie.outer else 0.)
				tie.scale = .93+.14*tie.grain
			tie.strength = minf(slab.fraction,seat.fraction)*tie.scale
			_ties.append(tie)

# The end of an outer plate joint meets TWO cladding strips. Crack the
# nearest windows even if one bay still has all its own supports. Use
# accumulated slip and bending at the edge, not absolute storey tilt.
var _legacy_rim_axis := "--legacy-rim-axis" in OS.get_cmdline_user_args()
var _old_pins := "--legacy-fold-axis" in OS.get_cmdline_user_args()
var _legacy_fold_axis := "--material-fold-axis" not in OS.get_cmdline_user_args()
var _rack_front := "--point-seals" not in OS.get_cmdline_user_args()
var _seal_tips := 0

func _rim_damage(tie: Tie,step: int,stroke := 0.) -> void:
	if step<=tie.rim_step: return
	tie.rim_step = step
	var axis := tie.strip.direction.abs().max_axis_index()
	for id: int in [tie.id,tie.across]:
		var u := unit_of[id]
		var strip: Strip = u.strips.get(id)
		if not strip or u.retired: continue
		var lip := tie.local
		if _legacy_rim_axis: lip[axis] = 0.
		# Resolve the tensile diagonal in the plane of the curtain.
		# A common rigid turn gives zero relative stroke. A slipping sill
		# changes which side of the seal and which storey corner unloads.
		var rake := 0.
		if _rack_front and strip.wall.held:
			var slip := floors[id].frame.basis.transposed()*strip.wall.anchor
			var side := 1. if id==tie.id else -1.
			var signed_slide := slip[axis]*H+stroke*side*tie.strip.direction[axis]
			rake = signed_slide/sqrt(signed_slide*signed_slide+.36)
		for part in strip.parts:
			if not part.alive or part.role!=2: continue
			var glass := part.material==Surface.GLASS
			if not glass and (step<2 or part.size.length()<1.5): continue
			var across := part.pos[axis]-lip[axis]
			var gap := maxf(0.,absf(across)-part.size[axis]*.5)
			# A tear between adjacent curtain wall frames unloads the seal
			# first. A crack across a pane can eject it. The next bay over
			# retains its support unless its own anchors also let go.
			var penetration := maxf(0.,rake*signf(across))
			if gap>maxf(1.85,penetration*H): continue
			var crossed := gap<.14 or strip.wall.damage>=2
			var grain := fposmod(.31*tie.grain+.69*fposmod(part.code.g,1.)+part.id*.382,1.)
			var source := part.pos
			source[axis] = lip[axis]
			source.y = lip.y-.85*grain
			if glass and penetration*H>gap and part.size[axis]>part.size[2-axis]:
				# The adjacent seal can crack while the pane is still held.
				# Spend no further voxel fracture work until anchor failure.
				# Seal strain marks the edge. Starting a second SkinDamage
				# here would pre-advance the panel's release clock and move
				# its impact origin before the anchor actually breaks.
				if part.code.a>=0. and not _skin_fronts.has(part):
					var face := signf(part.pos[2-axis])*(1. if axis==0 else -1.)
					if face*across<0.: part.code.b = -absf(part.code.b)
					part.code.a = -absf(part.code.a)
					_seal_tips += 1
					_skin_draw[part] = true
			if gap>1.85: continue
			var e := (.37*step+.22*grain)/(1.+.37*gap)
			if glass:
				var tip := part.size*.5
				tip[axis] *= signf(across)
				tip.y *= -.43-.56*grain
				if crossed: front.request(part,source-part.pos,tip,step)
				_stress_skin(part,u,source,e,step==3 and crossed and grain<.74)
			elif part.material==Surface.CONCRETE:
				_stress_skin(part,u,source,e*.72,step==3 and crossed and grain<.38)
			elif step==3:
				_stress_skin(part,u,source,e*.48,grain<.16)

func _resolve_lips(strike: Strike) -> bool:
	# Cell addresses outlive both carrier RIDs. Rebind just before a cut
	# so a split between enqueue and service cannot redirect the work.
	var a := strike.lip_cell
	var b := strike.opposite_cell
	if a<0 or b<0 or a>=unit_of.size() or b>=unit_of.size(): return false
	if not floors[a] or not floors[b] or not floors[a].alive or not floors[b].alive: return false
	strike.lip = unit_of[a]
	strike.unit = unit_of[b]
	return strike.lip!=null and strike.unit!=null and strike.lip!=strike.unit and not strike.lip.retired and not strike.unit.retired

func _tear(tie: Tie,speed: float,tip := 0.) -> void:
	if village: return
	var edge := Vector2i(mini(tie.id,tie.across),maxi(tie.id,tie.across))
	if not _edge_front and (_torn.has(tie.source) or _edge_queue.size()>=10): return
	if _torn.has(edge): return
	# A low-energy pull can release cleanly. Avoid chipping random
	# former neighbours on later ground impacts far from the building.
	var energy := speed*tie.strength
	var tearing := tie.pullout if not tie.strip else tie.strip.travel*tie.strength
	if material_network:
		# Slow sustained pull-out can break the cover too. Interior webs
		# need more plastic travel than exposed lips. Evaluate the actual
		# joint, not a random eligibility test tied to its original bay.
		tearing += tie.pullout*tie.strength
		if tearing<.36 or (energy<1.25 and tearing<.73): return
		if not tie.outer:
			# A covered internal seam needs an exposed crack front.
			# The web solver carries slip until a real rim reaches it.
			if absf(tip)<.2:
				if not floors[tie.id].rim and not floors[tie.across].rim: return
				if tearing<1.6+.42*tie.grain: return
	elif energy<1.25 or (not tie.outer and tie.grain<.91): return
	var hit := Strike.new()
	hit.lip = tie.source
	hit.lip_cell = tie.id
	hit.opposite_cell = tie.across
	hit.tear_grain = tie.grain
	hit.tear_work = tearing
	hit.kind = "impact"
	hit.unit = tie.neighbor
	hit.point = tie.local
	var axis := Vector3.AXIS_Z if absf(tie.local.x)<absf(tie.local.z) else Vector3.AXIS_X
	if material_network:
		axis = Vector3.AXIS_Z if absf(tie.strip.direction.x)>.5 else Vector3.AXIS_X
		hit.lip_axis[2-axis] = signf(tie.strip.direction[2-axis])
		var side := 1 if axis==Vector3.AXIS_Z else 3
		var left := floors[tie.id]
		var right := floors[tie.across]
		var rim := (65535 if not left.rim else left.rim[side]) & (65535 if not right.rim else right.rim[side^1])
		var centre := Domains.ligament(rim)
		var rake := signf(tie.local[axis])*(.15+.23*tie.grain) if tie.outer else (tie.grain-.5)*.52
		if tip!=0.:
			# The first failing end of a twisting strip guides the crack.
			# Keep the opposite part of the web available for anchorage.
			rake = lerpf(rake,signf(tip)*.36,absf(tip))
			hit.tear_grain = clampf(tie.grain+.23*tip,0.,1.)
		hit.point[axis] += clampf(centre+rake,-.44,.44)*left.size[axis]
	elif tie.outer:
		hit.point[axis] += signf(tie.local[axis])*(.64+tie.grain*1.87)
	# The energy available to tear out a lip is capped by plastic
	# work in this strand, not the velocity of a whole falling storey.
	# A strip carries only the lip of this slab. The tensile work
	# concentrates here; bending work is distributed along its span.
	hit.radius = clampf(.55+.78*sqrt(tearing),.55,2.05)
	if material_network:
		# Local splitting of the cover must not core the neighbouring pier.
		var cover := .56+.32*sqrt(tearing)
		hit.radius = minf(hit.radius,cover if tie.outer else .76*cover)
	hit.normal = Vector3.UP
	hit.core_scale = 1.12
	if not _edge_front:
		hit.lip_cell = -1
		hit.tear_grain = -1.
		_torn[tie.source] = true
		_edge_queue.append(hit)
		return
	_torn[edge] = true
	# Serve the highest-work remaining crack first. The finite set of
	# material edges bounds the backlog, not a per-carrier quota.
	var at := _edge_queue.size()
	while at>0 and _edge_queue[at-1].tear_work<hit.tear_work: at -= 1
	_edge_queue.insert(at,hit)

# A supported bay responds to bending and shear through its still-intact
# neighbours, even if none of its own columns has lost its seat.
func _frame_load(u: Unit,g: Cluster,at: Vector3,f: Vector3,t: Vector3) -> void:
	if g:
		# Accumulate the complete wrench about the body centre for this
		# physics step. Submit once per body instead of once per strip.
		g.frame_force += f
		g.frame_torque += (at-g.frame_center).cross(f)+t
	else:
		var node: FloorFrame.Support = _standing[u]
		node.load_at(at,f,t)

const NativeFrame = preload("res://office/native_frame.gd")
const BODY_STRIDE := 13
const EDGE_STRIDE := 14
var edge_start := 1+64*BODY_STRIDE
var kernel
var native_ticks := 0
var native_edges := 0
var native_peak := 0
var native_steel := 0
var native_damage := 0.
var patch_peak := 0.
var braced_folds := 0
var braced_peak := 0.

func _patch_response(u: Unit,row: int) -> void:
	var state := _edge_result[row+7]
	var rise := absf(state.y)
	patch_peak = maxf(patch_peak,rise)
	if rise<.08 or state.x<0.: return
	var id := int(state.x)
	if unit_of[id]!=u: return
	var p := floors[id]
	var arm := p.pos-u.center
	_load_panel(u,p,absf(arm.x)>absf(arm.z),state.y*(1.+state.z))
var _packet := PackedVector3Array()
var _edge_result := PackedVector3Array()
var _frame_ready := false

func _snapshot(u: Unit,pose: Transform3D,center: Vector3,v: Vector3,w: Vector3,deck: Cluster) -> void:
	var j := 1+BODY_STRIDE*(strands*u.level+u.quadrant)
	u.plate.pose = pose
	_packet[j] = pose.basis.x
	_packet[j+1] = pose.basis.y
	_packet[j+2] = pose.basis.z
	_packet[j+3] = pose.origin
	_packet[j+4] = center
	_packet[j+5] = v
	_packet[j+6] = w
	var mask := 15
	if u.ids.size()==1:
		mask = 1<<lanes[u.ids[0]]
	elif u.ids.size()!=4:
		mask = 0
		for id in u.ids: mask |= 1<<lanes[id]
	_packet[j+12] = Vector3(mask,u.mass,0)
	if deck:
		var inv := deck.frame_inertia
		_packet[j+7] = Vector3(deck.inverse_mass,float(deck.asleep),0.)
		_packet[j+8] = inv.x
		_packet[j+9] = inv.y
		_packet[j+10] = inv.z

func _seats(link: StoreyLink,u: Unit,lower: Unit) -> void:
	# Preserve corner indices even when a cell is peeled away.
	link.seats.fill(Vector3.ZERO)
	for id in u.ids:
		if unit_of[id-16]!=lower: continue
		var v := columns[id].pos-link.point
		v.y = link_area(id)
		link.seats[lanes[id]] = v

# A split in collision ownership is not a crack. Keep the very same
# vertical joint (including its plastic set) if the second deck later
# enters Jolt. Suppress only contact already handled by that joint.
func _unbind_crossing(link: StoreyLink) -> void:
	if link.released: return
	var a := instance_from_id(link.low) as PhysicsBody3D if link.low else null
	var b := instance_from_id(link.high) as PhysicsBody3D if link.high else null
	if is_instance_valid(a) and is_instance_valid(b):
		a.remove_collision_exception_with(b)
		b.remove_collision_exception_with(a)
	link.released = true

func _pair_crossing(link: StoreyLink,a: PhysicsBody3D,b: PhysicsBody3D) -> void:
	if link.low==a.get_instance_id() and link.high==b.get_instance_id(): return
	if not link.released:
		_unbind_crossing(link)
		a.add_collision_exception_with(b)
		b.add_collision_exception_with(a)
		link.released = false
	link.low = a.get_instance_id()
	link.high = b.get_instance_id()

func _add_crossing(upper: Unit,lower: Unit,socket: Bearing) -> StoreyLink:
	var joint := StoreyLink.new()
	joint.point = socket.neutral
	joint.point.y = upper.level*H
	joint.polar = socket.polar
	joint.area = socket.area/maxf(1.,upper.ids.size())
	_crossings[upper] = lower
	_cross_upper[lower] = upper
	_cross_joint[upper] = joint
	_cross_created += 1
	return joint

func _drop_crossing(u: Unit) -> void:
	_unbind_crossing(_cross_joint[u])
	_cross_upper.erase(_crossings[u])
	_crossings.erase(u)
	_cross_joint.erase(u)
	if _contact_bands:
		if not u.retired: _release_rails(u)
		_proxy_frames.erase(u)
		_visual_frames.erase(u)

func _bind_crossings(active: Dictionary) -> void:
	for u: Unit in _crossings.keys():
		var lower := _crossings[u] as Unit
		var link := _cross_joint[u] as StoreyLink
		if u.retired or lower.retired or not (active.has(lower) or _standing.has(lower)) or not (active.has(u) or _standing.has(u)):
			_drop_crossing(u)
			continue
		var a: PhysicsBody3D = active[lower].body if active.has(lower) else _standing[lower].tile
		var b: PhysicsBody3D = active[u].body if active.has(u) else _standing[u].tile
		_pair_crossing(link,a,b)
		_seats(link,u,lower)
		var total := 0.
		for v in link.seats: total += v.y
		link.area = total/maxf(1.,u.ids.size())
		if link.area<.01: _unbind_crossing(link)
		_cross_steps += 1

func _apply_socket_strain(link: StoreyLink,u: Unit) -> void:
	for id in u.ids:
		var contact := _edge_result[link.row+8+lanes[id]]
		if absf(contact.x)<.12 or not columns[id].alive: continue
		_load_panel(u,floors[id],contact.y>0.,contact.x*(1.+.42*contact.z))

func _consume_crossings(active: Dictionary) -> void:
	for u: Unit in _crossings.keys():
		var link := _cross_joint[u] as StoreyLink
		var work := link.work
		_receive_storey(link)
		flex_work += link.work-work
		max_fold = maxf(max_fold,rad_to_deg(link.bend))
		if _contact_bands and not link.released and (link.bend>.023 or link.shear>.14 or link.shortening>.13):
			_apply_socket_strain(link,u)
		if link.broken or _edge_result[link.row+12].z>0.: _unbind_crossing(link)
		if not link.broken and active.has(u) and not (balance_site and link.released):
			var lower := _crossings[u] as Unit
			if active.has(lower): _fit_interface(active[u],active[lower])
			else: _fit_lower_pose(active[u],lower.motion)
		if link.broken:
			var group: Cluster = active.get(_crossings[u],active.get(u))
			if group:
				_spall(group,link.at,.58,group.lo)
				impact.emit(link.at,group.pose.basis.y,.69)
			_cross_broken += 1
			_drop_crossing(u)
			_recheck_support = true

func _pack_lip(f: Part,j: int) -> void:
	var pose := f.frame
	_packet[j] = pose.basis.x
	_packet[j+1] = pose.basis.y
	_packet[j+2] = pose.basis.z
	_packet[j+3] = pose.origin
	var hinge: LocalFold = _folds.get(f.cell)
	if hinge:
		_packet[j+4] = hinge.pin
		_packet[j+5] = hinge.axis*hinge.omega

var _strip_rows := 0
var _strip_keys := PackedVector3Array()
var _section_cache := PackedVector3Array()
var _cache_valid := false
var _fitted_slabs: Array[Part] = []
var _intra_rim := OS.get_environment("CQ_INTRA_RIM")!="0"
var _intra_pending := true
var _intra_cuts := -1

func _cache_sections() -> void:
	# Material sections change only at a real edit or first fold. Store
	# them once, patch only the changing lip transforms in this packet.
	_section_cache.resize(512)
	_section_cache.fill(Vector3(-1,0,0))
	_fitted_slabs.clear()
	for id in floors.size():
		var f := floors[id]
		if not f or not f.alive or unit_of[id].retired: continue
		if f.fitted: _fitted_slabs.append(f)
		if f.rim:
			_section_cache[id*2] = Vector3(f.fraction,f.rim[0],f.rim[1])
			_section_cache[id*2+1] = Vector3(f.rim[2],f.rim[3],0)
		else:
			_section_cache[id*2] = Vector3(f.fraction,65535,65535)
			_section_cache[id*2+1] = Vector3(65535,65535,0)
	_cache_valid = true

func _commit_intra_rims() -> void:
	# Keep the last committed snapshot while a cut owns the voxel data.
	# A carrier can outlive its last external tie, so this publication
	# cannot depend on the strip packet still being present.
	if not _cache_valid or _intra_cuts!=domains.cut.size(): _intra_pending = true
	if not _intra_pending or _task>=0: return
	if not _cache_valid: _cache_sections()
	var rows := PackedVector3Array([Vector3(-56,0,0)])
	rows.append_array(_section_cache)
	for pair: Vector2i in domains.cut:
		rows.append(Vector3(pair.x,pair.y,domains.cut[pair]))
	kernel.solve(rows)
	_intra_cuts = domains.cut.size()
	_intra_pending = false

func _gather_strips() -> void:
	# Office edges are registered once, then only removed. Rebuild
	# addresses on removal. Material values always come from this step.
	var count := _ties.size()
	if _strip_keys.size()!=count:
		_strip_keys.resize(count)
		for i in count: _strip_keys[i] = Vector3(_ties[i].address.z,0,0)
	var src := _strip_rows+19*count
	_packet.resize(src)
	_packet.append_array(_strip_keys)
	if not _cache_valid: _cache_sections()
	_packet.append_array(_section_cache)
	# A fold already receiving strain may not yet have published a pose.
	# Tag it explicitly so small loads still enter the local hinge.
	for cell: int in _folds:
		_packet[src+count+2*cell+1].z = -1
	var end := src+count+512
	_packet.resize(end+6*_fitted_slabs.size())
	for f in _fitted_slabs:
		_packet[src+count+2*f.cell+1].z = end-src
		_pack_lip(f,end)
		end += 6

func _batch(dt: float,active: Dictionary,full: bool) -> void:
	_solve_packet(dt,active,full)
	_consume_packet(active,full)

# Only the per-building snapshot, material data and private kernel may
# be touched here. No node/RID queries, signals or server submissions.
func _write_seats(j: int,link: StoreyLink) -> void:
	for f in 4:
		_packet[j+3+f] = link.seats[f]
		if _spatial_frame: _packet[j+7+f].x = link.bruises[f]

func _solve_packet(dt: float,active: Dictionary,full: bool) -> void:
	_trace_section(-1)
	var nv := 0
	var nh := 0
	_packet.clear()
	_packet.resize(edge_start+EDGE_STRIDE*(_seams.size()+_crossings.size())+(19*_ties.size() if full else 0))
	for u: Unit in active:
		if u.remnant: continue
		var d: Cluster = active[u]
		_snapshot(u,d.pose,d.frame_center,d.frame_v,d.frame_spin,d)
	if full and fixed:
		# Stress is normalised by tributary seat mass, independent of Jolt grouping.
		var weight := _gravity*_full_mass/units.size()
		if material_network: weight = _gravity*_full_mass*4./(columns.size()-columns.count(null))
		for u in fixed.units:
			var node: FloorFrame.Support = _standing[u]
			_snapshot(u,node.pose,node.pivot+node.offset,node.velocity,node.spin,null)
			var index := 1+BODY_STRIDE*(strands*u.level+u.quadrant)
			_packet[index+8] = node.pivot
			_packet[index+10] = node.turn
			if _native_equilibrium:
				_packet[index+7] = Vector3(u.mass,-1,-1)
				_packet[index+11] = Vector3(node.crush,0,weight)
			else:
				_packet[index+7] = Vector3(u.mass,node.section,-1)
				_packet[index+9] = node.eccentric
				_packet[index+11] = Vector3(node.crush,node.budget,weight)
				_packet[index+12].z = node.axial_load
		if _native_equilibrium and _check_equilibrium:
			var probe := _packet.slice(0,edge_start)
			probe[0] = Vector3(-59,0,0)
			var resolved: PackedVector3Array = kernel.solve(probe)
			for u in fixed.units:
				var seat: FloorFrame.Support = _standing[u]
				var slot := strands*u.level+u.quadrant
				var row := 1+BODY_STRIDE*slot
				var actual := Vector3(resolved[row+7].y,resolved[row+11].y,resolved[row+12].z)
				var expected := Vector3(seat.section,seat.budget,seat.axial_load)
				_equilibrium_samples += 1
				if actual!=expected or resolved[row+9]!=seat.eccentric or resolved[0].x!=59.:
					if _equilibrium_errors<2:
						push_error("Equilibrium slot %d: %s vs %s, moment %s vs %s, mask %s"%[slot,actual,expected,resolved[row+9],seat.eccentric,probe[row+12].x])
					_equilibrium_errors += 1
	var j := edge_start
	for g in clusters:
		for i in range(1,g.decks.size()):
			var a := g.decks[i-1].units[0]
			var u := g.decks[i].units[0]
			var link: StoreyLink = _seams[u]
			if link.broken: continue
			link.row = j
			_packet[j] = Vector3(a.level*strands+a.quadrant,u.level*strands+u.quadrant,0)
			_packet[j+1] = link.point
			_packet[j+2] = Vector3(link.area,link.polar,link.impact_loss)
			_write_seats(j,link)
			nv += 1
			j += EDGE_STRIDE
	if full:
		for u: Unit in _crossings:
			var a := _crossings[u] as Unit
			var link := _cross_joint[u] as StoreyLink
			link.row = j
			_packet[j] = Vector3(a.level*strands+a.quadrant,u.level*strands+u.quadrant,0)
			_packet[j+1] = link.point
			_packet[j+2] = Vector3(link.area,link.polar,link.impact_loss)
			_write_seats(j,link)
			nv += 1
			j += EDGE_STRIDE
	_strip_rows = j
	if _intra_rim and full and material_network: _commit_intra_rims()
	var gather := full and material_network and not _ties.is_empty()
	if gather:
		nh = _ties.size()
		_gather_strips()
		j = _packet.size()
	elif full:
		for tie in _ties:
			var left := floors[tie.id]
			var right := floors[tie.across]
			if not left.alive or not right.alive or tie.source.retired or tie.neighbor.retired:
				tie.row = -1
				if material_network:
					_packet[j].x = -513
					j += 19
					nh += 1
				continue
			var coverage := 65535
			if left.rim or right.rim:
				var side := (0 if absf(tie.strip.direction.x)>.5 else 2)+int(tie.id<tie.across)
				coverage = (65535 if not left.rim else left.rim[side]) & (65535 if not right.rim else right.rim[side^1])
				if coverage!=65535: reroutes += 1
			tie.row = j
			_packet[j] = Vector3(-1.-tie.address.z,left.fraction,right.fraction)
			_packet[j+1] = Vector3(coverage,int(left.fitted)+2*int(right.fitted),0)
			if left.fitted: _pack_lip(left,j+5)
			if right.fitted: _pack_lip(right,j+11)
			j += 19
			nh += 1
	_packet.resize(j)
	_packet[0] = Vector3(dt,-1-nv if gather else nv,-nh)
	_trace_section(8)
	var started := Time.get_ticks_usec()
	_edge_result = kernel.solve(_packet)
	if gather: reroutes += int(_edge_result[_strip_rows+19*nh].x)
	native_peak = maxi(native_peak,Time.get_ticks_usec()-started)
	_trace_section(9)
	native_ticks += 1
	native_edges += nv+nh

func _consume_packet(active: Dictionary,full: bool) -> void:
	_trace_section(-1)
	var j := 0
	for u: Unit in active:
		if u.remnant: continue
		var d: Cluster = active[u]
		j = 1+BODY_STRIDE*(strands*u.level+u.quadrant)
		if full:
			_patch_response(u,j)
			d.frame_force += _edge_result[j+11]
			d.frame_torque += _edge_result[j+12]
		else:
			d.body.apply_central_force(_edge_result[j+11])
			d.body.apply_torque(_edge_result[j+12])
	if full and fixed:
		for u in fixed.units:
			var node: FloorFrame.Support = _standing[u]
			j = 1+BODY_STRIDE*(strands*u.level+u.quadrant)
			_patch_response(u,j)
			var reaction := _edge_result[j+8]
			node.bearing = reaction.x
			node.flexure = reaction.y
			node.closure = reaction.z
			node.crush = _edge_result[j+9].x
			node.demand = _edge_result[j+9].y
			# The material kernel returns socket openings in the original
			# post lanes. Retain the scalar fallback for older extensions.
			var field := _edge_result[j+6]
			var separate := field.z == -3612.
			var shear := field.y if separate else _edge_result[j+9].z
			if shear>0. and material_network:
				if not _socket_loss: _socket_loss.resize(columns.size())
				for id in u.ids:
					var lane: int = lanes[id]
					var local_loss := (field.x if lane==3 else _edge_result[j+10][lane]) if separate else shear
					if local_loss<=_socket_loss[id]: continue
					_socket_loss[id] = local_loss
					_recheck_support = true
					domains.change(id)
			if node.demand>node.budget: _overloaded = true
			node.force += _edge_result[j+11]
			node.moment += _edge_result[j+12]
	_trace_section(10)

func _receive_storey(link: StoreyLink) -> void:
	if link.broken: return
	var j := link.row
	var e := _edge_result[j]
	link.shortening = e.x
	link.shear = e.y
	link.bend = e.z
	e = _edge_result[j+1]
	link.work = e.x
	link.hinge.spent = e.y
	link.hinge.travel = e.z
	e = _edge_result[j+2]
	link.torsion = e.x
	link.demand = e.y
	link.broken = e.z>0.
	link.at = _edge_result[j+3]
	link.hinge.rest = _edge_result[j+4]
	e = _edge_result[j+5]
	link.speed = e.x
	link.axial_set = e.y
	link.slip_travel = e.z
	link.slip_set = _edge_result[j+6]
	link.hinge.broken = _edge_result[j+12].x>0.
	# Compression is irreversible work inside a storey as well as at
	# a landing foot. The packet carries the increment, never the total.
	compression_work += _edge_result[j+12].y
	peak_shortening = maxf(peak_shortening,link.shortening)
	native_damage = maxf(native_damage,_edge_result[j+7].z)

# The moving and supported poses must be sampled after the support
# integrator. One call builds all plate gradients and proxy dirty flags.
var _field_packet := PackedVector3Array()
func _net_field() -> void:
	var count := strands*16
	if not _field_packet:
		_field_packet.resize(1+count*30)
		_field_packet[0] = Vector3(-22,0,0)
	for u in units:
		if u.retired: continue
		var i := 1+4*(u.level*strands+u.quadrant)
		var pose := u.plate.pose
		_field_packet[i] = pose.basis.x
		_field_packet[i+1] = pose.basis.y
		_field_packet[i+2] = pose.basis.z
		_field_packet[i+3] = pose.origin
	var result: PackedVector3Array = kernel.solve(_field_packet)
	var live := false
	for u in units:
		if u.retired: continue
		var plate := u.plate
		var i := 1+4*count+26*(u.level*strands+u.quadrant)
		var state := result[i]
		plate.accumulated += state.z
		if plate.accumulated>.04 or plate.active!=(state.y>.0001):
			plate.accumulated = 0.
			u.flex_revision += 1
		plate.margin = state.y
		plate.active = state.y>.0001
		if not plate.active: continue
		plate.grid = result.slice(i+1,i+26)
		live = true
		if plate.margin>u.plate_bound:
			u.plate_bound = plate.margin+.15
			_sweep_epoch = -1
			u.envelope = u.envelope.merge(u.bounds.grow(u.plate_bound))
			u.draw.multimesh.custom_aabb = u.envelope
	if live or _field_live: _field_dirty = true
	_field_live = live

func _finish_native_field() -> void:
	if material_network:
		_net_field()
		return
	if not _field_packet:
		_field_packet.resize(1+64*(4+13))
		_field_packet[0] = Vector3(-4,0,0)
	for u in units:
		if u.retired: continue
		var i := 1+4*(u.level*strands+u.quadrant)
		var pose := u.plate.pose
		_field_packet[i] = pose.basis.x
		_field_packet[i+1] = pose.basis.y
		_field_packet[i+2] = pose.basis.z
		_field_packet[i+3] = pose.origin
	var result: PackedVector3Array = kernel.solve(_field_packet)
	var live := false
	for u in units:
		if u.retired: continue
		var p := u.plate
		var j := 257+13*(u.level*strands+u.quadrant)
		var state := result[j]
		var bits := int(state.x)
		if state.z>0.: u.flex_revision += 1
		if not bits and not p.active and p.edge==Vector2.ZERO and p.rim==Vector2.ZERO: continue
		p.edge = Vector2(bits&1,(bits>>1)&1)
		p.rim = Vector2((bits>>2)&1,(bits>>3)&1)
		p.margin = state.y
		p.active = state.y>0.
		if p.active:
			p.dx = Transform3D(Basis(result[j+1],result[j+2],result[j+3]),result[j+4])
			p.dz = Transform3D(Basis(result[j+5],result[j+6],result[j+7]),result[j+8])
			p.corner = Transform3D(Basis(result[j+9],result[j+10],result[j+11]),result[j+12])
			live = true
		else:
			p.dx = Plate.ZERO
			p.dz = Plate.ZERO
			p.corner = Plate.ZERO
		if p.margin>u.plate_bound:
			u.plate_bound = p.margin+.15
			_sweep_epoch = -1
			u.envelope = u.envelope.merge(u.bounds.grow(u.plate_bound))
			u.draw.multimesh.custom_aabb = u.envelope
	if live or _field_live: _field_dirty = true
	_field_live = live

var _flight := -1
var _packed := false
var _frame_active := {}
var parallel_ticks := 0
var worker_wait_us := 0

func _prepare_frame(dt: float) -> Dictionary:
	_profile_tick = Time.get_ticks_usec()
	_overloaded = false
	var active := {}
	for g in clusters:
		if g==fixed: continue
		for d in g.physical(): active[d.units[0]] = d
	if _feet: _step_feet(active,dt)
	if _crossings: _bind_crossings(active)
	_sample_tick(6)
	for d: Cluster in active.values():
		d.sample_body()
	return active

func needs_frame() -> bool:
	return material_network and kernel!=null and (_strained or not _feet.is_empty())

func _run_frame(dt: float) -> void:
	_solve_packet(dt,_frame_active,true)
	_consume_packet(_frame_active,true)

func _begin_worker(dt: float,dispatch: bool) -> void:
	var timer := Time.get_ticks_usec() if _detail_trace else 0
	_reactions.clear()
	_frame_active = _prepare_frame(dt)
	if _detail_trace: tick_cost[17] += Time.get_ticks_usec()-timer
	if dispatch:
		_flight = WorkerThreadPool.add_task(_run_frame.bind(dt),true,"Office frame")
		parallel_ticks += 1
	else:
		_run_frame(dt)
	_packed = true

func join_frame() -> void:
	if _flight<0: return
	var stamp := Time.get_ticks_usec()
	WorkerThreadPool.wait_for_task_completion(_flight)
	worker_wait_us += Time.get_ticks_usec()-stamp
	_flight = -1

func _step_frame(dt: float,pending_jolt := false) -> void:
	if not _strained and _feet.is_empty() and not _packed: return
	var start := Time.get_ticks_usec()
	var scheduled := _packed
	var active := _frame_active if scheduled else _prepare_frame(dt)
	_frame_active = {}
	_packed = false
	if not kernel and (_ties or _frame_was_active): begin_flex()
	_trace_section(-1)
	if kernel:
		if not scheduled: _batch(dt,active,true)
		_frame_ready = true
		if _crossings: _consume_crossings(active)

	var event_list := material_network and kernel!=null and not _ties.is_empty()
	var cursor := _ties.size()-1
	if event_list:
		cursor = int(_edge_result[_strip_rows+15].x)
		strand_work += _edge_result[_strip_rows+15].y
		var peaks := _edge_result[0]
		beam_shear = maxf(beam_shear,peaks.y)
		beam_bend = maxf(beam_bend,rad_to_deg(peaks.x))
		domains.peak_torque = maxf(domains.peak_torque,peaks.z)
	while cursor>=0:
		var i := cursor
		cursor = int(_edge_result[_strip_rows+19*i+16].x) if event_list else i-1
		var tie := _ties[i]
		var a := tie.source
		var b := tie.neighbor
		var left := floors[tie.id]
		var right := floors[tie.across]
		if a.retired or b.retired or not left.alive or not right.alive:
			if _bond_contacts: _bond_contacts.open(tie.id,tie.across)
			_ties.remove_at(i)
			continue
		var plate := tie.strip
		var speed: float
		var gap_squared: float
		var crack_tip := 0.
		var remaining_steel := 1.
		var supported := false
		var at: Vector3
		if kernel:
			var j := _strip_rows+19*i if material_network else tie.row
			if j<0 or _edge_result[j+18].x<0.: continue
			var e := _edge_result[j]
			var work := _edge_result[j+10]
			if _spatial_frame: crack_tip = _edge_result[j+16].y
			if material_network: remaining_steel -= _edge_result[j+16].z
			tie.strength = _edge_result[j+18].x
			tie.reduced_mass = _edge_result[j+18].y
			beam_shear = maxf(beam_shear,e.y)
			beam_bend = maxf(beam_bend,rad_to_deg(e.x))
			domains.peak_torque = maxf(domains.peak_torque,work.z)
			var status := _edge_result[j+2]
			if status.x==0. and status.y==0.: continue
			if _bond_contacts and (not plate.cracked or status.y>0.): _bond_contacts.open(tie.id,tie.across)
			plate.cracked = status.x>0.
			plate.broken = status.y>0.
			if tie.outer: rods.expose_strip(tie,remaining_steel)
			plate.travel = e.z
			if material_network: tie.pullout = _edge_result[j+1].x
			strand_work += work.x
			if work.y>0.: cracked_ties += 1
			if plate.cracked:
				var lip := _edge_result[j+9]
				if tie.outer and lip.z>tie.rim_step: _rim_damage(tie,int(lip.z),lip.x-lip.y)
				if tie.outer or lip.x!=0. or lip.y!=0.:
					var along_x := absf(tie.strip.direction.x)>.5
					var side := plate.direction.x if along_x else plate.direction.z
					_load_panel(a,left,along_x,lip.x,-side)
					_load_panel(b,right,along_x,lip.y,side)
			if not plate.broken and (e.z<=1. or status.z>=.29): continue
			supported = _standing.has(a) or _standing.has(b)
			gap_squared = status.z
			speed = _edge_result[j+1].z
		else:
			var g: Cluster = active.get(a)
			var h: Cluster = active.get(b)
			var base_a: FloorFrame.Support = _standing.get(a)
			var base_b: FloorFrame.Support = _standing.get(b)
			if (not g and not base_a) or (not h and not base_b): continue
			var pa := g.pose if g else base_a.pose
			var pb := h.pose if h else base_b.pose
			var was_cracked := plate.cracked
			var old := plate.spent
			var mass := a.mass*b.mass/maxf(1.,a.mass+b.mass)
			supported = base_a!=null or base_b!=null
			# Move the line of action to the centre of the actual surviving
			# ligament. A cracked corner can now twist the whole storey.
			var load_point := tie.local
			var continuity := 1.
			if left.rim or right.rim:
				var along_z := absf(tie.strip.direction.x)>.5
				var side := (0 if along_z else 2)+int(tie.id<tie.across)
				continuity = Web.overlap(left.rim,right.rim,side)
				var coverage := (65535 if not left.rim else left.rim[side]) & (65535 if not right.rim else right.rim[side^1])
				if coverage and coverage!=65535:
					var toward := 2 if along_z else 0
					load_point[toward] += Domains.ligament(coverage)*left.size[toward]
			var line := pa*(left.frame*load_point)
			var far := pb*(right.frame*load_point)
			at = (line+far)*.5
			var wa := base_a.spin if not g else g.frame_spin
			var wb := base_b.spin if not h else h.frame_spin
			var va := base_a.speed_at(at) if not g else g.frame_v+wa.cross(at-g.frame_center)
			var vb := base_b.speed_at(at) if not h else h.frame_v+wb.cross(at-h.frame_center)
			tie.strength = minf(left.fraction,right.fraction)*tie.scale
			if continuity<1.:
				reroutes += 1
				tie.strength *= continuity
			if left.fitted and _folds.has(left.cell):
				var hinge: LocalFold = _folds[left.cell]
				va += pa.basis*hinge.speed_at(tie.local)
				wa += pa.basis*hinge.axis*hinge.omega
			if right.fitted and _folds.has(right.cell):
				var hinge: LocalFold = _folds[right.cell]
				vb += pb.basis*hinge.speed_at(tie.local)
				wb += pb.basis*hinge.axis*hinge.omega
			plate.solve(pa.basis*left.frame.basis,pb.basis*right.frame.basis,line-far,va-vb,wa-wb,mass,tie.strength,dt)
			gap_squared = line.distance_squared_to(far)
			speed = (va-vb).length()
			if tie.outer and plate.cracked:
				var slip := (plate.travel+plate.bend*H+plate.neck)*(.78+.47*tie.grain)
				if slip>.095 or plate.broken:
					_rim_damage(tie,3 if plate.broken or slip>1.32 else (2 if slip>.43 else 1))
				var rise := .5*(pa.basis.y+pb.basis.y).dot(pb*tie.local-pa*tie.local)
				# The stroke is shared by the lips. Material variation on the
				# loaded edge changes the split of compliance along the strip.
				var share := .38+.24*tie.grain
				# Both sides receive the bending stroke, including the lip
				# still tied to its foundation. Share compliance with the seat.
				var along_x := absf(tie.strip.direction.x)>.5
				if g:
					_load_panel(a,left,along_x,rise*share*(1. if g else .39+.37*tie.grain),-plate.direction.x if along_x else -plate.direction.z)
				if h:
					_load_panel(b,right,along_x,-rise*(1.-share)*(1. if h else .76-.37*tie.grain),plate.direction.x if along_x else plate.direction.z)
			strand_work += plate.spent-old
			tie.pullout = plate.spent/maxf(1.,mass)
			if plate.cracked and not was_cracked: cracked_ties += 1
			if not plate.broken:
				beam_shear = maxf(beam_shear,plate.shear)
				beam_bend = maxf(beam_bend,rad_to_deg(plate.bend))
				domains.peak_torque = maxf(domains.peak_torque,absf((at-pa*a.center).cross(plate.force).dot(pa.basis.y)))
				_frame_load(a,g,at,plate.force,plate.torque)
				_frame_load(b,h,at,-plate.force,-plate.torque)
				flex_edge(a,b,pa,pb,1.,int(tie.outer))
		# The common strip can still carry tension while its two flanks
		# yield. Shear work on both sides drives a through-crack before
		# the remaining concrete neck parts. Re-check before committing.
		# _open_strip splits multi-cell carriers only. Enqueuing a
		# single-cell tie every tick used to starve every pending fold.
		if a.ids.size()>1 and b.ids.size()>1 and (not supported or (_flight_rows.has(a) and _flight_rows.has(b))) and not plate.broken and plate.travel>1. and gap_squared<.29:
			var fa: LocalFold = _folds.get(left.cell)
			var fb: LocalFold = _folds.get(right.cell)
			if fa and fb and fa.crack_step and fb.crack_step and absf(fa.angle)+absf(fb.angle)>.105:
				domains.strips[tie] = true
		if plate.broken:
			if _observe_edges:
				print("SEAM_LOSS plot=",name," tick=",Engine.get_physics_frames()," level=",a.level,
					" first=",tie.id," second=",tie.across," travel=",plate.travel," strength=",tie.strength)
			domains.sever(tie.id,tie.across)
			if supported: _recheck_support = true
			_ties.remove_at(i)
			torn_ties += 1
			# Broken concrete cannot push across an open seam; steel still pulls.
			var edge := plate.direction.cross(Vector3.UP)
			var root := tie.local+edge*(tie.grain-.5)*2.25
			if crack_tip!=0.:
				var along := edge.abs().max_axis_index()
				root[along] -= crack_tip*.24*left.size[along]
			var strength := .57+.41*tie.grain
			if tie.outer:
				# Resolve the outer share near the free edge, so the rods
				# visible under a torn window also carry its eccentric pull.
				var outward := edge*signf(edge.dot(tie.local))
				var rim := tie.local+outward*(.5*absf(left.size.dot(edge))-.49-.25*tie.grain)
				rods.attach_bundle(a,b,left,right,rim+plate.direction*.43,rim-plate.direction*.43,
						edge,strength,.37*remaining_steel)
			rods.attach_bundle(a,b,left,right,root+plate.direction*.43,root-plate.direction*.43,
					edge,strength,remaining_steel*(.63 if tie.outer else 1.))
			_tear(tie,speed,crack_tip)
			continue
	_trace_section(11)
	if rods.links:
		var count := rods.links.size()
		var broken := rods.ruptured
		rods.step(self,active,dt)
		if fixed and material_network and _steel_paths and _island_mode and (rods.ruptured!=broken or count!=rods.links.size()):
			_recheck_support = true
	if _hanging: _swing(dt,active)
	_trace_section(12)
	for d: Cluster in active.values():
		var body := d.body as Body
		if d.frame_force!=Vector3.ZERO:
			body.apply_central_force(d.frame_force)
			d.frame_force = Vector3.ZERO
		if d.frame_torque!=Vector3.ZERO:
			body.apply_torque(d.frame_torque)
			d.frame_torque = Vector3.ZERO
	if fixed:
		_step_supported(dt)
		if pending_jolt and _single_step: _release_dt = dt
		if active: load_updates += 1
	_trace_section(13)
	_sample_tick(7)
	if _ties or _frame_was_active:
		if kernel: _finish_native_field()
		else: end_flex()
		_frame_was_active = not _ties.is_empty()
	_trace_section(14)
	var stream_fits := _batch_fits and _seat_bodies and _seat_reactions and kernel!=null and not _copy_boxes
	if stream_fits: _fit_writes.append(Vector3(-55,0,0))
	for u: Unit in active:
		if _proxies.get(u,0)!=u.flex_revision: _sync_proxy(u,active[u],null,kernel!=null)
	if fixed:
		for u in fixed.units:
			var node: FloorFrame.Support = _standing[u]
			if _seat_reactions:
				if _native_drive and not stream_fits and _separate_drive and node.resident and (node.tile as Body).custom_integrator and kernel.drive_support(node.tile.get_instance_id(),node.pose,node.proxy,node.mount_origin,dt)>=0:
					node.proxy = node.pose
				else:
					_sync_seat(node,fixed.body.position,dt,_separate_drive,_fit_writes)
			elif (node.proxy*node.pivot).distance_squared_to(node.pivot+node.offset)>.0004 or (node.proxy.basis.y-node.pose.basis.y).length_squared()>.000004:
				node.tile.transform = node.pose.translated_local(node.pivot).translated(-fixed.body.position)
				node.proxy = node.pose
			if _proxies.get(u,0)!=u.flex_revision: _sync_proxy(u,fixed,node,kernel!=null)
	if stream_fits:
		_commit_proxy_stream()
		_fit_writes.clear()
	_trace_section(15)
	beam_peak_ms = maxf(beam_peak_ms,(Time.get_ticks_usec()-start)*.001)

var _supported_moving := false
var _native_drive := "--script-drive" not in OS.get_cmdline_user_args()
var _fit_writes := PackedVector3Array()
var _fit_targets: Array[Unit] = []

static func _write_seat_pose(writes: PackedVector3Array,body: PhysicsBody3D,pose: Transform3D) -> void:
	if not writes:
		body.transform = pose
		return
	writes.append(Vector3(-2,0,0))
	writes.append(_id_parts(body.get_instance_id()))
	writes.append(pose.basis.x)
	writes.append(pose.basis.y)
	writes.append(pose.basis.z)
	writes.append(pose.origin)

# A skipped target step creates a false velocity spike on the next
# one. Compare the whole basis: rotation about Y leaves basis.y intact.
static func _sync_seat(node: FloorFrame.Support,origin: Vector3,dt := 1./90.,split_error := true,writes := PackedVector3Array()) -> void:
	if node.resident and (node.tile as Body).custom_integrator:
		var body := node.tile as Body
		# Velocity drive over the next integration interval. Include the
		# offset from pivot to compound COM, even when the bay is rotating.
		var current := body.transform
		var next := node.pose.translated_local(node.mount_origin)
		if node.proxy==node.pose and body.linear_velocity==Vector3.ZERO and body.angular_velocity==Vector3.ZERO and current.is_equal_approx(next): return
		if split_error:
			var previous := node.proxy.translated_local(node.mount_origin)
			# A TOI stop or a recook can leave the sensor behind the
			# supported geometry. Never convert a missed displacement
			# into impact speed. Resume from the last accepted pose.
			if current.origin.distance_squared_to(previous.origin)>.000009:
				_write_seat_pose(writes,body,previous)
				current = previous
		var velocity := (next.origin-current.origin)/dt
		var q := (next.basis * current.basis.transposed()).get_rotation_quaternion()
		var vector := Vector3(q.x,q.y,q.z)
		var sine := vector.length()
		# Match the integrated rotation rather than its chord. The
		# small-angle limit remains well conditioned at a zero turn.
		var gain := 2.*atan2(sine,absf(q.w))/sine if sine>.0001 else 2.
		var spin := vector*((gain if q.w>=0. else -gain)/dt)
		if writes:
			writes.append(Vector3(-1,0,0))
			writes.append(_id_parts(body.get_instance_id()))
			writes.append(velocity)
			writes.append(spin)
		else:
			body.linear_velocity = velocity
			body.angular_velocity = spin
		node.proxy = node.pose
		return
	if node.proxy==node.pose: return
	_write_seat_pose(writes,node.tile,node.pose.translated_local(node.mount_origin) if node.resident else node.pose.translated_local(node.pivot).translated(-origin))
	node.proxy = node.pose

var hanging_seats := 0
var _native_ground := -1 if "--script-ground" not in OS.get_cmdline_user_args() else 0
var native_ground_contacts := 0
var _native_corners := "--script-corners" not in OS.get_cmdline_user_args() and _native_ground!=0
var native_corner_queries := 0
class GroundCorners:
	var spans: Array[AABB]
	var rest := PackedVector3Array()
	func _init(p: Part) -> void:
		spans = p.spans
		rest.resize(16*spans.size())
		var j := 0
		for box in spans:
			for i in 8:
				rest[j] = p.pos+box.get_endpoint(i)
				j += 2
var _ground_corners: Dictionary[Part,GroundCorners] = {}

# A cut replaces the entire span array. Only material corners are cached.
# Pose, strain, contact boundaries and rubble height are sampled every step.
func _project_corners(p: Part,pose: Transform3D,top: float) -> PackedVector3Array:
	var cache: GroundCorners = _ground_corners.get(p)
	if not cache or not is_same(cache.spans,p.spans):
		cache = GroundCorners.new(p)
		_ground_corners[p] = cache
	var grid := p.plate!=null and p.plate.active
	var frame := p.frame
	var lo := _ground_plane.position
	var hi := _ground_plane.end
	var height := Vector3(lo.x,top,lo.z)
	var loss := p.loss()
	var member := Vector3(p.pos.y,loss,p.size.y)
	var query := PackedVector3Array([Vector3(-68,int(grid),int(p.fitted)),
		pose.basis.x,pose.basis.y,pose.basis.z,pose.origin,
		frame.basis.x,frame.basis.y,frame.basis.z,frame.origin,
		member,height,Vector3(hi.x,top-height.y,hi.z),Vector3(loss-member.y,0,0)])
	if grid: query.append_array(p.plate.grid)
	query.append_array(cache.rest)
	var result: PackedVector3Array = kernel.solve(query)
	if result.size()!=query.size() or result[0].x!=68.:
		_native_corners = false
		return PackedVector3Array()
	native_corner_queries += 1
	return result

var _seat_ray := PhysicsRayQueryParameters3D.create(Vector3.ZERO,Vector3.DOWN,8)

# Only settled fragments publish layer 8. Sweep from the incoming side
# of the free end. A pile's bounding height alone cannot stop a floor.
func _rubble_height(pt: Vector3,node: FloorFrame.Support) -> float:
	var point := to_global(pt)
	if pile._coverage and global_basis==Basis.IDENTITY:
		var key := PileStore.Coverage.cell(point)
		if point.y>.001+float(pile._coverage.heights.get(key,-INF)): return -INF
	var depth := maxf(.025,-node.speed_at(pt).y*get_physics_process_delta_time()+.01)
	if pile._coverage and global_basis==Basis.IDENTITY and not pile._coverage.crosses(point,depth): return -INF
	_seat_ray.from = to_global(pt+Vector3.UP*depth)
	_seat_ray.to = to_global(pt+Vector3.DOWN*.001)
	var hit := get_world_3d().direct_space_state.intersect_ray(_seat_ray)
	if hit and hit.collider is PileStore.Piece and hit.collider.settled and hit.normal.y>.76:
		hanging_seats += 1
		return to_local(hit.position).y
	return -INF

func _ground_hanging(node: FloorFrame.Support) -> void:
	var u := node.unit
	if not _ground_plane.has_volume() or u.level==0: return
	if node.below and node.axial_load>=0.: return
	var ground := _ground_plane.end.y
	var top := maxf(ground,pile._parked_top) if recover_bays else ground
	var envelope := node.pose*u.envelope
	if envelope.position.y>top+.001: return
	if recover_bays and pile._coverage and global_basis==Basis.IDENTITY:
		var y: float = pile._coverage.highest(global_transform*envelope)-global_position.y
		top = maxf(ground,minf(top,y))
		if envelope.position.y>top+.001: return
	# A grid interpolation is a convex combination. Its most negative
	# projected sample is a conservative bound for every deformed span,
	# including corners inherited from an earlier tear.
	var drop := 0.
	var grid := u.plate.active and not u.plate.grid.is_empty()
	if grid:
		var up := node.pose.basis.transposed().y
		for delta in u.plate.grid: drop = minf(drop,up.dot(delta))
	var points := PackedVector3Array()
	var levels := PackedFloat32Array()
	var plane_lo := _ground_plane.position
	var plane_hi := _ground_plane.end
	for id in u.ids:
		for p: Part in [floors[id],columns[id]]:
			if not p.alive or _feet.has(p): continue
			# Seated posts transfer load to the floor below. Only a free
			# end or the actual slab can generate a new ground constraint.
			if p.role==0 and node.below and link_area(id)>.01: continue
			var world := node.pose*p.frame if p.fitted else node.pose
			var rigid := not p.plate or not p.plate.active
			var bounded := grid and p.plate==u.plate
			if rigid:
				if (world*p.visible_bounds()).position.y>top+.001: continue
			elif bounded and (world*p.bounds).position.y+drop>top+.001: continue
			# Adjacent voxel spans share corners. Reuse the query only for
			# this part and pose. Replay coincident contacts in source order
			# so every solver sweep retains the same constraints and weights.
			var shared := p.vox!=null and p.spans.size()>=4
			var samples: Dictionary[Vector3,int] = {}
			if shared and _native_corners and kernel and (rigid or (bounded and p.plate.grid.size()==25)):
				var rows := _project_corners(p,node.pose,top)
				if rows:
					var first := int(rows[0].z)
					for j in range(first,first+int(rows[0].y)*2,2):
						var local := rows[j]
						var point := rows[j+1]
						var seat := ground
						if point.y>ground+.001:
							var previous: int = samples.get(local,-2)
							if previous==-1: continue
							if previous>=0:
								seat = levels[previous]
								hanging_seats += 1
							else:
								seat = _rubble_height(point,node)
								samples[local] = -1 if seat==-INF else levels.size()
								if seat==-INF: continue
						levels.append(seat)
						points.append(local)
					continue
			for box: AABB in p.spans if p.vox else [AABB(-.5*p.size,p.size)]:
				if p.vox and (rigid or bounded):
					var span := p.deformed_span(box) if rigid and p.loss()!=0. else box
					span.position += p.pos
					if (world*span).position.y+(0. if rigid else drop)>top+.003: continue
				for i in 8:
					var rest := p.pos+box.get_endpoint(i)
					if shared:
						if samples.has(rest):
							var saved := samples[rest]
							if saved==0: continue
							if saved<0: hanging_seats += 1
							points.append(points[absi(saved)-1])
							levels.append(levels[absi(saved)-1])
							continue
						samples[rest] = 0
					var x := p.deformed_point(rest)
					var pt := node.pose*x
					if pt.y>top+.001: continue
					if pt.x<plane_lo.x or pt.x>plane_hi.x or pt.z<plane_lo.z or pt.z>plane_hi.z: continue
					var seat := ground if pt.y<=ground+.001 else _rubble_height(pt,node)
					if seat==-INF: continue
					levels.append(seat)
					points.append(x)
					if shared: samples[rest] = points.size() if pt.y<=ground+.001 else -points.size()
	if points:
		if _native_ground<0 and kernel:
			var probe: PackedVector3Array = kernel.solve(PackedVector3Array([Vector3(-67,0,0)]))
			_native_ground = int(probe.size()==1 and probe[0]==Vector3(67,1,0))
		if _native_ground==1 and node.ground_contact_native(kernel,points,ground,materials.friction,levels):
			native_ground_contacts += 1
		else:
			node.ground_contact(points,ground,materials.friction,levels)
		ground_contacts += 1

var _trace_rows := "--cell-trace" in OS.get_cmdline_user_args()
var _trace_tick := 0

func _trace_motion() -> void:
	_trace_tick += 1
	if _trace_tick%21!=1: return
	var e := 0.
	var largest := 0.
	var peak: FloorFrame.Support
	var free := 0
	var m := 0.
	var p := Vector3.ZERO
	for u: Unit in fixed.units:
		var node: FloorFrame.Support = _standing[u]
		var speed := node.velocity.length_squared()+18.*node.spin.length_squared()
		e += u.mass*speed
		m += u.mass
		p += u.mass*node.velocity
		if node.axial_load<0.: free += 1
		if speed>largest:
			largest = speed
			peak = node
	if peak:
		print("ROW ",_trace_tick," ",fixed.units.size()," ",free," ",sqrt(e/m)," ",p/m," ",peak.unit.ids," ",peak.offset," ",peak.velocity," ",peak.spin," ",peak.turn," ",peak.axial_load," ",peak.section," ",peak.budget)

func _step_supported(dt: float) -> void:
	if _trace_rows and fixed: _trace_motion()
	_sweep_epoch = -1
	# Gravity is accounted for in evaluate(). Only the local incremental
	# reaction that has reached each bearing loads that section. Summing
	# the absolute edge forces down a stack double-counts internal load.
	if not kernel or not _frame_ready:
		var weight := _gravity*_full_mass/units.size()
		for u in fixed.units:
			var node: FloorFrame.Support = _standing[u]
			node.transmit(dt)
			# Resolve compressive work against the axial reserve. Rotation
			# loads the outside fibres but must never shorten the entire
			# section on every tick under a constant bending moment.
			var axial := .14*node.bearing/weight
			var bending := .14*node.flexure/(11.2*weight)
			var excess := maxf(0.,axial-maxf(.12,node.budget))
			var stiffness := 2450.*maxf(1.,u.mass)*maxf(.18,node.section)
			var stroke := H*(.044+.066*node.section)
			node.crush = minf(stroke,node.crush+minf(node.closure,excess*weight/(.14*stiffness)))
			var plastic := node.crush/stroke
			var stress := axial+bending
			# Elastic sharing precedes permanent bearing loss. A spent
			# section cannot heal when a passing impulse is removed.
			node.demand = minf(stress,.60*node.budget)+plastic*(.41*node.budget+.04)
			if node.crush>=stroke: node.demand = maxf(node.demand,node.budget+.50)
			if node.demand>node.budget: _overloaded = true
	var timer := Time.get_ticks_usec() if _detail_trace else 0
	for u in fixed.units:
		var node: FloorFrame.Support = _standing[u]
		if _curtain_contact: _curtain_previous[u] = node.pose
		node.advance(dt)
		if node.offset.y<-.05: _ground_hanging(node)
		if node.velocity.length_squared()>2. or node.spin.length_squared()>.04: _supported_moving = true
		u.plate.pose = node.pose
		supported_shift = maxf(supported_shift,node.offset.length())
		supported_tilt = maxf(supported_tilt,rad_to_deg(node.turn.length()))
	if _detail_trace:
		tick_cost[19] += Time.get_ticks_usec()-timer
		timer = Time.get_ticks_usec()
	_watch_air_rows()
	if _detail_trace:
		tick_cost[20] += Time.get_ticks_usec()-timer
		timer = Time.get_ticks_usec()
	var grouped := _batch_fits and kernel!=null
	var stream := not grouped and kernel!=null and _cap_mode!=0 and not village and material_network and _spatial_frame and _end_flex
	if stream and _cap_mode<0:
		var flag: PackedVector3Array = kernel.solve(PackedVector3Array([Vector3(-70,0,0)]))
		_cap_mode = int(flag.size()==1 and flag[0]==Vector3(70,1,0))
		stream = _cap_mode!=0
	var head := 1
	if stream:
		_cap_rows.resize(1+11*fixed.units.size())
		_cap_units.clear()
	for u in fixed.units:
		var node: FloorFrame.Support = _standing[u]
		if balance_site and u.level>0 and not node.below:
			var crossing: StoreyLink = _cross_joint.get(u)
			if not crossing or crossing.released: continue
		var lower := node.below.pose if node.below else (node.pose if u.level>0 else Transform3D.IDENTITY)
		if _crossings.has(u): lower = (_crossings[u] as Unit).motion
		var rel := node.pose.affine_inverse()*lower
		if u.end_changed or (node.last_fit*node.pivot).distance_squared_to(rel*node.pivot)>.000004 or (node.last_fit.basis.y-rel.basis.y).length_squared()>.00000009 or (_seat_reactions and (node.last_fit.basis.x-rel.basis.x).length_squared()>.00000009):
			u.end_changed = false
			node.last_fit = rel
			if stream:
				if not u.retired and not u.remnant and u.ids.size()==1 and columns[u.ids[0]].alive:
					var id := u.ids[0]
					var post := columns[id]
					var slab := floors[id]
					var base := floors[id-16] if id>=16 else null
					var lever := 3.
					if u.level>0 and slab.alive and base and base.alive:
						var fold: LocalFold = _folds.get(id)
						if not fold: lever = 0.
						elif not fold.torn: lever = fold.lever.x+2.*fold.lever.z
					_cap_units.append(u)
					_cap_rows[head] = Vector3(id+1,int(slab.fitted),int(base!=null and base.fitted))
					_cap_rows[head+1] = rel.basis.x
					_cap_rows[head+2] = rel.basis.y
					_cap_rows[head+3] = rel.basis.z
					_cap_rows[head+4] = rel.origin
					_cap_rows[head+5] = post.pos
					_cap_rows[head+9] = Vector3(post.size.y,post.size.x,post.size.z)
					_cap_rows[head+10] = Vector3(slab.size.x,slab.size.z,lever)
					if slab.fitted or (base and base.fitted):
						var h := Vector3.UP*(post.size.y*.5)
						if slab.fitted:
							var frame := slab.frame
							_cap_rows[head+6] = frame*(post.pos+h)
							_cap_rows[head+8] = frame*(post.pos-h)
						if base and base.fitted: _cap_rows[head+7] = base.frame*(post.pos-h)
					head += 11
					continue
				# Multi-post groups, missing columns and remnant carriers
				# keep the normal code path. Flush before their side effects.
				if head>1:
					_commit_caps()
					_cap_rows.resize(1+11*fixed.units.size())
					head = 1
			_fit_members(u,rel,grouped)
	if head>1: _commit_caps()
	if grouped: _commit_fits()
	if _detail_trace: tick_cost[21] += Time.get_ticks_usec()-timer

var _cap_mode := 0 if "--script-caps" in OS.get_cmdline_user_args() else -1
var _cap_rows := PackedVector3Array()
var _cap_units: Array[Unit] = []
var stream_members := 0

func _commit_caps() -> void:
	_cap_rows.resize(1+11*_cap_units.size())
	_cap_rows[0] = Vector3(-70,_cap_units.size(),0)
	var result: PackedVector3Array = kernel.solve(_cap_rows)
	if result.size()!=_cap_rows.size() or result[0].x!=70.:
		push_error("Invalid supported column batch")
		_cap_mode = 0
		for u in _cap_units:
			var seat: FloorFrame.Support = _standing[u]
			_fit_members(u,seat.last_fit)
		_cap_units.clear()
		return
	stream_members += _cap_units.size()
	var row := 1
	for u in _cap_units:
		var bend := result[row+3]
		if bend.x!=0.:
			var slab := floors[u.ids[0]]
			if _load_panel(u,slab,absf(bend.x)==1.,bend.y+bend.z,signf(bend.x)): cap_bends += 1
		u.post_epoch = 0.
		if _rest_plans: u.rest_ids.clear()
		_accept_members(u,result,row,-1,1)
		row += 11
	_cap_units.clear()

# Shape indices stay stable until the next voxel commit. Only transform
# proxies in a changed bay. A moving column has its own axis update.
var _sample_points := PackedVector3Array()
var proxy_submitted := 0
var proxy_skipped := 0

# One rest-space record per mounted member. A handoff, recut or change
# in ownership always invalidates the record even for equal box counts.
func _map_proxy(u: Unit,d: Cluster,span: Vector2i,standing: bool) -> void:
	u.flat_proxy = false
	var packet := PackedVector3Array([Vector3.ZERO,Vector3.ZERO])
	u.proxy_members.clear()
	u.proxy_rows.clear()
	var i := span.x
	while i<span.y:
		var p := d.shape_parts[i]
		var boxes := p.mounted_boxes
		var count := boxes.size() if boxes else 1
		var j := packet.size()
		packet.resize(j+6+count*2)
		packet[j] = Vector3(count,0,0)
		var kind := float(p.plate!=null)
		if _continuous_columns and p.role==0:
			kind = -2.-p.cell if _native_posts else -1.
		packet[j+1] = Vector3(p.pos.y,p.size.y,kind)
		if standing or p.role!=0:
			u.proxy_members.append(p)
			u.proxy_rows.append(j)
			packet[j+2] = Vector3.RIGHT
			packet[j+3] = Vector3.UP
			packet[j+4] = Vector3.BACK
			for k in count:
				packet[j+6+2*k] = p.pos+boxes[k].get_center() if boxes else p.pos
				packet[j+7+2*k] = boxes[k].size if boxes else p.size
		i += count
	u.proxy_geometry = packet

# A script-only body or a remnant is an ordering barrier. Submit the prefix
# now so its live PhysicsServer calls stay in the same slot order.
func _commit_proxy_stream() -> void:
	if _fit_writes.size()<=1: return
	var result: PackedVector3Array = kernel.solve(_fit_writes)
	var status := result[0]
	if status.x<0.:
		push_error("Unsupported office proxy stream")
		_batch_fits = false
		status = Vector3(0,0,1)
	proxy_submitted += int(status.x)
	proxy_skipped += int(status.y)
	if int(status.z)!=_fit_writes.size():
		_replay_proxy_suffix(int(status.z))
	_fit_targets.clear()
	_fit_writes.resize(1)

# A recut can invalidate the cached post epoch in the middle of a run.
# The native cursor stops BEFORE touching that unit's dirty history.
func _replay_proxy_suffix(cursor: int) -> void:
	var pending := _fit_writes
	_fit_writes = PackedVector3Array()
	while cursor<pending.size():
		var command := pending[cursor]
		var key := pending[cursor+1]
		var id := int(key.x)|(int(key.y)<<22)|(int(key.z)<<44)
		var body := instance_from_id(id) as PhysicsBody3D
		if command.x==-1.:
			var rigid := body as Body
			rigid.linear_velocity = pending[cursor+2]
			rigid.angular_velocity = pending[cursor+3]
			cursor += 4
		elif command.x==-2.:
			body.transform = Transform3D(Basis(pending[cursor+2],pending[cursor+3],pending[cursor+4]),pending[cursor+5])
			cursor += 6
		else:
			var u := _fit_targets[int(command.y)]
			var packet := u.proxy_geometry
			var result: int = kernel.refit_body(body.get_rid(),pending[cursor+2],packet)
			if result==-2 and packet[1].z>0.:
				u.post_epoch = 0.
				post_restores += 1
				u.mounted_valid = packet[0].z>=0.
				u.proxy_flex = command.z>0.
				_sync_proxy(u,fixed,_standing[u],true)
			elif result<0:
				u.mounted_valid = false
				_proxies.erase(u)
				push_error("Invalid office proxy stream entry")
			else:
				proxy_submitted += result&0xffffffff
				proxy_skipped += (result>>32)-(result&0xffffffff)
			cursor += 3+int(command.x)
	_fit_writes = pending

func _sync_proxy(u: Unit,d: Cluster,node: FloorFrame.Support,native_field := false) -> void:
	if not _ranges.has(u) or not d.body: return
	if _patch_slots and node: _tile_poses.erase(u)
	var span: Vector2i = _ranges[u]
	var body := node.tile if node else d.body
	var center := (node.mount_origin if node.resident else node.pivot) if node else d.center
	var batch := native_field and u.plate!=null and not u.remnant and span.y>span.x
	var project: bool = u.plate!=null and u.plate.active
	if _fit_writes and not batch: _commit_proxy_stream()
	if batch:
		if not u.mounted_valid: _map_proxy(u,d,span,node!=null)
		var packet := u.proxy_geometry
		u.proxy_geometry = PackedVector3Array() # transfer ownership, avoid a COW copy
		packet[0] = Vector3(-17,u.level*strands+u.quadrant,0 if u.mounted_valid else -1)
		var cached := _native_posts and _continuous_columns and node!=null and u.post_epoch>0. and not _copy_boxes
		packet[1] = Vector3(span.y-span.x,int(project),u.post_epoch if cached else (-1. if _copy_boxes else 0.))
		# The native post epoch contains ALL current column frames. For
		# an unposed floor the previously mounted slot plan still applies
		# until a field transition, fold, cut or ownership change.
		var reuse := _rest_plans and cached and u.flat_proxy and u.mounted_valid and project==u.proxy_flex
		if reuse:
			for id in u.ids:
				if floors[id].fitted or floors[id].shortening>0.:
					reuse = false
					break
		var flat := _rest_plans and cached and project==u.proxy_flex
		for k in (0 if reuse else u.proxy_members.size()):
			var p := u.proxy_members[k]
			if cached and p.role==0:
				p.proxy_fitted = true
				continue
			var j := u.proxy_rows[k]
			var run := packet[j]
			var posed := p.fitted or p.shortening>0.
			if posed or p.proxy_fitted or p!=floors[p.cell]: flat = false
			if posed or p.proxy_fitted:
				p.proxy_fitted = posed
				var frame := p.frame
				packet[j+2] = frame.basis.x
				packet[j+3] = frame.basis.y
				packet[j+4] = frame.basis.z
				packet[j+5] = frame.origin
				packet[j] = Vector3(run.x,1,p.loss())
			else:
				var bent := p.role!=0 and (project or u.proxy_flex) and (material_network or absf(p.pos.x)<6.5 or absf(p.pos.z)<5.25)
				if int(bent)!=run.y: packet[j] = Vector3(run.x,int(bent),0)
		u.flat_proxy = flat
		var stage := node!=null and not _seat_reactions and _batch_refit and span.y-span.x>=6
		if _fit_writes:
			# Bound each transaction below the GDExtension packet limit.
			if _fit_writes.size()+packet.size()+3>=95000: _commit_proxy_stream()
			if packet.size()+4<95000:
				_fit_writes.append(Vector3(packet.size(),_fit_targets.size(),int(u.proxy_flex)))
				_fit_writes.append(_id_parts(body.get_instance_id()))
				_fit_writes.append(center)
				_fit_writes.append_array(packet)
				_fit_targets.append(u)
				u.proxy_geometry = packet
				u.mounted_valid = true
				u.proxy_flex = project
				_proxies[u] = u.flex_revision
				return
		var rid := body.get_rid()
		var result: int = kernel.refit_static(rid,center,packet,node.tile.get_world_3d().space) if stage else kernel.refit_body(rid,center,packet)
		u.proxy_geometry = packet
		if result==-2 and cached:
			# A cut can move a previously fitted member to a new owner.
			# Refill from its authoritative current Part before publishing.
			u.post_epoch = 0.
			post_restores += 1
			_sync_proxy(u,d,node,native_field)
			return
		if result<0:
			push_error("Invalid office proxy batch")
			return
		u.mounted_valid = true
		var submitted := result&0xffffffff
		if stage and submitted>=6: tile_refits += 1
		proxy_submitted += submitted
		proxy_skipped += (result>>32)-submitted
	else:
		u.mounted_valid = false
		var rid := body.get_rid()
		var i := span.x
		while i<span.y:
			var p := d.shape_parts[i]
			var boxes := p.mounted_boxes
			var count := boxes.size() if boxes else 1
			if (node!=null or p.role!=0) and (p.fitted or p.proxy_fitted or p.shortening>0. or (p.role!=0 and (project or u.proxy_flex) and (material_network or absf(p.pos.x)<6.5 or absf(p.pos.z)<5.25))):
				p.proxy_fitted = p.fitted or p.shortening>0.
				var frame := p.frame
				for j in count:
					var point := p.pos+boxes[j].get_center() if boxes else p.pos
					var pose := p.plate.proxy(frame*point,frame.basis,center) if p.plate and p.plate.active else Transform3D(frame.basis,p.deformed_point(point)-center)
					if _continuous_columns and p.role==0: pose.basis.y *= maxf(.01/(boxes[j].size.y if boxes else p.size.y),p.axial_scale())
					PhysicsServer3D.body_set_shape_transform(rid,i+j-span.x,pose)
			i += count
	u.proxy_flex = project
	_proxies[u] = u.flex_revision

func _step_ties(dt := 1./90.,pending_jolt := false) -> void:
	if not _packed: _reactions.clear()
	if not village:
		_step_frame(dt,pending_jolt)
		return
	if _ties.is_empty() and _feet.is_empty(): return
	var active := {}
	for g in clusters:
		if g==fixed: continue
		for u in g.units: active[u] = g.deck(u)
	if _feet: _step_feet(active,dt)
	for i in range(_ties.size()-1,-1,-1):
		var tie := _ties[i]
		var g: Cluster = active.get(tie.source)
		var adjacent: Cluster = active.get(tie.neighbor)
		if not g or (not adjacent and (not fixed or tie.neighbor not in fixed.units)):
			_ties.remove_at(i)
			continue
		var b := g.body as Body
		var point := g.pose*tie.local
		var anchor := adjacent.pose*tie.local if adjacent else tie.local
		var gap := point-anchor
		var v := b.linear_velocity+b.angular_velocity.cross(point-b.position)
		var other := adjacent.body as Body if adjacent else null
		if other:
			v -= other.linear_velocity+other.angular_velocity.cross(anchor-other.position)
		var left := floors[tie.id]
		var right := floors[tie.across]
		tie.strength = minf(left.fraction,right.fraction)*tie.scale
		if not left.alive or not right.alive:
			_ties.remove_at(i)
			continue
		var axis := (left.pos-right.pos).normalized()
		if adjacent: axis = adjacent.pose.basis*axis
		var opening := gap-axis*minf(0.,gap.dot(axis))
		var spent := tie.strand.spent
		var cracked := tie.strand.cracked
		var tension := tie.strand.tension(opening.length(),tie.strength)
		var mass := minf(tie.source.mass,tie.neighbor.mass)
		# Fixed edges cannot carry an entire released stack on their
		# own. Their combined resistance is limited by the same sharing
		# budget as evaluate(), distributed over the two strips per edge.
		if not adjacent:
			mass *= tie.share
		var increment := (tie.strand.spent-spent)*mass
		strand_work += increment
		tie.pullout += increment/maxf(.01,tie.neighbor.mass)
		if tie.strand.cracked and not cracked: cracked_ties += 1
		if tie.strand.broken:
			_ties.remove_at(i)
			torn_ties += 1
			_tear(tie,v.length())
			continue
		var force := -opening.normalized()*tension*mass
		var midpoint := (point+anchor)*.5
		_react(g,midpoint,force,tie.source.level)
		_react(adjacent,midpoint,-force,tie.neighbor.level)
		if not adjacent: _receive(tie.neighbor,force.y)

func _transfer_ball_impulse(g: Cluster) -> void:
	# Only the directly struck assembly takes the ball's momentum. A
	# neighbouring body grazed by the carve can't receive the same kick.
	if _strike.unit and not _strike.unit in g.units: return
	if _strike.unit: g = g.deck(_strike.unit)
	var pose := g.pose if _strike.unit else Transform3D.IDENTITY
	var body := g.body as Body
	var speed := _strike.speed if _strike.speed>0. else blast_radius*7.
	var impulse := minf(g.mass*5.5,speed*5.)
	body.apply_impulse(-(pose.basis*_strike.normal)*impulse,pose*_strike.point-body.position)
	# A glancing nick can impart spin without shearing the entire bay.
	if not contract_front: g.work += impulse/maxf(g.mass,1.)*minf(1.,blast_radius*.31)
	g.shock_point = g.pose.affine_inverse()*_hit_source

func dynamic_count() -> int:
	return clusters.size()-int(fixed!=null)

func falling() -> bool:
	# Before release these DOFs have no moving Jolt body. An adjacent
	# building can still be overturning after the debris has settled.
	if _flight_rows or (material_network and _supported_moving): return true
	for g in clusters:
		if g==fixed: continue
		if _pending_seams.has(g): return true
		for d in g.physical():
			if d.shock>1. or d.fatigue>=1.: return true
			if not d.body.sleeping and (d.body.linear_velocity.length_squared()>2. or d.body.angular_velocity.length_squared()>.04): return true
	return false

func _pin(a: Cluster,b: Cluster,id: int,seam: Vector3,hinge: MaterialLink.Hinge=null) -> void:
	a = a.deck(unit_of[id-16])
	b = b.deck(unit_of[id])
	if not hinge: hinge = MaterialLink.Hinge.new()
	var joint := PinJoint3D.new()
	add_child(joint)
	joint.position = a.pose*seam
	joint.node_a = joint.get_path_to(a.body)
	joint.node_b = joint.get_path_to(b.body)
	joint.exclude_nodes_from_collision = true
	_joints.append({"pin":joint,"a":a,"b":b,"id":id,"seam":seam,"hinge":hinge,"area":link_area(id)})

func _split(g: Cluster,level: int,side: int,shock: float,contact: Vector3) -> void:
	var before := Time.get_ticks_usec()
	var a := Cluster.new()
	var b := Cluster.new()
	for u in g.units:
		var lower := u.level < level if side<0 else ((u.quadrant>>side)&1)==0
		if lower:
			a.units.append(u)
		else: b.units.append(u)
	if a.units.is_empty() or b.units.is_empty():
		g.work = 0.
		return
	var body: Body = g.body
	var v := body.linear_velocity
	var w := body.angular_velocity
	var old := body.position
	var pose := g.pose
	var tipping := pose.basis.y*Vector3(1,0,1)
	if tipping.length()<.02: tipping = (contact-old)*Vector3(1,0,1)
	tipping = tipping.normalized()
	var break_at := contact
	var span_scale := Tenement.HALF/11.2 if village else 1.
	if side<0:
		var press := pose.basis.inverse()*tipping
		press.y=0.
		break_at = pose*(Vector3(g.center.x,level*H,g.center.z)+press.normalized()*4.8*span_scale)
	var weight := clampf(.39+shock*.065,.67 if g.hi-g.lo>=3 else .45,1.)
	if g.decks and side<0: break_at = contact
	_spall(g,break_at,weight,level if side<0 else -1)
	if side<0 and g.hi-g.lo>=3:
		# Eject dust at the two openings of a bending seam. The sites
		# follow the axes of the moving floor, not the camera.
		var across := tipping.cross(Vector3.UP).normalized()
		for sign_x: float in [-1.,1.]:
			impact.emit(break_at+across*5.6*sign_x*span_scale,tipping,weight)
	var locked := _neighbors_of(g)
	var layered := not g.decks.is_empty()
	if layered:
		for d in g.decks:
			if d.lo<level: a.decks.append(d)
			else: b.decks.append(d)
		var left := a.decks.back() as Cluster
		var right := b.decks.front() as Cluster
		var joint_link: StoreyLink = _seams.get(right.units[0])
		if joint_link and not joint_link.released:
			left.body.remove_collision_exception_with(right.body)
			right.body.remove_collision_exception_with(left.body)
		# The native network marks a socket broken only once the section
		# or all its tensile paths are gone. Opening collision alone
		# (released), a manual split and the script hinge still allow bars.
		var spent_native: bool = material_network and kernel!=null and joint_link!=null and joint_link.broken
		for id in right.units[0].ids:
			if not columns[id].alive or not floors[id-16].alive or unit_of[id-16]!=left.units[0]: continue
			var post := columns[id]
			var root := post.pos-Vector3.UP*post.size.y*.5
			var seat := floors[id-16]
			var base := Vector3(root.x,seat.pos.y,root.z)
			var span := Vector3.RIGHT if (id&1)==0 else Vector3.BACK
			rods.attach_bundle(left.units[0],right.units[0],seat,post,base,root+Vector3.UP*.41,
					span*.62,.41+.36*post.section,0. if spent_native else 1.)
		_forget_seam(right.units[0])
		_pending_seams.erase(g)
		g.decks.clear()
		g.body = null
	else:
		_unmount(g)
	clusters.erase(g)
	for section: Cluster in [a,b]:
		section.measure()
		clusters.append(section)
		if layered:
			_bind(section,true)
			continue
		var offset := pose.basis*(section.center-g.center)
		var shift := v+w.cross(offset)
		# Preserve the velocity field at the cut. No separation kick.
		_mount(section,pose,shift,w)
		# A hard landing can load more than one seam. Pass only a
		# dissipated fraction to the children, favouring the struck end.
		if shock>4.:
			var reach := maxf(9.,(g.hi-g.lo+1)*H)
			var proximity := clampf(1.-contact.distance_to(section.body.position)/reach,0.,1.)
			section.work = (shock-2.)*(.28+.38*proximity)
			section.shock_point = pose.affine_inverse()*contact
	_reconnect(locked)
	splits += 1
	peak_bodies = maxi(peak_bodies,dynamic_count())
	var at := contact
	if side<0:
		var local_dir := pose.basis.inverse()*tipping
		var seam := Vector3(g.center.x,level*H,g.center.z)
		var best := -INF
		var pier := -1
		for u in b.units:
			if u.level!=level: continue
			for id in u.ids:
				var p := columns[id]
				if not p.alive or link_area(id)<.04: continue
				var arm := p.pos.dot(local_dir)
				if arm>best:
					best = arm
					pier = id
					seam = Vector3(p.pos.x,level*H,p.pos.z)
		at = a.units.back().motion*seam
		if best > -INF and shock<10. and g.hi-g.lo>=3 and not layered:
			_pin(a,b,pier,seam)
	impact.emit(at,tipping,clampf(.25+shock*.045,.3,.93))
	history.append({"event":"fracture","level":level+1,"lateral":side,"shock":shock,"at":str(at)})
	max_split_ms = maxf(max_split_ms,(Time.get_ticks_usec()-before)*.001)

# Transfer the remainder of a damaged member, never the original uncut
# box. Its centroid comes from the same occupancy spans used for shots.
func _loosen(g: Cluster,p: Part,kind: int,energy: float,contact: Vector3) -> void:
	if recover_bays and pile.aggregate and p.vox and p.role==1 and p.spans.size()>1 and p.patch:
		_loosen_span(g,p,kind,energy,contact,Vector3.ZERO,p.size,p.mass*p.fraction,-1)
		return
	if recover_bays and p.vox and p.role<2 and kind!=2:
		# Preserve the voids left by earlier cuts. Each non-overlapping
		# material span inherits the velocity at its own centre of mass.
		var density := p.mass/p.bounds.get_volume()
		for i: int in p.spans.size():
			var box: AABB = p.spans[i]
			_loosen_span(g,p,kind,energy,contact,box.get_center(),box.size,density*box.get_volume(),i)
		return
	var offset := Vector3.ZERO
	var dim := p.size
	if p.vox:
		var volume := 0.
		for box in p.spans:
			var weight := box.get_volume()
			volume += weight
			offset += box.get_center()*weight
		offset /= maxf(volume,.00001)
		# Keep the thickness of battered floor slabs. Shorten a severed
		# post along its axis rather than thinning it into a needle.
		if kind==0:
			var scale_xz := sqrt(p.fraction)
			dim *= Vector3(scale_xz,1.,scale_xz)
		else:
			dim[dim.max_axis_index()] *= p.fraction
	if dim.length_squared()<.15: return
	_loosen_span(g,p,kind,energy,contact,offset,dim,p.mass*p.fraction,0)

func _loosen_span(g: Cluster,p: Part,kind: int,energy: float,contact: Vector3,offset: Vector3,dim: Vector3,weight: float,index: int) -> void:
	dim.y *= p.axial_scale()
	var base: FloorFrame.Support = _standing.get(unit_of[p.cell]) if g==fixed else null
	var frame := base.pose if base else g.pose
	var pose := frame*Transform3D(p.surface_basis(p.pos+offset),p.deformed_point(p.pos+offset))
	var moving := g.body as Body
	var spin := base.spin if base else moving.angular_velocity
	var velocity := base.speed_at(pose.origin) if base else moving.linear_velocity+spin.cross(pose.origin-moving.position)
	if p.branch and _hanging.has(p):
		var wing: Suspension = _hanging[p]
		velocity += frame.basis*wing.speed_at(p.pos+offset)
		spin += frame.basis*wing.anchor.frame.basis*wing.axis*wing.omega
	var fold: LocalFold = _folds.get(p.cell)
	if fold:
		var rate := frame.basis*fold.axis*fold.omega
		velocity += rate.cross(pose.origin-frame*fold.pin)
		spin += rate
	if index<0:
		pile.deposit_plate(p.vox,pose,velocity,spin,weight,p.code,p.patch.mesh)
		concrete_members += 1
		pile_mass += weight
		pile_moment += pose.origin*weight
		return
	var peel := (pose.origin-contact).normalized()
	if not recover_bays and not contract_front: velocity += peel*energy*(1.3 if kind==0 else 2.1)
	pile.deposit(pose,dim,kind,velocity,spin,energy*10.,p.id+index,weight if recover_bays else 0.,contract_front,
		p.code if recover_bays and p.role==1 else Color.TRANSPARENT,contact)
	if kind==2:
		bent_steel += 1
	else:
		concrete_members += 1
		pile_mass += weight
		pile_moment += pose.origin*weight

# A collapsed bay can hold far more individual bricks than the physics
# budget. Keep a few coherent sections per quadrant, sampling a surviving
# span so an existing opening never produces a new solid wall.
func _shed_bricks(g: Cluster,u: Unit,p: Part,energy: float,at: Vector3) -> void:
	if u.wall_pieces>=3 or pile.wall_samples>=pile.MAX_WALL_SAMPLES or p.fraction<.1: return
	var box := AABB(-p.size*.5,p.size)
	if p.vox:
		if p.spans.is_empty(): return
		box = p.spans[0]
		for span in p.spans:
			if span.get_volume()>box.get_volume(): box = span
	if box.get_volume()<.054: return
	var dims := box.size.min(Vector3(1.62,1.23,1.62))
	var local := p.pos+box.get_center()
	var pose := g.pose*Transform3D(p.surface_basis(local),p.deformed_point(local))
	var body := g.body as Body
	if not body: return
	var w := body.angular_velocity
	var v := body.linear_velocity+w.cross(pose.origin-body.position)
	var peel := (pose.origin-at).normalized()
	pile.deposit(pose,dims,pile.BRICK,v+peel*energy*1.6,w+peel.cross(Vector3.UP)*energy*2.,energy*10.,p.id)
	u.wall_pieces += 1
	pile.wall_samples += 1

# A unit is a rendering batch, not an indivisible body. Once its slab
# seats fail under an impact, the slabs, posts and bent rails leave the
# compound with the point velocity of the moving assembly.
func _crumble(g: Cluster,contact: Vector3,shock: float,unit: Unit=null) -> void:
	var start := Time.get_ticks_usec()
	if g.units[0].remnant: domains.further_breaks += 1
	var local := g.pose.affine_inverse()*contact
	if not unit:
		var best := INF
		for u in g.units:
			local = u.motion.affine_inverse()*contact
			var nearest := local.clamp(u.bounds.position,u.bounds.end)
			var score := local.distance_squared_to(nearest)+.045*local.distance_squared_to(u.center)
			if score<best:
				best = score
				unit = u
	var energy := clampf(.28+shock*.069,.34,1.)
	var rail: Part
	var opened := false
	var deck := g.deck(unit)
	var center := deck.pose*unit.center
	var rail_length := 1.7
	for p in unit.parts:
		if not p.alive or p.material!=Surface.STEEL: continue
		var length := p.size[p.size.max_axis_index()]*p.fraction
		if length>rail_length:
			rail_length = length
			rail = p
	for p in unit.parts:
		if not p.alive: continue
		if p.role<2 and p.fraction>.065:
			_loosen(deck,p,1 if p.role==0 else 0,energy,contact)
		elif p.masonry:
			_shed_bricks(deck,unit,p,energy,contact)
		elif p==rail:
			_loosen(deck,p,2,energy,contact)
			material_break.emit(deck.pose*p.deformed_point(p.pos),deck.pose.basis.y,Surface.STEEL,energy)
		elif p.material==Surface.GLASS:
			broken_glass += 1
			if not opened:
				var spot := deck.pose*p.deformed_point(p.pos)
				var out := (spot-center).normalized()
				material_break.emit(spot,out,Surface.GLASS,energy)
				opened = true
		# An uncut slab converted into loose rubble pays only its
		# recovery rate. Moving and re-hitting that rubble pays nothing.
		var price := p.value*p.fraction
		var rate := .086 if p.role<2 else .17
		recycled += price*rate
		salvage -= price*(1.-rate)
		hide_part(p,true)
	_retire_unit(unit)
	unit.weigh()
	g.units.erase(unit)
	if g.units.is_empty():
		_unmount(g)
		clusters.erase(g)
	else:
		_rebuild(g)
		g.work = maxf(0.,(shock-1.1)*.72)
		g.fatigue = 0.
		g.shock_point = local
		g.shock = 0.
	if _dust_delay<=0.:
		impact.emit(contact,Vector3.UP,energy*.89)
		material_break.emit(contact,Vector3.UP,Surface.CONCRETE,energy)
		_dust_delay = .075
	history.append({"event":"crumble","level":unit.level+1,"quadrant":unit.quadrant,"shock":shock,"at":str(contact)})
	max_split_ms = maxf(max_split_ms,(Time.get_ticks_usec()-start)*.001)

var landing_strokes := 0
var _rigid_landing := "--rigid-landing" in OS.get_cmdline_user_args()

# The gravity network measures one intact pier against mean bay weight.
# Invert its axial demand (.215 + .035 * mass / mean) for a fresh seat.
# Shape ownership can change as storeys detach; it cannot change what
# the same uncut member supports. _seat applies the remaining fraction
# and the compression law carries permanent shortening across landings.
func _landing_strength(p: Part) -> float:
	var nominal := p.size.x*p.size.z/(.69*.69)
	var mean := _full_mass/maxi(1,columns.size()-columns.count(null))
	return maxf(0.,nominal-.215)*mean*_gravity/.035

# Probe the actual sole, not a guessed plane through the cluster centre.
# A sweep over the next physics step lets a hard landing enter the
# compression law BEFORE Jolt stops the entire upper mass. If a carve
# delayed this check, the measured stop can still damage the new seat.
func _landing(g: Cluster,u: Unit,speed: float,dt: float) -> bool:
	if _rigid_landing or speed<1. or g.pose.basis.y.y<.88: return false
	# A lower storey link already solves this toe until it releases.
	if balance_site and _cross_joint.has(u) and not _cross_joint[u].released: return false
	var area := 0.
	for id in u.ids:
		var p := columns[id]
		if p.alive: area += p.section
	if area<=.01: return false
	var load := g.mass*_gravity
	var loss := .5*g.mass*speed*speed
	var travel := .32
	var limit := (1.+.19*area)*load
	if not balance_site and load+loss/travel<limit: return false
	var made := false
	var space := get_world_3d().direct_space_state
	var query := PhysicsRayQueryParameters3D.new()
	query.exclude = [g.body.get_rid()]
	for id in u.ids:
		var p := columns[id]
		if not p.alive or p.section<=.01 or _feet.has(p): continue
		var toe: Vector3 = p.deformed_point(p.pos-Vector3.UP*.5*p.size.y)
		var sole: Vector3 = g.pose*toe
		query.from = global_position+sole+Vector3.UP*.22
		query.to = global_position+sole-Vector3.UP*(speed*dt+.035)
		var hit := space.intersect_ray(query)
		if hit.is_empty() or hit.normal.y<.8: continue
		# A neighbour is neither our ground nor one of our compression
		# seats. Keep its Jolt pair intact for reciprocal contact.
		if peers and not _owners.has(hit.collider_id):
			if _recipient(hit.collider_id): continue
		hit.position -= global_position
		var lower: Cluster = _owners.get(hit.collider_id)
		var base := Transform3D.IDENTITY
		var seat: Part
		if lower:
			var index := int(hit.shape)+int(_tile_start.get(hit.collider_id,0))
			if hit.shape<0 or index>=lower.shape_parts.size(): continue
			seat = lower.shape_parts[index]
			var velocity := Vector3.ZERO
			if lower==fixed:
				base = unit_of[seat.cell].motion
				var support: FloorFrame.Support = _standing.get(unit_of[seat.cell])
				if support: velocity = support.speed_at(hit.position)
			else:
				base = lower.pose
				var bottom := lower.body as Body
				velocity = bottom.linear_velocity+bottom.angular_velocity.cross(hit.position-bottom.position)
			# Treat a supported, moving slab as a moving contact too.
			var upper := g.body as Body
			var relative := upper.linear_velocity+upper.angular_velocity.cross(sole-upper.position)-velocity
			if (lower!=fixed or not village) and -relative.dot(hit.normal)<1.: continue
		elif not hit.collider is StaticBody3D:
			continue
		var strength := _landing_strength(p) if balance_site else limit/area
		var foot := _seat(u,p,p.section,strength)
		if seat:
			foot.seat_part = seat
			foot.support = unit_of[seat.cell]
		# The compression law subtracts its permanent stroke from approach.
		# Reference the measured toe to that datum along the contact normal
		# and keep the actual hit fixed in the receiving body's frame.
		foot.sole = toe-g.pose.basis.inverse()*hit.normal*foot.law.permanent
		foot.anchor = base.affine_inverse()*hit.position
		foot.normal = base.basis.inverse()*hit.normal
		foot.landing = true
		made = true
	if made:
		landing_strokes += 1
		_rebuild(g)
	return made

# After a shear failure a disconnected roof cap can leave the finite
# pavement. Wait for the last visible point AND all wall hits. Escaped
# concrete is lost, not recycled and not a new deposit at street level.
func _lost_leaf(g: Cluster) -> bool:
	if village or g.units.size()!=1 or not g.body: return false
	var b := g.body as Body
	if b.position.y>=Body.BELOW_SITE or b.linear_velocity.y>=0. or b.wall_hits: return false
	var u := g.units[0]
	if (g.pose*u.envelope).end.y>=Body.BELOW_SITE: return false
	for id in u.ids: _feet.erase(columns[id])
	if OS.is_debug_build():
		print("ESCAPE ids=",u.ids," pos=",b.position," v=",b.linear_velocity," count=",g.shape_parts.size()," live=",u.live," remnant=",u.remnant," lo=",g.lo," work=",g.work)
	_retire_unit(u,false)
	escaped_units += 1
	_unmount(g)
	clusters.erase(g)
	return true

var _legacy_crush := "--legacy-crush" in OS.get_cmdline_user_args()

# When the last floor is gone a sheared-off post chip cannot carry
# window frames several metres away. The structural proxy only contains
# posts and floor concrete. Leaving facade mass on that proxy puts its
# centre of mass outside every contact and lets it spin below the street.
var disassembled_cells := 0
var disassembled_pieces := 0
var disassembled_mass := 0.
var _free_panels := "--legacy-stubs" not in OS.get_cmdline_user_args()

func _disassemble_stub(g: Cluster) -> bool:
	var u := g.units[0]
	if u.retired or g.decks.size()>1: return false
	for id in u.ids:
		if floors[id].alive or _feet.has(columns[id]): return false
		var post := columns[id]
		if not post.alive: continue
		if not post.vox or not post.spans: return false
		# Keep a beam-like remnant or a post reaching its top seat. A
		# bottom offcut shorter than one section depth is loose aggregate.
		var top := -INF
		var bottom := INF
		for box in post.spans:
			top = maxf(top,box.end.y)
			bottom = minf(bottom,box.position.y)
		if top>=.5*post.size.y-.001 or top-bottom>=minf(post.size.x,post.size.z): return false
	for leaf in u.leaves:
		if leaf.alive: return false
	for p in u.parts:
		if p.alive and p.role==1: return false
	var body := g.body as Body
	for p in u.parts:
		if not p.alive: continue
		if p.material==Surface.GLASS:
			var at := g.pose*p.deformed_point(p.pos+p.centroid)
			material_break.emit(at,g.pose.basis*Vector3.UP,Surface.GLASS,.54)
			broken_glass += 1
			salvage -= p.value*p.fraction
			hide_part(p,true)
			continue
		var kind: int = pile.PIER if p.role==0 else (pile.METAL if p.material==Surface.STEEL else pile.STONE)
		if p.masonry: kind = pile.BRICK
		# Use the disjoint material spans, never the merged contact boxes.
		# Changing ownership does not give the player demolition credit.
		for i in p.spans.size() if p.spans else 1:
			var box := p.spans[i] if p.spans else AABB(-.5*p.size,p.size)
			var point := p.pos+box.get_center()
			var pose := g.pose*Transform3D(p.surface_basis(point),p.deformed_point(point))
			var size := box.size*Vector3(1.,p.axial_scale(),1.)
			var weight := p.mass*box.get_volume()/p.bounds.get_volume()
			var v := body.linear_velocity+body.angular_velocity.cross(pose.origin-body.position)
			pile.deposit(pose,size,kind,v,body.angular_velocity,v.length(),p.id+i,weight,true,
				p.code if p.role==1 else Color.TRANSPARENT)
			disassembled_pieces += 1
			disassembled_mass += weight
		salvage -= p.value*p.fraction
		hide_part(p,true)
	disassembled_cells += u.ids.size()
	_retire_unit(u)
	u.weigh()
	_unmount(g)
	clusters.erase(g)
	return true

# A released bay is still a load-bearing rigid aggregate. Its post,
# web and skin do not share a single impact failure threshold.
var retain_panels := "--pulverise" not in OS.get_cmdline_user_args()
var web_breaches := 0
var folded_seats := 0
func _retained_impact(g: Cluster,where: Vector3,speed: float) -> bool:
	var u := g.units[0]
	var id := u.ids[0]
	var slab := floors[id]
	if not slab.alive: return false
	var post := columns[id]
	var local := slab.rest_point(g.pose.affine_inverse()*where)
	var arm := local-slab.pos
	# Resolve a blow in the slab frame. An edge or corner has a smaller
	# loaded section, a face landing spreads work across the whole slab.
	var nx := arm.x/slab.size.x
	var nz := arm.z/slab.size.z
	var edge := clampf(2.*maxf(absf(nx),absf(nz)),0.,1.)
	var incidence := absf(slab.frame.basis.y.normalized().dot(g.shock_normal))
	var web := clampf(slab.fraction,.04,1.)
	var hinge: LocalFold = _folds.get(id)
	var lever := maxf(.0,edge*.75+.25*(1.-incidence))
	var weakness := .56 if hinge and hinge.torn else 1.
	# Game-specific fracture energy per unit mass (m²/s²). Do not
	# accumulate resting reaction impulses as fresh collision energy.
	var capacity := 135.*weakness*web*slab.size.y/.34
	var demand := .5*speed*speed*(.28+.72*lever)
	g.work = 0.
	g.fatigue = 0.
	if speed<1.: return false
	if demand>capacity*.14:
		var axis := absf(nx)>absf(nz)
		var span := Vector3.RIGHT if axis else Vector3.BACK
		var rim := Vector3.BACK if axis else Vector3.RIGHT
		var pos := arm.slide(Vector3.UP).clamp(-slab.size*.46,slab.size*.46)
		var across := slab.size.dot(rim)
		var rake := span*(pos.dot(span)*.31)
		var root := span*pos.dot(span)*.57
		front.strike(slab,root+rim*across*.55-rake,root-rim*across*.55+rake,3 if demand>=capacity else 2)
	# A post hit below the soffit can be shed independently of the plate.
	if post.alive and arm.y<-.45 and not _feet.has(post) and speed*speed>65.*post.section and post.bounds.grow(.18).has_point(post.rest_point(g.pose.affine_inverse()*where)):
		var b := g.body as Body
		var at := g.pose*post.deformed_point(post.pos)
		_shed_post(post,g.pose,b.linear_velocity+b.angular_velocity.cross(at-b.position))
		u.tile_dirty = true
		crushed_posts += 1
		_refresh_slab(u)
		return true
	if demand<capacity: return false
	if web>.48 and (not hinge or not hinge.torn): return false
	web_breaches += 1
	_crumble(g,where,speed,u)
	return true

func _check_motion(g: Cluster,dt: float) -> bool:
	if _free_panels and not village and g.units.size()==1 and not floors[g.units[0].ids[0]].alive:
		if _disassemble_stub(g): return true
	if _lost_leaf(g): return true
	var body: Body = g.body
	if body.sleeping and g.shock<=0. and g.work<2. and g.fatigue<1.: return false
	var up := g.pose.basis.y
	var tilt := acos(clampf(up.y,-1.,1.))
	max_tilt = maxf(max_tilt,rad_to_deg(tilt))
	var shock := g.shock
	g.shock = 0.
	var contact := g.pose*g.shock_point
	if body.contact and body.hit_at.y<1.8 and _drag_dust<=0. and g.mass>72.:
		var grinding := body.angular_velocity.length()*sqrt(g.mass)*.1+body.linear_velocity.length()
		if grinding>1. and g.last_grind.distance_to(body.hit_at)>2.2:
			g.last_grind = body.hit_at
			impact.emit(Vector3(body.hit_at.x,.13,body.hit_at.z),Vector3.UP,clampf(grinding*.1,.38,.89))
			_drag_dust = .24
	if shock>1.:
		# The legacy value is a speed, not an energy. Add specific
		# energies for separate blows before converting back to speed.
		if _legacy_crush or village: g.work += shock
		else: g.work = sqrt(g.work*g.work+shock*shock)
		if shock>2.2 and _recover<=0.:
			crushes += 1
			if g.units.size()==1 or shock>3.:
				_spall(g,contact,clampf(shock*.135,.2,1.))
			impact.emit(contact,g.pose.basis*g.shock_normal,clampf(shock*.11,.24,1.))
			_recover = .08
	var span := g.hi-g.lo+1
	var isolated := (recover_bays or contract_front) and retain_panels and g.units.size()==1 and g.units[0].ids.size()==1
	if isolated and (_cross_joint.has(g.units[0]) or _cross_upper.has(g.units[0])):
		if balance_site and g.landed and shock>1. and _landing(g.deck(g.units[0]),g.units[0],shock,dt):
			g.work = 0.
			g.landed = false
			return true
		g.work = 0.
		return false
	if isolated and floors[g.units[0].ids[0]].alive:
		# Even a one-deck stack can wrap the actual collision owner. Refit
		# the leaf so the crush foot and a rigid post never act together.
		if g.landed and shock>1. and up.y>.78 and _landing(g.deck(g.units[0]),g.units[0],shock,dt):
			g.work = 0.
			g.landed = false
			return true
		return _retained_impact(g,contact,shock)
	if contract_front and g.units.size()==1:
		# A rigid group can take many small contact pulses during a descent.
		# Use the normal impact of this contact, not its accumulated motion.
		var u := g.units[0]
		var web := 0.
		for id in u.ids:
			var slab := floors[id]
			if slab.alive: web += slab.fraction
		web /= maxf(1.,u.ids.size())
		g.work = 0.
		g.fatigue = 0.
		if shock<=1.: return false
		var impact_energy := shock*shock*.5
		var resistance := lerpf(5.,56.,web)*(.62+.38*absf(up.dot(g.pose.basis*g.shock_normal)))
		if impact_energy<resistance: return false
		if u.ids.size()>1 and _resplit(g,contact,shock): return true
		if web<.3:
			_crumble(g,contact,shock,u)
			return true
		return false
	# Only actual contact at the lower end can crush the foot.
	if shock>1. and up.y>.78 and g.shock_point.y<=(g.lo+1)*H+.15:
		for u in g.units:
			if u.level!=g.lo: continue
			var section := 0.
			for id in u.ids:
				if columns[id].alive: section += columns[id].section
			if section<.45:
				if _spatial_frame and g.work<2.42:
					# Loss of posts does not remove the energy needed to
					# crush the independent concrete slab.
					continue
				# A suspended slab without posts still has a concrete web.
				# Cut that web at the point of impact before converting it.
				if (u.remnant or (_spatial_frame and not village and g.units.size()==1)) and _resplit(g,contact,g.work): return true
				_crumble(g,contact,g.work,u)
				return true
			if g.landed and _landing(g.deck(u),u,shock,dt):
				g.work = maxf(0.,g.work-shock)
				g.landed = false
				return true
	# A connected office loses a storey only when its own interface
	# reaches capacity. Contact alone does not dice a whole wing.
	if g.decks.size()>1 or (_contact_bands and g.units.size()==1 and (_cross_joint.has(g.units[0]) or _cross_upper.has(g.units[0]))):
		g.work = 0.
		return false
	var side_load := clampf(1.-up.y,0.,1.)
	if g.units.size()<=4 and span<=2:
		var threshold := (2.42-.9*side_load) if g.units.size()==1 else (3.32-1.03*side_load)
		if g.work>=threshold:
			# A detached diaphragm may still contain several connected
			# bays. Tear the loaded web first, as for a residual carrier.
			if (g.units[0].remnant or (not village and not _legacy_crush and g.units.size()==1)) and _resplit(g,contact,g.work): return true
			_crumble(g,contact,g.work)
			return true
		if g.units.size()==1: return false
	if g.fatigue>=1. or g.work>3.65:
		var peak := -1.
		var plane := -1
		# Rank the actual remaining seams by bending demand per connection.
		for k in range(g.lo+1,g.hi+1):
			var links := 0.
			for u in g.units:
				if u.level==k:
					for id in u.ids: links += link_area(id)
			var leverage := float((k-g.lo)*(g.hi-k+1))
			if g.work>1. or g.peak_level>=0:
				var source := g.shock_point.y/H if g.work>1. else float(g.peak_level)
				var reach := absf(source-k)
				leverage = sqrt(leverage)*(1.+3.2/(1.+reach*reach))
			var demand := leverage/maxf(.15,links)
			if demand>peak:
				peak = demand
				plane = k
		var side := -1
		if plane<0 or (span<=2 and g.units.size()>=4 and g.work>5.):
			var mask := 0
			for u in g.units: mask |= g.units.front().quadrant ^ u.quadrant
			if mask: side = 1 if mask&2 else 0
		_split(g,plane,side,maxf(shock,g.work),contact if g.work>0. else body.position)
		return true
	return false

# Structural changes use the simulation clock. Only draw submission
# is allowed to coalesce events according to the renderer.
func _edit_clock() -> int:
	return Engine.get_physics_frames() if fixed_commit else Engine.get_process_frames()

var _front_frame := -1
var _transfer_frame := -1
var _last_cut_frame := -1

# A roof cap previously discarded its own shock as soon as its parent
# split. Measure the change of momentum, not speed: free fall or fast
# uniform translation does not fracture anything. Use one full-height
# fall's specific energy as the catastrophic impulse threshold.
func _shock_on_leaf(g: Cluster,d: Cluster,b: Body,dt: float) -> void:
	var dv := b.linear_velocity-d.prev_v+Vector3.UP*(_gravity*dt)
	var j2 := dv.length_squared()
	peak_velocity_jump = maxf(peak_velocity_jump,j2)
	if j2<2.*_gravity*H*MAX_SPAN: return
	var impulse := sqrt(j2)
	var point := d.pose.affine_inverse()*b.hit_at if b.contact else d.center
	var n := d.pose.basis.transposed()*dv.normalized()
	if g.decks.size()>1:
		if d.local_impact>=impulse: return
		d.local_impact = impulse
		d.impact_point = point
		d.impact_normal = n
	else:
		if g.shock>=impulse: return
		g.shock = impulse
		g.shock_point = point
		g.shock_normal = n
	impulse_fractures += 1

# 22..25 are disjoint pieces of the fracture phase. Risk queries (26,27)
# are children of other phases and must never be summed into frame time.
var tick_cost := PackedInt64Array([0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0])
var _detail_trace := "--frame-trace" in OS.get_cmdline_user_args()
var _detail_tick := 0
func _trace_section(index: int) -> void:
	if not _detail_trace: return
	var now := Time.get_ticks_usec()
	if index>=0: tick_cost[index] += now-_detail_tick
	_detail_tick = now
var _profile_tick := 0
var deferred_edits := 0
var catchup_ticks := 0
var _tick_frame := -1
func _sample_tick(index: int) -> void:
	var now := Time.get_ticks_usec()
	tick_cost[index] += now-_profile_tick
	_profile_tick = now

var _catching := false
func _physics_process(dt: float) -> void:
	# Single-office play has no district controller to initialise the
	# contact budget or the publication clock. A prepared diaphragm can
	# already hit several faces of its own building. Truncating it to six
	# points loses the loaded foot behind lateral contacts.
	if not fixed_commit and material_network and not village:
		fixed_commit = true
		connect_tiles()
	prepare_tick(dt)
	finish_tick(dt)

func prepare_tick(dt: float) -> void:
	_supported_moving = false
	_profile_tick = Time.get_ticks_usec()
	_ground_delay -= dt
	_dust_delay -= dt
	_recover -= dt
	_grit -= dt
	_drag_dust -= dt
	_debris_delay -= dt
	for g in clusters:
		if g==fixed: continue
		g.sync()
		if g.units[0].remnant and (g.body as Body).contact and g.body.crush_speed>2.:
			domains.colliding += 1
		g.moment = Vector3.ZERO
		for d in g.physical():
			var b := d.body as Body
			var spent := 0.
			if _unmeasured and b.bearing and b.linear_velocity.length_squared()<1.:
				_measure_landed(d)
			if recover_bays and pile.deposited: _sample_rubble_seat(b)
			if b.contact and not b.sleeping and b.crush_speed>.55 and b.crush_impulse>0.:
				# Jolt already applied the impulse. Use local work as a
				# damage driver, never apply a second impulse here.
				var work := .5*b.crush_speed*b.crush_impulse
				var residual := work
				contact_work += work
				if not village and b.crush_speed>2.8 and d.mass>1.:
					if _bond_contacts: _bond_contacts.edit(d.units[0])
					_load_contact(d,b,work)
				var cross_residual := 0.
				var two_sided := _contact_bands and not village and (_cross_upper.has(d.units[0]) or _cross_joint.has(d.units[0]))
				if _spatial_frame and b.crush_speed>3.25:
					var slot := d.lo-g.lo
					var key := d.units[0]
					var down: StoreyLink = _seams.get(key) if slot>0 else _cross_joint.get(key)
					var up: StoreyLink = _seams.get(g.decks[slot+1].units[0]) if slot+1<g.decks.size() else _cross_joint.get(_cross_upper.get(key))
					var hit := d.pose.affine_inverse()*b.crush_at
					var fraction := clampf(hit.y/H-float(d.lo),0.,1.)
					var low_work := work*(1.-fraction)
					residual = down.strike_at(low_work,d.mass,hit) if down else low_work
					residual += up.strike_at(work-low_work,d.mass,hit) if up else work-low_work
					two_sided = true
				elif two_sided and b.crush_speed>3.25:
					var slot := d.lo-g.lo
					var key := d.units[0]
					var down: StoreyLink = _seams.get(key) if slot>0 else _cross_joint.get(key)
					var up: StoreyLink = _seams.get(g.decks[slot+1].units[0]) if slot+1<g.decks.size() else _cross_joint.get(_cross_upper.get(key))
					var height := (d.pose.affine_inverse()*b.crush_at).y
					var top := clampf(height/H-float(d.lo),0.,1.)
					if not up: top = 0.
					elif not down: top = 1.
					var bottom_work := work*(1.-top)
					residual = down.strike(bottom_work,d.mass) if down else bottom_work
					residual += up.strike(work-bottom_work,d.mass) if up else work-bottom_work
				elif _cross_joint.has(d.units[0]) and b.crush_speed>3.25:
					var crossing := _cross_joint[d.units[0]] as StoreyLink
					var height := (d.pose.affine_inverse()*b.crush_at).y
					var share := clampf(1.-(height/H-float(d.lo)),0.,1.)
					if g.decks.size()==1: share = 1.
					cross_residual = crossing.strike(work*share,d.mass)
					residual = work*(1.-share)+cross_residual
				if not two_sided and g.decks.size()>1 and b.crush_speed>3.25:
					var index := d.lo-g.lo
					# Partition once between the interfaces bracketing this
					# deck. A contact near the lower face loads it more.
					var y := (d.pose.affine_inverse()*b.crush_at).y
					var toward_top := clampf(y/H-float(d.lo),0.,1.)
					if _cross_joint.has(d.units[0]) and index==0:
						work *= toward_top
					residual = cross_residual
					if index>0:
						var down: StoreyLink = _seams[d.units[0]]
						residual += down.strike(work*(1.-toward_top if index+1<g.decks.size() else 1.),d.mass)
					if index+1<g.decks.size():
						var up: StoreyLink = _seams[g.decks[index+1].units[0]]
						residual += up.strike(work*(toward_top if index>0 else 1.),d.mass)
				var legacy := _legacy_crush or village
				if recover_bays and retain_panels: spent = 2.*maxf(0.,work-residual)/maxf(1.,d.mass)
				var pulse := 2.*(work if legacy else residual)/maxf(1.,d.mass)
				var stress := minf(b.crush_speed,sqrt(pulse)*(2.4 if legacy else 1.))
				# Preserve the struck deck's pulse through a pending split.
				# Upper contacts cannot crush the bottom storey's posts.
				if not village and g.decks.size()>1 and stress>maxf(8.,d.local_impact):
					d.local_impact = stress
					d.impact_point = d.pose.affine_inverse()*b.crush_at
					d.impact_normal = d.pose.basis.transposed()*b.crush_normal
				if (legacy or d.lo==g.lo) and stress>maxf(1.,g.shock):
					g.shock = minf(stress,45.)
					g.shock_point = g.pose.affine_inverse()*b.crush_at
					g.shock_normal = g.pose.basis.inverse()*b.crush_normal
					g.landed = b.bearing and b.crush_normal.y>.55
			# Manifold samples can be truncated by small fragments. A
			# measured stop with a lower bearing contact accounts for
			# translational loss as a group, separately from local crushing.
			if d.lo==g.lo and b.bearing and not b.sleeping and d.prev_v.y< -1. and b.linear_velocity.y-d.prev_v.y>.65 and g.pose.basis.y.y>.78:
				var loss := d.prev_v.y*d.prev_v.y-pow(minf(b.linear_velocity.y,0.),2.)
				var stop := sqrt(maxf(0.,loss-spent))
				if stop>maxf(1.,g.shock):
					g.shock = stop
					g.shock_point = g.pose.affine_inverse()*b.bearing_at
					g.shock_normal = g.pose.basis.inverse()*Vector3.UP
					g.landed = true
			if not village:
				_shock_on_leaf(g,d,b,dt)
			d.prev_v = b.linear_velocity
	if _collected_tick!=Engine.get_physics_frames(): _collect_contacts()
	_sample_tick(0)
	# An outstanding voxel job owns its members. Retire the original
	# shapes only between commits, after contacts and before new forces.
	var render_frame := Engine.get_process_frames()
	var catch_up := not fixed_commit and material_network and render_frame==_tick_frame
	_tick_frame = render_frame
	if catch_up: catchup_ticks += 1
	# Do not rebuild a second material mesh on the same render frame.
	# The actual pending work stays queued. The contact history, Jolt,
	# forces, tear solver and bearing handoffs still run on every tick.
	var may_edit := _task<0 and not catch_up
	if not may_edit and catch_up and (domains.strips or _peeling or domains.fracture_jobs):
		deferred_edits += 1
	if may_edit and domains.strips:
		for strip: Tie in domains.strips.keys():
			domains.strips.erase(strip)
			if _open_strip(strip): break
	elif may_edit and _peeling:
		_commit_panels()
	elif may_edit and domains.fracture_jobs:
		var item: Unit = domains.fracture_jobs.keys()[0]
		domains.fracture_jobs.erase(item)
		_open_web(item)
	if not village:
		_step_cladding(dt)
		# Publish only one batch between draws. Physics still integrates
		# every step, including the reactions on partially torn seats.
		if front.running() and _front_frame!=_edit_clock() and _transfer_frame!=_edit_clock():
			_front_frame = _edit_clock()
			front.run(self)
	_sample_tick(1)
	_catching = catch_up

func publish_reactions(dt: float) -> void:
	_profile_tick = Time.get_ticks_usec()
	_step_ties(dt,true)
	_sample_tick(2)

func finish_tick(dt: float,published := false) -> void:
	var catch_up := _catching
	if not published: publish_reactions(dt)
	_profile_tick = Time.get_ticks_usec()
	_step_joints()
	_step_storeys(dt)
	_sample_tick(3)
	if _folds: _advance_panels(dt)
	_sample_tick(4)
	# Integrate reaction histories on worker frames as well.
	for g in clusters:
		if g==fixed: continue
		var b := g.body as Body
		g.prev_v = b.linear_velocity
		var span := g.hi-g.lo+1
		if g.decks or span<3 or b.sleeping or g.moment.is_zero_approx(): continue
		var bend := g.moment.slide(g.pose.basis.y)
		var demand := bend.length()*span/(maxf(1.,g.mass)*_gravity*6.)
		var motion := b.linear_velocity.length()+b.angular_velocity.length()*H*span
		g.fatigue += dt*maxf(demand-.5,0.)*minf(motion,2.)
	_step_fractures(dt,catch_up)
	_release_dt = 0.
	if _deck_stream and peers.is_empty(): commit_deck_routes()
	_sample_tick(5)

func commit_deck_routes() -> void:
	if _deck_routes_dirty: _register_targets()
	if _deck_retired.size()>1:
		kernel.solve(_deck_retired)
		_deck_retired.resize(1)

# A member's local rotation and axial stretch must also reach the
# Jolt proxy. Refresh in batches at visible changes, quantizing lengths
# so the shared BoxShape cache cannot grow per vertex and physics tick.
var _post_ids := PackedInt32Array()
var post_fits := 0
var rails_engaged := 0
var rails_lost := 0

func _update_post(p: Part) -> void:
	super._update_post(p)
	if _native_posts: unit_of[p.cell].post_epoch = 0.
	# A single fitted or shortened column can bypass the batch path.
	if _continuous_columns and _standing.has(unit_of[p.cell]):
		unit_of[p.cell].flex_revision += 1

var _batch_fits := "--batch-fits" in OS.get_cmdline_user_args()
var _rest_plans := "--rest-plans" in OS.get_cmdline_user_args()
var _fit_packet := PackedVector3Array([Vector3.ZERO])
var _fit_units: Array[Unit] = []
var _fit_count := 0

# Only the supported run uses this barrier. A free interface can consume
# its post epoch immediately, so its fit stays synchronous.
func _commit_fits() -> void:
	if not _fit_units: return
	_fit_packet[0] = Vector3(-54,_fit_units.size(),0)
	var result: PackedVector3Array = kernel.solve(_fit_packet)
	var ok := result.size()==_fit_packet.size() and result[0].x==_fit_units.size()
	if not ok:
		push_error("Unsupported office fit batch")
		_batch_fits = false
	var start := 1
	var base := 0
	for u in _fit_units:
		var count := int(_fit_packet[start].y)
		if ok:
			_accept_members(u,result,start,base,count)
		else:
			var single: PackedVector3Array = kernel.solve(u.member_batch)
			_accept_members(u,single,0,base,count)
		start += 5+6*count
		base += count
	_fit_units.clear()
	_fit_packet.resize(1)
	_fit_count = 0

# End rotations in the post's chord frame. A rigid lean gives no
# curvature. The signed end rotation transfers to the slab at the cap,
# even when a single post coincides with the carrier centre.
var _end_flex := "--centre-strain" not in OS.get_cmdline_user_args()
var cap_bends := 0
var panes_racked := 0
var _pane_clearance := "--legacy-glass" not in OS.get_cmdline_user_args()

# Window dimensions and setting blocks are fixed after the facade is built.
# Ownership, survival, drift and stress remain live for every fit.
class PaneLimit:
	var gauge: float
	var gap: float

class GlazingPlan:
	var panes: Array[Part] = []
	var limits: Dictionary[Part,PaneLimit] = {}
	var min_slip_squared := INF
	func _init(strip: Strip) -> void:
		for part in strip.parts:
			if part.role!=2 or part.material!=Surface.GLASS: continue
			var width := maxf(part.size.x,part.size.z)
			var height := part.size.y
			var clearance := .011+.007*fposmod(part.id*.618033989,1.)
			var limit := PaneLimit.new()
			limit.gauge = Vector2(width,height).length()
			limit.gap = 2.*clearance*(width+height)/limit.gauge
			panes.append(part)
			limits[part] = limit
			# The diagonal can only grow by |slip|*height. Check the
			# closure branch too. Leave 0.1 mm for float roundoff.
			var gain := maxf(height*limit.gauge/maxf(.001,sqrt(width*width+height*height)),.46*limit.gauge)
			var slip := maxf(0.,limit.gap-.0001)/gain
			min_slip_squared = minf(min_slip_squared,slip*slip)

var _glazing_plans: Dictionary[Strip,GlazingPlan] = {}

func _cap_rotation(u: Unit,rel: Transform3D) -> void:
	if u.level==0 or u.retired or u.remnant: return
	for id in u.ids:
		var post := columns[id]
		var slab := floors[id]
		if not post.alive or not slab.alive or not floors[id-16].alive: continue
		var h := post.size.y
		var toe := post.pos-Vector3.UP*(.5*h)
		var chord := toe+Vector3.UP*h-rel*toe
		if chord.y<=0.: continue
		var slope := Vector3.UP+rel.basis.y*.5-chord.normalized()*1.5
		slope.y = 0.
		var fold: LocalFold = _folds.get(id)
		var lever: Vector3
		if fold:
			if fold.torn: continue
			lever = fold.lever
		else:
			var along := absf(slope.x)>absf(slope.z)
			var dim := Vector3.AXIS_X if along else Vector3.AXIS_Z
			lever[dim] = signf(slope[dim])
		var span := slab.size.dot(lever.abs())
		var rise := .5*span*lever.dot(slope)
		if absf(rise)<.01: continue
		if _load_panel(u,slab,lever.x!=0.,rise,lever.x+lever.z): cap_bends += 1

func _fit_members(u: Unit,rel: Transform3D,grouped := false) -> void:
	if _end_flex and _spatial_frame and not village: _cap_rotation(u,rel)
	u.post_epoch = 0.
	if not kernel or u.remnant:
		if grouped: _commit_fits()
		for id in u.ids: fit_post(columns[id],rel)
		return
	if u.ids.size()==1 and not columns[u.ids[0]].alive:
		# No member to submit. Keep the same rail transition as a dead
		# member inside a multi-cell fit without allocating a packet.
		u.rest_ids.clear()
		_release_rails(u)
		return
	# Rest lengths and material coordinates belong to the unit. Transfer
	# the array to avoid COW while patching only deformed endpoints.
	var _posts := u.member_batch
	u.member_batch = PackedVector3Array()
	var size := 5+6*u.ids.size()
	if _posts.size()!=size: _posts.resize(size)
	var base := _fit_count if grouped else 0
	if _post_ids.size()<base+u.ids.size(): _post_ids.resize(maxi(columns.size(),base+u.ids.size()))
	_posts[0] = Vector3(-18,0,0)
	_posts[1] = rel.basis.x
	_posts[2] = rel.basis.y
	_posts[3] = rel.basis.z
	_posts[4] = rel.origin
	var flat := _rest_plans and not grouped
	if flat and u.ids.size()>0 and u.rest_ids==u.ids:
		var clean := true
		for id in u.ids:
			if not columns[id].alive or floors[id].fitted or (id>=16 and floors[id-16].fitted):
				clean = false
				break
		if clean:
			var cached: PackedVector3Array = kernel.solve(_posts)
			u.member_batch = _posts
			_accept_members(u,cached,0,-1,u.ids.size())
			return
		u.rest_ids.clear()
	var n := 0
	for id in u.ids:
		var p := columns[id]
		if not p.alive:
			var lost: Strip = u.strips.get(id)
			if lost and lost.wall.held and not lost.wall.released:
				lost.wall.detach_foot()
				u.wall_dirty = true
				_field_dirty = true
			continue
		var j := 5+6*n
		_post_ids[base+n] = id
		n += 1
		var key := _posts[j+5]
		if key.z!=id+1:
			_posts[j] = p.pos
			_posts[j+4] = Vector3(p.size.y,p.size.x,p.size.z)
		var seat := floors[id]
		var lower := floors[id-16] if id>=16 else null
		if not seat.fitted and (not lower or not lower.fitted):
			if key.z!=id+1 or key.x!=0. or key.y!=0.: _posts[j+5] = Vector3(0,0,id+1)
			continue
		var h := Vector3.UP*(p.size.y*.5)
		if seat.fitted:
			var frame := seat.frame
			_posts[j+1] = frame*(p.pos+h)
			_posts[j+3] = frame*(p.pos-h)
		if lower and lower.fitted: _posts[j+2] = lower.frame*(p.pos-h)
		flat = false
		_posts[j+5] = Vector3(int(seat.fitted),int(lower!=null and lower.fitted),id+1)
	if _rest_plans:
		if flat and n==u.ids.size(): u.rest_ids.assign(u.ids)
		else: u.rest_ids.clear()
	if n==0: return
	_posts.resize(5+6*n)
	if grouped:
		_posts[0] = Vector3(-18,n,0)
		_fit_packet.append_array(_posts)
		_fit_units.append(u)
		_fit_count += n
		u.member_batch = _posts
		return
	var result: PackedVector3Array = kernel.solve(_posts)
	u.member_batch = _posts
	_accept_members(u,result,0,0,n)

func _accept_members(u: Unit,result: PackedVector3Array,start: int,base: int,n: int) -> void:
	if _native_posts: u.post_epoch = result[start].z
	if _continuous_columns and _standing.has(u): u.flex_revision += 1
	post_fits += n
	if result[start].y>0.:
		var bounds := AABB(result[start+1],result[start+2]-result[start+1])
		if not u.envelope.encloses(bounds):
			_sweep_epoch = -1
			u.envelope = u.envelope.merge(bounds.grow(.12))
			u.draw.multimesh.custom_aabb = u.envelope
	for k in n:
		var id := u.ids[k] if base<0 else _post_ids[base+k]
		var p := columns[id]
		var j := start+5+6*k
		var state := result[j+4]
		if state.x<=0.: continue
		p.frame = Transform3D(Basis(result[j],result[j+1],result[j+2]),result[j+3])
		p.fit_loss = state.y
		p.fitted = true
		if rods and id>=16 and state.x>=p.size.y+.065:
			rods.open_post(p,floors[id-16],u,unit_of[id-16])
		if _plate_image: _post_draw[p] = 2
		var strip: Strip = u.strips.get(id)
		if not strip or strip.wall.released: continue
		var drift := result[j+5]
		var wall := strip.wall
		if not wall.held and state.z<0.: continue
		if not wall.held:
			wall.soffit = p.pos.y+.5*p.size.y
			wall.held = true
			rails_engaged += 1
			for part in strip.parts:
				if part.role==2:
					part.wall = wall
					part.fitted = true
		wall.anchor = drift.limit_length(1.12)/p.size.y
		u.wall_dirty = true
		_field_dirty = true
		# A closing joint seats the panel. Opening and tangential slip
		# load its anchors. No damage from the tilt of the building itself.
		var stage := int(state.z)
		var advance := stage>wall.damage
		var glazing := recover_bays and _pane_clearance
		if not advance and not glazing: continue
		wall.damage = maxi(wall.damage,stage)
		var local := floors[id].frame.basis.transposed()*wall.anchor
		var candidates := strip.parts
		var plan: GlazingPlan
		if glazing:
			plan = _glazing_plans.get(strip)
			if not plan:
				plan = GlazingPlan.new(strip)
				_glazing_plans[strip] = plan
			if not advance:
				if stage!=3 and local.length_squared()<plan.min_slip_squared: continue
				candidates = plan.panes
		for part in candidates:
			if part.role!=2 or not part.alive: continue
			var glass := part.material==Surface.GLASS
			if not glass and (not advance or stage<2): continue
			if glass:
				var strain := WallAnchor.pane_strain(part.size,local)
				if glazing:
					# Millimetres of travel in the setting blocks come first.
					# Glass cannot rack indefinitely while the frame is still
					# holding. Use the long diagonal and local closure only.
					var width := maxf(part.size.x,part.size.z)
					var pane := plan.limits[part]
					var gap := pane.gap
					var travel := pane.gauge*strain
					if travel<=gap: continue
					var stress := minf(1.,(travel-gap)/(gap+.012))
					var prior: SkinDamage = _skin_fronts.get(part)
					if prior and prior.target>=stress: continue
					var side := Vector3.RIGHT if part.size.x>part.size.z else Vector3.BACK
					var corner := part.pos+side*signf(side.dot(local))*width*.5-Vector3.UP*part.size.y*.5
					_stress_skin(part,u,corner,stress,stress>=1.)
					if stress>=1.: panes_racked += 1
					continue
				var limit := .078+.047*fposmod(part.id*.618033989,1.)
				var energy := clampf(strain/limit,.0,1.)
				if energy>.115: _stress_skin(part,u,p.pos,energy,stage>=3 and strain>=limit)
			else:
				# A head rail on the upper slab has almost no lever arm.
				var lever := clampf((wall.soffit-part.bounds.position.y)/p.size.y,0.,1.)
				var damage := lever*.21*stage
				if damage>.10:
					_stress_skin(part,u,p.pos,damage,stage>=3 and lever>.74 and part.material==Surface.CONCRETE)
		if stage==3:
			wall.detach_foot()
			rails_lost += 1

func _release_rails(u: Unit) -> void:
	for strip: Strip in u.strips.values():
		if strip.wall.held and not strip.wall.released:
			strip.wall.detach_foot()
			u.wall_dirty = true
			_field_dirty = true

func _post_slots(d: Cluster) -> PackedVector3Array:
	# A shape index belongs to one carrier until its next topology edit.
	# Retain rest coordinates even when a pillar has several voxel boxes.
	var layout := PackedVector3Array([Vector3.ZERO])
	var i := 0
	while i<d.shape_parts.size():
		var p := d.shape_parts[i]
		var boxes := p.mounted_boxes
		var count := boxes.size() if boxes else 1
		if p.role==0:
			for k in count:
				layout.append(Vector3(p.cell,i+k,boxes[k].size.y if boxes else p.size.y))
				layout.append(p.pos+boxes[k].get_center() if boxes else p.pos)
				layout.append(Vector3(p.pos.y,p.size.y,0.))
		i += count
	return layout

func _fit_interface(d: Cluster,below: Cluster) -> void:
	_fit_lower_pose(d,below.pose)

func _fit_lower_pose(d: Cluster,below: Transform3D) -> void:
	var u := d.units[0]
	var rel := d.pose.affine_inverse()*below
	var last: Transform3D = _proxy_frames.get(u,Transform3D.IDENTITY)
	var center := u.center
	var shift := (rel*center).distance_squared_to(last*center)
	var spin := (rel.basis.y-last.basis.y).length_squared()+(rel.basis.x-last.basis.x).length_squared()
	var visual: Transform3D = _visual_frames.get(u,Transform3D.IDENTITY)
	var new_end := u.end_changed
	if not new_end and (rel*center).distance_squared_to(visual*center)<.000001 and (rel.basis.y-visual.basis.y).length_squared()+(rel.basis.x-visual.basis.x).length_squared()<.00000004: return
	u.end_changed = false
	_visual_frames[u] = rel
	_fit_members(u,rel)
	if not new_end and shift<.0025 and spin<.000049: return
	_proxy_frames[u] = rel
	var rid := d.body.get_rid()
	if _native_posts and _continuous_columns and u.post_epoch>0. and not u.remnant:
		if u.post_layout.is_empty(): u.post_layout = _post_slots(d)
		if u.post_layout.size()==1: return
		u.post_layout[0] = Vector3(-48,u.level*strands+u.quadrant,u.post_epoch)
		var committed: int = kernel.refit_body(rid,d.center,u.post_layout)
		if committed>=0:
			post_updates += committed&0xffffffff
			return
		u.post_layout.clear()
		post_restores += 1
	if not _continuous_columns and d.lengths.size()!=d.shape_parts.size():
		d.lengths.resize(d.shape_parts.size())
	var index := 0
	while index<d.shape_parts.size():
		var p := d.shape_parts[index]
		if p.role!=0:
			index += 1
			continue
		var boxes := p.mounted_boxes
		var count := boxes.size() if boxes else 1
		var scale_y := p.axial_scale()
		for j in count:
			var box := boxes[j] if boxes else AABB(-.5*p.size,p.size)
			var pose := Transform3D(p.frame.basis,p.deformed_point(p.pos+box.get_center())-d.center)
			# An immediate RID read synchronizes the physics queue. The
			# catalog owns X,Z and the only changing dimension is Y.
			if _continuous_columns:
				pose.basis.y *= maxf(.01/box.size.y,scale_y)
			else:
				var size := box.size
				size.y = maxf(.01,snappedf(size.y*scale_y,.025))
				if absf(d.lengths[index]-size.y)>.0001:
					d.lengths[index] = size.y
					PhysicsServer3D.body_set_shape(rid,index,_shape(size).get_rid())
			PhysicsServer3D.body_set_shape_transform(rid,index,pose)
			index += 1

# A second degree of freedom is allocated only at an overloaded internal
# line. A failed strip can pull one end of a bay without cutting its twin.
func _load_panel(u: Unit,p: Part,along_x: bool,rise: float,loaded_side := 0.) -> LocalFold:
	if not p or not p.alive or p.fraction<.12 or u.retired or u.remnant: return null
	var hinged: LocalFold = _folds.get(p.cell)
	if not hinged:
		if absf(rise)<(.19+.16*fposmod(p.code.g,1.))*sqrt(p.fraction) or u.folds.size()>=u.ids.size(): return null
		if _legacy_fold_axis and (not recover_bays or _old_pins):
			var coord := p.pos.x if along_x else p.pos.z
			loaded_side = coord-signf(coord)*(6.5 if along_x else 5.25)
		hinged = LocalFold.new(p,u,along_x,loaded_side)
		_folds[p.cell] = hinged
		u.folds.append(p)
		refined += 1
		if _standing.has(u): braced_folds += 1
	hinged.strain(rise)
	return hinged

func _bearing_strain(low: Cluster,high: Cluster) -> void:
	var rel := high.pose.inverse()*low.pose
	var u := high.units[0]
	var plane := Vector3(u.center.x,u.level*H,u.center.z)
	var delta := rel*plane-plane
	var slope := rel.basis.transposed().y
	var largest := 0.
	var selected := -1
	var along_x := false
	# Measure the differential stroke at the four actual column feet,
	# including bending from lateral drift on the eccentrically loaded side.
	for id in u.ids:
		var arm := columns[id].pos-plane
		var x := arm.x*(slope.x+delta.x/H)
		var z := arm.z*(slope.z+delta.z/H)
		var stroke := delta.y+x+z
		if absf(stroke)>absf(largest) and floors[id].alive and columns[id].alive:
			largest = stroke
			selected = id
			along_x = absf(x)>absf(z)
	if selected<0: return
	_load_panel(u,floors[selected],along_x,largest)

func _load_contact(deck: Cluster,body: Body,work: float) -> void:
	var u := deck.units[0]
	var at := deck.pose.inverse()*body.crush_at
	var force := deck.pose.basis.transposed()*body.crush_normal
	var nearest := -1
	var distance := INF
	for id in u.ids:
		var d := at.distance_squared_to(floors[id].pos)
		if d<distance and floors[id].alive:
			distance = d
			nearest = id
	if nearest<0: return
	var slab := floors[nearest]
	var moment := (at-u.center).cross(force)
	var along_x := absf(moment.z)>absf(moment.x)
	var speed := sqrt(2.*work/deck.mass)
	var arm := at-slab.pos
	if recover_bays and retain_panels and deck!=fixed and not _standing.has(u):
		front.bend_impact(slab,arm,force,work,deck.mass)
	var hinge := _load_panel(u,slab,along_x,signf(force.y)*minf(1.2,speed*.095),arm.x if along_x else arm.z)
	if hinge:
		var torque := (at-hinge.pin).cross(force).dot(hinge.axis)
		var kick := torque*body.crush_impulse/maxf(1.,slab.mass*hinge.length*hinge.length/3.)
		hinge.impulse += clampf(kick,-speed/hinge.length,speed/hinge.length)

# An impact spends energy on the pane first, then on mullions and cladding.
# The front crosses its actual width. A weak pulse can leave a cracked pane.
class SkinDamage:
	var part: Part
	var unit: Unit
	var reach := 0.
	var speed := 0.
	var target := 0.
	var phase := 0
	var source := Vector3.ZERO
	var axis: int
	var length: float
var _skin_fronts := {}
var _moving_skin := {}
var skin_started := 0
var skin_lost := 0
var skin_cracked := 0
var _shard_time := 0.

# The solver may cross several crack stages before the next draw.
# Publish the final shade on the current owner once. A transferred patch
# keeps the same Part, and a shattered pane needs no obsolete GPU write.
var _skin_draw := {}

func _process(dt: float) -> void:
	super._process(dt)
	if not _skin_draw: return
	for p: Part in _skin_draw:
		if not p.alive: continue
		var u := unit_of[p.cell]
		if u.retired: continue
		if p.patch:
			p.patch.set_instance_shader_parameter("patch_id",Vector4(p.code.r,p.code.g,p.code.b,p.code.a))
		else:
			u.draw.multimesh.set_instance_custom_data(p.index,p.code)
	_skin_draw.clear()

func _skin_phase(s: SkinDamage,phase: int) -> void:
	var p := s.part
	if s.phase>=phase: return
	s.phase = phase
	# The integer channel carries the damage stage, the fractional
	# material variation stays fixed through cuts and remounts.
	p.code.g = float(phase+1)+fposmod(p.code.g,1.)
	_skin_draw[p] = true

func _stress_skin(p: Part,u: Unit,source: Vector3,energy: float,failed: bool) -> void:
	if not p.alive or p.role!=2: return
	var s: SkinDamage = _skin_fronts.get(p)
	if not s:
		s = SkinDamage.new()
		s.part = p
		s.unit = u
		s.axis = 0 if p.size.x>p.size.z else 2
		s.length = maxf(1.,maxf(p.size[s.axis],p.size.y))
		s.source = (source-p.pos).clamp(-p.size*.5,p.size*.5)
		_skin_fronts[p] = s
		skin_started += 1
		_skin_phase(s,1)
	var brittle := p.material==Surface.GLASS
	var rate := 36. if brittle else (18. if p.material==Surface.CONCRETE else 13.)
	s.speed = maxf(s.speed,rate*(.5+energy)*(.81+.37*fposmod(p.code.g,1.))/s.length)
	s.target = maxf(s.target,1. if failed else clampf(energy,.23,.92))
	if s.target>s.reach: _moving_skin[p] = s

func _step_cladding(dt: float) -> void:
	_shard_time -= dt
	if _moving_skin.is_empty(): return
	var touched := {}
	for s: SkinDamage in _moving_skin.values():
		var p := s.part
		var u := s.unit
		if u.retired or not p.alive:
			_moving_skin.erase(p)
			_skin_fronts.erase(p)
			continue
		if s.reach<s.target:
			s.reach = minf(s.target,s.reach+dt*s.speed)
			if s.reach>.28 and s.phase<2:
				skin_cracked += 1
				_skin_phase(s,2)
			if s.reach>.64: _skin_phase(s,3)
		if s.reach<s.target or (s.reach>=1. and _task>=0): continue
		# Leave stable cracks in the history, not in the per-tick queue.
		_moving_skin.erase(p)
		if s.reach<1.: continue
		if p.material==Surface.GLASS:
			broken_glass += 1
			if _shard_time<=0.:
				var outward := (p.pos-u.center).slide(Vector3.UP).normalized()
				material_break.emit(u.motion*p.deformed_point(p.pos+s.source),
						u.motion.basis*outward,Surface.GLASS,.61)
				_shard_time = .043
		hide_part(p)
		touched[u] = true
		broken_panels += 1
		skin_lost += 1
		_skin_fronts.erase(p)
	for u: Unit in touched:
		u.weigh()
		if not u.live: _empty_pending = true

func _crack_panel(fold: LocalFold,u: Unit,stage: int) -> void:
	if _bond_contacts: _bond_contacts.edit(u)
	var slab := fold.slab
	var grain := fposmod(slab.code.g,1.)
	var width := slab.size.z if absf(fold.lever.x)>.5 else slab.size.x
	var across := fold.axis
	if across.dot(slab.pos)<0.: across = -across
	# Follow the signed bending direction from the loaded rim across
	# material. Allow an oblique trace to leave through a side wall.
	var offset := -fold.lever*fold.length*(.12+.15*grain)
	var rake := fold.lever*signf(fold.angle)*fold.length*(.13+.16*grain)
	var entry := offset+across*(width*.56)-rake
	var end := offset-across*(width*.57)+rake
	front.bend_request(slab,entry,end,stage)
	# Only cut a pane where the trace actually exits the slab. Its rail
	# can also rack independently. Translation of the whole folded strip
	# is not a reason to detach every panel mounted on it.
	var start := slab.pos+entry
	var finish := slab.pos+end
	for p in fold.members:
		if not p.alive or p.role<2: continue
		var glass := p.material==Surface.GLASS
		var edge_y := clampf(slab.pos.y,p.bounds.position.y,p.bounds.end.y)
		var a := Vector3(start.x,edge_y,start.z)
		var b := Vector3(finish.x,edge_y,finish.z)
		var corner: Variant = p.bounds.grow(.095).intersects_segment(a,b)
		var rail := p.wall
		var racked := rail!=null and rail.damage>=2 and (not glass or WallAnchor.pane_strain(p.size,slab.frame.basis.transposed()*rail.anchor)>.078)
		if corner==null and not racked: continue
		var source: Vector3 = corner if corner!=null else fold.pin
		var loss := stage==3 and (fold.torn or (rail!=null and rail.damage>=3))
		if glass:
			if corner!=null:
				var tip := (p.pos-source).clamp(-.5*p.size,.5*p.size)
				tip.y = -signf(source.y-p.pos.y)*.5*p.size.y
				front.request(p,source-p.pos,tip,stage)
				if stage==1: broken_fins += 1
			_stress_skin(p,u,source,.27*stage,loss)
		elif stage>=2:
			_stress_skin(p,u,source,.21*stage,loss and p.material==Surface.CONCRETE)

var _fold_rows := PackedVector3Array()
var _fold_queue: Array[LocalFold] = []
var integrated_folds := 0
func _solve_folds(dt: float) -> void:
	_fold_queue.clear()
	_fold_rows.resize(1+8*_folds.size())
	_fold_rows[0] = Vector3(-7,dt,0)
	for f: LocalFold in _folds.values():
		if not f.slab.alive or f.torn: continue
		var j := 1+8*_fold_queue.size()
		_fold_queue.append(f)
		_fold_rows[j] = Vector3(f.angle,f.omega,f.impulse)
		_fold_rows[j+1] = Vector3(minf(f.strength,f.slab.fraction),f.length,f.applied)
		_fold_rows[j+2] = Vector3(f.axis.dot(f.hinge.rest),f.hinge.travel,f.hinge.spent)
		_fold_rows[j+3] = f.axis
		_fold_rows[j+4] = f.pin
		_fold_rows[j+5] = Vector3(f.displayed,0,0)
	_fold_rows.resize(1+8*_fold_queue.size())
	integrated_folds += _fold_queue.size()
	_fold_rows = kernel.solve(_fold_rows)

func _advance_panels(dt: float) -> void:
	var mask := 0
	var count := 0
	var altitude := 0.
	if kernel: _solve_folds(dt)
	var j := -7
	for fold: LocalFold in (_fold_queue if kernel else _folds.values()):
		var p := fold.slab
		if not p.alive or fold.torn: continue
		var u := unit_of[p.cell]
		j += 8
		var was_fitted := p.fitted
		if (fold.receive(_fold_rows,j) if kernel else fold.advance(dt)):
			if not was_fitted: _cache_valid = false
			_field_dirty = true
			var reach := absf(fold.angle)*(fold.length+H)+u.plate.margin
			if reach>u.plate_bound:
				u.plate_bound = reach+.25
				_sweep_epoch = -1
				u.envelope = u.envelope.merge(u.bounds.grow(u.plate_bound))
				u.draw.multimesh.custom_aabb = u.envelope
			if absf(fold.angle-p.proxy_angle)>.009 or fold.torn:
				p.proxy_angle = fold.angle
				u.flex_revision += 1
				# A folded slab moves the top of this storey's post and
				# the foot of the next. Unchanged body poses do not imply
				# unchanged endpoints. Follow current ownership across cuts.
				u.end_changed = true
				var above := p.cell+16
				if above<columns.size() and columns[above] and columns[above].alive:
					unit_of[above].end_changed = true
			var demand := maxf(absf(fold.angle),fold.hinge.travel)
			var stage := 3 if demand>.159*fold.strength+.022 else (2 if demand>.084 else (1 if demand>.040 else 0))
			if stage>fold.crack_step:
				fold.crack_step = stage
				_crack_panel(fold,u,stage)
			hinge_peak = maxf(hinge_peak,absf(fold.angle))
			if _standing.has(u): braced_peak = maxf(braced_peak,absf(fold.angle))
			if fold.torn: _peeling.append(fold)
		if absf(fold.angle)>.05236 and u.level>=4 and u.level<12 and not fold.torn:
			mask |= 1<<u.level
			count += 1
			altitude += (u.motion*p.deformed_point(p.pos)).y
	var layers := 0
	for level in range(4,12):
		if mask&(1<<level): layers += 1
	if layers>mid_layers or (layers==mid_layers and count>mid_count):
		mid_layers = layers
		mid_frame = Engine.get_process_frames()
		mid_count = count
		mid_mask = mask
		mid_height = altitude/maxi(count,1)

func _commit_panels() -> void:
	_cache_valid = false
	# Re-resolve the deck after any pending vertical split. Its original
	# parent and centre of mass may no longer exist.
	while _peeling:
		var fold := _peeling.pop_front() as LocalFold
		var p := fold.slab
		var u := unit_of[p.cell]
		if u.retired or not p.alive or u.remnant: continue
		if u.ids.size()>1:
			var cells := domains.tongue(self,fold)
			var falling := _separate(cells)
			if falling:
				opened_cells += cells.size()
				if u.level>=4 and u.level<12: peeled_mid += cells.size()
				material_break.emit(falling.pose*p.deformed_point(p.pos),falling.pose.basis*fold.lever,Surface.CONCRETE,.72)
				break
		var deck: Cluster
		for g in clusters:
			if g!=fixed and u in g.units:
				deck = g.deck(u)
				break
		if not deck and _standing.has(u): deck = fixed
		if not deck: continue
		var pose := u.motion
		var at := pose*p.deformed_point(fold.pin)
		var energy := clampf(.53+absf(fold.omega)*.13,.53,1.)
		if recover_bays and retain_panels and u.ids.size()==1:
			# The crack front owns the actual material cut. Preserve the
			# last plastic pose and both anchors until the cut is through.
			fold.omega = 0.
			fold.impulse = 0.
			folded_seats += 1
			u.tile_dirty = true
			material_break.emit(at,pose.basis*fold.lever,Surface.CONCRETE,energy)
			continue
		# The torn sub-panel and its own post alone become mineral
		# fragments. Other seats keep their continuous hinge histories.
		_feet.erase(columns[p.cell])
		var rail := false
		for piece in u.parts:
			if not piece.alive or piece.cell!=p.cell: continue
			if piece.role<2 and piece.fraction>.065:
				_loosen(deck,piece,1 if piece.role==0 else 0,energy,at)
			elif piece.material==Surface.GLASS:
				broken_glass += 1
			elif not rail and piece.material==Surface.STEEL and piece.size.length()>2.:
				_loosen(deck,piece,2,energy,at)
				rail = true
			var price := piece.value*piece.fraction
			var rate := .086 if piece.role<2 else .17
			recycled += price*rate
			salvage -= price*(1.-rate)
			hide_part(piece)
			if piece.branch: _hanging.erase(piece)
		_folds.erase(p.cell)
		u.weigh()
		opened_cells += 1
		if u.level>=4 and u.level<12: peeled_mid += 1
		material_break.emit(at,pose.basis*fold.lever,Surface.CONCRETE,energy)
		if _grit<=0.:
			debris.burst(at,pose.basis*fold.lever,energy,_standing[u].velocity if deck==fixed else deck.body.linear_velocity)
			_grit = .093
		history.append({"event":"panel","cell":p.cell,"level":u.level+1,"at":str(at)})
		u.tile_dirty = true
		_refresh_slab(u)
		break

func _step_storeys(dt: float) -> void:
	var ready_batch := _frame_ready
	_frame_ready = false
	if _seams.is_empty(): return
	if kernel and not ready_batch:
		var active := {}
		for g in clusters:
			for d in g.decks:
				active[d.units[0]] = d
				d.sample_body()
		_batch(dt,active,false)
	var begin := Time.get_ticks_usec()
	_flex_ticks += 1
	for g in clusters:
		if g.decks.size()<2: continue
		var worst_demand := -1.
		for i in range(1,g.decks.size()):
			var a := g.decks[i-1]
			var b := g.decks[i]
			var u := b.units[0]
			var link: StoreyLink = _seams[u]
			var before := link.work
			var old := link.hinge.spent
			if kernel: _receive_storey(link)
			else: link.step(a,b,dt)
			if not link.released:
				domains.peak_twist = maxf(domains.peak_twist,absf(link.torsion))
			if not link.released and (link.bend>.023 or link.shear>.14 or link.shortening>.13):
				if kernel: _apply_socket_strain(link,u)
				else: _bearing_strain(a,b)
			flex_work += link.work-before
			hinge_work += link.hinge.spent-old
			peak_set = maxf(peak_set,link.hinge.rest.length())
			max_fold = maxf(max_fold,rad_to_deg(link.bend))
			peak_lag = maxf(peak_lag,link.shortening)
			if not link.released and kernel and not link.broken and _edge_result[link.row+12].z>0.:
				_release_contact(link,a,b)
				unseated_pairs += 1
			if link.broken:
				if first_yield_tick<0: first_yield_tick = _flex_ticks
				_release_contact(link,a,b)
				if link.demand>worst_demand:
					_pending_seams[g] = link
					g.peak_level = b.lo
					worst_demand = link.demand
				continue
			# A released bar still carries tension. Its concrete toe no
			# longer follows the lost seat into the next Jolt contact.
			if not (balance_site and link.released): _fit_interface(b,a)
			if first_yield_tick<0 and splits==0:
				prebreak_drop = maxf(prebreak_drop,link.shortening)
				prebreak_shear = maxf(prebreak_shear,link.shear)
				prebreak_bend = maxf(prebreak_bend,rad_to_deg(link.bend))
	flex_peak_ms = maxf(flex_peak_ms,(Time.get_ticks_usec()-begin)*.001)

func _step_joints() -> void:
	for i in range(_joints.size()-1,-1,-1):
		var link: Dictionary = _joints[i]
		var a: Cluster = link.a
		var b: Cluster = link.b
		var ab := a.pose.basis.inverse()*b.pose.basis
		var axis := Vector3.UP.cross(ab.y)
		var fold := atan2(axis.length(),ab.y.y)
		max_fold = maxf(max_fold,rad_to_deg(fold))
		var level_center: Vector3 = (a.units.back().center+b.units.front().center)*.5
		peak_lag = maxf(peak_lag,absf((a.pose*level_center).y-(b.pose*level_center).y))
		var hinge: MaterialLink.Hinge = link.hinge
		var before := hinge.spent
		var stiffness := minf(a.mass,b.mass)*H*H*8.*float(link.area)
		var torque := a.pose.basis*hinge.moment(axis.normalized()*fold,stiffness,link.area)
		hinge_work += hinge.spent-before
		peak_set = maxf(peak_set,hinge.rest.length())
		if hinge.broken or (a.pose*link.seam).distance_to(b.pose*link.seam)>.48:
			_unlink(i)
			continue
		if not torque.is_zero_approx():
			(a.body as Body).apply_torque(-torque)
			(b.body as Body).apply_torque(torque)

var _last_evaluate_us := 0
var _measure_cuts := "--office-film" in OS.get_cmdline_user_args()

# Flush only a previous tick's cut before a due player input. Contacts
# for all participants must have been collected before remapping slots.
func prepare_input() -> void:
	if _task<0 or not fixed_commit or _submitted_at>=Engine.get_physics_frames(): return
	var stamp := Time.get_ticks_usec()
	for g in clusters:
		if g!=fixed: g.sync()
	_commit_pending_cut()
	tick_cost[5] += Time.get_ticks_usec()-stamp

func _commit_pending_cut() -> void:
	var t := Time.get_ticks_usec()
	var count := _edits.size()
	var dirty := finish_cut()
	if _task<0:
		var published := Time.get_ticks_usec()
		_last_cut_frame = _edit_clock()
		_complete(dirty)
		var linked := Time.get_ticks_usec()
		_flush_empty_decks()
		# A cut on a moving deck alone did not evaluate the standing
		# graph. A swept pair still needs a responsive end THIS tick.
		if fixed and _task<0 and _touching_rows and _recheck_support:
			_recheck_support = false
			_redistribute(evaluate(false,true))
		var end := Time.get_ticks_usec()
		max_apply_ms = maxf(max_apply_ms,(end-t)*.001)
		if _detail_trace:
			tick_cost[22] += published-t
			tick_cost[23] += linked-published
			tick_cost[24] += end-linked
		if _measure_cuts and end-t>2500:
			print("CUT_COST frame=",_last_cut_frame," edits=",count," publish_us=",published-t," evaluate_us=",_last_evaluate_us," transfer_us=",linked-published-_last_evaluate_us," retire_us=",end-linked)

func _step_fractures(dt: float,catch_up := false) -> void:
	_edge_cooldown -= dt
	# The voxel worker owns the original members until commit. On a
	# catch-up tick leave a secondary edit with it until the first step
	# of the next frame. Never defer the player's cut or split a transfer
	# of mass over two worlds. All reaction and contact steps still run.
	if catch_up and _task>=0 and _strike and _strike.kind!="projectile" and not _touching_rows:
		deferred_edits += 1
		return
	if _task>=0:
		_commit_pending_cut()
		return
	_flush_empty_decks()
	# A moving section can overload a neighbour even without a new
	# projectile. Never inspect partially edited voxels on a worker tick.
	if fixed and _recheck_support:
		_recheck_support = false
		var start := Time.get_ticks_usec() if _detail_trace else 0
		var state := evaluate(false,true)
		_redistribute(state)
		if _detail_trace: tick_cost[25] += Time.get_ticks_usec()-start
		if not fixed or (reserve<=0. and not state.get("no_transfer",false)): return
	if fixed and (_reactions!=_solved or _overloaded):
		if village: load_updates += 1
		var start := Time.get_ticks_usec() if _detail_trace else 0
		var state := evaluate(true,true)
		if state and reserve<=0.:
			_redistribute(state)
			if not state.get("no_transfer",false):
				if _detail_trace: tick_cost[25] += Time.get_ticks_usec()-start
				return
		if _detail_trace: tick_cost[25] += Time.get_ticks_usec()-start
	while _balls:
		if _start_strike(_balls.pop_front()): return
	# During catch-up the next rendered frame may have several Jolt steps.
	# Drain reactions and urgent hits above, but keep secondary edits queued
	# after a handoff or cut, so a second upload cannot pile onto that frame.
	var idle_slot := village or (not catch_up and _edit_clock()>maxi(_transfer_frame,_last_cut_frame))
	if idle_slot and _strikes and _debris_delay<=0.:
		_debris_delay = .14
		if _start_strike(_strikes.pop_front()): return
	if idle_slot and _spalls and _start_strike(_spalls.pop_front()): return
	# At most two repartitions per physics step. The new clusters enter
	# the next broad phase together, without a frame of duplicate bodies.
	var budget := 2
	for g: Cluster in clusters.duplicate():
		if g==fixed: continue
		if _pending_seams.has(g):
			var cracked: StoreyLink = _pending_seams[g]
			flex_breaks += 1
			_split(g,g.peak_level,-1,cracked.speed,cracked.at)
			budget -= 1
			if budget==0: break
			continue
		# Change collision proxies only between worker commits.
		if g.shock<1. and g.body.linear_velocity.y< -1. and g.pose.basis.y.y>.88:
			for u in g.units:
				if u.level==g.lo and _landing(g.deck(u),u,-g.body.linear_velocity.y,dt):
					budget -= 1
					break
			if budget==0: break
		if _check_motion(g,dt):
			budget -= 1
			if budget==0: break
	if idle_slot and budget==2 and _edge_queue and _edge_cooldown<=0.:
		while _edge_queue:
			if _start_strike(_edge_queue.pop_front()):
				_edge_cooldown = .055
				break
			if not _edge_front: break
