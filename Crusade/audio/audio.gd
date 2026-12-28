extends AudioApi
## The Last Crusade sound manager (see audio/README.md).
## - Runtime bus layout: Master <- Music, SFX, Ambience, Voice, UI (reverb, compressors, limiter).
## - Pooled AudioStreamPlayer3D voices with priority/distance stealing, per-bank caps,
##   min intervals and spatial de-duplication (other modules also call play()).
## - Reacts to Game signals by itself, aggregating volleys/impacts and turning dense melee
##   into layered battle beds + positional "melee din" hotspots.
## - Battle-intensity estimator drives the ambient battle layers and the music state machine.
## - Virtual listener between the RTS camera and its ground focus (3 m .. 600 m heights).

const MANIFEST := "res://assets/audio/banks.json"
const ROOT := "res://assets/audio/"
const BanksData := preload("res://audio/banks_data.gd")

const VOICES := 64
const UI_VOICES := 8
const MAX_LOOPS := 40
const CELL := 48.0               ## intensity cell size (m)
const HOTSPOTS := 3
const MUSIC_STATES: Array[StringName] = [&"menu", &"peace", &"tension", &"battle", &"victory", &"defeat"]
const MUSIC_LOOPING: Array[StringName] = [&"menu", &"peace", &"tension", &"battle"]
const BUSES := ["Music", "SFX", "Ambience", "Voice", "UI"]
const SETTINGS_KEYS := {"master": "Master", "music": "Music", "sfx": "SFX", "ambience": "Ambience", "voice": "Voice", "ui": "UI"}

## soldier_hit kind -> bank
const HIT_BANK := {
	&"blade": &"sword_hit", &"chop": &"axe_hit", &"blunt": &"blunt_hit", &"pierce": &"spear_stab",
	&"arrow": &"arrow_hit_flesh", &"bolt": &"arrow_hit_flesh", &"crush": &"bone_crunch",
	&"fire": &"fire_whoosh", &"trample": &"trample",
}
## [radius m, seconds]: a bank started within radius/time of an earlier start is skipped.
const DEDUPE := {
	&"war_cry_crusader": [140.0, 2.5], &"war_cry_sultanate": [140.0, 2.5], &"horn_crusader": [400.0, 3.5],
	&"horn_sultanate": [400.0, 3.5], &"drums": [400.0, 4.0], &"charge_impact": [18.0, 0.5],
	&"trebuchet_release": [12.0, 0.6], &"mangonel_release": [12.0, 0.6], &"ballista_fire": [10.0, 0.4],
	&"ram_hit": [10.0, 0.5], &"wood_crash": [10.0, 0.3], &"stone_crash": [10.0, 0.3], &"building_collapse": [30.0, 2.0],
	&"gate_break": [30.0, 2.0], &"boulder_roll": [10.0, 1.0], &"boulder_impact": [5.0, 0.15], &"horse_gallop": [25.0, 1.5],
	&"fire_ignite": [8.0, 1.0], &"crowd_panic": [70.0, 3.0], &"crowd_cheer": [150.0, 3.0], &"decapitate": [2.0, 0.2],
}

# ---------------------------------------------------------------------------- state
var debug := false
var auto_ui_sounds := true       ## ui_select on selection_changed, ui_error/stingers on messages
var banks := {}                  ## StringName -> Dictionary (see _load_banks)
var _clock := 0.0                ## audio clock: advances only while not paused
var _ready_done := false

# listener
var _listener: AudioListener3D
var _lpos := Vector3.ZERO        ## virtual listener position
var _focus := Vector3.ZERO       ## camera ground focus
var _cam_dist := 60.0            ## camera -> focus distance
var _zoom := 0.0                 ## 0 close .. 1 high RTS view
var _avatar_s: Soldier

# voices
var _vp: Array[AudioStreamPlayer3D] = []
var _vbank: Array[StringName] = []
var _vscore := PackedFloat32Array()
var _vstart := PackedFloat64Array()
var _vend := PackedFloat64Array()
var _ui: Array[AudioStreamPlayer] = []
var _ui_next := 0

# loops
var _loops := {}                 ## id -> {p, bank, db, gain, target, rate, track, free}
var _loop_id := 0

# delayed one-shots
var _dq_t := PackedFloat64Array()
var _dq_bank: Array[StringName] = []
var _dq_pos := PackedVector3Array()
var _dq_vol := PackedFloat32Array()
var _dq_pitch := PackedFloat32Array()
var _dq_boost := PackedFloat32Array()

# aggregation
var _volleys := {}               ## Vector3i -> PackedFloat32Array [count, sx, sy, sz, t0, bolt]
var _impacts := {}               ## Vector3i -> int (per 0.12 s window)
var _impact_t := 0.0
var _bld_last := {}              ## building id -> last damage sound time

# intensity
var _cells := {}                 ## Vector2i -> PackedFloat32Array [energy, sx, sz, w]
var _acc_local := 0.0
var _acc_global := 0.0
var _int_local := 0.0            ## events/s near the focus (distance weighted)
var _int_global := 0.0           ## events/s anywhere
var _int_t := 0.0
var _last_siege := -100.0
var _peak_global := 0.0          ## decaying max, for vulture logic

# beds
var _beds := {}                  ## key -> {p, gain, target, db}
var _hot: Array[AudioStreamPlayer3D] = []
var _hot_gain := PackedFloat32Array()
var _hot_target := PackedFloat32Array()
var _hot_goal := PackedVector3Array()

# music
var _mus: Array[AudioStreamPlayer] = []
var _mus_gain := PackedFloat32Array([0.0, 0.0])
var _mus_target := PackedFloat32Array([0.0, 0.0])
var _mus_rate := PackedFloat32Array([0.5, 0.5])
var _mus_lastpos := PackedFloat32Array([0.0, 0.0])
var _mus_active := 0
var _music_state: StringName = &""
var _music_auto := true
var _music_tracks := {}          ## state -> Array[AudioStream]
var _music_pick := {}            ## state -> last index
var _music_want: StringName = &"peace"
var _music_want_t := 0.0
var _music_silent_t := 0.0
var _music_offset_db := 0.0

# world scans
var _scan_t := 0.0
var _slow_t := 0.0
var _water_t := 0.0
var _bld_t := 0.0
var _marching := {}              ## regiment id -> loop id
var _engaged := 0
var _enemy_near := false
var _rr := 0                     ## round-robin index for enemy proximity
var _min_enemy := INF
var _min_enemy_acc := INF
var _river_loop := -1
var _river_goal := Vector3.INF
var _village_loop := -1
var _fire_loops := {}            ## object id -> loop id (engines/buildings not handled by rts)
var _heart_loop := -1
var _heart_file := -1
var _vulture_t := 0.0
var _was_paused := false
var _last_alert := -100.0
var _last_msg := -100.0
var _last_select := -100.0
var _external_fire := false

# stats
var _st := {"started": 0, "dropped": 0, "culled": 0, "deduped": 0, "events": 0}
var _cpu_us := 0
var _cpu_frames := 0
var _handler_us := 0
var _prof := {}
var _dbg_t := 0.0


# ============================================================================ lifecycle
func _init() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS


func start() -> void:
	if _ready_done:
		return
	_ready_done = true
	process_priority = 30
	debug = Game.flag("audio-debug")
	var t0 := Time.get_ticks_msec()
	_setup_buses()
	reload_settings()
	_load_banks()
	_make_players()
	_connect_signals()
	if debug:
		print("AUDIO start: %d banks, %d ms" % [banks.size(), Time.get_ticks_msec() - t0])


func _exit_tree() -> void:
	if _listener and is_instance_valid(_listener):
		_listener.clear_current()


# ============================================================================ buses
func _bus(name: String, send := "Master") -> int:
	var i := AudioServer.get_bus_index(name)
	if i == -1:
		AudioServer.add_bus()
		i = AudioServer.bus_count - 1
		AudioServer.set_bus_name(i, name)
	if name != "Master":
		AudioServer.set_bus_send(i, send)
	return i


