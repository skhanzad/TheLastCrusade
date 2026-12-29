extends Node3D
## Fires and smoke. Every fire feeds the shared FLAMES / SMOKE / EMBERS channels (no nodes
## per fire). Building fires spread flames over the attached node's bounds and raise a huge
## dark smoke column (visible from a kilometre); ground fires (naphtha) burn in a disc;
## smoke-only sources (smoulder, wisps, chimneys) use the same machinery.
## The nearest `max_lights` fires get a flickering OmniLight3D (2 with shadows), and the
## nearest `max_fog` big fires get a volumetric FogVolume column when volumetric fog is on.
## Flipbook flame cards (shaders/fire_card, one MultiMesh for every fire) are anchored where
## the fire really burns: big timber flames on each roof hotspot, flames licking out of the
## upper windows / hoardings once a building is well alight, pools of flame on burning ground,
## a small flame on small fires. The FLAMES particles add the loose licks and tongues on top.
## Heat haze (shaders/heat_haze) shimmers above the few biggest fires near the camera.

const P := preload("res://fx/particles.gd")
## flame-card kinds of shaders/fire_card (fx.gd CARD_*)
const K_GRASS := 0
const K_BIG := 1
const K_SMALL := 2
const FOG_SHADER := preload("res://fx/shaders/smoke_fog.gdshader")

var fx: Node3D
var rng := RandomNumberGenerator.new()
var max_fires := 200
var max_lights := 8
var shadow_lights := 2
var max_fog := 2

var _fires := {}                ## id -> Dictionary
var _next := 1
var _lights: Array[OmniLight3D] = []
## far fires: 2 big warm lights over the biggest burning clusters beyond ~200 m (a burning town
## lights its walls and smoke from across the map); the 8 detailed lights cover near fires
var _far_lights: Array[OmniLight3D] = []
var _far_e := [0.0, 0.0]
var _light_owner: Array[int] = []
var _fogs: Array[FogVolume] = []
var _fog_owner: Array[int] = []
var _assign_t := 0.0
var _fog_noise: Texture3D
var _surf_cache := {}           ## model key -> {roof, wall, wall_n} local surface samples
var _surf_jobs := {}            ## model key -> worker job (see _surface_points)
var _surf_tasks := {}           ## model key -> WorkerThreadPool task id
# anchored flipbook flame cards
const CARD_STRIDE := 16
const MAX_CARDS := 192
var _cards_mm: MultiMesh
var _cards_buf := PackedFloat32Array()
var _cards_t := 0.0
var _fading: Array = []         ## [world pos, w, h, kind_seed, peak, t_end]
var _flip := false
var cards_ms := 0.0             ## cost of the last flame-card rebuild (bench)
# heat haze quads over the biggest near fires
const HAZE_SHADER := preload("res://fx/shaders/heat_haze.gdshader")
var max_haze := 3
var _haze: Array[MeshInstance3D] = []


func setup(f: Node3D) -> void:
	fx = f
	rng.seed = 1453
	for i in 2:
		var fl := OmniLight3D.new()
		fl.name = "FireFarLight%d" % i
		fl.light_color = Color(1.0, 0.5, 0.2)
		fl.omni_attenuation = 1.0
		fl.shadow_enabled = false
		fl.visible = false
		add_child(fl)
		_far_lights.append(fl)
	for i in max_lights:
		var l := OmniLight3D.new()
		l.name = "FireLight%d" % i
		l.light_color = Color(1.0, 0.55, 0.22)
		l.omni_range = 12.0
		l.omni_attenuation = 1.4
		l.light_energy = 0.0
		l.shadow_enabled = i < shadow_lights
		l.shadow_bias = 0.08
		l.visible = false
		l.distance_fade_enabled = true
		l.distance_fade_begin = 250.0
		l.distance_fade_length = 80.0
		add_child(l)
		_lights.append(l)
		_light_owner.append(-1)
	var mat: ShaderMaterial = fx.flame_card_material()
	_flip = mat != null
	if _flip:
		var quad := QuadMesh.new()
		quad.size = Vector2(1, 1)
		_cards_mm = MultiMesh.new()
		_cards_mm.transform_format = MultiMesh.TRANSFORM_3D
		_cards_mm.use_custom_data = true
		_cards_mm.mesh = quad
		_cards_mm.instance_count = MAX_CARDS
		_cards_mm.visible_instance_count = 0
		_cards_buf.resize(MAX_CARDS * CARD_STRIDE)
		var mi := MultiMeshInstance3D.new()
		mi.name = "FireCards"
		mi.multimesh = _cards_mm
		mi.material_override = mat
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		mi.layers = 1 << 2
		mi.custom_aabb = AABB(Vector3(-3000, -500, -3000), Vector3(6000, 2000, 6000))
		mi.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
		add_child(mi)
	if not Game.flag("fx-procedural"):
		var hm := ShaderMaterial.new()
		hm.shader = HAZE_SHADER
		hm.set_shader_parameter("noise_tex", fx.textures.get("noise"))
		hm.render_priority = -3
		for i in max_haze:
			var q := QuadMesh.new()
			q.size = Vector2(1, 1)
			var h := MeshInstance3D.new()
			h.name = "HeatHaze%d" % i
			h.mesh = q
			h.material_override = hm
			h.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			h.layers = 1 << 2
			h.visible = false
			add_child(h)
			_haze.append(h)


func count() -> int:
	return _fires.size()


func lights_used() -> int:
	var n := 0
	for o in _light_owner:
		if o >= 0:
			n += 1
	return n


