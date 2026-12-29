extends RefCounted
## Procedural low/mid-poly vegetation meshes (vertex coloured, origin at the base):
## olive trees (gnarled trunk + clumped silver-green canopy), shrubs, berry bushes,
## distance versions of the cypress and palm assets, rock outcrops and grass tufts.
## Everything is static and deterministic per seed.


static func _blob(st: SurfaceTool, c: Vector3, r: Vector3, col: Color, rng: RandomNumberGenerator, rings := 4, segs := 7, jitter := 0.18, dark_bottom := 0.65) -> void:
	## Lumpy ellipsoid; vertex colour darkens towards the bottom (cheap AO).
	var pts := []
	for i in rings + 1:
		var v := float(i) / rings
		var phi := PI * v
		var row := []
		for j in segs:
			var th := TAU * (float(j) + (0.5 if i % 2 == 1 else 0.0)) / segs
			var d := Vector3(sin(phi) * cos(th), cos(phi), sin(phi) * sin(th))
			var k := 1.0 + rng.randf_range(-jitter, jitter) if i > 0 and i < rings else 1.0
			row.append(c + d * r * k)
		pts.append(row)
	for i in rings:
		for j in segs:
			var j1 := (j + 1) % segs
			var a: Vector3 = pts[i][j]
			var b: Vector3 = pts[i][j1]
			var cc: Vector3 = pts[i + 1][j]
			var d: Vector3 = pts[i + 1][j1]
			for tri in [[a, cc, b], [b, cc, d]]:
				for p in tri:
					var pv: Vector3 = p
					var shade := lerpf(dark_bottom, 1.0, clampf((pv.y - (c.y - r.y)) / (2.0 * r.y), 0.0, 1.0))
					st.set_color(Color(col.r * shade, col.g * shade, col.b * shade))
					var dn := (pv - c).normalized()
					st.set_normal(dn)
					# spherical UV (2 x 1 tiles): leaf textures read as foliage on far blobs
					st.set_uv(Vector2((atan2(dn.z, dn.x) / TAU + 0.5) * 2.0 + c.x, acos(clampf(dn.y, -1.0, 1.0)) / PI + c.z))
					st.add_vertex(pv)


static func _tube(st: SurfaceTool, a: Vector3, b: Vector3, ra: float, rb: float, col: Color, segs := 6) -> void:
	var axis := (b - a).normalized()
	var side := axis.cross(Vector3.FORWARD if absf(axis.z) < 0.9 else Vector3.RIGHT).normalized()
	var up := side.cross(axis).normalized()
	for j in segs:
		var t0 := TAU * j / segs
		var t1 := TAU * (j + 1) / segs
		var d0 := side * cos(t0) + up * sin(t0)
		var d1 := side * cos(t1) + up * sin(t1)
		var p := [a + d0 * ra, a + d1 * ra, b + d0 * rb, b + d1 * rb]
		var nn := [d0, d1, d0, d1]
		for k in [0, 2, 1, 1, 2, 3]:
			st.set_color(col)
			st.set_normal(nn[k])
			st.set_uv(Vector2(float(j + (k & 1)) / segs, 1.0 - float(k >> 1)))
			st.add_vertex(p[k])


static func _finish(st: SurfaceTool) -> ArrayMesh:
	st.index()
	return st.commit()


## Olive tree: short, twisted, multi-stem trunk with broad clumped canopy (~3.5-6 m).
static func olive(seed: int, lod: int) -> ArrayMesh:
	var rng := RandomNumberGenerator.new()
	rng.seed = seed
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var bark := Color(0.36, 0.32, 0.27)
	var leaf := Color(0.27, 0.31, 0.2)
	var h := rng.randf_range(2.0, 2.6)
	var stems := 2 if lod == 0 else 1
	var tops := []
	for s in stems:
		var lean := Vector3(rng.randf_range(-0.5, 0.5), 0.0, rng.randf_range(-0.5, 0.5))
		var p0 := Vector3(rng.randf_range(-0.15, 0.15), 0.0, rng.randf_range(-0.15, 0.15))
		var p1 := p0 + Vector3(lean.x * 0.6 + rng.randf_range(-0.2, 0.2), h * 0.5, lean.z * 0.6)
		var p2 := p1 + Vector3(lean.x * 0.8, h * 0.5, lean.z * 0.8)
		var segs := 6 if lod == 0 else 4
		_tube(st, p0 - Vector3(0, 0.2, 0), p1, 0.28, 0.2, bark, segs)
		_tube(st, p1, p2, 0.2, 0.12, bark, segs)
		tops.append(p2)
	var clumps := 12 if lod == 0 else 5
	var crown_c := Vector3(0, h + 0.9, 0)
	for k in clumps:
		var top: Vector3 = tops[k % tops.size()]
		var a := rng.randf() * TAU
		var rr := rng.randf_range(0.3, 1.5) if lod == 0 else rng.randf_range(0.2, 0.9)
		var c := Vector3(top.x * 0.6 + cos(a) * rr, h + rng.randf_range(0.2, 1.4), top.z * 0.6 + sin(a) * rr)
		var r := Vector3(rng.randf_range(0.75, 1.2), rng.randf_range(0.5, 0.8), rng.randf_range(0.75, 1.2))
		if lod > 0:
			r *= 1.3
		var tone := rng.randf_range(0.85, 1.1)
		var col := Color(leaf.r * tone, leaf.g * tone, leaf.b * tone * rng.randf_range(0.95, 1.1))
		_blob(st, c, r, col, rng, 4 if lod == 0 else 3, 8 if lod == 0 else 5, 0.34, 0.5)
	return _finish(st)


## Low/maquis shrub (0.6-1.4 m) or berry bush with red fruit.
static func shrub(seed: int, berries := false, dry := false, neutral := false) -> ArrayMesh:
	## Far shrub: lumpy blobs. `neutral` keeps vertex colours as pure shading (the material's
	## leaf texture supplies the colour). Berries, when asked for, go to surface 1.
	var rng := RandomNumberGenerator.new()
	rng.seed = seed
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var base := Color(0.2, 0.25, 0.13) if not dry else Color(0.33, 0.31, 0.2)
	if berries:
		base = Color(0.16, 0.26, 0.11)
	if neutral:
		base = Color(1, 1, 1)
	var n := rng.randi_range(3, 5)
	for k in n:
		var a := rng.randf() * TAU
		var rr := rng.randf_range(0.0, 0.6)
		var r := Vector3(rng.randf_range(0.35, 0.7), rng.randf_range(0.3, 0.55), rng.randf_range(0.35, 0.7))
		var c := Vector3(cos(a) * rr, r.y * 0.7, sin(a) * rr)
		var tone := rng.randf_range(0.85, 1.1)
		_blob(st, c, r, Color(base.r * tone, base.g * tone, base.b * tone), rng, 4, 7, 0.3, 0.55)
	var mesh := _finish(st)
	if berries:
		var bs := SurfaceTool.new()
		bs.begin(Mesh.PRIMITIVE_TRIANGLES)
		for k in 56:
			var a := rng.randf() * TAU
			var y := rng.randf_range(0.45, 1.05)
			var rr := rng.randf_range(0.7, 1.05)
			var c := Vector3(cos(a) * rr, y, sin(a) * rr)
			var br := rng.randf_range(0.11, 0.15)   # oversized so the fruit still reads from the RTS camera
			_blob(bs, c, Vector3(br, br, br), Color(0.85, 0.06, 0.08) if k % 3 else Color(0.42, 0.05, 0.36), rng, 2, 4, 0.0, 0.85)
		bs.index()
		bs.commit(mesh)
	return mesh


## Near berry bush: leaf cards (surface 0) hung with bunches of fruit (surface 1).
static func berry_cards(seed: int) -> ArrayMesh:
	var mesh := shrub_cards(seed, 5)
	var rng := RandomNumberGenerator.new()
	rng.seed = seed + 7
	var bs := SurfaceTool.new()
	bs.begin(Mesh.PRIMITIVE_TRIANGLES)
	for k in 32:
		var a := rng.randf() * TAU
		var el := rng.randf_range(-0.15, 0.9)
		var d := Vector3(cos(a) * cos(el), sin(el), sin(a) * cos(el))
		var c := Vector3(0, 0.38, 0) + d * Vector3(0.95, 0.5, 0.95) * rng.randf_range(0.75, 1.0)
		var col := Color(0.85, 0.06, 0.08) if k % 3 else Color(0.4, 0.05, 0.34)
		for j in rng.randi_range(3, 5):
			var o := Vector3(rng.randf_range(-0.07, 0.07), rng.randf_range(-0.08, 0.03), rng.randf_range(-0.07, 0.07))
			var br := rng.randf_range(0.04, 0.058)
			var tone := rng.randf_range(0.8, 1.15)
			_blob(bs, c + o, Vector3(br, br, br), Color(col.r * tone, col.g * tone, col.b * tone), rng, 2, 5, 0.0, 0.7)
	bs.index()
	bs.commit(mesh)
	return mesh