func _setup_buses() -> void:
	var master := _bus("Master")
	if AudioServer.get_bus_effect_count(master) == 0:
		var comp := AudioEffectCompressor.new()
		comp.threshold = -12.0
		comp.ratio = 2.5
		comp.attack_us = 4000.0
		comp.release_ms = 250.0
		AudioServer.add_bus_effect(master, comp)
		var lim := AudioEffectHardLimiter.new()
		lim.ceiling_db = -0.5
		lim.release = 0.12
		AudioServer.add_bus_effect(master, lim)
	var sfx := _bus("SFX")
	if AudioServer.get_bus_effect_count(sfx) == 0:
		var rv := AudioEffectReverb.new()
		rv.room_size = 0.55
		rv.damping = 0.55
		rv.spread = 0.8
		rv.predelay_msec = 35.0
		rv.predelay_feedback = 0.25
		rv.hipass = 0.2
		rv.dry = 1.0
		rv.wet = 0.1
		AudioServer.add_bus_effect(sfx, rv)
		var c := AudioEffectCompressor.new()
		c.threshold = -14.0
		c.ratio = 3.0
		c.attack_us = 1500.0
		c.release_ms = 180.0
		AudioServer.add_bus_effect(sfx, c)
	var voice := _bus("Voice")
	if AudioServer.get_bus_effect_count(voice) == 0:
		var rv2 := AudioEffectReverb.new()
		rv2.room_size = 0.6
		rv2.damping = 0.5
		rv2.spread = 0.9
		rv2.predelay_msec = 40.0
		rv2.hipass = 0.25
		rv2.dry = 1.0
		rv2.wet = 0.12
		AudioServer.add_bus_effect(voice, rv2)
		var c2 := AudioEffectCompressor.new()
		c2.threshold = -16.0
		c2.ratio = 3.0
		c2.attack_us = 3000.0
		c2.release_ms = 200.0
		AudioServer.add_bus_effect(voice, c2)
	var amb := _bus("Ambience")
	if AudioServer.get_bus_effect_count(amb) == 0:
		var c3 := AudioEffectCompressor.new()
		c3.threshold = -18.0
		c3.ratio = 2.0
		c3.attack_us = 20000.0
		c3.release_ms = 500.0
		AudioServer.add_bus_effect(amb, c3)
	_bus("Music")
	_bus("UI")


## Re-read user://settings.cfg [audio] (keys master music sfx ambience voice ui, linear 0..1).
func reload_settings() -> void:
	var cfg := ConfigFile.new()
	if cfg.load("user://settings.cfg") != OK:
		return
	for k: String in SETTINGS_KEYS:
		if cfg.has_section_key("audio", k):
			set_bus_volume(SETTINGS_KEYS[k], float(cfg.get_value("audio", k, 1.0)))


func set_master_volume(linear: float) -> void:
	set_bus_volume("Master", linear)


## Bus volume helper: bus "Master" "Music" "SFX" "Ambience" "Voice" "UI", linear 0..1.
func set_bus_volume(bus: String, linear: float) -> void:
	var i := AudioServer.get_bus_index(bus)
	if i < 0:
		return
	var v := clampf(linear, 0.0, 1.0)
	AudioServer.set_bus_volume_db(i, linear_to_db(maxf(v, 0.0001)))
	AudioServer.set_bus_mute(i, v <= 0.001)


func get_bus_volume(bus: String) -> float:
	var i := AudioServer.get_bus_index(bus)
	if i < 0 or AudioServer.is_bus_mute(i):
		return 0.0
	return db_to_linear(AudioServer.get_bus_volume_db(i))


# ============================================================================ banks
func _load_banks() -> void:
	var data = null
	if FileAccess.file_exists(MANIFEST):
		data = JSON.parse_string(FileAccess.get_file_as_string(MANIFEST))
	if not (data is Dictionary):
		data = BanksData.BANKS
	for key in data:
		var e: Dictionary = data[key]
		var streams: Array[AudioStream] = []
		var lengths := PackedFloat32Array()
		var is_loop := bool(e.get("loop", false)) or String(e.get("kind", "")) == "music"
		var name := StringName(key)
		if String(e.get("kind", "")) == "music":
			var state := StringName(String(key).trim_prefix("music_"))
			var tracks: Array[AudioStream] = []
			for f in e.get("files", []):
				var mp := ROOT + String(f)
				if ResourceLoader.exists(mp):
					var ms: AudioStream = load(mp)
					if ms:
						if ms is AudioStreamOggVorbis:
							(ms as AudioStreamOggVorbis).loop = state in MUSIC_LOOPING
						tracks.append(ms)
			_music_tracks[state] = tracks
			continue
		for f in e.get("files", []):
			var p := ROOT + String(f)
			if not ResourceLoader.exists(p):
				continue
			var s: AudioStream = load(p)
			if s == null:
				continue
			if is_loop:
				if s is AudioStreamOggVorbis:
					(s as AudioStreamOggVorbis).loop = true
				elif s is AudioStreamWAV:
					var w := s as AudioStreamWAV
					w.loop_mode = AudioStreamWAV.LOOP_FORWARD
					w.loop_begin = 0
					w.loop_end = int(w.get_length() * w.mix_rate)
			streams.append(s)
			lengths.append(s.get_length())
		if streams.is_empty():
			continue
		var dd: Array = DEDUPE.get(name, [0.0, 0.0])
		banks[name] = {
			"streams": streams, "lengths": lengths,
			"vol": float(e.get("volume_db", 0.0)), "pv": float(e.get("pitch_var", 0.05)),
			"maxc": int(e.get("max_concurrent", 6)), "minint": float(e.get("min_interval", 0.03)),
			"prio": float(e.get("priority", 50)), "kind": StringName(e.get("kind", "3d")),
			"bus": StringName(e.get("bus", "SFX")), "unit": float(e.get("unit_size", 12.0)),
			"maxd": float(e.get("max_distance", 300.0)), "loop": bool(e.get("loop", false)),
			"positional": bool(e.get("positional", true)), "layers": bool(e.get("layers", false)),
			"last": -100.0, "active": 0, "lastidx": -1,
			"dd_r": float(dd[0]), "dd_t": float(dd[1]),
			"rpos": PackedVector3Array([Vector3.INF, Vector3.INF, Vector3.INF, Vector3.INF, Vector3.INF, Vector3.INF]),
			"rt": PackedFloat64Array([-100.0, -100.0, -100.0, -100.0, -100.0, -100.0]), "ri": 0,
		}


func _make_players() -> void:
	_listener = AudioListener3D.new()
	_listener.name = "Listener"
	add_child(_listener)
	_listener.make_current()
	for i in VOICES:
		var p := AudioStreamPlayer3D.new()
		p.name = "V%02d" % i
		p.attenuation_model = AudioStreamPlayer3D.ATTENUATION_INVERSE_DISTANCE
		p.max_db = 3.0
		p.attenuation_filter_db = -14.0
		p.doppler_tracking = AudioStreamPlayer3D.DOPPLER_TRACKING_DISABLED
		p.max_polyphony = 1
		add_child(p)
		_vp.append(p)
		_vbank.append(&"")
	_vscore.resize(VOICES)
	_vstart.resize(VOICES)
	_vend.resize(VOICES)
	for i in UI_VOICES:
		var u := AudioStreamPlayer.new()
		u.name = "UI%d" % i
		u.bus = &"UI"
		add_child(u)
		_ui.append(u)
	for i in 2:
		var m := AudioStreamPlayer.new()
		m.name = "Music%d" % i
		m.bus = &"Music"
		m.volume_db = -80.0
		add_child(m)
		_mus.append(m)
	for i in HOTSPOTS:
		var h := AudioStreamPlayer3D.new()
		h.name = "Hot%d" % i
		h.bus = &"Ambience"
		h.attenuation_model = AudioStreamPlayer3D.ATTENUATION_INVERSE_DISTANCE
		h.unit_size = 34.0
		h.max_db = 0.0
		h.max_distance = 1200.0
		h.attenuation_filter_db = -10.0
		h.doppler_tracking = AudioStreamPlayer3D.DOPPLER_TRACKING_DISABLED
		h.volume_db = -80.0
		add_child(h)
		_hot.append(h)
	_hot_gain.resize(HOTSPOTS)
	_hot_target.resize(HOTSPOTS)
	_hot_goal.resize(HOTSPOTS)


func _connect_signals() -> void:
	Game.soldier_hit.connect(_on_hit)
	Game.soldier_died.connect(_on_died)
	Game.blocked.connect(_on_blocked)
	Game.missile_fired.connect(_on_missile)
	Game.projectile_impact.connect(_on_impact)
	Game.charge_impact.connect(_on_charge)
	Game.engine_fired.connect(_on_engine_fired)
	Game.engine_destroyed.connect(_on_engine_destroyed)
	Game.building_placed.connect(_on_building_placed)
	Game.building_completed.connect(_on_building_completed)
	Game.building_damaged.connect(_on_building_damaged)
	Game.building_stage_changed.connect(_on_building_stage)
	Game.building_destroyed.connect(_on_building_destroyed)
	Game.regiment_routing.connect(_on_routing)
	Game.regiment_rallied.connect(_on_rallied)
	Game.message.connect(_on_message)
	Game.battle_started.connect(_on_battle_started)
	Game.battle_ended.connect(_on_battle_ended)
	Game.embodied_changed.connect(_on_embodied)
	Game.selection_changed.connect(_on_selection)


# ============================================================================ public API
func play(name: StringName, pos: Vector3, volume_db := 0.0, pitch := 1.0) -> void:
	_request(name, pos, volume_db, pitch, 0.0)


