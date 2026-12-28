extends RefCounted
## Total War style general's camera: from 3 m above the grass to 600 m above the map.
## Owned by ui/command.gd, which feeds it input and calls update() every frame.
##  - height-scaled WASD pan, Q/E rotate, wheel zoom with smooth damping (towards the cursor)
##  - pitch flattens near the ground, middle-drag orbits (yaw + pitch bias)
##  - terrain and building collision, map bounds, fly-to, follow target

const MIN_H := 3.0
const MAX_H := 600.0

var camera: Camera3D
var focus := Vector3.ZERO          ## ground point the camera looks at
var yaw := 0.0                     ## camera yaw (looks along -Z of Basis(UP, yaw))
var height := 90.0                 ## current eye height above the focus ground
var height_target := 90.0
var pitch_bias := 0.0              ## middle-drag adjustment added to the automatic pitch
var pitch := -0.9                  ## resulting pitch (negative = looking down)
var dist := 120.0                  ## eye distance to focus (derived)
var speed_mult := 1.0

var _fly_target := Vector3.INF     ## focus() animation target
var _fly_t := 0.0
var _focus_y := 0.0
var _yaw_vel := 0.0
var _pan_vel := Vector3.ZERO
var _zoom_anchor := Vector3.INF    ## ground point under the cursor when zooming
var _zoom_anchor_amt := 0.0
var follow: Callable               ## returns Vector3 (INF to stop following)


func _init(cam: Camera3D) -> void:
	camera = cam


func set_focus_now(p: Vector3) -> void:
	focus = p
	_focus_y = p.y
	_fly_target = Vector3.INF


func fly_to(p: Vector3, h := -1.0) -> void:
	_fly_target = p
	_fly_t = 0.0
	if h > 0.0:
		height_target = clampf(h, MIN_H, MAX_H)


func is_flying() -> bool:
	return _fly_target != Vector3.INF


## wheel zoom: steps > 0 zooms in. anchor = ground under the cursor (INF = none)
func zoom(steps: float, anchor := Vector3.INF) -> void:
	var f := pow(0.84, steps)
	var before := height_target
	height_target = clampf(height_target * f, MIN_H, MAX_H)
	if anchor != Vector3.INF and steps > 0.0 and before > height_target:
		# move part of the way towards the cursor (feels like zooming into the point)
		_zoom_anchor = anchor
		_zoom_anchor_amt += (1.0 - height_target / before) * 0.55


func orbit(rel: Vector2) -> void:
	yaw -= rel.x * 0.0055
	pitch_bias = clampf(pitch_bias + rel.y * 0.0035, -0.55, 0.45)


func rotate(dir: float, delta: float) -> void:
	_yaw_vel = lerpf(_yaw_vel, dir * 1.7, minf(1.0, delta * 10.0))


func pan(move: Vector2, delta: float, fast := false) -> void:
	## move: x right, y forward (screen frame), each -1..1
	var spd := (height * 1.15 + 14.0) * speed_mult * (2.6 if fast else 1.0)
	var want := Basis(Vector3.UP, yaw) * Vector3(move.x, 0.0, -move.y) * spd
	_pan_vel = _pan_vel.lerp(want, minf(1.0, delta * (14.0 if move != Vector2.ZERO else 9.0)))
	if move != Vector2.ZERO:
		_fly_target = Vector3.INF


static func auto_pitch(h: float) -> float:
	var t := clampf((log(h) - log(MIN_H)) / (log(240.0) - log(MIN_H)), 0.0, 1.0)
	t = t * t * (3.0 - 2.0 * t)
	return -lerpf(0.13, 1.03, t)


func update(delta: float) -> void:
	if camera == null:
		return
	var t := Game.terrain
	# rotation inertia
	yaw += _yaw_vel * delta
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
		var k := 1.0 - exp(-delta * 5.0)
		focus = focus.lerp(_fly_target, k)
		if focus.distance_to(_fly_target) < 0.5 or _fly_t > 4.0:
			_fly_target = Vector3.INF
	focus += _pan_vel * delta
	_pan_vel = _pan_vel.move_toward(Vector3.ZERO, delta * height * 0.5)
	# zoom (log-space damping)
	var lh := lerpf(log(height), log(height_target), 1.0 - exp(-delta * 9.0))
	height = clampf(exp(lh), MIN_H, MAX_H)
	if _zoom_anchor != Vector3.INF and _zoom_anchor_amt > 0.0001:
		var take := _zoom_anchor_amt * (1.0 - exp(-delta * 9.0))
		_zoom_anchor_amt -= take
		var to := _zoom_anchor - focus
		to.y = 0.0
		focus += to * minf(take, 1.0)
	elif _zoom_anchor_amt <= 0.0001:
		_zoom_anchor = Vector3.INF
	# bounds + ground
	if t:
		focus = t.clamp_to_map(focus, 6.0)
		var gy := t.height(focus.x, focus.z)
		_focus_y = gy if absf(_focus_y - gy) > 40.0 else lerpf(_focus_y, gy, minf(1.0, delta * 8.0))
	focus.y = _focus_y
	# pitch & placement
	pitch = clampf(auto_pitch(height) + pitch_bias, -1.45, -0.04)
	dist = height / maxf(0.05, sin(-pitch))
	var off := Basis(Vector3.UP, yaw) * Basis(Vector3.RIGHT, pitch) * Vector3(0, 0, dist)
	var eye := focus + off
	# collision: terrain under the eye and along the way, buildings
	if t:
		var floor_y := _floor_at(eye)
		var mid := focus + off * 0.5
		floor_y = maxf(floor_y, _floor_at(mid) - dist * 0.25)
		if eye.y < floor_y:
			eye.y = floor_y
	camera.global_position = eye
	var look := focus + Vector3.UP * clampf(height * 0.05, 0.4, 1.4)
	if eye.distance_to(look) > 0.01:
		camera.look_at(look, Vector3.UP)
	# keep far plane and near plane sensible across the range
	camera.near = clampf(height * 0.01, 0.05, 1.5)


func _floor_at(p: Vector3) -> float:
	var t := Game.terrain
	var y := t.height(p.x, p.z) + 1.6
	if t.is_water(p.x, p.z):
		y = maxf(y, t.water_level + 1.6)
	var eco := Game.economy
	if eco and p.y - y < 30.0:   # buildings are < 25 m tall: skip when high above
		for b: Building in eco.buildings:
			if not b.alive:
				continue
			var dx := b.pos.x - p.x
			var dz := b.pos.z - p.z
			var r := b.radius() + 2.0
			if dx * dx + dz * dz < r * r and b.contains(p, 2.0):
				y = maxf(y, b.pos.y + b.height + 2.0)
	return y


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
