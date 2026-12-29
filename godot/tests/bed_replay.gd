extends SceneTree
## Set CQ_REPLAY_BED to a bed_snapshot file captured in the opening replay.
## Compare Jolt contacts on identical compound geometry, without gameplay,
## manual integration, fracture, pooling or post-step velocity correction.
const HZ := 90
var live: Array[RigidBody3D]=[]
var carried: Array[RigidBody3D]=[]
var boxes := {}
var materials := {}
var reciprocal := true
var reports := "all"
var count := 0
var mode := ""
var run_ticks := 720
var edge_override := -1
var use_native := Engine.has_singleton("OfficeJolt") and "--stock-bed" not in OS.get_cmdline_user_args()
var merge := use_native and "--no-native-merge" not in OS.get_cmdline_user_args()
var trace_fast := "--trace-fast" in OS.get_cmdline_user_args()
const Pile = preload("res://office/pile.gd")

func _initialize() -> void:
	call_deferred("_run")

func _options() -> bool:
	if Engine.physics_ticks_per_second!=HZ or ProjectSettings.get_setting("physics/3d/physics_engine")!="Jolt Physics":
		push_error("Bed replay requires Jolt at 90 Hz")
		return false
	if merge and not use_native:
		push_error("--native-merge requires OfficeJolt without --stock-bed")
		return false
	for arg in OS.get_cmdline_user_args():
		if arg in ["--no-mcp","--stock-bed","--native-merge","--no-native-merge","--trace-fast","--snapshot-limits"]: continue
		if arg=="--one-way":
			reciprocal=false
		elif arg in ["--box-edges","--mesh-edges"]:
			edge_override = int(arg=="--mesh-edges")
		elif arg.begins_with("--reports="):
			reports=arg.trim_prefix("--reports=")
			if reports not in ["all","decks","off","chips","native","adaptive"]:
				push_error("Expected --reports=all, decks, off, chips, native or adaptive")
				return false
		elif arg.begins_with("--duration="):
			var value := arg.trim_prefix("--duration=")
			if not value.is_valid_int() or value.to_int()<=0:
				push_error("Expected --duration=<positive tick count>")
				return false
			run_ticks=value.to_int()
		else:
			push_error("Unknown bed replay argument "+arg)
			return false
	return true

static func _pose(value: Variant) -> bool:
	return value is Transform3D and value.is_finite() and value.basis.determinant()>0.

static func _valid_row(row: Variant) -> bool:
	if not row is Array or row.size()!=20: return false
	for i in [0,1,10]:
		if not row[i] is bool: return false
	for i in [2,6,7,12,13]:
		if typeof(row[i]) not in [TYPE_FLOAT,TYPE_INT] or not is_finite(row[i]) or row[i]<0.: return false
	if row[2]<=0. or not _pose(row[3]): return false
	for i in [4,5,16,17]:
		if not row[i] is Vector3 or not row[i].is_finite(): return false
	for i in [8,9,15]:
		if not row[i] is int or row[i] not in [0,1]: return false
	if not row[11] is int or row[11]<0 or row[11]>=4096: return false
	if not row[14] is Array or row[14].is_empty(): return false
	for box in row[14]:
		if not box is Array or box.size()!=3 or not _pose(box[0]): return false
		if not box[1] is Vector3 or not box[1].is_finite() or box[1][box[1].min_axis_index()]<=0.: return false
		if typeof(box[2]) not in [TYPE_FLOAT,TYPE_INT] or not is_finite(box[2]) or box[2]<0.: return false
	if not row[18] is int or row[18]==0 or not row[19] is Array: return false
	for id in row[19]:
		# Older captures may contain 0 or an object omitted from this bed.
		if not id is int or id==row[18]: return false
	return true

func _read_bed() -> Array:
	var path := OS.get_environment("CQ_REPLAY_BED")
	if path.is_empty() or not FileAccess.file_exists(path):
		push_error("Specify CQ_REPLAY_BED pointing to a captured bed fixture")
		return []
	var file := FileAccess.open(path,FileAccess.READ)
	if not file or file.get_length()<4 or file.get_32()!=file.get_length()-4:
		push_error("Unreadable or incomplete bed fixture "+path)
		return []
	file.seek(0)
	var data: Variant = file.get_var(false)
	file.close()
	if not data is Array or data.is_empty():
		push_error("Expected a nonempty bed fixture")
		return []
	var seen := {}
	for i in data.size():
		var row: Variant = data[i]
		if not _valid_row(row) or seen.has(row[18]):
			push_error("Invalid or duplicate bed row "+str(i))
			return []
		seen[row[18]]=true
	return data

