extends Node
## Impacts: projectile hits by surface and kind (dust, dirt clods, sand, stone chips, wood
## splinters, water splashes), boulder craters, naphtha explosions with burning ground,
## steel sparks on blocks, charge dust bursts, engine release dust, and dust trails behind
## galloping cavalry (regiments scanned a few times per second).

const P := preload("res://fx/particles.gd")

## surface -> [dust colour, chunk colour, chunk channel, dust amount, chunk amount, sparks]
const SURF := {
	&"grass": [Color(0.46, 0.43, 0.33, 0.55), Color(0.24, 0.22, 0.12), P.CHUNKS, 0.7, 0.8, 0.0],
	&"field": [Color(0.5, 0.44, 0.32, 0.6), Color(0.3, 0.24, 0.15), P.CHUNKS, 0.9, 1.0, 0.0],
	&"dry": [Color(0.62, 0.54, 0.41, 0.6), Color(0.38, 0.3, 0.2), P.CHUNKS, 1.1, 0.8, 0.0],
	&"dirt": [Color(0.55, 0.46, 0.34, 0.6), Color(0.3, 0.23, 0.16), P.CHUNKS, 1.0, 1.0, 0.0],
	&"road": [Color(0.62, 0.56, 0.45, 0.6), Color(0.45, 0.4, 0.33), P.CHUNKS, 1.0, 0.6, 0.0],
	&"sand": [Color(0.8, 0.7, 0.52, 0.6), Color(0.72, 0.62, 0.45), P.CHUNKS, 1.5, 0.3, 0.0],
	&"rock": [Color(0.58, 0.56, 0.52, 0.5), Color(0.48, 0.46, 0.43), P.CHUNKS, 0.6, 1.2, 1.0],
	&"mud": [Color(0.32, 0.27, 0.2, 0.3), Color(0.18, 0.14, 0.09), P.CHUNKS, 0.2, 1.4, 0.0],
	&"wood": [Color(0.52, 0.45, 0.36, 0.4), Color(0.45, 0.32, 0.18), P.SPLINTERS, 0.5, 1.4, 0.0],
	&"stone": [Color(0.64, 0.6, 0.53, 0.55), Color(0.62, 0.58, 0.5), P.CHUNKS, 0.9, 1.2, 0.8],
	&"water": [Color(0.82, 0.86, 0.88, 0.35), Color(0.7, 0.8, 0.85), P.DROPS, 0.0, 0.0, 0.0],
	&"shield": [Color(0.5, 0.45, 0.38, 0.0), Color(0.5, 0.36, 0.22), P.SPLINTERS, 0.0, 0.8, 0.3],
}

var fx: Node3D
var rng := RandomNumberGenerator.new()
var _cav_t := 0.0
var _cav_index := 0


func setup(f: Node3D) -> void:
	fx = f
	rng.seed = 1099


func _surf(surface: StringName) -> Array:
	return SURF.get(surface, SURF[&"dirt"])


# ---------------------------------------------------------------------------
func on_projectile(kind: StringName, pos: Vector3, radius: float, _faction: int, surface: StringName) -> void:
	var on_building: bool = surface in [&"stone", &"wood"] and pos.y > fx.ground_y(pos) + 0.6
	if kind in [&"fire", &"naphtha", &"firepot", &"greek_fire"] and radius <= 0.5:
		fire_arrow(pos, surface)
		return
	if on_building and kind in [&"stone", &"boulder", &"rock"]:
		building_hit(pos, maxf(radius, 2.0), surface)
		return
	match kind:
		&"arrow":
			impact(pos, Vector3.UP, surface, &"arrow", 0.3)
		&"bolt":
			impact(pos, Vector3.UP, surface, &"bolt", 0.6)
		&"fire", &"naphtha", &"firepot", &"greek_fire":
			# a clay pot of naphtha (Naffatun ~2 m splash) to an engine's fire pot (4 m): the
			# burning pool and the grass fire it lights scale with the splash
			explosion(pos, clampf(radius * 1.4, 2.5, 7.0), true)
		&"carcass":
			impact(pos, Vector3.UP, surface, &"stone", 1.5)
			fx.blood.spray(pos + Vector3.UP * 0.5, Vector3.UP, 3.0, &"crush")
			fx.decals.blood(pos, 3.0, &"spatter", rng.randf() * TAU, 0.2)
			fx.fire.smoke_source(pos, 1.5, 40.0, &"smoulder")
		&"stone", &"boulder", &"rock":
			boulder(pos, maxf(radius, 2.5), surface)
		_:
			impact(pos, Vector3.UP, surface, kind, 1.0)


