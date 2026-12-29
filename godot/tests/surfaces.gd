extends SceneTree
## Controlled material coupons: the *same* real facade member at the
## *same* location receives the same input under each response rule.
const Tower = preload("res://office/tower.gd")
var fails := 0
var received := {}

func _initialize() -> void:
	call_deferred("_test")

func expect(ok: bool,reason: String) -> void:
	if not ok:
		fails += 1
		push_error(reason)

func _measured(_at: Vector3,_n: Vector3,kind: int,energy: float) -> void:
	received[kind] = energy

func _case(kind: int) -> float:
	var t := Tower.new()
	root.add_child(t)
	var contact := t.ray(Vector3(2.36,5.32,-18.),Vector3.BACK)
	var p: Tower.Part = contact.part
	expect(p.material==Tower.Surface.GLASS,"Expected to sample a real glass pane")
	p.material = kind
	t.material_break.connect(_measured)
	received.clear()
	expect(t.detonate(p.pos,Vector3.FORWARD,1.63),"Coupon test needs a hit")
	await t.completed
	var fraction := p.fraction
	var before := t.salvage
	print("COUPON material=",kind," remaining=",fraction," cells=",p.vox.count," emitted=",received.has(kind))
	expect(received.has(kind) and received[kind]>0.,"Missing surface feedback")
	if kind==Tower.Surface.GLASS:
		expect(not p.alive and not p.vox.count,"Severely damaged glass should leave its opening clear")
	if t.detonate(p.pos,Vector3.FORWARD,1.63): await t.completed
	expect(is_equal_approx(before,t.salvage),"Empty volume cannot pay a second time")
	t.queue_free()
	await physics_frame
	return fraction

func _test() -> void:
	var glass := await _case(Tower.Surface.GLASS)
	var stone := await _case(Tower.Surface.CONCRETE)
	var steel := await _case(Tower.Surface.STEEL)
	expect(glass<stone and stone<steel,"Glass, stone and steel must not take identical damage")
	print("MATERIAL failures=",fails)
	quit(int(fails>0))