## kind: &"auto" decides from radius/attach: &"building" &"object" &"ground" &"small".
func start_fire(pos: Vector3, radius: float, intensity := 1.0, duration := -1.0, attach: Node3D = null, kind: StringName = &"auto") -> int:
	if _fires.size() >= max_fires:
		# drop the weakest fire
		var worst := -1
		var wi := INF
		for id in _fires:
			var r: Dictionary = _fires[id]
			if r.intensity < wi:
				wi = r.intensity
				worst = id
		if worst >= 0:
			_fires.erase(worst)
	var id := _next
	_next += 1
	var rec := {
		"id": id, "radius": maxf(radius, 0.3), "intensity": 0.0, "target": clampf(intensity, 0.0, 2.0),
		"duration": duration, "t": 0.0, "attach": attach, "local": pos, "world": pos, "kind": kind,
		"aabb": AABB(), "acc": [0.0, 0.0, 0.0, 0.0], "stopping": false, "smoke_only": false,
		"smoke_kind": &"black", "smoke_size": 1.0, "char_t": 0.0,
		"surf": {}, "hot": PackedVector3Array(), "hot_t": 0.0, "hot_max": 0,
		"cards": [], "win": PackedInt32Array(),
	}
	if attach != null and is_instance_valid(attach) and attach.is_inside_tree():
		rec.local = attach.global_transform.affine_inverse() * pos
		rec.aabb = _local_aabb(attach)
		if kind == &"auto":
			rec.kind = &"building" if rec.aabb.size.x * rec.aabb.size.z > 30.0 else &"object"
	else:
		rec.attach = null
		if kind == &"auto":
			rec.kind = &"ground" if radius >= 2.5 else &"small"
	if rec.aabb.size == Vector3.ZERO:
		var r: float = rec.radius
		rec.aabb = AABB(Vector3(-r, 0.0, -r), Vector3(r * 2.0, r * 0.6, r * 2.0))
	if rec.attach != null:
		rec.surf = _surface_points(rec.attach, rec.aabb)
		var hi: PackedVector3Array = rec.surf.roof_hi
		rec.hot_max = clampi(int(2.0 + rec.aabb.size.x * rec.aabb.size.z / 40.0), 2, 8)
		var hot := PackedVector3Array()
		# first hotspot: the main-roof sample nearest (horizontally) to where the fire started
		var lp := _xform(rec).affine_inverse() * pos
		lp.y = rec.aabb.position.y + rec.aabb.size.y
		hot.append(_nearest(hi, lp))
		hot.append(hi[rng.randi() % hi.size()])
		rec.hot = hot
		rec.hot_t = rng.randf_range(2.0, 4.0)
	elif rec.kind == &"ground":
		# burning ground is patchy: a few pools of fuel burn hard, the rest flickers
		var hot := PackedVector3Array()
		for k in clampi(int(rec.radius * 0.8), 2, 6):
			var a := rng.randf() * TAU
			var d := sqrt(rng.randf()) * float(rec.radius) * 0.8
			hot.append(Vector3(cos(a) * d, 0.0, sin(a) * d))
		rec.hot = hot
	_fires[id] = rec
	# ignition whoosh (not for smoke-only sources)
	var c := _center(rec)
	if not _quiet and fx.lod(c, 60.0, 500.0) > 0.0:
		for k in int(8 + rec.radius * 2.0):
			_emit_flame(rec, 1.3, 1.2)
	return id


func set_fire(id: int, intensity: float) -> void:
	if _fires.has(id):
		var r: Dictionary = _fires[id]
		r.target = clampf(intensity, 0.0, 2.0)
		r.stopping = false


func stop_fire(id: int) -> void:
	if _fires.has(id):
		var r: Dictionary = _fires[id]
		r.stopping = true
		r.target = 0.0


## Stop every fire burning on `node` quickly (the building is collapsing / removed).
func stop_attached(node: Node3D) -> void:
	for id in _fires:
		var r: Dictionary = _fires[id]
		if r.attach == node:
			r.stopping = true
			r.target = 0.0
			r.intensity = minf(r.intensity, 0.4)


## Smoke without flames. kind: &"smoke" grey, &"black" oily, &"smoulder" thin wisps, &"steam".
var _quiet := false
func smoke_source(pos: Vector3, size: float, duration: float, kind: StringName = &"smoke", attach: Node3D = null) -> int:
	_quiet = true
	var id := start_fire(pos, size, 1.0, duration, attach, &"small")
	_quiet = false
	var r: Dictionary = _fires[id]
	r.smoke_only = true
	r.smoke_kind = kind
	r.smoke_size = size
	r.intensity = 1.0
	return id


func _local_aabb(n: Node3D) -> AABB:
	var out := AABB()
	var first := true
	var inv := n.global_transform.affine_inverse()
	var stack: Array[Node] = [n]
	while stack:
		var c: Node = stack.pop_back()
		if c is MeshInstance3D and (c as MeshInstance3D).mesh:
			var mi := c as MeshInstance3D
			var a := (inv * mi.global_transform) * mi.mesh.get_aabb()
			out = a if first else out.merge(a)
			first = false
		for ch in c.get_children():
			stack.append(ch)
	return out


## Points on the attached node's real surfaces, in its local frame, cached per model:
## roof = outermost up/down facing faces in the upper part (flames sit on the roof, never on
## floors hidden inside), wall = exterior vertical faces of the upper storey pushed out 0.25 m
## (flames licking out of windows), wall_n = their outward directions.
## The triangle work runs on a WorkerThreadPool task (1-2 s of GDScript for a 20k-triangle
## building); until it is ready the fire uses points on the bounding box ("fallback").
func _surface_points(n: Node3D, bb: AABB) -> Dictionary:
	var key := _surf_key(n)
	if _surf_cache.has(key):
		return _surf_cache[key]
	if not _surf_jobs.has(key):
		var inv := n.global_transform.affine_inverse()
		var tris := PackedVector3Array()
		var job := {"tris": tris, "bb": bb, "seed": hash(key), "out": {}, "t0": Time.get_ticks_usec()}
		# Mesh.get_faces() reads imported meshes back from the GPU (~15 ms a surface, a visible
		# hitch when a keep catches fire): models from a glTF are read from the file on the worker
		var src := _gltf_source(n)
		if not src.is_empty():
			job["path"] = src[0]
			job["xf"] = inv * (src[1] as Node3D).global_transform
		else:
			var stack: Array[Node] = [n]
			while stack:
				var c: Node = stack.pop_back()
				if c is MeshInstance3D and (c as MeshInstance3D).mesh and (c as MeshInstance3D).visible and not c.has_meta("fx_frac"):
					var mi := c as MeshInstance3D
					tris.append_array((inv * mi.global_transform) * mi.mesh.get_faces())
				for ch in c.get_children():
					stack.append(ch)
			job.tris = tris
		_surf_jobs[key] = job
		_surf_tasks[key] = WorkerThreadPool.add_task(_surface_job.bind(job), false, "fx fire surface")
	return _fallback_points(bb)


## [glTF path, its root node] when n is (or directly holds) an instanced .glb / .gltf model.
func _gltf_source(n: Node3D) -> Array:
	var cands: Array[Node3D] = [n]
	for c in n.get_children():
		if c is Node3D:
			cands.append(c)
	# the shown model first; a model hidden by the fracture stand-in (frac.gd) still describes it
	for pass_i in 2:
		for c3 in cands:
			var f := c3.scene_file_path
			if (f.ends_with(".glb") or f.ends_with(".gltf")) and (c3.visible or pass_i == 1) and FileAccess.file_exists(f):
				return [f, c3]
	return []


