extends RefCounted
## Starting state for every battle mode.
##  conquest: one keep per side + 6 workers (one in three uses the female alt model) + the
##            culture's general; fallback resources if the world module placed none.
##  field:    armies from setup.sides[i].army (or a default host) in a battle line:
##            skirmish screen of missiles, main infantry line (heavy foot in a second line
##            when large), cavalry on both wings, general and support behind, engines at the rear.
##  siege:    the defender (side with "defender": true, else faction 1) holds a walled town:
##            an octagonal ring of the culture's wall kit with corner towers, a main gate facing
##            the besiegers and a postern behind, the keep, houses, barracks, range, a garrison
##            and workers. The attacker camps ~340 m away with its army, a siege train
##            (rams, tower, trebuchets, mangonels), a siege workshop and a few workers.

const DEFAULT_FIELD := {
	&"crusader": [{"unit": &"KingsRetinue", "count": 1}, {"unit": &"Spearmen", "count": 6},
		{"unit": &"MenAtArms", "count": 4}, {"unit": &"Axemen", "count": 3}, {"unit": &"Archers", "count": 5},
		{"unit": &"Knights", "count": 4}, {"unit": &"Sergeants", "count": 2}, {"unit": &"Trebuchet", "count": 1}],
	&"sultanate": [{"unit": &"SultansHalqa", "count": 1}, {"unit": &"Ahdath", "count": 6},
		{"unit": &"Jandariya", "count": 3}, {"unit": &"Ghilman", "count": 3}, {"unit": &"Bowmen", "count": 5},
		{"unit": &"Mamluks", "count": 3}, {"unit": &"HorseArchers", "count": 3}, {"unit": &"CamelArchers", "count": 2},
		{"unit": &"Mangonel", "count": 1}],
}
const DEFAULT_SIEGE_ATTACK := {
	&"crusader": [{"unit": &"KingsRetinue", "count": 1}, {"unit": &"Spearmen", "count": 4},
		{"unit": &"MenAtArms", "count": 3}, {"unit": &"Axemen", "count": 2}, {"unit": &"Archers", "count": 4},
		{"unit": &"Knights", "count": 2}, {"unit": &"Sergeants", "count": 1}, {"unit": &"BatteringRam", "count": 1},
		{"unit": &"SiegeTower", "count": 1}, {"unit": &"Trebuchet", "count": 2}, {"unit": &"Mangonel", "count": 2}],
	&"sultanate": [{"unit": &"SultansHalqa", "count": 1}, {"unit": &"Ahdath", "count": 4},
		{"unit": &"Ghilman", "count": 3}, {"unit": &"Jandariya", "count": 2}, {"unit": &"Bowmen", "count": 4},
		{"unit": &"Mamluks", "count": 2}, {"unit": &"HorseArchers", "count": 1}, {"unit": &"BatteringRam", "count": 1},
		{"unit": &"SiegeTower", "count": 1}, {"unit": &"Trebuchet", "count": 2}, {"unit": &"Mangonel", "count": 2}],
}
const DEFAULT_SIEGE_DEFEND := {
	&"crusader": [{"unit": &"KingsRetinue", "count": 1}, {"unit": &"Spearmen", "count": 3},
		{"unit": &"MenAtArms", "count": 2}, {"unit": &"Archers", "count": 4}, {"unit": &"Sergeants", "count": 1},
		{"unit": &"Ballista", "count": 1}],
	&"sultanate": [{"unit": &"SultansHalqa", "count": 1}, {"unit": &"Ahdath", "count": 3},
		{"unit": &"Ghilman", "count": 2}, {"unit": &"Bowmen", "count": 4}, {"unit": &"Mamluks", "count": 1},
		{"unit": &"Mangonel", "count": 1}],
}
const TOWN_RADIUS := 72.0
const CAMP_DIST := 340.0

var eco


func _init(e) -> void:
	eco = e


func run(setup: BattleSetup) -> void:
	var slots: Array = Game.terrain.start_slots()
	if slots.is_empty():
		var d := setup.map_size * 0.33
		slots = [{"pos": Vector3(-d, 0, -d), "yaw": PI * 0.25}, {"pos": Vector3(d, 0, d), "yaw": -PI * 0.75}]
	_handicaps(setup)
	match setup.mode:
		&"field":
			_field(setup, slots)
		&"siege":
			_siege(setup, slots)
		_:
			_conquest(setup, slots)