## Fire arrow landing: a burst of flame and glowing sparks, the pitch-soaked head burning on
## where it stuck for a while, and on fuelled ground a chance to start a wildfire.
func fire_arrow(pos: Vector3, surface: StringName) -> void:
	if surface == &"water":
		splash(pos, 0.2)
		fx.fire.smoke_source(pos + Vector3.UP * 0.1, 0.3, 2.5, &"steam")
		return
	var on_ground: bool = pos.y < fx.ground_y(pos) + 0.6
	if fx.lod(pos, 40.0, 320.0) > 0.0:
		for k in 6:
			fx.parts.emit(P.FLAMES, pos + fx.rand_dir() * 0.15, Vector3.UP * rng.randf_range(0.8, 1.8) + fx.rand_dir() * 0.4, Color(1, 1, 1, 1),
					rng.randf_range(0.3, 0.6), rng.randf_range(0.22, 0.45), -1000.0, 0.9)
		for k in 5:
			var v: Vector3 = (fx.rand_dir() + Vector3.UP * 0.8) * rng.randf_range(1.5, 4.5)
			fx.parts.emit(P.SPARKS, pos, v, Color(1, 0.7, 0.35, 1), rng.randf_range(0.3, 0.9), rng.randf_range(0.008, 0.016), fx.ground_y(pos), 0.9)
		for k in 3:
			fx.parts.emit(P.EMBERS, pos + Vector3.UP * 0.2, Vector3.UP * rng.randf_range(1.0, 2.5) + fx.rand_dir() * 0.8, Color(1, 1, 1, 1),
					rng.randf_range(1.2, 3.0), rng.randf_range(0.012, 0.022), -1000.0, rng.randf())
	# the arrow head keeps burning where it stuck: a small flame card (GPU-timed) and a wisp
	fx.wildfire.spot_flame(pos, rng.randf_range(0.25, 0.4), rng.randf_range(0.3, 0.55), rng.randf_range(5.0, 11.0))
	if fx.cam_dist(pos) < 160.0:
		fx.parts.emit(P.SMOKE, pos + Vector3.UP * 0.3, Vector3.UP * 0.6, Color(0.3, 0.29, 0.27, 0.3), rng.randf_range(5.0, 8.0),
				0.25, -1000.0, 0.2)
	if on_ground and surface not in [&"stone", &"rock", &"road", &"sand", &"mud"]:
		fx.wildfire.ignite_point(pos, 0.35)


## Stone / boulder smashing into a wall or a house: chips, dust burst, heavy debris (no crater).
func building_hit(pos: Vector3, radius: float, surface: StringName) -> void:
	var lodf: float = fx.lod(pos, 80.0, 700.0)
	var sf := _surf(surface)
	var cc: Color = sf[1]
	var ch: int = sf[2]
	for k in int(36 * lodf * fx.particle_quality):
		var v: Vector3 = (fx.rand_dir() + Vector3.UP * 0.3) * rng.randf_range(3.0, 10.0)
		fx.parts.emit(ch, pos, v, cc.darkened(rng.randf() * 0.35), rng.randf_range(8.0, 16.0),
				rng.randf_range(0.05, 0.18) * (2.0 if ch == P.SPLINTERS else 1.0), fx.ground_y(pos) + 0.02, 0.0)
	for k in int(14 * maxf(lodf, 0.3)):
		var v: Vector3 = fx.rand_dir() * rng.randf_range(1.0, 4.0)
		var c: Color = sf[0]
		c.a = 0.8
		fx.parts.emit(P.DUST, pos + fx.rand_dir() * 0.5, v, c, rng.randf_range(5.0, 9.0), rng.randf_range(1.0, 2.2) * radius * 0.4, fx.ground_y(pos) - 0.5)
	if surface == &"stone":
		spark(pos, Vector3.UP, 0.6)
	fx.shake(pos, 0.5)


