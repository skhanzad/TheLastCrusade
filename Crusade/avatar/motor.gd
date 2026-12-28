extends RefCounted
## Kinematics of the embodied soldier: on foot (run/sprint/jump, slopes, water, shoving
## through ranks) and mounted (gait ladder with inertia, speed-dependent turn radius,
## couched charges, trampling, braced spears, crashing into walls).
## Collision: terrain via Game.terrain.height, buildings via physics layer 2 shape casts,
## soldiers via Game.sim.query. Writes av.pos / av.vel / av.body_yaw / av.speed.

const GRAVITY := 16.0
const FOOT_ACCEL := 13.0
const FOOT_DECEL := 17.0
const BUILDING_MASK := 2          ## physics layer 2 (Buildings)

var _shape_foot := SphereShape3D.new()
var _shape_mount := SphereShape3D.new()
var _q := PhysicsShapeQueryParameters3D.new()
var _hit_cd := {}                 ## uid -> Game.time of last trample/lance hit
var _gait_hold := 0.0
var _gait_dir := 0
var _charge_sfx_t := -10.0
var _crash_t := -10.0
var charge_hits := 0              ## men struck by the charge (HUD/test)


func _init() -> void:
	_shape_foot.radius = 0.34
	_shape_mount.radius = 0.75
	_q.collision_mask = BUILDING_MASK
	_q.collide_with_areas = false


static func gait_speeds(mount: StringName) -> Array[float]:
	var md: Dictionary = Defs.MOUNTS.get(mount, Defs.MOUNTS[&"Courser"])
	var trot: float = md.trot
	var gallop: float = md.gallop
	return [-1.3, 0.0, float(md.walk), trot, (trot + gallop) * 0.5, gallop]


# ---------------------------------------------------------------------------
# On foot
# ---------------------------------------------------------------------------
func update_foot(av: Node, dt: float) -> void:
	var s: Soldier = av.soldier
	var cam_yaw: float = av.cam.yaw
	var fwd := Vector3(sin(cam_yaw), 0, cos(cam_yaw))
	var right := Vector3(-cos(cam_yaw), 0, sin(cam_yaw))
	var mv: Vector2 = av.in_move
	var wish := fwd * mv.y + right * mv.x
	if wish.length() > 1.0:
		wish = wish.normalized()
	# knock from impacts (charges, boulders, heavy blows): consumed here
	if s.knock.length_squared() > 0.0001:
		av.vel += Vector3(s.knock.x, 0, s.knock.z)
		if s.knock.y > 1.0:
			av.y_vel = maxf(av.y_vel, s.knock.y)
			av.jump_h = maxf(av.jump_h, 0.01)
			av.stunned = maxf(av.stunned, 0.6)
		s.knock = Vector3.ZERO
	var spd := s.speed_run
	var sprinting: bool = av.in_sprint and mv.y > 0.2 and s.stamina > 0.08 and not av.busy_slow()
	if sprinting:
		spd *= 1.32
	if mv.y < -0.2:
		spd = minf(spd, s.speed_walk * 1.35)
	if av.busy_slow():
		spd = minf(spd, s.speed_walk * 1.25)
	if s.hp < s.max_hp * 0.3:
		spd *= 0.85
	if av.stunned > 0.0:
		spd *= 0.2
	av.sprinting = sprinting and wish.length() > 0.1
	# slope and water
	var p: Vector3 = av.pos
	if wish.length() > 0.05:
		var n: Vector3 = Game.terrain.normal(p.x, p.z)
		var grade := -(n.x * wish.x + n.z * wish.z) / maxf(0.2, n.y)
		spd *= clampf(1.0 - maxf(0.0, grade) * 0.9, 0.3, 1.0) * (1.0 + clampf(-grade * 0.25, 0.0, 0.12))
	var depth: float = Game.terrain.water_depth(p.x, p.z)
	if depth > 0.05:
		spd *= clampf(1.0 - depth * 0.55, 0.3, 1.0)
	elif Game.terrain.surface(p.x, p.z) == &"mud":
		spd *= 0.6
	var target := wish * spd
	var on_ground: bool = av.jump_h <= 0.0
	var accel := FOOT_ACCEL if target.length() >= Vector3(av.vel.x, 0, av.vel.z).length() else FOOT_DECEL
	if not on_ground:
		accel *= 0.15
	av.vel = av.vel.move_toward(target, accel * dt)
	# jump
	if av.in_jump_edge and on_ground and s.stamina > 0.1 and av.stunned <= 0.0:
		av.y_vel = 4.6
		av.jump_h = 0.001
		s.stamina -= 0.05
	if av.jump_h > 0.0:
		av.y_vel -= GRAVITY * dt
		av.jump_h += av.y_vel * dt
		if av.jump_h <= 0.0:
			av.jump_h = 0.0
			av.y_vel = 0.0
	var delta: Vector3 = av.vel * dt
	delta.y = 0.0
	delta = _water_guard(p, delta)
	delta = _building_slide(av, p, delta, _shape_foot, 1.0)
	var np := p + delta
	np = _soldier_push(av, np, s.radius, false)
	np = Game.terrain.clamp_to_map(np, 3.0)
	np.y = Game.terrain.height(np.x, np.z)
	av.pos = np
	# body faces the camera while moving or fighting (Mount & Blade), otherwise stays put
	var horiz := Vector2(av.vel.x, av.vel.z).length()
	var want_yaw: float = av.body_yaw
	if horiz > 0.3 or av.combat_stance():
		want_yaw = cam_yaw
	elif absf(angle_difference(av.body_yaw, cam_yaw)) > 1.6:
		want_yaw = cam_yaw
	av.body_yaw = lerp_angle(av.body_yaw, want_yaw, minf(1.0, dt * (14.0 if av.combat_stance() else 9.0)))
	# locomotion signal for the rig: signed speed and lower-body yaw toward the move direction
	var vme: Vector3 = av.vel
	var local: Vector3 = Basis(Vector3.UP, av.body_yaw).inverse() * vme
	av.loco_speed = horiz * (-1.0 if local.z < -0.2 else 1.0)
	var hy := 0.0
	if horiz > 0.4:
		hy = atan2(local.x, absf(local.z))
	av.hips_yaw = lerpf(av.hips_yaw, clampf(hy, -1.0, 1.0), minf(1.0, dt * 10.0))


