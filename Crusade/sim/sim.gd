extends SimApi
## The Last Crusade - battle simulation. See sim/README.md.
## Hot path lives here (typed, allocation-free loops): per-frame integration + 2 m spatial
## hash, staggered steering (10 Hz) and thinking (4 Hz), melee strikes, cavalry contact,
## missile release. Helpers: regiments.gd (orders/formations), projectiles.gd, siege.gd,
## morale.gd, tactics.gd (AI). Soldiers/regiments are sim subclasses (unit.gd, troop.gd).

const Grid = preload("res://sim/grid.gd")
const Unit = preload("res://sim/unit.gd")
const Troop = preload("res://sim/troop.gd")
const Regs = preload("res://sim/regiments.gd")
const Missiles = preload("res://sim/projectiles.gd")
const SiegeSys = preload("res://sim/siege.gd")
const MoraleSys = preload("res://sim/morale.gd")
const Tactics = preload("res://sim/tactics.gd")

const STEER_HZ := 10.0
const THINK_HZ := 4.0
const GRAV := 9.81
const SEP_GAIN := 5.0

const M_FORM := 0
const M_FIGHT := 1
const M_PATH := 2
const M_FLEE := 3
const M_CREW := 4
const M_CHARGE := 5
const M_HIDDEN := 6
const M_BUILDING := 7
const M_IDLE := 8

## weapon kind, reach (m), attack interval (s). Defs may override with "weapon_kind", "reach".
const WEAPONS := {
	&"Peasant": [&"blunt", 1.3, 2.0], &"Fellah": [&"blunt", 1.3, 2.0],
	&"Spearmen": [&"pierce", 2.5, 1.7], &"Ahdath": [&"pierce", 2.5, 1.7],
	&"MenAtArms": [&"blade", 1.7, 1.8], &"Ghilman": [&"blade", 1.7, 1.7],
	&"Axemen": [&"chop", 1.9, 2.1], &"Jandariya": [&"chop", 2.3, 2.2],
	&"BaronsHousehold": [&"blade", 1.8, 1.8],
	&"Archers": [&"blade", 1.3, 1.9], &"Bowmen": [&"blade", 1.3, 1.9],
	&"Monks": [&"blunt", 1.4, 2.2], &"Physicians": [&"blunt", 1.4, 2.2],
	&"Bishop": [&"blunt", 1.5, 2.2], &"Qadi": [&"blunt", 1.4, 2.2], &"Wali": [&"blunt", 1.3, 2.2],
	&"Knights": [&"blade", 2.4, 2.0], &"Sergeants": [&"pierce", 2.6, 2.0], &"DukesLances": [&"blade", 2.4, 1.9],
	&"KingsRetinue": [&"blade", 2.4, 1.9], &"Mamluks": [&"blade", 2.3, 1.9], &"HorseArchers": [&"blade", 2.2, 2.1],
	&"CamelArchers": [&"blade", 2.2, 2.1], &"CamelRiders": [&"pierce", 2.7, 2.0], &"EmirsAskar": [&"blade", 2.3, 1.9],
	&"SultansHalqa": [&"blade", 2.3, 1.9],
}
const LEADER_WEAPONS := {&"Baron": &"chop", &"Duke": &"blade", &"King": &"blade"}

var grid: Grid
var regs: Regs
var missiles: Missiles
var siege: SiegeSys
var morale: MoraleSys
var tactics: Tactics

# --- per-frame spatial hash (2 m cells, same indexing as grid.block) --------
var _half := 768.0
var _gn := 768
var _heads := PackedInt32Array()
var _nxt := PackedInt32Array()
var _cellof := PackedInt32Array()
var _px := PackedFloat32Array()
var _pz := PackedFloat32Array()
var _pr := PackedFloat32Array()     ## radius
var _pm := PackedFloat32Array()     ## mass
var _pf := PackedInt32Array()       ## faction
# hot kinematics, struct-of-arrays (indexed like soldiers[], swapped in _detach)
var _vx := PackedFloat32Array()     ## velocity (mirrored to s.vel whenever it changes)
var _vz := PackedFloat32Array()
var _dvx := PackedFloat32Array()    ## desired velocity (steering output)
var _dvz := PackedFloat32Array()
var _face := PackedFloat32Array()   ## desired yaw
var _yw := PackedFloat32Array()     ## last yaw written by the integrator
var _acc := PackedFloat32Array()    ## acceleration m/s^2
var _trn := PackedFloat32Array()    ## turn rate rad/s
var _kf := PackedByteArray()        ## 1 = knock / airborne active
var _hashed_n := 0
# parallel integration (WorkerThreadPool group task over chunks of soldiers)
const INTEG_CHUNK := 256
var integ_threads := true
var _blk := PackedByteArray()      ## alias of grid.block, refreshed every frame
var _emb: Unit = null               ## the soldier the player embodies (if any), set per think batch
# parallel steering
const STEER_CHUNK := 48
const A_LOSE_TARGET := 1
const A_STRIKE := 2
const A_ARRIVE := 3
const A_REPATH := 4
const A_BSTRIKE := 5
var steer_threads := true
var _steer_threads_n := 5
var _integ_threads_n := 8
var _sidx := PackedInt32Array()     ## soldier indices to steer this frame
var _sact := PackedByteArray()      ## per soldier: deferred action code
var _sact_list := PackedInt32Array()
var _sact_n := PackedInt32Array()   ## per chunk: actions | (steered << 16)
var _scount := 0
var _snow := 0.0
var _err := PackedFloat32Array()    ## per soldier: distance to formation slot (m)
var _ncell := PackedInt32Array()    ## per-frame: new hash cell (-2 = needs the serial pass)
var _chg := PackedInt32Array()      ## per-chunk lists of soldiers whose cell changed / deferred
var _chg_n := PackedInt32Array()
var _idt := 0.0
var _iemb := -1

var _steer_cur := 0
var _think_cur := 0
var _steer_acc := 0.0
var _think_acc := 0.0
var _strikes: Array[Soldier] = []
var _shooters: Array[Soldier] = []
var _chargers: Array[Soldier] = []
var _flying: Array[Soldier] = []
var _burning: Array[Soldier] = []
var _landings: Array[Soldier] = []
var _ai_issuing := false
var _frame := 0

# animation data (manifest or defaults)
var _clip_speed := {&"Walk": 1.4, &"Run": 3.5}
var _clip_data := {}                 ## model -> {clip: [length, impact]}
var _mount_speed := {}               ## mount -> {clip: speed}
var _models_manifest := {}

# stats / bench
var stats := {}
var sim_us := 0.0
var sim_us_peak := 0.0
var _us_acc := 0.0
var _us_n := 0
var _us_max := 0.0
var _bench_t := 0.0
var _summary_done := false
var _peak_soldiers := 0
var ms_samples := {}                 ## soldier-count bucket -> [sum_ms, frames, max]


# =============================================================================
# Lifecycle
# =============================================================================
func start() -> void:
	super.start()
	integ_threads = not Game.flag("sim-nothreads")
	steer_threads = integ_threads
	# GDScript property access from many threads contends inside the engine: measured on a
	# 14900K, steering scales to ~2.5x at 4-6 threads and collapses past 8; integration
	# (few property accesses) keeps scaling to ~8.
	var cores := OS.get_processor_count()
	_steer_threads_n = clampi(cores / 2 - 1, 1, 5)
	_integ_threads_n = clampi(cores - 2, 1, 8)
	steer_threads = steer_threads and _steer_threads_n > 1
	integ_threads = integ_threads and _integ_threads_n > 1
	_sprof = Game.flag("simprof")
	_bench_on = Game.flag("bench")
	_dbg_cam = Game.arg("simcam", "") if Game.args.has("simcam") else ""
	grid = Grid.new()
	grid.setup(Game.terrain.map_size if Game.terrain else 1536.0)
	_half = grid.half
	_gn = grid.n
	_heads.resize(_gn * _gn)
	_heads.fill(-1)
	_grow(4096)
	_load_manifests()
	regs = Regs.new(self)
	morale = MoraleSys.new(self)
	tactics = Tactics.new(self)
	missiles = Missiles.new()
	missiles.name = "Missiles"
	add_child(missiles)
	missiles.setup(self)
	siege = SiegeSys.new()
	siege.name = "Siege"
	add_child(siege)
	siege.setup(self)
	Game.building_placed.connect(_on_building_changed)
	Game.building_completed.connect(_on_building_changed)
	Game.building_destroyed.connect(_on_building_changed)
	Game.building_stage_changed.connect(func(b: Building, _st: int) -> void: _on_building_changed(b))
	Game.battle_started.connect(_on_battle_started)
	Game.battle_ended.connect(func(_w: int) -> void: print_summary("battle_ended"))
	for f in 4:
		stats[f] = {"lost": {}, "killed": 0, "routs": 0, "rallies": 0, "fled": 0, "shots": 0, "hits": 0}


func _grow(cap: int) -> void:
	if _nxt.size() >= cap:
		return
	var old := _nxt.size()
	_nxt.resize(cap)
	_cellof.resize(cap)
	_px.resize(cap)
	_pz.resize(cap)
	_pr.resize(cap)
	_pm.resize(cap)
	_pf.resize(cap)
	_vx.resize(cap)
	_vz.resize(cap)
	_dvx.resize(cap)
	_dvz.resize(cap)
	_face.resize(cap)
	_yw.resize(cap)
	_acc.resize(cap)
	_trn.resize(cap)
	_kf.resize(cap)
	_ncell.resize(cap)
	_sact.resize(cap)
	_err.resize(cap)
	_chg.resize(cap)
	_chg_n.resize(cap / INTEG_CHUNK + 2)
	for i in range(old, cap):
		_cellof[i] = -1


func _load_manifests() -> void:
	var mp := "res://assets/units/manifest.json"
	if FileAccess.file_exists(mp):
		var j: Variant = JSON.parse_string(FileAccess.get_file_as_string(mp))
		if j is Dictionary:
			var clips: Dictionary = j.get("clips", {})
			for c in clips:
				if clips[c] is Dictionary and clips[c].has("speed"):
					_clip_speed[StringName(c)] = float(clips[c].speed)
			_models_manifest = j.get("models", {})
	var ap := "res://assets/animals/manifest.json"
	if FileAccess.file_exists(ap):
		var j2: Variant = JSON.parse_string(FileAccess.get_file_as_string(ap))
		if j2 is Dictionary:
			for m in j2:
				var md: Variant = j2[m]
				if md is Dictionary and md.has("clips"):
					var d := {}
					for c in md.clips:
						if md.clips[c] is Dictionary and md.clips[c].has("speed"):
							d[StringName(c)] = float(md.clips[c].speed)
					_mount_speed[StringName(m)] = d


func _on_battle_started(_s: BattleSetup) -> void:
	if Game.flag("sim-clash"):
		_test_close_armies(float(Game.arg("sim-clash-gap", "260")))
	tactics.on_battle_started()


func _test_close_armies(gap: float) -> void:
	## Test aid (--sim-clash [--sim-clash-gap m]): slide both field armies toward the map centre
	## so they meet within a minute instead of marching 1.3 km.
	var cs := {}
	for r: Regiment in regiments:
		if r.faction == 0 or r.faction == 1:
			var e: Array = cs.get(r.faction, [Vector3.ZERO, 0])
			e[0] += r.center
			e[1] += 1
			cs[r.faction] = e
	if cs.size() < 2:
		return
	var c0: Vector3 = cs[0][0] / cs[0][1]
	var c1: Vector3 = cs[1][0] / cs[1][1]
	var mid := (c0 + c1) * 0.5
	var dir := c1 - c0
	dir.y = 0.0
	if dir.length() < gap:
		return
	dir = dir.normalized()
	var delta := {0: (mid - dir * gap * 0.5) - c0, 1: (mid + dir * gap * 0.5) - c1}
	for r: Regiment in regiments:
		if not delta.has(r.faction):
			continue
		var d: Vector3 = delta[r.faction]
		d.y = 0.0
		var t := r as Troop
		for s: Soldier in r.soldiers:
			if s.alive:
				s.pos = _ground(s.pos + d)
				freeze(s)
		r.center += d
		if t:
			t.anchor += d
			t.path = PackedVector3Array()
		if r.siege_engine:
			r.siege_engine.pos = _ground(r.siege_engine.pos + d)
	for i in soldiers.size():
		_cellof[i] = -1
	_heads.fill(-1)
	print("SIM test: armies moved to %.0f m apart" % gap)


func _on_building_changed(b: Building) -> void:
	grid.dirty = true
	if b and b.alive:
		_pending_resample.append(b)


var _pending_resample: Array[Building] = []


func _exit_tree() -> void:
	print_summary("exit")


