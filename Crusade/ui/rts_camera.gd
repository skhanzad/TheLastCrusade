extends RefCounted
## Total War style general's camera, from a man's shoulder to 760 m out over the map.
## Owned by ui/command.gd, which feeds it input and calls update() every frame.
##  - zoom works on the eye distance in log space: a critically damped spring (≈0.15 s,
##    no overshoot), 13 % per wheel notch, fractional notches from touchpads and gestures
##  - exact zoom-to-cursor: every frame of the zoom the focus is shifted so the ground
##    point under the cursor stays under it; centre zoom near the horizon, while following
##    a regiment, in the cinematic orbit, during fly-to and blends
##  - pitch ≈57° looking down over most of the range, flattening to 12° only in the last
##    ~30 m so the final notches bring you in among the men instead of swinging to the sky
##  - smooth collision: a smoothed floor over terrain, water, walls and keeps plus a line
##    of sight check; when the floor holds the eye up the zoom target is raised with it,
##    so there is no dead wheel travel over buildings
##  - height-scaled WASD pan with an inertial glide, Q/E rotate, middle-drag orbit,
##    follow target, cinematic orbit, fly-to, blend-in from another camera pose

const D_MIN := 5.5             ## closest eye distance to the look point (m)
const D_KNEE := 36.0           ## below this the view flattens towards the men
const D_MAX := 760.0
const P_LOW := 0.21            ## pitch (down) at D_MIN: 12°
const P_MID := 0.995           ## 57° at D_KNEE
const P_HIGH := 1.08           ## 62° at D_MAX
const NOTCH := 0.87            ## distance factor per wheel notch (13 %)
const ZOOM_W := 26.0           ## spring rate (critically damped, log space)
const LOOK_LOW := 1.35         ## close up the camera looks at the men's chests
## kept for callers that think in heights
const MIN_H := 2.5
const MAX_H := 680.0

var camera: Camera3D
var focus := Vector3.ZERO          ## ground point the camera looks at
var yaw := 0.0                     ## camera yaw (looks along -Z of Basis(UP, yaw))
var pitch_bias := 0.0              ## middle-drag adjustment (positive = flatter)
var pitch := -0.9                  ## resulting pitch (negative = looking down)
var dist := 120.0                  ## eye distance to the look point
var speed_mult := 1.0
var zoom_to_cursor := true
var follow: Callable               ## returns Vector3 (INF to stop following)
var orbit_speed := 0.0             ## rad/s, cinematic orbit (0 = off)
var fov := 55.0

## Eye height above the focus ground (derived from the distance; settable).
var height: float:
	get:
		return height_for(exp(_ld))
	set(v):
		_ld = log(distance_for(v))
		_ld_v = 0.0
		_floor_s = -INF
		_cam_pitch_ok = false
var height_target: float:
	get:
		return height_for(exp(_ld_t))
	set(v):
		_ld_t = log(distance_for(v))
		_anchor = Vector3.INF

var _ld := log(120.0)              ## log eye distance (current, target, velocity)
var _ld_t := log(120.0)
var _ld_v := 0.0
var _anchor := Vector3.INF         ## ground point held under the cursor while zooming
var _anchor_s := Vector2.INF
var _anchor_hold := 0.0
var _fly_target := Vector3.INF     ## focus() animation target
var _fly_t := 0.0
var _focus_y := 0.0
var _focus_y_ok := false
var _floor_s := -INF               ## smoothed collision floor for the eye
var _cam_pitch := -0.9             ## camera pitch actually shown (rate-limited)
var _cam_pitch_ok := false
var _yaw_vel := 0.0
var _pan_vel := Vector3.ZERO
var _blend_from := Transform3D()
var _blend_fov := 55.0
var _blend_t := -1.0
var _blend_dur := 0.7
var _orbit_t := 0.0


func _init(cam: Camera3D) -> void:
	camera = cam


