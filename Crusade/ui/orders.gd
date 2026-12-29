extends RefCounted
## Order planning for the command UI (pure functions, no state):
##  - flank_plans: Alt + right-drag "paint the direction of attack". Each regiment gets a
##    staging point on the chosen side of the enemy and a route that swings around him
##    (tangent + arc), then the attack is queued.
##  - path_plans: Ctrl + right-drag "paint a path". Regiments follow the stroke in column,
##    the leading regiment to its end.
##  - line layouts for the battle-line brush (keep order, cavalry on the wings, battle
##    order with a missile screen, two lines).
##  - formation presets (files for line / column / wedge / loose).
## A plan is the ghost dictionary markers.show_ghosts() understands, plus "reg", "route"
## (waypoints before pos) and "attack" (the target regiment, or null).

const LAYOUTS := ["Keep order", "Cavalry on the wings", "Battle order", "Two lines"]
const FORMATIONS := {&"line": "Line", &"column": "Column", &"wedge": "Wedge", &"loose": "Loose"}


static func flat(v: Vector3) -> Vector3:
	return Vector3(v.x, 0.0, v.z)


static func ranks_of(r: Regiment, files: int) -> int:
	return ceili(float(maxi(1, r.alive_count())) / maxi(1, files))


static func depth_of(r: Regiment, files := -1) -> float:
	var f := r.files if files < 1 else files
	return ranks_of(r, f) * r.rank_spacing * (1.4 if r.loose else 1.0)


static func width_of(r: Regiment, files := -1) -> float:
	var f := mini(r.files if files < 1 else files, maxi(1, r.alive_count()))
	return f * r.spacing * (1.7 if r.loose else 1.0)


## Rough footprint radius of a regiment (centre to corner).
static func radius_of(r: Regiment) -> float:
	var rad: Variant = r.get("radius")
	if rad is float and float(rad) > 0.5:
		return float(rad)
	var w := width_of(r)
	var d := depth_of(r)
	return sqrt(w * w + d * d) * 0.5 + 1.0


static func is_cav(r: Regiment) -> bool:
	return r.def().has("mount")


static func is_ranged(r: Regiment) -> bool:
	return r.def().has("missile") and r.role() != &"siege"


static func plan(r: Regiment, pos: Vector3, yaw: float, files: int, color: Color) -> Dictionary:
	var n := maxi(1, r.alive_count())
	return {"reg": r, "pos": pos, "yaw": yaw, "files": clampi(files, 1, n), "count": n,
		"spacing": r.spacing * (1.7 if r.loose else 1.0), "rank_spacing": r.rank_spacing * (1.4 if r.loose else 1.0),
		"color": color, "formation": r.user.get("ui.formation", &""), "route": PackedVector3Array(), "attack": null}


# =============================================================================
# Attack direction
# =============================================================================
## approach: the direction (xz, unit) the blow travels, into the enemy.
static func flank_plans(regs: Array, foe: Regiment, approach: Vector3, color: Color) -> Array:
	var out := []
	if foe == null or regs.is_empty():
		return out
	approach = flat(approach).normalized()
	if approach.length() < 0.5:
		return out
	var e := foe.center
	var fr := radius_of(foe)
	var right := Vector3(-approach.z, 0.0, approach.x)
	var sorted := regs.duplicate()
	sorted.sort_custom(func(a: Regiment, b: Regiment) -> bool: return (a.center - e).dot(right) < (b.center - e).dot(right))
	var gap := 4.0
	var total := 0.0
	for r: Regiment in sorted:
		total += width_of(r) + gap
	total -= gap
	var x := -total * 0.5
	var yaw := atan2(approach.x, approach.z)
	var t := Game.terrain
	for r: Regiment in sorted:
		var w := width_of(r)
		var lat := x + w * 0.5
		x += w + gap
		# cavalry stand off for a run-up; foot close in
		var stand := fr + (38.0 if is_cav(r) else 14.0)
		var s := e - approach * stand + right * lat
		if t:
			s = t.ground(t.clamp_to_map(s, 10.0))
		var p := plan(r, s, yaw, r.files, color)
		p["route"] = around(r.center, s, e, fr + 7.0)
		p["attack"] = foe
		out.append(p)
	return out


