extends Node
## Blood: directional sprays (droplets + mist) on every hit, spatter/smear decals where the
## droplets land (predicted ballistically, appearing when they arrive), pools growing under
## corpses (and darkening over minutes), drip trails behind wounded soldiers, blood on the
## victim's and nearby attacker's clothes (s.blood), screen blood for the embodied player.

const P := preload("res://fx/particles.gd")

var fx: Node3D
var rng := RandomNumberGenerator.new()

## Per-kind spray profile: droplets, speed min/max, cone spread, mist puffs, decal size, upward bias
const PROFILES := {
	&"arrow": [7, 0.8, 2.6, 0.55, 1, 0.45, 0.15],
	&"bolt": [12, 1.2, 3.6, 0.45, 1, 0.65, 0.12],
	&"blade": [30, 1.8, 5.2, 0.55, 2, 0.95, 0.3],
	&"chop": [48, 2.2, 6.4, 0.62, 3, 1.3, 0.35],
	&"pierce": [24, 2.6, 7.0, 0.26, 2, 0.9, 0.18],
	&"blunt": [14, 1.4, 4.0, 0.9, 3, 0.7, 0.4],
	&"crush": [80, 2.5, 8.5, 1.3, 6, 2.2, 0.6],
	&"trample": [34, 1.8, 5.0, 1.1, 3, 1.4, 0.5],
}
const DROP_COLORS := [Color(0.30, 0.012, 0.010), Color(0.24, 0.008, 0.008), Color(0.36, 0.02, 0.016), Color(0.19, 0.006, 0.006)]

var max_bleeders := 96
var _bleeders: Array[Soldier] = []
var _bleed_t := 0.0
var _decals_this_frame := 0


func setup(f: Node3D) -> void:
	fx = f
	rng.seed = 911


func update(dt: float) -> void:
	_decals_this_frame = 0
	if dt <= 0.0:
		return
	_bleed_t += dt
	if _bleed_t < 0.33:
		return
	_bleed_t = 0.0
	var i := _bleeders.size() - 1
	while i >= 0:
		var s := _bleeders[i]
		var b: float = s.user.get("fx.bleed", 0.0)
		b -= 0.03
		if b <= 0.02 or not s.alive:
			s.user.erase("fx.bleed")
			_bleeders.remove_at(i)
		else:
			s.user["fx.bleed"] = b
			if s.vel.length_squared() > 0.25 and rng.randf() < 0.1 + b * 0.55 and s.visible:
				var p := s.pos + Vector3(rng.randf_range(-0.25, 0.25), 0.0, rng.randf_range(-0.25, 0.25))
				p.y = fx.ground_y(p)
				var yaw := atan2(s.vel.x, s.vel.z)
				if rng.randf() < 0.3:
					fx.decals.blood(p, rng.randf_range(0.5, 0.9) * (0.6 + b), &"smear", yaw, 0.0, 0.1, 0.7)
				else:
					fx.decals.blood(p, rng.randf_range(0.25, 0.5) * (0.7 + b), &"drip", yaw, 0.0, 0.1, 0.85)
		i -= 1


func on_hit(s: Soldier, attacker: Soldier, dmg: float, pos: Vector3, dir: Vector3, kind: StringName) -> void:
	if kind == &"fire":
		fx.impacts.burn_puff(pos)
		return
	var amount := clampf(dmg / 12.0, 0.25, 3.0)
	if not fx.gore_enabled:
		amount *= 0.6
	s.user["fx.last_dmg"] = dmg
	var p := pos
	if kind == &"trample":
		p = s.pos + Vector3.UP * 0.7
	spray(p, dir, amount, kind)
	# clothes
	var heavy := kind in [&"chop", &"crush", &"trample"] or amount > 1.4
	s.blood = minf(1.0, s.blood + (0.06 if heavy else 0.025) * amount)
	if attacker and heavy and attacker.alive and attacker.pos.distance_squared_to(s.pos) < 9.0:
		attacker.blood = minf(1.0, attacker.blood + 0.05 * amount)
	# wounded soldiers leave a trail
	if s.alive and dmg >= 5.0 and kind != &"blunt" and (kind not in [&"arrow", &"bolt"] or rng.randf() < 0.4):
		var b: float = s.user.get("fx.bleed", 0.0)
		if b <= 0.0:
			if _bleeders.size() >= max_bleeders:
				var old: Soldier = _bleeders.pop_front()
				old.user.erase("fx.bleed")
			_bleeders.append(s)
		s.user["fx.bleed"] = minf(1.0, b + amount * 0.25)
	# embodied player
	if s.embodied:
		fx.screen.add_blood(clampf(dmg / 25.0, 0.12, 0.9))
		fx.screen.pain(clampf(dmg / 30.0, 0.2, 1.0))
	elif fx.embodied and amount >= 0.8 and fx.embodied.alive and fx.embodied.pos.distance_squared_to(s.pos) < 4.0:
		fx.screen.add_blood(0.12 * amount)