# =============================================================================
# Spawning
# =============================================================================
func spawn_soldier(type: StringName, faction: int, pos: Vector3, yaw := 0.0, regiment: Regiment = null, model_override: StringName = &"") -> Soldier:
	var d: Dictionary = Defs.unit(type)
	var s := Unit.new()
	s.uid = Game.next_uid()
	s.type = type
	s.faction = faction
	s.regiment = regiment
	s.role = d.get("role", &"infantry")
	if faction < 0 and s.role == &"worker":
		s.role = &"civilian"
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
		var m: Dictionary = d.missile
		s.missile_range = m.range
		s.missile_damage = m.damage
		s.reload = m.reload
		s.ammo = m.ammo
		s.arc = m.get("arc", true)
		s.mkind = m.get("kind", &"arrow")
	var w: Array = WEAPONS.get(type, [&"blade", 1.6, 1.9])
	s.wkind = d.get("weapon_kind", w[0])
	s.reach = d.get("reach", w[1])
	s.atk_interval = d.get("atk_interval", w[2])
	if LEADER_WEAPONS.has(s.model):
		s.wkind = LEADER_WEAPONS[s.model]
	if d.has("heal"):
		s.heal_rate = d.heal.get("rate", 1.0)
	var trn := 7.0
	var acc := 8.0
	if s.is_mounted():
		var md: Dictionary = Defs.MOUNTS.get(s.mount, {})
		s.radius = md.get("radius", 0.9)
		if not d.has("mass"):
			s.mass = md.get("mass", 500.0) + 80.0
		trn = 2.6
		acc = 5.0
		s.play_mount(&"Idle")
		s.play(&"Ride")
	else:
		s.radius = 0.38
		s.play(&"Idle", randf_range(0.85, 1.15))
		s.anim_t0 = Game.time - randf() * 3.0
	s.walk_speed_clip = _clip_speed.get(&"Walk", 1.4)
	s.run_speed_clip = _clip_speed.get(&"Run", 3.5)
	s.pos = _ground(pos)
	s.yaw = yaw
	s.mode = M_IDLE if regiment == null else M_FORM
	s.next_atk = Game.time + randf() * 1.5
	s.tint = Color(randf_range(0.9, 1.0), randf_range(0.9, 1.0), randf_range(0.9, 1.0), 1.0)
	var i := soldiers.size()
	if i + 1 > _nxt.size():
		_grow(maxi(4096, (i + 1) * 2))
	s.idx = i
	soldiers.append(s)
	_pr[i] = s.radius
	_pm[i] = s.mass
	_pf[i] = faction
	_px[i] = s.pos.x
	_pz[i] = s.pos.z
	_cellof[i] = -1
	_vx[i] = 0.0
	_vz[i] = 0.0
	_dvx[i] = 0.0
	_dvz[i] = 0.0
	_face[i] = yaw
	_yw[i] = yaw
	_acc[i] = acc
	_trn[i] = trn
	_kf[i] = 0
	Game.soldier_spawned.emit(s)
	return s


func spawn_regiment(type: StringName, faction: int, pos: Vector3, yaw := 0.0, size := -1) -> Regiment:
	var d: Dictionary = Defs.unit(type)
	if d.get("role", &"") == &"siege":
		return siege.spawn(type, faction, pos, yaw, size)
	var r := _new_troop(type, faction, pos, yaw)
	var count := size if size > 0 else Defs.regiment_size(type, Game.setup.army_scale if Game.setup else 1.0)
	r.initial_size = count
	r.files = mini(r.files, count) if count < r.files else r.files
	var bas := Basis(Vector3.UP, yaw)
	var variants: Array = d.get("models", [])   # units round 4: per-soldier body variants
	for i in count:
		var file := i % r.files
		var rank := i / r.files
		var slot := Vector2((file - (mini(count, r.files) - 1) * 0.5) * r.spacing, -rank * r.rank_spacing)
		var p: Vector3 = pos + bas * Vector3(slot.x, 0, slot.y)
		var model := &""
		if i == 0 and d.has("leader_model"):
			model = d.leader_model
		elif variants.size() > 1:
			model = variants[randi() % variants.size()]
		var s: Unit = spawn_soldier(type, faction, p, yaw, r, model)
		s.slot = slot
		s.slot_i = i
		s.rank = rank
		s.is_leader = i == 0 and d.has("leader_model")
		r.soldiers.append(s)
		r.alive.append(s)
	r.leader = r.soldiers[0] if r.soldiers else null
	regs.rebuild_slots(r)
	regiments.append(r)
	Game.regiment_created.emit(r)
	return r


func _new_troop(type: StringName, faction: int, pos: Vector3, yaw: float) -> Troop:
	var d: Dictionary = Defs.unit(type)
	var r := Troop.new()
	_reg_id += 1
	r.id = _reg_id
	r.type = type
	r.faction = faction
	var nm: String = d.get("name", String(type))
	var same := 0
	for o in regiments:
		if o.type == type and o.faction == faction:
			same += 1
	r.name = nm + (" " + _roman(same + 1) if same > 0 else "")
	r.files = d.get("files", 10)
	r.spacing = d.get("spacing", 1.25)
	r.rank_spacing = r.spacing * 1.15
	r.morale = 1.0
	r.discipline = d.get("morale", 1.0)
	r.center = pos
	r.facing = yaw
	r.order_pos = pos
	r.order_yaw = yaw
	r.anchor = pos
	r.ayaw = yaw
	r.basis = Basis(Vector3.UP, yaw)
	r.role_s = d.get("role", &"infantry")
	r.is_cav = d.has("mount")
	r.horse = r.is_cav and d.get("mount", &"") != &"Camel"
	r.camel = d.get("horse_fear", false) or Defs.MOUNTS.get(d.get("mount", &""), {}).get("horse_fear", false)
	r.is_ranged = d.has("missile") and r.role_s != &"siege"
	r.is_skirm = d.get("skirmish", false)
	r.is_spear = d.get("bonus_cav", 0.0) >= 10.0 and not r.is_cav
	r.is_general = d.get("general", false)
	r.is_hero = d.get("hero", false) or r.role_s == &"hero"
	r.mass = d.get("mass", 80.0)
	r.tire = 1.0 / clampf(float(d.get("stamina", 1.0)), 0.4, 2.0)
	if r.is_ranged:
		r.mrange = d.missile.range
		r.marc = d.missile.get("arc", true)
		r.mreload = d.missile.reload
		r.fire_ammo = int(d.get("fire_arrows", 0))   # fire volleys (SimApi.set_fire_arrows)
	r.walk = d.get("speed", 1.4)
	r.runv = d.get("run", 3.5)
	if r.is_cav:
		var md: Dictionary = Defs.MOUNTS.get(d.mount, {})
		r.walk = md.get("walk", 1.7) * 1.4
		r.runv = minf(d.get("run", 10.0), md.get("gallop", 10.0))
	if r.is_skirm:
		r.stance = Regiment.Stance.SKIRMISH
		r.loose = true
	var f := Game.faction(faction)
	r.ai_home = f.start_pos if f else pos
	return r


static func _roman(n: int) -> String:
	var vals := [10, 9, 5, 4, 1]
	var syms := ["X", "IX", "V", "IV", "I"]
	var out := ""
	for k in vals.size():
		while n >= vals[k]:
			out += syms[k]
			n -= vals[k]
	return out


func remove_soldier(s: Soldier) -> void:
	if s.alive and s.idx >= 0:
		_detach(s)
		var u := s as Unit
		if u:
			_set_target(u, null)
	corpses.erase(s)
	if s.regiment:
		s.regiment.soldiers.erase(s)
		var r := s.regiment as Troop
		if r:
			r.alive.erase(s)
			r.slots_dirty = true
	_flying.erase(s)
	Game.soldier_removed.emit(s)


func _detach(s: Soldier) -> void:
	## Swap-remove from `soldiers`, keeping the spatial hash and packed arrays valid.
	var i := s.idx
	if i < 0 or i >= soldiers.size() or soldiers[i] != s:
		i = soldiers.find(s)
		if i < 0:
			return
	var last := soldiers.size() - 1
	_hash_unlink(i)
	if i != last:
		_hash_rename(last, i)
		var m: Soldier = soldiers[last]
		soldiers[i] = m
		m.idx = i
		_px[i] = _px[last]
		_pz[i] = _pz[last]
		_pr[i] = _pr[last]
		_pm[i] = _pm[last]
		_pf[i] = _pf[last]
		_cellof[i] = _cellof[last]
		_vx[i] = _vx[last]
		_vz[i] = _vz[last]
		_dvx[i] = _dvx[last]
		_dvz[i] = _dvz[last]
		_face[i] = _face[last]
		_yw[i] = _yw[last]
		_acc[i] = _acc[last]
		_trn[i] = _trn[last]
		_kf[i] = _kf[last]
		_err[i] = _err[last]
		_sact[i] = 0
	_cellof[last] = -1
	soldiers.resize(last)
	if _hashed_n > last:
		_hashed_n = last
	s.idx = -1


func _hash_unlink(i: int) -> void:
	var c := _cellof[i]
	if c < 0:
		return
	var j := _heads[c]
	if j == i:
		_heads[c] = _nxt[i]
	else:
		var guard := 0
		while j >= 0 and guard < 4096:
			var nj := _nxt[j]
			if nj == i:
				_nxt[j] = _nxt[i]
				break
			j = nj
			guard += 1
	_cellof[i] = -1


func _hash_rename(from: int, to: int) -> void:
	var c := _cellof[from]
	if c < 0:
		return
	var j := _heads[c]
	if j == from:
		_heads[c] = to
	else:
		var guard := 0
		while j >= 0 and guard < 4096:
			var nj := _nxt[j]
			if nj == from:
				_nxt[j] = to
				break
			j = nj
			guard += 1
	_nxt[to] = _nxt[from]


# =============================================================================
# Orders (public contract) - regiments.gd executes them
# =============================================================================
func order_move(regs_in: Array, pos: Vector3, yaw: float, width := -1.0, run := false, append := false) -> void:
	var list := _orderable(regs_in)
	if list.is_empty():
		return
	var total := 0.0
	for r: Regiment in list:
		total += r.files * r.spacing + 3.0
	var scale := 1.0
	if width > 0.0 and total > 0.0:
		scale = clampf(width / total, 0.3, 4.0)
	var right := Basis(Vector3.UP, yaw) * Vector3.LEFT
	var x := -total * scale * 0.5
	for r: Regiment in list:
		if width > 0.0:
			var t := r as Troop
			var want := clampi(int(round(r.files * scale)), 3, maxi(3, r.alive_count()))
			if t and want != t.files_eff:
				r.files = want
				t.slots_dirty = true
		var w := (r.files * r.spacing + 3.0) * (1.0 if width <= 0.0 else 1.0)
		var p: Vector3 = pos + right * (x + w * 0.5)
		x += w
		r.run = run
		r.set_order(Regiment.Order.MOVE, p, yaw, null, null, append)
		_after_order(r, append)


func order_attack(regs_in: Array, target: Regiment, run := true, append := false) -> void:
	if target == null:
		return
	for r: Regiment in _orderable(regs_in):
		if r == target or r.faction == target.faction:
			continue
		r.run = run
		r.set_order(Regiment.Order.ATTACK, target.center, 0.0, target, null, append)
		_after_order(r, append)


func order_attack_building(regs_in: Array, b: Building, append := false) -> void:
	if b == null:
		return
	for r: Regiment in _orderable(regs_in):
		r.run = true
		r.set_order(Regiment.Order.ATTACK, b.pos, 0.0, null, b, append)
		_after_order(r, append)


func order_halt(regs_in: Array) -> void:
	for r: Regiment in _orderable(regs_in):
		r.set_order(Regiment.Order.NONE, r.center, r.facing)
		r.order_pos = r.center
		_after_order(r, false)


func _orderable(list: Array) -> Array:
	var out := []
	for r in list:
		if r is Regiment and not (r as Regiment).routing and r in regiments:
			out.append(r)
	return out


func _after_order(r: Regiment, appended: bool) -> void:
	var t := r as Troop
	if t == null:
		return
	if not _ai_issuing:
		t.ai_goal = &""
		t.ai_role = &""
		t.quick = false
	if appended:
		return
	regs.on_new_order(t)


func ai_command(faction: int, regs_in: Array, goal: StringName, pos: Vector3) -> void:
	tactics.command(faction, regs_in, goal, pos)


func move_soldier(s: Soldier, to: Vector3, run := false) -> void:
	s.goal = to
	s.has_goal = true
	s.running = run
	var u := s as Unit
	if u == null:
		super.move_soldier(s, to, run)
		return
	var p := Game.nav.find_path(s.pos, to, s.faction) if Game.nav else PackedVector3Array()
	if p.is_empty():
		p = PackedVector3Array([s.pos, to])
	u.path = p
	u.path_i = 1
	u.stuck = 0.0
	if u.mode != M_FIGHT and u.mode != M_HIDDEN and u.mode != M_CREW:
		u.mode = M_PATH
	s.user["path"] = p
	s.user["path_i"] = 1


func stop_soldier(s: Soldier) -> void:
	s.has_goal = false
	s.user.erase("path")
	var u := s as Unit
	if u:
		u.path = PackedVector3Array()
		if u.mode == M_PATH:
			u.mode = M_IDLE if u.regiment == null else M_FORM
		if s.idx >= 0:
			_dvx[s.idx] = 0.0
			_dvz[s.idx] = 0.0


# =============================================================================
# Damage
# =============================================================================
func damage(s: Soldier, amount: float, attacker: Soldier = null, dir := Vector3.ZERO, kind: StringName = &"blade") -> void:
	if not s.alive or amount <= 0.0:
		return
	var arm := s.armor
	# "pierce" units: axes and poleaxes, and crossbows (their bolts fly as kind &"arrow")
	if kind == &"bolt" or (attacker and attacker.pierce and (kind == &"chop" or kind == &"blade" or kind == &"pierce" or kind == &"arrow")):
		arm *= 0.5
	elif kind == &"crush" or kind == &"fire":
		arm *= 0.3
	elif kind == &"trample":
		arm *= 0.6
	var dealt := amount * 10.0 / (10.0 + arm)
	s.hp -= dealt
	s.blood = minf(1.0, s.blood + dealt / s.max_hp * 0.9)
	var u := s as Unit
	var now := Game.time
	var hp_pos := s.pos + Vector3.UP * (2.6 if s.mount != &"" else 1.3)
	Game.soldier_hit.emit(s, attacker, dealt, hp_pos, dir, kind)
	if u:
		u.hit_t = now
	var r := s.regiment as Troop
	if r and dir != Vector3.ZERO:
		var fw := s.forward()
		if dir.x * fw.x + dir.z * fw.z > 0.35:
			r.flank_hits += 1.0
	if s.hp <= 0.0:
		kill(s, attacker, dir, kind)
	elif not s.embodied and u and now >= u.lock_until and u.strike_at < now and u.mode != M_HIDDEN:
		if s.mount != &"":
			pass
		else:
			s.play(&"Hit", randf_range(0.9, 1.2), true)
			u.lock_until = now + 0.45
	if attacker and attacker.regiment and s.regiment and attacker.regiment.faction != s.faction:
		var ar := attacker.regiment as Troop
		if ar:
			ar.engaged_t = now
		if r:
			r.engaged_t = now


