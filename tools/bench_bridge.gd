extends "res://tests/bridge_stream.gd"
## godot --headless --path godot --script ../tools/bench_bridge.gd
## Time the complete step, including extraction, native calls and writeback.
## Same dependencies as the endpoint correctness fixture, outside the PCK.

func _initialize() -> void:
	var kernel: Object = ClassDB.instantiate("OfficeKernel")
	if kernel == null:
		quit(1)
		return
	for bundles in [1, 3]:
		_measure(kernel, bundles)
	quit(int(errors>0))

func _measure(kernel: Object, bundles: int) -> void:
	const PAIRS := 48
	const WARMUP := 20
	const TRIALS := 240
	var t := Fixture.new()
	t.kernel = kernel
	var script := Steel.new()
	var batch := Steel.new()
	script._bridge_mode = 0
	batch._bridge_mode = 1
	batch._bridge_audit = false
	var active := {}
	var movers: Array[Structure.Unit] = []
	for i in PAIRS:
		var a := Structure.Unit.new()
		var b := Structure.Unit.new()
		b.level = 1
		movers.append(b)
		for body: Structure.Unit in [a,b]:
			body.mass = 6.
			body.pending = true
			body.buffered = true
			var d := Structure.Cluster.new()
			d.frame_center = Vector3(body.level*2.,1.,1.)
			d.frame_v = Vector3(.1,.07,.1)
			d.frame_spin = Vector3(.01,-.02,.03)
			d.frame_inertia = Basis.from_scale(Vector3(.17,.10,.23))
			d.inverse_mass = 1./body.mass
			active[body] = d
		var p := Structure.Part.new()
		var q := Structure.Part.new()
		p.cell = i*2
		q.cell = i*2+1
		for slab: Structure.Part in [p,q]:
			slab.size = Vector3(4.,.35,4.)
			slab.fitted = true
			slab.frame = Transform3D(Basis(Vector3.FORWARD,.05),Vector3.UP*.028)
			slab.fit_loss = .02
			slab.shortening = .025
			slab.plate = Plate.new()
			slab.plate.active = true
			for k in 25:
				slab.plate.grid.append(Vector3.UP*(.005*(k%5)))
		if i%2:
			var fold := Steel.Fold.new(p,a,true,1.)
			fold.omega = .13
			t._folds[p.cell] = fold
		for side in bundles:
			var anchor := Vector3.RIGHT+Vector3.BACK*(side-1)
			for group: Steel in [script,batch]:
				group.attach_bundle(a,b,p,q,anchor,anchor+Vector3.RIGHT,Vector3.BACK,.82,.7)

	var us := [[],[]]
	for trial in WARMUP+TRIALS:
		for i in PAIRS:
			var gap := .29+.12*sin(.11*trial+.03*i)
			movers[i].motion = Transform3D(Basis(Vector3.FORWARD,.06), Vector3.RIGHT*gap)
		var force := Vector3.ZERO
		var torque := Vector3.ZERO
		for n in 2:
			var which := (trial+n)%2
			var target := batch if which else script
			t.force = Vector3.ZERO
			t.moment = Vector3.ZERO
			var start := Time.get_ticks_usec()
			target.step(t,active)
			var took := Time.get_ticks_usec()-start
			if trial>=WARMUP: us[which].append(took)
			if not n:
				force = t.force
				torque = t.moment
			else:
				check(force==t.force and torque==t.moment and script.work==batch.work,"Bridge force or work")
	var expected := PAIRS*bundles*3
	check(batch.bridge_rows==(TRIALS+WARMUP)*expected and not script.bridge_rows,"Unexpected solver path")
	check(batch.loaded>0 and not batch.ruptured,"Unexpected fixture load")
	for row: Array in us: row.sort()
	print("LINK_BENCH links=",expected," trials=",TRIALS," us script median/p95=",us[0][119],"/",us[0][227],
		" batch median/p95=",us[1][119],"/",us[1][227]," errors=",errors)
	script.free()
	batch.free()
	t.free()