func play_ui(name: StringName, volume_db := 0.0) -> void:
	var b: Dictionary = banks.get(name, {})
	if b.is_empty():
		return
	if _clock - float(b.last) < minf(float(b.minint), 0.05) and b.kind == &"ui":
		return
	var u := _ui[_ui_next]
	_ui_next = (_ui_next + 1) % UI_VOICES
	u.stream = _pick(b)
	u.bus = &"UI" if b.kind == &"ui" else b.bus
	u.volume_db = float(b.vol) + volume_db
	u.pitch_scale = 1.0 + randf_range(-float(b.pv), float(b.pv))
	u.play()
	b.last = _clock
	_st.started += 1


func loop(name: StringName, pos: Vector3, volume_db := 0.0) -> int:
	if name == &"fire_loop":
		_external_fire = true
	return _loop_start(name, pos, volume_db, null, 0.6)


func stop_loop(id: int) -> void:
	var l: Dictionary = _loops.get(id, {})
	if l.is_empty():
		return
	l.target = 0.0
	l.rate = 2.5
	l.free = true


## &"menu" &"peace" &"tension" &"battle" &"victory" &"defeat"; "" or &"none" silences.
## External peace/tension/battle calls keep the automatic driver on (it may move on
## after its hysteresis); menu/victory/defeat are sticky until the next call.
func music(state: StringName) -> void:
	_music_auto = state in [&"peace", &"tension", &"battle"]
	_set_music(state)


## Stats for overlays/tests.
func debug_stats() -> Dictionary:
	var active := 0
	for b in _vbank:
		if b != &"":
			active += 1
	var d := _st.duplicate()
	d.merge({"voices": active, "loops": _loops.size(), "local": _int_local, "global": _int_global,
			"music": _music_state, "zoom": _zoom})
	return d


# ============================================================================ voices
func _pick(b: Dictionary) -> AudioStream:
	var streams: Array[AudioStream] = b.streams
	var n := streams.size()
	var i := randi() % n
	if n > 1 and i == int(b.lastidx):
		i = (i + 1 + randi() % (n - 1)) % n
	b.lastidx = i
	return streams[i]


func _atten_db(d: float, unit: float) -> float:
	return minf(3.0, 20.0 * log(unit / maxf(d, 0.5)) / log(10.0))


func _request(name: StringName, pos: Vector3, vol: float, pitch: float, boost: float) -> bool:
	var b: Dictionary = banks.get(name, {})
	if b.is_empty():
		return false
	if not b.positional or b.kind == &"ui":
		play_ui(name, vol)
		return true
	if Game.paused:
		_st.dropped += 1
		return false
	var d := _lpos.distance_to(pos)
	if d > float(b.maxd) and boost < 50.0:
		_st.culled += 1
		return false
	if _clock - float(b.last) < float(b.minint) and boost < 50.0:
		_st.dropped += 1
		return false
	# spatial de-duplication (several modules may report the same event)
	if float(b.dd_t) > 0.0:
		var rp: PackedVector3Array = b.rpos
		var rt: PackedFloat64Array = b.rt
		var r2 := float(b.dd_r) * float(b.dd_r)
		for k in rp.size():
			if _clock - rt[k] < float(b.dd_t) and rp[k].distance_squared_to(pos) < r2:
				_st.deduped += 1
				return false
	var duck := 0.0
	if float(b.prio) < 70.0:
		duck = -5.0 * _zoom
	var est := float(b.vol) + vol + duck + _atten_db(d, float(b.unit))
	if est < -46.0 and boost < 50.0:
		_st.culled += 1
		return false
	var score := float(b.prio) + boost + est * 1.5
	var slot := -1
	if int(b.active) >= int(b.maxc):
		# steal the weakest voice of the same bank
		var worst := INF
		for i in VOICES:
			if _vbank[i] == name:
				var sc := _vscore[i] - 25.0 * _progress(i)
				if sc < worst:
					worst = sc
					slot = i
		if slot < 0 or worst > score - 4.0:
			_st.dropped += 1
			return false
		_release(slot)
	else:
		for i in VOICES:
			if _vbank[i] == &"":
				slot = i
				break
		if slot < 0:
			var worst2 := INF
			for i in VOICES:
				var sc2 := _vscore[i] - 25.0 * _progress(i)
				if sc2 < worst2:
					worst2 = sc2
					slot = i
			if worst2 > score:
				_st.dropped += 1
				return false
			_release(slot)
	var p := _vp[slot]
	var st := _pick(b)
	p.stream = st
	p.bus = b.bus
	p.unit_size = float(b.unit)
	p.max_distance = float(b.maxd) * 1.3
	p.volume_db = float(b.vol) + vol + duck
	var pv := float(b.pv)
	p.pitch_scale = clampf(pitch * (1.0 + randf_range(-pv, pv)), 0.3, 3.0)
	p.attenuation_filter_cutoff_hz = clampf(16000.0 / (1.0 + d / 90.0), 1800.0, 16000.0)
	p.panning_strength = lerpf(1.0, 0.65, _zoom)
	p.global_position = pos
	p.play()
	_vbank[slot] = name
	_vscore[slot] = score
	_vstart[slot] = _clock
	_vend[slot] = _clock + st.get_length() / p.pitch_scale + 0.05
	b.active = int(b.active) + 1
	b.last = _clock
	if float(b.dd_t) > 0.0:
		var ri := int(b.ri)
		var rpos: PackedVector3Array = b.rpos
		var rts: PackedFloat64Array = b.rt
		rpos[ri] = pos
		rts[ri] = _clock
		b.rpos = rpos
		b.rt = rts
		b.ri = (ri + 1) % 6
	_st.started += 1
	return true


func _progress(i: int) -> float:
	var span := _vend[i] - _vstart[i]
	return clampf((_clock - _vstart[i]) / maxf(span, 0.01), 0.0, 1.0)


func _release(i: int) -> void:
	var name := _vbank[i]
	if name != &"":
		var b: Dictionary = banks.get(name, {})
		if not b.is_empty():
			b.active = maxi(0, int(b.active) - 1)
	_vbank[i] = &""
	_vp[i].stop()


func _delay(t: float, name: StringName, pos: Vector3, vol := 0.0, pitch := 1.0, boost := 0.0) -> void:
	if _dq_t.size() > 256:
		return
	_dq_t.append(_clock + t)
	_dq_bank.append(name)
	_dq_pos.append(pos)
	_dq_vol.append(vol)
	_dq_pitch.append(pitch)
	_dq_boost.append(boost)


# ============================================================================ loops
func _loop_start(name: StringName, pos: Vector3, vol: float, track: Object, fade: float) -> int:
	var b: Dictionary = banks.get(name, {})
	if b.is_empty() or _loops.size() >= MAX_LOOPS:
		return -1
	var st := _pick(b)
	var p: Node
	if b.positional:
		var p3 := AudioStreamPlayer3D.new()
		p3.attenuation_model = AudioStreamPlayer3D.ATTENUATION_INVERSE_DISTANCE
		p3.unit_size = float(b.unit)
		p3.max_distance = float(b.maxd) * 1.3
		p3.max_db = 3.0
		p3.attenuation_filter_db = -12.0
		p3.doppler_tracking = AudioStreamPlayer3D.DOPPLER_TRACKING_DISABLED
		p3.stream = st
		p3.bus = b.bus
		p3.volume_db = -80.0
		add_child(p3)
		p3.global_position = pos
		p3.play(randf() * maxf(0.0, st.get_length() - 0.5))
		p = p3
	else:
		var p2 := AudioStreamPlayer.new()
		p2.stream = st
		p2.bus = b.bus
		p2.volume_db = -80.0
		add_child(p2)
		p2.play(randf() * maxf(0.0, st.get_length() - 0.5))
		p = p2
	_loop_id += 1
	_loops[_loop_id] = {"p": p, "bank": name, "db": float(b.vol) + vol, "gain": 0.0, "target": 1.0,
			"rate": 1.0 / maxf(fade, 0.05), "track": track, "free": false, "maxd": float(b.maxd)}
	return _loop_id


func _loop_set(id: int, pos: Vector3, vol := INF) -> void:
	var l: Dictionary = _loops.get(id, {})
	if l.is_empty():
		return
	var p = l.p
	if p is AudioStreamPlayer3D:
		(p as AudioStreamPlayer3D).global_position = pos
	if vol != INF:
		l.db = float(banks[l.bank].vol) + vol


