extends RefCounted
## Screen-space picking used by the command layer. Everything works on projected
## positions so a click on a man's torso selects him even when the ground behind him
## is far away, and costs stay bounded: regiments are culled by their projected
## extent first, only candidates test individual soldiers.

const OWN := 0
const ENEMY := 1
const ANY := 2


static func px_per_m(cam: Camera3D) -> float:
	## pixels per metre at 1 m depth (divide by depth)
	var vh := cam.get_viewport().get_visible_rect().size.y
	return vh / (2.0 * tan(deg_to_rad(cam.fov) * 0.5))


static func _accept(r_faction: int, want: int) -> bool:
	var me := Game.player_id()
	match want:
		OWN: return r_faction == me
		ENEMY: return Game.enemies(r_faction, me)
	return r_faction >= 0


## Distance in pixels from `screen` to the projected body of `s` (INF if off-screen).
static func soldier_dist(cam: Camera3D, s: Soldier, screen: Vector2, k: float) -> float:
	var foot := s.pos + Vector3.UP * 0.2
	var head := s.pos + Vector3.UP * s.height()
	if cam.is_position_behind(head):
		return INF
	var a := cam.unproject_position(foot)
	var b := cam.unproject_position(head)
	var depth := cam.global_position.distance_to(s.pos)
	var half_w := (1.1 if s.is_mounted() else 0.42) * k / maxf(depth, 0.5) + 3.0
	var ab := b - a
	var t := 0.0
	var l2 := ab.length_squared()
	if l2 > 0.0001:
		t = clampf((screen - a).dot(ab) / l2, 0.0, 1.0)
	var d := screen.distance_to(a + ab * t)
	return d - half_w


static func pick_regiment(cam: Camera3D, screen: Vector2, want := ANY, exclude_routing := false) -> Regiment:
	if Game.sim == null:
		return null
	var k := px_per_m(cam)
	var cpos := cam.global_position
	var best: Regiment = null
	var best_d := 1e9
	for r: Regiment in Game.sim.regiments:
		if not _accept(r.faction, want):
			continue
		if exclude_routing and r.routing:
			continue
		var c := r.center + Vector3.UP * 1.2
		if cam.is_position_behind(c):
			continue
		var sp := cam.unproject_position(c)
		var depth := maxf(cpos.distance_to(c), 0.5)
		var ppm := k / depth
		var ext := (r.files * r.spacing * 0.5 + maxf(r.files, 4) * r.rank_spacing * 0.3 + 8.0) * ppm + 26.0
		var dc := sp.distance_to(screen)
		if dc > ext:
			continue
		var hit := false
		if ppm > 1.6:
			for s: Soldier in r.soldiers:
				if not s.alive or not s.visible:
					continue
				var d := soldier_dist(cam, s, screen, k)
				if d < 2.0:
					hit = true
					if d < best_d:
						best_d = d
						best = r
		if not hit:
			# far away or between men: accept the formation block itself
			var core := (r.files * r.spacing * 0.5 + 2.0) * ppm + 10.0
			if dc < core and dc + 6.0 < best_d:
				best_d = dc + 6.0
				best = r
	return best


static func pick_soldier(cam: Camera3D, screen: Vector2, list: Array) -> Soldier:
	var k := px_per_m(cam)
	var best: Soldier = null
	var best_d := 4.0
	for s: Soldier in list:
		if not s.alive or not s.visible:
			continue
		var d := soldier_dist(cam, s, screen, k)
		if d < best_d:
			best_d = d
			best = s
	return best


## Ray against every building's footprint box; nearest unoccluded hit or null.
static func pick_building(cam: Camera3D, screen: Vector2, ground_hit := Vector3.INF) -> Building:
	if Game.economy == null:
		return null
	var o := cam.project_ray_origin(screen)
	var d := cam.project_ray_normal(screen)
	var t_ground := INF
	if ground_hit != Vector3.INF:
		t_ground = o.distance_to(ground_hit)
	var best: Building = null
	var best_t := INF
	for b: Building in Game.economy.buildings:
		if not b.alive:
			continue
		var t := ray_box(o, d, b)
		if t < best_t and t < t_ground + 3.0:
			best_t = t
			best = b
	return best


static func ray_box(o: Vector3, d: Vector3, b: Building) -> float:
	var inv := Basis(Vector3.UP, -b.yaw)
	var lo := inv * (o - b.pos)
	var ld := inv * d
	var mn := Vector3(-b.size.x * 0.5, -0.5, -b.size.y * 0.5)
	var mx := Vector3(b.size.x * 0.5, maxf(b.height, 2.0), b.size.y * 0.5)
	var t0 := -INF
	var t1 := INF
	for i in 3:
		var od: float = ld[i]
		var oo: float = lo[i]
		if absf(od) < 1e-6:
			if oo < mn[i] or oo > mx[i]:
				return INF
			continue
		var ta: float = (mn[i] - oo) / od
		var tb: float = (mx[i] - oo) / od
		if ta > tb:
			var tmp := ta
			ta = tb
			tb = tmp
		t0 = maxf(t0, ta)
		t1 = minf(t1, tb)
		if t0 > t1:
			return INF
	if t1 < 0.0:
		return INF
	return maxf(t0, 0.0)


static func in_rect(cam: Camera3D, p: Vector3, rect: Rect2) -> bool:
	if cam.is_position_behind(p):
		return false
	return rect.has_point(cam.unproject_position(p))


## Regiments of `want` whose men fall inside the screen rectangle.
static func regiments_in_rect(cam: Camera3D, rect: Rect2, want := OWN) -> Array[Regiment]:
	var out: Array[Regiment] = []
	if Game.sim == null:
		return out
	for r: Regiment in Game.sim.regiments:
		if not _accept(r.faction, want) or r.alive_count() == 0:
			continue
		if in_rect(cam, r.center + Vector3.UP, rect):
			out.append(r)
			continue
		var n := r.soldiers.size()
		var stride := maxi(1, n / 12)
		var i := 0
		while i < n:
			var s: Soldier = r.soldiers[i]
			if s.alive and in_rect(cam, s.pos + Vector3.UP, rect):
				out.append(r)
				break
			i += stride
	return out


static func soldiers_in_rect(cam: Camera3D, rect: Rect2, list: Array) -> Array[Soldier]:
	var out: Array[Soldier] = []
	for s: Soldier in list:
		if s.alive and s.visible and in_rect(cam, s.pos + Vector3.UP, rect):
			out.append(s)
	return out
