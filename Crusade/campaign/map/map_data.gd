extends RefCounted
## Static geography of the campaign map and the travel model.
## Data: res://assets/campaign/ (built from NOAA ETOPO 2022 by tools/build_campaign_data.py):
##   height.res (m, 0.5 km cells), water.res (water level m, -9999 none), class.res (terrain class),
##   climate.res (rain, forest, basalt, red rock), cover.res (marsh, dunes, irrigation, salt),
##   travel.res (2 km travel grid: weight x10, 0 blocked), anchor.res (road points per 2 km cell),
##   flora.res (tree/reed/rock instances), geo.json (rivers, roads, lakes, fords, chunk bounds).
## Runtime: tracks join every settlement of the campaign to the road network (cached).

const DIR := "res://assets/campaign/"
const CACHE_DIR := "user://campaign_cache/"
const EXAG := 4.0                     ## vertical exaggeration of the terrain
const VSCALE := EXAG * 0.001          ## world units (km) per metre of elevation

enum { SEA, LAKE, PLAIN, HILLS, MOUNTAIN, DESERT, FOREST, MARSH, RIVER, COAST, ROAD, FORD }
const NAMES: Array[StringName] = [&"sea", &"sea", &"plain", &"hills", &"mountain", &"desert", &"forest",
	&"marsh", &"river", &"coast", &"road", &"river"]
const SPEED := [0.0, 0.0, 1.0, 0.78, 0.45, 0.72, 0.7, 0.4, 0.35, 1.0, 1.3, 0.85]
const TRACK_W := 11                    ## travel weight x10 of a runtime track

var meta := {}
var data_sig := ""                     ## hash of geo.json: runtime caches are keyed on it
var w := 0
var h := 0
var cell := 0.5
var cw := 0
var ch := 0
var ccell := 2.0
var size_km := Vector2.ZERO
var heights := PackedFloat32Array()   ## metres, w*h
var water := PackedFloat32Array()     ## per cell: water level (m, -9999 none; spread 2 cells past the shore), wet 0/1
var cls := PackedByteArray()
var climate := PackedByteArray()      ## RGBA8 per cell
var cover := PackedByteArray()        ## RGBA8 per cell
var travel := PackedByteArray()       ## cw*ch
var reach := PackedByteArray()        ## cw*ch: 255 = mainland (the travel cells A* can reach)
var anchors := PackedFloat32Array()   ## cw*ch*2, -1 none
var img_height: Image
var img_water: Image
var img_climate: Image
var img_cover: Image
var img_beyond: Image                 ## backdrop heights around the window (2 km), or null
var img_beyond_cov: Image             ## backdrop rain, irrigation, river, sea
var beyond_rect := Rect2()            ## backdrop extent in map km
var astar := AStarGrid2D.new()
var tracks: Array = []                ## [{pts: PackedVector2Array, settlement: id}]
var _cache := {}
var _cache_order: Array = []
var stats := {"paths": 0, "path_ms": 0.0, "path_max_ms": 0.0, "partial": 0, "failed": 0}


func load_all() -> bool:
	var t0 := Time.get_ticks_usec()
	var f := FileAccess.open(DIR + "geo.json", FileAccess.READ)
	if f == null:
		push_error("campaign map: missing %sgeo.json" % DIR)
		return false
	var txt := f.get_as_text()
	meta = JSON.parse_string(txt)
	data_sig = txt.md5_text().substr(0, 10)
	w = int(meta.w)
	h = int(meta.h)
	cell = float(meta.cell)
	cw = int(meta.cw)
	ch = int(meta.ch)
	ccell = float(meta.ccell)
	size_km = Vector2(meta.size_km[0], meta.size_km[1])
	img_height = load(DIR + "height.res")
	var hf := img_height.duplicate() as Image
	hf.convert(Image.FORMAT_RF)
	heights = hf.get_data().to_float32_array()
	img_water = load(DIR + "water.res")
	var wf := img_water.duplicate() as Image
	wf.convert(Image.FORMAT_RGF)
	water = wf.get_data().to_float32_array()
	cls = (load(DIR + "class.res") as Image).get_data()
	img_climate = load(DIR + "climate.res")
	climate = img_climate.get_data()
	img_cover = load(DIR + "cover.res")
	cover = img_cover.get_data()
	travel = (load(DIR + "travel.res") as Image).get_data()
	if ResourceLoader.exists(DIR + "reach.res"):
		reach = (load(DIR + "reach.res") as Image).get_data()
	else:
		reach = PackedByteArray()
		reach.resize(cw * ch)
		reach.fill(255)
	anchors = (load(DIR + "anchor.res") as Image).get_data().to_float32_array()
	if ResourceLoader.exists(DIR + "beyond.res") and FileAccess.file_exists(DIR + "beyond.json"):
		var bm: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(DIR + "beyond.json"))
		img_beyond = load(DIR + "beyond.res")
		img_beyond_cov = load(DIR + "beyond_cov.res")
		beyond_rect = Rect2(float(bm.x0), float(bm.y0), float(bm.w) * float(bm.cell), float(bm.h) * float(bm.cell))
	_build_astar()
	print("CMAP data %dx%d travel %dx%d loaded in %d ms" % [w, h, cw, ch, (Time.get_ticks_usec() - t0) / 1000])
	return true