# ---------------------------------------------------------------------------
# Mounted
# ---------------------------------------------------------------------------
func update_mount(av: Node, dt: float) -> void:
	var s: Soldier = av.soldier
	var md: Dictionary = Defs.MOUNTS.get(s.mount, Defs.MOUNTS[&"Courser"])
	var gs := gait_speeds(s.mount)
	var gallop: float = md.gallop
	var trot: float = md.trot
	# gait ladder: tap W/S to step, hold to keep stepping
	var mv: Vector2 = av.in_move
	var step := 0
	if av.in_fwd_edge:
		step = 1
	elif av.in_back_edge:
		step = -1
	var hold_dir := 1 if mv.y > 0.5 else (-1 if mv.y < -0.5 else 0)
	if hold_dir != 0 and hold_dir == _gait_dir:
		_gait_hold += dt
		if _gait_hold > 0.65:
			_gait_hold = 0.2
			step = hold_dir
	else:
		_gait_hold = 0.0
	_gait_dir = hold_dir
	if step != 0 and av.stunned <= 0.0:
		av.gait = clampi(av.gait + step, -1, 4)
	if av.gait == 4 and s.stamina < 0.05:
		av.gait = 3
	var target: float = gs[av.gait + 1]
	# slope
	var p: Vector3 = av.pos
	var fwd := Vector3(sin(av.body_yaw), 0, cos(av.body_yaw))
	var n: Vector3 = Game.terrain.normal(p.x, p.z)
	var grade := -(n.x * fwd.x + n.z * fwd.z) / maxf(0.2, n.y) * signf(target + 0.001)
	target *= clampf(1.0 - maxf(0.0, grade) * 1.3, 0.2, 1.0) * (1.0 + clampf(-grade * 0.2, 0.0, 0.1))
	var depth: float = Game.terrain.water_depth(p.x, p.z)
	if depth > 0.1:
		target *= clampf(1.0 - depth * 0.4, 0.25, 1.0)
	elif Game.terrain.surface(p.x, p.z) == &"mud":
		target *= 0.45 if absf(target) > 4.0 else 0.65
	if av.stunned > 0.0:
		target *= 0.2
	# inertia: a destrier is heavy
	var accel := 2.4 if absf(av.speed) < trot else 1.7
	if s.mount == &"Courser":
		accel *= 1.25
	var decel := 4.2
	if absf(target) > absf(av.speed) and signf(target) == signf(av.speed + 0.0001):
		av.speed = move_toward(av.speed, target, accel * dt)
	else:
		av.speed = move_toward(av.speed, target, decel * dt)
	# steering: turn radius grows with speed
	var sf := clampf(absf(av.speed) / gallop, 0.0, 1.0)
	var turn_rate := lerpf(1.9, 0.5, sf)
	if absf(av.speed) < 0.3:
		turn_rate = 1.25
	av.body_yaw = wrapf(av.body_yaw - mv.x * turn_rate * dt, -PI, PI)
	fwd = Vector3(sin(av.body_yaw), 0, cos(av.body_yaw))
	# knock (rarely moves a horse)
	if s.knock.length_squared() > 0.0001:
		av.speed -= maxf(0.0, -s.knock.dot(fwd)) * 0.3
		s.knock = Vector3.ZERO
	var vel: Vector3 = fwd * float(av.speed)
	var delta: Vector3 = vel * dt
	delta = _water_guard(p, delta)
	var before: float = delta.length()
	delta = _building_slide(av, p, delta, _shape_mount, 1.3)
	if before > 0.001 and delta.length() < before * 0.5 and absf(av.speed) > trot * 0.9:
		_crash(av, p + fwd * 1.2)
	elif before > 0.001 and delta.length() < before * 0.9:
		av.speed *= 0.9
	var np: Vector3 = p + delta
	np = _soldier_push(av, np, s.radius, true)
	np = Game.terrain.clamp_to_map(np, 3.0)
	np.y = Game.terrain.height(np.x, np.z)
	av.vel = (np - p) / maxf(dt, 0.0001)
	av.vel.y = 0.0
	av.pos = np
	av.loco_speed = av.speed
	av.hips_yaw = 0.0
	av.sprinting = av.gait >= 4
	if av.speed > trot:
		_charge(av, md)