## Boulder landing: crater, dirt explosion, flying clods and stones, scorch, shake.
func boulder(pos: Vector3, radius: float, surface: StringName) -> void:
	var g: Vector3 = Vector3(pos.x, fx.ground_y(pos), pos.z)
	if surface == &"water":
		splash(g, radius * 1.6)
		return
	var sf := _surf(surface)
	fx.decals.scorch(g, radius * 2.0, &"crater", 0.0, 0.95)
	if Game.terrain:
		Game.terrain.scorch(g, radius)
	var lodf: float = fx.lod(g, 80.0, 700.0)
	var q: float = fx.particle_quality
	var dc: Color = sf[0]
	# dust ring + column
	for k in int(26 * maxf(lodf, 0.25) * q):
		var a := rng.randf() * TAU
		var out := Vector3(cos(a), 0.0, sin(a))
		var v := out * rng.randf_range(3.0, 9.0) + Vector3.UP * rng.randf_range(1.0, 6.0)
		var c := dc
		c.a = clampf(dc.a + 0.25, 0.0, 0.9)
		fx.parts.emit(P.DUST, g + out * rng.randf_range(0.2, 1.0) * radius + Vector3.UP * 0.5, v, c,
				rng.randf_range(4.0, 9.0), rng.randf_range(1.2, 2.6) * radius * 0.4, g.y - 0.2)
	if lodf > 0.0:
		# dirt clods and stones thrown in a cone
		var chunk_col: Color = sf[1]
		for k in int(40 * lodf * q):
			var v: Vector3 = (Vector3.UP * rng.randf_range(0.9, 1.8) + fx.rand_dir() * 0.8) * rng.randf_range(4.0, 11.0)
			fx.parts.emit(P.CHUNKS, g + Vector3.UP * 0.3, v, chunk_col.darkened(rng.randf_range(0.0, 0.35)),
					rng.randf_range(8.0, 16.0), rng.randf_range(0.06, 0.22), g.y + 0.02, 0.0)
		if sf[5] > 0.0:
			spark(g + Vector3.UP * 0.3, Vector3.UP, 0.8)
	# a few heavy physical stones
	fx.destruction.debris(g + Vector3.UP * 0.6, 3 + rng.randi() % 3, 0.35, &"rock", 7.0)
	fx.shake(g, 0.75)


func splash(pos: Vector3, radius: float) -> void:
	var lodf: float = fx.lod(pos, 60.0, 500.0)
	for k in int(60 * maxf(lodf, 0.2)):
		var a := rng.randf() * TAU
		var v := Vector3(cos(a) * rng.randf_range(0.3, 2.0), rng.randf_range(4.0, 11.0) * clampf(radius * 0.3, 0.4, 1.4), sin(a) * rng.randf_range(0.3, 2.0))
		fx.parts.emit(P.DROPS, pos + Vector3(cos(a), 0.0, sin(a)) * radius * 0.3, v, Color(0.75, 0.82, 0.86, 0.55), 3.0,
				rng.randf_range(0.04, 0.1), pos.y - 0.05)
	for k in int(10 * maxf(lodf, 0.3)):
		fx.parts.emit(P.MIST, pos + Vector3.UP * rng.randf_range(0.5, 3.0), fx.rand_dir() * 1.5 + Vector3.UP * 2.0,
				Color(0.85, 0.88, 0.9, 0.35), rng.randf_range(1.5, 3.0), radius * 0.6, pos.y - 1.0)


