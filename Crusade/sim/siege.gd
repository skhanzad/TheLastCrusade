extends Node3D
## Siege engines: spawning (prop with animated parts + crew), movement along nav pushed by
## the crew, deploy (trebuchet), aiming, animated firing (arm swing, ballista prod/bolt,
## ram log, tower bridge, turning wheels), reload, targeting (buildings first for stone
## throwers, men for ballistae), rams battering gates, siege towers docking and putting a
## regiment over the wall, engine damage, fire and destruction (wreck left behind).

const Unit = preload("res://sim/unit.gd")
const Troop = preload("res://sim/troop.gd")

const CELL := 8.0
const CREW := {"hp": 55.0, "armor": 2.0, "attack": 5.0, "defense": 5.0}
const ARM_SWING := {&"Mangonel": 1.75, &"Trebuchet": 2.5}
const ARM_TIME := {&"Mangonel": 0.35, &"Trebuchet": 0.9}
## Uniform scale per engine model: the round-4 wall kit's walk is 6.0 m (parapet 7.1 m), so the
## siege tower (bridge hinge 5.53 m in the model) stands 1.3x taller to drop its bridge on it.
const PROP_SCALE := {&"SiegeTower": 1.3}
## Battering ram vs gates: the log swings back RAM_BACK m and forward RAM_STRIKE m past rest, the
## blow lands at RAM_HIT of the swing cycle. Gate doors (KingdomGate/SultanateGate models: LeftDoor/
## RightDoor) sit in the passage at local z 0.24..0.47; the ram drives into the passage until the
## log's head reaches them.
const RAM_BACK := 1.1
const RAM_STRIKE := 0.5
const RAM_HIT := 0.65
const GATE_DOOR_Z := Vector2(0.24, 0.47)   ## door plane, local z (-side, +side faces)

var sim
var en := 192
var ecell := PackedByteArray()
var _bounds := {}
var _acc := 0.0
var _id := 0
var _wrecks: Array = []


func setup(s) -> void:
	sim = s
	var half: float = sim._half
	en = int(ceil(half * 2.0 / CELL))
	ecell.resize(en * en)
	ecell.fill(0)
	var bp := "res://assets/props/bounds.json"
	if FileAccess.file_exists(bp):
		var j: Variant = JSON.parse_string(FileAccess.get_file_as_string(bp))
		if j is Dictionary:
			_bounds = j


# =============================================================================
# Spawning
# =============================================================================
func spawn(type: StringName, faction: int, pos: Vector3, yaw: float, size := -1) -> Regiment:
	var d: Dictionary = Defs.unit(type)
	var r: Troop = sim._new_troop(type, faction, pos, yaw)
	r.is_siege = true
	r.is_ranged = false
	r.files = 4
	r.spacing = 1.4
	r.rank_spacing = 1.6
	r.stance = Regiment.Stance.DEFENSIVE
	var e := SiegeEngine.new()
	_id += 1
	e.id = _id
	e.type = type
	e.prop = d.get("prop", type)
	e.faction = faction
	e.crew = r
	e.pos = sim._ground(pos)
	e.yaw = yaw
	e.max_hp = d.get("hp", 400.0)
	e.hp = e.max_hp
	e.deployed = not d.has("deploy")
	if d.has("missile"):
		e.ammo_kind = d.missile.get("kind", &"stone")
		e.user["sim.ammo"] = int(d.missile.get("ammo", 20))
	e.user["sim.rad"] = _radius_for(e.prop)
	e.user["sim.height"] = _height_for(e.prop)
	e.user["sim.wheel"] = 0.0
	e.user["sim.fire_t"] = -100.0
	e.user["sim.shots"] = 0
	r.siege_engine = e
	_make_node(e)
	var count := size if size > 0 else int(d.get("size", 4))
	var cul: StringName = Game.faction(faction).culture if Game.faction(faction) else &"crusader"
	var model: StringName = Defs.CULTURES.get(cul, {}).get("crew_model", &"Spearman")
	var bas := Basis(Vector3.UP, yaw)
	var rad: float = e.user["sim.rad"]
	for i in count:
		var off := Vector3((i % 4 - 1.5) * 1.1, 0, -rad - 0.8 - (i / 4) * 1.2)
		var s: Unit = sim.spawn_soldier(type, faction, pos + bas * off, yaw, r, model)
		s.max_hp = CREW.hp
		s.hp = CREW.hp
		s.armor = CREW.armor
		s.attack = CREW.attack
		s.defense = CREW.defense
		s.missile_range = 0.0
		s.ammo = 0
		s.mode = Unit.M_CREW
		s.engine = e
		s.slot_i = i
		r.soldiers.append(s)
		r.alive.append(s)
		if d.get("crew_hidden", false):
			_hide(s, e)
	r.initial_size = count
	r.leader = r.soldiers[0] if r.soldiers else null
	r.center = e.pos
	sim.engines.append(e)
	sim.regiments.append(r)
	Game.regiment_created.emit(r)
	return r


func _radius_for(prop: StringName) -> float:
	var b: Variant = _bounds.get(String(prop), null)
	if b is Dictionary:
		var mn: Array = b.min
		var mx: Array = b.max
		return maxf(maxf(absf(mn[0]), absf(mx[0])), maxf(absf(mn[2]), absf(mx[2]))) * 0.9 * float(PROP_SCALE.get(prop, 1.0))
	return {&"Ballista": 2.0, &"Mangonel": 2.4, &"Trebuchet": 3.6, &"BatteringRam": 2.8, &"SiegeTower": 2.6}.get(prop, 2.5)


func _height_for(prop: StringName) -> float:
	var b: Variant = _bounds.get(String(prop), null)
	if b is Dictionary:
		return float(b.max[1]) * float(PROP_SCALE.get(prop, 1.0))
	return 4.0


func _make_node(e: SiegeEngine) -> void:
	var path := Defs.prop_path(e.prop)
	var root := Node3D.new()
	root.name = "Engine%d_%s" % [e.id, e.prop]
	add_child(root)
	e.node = root
	if ResourceLoader.exists(path):
		var inst: Node3D = (load(path) as PackedScene).instantiate()
		inst.scale = Vector3.ONE * float(PROP_SCALE.get(e.prop, 1.0))
		root.add_child(inst)
		var wheels: Array[Node3D] = []
		_collect_parts(inst, e, wheels)
		e.parts["wheels"] = wheels
	else:
		var mi := MeshInstance3D.new()
		var bm := BoxMesh.new()
		bm.size = Vector3(3, 2.5, 4)
		mi.mesh = bm
		mi.position.y = 1.25
		root.add_child(mi)
		e.parts["wheels"] = [] as Array[Node3D]
	var rest := {}
	for k in e.parts:
		if e.parts[k] is Node3D:
			rest[k] = (e.parts[k] as Node3D).transform
	var wr := {}
	for w: Node3D in e.parts["wheels"]:
		wr[w] = w.transform
	e.user["sim.rest"] = rest
	e.user["sim.wheel_rest"] = wr
	_place_node(e)