## Waypoints from `from` to `to` that keep clear of a circle (centre c, radius rc):
## a tangent off the circle, then an arc at the destination's radius. Empty = go straight.
static func around(from: Vector3, to: Vector3, c: Vector3, rc: float) -> PackedVector3Array:
	var out := PackedVector3Array()
	var a := flat(from - c)
	var b := flat(to - c)
	var seg := b - a
	var sl := seg.length_squared()
	var tt := 0.0
	if sl > 0.001:
		tt = clampf(-a.dot(seg) / sl, 0.0, 1.0)
	var closest := (a + seg * tt).length()
	if closest >= rc:
		return out
	var radius := maxf(rc, b.length())
	var dp := a.length()
	var ap := atan2(a.z, a.x)
	var ab := atan2(b.z, b.x)
	var off := acos(clampf(radius / dp, -1.0, 1.0)) if dp > radius else 0.0
	var best_sweep := INF
	var best_start := ap
	var best_dir := 1.0
	for sgn in [1.0, -1.0]:
		var start: float = ap + sgn * off
		var sweep := fposmod(sgn * (ab - start), TAU)
		if sweep < best_sweep:
			best_sweep = sweep
			best_start = start
			best_dir = sgn
	var steps := maxi(1, ceili(best_sweep / 0.42))
	var t := Game.terrain
	for k in steps:
		var ang := best_start + best_dir * best_sweep * float(k) / steps
		var p := c + Vector3(cos(ang), 0.0, sin(ang)) * radius
		if t:
			p = t.ground(t.clamp_to_map(p, 10.0))
		out.append(p)
	return out


## How the blow lands, seen from the enemy: "Frontal assault", "Rear charge", "Left flank" ...
static func side_name(foe: Regiment, approach: Vector3) -> String:
	var f := Vector3(sin(foe.facing), 0.0, cos(foe.facing))
	var from := -flat(approach).normalized()
	var d := from.dot(f)
	if d > 0.55:
		return "Frontal assault"
	if d < -0.55:
		return "Rear charge"
	var their_right := Vector3(-cos(foe.facing), 0.0, sin(foe.facing))
	return "Right flank" if from.dot(their_right) > 0.0 else "Left flank"


# =============================================================================
# Painted path
# =============================================================================
static func path_length(pts: PackedVector3Array) -> float:
	var l := 0.0
	for i in pts.size() - 1:
		l += flat(pts[i + 1] - pts[i]).length()
	return l


## The point at arc length d along the path, and the heading there.
static func point_at(pts: PackedVector3Array, d: float) -> Array:
	var acc := 0.0
	for i in pts.size() - 1:
		var seg := flat(pts[i + 1] - pts[i])
		var l := seg.length()
		if l < 0.001:
			continue
		if acc + l >= d:
			var k := (d - acc) / l
			return [pts[i].lerp(pts[i + 1], k), atan2(seg.x, seg.z), i]
		acc += l
	var m := pts.size()
	var last := flat(pts[m - 1] - pts[maxi(0, m - 2)])
	return [pts[m - 1], atan2(last.x, last.z), m - 2]


## Ramer-Douglas-Peucker in xz.
static func simplify(pts: PackedVector3Array, eps: float) -> PackedVector3Array:
	var n := pts.size()
	if n < 3:
		return pts
	var keep := PackedByteArray()
	keep.resize(n)
	keep[0] = 1
	keep[n - 1] = 1
	var stack: Array[Vector2i] = [Vector2i(0, n - 1)]
	while not stack.is_empty():
		var s: Vector2i = stack.pop_back()
		var a := flat(pts[s.x])
		var b := flat(pts[s.y])
		var ab := b - a
		var l2 := maxf(ab.length_squared(), 1e-6)
		var best := -1.0
		var bi := -1
		for i in range(s.x + 1, s.y):
			var p := flat(pts[i])
			var t := clampf((p - a).dot(ab) / l2, 0.0, 1.0)
			var d := p.distance_to(a + ab * t)
			if d > best:
				best = d
				bi = i
		if best > eps and bi > 0:
			keep[bi] = 1
			stack.append(Vector2i(s.x, bi))
			stack.append(Vector2i(bi, s.y))
	var out := PackedVector3Array()
	for i in n:
		if keep[i] == 1:
			out.append(pts[i])
	return out


## Regiments march the stroke in column: the one nearest its start leads to the far end.
static func path_plans(regs: Array, path: PackedVector3Array, color: Color) -> Array:
	var out := []
	if path.size() < 2 or regs.is_empty():
		return out
	var total := path_length(path)
	var start := path[0]
	var sorted := regs.duplicate()
	sorted.sort_custom(func(a: Regiment, b: Regiment) -> bool: return flat(a.center - start).length() < flat(b.center - start).length())
	var back := 0.0
	var t := Game.terrain
	for r: Regiment in sorted:
		var d := maxf(total - back, minf(total, 2.0))
		var pa := point_at(path, d)
		var pos: Vector3 = pa[0]
		if t:
			pos = t.ground(pos)
		var p := plan(r, pos, pa[1], r.files, color)
		var route := PackedVector3Array()
		var last_i: int = pa[2]
		for i in range(0, last_i + 1):
			route.append(path[i])
		# drop the stroke's first point if the regiment already stands on it
		if route.size() > 0 and flat(route[0] - r.center).length() < 6.0:
			route.remove_at(0)
		p["route"] = route
		out.append(p)
		back += depth_of(r) + 5.0
	return out


