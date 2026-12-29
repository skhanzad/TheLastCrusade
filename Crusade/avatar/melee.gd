extends RefCounted
## Mount & Blade style melee for the embodied soldier.
## Attack direction comes from the mouse movement just before LMB (up = overhead,
## left/right = swing from that side, down = thrust). Hold LMB to wind up (power), release
## to strike. The swing sweeps an arc in front of (or beside, when mounted) the body and
## hits the first enemy it crosses through Game.sim.damage. RMB holds a guard.

const Weapons = preload("res://avatar/weapons.gd")
const Poses = preload("res://avatar/poses.gd")

enum { READY, WINDUP, STRIKE, RECOVER, BLOCK, STAGGER, DEFLECT }
const STATE_NAMES := ["ready", "windup", "strike", "recover", "block", "stagger", "deflect"]

## Foot clips per direction (overhead, left, right, thrust); procedural twist adds the side.
## Attack1 = forehand cut from the right, Attack2 = backhand from the left, Attack3 = overhead.
const FOOT_CLIPS := [&"Attack3", &"Attack2", &"Attack1", &"Thrust"]
## Older rigs without the overhead/thrust clips use the nearest swing.
const CLIP_FALLBACK := {&"Attack3": &"Attack1", &"Thrust": &"Attack2", &"Attack2": &"Attack1"}

var state := READY
var t := 0.0
var dir := Weapons.RIGHT
var power := 0.0
var queued := false
var last_dir := Weapons.LEFT
var hits_this_swing := 0
var _hit_uids := {}
var _prev_prog := 0.0
var _recoil := 0.0
var _pose := {}
var _guard_t := 0.0             ## phase of the looping Guard clip while ready
var swings := 0
var landed := 0
var blocked_by_enemy := 0


func reset() -> void:
	state = READY
	t = 0.0
	queued = false
	_recoil = 0.0
	_pose = {}


func is_busy() -> bool:
	return state != READY and state != BLOCK


func is_blocking() -> bool:
	return state == BLOCK


func windup_frac(w: Dictionary) -> float:
	return clampf(t / float(w.windup), 0.0, 1.0) if state == WINDUP else 0.0


# ---------------------------------------------------------------------------
func update(av: Node, dt: float) -> void:
	var s: Soldier = av.soldier
	var w: Dictionary = av.weapon
	t += dt
	_recoil = maxf(0.0, _recoil - dt)
	var tired := s.stamina < 0.08
	var wind_t: float = float(w.windup) * (1.35 if tired else 1.0)
	match state:
		READY:
			if av.in_attack_edge and av.stunned <= 0.0:
				_start_windup(av, w)
			elif av.in_block and av.stunned <= 0.0:
				_go(BLOCK)
		WINDUP:
			if av.in_block and not av.in_attack:
				_go(BLOCK)    # feint into a guard
			elif not av.in_attack and t >= 0.12:
				power = clampf(t / wind_t, 0.3, 1.0)
				if t > wind_t * 1.6:
					power = minf(1.1, power + 0.1)
				s.stamina = maxf(0.0, s.stamina - 0.03 - 0.04 * power)
				_hit_uids.clear()
				hits_this_swing = 0
				_prev_prog = 0.0
				swings += 1
				_go(STRIKE)
			elif t > wind_t:
				s.stamina = maxf(0.0, s.stamina - 0.05 * dt)
		STRIKE:
			var st: float = float(w.strike) * (1.2 if tired else 1.0)
			var prog := clampf(t / st, 0.0, 1.0)
			_sweep(av, w, _prev_prog, prog)
			_prev_prog = prog
			if av.in_attack_edge:
				queued = true
			if prog >= 1.0:
				_go(RECOVER)
		RECOVER:
			if av.in_attack_edge:
				queued = true
			if t >= float(w.recover) * (1.0 if hits_this_swing == 0 else 0.8):
				_go(READY)
				if queued or av.in_attack:
					queued = false
					if av.in_attack:
						_start_windup(av, w)
		BLOCK:
			if not av.in_block:
				_go(READY)
			elif av.in_attack_edge and t > 0.15:
				_start_windup(av, w)
			else:
				s.stamina = maxf(0.0, s.stamina - 0.012 * dt)
		STAGGER:
			if t >= 0.38:
				_go(READY)
		DEFLECT:
			if t >= 0.42:
				_go(READY)
	# guard flags for the sim (incoming blows inside the arc are blocked)
	var blocking := state == BLOCK and _recoil < 0.25
	s.user["avatar.blocking"] = blocking
	s.user["avatar.block_yaw"] = av.body_yaw + (av.twist_now if av.soldier.is_mounted() else 0.0)
	s.user["avatar.block_arc"] = deg_to_rad(85.0 if w.get("shield", false) else 55.0)


