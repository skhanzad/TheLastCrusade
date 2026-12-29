extends CrowdApi
## Crowd renderer: every Soldier (and its mount) as GPU-skinned MultiMesh instances.
##
## Design (details in render/README.md):
## - crowd_asset.gd bakes each rig's clips into a bone-matrix float texture and builds
##   near/far meshes + ShaderMaterials (crowd_common.gdshaderinc does the skinning).
## - One MultiMeshInstance3D per (rig, distance band): NEAR (full mesh + faces; shadows from a
##   MID-mesh proxy), MID (_far.glb / coarse auto-LOD; shadows from a low-mesh proxy), FAR
##   (vertex-clustered ~1k-tri low mesh with baked material; casts its own shadows).
##   All instance data lives in one staging PackedFloat32Array; dirty batches (and their
##   shadow proxies) are uploaded with one buffer write each.
## - NEAR soldiers are rewritten every frame, MID/FAR every `mid_stagger`/`far_stagger` frames (the shader
##   extrapolates position from velocity and computes animation from game_time), settled
##   corpses every `frozen_stride` frames. Animation never needs per-frame CPU work.
## - Swap-remove bookkeeping on spawn/remove/band change; s.render_handle indexes the
##   per-soldier arrays below.

const Asset := preload("res://render/crowd_asset.gd")

const STRIDE := 20
const NEAR := 0
const MID := 1
const FAR := 2
const L_NEAR := 0
const L_MID := 1
const L_FAR := 2
const L_FROZEN := 3
const NO_BLEND := 1024
const MOUNT_TYPES: Array[StringName] = [&"Destrier", &"Courser", &"Camel"]

## Cross-fade length per transition (index into the shader's BLEND_DUR table:
## 0.08 0.12 0.16 0.2 0.25 0.3 0.4 0.5 s). Classes: 0 locomotion, 1 standing loops, 2 strikes,
## 3 guards/parries, 4 hit, 5 death, 6 riding and other.
const _BLEND_DUR := [0.08, 0.12, 0.16, 0.2, 0.25, 0.3, 0.4, 0.5]
const _CLASS := {&"Walk": 0, &"Run": 0, &"Idle": 1, &"Idle2": 1, &"Guard": 1, &"Brace": 1, &"Cheer": 1, &"Work": 1,
	&"Push": 0, &"Attack1": 2, &"Attack2": 2, &"Attack3": 2, &"Thrust": 2, &"Block": 3, &"ParryL": 3, &"ParryR": 3,
	&"Hit": 4, &"Death1": 5, &"Death2": 5, &"Death": 5, &"Trot": 0, &"Gallop": 0, &"Rear": 6, &"Graze": 1}
## Which parry meets which blow (the blow of a forehand Attack1 arrives on the defender's left).
const PARRY_FOR := {&"Attack1": &"ParryL", &"Attack2": &"ParryR", &"Attack3": &"Block", &"Thrust": &"ParryL",
	&"RideAttack": &"Block"}

# --- tuning knobs ----------------------------------------------------------------
var near_dist := 30.0          ## NEAR band: main mesh + faces inside this radius (shadows via the MID-mesh proxy)
var near_budget := 160         ## max NEAR instances; the near radius shrinks (down to near_min) to respect it
var near_min := 8.0
var mid_dist := 120.0          ## MID band: _far.glb / coarse auto-LOD (shadows from the low proxy);
                               ## FAR band beyond: vertex-clustered low LOD (~1k tris)
var hysteresis := 5.0          ## band switch hysteresis in metres
var mid_stagger := 2           ## MID soldiers rewritten every N frames (shader extrapolates)
var far_stagger := 4           ## FAR soldiers rewritten every N frames
var cpu_budget_ms := 2.5      ## over budget -> MID/FAR stagger is multiplied (x1..x4) until back under
var frozen_stride := 20        ## settled corpses re-checked every N frames
var settle_time := 6.0         ## seconds after death before a corpse is frozen
var blend_time := 0.15         ## legacy knob (per-transition times: _blend_index)
var turn_k := 14.0             ## display yaw follows the sim yaw with this rate (1/s): eases turn starts/stops
var turn_max := 9.0            ## max display turn rate on foot (rad/s); mounted x0.45
var mid_shadows := true        ## MID band casts shadows (through the low-poly proxy)
var far_shadows := true        ## FAR band casts shadows (low mesh)
var preload_models := true     ## bake every model of the cultures in play during start()
var map_half := 800.0
var tile_size := 40.0          ## MID/FAR batches are split per map tile, so the camera and every directional
                               ## shadow split cull whole tiles (one map-wide FAR batch was drawn into all 4
                               ## splits). 0 = one batch per band (camera / map-wide bounds)
var far_shadow_dist := 0.0     ## tiles wholly beyond this distance (m) from the camera cast no shadows (0 = all)
const TILE_HYST := 4.0         ## a soldier keeps its tile until this far outside it
const TILE_PAD := 8.0          ## tile bounds padding: bodies, lances, mounts, extrapolation between writes

# --- assets ----------------------------------------------------------------------
var _man_units := {}
var _man_animals := {}
var _assets := {}              ## StringName -> Asset (bodies)
var _mounts := {}              ## StringName -> Asset
var _failed := {}
var _mount_type := {}          ## StringName -> int
var _mount_atlas: ImageTexture
var _mount_clips := PackedVector4Array()
var _materials: Array[ShaderMaterial] = []
var _palette := PackedVector4Array()
var _reg_hl := {}              ## Regiment -> palette index
var _seat := {}                ## body key -> PackedVector4Array (per mount type)
var _started := false

# --- batches (index = batch id) ------------------------------------------------------
var _b_mm: Array[MultiMesh] = []
var _b_mmi: Array[MultiMeshInstance3D] = []
var _b_asset: Array = []
var _b_band := PackedInt32Array()
var _b_base := PackedInt32Array()   ## first instance of the batch region in _stage/_owner
var _b_cap := PackedInt32Array()
var _b_count := PackedInt32Array()
var _b_dirty := PackedByteArray()
var _b_shown := PackedByteArray()
var _batch_of := {}                 ## "key:mount:band:tile" -> batch id
var _b_tile := PackedInt32Array()   ## map tile of a MID/FAR batch (-1: camera / map-wide bounds)
var _b_box: Array[AABB] = []        ## tiled batches: bounds, grown when a soldier stands outside them
var _b_boxd := PackedByteArray()    ## bounds changed since the last upload
var _b_shad := PackedByteArray()    ## tiled batches: shadow casting currently on
var _b_pmi: Array[MultiMeshInstance3D] = []   ## shadow-only twin node (or null)
var _ntile := 1                     ## tiles per map side
var _b_key: Array[String] = []      ## batch key (tiled batches are re-keyed when reused)
var _tile_free := {}                ## "key:mount:band" -> emptied tiled batch ids, reused for another tile
var _stage := PackedFloat32Array()  ## all instance data, STRIDE floats per instance
var _owner := PackedInt32Array()    ## instance -> handle * 2 + (1 for mount instances)
var _top := 0                       ## instances allocated in _stage
var _waste := 0

# --- per soldier (index = s.render_handle) ---------------------------------------------
var _sol: Array[Soldier] = []
var _free := PackedInt32Array()
var _hb := PackedInt32Array()
var _hs := PackedInt32Array()
var _mb := PackedInt32Array()
var _ms := PackedInt32Array()
var _mt := PackedInt32Array()       ## mount type
var _band := PackedInt32Array()
var _tile := PackedInt32Array()     ## map tile of the soldier's MID/FAR batches (-1 in NEAR)
var _sr := PackedFloat32Array()     ## per handle x0,x1,z0,z1,y0,y1: inside, no tile change or box growth is due
var _lst := PackedInt32Array()
var _lpos := PackedInt32Array()
var _stamp := PackedInt32Array()
var _hl := PackedInt32Array()
var _anim: Array[StringName] = []
var _t0 := PackedFloat64Array()
var _spd := PackedFloat64Array()
var _et0 := PackedFloat64Array()
var _espd := PackedFloat64Array()
var _cid := PackedInt32Array()
var _pb := PackedInt32Array()
var _pt := PackedFloat32Array()
var _manim: Array[StringName] = []
var _mt0 := PackedFloat64Array()
var _mspd := PackedFloat64Array()
var _met0 := PackedFloat64Array()
var _mespd := PackedFloat64Array()
var _mcid := PackedInt32Array()
var _mpb := PackedInt32Array()
var _mpt := PackedFloat32Array()
var _ofs := PackedFloat32Array()    ## current clip local time at its transition start _et0 (foot soldiers)
var _dyaw := PackedFloat32Array()   ## display yaw at the last write
var _drate := PackedFloat32Array()  ## display yaw rate written (rad/s)
var _dyt := PackedFloat64Array()    ## game time of that write (-1: snap next time)
var _gdt := 1.0 / 60.0              ## game seconds per rendered frame (smoothed)
var _gt_prev := 0.0

