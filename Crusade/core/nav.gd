class_name NavGrid
extends RefCounted
## Coarse navigation grid over the whole map, backed by native AStarGrid2D.
## One grid per faction so own gates are open and enemy gates are walls.
## Regiments path once per order; soldiers steer to formation slots locally.
## Contract: ARCHITECTURE.md §NavGrid. Owned by the integrator.

const FACTIONS := 2             ## grids 0..FACTIONS-1 for factions, grid FACTIONS = neutral
var cell := 4.0
var half := 768.0
var n := 384
var grids: Array[AStarGrid2D] = []
var solid := PackedInt32Array()     ## refcount of blockers per cell (terrain + buildings)
var gate := PackedInt32Array()      ## faction id whose gate covers the cell, -1 none
var terrain_block := PackedByteArray()
var weight := PackedFloat32Array()
var ground := PackedByteArray()     ## ground speed * 255 per cell (TerrainApi.bake_ground_speed)
const BOG := 170                    ## ground below this (g < 0.67: mud, marsh, wading) = bog
var _bt: TerrainApi                 ## terrain being baked (worker threads read it)
var _row_slope: Array = []
var _row_block: Array = []


func setup(map_size: float, cell_size := 4.0) -> void:
	cell = cell_size
	half = map_size * 0.5
	n = int(ceil(map_size / cell))
	solid.resize(n * n)
	solid.fill(0)
	gate.resize(n * n)
	gate.fill(-1)
	terrain_block.resize(n * n)
	terrain_block.fill(0)
	weight.resize(n * n)
	weight.fill(1.0)
	grids.clear()
	for i in FACTIONS + 1:
		var g := AStarGrid2D.new()
		g.region = Rect2i(0, 0, n, n)
		g.cell_size = Vector2(cell, cell)
		g.diagonal_mode = AStarGrid2D.DIAGONAL_MODE_ONLY_IF_NO_OBSTACLES
		g.default_compute_heuristic = AStarGrid2D.HEURISTIC_OCTILE
		g.default_estimate_heuristic = AStarGrid2D.HEURISTIC_OCTILE
		g.update()
		grids.append(g)


func bake_from_terrain(t: TerrainApi) -> void:
	## Water and cliffs become solid; slopes cost more. Rows are sampled on worker threads
	## (terrain queries are read-only), then merged here.
	var t0 := Time.get_ticks_usec()
	_row_slope.resize(n)
	_row_block.resize(n)
	# fast path: the terrain hands over slope + deep water for every cell centre in bulk
	var bulk: Array = t.call(&"bake_nav", n, half, cell) if t.has_method(&"bake_nav") else []
	if bulk.size() == 2 and (bulk[0] as PackedFloat32Array).size() == n * n:
		var sl: PackedFloat32Array = bulk[0]
		var wt: PackedByteArray = bulk[1]
		for cz in n:
			var a := cz * n
			var bls := wt.slice(a, a + n)
			var sls := sl.slice(a, a + n)
			for cx in n:
				if sls[cx] > 0.62:
					bls[cx] = 1
			_row_slope[cz] = sls
			_row_block[cz] = bls
	else:
		_bt = t
		var task := WorkerThreadPool.add_group_task(_bake_row, n, -1, true, "nav bake")
		WorkerThreadPool.wait_for_group_task_completion(task)
		_bt = null
	var t1 := Time.get_ticks_usec()
	ground = t.bake_ground_speed(n, half, cell)
	if ground.size() != n * n:
		ground.resize(n * n)
		ground.fill(255)
	for cz in n:
		var sls: PackedFloat32Array = _row_slope[cz]
		var bls: PackedByteArray = _row_block[cz]
		for cx in n:
			var i := cz * n + cx
			if bls[cx] != 0:
				terrain_block[i] = 1
				solid[i] += 1
			weight[i] = 1.0 + 4.0 * clampf(sls[cx] - 0.15, 0.0, 1.0) + 3.0 * (1.0 - ground[i] * 0.0039216)
	_row_slope.clear()
	_row_block.clear()
	# static map obstacles (village houses, wells): no padding so village lanes stay open
	for o: Dictionary in t.obstacles():
		for i in _cells_in_rect(o.pos, o.size, o.yaw, 0.0):
			solid[i] += 1
	var t2 := Time.get_ticks_usec()
	for g in grids:
		for cz in n:
			for cx in n:
				var i := cz * n + cx
				if solid[i] > 0:
					g.set_point_solid(Vector2i(cx, cz), true)
				elif weight[i] > 1.001:
					g.set_point_weight_scale(Vector2i(cx, cz), weight[i])
	print("NAV bake %dx%d rows %.0f ms, merge %.0f ms, grids %.0f ms" % [n, n, (t1 - t0) / 1000.0, (t2 - t1) / 1000.0, (Time.get_ticks_usec() - t2) / 1000.0])


func _bake_row(cz: int) -> void:
	var sls := PackedFloat32Array()
	sls.resize(n)
	var bls := PackedByteArray()
	bls.resize(n)
	for cx in n:
		var p := cell_center(Vector2i(cx, cz))
		var sl := _bt.slope(p.x, p.z)
		sls[cx] = sl
		bls[cx] = 1 if sl > 0.62 or _bt.is_water(p.x, p.z) else 0
	_row_slope[cz] = sls
	_row_block[cz] = bls