func _update_loops(delta: float) -> void:
	var dead: Array[int] = []
	for id: int in _loops:
		var l: Dictionary = _loops[id]
		var g := float(l.gain)
		var tg := float(l.target)
		if g != tg:
			g = move_toward(g, tg, float(l.rate) * delta)
			l.gain = g
		var p = l.p
		if not is_instance_valid(p):
			dead.append(id)
			continue
		var tr = l.track
		if tr != null and tr is Regiment:
			var r := tr as Regiment
			(p as AudioStreamPlayer3D).global_position = r.center
		if p is AudioStreamPlayer3D:
			var p3 := p as AudioStreamPlayer3D
			var far := p3.global_position.distance_to(_lpos) > float(l.maxd) * 1.2
			if far != p3.stream_paused and not Game.paused:
				p3.stream_paused = far
		var vdb := float(l.db) + linear_to_db(maxf(g, 0.0001))
		if p is AudioStreamPlayer3D:
			(p as AudioStreamPlayer3D).volume_db = vdb
		else:
			(p as AudioStreamPlayer).volume_db = vdb
		if l.free and g <= 0.0001:
			dead.append(id)
	for id in dead:
		var l2: Dictionary = _loops[id]
		if is_instance_valid(l2.p):
			(l2.p as Node).queue_free()
		_loops.erase(id)


# ============================================================================ per frame
func _process(delta: float) -> void:
	if not _ready_done:
		return
	var t0 := Time.get_ticks_usec()
	var paused := Game.paused
	if paused != _was_paused:
		_was_paused = paused
		_set_paused(paused)
	if not paused:
		_clock += delta
	_update_listener()
	# voices
	for i in VOICES:
		if _vbank[i] != &"" and (_clock >= _vend[i] or (not paused and not _vp[i].playing and _clock - _vstart[i] > 0.1)):
			_release(i)
	# delayed one-shots
	var k := 0
	while k < _dq_t.size():
		if _clock >= _dq_t[k]:
			_request(_dq_bank[k], _dq_pos[k], _dq_vol[k], _dq_pitch[k], _dq_boost[k])
			var last := _dq_t.size() - 1
			_dq_t[k] = _dq_t[last]; _dq_t.resize(last)
			_dq_bank[k] = _dq_bank[last]; _dq_bank.resize(last)
			_dq_pos[k] = _dq_pos[last]; _dq_pos.resize(last)
			_dq_vol[k] = _dq_vol[last]; _dq_vol.resize(last)
			_dq_pitch[k] = _dq_pitch[last]; _dq_pitch.resize(last)
			_dq_boost[k] = _dq_boost[last]; _dq_boost.resize(last)
		else:
			k += 1
	_flush_volleys()
	if _clock - _impact_t > 0.12:
		_impact_t = _clock
		_impacts.clear()
	_prof_mark("frame_core", t0)
	var t1 := Time.get_ticks_usec()
	_update_intensity(delta)
	_prof_mark("intensity", t1)
	t1 = Time.get_ticks_usec()
	_update_beds(delta)
	_prof_mark("beds", t1)
	t1 = Time.get_ticks_usec()
	_update_loops(delta)
	_update_music(delta)
	_prof_mark("loops_music", t1)
	if Game.running and not paused:
		_scan_t += delta
		if _scan_t >= 0.25:
			_scan_t = 0.0
			t1 = Time.get_ticks_usec()
			_scan_regiments()
			_prof_mark("scan_regiments", t1)
			t1 = Time.get_ticks_usec()
			_scan_work()
			_prof_mark("scan_work", t1)
		_slow_t += delta
		if _slow_t >= 1.0:
			_slow_t = 0.0
			t1 = Time.get_ticks_usec()
			_scan_slow()
			_prof_mark("scan_slow", t1)
	_cpu_us += Time.get_ticks_usec() - t0
	_cpu_frames += 1
	if debug:
		_dbg_t += delta
		if _dbg_t >= 1.0:
			_dbg_t = 0.0
			var s := debug_stats()
			print("AUDIO t=%.0f started=%d dropped=%d culled=%d dedup=%d events=%d voices=%d loops=%d local=%.1f global=%.1f zoom=%.2f music=%s cpu=%.3fms/frame" % [
				Game.time, s.started, s.dropped, s.culled, s.deduped, s.events, s.voices, s.loops, s.local, s.global,
				s.zoom, s.music, _cpu_us / 1000.0 / maxf(1.0, _cpu_frames)])
			if not _prof.is_empty():
				var parts: Array[String] = []
				for pk: String in _prof:
					parts.append("%s=%.0fus" % [pk, float(_prof[pk]) / maxf(1.0, _cpu_frames)])
				print("AUDIO_PROF ", " ".join(parts), " handlers=%.0fus" % (float(_handler_us) / maxf(1.0, _cpu_frames)))
				_prof.clear()
				_handler_us = 0
			for key in ["started", "dropped", "culled", "deduped", "events"]:
				_st[key] = 0
			_cpu_us = 0
			_cpu_frames = 0


func _prof_mark(key: String, since: int) -> void:
	if debug:
		_prof[key] = int(_prof.get(key, 0)) + Time.get_ticks_usec() - since


func _set_paused(on: bool) -> void:
	for p in _vp:
		p.stream_paused = on
	for h in _hot:
		h.stream_paused = on
	for id: int in _loops:
		var p = _loops[id].p
		if is_instance_valid(p):
			(p as Node).set("stream_paused", on)
	for key in ["battle0", "battle1", "battle2"]:
		if _beds.has(key) and is_instance_valid(_beds[key].p):
			(_beds[key].p as AudioStreamPlayer).stream_paused = on


func _update_listener() -> void:
	var cam := Game.active_camera() if is_inside_tree() else null
	if cam == null:
		return
	var cp := cam.global_position
	var basis := cam.global_transform.basis
	var fwd := -basis.z
	var gy := 0.0
	if Game.terrain:
		gy = Game.terrain.height(cp.x, cp.z)
	var h := cp.y - gy
	var focus := cp + fwd * 60.0
	if fwd.y < -0.03:
		var t := minf(h / -fwd.y, 2500.0)
		focus = cp + fwd * t
		if Game.terrain:
			focus.y = Game.terrain.height(focus.x, focus.z)
	_focus = focus
	var dist := cp.distance_to(focus)
	_cam_dist = dist
	_zoom = clampf((dist - 40.0) / 360.0, 0.0, 1.0)
	_avatar_s = null
	if Game.avatar and Game.avatar.is_active():
		_avatar_s = Game.avatar.soldier
	var lp := cp
	if _avatar_s != null:
		# embodied: between the camera and the head of the body we inhabit
		lp = cp.lerp(_avatar_s.pos + Vector3.UP * (2.6 if _avatar_s.is_mounted() else 1.7), 0.5)
		_zoom = 0.0
	elif dist > 30.0:
		var eff := 30.0 + (dist - 30.0) * 0.12
		lp = focus + (cp - focus) / dist * eff
	_lpos = lp
	if _listener:
		_listener.global_transform = Transform3D(basis, lp)


# ============================================================================ intensity & beds
func _add_intensity(pos: Vector3, w: float) -> void:
	_st.events += 1
	_acc_global += w
	var dx := pos.x - _focus.x
	var dz := pos.z - _focus.z
	var dd := (dx * dx + dz * dz) / (140.0 * 140.0)
	_acc_local += w / (1.0 + dd)
	var key := Vector2i(floori(pos.x / CELL), floori(pos.z / CELL))
	var c: PackedFloat32Array = _cells.get(key, PackedFloat32Array())
	if c.is_empty():
		c = PackedFloat32Array([0.0, 0.0, 0.0, 0.0])
	c[0] += w
	c[1] += pos.x * w
	c[2] += pos.z * w
	c[3] += w
	_cells[key] = c


func _update_intensity(delta: float) -> void:
	_int_t += delta
	if _int_t < 0.25:
		return
	var dt := _int_t
	_int_t = 0.0
	var a := 1.0 - exp(-dt / 1.6)
	_int_local = lerpf(_int_local, _acc_local / dt, a)
	_int_global = lerpf(_int_global, _acc_global / dt, a)
	_acc_local = 0.0
	_acc_global = 0.0
	_peak_global = maxf(_peak_global * exp(-dt / 60.0), _int_global)
	# cells decay; pick hotspots
	var decay := exp(-dt / 2.0)
	var dead: Array[Vector2i] = []
	var best: Array = []
	for key: Vector2i in _cells:
		var c: PackedFloat32Array = _cells[key]
		c[0] *= decay
		if c[0] < 0.05:
			dead.append(key)
			continue
		if c[3] > 50.0:   # keep centroid sums bounded
			var s := 25.0 / c[3]
			c[1] *= s; c[2] *= s; c[3] *= s
		_cells[key] = c
		var cx := c[1] / maxf(c[3], 0.0001)
		var cz := c[2] / maxf(c[3], 0.0001)
		var d := Vector2(cx - _lpos.x, cz - _lpos.z).length()
		if d < 700.0:
			best.append([c[0] / (1.0 + d / 120.0), Vector3(cx, _focus.y, cz), c[0]])
	for key in dead:
		_cells.erase(key)
	best.sort_custom(func(x, y): return x[0] > y[0])
	for i in HOTSPOTS:
		if i < best.size() and float(best[i][2]) > 1.5:
			var gp: Vector3 = best[i][1]
			if Game.terrain:
				gp.y = Game.terrain.height(gp.x, gp.z) + 1.5
			_hot_goal[i] = gp
			_hot_target[i] = clampf(log(1.0 + float(best[i][2])) / log(1.0 + 60.0), 0.0, 1.0)
		else:
			_hot_target[i] = 0.0