func kill(s: Soldier, killer: Soldier = null, dir := Vector3.ZERO, kind: StringName = &"blade") -> void:
	if not s.alive:
		return
	var u := s as Unit
	var now := Game.time
	s.alive = false
	s.hp = 0.0
	s.state = Soldier.State.DEAD
	s.death_time = now
	s.killer = killer
	set_vel(s, Vector3.ZERO)
	# Death1 = falls backward (blow from the front), Death2 = falls forward (from behind)
	var fw := s.forward()
	var from_behind := dir.x * fw.x + dir.z * fw.z > 0.0
	if randf() < 0.2:
		from_behind = not from_behind
	s.play(&"Death2" if from_behind else &"Death1", randf_range(0.9, 1.1), true)
	if s.mount != &"":
		s.play_mount(&"Death", 1.0, true)
	if u:
		_set_target(u, null)
		u.strike_at = -1.0
		u.shoot_start = -1.0
		if u.knock.length_squared() > 0.5 or u.airborne:
			_flying.append(u)
	if s.idx >= 0:
		_detach(s)
	else:
		soldiers.erase(s)
	corpses.append(s)
	if killer and killer.regiment:
		killer.regiment.kills += 1
	_count_loss(s, killer)
	Game.soldier_died.emit(s, killer, dir, kind)
	var r := s.regiment as Troop
	if r:
		r.alive.erase(s)
		r.recent_loss += 1.0 / maxf(1.0, float(r.initial_size))
		regs.on_member_died(r, u)
		if r.alive.is_empty() and (r.siege_engine == null or not r.siege_engine.alive):
			_destroy_regiment(r)
	while corpses.size() > max_corpses:
		var old: Soldier = corpses.pop_front()
		_flying.erase(old)
		Game.soldier_removed.emit(old)


func _destroy_regiment(r: Regiment) -> void:
	var i := regiments.find(r)
	if i < 0:
		return
	regiments.remove_at(i)
	Game.regiment_destroyed.emit(r)


func _count_loss(s: Soldier, killer: Soldier) -> void:
	if s.faction >= 0 and stats.has(s.faction):
		var l: Dictionary = stats[s.faction].lost
		l[s.role] = l.get(s.role, 0) + 1
	if killer and killer.faction >= 0 and stats.has(killer.faction):
		stats[killer.faction].killed += 1


## Area knock/damage: boulders, charges, collapses, explosions.
func impulse(center: Vector3, radius: float, force: float, dmg: float, attacker_faction := -1, kind: StringName = &"crush") -> void:
	var list := query(center, radius)
	for s in list:
		if not s.alive or s.embodied and force <= 0.0:
			continue
		if attacker_faction >= 0 and s.faction == attacker_faction and kind != &"crush" and kind != &"fire":
			continue
		var u := s as Unit
		if u and u.mode == M_HIDDEN:
			continue
		var away := s.pos - center
		away.y = 0.0
		var dl := away.length()
		var f := clampf(1.0 - dl / radius, 0.0, 1.0)
		var dir := away / dl if dl > 0.05 else Vector3(randf_range(-1, 1), 0, randf_range(-1, 1)).normalized()
		if force > 0.0:
			var kv := force * f * (80.0 / maxf(40.0, s.mass))
			knock(s, dir * kv + Vector3.UP * kv * 0.55)
		damage(s, dmg * (0.35 + 0.65 * f), null, dir, kind)
		if kind == &"fire" and s.alive and u:
			_ignite(u)


## Public knockback (avatar contract): adds `impulse` as a velocity change in m/s to the
## soldier (callers scale by mass, e.g. * 80 / s.mass, as the avatar and the charge code do).
## Upward components > 2 m/s throw a man on foot into the air; dead men fly as corpses.
func knock(s: Soldier, impulse: Vector3) -> void:
	var v := impulse
	s.knock += v
	if s.idx >= 0:
		_kf[s.idx] = 1
	if s.embodied:
		return
	if s.knock.y > 2.0 and s.mount == &"":
		s.airborne = true
	var u := s as Unit
	if u and s.alive:
		if s.idx >= 0:
			_dvx[s.idx] = 0.0
			_dvz[s.idx] = 0.0
		if s.mount == &"" and v.length_squared() > 9.0:
			s.play(&"Hit", 0.8, true)
			u.lock_until = Game.time + 0.6
			u.strike_at = -1.0
	if not s.alive and u and not _flying.has(u):
		_flying.append(u)


## Kinematic setters (keep the packed arrays and the Soldier fields in sync).
func set_vel(s: Soldier, v: Vector3) -> void:
	s.vel = v
	var i := s.idx
	if i >= 0:
		_vx[i] = v.x
		_vz[i] = v.z


func set_face(s: Soldier, f: float) -> void:
	if s.idx >= 0:
		_face[s.idx] = f


func face_of(s: Soldier) -> float:
	return _face[s.idx] if s.idx >= 0 else s.yaw


func mark_knock(s: Soldier) -> void:
	## Call after writing s.knock / s.airborne directly.
	if s.idx >= 0:
		_kf[s.idx] = 1


func freeze(s: Soldier) -> void:
	## Stop all motion (hidden in a tower / garrison, teleported ...).
	s.vel = Vector3.ZERO
	s.knock = Vector3.ZERO
	s.airborne = false
	var i := s.idx
	if i >= 0:
		_vx[i] = 0.0
		_vz[i] = 0.0
		_dvx[i] = 0.0
		_dvz[i] = 0.0
		_kf[i] = 0
		_face[i] = s.yaw
		_yw[i] = s.yaw


func _ignite(u: Unit) -> void:
	if u.user.get("sim.burn", 0.0) <= 0.0:
		_burning.append(u)
	u.user["sim.burn"] = 4.0


func engine_fire_now(engine_or_regiment: Object, aim: Vector3) -> bool:
	var e: SiegeEngine = engine_or_regiment as SiegeEngine
	if e == null and engine_or_regiment is Regiment:
		e = (engine_or_regiment as Regiment).siege_engine
	return siege.fire_now(e, aim) if e else false


## Ballistic missile with hit testing (arrows, bolts, stones, boulders, fire pots).
func fire_projectile(kind: StringName, from: Vector3, to: Vector3, faction: int, dmg: float, shooter: Soldier = null, splash := 0.0, fire := false) -> void:
	if shooter and shooter.embodied:
		# player shot: the flat (direct) ballistic solution through the crosshair point,
		# never a volley lob, and no sim scatter (the avatar applies its own sway/spread)
		missiles.launch(kind, from, to, faction, dmg, shooter, false, splash, fire)
		Game.missile_fired.emit(kind, from, to, faction, 1)
		return
	var arc := kind == &"stone" or kind == &"boulder" or kind == &"fire"
	if shooter and shooter is Unit and kind == &"arrow":
		arc = (shooter as Unit).arc
	missiles.launch(kind, from, to, faction, dmg, shooter, arc, splash, fire)
	Game.missile_fired.emit(kind, from, to, faction, 1)


# =============================================================================
# Queries (spatial hash)
# =============================================================================
func query(center: Vector3, radius: float, faction := -2) -> Array[Soldier]:
	var out: Array[Soldier] = []
	var n := soldiers.size()
	if n == 0:
		return out
	var r2 := radius * radius
	if radius > 48.0:
		for s in soldiers:
			if faction != -2 and s.faction != faction:
				continue
			var dx := s.pos.x - center.x
			var dz := s.pos.z - center.z
			if dx * dx + dz * dz <= r2:
				out.append(s)
		return out
	var x0 := clampi(int((center.x - radius + _half) * 0.5), 0, _gn - 1)
	var x1 := clampi(int((center.x + radius + _half) * 0.5), 0, _gn - 1)
	var z0 := clampi(int((center.z - radius + _half) * 0.5), 0, _gn - 1)
	var z1 := clampi(int((center.z + radius + _half) * 0.5), 0, _gn - 1)
	for cz in range(z0, z1 + 1):
		var row := cz * _gn
		for cx in range(x0, x1 + 1):
			var j := _heads[row + cx]
			while j >= 0:
				if faction == -2 or _pf[j] == faction:
					var dx := _px[j] - center.x
					var dz := _pz[j] - center.z
					if dx * dx + dz * dz <= r2 and j < n:
						out.append(soldiers[j])
				j = _nxt[j]
	for k in range(_hashed_n, n):
		var s: Soldier = soldiers[k]
		if (faction == -2 or s.faction == faction) and Vector2(s.pos.x - center.x, s.pos.z - center.z).length_squared() <= r2:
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
	if radius > 48.0:
		for s in soldiers:
			if not Game.enemies(s.faction, faction):
				continue
			var d := Vector2(s.pos.x - pos.x, s.pos.z - pos.z).length_squared()
			if d < bd:
				bd = d
				best = s
		return best
	for s in query(pos, radius):
		if not Game.enemies(s.faction, faction):
			continue
		var d := Vector2(s.pos.x - pos.x, s.pos.z - pos.z).length_squared()
		if d < bd:
			bd = d
			best = s
	return best


func regiment_at(pos: Vector3, radius := 3.0) -> Regiment:
	var best: Regiment = null
	var bd := radius * radius
	for s in query(pos, radius):
		if s.regiment == null:
			continue
		var d := Vector2(s.pos.x - pos.x, s.pos.z - pos.z).length_squared()
		if d < bd:
			bd = d
			best = s.regiment
	if best == null:
		var e: SiegeEngine = siege.engine_at(pos, radius + 2.0)
		if e and e.crew:
			best = e.crew
	return best


func soldier_at(pos: Vector3, radius := 1.5) -> Soldier:
	var best: Soldier = null
	var bd := radius * radius
	for s in query(pos, radius):
		var d := Vector2(s.pos.x - pos.x, s.pos.z - pos.z).length_squared()
		if d < bd:
			bd = d
			best = s
	return best


func _ground(p: Vector3) -> Vector3:
	return Vector3(p.x, grid.height(p.x, p.z), p.z) if grid else Game.terrain.ground(p)


func height(x: float, z: float) -> float:
	return grid.height(x, z)


# =============================================================================
# Main loop
# =============================================================================
func _process(delta: float) -> void:
	var dt := Game.step(delta)
	if dt <= 0.0:
		return
	var t0 := Time.get_ticks_usec()
	var now := Game.time
	_frame += 1
	if grid.dirty:
		for b in _pending_resample:
			if b.alive:
				grid.resample(b.pos, b.radius() + 4.0)
		_pending_resample.clear()
		grid.rebuild_buildings(Game.economy.buildings if Game.economy else [])
	if _frame == 400 and Game.flag("simbench"):
		_microbench()
	_blk = grid.block
	_integrate(dt)
	if not _flying.is_empty():
		_step_flying(dt)
	var t1 := Time.get_ticks_usec()
	regs.step(dt, now)
	var t2 := Time.get_ticks_usec()
	siege.step(dt, now)
	var t3 := Time.get_ticks_usec()
	_steer_batch(dt, now)
	var t4 := Time.get_ticks_usec()
	_think_batch(dt, now)
	var t5 := Time.get_ticks_usec()
	if not _chargers.is_empty():
		_step_chargers(now)
	if not _strikes.is_empty():
		_step_strikes(now)
	if not _shooters.is_empty():
		_step_shooters(now)
	var t6 := Time.get_ticks_usec()
	missiles.step(dt, now)
	var t7 := Time.get_ticks_usec()
	morale.step(dt, now)
	var t8 := Time.get_ticks_usec()
	tactics.step(dt, now)
	if not _landings.is_empty():
		_apply_landings()
	var t9 := Time.get_ticks_usec()
	_prof_add(0, t1 - t0)
	_prof_add(1, t2 - t1)
	_prof_add(2, t3 - t2)
	_prof_add(3, t4 - t3)
	_prof_add(4, t5 - t4)
	_prof_add(5, t6 - t5)
	_prof_add(6, t7 - t6)
	_prof_add(7, t8 - t7)
	_prof_add(8, t9 - t8)
	_record_time(float(t9 - t0))
	if t9 - t0 > 15000 and _bench_on and _spikes_logged < 40:
		_spikes_logged += 1
		print("SIM spike %.1f ms at t=%.1f: integ %.1f regs %.1f siege %.1f steer %.1f think %.1f melee %.1f missile %.1f morale %.1f tactics %.1f (steers %d)" % [
			(t9 - t0) / 1000.0, now, (t1 - t0) / 1000.0, (t2 - t1) / 1000.0, (t3 - t2) / 1000.0, (t4 - t3) / 1000.0,
			(t5 - t4) / 1000.0, (t6 - t5) / 1000.0, (t7 - t6) / 1000.0, (t8 - t7) / 1000.0, (t9 - t8) / 1000.0, _steer_calls - _steer_calls_prev])
	_steer_calls_prev = _steer_calls
	if _dbg_cam != "":
		_debug_cam(dt)


const PROF_NAMES := ["integ", "regs", "siege", "steer", "think", "melee", "missile", "morale", "tactics"]
var _prof := PackedFloat32Array([0, 0, 0, 0, 0, 0, 0, 0, 0])
var _prof_max := PackedFloat32Array([0, 0, 0, 0, 0, 0, 0, 0, 0])


func _prof_add(k: int, us: int) -> void:
	_prof[k] += us
	if us > _prof_max[k]:
		_prof_max[k] = us


var _steer_calls := 0
var _steer_calls_prev := 0
var _spikes_logged := 0
var _bench_on := false
var _steer_calls_tot := 0
var _sprof := false
var _sprof_us := PackedFloat64Array([0, 0, 0, 0, 0, 0, 0, 0, 0, 0])
var _sprof_n := PackedInt32Array([0, 0, 0, 0, 0, 0, 0, 0, 0, 0])
var _ssec := PackedFloat64Array([0, 0, 0, 0])
var _sq0 := 0
var _think_calls := 0