## Low-poly stand-in for a boulder asset (far LOD): one lumpy ellipsoid filling `box`.
static func boulder(seed: int, box: AABB, col: Color) -> ArrayMesh:
	var rng := RandomNumberGenerator.new()
	rng.seed = seed
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var c := box.get_center()
	var r := box.size * 0.5
	# faceted, squat main mass (low ring count reads as fractured rock, not a ball) ...
	_blob(st, c - Vector3(0, r.y * 0.3, 0), r * Vector3(0.92, 0.8, 0.92), col, rng, 3, 6, 0.24, 0.55)
	# ... plus a shoulder lump to break the silhouette
	var a := rng.randf() * TAU
	var o := Vector3(cos(a) * r.x * 0.5, -r.y * 0.35, sin(a) * r.z * 0.5)
	_blob(st, c + o, r * Vector3(0.55, 0.5, 0.55), Color(col.r * 0.9, col.g * 0.9, col.b * 0.9), rng, 3, 5, 0.24, 0.55)
	return _finish(st)


## Distance cypress: tall narrow flame.
static func cypress_far(seed: int) -> ArrayMesh:
	var rng := RandomNumberGenerator.new()
	rng.seed = seed
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	_tube(st, Vector3(0, -0.2, 0), Vector3(0, 1.2, 0), 0.18, 0.12, Color(0.3, 0.25, 0.2), 4)
	_blob(st, Vector3(0, 4.9, 0), Vector3(0.95, 4.2, 0.95), Color(0.16, 0.25, 0.13), rng, 5, 6, 0.08, 0.6)
	return _finish(st)


## Distance palm: curved trunk + drooping fronds.
static func palm_far(seed: int) -> ArrayMesh:
	var rng := RandomNumberGenerator.new()
	rng.seed = seed
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var top := Vector3(rng.randf_range(-0.8, 0.8), 9.0, rng.randf_range(-0.8, 0.8))
	_tube(st, Vector3(0, -0.2, 0), top * Vector3(0.4, 0.5, 0.4), 0.3, 0.24, Color(0.45, 0.38, 0.28), 5)
	_tube(st, top * Vector3(0.4, 0.5, 0.4), top, 0.24, 0.2, Color(0.45, 0.38, 0.28), 5)
	var fronds := 9
	for k in fronds:
		var a := TAU * k / fronds + rng.randf_range(-0.2, 0.2)
		var d := Vector3(cos(a), 0, sin(a))
		var side := Vector3(-d.z, 0, d.x)
		var p0 := top
		var p1 := top + d * 2.2 + Vector3(0, 0.5, 0)
		var p2 := top + d * 4.0 - Vector3(0, 1.4, 0)
		var col := Color(0.25, 0.36, 0.16) * rng.randf_range(0.85, 1.1)
		for seg in [[p0, p1, 0.15, 0.55], [p1, p2, 0.55, 0.1]]:
			var a0: Vector3 = seg[0]
			var a1: Vector3 = seg[1]
			var w0: float = seg[2]
			var w1: float = seg[3]
			var q := [a0 - side * w0, a0 + side * w0, a1 - side * w1, a1 + side * w1]
			var nrm := (a1 - a0).cross(side).normalized()
			if nrm.y < 0.0:
				nrm = -nrm
			for i in [0, 2, 1, 1, 2, 3]:
				st.set_color(col)
				st.set_normal(nrm)
				st.add_vertex(q[i])
	return _finish(st)


## Limestone outcrop (stone resource) or decorative rock: cluster of faceted boulders.
static func outcrop(seed: int, size := 1.0, col := Color(0.72, 0.69, 0.63), boulders := 4) -> ArrayMesh:
	var rng := RandomNumberGenerator.new()
	rng.seed = seed
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for k in boulders:
		var a := rng.randf() * TAU
		var rr := rng.randf_range(0.0, 1.2) * size if k > 0 else 0.0
		var r := Vector3(rng.randf_range(0.8, 1.5), rng.randf_range(0.5, 1.1), rng.randf_range(0.8, 1.5)) * size * (1.0 if k == 0 else 0.7)
		var c := Vector3(cos(a) * rr, r.y * 0.45, sin(a) * rr)
		var tone := rng.randf_range(0.88, 1.08)
		_blob(st, c, r, Color(col.r * tone, col.g * tone, col.b * tone), rng, 3, 6, 0.3, 0.7)
	return _finish(st)


## Grass tuft: thin curved blades in two segments (UV.y: 1 at the base, 0 at the tip).
static func grass_tuft(seed: int) -> ArrayMesh:
	var rng := RandomNumberGenerator.new()
	rng.seed = seed
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for k in 13:
		var a := rng.randf() * TAU
		var d := Vector3(cos(a), 0, sin(a))
		var side := Vector3(-d.z, 0, d.x)
		var base := Vector3(rng.randf_range(-0.16, 0.16), 0, rng.randf_range(-0.16, 0.16))
		var hgt := rng.randf_range(0.22, 0.75)
		var lean := rng.randf_range(0.05, 0.35) * hgt
		var mid := base + d * lean * 0.35 + Vector3(0, hgt * 0.55, 0)
		var tip := base + d * lean + Vector3(0, hgt, 0)
		var w := rng.randf_range(0.012, 0.022)
		var q := [base - side * w, base + side * w, mid - side * w * 0.7, mid + side * w * 0.7, tip]
		var vv := [1.0, 1.0, 0.45, 0.45, 0.0]
		var c := rng.randf_range(0.8, 1.1)
		for i in [0, 2, 1, 1, 2, 3, 2, 4, 3]:
			st.set_color(Color(c, c, c))
			st.set_normal(Vector3(0, 1, 0))
			st.set_uv(Vector2(0, vv[i]))
			st.add_vertex(q[i])
	return _finish(st)


## Clump of tapered, curved grass blades for the GPU grass (grass.gdshader, mode 0).
## Green season: a mix of broad leafy blades, fine blades and a few tall seed culms,
## knee-high. `coarse` builds the mid-distance clump: fewer, wider blades on a wider
## base, three rows. UV: x across (-1..1), y 1 at the base .. 0 at the tip. COLOR: r shade,
## g tip yellowing, b blade height fraction, a importance (tall blades survive thinning).
static func grass_clump(seed: int, blades := 12, coarse := false) -> ArrayMesh:
	var rng := RandomNumberGenerator.new()
	rng.seed = seed
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var rows := [0.0, 0.45, 1.0] if coarse else [0.0, 0.28, 0.55, 0.8, 1.0]
	var spread := 0.42 if coarse else 0.24
	var wmul := 2.1 if coarse else 1.0
	for k in blades:
		var a := TAU * (k + rng.randf_range(-0.4, 0.4)) / blades
		var d := Vector3(cos(a), 0, sin(a))
		var base := d * sqrt(rng.randf()) * spread
		# ~15 % tall seed culms, half medium leafy blades, the rest short and arching
		var r := rng.randf()
		var kind := 0 if r < 0.15 else (1 if r < 0.65 else 2)
		var h: float = [rng.randf_range(0.7, 1.05), rng.randf_range(0.38, 0.7), rng.randf_range(0.16, 0.38)][kind]
		var lean: float = [rng.randf_range(0.05, 0.22), rng.randf_range(0.2, 0.6), rng.randf_range(0.4, 0.95)][kind]
		var w: float = [rng.randf_range(0.006, 0.01), rng.randf_range(0.016, 0.03), rng.randf_range(0.012, 0.024)][kind] * wmul
		var fd := d.rotated(Vector3.UP, rng.randf_range(-0.7, 0.7))
		var side := Vector3(-fd.z, 0, fd.x).rotated(Vector3.UP, rng.randf_range(-0.4, 0.4))
		var shade := rng.randf_range(0.72, 1.1)
		var yel := rng.randf()
		var imp: float = [1.0, 0.55 + 0.4 * clampf(h / 0.7, 0.0, 1.0), 0.15 + 0.3 * rng.randf()][kind]
		var pts := []
		var nrm := []
		for t in rows:
			var tt: float = t
			# arc: rises, then droops outwards with the lean
			var p: Vector3 = base + fd * lean * h * tt * tt * 1.2 + Vector3.UP * h * (tt - 0.35 * lean * tt * tt)
			var dp: Vector3 = fd * lean * h * 2.4 * tt + Vector3.UP * h * (1.0 - 0.7 * lean * tt)
			var n := side.cross(dp.normalized()).normalized()
			if n.dot(fd) < 0.0:
				n = -n
			pts.append(p)
			nrm.append(n)
		for ri in rows.size() - 1:
			var t0: float = rows[ri]
			var t1: float = rows[ri + 1]
			# leafy blades are widest a little above the base
			var w0 := w * (1.0 - pow(t0, 1.5)) * (0.75 + 0.25 * sin(minf(t0 * 4.0, PI * 0.5)))
			var w1 := w * (1.0 - pow(t1, 1.5)) * (0.75 + 0.25 * sin(minf(t1 * 4.0, PI * 0.5)))
			var p0: Vector3 = pts[ri]
			var p1: Vector3 = pts[ri + 1]
			var q := [p0 - side * w0, p0 + side * w0, p1 - side * w1, p1 + side * w1]
			var uv := [Vector2(-1, 1.0 - t0), Vector2(1, 1.0 - t0), Vector2(-1, 1.0 - t1), Vector2(1, 1.0 - t1)]
			var nn := [nrm[ri], nrm[ri], nrm[ri + 1], nrm[ri + 1]]
			var last := ri == rows.size() - 2
			var tris := [0, 2, 1] if last else [0, 2, 1, 1, 2, 3]
			if last:
				q[2] = p1   # pointed tip
			for i in tris:
				var ii: int = i
				st.set_color(Color(shade, yel, h / 1.05, imp))
				st.set_normal(nn[ii])
				st.set_uv(uv[ii])
				st.set_uv2(Vector2(imp, 0))
				st.add_vertex(q[ii])
	st.index()
	return st.commit()