## Worker: triangles of every mesh in a glTF file, in the model root's space, through xf.
static func _gltf_faces(path: String, xf: Transform3D) -> PackedVector3Array:
	var out := PackedVector3Array()
	var doc := GLTFDocument.new()
	var gs := GLTFState.new()
	if doc.append_from_file(path, gs) != OK:
		return out
	var nodes: Array = gs.get_nodes()
	var meshes: Array = gs.get_meshes()
	for gn: GLTFNode in nodes:
		if gn.mesh < 0:
			continue
		var t: Transform3D = gn.xform
		var p := gn.parent
		while p >= 0:
			var pn: GLTFNode = nodes[p]
			t = pn.xform * t
			p = pn.parent
		t = xf * t
		var im: ImporterMesh = (meshes[gn.mesh] as GLTFMesh).mesh
		for si in im.get_surface_count():
			if im.get_surface_primitive_type(si) != Mesh.PRIMITIVE_TRIANGLES:
				continue
			var arr := im.get_surface_arrays(si)
			var v: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
			var ix: Variant = arr[Mesh.ARRAY_INDEX]
			if ix is PackedInt32Array and not (ix as PackedInt32Array).is_empty():
				for i in (ix as PackedInt32Array):
					out.append(t * v[i])
			else:
				for q in v:
					out.append(t * q)
	return out


## Model identity: the instanced building model (scene path + scale), else the node itself.
func _surf_key(n: Node3D) -> String:
	if n.scene_file_path != "":
		return n.scene_file_path
	for c in n.get_children():
		if c is Node3D and (c as Node3D).scene_file_path != "":
			var c3 := c as Node3D
			return "%s|%s|%s" % [c3.scene_file_path, c3.transform.basis.get_scale(), c3.position]
	return str(n.get_instance_id())


func _fallback_points(bb: AABB) -> Dictionary:
	var roof := PackedVector3Array()
	for k in 24:
		roof.append(bb.position + bb.size * Vector3(rng.randf_range(0.2, 0.8), rng.randf_range(0.8, 0.95), rng.randf_range(0.2, 0.8)))
	return {"roof": roof, "roof_hi": roof, "wall": PackedVector3Array(), "wall_n": PackedVector3Array(), "fallback": true}


## Finished jobs -> cache; fires still on fallback points move onto the real surfaces.
func _poll_surface_jobs() -> void:
	if _surf_jobs.is_empty():
		return
	var done: Array[String] = []
	for key in _surf_jobs:
		var job: Dictionary = _surf_jobs[key]
		var task: int = _surf_tasks[key]
		if WorkerThreadPool.is_task_completed(task):
			WorkerThreadPool.wait_for_task_completion(task)
			_surf_cache[key] = job.out
			done.append(key)
			if Game.flag("bench"):
				print("FXFIRE surface %s: %d tris, %d roof / %d wall samples, %.0f ms (worker)" % [key.get_file(),
						(job.tris as PackedVector3Array).size() / 3, (job.out.roof as PackedVector3Array).size(),
						(job.out.wall as PackedVector3Array).size(), (Time.get_ticks_usec() - int(job.t0)) / 1000.0])
	for key in done:
		_surf_jobs.erase(key)
		_surf_tasks.erase(key)
	for id in _fires:
		var rec: Dictionary = _fires[id]
		if rec.attach == null or not (rec.surf as Dictionary).has("fallback"):
			continue
		var key := _surf_key(rec.attach)
		if not _surf_cache.has(key):
			continue
		rec.surf = _surf_cache[key]
		var roof: PackedVector3Array = rec.surf.roof_hi
		var hot: PackedVector3Array = rec.hot
		for i in hot.size():
			hot[i] = _nearest(roof, hot[i])
		rec.hot = hot


func _nearest(pts: PackedVector3Array, p: Vector3) -> Vector3:
	var best := pts[0]
	var bd := INF
	for c in pts:
		var d := c.distance_squared_to(p)
		if d < bd:
			bd = d
			best = c
	return best


## Worker thread: pure math on the job's arrays (no scene access).
func _surface_job(job: Dictionary) -> void:
	if job.has("path"):
		job.tris = _gltf_faces(job.path, job.xf)
	var tris: PackedVector3Array = job.tris
	var bb: AABB = job.bb
	var center := bb.get_center()
	var roof_cum := PackedFloat32Array()
	var roof_i := PackedInt32Array()
	var wall_cum := PackedFloat32Array()
	var wall_i := PackedInt32Array()
	var acc_r := 0.0
	var acc_w := 0.0
	var y_roof := bb.position.y + bb.size.y * 0.45
	var y_w0 := bb.position.y + bb.size.y * 0.3
	var y_w1 := bb.position.y + bb.size.y * 0.85
	for t in range(0, tris.size() - 2, 3):
		var a := tris[t]
		var b := tris[t + 1]
		var cc := tris[t + 2]
		var cr := (b - a).cross(cc - a)
		var ar := cr.length() * 0.5
		if ar < 0.01:
			continue
		var nn := cr / (ar * 2.0)
		var cy := (a.y + b.y + cc.y) / 3.0
		if absf(nn.y) > 0.3 and cy > y_roof:
			acc_r += ar
			roof_cum.append(acc_r)
			roof_i.append(t)
		elif absf(nn.y) < 0.25 and cy > y_w0 and cy < y_w1:
			acc_w += ar
			wall_cum.append(acc_w)
			wall_i.append(t)
	# top-surface height map (0.5 m cells): only samples on the outermost surface are kept,
	# so flames sit on the roof and not on upper floors / ceilings hidden inside
	var cell := 0.5
	var gw := clampi(int(ceil(bb.size.x / cell)) + 1, 1, 256)
	var gd := clampi(int(ceil(bb.size.z / cell)) + 1, 1, 256)
	var hm := PackedFloat32Array()
	hm.resize(gw * gd)
	hm.fill(-1.0e9)
	# (inlined: packed arrays are copy-on-write when passed to a function)
	for t in range(0, tris.size() - 2, 3):
		var a := tris[t]
		var b := tris[t + 1]
		var c := tris[t + 2]
		var x0 := clampi(int((minf(a.x, minf(b.x, c.x)) - bb.position.x) / cell), 0, gw - 1)
		var x1 := clampi(int((maxf(a.x, maxf(b.x, c.x)) - bb.position.x) / cell), 0, gw - 1)
		var z0 := clampi(int((minf(a.z, minf(b.z, c.z)) - bb.position.z) / cell), 0, gd - 1)
		var z1 := clampi(int((maxf(a.z, maxf(b.z, c.z)) - bb.position.z) / cell), 0, gd - 1)
		var den := (b.z - c.z) * (a.x - c.x) + (c.x - b.x) * (a.z - c.z)
		var ymax := maxf(a.y, maxf(b.y, c.y))
		if absf(den) < 1e-5 or (x1 - x0 + 1) * (z1 - z0 + 1) <= 2:
			for iz in range(z0, z1 + 1):
				for ix in range(x0, x1 + 1):
					var k := iz * gw + ix
					if ymax > hm[k]:
						hm[k] = ymax
			continue
		for iz in range(z0, z1 + 1):
			var pz := bb.position.z + (iz + 0.5) * cell
			for ix in range(x0, x1 + 1):
				var px := bb.position.x + (ix + 0.5) * cell
				var w1 := ((b.z - c.z) * (px - c.x) + (c.x - b.x) * (pz - c.z)) / den
				var w2 := ((c.z - a.z) * (px - c.x) + (a.x - c.x) * (pz - c.z)) / den
				var w3 := 1.0 - w1 - w2
				if w1 < -0.15 or w2 < -0.15 or w3 < -0.15:
					continue
				var y := minf(a.y * w1 + b.y * w2 + c.y * w3, ymax)
				var k := iz * gw + ix
				if y > hm[k]:
					hm[k] = y
	var roof := PackedVector3Array()
	var wall := PackedVector3Array()
	var wall_n := PackedVector3Array()
	var r2 := RandomNumberGenerator.new()
	r2.seed = int(job.seed)
	var tries := 0
	while roof.size() < 96 and tries < 900 and not roof_cum.is_empty():
		tries += 1
		var t: int = roof_i[mini(roof_cum.bsearch(r2.randf() * acc_r), roof_i.size() - 1)]
		var p := _tri_point(tris[t], tris[t + 1], tris[t + 2], r2)
		if p.y >= _hm_at(hm, p, bb, cell, gw, gd) - 0.45:
			roof.append(p)
	while roof.size() < 8:
		roof.append(bb.position + bb.size * Vector3(r2.randf_range(0.2, 0.8), 0.92, r2.randf_range(0.2, 0.8)))
	tries = 0
	while wall.size() < 40 and tries < 400 and not wall_cum.is_empty():
		tries += 1
		var t: int = wall_i[mini(wall_cum.bsearch(r2.randf() * acc_w), wall_i.size() - 1)]
		var a := tris[t]
		var nn := (tris[t + 1] - a).cross(tris[t + 2] - a)
		nn.y = 0.0
		if nn.length_squared() < 1e-6:
			continue
		nn = nn.normalized()
		var p := _tri_point(a, tris[t + 1], tris[t + 2], r2)
		var out := p - center
		out.y = 0.0
		if nn.dot(out) < 0.0:
			nn = -nn
		# exterior only: just outside the face (past the eaves) nothing may be above it
		if _hm_at(hm, p + nn * 0.9, bb, cell, gw, gd) > p.y:
			continue
		wall.append(p + nn * 0.25)
		wall_n.append(nn)
	var y0 := INF
	var y1 := -INF
	for p in roof:
		y0 = minf(y0, p.y)
		y1 = maxf(y1, p.y)
	var roof_hi := PackedVector3Array()
	for p in roof:
		if p.y >= y0 + (y1 - y0) * 0.45:
			roof_hi.append(p)
	if roof_hi.size() < 4:
		roof_hi = roof
	job.out = {"roof": roof, "roof_hi": roof_hi, "wall": wall, "wall_n": wall_n}