func _collect_parts(n: Node, e: SiegeEngine, wheels: Array[Node3D]) -> void:
	for c in n.get_children():
		if c is Node3D:
			var nm := String(c.name)
			var base := nm
			var us := nm.rfind("_")
			if us > 0 and nm.substr(us + 1).is_valid_int() and nm.substr(us + 1).length() == 3:
				base = nm.substr(0, us)
			if base.begins_with("Wheel_"):
				wheels.append(c)
				e.user["sim.wheel_r"] = maxf(0.3, (c as Node3D).position.y) * float(PROP_SCALE.get(e.prop, 1.0))
			else:
				match base:
					"Arm":
						e.parts["arm"] = c
					"Prod":
						e.parts["prod"] = c
					"Bolt":
						e.parts["bolt"] = c
					"Yaw":
						e.parts["yaw"] = c
					"Log":
						e.parts["log"] = c
					"Bridge":
						e.parts["bridge"] = c
					"Carriage", "Engine", "Shelter", "Tower":
						e.parts["body"] = c
		_collect_parts(c, e, wheels)


func _hide(s: Unit, e: SiegeEngine) -> void:
	s.mode = Unit.M_HIDDEN
	s.visible = false
	s.engine = e
	sim.freeze(s)
	s.pos = e.pos


func _unhide(s: Unit) -> void:
	if s.mode == Unit.M_HIDDEN:
		s.mode = Unit.M_FORM
		s.visible = true


# =============================================================================
# Queries
# =============================================================================
func radius_of(e: SiegeEngine) -> float:
	return e.user.get("sim.rad", 2.5)


func engine_at(pos: Vector3, radius: float) -> SiegeEngine:
	var best: SiegeEngine = null
	var bd := INF
	for e: SiegeEngine in sim.engines:
		if not e.alive:
			continue
		var d := Vector2(e.pos.x - pos.x, e.pos.z - pos.z).length() - radius_of(e)
		if d < radius and d < bd:
			bd = d
			best = e
	return best


func engine_hit(p: Vector3, faction: int) -> SiegeEngine:
	for e: SiegeEngine in sim.engines:
		if not e.alive or e.faction == faction:
			continue
		var r := radius_of(e) * 0.85
		if Vector2(e.pos.x - p.x, e.pos.z - p.z).length_squared() < r * r and p.y < e.pos.y + float(e.user.get("sim.height", 4.0)):
			return e
	return null


# =============================================================================
# Damage
# =============================================================================
func damage_engine(e: SiegeEngine, amount: float, kind: StringName, attacker_faction := -1) -> void:
	if not e.alive or amount <= 0.0:
		return
	var arm: float = e.def().get("armor", 6.0)
	if kind == &"fire":
		arm *= 0.3
		e.fire = minf(1.0, e.fire + 0.2)
		if not e.user.has("sim.fire_id") and Game.fx:
			e.user["sim.fire_id"] = Game.fx.start_fire(e.pos + Vector3.UP * 2.0, radius_of(e) * 0.8, e.fire, -1.0, e.node)
	var dealt := amount * 20.0 / (20.0 + arm)
	# heavy timber frames shrug off sword cuts (Defs "resist": kind -> damage multiplier)
	dealt *= float((e.def().get("resist", {}) as Dictionary).get(kind, 1.0))
	e.hp -= dealt
	if e.hp <= 0.0:
		destroy(e, attacker_faction)


func destroy(e: SiegeEngine, _by := -1) -> void:
	if not e.alive:
		return
	e.alive = false
	e.hp = 0.0
	e.vel = Vector3.ZERO
	Game.engine_destroyed.emit(e)
	if Game.fx:
		Game.fx.debris(e.pos + Vector3.UP * 2.0, 18, 0.7, &"wood", 8.0)
		Game.fx.dust(e.pos, radius_of(e) * 2.0, 1.5)
		if e.fire > 0.0:
			Game.fx.explosion(e.pos + Vector3.UP, radius_of(e), true)
	if Game.audio:
		Game.audio.play(&"wood_crash", e.pos, 4.0)
	var r: Troop = e.crew
	if r:
		for s: Unit in r.alive:
			_unhide(s)
			if s.mode == Unit.M_CREW:
				s.mode = Unit.M_FORM
			s.engine = null
		r.siege_engine = null
		r.is_siege = false
		r.stance = Regiment.Stance.AGGRESSIVE
		r.anchor = r.center
		r.slots_dirty = true
		if r.alive.is_empty():
			sim._destroy_regiment(r)
	# unload anyone still inside a tower
	for s: Soldier in e.user.get("sim.inside", []):
		var u := s as Unit
		if u and u.alive:
			_unhide(u)
			u.pos = sim._ground(e.pos + Vector3(randf_range(-2, 2), 0, randf_range(-2, 2)))
			sim.knock(u, Vector3(randf_range(-3, 3), 3.0, randf_range(-3, 3)))
			sim.damage(u, randf_range(10, 40), null, Vector3.DOWN, &"crush")
	_wrecks.append([e, 0.0])
	sim.engines.erase(e)


# =============================================================================
# Step
# =============================================================================
func step(dt: float, now: float) -> void:
	_acc += dt
	var logic := _acc >= 0.1
	if logic:
		_acc = 0.0
	for e: SiegeEngine in sim.engines:
		if not e.alive:
			continue
		_move(e, dt)
		_animate(e, dt, now)
		if logic:
			_logic(e, now)
			_crew(e, now)
			_burn(e, 0.1)
		if e.crew:
			e.crew.center = e.pos
			e.crew.facing = e.yaw
	if logic:
		_rebuild_mask()
	_step_wrecks(dt)


func _rebuild_mask() -> void:
	ecell.fill(0)
	var half: float = sim._half
	for e: SiegeEngine in sim.engines:
		if not e.alive:
			continue
		var r := radius_of(e) + 1.0
		var x0 := clampi(int((e.pos.x - r + half) / CELL), 0, en - 1)
		var x1 := clampi(int((e.pos.x + r + half) / CELL), 0, en - 1)
		var z0 := clampi(int((e.pos.z - r + half) / CELL), 0, en - 1)
		var z1 := clampi(int((e.pos.z + r + half) / CELL), 0, en - 1)
		for cz in range(z0, z1 + 1):
			for cx in range(x0, x1 + 1):
				ecell[cz * en + cx] = 1


