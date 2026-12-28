extends Node3D
## Parties on the campaign map: the leader mounted (lord's own model on a destrier, courser or
## camel), followers drawn from the party's real troops (foot soldiers walk, cavalry ride),
## camel strings for caravans, raiders for bandits, peasants with an ox for villagers. All
## figures are GPU-skinned instances (fig_rig.gd + cmap_figure.gdshader): one draw call per
## model. Faction banner over every lord/caravan/bandit party, route preview for the player's
## party, hover/selection rings. Reads CampaignState only.

const Rig := preload("res://campaign/map/fig_rig.gd")
const Town := preload("res://campaign/map/town_view.gd")
const FIG := preload("res://campaign/map/shaders/cmap_figure.gdshader")
const BANNER := preload("res://campaign/map/shaders/cmap_banner.gdshader")
const RIBBON := preload("res://campaign/map/shaders/cmap_ribbon.gdshader")
const HUMAN_CLIPS := [&"Idle", &"Walk", &"Ride"]
const MOUNT_CLIPS := [&"Idle", &"Walk"]
const FIG_MAX_D := 320.0             ## camera distance beyond which only banners are drawn
const STRIDE := 16                   ## floats per instance (3x4 transform + custom)

var map: Node3D
var state: CampaignState
var _rigs := {}                      ## key -> Rig or null
var _mmi := {}                       ## key -> MultiMeshInstance3D
var _buf := {}                       ## key -> PackedFloat32Array
var _cnt := {}                       ## key -> int
var _track := {}                     ## party id -> {pos, dir, yaw, still, comp, comp_t, h}
var _banner_mm: MultiMesh
var _banner_buf := PackedFloat32Array()
var _banner_mat: ShaderMaterial
var _path_mi: MeshInstance3D
var _path_mat: ShaderMaterial
var _path_key := ""
var _rings := {}                     ## name -> {mi, key}
var _time := 0.0
## 3D route ribbon for the player's party. Off by default: the campaign UI overlay draws the
## route (dashed line with km and time). campaign_map.set_route_preview() switches it on.
var show_route := false
var _h := 0.5                        ## current figure height (km)
var _fig_mats: Array[ShaderMaterial] = []
## --cmap-stress N (bench only): N extra visual-only copies of real parties wander within
## 45 km of the camera target, all in view, to measure the worst case. Never in CampaignState.
var _ghosts: Array = []
var _fig_shadows := true
var _ghost_c := Vector2.ZERO


func build(m: Node3D, s: CampaignState) -> void:
	map = m
	state = s
	var t0 := Time.get_ticks_msec()
	for p in s.parties:
		for sl in _composition(p):
			_rig(sl.body)
			if sl.mount != &"":
				_rig(sl.mount)
	_banner_mat = ShaderMaterial.new()
	_banner_mat.shader = BANNER
	_banner_mm = MultiMesh.new()
	_banner_mm.transform_format = MultiMesh.TRANSFORM_3D
	_banner_mm.use_custom_data = true
	_banner_mm.mesh = Town.banner_mesh()
	_banner_mm.instance_count = 0
	var bmi := MultiMeshInstance3D.new()
	bmi.multimesh = _banner_mm
	bmi.material_override = _banner_mat
	bmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	bmi.custom_aabb = AABB(Vector3(-200, -50, -200), Vector3(m.size_km.x + 400, 300, m.size_km.y + 400))
	add_child(bmi)
	_path_mat = ShaderMaterial.new()
	_path_mat.shader = RIBBON
	_path_mat.set_shader_parameter("kind", 3)
	_path_mat.set_shader_parameter("tint", Color(0.95, 0.82, 0.45, 1.0))
	_path_mat.set_shader_parameter("edge_tint", Color(0.25, 0.12, 0.05, 1.0))
	_path_mat.set_shader_parameter("fade_far", 5000.0)
	_path_mat.set_shader_parameter("depth_bias", 0.01)
	_path_mat.render_priority = 4
	_path_mi = MeshInstance3D.new()
	_path_mi.material_override = _path_mat
	_path_mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(_path_mi)
	for nm in ["hover", "selected", "dest"]:
		var mi := MeshInstance3D.new()
		var mat := StandardMaterial3D.new()
		mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		mat.cull_mode = BaseMaterial3D.CULL_DISABLED
		mat.render_priority = 5
		mat.albedo_color = {"hover": Color(1.0, 0.97, 0.88, 0.65), "selected": Color(0.98, 0.78, 0.30, 0.9),
			"dest": Color(0.98, 0.82, 0.45, 0.85)}[nm]
		mi.material_override = mat
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		mi.mesh = ImmediateMesh.new()
		mi.visible = false
		add_child(mi)
		_rings[nm] = {"mi": mi, "key": ""}
	print("CMAP parties: %d rigs in %d ms" % [_rigs.size(), Time.get_ticks_msec() - t0])