## Generic world impact. kind sets the scale (arrow tiny .. boulder huge), surface the look.
func impact(pos: Vector3, normal: Vector3, surface: StringName, kind: StringName, power := 1.0) -> void:
	if surface == &"water":
		splash(pos, 0.3 + power * 0.8)
		return
	if kind in [&"stone", &"boulder"] and power >= 1.0:
		boulder(pos, 1.5 + power, surface)
		return
	var lodf: float = fx.lod(pos, 30.0, 180.0 + power * 120.0)
	if lodf <= 0.0:
		return
	var sf := _surf(surface)
	var n := normal.normalized() if normal.length_squared() > 0.01 else Vector3.UP
	var gy := pos.y - 0.05
	var dc: Color = sf[0]
	var puffs := int(ceil(float(sf[3]) * (1.0 + power * 2.0) * lodf))
	for k in puffs:
		var v: Vector3 = (n + fx.rand_dir() * 0.6) * rng.randf_range(0.3, 1.5) * (0.5 + power)
		fx.parts.emit(P.DUST, pos + n * 0.1, v, dc, rng.randf_range(1.2, 3.0) * (0.6 + power * 0.5),
				rng.randf_range(0.15, 0.35) * (0.5 + power), gy - 0.5)
	var chunks: int = int(float(sf[4]) * (2.0 + power * 6.0) * lodf * fx.particle_quality)
	var ch: int = sf[2]
	var cc: Color = sf[1]
	for k in chunks:
		var v: Vector3 = (n * rng.randf_range(0.8, 1.5) + fx.rand_dir() * 0.7) * rng.randf_range(1.5, 4.5) * (0.6 + power * 0.6)
		var size := rng.randf_range(0.02, 0.06) * (0.6 + power) * (2.2 if ch == P.SPLINTERS else 1.0)
		fx.parts.emit(ch, pos + n * 0.05, v, cc.darkened(rng.randf_range(0.0, 0.3)), rng.randf_range(4.0, 9.0), size, gy, 0.0)
	if sf[5] > 0.0 and kind in [&"arrow", &"bolt", &"blade"]:
		spark(pos, n, 0.35 * power + 0.2)


## Sparks spraying from a blade / shield boss / stone. dir = rough direction of the spray.
func spark(pos: Vector3, dir: Vector3, power := 1.0) -> void:
	var lodf: float = fx.lod(pos, 30.0, 200.0)
	if lodf <= 0.0:
		return
	var d := dir.normalized() if dir.length_squared() > 0.01 else Vector3.UP
	var gy: float = fx.ground_y(pos)
	var n: int = int((10 + rng.randi() % 14) * power * lodf * fx.particle_quality) + 2
	for k in n:
		var v: Vector3 = (d + fx.rand_dir() * 0.9 + Vector3.UP * 0.4).normalized() * rng.randf_range(2.5, 8.0)
		fx.parts.emit(P.SPARKS, pos, v, Color(1, 1, 1, 1), rng.randf_range(0.15, 0.55), rng.randf_range(0.006, 0.014), gy, rng.randf())


func on_blocked(s: Soldier, attacker: Soldier, pos: Vector3) -> void:
	var d := Vector3.UP
	if attacker:
		d = (s.pos - attacker.pos)
		d.y = 0.0
		d = (-d.normalized() + Vector3.UP * 0.6) if d.length_squared() > 0.01 else Vector3.UP
	spark(pos, d, 1.0)
	if s.shield > 0.0 and rng.randf() < 0.35:
		# wooden shield splinters
		for k in 4:
			fx.parts.emit(P.SPLINTERS, pos, (d + fx.rand_dir()) * rng.randf_range(1.0, 3.0), Color(0.45, 0.33, 0.2),
					rng.randf_range(3.0, 6.0), rng.randf_range(0.03, 0.06), fx.ground_y(pos), 0.0)


