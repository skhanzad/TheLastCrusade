extends CampaignMapApi
## Campaign overworld of the Levant in 1187 (real module). See campaign/CAMPAIGN.md ("Map
## additions"). Geography comes from NOAA ETOPO 2022 (public domain) baked into
## res://assets/campaign/ by campaign/map/tools/. The map never changes gameplay state: it renders
## CampaignState every frame and answers queries.
## Dev flags: --cmap-cam lat,lon,height_km[,yaw_deg]  --cmap-hour H  --cmap-follow  --cmap-noparch
##   --cmap-party N (follow the Nth lord party in the field)
##   --cmap-fxtest (visual only: siege camp at the city and fire at the village nearest the camera)
##   --cmap-bench (print CMAP_BENCH fps/timings every 2 s)  --cmap-pathbench (time find_path, print, go on)
##   --cmap-stress N (bench: N extra visual-only parties wander in view around the camera target)

const Data := preload("res://campaign/map/map_data.gd")
const TerrainView := preload("res://campaign/map/terrain_view.gd")
const WaterView := preload("res://campaign/map/water_view.gd")
const SkyView := preload("res://campaign/map/sky_view.gd")
const FloraView := preload("res://campaign/map/flora_view.gd")
const TownView := preload("res://campaign/map/town_view.gd")
const PartyView := preload("res://campaign/map/party_view.gd")

const DIST_MIN := 4.5
const DIST_MAX := 1500.0
const VIEW_MARGIN := 110.0             ## km past the window the strategic view may show (frame, margin)
const HOUR0 := 6.0                    ## campaign day 0.0 is 06:00

var data: Data
var terrain: TerrainView
var water_v: WaterView
var sky_v: SkyView
var flora: FloraView
var towns: TownView
var parties: PartyView
var hover := {}
var selected := {}
var fixed_hour := -1.0
var parchment_enabled := true

var _target := Vector2.ZERO
var _target_goal := Vector2.ZERO
var _dist := 60.0
var _dist_goal := 60.0
var _yaw := 0.0
var _yaw_goal := 0.0
var _tilt := 0.0                      ## extra pitch from middle-drag (radians)
var _follow := -1
var _drag := false
var _time := 0.0
var _bench_t := 0.0
var _bench_frames := 0
var _bench_cpu := 0.0


func prepare() -> void:
	if data != null:
		return
	data = Data.new()
	if not data.load_all():
		data = null
		super.prepare()
		return
	var wnd: Dictionary = data.meta.window
	lat_max = wnd.lat_max
	lat_min = wnd.lat_min
	lon_min = wnd.lon_min
	lon_max = wnd.lon_max
	size_km = data.size_km