func _crew_factor(e: SiegeEngine) -> float:
	var r: Troop = e.crew
	if r == null:
		return 0.0
	var n := 0
	for s: Unit in r.alive:
		if s.mode == Unit.M_CREW or s.mode == Unit.M_HIDDEN:
			n += 1
	return clampf(float(n) / maxf(1.0, float(r.initial_size)), 0.0, 1.0)


func _move(e: SiegeEngine, dt: float) -> void:
	var path: PackedVector3Array = e.user.get("sim.path", PackedVector3Array())
	var pi: int = e.user.get("sim.path_i", 0)
	var d: Dictionary = e.def()
	if path.is_empty() or pi >= path.size():
		e.vel = Vector3.ZERO
		return
	if d.has("deploy") and e.deployed:
		# pack up before moving
		var pk: float = e.user.get("sim.pack", 0.0) + dt
		e.user["sim.pack"] = pk
		e.vel = Vector3.ZERO
		if pk >= float(d.deploy) * 0.5:
			e.deployed = false
			e.user["sim.pack"] = 0.0
			e.user["sim.deploy"] = 0.0
		return
	var cf := _crew_factor(e)
	if cf <= 0.0:
		e.vel = Vector3.ZERO
		return
	var wp := path[pi]
	var to := Vector3(wp.x - e.pos.x, 0, wp.z - e.pos.z)
	var dist := to.length()
	var last := pi == path.size() - 1
	if dist < (0.3 if last else 1.5):
		e.user["sim.path_i"] = pi + 1
		e.user["sim.detoured"] = false
		if pi + 1 >= path.size():
			e.vel = Vector3.ZERO
		return
	var want := atan2(to.x, to.z)
	var dy := wrapf(want - e.yaw, -PI, PI)
	e.yaw += clampf(dy, -0.45 * dt, 0.45 * dt)
	var spd: float = d.get("speed", 1.0) * (0.35 + 0.65 * cf)
	if e.user.get("sim.run", false):
		spd = d.get("run", spd) * (0.35 + 0.65 * cf)
	if absf(dy) > 0.4:
		spd *= 0.25
	var g: float = sim.grid.ground(e.pos.x, e.pos.z)
	if g < 0.98:
		spd *= g * g   # wheeled engines sink in mud and marsh
	if last:
		spd = minf(spd, dist)
	var fw := Vector3(sin(e.yaw), 0, cos(e.yaw))
	e.vel = fw * spd
	var np := e.pos + e.vel * dt
	if _free(e, np):
		e.pos = np
		e.user["sim.blocked"] = 0.0
	else:
		# Nav paths use 4 m cells and graze building corners on the 2 m blocker grid:
		# slide along the free axis, then side-step around, then skip the waypoint.
		var sx := Vector3(e.pos.x + e.vel.x * dt, e.pos.y, e.pos.z)
		var sz := Vector3(e.pos.x, e.pos.y, e.pos.z + e.vel.z * dt)
		if absf(e.vel.x) > 0.05 and _free(e, sx):
			e.pos = sx
			e.vel = Vector3(e.vel.x, 0, 0)
		elif absf(e.vel.z) > 0.05 and _free(e, sz):
			e.pos = sz
			e.vel = Vector3(0, 0, e.vel.z)
		else:
			e.vel = Vector3.ZERO
		var bt: float = float(e.user.get("sim.blocked", 0.0)) + dt
		e.user["sim.blocked"] = bt
		if bt > 1.2 and not e.user.get("sim.detoured", false):
			_detour(e, path, pi, to / maxf(dist, 0.01))
		elif bt > 4.0:
			e.user["sim.path_i"] = pi + 1
			e.user["sim.blocked"] = 0.0
			e.user["sim.detoured"] = false
	e.pos.y = sim.grid.height(e.pos.x, e.pos.z)
	e.user["sim.wheel"] = float(e.user["sim.wheel"]) + spd * dt


func _free(e: SiegeEngine, p: Vector3) -> bool:
	var k: int = sim.grid.cell_of(p.x, p.z)
	var b: int = sim.grid.block[k]
	if b == 0 or (b == 2 and e.type == &"SiegeTower"):
		return true
	# a ram on its final run may enter the passage of the gate it batters
	return b == 2 and e.type == &"BatteringRam" and e.user.get("sim.ram_gate", null) != null \
			and sim.grid.building_at_cell(k) == e.user["sim.ram_gate"]


## Insert a side-step waypoint (left or right of the blocked heading, whichever is free
## further out) in front of the current one.
func _detour(e: SiegeEngine, path: PackedVector3Array, pi: int, dir: Vector3) -> void:
	var side := Vector3(dir.z, 0, -dir.x)
	for d in [4.0, 7.0, 10.0]:
		for sgn in [1.0, -1.0]:
			var q: Vector3 = e.pos + side * sgn * d + dir * 2.0
			var mid: Vector3 = e.pos + side * sgn * d * 0.5
			if _free(e, q) and _free(e, mid):
				path.insert(pi, Vector3(q.x, sim.grid.height(q.x, q.z), q.z))
				e.user["sim.path"] = path
				e.user["sim.detoured"] = true
				e.user["sim.blocked"] = 0.0
				return
	e.user["sim.detoured"] = true


func _place_node(e: SiegeEngine) -> void:
	if e.node == null:
		return
	var g = sim.grid
	var fw := Vector3(sin(e.yaw), 0, cos(e.yaw))
	var rt := Vector3(fw.z, 0, -fw.x)
	var r := radius_of(e) * 0.7
	var hf: float = g.height(e.pos.x + fw.x * r, e.pos.z + fw.z * r)
	var hb: float = g.height(e.pos.x - fw.x * r, e.pos.z - fw.z * r)
	var hr: float = g.height(e.pos.x + rt.x * r, e.pos.z + rt.z * r)
	var hl: float = g.height(e.pos.x - rt.x * r, e.pos.z - rt.z * r)
	var pitch := atan2(hb - hf, 2.0 * r)
	var roll := atan2(hr - hl, 2.0 * r)
	var bas := Basis(Vector3.UP, e.yaw) * Basis(Vector3.RIGHT, pitch * 0.8) * Basis(Vector3.FORWARD, roll * 0.8)
	e.node.global_transform = Transform3D(bas, Vector3(e.pos.x, (hf + hb + hr + hl) * 0.25, e.pos.z))