## Weeds and wild flowers packed in one mesh, picked per instance by habitat in
## grass.gdshader (mode 1, UV2.x = variant): 0 thistle, 1 wild fennel, 2 crown daisy,
## 3 dock, 4 plantain, 5 red anemones, 6 mallow, 7 chamomile. Vertex colours are sRGB.
static func forbs(seed: int) -> ArrayMesh:
	var rng := RandomNumberGenerator.new()
	rng.seed = seed
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	# 0 thistle: spiny grey-green rosette + branched stalk with purple heads
	_set_var(st, 0)
	var leaf := Color(0.46, 0.55, 0.4)
	for k in 6:
		var a := TAU * k / 6.0 + rng.randf_range(-0.2, 0.2)
		_spike_leaf(st, Vector3.ZERO, Vector3(cos(a), 0.0, sin(a)), rng.randf_range(0.24, 0.34), 0.07, 0.12, leaf)
	var top := Vector3(rng.randf_range(-0.05, 0.05), rng.randf_range(0.65, 0.9), rng.randf_range(-0.05, 0.05))
	_stalk(st, Vector3.ZERO, top, 0.012, Color(0.45, 0.55, 0.38))
	for k in 3:
		var hp := top + Vector3(rng.randf_range(-0.14, 0.14), rng.randf_range(-0.22, 0.02), rng.randf_range(-0.14, 0.14))
		if k > 0:
			_stalk(st, top * 0.7, hp, 0.008, Color(0.45, 0.55, 0.38))
		_blob(st, hp, Vector3(0.045, 0.05, 0.045), Color(0.62, 0.28, 0.7), rng, 2, 5, 0.15, 0.75)
	# 1 wild fennel: tall thin stalks with flat yellow umbels and feathery leaves
	_set_var(st, 1)
	for k in 3:
		var tp := Vector3(rng.randf_range(-0.2, 0.2), rng.randf_range(0.9, 1.4), rng.randf_range(-0.2, 0.2))
		_stalk(st, Vector3(rng.randf_range(-0.05, 0.05), 0, rng.randf_range(-0.05, 0.05)), tp, 0.01, Color(0.42, 0.58, 0.26))
		for u in 5:
			var ua := TAU * u / 5.0 + rng.randf_range(-0.3, 0.3)
			var up := tp + Vector3(cos(ua) * 0.06, rng.randf_range(0.0, 0.03), sin(ua) * 0.06)
			_stalk(st, tp - Vector3(0, 0.02, 0), up, 0.003, Color(0.5, 0.6, 0.28))
			_umbel(st, up, rng.randf_range(0.025, 0.035), Color(0.9, 0.78, 0.2))
		for f in 3:
			_spike_leaf(st, Vector3(0, 0.05 + f * 0.12, 0), Vector3(rng.randf_range(-1, 1), 0.0, rng.randf_range(-1, 1)).normalized(), 0.28, 0.05, 0.22, Color(0.36, 0.56, 0.24))
	# 2 crown daisy (Glebionis): bushy knee-high clump of yellow heads
	_set_var(st, 2)
	for k in 5:
		var a := rng.randf() * TAU
		_broad_leaf(st, Vector3.ZERO, Vector3(cos(a), 0, sin(a)), 0.22, 0.06, 0.12, Color(0.3, 0.5, 0.2))
	for k in 9:
		var tp := Vector3(rng.randf_range(-0.2, 0.2), rng.randf_range(0.3, 0.6), rng.randf_range(-0.2, 0.2))
		_stalk(st, Vector3(tp.x * 0.3, 0, tp.z * 0.3), tp, 0.007, Color(0.34, 0.52, 0.22))
		_flower(st, tp, 0.045, Color(0.98, 0.82, 0.12), Color(0.85, 0.55, 0.1), 10)
	# 3 dock: big wavy lanceolate leaves and a rust-brown seed spike
	_set_var(st, 3)
	for k in 7:
		var a := TAU * k / 7.0 + rng.randf_range(-0.25, 0.25)
		_broad_leaf(st, Vector3(0, 0.02, 0), Vector3(cos(a), 0, sin(a)), rng.randf_range(0.38, 0.55), rng.randf_range(0.08, 0.11), rng.randf_range(0.18, 0.32), Color(0.22, 0.42, 0.14))
	var dt := Vector3(rng.randf_range(-0.06, 0.06), rng.randf_range(0.75, 1.0), rng.randf_range(-0.06, 0.06))
	_stalk(st, Vector3.ZERO, dt, 0.012, Color(0.42, 0.36, 0.2))
	for k in 6:
		var y := lerpf(0.45, 1.0, k / 5.0)
		_blob(st, dt * y + Vector3(rng.randf_range(-0.04, 0.04), 0, rng.randf_range(-0.04, 0.04)), Vector3(0.028, 0.07, 0.028), Color(0.55, 0.3, 0.16), rng, 2, 4, 0.1, 0.8)
	# 4 plantain: flat rosette of broad ribbed leaves with thin flower spikes
	_set_var(st, 4)
	for k in 8:
		var a := TAU * k / 8.0 + rng.randf_range(-0.2, 0.2)
		_broad_leaf(st, Vector3(0, 0.01, 0), Vector3(cos(a), 0, sin(a)), rng.randf_range(0.18, 0.26), rng.randf_range(0.06, 0.08), rng.randf_range(0.04, 0.1), Color(0.26, 0.46, 0.16))
	for k in 4:
		var tp := Vector3(rng.randf_range(-0.1, 0.1), rng.randf_range(0.3, 0.45), rng.randf_range(-0.1, 0.1))
		_stalk(st, Vector3.ZERO, tp, 0.005, Color(0.4, 0.5, 0.26))
		_blob(st, tp, Vector3(0.014, 0.045, 0.014), Color(0.55, 0.5, 0.36), rng, 2, 4, 0.1, 0.8)
	# 5 red anemones (crown anemone): a patch of scarlet cups on short stems
	_set_var(st, 5)
	for k in 6:
		var a := rng.randf() * TAU
		_broad_leaf(st, Vector3.ZERO, Vector3(cos(a), 0, sin(a)), 0.12, 0.05, 0.05, Color(0.28, 0.48, 0.2))
	for k in 7:
		var tp := Vector3(rng.randf_range(-0.22, 0.22), rng.randf_range(0.18, 0.36), rng.randf_range(-0.22, 0.22))
		_stalk(st, Vector3(tp.x, 0, tp.z) * 0.6, tp, 0.005, Color(0.36, 0.5, 0.24))
		var red := Color(0.86, 0.08, 0.07) if k % 4 != 3 else Color(0.62, 0.15, 0.55)
		_cup(st, tp, 0.05, red, Color(0.12, 0.08, 0.1))
	# 6 mallow: mound of round leaves with pink flowers
	_set_var(st, 6)
	for k in 10:
		var a := rng.randf() * TAU
		var c := Vector3(cos(a), 0, sin(a)) * rng.randf_range(0.02, 0.22) + Vector3(0, rng.randf_range(0.08, 0.3), 0)
		_round_leaf(st, c, rng.randf_range(0.06, 0.09), Vector3(cos(a), 0.6, sin(a)).normalized(), Color(0.25, 0.46, 0.17))
	for k in 5:
		var a := rng.randf() * TAU
		_flower(st, Vector3(cos(a) * 0.15, rng.randf_range(0.25, 0.36), sin(a) * 0.15), 0.04, Color(0.86, 0.5, 0.78), Color(0.95, 0.85, 0.9), 5)
	# 7 chamomile: white daisies over feathery foliage
	_set_var(st, 7)
	for k in 6:
		var a := rng.randf() * TAU
		_spike_leaf(st, Vector3.ZERO, Vector3(cos(a), 0, sin(a)), 0.16, 0.035, 0.1, Color(0.34, 0.52, 0.24))
	for k in 11:
		var tp := Vector3(rng.randf_range(-0.2, 0.2), rng.randf_range(0.2, 0.42), rng.randf_range(-0.2, 0.2))
		_stalk(st, Vector3(tp.x * 0.4, 0, tp.z * 0.4), tp, 0.004, Color(0.36, 0.52, 0.24))
		_flower(st, tp, 0.03, Color(0.97, 0.96, 0.92), Color(0.95, 0.78, 0.15), 9)
	st.index()
	return st.commit()


