extends Node3D
## Sea (one plane reaching past the map to the horizon), lakes (one plane per lake at its 1187
## level), rivers and roads (ribbons draped on the terrain), tracks to settlements.

const Data := preload("res://campaign/map/map_data.gd")
const WATER := preload("res://campaign/map/shaders/cmap_water.gdshader")
const RIBBON := preload("res://campaign/map/shaders/cmap_ribbon.gdshader")
const RIVER_W := 1.7           ## rendered width multiplier for rivers
const LAKE_LOOK := {
	"Dead Sea": [Color(0.015, 0.07, 0.11), Color(0.03, 0.16, 0.20), Color(0.10, 0.30, 0.30), Color(0.34, 0.36, 0.31), 60.0],
	"Sea of Galilee": [Color(0.010, 0.045, 0.085), Color(0.02, 0.09, 0.13), Color(0.06, 0.19, 0.21), Color(0.30, 0.33, 0.27), 25.0],
	"Lake Hula": [Color(0.02, 0.038, 0.03), Color(0.032, 0.055, 0.038), Color(0.055, 0.075, 0.042), Color(0.075, 0.075, 0.042), 6.0],
	"Lake of Antioch": [Color(0.02, 0.06, 0.06), Color(0.04, 0.10, 0.09), Color(0.07, 0.13, 0.10), Color(0.10, 0.11, 0.06), 6.0],
	"Bahrat al-Utaybah": [Color(0.03, 0.07, 0.06), Color(0.05, 0.11, 0.09), Color(0.09, 0.15, 0.10), Color(0.14, 0.14, 0.08), 3.0],
	"Lake Jabbul": [Color(0.10, 0.22, 0.26), Color(0.20, 0.36, 0.38), Color(0.50, 0.60, 0.58), Color(0.86, 0.84, 0.78), 3.0],
	"Lake Manzala": [Color(0.03, 0.11, 0.12), Color(0.05, 0.19, 0.20), Color(0.12, 0.30, 0.28), Color(0.30, 0.34, 0.22), 3.0],
	"Lake Bardawil": [Color(0.04, 0.18, 0.24), Color(0.06, 0.32, 0.36), Color(0.20, 0.52, 0.50), Color(0.80, 0.76, 0.60), 3.0],
}

const MARSH_LAKES := ["Lake Hula", "Lake of Antioch", "Bahrat al-Utaybah"]   ## reed-fringed, calm

var data: Data
var _tex_beyond: ImageTexture
var materials: Array[ShaderMaterial] = []
var ribbon_mats: Array[ShaderMaterial] = []
var road_mat: ShaderMaterial
var track_mat: ShaderMaterial
var _tracks_mi: MeshInstance3D


func build(d: Data, tex_height: Texture2D) -> void:
	data = d
	var tex_water := ImageTexture.create_from_image(d.img_water)
	if d.img_beyond:
		_tex_beyond = ImageTexture.create_from_image(d.img_beyond)
	# sea
	var sea := _water_mat(tex_height, tex_water, 0.0, null)
	var big := 3000.0
	_plane(Rect2(-big, -big, d.size_km.x + big * 2.0, d.size_km.y + big * 2.0), 0.0, sea)
	# lakes
	for lk in d.meta.lakes:
		var lv := float(lk.level)
		if absf(lv) < 0.5:
			continue      # sea-level lagoons (Manzala, Bardawil) are drawn by the sea plane
		var m := _water_mat(tex_height, tex_water, lv, LAKE_LOOK.get(lk.name))
		if lk.name in MARSH_LAKES:
			m.set_shader_parameter("marsh_lake", 1.0)
		var b: Array = lk.box
		_plane(Rect2(b[0] - 3.0, b[1] - 3.0, b[2] - b[0] + 6.0, b[3] - b[1] + 6.0), lv * Data.VSCALE, m)
	# rivers
	var rmat := _ribbon_mat(0, Color(0.10, 0.26, 0.27), Color(0.22, 0.24, 0.14), 900.0)
	var rm := MeshInstance3D.new()
	rm.mesh = _river_mesh(d.meta.rivers)
	rm.material_override = rmat
	rm.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(rm)
	# roads
	road_mat = _ribbon_mat(1, Color(0.66, 0.56, 0.40, 0.95), Color(0.44, 0.38, 0.27, 1.0), 260.0)
	var rd := MeshInstance3D.new()
	rd.mesh = _road_mesh(d.meta.roads)
	rd.material_override = road_mat
	rd.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(rd)
	track_mat = _ribbon_mat(2, Color(0.62, 0.53, 0.38, 0.8), Color(0.42, 0.36, 0.26, 1.0), 140.0)