# =============================================================================
# Battle-line brush
# =============================================================================
## Lay out regiments along a -> b in the given layout (index into LAYOUTS). They face
## perpendicular to the stroke (dragging left to right on screen faces away from you).
static func line_plans(regs: Array, a: Vector3, b: Vector3, layout: int, color: Color) -> Array:
	var d := flat(b - a)
	var length := d.length()
	if length < 0.5 or regs.is_empty():
		return []
	var dir := d / length
	var yaw := atan2(dir.z, -dir.x)
	var fwd := Vector3(sin(yaw), 0.0, cos(yaw))
	var sorted := regs.duplicate()
	sorted.sort_custom(func(x: Regiment, y: Regiment) -> bool: return (x.center - a).dot(dir) < (y.center - a).dot(dir))
	match layout:
		1:
			var cav := sorted.filter(func(r: Regiment) -> bool: return is_cav(r))
			var rest := sorted.filter(func(r: Regiment) -> bool: return not is_cav(r))
			if cav.is_empty() or rest.is_empty():
				return _alloc(sorted, a, dir, length, yaw, color)
			var half := ceili(cav.size() / 2.0)
			return _alloc(cav.slice(0, half) + rest + cav.slice(half), a, dir, length, yaw, color)
		2:
			var cav := sorted.filter(func(r: Regiment) -> bool: return is_cav(r))
			var shot := sorted.filter(func(r: Regiment) -> bool: return is_ranged(r) and not is_cav(r))
			var foot := sorted.filter(func(r: Regiment) -> bool: return not is_cav(r) and not (is_ranged(r) and not is_cav(r)))
			if foot.is_empty():
				foot = shot
				shot = []
			var half := ceili(cav.size() / 2.0)
			var main := cav.slice(0, half) + foot + cav.slice(half)
			var out := _alloc(main, a, dir, length, yaw, color)
			if not shot.is_empty():
				# the missile screen stands 20 m ahead of the main line, over its middle
				var span := length * 0.8
				var s0 := a + dir * (length - span) * 0.5 + fwd * 20.0
				out.append_array(_alloc(shot, s0, dir, span, yaw, color, 4))
			return out
		3:
			var front := []
			var rear := []
			for i in sorted.size():
				if i % 3 == 2 and sorted.size() >= 3:
					rear.append(sorted[i])
				else:
					front.append(sorted[i])
			var out := _alloc(front, a, dir, length, yaw, color)
			if not rear.is_empty():
				var span := length * 0.7
				var r0 := a + dir * (length - span) * 0.5 - fwd * 32.0
				out.append_array(_alloc(rear, r0, dir, span, yaw, color, 4))
			return out
	return _alloc(sorted, a, dir, length, yaw, color)


static func _alloc(order: Array, a: Vector3, dir: Vector3, length: float, yaw: float, color: Color, min_ranks := 0) -> Array:
	var gap := 3.0
	var weights := []
	var wsum := 0.0
	for r: Regiment in order:
		var w := maxf(1.0, r.alive_count()) * r.spacing
		weights.append(w)
		wsum += w
	var avail := maxf(length - gap * (order.size() - 1), 1.0)
	var x := 0.0
	var plans := []
	var t := Game.terrain
	for i in order.size():
		var r: Regiment = order[i]
		var n := maxi(1, r.alive_count())
		var share: float = avail * weights[i] / wsum
		var min_files := mini(n, 2 if is_cav(r) else 3)
		var files := clampi(int(round(share / (r.spacing * (1.7 if r.loose else 1.0)))), min_files, n)
		if min_ranks > 0:
			files = mini(files, maxi(min_files, ceili(float(n) / 2.0)))
		var pos := a + dir * (x + share * 0.5)
		x += share + gap
		if t:
			pos = t.ground(t.clamp_to_map(pos, 8.0))
		plans.append(plan(r, pos, yaw, files, color))
	return plans


# =============================================================================
# Formations
# =============================================================================
## Files for a formation preset (line: 3 ranks of foot / 2 of horse and archers; column:
## a narrow deep block; wedge: the sim lays out a triangle; loose keeps the width).
static func formation_files(r: Regiment, kind: StringName) -> int:
	var n := maxi(1, r.alive_count())
	match kind:
		&"line":
			var ranks := 2 if (is_cav(r) or is_ranged(r)) else 3
			return clampi(ceili(float(n) / ranks), mini(3, n), n)
		&"column":
			return clampi(int(round(sqrt(float(n)) * 0.55)), mini(3, n), n)
		&"wedge":
			return r.files
	return r.files