func build(s: CampaignState) -> void:
	var t0 := Time.get_ticks_msec()
	state = s
	if data == null:
		prepare()
	if data == null:
		super.build(s)
		return
	if Game.args.has("cmap-hour"):
		fixed_hour = float(Game.arg("cmap-hour", "10"))
	parchment_enabled = not Game.args.has("cmap-noparch")
	if Game.args.has("cmap-bench") and DisplayServer.get_name() != "headless":
		DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)   # measure headroom
	sky_v = SkyView.new()
	sky_v.name = "Sky"
	add_child(sky_v)
	sky_v.build(size_km)
	terrain = TerrainView.new()
	terrain.name = "Terrain"
	add_child(terrain)
	terrain.build(data)
	terrain.build_beyond(data)
	var t1 := Time.get_ticks_msec()
	data.connect_settlements(s.settlements)
	water_v = WaterView.new()
	water_v.name = "Water"
	add_child(water_v)
	water_v.build(data, terrain.tex_height)
	water_v.build_tracks()
	var t2 := Time.get_ticks_msec()
	flora = FloraView.new()
	flora.name = "Flora"
	add_child(flora)
	flora.build(data, terrain)
	var t3 := Time.get_ticks_msec()
	towns = TownView.new()
	towns.name = "Towns"
	add_child(towns)
	towns.build(self, s)
	var t4 := Time.get_ticks_msec()
	parties = PartyView.new()
	parties.name = "Parties"
	add_child(parties)
	parties.build(self, s)
	var t5 := Time.get_ticks_msec()
	_cam = Camera3D.new()
	_cam.name = "MapCamera"
	_cam.fov = 40.0
	add_child(_cam)
	_cam.current = true
	var me := s.player_party()
	var start := me.pos if me else size_km * 0.5
	_target = start
	_target_goal = start
	_dist = 55.0
	_dist_goal = 55.0
	if me:
		_follow = me.id
	if Game.args.has("cmap-cam"):
		var a := String(Game.arg("cmap-cam", "")).split(",")
		if a.size() >= 3:
			_follow = -1
			var p := geo_to_map(float(a[0]), float(a[1]))
			_target = p
			_target_goal = p
			_dist = _dist_for_height(float(a[2]))
			_dist_goal = _dist
			if a.size() >= 4:
				_yaw = deg_to_rad(float(a[3]))
				_yaw_goal = _yaw
	if Game.args.has("cmap-follow") and me:
		_follow = me.id
	if Game.args.has("cmap-party") and not s.parties.is_empty():
		# dev: follow the Nth moving lord party (camera height from --cmap-cam, default 2 km)
		var movers := s.parties.filter(func(q: Party) -> bool: return q.kind == &"lord" and q.state != &"in_settlement")
		if movers.is_empty():
			movers = s.parties
		var fp: Party = movers[int(Game.arg("cmap-party", "0")) % movers.size()]
		_follow = fp.id
		_target = fp.pos
		_target_goal = fp.pos
		if not Game.args.has("cmap-cam"):
			_dist = _dist_for_height(2.0)
			_dist_goal = _dist
	_update_camera(0.0)
	print("CMAP build %d ms (terrain %d, tracks+water %d, flora %d, towns %d, parties %d)" % [
		Time.get_ticks_msec() - t0, t1 - t0, t2 - t1, t3 - t2, t4 - t3, t5 - t4])
	if Game.args.has("cmap-pathbench"):
		_path_bench()
	if Game.args.has("cmap-fxtest"):
		towns.fx_test(_target)
	built.emit()


# ------------------------------------------------------------------ queries
func height(p: Vector2) -> float:
	return data.surface_y(p) if data else 0.0


func ground_y(p: Vector2) -> float:
	## World Y of the land surface (ignores water).
	return maxf(data.elev(p), -600.0) * Data.VSCALE if data else 0.0


func is_land(p: Vector2) -> bool:
	return data.is_land(p) if data else super.is_land(p)


func is_passable(p: Vector2) -> bool:
	return data.is_land(p) if data else super.is_passable(p)


func speed_factor(p: Vector2) -> float:
	return data.speed(p) if data else super.speed_factor(p)


func terrain_at(p: Vector2) -> StringName:
	if data == null:
		return super.terrain_at(p)
	return Data.NAMES[data.cls_at(p)]


func biome_at(p: Vector2) -> StringName:
	return data.biome(p) if data else super.biome_at(p)


func find_path(a: Vector2, b: Vector2) -> PackedVector2Array:
	return data.find_path(a, b) if data else super.find_path(a, b)


## Hour of day 0..24 shown by the map (campaign day 0.0 = 06:00).
func hour() -> float:
	if fixed_hour >= 0.0:
		return fixed_hour
	if state == null:
		return 10.0
	return fposmod(state.day * 24.0 + HOUR0, 24.0)


func is_night() -> bool:
	var h := hour()
	return h < 5.2 or h > 19.2


