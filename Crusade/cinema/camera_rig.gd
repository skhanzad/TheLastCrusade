extends Node3D
## Cinema camera: one Camera3D driven by the current shot's move. The director calls advance()
## once per rendered frame with the real (output) frame time, so moves keep their speed in slow
## motion unless the move asks to follow it ("follow_speed": true).
##
## Move types (all positions/targets are stage specs, see stage.gd):
##   static  {"pos": P, "look": L}
##   path    {"pos": [P, P, ...], "look": L or [L, ...]}     Catmull-Rom dolly/crane through the points
##   orbit   {"center": P, "r": r|[r0,r1], "h": h|[h0,h1], "ang": [a0,a1] deg, "rel": bool, "look": L}
##   track   {"target": anchor, "off": V3|[V3,V3] (right, up, fwd in the target's frame), "look": L,
##            "look_off": V3, "lag": s}                    tracking / following a man, a regiment, an engine
##   drift   {"pos": P, "vel": V3 m/s (world), "look": L}  constant motion (event-synced shots)
## Common keys: "fov" deg|[a,b], "roll" deg|[a,b], "ease": inout|in|out|linear, "dur" (move length,
##   default = the shot), "lag" (smoothing seconds), "shake" (handheld, degrees), "shake_freq",
##   "dof": {"focus": L | "look", "amount": 0.08, "near": bool, "far_k": 0.35}, "expo": multiplier,
##   "unclamped": true (orbit/drift keep moving past the end), "follow_speed": bool.

var camera: Camera3D
var attrs: CameraAttributesPractical
var stage
var move: Dictionary = {}
var t := 0.0
var dur := 4.0
var _snap := true
var _pos := Vector3.ZERO
var _look := Vector3.ZERO
var _noise := FastNoiseLite.new()
var _cur_look := Vector3.ZERO


func _init() -> void:
	name = "CinemaRig"
	_noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	_noise.frequency = 1.0
	_noise.fractal_octaves = 2


func setup(p_stage) -> void:
	stage = p_stage
	camera = Camera3D.new()
	camera.name = "CinemaCamera"
	camera.far = 8000.0
	camera.near = 0.08
	camera.fov = 40.0
	add_child(camera)
	attrs = CameraAttributesPractical.new()
	attrs.auto_exposure_enabled = false
	camera.attributes = attrs
	camera.current = true
	RenderingServer.camera_attributes_set_dof_blur_quality(RenderingServer.DOF_BLUR_QUALITY_HIGH, true)
	RenderingServer.camera_attributes_set_dof_blur_bokeh_shape(RenderingServer.DOF_BOKEH_CIRCLE)
	stage.cam = camera


func set_move(m: Dictionary, shot_dur: float) -> void:
	move = m
	dur = maxf(0.05, float(m.get("dur", shot_dur)))
	t = 0.0
	_snap = true
	_noise.seed = hash(str(m.get("pos", m.get("target", m.get("center", "")))))
	stage.reset_picks()


func advance(real_dt: float, time_scale: float) -> void:
	if not camera.current:
		camera.current = true
	_update()
	t += real_dt * (time_scale if bool(move.get("follow_speed", false)) else 1.0)


func _u() -> float:
	var u := t / dur
	if not bool(move.get("unclamped", false)):
		u = clampf(u, 0.0, 1.0)
	match String(move.get("ease", "inout")):
		"linear":
			return u
		"in":
			return u * u if u <= 1.0 else u
		"out":
			return 1.0 - (1.0 - u) * (1.0 - u) if u <= 1.0 else u
		"sine":
			return 0.5 - 0.5 * cos(PI * clampf(u, 0.0, 1.0))
	return smoothstep(0.0, 1.0, u) if u <= 1.0 else u


func _val(key: String, def: float, u: float) -> float:
	var v = move.get(key, def)
	if v is Array:
		if v.size() == 2:
			return lerpf(float(v[0]), float(v[1]), u)
		return _curve(v, u)
	return float(v)


func _curve(v: Array, u: float) -> float:
	var n := v.size()
	var f := clampf(u, 0.0, 1.0) * (n - 1)
	var i := mini(int(f), n - 2)
	return lerpf(float(v[i]), float(v[i + 1]), smoothstep(0.0, 1.0, f - i))


func _spline(pts: Array, u: float) -> Vector3:
	var n := pts.size()
	if n == 1:
		return pts[0]
	var f := clampf(u, 0.0, 1.0) * (n - 1)
	var i := mini(int(f), n - 2)
	var lt := f - i
	var p0: Vector3 = pts[maxi(i - 1, 0)]
	var p1: Vector3 = pts[i]
	var p2: Vector3 = pts[i + 1]
	var p3: Vector3 = pts[mini(i + 2, n - 1)]
	return p1.cubic_interpolate(p2, p0, p3, lt)


func _look_target(u: float) -> Vector3:
	var l = move.get("look", null)
	if l == null:
		return _pos + camera.global_basis.z * -10.0
	if is_multi(l):
		var pts: Array = []
		for e in l:
			pts.append(stage.pos(e))
		return _spline(pts, u)
	return stage.pos(l)


## A list of specs (vs one anchor spec like ["reg:a", Vector3(...)]).
static func is_multi(l) -> bool:
	if not (l is Array) or l.is_empty():
		return false
	if l[0] is String:
		return l.size() > 1 and l[1] is String and not (l[1] as String) in ["abs"]
	return true