func prof_string(frames: int) -> String:
	var parts := []
	parts.append("fps %.0f steer/f %.0f think/f %.0f |" % [frames / 5.0, _steer_calls / maxf(1.0, frames), _think_calls / maxf(1.0, frames)])
	_steer_calls = 0
	_steer_calls_prev = 0
	_think_calls = 0
	if _sprof:
		var sp := []
		for m in 10:
			if _sprof_n[m] > 0:
				sp.append("m%d %.1fus x%d" % [m, _sprof_us[m] / _sprof_n[m], _sprof_n[m]])
			_sprof_us[m] = 0.0
			_sprof_n[m] = 0
		var nt := maxf(1.0, _steer_calls_tot)
		parts.append("steer/mode: " + ", ".join(sp) + " sec(pre/sep/wall/anim) %.1f/%.1f/%.1f/%.1f |" % [_ssec[0] / nt, _ssec[1] / nt, _ssec[2] / nt, _ssec[3] / nt])
		_ssec.fill(0.0)
		_steer_calls_tot = 0
	for k in PROF_NAMES.size():
		parts.append("%s %.2f/%.1f" % [PROF_NAMES[k], _prof[k] / maxf(1.0, frames) / 1000.0, _prof_max[k] / 1000.0])
		_prof[k] = 0.0
		_prof_max[k] = 0.0
	return " ".join(parts)


func _record_time(us: float) -> void:
	sim_us = us
	_us_acc += us
	_us_n += 1
	_us_max = maxf(_us_max, us)
	var n := soldiers.size()
	_peak_soldiers = maxi(_peak_soldiers, n)
	var bucket := int(round(n / 500.0)) * 500
	var e: Array = ms_samples.get(bucket, [0.0, 0, 0.0])
	e[0] += us / 1000.0
	e[1] += 1
	e[2] = maxf(e[2], us / 1000.0)
	ms_samples[bucket] = e
	var wall := Time.get_ticks_msec() / 1000.0
	if wall - _bench_t >= 5.0:
		_bench_t = wall
		if Game.flag("bench"):
			var alive := [0, 0]
			for s in soldiers:
				if s.faction == 0 or s.faction == 1:
					alive[s.faction] += 1
			var modes := {}
			for r: Troop in regiments:
				var key := "%d%s" % [r.faction, ["F", "M", "C", "S", "R", "X", "A"][r.mode]]
				modes[key] = modes.get(key, 0) + 1
			var fight := 0
			var sm := PackedInt32Array([0, 0, 0, 0, 0, 0, 0, 0, 0])
			for s: Soldier in soldiers:
				var um: int = (s as Unit).mode
				sm[um] += 1
				if um == M_FIGHT:
					fight += 1
			print("SIM t=%.0f soldiers=%d (%d v %d) fighting=%d regiments=%d corpses=%d missiles=%d sim_ms avg=%.2f max=%.2f modes=%s" % [
				Game.time, n, alive[0], alive[1], fight, regiments.size(), corpses.size(), missiles.count,
				_us_acc / maxf(1.0, _us_n) / 1000.0, _us_max / 1000.0, str(modes)])
			print("SIM prof avg/max ms: ", prof_string(_us_n))
			print("SIM soldier modes form/fight/path/flee/crew/charge/hidden/building/idle: ", sm)
		sim_us_peak = maxf(sim_us_peak, _us_max)
		_us_acc = 0.0
		_us_n = 0
		_us_max = 0.0


# -----------------------------------------------------------------------------
# Integration + hash rebuild (every frame, every soldier)
# -----------------------------------------------------------------------------
func _integrate(dt: float) -> void:
	## Kinematics for every soldier (parallel chunks) + incremental spatial hash (serial,
	## relinks only the soldiers whose 2 m cell changed).
	var n := soldiers.size()
	if n == 0:
		return
	if n > _nxt.size():
		_grow(n * 2)
	if _frame % 900 == 0:
		# full rebuild now and then (safety net against any stale link)
		_heads.fill(-1)
		for k in n:
			_cellof[k] = -1
	_idt = dt
	_iemb = -1
	var av := Game.avatar
	if av and av.soldier and av.soldier.embodied:
		_iemb = av.soldier.idx
	var chunks := (n + INTEG_CHUNK - 1) / INTEG_CHUNK
	if integ_threads and chunks > 1:
		var tid := WorkerThreadPool.add_group_task(_integ_chunk, chunks, _integ_threads_n, true, "sim integrate")
		WorkerThreadPool.wait_for_group_task_completion(tid)
	else:
		for k in chunks:
			_integ_chunk(k)
	for k in chunks:
		var base := k * INTEG_CHUNK
		for j in _chg_n[k]:
			var i := _chg[base + j]
			var nc := _ncell[i]
			if nc == -2:
				nc = _integ_serial(soldiers[i], i, dt)
			var c := _cellof[i]
			if nc != c:
				if c >= 0:
					_hash_unlink(i)
				_nxt[i] = _heads[nc]
				_heads[nc] = i
				_cellof[i] = nc
	_hashed_n = n


func _integ_chunk(k: int) -> void:
	## Runs on worker threads: touches only soldier k-chunk's own objects and array slots.
	var dt := _idt
	var start := k * INTEG_CHUNK
	var end := mini(start + INTEG_CHUNK, soldiers.size())
	var hh: PackedFloat32Array = grid.h
	var blk: PackedByteArray = grid.block
	var hn: int = grid.hn
	var half := _half
	var gn := _gn
	var lim := half - 2.0
	var gmax := gn - 1
	var fr := _frame
	var emb := _iemb
	var m := 0
	for i in range(start, end):
		var s: Soldier = soldiers[i]
		var c := _cellof[i]
		var nc := c
		if i != emb:
			var vx := _vx[i]
			var vz := _vz[i]
			var tx := _dvx[i]
			var tz := _dvz[i]
			var ax := tx - vx
			var az := tz - vz
			if ax != 0.0 or az != 0.0:
				var la := _acc[i] * dt
				var a2 := ax * ax + az * az
				if a2 > la * la:
					var kk := la / sqrt(a2)
					vx += ax * kk
					vz += az * kk
				else:
					vx = tx
					vz = tz
				_vx[i] = vx
				_vz[i] = vz
				s.vel = Vector3(vx, 0.0, vz)
			if _kf[i] != 0:
				nc = -2
			elif vx != 0.0 or vz != 0.0:
				var p: Vector3 = s.pos
				p.x += vx * dt
				p.z += vz * dt
				if p.x < -lim: p.x = -lim
				elif p.x > lim: p.x = lim
				if p.z < -lim: p.z = -lim
				elif p.z > lim: p.z = lim
				var fx := (p.x + half) * 0.5
				var fz := (p.z + half) * 0.5
				var ix := int(fx)
				var iz := int(fz)
				nc = iz * gn + ix
				if blk[nc] != 0:
					nc = -2    # obstacle: resolved in the serial pass
				else:
					var wx := fx - ix
					var k0 := iz * hn + ix
					var h0 := hh[k0]
					var h1 := hh[k0 + hn]
					h0 += (hh[k0 + 1] - h0) * wx
					h1 += (hh[k0 + hn + 1] - h1) * wx
					p.y = h0 + (h1 - h0) * (fz - iz)
					s.pos = p
					_px[i] = p.x
					_pz[i] = p.z
			elif ((i + fr) & 7) == 0 or c < 0:
				# standing still: re-read now and then (picks up teleports by other modules)
				var p: Vector3 = s.pos
				_px[i] = p.x
				_pz[i] = p.z
				nc = clampi(int((p.z + half) * 0.5), 0, gmax) * gn + clampi(int((p.x + half) * 0.5), 0, gmax)
			var fc := _face[i]
			if fc != _yw[i]:
				var yw: float = s.yaw
				var dy := wrapf(fc - yw, -PI, PI)
				var mt := _trn[i] * dt
				if absf(dy) <= mt:
					yw = fc
				else:
					yw += mt if dy > 0.0 else -mt
				_yw[i] = yw
				s.yaw = yw
		else:
			var v: Vector3 = s.vel
			_vx[i] = v.x
			_vz[i] = v.z
			_dvx[i] = v.x
			_dvz[i] = v.z
			_yw[i] = s.yaw
			_face[i] = s.yaw
			_kf[i] = 0
			var p: Vector3 = s.pos
			_px[i] = p.x
			_pz[i] = p.z
			nc = clampi(int((p.z + half) * 0.5), 0, gmax) * gn + clampi(int((p.x + half) * 0.5), 0, gmax)
		if nc != c:
			_ncell[i] = nc
			_chg[start + m] = i
			m += 1
	_chg_n[k] = m


func _integ_serial(s: Soldier, i: int, dt: float) -> int:
	## Knocked / airborne soldiers and moves into blocked cells (main thread only).
	var half := _half
	var lim := half - 2.0
	var p: Vector3 = s.pos
	var air := false
	var vx := _vx[i]
	var vz := _vz[i]
	if _kf[i] != 0:
		p = _knock_step(s, p, dt, i)
		air = s.airborne
		# renderer extrapolates from s.vel: report the real ground velocity incl. the shove
		var kn: Vector3 = s.knock
		s.vel = Vector3(vx + kn.x, 0.0, vz + kn.z)
	var ox := p.x
	var oz := p.z
	p.x += vx * dt
	p.z += vz * dt
	var nc := grid.cell_of(p.x, p.z)
	if grid.block[nc] != 0:
		p = _resolve_block(s, p, ox, oz, grid.block[nc], nc)
	p.x = clampf(p.x, -lim, lim)
	p.z = clampf(p.z, -lim, lim)
	if not air:
		p.y = grid.height(p.x, p.z)
	s.pos = p
	_px[i] = p.x
	_pz[i] = p.z
	return clampi(int((p.z + half) * 0.5), 0, _gn - 1) * _gn + clampi(int((p.x + half) * 0.5), 0, _gn - 1)


func _knock_step(s: Soldier, p: Vector3, dt: float, i: int) -> Vector3:
	var kn: Vector3 = s.knock
	if kn == Vector3.ZERO and not s.airborne:
		_kf[i] = 0
		return p
	p += kn * dt
	if s.airborne:
		kn.y -= GRAV * dt
		var gy := grid.height(p.x, p.z)
		if p.y <= gy and kn.y < 0.0:
			p.y = gy
			s.airborne = false
			var fall := -kn.y
			var u := s as Unit
			if fall > 6.0 and s.alive and u:
				u.land_dmg = (fall - 6.0) * 6.0
				_landings.append(u)
			kn = Vector3(kn.x * 0.35, 0.0, kn.z * 0.35)
	else:
		kn.y = 0.0
		var dec := maxf(0.0, 1.0 - 5.0 * dt)
		kn.x *= dec
		kn.z *= dec
		if kn.x * kn.x + kn.z * kn.z < 0.04:
			kn = Vector3.ZERO
			_kf[i] = 0
	s.knock = kn
	return p


func _resolve_block(s: Soldier, p: Vector3, ox: float, oz: float, kind: int, c: int) -> Vector3:
	if kind == 1:
		# terrain: slide along whichever axis is free
		if grid.block[grid.cell_of(p.x, oz)] != 1:
			p.z = oz
		elif grid.block[grid.cell_of(ox, p.z)] != 1:
			p.x = ox
		else:
			p.x = ox
			p.z = oz
		return p
	if kind == 2:
		var b := grid.building_at_cell(c)
		if b == null or not b.alive:
			return p
		if b.faction == s.faction and b.faction >= 0 and b.role() == &"gate":
			return p
		var l := b.to_local(p)
		var ex := b.size.x * 0.5 + s.radius * 0.5
		var ez := b.size.y * 0.5 + s.radius * 0.5
		if absf(l.x) >= ex or absf(l.z) >= ez:
			return p
		var px_ := ex - absf(l.x)
		var pz_ := ez - absf(l.z)
		if px_ < pz_:
			l.x = ex * signf(l.x) if l.x != 0.0 else ex
		else:
			l.z = ez * signf(l.z) if l.z != 0.0 else ez
		var w := b.pos + b.basis() * l
		p.x = w.x
		p.z = w.z
		var u := s as Unit
		if u:
			u.stuck += 0.02
	return p


func _step_flying(dt: float) -> void:
	var k := _flying.size() - 1
	while k >= 0:
		var s: Unit = _flying[k]
		if s.alive or s.embodied:
			if not s.airborne and s.knock == Vector3.ZERO:
				_flying.remove_at(k)
			k -= 1
			continue
		var kn := s.knock
		var p := s.pos + kn * dt
		var gy := grid.height(p.x, p.z)
		if s.airborne or p.y > gy + 0.05:
			kn.y -= GRAV * dt
			if p.y <= gy and kn.y < 0.0:
				p.y = gy
				s.airborne = false
				kn = Vector3(kn.x * 0.3, 0.0, kn.z * 0.3)
		else:
			p.y = gy
			kn *= maxf(0.0, 1.0 - 4.0 * dt)
			kn.y = 0.0
		s.knock = kn
		s.pos = p
		s.vel = Vector3(kn.x, 0.0, kn.z)
		if not s.airborne and kn.length_squared() < 0.04:
			s.knock = Vector3.ZERO
			s.vel = Vector3.ZERO
			_flying.remove_at(k)
		k -= 1


func _apply_landings() -> void:
	var list := _landings.duplicate()
	_landings.clear()
	for s: Unit in list:
		if s.alive and s.land_dmg > 0.0:
			damage(s, s.land_dmg, null, Vector3.DOWN, &"crush")
			s.land_dmg = 0.0


