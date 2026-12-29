extends Node3D
## Wildfire: a coarse heat/fuel grid (4 m cells, aligned with the nav grid) over the whole map.
##   fuel   TerrainApi.fuel(x, z) x coherent patchiness, sampled lazily the first time heat
##          reaches a cell (dry grass/brush burn, green grass less, marsh reeds hardly, roads,
##          rock, sand and water not at all).
##   heat   burning cells heat their 8 neighbours (and, in a strong wind, cells further
##          downwind: spotting by embers) by intensity x wind x slope. Heat cools slowly, so
##          ground near a fire stays dry and catches easily; cells heated past half their
##          ignition point dry out for good (their fuel rises). Burnt cells are ash: no reburn.
##   weather rain/storm all but stops it; overcast and night slow it; sandstorm wind feeds it.
## Ignition: fire arrows, fire pots / naphtha, burning buildings and engines, collapses.
## Effects: men in flames burn (sim.damage &"fire") by exposure: a grass front passing over a
## man scorches him (a few hp, a shaken regiment), standing in the flames kills (the burn rate
## ramps up over ~6 s and brush burns hotter than grass; long exposure may set him alight).
## Men on walls, towers and engines above the flames are not touched. Regiments standing in
## formation (holding or shooting) step out of the fire: their anchor shifts to the nearest
## clear ground (ash, bare or unburnt) around them. Buildings and siege engines in the front
## catch fire; the nav cost of burning cells goes up so new paths avoid the front.
## Settlements burn poorly: trampled yards and streets around every building (and the whole
## interior of a walled circuit) have little fuel, so a fire pot in a town burns the building
## it hits and its surroundings but does not sweep the town.
## Visuals (all instanced, no node per cell): flame cards in one MultiMesh whose burn envelope
## is computed in the shader from (t_ignite, duration), so the CPU writes a card only when its
## cell ignites or burns out. The cards loop simulated flipbooks (shaders/fire_card): a wide
## low grass-fire strip per cell (overlapping its neighbours, so the front is one continuous
## ribbon of flame, 0.3-0.8 m in grass) and tall timber flames (1.5-3 m) where brush burns.
## Smoke drifting with the wind, embers, flame licks near the camera, 4 roaming fire lights,
## glowing ash decals right behind the front (the ember line) and smouldering wisps rising
## from it, a burn mask that wilts, blackens and removes grass (world/veg), and char on the
## ground via TerrainApi.burn (batched).
## CPU: the spread step is time-sliced over frames (bounded work per frame).

const P := preload("res://fx/particles.gd")
const Troop := preload("res://sim/troop.gd")
const Unit := preload("res://sim/unit.gd")
## flame-card kinds of shaders/fire_card (fx.gd CARD_*)
const K_GRASS := 0
const K_BIG := 1
const K_SMALL := 2
const FLAME_SHADER := preload("res://fx/shaders/wildfire_flame.gdshader")
const GROUND_SHADER := preload("res://fx/shaders/wildfire_ground.gdshader")
const GROUND_BOX := 2.7          ## cells: glowing ground box per burning cell (tent + warp margin)
const FRONT_SHADER := preload("res://fx/shaders/wildfire_front.gdshader")

const TICK := 0.25               ## game seconds per spread cycle (sliced over the frames)
const CARDS := 2                 ## flame cards per burning cell
const STRIDE := 16               ## floats per card: 12 transform + 4 custom
const SOFT_CAP := 1100           ## beyond this many burning cells the front starves
const HARD_CAP := 2600
const SPREAD := 0.028            ## heat/s a fully burning cell gives a neighbour (calm, flat)
const COOL_TAU := 35.0           ## s: how long pre-heat (dried ground) lingers
const FIRE_DPS := 16.0           ## hp/s to a man standing in full flames (before armour)
const EXPOSE_RAMP := 8.0         ## s in the flames until the burn rate is at its full
const HALO := 13.0               ## m of trampled / cleared ground around a building (walls: 7)
const TOWN_FUEL := 0.3           ## fuel multiplier inside a walled circuit (gardens, yards)
const NAV_COST := 6.0            ## nav weight multiplier under the flames

var fx: Node3D
var enabled := true
var rng := RandomNumberGenerator.new()
var n := 0
var cell := 4.0
var ox := 0.0                    ## world x/z of the grid corner
var oz := 0.0
var fuel := PackedByteArray()    ## 255 = not sampled yet, else fuel * 200 (dried cells up to 254)
var hgt := PackedFloat32Array()
var state := PackedByteArray()   ## 0 unburnt, 1 burning, 2 ash
var heat := PackedFloat32Array()
var bidx := PackedInt32Array()   ## cell -> burning list index (-1)

# burning list (parallel arrays, swap-remove)
var _bc := PackedInt32Array()
var _bt0 := PackedFloat32Array()
var _bdur := PackedFloat32Array()
var _bpk := PackedFloat32Array()
var _blast := PackedFloat32Array()
var _bpos := PackedVector3Array()
var _bnav := PackedFloat32Array()   ## nav weight before the fire (-1 untouched)

# heated (not burning) cells, cooled in slices
var _hl := PackedInt32Array()
var _hin := PackedByteArray()
var _dried := PackedByteArray()  ## 1 once heat has dried the cell out (fuel raised for good)
var _hcur := 0
var _cur := 0                    ## spread slice cursor
var _cool_t := 0.0

# spot flames: small GPU-timed flame cards in a ring (stuck fire arrows, burning debris)
const SPOTS := 384
var _spot_mm: MultiMesh
var _spot_buf := PackedFloat32Array()
var _spot_i := 0
var _spot_dirty := false
# flame cards
var _mm: MultiMesh
var _mmi: MultiMeshInstance3D
var _buf := PackedFloat32Array()
var _cards_dirty := false
# glowing ground under the flames: one projected box per burning cell (shaders/wildfire_ground)
var _gmm: MultiMesh
var _gbuf := PackedFloat32Array()
# the glowing front line: one projected box over the burning area (shaders/wildfire_front)
var _front: MeshInstance3D
var _fmin := Vector3(INF, INF, INF)
var _fmax := Vector3(-INF, -INF, -INF)
var _front_dirty := false
var _front_t := 0.0
# burn mask for the ground cover (R ash, G flames), bound by world/veg
var _mask := PackedByteArray()
var _mask_img: Image
var _mask_tex: ImageTexture
var _mask_dirty := false
var _mask_t := 0.0
# terrain char (TerrainApi.burn), batched
var _char_q := PackedInt32Array()
var _char_t := 0.0
var char_every := 6.0            ## s between TerrainApi.burn batches (each re-uploads the 769² control maps, ~5-8 ms)
# effects bookkeeping
var _fx_t := 0.0                 ## soldiers / buildings / engines (2 Hz)
var _men_cur := 0
var _bld_t := 0.0
var _acc := [0.0, 0.0, 0.0, 0.0]
var _lights: Array[OmniLight3D] = []
var _light_t := 0.0
var _flip := false               ## flipbook flame cards (fx.flame_card_material) in use
# recently burnt cells (ring): smouldering wisps rise from the ember line behind the front
const ASH_RING := 384
var _ash_p := PackedVector3Array()
var _ash_t := PackedFloat32Array()
var _ash_i := 0
var _noise := FastNoiseLite.new()
var _wdir := Vector2(1, 0)
var _ws := 0.4
var _weather := 1.0              ## spread multiplier from the weather (rain ~0.12)
var _wet := 1.0                  ## ignition multiplier from the weather
var _env_t := 0.0
# settlements (see header): per-cell fuel multiplier from building halos and town circuits
var _damp := PackedByteArray()   ## x255, 255 = open country
var _damped := {}                ## building instance id -> true (halo rasterised)
var _town_ready := false
var _town_dirty := false
var town_cells := 0              ## cells inside walled circuits (stats)
var _flee_t := {}                ## regiment instance id -> next step-out check (game s)
var fled_steps := 0              ## regiments stepped out of the fire (stats)
var wf_kills := 0                ## men killed by the wildfire's own burns (not set-alight / pots)
var _nb_off := PackedInt32Array()
var _nb_dx := PackedInt32Array()
var _nb_dz := PackedInt32Array()
var _nb_w := PackedFloat32Array()
var burnt_total := 0
var ignited_total := 0
var cpu_ms := 0.0