func _animate(e: SiegeEngine, _dt: float, now: float) -> void:
	_place_node(e)
	var rest: Dictionary = e.user["sim.rest"]
	# wheels
	var wr: Dictionary = e.user["sim.wheel_rest"]
	var wrad: float = e.user.get("sim.wheel_r", 0.5)
	var ang: float = float(e.user["sim.wheel"]) / maxf(0.2, wrad)
	for w: Node3D in e.parts.get("wheels", []):
		var t: Transform3D = wr[w]
		w.transform = Transform3D(t.basis * Basis(Vector3.RIGHT, ang), t.origin)
	var ft: float = now - float(e.user["sim.fire_t"])
	var reload: float = e.def().get("missile", {}).get("reload", 8.0)
	match e.type:
		&"Mangonel", &"Trebuchet":
			var arm: Node3D = e.parts.get("arm", null)
			if arm:
				var swing: float = ARM_SWING.get(e.type, 1.6)
				var t_up: float = ARM_TIME.get(e.type, 0.4)
				var a := 0.0
				if ft < t_up:
					var x := ft / t_up
					a = swing * x * x
				elif ft < t_up + 0.6:
					a = swing + sin((ft - t_up) * 12.0) * 0.06 * (1.0 - (ft - t_up) / 0.6)
				elif ft < reload:
					var x2 := clampf((ft - t_up - 0.6) / maxf(0.5, reload * 0.7), 0.0, 1.0)
					a = swing * (1.0 - x2)
				var t2: Transform3D = rest["arm"]
				arm.transform = Transform3D(t2.basis * Basis(Vector3.RIGHT, a), t2.origin)
		&"Ballista":
			var prod: Node3D = e.parts.get("prod", null)
			var bolt: Node3D = e.parts.get("bolt", null)
			var yawp: Node3D = e.parts.get("yaw", null)
			if prod:
				var k := 1.0
				if ft < 0.35:
					k = 1.0 - sin(ft / 0.35 * PI) * 0.18
				var t3: Transform3D = rest["prod"]
				prod.transform = Transform3D(t3.basis.scaled(Vector3(k, 1.0, 1.0 + (1.0 - k) * 0.5)), t3.origin)
			if bolt:
				bolt.visible = ft > reload * 0.6 or ft < 0.0
			if yawp:
				var aim: float = e.user.get("sim.aim_local", 0.0)
				var t4: Transform3D = rest["yaw"]
				yawp.transform = Transform3D(t4.basis * Basis(Vector3.UP, aim), t4.origin)
		&"BatteringRam":
			var lg: Node3D = e.parts.get("log", null)
			if lg:
				# draw back, swing through to RAM_STRIKE at RAM_HIT of the cycle (the blow lands
				# then, see _ram_swing), settle back to rest
				var bt: float = now - float(e.user.get("sim.ram_t", -100.0))
				var dz := 0.0
				var cyc: float = e.def().get("melee_building", {}).get("reload", 3.5)
				if bt < cyc:
					var x3 := bt / cyc
					var back := RAM_HIT - 0.12
					if x3 < back:
						dz = -sin(x3 / back * PI * 0.5) * RAM_BACK
					elif x3 < RAM_HIT:
						var y3 := (x3 - back) / (RAM_HIT - back)
						dz = -RAM_BACK + y3 * y3 * (RAM_BACK + RAM_STRIKE)
					else:
						var z3 := (x3 - RAM_HIT) / (1.0 - RAM_HIT)
						dz = RAM_STRIKE * (1.0 - z3) * (1.0 - z3)
				var t5: Transform3D = rest["log"]
				lg.transform = Transform3D(t5.basis, t5.origin + Vector3(0, 0, dz))
		&"SiegeTower":
			var br: Node3D = e.parts.get("bridge", null)
			if br:
				var target := 1.0 if e.docked else 0.0
				var cur: float = e.user.get("sim.bridge", 0.0)
				cur = move_toward(cur, target, 0.02)
				e.user["sim.bridge"] = cur
				var t6: Transform3D = rest["bridge"]
				br.transform = Transform3D(t6.basis * Basis(Vector3.RIGHT, cur * PI * 0.5), t6.origin)


func _burn(e: SiegeEngine, dt: float) -> void:
	if e.fire <= 0.0:
		return
	var cf := _crew_factor(e)
	e.fire = clampf(e.fire + (0.02 - 0.06 * cf) * dt, 0.0, 1.0)
	if e.user.has("sim.fire_id") and Game.fx:
		Game.fx.set_fire(e.user["sim.fire_id"], e.fire)
	if e.fire <= 0.0:
		if e.user.has("sim.fire_id") and Game.fx:
			Game.fx.stop_fire(e.user["sim.fire_id"])
		e.user.erase("sim.fire_id")
		return
	e.hp -= 30.0 * e.fire * dt
	if e.hp <= 0.0:
		destroy(e)


# =============================================================================
# Orders and targeting (10 Hz)
# =============================================================================
func _path_to(e: SiegeEngine, dest: Vector3, run := false) -> void:
	var old: Vector3 = e.user.get("sim.dest", Vector3.INF)
	if old != Vector3.INF and old.distance_to(dest) < 3.0 and int(e.user.get("sim.path_i", 0)) < (e.user.get("sim.path", PackedVector3Array()) as PackedVector3Array).size():
		return
	var p: PackedVector3Array = Game.nav.find_path(e.pos, dest, e.faction) if Game.nav else PackedVector3Array()
	if p.is_empty():
		p = PackedVector3Array([e.pos, dest])
	e.user["sim.path"] = p
	e.user["sim.path_i"] = 1
	e.user["sim.dest"] = dest
	e.user["sim.detoured"] = false
	e.user["sim.run"] = run


func _stop(e: SiegeEngine) -> void:
	e.user["sim.path"] = PackedVector3Array()
	e.user["sim.path_i"] = 0
	e.user["sim.dest"] = Vector3.INF


func _moving(e: SiegeEngine) -> bool:
	var p: PackedVector3Array = e.user.get("sim.path", PackedVector3Array())
	return int(e.user.get("sim.path_i", 0)) < p.size()