func _hm_at(hm: PackedFloat32Array, p: Vector3, bb: AABB, cell: float, gw: int, gd: int) -> float:
	var ix := int((p.x - bb.position.x) / cell)
	var iz := int((p.z - bb.position.z) / cell)
	if ix < 0 or iz < 0 or ix >= gw or iz >= gd:
		return -1.0e9
	return hm[iz * gw + ix]


func _tri_point(a: Vector3, b: Vector3, c: Vector3, r2: RandomNumberGenerator) -> Vector3:
	var u := r2.randf()
	var v := r2.randf()
	if u + v > 1.0:
		u = 1.0 - u
		v = 1.0 - v
	return a + (b - a) * u + (c - a) * v


func _xform(rec: Dictionary) -> Transform3D:
	var a: Variant = rec.attach
	if a != null and is_instance_valid(a) and (a as Node3D).is_inside_tree():
		return (a as Node3D).global_transform
	return Transform3D.IDENTITY


func _center(rec: Dictionary) -> Vector3:
	if rec.attach:
		var bb: AABB = rec.aabb
		return _xform(rec) * (bb.position + bb.size * Vector3(0.5, 0.6, 0.5))
	return rec.world


func _random_point(rec: Dictionary, top_bias := 0.6) -> Vector3:
	if rec.attach:
		var surf: Dictionary = rec.surf
		var roof: PackedVector3Array = surf.roof
		var hot: PackedVector3Array = rec.hot
		var p: Vector3
		var r := rng.randf()
		if r < 0.72 * (0.5 + top_bias) and hot.size() > 0:
			# around a hotspot: the fire is concentrated where the roof has caught; take the
			# nearest of a few surface samples so the flames stay on the roof itself
			var h := hot[rng.randi() % hot.size()]
			p = h
			var bd := 9.0
			for k in 5:
				var c := roof[rng.randi() % roof.size()]
				var d := c.distance_squared_to(h)
				if d < bd:
					bd = d
					p = c
			p += Vector3(rng.randf_range(-0.35, 0.35), 0.1, rng.randf_range(-0.35, 0.35))
		else:
			p = roof[rng.randi() % roof.size()]
		return _xform(rec) * p
	var a := rng.randf() * TAU
	var d := sqrt(rng.randf()) * float(rec.radius)
	var w: Vector3 = rec.world + Vector3(cos(a) * d, 0.0, sin(a) * d)
	var gh: PackedVector3Array = rec.hot
	if rec.kind == &"ground" and gh.size() > 0 and rng.randf() < 0.7:
		var rr := float(rec.radius) * 0.22 * sqrt(rng.randf())
		w = rec.world + gh[rng.randi() % gh.size()] + Vector3(cos(a) * rr, 0.0, sin(a) * rr)
	if rec.kind == &"ground":
		w.y = fx.ground_y(w) + 0.05
	return w


func _emit_flame(rec: Dictionary, boost := 1.0, spread := 1.0) -> void:
	var big: bool = rec.kind == &"building"
	var r: float = rec.radius
	var size: float
	var v: Vector3
	var life: float
	var p: Vector3
	if big:
		var surf: Dictionary = rec.surf
		var wall: PackedVector3Array = surf.get("wall", PackedVector3Array())
		if wall.size() > 0 and rec.intensity > 0.45 and rng.randf() < 0.14:
			# flames licking out of windows / the upper walls, curling up the facade
			var i := rng.randi() % wall.size()
			var wn: PackedVector3Array = surf.wall_n
			var xf := _xform(rec)
			p = xf * wall[i]
			v = xf.basis.orthonormalized() * (wn[i] * rng.randf_range(0.6, 1.4)) + Vector3.UP * rng.randf_range(1.4, 2.6)
			size = rng.randf_range(0.9, 1.7) * boost
			life = rng.randf_range(0.6, 1.0)
		else:
			p = _random_point(rec)
			size = rng.randf_range(1.6, 3.2) * clampf(r * 0.2, 0.9, 1.6) * boost
			v = Vector3(rng.randf_range(-0.4, 0.4) * spread, rng.randf_range(1.6, 3.0), rng.randf_range(-0.4, 0.4) * spread)
			life = rng.randf_range(0.75, 1.3)
	else:
		p = _random_point(rec)
		# uneven: mostly low licks, now and then a tall tongue
		size = rng.randf_range(0.45, 1.1) * clampf(r * 0.5, 0.45, 1.6) * boost * (1.8 if rng.randf() < 0.18 else 1.0)
		v = Vector3(rng.randf_range(-0.3, 0.3) * spread, rng.randf_range(1.0, 2.4), rng.randf_range(-0.3, 0.3) * spread)
		life = rng.randf_range(0.5, 0.95)
	fx.parts.emit(P.FLAMES, p, v, Color(1, 1, 1, 1), life, size, -1000.0, rng.randf_range(0.4, 1.0) * clampf(rec.intensity, 0.3, 1.2))