func _handicaps(_setup: BattleSetup) -> void:
	for f in Game.factions:
		if not f.is_ai:
			continue
		var diff: int = clampi(int(eco.difficulty_of.get(f.id, 1)), 0, 3)
		eco.gather_bonus[f.id] = [0.85, 1.0, 1.1, 1.25][diff]
		eco.build_bonus[f.id] = [0.9, 1.0, 1.1, 1.2][diff]
		eco.prod.train_bonus[f.id] = [0.85, 1.0, 1.1, 1.2][diff]
		var res_mult: float = [1.0, 1.0, 1.2, 1.5][diff]
		for k in f.resources:
			f.resources[k] = float(f.resources[k]) * res_mult


# ===========================================================================
# Conquest
# ===========================================================================
func _conquest(_setup: BattleSetup, slots: Array) -> void:
	for f in Game.factions:
		var slot: Dictionary = slots[f.id % slots.size()]
		var yaw: float = slot.yaw
		var cul := f.cdef()
		var keep_type: StringName = cul.get("keep", &"RoyalKeep")
		var pos := find_spot(keep_type, f.id, slot.pos, yaw, 0.0, 80.0)
		f.start_pos = pos
		f.start_yaw = yaw
		print("RTS start F%d %s keep at (%.0f, %.0f) yaw %.2f" % [f.id, f.culture, pos.x, pos.z, yaw])
		var keep: Building = eco.place(keep_type, f.id, pos, yaw, true)
		f.keep = keep
		var fwd := Vector3(sin(yaw), 0, cos(yaw))
		var side := Vector3(cos(yaw), 0, -sin(yaw))
		var nw := 6
		var diff: int = int(eco.difficulty_of.get(f.id, 1))
		if f.is_ai:
			nw += [0, 0, 2, 4][clampi(diff, 0, 3)]
		spawn_workers(f, nw, keep)
		# Campaign battles bring the warband that marched here (setup.sides[i].army); its lord's
		# retinue replaces the default general.
		var sd: Dictionary = _setup.sides[f.id] if f.id < _setup.sides.size() else {}
		var army: Array = sd.get("army", [])
		var has_hero := false
		for e in army:
			if Defs.unit(e.get("unit", &"")).get("hero", false):
				has_hero = true
		var gen: StringName = cul.get("general", &"")
		if gen != &"" and not has_hero:
			Game.sim.spawn_regiment(gen, f.id, Game.terrain.ground(pos + fwd * 36.0 + side * 8.0), yaw)
		if not army.is_empty():
			deploy_army(f.id, army, _land(pos + fwd * 70.0, pos), yaw)
	eco.res_spawn.ensure_starts()


func spawn_workers(f: Faction, n: int, near: Building) -> Array[Soldier]:
	var out: Array[Soldier] = []
	var cul := f.cdef()
	var wtype: StringName = cul.get("worker", &"Peasant")
	var alts: Array = Defs.unit(wtype).get("alt_models", [])
	for i in n:
		var a := (float(i) / maxf(1.0, n - 1.0) - 0.5) * 2.2
		var p := near.pos + near.basis() * Vector3(sin(a) * (near.size.x * 0.5 + 6.0), 0, near.size.y * 0.5 + 5.0 + cos(a) * 3.0)
		if Game.nav and not Game.nav.is_walkable(p, f.id):
			p = Game.nav.nearest_walkable(p, f.id, 30.0)
		var model: StringName = &""
		if i % 3 == 2 and not alts.is_empty():
			model = alts[(i / 3) % alts.size()]
		var s: Soldier = Game.sim.spawn_soldier(wtype, f.id, Game.terrain.ground(p), near.yaw, null, model)
		if s:
			out.append(s)
	return out


## Spiral search for a valid spot (spot rules only, no build-range check).
func find_spot(type: StringName, fid: int, center: Vector3, yaw: float, rmin: float, rmax: float, margin := 0.0) -> Vector3:
	if eco.spot_reason(type, fid, center, yaw, margin, false) == "" and rmin <= 0.0:
		return center
	var r := maxf(rmin, 6.0)
	while r <= rmax:
		var steps := maxi(8, int(TAU * r / 8.0))
		for i in steps:
			var a := float(i) / steps * TAU
			var p: Vector3 = Game.terrain.ground(center + Vector3(sin(a), 0, cos(a)) * r)
			if eco.spot_reason(type, fid, p, yaw, margin, false) == "":
				return p
		r += 6.0
	return center