func _bed(key: String, bank: StringName, idx: int, db: float) -> void:
	var b: Dictionary = banks.get(bank, {})
	if b.is_empty():
		return
	var streams: Array[AudioStream] = b.streams
	if streams.is_empty():
		return
	var st := streams[clampi(idx, 0, streams.size() - 1)]
	var e: Dictionary = _beds.get(key, {})
	if e.is_empty():
		var p := AudioStreamPlayer.new()
		p.bus = &"Ambience"
		p.volume_db = -80.0
		add_child(p)
		e = {"p": p, "gain": 0.0, "target": 0.0, "db": db}
		_beds[key] = e
	var pl := e.p as AudioStreamPlayer
	e.db = db
	if pl.stream != st:
		pl.stream = st
		pl.play(randf() * maxf(0.0, st.get_length() - 1.0))


func _bed_target(key: String, g: float) -> void:
	if _beds.has(key):
		_beds[key].target = clampf(g, 0.0, 1.0)


func _update_beds(delta: float) -> void:
	var x := clampf(log(1.0 + _int_local) / log(1.0 + 250.0), 0.0, 1.0)
	var g := clampf(log(1.0 + _int_global) / log(1.0 + 500.0), 0.0, 1.0)
	var paused := Game.paused
	if _beds.has("battle0"):
		var anyb := maxf(g * 0.9, x)
		_bed_target("battle0", smoothstep(0.03, 0.35, anyb) * (1.0 - 0.45 * smoothstep(0.55, 1.0, x)))
		_bed_target("battle1", smoothstep(0.18, 0.55, x) * (0.75 + 0.25 * _zoom))
		_bed_target("battle2", smoothstep(0.42, 0.85, x) * (1.0 - 0.6 * _zoom))
	var calm := 1.0 - smoothstep(0.05, 0.4, maxf(x, g * 0.7))
	_bed_target("birds", calm * (1.0 - 0.7 * _zoom))
	_bed_target("wind", 0.7 + 0.3 * (1.0 - _zoom))
	_bed_target("wind_hi", smoothstep(0.25, 1.0, _zoom))
	_music_offset_db = -4.0 * x
	for key: String in _beds:
		var e: Dictionary = _beds[key]
		var pl := e.p as AudioStreamPlayer
		if not is_instance_valid(pl):
			continue
		var gg := move_toward(float(e.gain), float(e.target), delta * 0.35)
		e.gain = gg
		pl.volume_db = float(e.db) + linear_to_db(maxf(gg, 0.0001))
	for i in HOTSPOTS:
		var h := _hot[i]
		var hg := move_toward(_hot_gain[i], _hot_target[i] * (0.6 + 0.4 * (1.0 - _zoom)), delta * 0.5)
		_hot_gain[i] = hg
		if hg > 0.001 and not paused:
			if not h.playing:
				var b: Dictionary = banks.get(&"melee_din", {})
				if b.is_empty():
					continue
				h.stream = _pick(b)
				h.global_position = _hot_goal[i]
				h.play(randf() * maxf(0.0, h.stream.get_length() - 1.0))
			elif h.stream_paused:
				h.stream_paused = false   # resume instead of re-seeking the ogg
			h.global_position = h.global_position.lerp(_hot_goal[i], minf(1.0, delta * 0.8))
			h.volume_db = float(banks[&"melee_din"].vol) + linear_to_db(hg) if banks.has(&"melee_din") else -80.0
		elif h.playing and hg <= 0.001 and not h.stream_paused:
			h.volume_db = -80.0
			h.stream_paused = true


func _start_ambience(biome: StringName) -> void:
	var wind_idx := 1 if biome == &"desert" else 0
	var bird_idx := 2 if biome == &"desert" else (1 if biome in [&"river", &"coast", &"marsh"] else 0)
	_bed("wind", &"ambient_wind", wind_idx, -8.0)
	_bed("wind_hi", &"ambient_wind", 2, -6.0)
	_bed("birds", &"ambient_birds", bird_idx, -6.0)
	_bed("battle0", &"ambient_battle", 0, -2.0)
	_bed("battle1", &"ambient_battle", 1, -2.0)
	_bed("battle2", &"ambient_battle", 2, -1.0)
	_bed_target("wind", 0.8)
	if Game.setup:
		var tod := Game.setup.time_of_day
		if (tod < 0.2 or tod > 0.85) and _beds.has("birds"):
			_beds["birds"].db = -18.0


# ============================================================================ music
func _set_music(state: StringName) -> void:
	if state == _music_state:
		return
	_music_state = state
	_music_silent_t = 0.0
	var tracks: Array = _music_tracks.get(state, [])
	if tracks.is_empty():
		_mus_target[_mus_active] = 0.0
		_mus_rate[_mus_active] = 0.4
		return
	var idx := (int(_music_pick.get(state, -1)) + 1) % tracks.size()
	if not _music_pick.has(state):
		idx = randi() % tracks.size()
	_music_pick[state] = idx
	_crossfade(tracks[idx], 2.5 if state == &"battle" else (1.5 if state in [&"victory", &"defeat"] else 4.0))


func _crossfade(st: AudioStream, fade: float) -> void:
	var nxt := 1 - _mus_active
	var p := _mus[nxt]
	p.stream = st
	p.volume_db = -80.0
	p.play()
	_mus_gain[nxt] = 0.0
	_mus_target[nxt] = 1.0
	_mus_rate[nxt] = 1.0 / fade
	_mus_lastpos[nxt] = 0.0
	_mus_target[_mus_active] = 0.0
	_mus_rate[_mus_active] = 1.0 / fade
	_mus_active = nxt


func _update_music(delta: float) -> void:
	for k in 2:
		var p := _mus[k]
		var g := move_toward(_mus_gain[k], _mus_target[k], _mus_rate[k] * delta)
		_mus_gain[k] = g
		if p.playing:
			p.volume_db = linear_to_db(maxf(g, 0.0001)) + (_music_offset_db if _music_state == &"battle" else 0.0)
			if g <= 0.0001 and _mus_target[k] <= 0.0:
				p.stop()
	# track rotation for looping states with several tracks
	var ap := _mus[_mus_active]
	if ap.playing and _music_state in MUSIC_LOOPING:
		var pos := ap.get_playback_position()
		var tracks: Array = _music_tracks.get(_music_state, [])
		if pos + 1.0 < _mus_lastpos[_mus_active] and tracks.size() > 1:
			var idx := (int(_music_pick.get(_music_state, 0)) + 1) % tracks.size()
			_music_pick[_music_state] = idx
			_crossfade(tracks[idx], 4.0)
		else:
			_mus_lastpos[_mus_active] = pos
	elif not ap.playing and _music_state in [&"victory", &"defeat"]:
		_music_silent_t += delta
		if _music_silent_t > 20.0 and Game.running:
			_music_auto = true
			_set_music(&"peace")


func _music_rank(s: StringName) -> int:
	return {&"peace": 0, &"tension": 1, &"battle": 2}.get(s, -1)


func _drive_music() -> void:
	if not _music_auto or not Game.running:
		return
	var want: StringName = &"peace"
	if _int_global > 6.0 or _engaged >= 4:
		want = &"battle"
	elif _int_global > 0.7 or _enemy_near or _clock - _last_siege < 20.0 or _engaged > 0:
		want = &"tension"
	if want != _music_want:
		_music_want = want
		_music_want_t = 0.0
	else:
		_music_want_t += 1.0
	var cur := _music_rank(_music_state)
	var w := _music_rank(want)
	if cur < 0:
		_set_music(want)
	elif w > cur and _music_want_t >= 2.0:
		_set_music(want)
	elif w < cur and _music_want_t >= 25.0:
		_set_music(&"tension" if cur == 2 else &"peace")
		_music_want_t = 0.0


