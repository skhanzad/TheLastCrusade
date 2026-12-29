class_name SimApi
extends Node
## CONTRACT for the battle simulation (res://sim/sim.gd must `extends SimApi`).
## This base is a small working baseline (O(n^2) queries, simple melee) so other
## modules can be tested before the real sim lands. The real sim must keep every
## public method signature and emit the same Game signals.
## Runs in _process with process_priority = -10 (after avatar input, before renderer).

var soldiers: Array[Soldier] = []       ## alive soldiers
var corpses: Array[Soldier] = []        ## dead, still drawn (oldest removed past a cap)
var regiments: Array[Regiment] = []
var engines: Array[SiegeEngine] = []
var max_corpses := 6000
var _reg_id := 0


func start() -> void:
	process_priority = -10


# ---------------------------------------------------------------------------
# Spawning
# ---------------------------------------------------------------------------
func spawn_soldier(type: StringName, faction: int, pos: Vector3, yaw := 0.0, regiment: Regiment = null, model_override: StringName = &"") -> Soldier:
	var d: Dictionary = Defs.unit(type)
	var s := Soldier.new()
	s.uid = Game.next_uid()
	s.type = type
	s.faction = faction
	s.regiment = regiment
	s.role = d.get("role", &"infantry")
	s.model = model_override if model_override != &"" else d.get("model", &"Spearman")
	s.mount = d.get("mount", &"")
	s.max_hp = d.get("hp", 50.0)
	s.hp = s.max_hp
	s.armor = d.get("armor", 0.0)
	s.attack = d.get("attack", 5.0)
	s.defense = d.get("defense", 5.0)
	s.charge_bonus = d.get("charge", 0.0)
	s.bonus_vs_cav = d.get("bonus_cav", 0.0)
	s.pierce = d.get("pierce", false)
	s.shield = d.get("shield", 0.0)
	s.speed_walk = d.get("speed", 1.4)
	s.speed_run = d.get("run", 3.5)
	s.mass = d.get("mass", 80.0)
	if d.has("missile"):
		s.missile_range = d.missile.range
		s.missile_damage = d.missile.damage
		s.reload = d.missile.reload
		s.ammo = d.missile.ammo
	if s.is_mounted():
		s.radius = Defs.MOUNTS[s.mount].radius
		s.play_mount(&"Idle")
		s.play(&"Ride")
	s.pos = Game.terrain.ground(pos)
	s.yaw = yaw
	s.idx = soldiers.size()
	soldiers.append(s)
	Game.soldier_spawned.emit(s)
	return s


func spawn_regiment(type: StringName, faction: int, pos: Vector3, yaw := 0.0, size := -1) -> Regiment:
	var d: Dictionary = Defs.unit(type)
	var r := Regiment.new()
	_reg_id += 1
	r.id = _reg_id
	r.type = type
	r.faction = faction
	r.name = d.get("name", String(type))
	r.files = d.get("files", 10)
	r.spacing = d.get("spacing", 1.25)
	r.rank_spacing = r.spacing * 1.15
	r.morale = d.get("morale", 1.0)
	r.fire_ammo = int(d.get("fire_arrows", 0))
	var count := size if size > 0 else Defs.regiment_size(type, Game.setup.army_scale if Game.setup else 1.0)
	r.initial_size = count
	r.center = pos
	r.facing = yaw
	r.order_pos = pos
	r.order_yaw = yaw
	var basis := Basis(Vector3.UP, yaw)
	var variants: Array = d.get("models", [])   ## Defs "models": per-soldier body variants
	for i in count:
		var file := i % r.files
		var rank := i / r.files
		var slot := Vector2((file - (mini(count, r.files) - 1) * 0.5) * r.spacing, -rank * r.rank_spacing)
		var p: Vector3 = pos + basis * Vector3(slot.x, 0, slot.y)
		var model := &""
		if i == 0 and d.has("leader_model"):
			model = d.leader_model
		elif variants.size() > 1:
			model = variants[randi() % variants.size()]
		var s := spawn_soldier(type, faction, p, yaw, r, model)
		s.slot = slot
		s.is_leader = i == 0 and d.has("leader_model")
		r.soldiers.append(s)
	r.leader = r.soldiers[0] if r.soldiers else null
	regiments.append(r)
	Game.regiment_created.emit(r)
	return r


func remove_soldier(s: Soldier) -> void:
	soldiers.erase(s)
	corpses.erase(s)
	if s.regiment:
		s.regiment.soldiers.erase(s)
	Game.soldier_removed.emit(s)