# -----------------------------------------------------------------------------
# Steering (staggered, ~10 Hz per soldier)
# -----------------------------------------------------------------------------
func _steer_batch(dt: float, now: float) -> void:
	## Round-robin steering. The pure part (_steer) runs on WorkerThreadPool chunks; anything
	## with shared side effects (strikes, arrivals, re-paths, target loss) comes back as an
	## action code and runs here on the main thread afterwards.
	var n := soldiers.size()
	if n == 0:
		return
	_steer_acc = minf(_steer_acc + n * STEER_HZ * dt, n * 0.25 + 1.0)
	var count := mini(int(_steer_acc), n)
	_steer_acc -= count
	if count <= 0:
		return
	if _sidx.size() < count:
		_sidx.resize(count + 256)
		_sact_list.resize(count + 256)
	if _steer_cur >= n:
		_steer_cur = 0
	var cur := _steer_cur
	for k in count:
		_sidx[k] = cur
		cur += 1
		if cur >= n:
			cur = 0
	_steer_cur = cur
	_scount = count
	_snow = now
	var chunks := (count + STEER_CHUNK - 1) / STEER_CHUNK
	if _sact_n.size() < chunks:
		_sact_n.resize(chunks + 8)
	if steer_threads and chunks > 1 and not _sprof:
		var tid := WorkerThreadPool.add_group_task(_steer_chunk, chunks, _steer_threads_n, true, "sim steer")
		WorkerThreadPool.wait_for_group_task_completion(tid)
	else:
		for c in chunks:
			_steer_chunk(c)
	for c in chunks:
		var base := c * STEER_CHUNK
		_steer_calls += _sact_n[c] >> 16
		for j in _sact_n[c] & 0xFFFF:
			var i := _sact_list[base + j]
			var act := _sact[i]
			_sact[i] = 0
			if i < soldiers.size():
				_steer_action(soldiers[i], act, now)


func _steer_chunk(c: int) -> void:
	var now := _snow
	var a := c * STEER_CHUNK
	var b := mini(a + STEER_CHUNK, _scount)
	var n := soldiers.size()
	var m := 0
	var done := 0
	for k in range(a, b):
		var i := _sidx[k]
		if i >= n:
			continue
		var s: Unit = soldiers[i]
		if s.embodied or not s.alive:
			continue
		var mode := s.mode
		if mode == M_FORM and now - s.steer_t < 0.15:
			continue    # formation keeping only needs ~5 Hz (velocity feed-forward)
		done += 1
		var act := 0
		if _sprof:
			var tq := Time.get_ticks_usec()
			act = _steer(s, i, now)
			_sprof_us[mode] += Time.get_ticks_usec() - tq
			_sprof_n[mode] += 1
			_steer_calls_tot += 1
		else:
			act = _steer(s, i, now)
		if act != 0:
			_sact[i] = act
			_sact_list[a + m] = i
			m += 1
	_sact_n[c] = m | (done << 16)


func _steer_action(s: Unit, act: int, now: float) -> void:
	match act:
		A_LOSE_TARGET:
			var t: Unit = s.target
			if t == null or not t.alive:
				_set_target(s, null)
				if s.mode == M_FIGHT:
					s.mode = M_FORM if s.regiment else M_IDLE
		A_STRIKE:
			var t: Unit = s.target
			if t and t.alive and s.mode == M_FIGHT and now >= s.next_atk and now >= s.lock_until:
				_start_strike(s, t, now)
		A_ARRIVE:
			_arrive(s)
		A_REPATH:
			if s.mode == M_PATH:
				move_soldier(s, s.goal, s.running)
		A_BSTRIKE:
			if s.mode == M_BUILDING and now >= s.next_atk and now >= s.lock_until:
				_start_building_strike(s, now)


func _steer(s: Unit, i: int, now: float) -> int:
	## Pure per-soldier steering (thread-safe): writes only this soldier and its array slots.
	var act := 0
	if _sprof:
		_sq0 = Time.get_ticks_usec()
	var sdt := clampf(now - s.steer_t, 0.02, 0.4)
	s.steer_t = now
	var p := s.pos
	var r: Troop = s.regiment
	var vx := 0.0
	var vz := 0.0
	var spd_cap := s.speed_walk
	var face := _face[i]
	var face_move := true
	var sep := true
	var mode := s.mode
	if _kf[i] != 0 and (s.airborne or s.knock.x * s.knock.x + s.knock.z * s.knock.z > 2.0):
		_dvx[i] = 0.0
		_dvz[i] = 0.0
		return 0
	if mode == M_HIDDEN:
		_dvx[i] = 0.0
		_dvz[i] = 0.0
		return 0
	var fat := r.fatigue if r else 0.0
	var fmul := 1.0 - 0.25 * fat
	match mode:
		M_FORM:
			if r == null:
				s.mode = M_IDLE
				return 0
			var an: Vector3 = r.anchor
			var bs: Basis = r.basis
			var sl: Vector2 = s.slot
			var gx := an.x + bs.x.x * sl.x + bs.z.x * sl.y
			var gz := an.z + bs.x.z * sl.x + bs.z.z * sl.y
			var ex := gx - p.x
			var ez := gz - p.z
			var e2 := ex * ex + ez * ez
			_err[i] = sqrt(e2)
			var moving: bool = r.anchor_moving
			var running: bool = r.run and moving
			if e2 < 0.04 and not moving:
				# settled on the slot: no motion, no separation, re-check in ~0.5 s when calm
				vx = 0.0
				vz = 0.0
				sep = false
				if not r.near_enemy and r.mode == Troop.R_FORM:
					s.steer_t = now + 0.3
			else:
				var cv: Vector3 = r.cvel
				vx = cv.x + ex * 2.2
				vz = cv.z + ez * 2.2
				if r.is_cav and running:
					spd_cap = r.runv * fmul
				elif running or e2 > 9.0:
					spd_cap = s.speed_run * fmul
				else:
					spd_cap *= (1.75 if r.quick else 1.2) * fmul
			face_move = moving and e2 > 1.0
			face = r.ayaw
			if r.mode == Troop.R_FIRE:
				if r.fire_target and not r.is_cav:
					var tc := r.fire_target.center
					face = atan2(tc.x - p.x, tc.z - p.z)
					face_move = false
				elif r.fire_building:
					face = atan2(r.fire_building.pos.x - p.x, r.fire_building.pos.z - p.z)
					face_move = false
			if e2 > 16.0 and _blk[grid.cell_of(gx, gz)] != 0:
				# slot inside an obstacle: follow the anchor's path line instead
				vx = an.x - p.x
				vz = an.z - p.z
		M_FIGHT:
			var t: Unit = s.target
			if t == null or not t.alive:
				return A_LOSE_TARGET
			var tx := t.pos.x - p.x
			var tz := t.pos.z - p.z
			var d := sqrt(tx * tx + tz * tz) + 0.0001
			var want := s.reach * 0.8 + t.radius * 0.6
			if s.mount != &"" and t.mount == &"":
				want = s.reach * 0.7
			face = atan2(tx, tz)
			face_move = false
			if d > want + 0.25:
				var sp := minf((d - want) * 2.5, s.speed_run if d > 4.0 else s.speed_walk * 1.3)
				vx = tx / d * sp
				vz = tz / d * sp
				spd_cap = s.speed_run * fmul
				if r and r.is_cav:
					spd_cap = minf(r.runv * 0.6, 7.0)
				if d > 3.5:
					face_move = true
			elif d < want - 0.5:
				vx = -tx / d * 0.7
				vz = -tz / d * 0.7
			if now < s.lock_until and s.strike_at > now:
				vx *= 0.3
				vz *= 0.3
			if d <= s.reach + t.radius + 0.25 and now >= s.next_atk and now >= s.lock_until:
				act = A_STRIKE
		M_CHARGE:
			var t: Soldier = s.target
			var gx := s.goal.x
			var gz := s.goal.z
			if t and t.alive:
				gx = t.pos.x + t.vel.x * 0.4
				gz = t.pos.z + t.vel.z * 0.4
			var tx := gx - p.x
			var tz := gz - p.z
			var d := sqrt(tx * tx + tz * tz) + 0.0001
			var sp := r.runv if r else s.speed_run
			# overshoot: keep galloping through the point
			vx = tx / d * sp
			vz = tz / d * sp
			spd_cap = sp * fmul
			face_move = true
		M_PATH:
			if s.path.is_empty() or s.path_i >= s.path.size():
				act = A_ARRIVE
			else:
				var wp := s.path[s.path_i]
				var tx := wp.x - p.x
				var tz := wp.z - p.z
				var d2 := tx * tx + tz * tz
				var last := s.path_i == s.path.size() - 1
				if d2 < (0.36 if last else 2.25):
					s.path_i += 1
					if s.path_i >= s.path.size():
						act = A_ARRIVE
						tx = 0.0
						tz = 0.0
					else:
						wp = s.path[s.path_i]
						tx = wp.x - p.x
						tz = wp.z - p.z
				var d := sqrt(tx * tx + tz * tz) + 0.0001
				var sp := s.speed_run if s.running else s.speed_walk
				if r and r.is_cav and s.running:
					sp = r.runv
				sp *= fmul
				if last:
					sp = minf(sp, d * 2.0)
				vx = tx / d * sp
				vz = tz / d * sp
				spd_cap = sp
				# stuck detection (pushed back by a crowd or obstacle)
				if _vx[i] * _vx[i] + _vz[i] * _vz[i] < 0.04 and sp > 0.5:
					s.stuck += sdt
					if s.stuck > 3.0:
						s.stuck = 0.0
						act = A_REPATH
				else:
					s.stuck = maxf(0.0, s.stuck - sdt)
		M_FLEE:
			var tx := s.flee_to.x - p.x
			var tz := s.flee_to.z - p.z
			var d := sqrt(tx * tx + tz * tz) + 0.0001
			var sp := (r.runv if r and r.is_cav else s.speed_run) * (0.8 + 0.2 * (1.0 - fat))
			if d < 6.0:
				sp = d
			vx = tx / d * sp
			vz = tz / d * sp
			spd_cap = sp
			if grid.block[grid.cell_of(p.x + vx, p.z + vz)] != 0:
				# blocked: veer sideways
				var t2 := vx
				vx = -vz
				vz = t2
		M_CREW, M_BUILDING:
			var tx := s.goal.x - p.x
			var tz := s.goal.z - p.z
			var d2 := tx * tx + tz * tz
			if d2 > 0.04:
				var d := sqrt(d2)
				var sp := minf(d * 2.5, s.speed_run if d > 5.0 else s.speed_walk)
				vx = tx / d * sp
				vz = tz / d * sp
				spd_cap = s.speed_run
			if mode == M_CREW:
				var e: SiegeEngine = s.engine
				if e:
					vx += e.vel.x
					vz += e.vel.z
					face = e.yaw
					face_move = false
					sep = d2 > 1.0
			else:
				var b := s.strike_building
				var ee := s.target_engine
				if ee and ee.alive:
					face = atan2(ee.pos.x - p.x, ee.pos.z - p.z)
				elif b and b.alive:
					var cp := b.closest_point(p)
					face = atan2(cp.x - p.x, cp.z - p.z)
				face_move = d2 > 2.0
				if d2 < 0.8 and now >= s.next_atk and now >= s.lock_until:
					act = A_BSTRIKE
		M_IDLE:
			if s.has_goal and not s.path.is_empty() and s.path_i < s.path.size():
				s.mode = M_PATH
			face_move = false
	var tq1 := Time.get_ticks_usec() if _sprof else 0
	# separation from neighbours (mass weighted), 2x2 cells (3x3 for riders)
	if sep:
		var fx := (p.x + _half) * 0.5
		var fz := (p.z + _half) * 0.5
		var cx := clampi(int(fx), 1, _gn - 2)
		var cz := clampi(int(fz), 1, _gn - 2)
		var sx := 0.0
		var sz := 0.0
		var mi := s.mass
		var ri := s.radius + 0.12
		var big := s.radius > 0.5
		var x0 := cx - 1 if (big or fx - cx < 0.5) else cx
		var z0 := cz - 1 if (big or fz - cz < 0.5) else cz
		var w := 3 if big else 2
		# horses are long: between two riders the along-body distance counts x0.7, so they keep
		# ~2.7 m nose to tail but ~1.9 m side by side
		var hx := sin(_yw[i]) if big else 0.0
		var hz := cos(_yw[i]) if big else 0.0
		for dz in w:
			var row := (z0 + dz) * _gn + x0
			for dx in w:
				var j := _heads[row + dx]
				while j >= 0:
					if j != i:
						var ddx := p.x - _px[j]
						var ddz := p.z - _pz[j]
						var rr := ri + _pr[j]
						var d2 := ddx * ddx + ddz * ddz
						if big and _pr[j] > 0.5:
							var al := (ddx * hx + ddz * hz) * 0.7
							var sd := ddx * hz - ddz * hx
							d2 = al * al + sd * sd
						if d2 < rr * rr:
							if d2 > 0.0001:
								var d := sqrt(d2)
								var wgt := 2.0 * _pm[j] / (mi + _pm[j])
								var ov := (rr - d) / d * wgt
								sx += ddx * ov
								sz += ddz * ov
							else:
								sx += randf_range(-0.3, 0.3)
								sz += randf_range(-0.3, 0.3)
					j = _nxt[j]
		vx += sx * SEP_GAIN
		vz += sz * SEP_GAIN
		spd_cap += sqrt(sx * sx + sz * sz) * SEP_GAIN * 0.5
	var tq2 := Time.get_ticks_usec() if _sprof else 0
	# building/terrain look-ahead: slide along walls
	var bk := 0
	var lc := 0
	if vx != 0.0 or vz != 0.0:
		var la := clampf(0.6 / maxf(0.5, sqrt(vx * vx + vz * vz)), 0.3, 0.9)
		lc = clampi(int((p.z + vz * la + _half) * 0.5), 0, _gn - 1) * _gn + clampi(int((p.x + vx * la + _half) * 0.5), 0, _gn - 1)
		bk = _blk[lc]
	if bk != 0:
		var b := grid.building_at_cell(lc) if bk == 2 else null
		if bk == 1 or (b and not (b.faction == s.faction and b.role() == &"gate")):
			var nx := 0.0
			var nz := 0.0
			if b:
				var l := b.to_local(p)
				var lx := absf(l.x) - b.size.x * 0.5
				var lz := absf(l.z) - b.size.y * 0.5
				var nloc := Vector3(signf(l.x), 0, 0) if lx > lz else Vector3(0, 0, signf(l.z))
				var nw := b.basis() * nloc
				nx = nw.x
				nz = nw.z
			else:
				var ccx := -_half + (lc % _gn + 0.5) * 2.0
				var ccz := -_half + (lc / _gn + 0.5) * 2.0
				nx = p.x - ccx
				nz = p.z - ccz
				var nl := sqrt(nx * nx + nz * nz) + 0.0001
				nx /= nl
				nz /= nl
			var vn := vx * nx + vz * nz
			if vn < 0.0:
				vx -= nx * vn * 1.1
				vz -= nz * vn * 1.1
	# ground: mud, marsh and wading slow men down; horses bog down harder in mud
	var gk := grid.gspd[clampi(int((p.z + _half) * 0.25), 0, grid.gn - 1) * grid.gn + clampi(int((p.x + _half) * 0.25), 0, grid.gn - 1)]
	if gk < 250:
		var g := gk * 0.0039216
		spd_cap *= g * (0.55 + 0.45 * g) if s.mount != &"" else g
	# cap speed
	var v2 := vx * vx + vz * vz
	if v2 > spd_cap * spd_cap:
		var k := spd_cap / sqrt(v2)
		vx *= k
		vz *= k
		v2 = spd_cap * spd_cap
	if v2 < 0.0025:
		vx = 0.0
		vz = 0.0
		v2 = 0.0
	_dvx[i] = vx
	_dvz[i] = vz
	if face_move and v2 > 0.09:
		face = atan2(vx, vz)
	_face[i] = face
	var tq3 := Time.get_ticks_usec() if _sprof else 0
	_anim_locomotion(s, sqrt(v2) if v2 > 0.0 else 0.0, now, i)
	if _sprof:
		_ssec[1] += tq2 - tq1
		_ssec[2] += tq3 - tq2
		_ssec[3] += Time.get_ticks_usec() - tq3
		_ssec[0] += tq1 - _sq0
	return act