# ===========================================================================
# Field battle
# ===========================================================================
func _field(setup: BattleSetup, slots: Array) -> void:
	var a: Vector3 = slots[0].pos
	var b: Vector3 = slots[1 % slots.size()].pos
	var mid := (a + b) * 0.5
	var axis := b - a
	axis.y = 0.0
	axis = axis.normalized() if axis.length() > 1.0 else Vector3(0, 0, 1)
	var sep := clampf(setup.map_size * 0.15, 160.0, 300.0)
	var n := Game.factions.size()
	for f in Game.factions:
		var center: Vector3
		if n == 2:
			center = mid + axis * (sep if f.id == 1 else -sep)
		else:
			var ang := atan2(axis.x, axis.z) + TAU * f.id / n + PI
			center = mid + Vector3(sin(ang), 0, cos(ang)) * sep
		center = _land(center, mid)
		var yaw := atan2(mid.x - center.x, mid.z - center.z)
		var side: Dictionary = setup.sides[f.id] if f.id < setup.sides.size() else {}
		var army: Array = side.get("army", [])
		if army.is_empty():
			army = DEFAULT_FIELD.get(f.culture, DEFAULT_FIELD[&"crusader"])
		deploy_army(f.id, army, center, yaw)
		f.start_pos = center
		f.start_yaw = yaw


func _land(p: Vector3, toward: Vector3) -> Vector3:
	var q := p
	for i in 20:
		if not Game.terrain.is_water(q.x, q.z) and Game.terrain.slope(q.x, q.z) < 0.4 and (Game.nav == null or Game.nav.is_walkable(q)):
			return Game.terrain.ground(q)
		q = q.lerp(toward, 0.08)
	return Game.terrain.ground(p)


static func classify(unit: StringName) -> StringName:
	var d := Defs.unit(unit)
	if d.get("general", false):
		return &"general"
	var role: StringName = d.get("role", &"infantry")
	match role:
		&"cavalry":
			return &"skirmish" if d.get("skirmish", false) else &"cavalry"
		&"ranged":
			return &"ranged"
		&"siege":
			return &"siege"
		&"support", &"hero":
			return &"support"
	return &"infantry"


static func frontage(unit: StringName) -> float:
	var d := Defs.unit(unit)
	var sc := Game.setup.army_scale if Game.setup else 1.0
	var size := Defs.regiment_size(unit, sc)
	if d.get("role", &"") == &"siege":
		return 14.0
	var files := mini(size, int(d.get("files", 10)))
	return float(files) * float(d.get("spacing", 1.25)) + 5.0


## Deploy an army in a battle line facing yaw. Returns the regiments.
func deploy_army(fid: int, army: Array, center: Vector3, yaw: float) -> Array[Regiment]:
	var groups := {&"infantry": [], &"heavy": [], &"ranged": [], &"cavalry": [], &"skirmish": [],
		&"general": [], &"support": [], &"siege": []}
	for e in army:
		for k in int(e.get("count", 1)):
			var u: StringName = e.unit
			if Defs.unit(u).is_empty():
				continue
			var g := classify(u)
			groups[g].append(u)
	# a large infantry force forms two lines: heavy foot behind the spears
	if groups[&"infantry"].size() > 7:
		var keep_front: Array = []
		for u in groups[&"infantry"]:
			var d := Defs.unit(u)
			if d.get("bonus_cav", 0.0) > 0.0 or keep_front.size() < 4:
				keep_front.append(u)
			else:
				groups[&"heavy"].append(u)
		groups[&"infantry"] = keep_front
	var fwd := Vector3(sin(yaw), 0, cos(yaw))
	var side := Vector3(cos(yaw), 0, -sin(yaw))
	var out: Array[Regiment] = []
	var inf_w := _row_width(groups[&"infantry"])
	out.append_array(_row(fid, groups[&"infantry"], center, fwd, side, 0.0, 0.0, yaw))
	out.append_array(_row(fid, groups[&"heavy"], center, fwd, side, -24.0, 0.0, yaw))
	out.append_array(_row(fid, groups[&"ranged"], center, fwd, side, 26.0, 0.0, yaw))
	# cavalry on the wings, horse archers forward on the wings
	var cav: Array = groups[&"cavalry"]
	var left: Array = []
	var right: Array = []
	for i in cav.size():
		(left if i % 2 == 0 else right).append(cav[i])
	var sk: Array = groups[&"skirmish"]
	for i in sk.size():
		(right if i % 2 == 0 else left).append(sk[i])
	var wing_off := inf_w * 0.5 + 22.0
	out.append_array(_row(fid, left, center, fwd, side, -4.0, -(wing_off + _row_width(left) * 0.5), yaw))
	out.append_array(_row(fid, right, center, fwd, side, -4.0, wing_off + _row_width(right) * 0.5, yaw))
	out.append_array(_row(fid, groups[&"support"], center, fwd, side, -44.0, 0.0, yaw))
	out.append_array(_row(fid, groups[&"general"], center, fwd, side, -58.0, 0.0, yaw))
	out.append_array(_row(fid, groups[&"siege"], center, fwd, side, -80.0, 0.0, yaw))
	return out


