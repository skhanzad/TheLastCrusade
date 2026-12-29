extends Node3D
## Projectiles: arrows, bolts, stones, boulders and naphtha pots.
## Structure-of-arrays storage, ballistic integration, segment-vs-capsule hits through the
## sim's spatial hash, shields, buildings, siege engines, friendly fire, bouncing/rolling
## boulders that bowl through ranks, and instanced rendering (one MultiMesh per shape).
## Fire arrows (F_FIRE on arrows/bolts): a streaming head flame (one MultiMesh, shaders/
## arrow_flame in fx), smoke/flame/ember trails near the camera (Game.fx.fire_trails), a few
## roaming lights; on impact they light what they hit by chance: men now and then, siege
## engines (hide-covered rams and towers rarely), buildings by flammability (economy
## &"fire_arrow"), and fuelled ground (fx wildfire, via projectile_impact &"fire").

const Unit = preload("res://sim/unit.gd")

const K_ARROW := 0
const K_BOLT := 1
const K_STONE := 2
const K_BOULDER := 3
const K_POT := 4
const KIND_NAMES: Array[StringName] = [&"arrow", &"bolt", &"stone", &"boulder", &"fire"]
const F_FIRE := 1
const F_ROLL := 2
const F_REST := 4
const F_PIERCE := 8
const GRAV := 9.81
const REST_TIME := 120.0
const MAX_REST := 60
## Chance that one fire arrow sets a siege engine alight (wet hides on rams and towers).
const ENGINE_CATCH := {&"BatteringRam": 0.1, &"SiegeTower": 0.16}
const ENGINE_CATCH_DEFAULT := 0.4
## Chance that a fire arrow sets the man it hits alight.
const MAN_CATCH := 0.08

var sim
var count := 0
var _cap := 0
var _kind := PackedByteArray()
var _pos := PackedVector3Array()
var _vel := PackedVector3Array()
var _dmg := PackedFloat32Array()
var _bmul := PackedFloat32Array()
var _fac := PackedInt32Array()
var _age := PackedFloat32Array()
var _flags := PackedInt32Array()
var _splash := PackedFloat32Array()
var _hits := PackedInt32Array()
var _last := PackedInt32Array()
var _id := PackedInt32Array()
var _shooter: Array = []
var _next_id := 0
var _roll_hits := {}
var _resting := 0
var _dbg := false                ## --fxdebug: name the source of every crush / splash death
var _dbg_tally := {}

var _mm_arrow: MultiMesh
var _mm_rock: MultiMesh
var _mm_pot: MultiMesh
var _mm_flame: MultiMesh
var _buf_f := PackedFloat32Array()
var _trail_p := PackedVector3Array()
var _trail_v := PackedVector3Array()
var _pot_p := PackedVector3Array()
var _pot_v := PackedVector3Array()
var _buf_a := PackedFloat32Array()
var _buf_r := PackedFloat32Array()
var _buf_p := PackedFloat32Array()
var _lights: Array[OmniLight3D] = []


func setup(s) -> void:
	sim = s
	_dbg = Game.flag("fxdebug")
	if _dbg:
		Game.soldier_died.connect(_dbg_died)
	_grow(1024)
	_mm_arrow = _make_mm(_arrow_mesh(), _mat(Color(0.55, 0.42, 0.28), 0.8), "Arrows")
	_mm_rock = _make_mm(_rock_mesh(), _mat(Color(0.52, 0.48, 0.42), 0.95), "Stones")
	var pm := SphereMesh.new()
	pm.radius = 0.28
	pm.height = 0.5
	pm.radial_segments = 10
	pm.rings = 6
	var pmat := StandardMaterial3D.new()
	pmat.albedo_color = Color(0.25, 0.12, 0.05)
	pmat.emission_enabled = true
	pmat.emission = Color(1.0, 0.45, 0.1)
	pmat.emission_energy_multiplier = 6.0
	_mm_pot = _make_mm(pm, pmat, "FirePots")
	_mm_flame = _make_flame_mm()
	for i in 6:
		var l := OmniLight3D.new()
		l.light_color = Color(1.0, 0.55, 0.2)
		l.light_energy = 3.0
		l.omni_range = 9.0
		l.visible = false
		add_child(l)
		_lights.append(l)


func _make_flame_mm() -> MultiMesh:
	var quad := QuadMesh.new()
	quad.size = Vector2(1, 1)
	var m := ShaderMaterial.new()
	var sh_path := "res://fx/shaders/arrow_flame.gdshader"
	# simulated torch-flame flipbook (fx/textures/flipbooks); procedural flame without it
	var fb := "res://fx/textures/flipbooks/torch.png"
	var flip := ResourceLoader.exists(fb) and not Game.flag("fx-procedural")
	if not flip:
		sh_path = "res://fx/shaders/arrow_flame_proc.gdshader"
	if ResourceLoader.exists(sh_path):
		m.shader = load(sh_path)
		var nt := "res://fx/textures/noise.png"
		if ResourceLoader.exists(nt):
			m.set_shader_parameter("noise_tex", load(nt))
		if flip:
			var tex: Texture2D = load(fb)
			m.set_shader_parameter("flip_tex", tex)
			m.set_shader_parameter("flip_px", Vector2(tex.get_width(), tex.get_height()) / 8.0)
			var texs = Game.fx.get("textures") if Game.fx else null
			if texs is Dictionary and (texs as Dictionary).get("fb_hdr") is Dictionary:
				m.set_shader_parameter("flip_hdr", float(texs.fb_hdr.get("torch", 4.3)))
	else:
		var sm := StandardMaterial3D.new()
		sm.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		sm.albedo_color = Color(1.0, 0.6, 0.2)
		sm.billboard_mode = BaseMaterial3D.BILLBOARD_ENABLED
		quad.material = sm
		return _make_mm(quad, sm, "FireHeads")
	var mm := _make_mm(quad, m, "FireHeads")
	return mm