func setup(f: Node3D) -> void:
	fx = f
	rng.seed = 911
	_noise.seed = 1291
	_noise.frequency = 1.0 / 18.0
	_noise.fractal_octaves = 2
	var map_size := 1536.0
	if Game.terrain:
		map_size = Game.terrain.map_size
	if Game.nav:
		cell = Game.nav.cell
		n = Game.nav.n
		ox = -Game.nav.half
		oz = -Game.nav.half
	else:
		cell = 4.0
		n = int(ceil(map_size / cell))
		ox = -map_size * 0.5
		oz = -map_size * 0.5
	var nn := n * n
	fuel.resize(nn)
	fuel.fill(255)
	hgt.resize(nn)
	state.resize(nn)
	state.fill(0)
	heat.resize(nn)
	heat.fill(0.0)
	bidx.resize(nn)
	bidx.fill(-1)
	_hin.resize(nn)
	_hin.fill(0)
	_dried.resize(nn)
	_dried.fill(0)
	_damp.resize(nn)
	_damp.fill(255)
	if not Game.building_placed.is_connected(_on_building_placed):
		Game.building_placed.connect(_on_building_placed)
	_mask.resize(nn * 2)
	_mask.fill(0)
	_mask_img = Image.create_from_data(n, n, false, Image.FORMAT_RG8, _mask)
	_mask_tex = ImageTexture.create_from_image(_mask_img)
	_bind_mask()
	# flame cards
	_mm = MultiMesh.new()
	_mm.transform_format = MultiMesh.TRANSFORM_3D
	_mm.use_custom_data = true
	var quad := QuadMesh.new()
	quad.size = Vector2(1, 1)
	_mm.mesh = quad
	_mm.instance_count = 192 * CARDS
	_mm.visible_instance_count = 0
	_buf.resize(_mm.instance_count * STRIDE)
	var mat: ShaderMaterial = fx.flame_card_material()
	_flip = mat != null
	if mat == null:
		mat = ShaderMaterial.new()
		mat.shader = FLAME_SHADER
		mat.set_shader_parameter("noise_tex", fx.textures.get("noise"))
		mat.render_priority = 1
	_ash_p.resize(ASH_RING)
	_ash_t.resize(ASH_RING)
	_ash_t.fill(-1000.0)
	_mmi = MultiMeshInstance3D.new()
	_mmi.name = "WildfireFlames"
	_mmi.multimesh = _mm
	_mmi.material_override = mat
	_mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_mmi.layers = 1 << 2
	_mmi.custom_aabb = AABB(Vector3(-3000, -500, -3000), Vector3(6000, 2000, 6000))
	_mmi.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
	add_child(_mmi)
	_spot_mm = MultiMesh.new()
	_spot_mm.transform_format = MultiMesh.TRANSFORM_3D
	_spot_mm.use_custom_data = true
	_spot_mm.mesh = quad
	_spot_mm.instance_count = SPOTS
	_spot_mm.visible_instance_count = 0
	_spot_buf.resize(SPOTS * STRIDE)
	var smi := MultiMeshInstance3D.new()
	smi.name = "SpotFlames"
	smi.multimesh = _spot_mm
	smi.material_override = mat
	smi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	smi.layers = 1 << 2
	smi.custom_aabb = _mmi.custom_aabb
	smi.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
	add_child(smi)
	_gmm = MultiMesh.new()
	_gmm.transform_format = MultiMesh.TRANSFORM_3D
	_gmm.use_custom_data = true
	var box := BoxMesh.new()
	box.size = Vector3.ONE
	_gmm.mesh = box
	_gmm.instance_count = 192
	_gmm.visible_instance_count = 0
	_gbuf.resize(_gmm.instance_count * STRIDE)
	var gm := ShaderMaterial.new()
	gm.shader = GROUND_SHADER
	gm.set_shader_parameter("noise_tex", fx.textures.get("noise"))
	gm.set_shader_parameter("cell", cell)
	gm.render_priority = -4
	var gmi := MultiMeshInstance3D.new()
	gmi.name = "WildfireGround"
	gmi.multimesh = _gmm
	gmi.material_override = gm
	gmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	gmi.layers = 1 << 2
	gmi.custom_aabb = _mmi.custom_aabb
	gmi.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
	gmi.visible = not Game.flag("fx-procedural")   # the old look had no glowing ground
	add_child(gmi)
	var fm := ShaderMaterial.new()
	fm.shader = FRONT_SHADER
	fm.set_shader_parameter("noise_tex", fx.textures.get("noise"))
	fm.set_shader_parameter("fire_mask", _mask_tex)
	fm.set_shader_parameter("fire_origin", Vector2(ox, oz))
	fm.set_shader_parameter("fire_extent", cell * n)
	fm.set_shader_parameter("cell", cell)
	fm.render_priority = -4
	_front = MeshInstance3D.new()
	_front.name = "WildfireFront"
	_front.mesh = box
	_front.material_override = fm
	_front.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_front.layers = 1 << 2
	_front.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
	_front.visible = false
	add_child(_front)
	for i in 4:
		var l := OmniLight3D.new()
		l.name = "WildfireLight%d" % i
		l.light_color = Color(1.0, 0.46, 0.16)
		l.omni_range = 26.0
		l.omni_attenuation = 1.2
		l.shadow_enabled = false
		l.visible = false
		l.distance_fade_enabled = true
		l.distance_fade_begin = 300.0
		l.distance_fade_length = 100.0
		add_child(l)
		_lights.append(l)
	_update_env(true)


## Grass, forbs and reeds read the burn mask (world/veg); harmless when the world has none.
func _bind_mask() -> void:
	if Game.terrain == null:
		return
	var veg = Game.terrain.get("vegetation")
	if veg != null and veg.has_method("set_fire_mask"):
		veg.set_fire_mask(_mask_tex, Vector2(ox, oz), cell * n)


## A small flame that burns for `dur` seconds at p and dies down (no CPU cost after this call):
## a fire arrow stuck in the ground or a beam, burning debris. Ring of SPOTS cards.
func spot_flame(p: Vector3, w: float, h: float, dur: float, peak := 0.9) -> void:
	var i := _spot_i
	_spot_i = (_spot_i + 1) % SPOTS
	var b := i * STRIDE
	var kind: int = K_BIG if h >= 0.8 else K_SMALL
	if _flip:
		var sz: Vector2 = fx.card_size(kind, w, h)
		w = sz.x
		h = sz.y
	_spot_buf[b] = w
	_spot_buf[b + 1] = 0.0
	_spot_buf[b + 2] = 0.0
	_spot_buf[b + 3] = p.x
	_spot_buf[b + 4] = 0.0
	_spot_buf[b + 5] = h
	_spot_buf[b + 6] = 0.0
	_spot_buf[b + 7] = p.y - 0.05
	_spot_buf[b + 8] = 0.0
	_spot_buf[b + 9] = 0.0
	_spot_buf[b + 10] = 1.0
	_spot_buf[b + 11] = p.z
	_spot_buf[b + 12] = Game.time - 1.0
	_spot_buf[b + 13] = dur
	_spot_buf[b + 14] = kind + rng.randf() * 0.99
	_spot_buf[b + 15] = peak
	_spot_mm.visible_instance_count = maxi(_spot_mm.visible_instance_count, i + 1)
	_spot_dirty = true


func burning_count() -> int:
	return _bc.size()


# ---------------------------------------------------------------------------
# queries
# ---------------------------------------------------------------------------
func cell_of(x: float, z: float) -> int:
	var cx := int((x - ox) / cell)
	var cz := int((z - oz) / cell)
	if cx < 0 or cz < 0 or cx >= n or cz >= n:
		return -1
	return cz * n + cx


