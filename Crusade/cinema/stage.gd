extends Node
## Stage manager for the cinema: named actors (regiments, buildings, points), position specs
## resolved against the live battle, and the scripted actions shot lists use.
## Everything goes through the public module APIs (SimApi, EconomyApi, FxApi, AudioApi, TerrainApi)
## and the shared data classes. Read-only peeks at module extras are guarded with has_method/get.
##
## Position spec (P), used by actions and cameras:
##   Vector3(x, agl, z)                  world x/z, y = metres above the ground (or water surface)
##   {"abs": Vector3}                     absolute world position
##   [anchor, Vector3(right, up, fwd)]    offset in the anchor's frame; up is above the ground at the
##                                        result (above the anchor's base for bld: anchors)
##   [anchor, Vector3, "abs"]             up is relative to the anchor's own height
## Anchors: "reg:NAME" (centre, facing), "lead:NAME" (leader or first man), "front:NAME" (front-centre
##   man), "sol:NAME:K" (K-th man), "eng:NAME" (its siege engine), "bld:NAME", "pt:NAME", "cam",
##   "wader:NAME" (the wading bird nearest point NAME, followed in flight; yaw faces the sun),
##   "tgt" (current camera look target).

var regs := {}                 ## name -> Regiment
var blds := {}                 ## name -> Building
var points := {}               ## name -> {"pos": Vector3, "yaw": float}
var groups := {}               ## name -> Array of regiment names
var events := {}               ## event key -> Array of {"frame": int, "t": float, "pos": Vector3}
var cam: Camera3D
var scenery: Node3D
var rng := RandomNumberGenerator.new()
var _last := {}                ## anchor -> last good [pos, yaw] (dead regiments keep their place)
var _pick := {}                ## cached soldier picks per anchor key
var _scenes := {}
var _volleys: Array = []       ## pending staggered shots {t, from, to, faction, kind, fire, dmg, shooter}


func _init() -> void:
	rng.seed = 1187
	name = "Stage"
	process_priority = -12      ## before the sim consumes its projectiles this frame


func setup() -> void:
	scenery = Node3D.new()
	scenery.name = "CinemaScenery"
	add_child(scenery)
	Game.charge_impact.connect(func(r: Regiment, p: Vector3, _s: float) -> void: _event("charge", _name_of(r), p))
	Game.engine_fired.connect(func(e: SiegeEngine) -> void: _event("fired", _name_of(e.crew), e.pos))
	Game.building_destroyed.connect(func(b: Building) -> void: _event("destroyed", _bname(b), b.pos))
	Game.building_stage_changed.connect(func(b: Building, st: int) -> void: _event("stage%d" % st, _bname(b), b.pos))
	Game.projectile_impact.connect(_on_impact)
	Game.regiment_routing.connect(func(r: Regiment) -> void: _event("rout", _name_of(r), r.center))


# =============================================================================
# events (the director syncs shots on them)
# =============================================================================
func _event(kind: String, who: String, p: Vector3) -> void:
	for key in [kind, kind + ":" + who]:
		if not events.has(key):
			events[key] = []
		events[key].append({"frame": Engine.get_process_frames(), "t": Game.time, "pos": p})


func _on_impact(kind: StringName, p: Vector3, _r: float, _f: int, _surf: StringName) -> void:
	_event("impact_" + String(kind), "", p)
	for n in blds:
		var b: Building = blds[n]
		if b and b.contains(p, 6.0):
			_event("hit_" + String(kind), n, p)


## Number of times the event happened so far (director snapshots this before waiting).
func event_count(key: String) -> int:
	return (events.get(key, []) as Array).size()


func _name_of(r: Regiment) -> String:
	for n in regs:
		if regs[n] == r:
			return n
	return ""


func _bname(b: Building) -> String:
	for n in blds:
		if blds[n] == b:
			return n
	return ""


# =============================================================================
# anchors and position specs
# =============================================================================
func ground_y(x: float, z: float) -> float:
	var h := Game.terrain.height(x, z)
	if Game.terrain.has_method("water_surface"):
		var w: float = Game.terrain.water_surface(x, z)
		if w > h:
			h = w
	return h