# ============================================================================ world scans
func _scan_regiments() -> void:
	if Game.sim == null:
		return
	var regs: Array[Regiment] = Game.sim.regiments
	var inf: Array = []
	var cav: Array = []
	var engaged := 0
	for r in regs:
		if r == null or r.soldiers.is_empty():
			continue
		var c := r.center
		var prev: Vector3 = r.user.get("audio.pc", c)
		r.user["audio.pc"] = c
		var spd := Vector2(c.x - prev.x, c.z - prev.z).length() / 0.25
		if r.engaged:
			engaged += 1
		var d := c.distance_to(_lpos)
		var is_cav := r.role() == &"cavalry"
		if spd > (4.5 if is_cav else 0.7) and not r.routing:
			if is_cav and d < 450.0:
				cav.append([d, r])
			elif not is_cav and d < 220.0 and r.role() != &"siege":
				inf.append([d, r])
		# idle chatter of mounts near the listener
		if is_cav and d < 140.0 and randf() < 0.012:
			var s: Soldier = r.soldiers[randi() % r.soldiers.size()]
			if s.alive:
				if s.mount == &"Camel":
					_request(&"camel_grunt", s.pos + Vector3.UP * 2.0, -2.0, 1.0, 0.0)
				else:
					_request(&"horse_snort" if randf() < 0.6 else &"horse_neigh", s.pos + Vector3.UP * 1.6, -2.0, 1.0, 0.0)
	_engaged = engaged
	inf.sort_custom(func(a, b): return a[0] < b[0])
	cav.sort_custom(func(a, b): return a[0] < b[0])
	var keep := {}
	for i in mini(4, inf.size()):
		keep[(inf[i][1] as Regiment).id] = [inf[i][1], &"footsteps_march"]
	for i in mini(3, cav.size()):
		keep[(cav[i][1] as Regiment).id] = [cav[i][1], &"cavalry_gallop"]
	for id in _marching.keys():
		if not keep.has(id):
			stop_loop(int(_marching[id]))
			_marching.erase(id)
	for id in keep:
		var r2: Regiment = keep[id][0]
		var vol := clampf(-10.0 + 6.0 * log(maxf(1.0, r2.alive_count()) / 16.0) / log(2.0), -18.0, 0.0)
		if _marching.has(id):
			_loop_set(int(_marching[id]), r2.center, vol)
		else:
			var lid := _loop_start(keep[id][1], r2.center, vol, r2, 1.2)
			if lid >= 0:
				_marching[id] = lid
	# enemy proximity, round robin over a slice of regiments per scan
	if regs.size() > 0:
		var n := mini(24, regs.size())
		for j in n:
			_rr = (_rr + 1) % regs.size()
			var a := regs[_rr]
			if a == null or a.soldiers.is_empty():
				continue
			for o in regs:
				if o != a and o.faction != a.faction and Game.enemies(a.faction, o.faction):
					var dd := a.center.distance_squared_to(o.center)
					if dd < _min_enemy_acc:
						_min_enemy_acc = dd
			if _rr == 0:
				_min_enemy = sqrt(_min_enemy_acc)
				_min_enemy_acc = INF
		_enemy_near = _min_enemy < 320.0


func _scan_work() -> void:
	if Game.sim == null or _cam_dist > 200.0 or (_avatar_s != null and _cam_dist > 60.0):
		return
	var near: Array[Soldier] = Game.sim.query(_focus, 70.0)
	var n := 0
	for s in near:
		if n > 60:
			break
		n += 1
		if s.anim != &"Work" and s.state != Soldier.State.WORK:
			continue
		var nt: float = s.user.get("audio.wk", 0.0)
		if _clock < nt:
			continue
		s.user["audio.wk"] = _clock + randf_range(0.9, 1.6)
		var bank: StringName = &"chop_wood"
		var tb := s.target_building
		if tb != null and not tb.complete:
			bank = &"build_hammer"
		else:
			var node = s.job.get("node", s.job.get("target", null))
			var src: StringName = &""
			if node is ResourceNode:
				src = (node as ResourceNode).source
			if src in [&"rock", &"gold"] or s.carry_type in [&"stone", &"gold"]:
				bank = &"mine_stone"
			elif src in [&"farm", &"berries", &"sheep", &"fish"] or s.carry_type == &"food":
				bank = &"farm_work"
		_request(bank, s.pos + Vector3.UP, 0.0, 1.0, 0.0)


func _scan_slow() -> void:
	_drive_music()
	# water near the focus -> river loop
	if Game.terrain:
		var best := Vector3.INF
		var bd := INF
		for rad in [0.0, 25.0, 60.0, 110.0, 180.0]:
			var steps := 1 if rad == 0.0 else 10
			for k in steps:
				var a := TAU * k / steps
				var px: float = _focus.x + cos(a) * rad
				var pz: float = _focus.z + sin(a) * rad
				if Game.terrain.is_water(px, pz):
					var d := Vector2(px - _lpos.x, pz - _lpos.z).length()
					if d < bd:
						bd = d
						best = Vector3(px, Game.terrain.height(px, pz) + 0.5, pz)
			if best != Vector3.INF:
				break
		if best != Vector3.INF:
			if _river_loop < 0:
				_river_loop = _loop_start(&"water_river", best, -2.0, null, 2.0)
			else:
				_loop_set(_river_loop, best)
		elif _river_loop >= 0:
			stop_loop(_river_loop)
			_river_loop = -1
	_scan_buildings()
	# vultures and crows over the dead once the fighting has moved on
	if Game.sim and Game.sim.corpses.size() > 30 and _int_global < 1.0 and _peak_global > 3.0:
		_vulture_t -= 1.0
		if _vulture_t <= 0.0:
			_vulture_t = randf_range(6.0, 16.0)
			var corpses: Array[Soldier] = Game.sim.corpses
			for _i in 12:
				var c: Soldier = corpses[randi() % corpses.size()]
				if c.pos.distance_to(_focus) < 260.0:
					_request(&"vultures", c.pos + Vector3.UP * randf_range(3.0, 18.0), 0.0, 1.0, 0.0)
					break
	# embodied heartbeat
	var want_file := -1
	if _avatar_s != null and _avatar_s.alive:
		var f := _avatar_s.hp / maxf(1.0, _avatar_s.max_hp)
		if f < 0.15:
			want_file = 2
		elif f < 0.3:
			want_file = 1
		elif f < 0.45 and _int_local > 3.0:
			want_file = 0
	if want_file != _heart_file:
		if _heart_loop >= 0:
			stop_loop(_heart_loop)
			_heart_loop = -1
		_heart_file = want_file
		if want_file >= 0 and banks.has(&"heartbeat"):
			_heart_loop = _loop_start(&"heartbeat", Vector3.ZERO, -4.0, null, 1.0)
			var l: Dictionary = _loops.get(_heart_loop, {})
			var streams: Array[AudioStream] = banks[&"heartbeat"].streams
			if not l.is_empty() and want_file < streams.size():
				var p := l.p as AudioStreamPlayer
				p.stream = streams[want_file]
				p.play()


func _scan_buildings() -> void:
	if Game.economy == null:
		return
	var blds: Array[Building] = Game.economy.buildings
	var vsum := Vector3.ZERO
	var vn := 0
	var seen := {}
	for b in blds:
		if b == null or not b.alive:
			continue
		var d := b.pos.distance_to(_focus)
		if d < 220.0 and b.complete and b.role() in [&"house", &"farm", &"keep", &"temple", &"camp", &"barracks", &"stable", &"workshop"]:
			vsum += b.pos
			vn += 1
		# fires not already voiced by the rts module
		if b.fire > 0.02 and not b.user.has("rts.fire_snd") and not _external_fire and d < 350.0:
			var key := b.get_instance_id()
			seen[key] = true
			if not _fire_loops.has(key):
				_request(&"fire_ignite", b.pos + Vector3.UP * b.height * 0.5, 0.0, 1.0, 0.0)
				_fire_loops[key] = _loop_start(&"fire_loop", b.pos + Vector3.UP * b.height * 0.5, -6.0 + 8.0 * b.fire, null, 1.5)
			else:
				_loop_set(int(_fire_loops[key]), b.pos + Vector3.UP * b.height * 0.5, -6.0 + 8.0 * b.fire)
	if Game.sim:
		for e: SiegeEngine in Game.sim.engines:
			if e and e.alive and e.fire > 0.02 and e.pos.distance_to(_focus) < 350.0:
				var key2 := e.get_instance_id()
				seen[key2] = true
				if not _fire_loops.has(key2):
					_fire_loops[key2] = _loop_start(&"fire_loop", e.pos + Vector3.UP * 3.0, -8.0 + 8.0 * e.fire, null, 1.0)
				else:
					_loop_set(int(_fire_loops[key2]), e.pos + Vector3.UP * 3.0)
	for key3 in _fire_loops.keys():
		if not seen.has(key3):
			stop_loop(int(_fire_loops[key3]))
			_fire_loops.erase(key3)
	# town life where the camera looks
	if vn >= 2 and _int_local < 20.0:
		var c := vsum / vn
		var vol := clampf(-10.0 + 3.0 * log(float(vn)) / log(2.0), -10.0, 0.0)
		if _village_loop < 0:
			_village_loop = _loop_start(&"ambient_village", c, vol, null, 3.0)
		else:
			_loop_set(_village_loop, c, vol)
	elif _village_loop >= 0:
		stop_loop(_village_loop)
		_village_loop = -1