# ---------------------------------------------------------------------------
# Orders
# ---------------------------------------------------------------------------
## Move regiments. Several regiments are placed side by side along `width` metres
## centred on pos (width <= 0: natural frontage).
func order_move(regs: Array, pos: Vector3, yaw: float, width := -1.0, run := false, append := false) -> void:
	var total := 0.0
	for r: Regiment in regs:
		total += r.files * r.spacing + 3.0
	var right := Basis(Vector3.UP, yaw) * Vector3.LEFT
	var x := -total * 0.5
	for r: Regiment in regs:
		var w := r.files * r.spacing + 3.0
		var p: Vector3 = pos + right * (x + w * 0.5)
		x += w
		r.run = run
		r.set_order(Regiment.Order.MOVE, p, yaw, null, null, append)


func order_attack(regs: Array, target: Regiment, run := true, append := false) -> void:
	for r: Regiment in regs:
		r.run = run
		r.set_order(Regiment.Order.ATTACK, target.center, 0.0, target, null, append)


func order_attack_building(regs: Array, b: Building, append := false) -> void:
	for r: Regiment in regs:
		r.run = true
		r.set_order(Regiment.Order.ATTACK, b.pos, 0.0, null, b, append)


## Fire arrows: bow/crossbow regiments with Defs "fire_arrows" > 0 switch to fire arrows.
## Each volley spends one fire_ammo. Fire arrows light what they hit: buildings, siege
## engines, dry grass and brush (the fire then spreads; see ARCHITECTURE.md "Fire").
func set_fire_arrows(regs: Array, on: bool) -> void:
	for r: Regiment in regs:
		r.fire_arrows = on and r.fire_ammo > 0


func order_halt(regs: Array) -> void:
	for r: Regiment in regs:
		r.set_order(Regiment.Order.NONE, r.center, r.facing)
		r.order_pos = r.center


## Hand regiments to the sim's tactical AI (sim/tactics). The RTS strategic AI and field
## battles use this; the sim then forms up, picks targets, flanks, skirmishes, pursues.
## goal: &"attack" (advance on pos and destroy what is there), &"defend" (hold an area
## around pos, engage intruders), &"hold" (stay in formation, fight only in reach),
## &"retreat" (fall back to pos). Player regiments are never auto-commanded unless passed here.
func ai_command(faction: int, regs: Array, goal: StringName, pos: Vector3) -> void:
	for r: Regiment in regs:
		if r.faction != faction:
			continue
		var yaw := atan2(pos.x - r.center.x, pos.z - r.center.z)
		match goal:
			&"attack":
				var foe := nearest_enemy(pos, faction, 400.0)
				if foe and foe.regiment:
					order_attack([r], foe.regiment)
				else:
					order_move([r], pos, yaw, -1.0, false)
			&"retreat":
				order_move([r], pos, yaw, -1.0, true)
			_:
				order_move([r], pos, yaw, -1.0, false)


## Individual movement (workers, civilians, stragglers). Sim paths and steers.
func move_soldier(s: Soldier, to: Vector3, run := false) -> void:
	s.goal = to
	s.has_goal = true
	s.running = run
	s.user["path"] = Game.nav.find_path(s.pos, to, s.faction) if Game.nav else PackedVector3Array()
	s.user["path_i"] = 1


func stop_soldier(s: Soldier) -> void:
	s.has_goal = false
	s.user.erase("path")


# ---------------------------------------------------------------------------
# Damage
# ---------------------------------------------------------------------------
## Apply a blow. Armour reduces it (pierce ignores half). Emits soldier_hit, may kill.
func damage(s: Soldier, amount: float, attacker: Soldier = null, dir := Vector3.ZERO, kind: StringName = &"blade") -> void:
	if not s.alive:
		return
	var arm := s.armor * (0.5 if (attacker and attacker.pierce) else 1.0)
	var dealt := amount * 10.0 / (10.0 + arm)
	s.hp -= dealt
	s.blood = minf(1.0, s.blood + dealt / s.max_hp * 0.8)
	Game.soldier_hit.emit(s, attacker, dealt, s.pos + Vector3.UP * 1.3, dir, kind)
	if s.hp <= 0.0:
		kill(s, attacker, dir, kind)
	elif not s.embodied:
		s.play(&"Hit", 1.0, true)


func kill(s: Soldier, killer: Soldier = null, dir := Vector3.ZERO, kind: StringName = &"blade") -> void:
	if not s.alive:
		return
	s.alive = false
	s.hp = 0.0
	s.state = Soldier.State.DEAD
	s.death_time = Game.time
	s.killer = killer
	s.vel = Vector3.ZERO
	s.play(&"Death1" if randf() < 0.5 else &"Death2", 1.0, true)
	if s.is_mounted():
		s.play_mount(&"Death", 1.0, true)
	soldiers.erase(s)
	corpses.append(s)
	if killer and killer.regiment:
		killer.regiment.kills += 1
	Game.soldier_died.emit(s, killer, dir, kind)
	if s.regiment and s.regiment.alive_count() == 0:
		regiments.erase(s.regiment)
		Game.regiment_destroyed.emit(s.regiment)
	while corpses.size() > max_corpses:
		var old: Soldier = corpses.pop_front()
		Game.soldier_removed.emit(old)