func _go(st: int) -> void:
	state = st
	t = 0.0


func _start_windup(av: Node, w: Dictionary) -> void:
	var s: Soldier = av.soldier
	dir = av.attack_dir_from_mouse(w)
	if dir == last_dir and dir in [Weapons.LEFT, Weapons.RIGHT] and not av.mouse_dir_explicit:
		dir = Weapons.RIGHT if dir == Weapons.LEFT else Weapons.LEFT
	last_dir = dir
	s.stamina = maxf(0.0, s.stamina - (0.05 if w.pose == &"two_hand" else 0.035))
	_go(WINDUP)


## Taking a blow: wind-ups are broken, late strikes go through (commitment).
func on_hit(av: Node, dmg: float) -> void:
	if dmg < 3.0:
		return
	if state == WINDUP or (state == STRIKE and _prev_prog < 0.5) or state == READY or state == RECOVER:
		_go(STAGGER)
	elif state == BLOCK:
		_recoil = 0.3


## Our guard caught a blow.
func on_blocked(av: Node) -> void:
	var s: Soldier = av.soldier
	_recoil = 0.22
	if s.stamina <= 0.03 and state == BLOCK:
		_go(STAGGER)          # guard broken
		av.stunned = 0.6


# ---------------------------------------------------------------------------
# Hit sweep
# ---------------------------------------------------------------------------
## Sector of the swing in body-local angles (deg, + = left), swept from a0 to a1.
func _sector(w: Dictionary, mounted: bool) -> Vector2:
	var arc: float = w.arc
	if mounted:
		match dir:
			Weapons.LEFT: return Vector2(10.0, 150.0)
			Weapons.RIGHT: return Vector2(-10.0, -150.0)
			Weapons.OVERHEAD: return Vector2(-55.0, 15.0)
			_: return Vector2(-14.0, 14.0)
	match dir:
		Weapons.RIGHT: return Vector2(-arc, arc * 0.7)
		Weapons.LEFT: return Vector2(arc, -arc * 0.7)
		Weapons.OVERHEAD: return Vector2(-24.0, 24.0)
		_: return Vector2(-13.0, 13.0)