var _l_near := PackedInt32Array()   ## handles rewritten every frame
var _l_mid := PackedInt32Array()    ## every `mid_stagger` frames
var _l_far := PackedInt32Array()    ## every `far_stagger` frames
var _l_frozen := PackedInt32Array() ## settled corpses
var _b_proxy: Array[MultiMesh] = [] ## shadow-only twin of a batch (same instance data, low mesh)
var _force := PackedInt32Array()
var _frame := 0
var _phase := 0
var _fphase := 0
var _cam := Vector3.ZERO
var _n_in2 := 0.0
var _n_out2 := 0.0
var _m_in2 := 0.0
var _m_out2 := 0.0
var _cpu_us := 0.0
var _cpu_peak := 0.0
var _bench := false
var _near_eff := -1.0
var _dbg_cam := 0.0
var _adapt := 1
var _upload_us := 0.0
var _adapt_t := 0
var _dbg_target: Soldier = null
var _dbg_pick := 0.0
var _bench_acc := 0.0
var _updates := 0
var _load_ms := 0
var _rt_at := -1.0                  ## dev: `--realtime-at T` drops the time scale to 1 at game time T (frame captures)
var _cwab := ""                     ## dev: `--crowd-wab tiles[=A[/B]]|farshadow[=DIST]` in-process GPU A/B (2 s flips)
var _cab := {"t": 0.0, "on": true, "acc": [Vector4.ZERO, Vector4.ZERO], "n": 0, "skip": 0, "us": 0.0}


# ==============================================================================
# Lifecycle
# ==============================================================================
func start() -> void:
	process_priority = 10
	name = "Crowd"
	_bench = Game.flag("bench")
	if Game.args.has("crowd-cam") and Game.args.has("cam"):
		_dbg_cam = maxf(1.0, float(Game.arg("crowd-cam", "4")))
	_rt_at = float(Game.arg("realtime-at", "-1"))
	Asset.legacy_ab = Game.arg("crowd-ab") == "legacy"
	Game.soldier_spawned.connect(register)
	Game.soldier_removed.connect(unregister)
	Game.soldier_died.connect(_on_died)
	Game.embodied_changed.connect(_on_embodied)
	if Game.setup:
		map_half = Game.setup.map_size * 0.5
	_set_tiles(float(Game.arg("crowd-tiles", str(tile_size))))   # dev: --crowd-tiles N (0 = untiled)
	_cwab = Game.arg("crowd-wab", "")
	_palette.resize(16)
	_mount_clips.resize(32)
	_read_manifests()
	var t0 := Time.get_ticks_msec()
	_build_mounts()
	if preload_models:
		await _preload_bodies()
	_load_ms = Time.get_ticks_msec() - t0
	print("CROWD ready: %d bodies, %d mounts in %d ms" % [_assets.size(), _mounts.size(), _load_ms])
	if _cwab != "":
		_crowd_ab_apply(true)
	_started = true


func _read_manifests() -> void:
	for pair in [["res://assets/units/manifest.json", "_man_units"], ["res://assets/animals/manifest.json", "_man_animals"]]:
		if FileAccess.file_exists(pair[0]):
			var j: Variant = JSON.parse_string(FileAccess.get_file_as_string(pair[0]))
			if j is Dictionary:
				set(pair[1], j)


func _wanted_models() -> Array[StringName]:
	var out: Array[StringName] = []
	var cultures := []
	if Game.setup:
		for side in Game.setup.sides:
			cultures.append(side.get("culture", &"crusader"))
	else:
		cultures = Defs.CULTURES.keys()
	for k in Defs.UNITS:
		var d: Dictionary = Defs.UNITS[k]
		if not (d.culture in cultures or d.culture == &"any"):
			continue
		# "models": per-soldier body variants picked at spawn; "alt_models": older list of the same idea
		for m in [d.get("model", &""), d.get("leader_model", &"")] + d.get("models", []) + d.get("alt_models", []):
			if m != &"" and not (m in out) and Defs.MODELS.has(m):
				out.append(m)
	for c in cultures:
		for f in ["crew_model", "banner_model"]:
			var m: StringName = Defs.CULTURES.get(c, {}).get(f, &"")
			if m != &"" and not (m in out):
				out.append(m)
	if not (&"Spearman" in out):
		out.append(&"Spearman")
	return out


func _preload_bodies() -> void:
	## All bodies load on the loader threads at once; the main thread waits for them as a whole (the
	## loading screen keeps drawing), then builds the assets, yielding a frame only every ~100 ms of work
	## (it used to wait one frame per model: 1.4-1.8 s windowed).
	var models := _wanted_models()
	var pending: Array[String] = []
	for m in models:
		var p := Defs.model_path(m)
		if ResourceLoader.exists(p) and not (p in pending):
			if ResourceLoader.load_threaded_request(p, "PackedScene", true) == OK:
				pending.append(p)
	var n := maxf(1.0, pending.size())
	while not pending.is_empty():
		for i in range(pending.size() - 1, -1, -1):
			if ResourceLoader.load_threaded_get_status(pending[i]) != ResourceLoader.THREAD_LOAD_IN_PROGRESS:
				pending.remove_at(i)
		if pending.is_empty():
			break
		Game.loading_progress.emit("Mustering the hosts", 0.6 + 0.1 * (1.0 - pending.size() / n))
		await get_tree().process_frame
	var done := 0
	var slice := Time.get_ticks_msec()
	for m in models:
		_body_asset(m)
		done += 1
		if Time.get_ticks_msec() - slice > 100 and done < models.size():
			Game.loading_progress.emit("Mustering the hosts (%s)" % m, 0.7 + 0.1 * done / maxf(1.0, models.size()))
			await get_tree().process_frame
			slice = Time.get_ticks_msec()
	Game.loading_progress.emit("Mustering the hosts", 0.8)


func _load_scene(p: String) -> PackedScene:
	if not ResourceLoader.exists(p):
		return null
	var st := ResourceLoader.load_threaded_get_status(p)
	if st == ResourceLoader.THREAD_LOAD_IN_PROGRESS or st == ResourceLoader.THREAD_LOAD_LOADED:
		return ResourceLoader.load_threaded_get(p) as PackedScene
	return load(p) as PackedScene


func _body_asset(model: StringName) -> Asset:
	var a: Asset = _assets.get(model)
	if a:
		return a
	if not _failed.has(model):
		var t := Time.get_ticks_msec()
		var p := Defs.model_path(model)
		var scene := _load_scene(p)
		a = Asset.new()
		if scene and a.build(model, false, scene, _man_units, p):
			a.load_ms = Time.get_ticks_msec() - t
			a.apply_anim(a.tex, 0)
			var seats := PackedVector4Array()
			for mt in 4:
				var ms: Asset = _mounts.get(MOUNT_TYPES[mt]) if mt < MOUNT_TYPES.size() else null
				if ms:
					var off: Vector3 = ms.seat_rest - Vector3(a.hips_rest.x, a.hips_rest.y, a.hips_rest.z)
					seats.append(Vector4(off.x, off.y, off.z, ms.seat_bind))
				else:
					seats.append(Vector4(0, 0.8, 0, 0))
			_seat[model] = seats
			for m in a.materials:
				m.set_shader_parameter(&"mount_tex", _mount_atlas)
				m.set_shader_parameter(&"mount_clips", _mount_clips)
				m.set_shader_parameter(&"mount_seat", seats)
				_init_material(m)
			_assets[model] = a
			print("CROWD asset %s: near %d tris, mid %d tris%s, low %d tris, %d clips, bake %d ms%s, total %d ms" % [model, a.near_tris,
					a.far_tris, " (_far.glb)" if a.far_path != "" else "", a.low_tris, a.present.size(), a.bake_ms,
					" (cached)" if a.cached else "", a.load_ms])
			return a
		_failed[model] = true
		push_warning("crowd: cannot build body model %s" % model)
	# fallback: any working body
	if model != &"Spearman":
		return _body_asset(&"Spearman")
	for k in _assets:
		return _assets[k]
	return null