## Area knock/damage: boulders, charges, collapses, explosions.
func impulse(center: Vector3, radius: float, force: float, dmg: float, attacker_faction := -1, kind: StringName = &"crush") -> void:
	for s in query(center, radius):
		if attacker_faction >= 0 and s.faction == attacker_faction and kind != &"crush":
			continue
		var away := s.pos - center
		away.y = 0
		var f := 1.0 - away.length() / radius
		var dir := away.normalized() if away.length() > 0.01 else Vector3.FORWARD
		s.knock += (dir + Vector3.UP * 0.6) * force * f * (80.0 / s.mass)
		damage(s, dmg * f, null, dir, kind)


## Shove one soldier (shield bash, kick, charge contact, avatar hits): adds a velocity change
## in m/s. Callers scale by mass themselves (e.g. * 80 / s.mass). Dead men fly as corpses.
func knock(s: Soldier, force: Vector3) -> void:
	if s != null:
		s.knock += force


## Ballistic missile with hit testing. Arrows/bolts/stones from any source.
func fire_projectile(kind: StringName, from: Vector3, to: Vector3, faction: int, dmg: float, shooter: Soldier = null, splash := 0.0, fire := false) -> void:
	Game.missile_fired.emit(kind, from, to, faction, 1)
	# baseline: resolves instantly at the target point
	var victims := query(to, maxf(splash, 1.2))
	for v in victims:
		if v.faction != faction:
			damage(v, dmg, shooter, (to - from).normalized(), &"arrow" if kind == &"arrow" else kind)
			if splash <= 0.0:
				break
	Game.projectile_impact.emit(kind, to, splash, faction, Game.terrain.surface(to.x, to.z) if Game.terrain else &"dirt")


## Scripted shot: a siege engine (SiegeEngine, or the Regiment crewing it) looses now at aim,
## ignoring reload, deployment and ammo; a ram swings at the gate or wall it is battering.
## Returns false when it cannot (no engine, dead, a siege tower). Baseline: no engines.
func engine_fire_now(_engine_or_regiment: Object, _aim: Vector3) -> bool:
	return false


# ---------------------------------------------------------------------------
# Queries
# ---------------------------------------------------------------------------
## Living soldiers within radius (2D distance). faction -2 = any faction.
func query(center: Vector3, radius: float, faction := -2) -> Array[Soldier]:
	var out: Array[Soldier] = []
	var r2 := radius * radius
	for s: Soldier in _near(center, radius):
		if faction != -2 and s.faction != faction:
			continue
		var dx := s.pos.x - center.x
		var dz := s.pos.z - center.z
		if dx * dx + dz * dz <= r2:
			out.append(s)
	return out


func query_enemies(center: Vector3, radius: float, of_faction: int) -> Array[Soldier]:
	var out: Array[Soldier] = []
	for s in query(center, radius):
		if Game.enemies(s.faction, of_faction):
			out.append(s)
	return out


func nearest_enemy(pos: Vector3, faction: int, radius: float) -> Soldier:
	var best: Soldier = null
	var bd := radius * radius
	for s: Soldier in _near(pos, radius):
		if not Game.enemies(s.faction, faction):
			continue
		var d := s.pos.distance_squared_to(pos)
		if d < bd:
			bd = d
			best = s
	return best


# baseline spatial grid (16 m buckets, rebuilt each frame)
var _grid := {}
const _CELL := 16.0


func _rebuild_grid() -> void:
	_grid.clear()
	for s in soldiers:
		var k := Vector2i(floori(s.pos.x / _CELL), floori(s.pos.z / _CELL))
		if _grid.has(k):
			_grid[k].append(s)
		else:
			_grid[k] = [s]


func _near(pos: Vector3, radius: float) -> Array:
	if _grid.is_empty():
		return soldiers
	var out := []
	var r := int(ceil(radius / _CELL))
	var c := Vector2i(floori(pos.x / _CELL), floori(pos.z / _CELL))
	for dz in range(-r, r + 1):
		for dx in range(-r, r + 1):
			var k := c + Vector2i(dx, dz)
			if _grid.has(k):
				out.append_array(_grid[k])
	return out


func regiment_at(pos: Vector3, radius := 3.0) -> Regiment:
	var best: Regiment = null
	var bd := radius * radius
	for s in soldiers:
		if s.regiment == null:
			continue
		var d := Vector2(s.pos.x - pos.x, s.pos.z - pos.z).length_squared()
		if d < bd:
			bd = d
			best = s.regiment
	return best