# ============================================================================ signal handlers
func _hdl(since: int) -> void:
	var d := Time.get_ticks_usec() - since
	_cpu_us += d
	_handler_us += d


func _voice_pitch(s: Soldier) -> float:
	if s == null:
		return 1.0
	var p := 0.92 + float(s.uid * 2654435761 % 1000) / 1000.0 * 0.2
	if Defs.MODELS.get(s.model, {}).get("female", false):
		p *= 1.35
	return p


func _boost(s: Soldier, other: Soldier) -> float:
	if _avatar_s == null:
		return 0.0
	return 60.0 if (s == _avatar_s or other == _avatar_s) else 0.0


func _on_hit(s: Soldier, attacker: Soldier, damage: float, pos: Vector3, _dir: Vector3, kind: StringName) -> void:
	var t0 := Time.get_ticks_usec()
	_add_intensity(pos, 1.0)
	var boost := _boost(s, attacker)
	if boost == 0.0 and pos.distance_squared_to(_lpos) > 300.0 * 300.0:
		_hdl(t0)
		return
	var vol := clampf((damage - 15.0) * 0.12, -4.0, 3.0) + (4.0 if boost > 0.0 else 0.0)
	var bank: StringName = HIT_BANK.get(kind, &"sword_hit")
	_request(bank, pos, vol, 1.0, boost)
	if kind in [&"chop", &"blunt", &"crush"] and damage > 25.0 and randf() < 0.35:
		_request(&"bone_crunch", pos, -3.0, 1.0, boost * 0.5)
	if kind in [&"blade", &"chop", &"pierce"] and damage > 30.0 and randf() < 0.3:
		_request(&"gore_splat", pos, -4.0, 1.0, boost * 0.5)
	if s.alive and (randf() < 0.28 or boost > 0.0):
		_request(&"scream_pain", s.pos + Vector3.UP * 1.6, 0.0, _voice_pitch(s), boost)
	elif attacker != null and randf() < 0.15:
		_request(&"grunt", attacker.pos + Vector3.UP * 1.6, -2.0, _voice_pitch(attacker), boost * 0.5)
	_hdl(t0)


func _on_died(s: Soldier, killer: Soldier, _dir: Vector3, kind: StringName) -> void:
	var t0 := Time.get_ticks_usec()
	_add_intensity(s.pos, 2.0)
	var boost := _boost(s, killer)
	if boost == 0.0 and s.pos.distance_squared_to(_lpos) > 320.0 * 320.0:
		_hdl(t0)
		return
	var head := s.pos + Vector3.UP * (2.6 if s.is_mounted() else 1.6)
	if randf() < 0.65 or boost > 0.0:
		_request(&"scream_death", head, 0.0, _voice_pitch(s), boost)
	if (s.gore & Soldier.GORE_HEAD) != 0:
		_request(&"decapitate", head, 0.0, 1.0, boost + 20.0)
	elif kind == &"crush":
		_request(&"bone_crunch", s.pos, 0.0, 1.0, boost)
		_request(&"gore_splat", s.pos, -2.0, 1.0, boost)
	elif kind in [&"blade", &"chop"] and randf() < 0.3:
		_request(&"gore_splat", s.pos + Vector3.UP, -3.0, 1.0, boost)
	if s.is_mounted():
		if s.mount == &"Camel":
			_request(&"camel_grunt", s.pos + Vector3.UP * 2.0, 2.0, 0.9, boost)
		elif randf() < 0.6:
			_request(&"horse_scream", s.pos + Vector3.UP * 1.8, 0.0, 1.0, boost)
		_delay(randf_range(0.7, 1.1), &"body_fall", s.pos, 3.0, 0.7, boost)
	elif randf() < 0.5:
		_delay(randf_range(0.5, 0.9), &"body_fall", s.pos, 0.0, 1.0, boost)
	_hdl(t0)


func _on_blocked(s: Soldier, attacker: Soldier, pos: Vector3) -> void:
	var t0 := Time.get_ticks_usec()
	_add_intensity(pos, 0.7)
	var boost := _boost(s, attacker)
	if boost == 0.0 and pos.distance_squared_to(_lpos) > 280.0 * 280.0:
		_hdl(t0)
		return
	var bank: StringName = &"shield_block" if (s.shield > 0.15 and randf() < 0.75) else (&"parry" if randf() < 0.5 else &"sword_clash")
	_request(bank, pos, 2.0 if boost > 0.0 else 0.0, 1.0, boost)
	if randf() < 0.12 and attacker != null:
		_request(&"grunt", attacker.pos + Vector3.UP * 1.6, -3.0, _voice_pitch(attacker), boost * 0.5)
	_hdl(t0)


func _on_missile(kind: StringName, from: Vector3, to: Vector3, faction: int, count: int) -> void:
	if not (kind in [&"arrow", &"bolt"]):
		return   # engines are voiced through engine_fired / the sim
	var t0 := Time.get_ticks_usec()
	_add_intensity(from, 0.12 * count)
	var key := Vector3i(floori(from.x / 32.0), faction, floori(from.z / 32.0))
	var v: PackedFloat32Array = _volleys.get(key, PackedFloat32Array())
	if v.is_empty():
		v = PackedFloat32Array([0.0, 0.0, 0.0, 0.0, _clock, 1.0 if kind == &"bolt" else 0.0])
	v[0] += count
	v[1] += from.x * count
	v[2] += from.y * count
	v[3] += from.z * count
	_volleys[key] = v
	# fly-by close to the listener
	var seg := to - from
	var L := seg.length()
	if L > 20.0:
		var u := clampf((_lpos - from).dot(seg) / (L * L), 0.0, 1.0)
		var cp := from + seg * u
		if cp.distance_to(_lpos) < 14.0 and u > 0.05 and u < 0.98:
			_delay(L * u / 55.0, &"arrow_whiz", cp, 0.0, 1.0, 20.0)
	_hdl(t0)


func _flush_volleys() -> void:
	if _volleys.is_empty():
		return
	var done: Array = []
	for key in _volleys:
		var v: PackedFloat32Array = _volleys[key]
		if _clock - v[4] < 0.15:
			continue
		done.append(key)
		var n := v[0]
		var p := Vector3(v[1], v[2], v[3]) / maxf(n, 1.0)
		if n >= 5.0:
			_request(&"arrow_volley", p, clampf(-6.0 + 3.0 * log(n) / log(2.0), -6.0, 4.0), 0.85 if v[5] > 0.5 else 1.0, 10.0)
		else:
			for i in mini(2, int(n)):
				_request(&"arrow_loose", p + Vector3(randf_range(-2, 2), 0, randf_range(-2, 2)), 0.0, 0.8 if v[5] > 0.5 else 1.0, 0.0)
	for key in done:
		_volleys.erase(key)


func _on_impact(kind: StringName, pos: Vector3, radius: float, _faction: int, surface: StringName) -> void:
	var t0 := Time.get_ticks_usec()
	match kind:
		&"arrow", &"bolt":
			_add_intensity(pos, 0.15)
			if surface in [&"flesh", &"body", &"soldier"]:
				pass   # soldier_hit voices it
			elif pos.distance_squared_to(_lpos) < 200.0 * 200.0:
				var key := Vector3i(floori(pos.x / 16.0), hash(surface) % 97, floori(pos.z / 16.0))
				var c: int = _impacts.get(key, 0)
				if c < 2:
					_impacts[key] = c + 1
					var pitch := 0.9 if kind == &"bolt" else 1.0
					if surface == &"shield":
						_request(&"arrow_hit_shield", pos, 0.0, pitch, 0.0)
					elif surface in [&"wood", &"building"]:
						_request(&"arrow_hit_shield", pos, -2.0, pitch * 0.85, 0.0)
					elif surface == &"water":
						_request(&"splash", pos, -8.0, 1.6, 0.0)
					elif surface in [&"stone", &"rock", &"road"]:
						_request(&"arrow_hit_ground", pos, -2.0, 1.3, 0.0)
					else:
						_request(&"arrow_hit_ground", pos, 0.0, pitch, 0.0)
		&"stone", &"boulder", &"carcass":
			_add_intensity(pos, 5.0)
			_last_siege = _clock
			var vol := clampf(-4.0 + radius * 0.8, -4.0, 4.0)
			if surface == &"water":
				_request(&"splash", pos, 4.0, 0.5, 20.0)
			elif surface in [&"stone", &"wood"]:
				_request(&"stone_crash" if surface == &"stone" else &"wood_crash", pos, vol, 1.0, 20.0)
				_request(&"boulder_impact", pos, vol - 4.0, 1.1, 10.0)
			else:
				_request(&"boulder_impact", pos, vol, 1.0, 20.0)
			if kind == &"carcass":
				_request(&"gore_splat", pos, 2.0, 0.7, 10.0)
		&"fire":
			_add_intensity(pos, 3.0)
			_last_siege = _clock
			_request(&"fire_ignite", pos, 0.0, 1.0, 15.0)
			if radius > 1.0:
				_request(&"boulder_impact", pos, -6.0, 1.2, 0.0)
		_:
			_request(&"arrow_hit_ground", pos, 0.0, 1.0, 0.0)
	_hdl(t0)