func _build_mounts() -> void:
	var parts: Array = []
	var width := 3
	var rows := 1
	for i in MOUNT_TYPES.size():
		var key: StringName = MOUNT_TYPES[i]
		_mount_type[key] = i
		var p := Defs.animal_path(key)
		var a := Asset.new()
		if a.build(key, true, _load_scene(p), _man_animals, p):
			_mounts[key] = a
			parts.append(a)
			width = maxi(width, a.width)
			rows += a.rows
			print("CROWD mount %s: %d tris, mid %d, low %d, %d clips, bake %d ms" % [key, a.near_tris, a.far_tris, a.low_tris, a.present.size(), a.bake_ms])
	# atlas: row 0 identity, then every mount's rows padded to the widest rig
	var data := PackedFloat32Array()
	data.resize(rows * width * 4)
	for k in 3:
		data[k * 4 + k] = 1.0
	var row := 1
	for a: Asset in parts:
		var src := a.data
		for r in a.rows:
			var so := r * a.width * 4
			var d0 := (row + r) * width * 4
			for k in a.width * 4:
				data[d0 + k] = src[so + k]
		a.row_base = row
		row += a.rows
	_mount_atlas = Asset._make_tex(data, width, rows)
	for i in 32:
		_mount_clips[i] = Vector4(0, 1, 0, 30)
	for a: Asset in parts:
		a.apply_anim(_mount_atlas, a.row_base)
		var mt: int = _mount_type[a.key]
		for c in 8:
			var e := a.table[c] if c < a.clip_names.size() else a.table[0]
			_mount_clips[mt * 8 + c] = Vector4(e.x + a.row_base, e.y, e.z, e.w)
		for m in a.materials:
			_init_material(m)


func _init_material(m: ShaderMaterial) -> void:
	m.set_shader_parameter(&"blend_time", blend_time)
	m.set_shader_parameter(&"hl_palette", _palette)
	_materials.append(m)


# ==============================================================================
# Registration
# ==============================================================================
func register(s: Soldier) -> void:
	if s.render_handle >= 0 and s.render_handle < _sol.size() and _sol[s.render_handle] == s:
		return
	var a := _body_asset(s.model)
	if a == null:
		return
	if _frame == 0 or _n_out2 == 0.0:
		_refresh_camera()
	var h: int
	if _free.size() > 0:
		h = _free[_free.size() - 1]
		_free.resize(_free.size() - 1)
	else:
		h = _sol.size()
		_grow_handles(h + 1)
	_sol[h] = s
	s.render_handle = h
	_anim[h] = &""
	_manim[h] = &""
	_cid[h] = -1
	_mcid[h] = -1
	_t0[h] = -1e9
	_mt0[h] = -1e9
	_ofs[h] = 0.0
	_dyt[h] = -1.0
	_stamp[h] = -1
	_hl[h] = _reg_hl.get(s.regiment, 0) if s.regiment else 0
	var band := _band_for(s.pos, FAR)
	_band[h] = band
	_tile[h] = _tile_of(s.pos, -1) if band != NEAR else -1
	_sr[h * 6] = INF
	_hb[h] = _batch(a, band, _tile[h])
	_hs[h] = _add_instance(_hb[h], h * 2)
	_mb[h] = -1
	_ms[h] = -1
	_mt[h] = 0
	if s.mount != &"":
		var ma: Asset = _mounts.get(s.mount)
		if ma == null:
			ma = _mounts.get(&"Destrier")
		if ma:
			_mt[h] = _mount_type[ma.key]
			_mb[h] = _batch(ma, band, _tile[h])
			_ms[h] = _add_instance(_mb[h], h * 2 + 1)
	_lst[h] = -1
	_list_add(h, band)
	_update(h)


func unregister(s: Soldier) -> void:
	var h := s.render_handle
	if h < 0 or h >= _sol.size() or _sol[h] != s:
		return
	_remove_instance(_hb[h], _hs[h])
	if _mb[h] >= 0:
		_remove_instance(_mb[h], _ms[h])
	_list_remove(h)
	_sol[h] = null
	_free.append(h)
	s.render_handle = -1


func _grow_handles(n: int) -> void:
	var old := _sol.size()
	_sol.resize(n)
	_anim.resize(n)
	_manim.resize(n)
	_hb.resize(n); _hs.resize(n); _mb.resize(n); _ms.resize(n); _mt.resize(n); _band.resize(n); _tile.resize(n); _sr.resize(n * 6)
	_lst.resize(n); _lpos.resize(n); _stamp.resize(n); _hl.resize(n); _cid.resize(n); _pb.resize(n)
	_mcid.resize(n); _mpb.resize(n); _pt.resize(n); _mpt.resize(n)
	_t0.resize(n); _spd.resize(n); _et0.resize(n); _espd.resize(n)
	_mt0.resize(n); _mspd.resize(n); _met0.resize(n); _mespd.resize(n)
	_ofs.resize(n); _dyaw.resize(n); _drate.resize(n); _dyt.resize(n)
	for i in range(old, n):
		_lst[i] = -1


func _on_died(s: Soldier, _killer: Soldier, _dir: Vector3, _kind: StringName) -> void:
	# processed in _process so fx (gore, ragdoll visibility) has run first
	if s.render_handle >= 0:
		_force.append(s.render_handle)


func _on_embodied(s: Soldier) -> void:
	if s and s.render_handle >= 0:
		_force.append(s.render_handle)


# ==============================================================================
# Batches
# ==============================================================================
func _batch(a: Asset, band: int, tile := -1) -> int:
	var k := "%s:%d:%d:%d" % [a.key, int(a.is_mount), band, tile]
	var b: int = _batch_of.get(k, -1)
	if b >= 0:
		return b
	if tile >= 0:
		b = _reuse_tiled(a, band, tile, k)
		if b >= 0:
			return b
	b = _b_mm.size()
	var cap := 16 if tile >= 0 else 64     # tiles hold few soldiers: small buffers upload faster
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_colors = true
	mm.use_custom_data = true
	mm.mesh = a.mesh_near if band == NEAR else (a.mesh_far if band == MID else a.mesh_low)
	mm.instance_count = cap
	mm.visible_instance_count = 0
	var box := _band_aabb(band) if tile < 0 else _tile_aabb(tile)
	mm.custom_aabb = box
	var mmi := MultiMeshInstance3D.new()
	mmi.name = "%s_%s%s" % [a.key, ["near", "mid", "far"][band], "" if tile < 0 else "_t%d" % tile]
	mmi.multimesh = mm
	mmi.layers = 2
	mmi.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
	var shadows := band == FAR and far_shadows
	mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if shadows else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mmi.visible = false
	add_child(mmi)
	var proxy: MultiMesh = null
	var pmi: MultiMeshInstance3D = null
	var pmesh: Mesh = a.mesh_far if band == NEAR else (a.mesh_low if band == MID and mid_shadows else null)
	if pmesh and pmesh == mm.mesh:
		mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
		pmesh = null
	if pmesh:
		proxy = MultiMesh.new()
		proxy.transform_format = MultiMesh.TRANSFORM_3D
		proxy.use_colors = true
		proxy.use_custom_data = true
		proxy.mesh = pmesh
		proxy.instance_count = cap
		proxy.visible_instance_count = 0
		proxy.custom_aabb = mm.custom_aabb
		pmi = MultiMeshInstance3D.new()
		pmi.name = mmi.name + "_shadow"
		pmi.multimesh = proxy
		pmi.layers = 2
		pmi.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
		pmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY
		mmi.add_child(pmi)
	_b_proxy.append(proxy)
	_b_pmi.append(pmi)
	_b_key.append(k)
	_b_tile.append(tile)
	_b_box.append(box)
	_b_boxd.append(0)
	_b_shad.append(1)
	_b_mm.append(mm)
	_b_mmi.append(mmi)
	_b_asset.append(a)
	_b_band.append(band)
	_b_base.append(_top)
	_b_cap.append(cap)
	_b_count.append(0)
	_b_dirty.append(1)
	_b_shown.append(0)
	_top += cap
	_stage.resize(_top * STRIDE)
	_owner.resize(_top)
	_batch_of[k] = b
	return b