## Fire intensity at a world point now (0 none .. ~1.3).
func intensity_at(p: Vector3) -> float:
	var c := cell_of(p.x, p.z)
	if c < 0 or state[c] != 1:
		return 0.0
	return _intensity(bidx[c], Game.time)


func is_burnt(p: Vector3) -> bool:
	var c := cell_of(p.x, p.z)
	return c >= 0 and state[c] == 2


func _intensity(k: int, now: float) -> float:
	var a := now - _bt0[k]
	var d := _bdur[k]
	return _bpk[k] * smoothstep(0.0, 2.5, a) * (1.0 - smoothstep(d * 0.6, d, a))


func _fuel_of(c: int) -> float:
	var b := fuel[c]
	if b == 255:
		var cx := c % n
		var cz := c / n
		var x := ox + (cx + 0.5) * cell
		var z := oz + (cz + 0.5) * cell
		var f := 0.0
		var h := 0.0
		if not _town_ready:
			_town_scan()
		if Game.terrain:
			f = Game.terrain.fuel(x, z) * _damp[c] / 255.0
			if f > 0.0:
				# patchy: coherent variation over ~20-60 m plus per-cell grain
				var pn := _noise.get_noise_2d(x, z)
				f *= clampf(0.88 + pn * 0.55 + rng.randf_range(-0.08, 0.08), 0.25, 1.2)
			h = Game.terrain.height(x, z)
		hgt[c] = h
		b = clampi(int(f * 200.0), 0, 240)
		fuel[c] = b
	return b / 200.0


# ---------------------------------------------------------------------------
# settlements: low fuel around buildings and inside walled towns
# ---------------------------------------------------------------------------
func _town_scan() -> void:
	_town_ready = true
	var eco = Game.economy
	if Game.flag("wf-open-town"):
		return   # dev: settlements burn like open country (tests the step-out / exposure rules)
	if eco == null or not ("buildings" in eco):
		return
	for b: Building in eco.buildings:
		if b.alive:
			_damp_building(b)
	_build_towns()


func _on_building_placed(b: Building) -> void:
	if not _town_ready or b == null:
		return
	_damp_building(b)
	if b.is_wall():
		_town_dirty = true


## Trampled ground around a building: fuel x0.06 at the walls rising to x1 at HALO m.
func _damp_building(b: Building) -> void:
	var id := b.get_instance_id()
	if _damped.has(id) or _damp.is_empty():
		return
	_damped[id] = true
	var halo := 7.0 if b.is_wall() else HALO
	var hx := b.size.x * 0.5
	var hz := b.size.y * 0.5
	var r := Vector2(hx, hz).length() + halo
	var inv := b.basis().inverse()
	var x0 := clampi(int((b.pos.x - r - ox) / cell), 0, n - 1)
	var x1 := clampi(int((b.pos.x + r - ox) / cell), 0, n - 1)
	var z0 := clampi(int((b.pos.z - r - oz) / cell), 0, n - 1)
	var z1 := clampi(int((b.pos.z + r - oz) / cell), 0, n - 1)
	for cz in range(z0, z1 + 1):
		for cx in range(x0, x1 + 1):
			var l := inv * Vector3(ox + (cx + 0.5) * cell - b.pos.x, 0.0, oz + (cz + 0.5) * cell - b.pos.z)
			var dx := maxf(absf(l.x) - hx, 0.0)
			var dz := maxf(absf(l.z) - hz, 0.0)
			var d := sqrt(dx * dx + dz * dz)
			if d >= halo:
				continue
			var c := cz * n + cx
			var v := int(255.0 * lerpf(0.06, 1.0, smoothstep(1.0, halo, d)))
			if v < _damp[c]:
				_set_damp(c, v)


func _set_damp(c: int, v: int) -> void:
	_damp[c] = v
	if state[c] == 0 and fuel[c] != 255:
		fuel[c] = 255   # resample with the new damping


## Walled circuits: wall/tower/gate pieces of a faction chained within 70 m; a cluster of 6+
## pieces enclosing 2500+ m2 is a town whose whole interior (its convex hull) burns poorly.
func _build_towns() -> void:
	_town_dirty = false
	var eco = Game.economy
	if eco == null or not ("buildings" in eco):
		return
	var pts := PackedVector2Array()
	var fac := PackedInt32Array()
	for b: Building in eco.buildings:
		if b.alive and b.is_wall():
			pts.append(Vector2(b.pos.x, b.pos.z))
			fac.append(b.faction)
	var m := pts.size()
	if m < 6:
		return
	var grp := PackedInt32Array()
	grp.resize(m)
	grp.fill(-1)
	var ng := 0
	for i in m:
		if grp[i] >= 0:
			continue
		grp[i] = ng
		var stack := [i]
		while not stack.is_empty():
			var a: int = stack.pop_back()
			for j in m:
				if grp[j] < 0 and fac[j] == fac[a] and pts[a].distance_squared_to(pts[j]) < 4900.0:
					grp[j] = ng
					stack.append(j)
		ng += 1
	town_cells = 0
	var tv := int(255.0 * TOWN_FUEL)
	for g in ng:
		var cl := PackedVector2Array()
		for i in m:
			if grp[i] == g:
				cl.append(pts[i])
		if cl.size() < 6:
			continue
		var hull := Geometry2D.convex_hull(cl)
		var area := 0.0
		var lo := Vector2(INF, INF)
		var hi := -lo
		for i in hull.size():
			var a2 := hull[i]
			var b2 := hull[(i + 1) % hull.size()]
			area += a2.x * b2.y - b2.x * a2.y
			lo = lo.min(a2)
			hi = hi.max(a2)
		if absf(area) * 0.5 < 2500.0:
			continue
		var x0 := clampi(int((lo.x - ox) / cell), 0, n - 1)
		var x1 := clampi(int((hi.x - ox) / cell), 0, n - 1)
		var z0 := clampi(int((lo.y - oz) / cell), 0, n - 1)
		var z1 := clampi(int((hi.y - oz) / cell), 0, n - 1)
		for cz in range(z0, z1 + 1):
			for cx in range(x0, x1 + 1):
				var c := cz * n + cx
				if _damp[c] <= tv:
					continue
				if Geometry2D.is_point_in_polygon(Vector2(ox + (cx + 0.5) * cell, oz + (cz + 0.5) * cell), hull):
					_set_damp(c, tv)
					town_cells += 1


# ---------------------------------------------------------------------------
# ignition API (fx/impacts, destruction, fire.gd and fx.gd call these)
# ---------------------------------------------------------------------------
## A burning thing lands at p (fire arrow ~0.35, torch 0.5, pot 1.0). Adds heat; catches by
## chance (fuel^2 x strength x weather). Returns true if the ground caught.
func ignite_point(p: Vector3, strength := 0.35) -> bool:
	if not enabled:
		return false
	var c := cell_of(p.x, p.z)
	if c < 0 or state[c] != 0:
		return false
	var f := _fuel_of(c)
	if f < 0.05:
		return false
	_add_heat(c, strength * 0.35)
	# a pre-heated (dried) spot catches far more easily
	var pre := clampf(heat[c] * f / _threshold(f), 0.0, 1.0)
	var chance := clampf((0.28 * f * f * strength / 0.35 + pre * 0.6) * _wet, 0.0, 0.95)
	if rng.randf() < chance:
		_ignite(c, clampf(0.6 + strength * 0.5, 0.6, 1.2))
		return true
	return false