# ------------------------------------------------------------------ rigs
func _rig(key: StringName) -> Rig:
	if _rigs.has(key):
		return _rigs[key]
	var r := Rig.new()
	var ok := false
	if Defs.MOUNTS.has(key) or key == &"Ox":
		var seat: float = Defs.MOUNTS[key].seat if Defs.MOUNTS.has(key) else 1.4
		ok = r.build(key, Defs.ANIMAL_DIR + String(key) + "_far.glb", MOUNT_CLIPS, seat)
	else:
		ok = r.build(key, Defs.far_model_path(key), HUMAN_CLIPS, 0.0)
	if not ok:
		_rigs[key] = null
		return null
	_rigs[key] = r
	var mat := ShaderMaterial.new()
	mat.shader = FIG
	mat.set_shader_parameter("anim_tex", r.anim)
	var cl := PackedVector4Array()
	for i in 4:
		cl.append(r.clips[mini(i, r.clips.size() - 1)] if not r.clips.is_empty() else Vector4(0, 1, 1, 1))
	mat.set_shader_parameter("clips", cl)
	_fig_mats.append(mat)
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_custom_data = true
	mm.mesh = r.mesh
	mm.instance_count = 0
	var mi := MultiMeshInstance3D.new()
	mi.multimesh = mm
	mi.material_override = mat
	mi.custom_aabb = AABB(Vector3(-200, -50, -200), Vector3(map.size_km.x + 400, 300, map.size_km.y + 400))
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if _fig_shadows else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(mi)
	_mmi[key] = mi
	_buf[key] = PackedFloat32Array()
	_cnt[key] = 0
	return r


func _culture(fid: int) -> StringName:
	var f := state.faction(fid)
	return f.culture if f else &"crusader"


## Figures of a party: [{body, mount, role}] (leader first).
func _composition(p: Party) -> Array:
	var out: Array = []
	var cul := _culture(p.faction)
	var sul := cul == &"sultanate"
	match p.kind:
		&"caravan":
			out.append({"body": &"Scribe" if sul else &"Villager", "mount": &"Camel"})
			var n := clampi(2 + p.size() / 12, 2, 5)
			for i in n:
				out.append({"body": &"", "mount": &"Camel"})
			out.append({"body": &"Spearguard" if sul else &"Spearman", "mount": &""})
			if p.size() > 20:
				out.append({"body": &"Bowman" if sul else &"Archer", "mount": &""})
			return out
		&"bandit":
			out.append({"body": &"Axeman", "mount": &"Courser"})
			var n := clampi(int(round(sqrt(float(p.size())) * 0.5)), 1, 5)
			for i in n:
				out.append({"body": &"Bowman" if i % 2 == 1 else &"Axeman", "mount": &""})
			return out
		&"villagers":
			out.append({"body": &"Grower" if sul else &"Farmer", "mount": &""})
			out.append({"body": &"", "mount": &"Ox"})
			out.append({"body": &"Weaver" if sul else &"Villager", "mount": &""})
			return out
	# lords and armies
	var lord := state.lord(p.leader) if p.leader >= 0 else null
	var lm: StringName = lord.model if lord else (&"Emir" if sul else &"Knight")
	out.append({"body": lm, "mount": &"Courser" if sul else &"Destrier"})
	var total := p.size()
	var n := clampi(int(round(sqrt(float(total)) * 0.55)), 1, 8)
	var pool: Array = []
	for t in p.troops:
		var u: Dictionary = Defs.UNITS.get(t.unit, {})
		if u.is_empty():
			continue
		pool.append([int(t.count), u.get("model", &"Spearman"), u.get("mount", &"")])
	pool.sort_custom(func(a, b): return a[0] > b[0])
	if pool.is_empty():
		pool = [[1, &"Spearguard" if sul else &"Spearman", &""]]
	var tot := 0
	for e in pool:
		tot += e[0]
	# allot followers proportionally to troop counts (largest first)
	var left := n
	for e in pool:
		var k := mini(left, maxi(1, int(round(float(n) * e[0] / maxf(1.0, tot)))))
		for i in k:
			out.append({"body": e[1], "mount": e[2]})
		left -= k
		if left <= 0:
			break
	return out


