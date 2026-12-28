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
var blend_time := 0.15
var mid_shadows := true        ## MID band casts shadows (through the low-poly proxy)
var far_shadows := true        ## FAR band casts shadows (low mesh)
var preload_models := true     ## bake every model of the cultures in play during start()
var map_half := 800.0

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
var _batch_of := {}                 ## "key:band" -> batch id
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


# ==============================================================================
# Lifecycle
# ==============================================================================
func start() -> void:
	process_priority = 10
	name = "Crowd"
	_bench = Game.flag("bench")
	if Game.args.has("crowd-cam") and Game.args.has("cam"):
		_dbg_cam = maxf(1.0, float(Game.arg("crowd-cam", "4")))
	Game.soldier_spawned.connect(register)
	Game.soldier_removed.connect(unregister)
	Game.soldier_died.connect(_on_died)
	Game.embodied_changed.connect(_on_embodied)
	if Game.setup:
		map_half = Game.setup.map_size * 0.5
	_palette.resize(16)
	_mount_clips.resize(32)
	_read_manifests()
	var t0 := Time.get_ticks_msec()
	_build_mounts()
	if preload_models:
		await _preload_bodies()
	_load_ms = Time.get_ticks_msec() - t0
	print("CROWD ready: %d bodies, %d mounts in %d ms" % [_assets.size(), _mounts.size(), _load_ms])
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
		for m in [d.get("model", &""), d.get("leader_model", &"")] + d.get("alt_models", []):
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
	var models := _wanted_models()
	for m in models:
		var p := Defs.model_path(m)
		if ResourceLoader.exists(p):
			ResourceLoader.load_threaded_request(p, "PackedScene", true)
	var done := 0
	for m in models:
		_body_asset(m)
		done += 1
		Game.loading_progress.emit("Mustering the hosts (%s)" % m, 0.6 + 0.2 * done / maxf(1.0, models.size()))
		await get_tree().process_frame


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
	_mount_atlas = ImageTexture.create_from_image(Image.create_from_data(width, rows, false, Image.FORMAT_RGBAF, data.to_byte_array()))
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
	_stamp[h] = -1
	_hl[h] = _reg_hl.get(s.regiment, 0) if s.regiment else 0
	var band := _band_for(s.pos, FAR)
	_band[h] = band
	_hb[h] = _batch(a, band)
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
			_mb[h] = _batch(ma, band)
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
	_hb.resize(n); _hs.resize(n); _mb.resize(n); _ms.resize(n); _mt.resize(n); _band.resize(n)
	_lst.resize(n); _lpos.resize(n); _stamp.resize(n); _hl.resize(n); _cid.resize(n); _pb.resize(n)
	_mcid.resize(n); _mpb.resize(n); _pt.resize(n); _mpt.resize(n)
	_t0.resize(n); _spd.resize(n); _et0.resize(n); _espd.resize(n)
	_mt0.resize(n); _mspd.resize(n); _met0.resize(n); _mespd.resize(n)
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
func _batch(a: Asset, band: int) -> int:
	var k := "%s:%d:%d" % [a.key, int(a.is_mount), band]
	var b: int = _batch_of.get(k, -1)
	if b >= 0:
		return b
	b = _b_mm.size()
	var cap := 64
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_colors = true
	mm.use_custom_data = true
	mm.mesh = a.mesh_near if band == NEAR else (a.mesh_far if band == MID else a.mesh_low)
	mm.instance_count = cap
	mm.visible_instance_count = 0
	mm.custom_aabb = _band_aabb(band)
	var mmi := MultiMeshInstance3D.new()
	mmi.name = "%s_%s" % [a.key, ["near", "mid", "far"][band]]
	mmi.multimesh = mm
	mmi.layers = 2
	mmi.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
	var shadows := band == FAR and far_shadows
	mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if shadows else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mmi.visible = false
	add_child(mmi)
	var proxy: MultiMesh = null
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
		var pmi := MultiMeshInstance3D.new()
		pmi.name = mmi.name + "_shadow"
		pmi.multimesh = proxy
		pmi.layers = 2
		pmi.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
		pmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY
		mmi.add_child(pmi)
	_b_proxy.append(proxy)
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
	_move_instance(h, false, _batch(_b_asset[_hb[h]], band))
	if _mb[h] >= 0:
		_move_instance(h, true, _batch(_b_asset[_mb[h]], band))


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
	var mid := _l_mid.duplicate()
	var ms := maxi(1, mid_stagger * _adapt)
	for i in range(_phase % ms, mid.size(), ms):
		var h := mid[i]
		if _stamp[h] != _frame and _sol[h] != null:
			_update(h)
	var far := _l_far.duplicate()
	var fst := maxi(1, far_stagger * _adapt)
	for i in range(_phase % fst, far.size(), fst):
		var h := far[i]
		if _stamp[h] != _frame and _sol[h] != null:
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
	var us := float(Time.get_ticks_usec() - t_start)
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
		if band != FAR:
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
	var want := nb
	if not alive and now - s.death_time > settle_time:
		want = L_FROZEN
	if _lst[h] != want:
		_list_remove(h)
		_list_add(h, want)
	# body clip state (cross-fade + phase-continuous speed changes)
	var anim := s.anim
	var t0 := s.anim_t0
	var spd := s.anim_speed
	if anim != _anim[h] or t0 != _t0[h]:
		var a: Asset = _b_asset[_hb[h]]
		var cid := a.clip_id(anim)
		var old := _cid[h]
		if old < 0:
			_pb[h] = cid | (cid << 5) | NO_BLEND
			_pt[h] = 0.0
		else:
			_pt[h] = maxf((t0 - _et0[h]) * _espd[h], 0.0)
			_pb[h] = cid | (old << 5)
		_cid[h] = cid
		_anim[h] = anim
		_t0[h] = t0
		_spd[h] = spd
		_et0[h] = t0
		_espd[h] = maxf(spd, 0.02)
	elif spd != _spd[h]:
		var ns := maxf(spd, 0.02)
		_et0[h] = now - (now - _et0[h]) * _espd[h] / ns
		_espd[h] = ns
		_spd[h] = spd
		_pb[h] = _pb[h] | NO_BLEND
	var mounted := _mb[h] >= 0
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
				_mpb[h] = mcid | (mold << 5)
			_mcid[h] = mcid
			_manim[h] = manim
			_mt0[h] = mt0
			_mspd[h] = mspd
			_met0[h] = mt0
			_mespd[h] = maxf(mspd, 0.02)
		elif mspd != _mspd[h]:
			var ns := maxf(mspd, 0.02)
			_met0[h] = now - (now - _met0[h]) * _mespd[h] / ns
			_mespd[h] = ns
			_mspd[h] = mspd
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
	_stage[o] = p.x
	_stage[o + 1] = p.y
	_stage[o + 2] = p.z
	_stage[o + 3] = s.yaw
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
		_stage[mo + 3] = s.yaw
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
	_b_dirty[_hb[h]] = 1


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
	var since := maxf(now - _et0[h], 0.0)
	var m := a.bind_matrix(bi, a.frame_of(cid, since * _espd[h]))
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
	return s.pos + Basis(Vector3.UP, s.yaw) * p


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
		_dbg_pick = 3.0
		var best := INF
		for s: Soldier in _sol:
			if s != null and s.alive and s.visible:
				var d := Vector2(s.pos.x - tgt.x, s.pos.z - tgt.z).length_squared()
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