func _row_width(units: Array) -> float:
	var w := 0.0
	for u in units:
		w += frontage(u)
	return w


func _row(fid: int, units: Array, center: Vector3, fwd: Vector3, side: Vector3, depth: float, lateral: float, yaw: float) -> Array[Regiment]:
	var out: Array[Regiment] = []
	if units.is_empty():
		return out
	var w := _row_width(units)
	# very wide rows fold into two ranks of regiments
	var rows: Array = [units]
	if w > 520.0:
		var h := units.size() / 2
		rows = [units.slice(0, h), units.slice(h)]
	var dz := 0.0
	for row: Array in rows:
		var rw := _row_width(row)
		var x := -rw * 0.5 + lateral
		for u in row:
			var fw := frontage(u)
			var p: Vector3 = center + fwd * (depth + dz) + side * (x + fw * 0.5)
			p = _land(p, center)
			var r: Regiment = Game.sim.spawn_regiment(u, fid, p, yaw)
			if r:
				out.append(r)
			x += fw
		dz -= 20.0
	return out


# ===========================================================================
# Siege
# ===========================================================================
func _siege(setup: BattleSetup, slots: Array) -> void:
	var defender := 1 if Game.factions.size() > 1 else 0
	for i in setup.sides.size():
		var sd: Dictionary = setup.sides[i]
		var role := StringName(str(sd.get("siege_role", "")))
		if sd.get("defender", false) or role == &"defender":
			defender = i
			break
		if role == &"attacker" and Game.factions.size() > 1:
			defender = 1 - mini(i, 1)   # the other side holds the town
	var attacker := 0 if defender != 0 else 1
	var df := Game.faction(defender)
	var af := Game.faction(attacker)
	var town: Vector3 = Game.terrain.ground(slots[defender % slots.size()].pos)
	var far: Vector3 = slots[attacker % slots.size()].pos
	var dir := far - town
	dir.y = 0.0
	dir = dir.normalized() if dir.length() > 1.0 else Vector3(0, 0, 1)
	var camp := _land(town + dir * CAMP_DIST, town)
	var face := atan2(dir.x, dir.z)
	var info := {"defender": defender, "attacker": attacker, "town": town, "radius": TOWN_RADIUS,
		"camp": camp, "gates": [], "walls": []}
	eco.siege_info = info
	# --- town ---------------------------------------------------------------
	_build_town(df, town, face, info)
	df.start_pos = town
	df.start_yaw = face
	var dside: Dictionary = setup.sides[defender] if defender < setup.sides.size() else {}
	var garrison: Array = dside.get("army", [])
	if garrison.is_empty():
		garrison = DEFAULT_SIEGE_DEFEND.get(df.culture, DEFAULT_SIEGE_DEFEND[&"crusader"])
	_garrison(df.id, garrison, town, face)
	df.add(&"stone", 600.0)
	df.add(&"wood", 400.0)
	# --- besiegers ---------------------------------------------------------
	if af:
		var ayaw := atan2(town.x - camp.x, town.z - camp.z)
		af.start_pos = camp
		af.start_yaw = ayaw
		var aside: Dictionary = setup.sides[attacker] if attacker < setup.sides.size() else {}
		var army: Array = aside.get("army", [])
		if army.is_empty():
			army = DEFAULT_SIEGE_ATTACK.get(af.culture, DEFAULT_SIEGE_ATTACK[&"crusader"])
		var fwd := Vector3(sin(ayaw), 0, cos(ayaw))
		var troops: Array = []
		var train: Array = []
		for e in army:
			if Defs.unit(e.unit).get("role", &"") == &"siege":
				train.append(e)
			else:
				troops.append(e)
		deploy_army(af.id, troops, camp, ayaw)
		_siege_train(af.id, train, camp + fwd * 55.0, ayaw)
		_camp_dressing(af, camp - fwd * 70.0, ayaw)
		var ws := _workshop_type(af.culture)
		if ws != &"":
			var wp := find_spot(ws, af.id, camp - fwd * 95.0, ayaw, 0.0, 60.0, 2.0)
			var w: Building = eco.place(ws, af.id, wp, ayaw, true)
			spawn_workers(af, 5, w)
		af.add(&"wood", 600.0)