# -----------------------------------------------------------------------------
# Shape of the zoom range
# -----------------------------------------------------------------------------
## Downward pitch (radians, positive) at eye distance d, before the middle-drag bias.
static func pitch_for(d: float) -> float:
	if d <= D_KNEE:
		var u := clampf((d - D_MIN) / (D_KNEE - D_MIN), 0.0, 1.0)
		return lerpf(P_LOW, P_MID, u * u * (3.0 - 2.0 * u))
	var v := clampf((log(d) - log(D_KNEE)) / (log(D_MAX) - log(D_KNEE)), 0.0, 1.0)
	return lerpf(P_MID, P_HIGH, v)


static func look_for(d: float) -> float:
	var u := clampf((d - D_MIN) / (70.0 - D_MIN), 0.0, 1.0)
	return lerpf(LOOK_LOW, 0.0, u * u * (3.0 - 2.0 * u))


## Eye height above the focus ground at eye distance d.
static func height_for(d: float) -> float:
	return look_for(d) + d * sin(pitch_for(d))


## Eye distance that gives eye height h (inverse of height_for; it is monotonic).
static func distance_for(h: float) -> float:
	var lo := log(D_MIN)
	var hi := log(D_MAX)
	if h <= height_for(D_MIN):
		return D_MIN
	if h >= height_for(D_MAX):
		return D_MAX
	for _i in 24:
		var m := (lo + hi) * 0.5
		if height_for(exp(m)) < h:
			lo = m
		else:
			hi = m
	return exp((lo + hi) * 0.5)


static func auto_pitch(h: float) -> float:
	return -pitch_for(distance_for(h))


# -----------------------------------------------------------------------------
# Input
# -----------------------------------------------------------------------------
func set_focus_now(p: Vector3) -> void:
	focus = p
	_focus_y = p.y
	_focus_y_ok = true
	_fly_target = Vector3.INF
	_anchor = Vector3.INF
	_floor_s = -INF
	_cam_pitch_ok = false


func fly_to(p: Vector3, h := -1.0) -> void:
	_fly_target = p
	_fly_t = 0.0
	_anchor = Vector3.INF
	if h > 0.0:
		height_target = h


func is_flying() -> bool:
	return _fly_target != Vector3.INF


## Zoom by `steps` notches (> 0 = in; fractional for touchpads and gestures). With a
## screen position and zoom_to_cursor on, the ground under that point stays under it.
func zoom(steps: float, screen := Vector2.INF) -> void:
	if steps == 0.0 or not is_finite(steps):
		return
	_ld_t = clampf(_ld_t + steps * log(NOTCH), log(D_MIN), log(D_MAX))
	if screen == Vector2.INF or not zoom_to_cursor or not _can_anchor():
		_anchor = Vector3.INF
		return
	if _anchor != Vector3.INF and _anchor_s.distance_to(screen) < 3.0:
		_anchor_hold = 0.0
		return   # same spot: keep the point picked by the first notch
	_anchor = Vector3.INF
	if Game.terrain == null or camera == null:
		return
	var o := camera.project_ray_origin(screen)
	var d := camera.project_ray_normal(screen)
	if d.y > -0.06:
		return   # at or above the horizon: centre zoom
	var a := _pick(o, d)
	if a == Vector3.INF or o.distance_to(a) > 2.5 * maxf(dist, 8.0):
		return   # too far out (grazing ray): centre zoom
	_anchor = a
	_anchor_s = screen
	_anchor_hold = 0.0


func _can_anchor() -> bool:
	return not follow.is_valid() and orbit_speed == 0.0 and _fly_target == Vector3.INF and _blend_t < 0.0


func orbit(rel: Vector2) -> void:
	orbit_speed = 0.0
	_anchor = Vector3.INF
	yaw -= rel.x * 0.0055
	pitch_bias = clampf(pitch_bias + rel.y * 0.0035, -0.55, 0.45)


func rotate(dir: float, delta: float) -> void:
	if dir != 0.0:
		orbit_speed = 0.0
		_anchor = Vector3.INF
	_yaw_vel = lerpf(_yaw_vel, dir * 1.7, minf(1.0, delta * 10.0))


