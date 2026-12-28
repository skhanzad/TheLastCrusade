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
		for k in 34:
			var a := rng.randf() * TAU
			var y := rng.randf_range(0.4, 1.05)
			var rr := rng.randf_range(0.65, 1.05)
			var c := Vector3(cos(a) * rr, y, sin(a) * rr)
			var br := rng.randf_range(0.09, 0.12)   # oversized so the fruit still reads from the RTS camera
			_blob(bs, c, Vector3(br, br, br), Color(0.72, 0.07, 0.1) if k % 3 else Color(0.34, 0.06, 0.3), rng, 2, 4, 0.0, 0.8)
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
	for k in 22:
		var a := rng.randf() * TAU
		var el := rng.randf_range(-0.15, 0.9)
		var d := Vector3(cos(a) * cos(el), sin(el), sin(a) * cos(el))
		var c := Vector3(0, 0.38, 0) + d * Vector3(0.95, 0.5, 0.95) * rng.randf_range(0.75, 1.0)
		var col := Color(0.75, 0.06, 0.09) if k % 4 else Color(0.32, 0.05, 0.28)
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
