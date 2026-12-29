class_name TerrainApi
extends Node3D
## CONTRACT for the world module (res://world/world.gd must `extends TerrainApi`).
## This base is also a minimal working fallback: rolling noise hills, one sun, flat colour.
## Owns: heightfield, ground collision (layer 1), water, sky/sun/fog/day cycle,
## vegetation, resource node placement (Game.resource_nodes), ambient life.

var map_size := 1536.0
var water_level := -1000.0      ## global still-water level (sea/lake); rivers via is_water()
var biome: StringName = &"levant"
var sun: DirectionalLight3D
var environment: WorldEnvironment

# baseline heightfield
var _res := 2.0
var _n := 0
var _h := PackedFloat32Array()


## Build the whole world for this setup. May `await` frames; emit Game.loading_progress.
func build(setup: BattleSetup) -> void:
	map_size = setup.map_size
	biome = setup.biome
	_res = 2.0
	_n = int(map_size / _res) + 1
	_h.resize(_n * _n)
	var noise := FastNoiseLite.new()
	noise.seed = setup.seed
	noise.frequency = 0.0022
	noise.fractal_octaves = 4
	var half := map_size * 0.5
	for j in _n:
		for i in _n:
			var x := -half + i * _res
			var z := -half + j * _res
			_h[j * _n + i] = noise.get_noise_2d(x, z) * 14.0
	_build_mesh()
	_build_collision()
	_build_light()


func height(x: float, z: float) -> float:
	if _n == 0:
		return 0.0
	var half := map_size * 0.5
	var fx := clampf((x + half) / _res, 0.0, _n - 1.001)
	var fz := clampf((z + half) / _res, 0.0, _n - 1.001)
	var i := int(fx)
	var j := int(fz)
	var tx := fx - i
	var tz := fz - j
	var a := _h[j * _n + i]
	var b := _h[j * _n + i + 1]
	var c := _h[(j + 1) * _n + i]
	var d := _h[(j + 1) * _n + i + 1]
	return lerpf(lerpf(a, b, tx), lerpf(c, d, tx), tz)


func normal(x: float, z: float) -> Vector3:
	var e := 1.0
	return Vector3(height(x - e, z) - height(x + e, z), 2.0 * e, height(x, z - e) - height(x, z + e)).normalized()


func ground(p: Vector3) -> Vector3:
	return Vector3(p.x, height(p.x, p.z), p.z)


func slope(x: float, z: float) -> float:
	## 0 flat .. 1 vertical
	return 1.0 - normal(x, z).y


func is_water(x: float, z: float) -> bool:
	return height(x, z) < water_level


func water_depth(x: float, z: float) -> float:
	return maxf(0.0, water_level - height(x, z))


## &"grass" &"dry" &"sand" &"rock" &"dirt" &"road" &"mud" &"water" &"field"
func surface(x: float, z: float) -> StringName:
	if is_water(x, z):
		return &"water"
	return &"rock" if slope(x, z) > 0.4 else &"grass"


## How readily the ground at (x, z) burns, 0..1: dry grass and brush ~0.9, green grass
## ~0.55, ripe fields 0.8, marsh reeds 0.35 (wet), mud/water/road/rock/sand ~0. Areas already
## heated by nearby fire burn easier: the fire module scales this by its own heat field.
func fuel(x: float, z: float) -> float:
	match surface(x, z):
		&"dry":
			return 0.9
		&"grass":
			return 0.55
		&"field":
			return 0.8
		&"dirt":
			return 0.2
		&"sand":
			return 0.08
	return 0.0


## Fire burnt the ground here: remove or char grass and brush, blacken the ground. Default: scorch.
func burn(center: Vector3, radius: float) -> void:
	scorch(center, radius)


## Ground speed multiplier for a soldier on foot at (x, z): 1 firm ground; mud/marsh 0.55;
## wading by depth (0.3 m ~0.8, 0.8 m ~0.45); sand 0.85; ploughed field 0.92.
## Mounted troops bog down harder in mud: the sim applies g * (0.55 + 0.45 * g) for cavalry.
func ground_speed(x: float, z: float) -> float:
	var d := water_depth(x, z)
	if d > 0.05:
		return clampf(1.0 - d * 0.7, 0.3, 1.0)
	match surface(x, z):
		&"mud":
			return 0.55
		&"sand":
			return 0.85
		&"field":
			return 0.92
	return 1.0


## ground_speed baked on an n x n grid of `cell`-metre cells covering [-half, half]^2,
## row-major (rows along z), as bytes (speed * 255). Called once per battle by the sim (after
## build). This default samples ground_speed every 8 m at most; the world module should override
## it with a fast full-resolution version reading its own masks (marsh, mud, water, fords).
func bake_ground_speed(n: int, half: float, cell: float) -> PackedByteArray:
	var out := PackedByteArray()
	out.resize(n * n)
	out.fill(255)
	var step := maxi(1, int(ceil(8.0 / cell)))
	var cz := 0
	while cz < n:
		var cx := 0
		var z := -half + (cz + step * 0.5) * cell
		while cx < n:
			var x := -half + (cx + step * 0.5) * cell
			var g := ground_speed(x, z)
			if g < 0.995:
				var b := clampi(int(g * 255.0), 0, 255)
				for j in range(cz, mini(cz + step, n)):
					for i in range(cx, mini(cx + step, n)):
						out[j * n + i] = b
			cx += step
		cz += step
	return out


func in_bounds(p: Vector3, margin := 0.0) -> bool:
	var h := map_size * 0.5 - margin
	return absf(p.x) <= h and absf(p.z) <= h


func clamp_to_map(p: Vector3, margin := 4.0) -> Vector3:
	var h := map_size * 0.5 - margin
	return Vector3(clampf(p.x, -h, h), p.y, clampf(p.z, -h, h))


