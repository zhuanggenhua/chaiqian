extends SceneTree
## godot --headless --path godot --fixed-fps 90 --script res://tests/remnant_mesh.gd
const T = preload("res://office/tower.gd")
const MeshTransfer = preload("res://office/remnant_mesh.gd")
var checks := 0
var failures := 0

func check(ok: bool,label: String) -> void:
	checks += 1
	if not ok:
		failures += 1
		push_error(label)

func _initialize() -> void:
	call_deferred("_run")

func _run() -> void:
	var t := T.new()
	root.add_child(t)
	t.set_physics_process(false)
	var parent := t.unit_of[113]
	var panel := t.floors[113]
	t.front.request(panel,Vector3(-3.24,0,-1.75),Vector3(3.24,0,1.75),3)
	var deadline := Time.get_ticks_msec()+2400
	while t.front.running() and Time.get_ticks_msec()<deadline:
		t.front.run(t)
		if t.front.running(): OS.delay_msec(1)
	check(not t.front.running() and parent.leaves.size()==1 and panel.patch!=null,"Missing real slab cut")
	if not t.front.running() and parent.leaves:
		_exercise(t)
	t.queue_free()
	await physics_frame
	print("REMNANT_MESH checks=",checks," failures=",failures)
	quit(int(failures>0))

func _exercise(t: T) -> void:
	var cells := PackedInt32Array([122,121,117,118,114,113])
	var a := t.unit_of[113]
	var b := t.unit_of[114]
	var c := t.unit_of[121]
	var d := t.unit_of[122]
	var wing := a.leaves[0]
	var donors := [a,b,c] if c==d else [a,b,c,d]
	var incoming := Transform3D(Basis(Vector3.BACK,.23),Vector3(.12,1.57,-.04))
	check(not MeshTransfer.transfer(t,PackedInt32Array([113,129]),incoming) and t.unit_of[113]==a,"Cross-storey move was not atomic")
	a.draw.transform = Transform3D(Basis(Vector3.UP,.07),Vector3(.22,.45,0))
	b.draw.transform = Transform3D(Basis(Vector3.RIGHT,.04),Vector3(.07,-.21,.13))
	t.begin_flex()
	t.flex_edge(a,b,a.draw.transform,b.draw.transform,1.)
	t.end_flex()
	check(a.plate.active and b.plate.active,"Expected a live plate displacement")
	var fold := t._load_panel(a,t.floors[113],true,1.25)
	for i in 6:
		fold.strain(1.25)
		fold.advance(1./90.)
	t.shorten_post(t.columns[114],.16)
	for p in a.parts:
		if p.cell==113 and p.material==T.Surface.GLASS:
			t._stress_skin(p,a,p.pos,.3,false)
			break
	var mass := 0.
	var pose := {}
	var colours := {}
	var before := {}
	var original_slot := {}
	var patches := {}
	var materials := {}
	for old: T.Unit in donors:
		old.weigh()
		mass += old.mass
		for p in old.parts:
			if p.cell not in cells: continue
			before[p] = old
			original_slot[p] = p.index
			pose[p] = old.draw.transform*Transform3D(p.surface_basis(p.pos),p.deformed_point(p.pos))
			colours[p] = Color(fposmod(p.code.r,4.),p.code.g,p.code.b,p.code.a)
			materials[p.material] = true
			if p.patch: patches[p] = p.patch
	var price := t.salvage
	var child := MeshTransfer.transfer(t,cells,incoming)
	check(child!=null,"Transfer rejected a connected multi-bay group")
	if not child: return
	check(child.remnant and child.quadrant==0 and child.level==7 and child.ids.size()==6,"Wrong remnant identity")
	check(child not in t.units and not child.plate.active and child.draw.get_parent()==t,"Remnant shares the parent plate field")
	check(child.parts.size()==before.size() and materials.size()==3 and patches.size()>=2,"Missing material, wing or member")
	check(a.leaves.is_empty() and wing in child.leaves and wing.index==-1 and a.folds.is_empty(),"Donor retained hinge or wing")
	var batch := child.draw.multimesh
	check(batch.mesh==a.draw.multimesh.mesh and batch!=a.draw.multimesh and batch.use_custom_data,"Wrong independent batch")
	check(batch.instance_count==child.parts.size()-child.leaves.size(),"Voxel wing allocated a box")
	var indices := {}
	for p in child.parts:
		var old: T.Unit = before[p]
		var orig: Transform3D = pose[p]
		check(t.unit_of[p.cell]==child and p not in old.parts and p.cell not in old.ids and not old.strips.has(p.cell),"Stale donor reference")
		check(child.strips.has(p.cell) and not p.plate and p.code==colours[p] and floori(p.code.r)==p.kind,"Lost detail, damage or material code")
		check((incoming*p.deformed_point(p.pos)).distance_to(orig.origin)<.00005 and
				(incoming.basis*p.surface_basis(p.pos)).is_equal_approx(orig.basis),"World centre or orientation changed")
		check(child.envelope.grow(.0001).encloses(p.frame*p.visible_bounds()),"Member outside remnant envelope")
		if not p.branch:
			check(p.index>=0 and p.index<batch.instance_count and not indices.has(p.index),"Duplicate instance slot")
			indices[p.index] = true
		if p.patch:
			check(p.patch==patches[p] and p.patch.get_parent()==child.draw and p.patch.transform.is_equal_approx(p.patch_transform()),"Wrong patch binding")
			check(p.patch.global_transform.origin.distance_to(orig.origin)<.00005,"Patch popped on handoff")
			check(p.patch.get_instance_shader_parameter("plate_row")==-1 and
					p.patch.get_instance_shader_parameter("patch_id")==Vector4(p.code.r,p.code.g,p.code.b,p.code.a),"Patch carries stale shader row or code")
		if RenderingServer.get_rendering_device()!=null and not p.branch:
			check(old.draw.multimesh.get_instance_transform(original_slot[p]).basis.x.is_zero_approx(),"Duplicate box in original batch")
			check(batch.get_instance_custom_data(p.index)==p.code,"Wrong GPU palette")
			var local := batch.get_instance_transform(p.index)
			if p.vox:
				check(local.basis.x.is_zero_approx(),"Duplicate box under patch")
			else:
				check((incoming*local.origin).distance_to(orig.origin)<.00005 and
						local.basis.get_scale().is_equal_approx(p.visible_bounds().size),"Box lost its local pose or scale")
	var total := child.mass
	for old: T.Unit in donors: total += old.mass
	check(is_equal_approx(total,mass) and price==t.salvage,"Transfer changed mass or cash")
	check(is_equal_approx(t.columns[114].loss(),.16),"Lost axial shortening")
	var frozen := t.columns[114]
	var transform := frozen.frame
	var cap := frozen.pos+Vector3.UP*frozen.size.y*.5
	var fixed_point := frozen.deformed_point(cap)
	t.shorten_post(frozen,frozen.shortening+.07)
	check(frozen.fitted and frozen.frame==transform and is_equal_approx(frozen.loss(),.23),"Impact removed carrier frame")
	check(frozen.deformed_point(cap).is_equal_approx(fixed_point),"Crushing moved the attached end")
	var second := MeshTransfer.transfer(t,PackedInt32Array([121,122]),incoming)
	check(second and second.quadrant==2 and second.ids.size()==2 and child.ids.size()==4,"Further split reused wrong quadrant")
	check(second and is_equal_approx(total,second.mass+child.mass+a.mass+b.mass+c.mass+d.mass),"Repeat split changed mass")