static func _broad_leaf(st: SurfaceTool, base: Vector3, d: Vector3, length: float, width: float, rise: float, col: Color) -> void:
	## Arching broad leaf (dock, plantain): 4 segments, folded along the midrib, darker at
	## the base; UV.y 1 at the base, 0 at the tip (wind weight).
	var side := Vector3(-d.z, 0, d.x)
	var prev := []
	for i in 5:
		var t := i / 4.0
		var c := base + d * length * t + Vector3(0, rise * sin(t * PI * 0.8) - rise * 0.35 * t * t, 0)
		var w := width * pow(sin(PI * clampf(t * 0.92 + 0.04, 0.0, 1.0)), 0.7)
		var fold := Vector3(0, w * 0.35, 0)
		var row := [c - side * w + fold * 0.0, c + fold, c + side * w]
		if i > 0:
			var shade := col * (0.75 + 0.3 * t)
			for s in 2:
				var q := [prev[s], prev[s + 1], row[s], row[s + 1]]
				var n: Vector3 = ((q[2] as Vector3) - (q[0] as Vector3)).cross((q[1] as Vector3) - (q[0] as Vector3)).normalized()
				if n.y < 0.0:
					n = -n
				for k in [0, 2, 1, 1, 2, 3]:
					st.set_color(shade)
					st.set_normal(n)
					st.set_uv(Vector2(0, 1.0 - t))
					st.set_uv2(Vector2(_cur_var, 0))
					st.add_vertex(q[k])
		prev = row


static func _round_leaf(st: SurfaceTool, c: Vector3, r: float, n: Vector3, col: Color) -> void:
	## Small round leaf (fan of 6 triangles) facing n.
	var u := n.cross(Vector3.FORWARD if absf(n.z) < 0.9 else Vector3.RIGHT).normalized()
	var v := n.cross(u)
	for j in 6:
		var a0 := TAU * j / 6.0
		var a1 := TAU * (j + 1) / 6.0
		var p := [c + n * r * 0.15, c + (u * cos(a0) + v * sin(a0)) * r, c + (u * cos(a1) + v * sin(a1)) * r]
		for k in [0, 2, 1]:
			st.set_color(col * (1.05 if k == 0 else 0.85))
			st.set_normal(n)
			st.set_uv(Vector2(0, 0.3))
			st.set_uv2(Vector2(_cur_var, 0))
			st.add_vertex(p[k])


static func _flower(st: SurfaceTool, c: Vector3, r: float, petal: Color, eye: Color, petals := 8) -> void:
	## Flat daisy-like head: ring of petals around a domed eye, facing up.
	for j in petals:
		var a := TAU * j / petals
		var a0 := a - PI / petals * 0.7
		var a1 := a + PI / petals * 0.7
		var p := [c + Vector3(cos(a0), 0, sin(a0)) * r * 0.3, c + Vector3(cos(a), -0.15, sin(a)) * r, c + Vector3(cos(a1), 0, sin(a1)) * r * 0.3]
		for k in [0, 1, 2]:
			st.set_color(petal)
			st.set_normal(Vector3.UP)
			st.set_uv(Vector2(0, 0))
			st.set_uv2(Vector2(_cur_var, 0))
			st.add_vertex(p[k])
	_umbel(st, c + Vector3(0, 0.004, 0), r * 0.35, eye)


static func _cup(st: SurfaceTool, c: Vector3, r: float, col: Color, eye: Color) -> void:
	## Open cup flower (anemone/poppy): 6 petals tilted up around a dark centre.
	for j in 6:
		var a0 := TAU * j / 6.0
		var a1 := TAU * (j + 1) / 6.0
		var am := (a0 + a1) * 0.5
		var p := [c, c + Vector3(cos(a0) * r, r * 0.55, sin(a0) * r), c + Vector3(cos(am) * r * 1.1, r * 0.75, sin(am) * r * 1.1), c + Vector3(cos(a1) * r, r * 0.55, sin(a1) * r)]
		var n := Vector3(-cos(am), 1.2, -sin(am)).normalized()
		for k in [0, 2, 1, 0, 3, 2]:
			st.set_color(col * (0.8 if k == 0 else 1.0))
			st.set_normal(n)
			st.set_uv(Vector2(0, 0))
			st.set_uv2(Vector2(_cur_var, 0))
			st.add_vertex(p[k])
	_umbel(st, c + Vector3(0, r * 0.12, 0), r * 0.3, eye)


## Small stones and pebbles (mode 2): four faceted shapes packed as variants, sRGB grey.
static func pebbles(seed: int) -> ArrayMesh:
	var rng := RandomNumberGenerator.new()
	rng.seed = seed
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for v in 4:
		_set_var(st, v)
		var n := 1 if v < 2 else rng.randi_range(2, 4)
		for k in n:
			var a := rng.randf() * TAU
			var o := Vector3(cos(a), 0, sin(a)) * (rng.randf_range(0.0, 0.25) if k > 0 else 0.0)
			var r := Vector3(rng.randf_range(0.06, 0.15), rng.randf_range(0.035, 0.09), rng.randf_range(0.06, 0.15)) * (1.5 if v == 0 else 1.0)
			_blob(st, o + Vector3(0, r.y * 0.25, 0), r, Color(1, 1, 1) * rng.randf_range(0.85, 1.05), rng, 3, 5, 0.32, 0.6)
	st.index()
	return st.commit()


static var _cur_var := 0


static func _set_var(st: SurfaceTool, v: int) -> void:
	_cur_var = v
	st.set_uv2(Vector2(v, 0))


static func _stalk(st: SurfaceTool, a: Vector3, b: Vector3, r: float, col: Color) -> void:
	## Thin three-sided stem; UV.y 1 at the base, 0 at the top (wind weight).
	var axis := (b - a).normalized()
	var side := axis.cross(Vector3.FORWARD if absf(axis.z) < 0.9 else Vector3.RIGHT).normalized()
	var up := side.cross(axis).normalized()
	for j in 3:
		var d0 := side * cos(TAU * j / 3.0) + up * sin(TAU * j / 3.0)
		var d1 := side * cos(TAU * (j + 1) / 3.0) + up * sin(TAU * (j + 1) / 3.0)
		var p := [a + d0 * r, a + d1 * r, b + d0 * r * 0.5, b + d1 * r * 0.5]
		var n := [d0, d1, d0, d1]
		for k in [0, 2, 1, 1, 2, 3]:
			st.set_color(col * (0.85 if k < 2 else 1.0))
			st.set_normal(n[k])
			st.set_uv(Vector2(0, 1.0 if k < 2 else 0.0))
			st.set_uv2(Vector2(_cur_var, 0))
			st.add_vertex(p[k])


static func _spike_leaf(st: SurfaceTool, base: Vector3, d: Vector3, length: float, width: float, rise: float, col: Color) -> void:
	## Arching lanceolate leaf with a toothed outline (two triangles per tooth).
	var side := Vector3(-d.z, 0, d.x)
	var tip := base + d * length + Vector3(0, rise, 0)
	var mid := base + d * length * 0.5 + Vector3(0, rise * 0.9, 0)
	var n := Vector3(0, 1, 0)
	var q := [base, mid + side * width, mid - side * width, tip]
	for k in [0, 1, 2, 2, 1, 3]:
		st.set_color(col)
		st.set_normal(n)
		st.set_uv(Vector2(0, 1.0 - (q[k] - base).length() / length))
		st.set_uv2(Vector2(_cur_var, 0))
		st.add_vertex(q[k])


static func _umbel(st: SurfaceTool, c: Vector3, r: float, col: Color) -> void:
	## Flat, slightly domed flower umbel (fan of triangles).
	var segs := 7
	for j in segs:
		var a0 := TAU * j / segs
		var a1 := TAU * (j + 1) / segs
		var p := [c + Vector3(0, 0.02, 0), c + Vector3(cos(a0) * r, -0.015, sin(a0) * r), c + Vector3(cos(a1) * r, -0.015, sin(a1) * r)]
		for k in [0, 2, 1]:
			st.set_color(col * (1.0 if k == 0 else 0.85))
			st.set_normal(Vector3.UP)
			st.set_uv(Vector2(0, 0))
			st.set_uv2(Vector2(_cur_var, 0))
			st.add_vertex(p[k])