func _make_mm(mesh: Mesh, mat: Material, nm: String) -> MultiMesh:
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.mesh = mesh
	mm.instance_count = 256
	mm.visible_instance_count = 0
	if mesh is PrimitiveMesh:
		(mesh as PrimitiveMesh).material = mat
	elif mesh is ArrayMesh:
		(mesh as ArrayMesh).surface_set_material(0, mat)
	var mi := MultiMeshInstance3D.new()
	mi.name = nm
	mi.multimesh = mm
	mi.layers = 4      # render layer 3: Effects
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mi.custom_aabb = AABB(Vector3(-2000, -200, -2000), Vector3(4000, 1400, 4000))
	add_child(mi)
	return mm


func _mat(c: Color, rough: float) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = c
	m.roughness = rough
	m.vertex_color_use_as_albedo = true
	return m


func _arrow_mesh() -> ArrayMesh:
	## Slim arrow along +Z, tip at the origin: shaft, iron head, two crossed fletchings.
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var shaft := Color(0.62, 0.48, 0.30)
	var iron := Color(0.25, 0.25, 0.27)
	var feather := Color(0.85, 0.82, 0.76)
	_box(st, Vector3(-0.014, -0.014, -0.86), Vector3(0.014, 0.014, -0.06), shaft)
	_box(st, Vector3(-0.03, -0.03, -0.12), Vector3(0.03, 0.03, 0.0), iron)
	for k in 2:
		var w := 0.055
		var a := Vector3(-w, 0, -0.86) if k == 0 else Vector3(0, -w, -0.86)
		var b := Vector3(w, 0, -0.86) if k == 0 else Vector3(0, w, -0.86)
		var c := Vector3(w * 0.6, 0, -0.68) if k == 0 else Vector3(0, w * 0.6, -0.68)
		var d := Vector3(-w * 0.6, 0, -0.68) if k == 0 else Vector3(0, -w * 0.6, -0.68)
		for tri in [[a, b, c], [a, c, d], [c, b, a], [d, c, a]]:
			for v in tri:
				st.set_color(feather)
				st.add_vertex(v)
	st.generate_normals()
	return st.commit()


func _box(st: SurfaceTool, lo: Vector3, hi: Vector3, c: Color) -> void:
	var p := [Vector3(lo.x, lo.y, lo.z), Vector3(hi.x, lo.y, lo.z), Vector3(hi.x, hi.y, lo.z), Vector3(lo.x, hi.y, lo.z),
		Vector3(lo.x, lo.y, hi.z), Vector3(hi.x, lo.y, hi.z), Vector3(hi.x, hi.y, hi.z), Vector3(lo.x, hi.y, hi.z)]
	var faces := [[0, 2, 1, 0, 3, 2], [4, 5, 6, 4, 6, 7], [0, 1, 5, 0, 5, 4], [3, 7, 6, 3, 6, 2], [0, 4, 7, 0, 7, 3], [1, 2, 6, 1, 6, 5]]
	for f in faces:
		for idx in f:
			st.set_color(c)
			st.add_vertex(p[idx])


func _rock_mesh() -> ArrayMesh:
	## Lumpy unit-radius rock (displaced sphere).
	var sm := SphereMesh.new()
	sm.radius = 1.0
	sm.height = 2.0
	sm.radial_segments = 10
	sm.rings = 7
	var arr := sm.get_mesh_arrays()
	var verts: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
	var noise := FastNoiseLite.new()
	noise.seed = 77
	noise.frequency = 1.3
	for i in verts.size():
		var v := verts[i]
		var k := 1.0 + noise.get_noise_3dv(v * 1.7) * 0.35
		verts[i] = v * k * Vector3(1.0, 0.85, 1.05)
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var idx: PackedInt32Array = arr[Mesh.ARRAY_INDEX]
	for j in idx.size():
		var v := verts[idx[j]]
		var shade := 0.85 + noise.get_noise_3dv(v * 4.0) * 0.3
		st.set_color(Color(shade, shade * 0.96, shade * 0.9))
		st.add_vertex(v)
	st.generate_normals()
	return st.commit()


func _grow(cap: int) -> void:
	if cap <= _cap:
		return
	_cap = cap
	_kind.resize(cap)
	_pos.resize(cap)
	_vel.resize(cap)
	_dmg.resize(cap)
	_bmul.resize(cap)
	_fac.resize(cap)
	_age.resize(cap)
	_flags.resize(cap)
	_splash.resize(cap)
	_hits.resize(cap)
	_last.resize(cap)
	_id.resize(cap)
	_shooter.resize(cap)


func _kind_code(kind: StringName) -> int:
	match kind:
		&"bolt":
			return K_BOLT
		&"stone":
			return K_STONE
		&"boulder":
			return K_BOULDER
		&"fire", &"carcass":
			return K_POT
	return K_ARROW