func _band_aabb(band: int) -> AABB:
	if band == FAR:
		return AABB(Vector3(-map_half - 50.0, -400.0, -map_half - 50.0), Vector3(map_half * 2.0 + 100.0, 1200.0, map_half * 2.0 + 100.0))
	var r := (near_dist if band == NEAR else mid_dist) + hysteresis + 6.0
	return AABB(Vector3(_cam.x - r, _cam.y - 400.0, _cam.z - r), Vector3(r * 2.0, 800.0, r * 2.0))


## An emptied tiled batch of the same rig and band takes over another tile (armies march across many
## tiles; without reuse every tile ever visited would keep its own nodes and buffers).
func _reuse_tiled(a: Asset, band: int, tile: int, k: String) -> int:
	var fk := "%s:%d:%d" % [a.key, int(a.is_mount), band]
	var lst: Array = _tile_free.get(fk, [])
	while not lst.is_empty():
		var b: int = lst.pop_back()
		if _b_count[b] != 0 or _b_tile[b] < 0:
			continue          # refilled under its own key meanwhile
		_batch_of.erase(_b_key[b])
		_b_key[b] = k
		_batch_of[k] = b
		_b_tile[b] = tile
		_b_box[b] = _tile_aabb(tile)
		_b_boxd[b] = 1
		return b
	return -1


## Bounds of one map tile: its square plus padding, terrain height range of the tile plus headroom
## (soldiers on walls and towers grow the box in _update).
func _tile_aabb(tile: int) -> AABB:
	var x0 := -map_half + float(tile % _ntile) * tile_size - TILE_PAD
	var z0 := -map_half + float(tile / _ntile) * tile_size - TILE_PAD
	var w := tile_size + TILE_PAD * 2.0
	var lo := INF
	var hi := -INF
	var ter: Variant = Game.terrain
	for i in 5:
		for j in 5:
			var hy := 0.0
			if ter:
				hy = ter.height(x0 + w * i / 4.0, z0 + w * j / 4.0)
			lo = minf(lo, hy)
			hi = maxf(hi, hy)
	return AABB(Vector3(x0, lo - 4.0, z0), Vector3(w, hi - lo + 12.0, w))


func _tile_of(p: Vector3, cur: int) -> int:
	if tile_size <= 0.0:
		return -1
	if cur >= 0:
		var x0 := -map_half + float(cur % _ntile) * tile_size
		var z0 := -map_half + float(cur / _ntile) * tile_size
		if p.x > x0 - TILE_HYST and p.x < x0 + tile_size + TILE_HYST and p.z > z0 - TILE_HYST and p.z < z0 + tile_size + TILE_HYST:
			return cur
	var tx := clampi(int(floor((p.x + map_half) / tile_size)), 0, _ntile - 1)
	var tz := clampi(int(floor((p.z + map_half) / tile_size)), 0, _ntile - 1)
	return tz * _ntile + tx


## Tile size (0 = untiled). Existing soldiers move to the matching batches (dev A/B flips this at runtime).
func _set_tiles(size: float) -> void:
	tile_size = maxf(size, 0.0)
	_ntile = maxi(1, int(ceil(map_half * 2.0 / tile_size))) if tile_size > 0.0 else 1
	for h in _sol.size():
		if _sol[h] == null:
			continue
		var t := _tile_of(_sol[h].pos, -1) if _band[h] != NEAR else -1
		_sr[h * 6] = INF
		if t != _tile[h]:
			_tile[h] = t
			_move_instance(h, false, _batch(_b_asset[_hb[h]], _band[h], t))
			if _mb[h] >= 0:
				_move_instance(h, true, _batch(_b_asset[_mb[h]], _band[h], t))


func _add_instance(b: int, owner_id: int) -> int:
	if _b_count[b] >= _b_cap[b]:
		_grow_batch(b)
	var slot := _b_count[b]
	_b_count[b] = slot + 1
	_owner[_b_base[b] + slot] = owner_id
	var o := (_b_base[b] + slot) * STRIDE
	for k in STRIDE:
		_stage[o + k] = 0.0
	_stage[o + 7] = 65536.0  # hidden until written
	_b_dirty[b] = 1
	return slot


func _remove_instance(b: int, slot: int) -> void:
	var last := _b_count[b] - 1
	var base := _b_base[b]
	if slot != last and last >= 0:
		var o := (base + slot) * STRIDE
		var ol := (base + last) * STRIDE
		for k in STRIDE:
			_stage[o + k] = _stage[ol + k]
		var ow := _owner[base + last]
		_owner[base + slot] = ow
		if (ow & 1) != 0:
			_ms[ow >> 1] = slot
		else:
			_hs[ow >> 1] = slot
	_b_count[b] = maxi(last, 0)
	_b_dirty[b] = 1
	if last <= 0 and _b_tile[b] >= 0:
		var a: Asset = _b_asset[b]
		var fk := "%s:%d:%d" % [a.key, int(a.is_mount), _b_band[b]]
		if not _tile_free.has(fk):
			_tile_free[fk] = []
		_tile_free[fk].append(b)


func _grow_batch(b: int) -> void:
	var cap := _b_cap[b]
	var ncap := cap * 2
	var old := _b_base[b]
	var region := _stage.slice(old * STRIDE, (old + cap) * STRIDE)
	var oreg := _owner.slice(old, old + cap)
	_b_base[b] = _top
	_top += ncap
	_stage.append_array(region)
	_stage.resize(_top * STRIDE)
	_owner.append_array(oreg)
	_owner.resize(_top)
	_b_cap[b] = ncap
	_waste += cap
	_b_mm[b].instance_count = ncap
	_b_mm[b].visible_instance_count = _b_count[b]
	if _b_proxy[b]:
		_b_proxy[b].instance_count = ncap
		_b_proxy[b].visible_instance_count = _b_count[b]
	_b_dirty[b] = 1
	if _waste > 4096 and _waste > _top / 2:
		_compact()


func _compact() -> void:
	var stage := PackedFloat32Array()
	var owner := PackedInt32Array()
	var top := 0
	for b in _b_mm.size():
		var cap := _b_cap[b]
		stage.append_array(_stage.slice(_b_base[b] * STRIDE, (_b_base[b] + cap) * STRIDE))
		owner.append_array(_owner.slice(_b_base[b], _b_base[b] + cap))
		_b_base[b] = top
		top += cap
	_stage = stage
	_owner = owner
	_top = top
	_waste = 0


func _move_instance(h: int, is_mount: bool, nb: int) -> void:
	var b := _mb[h] if is_mount else _hb[h]
	var slot := _ms[h] if is_mount else _hs[h]
	var ns := _add_instance(nb, h * 2 + (1 if is_mount else 0))
	var o := (_b_base[b] + slot) * STRIDE
	var no := (_b_base[nb] + ns) * STRIDE
	for k in STRIDE:
		_stage[no + k] = _stage[o + k]
	_remove_instance(b, slot)
	if is_mount:
		_mb[h] = nb
		_ms[h] = ns
	else:
		_hb[h] = nb
		_hs[h] = ns


func _set_band(h: int, band: int) -> void:
	_band[h] = band
	_tile[h] = _tile_of(_sol[h].pos, -1) if band != NEAR else -1
	_sr[h * 6] = INF
	_move_instance(h, false, _batch(_b_asset[_hb[h]], band, _tile[h]))
	if _mb[h] >= 0:
		_move_instance(h, true, _batch(_b_asset[_mb[h]], band, _tile[h]))


func _band_for(p: Vector3, cur: int) -> int:
	var dx := p.x - _cam.x
	var dz := p.z - _cam.z
	var d2 := dx * dx + dz * dz
	if d2 < (_n_out2 if cur == NEAR else _n_in2):
		return NEAR
	if d2 < (_m_in2 if cur == FAR else _m_out2):
		return MID
	return FAR


func _list_add(h: int, l: int) -> void:
	_lst[h] = l
	match l:
		L_NEAR:
			_lpos[h] = _l_near.size()
			_l_near.append(h)
		L_MID:
			_lpos[h] = _l_mid.size()
			_l_mid.append(h)
		L_FAR:
			_lpos[h] = _l_far.size()
			_l_far.append(h)
		_:
			_lpos[h] = _l_frozen.size()
			_l_frozen.append(h)