func on_charge(r: Regiment, pos: Vector3, strength: float) -> void:
	var rad := clampf(4.0 + strength * 0.15, 4.0, 14.0)
	var surf: StringName = fx.surface_at(pos)
	dust(pos, rad, clampf(strength / 20.0, 0.6, 2.5), surf)
	var lodf: float = fx.lod(pos, 50.0, 300.0)
	var cc: Color = _surf(surf)[1]
	for k in int(24 * lodf * fx.particle_quality):
		var v: Vector3 = fx.rand_dir() * rng.randf_range(1.0, 4.0) + Vector3.UP * rng.randf_range(2.0, 5.0)
		fx.parts.emit(P.CHUNKS, pos + Vector3(rng.randf_range(-rad, rad), 0.2, rng.randf_range(-rad, rad)), v,
				cc.darkened(rng.randf() * 0.3), rng.randf_range(5.0, 10.0), rng.randf_range(0.04, 0.1), fx.ground_y(pos) + 0.01, 0.0)
	fx.shake(pos, clampf(strength / 40.0, 0.2, 0.8))
	if r and r.soldiers.size() > 0 and r.soldiers[0].is_mounted():
		# hooves tearing the ground: a second, wider low dust wave
		dust(pos, rad * 1.6, 0.6, surf)
		if surf != &"stone" and surf != &"water" and fx.cam_dist(pos) < 250.0:
			for k in 3:
				var g := pos + Vector3(rng.randf_range(-rad, rad) * 0.5, 0.0, rng.randf_range(-rad, rad) * 0.5)
				g.y = fx.ground_y(g)
				fx.decals.ground_mark(g, rng.randf_range(3.5, 4.5), rng.randf() * TAU)


## Dust burst (cavalry, collapse, boulder). radius metres, amount ~1.
func dust(pos: Vector3, radius: float, amount := 1.0, surface: StringName = &"dirt") -> void:
	var lodf: float = fx.lod(pos, 80.0, 900.0)
	var dc: Color = _surf(surface)[0]
	if surface == &"water" or surface == &"mud":
		dc = Color(0.5, 0.45, 0.38, 0.2)
	var n: int = int(clampf(radius * 2.0 * amount, 3.0, 60.0) * maxf(lodf, 0.25) * fx.particle_quality)
	var gy: float = fx.ground_y(pos)
	for k in n:
		var a := rng.randf() * TAU
		var dd := sqrt(rng.randf()) * radius
		var o := Vector3(cos(a), 0.0, sin(a))
		var p := Vector3(pos.x, gy, pos.z) + o * dd + Vector3.UP * rng.randf_range(0.3, 1.2)
		var v := o * rng.randf_range(0.5, 3.0) * amount + Vector3.UP * rng.randf_range(0.2, 1.4)
		fx.parts.emit(P.DUST, p, v, dc, rng.randf_range(5.0, 10.0), rng.randf_range(0.8, 2.0) * clampf(radius * 0.25, 0.8, 2.5), gy - 0.3)