func _build_astar() -> void:
	astar.region = Rect2i(0, 0, cw, ch)
	astar.cell_size = Vector2(ccell, ccell)
	astar.offset = Vector2(ccell * 0.5, ccell * 0.5)
	astar.diagonal_mode = AStarGrid2D.DIAGONAL_MODE_ONLY_IF_NO_OBSTACLES
	astar.default_compute_heuristic = AStarGrid2D.HEURISTIC_EUCLIDEAN
	astar.default_estimate_heuristic = AStarGrid2D.HEURISTIC_EUCLIDEAN
	astar.update()
	var i := 0
	for y in ch:
		for x in cw:
			var t := travel[i]
			if t == 0:
				astar.set_point_solid(Vector2i(x, y), true)
			else:
				astar.set_point_weight_scale(Vector2i(x, y), t * 0.1)
			i += 1


# ------------------------------------------------------------------ sampling
func _fine(p: Vector2) -> int:
	var x := clampi(int(p.x / cell + 0.5), 0, w - 1)
	var y := clampi(int(p.y / cell + 0.5), 0, h - 1)
	return y * w + x


func in_bounds(p: Vector2) -> bool:
	return p.x >= 0.0 and p.y >= 0.0 and p.x <= size_km.x and p.y <= size_km.y


## Terrain elevation in metres, interpolated exactly like the LOD0 mesh (two triangles per cell).
func elev(p: Vector2) -> float:
	var fx := clampf(p.x / cell, 0.0, w - 1.001)
	var fy := clampf(p.y / cell, 0.0, h - 1.001)
	var ix := int(fx)
	var iy := int(fy)
	var tx := fx - ix
	var ty := fy - iy
	var i := iy * w + ix
	var a := heights[i]
	var d := heights[i + w + 1]
	if tx >= ty:
		return a + (heights[i + 1] - a) * tx + (d - heights[i + 1]) * ty
	return a + (heights[i + w] - a) * ty + (d - heights[i + w]) * tx


func water_level(p: Vector2) -> float:
	return water[_fine(p) * 2]


## World Y of the visible surface (water surface over lakes and the sea).
func surface_y(p: Vector2) -> float:
	var e := maxf(elev(p), -600.0)
	var i := _fine(p) * 2
	var wl := water[i]
	if water[i + 1] > 0.5 and wl > e:
		e = wl
	return e * VSCALE


func cls_at(p: Vector2) -> int:
	if not in_bounds(p):
		return SEA if p.x < 0.0 else MOUNTAIN
	return cls[_fine(p)]


func rain(p: Vector2) -> float:
	return climate[_fine(p) * 4] / 255.0 * 1400.0


func cover_at(p: Vector2) -> Color:
	var i := _fine(p) * 4
	return Color(cover[i] / 255.0, cover[i + 1] / 255.0, cover[i + 2] / 255.0, cover[i + 3] / 255.0)


func near_class(p: Vector2, r: float, classes: Array) -> bool:
	if cls_at(p) in classes:
		return true
	for ring in [r * 0.5, r]:
		for k in 12:
			var a := TAU * k / 12.0
			if cls_at(p + Vector2(cos(a), sin(a)) * ring) in classes:
				return true
	return false


func is_land(p: Vector2) -> bool:
	if not in_bounds(p):
		return false
	var c := cls[_fine(p)]
	return c != SEA and c != LAKE


func speed(p: Vector2) -> float:
	if not in_bounds(p):
		return 0.0
	return SPEED[cls[_fine(p)]]


func biome(p: Vector2) -> StringName:
	var c := cls_at(p)
	if c == MARSH or cover_at(p).r > 0.45:
		return &"marsh"
	if near_class(p, 3.0, [SEA]):
		return &"coast"
	if near_class(p, 2.0, [RIVER, FORD, LAKE]):
		return &"river"
	if c == DESERT or (rain(p) < 240.0 and cover_at(p).b < 0.3):
		return &"desert"
	return &"levant"