func _list_remove(h: int) -> void:
	var l := _lst[h]
	if l < 0:
		return
	var i := _lpos[h]
	var mv := -1
	match l:
		L_NEAR:
			mv = _l_near[_l_near.size() - 1]
			_l_near[i] = mv
			_l_near.resize(_l_near.size() - 1)
		L_MID:
			mv = _l_mid[_l_mid.size() - 1]
			_l_mid[i] = mv
			_l_mid.resize(_l_mid.size() - 1)
		L_FAR:
			mv = _l_far[_l_far.size() - 1]
			_l_far[i] = mv
			_l_far.resize(_l_far.size() - 1)
		_:
			mv = _l_frozen[_l_frozen.size() - 1]
			_l_frozen[i] = mv
			_l_frozen.resize(_l_frozen.size() - 1)
	if mv != h:
		_lpos[mv] = i
	_lst[h] = -1


# ==============================================================================
# Per-frame
# ==============================================================================
func _process(_delta: float) -> void:
	if not _started:
		return
	var t_start := Time.get_ticks_usec()
	_frame += 1
	var gt := Game.time
	if gt > _gt_prev:
		_gdt = lerpf(_gdt, clampf(gt - _gt_prev, 0.0005, 0.25), 0.2)
	_gt_prev = gt
	_refresh_camera()
	_updates = 0
	var force := _force
	_force = PackedInt32Array()
	for h in force:
		if h < _sol.size() and _sol[h] != null and _stamp[h] != _frame:
			_update(h)
	var near := _l_near.duplicate()
	for h in near:
		if _stamp[h] != _frame and _sol[h] != null:
			_update(h)
	# MID / FAR: whole body batches take turns (every `mid_stagger` / `far_stagger` frames), so only the
	# batches due this frame (and their riders' mount batches) are re-uploaded, not every batch every frame
	var ms := maxi(1, mid_stagger * _adapt)
	var fst := maxi(1, far_stagger * _adapt)
	var nbat := _b_mm.size()
	for band in [MID, FAR]:
		var st := ms if band == MID else fst
		for b in range((st - _phase % st) % st, nbat, st):     # only the batches due this frame
			if _b_band[b] != band or _b_count[b] == 0 or (_b_asset[b] as Asset).is_mount:
				continue
			var base := _b_base[b]
			var owners := _owner.slice(base, base + _b_count[b])
			for ow in owners:
				var h := ow >> 1
				if _stamp[h] != _frame and _sol[h] != null and _lst[h] != L_FROZEN:
					_update(h)
	_phase += 1
	var frozen := _l_frozen.duplicate()
	var fs := maxi(1, frozen_stride)
	for i in range(_fphase % fs, frozen.size(), fs):
		var h := frozen[i]
		if _stamp[h] != _frame and _sol[h] != null:
			_update(h)
	_fphase += 1
	# NEAR budget: shrink the near radius while too many soldiers are close (dense close-ups), grow back slowly.
	var nn := _l_near.size()
	if nn > near_budget:
		_near_eff = maxf(near_min, _near_eff - 0.75)
	elif nn < near_budget * 3 / 4:
		_near_eff += 0.1
	_near_eff = minf(_near_eff, near_dist)
	var t_up := Time.get_ticks_usec()
	_upload()
	_upload_us = lerpf(_upload_us, float(Time.get_ticks_usec() - t_up), 0.05)
	if _dbg_cam > 0.0:
		_debug_camera()
	if _rt_at >= 0.0 and Game.time >= _rt_at:
		_rt_at = -1.0
		Game.time_scale = 1.0
	if _cwab != "":
		_crowd_ab(_delta)
	var us := float(Time.get_ticks_usec() - t_start)
	_cab.us = us
	_cpu_us = lerpf(_cpu_us, us, 0.05)
	_cpu_peak = maxf(_cpu_peak * 0.995, us)
	# CPU budget: coarser MID/FAR refresh when over (slow or busy CPU), finer again with headroom.
	_adapt_t += 1
	if _adapt_t >= 30:
		_adapt_t = 0
		if _cpu_us > cpu_budget_ms * 1000.0 and _adapt < 4:
			_adapt += 1
		elif _cpu_us < cpu_budget_ms * 550.0 and _adapt > 1:
			_adapt -= 1
	if _bench:
		_bench_acc += _delta
		if _bench_acc >= 2.0:
			_bench_acc = 0.0
			var st := stats()
			print("CROWDBENCH cpu_ms=%.3f peak=%.2f soldiers=%d instances=%d batches=%d near=%d mid=%d far=%d frozen=%d updates=%d near_r=%.1f stagger_x%d upload_ms=%.2f" % [
				st.cpu_ms, st.cpu_peak_ms, st.soldiers, st.instances, st.batches,
				st.near, st.mid, st.far, _l_frozen.size(), st.updates, _near_eff, _adapt, _upload_us / 1000.0])


## Dev in-process A/B (`--crowd-wab tiles[=A[/B]]` or `farshadow[=DIST]`): flips the feature every 2 s
## and averages viewport GPU ms and shadow-pass primitives per state (a shared GPU skews both alike).
func _crowd_ab(delta: float) -> void:
	var vp := get_viewport().get_viewport_rid()
	RenderingServer.viewport_set_measure_render_time(vp, true)
	var on: bool = _cab.on
	_cab.skip = int(_cab.skip) - 1
	if int(_cab.skip) < 0:
		var acc: Array = _cab.acc
		acc[0 if on else 1] += Vector4(RenderingServer.viewport_get_measured_render_time_gpu(vp),
			RenderingServer.viewport_get_render_info(vp, RenderingServer.VIEWPORT_RENDER_INFO_TYPE_SHADOW,
				RenderingServer.VIEWPORT_RENDER_INFO_PRIMITIVES_IN_FRAME) / 1e6, 1.0, float(_cab.us) / 1000.0)
	_cab.t = float(_cab.t) + delta
	if float(_cab.t) < 2.0:
		return
	_cab.t = 0.0
	_cab.on = not on
	_cab.skip = 8
	_cab.n = int(_cab.n) + 1
	_crowd_ab_apply(_cab.on)
	if int(_cab.n) % 10 == 0:
		var a: Vector4 = _cab.acc[0]
		var b: Vector4 = _cab.acc[1]
		print("CWAB %s on: gpu %.2f ms, shadow %.1fM prims, crowd cpu %.2f ms | off: gpu %.2f ms, shadow %.1fM prims, crowd cpu %.2f ms (frames %d/%d)" % [
			_cwab, a.x / maxf(1.0, a.z), a.y / maxf(1.0, a.z), a.w / maxf(1.0, a.z),
			b.x / maxf(1.0, b.z), b.y / maxf(1.0, b.z), b.w / maxf(1.0, b.z), int(a.z), int(b.z)])


func _crowd_ab_apply(on: bool) -> void:
	var kv := _cwab.split("=")
	match kv[0]:
		"tiles":   # tiles=A[/B]: tile size A vs B (default 0 = untiled)
			var ab := (kv[1] if kv.size() > 1 else "64").split("/")
			_set_tiles(float(ab[0]) if on else (float(ab[1]) if ab.size() > 1 else 0.0))
		"farshadow":
			far_shadow_dist = (float(kv[1]) if kv.size() > 1 else 200.0) if on else 0.0


func _refresh_camera() -> void:
	var cam := get_viewport().get_camera_3d() if is_inside_tree() else null
	if cam:
		_cam = cam.global_position
	if _near_eff < 0.0:
		_near_eff = near_dist
	var hy := minf(hysteresis, _near_eff * 0.5)
	_n_in2 = (_near_eff - hy) * (_near_eff - hy)
	_n_out2 = (_near_eff + hy) * (_near_eff + hy)
	_m_in2 = (mid_dist - hy) * (mid_dist - hy)
	_m_out2 = (mid_dist + hy) * (mid_dist + hy)