func _arrive(s: Unit) -> void:
	s.path = PackedVector3Array()
	s.path_i = 0
	s.has_goal = false
	s.user.erase("path")
	if s.mode == M_PATH:
		s.mode = M_FORM if s.regiment else M_IDLE
		if s.regiment:
			regs.on_soldier_arrived(s)


# -----------------------------------------------------------------------------
# Animation helpers
# -----------------------------------------------------------------------------
func _anim_locomotion(s: Unit, spd: float, now: float, i: int) -> void:
	var vx := _vx[i]
	var vz := _vz[i]
	var actual := sqrt(vx * vx + vz * vz)
	var v := maxf(actual, spd * 0.6) if spd > 0.0 else actual
	var lock: float = s.lock_until
	if s.mount != &"":
		var md: Dictionary = Defs.MOUNTS.get(s.mount, {})
		var ms: Dictionary = _mount_speed.get(s.mount, {})
		var clip := &"Idle"
		var cs := 1.0
		if v < 0.25:
			clip = &"Idle"
		elif v < md.get("walk", 1.7) * 1.5:
			clip = &"Walk"
			cs = ms.get(&"Walk", md.get("walk", 1.7))
		elif v < md.get("trot", 4.0) * 1.35:
			clip = &"Trot"
			cs = ms.get(&"Trot", md.get("trot", 4.0))
		else:
			clip = &"Gallop"
			cs = ms.get(&"Gallop", md.get("gallop", 10.0))
		if now >= lock or s.mount_anim == &"Rear":
			if s.mount_anim != &"Rear" or now >= lock:
				_loop_mount(s, clip, clampf(v / cs, 0.5, 1.8) if clip != &"Idle" else 1.0)
		if now >= lock and s.anim != &"Ride":
			s.play(&"Ride")
		return
	if now < lock:
		return
	var a: StringName = s.anim
	if v < 0.2:
		if s.braced:
			if a != &"Brace":
				s.play(&"Brace")
			return
		if s.mode == M_FIGHT:
			# Combat stance between strikes: weapon up, weight forward (falls back to Idle
			# on rigs without a Guard clip). Random phase so a line doesn't breathe in sync.
			if a != &"Guard" and a in _GUARD_FROM:
				s.play(&"Guard", randf_range(0.9, 1.1))
				s.anim_t0 -= randf() * 2.0
			return
		if a != &"Idle" and a in _GUARD_FROM:
			s.play(&"Idle", randf_range(0.85, 1.15))
		return
	if s.mode == M_CREW and s.engine and s.engine.vel.length_squared() > 0.01:
		_loop(s, &"Push", clampf(v / _clip_speed.get(&"Push", 0.7), 0.5, 1.8))
		return
	if v < 2.3:
		_loop(s, &"Walk", clampf(v / s.walk_speed_clip, 0.45, 1.8))
	else:
		_loop(s, &"Run", clampf(v / s.run_speed_clip, 0.6, 1.8))


## Clips a standing soldier leaves for Guard (fighting) or Idle (not fighting).
const _GUARD_FROM := [&"Idle", &"Guard", &"Walk", &"Run", &"Brace", &"Push", &"Attack1", &"Attack2",
	&"Attack3", &"Thrust", &"Hit", &"Block", &"Shoot"]


## Foot strike for melee: forehand cut most often, then backhand, overhead and thrust;
## never the same blow twice in a row.
func _pick_strike(s: Unit) -> StringName:
	var r := randf()
	var c: StringName = &"Attack1" if r < 0.36 else (&"Attack2" if r < 0.62 else (&"Attack3" if r < 0.82 else &"Thrust"))
	if c == s.anim:
		c = Defs.STRIKE_CLIPS[(Defs.STRIKE_CLIPS.find(c) + 1 + randi() % 3) % Defs.STRIKE_CLIPS.size()]
	return c


func _loop(s: Soldier, clip: StringName, spd: float) -> void:
	## Phase-continuous looping clip with speed matched to velocity.
	if s.anim == clip:
		if absf(spd - s.anim_speed) > s.anim_speed * 0.12:
			var now := Game.time
			var phase := (now - s.anim_t0) * s.anim_speed
			s.anim_speed = spd
			s.anim_t0 = now - phase / spd
		return
	s.anim = clip
	s.anim_speed = spd
	s.anim_t0 = Game.time - randf() * 0.5
	s.state = Soldier.State.MOVE


func _loop_mount(s: Soldier, clip: StringName, spd: float) -> void:
	if s.mount_anim == clip:
		if absf(spd - s.mount_anim_speed) > s.mount_anim_speed * 0.12:
			var now := Game.time
			var phase := (now - s.mount_anim_t0) * s.mount_anim_speed
			s.mount_anim_speed = spd
			s.mount_anim_t0 = now - phase / spd
		return
	s.mount_anim = clip
	s.mount_anim_speed = spd
	s.mount_anim_t0 = Game.time - randf() * 0.3


func clip_info(model: StringName, clip: StringName) -> Vector2:
	## x = length (s) at speed 1, y = impact/release fraction.
	var md: Dictionary = _clip_data.get(model, {})
	if md.has(clip):
		return md[clip]
	var length := Game.crowd.clip_length(model, clip) if Game.crowd else 1.0
	var frac := 0.45
	match clip:
		&"Shoot", &"RideShoot":
			frac = 0.6
		&"RideAttack":
			frac = 0.5
		&"Death1", &"Death2":
			frac = 0.6
	var mm: Variant = _models_manifest.get(String(model), null)
	if mm is Dictionary and mm.has("clips") and mm.clips.has(String(clip)):
		var cd: Dictionary = mm.clips[String(clip)]
		length = cd.get("length", length)
		frac = cd.get("impact", cd.get("release", cd.get("ground", frac)))
	var v := Vector2(maxf(0.2, length), clampf(frac, 0.05, 0.95))
	md[clip] = v
	_clip_data[model] = md
	return v


# -----------------------------------------------------------------------------
# Thinking (staggered, ~4 Hz): target selection, engagement
# -----------------------------------------------------------------------------
func _think_batch(dt: float, now: float) -> void:
	var n := soldiers.size()
	if n == 0:
		return
	_think_acc = minf(_think_acc + n * THINK_HZ * dt, n * 0.12 + 1.0)
	_emb = null
	var av := Game.avatar
	if av and av.soldier and av.soldier.embodied and av.soldier.alive and av.soldier is Unit:
		_emb = av.soldier
	var count := mini(int(_think_acc), n)
	_think_acc -= count
	for _k in count:
		if _think_cur >= soldiers.size():
			_think_cur = 0
			if soldiers.is_empty():
				return
		var s: Unit = soldiers[_think_cur]
		_think_cur += 1
		if s.embodied or not s.alive:
			continue
		_think_calls += 1
		_think(s, now)


func _think(s: Unit, now: float) -> void:
	var r: Troop = s.regiment
	var mode := s.mode
	if mode == M_HIDDEN or mode == M_CHARGE:
		return
	if r == null:
		_think_loner(s, now)
		return
	if r.routing:
		if mode != M_FLEE:
			_set_target(s, null)
			s.mode = M_FLEE
			s.flee_to = regs.flee_point(r, s)
		return
	if mode == M_FLEE:
		s.mode = M_FORM
	var t: Unit = s.target
	if t == null and _emb and _emb != s and _engage_avatar(s, r, now):
		return
	if not r.near_enemy and t == null:
		if mode == M_FIGHT:
			s.mode = M_FORM
		return
	# validate current target
	if t:
		var dx := t.pos.x - s.pos.x
		var dz := t.pos.z - s.pos.z
		var leash := 14.0 if r.mode == Troop.R_MELEE else 6.0
		if r.is_cav:
			leash *= 1.6
		if not t.alive or t.mode == M_HIDDEN or dx * dx + dz * dz > leash * leash:
			_set_target(s, null)
			t = null
		elif t.atk_n > 3 and now - s.foe_t > 2.0:
			# over-crowded target: look for a free foe nearby
			s.foe_t = now
			var alt := _find_foe(s, 4.0, r)
			if alt and alt != t and alt.atk_n < t.atk_n - 1:
				_set_target(s, alt)
				t = alt
	if t:
		if mode != M_FIGHT and mode != M_CREW:
			s.mode = M_FIGHT
		return
	# search radius by regiment mode and rank
	var radius := 2.6
	match r.mode:
		Troop.R_MELEE:
			radius = 9.0 if s.rank <= 1 or r.alive.size() <= r.files_eff * 2 else 3.0
			if r.is_cav:
				radius = 14.0
		Troop.R_FORM:
			radius = 3.2 if r.order == Regiment.Order.MOVE else (4.5 if r.stance == Regiment.Stance.AGGRESSIVE else 3.2)
		Troop.R_FIRE, Troop.R_SKIRMISH:
			radius = 2.4
		Troop.R_ASSAULT:
			radius = 4.0
	if mode == M_CREW:
		radius = 2.2
	if now - s.foe_t < 0.5 and radius < 5.0:
		return
	s.foe_t = now
	var foe := _find_foe(s, radius, r)
	if foe:
		_set_target(s, foe)
		if mode != M_CREW:
			s.mode = M_FIGHT
	elif mode == M_FIGHT:
		s.mode = M_FORM
	if foe == null and r.mode == Troop.R_MELEE and s.rank <= 1:
		# no men in reach: hack at an engine of the target if any
		var tr := r.target_reg
		if tr and tr.siege_engine and tr.siege_engine.alive and tr.siege_engine.pos.distance_to(s.pos) < 14.0:
			_attack_engine(s, tr.siege_engine)


func _engage_avatar(s: Unit, r: Troop, now: float) -> bool:
	## A lone embodied enemy is fought by whoever he comes close to, even on the march.
	var e: Unit = _emb
	if e.mode == M_HIDDEN or not Game.enemies(e.faction, s.faction):
		return false
	var dx := e.pos.x - s.pos.x
	var dz := e.pos.z - s.pos.z
	var d2 := dx * dx + dz * dz
	var mr := s.reach + (3.5 if s.mount != &"" else 2.5)
	if s.mode == M_CREW:
		mr = s.reach + 1.0
	if d2 <= mr * mr:
		_set_target(s, e)
		if s.mode != M_CREW:
			s.mode = M_FIGHT
		return true
	if s.missile_range > 0.0 and s.ammo > 0 and s.mode == M_FORM and d2 > 36.0 \
			and (r == null or r.mode != Troop.R_FIRE or r.fire_target == e.regiment):
		var rr := s.missile_range * 0.8
		if d2 < rr * rr and now >= s.cooldown and randf() < 0.35:
			if schedule_shot(s, randf_range(0.0, 0.5), e):
				s.cooldown = now + maxf(2.5, s.reload * 1.5)
				return true
	return false


func _think_loner(s: Unit, now: float) -> void:
	## Workers/civilians: defend themselves when an enemy is in reach.
	if s.faction < 0:
		return
	if now - s.foe_t < 1.0:
		return
	s.foe_t = now
	var t: Unit = s.target
	if t and (not t.alive or t.pos.distance_squared_to(s.pos) > 16.0):
		_set_target(s, null)
		t = null
		if s.mode == M_FIGHT:
			s.mode = M_PATH if (s.has_goal and not s.path.is_empty()) else M_IDLE
	if t == null and s.mode != M_PATH:
		var foe := _find_foe(s, 2.2, null)
		if foe:
			_set_target(s, foe)
			s.mode = M_FIGHT


func _find_foe(s: Unit, radius: float, r: Troop) -> Unit:
	var p := s.pos
	var f := s.faction
	if f < 0:
		return null
	var best: Unit = null
	var bs := INF
	var r2 := radius * radius
	var cx := clampi(int((p.x + _half) * 0.5), 1, _gn - 2)
	var cz := clampi(int((p.z + _half) * 0.5), 1, _gn - 2)
	var n := soldiers.size()
	for dz in 3:
		var row := (cz - 1 + dz) * _gn + cx - 1
		for dx in 3:
			var j := _heads[row + dx]
			while j >= 0:
				var of := _pf[j]
				if of != f and of >= 0 and j < n:
					var ddx := _px[j] - p.x
					var ddz := _pz[j] - p.z
					var d2 := ddx * ddx + ddz * ddz
					if d2 < r2:
						var o: Unit = soldiers[j]
						if o.alive and o.mode != M_HIDDEN:
							var sc := d2 + o.atk_n * 1.2
							if sc < bs:
								bs = sc
								best = o
				j = _nxt[j]
	if best or radius <= 3.0 or r == null:
		return best
	var tr: Troop = r.target_reg
	var k := 0
	for fr: Troop in r.foes:
		if k >= 3 and fr != tr:
			continue
		k += 1
		var pref := 12.0 if fr == tr else 0.0
		for o: Unit in fr.alive:
			if o.mode == M_HIDDEN:
				continue
			var ddx := o.pos.x - p.x
			var ddz := o.pos.z - p.z
			var d2 := ddx * ddx + ddz * ddz
			if d2 < r2:
				var sc := d2 + o.atk_n * 5.0 - pref
				if sc < bs:
					bs = sc
					best = o
	return best


