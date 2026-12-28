class_name CampaignMapApi
extends Node3D
## Campaign overworld: terrain of the Levant, settlements, parties, camera, picking and the
## travel graph parties move on. Real module: res://campaign/map/campaign_map.gd.
## This base is a working fallback: a flat plain with the Mediterranean to the west, simple
## markers and a top-down camera. Coordinates: map km, x east, y south (3D: X = x, Z = y).

signal built()

## Geographic window of the map (equirectangular around 33 N). The real module may change
## these; geo_to_map() is the single source of truth for placing historical sites.
var lat_max := 37.4
var lat_min := 29.6
var lon_min := 31.6
var lon_max := 39.4
var size_km := Vector2.ZERO
var state: CampaignState
var _cam: Camera3D
var _markers := {}


## Load data that geo_to_map(), is_land(), find_path() need (fast, synchronous). Called before
## the simulation creates or loads a campaign; build() follows.
func prepare() -> void:
	size_km = Vector2((lon_max - lon_min) * KM_PER_LON, (lat_max - lat_min) * KM_PER_LAT)


## Build the visible world for `s` (may await; emit `built` when done).
func build(s: CampaignState) -> void:
	state = s
	if size_km == Vector2.ZERO:
		prepare()
	var plane := MeshInstance3D.new()
	var pm := PlaneMesh.new()
	pm.size = size_km
	plane.mesh = pm
	plane.position = Vector3(size_km.x * 0.5, 0, size_km.y * 0.5)
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(0.62, 0.55, 0.40)
	plane.material_override = mat
	add_child(plane)
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-55, 30, 0)
	add_child(sun)
	_cam = Camera3D.new()
	_cam.far = 5000.0
	add_child(_cam)
	_cam.current = true
	focus(size_km * 0.5, 420.0)
	built.emit()


const KM_PER_LAT := 110.6
const KM_PER_LON := 93.3    ## at 33 N


func geo_to_map(lat: float, lon: float) -> Vector2:
	return Vector2((lon - lon_min) * KM_PER_LON, (lat_max - lat) * KM_PER_LAT)


func map_to_geo(p: Vector2) -> Vector2:
	## returns (lat, lon)
	return Vector2(lat_max - p.y / KM_PER_LAT, lon_min + p.x / KM_PER_LON)


func height(_p: Vector2) -> float:
	## World Y of the visible surface at p (for placing figures and markers).
	return 0.0


func map_to_world(p: Vector2) -> Vector3:
	return Vector3(p.x, height(p), p.y)


func world_to_map(v: Vector3) -> Vector2:
	return Vector2(v.x, v.z)


func is_land(p: Vector2) -> bool:
	## Fallback coast: the sea lies west of longitude ~34.6 (north) .. 34.2 (south).
	var g := map_to_geo(p)
	return g.y > lerpf(34.2, 35.9, clampf((g.x - 31.0) / 6.0, 0.0, 1.0))


func is_passable(p: Vector2) -> bool:
	return is_land(p) and p.x >= 0.0 and p.y >= 0.0 and p.x <= size_km.x and p.y <= size_km.y


## Travel speed multiplier at p: roads > plains > hills > desert > mountains; 0 impassable.
func speed_factor(p: Vector2) -> float:
	return 1.0 if is_passable(p) else 0.0


## &"plain" &"hills" &"mountain" &"desert" &"forest" &"marsh" &"river" &"coast" &"sea" &"road"
func terrain_at(p: Vector2) -> StringName:
	return &"plain" if is_land(p) else &"sea"


## Battle biome for an encounter at p: &"levant" &"desert" &"river" &"coast" &"marsh".
func biome_at(p: Vector2) -> StringName:
	var g := map_to_geo(p)
	if g.x < 31.3:
		return &"desert"
	return &"levant"


## Land route (polyline in map km) from a to b, following roads where they help.
func find_path(a: Vector2, b: Vector2) -> PackedVector2Array:
	return PackedVector2Array([a, b])


## What is under a screen position: {kind: &"party"|&"settlement"|&"ground", id, pos}.
func pick(screen_pos: Vector2) -> Dictionary:
	if _cam == null:
		return {}
	var o := _cam.project_ray_origin(screen_pos)
	var d := _cam.project_ray_normal(screen_pos)
	if absf(d.y) < 1e-4:
		return {}
	var t := -o.y / d.y
	var hit := o + d * t
	var p := Vector2(hit.x, hit.z)
	if state:
		var best := {}
		var bd := 6.0 * (_cam.position.y / 200.0)
		for s in state.settlements:
			var dd := s.pos.distance_to(p)
			if dd < bd:
				bd = dd
				best = {"kind": &"settlement", "id": s.id, "pos": s.pos}
		for pa in state.parties:
			var dd := pa.pos.distance_to(p)
			if pa.visible and dd < bd:
				bd = dd
				best = {"kind": &"party", "id": pa.id, "pos": pa.pos}
		if not best.is_empty():
			return best
	return {"kind": &"ground", "id": -1, "pos": p}


## Move the camera to look at p; zoom = camera height in km (<= 0 keeps the current zoom).
func focus(p: Vector2, zoom := -1.0) -> void:
	if _cam == null:
		return
	var h := zoom if zoom > 0.0 else _cam.position.y
	_cam.position = Vector3(p.x, h, p.y + h * 0.55)
	_cam.look_at(Vector3(p.x, 0, p.y))


## Keep the camera on a party (-1 stops following).
func follow(_party_id: int) -> void:
	pass


func camera() -> Camera3D:
	return _cam


func _process(_dt: float) -> void:
	if state == null:
		return
	# fallback markers: boxes for settlements, spheres for parties
	for s in state.settlements:
		_marker("s%d" % s.id, s.pos, 3.0 if s.is_fief() else 1.5, _faction_color(s.faction), true)
	var alive := {}
	for p in state.parties:
		alive["p%d" % p.id] = true
		_marker("p%d" % p.id, p.pos, 1.6, _faction_color(p.faction), false).visible = p.visible and p.state != &"in_settlement"
	for k in _markers.keys():
		if String(k).begins_with("p") and not alive.has(k):
			(_markers[k] as Node).queue_free()
			_markers.erase(k)


func _faction_color(fid: int) -> Color:
	var f := state.faction(fid) if state else null
	return f.color if f else Color(0.4, 0.4, 0.4)


func _marker(k: String, p: Vector2, r: float, c: Color, box: bool) -> MeshInstance3D:
	var m: MeshInstance3D = _markers.get(k)
	if m == null:
		m = MeshInstance3D.new()
		if box:
			var bm := BoxMesh.new()
			bm.size = Vector3(r, r, r)
			m.mesh = bm
		else:
			var sm := SphereMesh.new()
			sm.radius = r * 0.5
			sm.height = r
			m.mesh = sm
		var mat := StandardMaterial3D.new()
		mat.albedo_color = c
		m.material_override = mat
		add_child(m)
		_markers[k] = m
	m.position = Vector3(p.x, height(p) + r * 0.5, p.y)
	return m