## Force fire on every fuelled cell in a disc (naphtha, fire pots, burning collapse).
## strength 0..1: chance per cell (x fuel); heat is added around the rim either way.
func ignite_area(center: Vector3, radius: float, strength := 1.0) -> int:
	if not enabled:
		return 0
	var r := maxf(radius, cell * 0.5)
	var c0 := cell_of(center.x - r, center.z - r)
	var c1 := cell_of(center.x + r, center.z + r)
	if c0 < 0 and c1 < 0:
		return 0
	var x0 := clampi(int((center.x - r - ox) / cell), 0, n - 1)
	var x1 := clampi(int((center.x + r - ox) / cell), 0, n - 1)
	var z0 := clampi(int((center.z - r - oz) / cell), 0, n - 1)
	var z1 := clampi(int((center.z + r - oz) / cell), 0, n - 1)
	var got := 0
	for cz in range(z0, z1 + 1):
		for cx in range(x0, x1 + 1):
			var wx := ox + (cx + 0.5) * cell - center.x
			var wz := oz + (cz + 0.5) * cell - center.z
			var d := sqrt(wx * wx + wz * wz)
			if d > r + cell * 0.5:
				continue
			var c := cz * n + cx
			if state[c] != 0:
				continue
			var f := _fuel_of(c)
			if f < 0.04:
				continue
			_add_heat(c, strength * 0.8)
			if d <= r and rng.randf() < clampf(strength * (0.35 + f) * _wet, 0.0, 1.0):
				_ignite(c, clampf(0.7 + strength * 0.4, 0.7, 1.25))
				got += 1
	return got


## Radiant heat around a burning building/engine footprint (no immediate ignition).
func heat_ring(center: Vector3, half_size: Vector2, yaw: float, amount: float) -> void:
	if not enabled:
		return
	var bas := Basis(Vector3.UP, yaw)
	var ex := half_size.x + 3.0
	var ez := half_size.y + 3.0
	var r := Vector2(ex, ez).length()
	var x0 := clampi(int((center.x - r - ox) / cell), 0, n - 1)
	var x1 := clampi(int((center.x + r - ox) / cell), 0, n - 1)
	var z0 := clampi(int((center.z - r - oz) / cell), 0, n - 1)
	var z1 := clampi(int((center.z + r - oz) / cell), 0, n - 1)
	var inv := bas.inverse()
	for cz in range(z0, z1 + 1):
		for cx in range(x0, x1 + 1):
			var c := cz * n + cx
			if state[c] != 0:
				continue
			var l := inv * Vector3(ox + (cx + 0.5) * cell - center.x, 0.0, oz + (cz + 0.5) * cell - center.z)
			if absf(l.x) > ex or absf(l.z) > ez:
				continue
			var f := _fuel_of(c)
			if f < 0.04:
				continue
			_add_heat(c, amount * rng.randf_range(0.5, 1.5))
			if heat[c] * f > _threshold(f) * rng.randf_range(0.85, 1.3) and _bc.size() < HARD_CAP:
				_ignite(c, 0.9)


func _threshold(f: float) -> float:
	## Heat a cell must reach (times its fuel) to catch: dry grass ~0.58, green ~1.3, reeds ~2.6.
	return 0.5 / maxf(f, 0.05) ** 0.5


func _add_heat(c: int, amount: float) -> void:
	heat[c] += amount
	if _hin[c] == 0:
		_hin[c] = 1
		_hl.append(c)


func _ignite(c: int, peak: float) -> void:
	if state[c] != 0 or _bc.size() >= HARD_CAP:
		return
	var f := _fuel_of(c)
	state[c] = 1
	var k := _bc.size()
	bidx[c] = k
	var cx := c % n
	var cz := c / n
	var p := Vector3(ox + (cx + 0.5) * cell, hgt[c], oz + (cz + 0.5) * cell)
	var dur := (9.0 + 16.0 * f) * rng.randf_range(0.8, 1.3) * lerpf(0.5, 1.0, _weather)
	var now := Game.time
	_bc.append(c)
	_bt0.append(now)
	_bdur.append(dur)
	_bpk.append(clampf(peak * (0.55 + 0.55 * f), 0.25, 1.35))
	_blast.append(now)
	_bpos.append(p)
	_bnav.append(-1.0)
	_fmin = _fmin.min(p)
	_fmax = _fmax.max(p)
	_front_dirty = true
	ignited_total += 1
	_write_cards(k)
	_mask[c * 2 + 1] = 255
	_mask_dirty = true
	if f > 0.25:
		_nav_mark(k, true)


func _extinguish(k: int) -> void:
	## Burning entry k burnt out: ash, char queue, ember decal, then swap-remove.
	var c := _bc[k]
	state[c] = 2
	bidx[c] = -1
	burnt_total += 1
	_mask[c * 2] = 255
	_mask[c * 2 + 1] = 0
	_mask_dirty = true
	_char_q.append(c)
	_nav_mark(k, false)
	var p := _bpos[k]
	_ash_p[_ash_i] = p
	_ash_t[_ash_i] = Game.time
	_ash_i = (_ash_i + 1) % ASH_RING
	if fx.cam_dist(p) < 480.0 and rng.randf() < 0.85:
		var q := p + Vector3(rng.randf_range(-1.2, 1.2), 0.0, rng.randf_range(-1.2, 1.2))
		q.y = fx.ground_y(q)
		fx.decals.ash(q, rng.randf_range(5.5, 7.5), rng.randf_range(35.0, 90.0) * _wet)
	var last := _bc.size() - 1
	if k != last:
		var lc := _bc[last]
		_bc[k] = lc
		_bt0[k] = _bt0[last]
		_bdur[k] = _bdur[last]
		_bpk[k] = _bpk[last]
		_blast[k] = _blast[last]
		_bpos[k] = _bpos[last]
		_bnav[k] = _bnav[last]
		bidx[lc] = k
		var src := last * CARDS * STRIDE
		var dst := k * CARDS * STRIDE
		for j in CARDS * STRIDE:
			_buf[dst + j] = _buf[src + j]
		for j in STRIDE:
			_gbuf[k * STRIDE + j] = _gbuf[last * STRIDE + j]
	_bc.resize(last)
	_bt0.resize(last)
	_bdur.resize(last)
	_bpk.resize(last)
	_blast.resize(last)
	_bpos.resize(last)
	_bnav.resize(last)
	_cards_dirty = true


func _nav_mark(k: int, on: bool) -> void:
	var nav = Game.nav
	if nav == null or nav.grids.is_empty():
		return
	var c := _bc[k]
	var cc := Vector2i(c % n, c / n)
	if nav.n != n:
		return
	var g0: AStarGrid2D = nav.grids[0]
	if g0.is_point_solid(cc):
		return
	if on:
		var old := g0.get_point_weight_scale(cc)
		_bnav[k] = old
		for g: AStarGrid2D in nav.grids:
			if not g.is_point_solid(cc):
				g.set_point_weight_scale(cc, old * NAV_COST)
	elif _bnav[k] > 0.0:
		for g: AStarGrid2D in nav.grids:
			if not g.is_point_solid(cc):
				g.set_point_weight_scale(cc, _bnav[k])
		_bnav[k] = -1.0


## The glowing ground box of burning entry k (basis y along the terrain normal).
## The front-line box spans the burning cells (grown as they ignite, shrunk every few seconds).
func _place_front() -> void:
	_front_dirty = false
	if _front_t <= 0.0:
		_front_t = 3.0
		_fmin = Vector3(INF, INF, INF)
		_fmax = Vector3(-INF, -INF, -INF)
		for p in _bpos:
			_fmin = _fmin.min(p)
			_fmax = _fmax.max(p)
	var on := not _bc.is_empty() and not Game.flag("fx-procedural")
	_front.visible = on
	if not on:
		return
	var pad := Vector3(cell * 3.0, 8.0, cell * 3.0)
	_front.transform = Transform3D(Basis.from_scale(_fmax - _fmin + pad), (_fmin + _fmax) * 0.5)