func build_tracks() -> void:
	if _tracks_mi:
		_tracks_mi.queue_free()
	var pls := []
	for t in data.tracks:
		pls.append({"pts": t.pts, "w": 0.045})
	if pls.is_empty():
		return
	_tracks_mi = MeshInstance3D.new()
	_tracks_mi.mesh = _ribbons(pls, 0.12, false)
	_tracks_mi.material_override = track_mat
	_tracks_mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(_tracks_mi)


func set_param(k: String, v: Variant) -> void:
	for m in materials:
		m.set_shader_parameter(k, v)
	for m in ribbon_mats:
		m.set_shader_parameter(k, v)


func _water_mat(th: Texture2D, tw: Texture2D, level: float, look: Variant) -> ShaderMaterial:
	var m := ShaderMaterial.new()
	m.shader = WATER
	m.set_shader_parameter("height_tex", th)
	m.set_shader_parameter("water_tex", tw)
	m.set_shader_parameter("water_lin", tw)
	m.set_shader_parameter("tex_size", Vector2(data.w, data.h))
	m.set_shader_parameter("cell_km", data.cell)
	m.set_shader_parameter("level_m", level)
	m.set_shader_parameter("map_size", data.size_km)
	if _tex_beyond:
		m.set_shader_parameter("has_beyond", true)
		m.set_shader_parameter("bey_h", _tex_beyond)
		m.set_shader_parameter("bey_origin", data.beyond_rect.position)
		m.set_shader_parameter("bey_size", data.beyond_rect.size)
	if look != null:
		m.set_shader_parameter("deep_col", look[0])
		m.set_shader_parameter("mid_col", look[1])
		m.set_shader_parameter("shallow_col", look[2])
		m.set_shader_parameter("shore_col", look[3])
		m.set_shader_parameter("depth_scale", look[4])
		# reed-fringed marsh lakes (shallow, depth scale < 10 m): no surf, sheltered water
		var marshy := float(look[4]) < 10.0
		m.set_shader_parameter("foam_amount", 0.05 if marshy else 0.35)
		m.set_shader_parameter("wave_amount", 0.25 if marshy else 0.45)
	materials.append(m)
	return m


func _ribbon_mat(kind: int, c: Color, e: Color, fade: float) -> ShaderMaterial:
	var m := ShaderMaterial.new()
	m.shader = RIBBON
	m.set_shader_parameter("kind", kind)
	m.set_shader_parameter("tint", c)
	m.set_shader_parameter("edge_tint", e)
	m.set_shader_parameter("fade_far", fade)
	m.render_priority = kind
	ribbon_mats.append(m)
	return m


func _plane(r: Rect2, y: float, m: Material) -> void:
	var pm := PlaneMesh.new()
	pm.size = r.size
	pm.subdivide_width = clampi(int(r.size.x / 60.0), 0, 96)
	pm.subdivide_depth = clampi(int(r.size.y / 60.0), 0, 96)
	var mi := MeshInstance3D.new()
	mi.mesh = pm
	mi.material_override = m
	mi.position = Vector3(r.position.x + r.size.x * 0.5, y, r.position.y + r.size.y * 0.5)
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(mi)