func _run() -> void:
	if not _options():
		quit(1)
		return
	var data := _read_bed()
	if data.is_empty():
		quit(1)
		return
	# Changes are confined to this replay process. Both paths keep
	# the same subshapes, motion quality, contact capacities and masks.
	const EDGES := "physics/jolt_physics_3d/simulation/use_enhanced_internal_edge_removal"
	if edge_override!=-1:
		ProjectSettings.set_setting(EDGES,edge_override==1)
		ProjectSettings.settings_changed.emit()
	print("BED_EDGES enhanced=",ProjectSettings.get_setting(EDGES))
	var ground := StaticBody3D.new()
	var plane := BoxShape3D.new()
	# Captured contacts straddle y=0. The lower face of a thin test
	# platform can eject partially embedded chips downward on import.
	plane.size=Vector3(300,20,300)
	ground.position.y=-10.
	PhysicsServer3D.body_add_shape(ground.get_rid(),plane.get_rid())
	root.add_child(ground)
	var space := ground.get_world_3d().space
	var jolt: Object = Engine.get_singleton("OfficeJolt") if use_native else null
	if jolt and (not jolt.connect_space(space) or not jolt.set_options(space,true,merge)):
		push_error("OfficeJolt space setup failed")
		quit(1)
		return
	var masses := PackedFloat32Array()
	var ids := {}
	var stream := reports in ["native","adaptive"]
	var kernel = preload("res://office/native_frame.gd").create() if stream else null
	var packet := PackedVector3Array([Vector3(-33,1./HZ,0)])
	var loose_count := 0
	var args := OS.get_cmdline_user_args()
	var reserved_slots := 0
	for row in data:
		var b := RigidBody3D.new()
		b.mass=row[2]
		b.transform=row[3]
		b.freeze=row[1]
		b.linear_damp=row[6]
		b.angular_damp=row[7]
		b.linear_damp_mode=row[8]
		b.angular_damp_mode=row[9]
		b.continuous_cd=row[10]
		if stream or reports=="all" or (reports=="decks" and row[0]) or (reports=="chips" and not row[0]):
			var limit: int = row[11]
			# Replay old snapshots with the current production capacities.
			# Small, unreported and sleeping bodies keep their original policy.
			if limit in [320,384] and "--snapshot-limits" not in args:
				reserved_slots += 512-limit
				limit=512
			b.max_contacts_reported=limit
		var key := Vector2(row[12],row[13])
		if not materials.has(key):
			var surface := PhysicsMaterial.new()
			surface.friction=key.x
			surface.bounce=key.y
			materials[key]=surface
		b.physics_material_override=materials[key]
		b.center_of_mass_mode=row[15]
		if row[15]: b.center_of_mass=row[16]
		b.inertia=row[17]
		b.collision_layer=1 if row[0] else (12 if row[1] else 4)
		b.collision_mask=1 if row[0] and not reciprocal else 5
		var reach := 0.
		for x in row[14]:
			reach=maxf(reach,(x[0].origin.abs()+x[1]*.5).length())
			var shape_key := Vector4(x[1].x,x[1].y,x[1].z,x[2])
			if not boxes.has(shape_key):
				var box := BoxShape3D.new()
				box.size=x[1]
				box.margin=x[2]
				boxes[shape_key]=box
			PhysicsServer3D.body_add_shape(b.get_rid(),boxes[shape_key].get_rid(),x[0])
			count+=1
		if not b.freeze:
			b.linear_velocity=row[4]
			b.angular_velocity=row[5]
			live.append(b)
			if row[0]: carried.append(b)
			if stream:
				var id := b.get_instance_id()
				PhysicsServer3D.body_set_force_integration_callback(b.get_rid(),
					Callable(kernel,"sample_released" if row[0] else "sample_loose"),id)
				if not row[0]:
					packet.append(Pile._key(id))
					packet.append(Vector3(reach,0,b.max_contacts_reported if reports=="adaptive" else 0))
					loose_count+=1
		ids[row[18]]=b
	var exceptions := 0
	var omitted := 0
	for row in data:
		var b: RigidBody3D=ids[row[18]]
		for id in row[19]:
			if ids.has(id):
				b.add_collision_exception_with(ids[id])
				exceptions+=1
			else:
				omitted+=1
		root.add_child(b)
		if jolt and not b.freeze:
			if not jolt.tag(b.get_rid(),2 if row[0] else (3 if row[14].size()>1 else 1)):
				push_error("OfficeJolt body registration failed")
				jolt.disconnect_space(space)
				quit(1)
				return
			masses.append(row[2])
	print("BED_STORAGE extra_slots=",reserved_slots)
	mode="mutual" if reciprocal else "one-way"
	print("BED_SCENE authority=",mode," reports=",reports," bodies=",data.size()," live=",live.size()," decks=",carried.size()," boxes=",count,
		" exception_links=",exceptions," omitted_links=",omitted)
	await physics_frame
	if jolt: jolt.finish_step(space)
	var initial: Dictionary = jolt.counters(space) if jolt else {}
	var start := Time.get_ticks_usec()
	var prev := start
	var window := PackedInt64Array()
	var peak := 0.
	var top := 0.
	var spikes := 0
	var elapsed := 0
	var minimum := 0.
	var quiet := {}
	var wakes := 0
	var last := {}
	var pairs := PackedInt64Array()
	var first_us := 0
	var poll := PackedVector3Array([Vector3(-32,0,0)])
	var decks := PackedVector3Array([Vector3(-50,0,0)])
	if stream: packet[0].z=loose_count
	for i in range(1,run_ticks+1):
		await physics_frame
		if jolt: jolt.finish_step(space)
		if stream:
			kernel.solve(poll)
			kernel.solve(decks)
			kernel.solve(packet)
			if i==1:
				packet.resize(loose_count+1)
				packet[0].z=0
		var now:=Time.get_ticks_usec()
		if i%2: first_us=now-prev
		else: pairs.append(first_us+now-prev)
		window.append(now-prev)
		elapsed+=now-prev
		var hot := 0
		var asleep := 0
		var energy := 0.
		for b in live:
			if b.sleeping:
				asleep+=1
			var v:=b.linear_velocity
			var q:=v.length_squared()
			energy+=.5*b.mass*q
			peak=maxf(peak,q)
			top=maxf(top,v.y)
			if q>144.:
				spikes+=1
				if quiet.get(b,0)>45: wakes+=1
				if trace_fast and spikes<=4:
					var direct := PhysicsServer3D.body_get_direct_state(b.get_rid())
					print("BED_FAST step=",i," index=",live.find(b)," mass=",b.mass," quiet=",quiet.get(b,0)," previous=",last.get(b)," v=",v," pos=",b.position," spin=",b.angular_velocity," contacts=",direct.get_contact_count())
					for c in mini(3,direct.get_contact_count()):
						var other := direct.get_contact_collider_object(c) as RigidBody3D
						print("BED_HIT normal=",direct.get_contact_local_normal(c)," impulse=",direct.get_contact_impulse(c)," other=",other.mass if other else 0.," velocity=",direct.get_contact_collider_velocity_at_position(c))
			if trace_fast: last[b]=v
			if q>.01: hot+=1
			quiet[b]=quiet.get(b,0)+1 if q<.01 else 0
			minimum=minf(minimum,b.position.y)
		if i%HZ==0 or i==run_ticks:
			window.sort()
			print("BED t=",snappedf(float(i)/HZ,.001)," median=",window[(window.size()-1)/2]," p95=",window[ceili(window.size()*.95)-1]," max=",window[-1],
				" peak=",snappedf(sqrt(peak),.01)," up=",snappedf(top,.01)," fast=",spikes,
				" woke_fast=",wakes," awake=",live.size()-asleep," moving=",hot,
				" energy=",snappedf(energy,.01)," low=",snappedf(minimum,.01))
			peak=0.
			top=0.
			spikes=0
			window.clear()
		prev=Time.get_ticks_usec()
	var wall := Time.get_ticks_usec()-start
	if not pairs.is_empty():
		pairs.sort()
		var slow := 0
		for us in pairs:
			if us*60>1000000: slow+=1
		print("BED_PAIRS count=",pairs.size()," p95_us=",pairs[ceili(.95*pairs.size())-1]," max_us=",pairs[-1]," missed=",slow)
	if kernel and OS.has_environment("CQ_DIRECT_CONTACTS"):
		var readback: PackedVector3Array = kernel.solve(PackedVector3Array([Vector3(-66,0,0),Vector3.ZERO,Vector3.ZERO]))
		print("BED_VIEW ",readback)
		if OS.get_environment("CQ_DIRECT_CONTACTS")=="2" and (readback[0].z!=1. or readback[2].x<=0. or readback[2].y>0.):
			push_error("Missing or inconsistent direct contact view")
			quit(1)
			return
	if jolt:
		var stats: Dictionary = jolt.counters(space)
		var wrong := 0
		for i in live.size():
			var stored: float = PhysicsServer3D.body_get_param(live[i].get_rid(),PhysicsServer3D.BODY_PARAM_MASS)
			if not is_equal_approx(live[i].mass,masses[i]) or not is_equal_approx(stored,masses[i]): wrong+=1
		var changed := int(stats.get("modified",0))-int(initial.get("modified",0))
		var merged := maxi(initial.get("merged",0),stats.get("merged",0))
		print("BED_JOLT ",stats," initial_merged=",initial.get("merged",0)," changed=",changed," wrong_mass=",wrong)
		jolt.disconnect_space(space)
		if not stats.get("connected",false) or not stats.get("enabled",false) or stats.get("tags",0)!=live.size() or changed<=0 or wrong or stats.get("merge",false)!=merge or (merge and reports=="all" and merged==0):
			push_error("Missing native contact conditioning or changed material mass")
			quit(1)
			return
	print("BED_END mode=",mode," reports=",reports," ms=",elapsed*.001," elapsed=",wall*.001," jolt=",use_native," merge=",merge)
	quit(0)