## Unit vector toward the sun (world light), or a default dawn east.
func sun_dir() -> Vector3:
	var sun: DirectionalLight3D = Game.terrain.sun if Game.terrain else null
	if sun and sun.is_inside_tree():
		return sun.global_basis.z.normalized()
	return Vector3(1, 0.2, 0).normalized()


func reg(n: String) -> Regiment:
	return regs.get(n, null)


func anchor(a: String) -> Array:
	## [pos, yaw] of an anchor, or the last known one.
	var parts := a.split(":")
	var kind := parts[0]
	var key := parts[1] if parts.size() > 1 else ""
	var out: Array = []
	match kind:
		"reg":
			var r := reg(key)
			if r and r.alive_count() > 0:
				out = [r.center, r.facing]
		"lead", "front", "sol":
			var s := soldier_of(a)
			if s:
				out = [s.pos, s.yaw]
		"eng":
			var r := reg(key)
			if r and r.siege_engine:
				out = [r.siege_engine.pos, r.siege_engine.yaw]
		"bld":
			var b: Building = blds.get(key, null)
			if b:
				out = [b.pos, b.yaw]
		"pt":
			if points.has(key):
				out = [points[key].pos, points[key].yaw]
		"cam":
			if cam:
				out = [cam.global_position, cam.global_rotation.y + PI]
		"wader":
			out = wader_anchor(key)
	if out.is_empty():
		return _last.get(a, [Vector3.ZERO, 0.0])
	_last[a] = out
	return out


func soldier_of(a: String) -> Soldier:
	var cached: Soldier = _pick.get(a, null)
	if cached and cached.alive:
		return cached
	var parts := a.split(":")
	var r := reg(parts[1]) if parts.size() > 1 else null
	if r == null:
		return cached
	var alive := r.alive_soldiers()
	if alive.is_empty():
		return cached
	var s: Soldier = null
	match parts[0]:
		"lead":
			s = r.leader if r.leader and r.leader.alive else alive[0]
		"sol":
			s = alive[clampi(int(parts[2]) if parts.size() > 2 else 0, 0, alive.size() - 1)]
		"front":
			var fwd := Vector3(sin(r.facing), 0, cos(r.facing))
			var right := Vector3(-cos(r.facing), 0, sin(r.facing))
			var best := -INF
			var side := float(parts[2]) if parts.size() > 2 else 0.0
			for o in alive:
				var d := o.pos - r.center
				var sc := d.dot(fwd) - absf(d.dot(right) - side) * 0.6
				if sc > best:
					best = sc
					s = o
	_pick[a] = s
	return s


func reset_picks() -> void:
	_pick.clear()


var _wader_lock := {}          ## point name -> [wader index, open-view yaw]


func _waders() -> Array:
	return Game.terrain.waders() if Game.terrain else []


## Live position of a wading bird, following its flight arc (same curve as world/life/wildlife.gd).
func wader_pos(w: Dictionary) -> Vector3:
	var p0: Vector3 = w.get("pos", Vector3.ZERO)
	if not bool(w.get("fly", false)):
		return p0
	var a: Vector3 = w.get("from", p0)
	var b: Vector3 = w.get("to", p0)
	var f := clampf(float(w.get("t", 0.0)) / maxf(float(w.get("dur", 1.0)), 0.01), 0.0, 1.0)
	var p := a.lerp(b, f)
	p.y = maxf(lerpf(a.y, b.y, f) + sin(f * PI) * 14.0, ground_y(p.x, p.z) + 1.0)
	return p