## The spray itself (also FxApi.blood_hit). Particles near the camera, decals everywhere.
func spray(pos: Vector3, dir: Vector3, amount: float, kind: StringName) -> void:
	var prof: Array = PROFILES.get(kind, PROFILES[&"blade"])
	var d := dir
	d.y = maxf(d.y, -0.2)
	if d.length_squared() < 0.01:
		d = Vector3(rng.randf_range(-1, 1), 0.0, rng.randf_range(-1, 1))
	d = d.normalized()
	var gy: float = fx.ground_y(pos)
	var lodf: float = fx.lod(pos, 35.0, 230.0)
	var sm := clampf(amount, 0.3, 2.5)
	var parts = fx.parts
	if lodf > 0.0:
		var n: int = int(float(prof[0]) * sm * lodf * fx.particle_quality)
		var up_bias: float = prof[6]
		var spread: float = prof[3]
		var near_scale: float = 1.0 + clampf((fx.cam_dist(pos) - 6.0) / 40.0, 0.0, 1.5)
		for k in n:
			var back := rng.randf() < 0.14
			var axis := -d if back else d
			var v: Vector3 = (axis + fx.rand_dir() * spread + Vector3.UP * rng.randf_range(0.0, up_bias + 0.25))
			v = v.normalized() * rng.randf_range(prof[1], prof[2]) * (0.55 if back else 1.0) * (0.8 + sm * 0.2)
			var c: Color = DROP_COLORS[rng.randi() % DROP_COLORS.size()]
			c.a = 1.0
			parts.emit(P.DROPS, pos + fx.rand_dir() * 0.06, v, c, 2.4,
					rng.randf_range(0.014, 0.04) * (0.85 + sm * 0.25) * near_scale, gy)
		var mists := int(ceil(float(prof[4]) * minf(sm, 1.6) * lodf))
		for k in mists:
			var mv: Vector3 = d * rng.randf_range(0.4, 2.2) + Vector3.UP * rng.randf_range(0.0, 0.5) + fx.rand_dir() * 0.4
			parts.emit(P.MIST, pos + fx.rand_dir() * 0.1, mv, Color(0.2, 0.01, 0.008, clampf(0.45 + sm * 0.15, 0.4, 0.85)),
					rng.randf_range(0.5, 1.1), rng.randf_range(0.14, 0.24) * (0.8 + sm * 0.35), gy)
		if kind in [&"chop", &"crush"] and sm > 1.3 and fx.gore_enabled:
			# flesh and bone bits
			for k in int(3 * sm * lodf):
				var gv: Vector3 = d * rng.randf_range(1.5, 4.0) + Vector3.UP * rng.randf_range(1.0, 3.0) + fx.rand_dir()
				parts.emit(P.CHUNKS, pos, gv, Color(0.28, 0.03, 0.025), rng.randf_range(10.0, 20.0),
						rng.randf_range(0.025, 0.06), gy + 0.01, 0.9)
	# decals: predicted landing point of the main mass
	if _decals_this_frame > 24:
		return
	var far: float = fx.cam_dist(pos)
	if far > 320.0 and rng.randf() > 0.35 * amount:
		return
	if kind in [&"arrow", &"bolt"] and rng.randf() < 0.45:
		return
	_decals_this_frame += 1
	var spd := (float(prof[1]) + float(prof[2])) * 0.5 * (0.8 + sm * 0.2)
	var v0 := (d + Vector3.UP * float(prof[6]) * 0.6).normalized() * spd * 0.75
	var h := maxf(0.05, pos.y - gy)
	var tf := (v0.y + sqrt(v0.y * v0.y + 2.0 * 9.81 * h)) / 9.81
	var land := Vector3(pos.x + v0.x * tf, 0.0, pos.z + v0.z * tf)
	land.y = fx.ground_y(land)
	var yaw := atan2(d.x, d.z)
	var size: float = prof[5] * clampf(0.75 + amount * 0.3, 0.6, 1.8)
	fx.decals.blood(land, size, &"spatter", yaw, tf, 0.08)
	if amount > 0.9 and kind in [&"chop", &"blade", &"crush", &"trample"]:
		var mid := (Vector3(pos.x, gy, pos.z) + land) * 0.5
		mid.y = fx.ground_y(mid)
		fx.decals.blood(mid, size * rng.randf_range(0.8, 1.2), &"smear", yaw, tf * 0.6, 0.1, 0.8)
	# blood running down the victim onto the ground at his feet
	if rng.randf() < (0.2 if kind in [&"arrow", &"bolt"] else 0.5):
		var feet := Vector3(pos.x, gy, pos.z) + Vector3(rng.randf_range(-0.2, 0.2), 0.0, rng.randf_range(-0.2, 0.2))
		fx.decals.blood(feet, rng.randf_range(0.3, 0.55) * clampf(amount, 0.6, 1.5), &"drip", 0.0, 0.4, 0.3, 0.9)


func on_died(s: Soldier, _killer: Soldier, dir: Vector3, kind: StringName) -> void:
	if s.user.has("fx.dead"):
		return
	s.user["fx.dead"] = true
	var fall := Vector3(dir.x, 0.0, dir.z)
	fall = fall.normalized() if fall.length_squared() > 0.01 else -s.forward()
	s.user["fx.fall"] = fall
	if kind == &"fire":
		s.tint = Color(0.32, 0.27, 0.24, 1.0)
		s.blood = 0.0
		fx.decals.scorch(s.pos + fall * 0.8, 2.2, &"scorch", 6.0, 0.8)
		fx.fire.smoke_source(s.pos + Vector3.UP * 0.4, 0.8, 18.0, &"smoulder")
		return
	var mounted := s.is_mounted()
	var c := s.pos + fall * (1.4 if mounted else 0.75)
	c.y = fx.ground_y(c)
	var size := rng.randf_range(1.3, 2.1)
	var grow := rng.randf_range(16.0, 26.0)
	match kind:
		&"chop", &"crush", &"trample":
			size *= 1.3
			grow *= 0.8
		&"arrow", &"bolt":
			size *= 0.75
			grow *= 1.3
		&"blunt":
			size *= 0.7
	if mounted:
		size *= 1.6
	if not fx.gore_enabled:
		size *= 0.7
	fx.decals.blood(c, size, &"pool", 0.0, 0.9, grow, 1.0)
	s.blood = minf(1.0, s.blood + 0.35)
	_bleeders.erase(s)
	s.user.erase("fx.bleed")


func on_removed(s: Soldier) -> void:
	if s.user.has("fx.bleed"):
		_bleeders.erase(s)