func _set_target(s: Unit, t: Soldier) -> void:
	var old: Unit = s.target
	if old == t:
		return
	if old:
		old.atk_n = maxi(0, old.atk_n - 1)
	s.target = t
	if t:
		(t as Unit).atk_n += 1


func _attack_engine(s: Unit, e: SiegeEngine) -> void:
	s.target_engine = e
	s.strike_building = null
	s.mode = M_BUILDING
	var away := (s.pos - e.pos)
	away.y = 0.0
	var rad: float = siege.radius_of(e)
	s.goal = e.pos + away.normalized() * (rad + 0.5)


func attack_building(s: Unit, b: Building) -> void:
	s.strike_building = b
	s.target_engine = null
	s.mode = M_BUILDING
	var cp := b.closest_point(s.pos)
	var away := s.pos - cp
	away.y = 0.0
	s.goal = cp + (away.normalized() if away.length() > 0.1 else (s.pos - b.pos).normalized()) * (s.reach * 0.6 + 0.3)


# -----------------------------------------------------------------------------
# Melee strikes
# -----------------------------------------------------------------------------
func _start_strike(s: Unit, t: Unit, now: float) -> void:
	var clip := &"RideAttack" if s.mount != &"" else _pick_strike(s)
	var ci := clip_info(s.model, clip)
	var fat := s.regiment.fatigue if s.regiment else 0.0
	var spd := randf_range(0.95, 1.15) * (1.0 - 0.2 * fat)
	s.play(clip, spd, true)
	s.state = Soldier.State.FIGHT
	s.lock_until = now + ci.x / spd
	s.strike_at = now + ci.x * ci.y / spd
	s.strike_target = t
	s.next_atk = now + maxf(ci.x / spd, s.atk_interval * randf_range(0.85, 1.3) * (1.0 + 0.3 * fat))
	_strikes.append(s)
	_schedule_parry(t, s, clip, now)


## Matched pair (animation): a free defender who faces the blow raises his guard so that the parry's
## contact frame meets the attacker's impact (the clip starts in the future; the renderer keeps the
## Guard running until then). Whether the blow is stopped is still rolled in _resolve_strike; a
## blow that gets through cuts the parry short with Hit.
func _schedule_parry(t: Unit, a: Unit, clip: StringName, now: float) -> void:
	if t == null or not t.alive or t.embodied or t.mount != &"" or t.braced or now < t.lock_until or t.strike_at > now:
		return
	var dx := a.pos.x - t.pos.x
	var dz := a.pos.z - t.pos.z
	var tf := t.forward()
	if dx * tf.x + dz * tf.z < 0.3 * sqrt(dx * dx + dz * dz):
		return
	var pc: StringName = Game.crowd.call(&"parry_clip", t.model, clip) if Game.crowd and Game.crowd.has_method(&"parry_clip") else &"Block"
	var pi := clip_info(t.model, pc)
	var contact := pi.x * pi.y
	var pspd := 1.0
	var start := a.strike_at - contact
	if start < now:
		pspd = clampf(contact / maxf(a.strike_at - now, 0.05), 1.0, 1.7)
		start = maxf(now, a.strike_at - contact / pspd)
	t.play(pc, pspd, true)
	t.anim_t0 = start
	t.lock_until = start + pi.x / pspd


func _start_building_strike(s: Unit, now: float) -> void:
	# hacking at timber and stone: overhead blows and forehand cuts
	var clip := &"RideAttack" if s.mount != &"" else (&"Attack3" if randf() < 0.5 else &"Attack1")
	var ci := clip_info(s.model, clip)
	s.play(clip, 1.0, true)
	s.lock_until = now + ci.x
	s.strike_at = now + ci.x * ci.y
	s.strike_target = null
	s.next_atk = now + s.atk_interval * randf_range(1.0, 1.4)
	_strikes.append(s)


func _step_strikes(now: float) -> void:
	var k := _strikes.size() - 1
	while k >= 0:
		var a: Unit = _strikes[k]
		if not a.alive or a.strike_at < 0.0:
			_strikes[k] = _strikes[_strikes.size() - 1]
			_strikes.pop_back()
		elif now >= a.strike_at:
			_strikes[k] = _strikes[_strikes.size() - 1]
			_strikes.pop_back()
			a.strike_at = -1.0
			if a.strike_target:
				_resolve_strike(a, a.strike_target as Unit, now)
			else:
				_resolve_building_strike(a)
		k -= 1


func _resolve_strike(a: Unit, t: Unit, now: float) -> void:
	if t == null or not t.alive or t.mode == M_HIDDEN:
		return
	var dx := t.pos.x - a.pos.x
	var dz := t.pos.z - a.pos.z
	var d := sqrt(dx * dx + dz * dz) + 0.0001
	if d > a.reach + t.radius + 0.7:
		return  # target stepped out of reach: swing misses air
	var dir := Vector3(dx / d, 0.0, dz / d)
	var tf := t.forward()
	var front := -(dir.x * tf.x + dir.z * tf.z)    # 1 = attacker in front of target
	# player guard (avatar agreement): within avatar.block_arc (half-angle, default 60 deg) of block_yaw
	if t.embodied and t.user.get("avatar.blocking", false):
		var by: float = t.user.get("avatar.block_yaw", t.yaw)
		var arc: float = t.user.get("avatar.block_arc", deg_to_rad(60.0))
		var to_att := atan2(-dir.x, -dir.z)
		if absf(wrapf(to_att - by, -PI, PI)) <= arc:
			t.stamina = maxf(0.0, t.stamina - 0.06)
			Game.blocked.emit(t, a, t.pos + Vector3.UP * 1.3 - dir * 0.3)
			return
	var ra := a.regiment as Troop
	var rt := t.regiment as Troop
	var fa := ra.fatigue if ra else 0.0
	var ft := rt.fatigue if rt else 0.0
	var atk := a.attack * (1.0 - 0.3 * fa)
	var since := now - a.charge_t
	if since < 6.0:
		atk += a.charge_bonus * exp(-since / 2.5)
	if t.mount != &"":
		atk += a.bonus_vs_cav
	var dfn := t.defense * (1.0 - 0.3 * ft)
	if front > 0.3:
		dfn += t.shield * 6.0
	elif front > -0.4:
		dfn *= 0.6
	else:
		dfn *= 0.25
	if t.mode == M_FLEE:
		dfn *= 0.2
	if t.strike_at > now:
		dfn *= 0.85
	if a.mount != &"" and t.mount == &"":
		atk += 2.0   # height advantage
	var p_hit := clampf(0.45 + (atk - dfn) * 0.035, 0.08, 0.95)
	var hit_pos := t.pos + Vector3.UP * (2.4 if t.mount != &"" else 1.35) - dir * 0.25
	if randf() < p_hit:
		if t.lock_until > now and (t.anim == &"Block" or t.anim == &"ParryL" or t.anim == &"ParryR"):
			t.lock_until = now   # the blow beat the parry: let the Hit reaction play
		var kind := a.wkind
		if a.mount != &"" and since < 3.0 and a.charge_hits <= 1:
			kind = &"pierce"
		var dmg := (6.0 + atk * 1.6) * randf_range(0.7, 1.3)
		damage(t, dmg, a, dir, kind)
		if t.alive and kind == &"blunt" or (not t.alive and kind == &"chop" and randf() < 0.3):
			knock(t, dir * 1.5)
		if front <= -0.4 and rt:
			rt.flank_hits += 0.5
	else:
		Game.blocked.emit(t, a, hit_pos)
		if not t.embodied and now >= t.lock_until and t.strike_at < now and t.mount == &"":
			t.play(&"Block", randf_range(1.0, 1.3), true)
			t.lock_until = now + 0.5
		if not t.embodied and t.mount == &"" and a.mass > t.mass * 3.0:
			knock(t, dir * 1.2)


func _resolve_building_strike(a: Unit) -> void:
	var e := a.target_engine
	if e and e.alive:
		if e.pos.distance_to(a.pos) < siege.radius_of(e) + a.reach + 1.0:
			# axes chop timber; swords and spears do far less to a hide-covered frame (Defs "resist")
			siege.damage_engine(e, (6.0 + a.attack * 1.6) * randf_range(0.8, 1.2), &"chop" if a.wkind == &"chop" else &"blade", a.faction)
		return
	var b := a.strike_building
	if b and b.alive and Game.economy:
		var cp := b.closest_point(a.pos)
		if cp.distance_to(a.pos) < a.reach + 1.2:
			var torch: bool = (b.def().get("role", &"") != &"wall" and b.def().get("role", &"") != &"tower" and b.def().get("role", &"") != &"gate") and randf() < 0.12
			var kind := &"fire" if torch else (&"chop" if a.wkind == &"chop" else &"blade")
			Game.economy.damage_building(b, (4.0 + a.attack) * (2.0 if a.wkind == &"chop" else 1.0), cp + Vector3.UP * 1.2, kind, a.faction)


# -----------------------------------------------------------------------------
# Cavalry contact (every frame for charging riders)
# -----------------------------------------------------------------------------
func start_charge(s: Unit, target: Soldier, through: Vector3) -> void:
	s.mode = M_CHARGE
	_set_target(s, target)
	s.goal = through
	s.charge_hits = 0
	if not _chargers.has(s):
		_chargers.append(s)


func end_charge(s: Unit) -> void:
	if s.mode == M_CHARGE:
		s.mode = M_FIGHT if (s.target and s.target.alive) else M_FORM
	_chargers.erase(s)


func _step_chargers(now: float) -> void:
	var k := _chargers.size() - 1
	while k >= 0:
		var c: Unit = _chargers[k]
		if not c.alive or c.mode != M_CHARGE:
			_chargers.remove_at(k)
			k -= 1
			continue
		var v := c.vel
		var spd := sqrt(v.x * v.x + v.z * v.z)
		if spd > 3.0:
			_charge_contacts(c, spd, now)
		if c.alive and c.mode == M_CHARGE:
			var since := now - c.charge_t
			if (c.charge_hits > 0 and spd < 2.5 and since > 0.3) or since > 3.5 and c.charge_hits > 0:
				end_charge(c)
		k -= 1


func _charge_contacts(c: Unit, spd: float, now: float) -> void:
	var fw := Vector3(c.vel.x / spd, 0.0, c.vel.z / spd)
	var px := c.pos.x + fw.x * 1.1
	var pz := c.pos.z + fw.z * 1.1
	var cx := clampi(int((px + _half) * 0.5), 1, _gn - 2)
	var cz := clampi(int((pz + _half) * 0.5), 1, _gn - 2)
	var f := c.faction
	var n := soldiers.size()
	for dz in 3:
		var row := (cz - 1 + dz) * _gn + cx - 1
		for dx in 3:
			var j := _heads[row + dx]
			while j >= 0:
				var nj := _nxt[j]
				if j < n and _pf[j] != f and _pf[j] >= 0:
					var ddx := _px[j] - px
					var ddz := _pz[j] - pz
					var rr := 0.75 + _pr[j]
					if ddx * ddx + ddz * ddz < rr * rr:
						var o: Unit = soldiers[j]
						if o.alive and o.mode != M_HIDDEN and o.user.get("sim.ch", -1) != c.uid:
							o.user["sim.ch"] = c.uid
							_charge_hit(c, o, spd, fw, now)
							if not c.alive or c.mode != M_CHARGE:
								return
							spd = sqrt(c.vel.x * c.vel.x + c.vel.z * c.vel.z)
							if spd < 2.5:
								return
				j = nj


func _charge_hit(c: Unit, o: Unit, spd: float, fw: Vector3, now: float) -> void:
	var r := c.regiment as Troop
	var ro := o.regiment as Troop
	var to := o.pos - c.pos
	to.y = 0.0
	var dir := to.normalized() if to.length() > 0.05 else fw
	var of := o.forward()
	var frontal := -(fw.x * of.x + fw.z * of.z) > 0.35
	var gallop := r.runv if r else 10.0
	var sf := clampf(spd / maxf(4.0, gallop), 0.2, 1.3)
	if o.braced and frontal and o.mount == &"":
		# braced spears stop the horse dead: rider hurt, horse rears
		var dmg := (o.attack + o.bonus_vs_cav * 2.0) * sf * randf_range(1.0, 1.6) + 10.0
		damage(c, dmg, o, -dir, &"pierce")
		if c.alive:
			c.play_mount(&"Rear", 1.0, true)
			c.lock_until = now + (Game.crowd.mount_clip_length(c.mount, &"Rear") if Game.crowd else 1.6)
			set_vel(c, Vector3.ZERO)
			c.knock += -fw * 2.0
			mark_knock(c)
			c.charge_t = now
			c.charge_hits += 3
			end_charge(c)
			_set_target(c, o)
			c.mode = M_FIGHT
		if randf() < 0.35:
			damage(o, c.charge_bonus * sf * 0.6, c, fw, &"trample")
		if randf() < 0.3:
			knock(o, fw * 2.5)
		if r and not r.charge_impacted:
			r.charge_impacted = true
			Game.charge_impact.emit(r, o.pos, sf * 0.5)
		return
	# full impact: momentum transfer
	var m_ratio := c.mass / (c.mass + o.mass)
	var kv := spd * m_ratio * 1.15
	var first := c.charge_hits == 0
	var dmg := (c.charge_bonus * (1.2 if first else 0.7) + c.attack) * sf * randf_range(0.8, 1.25)
	if o.mount != &"":
		dmg *= 0.6
		kv *= 0.35
	var side := Vector3(-fw.z, 0.0, fw.x) * (1.0 if randf() < 0.5 else -1.0)
	var push := (fw * 0.75 + dir * 0.45 + side * 0.25).normalized()
	if o.mount == &"":
		var up := 0.0
		if kv > 6.5:
			up = randf_range(2.5, 5.0) * sf
		knock(o, push * kv + Vector3.UP * up)
	else:
		knock(o, push * kv)
	c.charge_hits += 1
	c.charge_t = now
	damage(o, dmg, c, push, &"pierce" if first else &"trample")
	# rider loses speed per body ploughed through
	var loss := clampf(o.mass / c.mass * 1.6, 0.08, 0.6)
	if o.mount != &"":
		loss = 0.7
	set_vel(c, c.vel * (1.0 - loss))
	if ro:
		ro.shock = minf(0.6, ro.shock + 0.03 * sf * (2.0 if not frontal else 1.0))
	if r and not r.charge_impacted:
		r.charge_impacted = true
		Game.charge_impact.emit(r, o.pos, sf)
		if Game.fx:
			Game.fx.shake(o.pos, 0.35 * sf)
	if o.alive and c.charge_hits >= 3:
		end_charge(c)
		_set_target(c, o)
		c.mode = M_FIGHT