# ------------------------------------------------------------------ per frame
func _push(key: StringName, xf: Transform3D, c: Color) -> void:
	var b: PackedFloat32Array = _buf[key]
	var i: int = _cnt[key]
	var o := i * STRIDE
	if b.size() < o + STRIDE:
		b.resize(maxi(STRIDE * 64, b.size() * 2))
	var bs := xf.basis
	b[o] = bs.x.x
	b[o + 1] = bs.y.x
	b[o + 2] = bs.z.x
	b[o + 3] = xf.origin.x
	b[o + 4] = bs.x.y
	b[o + 5] = bs.y.y
	b[o + 6] = bs.z.y
	b[o + 7] = xf.origin.y
	b[o + 8] = bs.x.z
	b[o + 9] = bs.y.z
	b[o + 10] = bs.z.z
	b[o + 11] = xf.origin.z
	b[o + 12] = c.r
	b[o + 13] = c.g
	b[o + 14] = c.b
	b[o + 15] = c.a
	_buf[key] = b
	_cnt[key] = i + 1


func _flush() -> void:
	for key in _mmi:
		var mm: MultiMesh = (_mmi[key] as MultiMeshInstance3D).multimesh
		var n: int = _cnt[key]
		var b: PackedFloat32Array = _buf[key]
		if mm.instance_count * STRIDE != b.size():
			mm.instance_count = b.size() / STRIDE
		if n > 0:
			mm.buffer = b
		mm.visible_instance_count = n
		(_mmi[key] as MultiMeshInstance3D).visible = n > 0


func figure_height(dist: float) -> float:
	return 0.22 * sqrt(maxf(dist, 4.5) / 4.5)


func update(dt: float) -> void:
	_time += dt
	var dist: float = map.camera_distance()
	_h = figure_height(dist)
	for m in _fig_mats:
		m.set_shader_parameter("time_s", _time)
		m.set_shader_parameter("parchment", smoothstep(520.0, 1000.0, dist) * 0.85)
	_banner_mat.set_shader_parameter("time_s", _time)
	for key in _cnt:
		_cnt[key] = 0
	var cam: Camera3D = map.camera()
	var tgt := Vector2(cam.global_position.x, cam.global_position.z) if cam else Vector2.ZERO
	var look := Vector2.ZERO
	if cam:
		var f := -cam.global_basis.z
		look = Vector2(f.x, f.z).normalized()
	var cull_r := dist * 2.4 + 12.0
	var hov: Dictionary = map.hover
	var sel: Dictionary = map.selected
	var nb := 0
	var bscale := maxf(_h * 1.5, dist * 0.0105)
	var seen := {}
	if Game.args.has("cmap-stress"):
		_stress(dt)
	var plist: Array = state.parties if _ghosts.is_empty() else state.parties + _ghosts
	for p: Party in plist:
		seen[p.id] = true
		var tr: Dictionary = _track.get(p.id, {})
		if tr.is_empty():
			tr = {"pos": p.pos, "dir": Vector2(0, 1), "yaw": 0.0, "still": 9.0, "comp": [], "comp_t": -1.0}
			_track[p.id] = tr
		var mv: Vector2 = p.pos - tr.pos
		if mv.length() > 1e-4:
			tr.dir = mv.normalized()
			tr.still = 0.0
		else:
			tr.still += dt
		tr.pos = p.pos
		var goal_yaw := atan2((tr.dir as Vector2).x, (tr.dir as Vector2).y)
		tr.yaw = lerp_angle(tr.yaw, goal_yaw, 1.0 - exp(-dt * 8.0))
		if not is_shown(p):
			continue
		# cull: ahead of / around the camera
		var rel := p.pos - tgt
		var dd := rel.length()
		if dd > cull_r * 2.5 or (dd > 8.0 and rel.dot(look) < -dd * 0.3 and dd > dist * 0.6):
			continue
		var moving: bool = tr.still < 0.5
		var hl := 0.0
		if (hov.get("kind") == &"party" and hov.get("id") == p.id) or (sel.get("kind") == &"party" and sel.get("id") == p.id):
			hl = 0.6
		var gy: float = map.ground_y(p.pos)
		# banner
		if p.kind != &"villagers":
			var fc := _faction_color(p)
			var em := 0.0
			if p.kind == &"bandit":
				em = 3.0
			elif p.kind == &"lord":
				em = 2.0 if _culture(p.faction) == &"sultanate" else 1.0
			var side := Vector2(cos(tr.yaw), -sin(tr.yaw)) * _h * 0.3
			var by := gy + (_h * 0.62 if dist < FIG_MAX_D else 0.0)
			var bs := bscale * (1.25 if p.state == &"besiege" or p.army == p.id else 1.0)
			var bxf := Transform3D(Basis(Vector3.UP, tr.yaw + PI * 0.5).scaled(Vector3.ONE * bs), Vector3(p.pos.x + side.x, by, p.pos.y + side.y))
			_push_banner(nb, bxf, Color(fc.r, fc.g, fc.b, em))
			nb += 1
		if dist > FIG_MAX_D:
			continue
		if tr.comp_t < 0.0 or _time - tr.comp_t > 4.0:
			tr.comp = _composition(p)
			tr.comp_t = _time
		_draw_party(p, tr, gy, moving, hl)
	_flush()
	# figure shadows only where they read (close zoom): 4 shadow splits would otherwise draw
	# every figure up to five times
	var shad := dist < 30.0
	if shad != _fig_shadows:
		_fig_shadows = shad
		for key in _mmi:
			(_mmi[key] as MultiMeshInstance3D).cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if shad else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_banner_mm.instance_count = nb
	if nb > 0:
		_banner_mm.buffer = _banner_buf.slice(0, nb * STRIDE)
	if Engine.get_process_frames() % 120 == 0:
		for id in _track.keys():
			if not seen.has(id):
				_track.erase(id)
	_update_path(dist)
	_update_rings(dist)


