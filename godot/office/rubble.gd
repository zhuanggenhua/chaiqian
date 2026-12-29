extends Node3D
var contact_kernel
## Larger spalled masonry pieces have independent Jolt trajectories. They
## collide with the surviving structure and the ground, not each other.
const LIMIT := 144
const Body = preload("res://office/cluster_body.gd")
var pool: Array[Body] = []
var meshes: Array[ArrayMesh] = []
var shapes: Array[BoxShape3D] = []
var rng := RandomNumberGenerator.new()
var cursor := 0
var debris_material: PhysicsMaterial
var neighbors
signal brick_burst(at: Vector3,normal: Vector3,strength: float,drift: Vector3)

func _ready() -> void:
	rng.seed = 497
	debris_material = PhysicsMaterial.new()
	debris_material.friction = .85
	debris_material.bounce = .09
	var rock := ShaderMaterial.new()
	rock.shader = preload("res://office/gravel.gdshader")
	rock.set_shader_parameter("scan",preload("res://office/mineral.webp"))
	for i in 14:
		var dim := Vector3(rng.randf_range(.44,1.79),rng.randf_range(.16,.48),rng.randf_range(.34,1.28))
		if i%4==0: dim.x*=1.8
		var sh := BoxShape3D.new()
		sh.size = dim*Vector3(.8,.95,.78)
		shapes.append(sh)
		var solid := SurfaceTool.new()
		solid.begin(Mesh.PRIMITIVE_TRIANGLES)
		var n := 6+rng.randi_range(0,3)
		var loops: Array[Vector3] = []
		for layer in 2:
			for j in n:
				var angle := TAU*j/n +rng.randf_range(-.16,.16)
				var f := rng.randf_range(.80,1.07)
				loops.append(Vector3(cos(angle)*f,(-1. if not layer else 1.)*rng.randf_range(.65,1.12),sin(angle)*f)*dim*.5)
		for j in n:
			var k := (j+1)%n
			_face(solid,Vector3(0.,-.5*dim.y,0.),loops[k],loops[j],true)
			_face(solid,Vector3(0.,.5*dim.y,0.),loops[j+n],loops[k+n],true)
			_face(solid,loops[j],loops[k],loops[j+n],false)
			_face(solid,loops[k],loops[k+n],loops[j+n],false)
		solid.generate_normals()
		solid.set_material(rock)
		meshes.append(solid.commit())

func _face(st: SurfaceTool,a: Vector3,b: Vector3,c: Vector3,coat: bool) -> void:
	var intensity := rng.randf_range(.6,1.15) if coat else rng.randf_range(.29,.81)
	for v: Vector3 in [a,b,c]:
		st.set_color(Color(1.,.94,.86)*intensity)
		st.set_uv(Vector2(v.x+v.y,v.z-v.y)*.54)
		st.add_vertex(v)

func _physics_process(_dt: float) -> void:
	for i in range(pool.size()-1,-1,-1):
		var b := pool[i]
		if b.position.y>=Body.BELOW_SITE or not b.wall_hits.is_empty(): continue
		pool.remove_at(i)
		b.queue_free()
		if cursor>i: cursor -= 1

func burst(at: Vector3,n: Vector3,strength: float,drift: Vector3,masonry := false) -> void:
	if masonry:
		brick_burst.emit(at,n,strength,drift)
		return
	for i in int(3+strength*8):
		var b: Body
		if pool.size()<LIMIT:
			var idx := rng.randi_range(0,meshes.size()-1)
			b = Body.new()
			b.contact_kernel = contact_kernel
			b.site_origin = global_position
			b.loose_contact = true
			b.collision_layer = 2
			b.collision_mask = 1
			b.mass = .04
			b.physics_material_override = debris_material
			var mesh := MeshInstance3D.new()
			mesh.mesh = meshes[idx]
			b.add_child(mesh)
			var collision := CollisionShape3D.new()
			collision.shape = shapes[idx]
			b.add_child(collision)
			add_child(b)
			pool.append(b)
		else:
			b = pool[cursor]
			cursor = (cursor+1)%pool.size()
			if not b.sleeping: continue
		var dir := (n*1.42+Vector3(rng.randf_range(-1.,1.),rng.randf_range(-.4,1.2),rng.randf_range(-1.,1.))).normalized()
		var pos := at+dir*rng.randf_range(.56,2.5)
		pos.y = maxf(pos.y,.57)
		var pose := Transform3D(Basis(dir,rng.randf()*TAU),pos)
		if neighbors:
			b.wall_ids = neighbors.by_id
			b.wall_hits.clear()
			# Keep an ejected chunk on the near side of the alley. Spawning
			# inside a neighbour would create a fictitious separation impulse.
			pose.origin = neighbors.clearance(pose,b.get_child(1).shape.size)
		b.armed = true
		b.launched_at = pose.origin
		b.strike_speed = 0.
		b.max_contacts_reported = 4 if neighbors else 2
		b.transform = pose
		b.sleeping = false
		b.linear_velocity = (drift*.51+dir*rng.randf_range(2.,6.+strength*9.)).limit_length(Body.FRAGMENT_SPEED)
		b.angular_velocity = Vector3(rng.randf(),rng.randf(),rng.randf())*10.-Vector3.ONE*5.