func _write_ground(k: int, p: Vector3, t0: float, dur: float, pk: float) -> void:
	if k + 1 > _gmm.instance_count:
		var cap := _gmm.instance_count
		while cap < k + 1:
			cap *= 2
		_gmm.instance_count = cap
		_gbuf.resize(cap * STRIDE)
	var nrm: Vector3 = Game.terrain.normal(p.x, p.z) if Game.terrain else Vector3.UP
	var bx := Vector3.RIGHT.slide(nrm).normalized()
	var bz := bx.cross(nrm).normalized()
	var sz := GROUND_BOX * cell    # on the cell grid, unjittered: the tents sum to 1
	var bh := 4.0
	var b := k * STRIDE
	var by := nrm * bh
	bx *= sz
	bz *= sz
	_gbuf[b] = bx.x
	_gbuf[b + 1] = by.x
	_gbuf[b + 2] = bz.x
	_gbuf[b + 3] = p.x
	_gbuf[b + 4] = bx.y
	_gbuf[b + 5] = by.y
	_gbuf[b + 6] = bz.y
	_gbuf[b + 7] = p.y
	_gbuf[b + 8] = bx.z
	_gbuf[b + 9] = by.z
	_gbuf[b + 10] = bz.z
	_gbuf[b + 11] = p.z
	_gbuf[b + 12] = t0
	_gbuf[b + 13] = dur
	_gbuf[b + 14] = rng.randf() * 10.0
	_gbuf[b + 15] = clampf(pk, 0.3, 1.2)


func _write_cards(k: int) -> void:
	var need := (k + 1) * CARDS
	if need > _mm.instance_count:
		var cap := _mm.instance_count
		while cap < need:
			cap *= 2
		_mm.instance_count = cap
		_buf.resize(cap * STRIDE)
	var c := _bc[k]
	var p := _bpos[k]
	var f := _fuel_of(c)
	var t0 := _bt0[k]
	var dur := _bdur[k]
	var pk := _bpk[k]
	# low flames in grass (0.3 m green .. 0.8 m dry), tall ones where brush / scrub burns
	var grass_h := lerpf(0.3, 0.8, clampf((f - 0.1) / 0.6, 0.0, 1.0))
	var brush := clampf((f - 0.8) / 0.35, 0.0, 1.0)
	# the front runs across the spread: away from the burning neighbours (random if none)
	var cx := c % n
	var cz := c / n
	var sp := Vector2.ZERO
	for d in _nb_off.size():
		var nx := cx + _nb_dx[d]
		var nz := cz + _nb_dz[d]
		if nx >= 0 and nz >= 0 and nx < n and nz < n and state[nz * n + nx] == 1:
			sp -= Vector2(_nb_dx[d], _nb_dz[d]).normalized()
	var fa := rng.randf() * TAU if sp.length_squared() < 0.04 else sp.angle() + PI * 0.5
	_write_ground(k, p, t0, dur, pk)
	for j in CARDS:
		var b := (k * CARDS + j) * STRIDE
		var q := p + Vector3(rng.randf_range(-1.3, 1.3), 0.0, rng.randf_range(-1.3, 1.3))
		var kind: int = K_GRASS
		var fh := grass_h * rng.randf_range(0.8, 1.25)
		var fw := rng.randf_range(4.6, 6.2)
		if j == 1 and brush > 0.0 and rng.randf() < 0.25 + 0.75 * brush:
			kind = K_BIG
			fh = lerpf(1.5, 3.0, brush) * rng.randf_range(0.6, 1.2)
			fw = fh * rng.randf_range(0.7, 1.15)
			# shrubs stand where they grew, not on the cell grid
			q = p + Vector3(rng.randf_range(-2.0, 2.0), 0.0, rng.randf_range(-2.0, 2.0))
		q.y = fx.ground_y(q) - 0.05
		var w: float
		var h: float
		if _flip:
			var sz: Vector2 = fx.card_size(kind, fw, fh)
			# on a slope the card's straight foot would float on the downhill side: sink it
			# (the depth fade hides what is under the ground) and make it taller by as much
			var nrm: Vector3 = Game.terrain.normal(q.x, q.z) if Game.terrain else Vector3.UP
			var sink := clampf(0.5 * sz.x * sqrt(maxf(1.0 - nrm.y * nrm.y, 0.0)) / maxf(nrm.y, 0.3), 0.0, 1.6)
			if sink > 0.05:
				q.y -= sink
				sz = fx.card_size(kind, fw, fh + sink)
			w = sz.x
			h = sz.y
		else:
			w = rng.randf_range(2.2, 3.4)
			h = lerpf(0.9, 2.6, clampf((f - 0.3) / 0.7, 0.0, 1.0)) * rng.randf_range(0.7, 1.25)
		# wildfire cards: basis z length 2 (flag); grass strips: basis x along the front
		var front := kind == K_GRASS and _flip
		var a := fa + rng.randf_range(-0.25, 0.25)
		_buf[b] = w * cos(a) if front else w
		_buf[b + 1] = 0.0
		_buf[b + 2] = 0.0
		_buf[b + 3] = q.x
		_buf[b + 4] = 0.0
		_buf[b + 5] = h
		_buf[b + 6] = 0.0
		_buf[b + 7] = q.y
		_buf[b + 8] = w * sin(a) if front else 0.0
		_buf[b + 9] = 0.0
		_buf[b + 10] = 2.0 if _flip else 1.0
		_buf[b + 11] = q.z
		_buf[b + 12] = t0 + rng.randf_range(0.0, 1.2)
		_buf[b + 13] = dur * rng.randf_range(0.8, 1.05)
		_buf[b + 14] = kind + rng.randf() * 0.99
		_buf[b + 15] = pk * rng.randf_range(0.75, 1.1)
	_cards_dirty = true


# ---------------------------------------------------------------------------
# frame
# ---------------------------------------------------------------------------
func update(dt: float, real_dt: float) -> void:
	var t0 := Time.get_ticks_usec()
	_env_t -= real_dt
	if _env_t <= 0.0:
		_env_t = 1.0
		_update_env(false)
		if not _town_ready and Game.time > 0.2:
			_town_scan()
		elif _town_dirty:
			_build_towns()
	if dt > 0.0 and enabled:
		if not _bc.is_empty():
			_spread_slice(dt)
			_effects(dt)
			_emit(dt)
		if not _hl.is_empty():
			_cool_slice(dt)
		if Game.time - _ash_t[(_ash_i + ASH_RING - 1) % ASH_RING] < 60.0:
			_wisps(dt)
		_char_t -= dt
		if _char_t <= 0.0 and not _char_q.is_empty():
			_char_t = char_every
			_flush_char()
	_light_t -= real_dt
	if _light_t <= 0.0:
		_light_t = 0.25
		_place_lights()
	_flicker()
	if _spot_dirty:
		_spot_dirty = false
		RenderingServer.multimesh_set_buffer(_spot_mm.get_rid(), _spot_buf)
	_front_t -= real_dt
	if _front_dirty or _front_t <= 0.0:
		_place_front()
	if _cards_dirty:
		_cards_dirty = false
		_gmm.visible_instance_count = _bc.size()
		if _bc.size() > 0:
			RenderingServer.multimesh_set_buffer(_gmm.get_rid(), _gbuf)
		_mm.visible_instance_count = _bc.size() * CARDS
		if _bc.size() > 0:
			RenderingServer.multimesh_set_buffer(_mm.get_rid(), _buf)
	_mask_t -= real_dt
	if _mask_dirty and _mask_t <= 0.0:
		_mask_t = 0.35
		_mask_dirty = false
		_mask_img.set_data(n, n, false, Image.FORMAT_RG8, _mask)
		_mask_tex.update(_mask_img)
	cpu_ms = lerpf(cpu_ms, (Time.get_ticks_usec() - t0) / 1000.0, 0.05)