func to_cell(p: Vector3) -> Vector2i:
	return Vector2i(clampi(int((p.x + half) / cell), 0, n - 1), clampi(int((p.z + half) / cell), 0, n - 1))


func cell_center(c: Vector2i) -> Vector3:
	return Vector3(-half + (c.x + 0.5) * cell, 0.0, -half + (c.y + 0.5) * cell)


func _grid(faction: int) -> AStarGrid2D:
	return grids[faction] if faction >= 0 and faction < FACTIONS else grids[FACTIONS]


func _refresh(i: int) -> void:
	var c := Vector2i(i % n, i / n)
	for f in FACTIONS + 1:
		var fid := f if f < FACTIONS else -1
		var blocked := solid[i] > 0 or (gate[i] >= 0 and gate[i] != fid)
		grids[f].set_point_solid(c, blocked)


func _cells_in_rect(center: Vector3, size: Vector2, yaw: float, pad := 0.5) -> PackedInt32Array:
	var out := PackedInt32Array()
	var b := Basis(Vector3.UP, yaw)
	var ex := size.x * 0.5 + pad
	var ez := size.y * 0.5 + pad
	var r := Vector2(ex, ez).length()
	var lo := to_cell(center - Vector3(r, 0, r))
	var hi := to_cell(center + Vector3(r, 0, r))
	var inv := b.inverse()
	for cz in range(lo.y, hi.y + 1):
		for cx in range(lo.x, hi.x + 1):
			var l := inv * (cell_center(Vector2i(cx, cz)) - Vector3(center.x, 0, center.z))
			if absf(l.x) <= ex and absf(l.z) <= ez:
				out.append(cz * n + cx)
	return out


func block_rect(center: Vector3, size: Vector2, yaw: float) -> void:
	for i in _cells_in_rect(center, size, yaw):
		solid[i] += 1
		_refresh(i)


func unblock_rect(center: Vector3, size: Vector2, yaw: float) -> void:
	for i in _cells_in_rect(center, size, yaw):
		solid[i] = maxi(0, solid[i] - 1)
		_refresh(i)


func set_gate(center: Vector3, size: Vector2, yaw: float, owner: int) -> void:
	## owner >= 0: passable only for that faction. owner = -1 clears the gate.
	for i in _cells_in_rect(center, size, yaw, 0.0):
		gate[i] = owner
		_refresh(i)


func is_walkable(p: Vector3, faction := -1) -> bool:
	var c := to_cell(p)
	return not _grid(faction).is_point_solid(c)


func nearest_walkable(p: Vector3, faction := -1, max_radius := 60.0) -> Vector3:
	var c := to_cell(p)
	var g := _grid(faction)
	if not g.is_point_solid(c):
		return p
	var rings := int(max_radius / cell)
	for r in range(1, rings + 1):
		var best := Vector2i(-1, -1)
		var best_d := INF
		for dz in range(-r, r + 1):
			for dx in range(-r, r + 1):
				if absi(dx) != r and absi(dz) != r:
					continue
				var q := c + Vector2i(dx, dz)
				if q.x < 0 or q.y < 0 or q.x >= n or q.y >= n or g.is_point_solid(q):
					continue
				var d := cell_center(q).distance_squared_to(Vector3(p.x, 0, p.z))
				if d < best_d:
					best_d = d
					best = q
		if best.x >= 0:
			return cell_center(best)
	return p


func find_path(from: Vector3, to: Vector3, faction := -1) -> PackedVector3Array:
	## World-space path (y = 0; callers snap to terrain). Smoothed by line of sight.
	## Returns empty if unreachable. First point is `from`, last is `to` (or nearest reachable).
	var g := _grid(faction)
	var a := to_cell(from)
	var b := to_cell(to)
	if g.is_point_solid(a):
		a = to_cell(nearest_walkable(from, faction, 24.0))
	var goal := to
	if g.is_point_solid(b):
		goal = nearest_walkable(to, faction)
		b = to_cell(goal)
	if a == b or _los(g, a, b):
		return PackedVector3Array([Vector3(from.x, 0, from.z), Vector3(goal.x, 0, goal.z)])
	var ids := g.get_id_path(a, b, true)
	if ids.is_empty():
		return PackedVector3Array()
	# string pulling
	var out := PackedVector3Array([Vector3(from.x, 0, from.z)])
	var anchor := a
	var i := 1
	while i < ids.size():
		if not _los(g, anchor, ids[i]):
			anchor = ids[i - 1]
			out.append(cell_center(anchor))
		i += 1
	out.append(Vector3(goal.x, 0, goal.z))
	return out


func _los(g: AStarGrid2D, a: Vector2i, b: Vector2i) -> bool:
	## Supercover-ish DDA between cell centres.
	## Bogs (mud, marsh, wading) also break the line unless an end is in one, so smoothing
	## keeps the detour A* found around a swamp.
	var d := b - a
	var steps := maxi(absi(d.x), absi(d.y)) * 2
	if steps == 0:
		return true
	var gz := ground.size() == n * n
	var bog_ok := not gz or ground[a.y * n + a.x] < BOG or ground[b.y * n + b.x] < BOG
	for s in range(steps + 1):
		var t := float(s) / steps
		var q := Vector2i(roundi(a.x + d.x * t), roundi(a.y + d.y * t))
		if g.is_point_solid(q):
			return false
		if not bog_ok and ground[q.y * n + q.x] < BOG:
			return false
	return true