# =============================================================================
# Launch
# =============================================================================
func _solve(r: float, dy: float, arc: bool, k: int) -> Vector2:
	## Returns (horizontal speed, vertical speed).
	if r < 0.5:
		return Vector2(0.0, 5.0)
	if arc:
		var th := 0.75
		match k:
			K_ARROW:
				th = clampf(0.3 + r / 450.0, 0.32, 0.8)
			K_STONE, K_POT:
				th = 0.72
			K_BOULDER:
				th = 0.82
			K_BOLT:
				th = 0.25
		for _t in 4:
			var c := cos(th)
			var den := 2.0 * c * c * (r * tan(th) - dy)
			if den > 0.5:
				var v := sqrt(GRAV * r * r / den)
				return Vector2(v * c, v * sin(th))
			th += 0.15
		return Vector2(r * 0.5, 20.0)
	var spd := 58.0 if k == K_ARROW else (85.0 if k == K_BOLT else 45.0)
	var v2 := spd * spd
	var disc := v2 * v2 - GRAV * (GRAV * r * r + 2.0 * dy * v2)
	var th2 := 0.785
	if disc >= 0.0:
		th2 = atan((v2 - sqrt(disc)) / (GRAV * r))
	return Vector2(spd * cos(th2), spd * sin(th2))


func flight_time(dist: float, arc: bool, kind: StringName) -> float:
	var s := _solve(dist, 0.0, arc, _kind_code(kind))
	return dist / maxf(1.0, s.x)


func launch(kind: StringName, from: Vector3, to: Vector3, faction: int, dmg: float, shooter: Soldier = null, arc := true, splash := 0.0, fire := false, bmul := -1.0) -> void:
	var k := _kind_code(kind)
	if count >= _cap:
		_grow(_cap * 2)
	var d := to - from
	var r := Vector2(d.x, d.z).length()
	var sv := _solve(r, d.y, arc, k)
	var hx := d.x / r if r > 0.01 else 0.0
	var hz := d.z / r if r > 0.01 else 0.0
	var vel := Vector3(hx * sv.x, sv.y, hz * sv.x)
	if shooter and shooter.embodied and not fire and k <= K_BOLT:
		fire = _embodied_fire(shooter)
	var i := count
	count += 1
	_kind[i] = k
	_pos[i] = from
	_vel[i] = vel
	_dmg[i] = dmg
	_fac[i] = faction
	_age[i] = 0.0
	var fl := 0
	if fire or k == K_POT:
		fl |= F_FIRE
	if k == K_BOLT:
		fl |= F_PIERCE
	_flags[i] = fl
	_splash[i] = splash if splash > 0.0 else (4.0 if k == K_STONE or k == K_POT else (5.5 if k == K_BOULDER else 0.0))
	_hits[i] = 0
	_last[i] = -1
	_next_id += 1
	_id[i] = _next_id
	_shooter[i] = shooter
	if bmul < 0.0:
		bmul = [0.12, 0.6, 1.5, 3.0, 1.0][k]
		if fire and k == K_ARROW:
			bmul = 0.5
	_bmul[i] = bmul


## The embodied archer shoots fire while his regiment's fire_arrows is on: three of his own
## shots spend one of the regiment's fire volleys.
func _embodied_fire(s: Soldier) -> bool:
	var r := s.regiment
	if r == null or not r.fire_arrows or r.fire_ammo <= 0:
		return false
	var n: int = int(r.user.get("sim.emb_fire", 0)) + 1
	r.user["sim.emb_fire"] = n
	if n % 3 == 0:
		r.fire_ammo -= 1
		if r.fire_ammo <= 0:
			r.fire_arrows = false
	return true


func _remove(i: int) -> void:
	var last := count - 1
	if _kind[i] == K_BOULDER:
		_roll_hits.erase(_id[i])
		if _flags[i] & F_REST:
			_resting -= 1
	if i != last:
		_kind[i] = _kind[last]
		_pos[i] = _pos[last]
		_vel[i] = _vel[last]
		_dmg[i] = _dmg[last]
		_bmul[i] = _bmul[last]
		_fac[i] = _fac[last]
		_age[i] = _age[last]
		_flags[i] = _flags[last]
		_splash[i] = _splash[last]
		_hits[i] = _hits[last]
		_last[i] = _last[last]
		_id[i] = _id[last]
		_shooter[i] = _shooter[last]
	_shooter[last] = null
	count = last