## Leaf-cluster texture for alpha-tested cards: lanceolate leaves (olive) or rounder
## leaves (shrubs) inside a soft circular spray. RGBA8 with mipmaps.
static func leaf_texture(seed: int, dark: Color, light: Color, leaf_len: float, leaf_w: float, count: int, sz := 256, cut := 0.42) -> ImageTexture:
	var rng := RandomNumberGenerator.new()
	rng.seed = seed
	var data := PackedByteArray()
	data.resize(sz * sz * 4)
	# transparent background carrying the average leaf colour (better mip filtering)
	var avg := dark.lerp(light, 0.5)
	for i in sz * sz:
		data[i * 4] = int(avg.r * 255.0)
		data[i * 4 + 1] = int(avg.g * 255.0)
		data[i * 4 + 2] = int(avg.b * 255.0)
		data[i * 4 + 3] = 0
	var half := sz * 0.5
	# twigs
	for t in 7:
		var a := rng.randf() * TAU
		var r0 := rng.randf_range(0.0, 0.15) * sz
		var r1 := rng.randf_range(0.3, 0.44) * sz
		for s in sz / 4:
			var f := s / (sz / 4.0 - 1.0)
			var rr := lerpf(r0, r1, f)
			var x := int(half + cos(a + f * 0.3) * rr)
			var y := int(half + sin(a + f * 0.3) * rr)
			for oy in maxi(1, sz / 128):
				for ox in maxi(1, sz / 128):
					var px := clampi(x + ox, 0, sz - 1)
					var py := clampi(y + oy, 0, sz - 1)
					var k := (py * sz + px) * 4
					data[k] = 70
					data[k + 1] = 60
					data[k + 2] = 45
					data[k + 3] = 255
	for n in count:
		var ang := rng.randf() * TAU
		var rad := sqrt(rng.randf()) * (half - leaf_len - 2.0)
		var cx := half + cos(ang) * rad
		var cy := half + sin(ang) * rad
		var la := ang + rng.randf_range(-0.9, 0.9)
		var L := leaf_len * rng.randf_range(0.75, 1.15)
		var W := leaf_w * rng.randf_range(0.8, 1.2)
		var col := dark.lerp(light, rng.randf())
		var ca := cos(la)
		var sa := sin(la)
		var x0 := maxi(0, int(cx - L - 1))
		var x1 := mini(sz - 1, int(cx + L + 1))
		var y0 := maxi(0, int(cy - L - 1))
		var y1 := mini(sz - 1, int(cy + L + 1))
		for y in range(y0, y1 + 1):
			for x in range(x0, x1 + 1):
				var dx := x - cx
				var dy := y - cy
				var u := dx * ca + dy * sa
				var v := -dx * sa + dy * ca
				var q := (u / L) * (u / L) + (v / W) * (v / W)
				if q > 1.0:
					continue
				var shade := 0.8 + 0.2 * (1.0 - absf(v) / W) - 0.12 * (u / L)
				var k := (y * sz + x) * 4
				data[k] = int(clampf(col.r * shade, 0.0, 1.0) * 255.0)
				data[k + 1] = int(clampf(col.g * shade, 0.0, 1.0) * 255.0)
				data[k + 2] = int(clampf(col.b * shade, 0.0, 1.0) * 255.0)
				data[k + 3] = 255
	var img := Image.create_from_data(sz, sz, false, Image.FORMAT_RGBA8, data)
	img.generate_mipmaps()
	return ImageTexture.create_from_image(_keep_coverage(img, cut))


## Alpha-tested mips lose coverage (canopies thin out and shimmer with distance): rescale
## each mip's alpha so the fraction of texels passing `cut` matches the top level.
static func _keep_coverage(img: Image, cut: float) -> Image:
	var data := img.get_data()
	var sz := img.get_width()
	var thr := int(cut * 255.0)
	var base := 0
	for k in sz * sz:
		if data[k * 4 + 3] >= thr:
			base += 1
	var target := float(base) / float(sz * sz)
	for lv in range(1, img.get_mipmap_count() + 1):
		var off := img.get_mipmap_offset(lv)
		var w := maxi(1, sz >> lv)
		var n := w * w
		var lo := 1.0
		var hi := 4.0
		for it in 10:
			var s := (lo + hi) * 0.5
			var c := 0
			for k in n:
				if data[off + k * 4 + 3] * s >= thr:
					c += 1
			if float(c) / n < target:
				lo = s
			else:
				hi = s
		var sc := (lo + hi) * 0.5
		for k in n:
			var a := off + k * 4 + 3
			data[a] = mini(255, int(data[a] * sc))
	return Image.create_from_data(sz, sz, true, Image.FORMAT_RGBA8, data)


static func _cards(st: SurfaceTool, c: Vector3, r: Vector3, n: int, size: float, rng: RandomNumberGenerator, crown: Vector3) -> void:
	for k in n:
		var d := Vector3(rng.randf_range(-1, 1), rng.randf_range(-0.7, 1), rng.randf_range(-1, 1)).normalized()
		var p := c + d * r * rng.randf_range(0.3, 1.0)
		var nrm := (p - crown).normalized().lerp(Vector3(rng.randf_range(-1, 1), rng.randf_range(-1, 1), rng.randf_range(-1, 1)).normalized(), 0.45).normalized()
		var t1 := nrm.cross(Vector3.UP if absf(nrm.y) < 0.95 else Vector3.RIGHT).normalized()
		var t2 := nrm.cross(t1).normalized()
		var rot := rng.randf() * TAU
		var a1 := (t1 * cos(rot) + t2 * sin(rot)) * size * rng.randf_range(0.8, 1.2)
		var a2 := (-t1 * sin(rot) + t2 * cos(rot)) * size * rng.randf_range(0.8, 1.2)
		var q := [p - a1 - a2, p + a1 - a2, p + a1 + a2, p - a1 + a2]
		var uv := [Vector2(0, 1), Vector2(1, 1), Vector2(1, 0), Vector2(0, 0)]
		var shade := clampf(0.7 + 0.3 * (p.y - crown.y + r.y) / (2.0 * r.y + 0.01), 0.6, 1.0)
		for i in [0, 2, 1, 0, 3, 2]:
			st.set_color(Color(shade, shade, shade))
			st.set_normal((q[i] - crown).normalized())
			st.set_uv(uv[i])
			st.add_vertex(q[i])


## Near olive: bark surface (0) + alpha-tested leaf-card surface (1).
static func olive_cards(seed: int) -> ArrayMesh:
	var rng := RandomNumberGenerator.new()
	rng.seed = seed
	var bark := SurfaceTool.new()
	bark.begin(Mesh.PRIMITIVE_TRIANGLES)
	var leaves := SurfaceTool.new()
	leaves.begin(Mesh.PRIMITIVE_TRIANGLES)
	var bcol := Color(0.42, 0.38, 0.32)
	var h := rng.randf_range(2.0, 2.6)
	var tops := []
	for s in 2:
		var lean := Vector3(rng.randf_range(-0.5, 0.5), 0.0, rng.randf_range(-0.5, 0.5))
		var p0 := Vector3(rng.randf_range(-0.15, 0.15), 0.0, rng.randf_range(-0.15, 0.15))
		var p1 := p0 + Vector3(lean.x * 0.6 + rng.randf_range(-0.2, 0.2), h * 0.5, lean.z * 0.6)
		var p2 := p1 + Vector3(lean.x * 0.8, h * 0.5, lean.z * 0.8)
		_tube(bark, p0 - Vector3(0, 0.2, 0), p1, 0.28, 0.2, bcol, 7)
		_tube(bark, p1, p2, 0.2, 0.12, bcol, 6)
		tops.append(p2)
	var crown := Vector3(0, h + 0.9, 0)
	for k in 11:
		var top: Vector3 = tops[k % 2]
		var a := rng.randf() * TAU
		var rr := rng.randf_range(0.4, 1.7)
		var c := Vector3(top.x * 0.6 + cos(a) * rr, h + rng.randf_range(0.3, 1.5), top.z * 0.6 + sin(a) * rr)
		_tube(bark, top, c, 0.09, 0.04, bcol, 4)
		var r := Vector3(rng.randf_range(0.8, 1.2), rng.randf_range(0.5, 0.75), rng.randf_range(0.8, 1.2))
		_cards(leaves, c, r, 14, 0.55, rng, crown)
	bark.index()
	var mesh := bark.commit()
	leaves.index()
	leaves.commit(mesh)
	return mesh


## Near shrub: leaf cards only.
static func shrub_cards(seed: int, count := 4) -> ArrayMesh:
	var rng := RandomNumberGenerator.new()
	rng.seed = seed
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var crown := Vector3(0, 0.3, 0)
	for k in count:
		var a := rng.randf() * TAU
		var rr := rng.randf_range(0.0, 0.6)
		var r := Vector3(rng.randf_range(0.4, 0.7), rng.randf_range(0.3, 0.5), rng.randf_range(0.4, 0.7))
		var c := Vector3(cos(a) * rr, r.y * 0.8, sin(a) * rr)
		_cards(st, c, r, 10, 0.42, rng, crown)
	st.index()
	return st.commit()