## "wader:NAME": the standing bird nearest point NAME, locked on first use (it stays the same bird
## when it flies off); yaw faces the sun's azimuth, so a camera at -fwd sees it against the light.
func wader_anchor(key: String) -> Array:
	var arr := _waders()
	if arr.is_empty():
		return []
	if not _wader_lock.has(key):
		var p: Vector3 = points[key].pos if points.has(key) else Vector3.ZERO
		var bd := INF
		for i in arr.size():
			var w = arr[i]
			if not (w is Dictionary) or not w.has("pos") or bool(w.get("fly", false)):
				continue
			var q: Vector3 = w.pos
			var dist := Vector2(q.x - p.x, q.z - p.z).length()
			if dist < bd:
				bd = dist
				var sd := sun_dir()
				_wader_lock[key] = [i, atan2(sd.x, sd.z)]
		if not _wader_lock.has(key):
			return []
		print("CINEMA wader %s: #%d at %s" % [key, _wader_lock[key][0], arr[_wader_lock[key][0]].pos])
	var lk: Array = _wader_lock[key]
	if int(lk[0]) >= arr.size():
		return []
	return [wader_pos(arr[int(lk[0])]), float(lk[1])]


func pos(spec, extra := Vector3.ZERO) -> Vector3:
	var p := Vector3.ZERO
	if spec is Vector3:
		var v: Vector3 = spec + extra
		p = Vector3(v.x, ground_y(v.x, v.z) + v.y, v.z)
	elif spec is Dictionary and spec.has("abs"):
		p = spec.abs + extra
	elif spec is Array and spec.size() >= 1:
		var an := anchor(String(spec[0]))
		var base: Vector3 = an[0]
		var yaw: float = an[1]
		var off: Vector3 = (spec[1] if spec.size() > 1 else Vector3.ZERO) + extra
		var fwd := Vector3(sin(yaw), 0, cos(yaw))
		var right := Vector3(-cos(yaw), 0, sin(yaw))
		p = base + right * off.x + fwd * off.z
		var rel_base: bool = (spec.size() > 2 and String(spec[2]) == "abs") or String(spec[0]).begins_with("bld:")
		p.y = (base.y if rel_base else ground_y(p.x, p.z)) + off.y
	elif spec is String:
		p = anchor(spec)[0] + extra
	return p


func yaw_of(spec) -> float:
	if spec is Array and spec.size() >= 1:
		return anchor(String(spec[0]))[1]
	if spec is String:
		return anchor(spec)[1]
	return 0.0


func face(from: Vector3, spec) -> float:
	## yaw from a position to a target spec, or a yaw in degrees given as a float
	if spec is float or spec is int:
		return deg_to_rad(float(spec))
	var t := pos(spec)
	return atan2(t.x - from.x, t.z - from.z)