## Gallop into enemies: lance (couched spear) or the horse's chest does the work.
func _charge(av: Node, md: Dictionary) -> void:
	var s: Soldier = av.soldier
	var gallop: float = md.gallop
	var fwd := Vector3(sin(av.body_yaw), 0, cos(av.body_yaw))
	var couched: bool = av.couched
	var reach := 3.4 if couched else 1.6
	var center: Vector3 = av.pos + fwd * (reach * 0.5)
	for c: Soldier in Game.sim.query(center, reach * 0.5 + 1.6):
		if c == s or not c.alive or not Game.enemies(c.faction, s.faction):
			continue
		if Game.time - float(_hit_cd.get(c.uid, -10.0)) < 1.2:
			continue
		var rel: Vector3 = c.pos - av.pos
		rel.y = 0.0
		var along: float = rel.dot(fwd)
		var lateral: float = (rel - fwd * along).length()
		var lance_hit: bool = couched and along > 0.6 and along < 1.2 + reach and lateral < 0.75 + c.radius
		var body_hit: bool = along > -0.2 and along < s.radius + c.radius + 0.4 and lateral < s.radius + c.radius
		if not (lance_hit or body_hit):
			continue
		_hit_cd[c.uid] = Game.time
		var sp := clampf(av.speed / gallop, 0.0, 1.25)
		var braced := c.bonus_vs_cav > 0.0 and not c.is_mounted() and c.state != Soldier.State.ROUT \
			and c.forward().dot(-rel.normalized()) > 0.45
		var dmg := (10.0 + s.charge_bonus * 1.25) * pow(sp, 1.5)
		if lance_hit:
			dmg *= 1.3
		if c.is_mounted():
			dmg *= 0.7
		var kind := &"pierce" if lance_hit else &"trample"
		var hit_pos := c.pos + Vector3.UP * (1.2 if lance_hit else 0.9)
		if braced:
			# the spear wall bites back: the horse is stopped dead, the rider takes the point
			var back := c.bonus_vs_cav * 1.6 * sp + 6.0
			if c.anim == &"Brace":
				back *= 1.6
			Game.sim.damage(s, back, c, -fwd, &"pierce")
			dmg *= 0.5
			av.speed *= 0.15
			av.gait = mini(av.gait, 1)
			av.stunned = 0.5
			av.rear()
			Game.fx.shake(av.pos, 1.0)
			av.punch(1.0)
		Game.sim.damage(c, dmg, s, fwd, kind)
		if not c.alive:
			av.on_kill(c, "rode down" if kind == &"trample" else "lanced")
		# throw infantry (and their neighbours) out of the way
		if not c.is_mounted():
			Game.sim.impulse(c.pos - fwd * 0.4, 1.4, av.speed * (0.85 if not braced else 0.3), 2.0, s.faction, &"trample")
		charge_hits += 1
		var loss := clampf(c.mass / maxf(80.0, s.mass) * 1.6, 0.08, 0.45)
		av.speed *= 1.0 - loss
		if av.speed < md.trot * 0.8:
			av.gait = mini(av.gait, 2)
		Game.fx.dust(hit_pos, 1.4, 0.8)
		av.hitstop(0.05 + 0.04 * sp, 0.12)
		Game.fx.shake(hit_pos, 0.4 + 0.5 * sp)
		av.punch(0.5 + 0.5 * sp)
		av.hit_marker(not c.alive)
		if Game.time - _charge_sfx_t > 2.0:
			_charge_sfx_t = Game.time
			Game.audio.play(&"charge_impact", hit_pos)
		if av.speed < md.trot:
			break