func _stress(dt: float) -> void:
	if _ghosts.is_empty() and not state.parties.is_empty():
		_ghost_c = map._target
		var rng := RandomNumberGenerator.new()
		rng.seed = 7
		var srcs: Array = state.parties.filter(func(q: Party) -> bool: return q.kind != &"villagers" or rng.randf() < 0.3)
		for i in int(Game.arg("cmap-stress", "150")):
			var src: Party = srcs[i % srcs.size()]
			var g := Party.new()
			g.id = -1000 - i
			g.kind = src.kind
			g.name = src.name
			g.faction = src.faction
			g.leader = src.leader
			g.troops = src.troops
			g.state = &"move"
			g.pos = _ghost_c + Vector2(rng.randf_range(-40.0, 40.0), rng.randf_range(-40.0, 40.0))
			g.user = {"gdir": Vector2.from_angle(rng.randf() * TAU), "gt": rng.randf_range(5.0, 20.0)}
			_ghosts.append(g)
		print("CMAP_STRESS %d ghost parties around %s (+%d real)" % [_ghosts.size(), str(_ghost_c), state.parties.size()])
	for g: Party in _ghosts:
		g.user.gt -= dt
		var off: Vector2 = g.pos - _ghost_c
		if g.user.gt <= 0.0 or off.length() > 45.0:
			g.user.gdir = (-off.normalized()).rotated(randf_range(-1.2, 1.2)) if off.length() > 45.0 else Vector2.from_angle(randf() * TAU)
			g.user.gt = randf_range(5.0, 20.0)
		if g.user.gt > 2.0:
			g.pos += (g.user.gdir as Vector2) * 0.25 * dt


func _faction_color(p: Party) -> Color:
	if p.kind == &"bandit":
		return Color(0.18, 0.16, 0.14)
	var f := state.faction(p.faction)
	return f.color if f else Color(0.5, 0.45, 0.4)


func _push_banner(i: int, xf: Transform3D, c: Color) -> void:
	var o := i * STRIDE
	if _banner_buf.size() < o + STRIDE:
		_banner_buf.resize(maxi(STRIDE * 64, _banner_buf.size() * 2))
	var bs := xf.basis
	var vals := [bs.x.x, bs.y.x, bs.z.x, xf.origin.x, bs.x.y, bs.y.y, bs.z.y, xf.origin.y, bs.x.z, bs.y.z, bs.z.z, xf.origin.z, c.r, c.g, c.b, c.a]
	for k in STRIDE:
		_banner_buf[o + k] = vals[k]