# ------------------------------------------------------------------ travel
func _ccell(p: Vector2) -> Vector2i:
	return Vector2i(clampi(int(p.x / ccell), 0, cw - 1), clampi(int(p.y / ccell), 0, ch - 1))


func _cweight(c: Vector2i) -> int:
	return travel[c.y * cw + c.x]


## Nearest open mainland travel cell (ring search; islands, enclaves and blocked cells are left).
func snap(c: Vector2i, max_r := 60) -> Vector2i:
	if _open(c):
		return c
	for r in range(1, max_r + 1):
		var best := Vector2i(-1, -1)
		var bd := 1e9
		for dy in range(-r, r + 1):
			for dx in range(-r, r + 1):
				if absi(dx) != r and absi(dy) != r:
					continue
				var q := c + Vector2i(dx, dy)
				if q.x < 0 or q.y < 0 or q.x >= cw or q.y >= ch or not _open(q):
					continue
				var d := float(dx * dx + dy * dy)
				if d < bd:
					bd = d
					best = q
		if best.x >= 0:
			return best
	return c


func _open(c: Vector2i) -> bool:
	var i := c.y * cw + c.x
	return reach[i] != 0 and not astar.is_point_solid(c)


func _cpoint(c: Vector2i) -> Vector2:
	var i := (c.y * cw + c.x) * 2
	var ax := anchors[i]
	if ax >= 0.0:
		return Vector2(ax, anchors[i + 1])
	return Vector2((c.x + 0.5) * ccell, (c.y + 0.5) * ccell)


func _los(a: Vector2i, b: Vector2i, wmax: int) -> bool:
	var d := Vector2(b - a)
	var n := int(ceil(d.length() * 2.0))
	for k in range(1, n):
		var q := Vector2(a) + d * (float(k) / n)
		var c := Vector2i(int(round(q.x)), int(round(q.y)))
		var t := travel[c.y * cw + c.x]
		if t == 0 or t > wmax:
			return false
	return true


## Land route from a to b on the 2 km grid (roads preferred), simplified to a polyline.
## Both ends snap to the nearest open mainland cell, so the result always starts at `a`, ends at
## `b` and makes progress (points closer than 50 m are merged); empty only when a == b.
func find_path(a: Vector2, b: Vector2) -> PackedVector2Array:
	if a.distance_to(b) < 0.05:
		return PackedVector2Array()
	var t0 := Time.get_ticks_usec()
	var ca := snap(_ccell(a))
	var cb := snap(_ccell(b))
	var out := PackedVector2Array([a])
	if ca == cb:
		out.append(b)
		return out
	var key := Vector4i(ca.x, ca.y, cb.x, cb.y)
	var mid: PackedVector2Array = _cache.get(key, PackedVector2Array())
	if not _cache.has(key):
		var ids := astar.get_id_path(ca, cb, true)
		if not ids.is_empty():
			if ids[-1] != cb:
				stats.partial += 1
			# greedy line-of-sight simplification that never crosses worse ground than the route used
			var keep: Array[Vector2i] = [ids[0]]
			var i := 0
			var n := ids.size()
			while i < n - 1:
				var j := mini(n - 1, i + 12)
				var found := i + 1
				while j > i + 1:
					var wmax := maxi(_cweight(ids[i]), _cweight(ids[j]))
					if _los(ids[i], ids[j], wmax):
						found = j
						break
					j -= 1
				keep.append(ids[found])
				i = found
			for k in range(1, keep.size() - 1):
				mid.append(_cpoint(keep[k]))
			if ids[-1] != cb:
				mid.append(_cpoint(ids[-1]))
		else:
			stats.failed += 1
		_cache[key] = mid
		_cache_order.append(key)
		if _cache_order.size() > 4000:
			_cache.erase(_cache_order.pop_front())
	for q in mid:
		if q.distance_to(out[out.size() - 1]) > 0.05:
			out.append(q)
	if b.distance_to(out[out.size() - 1]) > 0.05:
		out.append(b)
	elif out.size() > 1:
		out[out.size() - 1] = b
	else:
		out.append(b)
	var ms := (Time.get_ticks_usec() - t0) / 1000.0
	stats.paths += 1
	stats.path_ms += ms
	stats.path_max_ms = maxf(stats.path_max_ms, ms)
	return out


func clear_path_cache() -> void:
	_cache.clear()
	_cache_order.clear()