func _crash(av: Node, at: Vector3) -> void:
	if Game.time - _crash_t < 1.0:
		return
	_crash_t = Game.time
	var s: Soldier = av.soldier
	var hurt := absf(av.speed) * 1.6
	av.speed = 0.0
	av.gait = 0
	av.stunned = 0.8
	av.rear()
	Game.sim.damage(s, hurt, null, -s.forward(), &"crush")
	Game.fx.shake(at, 0.9)
	Game.fx.dust(at, 2.0, 1.0)
	av.punch(1.0)


# ---------------------------------------------------------------------------
# Collision helpers
# ---------------------------------------------------------------------------
func _water_guard(p: Vector3, delta: Vector3) -> Vector3:
	var q := p + delta
	if Game.terrain.water_depth(q.x, q.z) > 1.35 and Game.terrain.water_depth(q.x, q.z) > Game.terrain.water_depth(p.x, p.z):
		return Vector3.ZERO
	return delta


func _building_slide(av: Node, p: Vector3, delta: Vector3, shape: SphereShape3D, h: float) -> Vector3:
	if delta.length_squared() < 0.000001:
		return delta
	var world: World3D = av.get_world_3d()
	if world == null:
		return delta
	var space := world.direct_space_state
	if space == null:
		return delta
	_q.shape = shape
	var start := p + Vector3.UP * (h + shape.radius * 0.5)
	_q.transform = Transform3D(Basis.IDENTITY, start)
	_q.motion = delta
	var r := space.cast_motion(_q)
	if r.size() < 2 or r[0] >= 1.0:
		return delta
	if r[0] <= 0.0 and r[1] <= 0.0:
		return delta    # already overlapping (spawned inside): let him walk out
	var safe: Vector3 = delta * maxf(0.0, r[0] - 0.02)
	_q.transform = Transform3D(Basis.IDENTITY, start + delta * r[1])
	_q.motion = Vector3.ZERO
	var info := space.get_rest_info(_q)
	if info.is_empty():
		return safe
	var nrm: Vector3 = info.get("normal", Vector3.ZERO)
	nrm.y = 0.0
	if nrm.length() < 0.01:
		return safe
	nrm = nrm.normalized()
	var rest := delta - safe
	var slide := rest - nrm * rest.dot(nrm)
	_q.transform = Transform3D(Basis.IDENTITY, start + safe)
	_q.motion = slide
	var r2 := space.cast_motion(_q)
	if r2.size() >= 2 and r2[0] < 1.0:
		slide *= maxf(0.0, r2[0] - 0.02)
	return safe + slide


## Keep out of other men: enemies are solid, friends are shoved aside.
func _soldier_push(av: Node, np: Vector3, radius: float, mounted: bool) -> Vector3:
	var s: Soldier = av.soldier
	var out := np
	for c: Soldier in Game.sim.query(np, radius + 1.2):
		if c == s or not c.alive:
			continue
		var d := Vector2(out.x - c.pos.x, out.z - c.pos.z)
		var min_d := radius + c.radius
		var l := d.length()
		if l >= min_d or l < 0.0001:
			continue
		var nrm := d / l
		var pen := min_d - l
		var friend := not Game.enemies(c.faction, s.faction)
		var share := 1.0
		if friend and not c.is_mounted():
			share = 0.25 if mounted else 0.55
			var push := Vector3(-nrm.x, 0, -nrm.y) * (1.5 if mounted else 0.8)
			if c.knock.length_squared() < 4.0:
				c.knock += push
		elif mounted and not c.is_mounted():
			share = 0.6
		out.x += nrm.x * pen * share
		out.z += nrm.y * pen * share
		# lose speed pushing into a body
		var v2 := Vector2(av.vel.x, av.vel.z)
		var into := -v2.dot(nrm)
		if into > 0.0 and not mounted:
			av.vel.x += nrm.x * into * share
			av.vel.z += nrm.y * into * share
		elif mounted and into > 0.0 and not friend:
			av.speed *= 0.985
	return out