func _upload() -> void:
	var near_box := _band_aabb(NEAR)
	var mid_box := _band_aabb(MID)
	for b in _b_mm.size():
		var mm := _b_mm[b]
		var band := _b_band[b]
		var proxy := _b_proxy[b]
		if _b_tile[b] >= 0:
			if _b_boxd[b] != 0:
				_b_boxd[b] = 0
				mm.custom_aabb = _b_box[b]
				if proxy:
					proxy.custom_aabb = mm.custom_aabb
			if _b_count[b] > 0 and (far_shadow_dist > 0.0 or _b_shad[b] == 0):
				_tile_shadow(b)
		elif band != FAR:
			mm.custom_aabb = near_box if band == NEAR else mid_box
			if proxy:
				proxy.custom_aabb = mm.custom_aabb
		var count := _b_count[b]
		if _b_dirty[b] != 0:
			_b_dirty[b] = 0
			var base := _b_base[b] * STRIDE
			var data := _stage.slice(base, base + _b_cap[b] * STRIDE)
			RenderingServer.multimesh_set_buffer(mm.get_rid(), data)
			if mm.visible_instance_count != count:
				mm.visible_instance_count = count
			if proxy:
				RenderingServer.multimesh_set_buffer(proxy.get_rid(), data)
				if proxy.visible_instance_count != count:
					proxy.visible_instance_count = count
		var show := 1 if count > 0 else 0
		if _b_shown[b] != show:
			_b_shown[b] = show
			_b_mmi[b].visible = show == 1


## Shadow casting of a tiled batch: off when the whole tile lies beyond far_shadow_dist.
func _tile_shadow(b: int) -> void:
	var on := 1
	if far_shadow_dist > 0.0:
		var bx: AABB = _b_box[b]
		var dx := maxf(maxf(bx.position.x - _cam.x, _cam.x - bx.end.x), 0.0)
		var dz := maxf(maxf(bx.position.z - _cam.z, _cam.z - bx.end.z), 0.0)
		on = 1 if dx * dx + dz * dz < far_shadow_dist * far_shadow_dist else 0
	if _b_shad[b] == on:
		return
	_b_shad[b] = on
	if _b_band[b] == FAR and far_shadows:
		_b_mmi[b].cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if on == 1 else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	elif _b_pmi[b]:
		_b_pmi[b].visible = on == 1


## Rewrite one soldier's instance data (and its mount's).
func _update(h: int) -> void:
	var s: Soldier = _sol[h]
	_stamp[h] = _frame
	_updates += 1
	var now := Game.time
	var p := s.pos
	var alive := s.alive
	# distance band + update list
	var band := _band[h]
	var nb := _band_for(p, band)
	if nb != band:
		_set_band(h, nb)
	if _tile[h] >= 0:
		var si := h * 6
		if p.x < _sr[si] or p.x > _sr[si + 1] or p.z < _sr[si + 2] or p.z > _sr[si + 3] \
				or p.y < _sr[si + 4] or p.y > _sr[si + 5]:
			_tile_check(h, p)
	var want := nb
	if not alive and now - s.death_time > settle_time:
		want = L_FROZEN
	if _lst[h] != want:
		_list_remove(h)
		_list_add(h, want)
	# body clip state: cross-fades, foot-phase sync, speed changes that keep the phase
	var anim := s.anim
	var t0 := s.anim_t0
	var spd := s.anim_speed
	var mounted := _mb[h] >= 0
	if anim != _anim[h] or (t0 != _t0[h] and not _is_rebase(h, t0, spd, now)):
		_start_clip(h, s, anim, t0, spd, mounted)
	elif spd != _spd[h] or t0 != _t0[h]:
		_t0[h] = t0
		_spd[h] = spd
		_rebase(h, now, maxf(spd, 0.02), mounted)
	elif mounted and _espd[h] != maxf(spd, 0.02):
		_rebase(h, now, maxf(spd, 0.02), true)     # deferred while a rider's cross-fade ran
	if mounted:
		var manim := s.mount_anim
		var mt0 := s.mount_anim_t0
		var mspd := s.mount_anim_speed
		if manim != _manim[h] or mt0 != _mt0[h]:
			var ma: Asset = _b_asset[_mb[h]]
			var mcid := ma.clip_id(manim)
			var mold := _mcid[h]
			if mold < 0:
				_mpb[h] = mcid | (mcid << 5) | NO_BLEND
				_mpt[h] = 0.0
			else:
				_mpt[h] = maxf((mt0 - _met0[h]) * _mespd[h], 0.0)
				var bi := _blend_index(ma.clip_names[mold], manim, true)
				_mpb[h] = mcid | (mold << 5) | (bi << 11) | (clampi(int(_mespd[h] * 256.0), 0, 1023) << 14)
			_mcid[h] = mcid
			_manim[h] = manim
			_mt0[h] = mt0
			_mspd[h] = mspd
			_met0[h] = mt0
			_mespd[h] = maxf(mspd, 0.02)
		elif mspd != _mspd[h] or _mespd[h] != maxf(mspd, 0.02):
			var ns := maxf(mspd, 0.02)
			_mspd[h] = mspd
			# rebase the phase only once the gait cross-fade is over (rebasing restarts it)
			if (_mpb[h] & NO_BLEND) != 0 or now - _met0[h] > _BLEND_DUR[(_mpb[h] >> 11) & 7]:
				_met0[h] = now - (now - _met0[h]) * _mespd[h] / ns
				_mespd[h] = ns
				_mpb[h] = _mpb[h] | NO_BLEND
	# packed flags
	var blood := int(clampf(s.blood, 0.0, 1.0) * 127.0)
	var common := (_hl[h] << 3) | ((0 if alive else 1) << 15) | ((0 if s.visible else 1) << 16) | ((h & 15) << 20)
	var pa := common | (s.gore & 7) | (blood << 7)
	if mounted:
		pa |= 16384 | (_mt[h] << 17) | ((s.uid & 1) << 19)
	# velocity from the last write (shader extrapolates between staggered updates)
	var o := (_b_base[_hb[h]] + _hs[h]) * STRIDE
	var vx := 0.0
	var vz := 0.0
	var dtw := now - _stage[o + 6]
	if alive and dtw > 0.0005 and dtw < 0.5 and _stage[o + 7] < 65536.0:
		vx = (p.x - _stage[o]) / dtw
		vz = (p.z - _stage[o + 2]) / dtw
		if vx * vx + vz * vz > 900.0:
			vx = 0.0
			vz = 0.0
	var tint := s.tint
	var yenc := _display_yaw(h, s, now, alive, mounted, nb)
	_stage[o] = p.x
	_stage[o + 1] = p.y
	_stage[o + 2] = p.z
	_stage[o + 3] = yenc
	_stage[o + 4] = vx
	_stage[o + 5] = vz
	_stage[o + 6] = now
	_stage[o + 7] = pa
	_stage[o + 8] = _et0[h]
	_stage[o + 9] = _espd[h]
	_stage[o + 10] = _pt[h]
	_stage[o + 11] = _pb[h]
	_stage[o + 12] = tint.r
	_stage[o + 13] = tint.g
	_stage[o + 14] = tint.b
	_stage[o + 15] = tint.a
	if mounted:
		_stage[o + 16] = _met0[h]
		_stage[o + 17] = _mespd[h]
		_stage[o + 18] = _mpt[h]
		_stage[o + 19] = _mpb[h]
		var mo := (_b_base[_mb[h]] + _ms[h]) * STRIDE
		_stage[mo] = p.x
		_stage[mo + 1] = p.y
		_stage[mo + 2] = p.z
		_stage[mo + 3] = yenc
		_stage[mo + 4] = vx
		_stage[mo + 5] = vz
		_stage[mo + 6] = now
		_stage[mo + 7] = common | ((blood >> 1) << 7)
		_stage[mo + 8] = _met0[h]
		_stage[mo + 9] = _mespd[h]
		_stage[mo + 10] = _mpt[h]
		_stage[mo + 11] = _mpb[h]
		_stage[mo + 12] = 1.0
		_stage[mo + 13] = 1.0
		_stage[mo + 14] = 1.0
		_stage[mo + 15] = 1.0
		_b_dirty[_mb[h]] = 1
	else:
		_stage[o + 16] = _ofs[h]
	_b_dirty[_hb[h]] = 1