## Fire spreads over the roof: hotspots are added (up to the size of the building) and
## occasionally move to a neighbouring part of the roof.
func _spread(rec: Dictionary, dt: float) -> void:
	rec.hot_t -= dt * maxf(rec.intensity, 0.2)
	if rec.hot_t > 0.0:
		return
	rec.hot_t = rng.randf_range(3.0, 7.0)
	var hot: PackedVector3Array = rec.hot
	var surf: Dictionary = rec.surf
	var roof: PackedVector3Array = surf.roof_hi
	if roof.is_empty():
		return
	# pick a main-roof sample close to an existing hotspot (spreading), else anywhere
	var from: Vector3 = hot[rng.randi() % hot.size()] if hot.size() > 0 else roof[0]
	var best := roof[rng.randi() % roof.size()]
	var bd := INF
	for k in 8:
		var c := roof[rng.randi() % roof.size()]
		var d := c.distance_squared_to(from)
		if d > 4.0 and d < bd:
			bd = d
			best = c
	if hot.size() < int(rec.hot_max) and rec.intensity > 0.3:
		hot.append(best)
	elif hot.size() > 0:
		hot[rng.randi() % hot.size()] = best
	rec.hot = hot


func update(dt: float, real_dt: float) -> void:
	var paused := dt <= 0.0
	for id in _fires:
		var r0: Dictionary = _fires[id]
		if r0.attach != null and not is_instance_valid(r0.attach):
			r0.attach = null
	_assign_t -= real_dt
	if _assign_t <= 0.0:
		_assign_t = 0.25
		_assign_lights()
	_flicker(real_dt)
	_poll_surface_jobs()
	_cards_t -= real_dt
	if _cards_t <= 0.0:
		_cards_t = 0.1
		_update_cards()
	if paused:
		return
	var dead: Array[int] = []
	for id in _fires:
		var rec: Dictionary = _fires[id]
		rec.t += dt
		if rec.duration > 0.0 and rec.t > rec.duration:
			rec.stopping = true
			rec.target = 0.0
		var rate := 0.6 if rec.target > rec.intensity else (0.25 if rec.stopping else 0.6)
		rec.intensity = move_toward(rec.intensity, rec.target, rate * dt)
		if rec.attach != null:
			if not is_instance_valid(rec.attach):
				rec.attach = null
			else:
				rec.world = _xform(rec) * rec.local
		if rec.stopping and rec.intensity <= 0.01:
			dead.append(id)
			continue
		_emit(rec, dt)
	for id in dead:
		var rec: Dictionary = _fires[id]
		_fires.erase(id)
		if rec.kind == &"building" and not rec.smoke_only:
			# smouldering remains
			smoke_source(_center(rec) - Vector3.UP * 2.0, rec.radius * 0.8, 150.0, &"smoulder")


func _emit(rec: Dictionary, dt: float) -> void:
	var c := _center(rec)
	var dist: float = fx.cam_dist(c)
	var inten: float = rec.intensity
	var acc: Array = rec.acc
	var q: float = fx.particle_quality
	var r: float = rec.radius
	var kind: StringName = rec.kind
	if rec.smoke_only:
		_emit_smoke_only(rec, c, dist, dt)
		return
	var vis: bool = dist < 1400.0 and (dist < 30.0 or fx.cam == null or fx.cam.is_position_in_frustum(c) or dist < r * 4.0)
	if Game.flag("fxdebug") and Engine.get_process_frames() % 120 == 0:
		print("FXFIRE dbg id=%d kind=%s inten=%.2f dist=%.0f vis=%s hot=%d fallback=%s c=%s cam=%s" % [rec.id, kind, inten, dist, vis,
				(rec.hot as PackedVector3Array).size(), (rec.surf as Dictionary).has("fallback"), c, fx.cam.name if fx.cam else "-"])
		if rec.attach:
			var hw := PackedVector3Array()
			for hp in (rec.hot as PackedVector3Array):
				hw.append(_xform(rec) * hp)
			print("FXFIRE dbg   hot_world=%s sample=%s aabb=%s roof0=%s" % [hw, _random_point(rec), rec.aabb, (rec.surf.roof as PackedVector3Array).slice(0, 4)])
	# flames
	var flame_rate: float
	if kind == &"building":
		flame_rate = (34.0 + r * 9.0) * inten * q
	elif kind == &"ground":
		flame_rate = (10.0 + r * r * 5.0) * inten * q
	else:
		flame_rate = (10.0 + r * 10.0) * inten * q
	var area := clampf(r * r * 0.25, 1.0, 14.0) if kind in [&"building", &"ground"] else clampf(r, 0.5, 3.0)
	if dist > 450.0:
		flame_rate *= 0.35
	if _flip:
		# the anchored flame cards carry the body of the fire: particles add loose licks
		flame_rate *= 0.5
	if vis:
		acc[0] += flame_rate * dt
		var n := mini(int(acc[0]), 12)
		acc[0] -= n
		for k in n:
			_emit_flame(rec)
	else:
		acc[0] = 0.0
	# smoke: buildings raise a towering column, ground fires thick black oily smoke.
	# Far away fewer but bigger puffs keep the column continuous for the same cost.
	var lodf := clampf(220.0 / maxf(dist, 1.0), 0.3, 1.0)
	var smoke_rate := 0.0
	var smoke_size := 1.0
	var smoke_life := 20.0
	var col := Color(0.075, 0.07, 0.065, 0.5)
	var vy := Vector2(2.0, 3.5)
	match kind:
		&"building":
			smoke_rate = (7.0 + r * 0.8) * inten
			smoke_size = clampf(2.2 + r * 0.3, 2.5, 6.0)
			smoke_life = 55.0
			vy = Vector2(1.4, 2.8)
			# young fires give off grey-white smoke (moisture), then oily black
			var young := clampf(1.0 - rec.t / 25.0, 0.0, 1.0) * 0.55
			col = Color(lerpf(0.075, 0.34, young), lerpf(0.07, 0.33, young), lerpf(0.065, 0.31, young), lerpf(0.5, 0.36, young))
		&"ground":
			smoke_rate = (1.5 + r * 0.4) * inten
			smoke_size = clampf(1.4 + r * 0.35, 1.5, 5.0)
			smoke_life = 26.0
			col = Color(0.045, 0.04, 0.035, 0.75)
		&"object":
			smoke_rate = 1.6 * inten
			smoke_size = clampf(1.0 + r * 0.4, 1.0, 3.5)
			smoke_life = 24.0
		_:
			smoke_rate = 0.9 * inten
			smoke_size = clampf(0.6 + r * 0.5, 0.6, 2.0)
			smoke_life = 12.0
	smoke_rate *= lodf
	smoke_size /= pow(lodf, 0.7)
	acc[1] += smoke_rate * dt * clampf(q, 0.5, 1.2)
	var sn := mini(int(acc[1]), 6)
	acc[1] -= sn
	var hot: PackedVector3Array = rec.hot
	for k in sn:
		var p: Vector3
		if rec.attach and hot.size() > 0:
			p = _xform(rec) * (hot[rng.randi() % hot.size()] + Vector3(rng.randf_range(-1.0, 1.0), 1.2, rng.randf_range(-1.0, 1.0)))
		else:
			p = _random_point(rec) + Vector3.UP * (0.5 + r * 0.2)
		var shade := rng.randf_range(0.8, 1.25)
		var cc := Color(col.r * shade, col.g * shade, col.b * shade, col.a)
		var v := Vector3(rng.randf_range(-0.4, 0.4), rng.randf_range(vy.x, vy.y), rng.randf_range(-0.4, 0.4))
		fx.parts.emit(P.SMOKE, p, v, cc, smoke_life * rng.randf_range(0.85, 1.15), smoke_size * rng.randf_range(0.8, 1.2), -1000.0, 0.8 * inten)
	if kind == &"building" and rec.attach:
		_spread(rec, dt)
	# embers
	if dist < 300.0 and vis:
		acc[2] += (3.0 + area * 1.5) * inten * q * dt
		var en := mini(int(acc[2]), 6)
		acc[2] -= en
		for k in en:
			var p2 := _random_point(rec, 0.9)
			var v2 := Vector3(rng.randf_range(-1.5, 1.5), rng.randf_range(2.0, 5.5), rng.randf_range(-1.5, 1.5))
			fx.parts.emit(P.EMBERS, p2, v2, Color(1, 1, 1, 1), rng.randf_range(1.5, 4.0), rng.randf_range(0.012, 0.028), -1000.0, rng.randf())
	# buildings char while they burn
	if kind == &"building" and rec.attach:
		rec.char_t += dt * inten
		if rec.char_t > 0.5:
			# ~100 s of full fire to char a building through (soot climbs from the openings first)
			fx.destruction.add_char(rec.attach, rec.char_t * 0.005)
			rec.char_t = 0.0