# =============================================================================
# actions
# =============================================================================
func run_action(a: Dictionary) -> void:
	var what := String(a.get("do", ""))
	match what:
		"point":
			var p := pos(_w(a))
			points[String(a.name)] = {"pos": p, "yaw": face(p, a.get("face", 0.0))}
		"find":
			_find(a)
		"sunward":
			# a point `dist` metres from `from` toward (or away from, dist < 0) the sun's azimuth
			var from := pos(a.get("from", Vector3.ZERO))
			var sd := sun_dir()
			var hd := Vector3(sd.x, 0, sd.z).normalized()
			var p := from + hd * float(a.get("dist", 500.0))
			p.y = Game.terrain.height(p.x, p.z) + float(a.get("agl", 0.0))
			points[String(a.name)] = {"pos": p, "yaw": atan2(hd.x, hd.z)}
		"reg":
			_spawn(a)
		"army":
			_army(a)
		"move":
			var list := _regs(a.regs)
			if list.is_empty():
				return
			var to := pos(a.to)
			var yaw := face(to, a.face) if a.has("face") else face(list[0].center, a.to)
			Game.sim.order_move(list, to, yaw, float(a.get("width", -1.0)), bool(a.get("run", false)))
		"attack":
			var t := reg(String(a.target))
			if t:
				Game.sim.order_attack(_regs(a.regs), t, bool(a.get("run", true)))
		"attack_bld":
			var b: Building = blds.get(String(a.target), null)
			if b and b.alive:
				Game.sim.order_attack_building(_regs(a.regs), b)
		"ai":
			var list := _regs(a.regs)
			if not list.is_empty():
				Game.sim.ai_command(list[0].faction, list, StringName(a.get("goal", "attack")), pos(_w(a)))
		"halt":
			Game.sim.order_halt(_regs(a.regs))
		"fire_arrows":
			Game.sim.set_fire_arrows(_regs(a.regs), bool(a.get("on", true)))
		"stance":
			for r in _regs(a.regs):
				r.stance = int(a.stance)
				r.fire_at_will = bool(a.get("fire", r.fire_at_will))
		"volley":
			_volley(a)
		"boulder":
			var from := pos(a.from)
			var to := _target_pos(a.to)
			Game.sim.fire_projectile(StringName(a.get("kind", "boulder")), from, to, int(a.get("side", 0)),
				float(a.get("dmg", 450.0)), null, float(a.get("splash", 5.5)), bool(a.get("fire", false)))
		"damage":
			var b: Building = blds.get(String(a.bld), null)
			if b and b.alive:
				Game.economy.damage_building(b, float(a.amount), _target_pos(a.get("where", "bld:" + String(a.bld))),
					StringName(a.get("kind", "crush")), int(a.get("side", 0)))
		"ignite":
			for n in _names(a.bld):
				var b: Building = blds.get(n, null)
				if b and b.alive:
					var hp: float = b.hp
					Game.economy.damage_building(b, float(a.get("amount", 60.0)), b.pos + Vector3.UP * b.height * 0.7, &"fire", int(a.get("side", 0)))
					if bool(a.get("keep_hp", false)) and b.alive:
						b.hp = maxf(b.hp, hp)   # fire set for the look; the scripted collapse decides the end
		"destroy":
			for n in _names(a.bld):
				var b: Building = blds.get(n, null)
				if b and b.alive:
					Game.economy.destroy_building(b)
		"fire":
			var p := pos(_w(a))
			var id := Game.fx.start_fire(p, float(a.get("r", 3.0)), float(a.get("intensity", 1.0)), float(a.get("dur", -1.0)))
			if a.has("ground") and Game.terrain.has_method("burn"):
				Game.terrain.burn(p, float(a.get("r", 3.0)))
			if a.has("name"):
				points["fire_" + String(a.name)] = {"pos": p, "yaw": float(id)}
		"burn":
			Game.terrain.burn(pos(_w(a)), float(a.get("r", 4.0)))
		"ram_hit":
			# a staged ram blow on a building (the sim ram now batters gates itself; this stays for staging):
			# the same public calls the sim makes on a hit
			var b: Building = blds.get(String(a.bld), null)
			if b and b.alive:
				var from := pos(a.get("from", "bld:" + String(a.bld)))
				var hit_at := b.closest_point(from) + Vector3.UP * 1.6
				Game.economy.damage_building(b, float(a.get("dmg", 300.0)), hit_at, &"crush", int(a.get("side", 0)))
				if Game.audio:
					Game.audio.play(&"ram_hit", hit_at, 3.0)
				if Game.fx:
					Game.fx.shake(hit_at, 0.15)
					Game.fx.debris(hit_at, 6, 0.3, &"wood" if b.role() == &"gate" else &"stone", 4.0)
					Game.fx.dust(hit_at, 3.0, 0.6)
				_event("fired", String(a.get("as", "")), hit_at)
		"engine_fire":
			# {regs, where: P}: siege engines loose now at P (SimApi.engine_fire_now; a ram swings)
			var aim := pos(a.where) if a.has("where") else Vector3.INF
			for r in _regs(a.regs):
				var ok: bool = Game.sim.engine_fire_now(r, aim)
				if not ok:
					print("CINEMA engine_fire: %s could not fire" % _name_of(r))
		"clock":
			# {hours}: TerrainApi.set_time_of_day
			Game.terrain.set_time_of_day(float(a.get("hours", 12.0)))
		"probe":
			# debug: print regiments / engines / buildings state
			for nm in a.get("regs", []):
				var r := reg(String(nm))
				if r == null:
					print("PROBE %s: none" % nm)
					continue
				var e: SiegeEngine = r.siege_engine
				var ob: Building = r.order_building
				print("PROBE %s t=%.1f alive=%d center=%s order=%d engaged=%s%s%s" % [nm, Game.time, r.alive_count(), r.center, int(r.order), r.engaged,
					(" eng=%s yaw=%.2f docked=%s deployed=%s alive=%s moving=%s" % [e.pos, e.yaw, e.docked, e.deployed, e.alive,
						int(e.user.get("sim.path_i", 0)) < (e.user.get("sim.path", PackedVector3Array()) as PackedVector3Array).size()]) if e else "",
					(" to %s: %.1f m" % [ob.type, ob.closest_point(e.pos if e else r.center).distance_to(e.pos if e else r.center)]) if ob else ""])
			for nm in a.get("blds", []):
				var b: Building = blds.get(String(nm), null)
				print("PROBE %s: %s" % [nm, ("hp=%.0f alive=%s pos=%s" % [b.hp, b.alive, b.pos]) if b else "none"])
			for ev in a.get("events", []):
				print("PROBE event %s: %d" % [ev, event_count(String(ev))])
			if a.get("clock", false):
				print("PROBE clock: %.3f" % Game.terrain.time_of_day())
		"clear":
			# open a clearing in the vegetation (a pool in the reeds for a long lens); where = P or [P...]
			var wl = _w(a)
			var multi: bool = wl is Array and not wl.is_empty() and not (wl[0] is String or wl[0] is StringName)
			for p in (wl if multi else [wl]):
				Game.terrain.clear_area(pos(p), float(a.get("r", 5.0)))
		"smoke":
			Game.fx.smoke(pos(_w(a)), float(a.get("size", 6.0)), float(a.get("dur", 30.0)))
		"explosion":
			Game.fx.explosion(pos(_w(a)), float(a.get("r", 4.0)), bool(a.get("fire", false)))
		"dust":
			Game.fx.dust(pos(_w(a)), float(a.get("r", 6.0)), float(a.get("amount", 1.0)))
		"debris":
			Game.fx.debris(pos(_w(a)), int(a.get("count", 12)), float(a.get("size", 0.5)), StringName(a.get("mat", "stone")), float(a.get("force", 8.0)))
		"shake":
			Game.fx.shake(pos(_w(a)), float(a.get("strength", 0.5)))
		"sound":
			var at: Vector3 = cam.global_position if (not a.has("where") and cam) else pos(a.get("where", Vector3.ZERO))
			Game.audio.play(StringName(a.bank), at, float(a.get("db", 0.0)), float(a.get("pitch", 1.0)))
		"anim":
			for r in _regs(a.regs):
				for s in r.alive_soldiers():
					if rng.randf() <= float(a.get("share", 1.0)):
						s.play(StringName(a.clip), rng.randf_range(0.9, 1.1), true)
		"citadel":
			_citadel(a)
		"building":
			var p := pos(_w(a))
			var b := Game.economy.place(StringName(a.type), int(a.get("side", 1)), p, face(p, a.get("face", 0.0)), true)
			if b:
				blds[String(a.name)] = b
		"wall":
			var segs := Game.economy.place_wall(StringName(a.type), int(a.get("side", 1)), pos(a.from), pos(a.to), true)
			for i in segs.size():
				blds["%s%d" % [a.name, i]] = segs[i]
		"props":
			_props(a)
		"timescale":
			Game.time_scale = float(a.get("v", 1.0))
		"kill_share":
			# thin a regiment (aftermath dressing): kill a share of its men where they stand
			for r in _regs(a.regs):
				for s in r.alive_soldiers():
					if rng.randf() < float(a.get("share", 0.5)):
						Game.sim.kill(s, null, Vector3(rng.randf_range(-1, 1), 0, rng.randf_range(-1, 1)).normalized(), StringName(a.get("kind", "blade")))
		"remove":
			for r in _regs(a.regs):
				for s in r.soldiers.duplicate():
					Game.sim.remove_soldier(s)
		_:
			push_warning("CINEMA unknown action %s" % what)


