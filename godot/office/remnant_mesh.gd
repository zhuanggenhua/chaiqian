extends RefCounted
## Transfer existing members into a single moving batch. The caller owns
## force paths, body replacement and retirement of any emptied carriers.
const S = preload("res://office/structure.gd")

static func transfer(tower: Node3D, cells: PackedInt32Array, pose: Transform3D) -> S.Unit:
	var source := tower as S
	if not source or source.village or cells.is_empty(): return null
	var selected := {}
	var donors: Array[S.Unit] = []
	var first := cells[0]
	# Validate the whole move before touching either side. Cell ids keep
	# their floor and original material coordinates after the split.
	for id in cells:
		if id<0 or id>=source.unit_of.size() or id>>4!=first>>4 or selected.has(id): return null
		var old := source.unit_of[id]
		if not old or old.retired or id not in old.ids: return null
		if old not in donors: donors.append(old)
		first = mini(first,id)
		selected[id] = true

	var child := S.Unit.new()
	child.remnant = true
	child.level = first>>4
	child.quadrant = ((first>>1)&1)+((first>>2)&2)
	child.plate = S.Plate.new()
	child.plate.pose = pose
	var inverse := pose.affine_inverse()
	var slots := 0
	for old in donors:
		var relative := inverse*old.motion
		var keep: Array[S.Part] = []
		for p in old.parts:
			if not selected.has(p.cell):
				keep.append(p)
				continue
			if p.branch:
				old.leaves.erase(p)
				child.leaves.append(p)
			else:
				# Neither hide_part nor a new Part is appropriate here. The
				# same material, score, occupancy and damage history survive.
				old.draw.multimesh.set_instance_transform(p.index,Transform3D(Basis.from_scale(Vector3.ZERO),p.pos))
				p.index = slots
				slots += 1
			if p.role==1: old.folds.erase(p)
			_freeze(p,relative)
			var box := p.frame*p.visible_bounds()
			child.bounds = box if child.parts.is_empty() else child.bounds.merge(box)
			child.parts.append(p)
		old.parts = keep
		old.spall_table.clear()
		old.tile_dirty = true
		old.flex_revision += 1
		old.weigh()
		child.divided = child.divided or old.divided
	for id in cells:
		var old := source.unit_of[id]
		old.ids.erase(id)
		if old.strips.has(id):
			child.strips[id] = old.strips[id]
			old.strips.erase(id)
		child.ids.append(id)
		source.unit_of[id] = child

	child.envelope = child.bounds
	child.weigh()
	var batch := MultiMesh.new()
	batch.transform_format = MultiMesh.TRANSFORM_3D
	batch.use_custom_data = true
	batch.mesh = donors[0].draw.multimesh.mesh
	batch.instance_count = slots
	batch.custom_aabb = child.envelope
	child.draw = MultiMeshInstance3D.new()
	child.draw.multimesh = batch
	child.motion = pose
	source.add_child(child.draw)
	for p in child.parts:
		if not p.branch:
			var size := p.visible_bounds().size if p.alive and not p.vox else Vector3.ZERO
			var basis := p.frame.basis*Basis.from_scale(size)
			batch.set_instance_transform(p.index,Transform3D(basis,p.deformed_point(p.pos)))
			batch.set_instance_custom_data(p.index,p.code)
		if p.patch:
			p.patch.reparent(child.draw,false)
			p.patch.set_instance_shader_parameter("plate_row",-1)
			p.patch.set_instance_shader_parameter("patch_id",Vector4(p.code.r,p.code.g,p.code.b,p.code.a))
			p.patch.transform = p.patch_transform()
	return child

# The parent shader combines a per-strip hinge with a nonlinear plate
# field. Sample its centre and tangent before dropping that parent row.
# Preserve axial shortening separately so future cuts stay in rest space.
static func _freeze(p: S.Part, relative: Transform3D) -> void:
	var point := relative*p.deformed_point(p.pos)
	var axes := relative.basis*p.surface_basis(p.pos)
	p.fit_loss = p.loss()
	p.fitted = true
	p.frame = Transform3D(axes,point-axes*p.visible_bounds().get_center())
	if p.plate:
		p.code.r = fposmod(p.code.r,4.)
		p.plate = null