func _draw_party(p: Party, tr: Dictionary, gy: float, moving: bool, hl: float) -> void:
	var comp: Array = tr.comp
	if comp.is_empty():
		return
	var sc := _h / 2.4
	var yaw: float = tr.yaw
	var fwd := Vector2(sin(yaw), cos(yaw))
	var right := Vector2(cos(yaw), -sin(yaw))
	var spd := clampf(p.speed / 25.0, 0.85, 1.5)
	var row := 0.0
	var col := 0
	for i in comp.size():
		var sl: Dictionary = comp[i]
		var mounted: bool = sl.mount != &""
		var pos := p.pos
		var fy := yaw
		if i > 0:
			if moving:
				if col == 0:
					row += (1.05 if mounted else 0.72)
				var lat := (-0.42 if col == 0 else 0.42) if comp.size() > 2 else 0.0
				pos = p.pos - fwd * (row * _h) + right * (lat * _h)
				col = (col + 1) % 2
			else:
				var a := TAU * (i - 1) / maxf(1.0, comp.size() - 1.0) + float(p.id % 7)
				var r := _h * (0.95 if mounted else 0.75) * (1.0 + 0.25 * float((i - 1) / 6))
				pos = p.pos + Vector2(cos(a), sin(a)) * r
				fy = yaw + sin(float(p.id * 13 + i)) * 0.8
		var y := gy if i == 0 else float(map.ground_y(pos))
		var base := Transform3D(Basis(Vector3.UP, fy).scaled(Vector3.ONE * sc), Vector3(pos.x, y, pos.y))
		var phase := fposmod(float(p.id) * 0.137 + float(i) * 0.291, 1.0)
		if mounted:
			var mr := _rig(sl.mount)
			if mr == null:
				continue
			var mclip := float(mr.clip_ids.get(&"Walk" if moving else &"Idle", 0))
			_push(sl.mount, base, Color(mclip, phase, spd, hl))
			if sl.body != &"":
				var br := _rig(sl.body)
				if br:
					var off := mr.seat - br.hips
					off.x = 0.0
					var rclip := float(br.clip_ids.get(&"Ride", br.clip_ids.get(&"Idle", 0)))
					_push(sl.body, base * Transform3D(Basis.IDENTITY, off), Color(rclip, phase, spd, hl))
		else:
			var br := _rig(sl.body)
			if br == null:
				continue
			var clip := float(br.clip_ids.get(&"Walk" if moving else &"Idle", 0))
			_push(sl.body, base, Color(clip, phase, spd, hl))


# ------------------------------------------------------------------ route preview
func _update_path(dist: float) -> void:
	var me := state.player_party()
	if not show_route or me == null or me.path.size() == 0 or me.path_i >= me.path.size() or not is_shown(me):
		_path_mi.visible = false
		_rings.dest.mi.visible = false
		_path_key = ""
		return
	var hw := clampf(dist * 0.0028, 0.035, 3.0)
	var key := "%d|%d|%.2f|%.2f|%.3f" % [me.path.size(), me.path_i, me.path[me.path.size() - 1].x, me.path[me.path.size() - 1].y, hw]
	var moved: bool = _path_mi.has_meta("from") and (_path_mi.get_meta("from") as Vector2).distance_to(me.pos) > hw * 2.0
	if key != _path_key or moved:
		_path_key = key
		_path_mi.set_meta("from", me.pos)
		var pts := PackedVector2Array([me.pos])
		for i in range(me.path_i, me.path.size()):
			pts.append(me.path[i])
		_path_mi.mesh = _ribbon(_resample(pts, maxf(0.25, hw * 2.0)), hw)
	_path_mi.visible = true
	var end := me.path[me.path.size() - 1]
	_ring("dest", end, maxf(_h * 0.5, hw * 3.0), hw * 0.6)


func _resample(pts: PackedVector2Array, step: float) -> PackedVector2Array:
	var out := PackedVector2Array()
	for k in pts.size():
		if k > 0:
			var a := pts[k - 1]
			var b := pts[k]
			var n := int(a.distance_to(b) / step)
			for j in range(1, n):
				out.append(a.lerp(b, float(j) / n))
		out.append(pts[k])
	return out