func soldier_at(pos: Vector3, radius := 1.5) -> Soldier:
	var best: Soldier = null
	var bd := radius * radius
	for s in soldiers:
		var d := Vector2(s.pos.x - pos.x, s.pos.z - pos.z).length_squared()
		if d < bd:
			bd = d
			best = s
	return best


func regiments_of(faction: int) -> Array[Regiment]:
	var out: Array[Regiment] = []
	for r in regiments:
		if r.faction == faction:
			out.append(r)
	return out


func soldiers_of(faction: int) -> Array[Soldier]:
	var out: Array[Soldier] = []
	for s in soldiers:
		if s.faction == faction:
			out.append(s)
	return out


# ---------------------------------------------------------------------------
# Baseline simulation
# ---------------------------------------------------------------------------
func _process(delta: float) -> void:
	var dt := Game.step(delta)
	if dt <= 0.0:
		return
	_rebuild_grid()
	for r in regiments:
		_regiment_tick(r, dt)
	for s in soldiers.duplicate():
		if s.alive and not s.embodied:
			_soldier_tick(s, dt)
	for s in corpses:
		if s.knock.length_squared() > 0.01:
			s.pos += s.knock * dt
			s.knock *= 0.9
			s.pos.y = Game.terrain.height(s.pos.x, s.pos.z)


func _regiment_tick(r: Regiment, _dt: float) -> void:
	var alive := r.alive_soldiers()
	if alive.is_empty():
		return
	var c := Vector3.ZERO
	for s in alive:
		c += s.pos
	r.center = c / alive.size()
	if r.order == Regiment.Order.ATTACK and r.order_regiment:
		if r.order_regiment.alive_count() == 0:
			r.next_order()
		else:
			r.order_pos = r.order_regiment.center
			r.order_yaw = atan2(r.order_pos.x - r.center.x, r.order_pos.z - r.center.z)
	var b := Basis(Vector3.UP, r.order_yaw)
	var i := 0
	for s in alive:
		var file := i % r.files
		var rank := i / r.files
		s.slot = Vector2((file - (mini(alive.size(), r.files) - 1) * 0.5) * r.spacing, -rank * r.rank_spacing)
		s.goal = r.order_pos + b * Vector3(s.slot.x, 0, s.slot.y)
		s.has_goal = true
		s.running = r.run
		i += 1
	r.facing = r.order_yaw


func _soldier_tick(s: Soldier, dt: float) -> void:
	s.cooldown -= dt
	if s.knock.length_squared() > 0.01:
		s.pos += s.knock * dt
		s.knock *= 0.85
	var foe := nearest_enemy(s.pos, s.faction, maxf(s.missile_range, 2.2) if s.role != &"worker" else 0.0)
	if foe:
		var to := foe.pos - s.pos
		s.yaw = atan2(to.x, to.z)
		var dist := to.length()
		if dist < 2.0 or s.missile_range <= 0.0:
			if dist < 2.0 and s.cooldown <= 0.0:
				s.play(&"RideAttack" if s.is_mounted() else Defs.STRIKE_CLIPS.pick_random(), 1.0, true)
				s.cooldown = 1.2
				if randf() * (s.attack + foe.defense) < s.attack:
					damage(foe, s.attack * 2.0, s, to.normalized(), &"blade")
				else:
					Game.blocked.emit(foe, s, foe.pos + Vector3.UP * 1.2)
			if dist < 2.0:
				return
		elif s.cooldown <= 0.0 and s.ammo > 0:
			s.play(&"RideShoot" if s.is_mounted() else &"Shoot", 1.0, true)
			s.cooldown = s.reload
			s.ammo -= 1
			fire_projectile(&"arrow", s.pos + Vector3.UP * 1.5, foe.pos + Vector3.UP, s.faction, s.missile_damage, s)
			return
	if s.has_goal:
		var to := s.goal - s.pos
		to.y = 0
		var d := to.length()
		var spd := s.speed_run if s.running else s.speed_walk
		if s.is_mounted() and s.running:
			spd = Defs.MOUNTS[s.mount].gallop
		if d > 0.3:
			var stepv := to / d * minf(spd * dt, d)
			s.pos += stepv
			s.yaw = lerp_angle(s.yaw, atan2(to.x, to.z), minf(1.0, dt * 6.0))
			if s.is_mounted():
				s.play(&"Ride")
				s.play_mount(&"Gallop" if s.running else &"Walk")
			else:
				s.play(&"Run" if s.running else &"Walk")
		else:
			if s.regiment:
				s.yaw = lerp_angle(s.yaw, s.regiment.order_yaw, minf(1.0, dt * 4.0))
			if s.is_mounted():
				s.play_mount(&"Idle")
			elif s.anim in [&"Walk", &"Run"]:
				s.play(&"Idle")
	s.pos.y = Game.terrain.height(s.pos.x, s.pos.z)