func pan(move: Vector2, delta: float, fast := false) -> void:
	## move: x right, y forward (screen frame), each -1..1
	var spd := (height * 1.15 + 14.0) * speed_mult * (2.6 if fast else 1.0)
	var want := Basis(Vector3.UP, yaw) * Vector3(move.x, 0.0, -move.y) * spd
	# quick to start, a soft glide to rest when the keys are released
	_pan_vel = _pan_vel.lerp(want, minf(1.0, delta * (12.0 if move != Vector2.ZERO else 4.5)))
	if move != Vector2.ZERO:
		_fly_target = Vector3.INF
		orbit_speed = 0.0
		_anchor = Vector3.INF


## Screen-space pan (touchpad two-finger drag): `px` pixels of drag.
func drag_pan(px: Vector2) -> void:
	var k := height * 1.15 / maxf(camera.get_viewport().get_visible_rect().size.y, 1.0) if camera else 0.1
	focus += Basis(Vector3.UP, yaw) * Vector3(px.x, 0.0, px.y) * k * 1.6
	_fly_target = Vector3.INF
	_anchor = Vector3.INF


# -----------------------------------------------------------------------------
# Per frame
# -----------------------------------------------------------------------------
func update(delta: float) -> void:
	if camera == null:
		return
	var t := Game.terrain
	delta = clampf(delta, 0.0, 0.1)
	# rotation inertia, cinematic orbit (eases in)
	yaw += _yaw_vel * delta
	if orbit_speed != 0.0:
		_orbit_t = minf(1.0, _orbit_t + delta * 0.5)
		yaw += orbit_speed * delta * _orbit_t * _orbit_t
	else:
		_orbit_t = 0.0
	_yaw_vel = move_toward(_yaw_vel, 0.0, delta * 6.0)
	# follow / fly-to / pan
	if follow.is_valid():
		var fp: Vector3 = follow.call()
		if fp == Vector3.INF:
			follow = Callable()
		else:
			focus = focus.lerp(fp, minf(1.0, delta * 4.0))
	if _fly_target != Vector3.INF:
		_fly_t += delta
		focus = focus.lerp(_fly_target, 1.0 - exp(-delta * 5.0))
		if focus.distance_to(_fly_target) < 0.5 or _fly_t > 4.0:
			_fly_target = Vector3.INF
	focus += _pan_vel * delta
	_pan_vel = _pan_vel.move_toward(Vector3.ZERO, delta * height * 0.25)
	# zoom: critically damped spring on log distance (exact step, never overshoots a
	# resting target)
	var e := _ld - _ld_t
	var tmp := (_ld_v + ZOOM_W * e) * delta
	var ex := exp(-ZOOM_W * delta)
	_ld = _ld_t + (e + tmp) * ex
	_ld_v = (_ld_v - ZOOM_W * tmp) * ex
	_ld = clampf(_ld, log(D_MIN), log(D_MAX))
	var d := exp(_ld)
	# bounds + focus height (smoothed, never snapped)
	if t:
		focus = t.clamp_to_map(focus, 6.0)
		var gy := t.height(focus.x, focus.z)
		if not _focus_y_ok:
			_focus_y = gy
			_focus_y_ok = true
		else:
			_focus_y = lerpf(_focus_y, gy, 1.0 - exp(-delta * 9.0))
	focus.y = _focus_y
	# pose
	var pd := clampf(pitch_for(d) - pitch_bias, 0.04, 1.45)
	pitch = -pd
	dist = d
	var look := focus + Vector3.UP * look_for(d)
	var b := Basis(Vector3.UP, yaw) * Basis(Vector3.RIGHT, -pd)
	var eye := look + b * Vector3(0.0, 0.0, d)
	# collision: a smoothed floor (terrain, water, roofs, line of sight), a hard floor
	var held := false
	if t:
		var fl := _floors(eye, look)
		var soft: float = fl[0]
		var hard: float = fl[1]
		if _floor_s == -INF:
			_floor_s = soft
		else:
			_floor_s = lerpf(_floor_s, soft, 1.0 - exp(-delta * (12.0 if soft > _floor_s else 6.0)))
		var floor_y := maxf(_floor_s, hard)
		if eye.y < floor_y:
			held = floor_y - eye.y > 0.5
			eye.y = floor_y
		# zooming in may not push the target below what the floor allows (no dead wheel
		# travel over keeps and hills); it never zooms the player out by itself
		var need := maxf(soft, hard)
		if _ld_t < _ld and look.y + exp(_ld_t) * sin(clampf(pitch_for(exp(_ld_t)) - pitch_bias, 0.04, 1.45)) < need - 0.3:
			_ld_t = maxf(_ld_t, minf(log(_clear_distance(need)), _ld))
	# orientation: pitch towards the look point, rate-limited so floors never pop the view
	var to := look - eye
	var want := atan2(to.y, Vector2(to.x, to.z).length())
	if not _cam_pitch_ok or _blend_t >= 0.0:
		_cam_pitch = want
		_cam_pitch_ok = true
	else:
		var step := (want - _cam_pitch) * (1.0 - exp(-delta * 18.0))
		var cap := 4.2 * delta
		_cam_pitch += clampf(step, -cap, cap)
	camera.global_transform = Transform3D(Basis(Vector3.UP, yaw) * Basis(Vector3.RIGHT, _cam_pitch), eye)
	if held:
		_anchor = Vector3.INF
	camera.near = clampf(d * 0.01, 0.05, 1.5)
	camera.fov = fov
	# exact zoom-to-cursor: shift so the anchored ground point is under the cursor again
	if _anchor != Vector3.INF:
		var moving := absf(_ld - _ld_t) > 0.0004 or absf(_ld_v) > 0.002
		_anchor_hold = 0.0 if moving else _anchor_hold + delta
		if _anchor_hold > 0.3 or not _can_anchor():
			_anchor = Vector3.INF
		else:
			var o := camera.project_ray_origin(_anchor_s)
			var rd := camera.project_ray_normal(_anchor_s)
			if rd.y < -0.03:
				var p := o + rd * ((_anchor.y - o.y) / rd.y)
				var sh := Vector3(_anchor.x - p.x, 0.0, _anchor.z - p.z)
				focus += sh
				camera.global_position = eye + sh
			else:
				_anchor = Vector3.INF
	if _blend_t >= 0.0:
		_blend_t += delta
		var k := clampf(_blend_t / _blend_dur, 0.0, 1.0)
		k = k * k * (3.0 - 2.0 * k)
		camera.global_transform = _blend_from.interpolate_with(camera.global_transform, k)
		camera.fov = lerpf(_blend_fov, fov, k)
		camera.near = lerpf(0.08, camera.near, k)
		if k >= 1.0:
			_blend_t = -1.0