# =============================================================================
# Step
# =============================================================================
func step(dt: float, _now: float) -> void:
	if count == 0:
		_render()
		return
	var hh: PackedFloat32Array = sim.grid.h
	var hn: int = sim.grid.hn
	var half: float = sim._half
	var gn: int = sim._gn
	var heads: PackedInt32Array = sim._heads
	var nxt: PackedInt32Array = sim._nxt
	var px: PackedFloat32Array = sim._px
	var pz: PackedFloat32Array = sim._pz
	var pr: PackedFloat32Array = sim._pr
	var pf: PackedInt32Array = sim._pf
	var bmap: PackedInt32Array = sim.grid.bmap
	var ecell: PackedByteArray = sim.siege.ecell
	var soldiers: Array[Soldier] = sim.soldiers
	var ns := soldiers.size()
	var lim := half - 1.0
	var i := count - 1
	while i >= 0:
		var fl := _flags[i]
		if fl & (F_ROLL | F_REST):
			if fl & F_REST:
				_age[i] += dt
				if _age[i] > REST_TIME:
					_remove(i)
			else:
				_roll(i, dt)
			i -= 1
			continue
		var k := _kind[i]
		var p := _pos[i]
		var v := _vel[i]
		v.y -= GRAV * dt
		var np := p + v * dt
		_age[i] += dt
		if np.x < -lim or np.x > lim or np.z < -lim or np.z > lim or _age[i] > 30.0:
			_remove(i)
			i -= 1
			continue
		var fx := (np.x + half) * 0.5
		var fz := (np.z + half) * 0.5
		var ix := int(fx)
		var iz := int(fz)
		var tx := fx - ix
		var tz := fz - iz
		var k0 := iz * hn + ix
		var gy := lerpf(lerpf(hh[k0], hh[k0 + 1], tx), lerpf(hh[k0 + hn], hh[k0 + hn + 1], tx), tz)
		var consumed := false
		# --- soldiers: only when the missile is low enough to hit a man or rider
		if minf(p.y, np.y) - gy < 3.3 and ns > 0:
			var x0 := clampi(int((minf(p.x, np.x) - 1.0 + half) * 0.5), 0, gn - 1)
			var x1 := clampi(int((maxf(p.x, np.x) + 1.0 + half) * 0.5), 0, gn - 1)
			var z0 := clampi(int((minf(p.z, np.z) - 1.0 + half) * 0.5), 0, gn - 1)
			var z1 := clampi(int((maxf(p.z, np.z) + 1.0 + half) * 0.5), 0, gn - 1)
			var sx := np.x - p.x
			var sz := np.z - p.z
			var sl2 := sx * sx + sz * sz + 0.000001
			var best_j := -1
			var best_t := 2.0
			var fac := _fac[i]
			var young := _age[i] < 0.35
			for cz in range(z0, z1 + 1):
				var row := cz * gn
				for cx in range(x0, x1 + 1):
					var j := heads[row + cx]
					while j >= 0:
						if j < ns and not (young and pf[j] == fac) and j != _last[i]:
							var ox := px[j]
							var oz := pz[j]
							var t := clampf(((ox - p.x) * sx + (oz - p.z) * sz) / sl2, 0.0, 1.0)
							var qx := p.x + sx * t - ox
							var qz := p.z + sz * t - oz
							var rad := pr[j] * 0.8
							if qx * qx + qz * qz < rad * rad and t < best_t:
								var o: Soldier = soldiers[j]
								var qy := p.y + (np.y - p.y) * t
								var top := 3.0 if pr[j] > 0.5 else 1.85
								if qy >= o.pos.y - 0.1 and qy <= o.pos.y + top:
									best_t = t
									best_j = j
						j = nxt[j]
			if best_j >= 0:
				var hp := p.lerp(np, best_t)
				consumed = _hit_soldier(i, soldiers[best_j], hp, v)
				if consumed:
					_remove(i)
					i -= 1
					continue
		# --- buildings
		if np.y < gy + 30.0:
			var c := clampi(iz, 0, gn - 1) * gn + clampi(ix, 0, gn - 1)
			var bi := bmap[c] if c < bmap.size() else 0
			if bi > 0:
				var b: Building = sim.grid.blist[bi - 1] if bi <= sim.grid.blist.size() else null
				if b and b.alive and np.y < b.pos.y + b.height:
					_hit_building(i, b, np, v)
					_remove(i)
					i -= 1
					continue
			# --- siege engines (coarse 8 m mask first)
			var en: int = sim.siege.en
			var ec: int = clampi(int((np.z + half) * 0.125), 0, en - 1) * en + clampi(int((np.x + half) * 0.125), 0, en - 1)
			if ec < ecell.size() and ecell[ec] != 0:
				var e: SiegeEngine = sim.siege.engine_hit(np, _fac[i])
				if e:
					_hit_engine(i, e, np, v)
					_remove(i)
					i -= 1
					continue
		# --- ground
		if np.y <= gy:
			np.y = gy
			if _ground(i, np, v):
				_remove(i)
				i -= 1
				continue
		_pos[i] = np
		_vel[i] = v
		i -= 1
	_render()