# ------------------------------------------------------------------ picking / UI helpers
func pick(screen_pos: Vector2) -> Dictionary:
	if _cam == null or data == null:
		return super.pick(screen_pos)
	var ground := _ray_ground(screen_pos)
	if state:
		var best := {}
		var bd := 1e9
		for pa in state.parties:
			if not parties.is_shown(pa):
				continue
			var sp := _cam.unproject_position(parties.anchor(pa, 0.45))
			var r := parties.pick_radius_px(pa, _cam)
			var dd := sp.distance_to(screen_pos)
			if dd < r and dd < bd and not _cam.is_position_behind(parties.anchor(pa, 0.45)):
				bd = dd
				best = {"kind": &"party", "id": pa.id, "pos": pa.pos}
		if best.is_empty():
			for s in state.settlements:
				var c := towns.anchor(s, 0.3)
				if _cam.is_position_behind(c):
					continue
				var sp := _cam.unproject_position(c)
				var r := towns.pick_radius_px(s, _cam)
				var dd := sp.distance_to(screen_pos)
				if dd < r and dd < bd:
					bd = dd
					best = {"kind": &"settlement", "id": s.id, "pos": s.pos}
		if not best.is_empty():
			return best
	if ground.is_empty():
		return {}
	return {"kind": &"ground", "id": -1, "pos": ground.pos}


func _ray_ground(screen_pos: Vector2) -> Dictionary:
	var o := _cam.project_ray_origin(screen_pos)
	var d := _cam.project_ray_normal(screen_pos)
	if d.y > -1e-4:
		return {}
	var top := 14.0
	var t := maxf(0.0, (o.y - top) / -d.y) if o.y > top else 0.0
	var step := maxf(0.05, _dist * 0.004)
	var prev_t := t
	for i in 4000:
		var p := o + d * t
		var g := Vector2(p.x, p.z)
		if p.y <= height(g):
			var lo := prev_t
			var hi := t
			for k in 14:
				var m := (lo + hi) * 0.5
				var q := o + d * m
				if q.y <= height(Vector2(q.x, q.z)):
					hi = m
				else:
					lo = m
			var hp := o + d * hi
			return {"pos": Vector2(hp.x, hp.z), "world": hp}
		prev_t = t
		t += step * (1.0 + t / maxf(_dist, 1.0) * 0.5)
		if p.y < -3.0:
			break
	return {}


## Highlight a settlement or party under the mouse ({} / kind &"" clears).
func set_hover(kind: StringName, id: int) -> void:
	hover = {} if kind == &"" or id < 0 else {"kind": kind, "id": id}


## Mark the selected settlement or party (draws a ring; the player's route preview stays on).
func set_selected(kind: StringName, id: int) -> void:
	selected = {} if kind == &"" or id < 0 else {"kind": kind, "id": id}


## Draw the player's route as a 3D ribbon on the terrain (off by default; the UI overlay draws it).
func set_route_preview(on: bool) -> void:
	if parties:
		parties.show_route = on


## World position for a nameplate above a settlement or party (Vector3.INF if unknown).
func label_anchor(kind: StringName, id: int) -> Vector3:
	if state == null or towns == null:
		return Vector3.INF
	if kind == &"settlement":
		var s := state.settlement(id)
		return towns.anchor(s, 1.0) if s else Vector3.INF
	var p := state.party(id)
	return parties.anchor(p, 1.0) if p else Vector3.INF


## Whether a party is drawn this frame (fog of war, inside a settlement).
func party_shown(id: int) -> bool:
	var p := state.party(id) if state else null
	return p != null and parties != null and parties.is_shown(p)


# ------------------------------------------------------------------ camera
func focus(p: Vector2, zoom := -1.0) -> void:
	_follow = -1
	_target_goal = p
	if zoom > 0.0:
		_dist_goal = _dist_for_height(zoom)


func follow(party_id: int) -> void:
	_follow = party_id


func camera() -> Camera3D:
	return _cam


func camera_distance() -> float:
	return _dist


func _pitch(d: float) -> float:
	var t := clampf((log(d) - log(DIST_MIN)) / (log(DIST_MAX) - log(DIST_MIN)), 0.0, 1.0)
	return deg_to_rad(lerpf(30.0, 74.0, smoothstep(0.0, 1.0, t))) + _tilt


func _dist_for_height(hgt: float) -> float:
	var d := hgt
	for i in 6:
		d = clampf(hgt / sin(_pitch(d)), DIST_MIN, DIST_MAX)
	return d


