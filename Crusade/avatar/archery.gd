extends RefCounted
## Bow handling for archers and horse/camel archers.
## LMB hold draws (the camera zooms in with the draw), release looses along the crosshair.
## RMB aims (zoom) without drawing. The arrow goes to whatever the crosshair ray meets
## (soldier, ground) via Game.sim.fire_projectile; the sim flies it on the gravity arc
## that lands there (aim compensated for drop) inside the bow's range, beyond it the shot
## falls short. Accuracy: draw strength, sway (breathing + fatigue after a long hold),
## movement and gait.

const Weapons = preload("res://avatar/weapons.gd")
const Poses = preload("res://avatar/poses.gd")

enum { IDLE, DRAW, NOCK }

var state := IDLE
var t := 0.0
var draw := 0.0               ## 0..1
var hold := 0.0               ## seconds at full draw
var aim := 0.0                ## 0..1 zoom amount for the camera
var spread_deg := 1.0         ## current cone half-angle (HUD crosshair gap)
var sway := Vector2.ZERO      ## crosshair offset (rad yaw, rad pitch)
var shots := 0
var last_target := Vector3.INF
var last_hit_soldier: Soldier
var _sway_t := 0.0
var _pose := {}


func reset() -> void:
	state = IDLE
	t = 0.0
	draw = 0.0
	hold = 0.0
	_pose = {}


func is_busy() -> bool:
	return state == DRAW


func update(av: Node, dt: float) -> void:
	var s: Soldier = av.soldier
	var bow: Dictionary = av.bow
	t += dt
	_sway_t += dt
	match state:
		IDLE:
			draw = move_toward(draw, 0.0, dt * 4.0)
			if av.in_attack and s.ammo > 0 and av.stunned <= 0.0:
				state = DRAW
				t = 0.0
				hold = 0.0
			elif av.in_attack_edge and s.ammo <= 0:
				av.flash_text("Out of arrows")
		DRAW:
			draw = clampf(t / float(bow.draw), 0.0, 1.0)
			if draw >= 1.0:
				hold += dt
				if hold > 2.5:
					s.stamina = maxf(0.0, s.stamina - 0.06 * dt)
			if av.stunned > 0.0:
				state = NOCK
				t = 0.0
			elif not av.in_attack:
				if draw >= 0.2:
					_fire(av, bow)
				state = NOCK
				t = 0.0
		NOCK:
			draw = move_toward(draw, 0.0, dt * 6.0)
			if t >= 0.55:
				state = IDLE
				t = 0.0
	var want_aim := 0.0
	if state == DRAW:
		want_aim = 0.35 + 0.65 * draw
	elif av.in_block:
		want_aim = 0.6
	aim = move_toward(aim, want_aim, dt * 3.5)
	# sway: breathing figure-eight, grows with fatigue and movement
	var mv := Vector2(av.vel.x, av.vel.z).length()
	var tired := clampf((hold - 2.5) / 3.0, 0.0, 1.0) + clampf(1.0 - s.stamina * 3.0, 0.0, 1.0)
	var amp := 0.0025 + 0.012 * tired + mv * 0.0012 + (0.006 if s.is_mounted() and mv > 5.0 else 0.0)
	sway = Vector2(sin(_sway_t * 1.3) + 0.4 * sin(_sway_t * 3.1), sin(_sway_t * 2.6) * 0.7 + 0.3 * sin(_sway_t * 4.7)) * amp
	spread_deg = float(bow.spread) * (0.45 + (1.0 - draw) * 2.2 + mv * 0.12 + tired * 1.5) + (0.8 if s.is_mounted() and mv > 5.0 else 0.0)
	s.user["avatar.blocking"] = false


