extends SceneTree
## Dev helper: generate a map and write a shaded-relief preview with features.
## tools/godot.sh --headless -s res://world/tools/preview.gd -- --biome levant --seed 1187 --size 1536

const Gen = preload("res://world/gen/terrain_gen.gd")


func _init() -> void:
	var args := {}
	var a := OS.get_cmdline_user_args()
	for i in range(0, a.size() - 1, 2):
		args[a[i].trim_prefix("--")] = a[i + 1]
	var g := Gen.new()
	var t0 := Time.get_ticks_msec()
	g.setup(int(args.get("seed", "1187")), StringName(args.get("biome", "levant")), float(args.get("size", "1536")))
	g.plan()
	g.make_tiles()
	var tr := Time.get_ticks_msec()
	_run(g.raw_workers(int(args.get("noise_threads", "6"))))
	g.collect_raw(_last)
	var tr2 := Time.get_ticks_msec()
	_run(g.coarse_workers(g.threads))
	g.collect_coarse(_last)
	print("raw %d ms  coarse-features %d ms" % [tr2 - tr, Time.get_ticks_msec() - tr2])
	var t1 := Time.get_ticks_msec()
	g.route_roads()
	g.rasterize_roads()
	var t2 := Time.get_ticks_msec()
	_run(g.tx_workers(g.threads))
	g.collect_tx(_last)
	_run(g.fine_workers(g.threads))
	g.collect_fine(_last)
	var t3 := Time.get_ticks_msec()
	_run(g.ctl_workers(g.threads))
	g.collect_ctl(_last)
	var t4 := Time.get_ticks_msec()
	print("coarse %d ms  roads %d ms  fine %d ms  ctl %d ms  total %d ms  timings=%s" % [t1 - t0, t2 - t1, t3 - t2, t4 - t3, t4 - t0, g.timings])
	print("villages=%d roads=%d crossings=%s" % [g.villages.size(), g.roads.size(), g.crossings.map(func(c): return [c.kind, c.pos])])
	var hmin := INF
	var hmax := -INF
	for v in g.h:
		hmin = minf(hmin, v)
		hmax = maxf(hmax, v)
	print("height range %.1f .. %.1f" % [hmin, hmax])
	_write(g, args.get("out", "D:/myGame/TheLastCrusade/Crusade/tools/out/world/preview_%s.png" % g.biome))
	quit()


var _last: Array = []


func _run(ws: Array) -> void:
	var ts: Array[Thread] = []
	for w in ws:
		var t := Thread.new()
		t.start(w.run)
		ts.append(t)
	for t in ts:
		t.wait_to_finish()
	_last = ws


func _write(g: Gen, path: String) -> void:
	var s := 2   # 1 px = 2 m
	var w := g.m
	var img := Image.create_empty(w, w, false, Image.FORMAT_RGB8)
	var sun := Vector3(-0.6, 0.55, -0.45).normalized()
	for b in w:
		for a in w:
			var i := a * s
			var j := b * s
			var x := -g.half + i
			var z := -g.half + j
			var hc := g.height_at(x, z)
			var nx := g.height_at(x - 1.0, z) - g.height_at(x + 1.0, z)
			var nz := g.height_at(x, z - 1.0) - g.height_at(x, z + 1.0)
			var nrm := Vector3(nx, 2.0, nz).normalized()
			var shade := clampf(nrm.dot(sun), 0.0, 1.0) * 0.85 + 0.15
			var k := b * w + a
			var road := g.ctl_a[k * 4] / 255.0
			var field := g.ctl_a[k * 4 + 1] / 255.0
			var wet := g.ctl_a[k * 4 + 2] / 255.0
			var rock := g.ctl_b[k * 4 + 1] / 255.0
			var sand := g.ctl_b[k * 4 + 2] / 255.0
			var col := Color(0.62, 0.55, 0.36).lerp(Color(0.35, 0.45, 0.22), wet * 0.8)
			col = col.lerp(Color(0.86, 0.76, 0.55), sand)
			col = col.lerp(Color(0.55, 0.52, 0.5), rock)
			col = col.lerp(Color(0.45, 0.32, 0.2), field)
			col = col.lerp(Color(0.78, 0.66, 0.48), road)
			var wm := g.wmask[k]
			if wm == 2:
				col = Color(0.1, 0.25, 0.4)
			elif wm == 1:
				col = Color(0.25, 0.45, 0.55)
			# contour lines every 5 m
			var contour := 1.0 - 0.25 * (1.0 - smoothstep(0.0, 0.25, absf(fposmod(hc, 5.0) - 2.5) - 2.2))
			img.set_pixel(a, b, Color(col.r * shade * contour, col.g * shade * contour, col.b * shade * contour))
	for s2 in g.slots:
		var p: Vector3 = s2.pos
		_dot(img, g, Vector2(p.x, p.z), 12, Color.RED)
	for v in g.villages:
		_dot(img, g, v.pos, 8, Color.YELLOW)
	for c in g.crossings:
		_dot(img, g, c.pos, 5, Color.MAGENTA if c.kind == &"bridge" else Color.CYAN)
	img.save_png(path)
	print("wrote ", path)


func _dot(img: Image, g: Gen, p: Vector2, r: int, c: Color) -> void:
	var a := int((p.x + g.half) / 2.0)
	var b := int((p.y + g.half) / 2.0)
	for y in range(-r, r + 1):
		for x in range(-r, r + 1):
			if x * x + y * y <= r * r and a + x >= 0 and b + y >= 0 and a + x < g.m and b + y < g.m:
				img.set_pixel(a + x, b + y, c)