func _unhandled_input(e: InputEvent) -> void:
	if _cam == null:
		return
	if e is InputEventMouseButton:
		var mb := e as InputEventMouseButton
		if mb.pressed and mb.button_index == MOUSE_BUTTON_WHEEL_UP:
			_dist_goal = clampf(_dist_goal * 0.84, DIST_MIN, DIST_MAX)
		elif mb.pressed and mb.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			_dist_goal = clampf(_dist_goal * 1.19, DIST_MIN, DIST_MAX)
		elif mb.button_index == MOUSE_BUTTON_MIDDLE:
			_drag = mb.pressed
	elif e is InputEventMouseMotion and _drag:
		var mm := e as InputEventMouseMotion
		_yaw_goal -= mm.relative.x * 0.006
		_tilt = clampf(_tilt - mm.relative.y * 0.003, deg_to_rad(-18.0), deg_to_rad(14.0))


func _update_camera(dt: float) -> void:
	if _cam == null:
		return
	var k := 1.0 if dt <= 0.0 else 1.0 - exp(-dt * 7.0)
	# keyboard and edge pan, Q/E rotate
	if dt > 0.0 and DisplayServer.get_name() != "headless":
		var mv := Vector2.ZERO
		if Input.is_physical_key_pressed(KEY_W) or Input.is_physical_key_pressed(KEY_UP):
			mv.y -= 1.0
		if Input.is_physical_key_pressed(KEY_S) or Input.is_physical_key_pressed(KEY_DOWN):
			mv.y += 1.0
		if Input.is_physical_key_pressed(KEY_A) or Input.is_physical_key_pressed(KEY_LEFT):
			mv.x -= 1.0
		if Input.is_physical_key_pressed(KEY_D) or Input.is_physical_key_pressed(KEY_RIGHT):
			mv.x += 1.0
		if not Game.args.has("cshot") and get_viewport().get_window().has_focus():
			var mp := get_viewport().get_mouse_position()
			var vs := get_viewport().get_visible_rect().size
			if mp.x >= 0 and mp.y >= 0 and mp.x <= vs.x and mp.y <= vs.y:
				if mp.x < 4.0:
					mv.x -= 1.0
				elif mp.x > vs.x - 4.0:
					mv.x += 1.0
				if mp.y < 4.0:
					mv.y -= 1.0
				elif mp.y > vs.y - 4.0:
					mv.y += 1.0
		if Input.is_physical_key_pressed(KEY_Q):
			_yaw_goal += dt * 1.6
		if Input.is_physical_key_pressed(KEY_E):
			_yaw_goal -= dt * 1.6
		if mv != Vector2.ZERO:
			_follow = -1
			var r := mv.normalized().rotated(-_yaw) * _dist * 0.9 * dt
			_target_goal += r
	if _follow >= 0 and state:
		var fp := state.party(_follow)
		if fp:
			_target_goal = fp.pos
		else:
			_follow = -1
	_target_goal = _target_goal.clamp(Vector2(-40, -40), size_km + Vector2(40, 40))
	_target = _target.lerp(_target_goal, k)
	_dist = exp(lerpf(log(_dist), log(_dist_goal), k))
	_yaw = lerp_angle(_yaw, _yaw_goal, k)
	var pitch := _pitch(_dist)
	var gy := maxf(ground_y(_target), 0.0 if is_land(_target) else 0.0)
	var tgt := Vector3(_target.x, gy, _target.y)
	var off := Vector3(sin(_yaw) * cos(pitch), sin(pitch), cos(_yaw) * cos(pitch)) * _dist
	var cp := tgt + off
	# keep what the camera sees over the backdrop's real land (it is finite) and, at strategic
	# zoom, on the window and its parchment frame; once the view is wider than that it centres
	var shift := _view_shift(cp, tgt, dt)
	if shift != Vector2.ZERO:
		_target += shift
		_target_goal += shift
		tgt += Vector3(shift.x, 0.0, shift.y)
		cp += Vector3(shift.x, 0.0, shift.y)
	var floor_y := height(Vector2(cp.x, cp.z)) + 0.6
	if cp.y < floor_y:
		cp.y = floor_y
	_cam.position = cp
	_cam.look_at(tgt, Vector3.UP)
	_cam.near = clampf(_dist * 0.004, 0.01, 2.0)
	_cam.far = _dist * 6.0 + 2500.0