func _emit_smoke_only(rec: Dictionary, c: Vector3, dist: float, dt: float) -> void:
	if dist > 1600.0:
		return
	var acc: Array = rec.acc
	var size: float = rec.smoke_size
	var fade := 1.0
	if rec.duration > 0.0:
		fade = clampf(1.0 - rec.t / rec.duration, 0.0, 1.0) * clampf(rec.t * 2.0, 0.0, 1.0)
	var rate := 0.9
	var col := Color(0.32, 0.3, 0.28, 0.45)
	var life := 18.0
	var grow_v := 1.2
	match rec.smoke_kind:
		&"black":
			col = Color(0.06, 0.055, 0.05, 0.85)
			rate = 1.4
			life = 30.0
			grow_v = 3.0
		&"smoulder":
			col = Color(0.36, 0.34, 0.31, 0.32)
			rate = 0.5 + size * 0.08
			life = 22.0
			grow_v = 1.0
		&"steam":
			col = Color(0.8, 0.8, 0.8, 0.3)
			life = 8.0
		&"column":
			# burning ruins: a dense dark column, rising high and leaning with the wind
			col = Color(0.085, 0.08, 0.072, 0.6)
			rate = 2.6
			life = 55.0
			grow_v = 1.8
	acc[1] += rate * dt * fade
	var n := mini(int(acc[1]), 3)
	acc[1] -= n
	for k in n:
		var p := c + Vector3(rng.randf_range(-1, 1) * size * 0.5, 0.0, rng.randf_range(-1, 1) * size * 0.5)
		var v := Vector3(rng.randf_range(-0.3, 0.3), rng.randf_range(0.8, 1.6) * grow_v, rng.randf_range(-0.3, 0.3))
		var shade := rng.randf_range(0.85, 1.15)
		var ps := clampf(size * 0.6, 0.5, 4.0)
		if rec.smoke_kind == &"column":
			ps = clampf(size * 0.8, 2.5, 6.0) / pow(clampf(220.0 / maxf(dist, 1.0), 0.3, 1.0), 0.7)
		fx.parts.emit(P.SMOKE, p, v, Color(col.r * shade, col.g * shade, col.b * shade, col.a * fade), life * rng.randf_range(0.8, 1.2),
				ps * rng.randf_range(0.7, 1.2), -1000.0, 0.5 * fade if rec.smoke_kind == &"column" else 0.0)


# ---------------------------------------------------------------------------
# lights and fog volumes for the nearest fires
# ---------------------------------------------------------------------------
func _assign_lights() -> void:
	var cands: Array = []
	for id in _fires:
		var rec: Dictionary = _fires[id]
		if rec.smoke_only or rec.intensity < 0.05:
			continue
		var c := _center(rec)
		var d: float = fx.cam_dist(c)
		if d > 330.0:
			continue
		cands.append([d / (0.5 + rec.radius * 0.1), id])
	cands.sort_custom(func(a: Array, b: Array) -> bool: return a[0] < b[0])
	var keep := {}
	for i in mini(cands.size(), max_lights):
		keep[cands[i][1]] = true
	# free lights whose fire is no longer wanted
	for i in max_lights:
		if _light_owner[i] >= 0 and not keep.has(_light_owner[i]):
			_light_owner[i] = -1
			_lights[i].visible = false
	for id in keep:
		if id in _light_owner:
			continue
		var slot := _light_owner.find(-1)
		if slot < 0:
			break
		_light_owner[slot] = id
		_lights[slot].visible = true
	_assign_fog(cands)
	if not _haze.is_empty():
		_assign_haze(cands)
	_assign_far_lights()