## A soldier left its cached safe region: change tile (hysteresis), grow the tile bounds near their
## edges (walls, towers, lances), then cache the region where neither is due (one cheap test per update).
func _tile_check(h: int, p: Vector3) -> void:
	var nt := _tile_of(p, _tile[h])
	if nt != _tile[h]:
		_tile[h] = nt
		_move_instance(h, false, _batch(_b_asset[_hb[h]], _band[h], nt))
		if _mb[h] >= 0:
			_move_instance(h, true, _batch(_b_asset[_mb[h]], _band[h], nt))
	var x0 := -map_half + float(nt % _ntile) * tile_size
	var z0 := -map_half + float(nt / _ntile) * tile_size
	var r := PackedFloat32Array([x0 - TILE_HYST, x0 + tile_size + TILE_HYST, z0 - TILE_HYST, z0 + tile_size + TILE_HYST, -INF, INF])
	for b in [_hb[h], _mb[h]]:
		if b < 0:
			continue
		var bx: AABB = _b_box[b]
		if p.y < bx.position.y + 1.0 or p.y > bx.end.y - 6.0 or p.x < bx.position.x + 2.0 or p.x > bx.end.x - 2.0 \
				or p.z < bx.position.z + 2.0 or p.z > bx.end.z - 2.0:
			_grow_tile_box(b, p)
			bx = _b_box[b]
		r[0] = maxf(r[0], bx.position.x + 2.0)
		r[1] = minf(r[1], bx.end.x - 2.0)
		r[2] = maxf(r[2], bx.position.z + 2.0)
		r[3] = minf(r[3], bx.end.z - 2.0)
		r[4] = maxf(r[4], bx.position.y + 1.0)
		r[5] = minf(r[5], bx.end.y - 6.0)
	var si := h * 6
	for i in 6:
		_sr[si + i] = r[i]


func _grow_tile_box(b: int, p: Vector3) -> void:
	var bx: AABB = _b_box[b]
	bx = bx.merge(AABB(p - Vector3(TILE_PAD, 4.0, TILE_PAD), Vector3(TILE_PAD * 2.0, 12.0, TILE_PAD * 2.0)))
	_b_box[b] = bx
	_b_boxd[b] = 1


## True when a changed anim_t0 on the same clip only re-times it (the sim rebases t0 when it
## changes a loop's speed so the phase carries on): not a new start, so no cross-fade restart.
func _is_rebase(h: int, t0: float, spd: float, now: float) -> bool:
	if _cid[h] < 0 or t0 > now:
		return false
	var a: Asset = _b_asset[_hb[h]]
	if (a.clip_flags(_cid[h]) & Asset.CF_LOOP) == 0:
		return false
	var L: float = maxf(a.lengths[_cid[h]], 0.05)
	# compare the sim's own phase before and after (the display adds its sync / desync offset on top)
	var lo := (now - _t0[h]) * maxf(_spd[h], 0.02)
	var ln := (now - t0) * maxf(spd, 0.02)
	var d := fposmod(ln - lo + L * 0.5, L) - L * 0.5
	return absf(d) < 0.06


## Keep the current clip's phase while its speed changes. Foot soldiers fold it into the offset
## (the cross-fade keeps running); riders re-time t0 once their cross-fade is over.
func _rebase(h: int, now: float, ns: float, mounted: bool) -> void:
	if not mounted:
		if now >= _et0[h]:
			var lt := _ofs[h] + (now - _et0[h]) * _espd[h]
			_ofs[h] = lt - (now - _et0[h]) * ns
		_espd[h] = ns
		return
	if (_pb[h] & NO_BLEND) == 0 and now - _et0[h] < _BLEND_DUR[(_pb[h] >> 11) & 7]:
		return
	if now >= _et0[h]:
		_et0[h] = now - (now - _et0[h]) * _espd[h] / ns
		_pb[h] = _pb[h] | NO_BLEND
	_espd[h] = ns


## A new clip (or a restart): the old one keeps running underneath while the new one fades in.
func _start_clip(h: int, s: Soldier, anim: StringName, t0: float, spd: float, mounted: bool) -> void:
	var a: Asset = _b_asset[_hb[h]]
	var cid := a.clip_id(anim)
	if anim == &"Idle" and (s.uid & 1) == 1 and a.present.has(&"Idle2"):
		cid = a.clip_id(&"Idle2")      # every other man idles differently
	var old := _cid[h]
	var ns := maxf(spd, 0.02)
	var ofs := 0.0
	if old < 0:
		_pb[h] = cid | (cid << 5) | NO_BLEND
		_pt[h] = 0.0
	else:
		var lt_old := maxf(_ofs[h] + (t0 - _et0[h]) * _espd[h], 0.0)
		_pt[h] = lt_old
		var bi := _blend_index(_anim[h], anim, mounted)
		if old == cid and _anim[h] == anim:
			bi = 0
		_pb[h] = cid | (old << 5) | (bi << 11) | (clampi(int(_espd[h] * 256.0), 0, 1023) << 14)
		# Walk <-> Run: start the new loop at the same point of the stride
		if not mounted and old != cid:
			var so := a.sync_phase(old)
			var sn := a.sync_phase(cid)
			if so >= 0.0 and sn >= 0.0:
				var lo: float = maxf(a.lengths[old], 0.05)
				var ln: float = maxf(a.lengths[cid], 0.05)
				ofs = fposmod(fposmod(lt_old / lo, 1.0) - so + sn, 1.0) * ln
	if ofs == 0.0 and not mounted and _CLASS.get(anim, 6) == 1 and cid >= 0 and (int(a.table[cid].z) & 1) != 0:
		# standing loops (idle, guard, brace...): each man at his own point of the breath / weight shift
		ofs = fposmod(float(s.uid) * 0.618034, 1.0) * maxf(a.lengths[cid], 0.05)
	_cid[h] = cid
	_anim[h] = anim
	_t0[h] = t0
	_spd[h] = spd
	_et0[h] = t0
	_espd[h] = ns
	_ofs[h] = ofs


func _blend_index(from: StringName, to: StringName, mounted: bool) -> int:
	var cf: int = _CLASS.get(from, 6)
	var ct: int = _CLASS.get(to, 6)
	match ct:
		5: return 1                  # death: fast, the blow is sudden
		4: return 0                  # flinch
		3: return 1                  # guard / parry snaps up
		2: return 3 if cf == 0 else 1
		0:
			if cf == 0:
				return 4             # walk <-> run (phase-matched)
			return 5
		1:
			if cf == 1:
				return 6             # idle <-> guard: weapon raised or lowered calmly
			if cf == 2 or cf == 3 or cf == 4:
				return 4             # recover to the guard
			return 5
	return 2 if mounted else 3


## Display yaw: follows the sim yaw with an exponential ease (no snaps on turn starts/stops) and is
## extrapolated by the shader between staggered writes with the exact rate that lands on the
## curve at the next write. Returns yaw + 8 * round(rate * 24) for the instance record.
func _display_yaw(h: int, s: Soldier, now: float, alive: bool, mounted: bool, band: int) -> float:
	var tgt := s.yaw
	var rate := 0.0
	var cur := tgt
	if alive and _dyt[h] >= 0.0:
		cur = _dyaw[h] + _drate[h] * clampf(now - _dyt[h], 0.0, 0.35)
		var err := wrapf(tgt - cur, -PI, PI)
		if absf(err) > 2.7:
			cur = tgt
		else:
			var frames := 1
			if band == MID:
				frames = maxi(1, mid_stagger * _adapt)
			elif band == FAR:
				frames = maxi(1, far_stagger * _adapt)
			var iv := _gdt * frames
			if iv > 0.0001:
				var mr := turn_max * (0.45 if mounted else 1.0)
				rate = clampf(err * (1.0 - exp(-turn_k * iv)) / iv, -mr, mr)
	cur = wrapf(cur, -PI, PI)
	_dyaw[h] = cur
	_drate[h] = rate
	_dyt[h] = now
	return cur + 8.0 * float(clampi(roundi(rate * 24.0), -127, 127))


## Rendered yaw of a soldier right now (bone_world, cameras).
func display_yaw(s: Soldier) -> float:
	var h := s.render_handle
	if h < 0 or h >= _sol.size() or _sol[h] != s or _dyt[h] < 0.0:
		return s.yaw
	var q := float(clampi(roundi(_drate[h] * 24.0), -127, 127)) / 24.0
	return _dyaw[h] + q * clampf(Game.time - _dyt[h], 0.0, 0.35)