## Shift (km) that brings the camera's ground footprint inside the window grown by VIEW_MARGIN.
func _view_shift(cp: Vector3, tgt: Vector3, dt: float) -> Vector2:
	var f := (tgt - cp).normalized()
	var r := f.cross(Vector3.UP).normalized()
	var u := r.cross(f)
	var vs := get_viewport().get_visible_rect().size if is_inside_tree() else Vector2(16, 9)
	var tv := tan(deg_to_rad(_cam.fov * 0.5))
	var th := tv * vs.x / maxf(vs.y, 1.0)
	var cap := 4000.0
	if sky_v and sky_v.env and sky_v.env.fog_density > 0.0:
		cap = minf(cap, 3.0 / sky_v.env.fog_density)       # 95 % fogged beyond this
	var lo := Vector2(INF, INF)
	var hi := Vector2(-INF, -INF)
	for sx in [-1.0, 0.0, 1.0]:
		for sy in [-1.0, 1.0]:
			var d: Vector3 = f + r * (sx * th) + u * (sy * tv)
			var t := cap
			if d.y < -1e-4:
				t = minf((tgt.y - cp.y) / d.y, cap / maxf(Vector2(d.x, d.z).length(), 1e-4))
			else:
				t = cap / maxf(Vector2(d.x, d.z).length(), 1e-4)
			var p := Vector2(cp.x + d.x * t, cp.z + d.z * t)
			lo = lo.min(p)
			hi = hi.max(p)
	# close in: anywhere over real backdrop land; zooming out to the parchment map: the window
	# and its frame (smoothly, so the camera never jumps)
	var a0 := Vector2(-VIEW_MARGIN, -VIEW_MARGIN)
	var a1 := size_km + Vector2(VIEW_MARGIN, VIEW_MARGIN)
	if data.img_beyond:
		var br: Rect2 = data.beyond_rect.grow(-30.0)
		var t := smoothstep(480.0, 700.0, _dist)
		a0 = br.position.lerp(a0, t)
		a1 = br.end.lerp(a1, t)
	else:
		a0 = Vector2.ZERO
		a1 = size_km
	var out := Vector2.ZERO
	for k in 2:
		var need_lo := a0[k] - lo[k]          # shift must be >= this
		var need_hi := a1[k] - hi[k]          # and <= this
		var tk := tgt.x if k == 0 else tgt.z
		var centre := size_km[k] * 0.5 - lerpf(tk, (lo[k] + hi[k]) * 0.5, 0.5)
		var sh := clampf(0.0, need_lo, need_hi) if need_lo <= need_hi else centre
		# nearly the whole map in view: ease the map into the middle of the screen
		var c := smoothstep(0.8, 1.0, (hi[k] - lo[k]) / size_km[k])
		out[k] = lerpf(sh, centre, c * (1.0 if dt <= 0.0 else minf(1.0, dt * 4.0)))
	return out


func _process(dt: float) -> void:
	if state == null or data == null or _cam == null:
		return
	var c0 := Time.get_ticks_usec()
	_time += dt
	_update_camera(dt)
	var hr := hour()
	sky_v.update(hr, _dist, _cam.position.y, dt, _time)
	var parch := smoothstep(520.0, 1000.0, _dist) * 0.85 if parchment_enabled else 0.0
	var shared := {"time_s": _time, "cloud_offset": sky_v.cloud_offset, "cloud_cover": sky_v.cloud_cover,
		"sun_dir": sky_v.sun_dir, "parchment": parch, "sky_tint": sky_v.env.fog_light_color}
	for kk in shared:
		terrain.set_param(kk, shared[kk])
		water_v.set_param(kk, shared[kk])
	flora.set_param("time_s", _time)
	flora.set_param("parchment", parch)
	sky_v.cloud_mat.set_shader_parameter("parchment", parch)
	terrain.update_lods(_cam.position, _dist)
	flora.update(_cam.position, _dist)
	towns.update(dt)
	parties.update(dt)
	if Game.args.has("cmap-bench"):
		_bench_cpu += (Time.get_ticks_usec() - c0) / 1000.0
		_bench_frames += 1
		_bench_t += dt
		if _bench_t >= 2.0:
			print("CMAP_BENCH fps=%.1f map_cpu=%.2f ms dist=%.0f draw_calls=%d prims=%d paths=%d avg_path=%.2f ms max_path=%.2f ms" % [
				Engine.get_frames_per_second(), _bench_cpu / _bench_frames, _dist,
				RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_DRAW_CALLS_IN_FRAME),
				RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_PRIMITIVES_IN_FRAME),
				data.stats.paths, data.stats.path_ms / maxf(1.0, data.stats.paths), data.stats.path_max_ms])
			_bench_t = 0.0
			_bench_frames = 0
			_bench_cpu = 0.0


