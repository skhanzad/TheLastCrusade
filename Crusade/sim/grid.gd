extends RefCounted
## Static/slow-changing spatial data for the sim on a 2 m grid:
##  - terrain height cache (bilinear, sampled once from Game.terrain.height)
##  - blockers: 1 = terrain (cliff/water from Game.nav), 2 = building footprint
##  - bmap: building index + 1 per cell (into `blist`) for exact footprint tests
## The per-frame soldier hash lives in sim.gd (member packed arrays, written in place).

const CELL := 2.0
const INV := 0.5

var half := 768.0
var n := 768                    ## cells per side
var hn := 769                   ## height samples per side (n + 1)
var h := PackedFloat32Array()   ## heights at cell corners
var block := PackedByteArray()  ## 0 free, 1 terrain, 2 building
var bmap := PackedInt32Array()  ## building slot + 1 (0 = none)
var blist: Array[Building] = []
var dirty := false              ## buildings changed; rebuild raster next frame
const GCELL := 4.0
var gn := 0                     ## ground-speed cells per side (4 m)
var gspd := PackedByteArray()   ## ground speed * 255 (mud, marsh, wading); read-only after setup


func setup(map_size: float) -> void:
	half = map_size * 0.5
	n = int(ceil(map_size * INV))
	hn = n + 1
	h.resize(hn * hn)
	block.resize(n * n)
	block.fill(0)
	bmap.resize(n * n)
	bmap.fill(0)
	var t := Game.terrain
	var t0 := Time.get_ticks_msec()
	if t:
		for j in hn:
			var z := -half + j * CELL
			var row := j * hn
			for i in hn:
				h[row + i] = t.height(-half + i * CELL, z)
	var t1 := Time.get_ticks_msec()
	_bake_terrain_block()
	var t2 := Time.get_ticks_msec()
	gn = int(ceil(map_size / GCELL))
	var nav := Game.nav
	if nav and nav.n == gn and is_equal_approx(nav.cell, GCELL) and nav.ground.size() == gn * gn:
		gspd = nav.ground   # baked once with the nav grid (same 4 m cells)
	elif t and t.has_method("bake_ground_speed"):
		gspd = t.bake_ground_speed(gn, half, GCELL)
	if gspd.size() != gn * gn:
		gspd.resize(gn * gn)
		gspd.fill(255)
	var slow := 0
	for b in gspd:
		if b < 240:
			slow += 1
	print("SIM grid %dx%d heights %d ms, blockers %d ms, ground %d ms (%.1f%% slow)" % [n, n, t1 - t0, t2 - t1,
		Time.get_ticks_msec() - t2, 100.0 * slow / maxf(1.0, gspd.size())])


## Ground speed multiplier at (x, z) for foot (mud, marsh, wading); thread-safe.
func ground(x: float, z: float) -> float:
	var i := clampi(int((x + half) * 0.25), 0, gn - 1)
	var j := clampi(int((z + half) * 0.25), 0, gn - 1)
	return gspd[j * gn + i] * 0.0039216 if gn > 0 else 1.0


func _bake_terrain_block() -> void:
	var nav := Game.nav
	if nav == null or nav.terrain_block.is_empty():
		return
	for cz in n:
		var z := -half + (cz + 0.5) * CELL
		for cx in n:
			var x := -half + (cx + 0.5) * CELL
			var nc := nav.to_cell(Vector3(x, 0, z))
			if nav.terrain_block[nc.y * nav.n + nc.x] != 0:
				block[cz * n + cx] = 1


func height(x: float, z: float) -> float:
	var fx := clampf((x + half) * INV, 0.0, hn - 1.001)
	var fz := clampf((z + half) * INV, 0.0, hn - 1.001)
	var i := int(fx)
	var j := int(fz)
	var tx := fx - i
	var tz := fz - j
	var k := j * hn + i
	return lerpf(lerpf(h[k], h[k + 1], tx), lerpf(h[k + hn], h[k + hn + 1], tx), tz)


func cell_of(x: float, z: float) -> int:
	var cx := clampi(int((x + half) * INV), 0, n - 1)
	var cz := clampi(int((z + half) * INV), 0, n - 1)
	return cz * n + cx


func resample(center: Vector3, radius: float) -> void:
	## Refresh cached heights in an area (terrain flattened under a building).
	var t := Game.terrain
	if t == null:
		return
	var i0 := clampi(int((center.x - radius + half) * INV), 0, hn - 1)
	var i1 := clampi(int((center.x + radius + half) * INV) + 1, 0, hn - 1)
	var j0 := clampi(int((center.z - radius + half) * INV), 0, hn - 1)
	var j1 := clampi(int((center.z + radius + half) * INV) + 1, 0, hn - 1)
	for j in range(j0, j1 + 1):
		for i in range(i0, i1 + 1):
			h[j * hn + i] = t.height(-half + i * CELL, -half + j * CELL)


func rebuild_buildings(list: Array) -> void:
	## Rasterise every live building footprint into bmap/block (2 = building).
	for i in block.size():
		if block[i] == 2:
			block[i] = 0
	bmap.fill(0)
	blist.clear()
	for b: Building in list:
		if b == null or not b.alive:
			continue
		blist.append(b)
		var slot := blist.size()
		var bas := b.basis()
		var inv := bas.inverse()
		# thin walls/palisades still cover at least one row of cells
		var ex := b.size.x * 0.5 + 0.2
		var ez := b.size.y * 0.5 + 0.2
		var r := Vector2(ex, ez).length() + CELL
		var x0 := clampi(int((b.pos.x - r + half) * INV), 0, n - 1)
		var x1 := clampi(int((b.pos.x + r + half) * INV), 0, n - 1)
		var z0 := clampi(int((b.pos.z - r + half) * INV), 0, n - 1)
		var z1 := clampi(int((b.pos.z + r + half) * INV), 0, n - 1)
		var cover_x := ex + CELL * 0.5 if b.size.x < CELL * 1.5 else ex
		var cover_z := ez + CELL * 0.5 if b.size.y < CELL * 1.5 else ez
		for cz in range(z0, z1 + 1):
			for cx in range(x0, x1 + 1):
				var c := Vector3(-half + (cx + 0.5) * CELL - b.pos.x, 0.0, -half + (cz + 0.5) * CELL - b.pos.z)
				var l := inv * c
				if absf(l.x) <= cover_x and absf(l.z) <= cover_z:
					var k := cz * n + cx
					bmap[k] = slot
					if block[k] == 0:
						block[k] = 2
	dirty = false


func building_at_cell(k: int) -> Building:
	var b := bmap[k]
	return blist[b - 1] if b > 0 and b <= blist.size() else null


func terrain_blocked(x: float, z: float) -> bool:
	return block[cell_of(x, z)] == 1