func _river_mesh(rivers: Array) -> ArrayMesh:
	## Rivers stop at lake shores (a ribbon on the lake surface would z-fight with it).
	var pls := []
	for r in rivers:
		var src: Array = r.pts
		var pts := PackedVector2Array()
		var lv := PackedFloat32Array()
		var prev_wet := false
		for k in src.size():
			var q: Array = src[k]
			var p := Vector2(q[0], q[1])
			var wet := _in_lake(p)
			if wet:
				if pts.size() > 0:
					pts.append(p)          # run into the shore
					lv.append(q[2])
					if pts.size() > 1:
						pls.append({"pts": pts, "w": float(r.w) * RIVER_W, "level": lv})
					pts = PackedVector2Array()
					lv = PackedFloat32Array()
			else:
				if prev_wet and k > 0:
					pts.append(Vector2(src[k - 1][0], src[k - 1][1]))     # start at the shore
					lv.append(src[k - 1][2])
				pts.append(p)
				lv.append(q[2])
			prev_wet = wet
		if pts.size() > 1:
			pls.append({"pts": pts, "w": float(r.w) * RIVER_W, "level": lv})
	return _ribbons(pls, 0.06, true)


func _in_lake(p: Vector2) -> bool:
	var i := data._fine(p) * 2
	return data.water[i + 1] > 0.5 and data.water[i] > -9000.0 and data.elev(p) < data.water[i] - 0.5


func _road_mesh(roads: Array) -> ArrayMesh:
	var pls := []
	for r in roads:
		var pts := PackedVector2Array()
		var src: Array = r.pts
		for k in src.size():
			var a := Vector2(src[k][0], src[k][1])
			if k > 0:
				var b := Vector2(src[k - 1][0], src[k - 1][1])
				var n := int(a.distance_to(b) / 0.25)
				for j in range(1, n):
					pts.append(b.lerp(a, float(j) / n))
			pts.append(a)
		pls.append({"pts": pts, "w": 0.085 if r.kind == "highway" else 0.06})
	return _ribbons(pls, 0.05, false)


## Ribbon strips: {pts, w (half width km), level (m, optional)}. Heights follow the surface.
func _ribbons(pls: Array, lift: float, river: bool) -> ArrayMesh:
	var v := PackedVector3Array()
	var nm := PackedVector3Array()
	var uv := PackedVector2Array()
	var idx := PackedInt32Array()
	for pl in pls:
		var pts: PackedVector2Array = pl.pts
		var n := pts.size()
		if n < 2:
			continue
		var hw: float = pl.w
		var lv: PackedFloat32Array = pl.get("level", PackedFloat32Array())
		var along := 0.0
		var base := v.size()
		for k in n:
			var t := (pts[mini(k + 1, n - 1)] - pts[maxi(k - 1, 0)]).normalized()
			var side := Vector2(-t.y, t.x) * hw
			if k > 0:
				along += pts[k].distance_to(pts[k - 1])
			for s in [-1.0, 1.0]:
				var p: Vector2 = pts[k] + side * s
				var y := data.surface_y(p)
				if river and k < lv.size():
					y = maxf(lv[k] * Data.VSCALE, data.elev(p) * Data.VSCALE)
				v.append(Vector3(p.x, y + lift, p.y))
				nm.append(Vector3.UP)
				uv.append(Vector2(0.0 if s < 0.0 else 1.0, along))
			if k > 0:
				var a := base + (k - 1) * 2
				idx.append_array([a, a + 1, a + 3, a, a + 3, a + 2])
	var arr := []
	arr.resize(Mesh.ARRAY_MAX)
	arr[Mesh.ARRAY_VERTEX] = v
	arr[Mesh.ARRAY_NORMAL] = nm
	arr[Mesh.ARRAY_TEX_UV] = uv
	arr[Mesh.ARRAY_INDEX] = idx
	var m := ArrayMesh.new()
	if not v.is_empty():
		m.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)
	return m