func _on_charge(r: Regiment, pos: Vector3, strength: float) -> void:
	_add_intensity(pos, 10.0 * strength)
	var s := clampf(strength, 0.0, 1.5)
	_request(&"charge_impact", pos, lerpf(-6.0, 3.0, clampf(s, 0.0, 1.0)), 1.0, 30.0)
	_delay(0.15, &"trample", pos, -2.0, 1.0, 0.0)
	if randf() < 0.5:
		_delay(randf_range(0.1, 0.4), &"horse_scream", pos + Vector3.UP * 1.8, -2.0, 1.0, 0.0)
	if r and r.faction >= 0 and r.faction < Game.factions.size() and randf() < 0.6:
		var cul := Game.factions[r.faction].culture
		_request(&"war_cry_crusader" if cul == &"crusader" else &"war_cry_sultanate", r.center, -2.0, 1.0, 0.0)


func _on_engine_fired(e: SiegeEngine) -> void:
	_last_siege = _clock
	_add_intensity(e.pos, 3.0)
	match e.type:
		&"Trebuchet":
			_request(&"trebuchet_release", e.pos, 0.0, 1.0, 20.0)
		&"Mangonel":
			_request(&"mangonel_release", e.pos, 0.0, 1.0, 20.0)
		&"Ballista":
			_request(&"ballista_fire", e.pos, 0.0, 1.0, 20.0)
		&"BatteringRam":
			_request(&"ram_hit", e.pos + e.vel.normalized() * 4.0 if e.vel.length() > 0.1 else e.pos, 0.0, 1.0, 20.0)


func _on_engine_destroyed(e: SiegeEngine) -> void:
	_add_intensity(e.pos, 6.0)
	_request(&"wood_crash", e.pos, 3.0, 0.8, 30.0)
	_delay(0.3, &"fire_whoosh", e.pos, -2.0, 0.8, 0.0)


func _is_stone(b: Building) -> bool:
	if b.type == &"Palisade":
		return false
	return b.role() in [&"wall", &"tower", &"gate", &"keep", &"wonder", &"temple"]


func _on_building_placed(b: Building) -> void:
	if b.faction == Game.player_id() and not b.complete:
		_request(&"build_hammer", b.pos, 0.0, 1.0, 10.0)


func _on_building_completed(b: Building) -> void:
	if b.faction == Game.player_id():
		if auto_ui_sounds:
			play_ui(&"ui_build", -4.0)
		if b.role() == &"temple" and Game.faction(b.faction) and Game.faction(b.faction).culture == &"crusader":
			_request(&"bell", b.pos + Vector3.UP * b.height, 0.0, 1.0, 10.0)


func _on_building_damaged(b: Building, amount: float, hit_pos: Vector3, kind: StringName) -> void:
	if kind == &"fire":
		return
	var key := b.get_instance_id()
	if _clock - float(_bld_last.get(key, -10.0)) < 0.3:
		return
	_bld_last[key] = _clock
	_add_intensity(hit_pos, 1.0)
	var stone := _is_stone(b)
	var big := amount > 60.0
	var vol := clampf(-8.0 + amount * 0.05, -8.0, 3.0)
	if b.role() == &"gate" and kind in [&"ram", &"crush", &"blunt"] and not big:
		_request(&"ram_hit", hit_pos, vol, 1.0, 15.0)
	elif big or kind in [&"crush", &"stone", &"ram"]:
		_request(&"stone_crash" if stone else &"wood_crash", hit_pos, vol, randf_range(0.9, 1.1), 15.0)
	else:
		_request(&"mine_stone" if stone else &"chop_wood", hit_pos, -2.0, 0.8, 0.0)


func _on_building_stage(b: Building, stage: int) -> void:
	if stage <= 0:
		return
	_add_intensity(b.pos, 4.0 * stage)
	var stone := _is_stone(b)
	var p := b.pos + Vector3.UP * b.height * 0.5
	_request(&"stone_crash" if stone else &"wood_crash", p, 2.0 + stage, 0.85, 40.0)
	if stage >= 2:
		_delay(0.25, &"boulder_impact", b.pos, -2.0, 0.8, 0.0)


func _on_building_destroyed(b: Building) -> void:
	_add_intensity(b.pos, 20.0)
	_request(&"building_collapse", b.pos + Vector3.UP * b.height * 0.4, 0.0 if b.radius() > 6.0 else -4.0,
			clampf(1.15 - b.radius() * 0.02, 0.8, 1.1), 50.0)
	if b.role() == &"gate":
		_request(&"gate_break", b.pos, 0.0, 1.0, 50.0)
	var key := b.get_instance_id()
	if _fire_loops.has(key):
		stop_loop(int(_fire_loops[key]))
		_fire_loops.erase(key)


func _on_routing(r: Regiment) -> void:
	_request(&"crowd_panic", r.center + Vector3.UP * 1.6, clampf(-8.0 + r.alive_count() * 0.25, -8.0, 2.0), 1.0, 10.0)


func _on_rallied(r: Regiment) -> void:
	if r.faction >= 0 and r.faction < Game.factions.size():
		var cul := Game.factions[r.faction].culture
		_request(&"war_cry_crusader" if cul == &"crusader" else &"war_cry_sultanate", r.center, -6.0, 1.05, 0.0)


func _culture_of(f: int) -> StringName:
	var fa := Game.faction(f)
	return fa.culture if fa else &"crusader"


func _on_message(_text: String, faction: int, pos: Vector3, kind: StringName) -> void:
	if not auto_ui_sounds:
		return
	var mine := faction == Game.player_id() or faction < 0
	match kind:
		&"error":
			if mine:
				play_ui(&"ui_error")
		&"alert", &"siege":
			if _clock - _last_alert > 10.0:
				_last_alert = _clock
				var horn: StringName = &"horn_crusader" if _culture_of(faction) == &"crusader" else &"horn_sultanate"
				if mine:
					play_ui(horn, -10.0)
				elif pos != Vector3.INF:
					_request(horn, pos, 0.0, 1.0, 20.0)
		&"general_dead":
			var horn2: StringName = &"horn_crusader" if _culture_of(faction) == &"crusader" else &"horn_sultanate"
			if pos != Vector3.INF:
				_request(horn2, pos, 0.0, 0.89, 40.0)
			if mine:
				play_ui(&"drums", -10.0)
		&"rout", &"rally", &"victory":
			pass   # voiced by their own signals
		_:
			if mine and _clock - _last_msg > 0.4:
				_last_msg = _clock
				play_ui(&"ui_click", -6.0)


func _on_selection() -> void:
	if auto_ui_sounds and _clock - _last_select > 0.08 and Game.command and not Game.command.selected.is_empty():
		_last_select = _clock
		play_ui(&"ui_select", -4.0)


func _on_embodied(s: Soldier) -> void:
	_avatar_s = s


func _army_center(f: int) -> Vector3:
	var c := Vector3.ZERO
	var n := 0
	if Game.sim:
		for r in Game.sim.regiments:
			if r and r.faction == f and not r.soldiers.is_empty():
				c += r.center
				n += 1
	if n > 0:
		return c / n
	var fa := Game.faction(f)
	return fa.start_pos if fa else Vector3.ZERO


func _on_battle_started(setup: BattleSetup) -> void:
	_clock = maxf(_clock, 0.0)
	_start_ambience(setup.biome if setup else &"levant")
	_music_auto = true
	_set_music(&"tension" if setup and setup.mode in [&"field", &"siege"] else &"peace")
	for i in Game.factions.size():
		var f := Game.factions[i]
		var c := _army_center(i) + Vector3.UP * 4.0
		var horn: StringName = &"horn_crusader" if f.culture == &"crusader" else &"horn_sultanate"
		_delay(1.5 + i * 3.0, horn, c, 0.0, 1.0, 60.0)
		if f.culture == &"sultanate":
			_delay(2.8 + i * 3.0, &"drums", c, -2.0, 1.0, 50.0)


func _on_battle_ended(winner: int) -> void:
	_set_music(&"victory" if winner == Game.player_id() else &"defeat")
	_music_auto = false
	if winner >= 0:
		var c := _army_center(winner) + Vector3.UP * 2.0
		_request(&"crowd_cheer", c, 0.0, 1.0, 60.0)
		var horn: StringName = &"horn_crusader" if _culture_of(winner) == &"crusader" else &"horn_sultanate"
		_delay(1.2, horn, c, 0.0, 1.0, 60.0)