## Bins fires into 90 m cells; the 2 heaviest bins (intensity x size) get a big warm light
## high above their centre, faded in with camera distance (near fires have their own lights).
func _assign_far_lights() -> void:
	var bins := {}
	for id in _fires:
		var rec: Dictionary = _fires[id]
		if rec.smoke_only or rec.intensity < 0.05:
			continue
		var c := _center(rec)
		var key := Vector2i(floori(c.x / 90.0), floori(c.z / 90.0))
		var e: Array = bins.get(key, [Vector3.ZERO, 0.0])
		var wgt: float = rec.intensity * (1.0 + float(rec.radius))
		e[0] = (e[0] as Vector3) + c * wgt
		e[1] = float(e[1]) + wgt
		bins[key] = e
	var top: Array = bins.values()
	top.sort_custom(func(a: Array, b: Array) -> bool: return float(a[1]) > float(b[1]))
	for i in _far_lights.size():
		var l := _far_lights[i]
		if i >= top.size() or float(top[i][1]) < 4.0:
			_far_e[i] = 0.0
			continue
		var w: float = top[i][1]
		var c: Vector3 = (top[i][0] as Vector3) / w
		var far := smoothstep(160.0, 380.0, fx.cam_dist(c))
		if far <= 0.01:
			_far_e[i] = 0.0
			continue
		l.global_position = c + Vector3.UP * (12.0 + sqrt(w) * 2.0)
		l.omni_range = clampf(30.0 + 9.0 * sqrt(w), 40.0, 150.0)
		_far_e[i] = clampf(0.5 * sqrt(w), 1.0, 5.0) * far
		l.visible = true


func _flicker(real_dt: float) -> void:
	var t := Game.time
	for i in _far_lights.size():
		var fl := _far_lights[i]
		if not fl.visible:
			continue
		var want: float = _far_e[i] * (0.85 + 0.1 * sin(t * 3.1 + i) + 0.05 * sin(t * 7.7))
		fl.light_energy = lerpf(fl.light_energy, want, clampf(real_dt * 3.0, 0.0, 1.0))
		if _far_e[i] <= 0.0 and fl.light_energy < 0.02:
			fl.visible = false
	for i in max_lights:
		var id := _light_owner[i]
		if id < 0:
			continue
		if not _fires.has(id):
			_light_owner[i] = -1
			_lights[i].visible = false
			continue
		var rec: Dictionary = _fires[id]
		var l := _lights[i]
		var bb: AABB = rec.aabb
		var r: float = rec.radius
		var c := _center(rec)
		if rec.kind == &"building":
			c = _xform(rec) * (bb.position + bb.size * Vector3(0.5, 0.85, 0.5))
		var fl := 0.78 + 0.13 * sin(t * 13.0 + id) + 0.09 * sin(t * 23.7 + id * 3.1) + 0.06 * sin(t * 5.3)
		var target := Vector3(sin(t * 7.1 + id), 0.0, cos(t * 6.3 + id)) * 0.15 * r
		l.global_position = l.global_position.lerp(c + target + Vector3.UP * 0.6, clampf(real_dt * 10.0, 0.0, 1.0))
		l.omni_range = 7.0 + r * 3.2
		l.light_energy = rec.intensity * fl * (2.2 + minf(r, 8.0) * 0.45)


# ---------------------------------------------------------------------------
# anchored flipbook flame cards
# ---------------------------------------------------------------------------
## Where a fire's flame cards stand now: Array of [key (local / world anchor), world root,
## kind, flame height]. Deterministic from the record, so cards keep their phase while their
## anchor stays and fade out / in when it moves.
func _card_anchors(rec: Dictionary) -> Array:
	var out: Array = []
	var kind: StringName = rec.kind
	var inten: float = rec.intensity
	var r: float = rec.radius
	var bb: AABB = rec.aabb
	if kind == &"building" and rec.attach:
		var xf := _xform(rec)
		var hot: PackedVector3Array = rec.hot
		var fh := clampf(sqrt(bb.size.x * bb.size.z) * 0.45, 2.5, 8.0)
		var on := mini(hot.size(), int(ceil(hot.size() * clampf(inten * 1.3, 0.34, 1.0))))
		for j in on:
			out.append([hot[j], xf * (hot[j] - Vector3.UP * 0.35), K_BIG, fh])
		# well alight: flames lick out of the upper windows / hoardings
		var win: PackedInt32Array = rec.win
		var surf: Dictionary = rec.surf
		var wall: PackedVector3Array = surf.get("wall", PackedVector3Array())
		if inten > 0.45 and win.is_empty() and wall.size() > 0:
			win = _pick_windows(wall, clampi(int(bb.size.x * bb.size.z / 60.0), 1, 3))
			rec.win = win
		if inten > 0.45 and not win.is_empty():
			var wn: PackedVector3Array = surf.wall_n
			var nb := xf.basis.orthonormalized()
			var won := mini(win.size(), int(ceil(win.size() * clampf((inten - 0.45) * 2.5, 0.0, 1.0))))
			for j in won:
				var i := win[j]
				var lp: Vector3 = wall[i]
				out.append([lp, xf * lp + nb * wn[i] * 0.45 - Vector3.UP * 0.2, K_BIG, clampf(fh * 0.45, 1.6, 2.8)])
	elif kind == &"ground":
		var hot: PackedVector3Array = rec.hot
		var w: Vector3 = rec.world
		for j in hot.size():
			var p: Vector3 = w + hot[j]
			p.y = fx.ground_y(p) - 0.05
			out.append([hot[j], p, K_BIG, clampf(r * 0.55, 1.0, 3.0)])
	elif kind == &"object":
		var p: Vector3 = _xform(rec) * (bb.position + bb.size * Vector3(0.5, 0.45, 0.5)) if rec.attach else rec.world
		out.append([Vector3.ZERO, p, K_BIG, clampf(r * 0.9, 0.8, 2.6)])
	else:
		out.append([Vector3.ZERO, rec.world, K_SMALL, clampf(r * 1.3, 0.3, 1.1)])
	return out


func _pick_windows(wall: PackedVector3Array, n: int) -> PackedInt32Array:
	## A few high wall samples, kept apart (upper windows, hoardings under the eaves).
	var cands: Array = []
	for k in 16:
		var i := rng.randi() % wall.size()
		cands.append([wall[i].y + rng.randf() * 1.5, i])
	cands.sort_custom(func(a: Array, b: Array) -> bool: return a[0] > b[0])
	var out := PackedInt32Array()
	for c in cands:
		var i: int = c[1]
		var ok := true
		for o in out:
			if wall[o].distance_squared_to(wall[i]) < 9.0:
				ok = false
				break
		if ok:
			out.append(i)
			if out.size() >= n:
				break
	return out