func _logic(e: SiegeEngine, now: float) -> void:
	var r: Troop = e.crew
	if r == null:
		return
	var d: Dictionary = e.def()
	if r.routing:
		_stop(e)
		return
	var o := r.order
	var tb: Building = r.order_building if r.order_building and r.order_building.alive else null
	var tr: Troop = r.order_regiment
	if tr and not (tr in sim.regiments):
		tr = null
	match e.type:
		&"BatteringRam":
			_logic_ram(e, tb, now)
			return
		&"SiegeTower":
			_logic_tower(e, tb, now)
			return
	var rng: float = d.get("missile", {}).get("range", 200.0)
	# movement orders
	if o == Regiment.Order.MOVE:
		_path_to(e, r.order_pos, r.run)
		if not _moving(e) and e.pos.distance_to(r.order_pos) < 4.0:
			if not r.next_order():
				r.order = Regiment.Order.NONE
				r.order_yaw = e.yaw
			_stop(e)
		return
	if o == Regiment.Order.FOLLOW and tr:
		var dest := tr.center - Vector3(sin(tr.ayaw), 0, cos(tr.ayaw)) * (tr.depth + 10.0)
		if dest.distance_to(e.pos) > 8.0:
			_path_to(e, dest)
		return
	# pick target
	var aim := Vector3.INF
	var t_b: Building = null
	var t_r: Troop = null
	if tb:
		t_b = tb
	elif tr and (o == Regiment.Order.ATTACK or o == Regiment.Order.FIRE_AT or o == Regiment.Order.CHARGE):
		t_r = tr
	if t_b:
		aim = t_b.closest_point(e.pos).lerp(t_b.pos, 0.3)
	elif t_r:
		aim = t_r.center
	var ordered := aim != Vector3.INF
	if ordered and Vector2(aim.x - e.pos.x, aim.z - e.pos.z).length() > rng * 0.95:
		# close the distance
		var dir := (aim - e.pos)
		dir.y = 0.0
		dir = dir.normalized()
		_path_to(e, aim - dir * rng * 0.85)
		return
	if not ordered and r.fire_at_will:   # idle engines pick their own targets only when free to fire
		var pick: Variant = _pick_target(e, rng)
		if pick is Building:
			t_b = pick
			aim = t_b.closest_point(e.pos).lerp(t_b.pos, 0.3)
		elif pick is Regiment:
			t_r = pick
			aim = t_r.center
	if aim == Vector3.INF:
		return
	if _moving(e):
		if ordered:
			_stop(e)
		else:
			return
	# deploy
	if d.has("deploy") and not e.deployed:
		var dp: float = e.user.get("sim.deploy", 0.0) + 0.1 * maxf(0.2, _crew_factor(e))
		e.user["sim.deploy"] = dp
		if dp >= float(d.deploy):
			e.deployed = true
		return
	# aim: rotate the carriage (ballista turns its head first)
	var to := aim - e.pos
	var want := atan2(to.x, to.z)
	var dy := wrapf(want - e.yaw, -PI, PI)
	if e.type == &"Ballista":
		var local := clampf(dy, -0.6, 0.6)
		e.user["sim.aim_local"] = lerpf(float(e.user.get("sim.aim_local", 0.0)), local, 0.4)
		if absf(dy) > 0.5:
			e.yaw += clampf(dy, -0.05, 0.05)
		dy = dy - float(e.user["sim.aim_local"])
	else:
		e.yaw += clampf(dy, -0.04, 0.04)
		dy = wrapf(want - e.yaw, -PI, PI)
	e.has_target = true
	e.target_pos = aim
	e.target_building = t_b
	e.target_regiment = t_r
	e.reload_left = maxf(0.0, float(d.missile.reload) - (now - float(e.user["sim.fire_t"])) * maxf(0.25, _crew_factor(e)))
	if absf(dy) > 0.06 or e.reload_left > 0.0 or int(e.user.get("sim.ammo", 0)) <= 0:
		return
	if _crew_factor(e) <= 0.0:
		return
	_fire(e, aim, t_b, t_r, now)


func _pick_target(e: SiegeEngine, rng: float) -> Variant:
	var best: Variant = null
	var bs := INF
	var r2 := rng * rng
	var men_first := e.type == &"Ballista"
	if Game.economy and not men_first:
		for b: Building in Game.economy.buildings:
			if not b.alive or not Game.enemies(b.faction, e.faction):
				continue
			var d2 := e.pos.distance_squared_to(b.pos)
			if d2 > r2:
				continue
			var role := b.role()
			var w := 1.0
			if role == &"tower" or role == &"gate":
				w = 0.5
			elif role == &"keep":
				w = 0.7
			elif role == &"wall":
				w = 0.8
			if d2 * w < bs:
				bs = d2 * w
				best = b
		if best != null:
			return best
	for o: Troop in sim.regiments:
		if not Game.enemies(o.faction, e.faction) or o.routing:
			continue
		if o.alive.is_empty() and o.siege_engine == null:
			continue
		var d2 := e.pos.distance_squared_to(o.center)
		if d2 > r2 or d2 < 400.0:
			continue
		# prefer big, dense, slow targets; ballistae like cavalry and engines too
		var sc := d2 / maxf(1.0, float(o.alive.size()))
		if o.engaged:
			sc *= 4.0
		if o.siege_engine:
			sc *= 0.6
		if men_first and o.is_cav:
			sc *= 0.7
		if o.anchor_moving and not men_first:
			sc *= 1.6
		if sc < bs:
			bs = sc
			best = o
	if best == null and Game.economy and men_first:
		for b: Building in Game.economy.buildings:
			if b.alive and Game.enemies(b.faction, e.faction) and e.pos.distance_squared_to(b.pos) < r2:
				return b
	return best


func _fire(e: SiegeEngine, aim: Vector3, t_b: Building, t_r: Troop, now: float) -> void:
	var d: Dictionary = e.def()
	var m: Dictionary = d.missile
	e.user["sim.fire_t"] = now
	e.user["sim.ammo"] = int(e.user["sim.ammo"]) - 1
	var shots: int = e.user.get("sim.shots", 0)
	var last_aim: Vector3 = e.user.get("sim.last_aim", Vector3.INF)
	if last_aim != Vector3.INF and last_aim.distance_to(aim) < 15.0:
		shots += 1
	else:
		shots = 0
	e.user["sim.shots"] = shots
	e.user["sim.last_aim"] = aim
	var dist := Vector2(aim.x - e.pos.x, aim.z - e.pos.z).length()
	var sigma := (0.8 + dist * 0.02) * maxf(0.35, 1.0 - 0.18 * shots)
	if e.type == &"Ballista":
		sigma = 0.4 + dist * 0.006
	if t_r and t_r.alive.size() > 0 and e.type == &"Ballista":
		var s: Soldier = t_r.alive[randi() % t_r.alive.size()]
		aim = s.pos + Vector3.UP * 1.2
	aim.x += randfn(0.0, sigma)
	aim.z += randfn(0.0, sigma)
	var kind: StringName = m.get("kind", &"stone")
	if m.has("fire_kind") and t_b != null and randf() < 0.6:
		kind = m.fire_kind
	var fw := Vector3(sin(e.yaw), 0, cos(e.yaw))
	var from := e.pos + Vector3.UP * 2.0
	var delay: float = ARM_TIME.get(e.type, 0.0)
	match e.type:
		&"Trebuchet":
			from = e.pos + Vector3.UP * 11.0 + fw * 2.5
		&"Mangonel":
			from = e.pos + Vector3.UP * 3.8 + fw * 0.8
		&"Ballista":
			from = e.pos + Vector3.UP * 2.1 + fw * 1.8
	var splash: float = m.get("splash", 0.0)
	var bmul: float = d.get("vs_building", 1.0)
	var arc: bool = m.get("arc", true)
	var dmg: float = m.damage
	var crew: Soldier = e.crew.alive[0] if e.crew and e.crew.alive.size() > 0 else null
	if delay > 0.0:
		get_tree().create_timer(delay, false).timeout.connect(func() -> void:
			if e.alive:
				sim.missiles.launch(kind, from, aim, e.faction, dmg, crew, arc, splash, kind == &"fire", bmul)
				Game.missile_fired.emit(kind, from, aim, e.faction, 1))
	else:
		sim.missiles.launch(kind, from, aim, e.faction, dmg, crew, arc, splash, kind == &"fire", bmul)
		Game.missile_fired.emit(kind, from, aim, e.faction, 1)
	Game.engine_fired.emit(e)
	if Game.audio:
		var snd := &"trebuchet_release" if e.type == &"Trebuchet" else (&"mangonel_release" if e.type == &"Mangonel" else &"ballista_fire")
		Game.audio.play(snd, e.pos)