func _workshop_type(culture: StringName) -> StringName:
	for k in Defs.buildings_of(culture):
		if Defs.building(k).get("role", &"") == &"workshop":
			return k
	return &""


func _build_town(f: Faction, town: Vector3, face: float, info: Dictionary) -> void:
	var cul := f.cdef()
	var wall: StringName = cul.get("wall", &"KingdomWall")
	var tower: StringName = cul.get("tower", &"KingdomTower")
	var gate: StringName = cul.get("gate", &"KingdomGate")
	var R := TOWN_RADIUS
	var corners: Array[Vector3] = []
	for k in 8:
		var a := face + (float(k) - 0.5) * TAU / 8.0
		corners.append(Game.terrain.ground(town + Vector3(sin(a), 0, cos(a)) * R))
	var walls: Array = []
	for k in 8:
		var c: Vector3 = corners[k]
		if not Game.terrain.is_water(c.x, c.z):
			var ty := face + (float(k) - 0.5) * TAU / 8.0
			eco.place(tower, f.id, c, ty, true)
	for k in 8:
		var c0: Vector3 = corners[k]
		var c1: Vector3 = corners[(k + 1) % 8]
		var d := c1 - c0
		d.y = 0.0
		var L := d.length()
		var dn := d / L
		var from := c0 + dn * 3.0
		var to := c1 - dn * 3.0
		var span := L - 6.0
		var n := maxi(1, int(round(span / 6.0)))
		var seg := span / n
		var yaw := atan2(d.x, d.z) + PI * 0.5
		var gate_i := n / 2 if (k == 0 or k == 4) else -1
		for i in n:
			var p := from + dn * (seg * (i + 0.5))
			if Game.terrain.is_water(p.x, p.z):
				continue
			var type := gate if i == gate_i else wall
			var b: Building = eco.place_ex(type, f.id, p, yaw, true, seg + 0.2)
			if b == null:
				continue
			if i == gate_i:
				b.user["rts.door_sign"] = 1.0
				info.gates.append(b)
			else:
				walls.append(b)
	info["walls"] = walls
	# keep and town
	var keep_type: StringName = cul.get("keep", &"RoyalKeep")
	var keep: Building = eco.place(keep_type, f.id, town, face, true)
	f.keep = keep
	var rng := RandomNumberGenerator.new()
	rng.seed = int(Game.setup.seed) * 31 + f.id
	var plan: Array[StringName] = []
	for k in Defs.buildings_of(f.culture):
		var d := Defs.building(k)
		match d.get("role", &""):
			&"house":
				plan.append(k)
				plan.append(k)
				plan.append(k)
			&"barracks", &"range", &"temple":
				plan.append(k)
	for type in plan:
		var ok := false
		for attempt in 30:
			var a := rng.randf() * TAU
			var r := rng.randf_range(24.0, R - 16.0)
			var p: Vector3 = Game.terrain.ground(town + Vector3(sin(a), 0, cos(a)) * r)
			var yaw := atan2(town.x - p.x, town.z - p.z) if rng.randf() < 0.5 else face
			if eco.spot_reason(type, f.id, p, yaw, 2.5, false) == "":
				eco.place(type, f.id, p, yaw, true)
				ok = true
				break
		if not ok:
			continue
	spawn_workers(f, 8, keep)