## Position of an action: "where", or "at" for untimed (setup/pre) actions.
func _w(a: Dictionary):
	return a.get("where", a.get("at", Vector3.ZERO))


func _names(v) -> Array:
	if v is Array:
		return v
	var s := String(v)
	if s.ends_with("*"):
		var out := []
		var pre := s.trim_suffix("*")
		for n in blds:
			if String(n).begins_with(pre):
				out.append(n)
		return out
	return [s]


func _regs(v) -> Array:
	var out := []
	var names: Array = v if v is Array else [v]
	for n in names:
		var k := String(n)
		if groups.has(k):
			for g in groups[k]:
				var r := reg(String(g))
				if r and r.alive_count() > 0 and not (r in out):
					out.append(r)
		else:
			var r := reg(k)
			if r and (r.alive_count() > 0 or r.siege_engine) and not (r in out):
				out.append(r)
	return out


func _target_pos(spec) -> Vector3:
	if spec is String and String(spec).begins_with("bld:"):
		var b: Building = blds.get(String(spec).substr(4), null)
		if b:
			return b.pos + Vector3.UP * b.height * 0.45
	return pos(spec)


func _spawn(a: Dictionary) -> Regiment:
	var p := pos(_w(a))
	var yaw := face(p, a.get("face", 0.0))
	var r := Game.sim.spawn_regiment(StringName(a.unit), int(a.get("side", 0)), p, yaw, int(a.get("size", -1)))
	if r == null:
		return null
	var n := String(a.get("name", "%s%d" % [a.unit, regs.size()]))
	regs[n] = r
	if a.has("group"):
		var g := String(a.group)
		if not groups.has(g):
			groups[g] = []
		groups[g].append(n)
	if a.has("stance"):
		r.stance = int(a.stance)
	if a.has("fire_at_will"):
		r.fire_at_will = bool(a.fire_at_will)
	return r