## Ray against the heightfield. Returns Vector3.INF on miss.
func pick(origin: Vector3, dir: Vector3, max_dist := 6000.0) -> Vector3:
	var t := 0.0
	var step := 2.0
	var prev := origin
	while t < max_dist:
		var p := origin + dir * t
		if p.y < height(p.x, p.z):
			# refine by bisection
			var lo := prev
			var hi := p
			for _i in 12:
				var mid := (lo + hi) * 0.5
				if mid.y < height(mid.x, mid.z):
					hi = mid
				else:
					lo = mid
			return hi
		prev = p
		step = clampf((p.y - height(p.x, p.z)) * 0.5, 0.5, 25.0)
		t += step
	return Vector3.INF


## One start per side (index = faction id): {"pos": Vector3, "yaw": float (facing the enemy)}.
func start_slots() -> Array:
	var d := map_size * 0.33
	var a := ground(Vector3(-d, 0, -d))
	var b := ground(Vector3(d, 0, d))
	return [{"pos": a, "yaw": atan2(b.x - a.x, b.z - a.z)}, {"pos": b, "yaw": atan2(a.x - b.x, a.z - b.z)}]


## Can a footprint go here (terrain only: slope, water, bounds)? Economy checks overlaps.
func can_build(center: Vector3, size: Vector2, yaw: float) -> bool:
	if not in_bounds(center, size.length()):
		return false
	var b := Basis(Vector3.UP, yaw)
	var lo := INF
	var hi := -INF
	for sx in [-0.5, 0.0, 0.5]:
		for sz in [-0.5, 0.0, 0.5]:
			var p: Vector3 = center + b * Vector3(size.x * sx, 0, size.y * sz)
			if is_water(p.x, p.z):
				return false
			var h := height(p.x, p.z)
			lo = minf(lo, h)
			hi = maxf(hi, h)
	return hi - lo < 3.5


## Level the ground under a footprint (optional; baseline does nothing).
func flatten(_center: Vector3, _size: Vector2, _yaw: float) -> void:
	pass


## Remove vegetation/props in a radius (buildings placed, craters).
func clear_area(_center: Vector3, _radius: float) -> void:
	pass


## Burn/crater mark on the ground (optional).
func scorch(_pos: Vector3, _radius: float) -> void:
	pass


# ---------------------------------------------------------------------------
# baseline visuals
# ---------------------------------------------------------------------------
## Water surface height at (x, z), or -INF where dry (rivers, fords, sea).
func water_surface(x: float, z: float) -> float:
	return water_level if is_water(x, z) or water_depth(x, z) > 0.0 else -INF


## Time of day 0..1 (0 midnight, 0.5 noon).
func time_of_day() -> float:
	return 0.5


## Set the clock to hours (0..24); a running day cycle continues from there.
func set_time_of_day(_hours: float) -> void:
	pass


## Ambient wildlife, read-only: wading birds as {pos, yaw, fly, t, from, to, dur, ...}
## (flying when fly; then the bird is on an arc from -> to over dur s, at t).
func waders() -> Array:
	return []


## Wading spots (shallow water edges and wet mud) the birds use.
func wildlife_spots() -> PackedVector3Array:
	return PackedVector3Array()


func is_night() -> bool:
	return false


## &"clear", &"haze", &"sandstorm", &"overcast".
func set_weather(_w: StringName) -> void:
	pass


## Static footprints units cannot walk through (village houses, wells, ruins), baked into
## the nav grid: Array of {"pos": Vector3, "size": Vector2 (x, z extents), "yaw": float}.
func obstacles() -> Array:
	return []


func _build_mesh() -> void:
	var step := 4
	var m := (_n - 1) / step + 1
	var verts := PackedVector3Array()
	var norms := PackedVector3Array()
	var idx := PackedInt32Array()
	verts.resize(m * m)
	norms.resize(m * m)
	var half := map_size * 0.5
	for j in m:
		for i in m:
			var x := -half + i * step * _res
			var z := -half + j * step * _res
			verts[j * m + i] = Vector3(x, height(x, z), z)
			norms[j * m + i] = normal(x, z)
	for j in m - 1:
		for i in m - 1:
			var a := j * m + i
			idx.append_array([a, a + 1, a + m, a + 1, a + m + 1, a + m])
	var arr := []
	arr.resize(Mesh.ARRAY_MAX)
	arr[Mesh.ARRAY_VERTEX] = verts
	arr[Mesh.ARRAY_NORMAL] = norms
	arr[Mesh.ARRAY_INDEX] = idx
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(0.55, 0.5, 0.36)
	mat.roughness = 0.95
	var mi := MeshInstance3D.new()
	mi.name = "BaselineGround"
	mi.mesh = mesh
	mi.material_override = mat
	add_child(mi)


func _build_collision() -> void:
	var body := StaticBody3D.new()
	body.name = "GroundBody"
	body.collision_layer = 1
	body.collision_mask = 0
	var shape := HeightMapShape3D.new()
	shape.map_width = _n
	shape.map_depth = _n
	shape.map_data = _h
	var cs := CollisionShape3D.new()
	cs.shape = shape
	cs.scale = Vector3(_res, 1.0, _res)
	body.add_child(cs)
	add_child(body)


func _build_light() -> void:
	sun = DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-45, -35, 0)
	sun.shadow_enabled = true
	sun.directional_shadow_max_distance = 400.0
	add_child(sun)
	environment = WorldEnvironment.new()
	var env := Environment.new()
	env.background_mode = Environment.BG_SKY
	env.sky = Sky.new()
	env.sky.sky_material = ProceduralSkyMaterial.new()
	env.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	environment.environment = env
	add_child(environment)