func _garrison(fid: int, army: Array, town: Vector3, face: float) -> void:
	var fwd := Vector3(sin(face), 0, cos(face))
	var side := Vector3(cos(face), 0, -sin(face))
	var units: Array = []
	for e in army:
		for k in int(e.get("count", 1)):
			if not Defs.unit(e.unit).is_empty():
				units.append(e.unit)
	var ranged_i := 0
	var inf_i := 0
	var other_i := 0
	for u in units:
		var g := classify(u)
		var p: Vector3
		var yaw := face
		match g:
			&"ranged":
				# along the front walls, then the flanks
				var a := face + (float(ranged_i % 5) - 2.0) * 0.32
				var rr := TOWN_RADIUS - 11.0 - float(ranged_i / 5) * 10.0
				p = town + Vector3(sin(a), 0, cos(a)) * rr
				yaw = a
				ranged_i += 1
			&"infantry":
				p = town + fwd * (TOWN_RADIUS - 26.0 - float(inf_i / 3) * 12.0) + side * (float(inf_i % 3) - 1.0) * 16.0
				inf_i += 1
			&"siege":
				p = town + fwd * (TOWN_RADIUS - 24.0) + side * (24.0 if other_i % 2 == 0 else -24.0)
				other_i += 1
			_:
				p = town - fwd * 22.0 + side * (float(other_i % 3) - 1.0) * 18.0
				other_i += 1
		p = _land(p, town)
		if Game.nav and not Game.nav.is_walkable(p, fid):
			p = Game.nav.nearest_walkable(p, fid, 20.0)
		Game.sim.spawn_regiment(u, fid, Game.terrain.ground(p), yaw)


func _siege_train(fid: int, train: Array, at: Vector3, yaw: float) -> void:
	var units: Array = []
	for e in train:
		for k in int(e.get("count", 1)):
			units.append(e.unit)
	var side := Vector3(cos(yaw), 0, -sin(yaw))
	var fwd := Vector3(sin(yaw), 0, cos(yaw))
	var n := units.size()
	for i in n:
		var u: StringName = units[i]
		var depth := -20.0 if u in [&"Trebuchet", &"Mangonel", &"Ballista"] else 0.0
		var p := at + side * ((float(i) - (n - 1) * 0.5) * 18.0) + fwd * depth
		Game.sim.spawn_regiment(u, fid, _land(p, at), yaw)


func _camp_dressing(f: Faction, at: Vector3, yaw: float) -> void:
	## Tents, wagons and stores behind the besieging army (scenery only).
	var root := Node3D.new()
	root.name = "SiegeCamp%d" % f.id
	eco.add_child(root)
	var tent: StringName = &"CaravanTent" if f.culture == &"sultanate" else &"Camp"
	var items := [[tent, Vector2(-14, 0)], [tent, Vector2(0, -6)], [tent, Vector2(14, 0)], [tent, Vector2(-26, -12)],
		[tent, Vector2(26, -12)], [&"Wagon", Vector2(-6, 12)], [&"Wagon", Vector2(8, 13)], [&"Crates", Vector2(0, 10)],
		[&"Barrels", Vector2(3, 9)], [&"Ammunition", Vector2(-18, 14)], [&"Timber", Vector2(20, 14)],
		[&"Hay", Vector2(-30, 4)], [&"Spears", Vector2(30, 4)]]
	var b := Basis(Vector3.UP, yaw)
	for it in items:
		var path := Defs.prop_path(it[0])
		if not ResourceLoader.exists(path):
			continue
		var n: Node3D = eco.scene(path).instantiate()
		var o: Vector2 = it[1]
		var p := at + b * Vector3(o.x, 0, o.y)
		if Game.terrain.is_water(p.x, p.z):
			n.free()
			continue
		root.add_child(n)
		n.global_position = Game.terrain.ground(p)
		n.rotation.y = yaw + randf_range(-0.4, 0.4)
		Game.terrain.clear_area(p, 3.0)
