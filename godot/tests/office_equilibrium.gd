extends SceneTree
## An unloaded level has to sustain its own weight before any player input.
const T = preload("res://office/tower.gd")
func _initialize() -> void:
	call_deferred("_measure")

func _measure() -> void:
	var t: T = T.new()
	t.individual_bays = true
	t.site_id = T.TRANSFER_OFFICE
	root.add_child(t)
	var peak: float = 0.
	var ok: bool = true
	for tick in 360:
		var lift: float = 0.
		var which: int = -1
		var spin: float = 0.
		for u in t._standing:
			var node: T.FloorFrame.Support = t._standing[u]
			if node.offset.length()>lift:
				lift = node.offset.length()
				which = u.ids[0]
			spin = maxf(spin,node.spin.length())
		peak = maxf(peak,lift)
		if tick<10 or tick%60==0 or t._standing.size()!=244:
			print("REST_TICK n=",tick," fixed=",t._standing.size()," body=",which," shift=",lift," spin=",spin," reserve=",t.reserve," worst=",t.worst," torn=",t.torn_ties)
		if t._standing.size()!=244 or not is_finite(peak) or t.torn_ties>0 or peak>.03:
			ok = false
			break
		await physics_frame
	print("REST_END ok=",ok," peak=",peak)
	t.queue_free()
	await physics_frame
	await physics_frame
	quit(int(not ok))