func _ribbon(pts: PackedVector2Array, hw: float) -> ArrayMesh:
	var v := PackedVector3Array()
	var nm := PackedVector3Array()
	var uv := PackedVector2Array()
	var idx := PackedInt32Array()
	var n := pts.size()
	var along := 0.0
	for k in n:
		var t := (pts[mini(k + 1, n - 1)] - pts[maxi(k - 1, 0)]).normalized()
		var side := Vector2(-t.y, t.x) * hw
		if k > 0:
			along += pts[k].distance_to(pts[k - 1])
		for s in [-1.0, 1.0]:
			var q: Vector2 = pts[k] + side * s
			v.append(Vector3(q.x, float(map.height(q)) + hw * 0.3, q.y))
			nm.append(Vector3.UP)
			uv.append(Vector2(0.0 if s < 0.0 else 1.0, along / (hw * 8.0)))
		if k > 0:
			var a := (k - 1) * 2
			idx.append_array([a, a + 1, a + 3, a, a + 3, a + 2])
	var m := ArrayMesh.new()
	if n < 2:
		return m
	var arr := []
	arr.resize(Mesh.ARRAY_MAX)
	arr[Mesh.ARRAY_VERTEX] = v
	arr[Mesh.ARRAY_NORMAL] = nm
	arr[Mesh.ARRAY_TEX_UV] = uv
	arr[Mesh.ARRAY_INDEX] = idx
	m.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)
	return m


# ------------------------------------------------------------------ rings
func _update_rings(dist: float) -> void:
	for nm in ["hover", "selected"]:
		var d: Dictionary = map.hover if nm == "hover" else map.selected
		if d.is_empty() or (nm == "hover" and d == map.selected):
			_rings[nm].mi.visible = false
			continue
		var c := Vector2.INF
		var r := 0.0
		if d.kind == &"party":
			var p := state.party(d.id)
			if p and is_shown(p):
				c = p.pos
				r = _h * 0.95 if dist < FIG_MAX_D else dist * 0.012
		elif d.kind == &"settlement":
			var s := state.settlement(d.id)
			if s:
				c = s.pos
				r = maxf(float(map.towns.site_radius(s)) + 0.35, dist * 0.012)
		if c == Vector2.INF:
			_rings[nm].mi.visible = false
			continue
		_ring(nm, c, r, maxf(r * 0.09, dist * 0.0012))


func _ring(nm: String, c: Vector2, r: float, w: float) -> void:
	var rg: Dictionary = _rings[nm]
	var mi: MeshInstance3D = rg.mi
	mi.visible = true
	var key := "%.3f|%.3f|%.3f" % [c.x, c.y, r]
	if key == rg.key:
		return
	rg.key = key
	var im: ImmediateMesh = mi.mesh
	im.clear_surfaces()
	im.surface_begin(Mesh.PRIMITIVE_TRIANGLE_STRIP)
	var n := 48
	for k in n + 1:
		var a := TAU * k / n
		var d := Vector2(cos(a), sin(a))
		for rr in [r - w, r + w]:
			var q: Vector2 = c + d * rr
			im.surface_set_normal(Vector3.UP)
			im.surface_add_vertex(Vector3(q.x, float(map.height(q)) + w * 0.6 + 0.01, q.y))
	im.surface_end()


# ------------------------------------------------------------------ queries
func is_shown(p: Party) -> bool:
	return p.visible and p.state != &"in_settlement"


func anchor(p: Party, f: float) -> Vector3:
	var dist: float = map.camera_distance()
	var h := figure_height(dist)
	var top := h * 0.62 + maxf(h * 1.5, dist * 0.0105) if dist < FIG_MAX_D else maxf(h * 1.5, dist * 0.0105)
	return Vector3(p.pos.x, float(map.ground_y(p.pos)) + top * f, p.pos.y)


func pick_radius_px(p: Party, cam: Camera3D) -> float:
	var d := cam.global_position.distance_to(anchor(p, 0.45))
	var vh := float(cam.get_viewport().get_visible_rect().size.y)
	var px := figure_height(map.camera_distance()) / maxf(d * tan(deg_to_rad(cam.fov * 0.5)), 0.001) * vh * 0.5
	return maxf(22.0, px * 0.9)