## Naphtha pot / fire pot / big crash. fire = burning ground for ~20 s.
func explosion(pos: Vector3, radius: float, fire := false) -> void:
	var g: Vector3 = Vector3(pos.x, fx.ground_y(pos), pos.z)
	var lodf: float = fx.lod(g, 80.0, 900.0)
	var q: float = fx.particle_quality
	var c := g + Vector3.UP * 0.6
	if lodf > 0.0:
		# fireball
		for k in int((30 + radius * 6.0) * q):
			var v: Vector3 = (fx.rand_dir() + Vector3.UP * 0.8) * rng.randf_range(2.0, 6.0) * clampf(radius * 0.3, 0.8, 2.0)
			fx.parts.emit(P.FLAMES, c + fx.rand_dir() * radius * 0.25, v, Color(1, 1, 1, 1), rng.randf_range(0.5, 1.1),
					rng.randf_range(0.9, 1.8) * clampf(radius * 0.3, 0.8, 2.2), -1000.0, 1.0)
		for k in int(40 * lodf * q):
			var v: Vector3 = (fx.rand_dir() + Vector3.UP * 0.5) * rng.randf_range(4.0, 12.0)
			fx.parts.emit(P.SPARKS, c, v, Color(1, 0.8, 0.5, 1), rng.randf_range(0.5, 1.4), rng.randf_range(0.01, 0.02), g.y, 0.8)
		for k in int(25 * lodf * q):
			var v: Vector3 = fx.rand_dir() * rng.randf_range(3.0, 8.0) + Vector3.UP * 4.0
			fx.parts.emit(P.EMBERS, c, v, Color(1, 1, 1, 1), rng.randf_range(2.0, 4.0), 0.04, -1000.0, rng.randf())
	# black smoke burst
	for k in int(10 * maxf(lodf, 0.3)):
		var v: Vector3 = fx.rand_dir() * rng.randf_range(1.0, 3.0) + Vector3.UP * rng.randf_range(2.0, 4.0)
		fx.parts.emit(P.SMOKE, c + Vector3.UP * 1.0, v, Color(0.05, 0.045, 0.04, 0.9), rng.randf_range(14.0, 22.0),
				radius * rng.randf_range(0.5, 0.8), -1000.0, 1.0)
	dust(g, radius, 1.2, fx.surface_at(g))
	fx.decals.scorch(g, radius * 2.4, &"scorch", 25.0 if fire else 6.0, 1.0)
	if Game.terrain:
		Game.terrain.scorch(g, radius)
	fx.shake(g, clampf(radius / 6.0, 0.3, 1.0))
	if fire:
		fx.fire.start_fire(g, radius * 0.85, 1.2, rng.randf_range(16.0, 24.0), null, &"ground")
		fx.wildfire.ignite_area(g, radius * 1.15, 1.0)
		# burning splashes around the pot
		for k in 3 + rng.randi() % 3:
			var a := rng.randf() * TAU
			var o := g + Vector3(cos(a), 0.0, sin(a)) * radius * rng.randf_range(0.8, 1.6)
			o.y = fx.ground_y(o)
			fx.fire.start_fire(o, rng.randf_range(0.6, 1.2), 0.9, rng.randf_range(8.0, 16.0), null, &"small")
			fx.decals.scorch(o, rng.randf_range(1.2, 2.2), &"scorch", 12.0, 0.9)


## Burning missiles in flight: a thin smoke trail, flame licks streaming off the head and
## dripping embers, near the camera only (the head flame itself is the projectiles' MultiMesh).
## size: 1 arrow .. ~3 fire pot. Budgeted per frame.
func fire_trails(pos: PackedVector3Array, vel: PackedVector3Array, size: float, dt: float) -> void:
	if dt <= 0.0:
		return
	var q: float = fx.particle_quality
	var budget := int(90 * q)
	for i in pos.size():
		var p := pos[i]
		var lodf: float = fx.lod(p, 40.0, 240.0 + size * 120.0)
		if lodf <= 0.0:
			continue
		var v := vel[i]
		var sp := v.length()
		var back := -v / sp if sp > 0.1 else Vector3.DOWN
		if rng.randf() < dt * 22.0 * lodf * q:
			# a thin grey trail (fire pots: thicker)
			var c := Color(0.3, 0.29, 0.27, 0.2 * clampf(size, 1.0, 2.0))
			fx.parts.emit(P.SMOKE, p + back * 0.35 * size, v * 0.04 + Vector3.UP * 0.3, c, rng.randf_range(2.5, 4.5) * size,
					rng.randf_range(0.08, 0.14) * size, -1000.0, 0.2)
			budget -= 1
		if rng.randf() < dt * 30.0 * lodf * q:
			fx.parts.emit(P.FLAMES, p + back * 0.12 * size + fx.rand_dir() * 0.04 * size, v * 0.55, Color(1, 1, 1, 1),
					rng.randf_range(0.12, 0.22) * sqrt(size), rng.randf_range(0.16, 0.26) * size, -1000.0, 0.95)
			budget -= 1
		if rng.randf() < dt * 5.0 * lodf * size:
			fx.parts.emit(P.EMBERS, p + back * 0.1, v * 0.3 + fx.rand_dir() * 1.2, Color(1, 1, 1, 1),
					rng.randf_range(0.6, 1.6), rng.randf_range(0.01, 0.018), -1000.0, rng.randf())
			budget -= 1
		if budget <= 0:
			break