## Trample: galloping riders (not charging) bowling into infantry. Called from regiments.
func trample(c: Unit, o: Unit, spd: float) -> void:
	var fw := Vector3(c.vel.x, 0.0, c.vel.z).normalized()
	knock(o, fw * spd * 0.4)
	damage(o, spd * 1.8, c, fw, &"trample")


# -----------------------------------------------------------------------------
# Missile shooters (scheduled volleys / fire at will)
# -----------------------------------------------------------------------------
func schedule_shot(s: Unit, delay: float, target: Soldier, building: Building = null, engine: SiegeEngine = null, at := Vector3.INF) -> bool:
	if s.ammo <= 0 or s.shoot_start > 0.0 or s.shoot_at > Game.time or not s.alive:
		return false
	s.shoot_start = Game.time + delay
	s.shot_target = target
	s.shot_building = building
	s.shot_engine = engine
	s.shot_pos = at
	_shooters.append(s)
	return true


func _step_shooters(now: float) -> void:
	var k := _shooters.size() - 1
	while k >= 0:
		var s: Unit = _shooters[k]
		if not s.alive or s.mode == M_FIGHT or s.mode == M_FLEE:
			s.shoot_start = -1.0
			s.shoot_at = -1.0
			_shooters[k] = _shooters[_shooters.size() - 1]
			_shooters.pop_back()
			k -= 1
			continue
		if s.shoot_start > 0.0 and now >= s.shoot_start:
			s.shoot_start = -1.0
			var clip := &"RideShoot" if s.mount != &"" else &"Shoot"
			var ci := clip_info(s.model, clip)
			var spd := clampf(ci.x / maxf(0.8, s.reload * 0.8), 1.0, 1.6)
			s.play(clip, spd, true)
			s.state = Soldier.State.SHOOT
			s.lock_until = now + ci.x / spd
			s.shoot_at = now + ci.x * ci.y / spd
			var aim := _shot_aim(s)
			if aim != Vector3.INF and s.mount == &"":
				set_face(s, atan2(aim.x - s.pos.x, aim.z - s.pos.z))
		elif s.shoot_start < 0.0 and s.shoot_at > 0.0 and now >= s.shoot_at:
			s.shoot_at = -1.0
			_release(s)
			_shooters[k] = _shooters[_shooters.size() - 1]
			_shooters.pop_back()
		k -= 1


func _shot_aim(s: Unit) -> Vector3:
	var t := s.shot_target
	if t and t.alive:
		return t.pos
	if s.shot_engine and s.shot_engine.alive:
		return s.shot_engine.pos
	if s.shot_building and s.shot_building.alive:
		return s.shot_building.pos
	if s.shot_pos != Vector3.INF:
		return s.shot_pos
	return Vector3.INF


func _release(s: Unit) -> void:
	var aim := Vector3.INF
	var t := s.shot_target
	var tv := Vector3.ZERO
	var fire := false
	if t and t.alive:
		aim = t.pos + Vector3.UP * (1.6 if t.mount != &"" else 1.0)
		tv = t.vel
	elif s.shot_engine and s.shot_engine.alive:
		aim = s.shot_engine.pos + Vector3.UP * 1.5
		fire = true
	elif s.shot_building and s.shot_building.alive:
		var b := s.shot_building
		var cp := b.closest_point(s.pos)
		aim = cp.lerp(b.pos, randf_range(0.1, 0.6)) + Vector3.UP * randf_range(1.0, b.height * 0.8)
		fire = true
	elif s.shot_pos != Vector3.INF:
		aim = s.shot_pos
	if aim == Vector3.INF:
		return
	var from := s.pos + Vector3.UP * (2.7 if s.mount != &"" else 1.55) + s.forward() * 0.4
	var dist := Vector2(aim.x - from.x, aim.z - from.z).length()
	if dist > s.missile_range * 1.2:
		return
	var arc := s.arc and dist > 25.0
	# lead the target by the estimated flight time (imperfectly)
	var flight: float = missiles.flight_time(dist, arc, s.mkind)
	aim += tv * flight * randf_range(0.5, 1.0)
	var moving := Vector2(s.vel.x, s.vel.z).length()
	var sigma := 0.35 + dist * (0.02 if arc else 0.011) + Vector2(tv.x, tv.z).length() * 0.18
	if moving > 1.0:
		sigma += 0.4 + dist * 0.008
	var r := s.regiment as Troop
	if r:
		sigma *= 1.0 + 0.6 * r.fatigue
	# units round 4: Defs missile "accuracy" (scatter multiplier) and "splash" (naphtha pots)
	var md: Dictionary = s.def().get("missile", {})
	sigma *= float(md.get("accuracy", 1.0))
	aim.x += randfn(0.0, sigma)
	aim.z += randfn(0.0, sigma)
	if not arc:
		aim.y += randfn(0.0, sigma * 0.25)
	s.ammo -= 1
	if _fire_volley(s):
		fire = true
	missiles.launch(s.mkind, from, aim, s.faction, s.missile_damage, s, arc, float(md.get("splash", 0.0)), fire)
	if s.faction >= 0 and stats.has(s.faction):
		stats[s.faction].shots += 1
	if s.mount == &"":
		set_face(s, atan2(aim.x - from.x, aim.z - from.z))


## Fire arrows (Regiment.fire_arrows): every shot of a volley burns while the regiment has
## fire_ammo; one fire_ammo is spent per volley (volleys are told apart by Troop.volley_t,
## which regiments.gd sets when it schedules one). Out of ammo: back to plain arrows.
func _fire_volley(s: Unit) -> bool:
	var r := s.regiment as Troop
	if r == null or not r.fire_arrows:
		return false
	if r.user.get("sim.fire_vt", -1.0) != r.volley_t:
		if r.fire_ammo <= 0:
			r.fire_arrows = false
			return false
		r.fire_ammo -= 1
		r.user["sim.fire_vt"] = r.volley_t
	return true


func _process_burning(dt: float) -> void:
	var k := _burning.size() - 1
	while k >= 0:
		var s: Unit = _burning[k]
		var t: float = s.user.get("sim.burn", 0.0) - dt
		if not s.alive or t <= 0.0:
			s.user.erase("sim.burn")
			_burning.remove_at(k)
		else:
			s.user["sim.burn"] = t
			damage(s, 7.0 * dt, null, Vector3.UP, &"fire")
		k -= 1


# =============================================================================
# Summary
# =============================================================================
func print_summary(why: String) -> void:
	if _summary_done:
		return
	_summary_done = true
	print("==== SIM SUMMARY (%s) t=%.1f s ====" % [why, Game.time])
	for f in Game.factions:
		var st: Dictionary = stats.get(f.id, {})
		var alive := 0
		for s in soldiers:
			if s.faction == f.id:
				alive += 1
		var lost: Dictionary = st.get("lost", {})
		var total := 0
		var parts := []
		for k in lost:
			total += lost[k]
			parts.append("%s=%d" % [k, lost[k]])
		print("  %s (%d): alive=%d lost=%d [%s] kills=%d routs=%d rallies=%d fled=%d missiles=%d hits=%d" % [
			f.name, f.id, alive, total, ", ".join(parts), st.get("killed", 0), st.get("routs", 0),
			st.get("rallies", 0), st.get("fled", 0), st.get("shots", 0), st.get("hits", 0)])
	var keys := ms_samples.keys()
	keys.sort()
	var line := []
	for k in keys:
		var e: Array = ms_samples[k]
		if e[1] > 30:
			line.append("%d men: avg %.2f ms max %.2f (%d f)" % [k, e[0] / e[1], e[2], e[1]])
	print("  sim ms by soldier count: ", " | ".join(line))
	print("  peak soldiers=%d corpses=%d winner=%d" % [_peak_soldiers, corpses.size(), Game.winner])


func _microbench() -> void:
	var n := soldiers.size()
	var now := Game.time
	var cnt := mini(n, 960)
	if _sidx.size() < cnt:
		_sidx.resize(cnt + 256)
		_sact_list.resize(cnt + 256)
	for k in cnt:
		_sidx[k] = k
	_scount = cnt
	var chunks := (cnt + STEER_CHUNK - 1) / STEER_CHUNK
	if _sact_n.size() < chunks:
		_sact_n.resize(chunks + 8)
	_snow = now
	var line := "MICRO steer %d men:" % cnt
	for th in [1, 2, 3, 4, 6, 8, -1]:
		for k in n:
			(soldiers[k] as Unit).steer_t = -10.0
		var t0 := Time.get_ticks_usec()
		if th == 1:
			for c in chunks:
				_steer_chunk(c)
		else:
			var tid := WorkerThreadPool.add_group_task(_steer_chunk, chunks, th, true, "bench steer")
			WorkerThreadPool.wait_for_group_task_completion(tid)
		line += " t%d=%d" % [th, Time.get_ticks_usec() - t0]
	for c in chunks:
		_sact_n[c] = 0
	for k in cnt:
		_sact[_sidx[k]] = 0
	line += " | integ:"
	var ichunks := (n + INTEG_CHUNK - 1) / INTEG_CHUNK
	_idt = 0.0001
	_iemb = -1
	for th in [1, 2, 4, 8, -1]:
		var t0 := Time.get_ticks_usec()
		if th == 1:
			for c in ichunks:
				_integ_chunk(c)
		else:
			var tid := WorkerThreadPool.add_group_task(_integ_chunk, ichunks, th, true, "bench integ")
			WorkerThreadPool.wait_for_group_task_completion(tid)
		line += " t%d=%d" % [th, Time.get_ticks_usec() - t0]
	for c in ichunks:
		_chg_n[c] = 0
	print(line)


var _bench_acc := 0.0


func _bench_props(c: int) -> void:
	var a := c * STEER_CHUNK
	var b := mini(a + STEER_CHUNK, _scount)
	var acc := 0.0
	for k in range(a, b):
		var s: Unit = soldiers[_sidx[k]]
		for q in 20:
			acc += s.pos.x + s.speed_walk + s.radius
	_err[c] = acc


# -----------------------------------------------------------------------------
# Test camera: --simcam fight|cav|siege|army0|army1 [--simcam-dist 40] [--simcam-h 16]
# (use with --cam so the command camera stays fixed). Debug only.
# -----------------------------------------------------------------------------
var _dbg_cam := ""
var _dbg_focus := Vector3.INF
var _dbg_t := 0.0


func _debug_cam(dt: float) -> void:
	var cam := get_viewport().get_camera_3d()
	if cam == null:
		return
	_dbg_t -= dt
	if _dbg_t <= 0.0 or _dbg_focus == Vector3.INF:
		_dbg_t = 1.0
		var acc := Vector3.ZERO
		var cnt := 0
		var want := _dbg_cam
		var cands: Array[Soldier] = []
		for s: Soldier in soldiers:
			var u := s as Unit
			var ok := false
			match want:
				"fight":
					ok = u.mode == M_FIGHT or u.mode == M_CHARGE
				"cav":
					ok = s.mount != &"" and (u.mode == M_CHARGE or u.mode == M_FIGHT)
				"siege":
					ok = u.mode == M_CREW
				"army0":
					ok = s.faction == 0
				"army1":
					ok = s.faction == 1
			if ok:
				cands.append(s)
		if cands.size() >= 5:
			# densest spot: the candidate with most other candidates within 15 m
			var best := Vector3.ZERO
			var best_n := -1
			var step := maxi(1, cands.size() / 60)
			for a in range(0, cands.size(), step):
				var pa: Vector3 = cands[a].pos
				var c := 0
				for b in range(0, cands.size(), step):
					if pa.distance_squared_to(cands[b].pos) < 225.0:
						c += 1
				if c > best_n:
					best_n = c
					best = pa
			acc = best
			cnt = 1
		else:
			# nothing yet: look between the two armies
			for s: Soldier in soldiers:
				if s.faction == 0 or s.faction == 1:
					acc += s.pos
					cnt += 1
		if cnt > 0:
			var f := acc / cnt
			_dbg_focus = f if (_dbg_focus == Vector3.INF or _dbg_focus.distance_to(f) > 40.0) else _dbg_focus.lerp(f, 0.5)
	if _dbg_focus == Vector3.INF:
		return
	var dist := float(Game.arg("simcam-dist", "45"))
	var h := float(Game.arg("simcam-h", "16"))
	var yaw := float(Game.arg("simcam-yaw", "0.6"))
	var eye := _dbg_focus + Vector3(sin(yaw) * dist, 0.0, cos(yaw) * dist)
	eye.y = maxf(grid.height(eye.x, eye.z) + 2.0, _dbg_focus.y + h)
	cam.global_position = cam.global_position.lerp(eye, minf(1.0, dt * 2.0)) if cam.global_position.distance_to(eye) < 60.0 else eye
	cam.look_at(_dbg_focus + Vector3.UP * 1.0)