## A battle line: {"side", "at", "face", "group", "lines": [{"depth": m, "gap": m, "units": [[unit, count, name?], ...]}]}
## Regiments in a line stand side by side by frontage, centred on at; depth is metres forward (+) / back (-).
func _army(a: Dictionary) -> void:
	var c := pos(_w(a))
	var yaw := face(c, a.face)
	var fwd := Vector3(sin(yaw), 0, cos(yaw))
	var right := Vector3(-cos(yaw), 0, sin(yaw))
	var group := String(a.get("group", "army%d" % int(a.get("side", 0))))
	var k := 0
	for line: Dictionary in a.lines:
		var units: Array = []
		for e in line.units:
			for i in int(e[1]):
				units.append([StringName(e[0]), String(e[2]) + (str(i) if int(e[1]) > 1 else "") if e.size() > 2 else ""])
		var gap := float(line.get("gap", 4.0))
		var widths: Array[float] = []
		var total := 0.0
		for u in units:
			var w := _frontage(u[0], float(a.get("scale", Game.setup.army_scale))) + gap
			widths.append(w)
			total += w
		var x := -total * 0.5 + float(line.get("shift", 0.0))
		for i in units.size():
			var px := x + widths[i] * 0.5
			x += widths[i]
			var p := c + fwd * float(line.get("depth", 0.0)) + right * px
			var jitter := float(line.get("jitter", 0.0))
			if jitter > 0.0:
				p += fwd * rng.randf_range(-jitter, jitter)
			var nm: String = units[i][1] if units[i][1] != "" else "%s_%s%d" % [group, units[i][0], k]
			k += 1
			_spawn({"unit": units[i][0], "side": a.get("side", 0), "at": Vector3(p.x, 0, p.z), "face": rad_to_deg(yaw),
				"name": nm, "group": group, "size": line.get("size", -1)})


func _frontage(unit: StringName, sc: float) -> float:
	var d := Defs.unit(unit)
	if d.get("role", &"") == &"siege":
		return 16.0
	var n := Defs.regiment_size(unit, sc)
	return float(mini(n, int(d.get("files", 10)))) * float(d.get("spacing", 1.25))