func _hit_soldier(i: int, o: Soldier, hp: Vector3, v: Vector3) -> bool:
	## Returns true when the projectile is used up.
	var k := _kind[i]
	var dir := v.normalized()
	var fac := _fac[i]
	var shooter: Soldier = _shooter[i]
	var kind: StringName = KIND_NAMES[k]
	if k == K_STONE or k == K_BOULDER or k == K_POT:
		# a direct hit on a man: explode/crush right here
		_ground(i, Vector3(hp.x, o.pos.y, hp.z), v)
		return _flags[i] & F_ROLL == 0
	# shields block frontal arrows; the embodied player's raised guard too
	var fw := o.forward()
	var dn := dir.x * fw.x + dir.z * fw.z
	var blocked := false
	if o.embodied and o.user.get("avatar.blocking", false):
		var by: float = o.user.get("avatar.block_yaw", o.yaw)
		var arc: float = o.user.get("avatar.block_arc", deg_to_rad(60.0))
		var ang := atan2(-dir.x, -dir.z)
		blocked = absf(wrapf(ang - by, -PI, PI)) < arc
	elif o.shield > 0.0 and dn < -0.3:
		blocked = randf() < o.shield * (0.35 if k == K_BOLT else 1.0) * clampf(-dn * 1.3, 0.0, 1.0)
	if blocked:
		if Game.fx:
			Game.fx.stick_arrow(hp, dir, o)
		Game.projectile_impact.emit(kind, hp, 0.0, fac, &"shield")
		if k == K_BOLT:
			sim.damage(o, _dmg[i] * 0.3, shooter, dir, &"bolt")
			sim.knock(o, dir * 2.0)
		return true
	var dmg := _dmg[i]
	var burning := (_flags[i] & F_FIRE) != 0
	if burning and k == K_ARROW:
		dmg *= 0.8
	sim.damage(o, dmg, shooter, dir, &"bolt" if k == K_BOLT else &"arrow")
	if burning and o.alive and randf() < MAN_CATCH:
		sim.impulse(o.pos, 0.3, 0.0, 0.0, -1, &"fire")     # clothes caught: burns a few seconds
	if fac >= 0 and sim.stats.has(fac):
		sim.stats[fac].hits += 1
	if Game.fx:
		Game.fx.stick_arrow(hp, dir, o)
	if k == K_BOLT:
		sim.knock(o, dir * 6.0 + Vector3.UP * 1.0)
		_hits[i] += 1
		_last[i] = o.idx if o.alive else -1
		_dmg[i] *= 0.65
		_vel[i] = v * 0.8
		return _hits[i] >= 4
	return true


## Stone shot landing among men (realism over a blast radius): a lethal core where it strikes
## (core m), then, for stones, a short bounce / roll lane along its travel (6-10 m long, ~0.8 m
## wide) that hits the men in it hard, and light fragment / dust injuries out to the old splash
## radius. Boulders roll on for real (F_ROLL, roll hits) so they get no synthetic lane.
## Buildings are handled by the caller (unchanged).
func _stone_hits(i: int, p: Vector3, v: Vector3, splash: float, dmg: float, force: float, core: float, lane_on: bool) -> void:
	var d := Vector3(v.x, 0.0, v.z)
	var spd := d.length()
	d = d / spd if spd > 0.5 else Vector3(randf_range(-1, 1), 0.0, randf_range(-1, 1)).normalized()
	var lane := clampf(spd * 0.25, 6.0, 10.0) if lane_on else 0.0
	var qc := p + d * (lane * 0.5)
	var qr := lane * 0.5 + maxf(splash, core) + 1.0
	var n_core := 0
	var n_lane := 0
	var n_frag := 0
	var killed := 0
	for o: Soldier in sim.query(qc, qr):
		if not o.alive:
			continue
		var u := o as Unit
		if u and u.mode == Unit.M_HIDDEN:
			continue
		var rel := o.pos - p
		rel.y = 0.0
		var r := rel.length()
		var along := rel.dot(d)
		var perp := (rel - d * along).length()
		var dir := rel / r if r > 0.05 else d
		var hit := 0.0
		var push := Vector3.ZERO
		var heavy := 80.0 / maxf(80.0, o.mass)
		if r <= core + o.radius * 0.5:
			hit = dmg
			push = (dir * force + Vector3.UP * force * 0.45) * heavy
			n_core += 1
		elif lane > 0.0 and along > 0.0 and along <= lane and perp <= 0.4 + o.radius:
			hit = dmg * lerpf(0.85, 0.45, along / lane)
			push = (d * force * 0.8 + Vector3.UP * force * 0.3) * heavy
			dir = d
			n_lane += 1
		elif r <= splash:
			hit = minf(dmg * 0.08 * (1.0 - r / splash), 13.0) + 2.0
			push = dir * 1.2 * heavy
			n_frag += 1
		else:
			continue
		if _dbg:
			o.user["dbg.src"] = "%s %s by f%d" % [KIND_NAMES[_kind[i]], "core" if hit >= dmg else ("lane" if dir == d and lane > 0.0 else "fragments"), _fac[i]]
		sim.knock(o, push)
		sim.damage(o, hit, null, dir, &"crush")
		if not o.alive:
			killed += 1
	if lane > 0.0 and Game.fx:
		Game.fx.dust(p + d * lane * 0.6, 1.6, 0.6)
	if _dbg and n_core + n_lane + n_frag > 0:
		print("SPLASHDBG %s by f%d at %s: killed %d (core %d, lane %d, fragments %d hit)" % [KIND_NAMES[_kind[i]], _fac[i], p.snapped(Vector3.ONE), killed, n_core, n_lane, n_frag])


## --fxdebug: tag the men a splash is about to hit with its source, so a death (now or on
## landing after the knock) can be traced to the engine's faction and the impact kind.
func _dbg_tag(p: Vector3, r: float, i: int, where: String) -> void:
	if not _dbg:
		return
	var tag := "%s %s by f%d" % [KIND_NAMES[_kind[i]], where, _fac[i]]
	for o: Soldier in sim.query(p, r + 1.0):
		o.user["dbg.src"] = tag


func _dbg_died(s: Soldier, _killer: Soldier, _dir: Vector3, kind: StringName) -> void:
	if kind != &"crush" and kind != &"fire":
		return
	var key := "f%d %s <- %s" % [s.faction, kind, s.user.get("dbg.src", "other (no splash tag)")]
	_dbg_tally[key] = int(_dbg_tally.get(key, 0)) + 1
	print("SPLASHDBG t=%.1f victim f%d %s at %s <- %s | tally %s" % [Game.time, s.faction, kind, s.pos.snapped(Vector3.ONE), s.user.get("dbg.src", "?"), _dbg_tally])