func _update_env(first: bool) -> void:
	var atm = Game.terrain.get("atmosphere") if Game.terrain else null
	var w := Vector4(0.8, 0.0, 0.35, 0.0)
	var weather: StringName = &"clear"
	if atm != null:
		w = atm.wind
		weather = atm.weather
	elif first or Engine.get_process_frames() % 4 == 0:
		var g = RenderingServer.global_shader_parameter_get(&"wind")
		if g is Vector4:
			w = g
	_wdir = Vector2(w.x, w.y)
	if _wdir.length_squared() < 1e-4:
		_wdir = Vector2(1, 0)
	_wdir = _wdir.normalized()
	_ws = clampf(w.z + w.w * 0.3, 0.0, 1.3)
	match weather:
		&"storm":
			_weather = 0.12
			_wet = 0.1
		&"overcast":
			_weather = 0.8
			_wet = 0.75
		&"haze":
			_weather = 0.95
			_wet = 0.95
		&"sandstorm":
			_weather = 1.25
			_wet = 1.1
		_:
			_weather = 1.0
			_wet = 1.0
	if Game.terrain and Game.terrain.is_night():
		_weather *= 0.85
		_wet *= 0.85
	# neighbour table: 8 cells + 3 two cells downwind (embers carried by the wind)
	_nb_off.clear()
	_nb_dx.clear()
	_nb_dz.clear()
	_nb_w.clear()
	for dz in range(-1, 2):
		for dx in range(-1, 2):
			if dx == 0 and dz == 0:
				continue
			var d := Vector2(dx, dz)
			var dl := d.length()
			var cosw := d.dot(_wdir) / dl
			var wf := clampf(exp(2.6 * _ws * cosw), 0.12, 6.0)
			_nb_dx.append(dx)
			_nb_dz.append(dz)
			_nb_off.append(dz * n + dx)
			_nb_w.append(SPREAD * wf / dl * _weather)
	if _ws > 0.55:
		var fx2 := int(round(_wdir.x * 2.0))
		var fz2 := int(round(_wdir.y * 2.0))
		for e in [Vector2i(fx2, fz2), Vector2i(fx2 + (1 if fz2 != 0 else 0), fz2 + (1 if fx2 != 0 else 0)),
				Vector2i(fx2 - (1 if fz2 != 0 else 0), fz2 - (1 if fx2 != 0 else 0))]:
			if absi(e.x) < 2 and absi(e.y) < 2:
				continue
			_nb_dx.append(e.x)
			_nb_dz.append(e.y)
			_nb_off.append(e.y * n + e.x)
			_nb_w.append(SPREAD * 0.35 * (_ws - 0.45) * _weather)


func _spread_slice(dt: float) -> void:
	var cnt := _bc.size()
	# each burning cell is processed about once per TICK of game time
	var per := clampi(int(ceil(float(cnt) * dt / TICK)), 1, 260)
	var now := Game.time
	var starve := 1.0 if cnt < SOFT_CAP else float(SOFT_CAP) / float(cnt)
	var nbn := _nb_off.size()
	var i := 0
	while i < per and not _bc.is_empty():
		if _cur >= _bc.size():
			_cur = 0
		var k := _cur
		var c := _bc[k]
		var a := now - _bt0[k]
		if a >= _bdur[k]:
			_extinguish(k)
			i += 1
			continue
		var step := now - _blast[k]
		_blast[k] = now
		var inten := _intensity(k, now)
		if inten > 0.05 and step > 0.0:
			var cx := c % n
			var cz := c / n
			var hc := hgt[c]
			for d in nbn:
				var nx := cx + _nb_dx[d]
				var nz := cz + _nb_dz[d]
				if nx < 0 or nz < 0 or nx >= n or nz >= n:
					continue
				var nc := c + _nb_off[d]
				if state[nc] != 0:
					continue
				var f := _fuel_of(nc)
				if f < 0.04:
					continue
				# uphill spreads faster, downhill slower
				var slope := clampf(1.0 + (hgt[nc] - hc) / cell * 1.6, 0.45, 2.6)
				var hv := heat[nc] + inten * _nb_w[d] * slope * step
				heat[nc] = hv
				if _hin[nc] == 0:
					_hin[nc] = 1
					_hl.append(nc)
				var th := _threshold(f)
				if _dried[nc] == 0 and hv * f > th * 0.5:
					# dried out by the heat: this ground now burns easier, for good
					_dried[nc] = 1
					fuel[nc] = mini(240, fuel[nc] + 16)
				if hv * f > th * rng.randf_range(0.85, 1.25) and rng.randf() < starve:
					_ignite(nc, 0.75 + inten * 0.35)
		_cur += 1
		i += 1


func _cool_slice(dt: float) -> void:
	_cool_t += dt
	var cnt := _hl.size()
	var per := clampi(int(ceil(cnt * dt / 1.0)), 1, 400)
	var decay := exp(-1.0 / COOL_TAU)     # per second; each cell is visited about once a second
	var i := 0
	while i < per and not _hl.is_empty():
		if _hcur >= _hl.size():
			_hcur = 0
		var c := _hl[_hcur]
		if state[c] != 0:
			heat[c] = 0.0
		else:
			heat[c] *= decay
		if heat[c] < 0.02:
			heat[c] = 0.0
			_hin[c] = 0
			var last := _hl.size() - 1
			_hl[_hcur] = _hl[last]
			_hl.resize(last)
		else:
			_hcur += 1
		i += 1


func _flush_char() -> void:
	## Char the ground and burn the shrubs (TerrainApi.burn). Ash cells are merged per 3x3 block
	## (12 m) into one disc each, so the control map is touched (and re-uploaded) once per batch.
	if Game.terrain == null:
		_char_q.clear()
		return
	var blocks := {}
	for c in _char_q:
		var key := ((c / n) / 3) * 4096 + (c % n) / 3
		var acc: Vector3 = blocks.get(key, Vector3.ZERO)
		blocks[key] = acc + Vector3(c % n, c / n, 1.0)
	var calls := 0
	for key in blocks:
		var a: Vector3 = blocks[key]
		var px := ox + (a.x / a.z + 0.5) * cell
		var pz := oz + (a.y / a.z + 0.5) * cell
		Game.terrain.burn(Vector3(px, 0.0, pz), cell * (0.7 + 0.38 * sqrt(a.z)))
		calls += 1
		if calls > 200:
			break
	_char_q.clear()


# ---------------------------------------------------------------------------
# effects on men, buildings and engines (2 Hz, sliced)
# ---------------------------------------------------------------------------
func _effects(dt: float) -> void:
	_fx_t += dt
	var cnt := _bc.size()
	var per := clampi(int(ceil(cnt * dt / 0.5)), 1, 120)
	var now := Game.time
	if Game.sim:
		var i := 0
		while i < per and cnt > 0:
			if _men_cur >= cnt:
				_men_cur = 0
			var k := _men_cur
			_men_cur += 1
			i += 1
			var inten := _intensity(k, now)
			if inten < 0.2:
				continue
			var bp := _bpos[k]
			# grass scorches, brush and dried scrub burn hot
			var fk := lerpf(0.45, 1.0, smoothstep(0.5, 1.1, _fuel_of(_bc[k])))
			var men: Array = Game.sim.query(bp, 2.8)
			for s: Soldier in men:
				if not s.alive or s.user.get("fx.wf_t", -1.0) > now:
					continue
				if s.pos.y > bp.y + 2.2:
					continue   # on a wall walk, a tower or an engine above the flames
				var dx := s.pos.x - bp.x
				var dz := s.pos.z - bp.z
				var edge := 1.0 - 0.65 * smoothstep(1.6, 2.8, sqrt(dx * dx + dz * dz))
				# exposure: seconds in the flames lately (cools off once out of them)
				var last: float = s.user.get("fx.wf_last", -100.0)
				var e: float = s.user.get("fx.wf_e", 0.0)
				e = maxf(0.0, e - maxf(0.0, now - last - 0.5) * 0.8) + 0.45 * edge
				s.user["fx.wf_e"] = e
				s.user["fx.wf_last"] = now
				s.user["fx.wf_t"] = now + 0.45
				var ramp := lerpf(0.2, 1.3, smoothstep(0.8, EXPOSE_RAMP, e))
				# mounted men stand higher above the flames
				var dmg := FIRE_DPS * 0.35 * inten * fk * ramp * edge * (0.6 if s.mount != &"" else 1.0)
				Game.sim.damage(s, dmg, null, Vector3.UP, &"fire")
				if not s.alive:
					wf_kills += 1
					if Game.flag("fxdebug"):
						print("WILDFIRE kill t=%.1f at %s exposure=%.1f s inten=%.2f fuel=%.2f reg_mode=%d" % [now, s.pos, e, inten, _fuel_of(_bc[k]), (s.regiment as Troop).mode if s.regiment is Troop else -1])
				if s.alive and e > 2.5 and rng.randf() < 0.05 * inten * fk:
					Game.sim.impulse(s.pos, 0.3, 0.0, 0.0, -1, &"fire")   # his clothes catch
				var r := s.regiment
				if r:
					if "shock" in r:
						r.set("shock", minf(0.55, float(r.get("shock")) + 0.012 * inten))
					_step_out(r, now)
				if s.alive and float(s.user.get("fx.wf_out", -1.0)) <= now:
					_man_out(s, now)
	_bld_t -= dt
	if _bld_t > 0.0:
		return
	_bld_t = 1.0
	if Game.economy and "buildings" in Game.economy:
		var eco = Game.economy
		for b: Building in eco.buildings:
			if not b.alive or b.node == null:
				continue
			# burning buildings set the grass around them alight
			if b.fire > 0.3:
				heat_ring(b.pos, b.size * 0.5, b.yaw, b.fire * 0.5)
				continue
			var fl: float = eco.flammability(b) if eco.has_method("flammability") else 0.6
			if fl <= 0.0:
				continue
			var hot := _footprint_heat(b, now)
			if hot > 0.3 and rng.randf() < 0.35 * fl * hot:
				eco.ignite(b, 0.12 + 0.1 * hot)
	if Game.sim and "engines" in Game.sim:
		for e: SiegeEngine in Game.sim.engines:
			if not e.alive:
				continue
			if e.fire > 0.3:
				ignite_point(e.pos, 0.3)
				continue
			var it := intensity_at(e.pos)
			if it > 0.3 and "siege" in Game.sim and rng.randf() < 0.5:
				Game.sim.siege.damage_engine(e, 8.0 * it, &"fire")