## Near Mediterranean cypress: slim trunk + dense spindle of scale-leaf cards (8-13 m).
static func cypress_cards(seed: int) -> ArrayMesh:
	var rng := RandomNumberGenerator.new()
	rng.seed = seed
	var bark := SurfaceTool.new()
	bark.begin(Mesh.PRIMITIVE_TRIANGLES)
	var leaves := SurfaceTool.new()
	leaves.begin(Mesh.PRIMITIVE_TRIANGLES)
	var h := rng.randf_range(8.5, 12.5)
	var rmax := h * rng.randf_range(0.085, 0.11)
	_tube(bark, Vector3(0, -0.2, 0), Vector3(0, h * 0.85, 0), 0.22, 0.06, Color(0.36, 0.3, 0.25), 6)
	var rings := 20
	for i in rings:
		var t := (i + 0.5) / rings
		var y := lerpf(0.6, h, t)
		# spindle profile: widest at ~30 %, pointed top; rings overlap so the column reads
		# as one dense flame rather than stacked puffs
		var prof := pow(sin(PI * clampf(t * 0.92 + 0.08, 0.0, 1.0)), 0.75) * (1.0 - 0.35 * t)
		var r := rmax * prof * rng.randf_range(0.95, 1.05)
		var crown := Vector3(0, y, 0)
		_cards(leaves, crown, Vector3(r, h / rings * 1.7, r), 10, maxf(0.3, r * 0.5), rng, Vector3(0, y - 0.3, 0))
	bark.index()
	var mesh := bark.commit()
	leaves.index()
	leaves.commit(mesh)
	return mesh


## Rounded crown of leaf cards on a short multi-stem trunk: Kermes oak (Quercus
## calliprinos), or carob (denser, rounder, darker). Bark surface 0 + leaf cards surface 1.
static func oak_cards(seed: int, carob := false) -> ArrayMesh:
	var rng := RandomNumberGenerator.new()
	rng.seed = seed
	var bark := SurfaceTool.new()
	bark.begin(Mesh.PRIMITIVE_TRIANGLES)
	var leaves := SurfaceTool.new()
	leaves.begin(Mesh.PRIMITIVE_TRIANGLES)
	var bcol := Color(0.32, 0.29, 0.26) if not carob else Color(0.36, 0.31, 0.27)
	var h := rng.randf_range(1.3, 1.9)
	var cr := rng.randf_range(2.1, 2.7) * (1.1 if carob else 1.0)
	var ch := rng.randf_range(1.8, 2.4)
	var crown := Vector3(0, h + ch * 0.55, 0)
	var stems := 3 if not carob else 2
	var tops := []
	for s in stems:
		var a := TAU * s / stems + rng.randf_range(-0.4, 0.4)
		var lean := Vector3(cos(a), 0, sin(a)) * rng.randf_range(0.3, 0.7)
		var p0 := Vector3(rng.randf_range(-0.1, 0.1), -0.2, rng.randf_range(-0.1, 0.1))
		var p1 := p0 + lean * 0.5 + Vector3(0, h * 0.6, 0)
		var p2 := p0 + lean + Vector3(0, h + 0.4, 0)
		_tube(bark, p0, p1, 0.2, 0.14, bcol, 6)
		_tube(bark, p1, p2, 0.14, 0.08, bcol, 5)
		tops.append(p2)
	var clumps := 16 if not carob else 18
	for k in clumps:
		# fill a squat dome: points biased to the outer shell
		var a := rng.randf() * TAU
		var el := rng.randf_range(-0.25, 1.0)
		var rr := pow(rng.randf(), 0.4)
		var c := crown + Vector3(cos(a) * cos(el) * cr * rr * 0.85, sin(el) * ch * 0.6 * rr, sin(a) * cos(el) * cr * rr * 0.85)
		var top: Vector3 = tops[k % tops.size()]
		if k < 8:
			_tube(bark, top, top.lerp(c, 0.75), 0.07, 0.035, bcol, 4)
		var r := Vector3(rng.randf_range(0.7, 1.05), rng.randf_range(0.5, 0.7), rng.randf_range(0.7, 1.05))
		_cards(leaves, c, r, 12 if not carob else 13, 0.5, rng, crown)
	bark.index()
	var mesh := bark.commit()
	leaves.index()
	leaves.commit(mesh)
	return mesh


## Far oak/carob: trunk + lumpy dome of blobs (neutral colour: the leaf texture tints it).
static func oak_far(seed: int) -> ArrayMesh:
	var rng := RandomNumberGenerator.new()
	rng.seed = seed
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	_tube(st, Vector3(0, -0.2, 0), Vector3(0, 2.0, 0), 0.22, 0.14, Color(0.4, 0.37, 0.34), 4)
	var crown := Vector3(0, 3.3, 0)
	for k in 6:
		var a := TAU * k / 6.0 + rng.randf_range(-0.3, 0.3)
		var c := crown + Vector3(cos(a) * 1.3, rng.randf_range(-0.4, 0.5), sin(a) * 1.3)
		if k == 0:
			c = crown + Vector3(0, 0.6, 0)
		_blob(st, c, Vector3(1.35, 1.0, 1.35) * rng.randf_range(0.9, 1.1), Color(1, 1, 1) * rng.randf_range(0.88, 1.05), rng, 3, 6, 0.2, 0.55)
	return _finish(st)


## Aleppo pine: tall, slightly leaning trunk; branches in the upper half carrying flattened
## needle-tuft clumps (an open, irregular umbrella). Bark surface 0 + needle cards surface 1.
static func pine_cards(seed: int) -> ArrayMesh:
	var rng := RandomNumberGenerator.new()
	rng.seed = seed
	var bark := SurfaceTool.new()
	bark.begin(Mesh.PRIMITIVE_TRIANGLES)
	var leaves := SurfaceTool.new()
	leaves.begin(Mesh.PRIMITIVE_TRIANGLES)
	var bcol := Color(0.4, 0.3, 0.24)
	var h := rng.randf_range(8.0, 12.0)
	var lean := Vector3(rng.randf_range(-0.9, 0.9), 0, rng.randf_range(-0.9, 0.9))
	var mid := lean * 0.35 + Vector3(0, h * 0.5, 0)
	var top := lean + Vector3(0, h, 0)
	_tube(bark, Vector3(0, -0.3, 0), mid, 0.3, 0.22, bcol, 7)
	_tube(bark, mid, top, 0.22, 0.08, bcol, 6)
	var nb := rng.randi_range(7, 10)
	for k in nb:
		var t := rng.randf_range(0.5, 0.98)
		var base := Vector3(0, -0.3, 0).lerp(top, t)
		var a := TAU * k / nb + rng.randf_range(-0.4, 0.4)
		var reach := (1.0 - t) * rng.randf_range(3.2, 5.0) + 0.8
		var tip := base + Vector3(cos(a) * reach, rng.randf_range(0.4, 1.4), sin(a) * reach)
		_tube(bark, base, tip, 0.1, 0.04, bcol, 4)
		# needle tufts along the outer part of the branch and at its tip
		for j in 2:
			var c := base.lerp(tip, 0.65 + j * 0.35) + Vector3(0, 0.25, 0)
			var r := Vector3(rng.randf_range(1.0, 1.5), rng.randf_range(0.35, 0.5), rng.randf_range(1.0, 1.5))
			_cards(leaves, c, r, 9, 0.55, rng, c - Vector3(0, 0.8, 0))
	_cards(leaves, top + Vector3(0, 0.2, 0), Vector3(1.1, 0.5, 1.1), 10, 0.55, rng, top - Vector3(0, 0.8, 0))
	bark.index()
	var mesh := bark.commit()
	leaves.index()
	leaves.commit(mesh)
	return mesh


## Far pine: trunk + a few flattened canopy pads.
static func pine_far(seed: int) -> ArrayMesh:
	var rng := RandomNumberGenerator.new()
	rng.seed = seed
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	_tube(st, Vector3(0, -0.3, 0), Vector3(0.3, 8.5, 0.2), 0.26, 0.1, Color(0.42, 0.34, 0.28), 4)
	for k in 5:
		var a := TAU * k / 5.0 + rng.randf_range(-0.4, 0.4)
		var c := Vector3(0.3 + cos(a) * 1.7, rng.randf_range(7.2, 9.6), 0.2 + sin(a) * 1.7)
		if k == 0:
			c = Vector3(0.3, 9.8, 0.2)
		_blob(st, c, Vector3(1.7, 0.7, 1.7) * rng.randf_range(0.85, 1.1), Color(1, 1, 1) * rng.randf_range(0.88, 1.05), rng, 3, 6, 0.2, 0.55)
	return _finish(st)