func _fire(av: Node, bow: Dictionary) -> void:
	var s: Soldier = av.soldier
	var cam: Camera3D = av.cam.camera
	var origin := cam.global_position
	var fwd := -cam.global_basis.z
	# apply sway and random spread inside the cone
	var b := Basis(Vector3.UP, sway.x) * Basis(cam.global_basis.x, sway.y)
	fwd = (b * fwd).normalized()
	var cone := deg_to_rad(spread_deg) * sqrt(randf())
	var phi := randf() * TAU
	var side := fwd.cross(Vector3.UP).normalized()
	var up := side.cross(fwd).normalized()
	fwd = (fwd + (side * cos(phi) + up * sin(phi)) * tan(cone)).normalized()
	var max_r := s.missile_range * 1.15 if s.missile_range > 0.0 else 140.0
	var muzzle: Vector3 = av.muzzle()
	var hit := trace(av, origin, fwd, max_r + muzzle.distance_to(origin))
	var to: Vector3 = hit.pos
	if muzzle.distance_to(to) > max_r:
		# out of range: the arrow drops short along the line of fire
		var flat := Vector3(to.x - muzzle.x, 0, to.z - muzzle.z).normalized()
		to = Game.terrain.ground(muzzle + flat * max_r)
	var dmg := s.missile_damage * (0.35 + 0.85 * draw) * 1.15
	# an aimed shot flies the direct (low) solution to the crosshair point, never a volley lob
	var had_arc: Variant = s.get("arc")
	if had_arc is bool:
		s.set("arc", false)
	Game.sim.fire_projectile(&"arrow", muzzle, to, s.faction, dmg, s)
	if had_arc is bool:
		s.set("arc", had_arc)
	s.ammo = maxi(0, s.ammo - 1)
	shots += 1
	last_target = to
	last_hit_soldier = hit.soldier
	av.punch(0.25)
	draw = 0.0


## Ray from the camera: first enemy (or anyone) on the line, else the ground.
## Returns {"pos": Vector3, "soldier": Soldier or null}.
static func trace(av: Node, origin: Vector3, dir: Vector3, max_d: float) -> Dictionary:
	var s: Soldier = av.soldier
	var ground: Vector3 = Game.terrain.pick(origin, dir, max_d)
	var limit := max_d if ground == Vector3.INF else origin.distance_to(ground)
	var best: Soldier = null
	var best_t := limit
	var step := 7.0
	var d := 2.5
	var seen := {}
	while d < best_t + step:
		var p := origin + dir * d
		for c: Soldier in Game.sim.query(p, step * 0.75):
			if c == s or not c.alive or seen.has(c.uid):
				continue
			seen[c.uid] = true
			# closest approach of the ray to the body's vertical axis
			var h := c.height()
			var a := c.pos + Vector3.UP * 0.2
			var to_c := a - origin
			var tt := to_c.dot(dir)
			if tt < 1.0 or tt > best_t:
				continue
			var q := origin + dir * tt
			var y := clampf(q.y - c.pos.y, 0.0, h)
			var axis_pt := Vector3(c.pos.x, c.pos.y + y, c.pos.z)
			var r := c.radius + 0.12
			if q.distance_to(axis_pt) <= r and q.y >= c.pos.y - 0.1 and q.y <= c.pos.y + h + 0.1:
				best = c
				best_t = tt
		d += step
		if d > 600.0:
			break
	if best:
		return {"pos": origin + dir * best_t, "soldier": best}
	if ground != Vector3.INF:
		return {"pos": ground, "soldier": null}
	return {"pos": Game.terrain.ground(origin + dir * max_d), "soldier": null}


func drive_rig(av: Node, rig: Node, dt: float) -> void:
	var s: Soldier = av.soldier
	var mounted := s.is_mounted()
	var clip: StringName = &"RideShoot" if mounted and rig.has(&"RideShoot") else &"Shoot"
	var L: float = rig.length(clip)
	var rel: float = rig.event_time(clip, "release", 0.55)
	var ct := 0.0
	var cw := 0.0
	if state == DRAW:
		ct = L * rel * 0.98 * draw
		cw = 1.0
	elif state == NOCK:
		ct = L * lerpf(rel, 1.0, clampf(t / 0.55, 0.0, 1.0))
		cw = 1.0 - clampf((t - 0.35) / 0.2, 0.0, 1.0)
	rig.upper_clip = clip if cw > 0.0 else &""
	rig.upper_t = ct
	rig.upper_w = cw
	var fam := Poses.BOW
	var target: Dictionary
	if state == DRAW:
		target = Poses.mix(fam.draw0, fam.draw1, draw, fam.guard)
	elif state == NOCK:
		target = Poses.mix(fam.draw1, fam.draw0, clampf(t / 0.3, 0.0, 1.0), fam.guard)
	elif aim > 0.3:
		target = fam.draw0
	else:
		target = fam.guard if av.combat_stance() else {}
	var k := 1.0 - exp(-dt * 14.0)
	_pose = target if _pose.is_empty() or target.is_empty() else Poses.mix(_pose, target, k, fam.guard)
	var has_clip: bool = cw > 0.0 and rig.has(clip)
	var proc: bool = not has_clip and not target.is_empty()
	av.proc_arm_w = move_toward(av.proc_arm_w, 1.0 if proc else 0.0, dt * 8.0)
	av.proc_pose = _pose
	av.twist_attack = deg_to_rad(float(_pose.get("tw", 0.0))) * (0.5 if has_clip else 1.0)
	av.bend_attack = 0.0