## A regiment standing in formation (holding or shooting) with men in the flames moves its
## anchor to the nearest clear ground around it (scored over its footprint: burning cells,
## the heated ground the front is about to take, buildings and water). Marching, fighting
## and routing regiments are left to their orders (they are passing through or fleeing).
func _step_out(r: Regiment, now: float) -> void:
	var id := r.get_instance_id()
	if float(_flee_t.get(id, -1.0)) > now:
		return
	_flee_t[id] = now + 1.5
	var t := r as Troop
	if t == null or t.routing or t.anchor_moving or r.siege_engine != null:
		return
	if t.mode != Troop.R_FORM and t.mode != Troop.R_FIRE and t.mode != Troop.R_SKIRMISH:
		return
	if r.order == Regiment.Order.GARRISON or r.order == Regiment.Order.MOVE:
		return
	var bs := t.basis
	var hw := t.width * 0.5 + 1.5
	var hd := t.depth * 0.5 + 1.5
	# the anchor is the front centre; the ranks stand behind it
	var mid := t.anchor - bs.z * (t.depth * 0.5)
	var here := _fire_cost(mid, bs, hw, hd)
	if here < 0.5:
		return
	var best := Vector3.ZERO
	var best_s := here * 40.0
	for dist: float in [8.0, 14.0, 22.0, 32.0]:
		for k in 8:
			var a := k * TAU / 8.0 + t.ayaw
			var o := Vector3(sin(a), 0.0, cos(a)) * dist
			var sc := _fire_cost(mid + o, bs, hw, hd) * 40.0 + dist * 0.6
			if sc < best_s:
				best_s = sc
				best = o
	if best == Vector3.ZERO:
		return
	var na := t.anchor + best
	na.y = Game.sim.grid.height(na.x, na.z) if "grid" in Game.sim else na.y
	t.anchor = na
	t.path = PackedVector3Array()
	t.path_i = 0
	t.path_goal = Vector3.INF
	if r.order == Regiment.Order.NONE or r.order == Regiment.Order.HOLD:
		r.order_pos = na
	fled_steps += 1


## Single men: routing men swerve out of the flames (their flee point is moved for a moment),
## workers and stragglers without a regiment walk out of them.
func _man_out(s: Soldier, now: float) -> void:
	s.user["fx.wf_out"] = now + 1.2
	var u := s as Unit
	if u == null:
		return
	var flee := u.mode == Unit.M_FLEE
	if not flee and not (s.regiment == null and (u.mode == Unit.M_PATH or u.mode == Unit.M_IDLE or u.mode == Unit.M_FORM)):
		return
	var pref := Vector3.ZERO
	if flee:
		pref = u.flee_to - s.pos
		pref.y = 0.0
		pref = pref.normalized() if pref.length_squared() > 1.0 else Vector3.ZERO
	var g = Game.sim.grid if "grid" in Game.sim else null
	var best := Vector3.INF
	var best_s := INF
	for dist: float in [5.0, 9.0, 14.0]:
		for k in 8:
			var a := k * TAU / 8.0
			var d := Vector3(sin(a), 0.0, cos(a))
			var p := s.pos + d * dist
			var c := cell_of(p.x, p.z)
			if c < 0:
				continue
			var cost := 0.0
			if state[c] == 1:
				cost = 1.0
			elif state[c] == 0 and heat[c] > 0.25 and fuel[c] != 255 and fuel[c] > 20:
				cost = 0.35
			if g and g.block[g.cell_of(p.x, p.z)] != 0:
				cost += 3.0
			var sc := cost * 40.0 + dist * 0.5 - 4.0 * d.dot(pref)
			if sc < best_s:
				best_s = sc
				best = p
	if best == Vector3.INF or best_s >= 40.0:
		return
	if flee:
		u.flee_to = best
	else:
		Game.sim.move_soldier(s, best, true)


## Fire risk over a formation footprint (3 x 3 samples): burning 1, heated ground ahead of the
## front 0.35, ash and bare ground 0; blocked ground (buildings, water, cliffs) 0.6 (3 at the centre).
func _fire_cost(mid: Vector3, bs: Basis, hw: float, hd: float) -> float:
	var cost := 0.0
	var g = Game.sim.grid if "grid" in Game.sim else null
	for u: float in [-1.0, 0.0, 1.0]:
		for v: float in [-1.0, 0.0, 1.0]:
			var p: Vector3 = mid + bs.x * (hw * u) + bs.z * (hd * v)
			var c := cell_of(p.x, p.z)
			if c < 0:
				cost += 1.0
				continue
			if state[c] == 1:
				cost += 1.0
			elif state[c] == 0 and heat[c] > 0.25 and fuel[c] != 255 and fuel[c] > 20:
				cost += 0.35
			if g and g.block[g.cell_of(p.x, p.z)] != 0:
				cost += 3.0 if u == 0.0 and v == 0.0 else 0.6
	return cost


func _footprint_heat(b: Building, now: float) -> float:
	var best := 0.0
	var ex := b.size.x * 0.5 + 2.0
	var ez := b.size.y * 0.5 + 2.0
	var bas := b.basis()
	for sx in [-1.0, 0.0, 1.0]:
		for sz in [-1.0, 0.0, 1.0]:
			var p: Vector3 = b.pos + bas * Vector3(ex * sx, 0.0, ez * sz)
			var c := cell_of(p.x, p.z)
			if c >= 0 and state[c] == 1:
				best = maxf(best, _intensity(bidx[c], now))
	return best