## Scripted volley: every living man of the regiments shoots at a spread around a point.
## {"regs", "at": P, "spread": m, "fire": bool, "dmg", "kind", "over": s (stagger)}
func _volley(a: Dictionary) -> void:
	var to_c := _target_pos(_w(a))
	var spread := float(a.get("spread", 10.0))
	var over := float(a.get("over", 0.6))
	for r in _regs(a.regs):
		for s in r.alive_soldiers():
			var d := Vector2(rng.randf_range(-1, 1), rng.randf_range(-1, 1)) * spread
			var to := to_c + Vector3(d.x, 0, d.y)
			to.y = ground_y(to.x, to.z) + (0.0 if a.has("ground") else 1.0)
			_volleys.append({"t": Game.time + rng.randf() * over, "s": s, "to": to,
				"kind": StringName(a.get("kind", "arrow")), "fire": bool(a.get("fire", false)),
				"dmg": float(a.get("dmg", 9.0))})


func _process(_delta: float) -> void:
	if _volleys.is_empty():
		return
	var keep: Array = []
	for v in _volleys:
		if Game.time < float(v.t):
			keep.append(v)
			continue
		var s: Soldier = v.s
		if s == null or not s.alive:
			continue
		var to: Vector3 = v.to
		s.yaw = atan2(to.x - s.pos.x, to.z - s.pos.z)
		s.play(&"RideShoot" if s.is_mounted() else &"Shoot", 1.0, true)
		var from := s.pos + Vector3.UP * (2.4 if s.is_mounted() else 1.5) + s.forward() * 0.4
		Game.sim.fire_projectile(v.kind, from, to, s.faction, float(v.dmg), s, 0.0, bool(v.fire))
	_volleys = keep


## A walled citadel from the culture's fortification kit (military buildings only).
## {"name", "side", "at": P, "face": P|deg, "radius": m, "sides": n, "keep": type, "inner": [[type, Vector3 local, yaw deg, name]]}
## Names: <name>_keep, <name>_t<k> (corner towers, k = 0 at the front-left), <name>_w<k>_<i> wall
## segments of side k (0 = the front side, facing `face`), <name>_gate.
func _citadel(a: Dictionary) -> void:
	var n := String(a.get("name", "cit"))
	var side := int(a.get("side", 1))
	var f := Game.faction(side)
	var cul: Dictionary = f.cdef() if f else Defs.CULTURES[&"sultanate"]
	var c := pos(_w(a))
	var face := face(c, a.get("face", 0.0))
	var R := float(a.get("radius", 46.0))
	var N := int(a.get("sides", 8))
	var tower: StringName = StringName(a.get("tower", cul.get("tower", &"SultanateTower")))
	var wall: StringName = StringName(a.get("wall", cul.get("wall", &"SultanateWall")))
	var gate: StringName = StringName(a.get("gate", cul.get("gate", &"SultanateGate")))
	var corners: Array[Vector3] = []
	for k in N:
		var ang := face + (float(k) - 0.5) * TAU / N
		var p := c + Vector3(sin(ang), 0, cos(ang)) * R
		p.y = Game.terrain.height(p.x, p.z)
		corners.append(p)
	for k in N:
		var ty := face + (float(k) - 0.5) * TAU / N
		var b := Game.economy.place(tower, side, corners[k], ty, true)
		if b:
			blds["%s_t%d" % [n, k]] = b
	for k in N:
		var c0: Vector3 = corners[k]
		var c1: Vector3 = corners[(k + 1) % N]
		var d := c1 - c0
		d.y = 0.0
		var L := d.length()
		var dn := d / L
		var inset := float(a.get("inset", 3.2))
		var from := c0 + dn * inset
		var to := c1 - dn * inset
		var front := k == 0   # side k runs from corner k to k+1 and is centred on face + k * TAU / N
		if front and a.get("gate_on", true):
			var mid := (from + to) * 0.5
			var gw := 6.6
			var gl := mid - dn * gw * 0.5
			var gr := mid + dn * gw * 0.5
			_wall_run(n + "_wf_l", wall, side, from, gl)
			_wall_run(n + "_wf_r", wall, side, gr, to)
			var g := Game.economy.place(gate, side, Vector3(mid.x, Game.terrain.height(mid.x, mid.z), mid.z), atan2(d.x, d.z) + PI * 0.5, true)
			if g:
				blds[n + "_gate"] = g
		else:
			_wall_run("%s_w%d" % [n, k], wall, side, from, to)
	var keep: StringName = StringName(a.get("keep", cul.get("keep", &"EmirsFort")))
	if keep != &"":
		var kb := Game.economy.place(keep, side, c, face, true)
		if kb:
			blds[n + "_keep"] = kb
	for e in a.get("inner", []):
		var off: Vector3 = e[1]
		var fwd := Vector3(sin(face), 0, cos(face))
		var right := Vector3(-cos(face), 0, sin(face))
		var p := c + right * off.x + fwd * off.z
		p.y = Game.terrain.height(p.x, p.z)
		var b := Game.economy.place(StringName(e[0]), side, p, face + deg_to_rad(float(e[2])), true)
		if b:
			blds[String(e[3]) if e.size() > 3 else "%s_in%d" % [n, blds.size()]] = b
	points[n] = {"pos": c, "yaw": face}
	print("CINEMA citadel %s at %s face=%.0f: %d buildings" % [n, c.snapped(Vector3.ONE), rad_to_deg(face), blds.size()])