# ------------------------------------------------------------------ runtime tracks
## Connect every settlement to the road network with a track (cached per settlement layout).
func connect_settlements(sites: Array) -> void:
	var t0 := Time.get_ticks_msec()
	var sig := ""
	for s in sites:
		sig += "%d:%d:%d;" % [s.id, int(s.pos.x * 10), int(s.pos.y * 10)]
	var key := "tracks_%s_%s" % [sig.md5_text().substr(0, 12), data_sig]
	var path := CACHE_DIR + key + ".json"
	tracks.clear()
	if FileAccess.file_exists(path):
		var data = JSON.parse_string(FileAccess.get_file_as_string(path))
		if data is Array:
			for t in data:
				var pts := PackedVector2Array()
				for q in t.pts:
					pts.append(Vector2(q[0], q[1]))
				tracks.append({"pts": pts, "settlement": int(t.settlement), "cells": t.cells})
	else:
		for s in sites:
			var c := snap(_ccell(s.pos))
			if _near_road(c, 1):
				continue
			var goal := _nearest_road(c, 45)
			if goal.x < 0:
				continue
			var ids := astar.get_id_path(c, goal, false)
			if ids.size() < 2:
				continue
			var pts := PackedVector2Array([s.pos])
			var cells := []
			for k in range(1, ids.size()):
				pts.append(_cpoint(ids[k]) if k == ids.size() - 1 else Vector2((ids[k].x + 0.5) * ccell, (ids[k].y + 0.5) * ccell))
				cells.append([ids[k].x, ids[k].y])
			tracks.append({"pts": _smooth(pts), "settlement": s.id, "cells": cells})
			_apply_track(cells)
		DirAccess.make_dir_recursive_absolute(CACHE_DIR)
		var arr := []
		for t in tracks:
			var q := []
			for p in t.pts:
				q.append([snappedf(p.x, 0.001), snappedf(p.y, 0.001)])
			arr.append({"pts": q, "settlement": t.settlement, "cells": t.cells})
		var f := FileAccess.open(path, FileAccess.WRITE)
		if f:
			f.store_string(JSON.stringify(arr))
	for t in tracks:
		_apply_track(t.cells)
		_raster_track(t.pts)
	clear_path_cache()
	print("CMAP tracks %d in %d ms" % [tracks.size(), Time.get_ticks_msec() - t0])


func _apply_track(cells: Array) -> void:
	for q in cells:
		var c := Vector2i(int(q[0]), int(q[1]))
		var i := c.y * cw + c.x
		if travel[i] == 0 or travel[i] > TRACK_W:
			travel[i] = TRACK_W
			astar.set_point_solid(c, false)
			astar.set_point_weight_scale(c, TRACK_W * 0.1)


func _raster_track(pts: PackedVector2Array) -> void:
	for k in range(pts.size() - 1):
		var a := pts[k]
		var b := pts[k + 1]
		var n := int(ceil(a.distance_to(b) / (cell * 0.5)))
		for j in n + 1:
			var p := a.lerp(b, float(j) / maxf(1.0, n))
			var i := _fine(p)
			var c := cls[i]
			if c == RIVER:
				cls[i] = FORD
			elif c != SEA and c != LAKE and c != FORD:
				cls[i] = ROAD


func _near_road(c: Vector2i, r: int) -> bool:
	for dy in range(-r, r + 1):
		for dx in range(-r, r + 1):
			var q := c + Vector2i(dx, dy)
			if q.x >= 0 and q.y >= 0 and q.x < cw and q.y < ch and travel[q.y * cw + q.x] == 10:
				return true
	return false


func _nearest_road(c: Vector2i, max_r: int) -> Vector2i:
	for r in range(1, max_r + 1):
		var best := Vector2i(-1, -1)
		var bd := 1e9
		for dy in range(-r, r + 1):
			for dx in range(-r, r + 1):
				if absi(dx) != r and absi(dy) != r:
					continue
				var q := c + Vector2i(dx, dy)
				if q.x < 0 or q.y < 0 or q.x >= cw or q.y >= ch or travel[q.y * cw + q.x] != 10:
					continue
				var d := float(dx * dx + dy * dy)
				if d < bd:
					bd = d
					best = q
		if best.x >= 0:
			return best
	return Vector2i(-1, -1)


func _smooth(p: PackedVector2Array) -> PackedVector2Array:
	var q := p
	for _it in 2:
		if q.size() < 3:
			break
		var r := PackedVector2Array([q[0]])
		for k in range(q.size() - 1):
			r.append(q[k].lerp(q[k + 1], 0.25))
			r.append(q[k].lerp(q[k + 1], 0.75))
		r.append(q[-1])
		q = r
	return q