func _hit_building(i: int, b: Building, p: Vector3, v: Vector3) -> void:
	var k := _kind[i]
	var fire := (_flags[i] & F_FIRE) != 0
	var kind: StringName = &"fire" if fire else (&"crush" if k >= K_STONE else KIND_NAMES[k])
	if fire and k <= K_BOLT:
		kind = &"fire_arrow"     # economy: catches by chance x flammability (thatch yes, stone rarely)
	var role: StringName = b.def().get("role", &"")
	var surf: StringName = &"stone" if role in [&"wall", &"tower", &"gate", &"keep", &"wonder"] else &"wood"
	if Game.economy:
		Game.economy.damage_building(b, _dmg[i] * _bmul[i], p, kind, _fac[i])
	if k <= K_BOLT:
		if Game.fx:
			Game.fx.stick_arrow(p, v.normalized())
		Game.projectile_impact.emit(&"fire" if fire else KIND_NAMES[k], p, 0.0, _fac[i], surf)
		return
	var splash := _splash[i]
	Game.projectile_impact.emit(KIND_NAMES[k], p, splash, _fac[i], surf)
	_dbg_tag(p, splash, i, "on building %s" % b.type)
	if k == K_POT:
		sim.impulse(p, splash, 2.0, _dmg[i] * 0.4, _fac[i], &"fire")
	else:
		sim.impulse(p, splash * 0.6, 5.0, _dmg[i] * 0.25, -1, &"crush")
	if Game.fx and k == K_BOULDER:
		Game.fx.debris(p, 10, 0.6, &"stone" if surf == &"stone" else &"wood", 9.0)


func _hit_engine(i: int, e: SiegeEngine, p: Vector3, v: Vector3) -> void:
	var k := _kind[i]
	var fire := (_flags[i] & F_FIRE) != 0
	var kind: StringName = &"fire" if fire else (&"crush" if k >= K_STONE else KIND_NAMES[k])
	if fire and k <= K_BOLT and randf() >= float(ENGINE_CATCH.get(e.type, ENGINE_CATCH_DEFAULT)):
		kind = KIND_NAMES[k]     # the arrow burnt out on wet hides / green timber
	sim.siege.damage_engine(e, _dmg[i] * (3.0 if k >= K_STONE else 0.5), kind, _fac[i])
	if k <= K_BOLT:
		if Game.fx:
			Game.fx.stick_arrow(p, v.normalized())
		Game.projectile_impact.emit(&"fire" if fire else KIND_NAMES[k], p, 0.0, _fac[i], &"wood")
	else:
		Game.projectile_impact.emit(KIND_NAMES[k], p, _splash[i], _fac[i], &"wood")
		_dbg_tag(p, _splash[i], i, "on engine")
		sim.impulse(p, _splash[i], 6.0, _dmg[i] * 0.5, -1, &"fire" if fire else &"crush")


func _ground(i: int, p: Vector3, v: Vector3) -> bool:
	## Missile reached the ground. Returns true when it is consumed (boulders keep rolling).
	var k := _kind[i]
	var fac := _fac[i]
	var surf: StringName = Game.terrain.surface(p.x, p.z) if Game.terrain else &"dirt"
	if k <= K_BOLT:
		if Game.fx and surf != &"water":
			Game.fx.stick_arrow(p, v.normalized())
		Game.projectile_impact.emit(&"fire" if (_flags[i] & F_FIRE) else KIND_NAMES[k], p, 0.0, fac, surf)
		return true
	var splash := _splash[i]
	var dmg := _dmg[i]
	_dbg_tag(p, splash, i, "ground")
	match k:
		K_POT:
			Game.projectile_impact.emit(&"fire", p, splash, fac, surf)
			sim.impulse(p, splash, 2.5, dmg * 0.6, fac, &"fire")
			_buildings_in_splash(p, splash, dmg, &"fire", fac)
			if Game.terrain:
				Game.terrain.scorch(p, splash)
			return true
		K_STONE:
			Game.projectile_impact.emit(&"stone", p, splash, fac, surf)
			_stone_hits(i, p, v, splash, dmg, 7.0, 1.2, surf != &"water")
			_buildings_in_splash(p, splash * 0.5, dmg * 0.5, &"crush", fac)
			if Game.fx:
				Game.fx.dust(p, splash, 1.0)
			return true
		K_BOULDER:
			Game.projectile_impact.emit(&"boulder", p, splash, fac, surf)
			_stone_hits(i, p, v, splash, dmg, 13.0, 1.8, false)   # it rolls on (roll hits)
			_buildings_in_splash(p, splash * 0.5, dmg * 0.5, &"crush", fac)
			if Game.fx:
				Game.fx.dust(p, splash * 1.4, 1.6)
				Game.fx.shake(p, 0.5)
			if Game.terrain:
				Game.terrain.scorch(p, splash * 0.6)
			if surf == &"water":
				return true
			# bounce and roll on
			_flags[i] |= F_ROLL
			var hv := Vector3(v.x, 0.0, v.z) * 0.62
			_vel[i] = Vector3(hv.x, absf(v.y) * 0.18, hv.z)
			_pos[i] = p + Vector3.UP * 0.55
			_roll_hits[_id[i]] = PackedInt32Array()
			if Game.audio:
				Game.audio.play(&"boulder_roll", p)
			return false
	return true