## Tamarisk (river banks) or umbrella-thorn acacia (desert wadis): several stems with a
## feathery crown; the acacia's crown is a wide flat layer. Bark 0 + cards 1.
static func feather_tree_cards(seed: int, acacia := false) -> ArrayMesh:
	var rng := RandomNumberGenerator.new()
	rng.seed = seed
	var bark := SurfaceTool.new()
	bark.begin(Mesh.PRIMITIVE_TRIANGLES)
	var leaves := SurfaceTool.new()
	leaves.begin(Mesh.PRIMITIVE_TRIANGLES)
	var bcol := Color(0.36, 0.3, 0.26) if not acacia else Color(0.3, 0.27, 0.24)
	var stems := rng.randi_range(3, 5) if not acacia else 3
	var h := rng.randf_range(3.0, 4.2) if not acacia else rng.randf_range(3.6, 4.6)
	for s in stems:
		var a := TAU * s / stems + rng.randf_range(-0.3, 0.3)
		var spread := rng.randf_range(0.6, 1.2) if not acacia else rng.randf_range(1.6, 2.4)
		var p0 := Vector3(rng.randf_range(-0.15, 0.15), -0.2, rng.randf_range(-0.15, 0.15))
		var p1 := p0 + Vector3(cos(a) * spread * 0.35, h * 0.55, sin(a) * spread * 0.35)
		var p2 := p0 + Vector3(cos(a) * spread, h, sin(a) * spread)
		_tube(bark, p0, p1, 0.12 if not acacia else 0.16, 0.08, bcol, 5)
		_tube(bark, p1, p2, 0.08, 0.04, bcol, 4)
		var n := 4 if not acacia else 5
		for j in n:
			var off := Vector3(rng.randf_range(-1, 1), 0, rng.randf_range(-1, 1)) * (0.9 if not acacia else 1.5)
			var c := p2 + off + Vector3(0, rng.randf_range(-0.5, 0.4) if not acacia else rng.randf_range(-0.1, 0.25), 0)
			var r := Vector3(1.0, 0.9, 1.0) if not acacia else Vector3(1.5, 0.32, 1.5)
			_cards(leaves, c, r * rng.randf_range(0.8, 1.1), 9, 0.5, rng, c - Vector3(0, 0.9 if acacia else 0.6, 0))
	bark.index()
	var mesh := bark.commit()
	leaves.index()
	leaves.commit(mesh)
	return mesh


## Far tamarisk/acacia: stems + a feathery mound or a flat parasol.
static func feather_tree_far(seed: int, acacia := false) -> ArrayMesh:
	var rng := RandomNumberGenerator.new()
	rng.seed = seed
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	_tube(st, Vector3(0, -0.2, 0), Vector3(0, 3.2, 0), 0.16, 0.08, Color(0.4, 0.36, 0.32), 4)
	if acacia:
		_blob(st, Vector3(0, 4.3, 0), Vector3(3.0, 0.55, 3.0), Color(1, 1, 1), rng, 3, 7, 0.15, 0.6)
	else:
		for k in 4:
			var a := TAU * k / 4.0
			_blob(st, Vector3(cos(a) * 0.9, 3.4 + rng.randf_range(-0.3, 0.3), sin(a) * 0.9), Vector3(1.2, 1.1, 1.2), Color(1, 1, 1) * rng.randf_range(0.9, 1.05), rng, 3, 6, 0.25, 0.6)
	return _finish(st)


## Rotated/scaled lumpy chunk (angular when rings/segs are low).
static func _chunk(st: SurfaceTool, xf: Transform3D, r: Vector3, col: Color, rng: RandomNumberGenerator, rings := 3, segs := 6, jitter := 0.3, dark_bottom := 0.6) -> void:
	var tmp := SurfaceTool.new()
	tmp.begin(Mesh.PRIMITIVE_TRIANGLES)
	_blob(tmp, Vector3.ZERO, r, col, rng, rings, segs, jitter, dark_bottom)
	var arr := tmp.commit_to_arrays()
	var v: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
	var n: PackedVector3Array = arr[Mesh.ARRAY_NORMAL]
	var c: PackedColorArray = arr[Mesh.ARRAY_COLOR]
	var uv: PackedVector2Array = arr[Mesh.ARRAY_TEX_UV]
	for i in v.size():
		var wp := xf * v[i]
		st.set_color(c[i])
		st.set_normal((xf.basis * n[i]).normalized())
		st.set_uv(Vector2(wp.x + wp.z, wp.y) * 0.45 + uv[i] * 0.05)
		st.add_vertex(wp)


## Box with flat-shaded faces and box-projected UVs (cut stone).
static func _cut_box(st: SurfaceTool, xf: Transform3D, size: Vector3, col: Color, top_col: Color) -> void:
	var h := size * 0.5
	var faces := [[Vector3(1, 0, 0), Vector3(0, 0, 1), Vector3(0, 1, 0)], [Vector3(-1, 0, 0), Vector3(0, 0, -1), Vector3(0, 1, 0)],
		[Vector3(0, 0, 1), Vector3(-1, 0, 0), Vector3(0, 1, 0)], [Vector3(0, 0, -1), Vector3(1, 0, 0), Vector3(0, 1, 0)],
		[Vector3(0, 1, 0), Vector3(1, 0, 0), Vector3(0, 0, -1)], [Vector3(0, -1, 0), Vector3(1, 0, 0), Vector3(0, 0, 1)]]
	for f in faces:
		var n: Vector3 = f[0]
		var u: Vector3 = f[1]
		var v: Vector3 = f[2]
		var c := n * h
		var eu := u * absf(u.dot(h))
		var ev := v * absf(v.dot(h))
		var q := [c - eu - ev, c + eu - ev, c + eu + ev, c - eu + ev]
		var fc := top_col if n.y > 0.5 else (col * 0.82 if n.y < -0.5 else col)
		var wn := (xf.basis * n).normalized()
		# clockwise seen from outside (Godot front faces)
		var e: Vector3 = ((q[2] as Vector3) - (q[0] as Vector3)).cross((q[1] as Vector3) - (q[0] as Vector3))
		var order := [0, 2, 1, 0, 3, 2] if e.dot(n) < 0.0 else [0, 1, 2, 0, 2, 3]
		for k in order:
			var lp: Vector3 = q[k]
			var wp := xf * lp
			st.set_color(fc)
			st.set_normal(wn)
			st.set_uv(Vector2(lp.dot(u), lp.dot(v)) * 0.6 + Vector2(wp.x, wp.z) * 0.13)
			st.add_vertex(wp)


## Limestone quarry face: a stepped, cut bedrock bench, squared blocks lying around and
## rubble (~4 m across, pale so it reads from the RTS camera). One surface, vertex colours.
static func quarry(seed: int) -> ArrayMesh:
	var rng := RandomNumberGenerator.new()
	rng.seed = seed
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var lime := Color(0.9, 0.88, 0.82)
	var weathered := Color(0.74, 0.71, 0.63)
	var yaw := rng.randf() * TAU
	var b := Basis(Vector3.UP, yaw)
	# bedrock mound with two cut steps
	_chunk(st, Transform3D(b, Vector3(0, -0.15, 0)), Vector3(1.7, 0.75, 1.4), weathered, rng, 3, 7, 0.22, 0.6)
	_cut_box(st, Transform3D(b, b * Vector3(0.35, 0.45, 0.1)), Vector3(1.9, 1.1, 1.5), lime, weathered)
	_cut_box(st, Transform3D(b, b * Vector3(-0.55, 0.85, -0.2)), Vector3(1.0, 0.7, 1.2), lime, weathered)
	# loose squared blocks
	for k in rng.randi_range(4, 6):
		var a := rng.randf() * TAU
		var d := rng.randf_range(1.5, 2.4)
		var sz := Vector3(rng.randf_range(0.55, 0.85), rng.randf_range(0.4, 0.6), rng.randf_range(0.45, 0.7))
		var bb := Basis(Vector3.UP, rng.randf() * TAU).rotated(Vector3(1, 0, 0).rotated(Vector3.UP, a), rng.randf_range(-0.12, 0.12))
		var p := Vector3(cos(a) * d, sz.y * 0.4, sin(a) * d)
		_cut_box(st, Transform3D(bb, p), sz, lime * rng.randf_range(0.94, 1.04), lime * 0.97)
		if k == 0:
			_cut_box(st, Transform3D(bb, p + bb * Vector3(0.05, sz.y, 0.0)), sz * Vector3(0.9, 0.9, 0.9), lime, lime * 0.97)
	# rubble and chips
	for k in 10:
		var a := rng.randf() * TAU
		var d := rng.randf_range(0.9, 2.6)
		var r := rng.randf_range(0.1, 0.24)
		_chunk(st, Transform3D(Basis(), Vector3(cos(a) * d, r * 0.2, sin(a) * d)), Vector3(r, r * 0.6, r), lime * rng.randf_range(0.85, 1.0), rng, 2, 4, 0.3, 0.7)
	st.index()
	return st.commit()