func _update_cards() -> void:
	if not _flip:
		return
	var t0 := Time.get_ticks_usec()
	var now := Game.time
	var n := 0
	for id in _fires:
		var rec: Dictionary = _fires[id]
		var cards: Array = rec.cards
		var off: bool = rec.smoke_only or rec.intensity < 0.04
		if not off and fx.cam_dist(rec.world) > 1600.0:
			off = true          # beyond the cards' far fade: nothing to draw
		if off and cards.is_empty():
			continue
		var want: Array = [] if off else _card_anchors(rec)
		# cards whose anchor went away (or moved) fade out where they stood
		for j in range(want.size(), cards.size()):
			_retire(cards[j], rec)
		if cards.size() > want.size():
			cards.resize(want.size())
		for j in want.size():
			var a: Array = want[j]
			if j < cards.size():
				var c: Array = cards[j]
				if (c[0] as Vector3).distance_squared_to(a[0]) > 0.01 or int(c[3]) != int(a[2]):
					_retire(c, rec)
					cards[j] = _new_card(a, now)
			else:
				cards.append(_new_card(a, now))
		var peak := clampf(rec.intensity, 0.0, 1.3)
		for j in want.size():
			if n >= MAX_CARDS:
				break
			var a: Array = want[j]
			var c: Array = cards[j]
			var kind: int = a[2]
			var fh: float = float(a[3]) * float(c[2])
			var sz: Vector2 = fx.card_size(kind, fh * 0.9, fh)
			c[4] = a[1]
			c[5] = sz
			_write_card(n, a[1], sz, float(c[1]), 1.0e6, kind + float(c[6]), peak * float(c[2]))
			n += 1
	# fading cards: full at t_fade, gone 1.8 s later (envelope of dur 4 decays over 0.55..1 x dur)
	var i := 0
	while i < _fading.size():
		var f: Array = _fading[i]
		if now > float(f[4]) + 1.9 or n >= MAX_CARDS:
			_fading.remove_at(i)
			continue
		_write_card(n, f[0], f[1], float(f[4]) - 2.2, 4.0, f[2], f[3])
		n += 1
		i += 1
	_cards_mm.visible_instance_count = n
	if n > 0:
		RenderingServer.multimesh_set_buffer(_cards_mm.get_rid(), _cards_buf)
	cards_ms = (Time.get_ticks_usec() - t0) / 1000.0


## card: [anchor key, t0, size factor 0.8..1.2, kind, world root, size, seed]
func _new_card(a: Array, now: float) -> Array:
	return [a[0], now - rng.randf_range(0.0, 0.8), rng.randf_range(0.8, 1.2), a[2], a[1], Vector2.ZERO, rng.randf() * 0.99]


## fading: [world root, size, kind + seed, peak, t_fade]
func _retire(c: Array, rec: Dictionary) -> void:
	var sz: Vector2 = c[5]
	if sz == Vector2.ZERO or _fading.size() > 64:
		return
	_fading.append([c[4], sz, int(c[3]) + float(c[6]), clampf(rec.intensity, 0.0, 1.3) * float(c[2]), Game.time])


func _write_card(i: int, p: Vector3, sz: Vector2, t0: float, dur: float, kind_seed: float, peak: float) -> void:
	var b := i * CARD_STRIDE
	_cards_buf[b] = sz.x
	_cards_buf[b + 1] = 0.0
	_cards_buf[b + 2] = 0.0
	_cards_buf[b + 3] = p.x
	_cards_buf[b + 4] = 0.0
	_cards_buf[b + 5] = sz.y
	_cards_buf[b + 6] = 0.0
	_cards_buf[b + 7] = p.y
	_cards_buf[b + 8] = 0.0
	_cards_buf[b + 9] = 0.0
	_cards_buf[b + 10] = 1.0
	_cards_buf[b + 11] = p.z
	_cards_buf[b + 12] = t0
	_cards_buf[b + 13] = dur
	_cards_buf[b + 14] = kind_seed
	_cards_buf[b + 15] = peak


## Heat shimmer over the biggest fires near the camera (cands: [score, id] nearest first).
func _assign_haze(cands: Array) -> void:
	var used := 0
	for c in cands:
		if used >= _haze.size():
			break
		var rec: Dictionary = _fires[c[1]]
		if rec.intensity < 0.35 or not rec.kind in [&"building", &"ground", &"object"]:
			continue
		var d: float = fx.cam_dist(_center(rec))
		if d > 150.0:
			continue
		var bb: AABB = rec.aabb
		var top: Vector3
		var w: float
		var h: float
		if rec.kind == &"building" and rec.attach:
			top = _xform(rec) * (bb.position + bb.size * Vector3(0.5, 1.0, 0.5))
			w = clampf(maxf(bb.size.x, bb.size.z) * 0.9, 6.0, 26.0)
			h = clampf(sqrt(bb.size.x * bb.size.z) * 1.1, 8.0, 22.0)
		else:
			top = _center(rec)
			w = clampf(float(rec.radius) * 2.4, 3.0, 16.0)
			h = clampf(float(rec.radius) * 2.5, 4.0, 14.0)
		var q := _haze[used]
		q.visible = true
		q.global_transform = Transform3D(Basis.from_scale(Vector3(w, h, 1.0)), top + Vector3.UP * h * 0.05)
		q.set_instance_shader_parameter("haze", clampf(rec.intensity, 0.0, 1.0) * (1.0 - smoothstep(90.0, 150.0, d)))
		used += 1
	for i in range(used, _haze.size()):
		_haze[i].visible = false


func _assign_fog(cands: Array) -> void:
	var env: Environment = null
	if Game.terrain and Game.terrain.environment:
		env = Game.terrain.environment.environment
	var want := env != null and env.volumetric_fog_enabled
	var chosen: Array[int] = []
	if want:
		for c in cands:
			var rec: Dictionary = _fires[c[1]]
			if rec.kind == &"building" and chosen.size() < max_fog and c[0] < 260.0:
				chosen.append(c[1])
	while _fogs.size() < chosen.size():
		var fv := FogVolume.new()
		fv.shape = RenderingServer.FOG_VOLUME_SHAPE_ELLIPSOID
		var m := ShaderMaterial.new()
		m.shader = FOG_SHADER
		m.set_shader_parameter("noise_tex", _get_fog_noise())
		fv.material = m
		add_child(fv)
		_fogs.append(fv)
		_fog_owner.append(-1)
	for i in _fogs.size():
		if i < chosen.size():
			var rec: Dictionary = _fires[chosen[i]]
			var bb: AABB = rec.aabb
			var top := _xform(rec) * (bb.position + bb.size * Vector3(0.5, 1.0, 0.5))
			var r := maxf(bb.size.x, bb.size.z) * 0.8
			_fogs[i].size = Vector3(r * 2.0, 70.0, r * 2.0)
			_fogs[i].global_position = top + Vector3.UP * 33.0
			_fogs[i].visible = true
			(_fogs[i].material as ShaderMaterial).set_shader_parameter("density_scale", 0.9 * rec.intensity)
			_fog_owner[i] = chosen[i]
		else:
			_fogs[i].visible = false
			_fog_owner[i] = -1


func _get_fog_noise() -> Texture3D:
	if _fog_noise:
		return _fog_noise
	var nt := NoiseTexture3D.new()
	nt.width = 48
	nt.height = 48
	nt.depth = 48
	nt.seamless = true
	var fn := FastNoiseLite.new()
	fn.noise_type = FastNoiseLite.TYPE_SIMPLEX
	fn.frequency = 0.06
	fn.fractal_octaves = 3
	nt.noise = fn
	_fog_noise = nt
	return nt