## First thing a ray hits: terrain or a building block (footprint x height).
func _pick(o: Vector3, d: Vector3) -> Vector3:
	var best: Vector3 = Game.terrain.pick(o, d, 4000.0)
	var best_t := o.distance_to(best) if best != Vector3.INF else INF
	var eco := Game.economy
	if eco == null:
		return best
	for b: Building in eco.buildings:
		if not b.alive:
			continue
		var inv := b.basis().inverse()
		var lo := inv * (o - b.pos)
		var ld := inv * d
		var mn := Vector3(-b.size.x * 0.5, 0.0, -b.size.y * 0.5)
		var mx := Vector3(b.size.x * 0.5, b.height, b.size.y * 0.5)
		var t0 := 0.0
		var t1 := best_t
		var hit := true
		for ax in 3:
			if absf(ld[ax]) < 1e-6:
				if lo[ax] < mn[ax] or lo[ax] > mx[ax]:
					hit = false
					break
			else:
				var ta := (mn[ax] - lo[ax]) / ld[ax]
				var tb := (mx[ax] - lo[ax]) / ld[ax]
				t0 = maxf(t0, minf(ta, tb))
				t1 = minf(t1, maxf(ta, tb))
				if t0 > t1:
					hit = false
					break
		if hit and t0 < best_t:
			best_t = t0
			best = o + d * t0
	return best