func _wall_run(prefix: String, type: StringName, side: int, from: Vector3, to: Vector3) -> void:
	var segs := Game.economy.place_wall(type, side, from, to, true)
	for i in segs.size():
		blds["%s_%d" % [prefix, i]] = segs[i]


## Scenery props from assets/props (tents, wagons, banners): {"items": [[prop, P, yaw_deg], ...]}
func _props(a: Dictionary) -> void:
	for it in a.items:
		var path := Defs.prop_path(StringName(it[0]))
		if not ResourceLoader.exists(path):
			continue
		if not _scenes.has(path):
			_scenes[path] = load(path)
		var node: Node3D = (_scenes[path] as PackedScene).instantiate()
		scenery.add_child(node)
		var p := pos(it[1])
		node.global_position = Vector3(p.x, Game.terrain.height(p.x, p.z), p.z)
		node.rotation.y = deg_to_rad(float(it[2])) if it.size() > 2 else rng.randf() * TAU
		if it.size() > 3:
			node.scale = Vector3.ONE * float(it[3])
		Game.terrain.clear_area(p, 2.5)


## Terrain search for a named point: {"name", "near": P, "r": m, "want": "high|low|flat|wet|dry", "step": m}
func _find(a: Dictionary) -> void:
	var c := pos(a.near)
	var r := float(a.get("r", 120.0))
	var step := float(a.get("step", 8.0))
	var want := String(a.get("want", "high"))
	var best := c
	var bs := -INF
	var x := -r
	while x <= r:
		var z := -r
		while z <= r:
			if x * x + z * z <= r * r:
				var px := c.x + x
				var pz := c.z + z
				var sc := -INF
				var h := Game.terrain.height(px, pz)
				var sl := Game.terrain.slope(px, pz)
				match want:
					"high":
						sc = h - sl * 20.0
					"low":
						sc = -h
					"flat":
						var v := 0.0
						for o in [Vector2(12, 0), Vector2(-12, 0), Vector2(0, 12), Vector2(0, -12), Vector2(8, 8), Vector2(-8, -8)]:
							v += absf(Game.terrain.height(px + o.x, pz + o.y) - h)
						sc = -v - sl * 30.0 - Vector2(x, z).length() * 0.01
						if Game.terrain.is_water(px, pz):
							sc = -INF
					"wet":
						var d := Game.terrain.water_depth(px, pz)
						sc = -absf(d - float(a.get("depth", 0.35))) * 10.0 - Vector2(x, z).length() * 0.002 if d > 0.05 else -INF
					"dry":
						sc = -(0.0 if Game.terrain.water_depth(px, pz) <= 0.0 else 100.0) - sl * 20.0 - Vector2(x, z).length() * 0.01
				if sc > bs:
					bs = sc
					best = Vector3(px, h, pz)
			z += step
		x += step
	points[String(a.name)] = {"pos": best, "yaw": face(best, a.get("face", 0.0))}
	print("CINEMA point %s = %s (%s)" % [a.name, best.snapped(Vector3.ONE * 0.1), want])