# ----------------------------------------------------------------------------- ram
func _logic_ram(e: SiegeEngine, tb: Building, now: float) -> void:
	var r: Troop = e.crew
	if r.order == Regiment.Order.MOVE:
		_ram_reset(e)
		_path_to(e, r.order_pos, r.run)
		if not _moving(e) and e.pos.distance_to(r.order_pos) < 5.0:
			if not r.next_order():
				r.order = Regiment.Order.NONE
		return
	if tb == null:
		# fire at will: nearest enemy gate or wall within 40 m (hold fire keeps it idle)
		if Game.economy and r.order == Regiment.Order.NONE and r.fire_at_will:
			var best: Building = null
			var bd := 1600.0
			for b: Building in Game.economy.buildings:
				if b.alive and Game.enemies(b.faction, e.faction) and b.is_wall():
					var d2 := e.pos.distance_squared_to(b.pos)
					# gates first: that is what a ram is for
					if b.role() == &"gate":
						d2 *= 0.4
					if d2 < bd:
						bd = d2
						best = b
			tb = best
		if tb == null:
			_ram_reset(e)
			return
	if e.user.get("sim.ram_tb", null) != tb:
		_ram_reset(e)
		e.user["sim.ram_tb"] = tb
	if tb.role() == &"gate":
		_ram_gate(e, tb, now)
		return
	var cp := tb.closest_point(e.pos)
	var to := cp - e.pos
	to.y = 0.0
	var dist := to.length()
	var front := _ram_front(e)
	# close enough, or pinned against the footprint's 2 m cells just short of it: ram it
	var pinned: bool = dist < front + 3.0 and float(e.user.get("sim.blocked", 0.0)) > 0.4
	_ram_dbg(e, now, "wall", cp, dist, front, pinned, tb)
	if dist > front + 0.8 and not pinned:
		_path_to(e, cp - to.normalized() * (front + 0.2))
		return
	_stop(e)
	var want := atan2(to.x, to.z)
	e.yaw += clampf(wrapf(want - e.yaw, -PI, PI), -0.05, 0.05)
	_ram_swing(e, tb, cp + Vector3.UP * 1.6, now)


## Gates: line up on the gate's axis outside it, drive straight into the passage until the log's
## head (at full swing) meets the doors, then batter the doors.
func _ram_gate(e: SiegeEngine, tb: Building, now: float) -> void:
	var n := tb.basis() * Vector3(0, 0, 1)
	var sgn := 1.0
	if n.dot(e.pos - tb.pos) < 0.0:
		n = -n
		sgn = -1.0
	var door_z: float = GATE_DOOR_Z.y if sgn > 0.0 else GATE_DOOR_Z.x
	var reach := _ram_front(e) - 0.4 + RAM_STRIKE - 0.1   # rest tip + swing, slightly into the doors
	var door := tb.pos + n * door_z
	var stand := door + n * reach
	stand.y = sim.grid.height(stand.x, stand.z)
	var line_up := tb.pos + n * (tb.size.y * 0.5 + reach + 5.0)
	line_up.y = sim.grid.height(line_up.x, line_up.z)
	var off := e.pos - tb.pos
	off.y = 0.0
	var along := off.dot(n)
	var lateral := (off - n * along).length()
	var want := atan2(-n.x, -n.z)
	var dyaw := wrapf(want - e.yaw, -PI, PI)
	var stage: int = e.user.get("sim.ram_stage", 0)
	var to_stand := Vector2(stand.x - e.pos.x, stand.z - e.pos.z).length()
	var hit_at := Vector3(door.x, tb.pos.y + 1.6, door.z)
	_ram_dbg(e, now, "gate stage %d along=%.1f lat=%.2f dyaw=%.2f to_stand=%.2f" % [stage, along, lateral, dyaw, to_stand], stand, to_stand, reach, false, tb)
	match stage:
		0:   # get onto the axis, outside
			if lateral < 0.8 and along > tb.size.y * 0.5 + reach - 1.0 and along < tb.size.y * 0.5 + reach + 9.0:
				e.user["sim.ram_stage"] = 1
				_stop(e)
				return
			if not _moving(e) and Vector2(line_up.x - e.pos.x, line_up.z - e.pos.z).length() < 2.5:
				e.user["sim.ram_stage"] = 1
				return
			if not _moving(e) and float(e.user.get("sim.ram_wait", 0.0)) > 0.0 and now - float(e.user["sim.ram_wait"]) > 6.0:
				# cannot reach the line-up point: batter from wherever we stand
				e.user["sim.ram_stage"] = 3
				return
			if not _moving(e):
				e.user["sim.ram_wait"] = now
			_path_to(e, line_up)
		1:   # square up, then roll straight in (the passage cells are open to this ram)
			if absf(dyaw) > 0.08:
				_stop(e)
				e.yaw += clampf(dyaw, -0.06, 0.06)
				return
			e.user["sim.ram_gate"] = tb
			e.user["sim.path"] = PackedVector3Array([e.pos, stand])
			e.user["sim.path_i"] = 1
			e.user["sim.dest"] = stand
			e.user["sim.detoured"] = true   # no side-steps on the final run
			e.user["sim.run"] = false
			e.user["sim.ram_run_t"] = now
			e.user["sim.ram_stage"] = 2
		2:   # rolling in
			if to_stand < 0.4 or (not _moving(e) and to_stand < 1.2):
				_stop(e)
				e.user["sim.ram_stage"] = 4
			elif not _moving(e) or now - float(e.user.get("sim.ram_run_t", now)) > 30.0:
				# blocked short of the doors: batter from here
				_stop(e)
				e.user["sim.ram_stage"] = 3
		3:   # fallback: ram the facade from where it stands
			_stop(e)
			e.yaw += clampf(dyaw, -0.05, 0.05)
			_ram_swing(e, tb, tb.closest_point(e.pos) + Vector3.UP * 1.6, now)
		4:   # at the doors
			e.yaw += clampf(dyaw, -0.05, 0.05)
			_ram_swing(e, tb, hit_at, now)


