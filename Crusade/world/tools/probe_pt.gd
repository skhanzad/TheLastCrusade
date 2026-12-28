extends SceneTree
## Dev helper: print generator data around a point. -- --x 260 --z -146
const Gen = preload("res://world/gen/terrain_gen.gd")
func _init() -> void:
	var a := OS.get_cmdline_user_args()
	var args := {}
	for i in range(0, a.size() - 1, 2):
		args[a[i].trim_prefix("--")] = a[i + 1]
	var g := Gen.new()
	g.setup(int(args.get("seed", "1187")), StringName(args.get("biome", "levant")), float(args.get("size", "1536")))
	g.plan()
	g.make_tiles()
	for step in ["raw", "coarse", "roads", "tx", "fine", "ctl"]:
		match step:
			"raw":
				_run(g.raw_workers(6)); g.collect_raw(_last)
			"coarse":
				_run(g.coarse_workers(g.threads)); g.collect_coarse(_last)
			"roads":
				g.route_roads(); g.rasterize_roads()
			"tx":
				_run(g.tx_workers(g.threads)); g.collect_tx(_last)
			"fine":
				_run(g.fine_workers(g.threads)); g.collect_fine(_last)
			"ctl":
				_run(g.ctl_workers(g.threads)); g.collect_ctl(_last)
	var x := float(args.get("x", "0"))
	var z := float(args.get("z", "0"))
	var nan := 0
	for v in g.h:
		if is_nan(v) or absf(v) > 5000.0:
			nan += 1
	print("bad heights: ", nan)
	var nc := 12
	for cj in nc:
		var line := ""
		for ci in nc:
			var k := (cj * nc + ci) * 2
			var lo := INF
			var hi := -INF
			for j in range(cj * 128, cj * 128 + 129):
				for i in range(ci * 128, ci * 128 + 129):
					lo = minf(lo, g.h[j * g.n + i])
					hi = maxf(hi, g.h[j * g.n + i])
			var bad := lo < g.chunk_minmax[k] - 0.01 or hi > g.chunk_minmax[k + 1] + 0.01
			line += "%5.0f/%-5.0f%s " % [g.chunk_minmax[k], g.chunk_minmax[k + 1], "!" if bad else " "]
		print(line)
	for dz in range(-40, 41, 20):
		var line := ""
		for dx in range(-40, 41, 20):
			var k := g.ctl_index(x + dx, z + dz)
			line += "[h%.1f r%d f%d w%d b%d | rk%d s%d wm%d] " % [g.height_at(x + dx, z + dz), g.ctl_a[k*4], g.ctl_a[k*4+1], g.ctl_a[k*4+2], g.ctl_a[k*4+3], g.ctl_b[k*4+1], g.ctl_b[k*4+2], g.wmask[k]]
		print(line)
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
