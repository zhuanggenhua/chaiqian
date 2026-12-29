extends SceneTree
## Rendered readback check for --whole-pages. Do not use as a timing sample.
## Paused scene exercises the pre-draw barrier with no intervening physics.
const Pile = preload("res://office/pile.gd")
const Native = preload("res://office/native_frame.gd")
var failures := 0
var reads := 0

func _initialize() -> void:
	call_deferred("_run")

func check(ok: bool,label: String) -> void:
	if ok: return
	failures += 1
	if failures<=5: push_error(label)

func _birth(pile: Pile,index: int) -> Pile.Piece:
	# Keep all instances in one variant so the 129th needs a second page.
	pile._rng.seed = 149
	var pose := Transform3D(Basis(Vector3.UP,index*.2),Vector3(index,4,-1))
	pile._spawn(pose,Vector3(.28+index*.0001,.45,.61),Pile.METAL,Vector3.ZERO,Vector3.ZERO,index%3,false)
	return pile._pool.back()

func _read(pile: Pile,page: MultiMesh) -> void:
	# Read once per page, without attaching a sparse cache to the mesh.
	var buf := page.buffer
	check(buf.size()==16*Pile.BATCH,"Rubble buffer size")
	if buf.size()!=16*Pile.BATCH: return
	for p in pile._pieces:
		if p.batch!=page: continue
		var j := p.slot*16
		var basis := Basis(Vector3(buf[j],buf[j+4],buf[j+8]),
			Vector3(buf[j+1],buf[j+5],buf[j+9]),Vector3(buf[j+2],buf[j+6],buf[j+10]))
		var pose := Transform3D(basis,Vector3(buf[j+3],buf[j+7],buf[j+11]))
		var detail := Color(buf[j+12],buf[j+13],buf[j+14],buf[j+15])
		check(p.slot<page.visible_instance_count,"Hidden occupied slot")
		check(pose.is_equal_approx(p.transform.scaled_local(p.size)),"Slot pose %d"%p.slot)
		check(detail.is_equal_approx(p.detail),"Slot material %d"%p.slot)
		reads += 1

func _run() -> void:
	if DisplayServer.get_name()=="headless":
		push_error("PILE_PAGES requires a renderer")
		quit(2)
		return
	paused = true
	var pile := Pile.new()
	pile.kernel = Native.create()
	root.add_child(pile)
	pile.prepare_stream()
	var first := _birth(pile,0)
	if not pile._whole_pages or not pile._stream:
		push_error("PILE_PAGES needs --whole-pages and a matching OfficeKernel")
		pile.free()
		quit(2)
		return
	var page := first.batch
	await RenderingServer.frame_post_draw
	check(pile.uploads==1,"Sparse birth not sent once")
	_read(pile,page)
	for i in range(1,129): _birth(pile,i)
	var last: Pile.Piece = pile._pool.back()
	var other := last.batch
	check(page!=other and last.slot==0,"Page rollover")
	first.sleeping = true
	last.position.y += 1.
	pile._pool.pop_back()
	pile._park(last)
	await RenderingServer.frame_post_draw
	check(pile.uploads==3,"Last park was not published")
	_read(pile,page)
	_read(pile,other)
	pile._draw_pending = true
	await RenderingServer.frame_post_draw
	check(pile.uploads==4,"Unchanged parked page should be retained")
	_read(pile,other)
	pile._activate(last,Vector3.ZERO,Vector3.ZERO)
	last.position.z -= 1.
	await RenderingServer.frame_post_draw
	check(pile.uploads==6,"Wake not published")
	_read(pile,other)
	pile._pool.pop_back()
	pile._retire(last)
	await RenderingServer.frame_post_draw
	check(pile.uploads==8,"Last retirement was not published")
	var buf := other.buffer
	check(buf.size()==16*Pile.BATCH,"Retired buffer unavailable")
	for i in mini(buf.size(),16): check(buf[i]==0.,"Retired slot visible")
	var replacement := _birth(pile,130)
	check(replacement.batch==other and replacement.slot==0,"Vacant slot not reused")
	pile._pool.pop_back()
	pile._retire(replacement)
	var current := _birth(pile,131)
	check(current.batch==other and current.slot==0,"Same-frame reuse lost")
	await RenderingServer.frame_post_draw
	check(pile.uploads==10,"Multiple writes to one page in one draw")
	_read(pile,page)
	_read(pile,other)
	print("PILE_PAGES reads=",reads," uploads=",pile.uploads," errors=",failures)
	pile.free()
	quit(int(failures>0))