func _ram_front(e: SiegeEngine) -> float:
	var b: Variant = _bounds.get(String(e.prop), null)
	return float(b.max[2]) + 0.4 if b is Dictionary else 3.9


func _ram_reset(e: SiegeEngine) -> void:
	e.user["sim.ram_stage"] = 0
	e.user["sim.ram_wait"] = 0.0
	e.user.erase("sim.ram_gate")
	e.user.erase("sim.ram_tb")


func _ram_dbg(e: SiegeEngine, now: float, what: String, p: Vector3, dist: float, front: float, pinned: bool, tb: Building) -> void:
	if Game.args.has("dbg-ram") and now - float(e.user.get("dbg_t", -9.0)) > 2.0:
		e.user["dbg_t"] = now
		print("DBGRAM t=%.0f %s %s pos=%s p=%s dist=%.1f front=%.1f blocked=%.2f pinned=%s moving=%s tb=%s hp=%.0f" % [now, e.prop, what, e.pos.snapped(Vector3.ONE * 0.01), p.snapped(Vector3.ONE * 0.01), dist, front, float(e.user.get("sim.blocked", 0.0)), pinned, _moving(e), tb.type, tb.hp])


## One blow: the log swings (see _animate) and the damage lands when it strikes.
func _ram_swing(e: SiegeEngine, tb: Building, hit_at: Vector3, now: float, forced := false) -> bool:
	var mb: Dictionary = e.def().get("melee_building", {"damage": 300.0, "reload": 3.5})
	var anim: float = mb.get("reload", 3.5)
	var cyc: float = anim / maxf(0.3, _crew_factor(e))
	var last: float = e.user.get("sim.ram_t", -100.0)
	if not forced and (now - last < cyc or _crew_factor(e) <= 0.0):
		return false
	e.user["sim.ram_t"] = now
	get_tree().create_timer(anim * RAM_HIT, false).timeout.connect(func() -> void:
		if e.alive and tb.alive and Game.economy:
			Game.economy.damage_building(tb, float(mb.get("damage", 300.0)), hit_at, &"crush", e.faction)
			if Game.audio:
				Game.audio.play(&"ram_hit", hit_at, 3.0)
			if Game.fx:
				Game.fx.shake(hit_at, 0.15)
				Game.fx.debris(hit_at, 4, 0.3, &"wood" if tb.role() == &"gate" else &"stone", 4.0))
	Game.engine_fired.emit(e)
	return true


## Scripted shot (SimApi.engine_fire_now): loose now at aim, ignoring reload, deployment and ammo
## (a ram swings at the building it is battering, or the nearest enemy wall piece within reach).
func fire_now(e: SiegeEngine, aim: Vector3) -> bool:
	if e == null or not e.alive:
		return false
	var now := Game.time
	match e.type:
		&"BatteringRam":
			var tb: Building = e.user.get("sim.ram_tb", null)
			if tb == null or not tb.alive:
				tb = null
				var bd := INF
				if Game.economy:
					for b: Building in Game.economy.buildings:
						if b.alive and b.is_wall() and Game.enemies(b.faction, e.faction):
							var cq := b.closest_point(e.pos)
							var dd := Vector2(cq.x - e.pos.x, cq.z - e.pos.z).length()
							if dd < _ram_front(e) + 4.0 and dd < bd:
								bd = dd
								tb = b
			if tb == null:
				return false
			var at := aim if aim != Vector3.INF else tb.closest_point(e.pos) + Vector3.UP * 1.6
			return _ram_swing(e, tb, at, now, true)
		&"SiegeTower":
			return false
	var d: Dictionary = e.def()
	if not d.has("missile"):
		return false
	var to := aim - e.pos
	e.yaw = atan2(to.x, to.z)
	e.deployed = true
	e.user["sim.ammo"] = maxi(1, int(e.user.get("sim.ammo", 0)))
	var t_b: Building = sim.grid.building_at_cell(sim.grid.cell_of(aim.x, aim.z))
	_fire(e, aim, t_b, null, now)
	return true


# ----------------------------------------------------------------------------- siege tower
func _logic_tower(e: SiegeEngine, tb: Building, now: float) -> void:
	var r: Troop = e.crew
	if r.order == Regiment.Order.MOVE:
		e.docked = false
		_path_to(e, r.order_pos, r.run)
		return
	if tb == null or not tb.is_wall():
		return
	var cp := tb.closest_point(e.pos)
	var to := cp - e.pos
	to.y = 0.0
	var dist := to.length()
	var front := 2.4
	var b: Variant = _bounds.get(String(e.prop), null)
	if b is Dictionary:
		front = float(b.max[2]) + 0.3
	if not e.docked:
		if dist > front + 0.6:
			# approach square to the wall
			var n := tb.basis() * Vector3(0, 0, 1)
			if n.dot(e.pos - tb.pos) < 0.0:
				n = -n
			if tb.size.x < tb.size.y:
				n = tb.basis() * Vector3(1, 0, 0)
				if n.dot(e.pos - tb.pos) < 0.0:
					n = -n
			_path_to(e, cp + n * (front + 0.1))
			return
		_stop(e)
		var want := atan2(to.x, to.z)
		var dy := wrapf(want - e.yaw, -PI, PI)
		if absf(dy) > 0.05:
			e.yaw += clampf(dy, -0.05, 0.05)
			return
		e.docked = true
		e.target_building = tb
		e.user["sim.dock_t"] = now
		e.user["sim.inside"] = []
		Game.say("Siege tower docked!", e.faction, e.pos, &"siege")
		_choose_carried(e, tb)
	_unload(e, tb, now)


func _choose_carried(e: SiegeEngine, tb: Building) -> void:
	var best: Troop = null
	var bd := 70.0 * 70.0
	for o: Troop in sim.regiments:
		if o.faction != e.faction or o.is_cav or o.is_siege or o.alive.is_empty() or o.routing or o.crossing:
			continue
		var follows := o.order == Regiment.Order.FOLLOW and o.order_regiment == e.crew
		var assaults := o.order_building == tb
		var d2 := o.center.distance_squared_to(e.pos)
		if follows:
			d2 *= 0.1
		elif not assaults and o.ai_goal == &"":
			continue
		if d2 < bd:
			bd = d2
			best = o
	if best:
		best.crossing = true
		best.carried_by = e
		e.user["sim.carried"] = best