func _buildings_in_splash(p: Vector3, radius: float, dmg: float, kind: StringName, fac: int) -> void:
	if Game.economy == null:
		return
	for b: Building in sim.grid.blist:
		if not b.alive:
			continue
		var cp := b.closest_point(p)
		if Vector2(cp.x - p.x, cp.z - p.z).length() <= radius:
			Game.economy.damage_building(b, dmg * 0.6, p, kind, fac)


func _roll(i: int, dt: float) -> void:
	var p := _pos[i]
	var v := _vel[i]
	var g = sim.grid
	var hx: float = g.height(p.x + 1.0, p.z) - g.height(p.x - 1.0, p.z)
	var hz: float = g.height(p.x, p.z + 1.0) - g.height(p.x, p.z - 1.0)
	v.x -= hx * 0.5 * GRAV * 0.7 * dt
	v.z -= hz * 0.5 * GRAV * 0.7 * dt
	var sp := sqrt(v.x * v.x + v.z * v.z)
	var dec := 2.4 * dt
	if sp <= dec + 0.6:
		_flags[i] = (_flags[i] & ~F_ROLL) | F_REST
		_age[i] = 0.0
		_vel[i] = Vector3.ZERO
		_resting += 1
		if _resting > MAX_REST:
			_evict_oldest_rest()
		return
	v.x *= (sp - dec) / sp
	v.z *= (sp - dec) / sp
	var np := p + Vector3(v.x, 0.0, v.z) * dt
	var gy: float = g.height(np.x, np.z)
	var rad := 0.55
	# airborne bounce phase
	var vy := v.y - GRAV * dt
	var ny := p.y + vy * dt
	if ny <= gy + rad:
		ny = gy + rad
		vy = 0.0
	np.y = ny
	v.y = vy
	# obstacles
	var c: int = g.cell_of(np.x, np.z)
	if g.block[c] == 1:
		_vel[i] = Vector3.ZERO
		_flags[i] = (_flags[i] & ~F_ROLL) | F_REST
		_age[i] = 0.0
		_resting += 1
		return
	var bi: int = g.bmap[c]
	if bi > 0 and bi <= g.blist.size():
		var b: Building = g.blist[bi - 1]
		if b.alive and Game.economy:
			Game.economy.damage_building(b, _dmg[i] * 0.4 * clampf(sp / 12.0, 0.1, 1.0), np, &"crush", _fac[i])
		_vel[i] = Vector3.ZERO
		_flags[i] = (_flags[i] & ~F_ROLL) | F_REST
		_age[i] = 0.0
		_resting += 1
		return
	# bowl through men
	var hits: PackedInt32Array = _roll_hits.get(_id[i], PackedInt32Array())
	var near: Array[Soldier] = sim.query(np, rad + 0.9)
	var fw := Vector3(v.x / sp, 0.0, v.z / sp)
	for o in near:
		if not o.alive or hits.has(o.uid):
			continue
		var u := o as Unit
		if u and u.mode == Unit.M_HIDDEN:
			continue
		hits.append(o.uid)
		if _dbg:
			o.user["dbg.src"] = "boulder rolling by f%d" % _fac[i]
		var side := (o.pos - np)
		side.y = 0.0
		var push := (fw * 0.8 + side.normalized() * 0.4).normalized()
		var f := clampf(sp / 10.0, 0.15, 1.4)
		sim.knock(o, push * sp * 0.75 * (80.0 / maxf(80.0, o.mass)) + Vector3.UP * (3.0 * f if o.mount == &"" else 0.0))
		sim.damage(o, 70.0 * f + 10.0, null, push, &"crush")
		v.x *= 0.93
		v.z *= 0.93
	_roll_hits[_id[i]] = hits
	_pos[i] = np
	_vel[i] = v
	_age[i] += dt


func _evict_oldest_rest() -> void:
	var oldest := -1
	var oa := -1.0
	for i in count:
		if _flags[i] & F_REST and _age[i] > oa:
			oa = _age[i]
			oldest = i
	if oldest >= 0:
		_remove(oldest)