## Gold-bearing outcrop: dark host rock cut by white quartz veins (surface 0, vertex
## colours) studded with gold (surface 1: small facets for the glinting ore material).
static func gold_vein(seed: int) -> ArrayMesh:
	var rng := RandomNumberGenerator.new()
	rng.seed = seed
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var host := Color(0.17, 0.16, 0.15)   # x the limestone detail texture: dark grey
	var chunks := []
	for k in 4:
		var a := TAU * k / 4.0 + rng.randf_range(-0.4, 0.4)
		var d := 0.0 if k == 0 else rng.randf_range(0.9, 1.5)
		var r := Vector3(rng.randf_range(0.8, 1.2), rng.randf_range(0.6, 1.0), rng.randf_range(0.7, 1.0)) * (1.15 if k == 0 else 0.7)
		var bb := Basis(Vector3.UP, rng.randf() * TAU).rotated(Vector3(1, 0, 0), rng.randf_range(-0.25, 0.25))
		var p := Vector3(cos(a) * d, r.y * 0.55, sin(a) * d)
		var tone := rng.randf_range(0.85, 1.15)
		_chunk(st, Transform3D(bb, p), r, Color(host.r * tone, host.g * tone, host.b * tone * 1.05), rng, 3, 6, 0.34, 0.65)
		chunks.append([p, r, bb])
	# quartz veins: thin pale slabs slicing through the chunks
	var veins := []
	for k in 3:
		var ch: Array = chunks[k % chunks.size()]
		var p: Vector3 = ch[0]
		var r: Vector3 = ch[1]
		var vb := Basis(Vector3.UP, rng.randf() * TAU).rotated(Vector3(0, 0, 1), rng.randf_range(0.5, 1.1))
		_chunk(st, Transform3D(vb, p + Vector3(0, r.y * 0.15, 0)), Vector3(r.x * 1.05, 0.07, r.z * 0.35), Color(1.0, 0.98, 0.93), rng, 2, 6, 0.15, 0.85)
		veins.append([p + Vector3(0, r.y * 0.15, 0), vb, r])
	st.index()
	var out := st.commit()
	# gold: nuggets and flakes along the veins and on the upper faces
	var gs := SurfaceTool.new()
	gs.begin(Mesh.PRIMITIVE_TRIANGLES)
	for k in 70:
		var c: Vector3
		if k < 45:
			var v: Array = veins[k % veins.size()]
			var vr: Vector3 = v[2]
			c = (v[0] as Vector3) + (v[1] as Basis) * Vector3(rng.randf_range(-vr.x, vr.x), 0.05, rng.randf_range(-vr.z, vr.z) * 0.35)
		else:
			var ch: Array = chunks[rng.randi() % chunks.size()]
			var cr: Vector3 = ch[1]
			var a := rng.randf() * TAU
			var el := rng.randf_range(0.25, 1.2)
			c = (ch[0] as Vector3) + Vector3(cos(a) * cos(el) * cr.x, sin(el) * cr.y, sin(a) * cos(el) * cr.z) * 0.92
		var s := rng.randf_range(0.05, 0.12)
		_blob(gs, c, Vector3(s, s * 0.6, s), Color(1, 1, 1), rng, 2, 4, 0.25, 0.9)
	gs.index()
	gs.commit(out)
	return out


## Marsh vegetation for the GPU reed layer (grass.gdshader mode 3, UV2.x = variant):
## 0 common reed (Phragmites: tall thin stems, strap leaves, purple-brown plumes),
## 1 bulrush / cattail (flat blade leaves, brown cigar heads), 2 papyrus (bare triangular
## stems with drooping mop heads; Hula), 3 sedge tussock (dense blue-green, knee-high).
## Vertex colours are sRGB; UV.y 1 at the base .. 0 at the top (wind weight).
static func reeds(seed: int, coarse := false) -> ArrayMesh:
	var rng := RandomNumberGenerator.new()
	rng.seed = seed
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var k_stems := 7 if coarse else 10
	# 0 Phragmites
	_set_var(st, 0)
	for k in k_stems:
		var a := rng.randf() * TAU
		var b := Vector3(cos(a), 0, sin(a)) * rng.randf_range(0.0, 0.45)
		var h := rng.randf_range(1.8, 2.8)
		var top := b + Vector3(rng.randf_range(-0.15, 0.15), h, rng.randf_range(-0.15, 0.15))
		_stalk(st, b, top, 0.012, Color(0.55, 0.56, 0.32))
		for l in 2:
			var y := rng.randf_range(0.35, 0.8)
			var la := rng.randf() * TAU
			_blade(st, b.lerp(top, y), Vector3(cos(la), 0, sin(la)), rng.randf_range(0.35, 0.55), 0.025, Color(0.42, 0.52, 0.26), 0.55)
		if rng.randf() < 0.7:
			_blob(st, top + Vector3(0.03, 0.1, 0.0), Vector3(0.04, 0.15, 0.04), Color(0.46, 0.38, 0.3), rng, 2, 4, 0.2, 0.85)
	# 1 bulrush / cattail
	_set_var(st, 1)
	for k in (8 if coarse else 14):
		var a := rng.randf() * TAU
		var b := Vector3(cos(a), 0, sin(a)) * rng.randf_range(0.0, 0.35)
		_blade(st, b, Vector3(cos(a + rng.randf_range(-1, 1)), 0, sin(a)), rng.randf_range(1.2, 1.9), 0.03, Color(0.36, 0.48, 0.22), 0.12)
	for k in (3 if coarse else 5):
		var b := Vector3(rng.randf_range(-0.25, 0.25), 0, rng.randf_range(-0.25, 0.25))
		var top := b + Vector3(rng.randf_range(-0.08, 0.08), rng.randf_range(1.5, 2.1), rng.randf_range(-0.08, 0.08))
		_stalk(st, b, top, 0.01, Color(0.45, 0.5, 0.28))
		# velvety cigar head (a 2-ring blob reads as a flat diamond close up)
		_blob(st, top - Vector3(0, 0.22, 0), Vector3(0.028, 0.12, 0.028), Color(0.27, 0.18, 0.11), rng,
				3 if coarse else 5, 5 if coarse else 6, 0.04, 0.8)
	# 2 papyrus
	_set_var(st, 2)
	for k in (5 if coarse else 8):
		var a := rng.randf() * TAU
		var b := Vector3(cos(a), 0, sin(a)) * rng.randf_range(0.0, 0.4)
		var top := b + Vector3(cos(a) * rng.randf_range(0.1, 0.45), rng.randf_range(2.0, 3.2), sin(a) * rng.randf_range(0.1, 0.45))
		_stalk(st, b, top, 0.016, Color(0.4, 0.55, 0.26))
		# mop head: drooping rays
		for r in (5 if coarse else 7):
			var ra := TAU * r / (5.0 if coarse else 7.0) + rng.randf_range(-0.2, 0.2)
			_blade(st, top, Vector3(cos(ra), 0, sin(ra)), rng.randf_range(0.28, 0.4), 0.012, Color(0.5, 0.62, 0.26), -0.25)
	# 3 sedge tussock
	_set_var(st, 3)
	for k in (10 if coarse else 16):
		var a := TAU * k / (10.0 if coarse else 16.0) + rng.randf_range(-0.2, 0.2)
		var b := Vector3(cos(a), 0, sin(a)) * rng.randf_range(0.0, 0.18)
		_blade(st, b, Vector3(cos(a), 0, sin(a)), rng.randf_range(0.55, 0.95), 0.018, Color(0.3, 0.42, 0.24) * rng.randf_range(0.85, 1.15), rng.randf_range(0.2, 0.6))
	st.index()
	return st.commit()


static func _blade(st: SurfaceTool, base: Vector3, d: Vector3, length: float, width: float, col: Color, lean := 0.4) -> void:
	## Arching strap leaf from `base`, mostly upright for lean ~0, drooping for lean < 0.
	var side := Vector3(-d.z, 0, d.x).normalized()
	var prev_l := base - side * width
	var prev_r := base + side * width
	for i in range(1, 5):
		var t := i / 4.0
		var p := base + d * length * (maxf(lean, 0.1) * t * t + 0.05 * t) + Vector3.UP * length * (t - absf(minf(lean, 0.0)) * t * t * 2.0) * (1.0 - maxf(lean, 0.0) * 0.45 * t * t)
		var w := width * (1.0 - t * 0.9)
		var l := p - side * w
		var r := p + side * w
		var q := [prev_l, prev_r, l, r]
		var n := side.cross((p - base).normalized()).normalized()
		for k in [0, 2, 1, 1, 2, 3]:
			st.set_color(col * (0.78 + 0.3 * t))
			st.set_normal(n)
			st.set_uv(Vector2(0, 1.0 - t * clampf((base.y + length) / 2.5, 0.3, 1.0)))
			st.set_uv2(Vector2(_cur_var, 0))
			st.add_vertex(q[k])
		prev_l = l
		prev_r = r