func _unload(e: SiegeEngine, tb: Building, now: float) -> void:
	var carried: Troop = e.user.get("sim.carried", null)
	if carried == null or not (carried in sim.regiments):
		if now - float(e.user.get("sim.dock_t", now)) > 5.0:
			_choose_carried(e, tb)
		return
	if float(e.user.get("sim.bridge", 0.0)) < 0.95:
		return
	var fw := Vector3(sin(e.yaw), 0, cos(e.yaw))
	var rear := e.pos - fw * (radius_of(e) + 1.2)
	var top := tb.closest_point(e.pos) + Vector3.UP * (tb.height + 0.2)
	var thick := minf(tb.size.x, tb.size.y)
	var inside := tb.closest_point(e.pos) + fw * (thick + 4.0)
	inside = sim._ground(inside)
	var inside_list: Array = e.user["sim.inside"]
	var limit: int = e.def().get("carries", 40)
	var crossed := 0
	var waiting := 0
	for s: Unit in carried.alive:
		if s.climb_t == -2.0:
			crossed += 1
			continue
		if s.mode == Unit.M_HIDDEN and s.climb_t > 0.0:
			if now >= s.climb_t:
				# out over the bridge and down into the enemy's ward
				s.climb_t = -2.0
				s.visible = true
				s.mode = Unit.M_FORM
				s.pos = top + Vector3(randf_range(-1.2, 1.2), 0, 0)
				var land := inside + Vector3(randf_range(-5, 5), 0, randf_range(-5, 5))
				var hv := land - s.pos
				hv.y = 0.0
				var t := 0.9
				s.airborne = true
				s.knock = Vector3(hv.x / t, (land.y - s.pos.y + 0.5 * 9.81 * t * t) / t, hv.z / t)
				sim.mark_knock(s)
				inside_list.erase(s)
			continue
		if inside_list.size() >= limit:
			waiting += 1
			continue
		if s.mode == Unit.M_FIGHT:
			continue
		var dd := Vector2(s.pos.x - rear.x, s.pos.z - rear.z).length()
		if dd < 2.5:
			s.mode = Unit.M_HIDDEN
			s.visible = false
			sim.freeze(s)
			s.pos = e.pos
			s.climb_t = now + 2.0 + inside_list.size() * 0.35
			inside_list.append(s)
		elif s.mode != Unit.M_PATH:
			sim.move_soldier(s, rear, true)
			waiting += 1
	if crossed > 0 and crossed >= carried.alive.size():
		# everyone is over: the regiment fights on inside the walls
		carried.crossing = false
		carried.carried_by = null
		carried.anchor = inside
		carried.ayaw = e.yaw
		carried.basis = Basis(Vector3.UP, e.yaw)
		for s: Unit in carried.alive:
			s.climb_t = -1.0
		carried.slots_dirty = true
		var target: Building = null
		var bd := INF
		if Game.economy:
			for b: Building in Game.economy.buildings:
				if b.alive and Game.enemies(b.faction, carried.faction) and not b.is_wall():
					var d2 := b.pos.distance_squared_to(inside)
					if d2 < bd:
						bd = d2
						target = b
		var foe: Soldier = sim.nearest_enemy(inside, carried.faction, 80.0)
		sim._ai_issuing = carried.ai_goal != &""
		if foe and foe.regiment:
			sim.order_attack([carried], foe.regiment)
		elif target:
			sim.order_attack_building([carried], target)
		else:
			sim.order_move([carried], inside + fw * 10.0, e.yaw)
		sim._ai_issuing = false
		e.user.erase("sim.carried")


# ----------------------------------------------------------------------------- crew
func _crew(e: SiegeEngine, now: float) -> void:
	var r: Troop = e.crew
	if r == null:
		return
	var d: Dictionary = e.def()
	var hidden: bool = d.get("crew_hidden", false)
	var fw := Vector3(sin(e.yaw), 0, cos(e.yaw))
	var rt := Vector3(fw.z, 0, -fw.x)
	var rad := radius_of(e)
	var moving := e.vel.length_squared() > 0.01 or _moving(e)
	var reloading := now - float(e.user["sim.fire_t"]) < float(d.get("missile", {}).get("reload", 0.0)) * 0.8
	var k := 0
	for s: Unit in r.alive:
		if s.mode == Unit.M_FIGHT or s.mode == Unit.M_FLEE:
			continue
		if hidden:
			if s.mode != Unit.M_HIDDEN:
				if s.pos.distance_to(e.pos) < rad + 1.5:
					_hide(s, e)
				else:
					s.mode = Unit.M_CREW
					s.goal = e.pos
			else:
				s.pos = e.pos
			k += 1
			continue
		if s.mode != Unit.M_CREW:
			s.mode = Unit.M_CREW
			s.engine = e
		var off: Vector3
		if moving:
			off = rt * ((k % 4 - 1.5) * 1.0) - fw * (rad + 0.6 + (k / 4) * 1.1)
		else:
			var side := 1.0 if k % 2 == 0 else -1.0
			off = rt * side * (rad * 0.6 + 0.8 + (k / 4) * 0.8) - fw * (rad * 0.3 + (k / 2 % 2) * 1.4)
		s.goal = e.pos + off
		if not moving and reloading and s.pos.distance_squared_to(s.goal) < 1.0 and now >= s.lock_until:
			if s.anim != &"Work":
				s.play(&"Work", randf_range(0.9, 1.1))
		k += 1


# ----------------------------------------------------------------------------- wrecks
func _step_wrecks(dt: float) -> void:
	var i := _wrecks.size() - 1
	while i >= 0:
		var w: Array = _wrecks[i]
		var e: SiegeEngine = w[0]
		w[1] = float(w[1]) + dt
		var t: float = w[1]
		if e.node:
			if t < 3.0:
				e.node.rotate_object_local(Vector3.RIGHT, dt * 0.08)
				e.node.position.y -= dt * 0.25
			if t > 3.0 and not e.user.has("sim.darkened"):
				e.user["sim.darkened"] = true
				_darken(e.node)
		if t > 150.0:
			if e.user.has("sim.fire_id") and Game.fx:
				Game.fx.stop_fire(e.user["sim.fire_id"])
			if e.node:
				e.node.queue_free()
				e.node = null
			_wrecks.remove_at(i)
		i -= 1


func _darken(n: Node) -> void:
	if n is GeometryInstance3D:
		var m := StandardMaterial3D.new()
		m.albedo_color = Color(0.12, 0.1, 0.08)
		m.roughness = 1.0
		(n as GeometryInstance3D).material_override = m
	for c in n.get_children():
		_darken(c)