## Shortest eye distance whose natural eye height clears `need` (zoom target floor).
func _clear_distance(need: float) -> float:
	var lo := log(D_MIN)
	var hi := log(D_MAX)
	for _i in 18:
		var m := (lo + hi) * 0.5
		var dd := exp(m)
		var y := focus.y + look_for(dd) + dd * sin(clampf(pitch_for(dd) - pitch_bias, 0.04, 1.45))
		if y < need:
			lo = m
		else:
			hi = m
	return exp(hi)


## [soft floor (smoothed), hard floor (never below), floor at the eye itself].
## Soft: terrain/water clearance at the eye, building roofs near it and a line of sight
## from the eye to the look point over ridges, walls and keeps.
func _floors(eye: Vector3, look: Vector3) -> Array:
	var t := Game.terrain
	var gy := t.height(eye.x, eye.z)
	var hard := gy + 0.4
	var at_eye := gy + 1.2
	if t.is_water(eye.x, eye.z):
		at_eye = maxf(at_eye, t.water_level + 1.2)
	var soft := at_eye
	# line of sight over the ground between the eye and what it looks at
	for f: float in [0.4, 0.65, 0.85]:
		var q := look.lerp(eye, f)
		var qy := t.height(q.x, q.z) + 0.6
		if qy > q.y:
			soft = maxf(soft, look.y + (qy - look.y) / f)
	var eco := Game.economy
	if eco and eye.y - gy < 70.0:
		var q1 := look.lerp(eye, 0.5)
		var q2 := look.lerp(eye, 0.8)
		for b: Building in eco.buildings:
			if not b.alive:
				continue
			var top := b.pos.y + b.height
			var rr := b.radius() + 7.0
			var r2 := rr * rr
			var dx := b.pos.x - eye.x
			var dz := b.pos.z - eye.z
			if dx * dx + dz * dz < r2:
				# look ahead 6 m so the smoothed floor is up before the eye gets there
				if b.contains(eye, 6.0):
					soft = maxf(soft, top + 3.0)
					if b.contains(eye, 2.5):
						at_eye = maxf(at_eye, top + 3.0)
				if b.contains(eye, 0.6):
					hard = maxf(hard, top + 1.0)
			# walls and keeps standing between the eye and the look point (when the look
			# point is inside a building, only the roof floor above applies)
			if (q1.y < top + 0.8 or q2.y < top + 0.8) and b.contains(look, 0.0):
				continue
			if q1.y < top + 0.8:
				var ax := b.pos.x - q1.x
				var az := b.pos.z - q1.z
				if ax * ax + az * az < r2 and b.contains(q1, 0.5):
					soft = maxf(soft, look.y + (top + 0.8 - look.y) / 0.5)
			if q2.y < top + 0.8:
				var bx := b.pos.x - q2.x
				var bz := b.pos.z - q2.z
				if bx * bx + bz * bz < r2 and b.contains(q2, 0.5):
					soft = maxf(soft, look.y + (top + 0.8 - look.y) / 0.8)
	return [soft, hard, at_eye]


## Start from another camera pose (e.g. the embodied third-person camera) and ease into
## the rig's own view over `dur` seconds.
func blend_from(xf: Transform3D, from_fov: float, dur := 0.8) -> void:
	_blend_from = xf
	_blend_fov = from_fov
	_blend_dur = maxf(0.05, dur)
	_blend_t = 0.0
	_anchor = Vector3.INF


func is_blending() -> bool:
	return _blend_t >= 0.0


## Ground position of a viewport point on the plane at the focus height (cheap, for the
## minimap frustum). Returns INF when the ray points above the horizon.
func ground_on_plane(screen: Vector2) -> Vector3:
	var o := camera.project_ray_origin(screen)
	var d := camera.project_ray_normal(screen)
	if d.y > -0.01:
		d.y = -0.01
	var tt := (focus.y - o.y) / d.y
	if tt < 0.0:
		return Vector3.INF
	return o + d * minf(tt, 4000.0)