func _update() -> void:
	if move.is_empty():
		return
	var u := _u()
	var type := String(move.get("type", "static"))
	var p := Vector3.ZERO
	var look := Vector3.ZERO
	match type:
		"static":
			p = stage.pos(move.pos)
			look = _look_target(u)
		"path":
			var pts: Array = []
			for e in move.pos:
				pts.append(stage.pos(e))
			p = _spline(pts, u)
			look = _look_target(u)
		"orbit":
			var c: Vector3 = stage.pos(move.center)
			var base := rad_to_deg(stage.yaw_of(move.center)) if bool(move.get("rel", false)) else 0.0
			var ang: Array = move.get("ang", [0.0, 30.0])
			var a := deg_to_rad(base + lerpf(float(ang[0]), float(ang[1]), u))
			var r := _val("r", 30.0, u)
			p = c + Vector3(sin(a), 0, cos(a)) * r
			p.y = c.y + _val("h", 10.0, u)
			look = _look_target(u) if move.has("look") else c
		"track":
			var an: Array = stage.anchor(String(move.target))
			var base: Vector3 = an[0]
			var yaw: float = an[1]
			if move.has("yaw"):
				yaw = deg_to_rad(float(move.yaw))
			var off = move.get("off", Vector3(4, 2, -6))
			var o: Vector3 = off if off is Vector3 else (off[0] as Vector3).lerp(off[1], u)
			var fwd := Vector3(sin(yaw), 0, cos(yaw))
			var right := Vector3(-cos(yaw), 0, sin(yaw))
			p = base + right * o.x + fwd * o.z
			p.y = maxf(base.y, stage.ground_y(p.x, p.z)) + o.y
			if move.has("look"):
				look = _look_target(u)
			else:
				var lo: Vector3 = move.get("look_off", Vector3(0, 1.6, 4))
				look = base + right * lo.x + fwd * lo.z + Vector3.UP * lo.y
		"drift":
			var vel: Vector3 = move.get("vel", Vector3.ZERO)
			p = stage.pos(move.pos) + vel * t
			look = _look_target(u) + (vel * t if bool(move.get("look_moves", false)) else Vector3.ZERO)
	# keep above ground and water
	var gy: float = stage.ground_y(p.x, p.z) + float(move.get("min_agl", 0.45))
	p.y = maxf(p.y, gy)
	var lag := float(move.get("lag", 0.0))
	if _snap or lag <= 0.0:
		_pos = p
		_look = look
	else:
		var k := 1.0 - exp(-(1.0 / 30.0) / lag)
		_pos = _pos.lerp(p, k)
		var llag := float(move.get("look_lag", lag))
		var kl := 1.0 - exp(-(1.0 / 30.0) / maxf(0.01, llag))
		_look = _look.lerp(look, kl)
	_snap = false
	var fwd_v := _look - _pos
	if fwd_v.length() < 0.01:
		fwd_v = Vector3(0, 0, 1)
	var up := Vector3.UP
	if absf(fwd_v.normalized().dot(up)) > 0.995:
		up = Vector3(0, 0, 1)
	camera.global_position = _pos
	camera.look_at(_pos + fwd_v, up)
	_cur_look = _look
	# roll + handheld
	var roll := _val("roll", 0.0, u)
	var sh := float(move.get("shake", 0.0))
	if sh > 0.0 or roll != 0.0:
		var fq := float(move.get("shake_freq", 0.55))
		var yaw_n := _noise.get_noise_2d(t * fq, 11.0) * sh
		var pit_n := _noise.get_noise_2d(t * fq * 1.3, 47.0) * sh * 0.8
		var rol_n := _noise.get_noise_2d(t * fq * 0.7, 91.0) * sh * 0.5
		camera.rotate_object_local(Vector3.UP, deg_to_rad(yaw_n))
		camera.rotate_object_local(Vector3.RIGHT, deg_to_rad(pit_n))
		camera.rotate_object_local(Vector3.BACK, deg_to_rad(rol_n + roll))
	camera.fov = _val("fov", 40.0, u)
	attrs.exposure_multiplier = _val("expo", 1.0, u)
	_dof(u)


func _dof(u: float) -> void:
	var d: Dictionary = move.get("dof", {})
	if d.is_empty():
		attrs.dof_blur_far_enabled = false
		attrs.dof_blur_near_enabled = false
		return
	var fp: Vector3 = _cur_look
	if d.has("focus") and not (d.focus is String and d.focus == "look"):
		fp = stage.pos(d.focus)
	var dist := maxf(0.5, camera.global_position.distance_to(fp))
	attrs.dof_blur_far_enabled = true
	attrs.dof_blur_far_distance = dist * (1.0 + float(d.get("far_k", 0.35)))
	attrs.dof_blur_far_transition = dist * float(d.get("far_t", 1.2))
	attrs.dof_blur_near_enabled = bool(d.get("near", false))
	attrs.dof_blur_near_distance = dist * 0.55
	attrs.dof_blur_near_transition = dist * 0.4
	attrs.dof_blur_amount = float(d.get("amount", 0.08)) if not (d.get("amount") is Array) else lerpf(float(d.amount[0]), float(d.amount[1]), u)


func look_point() -> Vector3:
	return _cur_look