# ---------------------------------------------------------------------------
# particles: smoke drifting with the wind, embers, flame licks near the camera
# ---------------------------------------------------------------------------
func _emit(dt: float) -> void:
	var cnt := _bc.size()
	var now := Game.time
	var q: float = fx.particle_quality
	# smoke: a rolling wall along the front, thinning with distance
	_acc[0] += clampf(cnt * 0.32, 0.5, 42.0) * dt * clampf(q, 0.5, 1.2)
	var sn := mini(int(_acc[0]), 8)
	_acc[0] -= sn
	for j in sn:
		var k := rng.randi() % cnt
		var inten := _intensity(k, now)
		if inten < 0.15:
			continue
		var p := _bpos[k] + Vector3(rng.randf_range(-2.0, 2.0), rng.randf_range(1.2, 2.6), rng.randf_range(-2.0, 2.0))
		var dist: float = fx.cam_dist(p)
		var far := clampf(dist / 400.0, 1.0, 2.5)
		var shade := rng.randf_range(0.8, 1.2)
		# grass smoke: pale grey-brown, darker where brush burns
		var f := _fuel_of(_bc[k])
		var base := lerpf(0.42, 0.24, clampf(f - 0.5, 0.0, 0.5) * 2.0)
		var col := Color(base * shade, base * 0.93 * shade, base * 0.85 * shade, 0.42 * clampf(inten + 0.2, 0.3, 1.0))
		var v := Vector3(rng.randf_range(-0.5, 0.5), rng.randf_range(1.2, 2.6) * (0.7 + inten * 0.5), rng.randf_range(-0.5, 0.5))
		fx.parts.emit(P.SMOKE, p, v, col, rng.randf_range(26.0, 42.0), rng.randf_range(2.2, 3.6) * far, -1000.0, 0.6 * inten)
	# near the camera: a thick low rolling wall of pale grass smoke, lit from below by the flames
	_acc[3] += clampf(cnt * 0.5, 0.0, 30.0) * dt * clampf(q, 0.5, 1.2)
	var ln := mini(int(_acc[3]), 5)
	_acc[3] -= ln
	for j in ln:
		var k := rng.randi() % cnt
		if fx.lod(_bpos[k], 80.0, 320.0) <= 0.0:
			continue
		var inten := _intensity(k, now)
		if inten < 0.2:
			continue
		var p := _bpos[k] + Vector3(_wdir.x * 2.0 + rng.randf_range(-2.0, 2.0), rng.randf_range(0.8, 1.8), _wdir.y * 2.0 + rng.randf_range(-2.0, 2.0))
		var g := rng.randf_range(0.5, 0.66)
		var col := Color(g, g * 0.95, g * 0.88, rng.randf_range(0.35, 0.55))
		var v := Vector3(rng.randf_range(-0.3, 0.3), rng.randf_range(0.5, 1.3), rng.randf_range(-0.3, 0.3))
		fx.parts.emit(P.SMOKE, p, v, col, rng.randf_range(12.0, 20.0), rng.randf_range(1.8, 2.8), -1000.0, 0.9 * inten)
	# embers and flame licks only near the camera
	var near_n := mini(cnt, 64)
	_acc[1] += clampf(cnt * 1.2, 0.0, 60.0) * dt * q
	var en := mini(int(_acc[1]), 6)
	_acc[1] -= en
	_acc[2] += clampf(cnt * 2.5, 0.0, 120.0) * dt * q
	var fn := mini(int(_acc[2]), 10)
	_acc[2] -= fn
	for j in en + fn:
		var k := rng.randi() % cnt
		var p := _bpos[k]
		if fx.lod(p, 60.0, 260.0) <= 0.0:
			continue
		var inten := _intensity(k, now)
		if inten < 0.2:
			continue
		var o := p + Vector3(rng.randf_range(-2.0, 2.0), 0.0, rng.randf_range(-2.0, 2.0))
		o.y = fx.ground_y(o) + 0.1
		if j < en:
			var v: Vector3 = Vector3(_wdir.x * _ws * 3.0, rng.randf_range(2.5, 6.0), _wdir.y * _ws * 3.0) + fx.rand_dir() * 1.2
			fx.parts.emit(P.EMBERS, o + Vector3.UP * 0.8, v, Color(1, 1, 1, 1), rng.randf_range(1.5, 4.5), rng.randf_range(0.012, 0.03), -1000.0, rng.randf())
		else:
			var v2 := Vector3(_wdir.x * _ws * 1.2 + rng.randf_range(-0.3, 0.3), rng.randf_range(1.2, 2.4), _wdir.y * _ws * 1.2 + rng.randf_range(-0.3, 0.3))
			# low licks flaring out of the front (the cards carry its body when flipbooks are on)
			var ls := rng.randf_range(0.5, 1.1) * (0.6 + inten * 0.5) * (0.5 if _flip else 1.0)
			fx.parts.emit(P.FLAMES, o, v2 * (0.5 if _flip else 1.0), Color(1, 1, 1, 1), rng.randf_range(0.45, 0.9), ls, -1000.0, rng.randf_range(0.5, 1.0) * inten)
	if near_n == 0:
		return


## Thin smoke wisps from the smouldering ash just behind the front (recently burnt cells).
var _wisp_acc := 0.0
func _wisps(dt: float) -> void:
	var now := Game.time
	_wisp_acc += 16.0 * dt * clampf(fx.particle_quality, 0.5, 1.2)
	var wn := mini(int(_wisp_acc), 4)
	_wisp_acc -= wn
	for j in wn:
		var i := rng.randi() % ASH_RING
		var age := now - _ash_t[i]
		if age > 60.0:
			continue
		var p := _ash_p[i]
		if fx.lod(p, 60.0, 220.0) <= 0.0:
			continue
		var o := p + Vector3(rng.randf_range(-1.8, 1.8), 0.0, rng.randf_range(-1.8, 1.8))
		o.y = fx.ground_y(o) + 0.15
		var k := 1.0 - age / 60.0
		var g := rng.randf_range(0.48, 0.6)
		var col := Color(g, g * 0.98, g * 0.95, 0.08 + 0.2 * k)
		var v := Vector3(_wdir.x * _ws * 0.8, rng.randf_range(0.35, 0.8), _wdir.y * _ws * 0.8)
		fx.parts.emit(P.SMOKE, o, v, col, rng.randf_range(9.0, 15.0), rng.randf_range(0.45, 0.85), -1000.0, 0.0)


# ---------------------------------------------------------------------------
# lights: the three brightest burning spots near the camera, kept apart
# ---------------------------------------------------------------------------
func _place_lights() -> void:
	var cnt := _bc.size()
	var chosen: Array[int] = []
	if cnt > 0 and fx.cam:
		var now := Game.time
		var cands: Array = []
		var step := maxi(1, cnt / 300)
		var k := rng.randi() % step
		while k < cnt:
			var d: float = fx.cam_dist(_bpos[k])
			if d < 320.0:
				var it := _intensity(k, now)
				if it > 0.3:
					cands.append([d / (0.4 + it), k])
			k += step
		cands.sort_custom(func(a: Array, b: Array) -> bool: return a[0] < b[0])
		for cnd in cands:
			var kk: int = cnd[1]
			var ok := true
			for o in chosen:
				if _bpos[o].distance_squared_to(_bpos[kk]) < 18.0 * 18.0:
					ok = false
					break
			if ok:
				chosen.append(kk)
				if chosen.size() >= _lights.size():
					break
	for i in _lights.size():
		var l := _lights[i]
		if i < chosen.size():
			var kk := chosen[i]
			l.visible = true
			l.set_meta("k", kk)
			l.set_meta("c", _bc[kk])
			l.global_position = _bpos[kk] + Vector3.UP * 3.2
		else:
			l.visible = false


func _flicker() -> void:
	var t := Game.time
	for i in _lights.size():
		var l := _lights[i]
		if not l.visible:
			continue
		var c: int = l.get_meta("c", -1)
		if c < 0 or state[c] != 1:
			l.visible = false
			continue
		var it := _intensity(bidx[c], t)
		var fl := 0.8 + 0.12 * sin(t * 11.0 + i * 2.1) + 0.08 * sin(t * 23.3 + i)
		l.light_energy = it * fl * 2.6


func stats() -> Dictionary:
	return {"burning": _bc.size(), "burnt": burnt_total, "heated": _hl.size(), "ignited": ignited_total, "cpu_ms": cpu_ms,
		"town_cells": town_cells, "stepped_out": fled_steps, "kills": wf_kills}