func _sweep(av: Node, w: Dictionary, p0: float, p1: float) -> void:
	var s: Soldier = av.soldier
	var mounted := s.is_mounted()
	var max_hits := 2 if float(w.cleave) > 0.0 and dir in [Weapons.LEFT, Weapons.RIGHT] else 1
	if hits_this_swing >= max_hits:
		return
	# the blade is "live" between 35% and 100% of the strike (impact ~80%)
	const W0 := 0.35
	if p1 < W0:
		return
	var sec := _sector(w, mounted)
	var horizontal := dir in [Weapons.LEFT, Weapons.RIGHT]
	var a_prev := lerpf(sec.x, sec.y, clampf((p0 - W0) / (1.0 - W0), 0.0, 1.0))
	var a_now := lerpf(sec.x, sec.y, clampf((p1 - W0) / (1.0 - W0), 0.0, 1.0))
	if not horizontal:
		# overhead / thrust resolve once as the blow lands, over the whole narrow sector
		if not (p0 < 0.78 and p1 >= 0.78):
			return
		a_prev = sec.x
		a_now = sec.y
	var lo := minf(a_prev, a_now) - 6.0
	var hi := maxf(a_prev, a_now) + 6.0
	var reach: float = w.reach + (0.25 if dir == Weapons.THRUST else 0.0) + (0.7 if mounted else 0.0)
	var yaw: float = av.body_yaw
	var inv := Basis(Vector3.UP, yaw).inverse()
	var cands: Array = []
	for c: Soldier in Game.sim.query(av.pos, reach + 1.2):
		if c == s or not c.alive or _hit_uids.has(c.uid):
			continue
		if not Game.enemies(c.faction, s.faction):
			continue
		var rel: Vector3 = c.pos - av.pos
		rel.y = 0.0
		var dist: float = rel.length() - c.radius
		if dist > reach:
			continue
		var loc: Vector3 = inv * rel
		var ang := rad_to_deg(atan2(loc.x, loc.z))
		if dist < 0.35:
			ang = clampf(ang, lo, hi)   # point blank: anything touching us is in the arc
		if ang < lo or ang > hi:
			continue
		# sweep order: the side the blade comes from first
		var order := absf(ang - sec.x)
		cands.append([order, c, ang])
	if cands.is_empty():
		return
	cands.sort_custom(func(a: Array, b: Array) -> bool: return a[0] < b[0])
	for e in cands:
		if hits_this_swing >= max_hits:
			break
		_strike(av, w, e[1], e[2], hits_this_swing)
		hits_this_swing += 1
		_hit_uids[(e[1] as Soldier).uid] = true
		if state != STRIKE:
			break   # deflected


func _strike(av: Node, w: Dictionary, c: Soldier, ang_deg: float, nth: int) -> void:
	var s: Soldier = av.soldier
	var yaw: float = av.body_yaw
	var b := Basis(Vector3.UP, yaw)
	var a := deg_to_rad(ang_deg)
	var blow_dir: Vector3
	match dir:
		Weapons.RIGHT: blow_dir = b * Vector3(cos(a), 0, -sin(a))
		Weapons.LEFT: blow_dir = b * Vector3(-cos(a), 0, sin(a))
		Weapons.OVERHEAD: blow_dir = (b * Vector3(0, 0, 1)) * 0.6 + Vector3.DOWN * 0.8
		_: blow_dir = b * Vector3(sin(a), 0, cos(a))
	blow_dir = blow_dir.normalized()
	var kinds: Array = w.kinds
	var kind: StringName = kinds[dir]
	var contact := c.pos + Vector3.UP * (1.55 if dir == Weapons.OVERHEAD else 1.2)
	if c.is_mounted():
		contact.y += 0.8
	# relative speed bonus (charging into a swing hurts)
	var rel: Vector3 = c.pos - av.pos
	rel.y = 0.0
	var vel_me: Vector3 = av.vel
	var closing := maxf(0.0, (vel_me - c.vel).dot(rel.normalized()))
	var speed_mul := 1.0 + closing / (4.0 if s.is_mounted() else 6.0)
	var dir_mul := [1.15, 1.0, 1.0, 0.95][dir] as float
	if dir == Weapons.THRUST and w.get("thrust_bias", false):
		dir_mul = 1.15
	var dmg: float = float(w.dmg) * dir_mul * (0.55 + 0.6 * power) * (0.8 + s.attack / 35.0) * speed_mul
	if nth > 0:
		dmg *= float(w.cleave)
	# --- does he parry / take it on the shield? ---
	if nth == 0 and _ai_blocks(c, s, rel):
		blocked_by_enemy += 1
		Game.blocked.emit(c, s, contact)
		# the parry that meets this blow (a forehand from our right arrives on his left)
		var pc: StringName = &"Block"
		if Game.crowd and Game.crowd.has_method(&"parry_clip"):
			pc = Game.crowd.call(&"parry_clip", c.model, [&"Attack3", &"Attack2", &"Attack1", &"Thrust"][dir])
		c.play(pc, 1.3, true)
		c.anim_t0 -= 0.12   # already rising: the guard meets the blade now
		if &"lock_until" in c:
			c.set(&"lock_until", maxf(float(c.get(&"lock_until")), Game.time + 0.4))
		var crush: float = w.get("crush", 0.0)
		if crush > 0.0 and power >= 0.85:
			Game.sim.damage(c, dmg * crush, s, blow_dir, kind)
			shove(c, Vector3(blow_dir.x, 0, blow_dir.z) * 1.5 * (80.0 / c.mass))
		_go(DEFLECT)
		s.stamina = maxf(0.0, s.stamina - 0.04)
		av.hitstop(0.05, 0.2)
		Game.fx.shake(contact, 0.2)
		av.punch(0.35)
		return
	landed += 1
	Game.sim.damage(c, dmg, s, blow_dir, kind)
	var killed := not c.alive
	var push := (1.2 + 2.8 * power) * (80.0 / maxf(40.0, c.mass)) * (1.6 if killed else 1.0)
	shove(c, Vector3(blow_dir.x, 0.0, blow_dir.z).normalized() * push + Vector3.UP * (0.8 if killed and power > 0.8 else 0.0))
	if killed:
		var how := "cut down"
		if Game.setup and Game.setup.gore and power >= 0.6 and kind in [&"chop", &"blade"]:
			var roll := randf()
			if dir == Weapons.OVERHEAD and roll < 0.55:
				if Game.fx.dismember(c, Soldier.GORE_HEAD, blow_dir):
					how = "split the skull of"
			elif dir in [Weapons.LEFT, Weapons.RIGHT]:
				if roll < 0.4:
					if Game.fx.dismember(c, Soldier.GORE_HEAD, blow_dir):
						how = "beheaded"
				elif roll < 0.6:
					var arm := Soldier.GORE_ARM_R if dir == Weapons.RIGHT else Soldier.GORE_ARM_L
					if Game.fx.dismember(c, arm, blow_dir):
						how = "hewed the arm from"
		elif kind == &"pierce":
			how = "ran through"
		elif kind == &"blunt":
			how = "clubbed down"
		av.on_kill(c, how)
	av.hitstop(0.06 + 0.05 * power + (0.04 if killed else 0.0), 0.06)
	Game.fx.shake(contact, 0.25 + 0.35 * power + (0.15 if killed else 0.0))
	av.punch(0.4 + 0.5 * power)
	av.hit_marker(killed)