# =============================================================================
# Rendering
# =============================================================================
func _render() -> void:
	var na := 0
	var nr := 0
	var np := 0
	var nf := 0
	for i in count:
		var k := _kind[i]
		if k <= K_BOLT:
			na += 1
			if _flags[i] & F_FIRE and _flags[i] & F_REST == 0:
				nf += 1
		elif k == K_POT:
			np += 1
		else:
			nr += 1
	_ensure(_mm_arrow, na)
	_ensure(_mm_flame, nf)
	if _buf_f.size() < _mm_flame.instance_count * 12:
		_buf_f.resize(_mm_flame.instance_count * 12)
	_trail_p.resize(0)
	_trail_v.resize(0)
	_pot_p.resize(0)
	_pot_v.resize(0)
	var ifl := 0
	_ensure(_mm_rock, nr)
	_ensure(_mm_pot, np)
	if _buf_a.size() < _mm_arrow.instance_count * 12:
		_buf_a.resize(_mm_arrow.instance_count * 12)
	if _buf_r.size() < _mm_rock.instance_count * 12:
		_buf_r.resize(_mm_rock.instance_count * 12)
	if _buf_p.size() < _mm_pot.instance_count * 12:
		_buf_p.resize(_mm_pot.instance_count * 12)
	var ia := 0
	var ir := 0
	var ip := 0
	var li := 0
	for i in count:
		var k := _kind[i]
		var o := _pos[i]
		if k <= K_BOLT:
			var v := _vel[i]
			var vl := v.length()
			var z := v / vl if vl > 0.01 else Vector3.FORWARD
			var x := Vector3(z.z, 0.0, -z.x)
			var xl := x.length()
			if xl < 0.001:
				x = Vector3.RIGHT
			else:
				x /= xl
			var y := z.cross(x)
			var sx := 1.0
			var sz := 1.0
			if k == K_BOLT:
				sx = 3.0
				sz = 2.3
			if _flags[i] & F_FIRE:
				# burning head: flame card just behind the tip, streaming back along the path
				var hp := o - z * (0.12 if k == K_ARROW else 0.25)
				var bf := ifl * 12
				_buf_f[bf] = x.x
				_buf_f[bf + 1] = y.x
				_buf_f[bf + 2] = z.x
				_buf_f[bf + 3] = hp.x
				_buf_f[bf + 4] = x.y
				_buf_f[bf + 5] = y.y
				_buf_f[bf + 6] = z.y
				_buf_f[bf + 7] = hp.y
				_buf_f[bf + 8] = x.z
				_buf_f[bf + 9] = y.z
				_buf_f[bf + 10] = z.z
				_buf_f[bf + 11] = hp.z
				ifl += 1
				_trail_p.append(hp)
				_trail_v.append(_vel[i])
			var b := ia * 12
			_buf_a[b] = x.x * sx
			_buf_a[b + 1] = y.x * sx
			_buf_a[b + 2] = z.x * sz
			_buf_a[b + 3] = o.x
			_buf_a[b + 4] = x.y * sx
			_buf_a[b + 5] = y.y * sx
			_buf_a[b + 6] = z.y * sz
			_buf_a[b + 7] = o.y
			_buf_a[b + 8] = x.z * sx
			_buf_a[b + 9] = y.z * sx
			_buf_a[b + 10] = z.z * sz
			_buf_a[b + 11] = o.z
			ia += 1
		else:
			var rs := 0.3 if k == K_STONE else (0.55 if k == K_BOULDER else 1.0)
			var ang := _age[i] * (4.0 if _flags[i] & F_REST == 0 else 0.0) + float(_id[i])
			var v2 := _vel[i]
			var axis := Vector3(v2.z, 0.0, -v2.x)
			axis = axis.normalized() if axis.length() > 0.01 else Vector3(0.6, 0.0, 0.8)
			if _flags[i] & F_REST:
				ang = float(_id[i])
			var bas := Basis(axis, ang).scaled(Vector3(rs, rs, rs))
			if k == K_POT:
				var b2 := ip * 12
				_write(_buf_p, b2, bas, o)
				ip += 1
				if _flags[i] & F_REST == 0:
					_pot_p.append(o)
					_pot_v.append(_vel[i])
				if li < _lights.size():
					_lights[li].position = o
					_lights[li].light_energy = 3.0
					_lights[li].omni_range = 9.0
					_lights[li].visible = true
					li += 1
			else:
				var b3 := ir * 12
				_write(_buf_r, b3, bas, o)
				ir += 1
	# spare lights follow fire arrows spread through the volley
	if ifl > 0 and li < _lights.size():
		var step := maxi(1, ifl / (_lights.size() - li + 1))
		var j := step / 2
		while j < ifl and li < _lights.size():
			_lights[li].position = _trail_p[j]
			_lights[li].light_energy = 1.4
			_lights[li].omni_range = 7.0
			_lights[li].visible = true
			li += 1
			j += step
	while li < _lights.size():
		_lights[li].visible = false
		li += 1
	_mm_flame.visible_instance_count = ifl
	if ifl > 0:
		_mm_flame.buffer = _buf_f
	if Game.fx and Game.fx.has_method("fire_trails"):
		if ifl > 0:
			Game.fx.fire_trails(_trail_p, _trail_v, 1.0)
		if _pot_p.size() > 0:
			Game.fx.fire_trails(_pot_p, _pot_v, 3.0)
	_mm_arrow.visible_instance_count = ia
	_mm_rock.visible_instance_count = ir
	_mm_pot.visible_instance_count = ip
	if ia > 0:
		_mm_arrow.buffer = _buf_a
	if ir > 0:
		_mm_rock.buffer = _buf_r
	if ip > 0:
		_mm_pot.buffer = _buf_p


func _write(buf: PackedFloat32Array, b: int, bas: Basis, o: Vector3) -> void:
	buf[b] = bas.x.x
	buf[b + 1] = bas.y.x
	buf[b + 2] = bas.z.x
	buf[b + 3] = o.x
	buf[b + 4] = bas.x.y
	buf[b + 5] = bas.y.y
	buf[b + 6] = bas.z.y
	buf[b + 7] = o.y
	buf[b + 8] = bas.x.z
	buf[b + 9] = bas.y.z
	buf[b + 10] = bas.z.z
	buf[b + 11] = o.z


func _ensure(mm: MultiMesh, n: int) -> void:
	if mm.instance_count >= n:
		return
	var cap := mm.instance_count
	while cap < n:
		cap *= 2
	mm.visible_instance_count = 0
	mm.instance_count = cap