## Small puff when fire damages a soldier.
func burn_puff(pos: Vector3) -> void:
	if fx.lod(pos, 30.0, 150.0) <= 0.0:
		return
	for k in 2:
		fx.parts.emit(P.FLAMES, pos + fx.rand_dir() * 0.2, Vector3.UP * 1.5, Color(1, 1, 1, 1), 0.5, 0.35, -1000.0, 0.8)
	fx.parts.emit(P.SMOKE, pos + Vector3.UP * 0.4, Vector3.UP * 1.2, Color(0.15, 0.14, 0.13, 0.6), 6.0, 0.5, -1000.0, 0.3)


func on_engine_fired(e: SiegeEngine) -> void:
	if e == null:
		return
	if e.type in [&"Trebuchet", &"Mangonel"]:
		dust(e.pos, 4.0, 0.7, fx.surface_at(e.pos))


func on_engine_destroyed(e: SiegeEngine) -> void:
	# the sim already throws rigid debris, dust and (if burning) an explosion; add the splinter storm
	if e == null:
		return
	var p := e.pos + Vector3.UP * 1.5
	if fx.lod(p, 60.0, 500.0) <= 0.0:
		return
	for k in int(40 * fx.particle_quality):
		var v: Vector3 = fx.rand_dir() * rng.randf_range(2.0, 8.0) + Vector3.UP * 3.0
		fx.parts.emit(P.SPLINTERS, p, v, Color(0.42, 0.3, 0.18).darkened(rng.randf() * 0.3),
				rng.randf_range(8.0, 16.0), rng.randf_range(0.06, 0.18), fx.ground_y(p) + 0.02, 0.0)


# ---------------------------------------------------------------------------
# cavalry dust trails
# ---------------------------------------------------------------------------
func update(dt: float) -> void:
	if dt <= 0.0 or Game.sim == null:
		return
	_cav_t += dt
	if _cav_t < 0.2:
		return
	var step := _cav_t
	_cav_t = 0.0
	var regs: Array = Game.sim.regiments
	if regs.is_empty():
		return
	var n := regs.size()
	var budget := 70
	var prints := 6 if fx.decals.content else 0
	for i in n:
		var r: Regiment = regs[(_cav_index + i) % n]
		if r.soldiers.is_empty() or not r.soldiers[0].is_mounted():
			continue
		var lead: Soldier = r.soldiers[0]
		var d: float = fx.cam_dist(lead.pos)
		if d > 800.0:
			continue
		var surf: StringName = fx.surface_at(lead.pos)
		if surf == &"water" or surf == &"mud":
			continue
		var dc: Color = _surf(surf)[0]
		var strength: float = 0.5 if surf in [&"grass", &"field"] else (1.3 if surf == &"sand" else 1.0)
		var stride := 2 if d < 200.0 else 4
		for j in range(rng.randi() % stride, r.soldiers.size(), stride):
			var s: Soldier = r.soldiers[j]
			if not s.alive or not s.visible:
				continue
			var sp2 := s.vel.length_squared()
			if sp2 < 20.0:
				continue
			if rng.randf() > 0.55 * step / 0.2:
				continue
			var sp := sqrt(sp2)
			var back := -s.vel / sp
			var p := s.pos + back * 1.2 + Vector3(rng.randf_range(-0.5, 0.5), 0.3, rng.randf_range(-0.5, 0.5))
			var c := dc
			c.a = dc.a * clampf(sp / 10.0, 0.4, 1.0) * strength * 0.8
			fx.parts.emit(P.DUST, p, back * sp * 0.15 + Vector3.UP * rng.randf_range(0.3, 1.0), c,
					rng.randf_range(4.0, 7.0), rng.randf_range(0.9, 1.6) * (1.2 if d > 300.0 else 1.0), p.y - 0.6)
			# churned ground / hoofprints behind galloping riders near the camera
			if prints > 0 and d < 180.0 and rng.randf() < 0.12:
				prints -= 1
				var g := s.pos + back * 1.5
				g.y = fx.ground_y(g)
				fx.decals.ground_mark(g, rng.randf_range(3.0, 4.2), rng.randf() * TAU, &"hoof",
						0.5 if surf in [&"grass", &"field"] else 0.8)
			budget -= 1
			if budget <= 0:
				break
		if budget <= 0:
			break
	_cav_index = (_cav_index + 1) % maxi(1, n)