## Knockback through the sim when it offers knock() (stagger, airborne, corpse flight),
## else straight into Soldier.knock.
static func shove(c: Soldier, v: Vector3) -> void:
	if Game.sim.has_method(&"knock"):
		Game.sim.call(&"knock", c, v)
	else:
		c.knock += v


## Chance that an AI soldier blocks the avatar's blow.
func _ai_blocks(c: Soldier, s: Soldier, rel: Vector3) -> bool:
	if c.state == Soldier.State.ROUT or c.airborne:
		return false
	var facing := c.forward().dot(-rel.normalized())
	if facing < 0.25:
		return false      # flank or back: no guard
	var chance := c.defense / (c.defense + 14.0) * 0.62 + c.shield * 0.28
	chance *= 1.0 - power * 0.35
	if (c.anim in Defs.STRIKE_CLIPS or c.anim == &"RideAttack") and c.anim_time() < 0.6:
		chance *= 0.3     # caught mid-swing
	if c.target != null and c.target != s:
		chance *= 0.45    # busy with someone else
	if dir == Weapons.THRUST:
		chance *= 0.85
	chance *= clampf(facing * 1.3, 0.0, 1.0)
	return randf() < chance


# ---------------------------------------------------------------------------
# Animation output
# ---------------------------------------------------------------------------
## Upper-body clip, its time and the layer weight for the rig; procedural arm pose.
func drive_rig(av: Node, rig: Node, dt: float) -> void:
	var s: Soldier = av.soldier
	var w: Dictionary = av.weapon
	var mounted := s.is_mounted()
	var clip: StringName = &""
	var ct := 0.0
	var cw := 0.0
	var atk: StringName = &"RideAttack" if mounted and rig.has(&"RideAttack") else FOOT_CLIPS[dir]
	while not rig.has(atk) and CLIP_FALLBACK.has(atk):
		atk = CLIP_FALLBACK[atk]
	var L: float = rig.length(atk)
	var imp: float = rig.event_time(atk, "impact", 0.45)
	match state:
		WINDUP:
			clip = atk
			ct = L * imp * 0.55 * _ease_out(clampf(t / float(w.windup), 0.0, 1.0))
			cw = 1.0
		STRIKE:
			clip = atk
			ct = L * imp * lerpf(0.55, 1.0, clampf(t / float(w.strike), 0.0, 1.0))
			cw = 1.0
		RECOVER:
			clip = atk
			ct = L * lerpf(imp, 0.95, clampf(t / float(w.recover), 0.0, 1.0))
			cw = 1.0 - clampf((t / float(w.recover) - 0.7) / 0.3, 0.0, 1.0)
			if not mounted and not av.couched and av.combat_stance() and rig.has(&"Guard"):
				cw = 1.0    # the strike ends on the guard pose: hand straight over to Guard (no arm dip)
		BLOCK:
			clip = &"Block"
			ct = minf(t * 1.6, rig.length(&"Block") * 0.95)
			cw = 1.0
		STAGGER, DEFLECT:
			clip = &"Hit"
			ct = t
			cw = 1.0 - clampf((t - 0.3) / 0.12, 0.0, 1.0)
		READY:
			# weapon up and ready while fighting: the looping Guard clip on the upper body
			_guard_t += dt
			if not mounted and not av.couched and av.combat_stance() and rig.has(&"Guard"):
				clip = &"Guard"
				ct = fmod(_guard_t, maxf(0.1, rig.length(&"Guard")))
				cw = 1.0
	rig.upper_clip = clip
	rig.upper_t = ct
	rig.upper_w = cw
	# procedural: full arm pose when the clip is missing, torso twist always
	var fam := Poses.family(w.pose)
	var guard: Dictionary = fam.guard
	var target: Dictionary
	var stance: bool = av.combat_stance()
	match state:
		WINDUP:
			target = Poses.mix(guard, fam.windup[dir], _ease_out(clampf(t / float(w.windup), 0.0, 1.0)), guard)
		STRIKE:
			target = Poses.mix(fam.windup[dir], fam.strike[dir], _ease_in(clampf(t / float(w.strike), 0.0, 1.0)), guard)
		RECOVER:
			target = Poses.mix(fam.strike[dir], guard, clampf(t / float(w.recover), 0.0, 1.0), guard)
		BLOCK:
			target = fam.block
		STAGGER, DEFLECT:
			var j := sin(clampf(t / 0.38, 0.0, 1.0) * PI)
			target = Poses.mix(guard, {"tw": -25.0 * j, "bd": -14.0 * j}, 0.5, guard)
		_:
			if av.couched and fam.has("couch"):
				target = fam.couch
			elif stance:
				target = guard
			else:
				target = fam.idle
	var k := 1.0 - exp(-dt * (30.0 if state == STRIKE else 16.0))
	if _pose.is_empty():
		_pose = target
	else:
		_pose = Poses.mix(_pose, target, k, guard)
	var has_clip: bool = clip != &"" and rig.has(clip)
	var proc_arms: bool = not has_clip and not (state == READY and target.is_empty())
	if state == READY and not stance and not av.couched and fam.idle.is_empty():
		proc_arms = false
	if mounted and state == READY and not av.couched and not rig.has(&"Ride"):
		proc_arms = proc_arms or stance
	av.proc_arm_w = move_toward(av.proc_arm_w, 1.0 if proc_arms else 0.0, dt * 8.0)
	av.proc_pose = _pose
	var tw := deg_to_rad(float(_pose.get("tw", 0.0)))
	var bd := deg_to_rad(float(_pose.get("bd", 0.0)))
	if has_clip:
		tw *= 0.5
		bd *= 0.4
	av.twist_attack = tw
	av.bend_attack = bd


static func _ease_out(x: float) -> float:
	return 1.0 - (1.0 - x) * (1.0 - x)


static func _ease_in(x: float) -> float:
	return x * x * x