## The parry clip a defender of this model uses against a blow (Block when the rig lacks it).
func parry_clip(model: StringName, strike: StringName) -> StringName:
	var c: StringName = PARRY_FOR.get(strike, &"Block")
	var a: Asset = _assets.get(model)
	if a and a.present.has(c):
		return c
	return &"Block"


# ==============================================================================
# Contract API
# ==============================================================================
func clip_length(model: StringName, clip: StringName) -> float:
	var a: Asset = _assets.get(model)
	if a == null and _started and Defs.MODELS.has(model):
		a = _body_asset(model)
	if a and a.clip_ids.has(clip):
		return a.lengths[a.clip_ids[clip]]
	var md: Dictionary = _man_units.get("models", {}).get(String(model), {}).get("clips", {}).get(String(clip), {})
	if md.has("length"):
		return float(md.length)
	return super.clip_length(model, clip)


func mount_clip_length(mount: StringName, clip: StringName) -> float:
	var a: Asset = _mounts.get(mount)
	if a and a.clip_ids.has(clip):
		return a.lengths[a.clip_ids[clip]]
	var md: Dictionary = _man_animals.get(String(mount), {}).get("clips", {}).get(String(clip), {})
	if md.has("length"):
		return float(md.length)
	return super.mount_clip_length(mount, clip)


## World position of a bone at the soldier's current (rendered) animation time.
func bone_world(s: Soldier, bone: StringName) -> Vector3:
	var h := s.render_handle
	if h < 0 or h >= _sol.size() or _sol[h] != s or _cid[h] < 0:
		return super.bone_world(s, bone)
	var a: Asset = _b_asset[_hb[h]]
	var bi: int = a.bind_of.get(bone, -1)
	if bi < 0:
		return super.bone_world(s, bone)
	var now := Game.time
	var cid := _cid[h]
	var rel := now - _et0[h]
	var since := maxf(rel, 0.0)
	var m := a.bind_matrix(bi, a.frame_of(cid, (_ofs[h] if _mb[h] < 0 else 0.0) + since * _espd[h]))
	var pk := _pb[h]
	if (pk & NO_BLEND) == 0:
		# same cross-fade as the shader (previous clip still running underneath)
		var bw := smoothstep(0.0, 1.0, rel / float(_BLEND_DUR[(pk >> 11) & 7]))
		if bw < 1.0:
			var pm := a.bind_matrix(bi, a.frame_of((pk >> 5) & 31, _pt[h] + rel * float((pk >> 14) & 1023) / 256.0))
			m = Transform3D(Basis(pm.basis.x.lerp(m.basis.x, bw), pm.basis.y.lerp(m.basis.y, bw), pm.basis.z.lerp(m.basis.z, bw)),
					pm.origin.lerp(m.origin, bw))
	var p: Vector3 = m * a.joint_rest[bi]
	if (a.clip_flags(cid) & Asset.CF_PROC_DEATH) != 0:
		var k := smoothstep(0.0, 1.0, since * _espd[h] / 0.9)
		k = k * k * (2.0 - k)
		var ang := -1.48 * k
		p = Vector3(p.x, cos(ang) * p.y - sin(ang) * p.z, sin(ang) * p.y + cos(ang) * p.z)
		p.y += 0.14 * k
	if _mb[h] >= 0:
		var seat: Vector4 = (_seat.get(a.key, PackedVector4Array()) as PackedVector4Array)[_mt[h]] if _seat.has(a.key) else Vector4(0, 0.8, 0, 0)
		if s.alive:
			var ma: Asset = _b_asset[_mb[h]]
			var ms := ma.bind_matrix(int(seat.w), ma.frame_of(_mcid[h], maxf(now - _met0[h], 0.0) * _mespd[h]))
			p = ms * (p + Vector3(seat.x, seat.y, seat.z))
		else:
			var k := clampf(since / 0.55, 0.0, 1.0)
			var side := 1.0 if (s.uid & 1) != 0 else -1.0
			p += Vector3(side * 1.05 * smoothstep(0.0, 1.0, k), seat.y * (1.0 - k * k), seat.z * (1.0 - k))
	return s.pos + Basis(Vector3.UP, display_yaw(s)) * p


func make_skinned(model: StringName) -> Node3D:
	var n := super.make_skinned(model)
	_setup_loops(n, false)
	return n


func make_mount(mount: StringName) -> Node3D:
	var n := super.make_mount(mount)
	_setup_loops(n, true)
	return n


func _setup_loops(n: Node, mount: bool) -> void:
	for ap: AnimationPlayer in n.find_children("*", "AnimationPlayer", true, false):
		for a in ap.get_animation_list():
			var an := ap.get_animation(a)
			var sn := StringName(a)
			var loop := (sn != &"Death" and sn != &"Rear") if mount else not (sn in Defs.ONE_SHOT_CLIPS)
			an.loop_mode = Animation.LOOP_LINEAR if loop else Animation.LOOP_NONE


func set_regiment_highlight(r: Regiment, color: Color) -> void:
	if r == null:
		return
	var idx := 0
	if color.a > 0.001:
		var v := Vector4(color.r, color.g, color.b, color.a)
		idx = -1
		for i in range(1, 16):
			if _palette[i] == v:
				idx = i
				break
		if idx < 0:
			for i in range(1, 16):
				if _palette[i].w <= 0.0 or not (i in _reg_hl.values()):
					idx = i
					break
		if idx < 0:
			idx = 15
		if _palette[idx] != v:
			_palette[idx] = v
			for m in _materials:
				m.set_shader_parameter(&"hl_palette", _palette)
		_reg_hl[r] = idx
	else:
		_reg_hl.erase(r)
	for s in r.soldiers:
		var h := s.render_handle
		if h >= 0 and h < _sol.size() and _sol[h] == s:
			_hl[h] = idx
			_force.append(h)


func stats() -> Dictionary:
	var visible_batches := 0
	var instances := 0
	var by_band := [0, 0, 0]
	for b in _b_mm.size():
		if _b_count[b] > 0:
			visible_batches += 1
			instances += _b_count[b]
			by_band[_b_band[b]] += _b_count[b]
	return {"instances": instances, "soldiers": _sol.size() - _free.size(), "batches": visible_batches,
		"near": by_band[0], "mid": by_band[1], "far": by_band[2],
		"lists": [_l_near.size(), _l_mid.size(), _l_far.size(), _l_frozen.size()],
		"near_radius": _near_eff, "stagger_x": _adapt, "cpu_ms": _cpu_us / 1000.0, "cpu_peak_ms": _cpu_peak / 1000.0, "updates": _updates,
		"bodies": _assets.size(), "mounts": _mounts.size(), "load_ms": _load_ms}


# ==============================================================================
# Dev: `--cam px,py,pz,tx,ty,tz --crowd-cam DIST` keeps the (fixed) camera DIST m from the living soldier
# nearest the --cam target, on the same heading. For close-up screenshots on any terrain.
# ==============================================================================
func _debug_camera() -> void:
	var cam := get_viewport().get_camera_3d()
	if cam == null:
		return
	var v := Game.arg("cam").split_floats(",")
	if v.size() < 6:
		return
	var tgt := Vector3(v[3], v[4], v[5])
	var from := Vector3(v[0], v[1], v[2])
	_dbg_pick -= get_process_delta_time()
	if _dbg_pick <= 0.0 or _dbg_target == null or not _dbg_target.alive:
		_dbg_pick = float(Game.arg("crowd-cam-hold", "3"))
		var best := INF
		var fight := Game.flag("crowd-cam-fight")   # prefer soldiers in melee (Guard / strikes / Block)
		for s: Soldier in _sol:
			if s != null and s.alive and s.visible:
				var d := Vector2(s.pos.x - tgt.x, s.pos.z - tgt.z).length_squared()
				if fight and (s.anim == &"Guard" or s.anim == &"Block" or s.anim in Defs.STRIKE_CLIPS):
					d *= 0.01
				if d < best:
					best = d
					_dbg_target = s
	if _dbg_target == null:
		return
	var dir := Vector3(from.x - tgt.x, 0, from.z - tgt.z)
	dir = dir.normalized() if dir.length() > 0.01 else Vector3(0, 0, -1)
	var p := _dbg_target.pos
	cam.global_position = p + dir * _dbg_cam + Vector3.UP * (1.0 + _dbg_cam * 0.35)
	cam.look_at(p + Vector3.UP * 1.1)