func _exit_tree() -> void:
	if data and data.stats.paths > 0 and (Game.args.has("campaign-days") or Game.args.has("cmap-bench")):
		print("CMAP_PATHSTATS paths=%d avg=%.3f ms max=%.2f ms partial=%d failed=%d" % [data.stats.paths,
			data.stats.path_ms / maxf(1.0, data.stats.paths), data.stats.path_max_ms, data.stats.partial, data.stats.failed])


## True when the straight segment a-b crosses no sea, lake or marsh (fine grid, ~250 m steps):
## a direct walk is safe. Lets movers avoid steering straight into water near their goal.
func line_clear(a: Vector2, b: Vector2) -> bool:
	if data == null:
		return true
	var n := maxi(1, int(a.distance_to(b) / 0.25))
	for k in range(1, n + 1):
		var c := data.cls_at(a.lerp(b, float(k) / n))
		if c == Data.SEA or c == Data.LAKE or c == Data.MARSH:
			return false
	return true


func _path_bench() -> void:
	var sites := []
	for s in state.settlements:
		sites.append(s)
	if sites.size() < 2:
		return
	var rng := RandomNumberGenerator.new()
	rng.seed = 7
	data.clear_path_cache()
	var tot := 0.0
	var mx := 0.0
	var n := 0
	var pts := 0
	for i in 300:
		var a: Settlement = sites[rng.randi() % sites.size()]
		var b: Settlement = sites[rng.randi() % sites.size()]
		var off := Vector2(rng.randf_range(-6, 6), rng.randf_range(-6, 6))
		var t0 := Time.get_ticks_usec()
		var p := data.find_path(a.pos + off, b.pos)
		var ms := (Time.get_ticks_usec() - t0) / 1000.0
		tot += ms
		mx = maxf(mx, ms)
		pts += p.size()
		n += 1
	var t1 := Time.get_ticks_usec()
	for i in 300:
		var a: Settlement = sites[rng.randi() % sites.size()]
		data.find_path(a.pos, sites[(i * 7) % sites.size()].pos)
	print("CMAP_PATHBENCH uncached n=%d avg=%.3f ms max=%.3f ms avg_pts=%.1f | mixed(cache) avg=%.3f ms | partial=%d failed=%d" % [
		n, tot / n, mx, float(pts) / n, (Time.get_ticks_usec() - t1) / 1000.0 / 300.0, data.stats.partial, data.stats.failed])
	# reachability: every settlement from the first city, and how far its cell had to snap
	var hub: Settlement = sites[0]
	for st in sites:
		if st.kind == &"city":
			hub = st
			break
	var bad := []
	var far_snap := []
	for st: Settlement in sites:
		if st == hub:
			continue
		var pth := data.find_path(hub.pos, st.pos)
		if pth.size() < 2 or pth[pth.size() - 1] != st.pos or pth[0] != hub.pos:
			bad.append(st.name)
		var c: Vector2i = data.snap(data._ccell(st.pos))
		var cp := Vector2((c.x + 0.5) * data.ccell, (c.y + 0.5) * data.ccell)
		if cp.distance_to(st.pos) > 3.5:
			far_snap.append("%s %.1f km" % [st.name, cp.distance_to(st.pos)])
	print("CMAP_REACH from %s: %d settlements, unreachable %s, far snaps %s, partial=%d failed=%d" % [
		hub.name, sites.size() - 1, str(bad), str(far_snap), data.stats.partial, data.stats.failed])
