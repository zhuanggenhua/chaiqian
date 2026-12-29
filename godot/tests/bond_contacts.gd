extends SceneTree
## --headless --path godot --fixed-fps 90 --script res://tests/bond_contacts.gd
const Tower = preload("res://office/tower.gd")
var checks := 0
var failures := 0

func _initialize() -> void:
	call_deferred("_run")

func check(ok: bool,why: String) -> void:
	checks += 1
	if not ok:
		failures += 1
		if failures<10: push_error(why)

func _run() -> void:
	var t := Tower.new()
	root.add_child(t)
	t.set_physics_process(false)
	await physics_frame
	var bonds = t._bond_contacts
	if not bonds:
		push_error("This test needs the bonded contact path")
		quit(1)
		return
	check(bonds.installed==64,"Expected the current office's 64 full-width pairs")
	for pair in bonds._joints:
		check(pair.a.level==pair.b.level and pair.first!=pair.second,"Non-coplanar exclusion")
		check(pair.first in pair.second.get_collision_exceptions(),"Missing bonded peer")
		check(pair.second in pair.first.get_collision_exceptions(),"Missing reverse peer")
		check(pair.edges.size()==pair.expected,"Only partially supported pair")
	var before: int = bonds.active
	bonds.open(1,2)
	bonds.open(5,6)
	var a: PhysicsBody3D = t._standing[t.unit_of[1]].tile
	var b: PhysicsBody3D = t._standing[t.unit_of[2]].tile
	check(bonds.active==before-1 and not a in b.get_collision_exceptions() and not b in a.get_collision_exceptions(),"First open must restore both directions exactly once")
	var selected = bonds._joints.back()
	var set := {}
	set[selected.a] = 0
	set[selected.b] = 0
	bonds.handoff(set)
	check(selected.live,"Internal pair lost contact policy on shared release")
	set.erase(selected.b)
	bonds.handoff(set)
	check(not selected.live and selected.first not in selected.second.get_collision_exceptions(),"Free slab cannot touch a supported neighbour")
	for pair in bonds._joints:
		if not pair.live: continue
		bonds.edit(pair.a)
		check(not pair.live and pair.first not in pair.second.get_collision_exceptions(),"Edited face stayed excluded")
	check(bonds.active==0 and bonds.restored==bonds.installed,"Contact exception leak")
	var u := t.unit_of[0]
	var prev := u.draw.transform
	var mid := prev.translated(Vector3.RIGHT)
	var last := prev.translated(Vector3.FORWARD)
	u.motion = mid
	check(u.motion==mid and u.draw.transform==prev,"First substep published early")
	u.motion = last
	check(u.motion==last and u.draw.transform==prev,"Second substep missing from physics or published early")
	t.publish_motion()
	check(u.draw.transform==last and u.motion==last and not u.pending,"Render snapshot stale")
	t.queue_free()
	await physics_frame
	print("BONDED_CONTACTS checks=",checks," failures=",failures)
	quit(int(failures!=0))
