extends Node3D
## Third-person over-the-shoulder camera for the embodied soldier.
## Mouse look (yaw/pitch), wheel distance, V shoulder swap, smoothing, collision against
## terrain (Game.terrain.height) and buildings (physics layer 2), bow zoom, impact punch,
## own shake when the fx module is a stub (otherwise Game.fx.shake does it), death orbit.

const BUILDING_MASK := 2

var camera: Camera3D
var yaw := 0.0
var pitch := -0.18
var dist := 3.1
var dist_target := 3.1
var side := 1.0                 ## +1 right shoulder, -1 left
var mounted := false
var aim := 0.0                  ## 0..1 bow zoom
var death_mode := false
var sensitivity := 0.0024
var fov_base := 72.0

var _pivot := Vector3.ZERO
var _side_s := 1.0
var _dist_s := 3.1
var _trauma := 0.0
var _punch := 0.0
var _t := 0.0
var _ray := PhysicsRayQueryParameters3D.new()
var _initialized := false


func _ready() -> void:
	camera = Camera3D.new()
	camera.name = "AvatarCamera"
	camera.fov = fov_base
	camera.near = 0.08
	camera.far = 6000.0
	add_child(camera)
	_ray.collision_mask = BUILDING_MASK


func activate(from: Camera3D, at: Vector3, facing: float, is_mounted: bool) -> void:
	mounted = is_mounted
	yaw = facing
	pitch = -0.16
	dist_target = 4.6 if mounted else 3.1
	_dist_s = dist_target
	dist = dist_target
	death_mode = false
	aim = 0.0
	_pivot = at + Vector3.UP * _pivot_h()
	_initialized = true
	if from and from != camera:
		camera.global_transform = from.global_transform
		camera.fov = from.fov
	camera.current = true


func deactivate() -> void:
	camera.current = false
	_initialized = false


func look(delta: Vector2) -> void:
	yaw = wrapf(yaw - delta.x * sensitivity * (1.0 - aim * 0.55), -PI, PI)
	pitch = clampf(pitch - delta.y * sensitivity * (1.0 - aim * 0.55), -1.25, 0.95)


func zoom(steps: float) -> void:
	var lo := 2.2 if not mounted else 3.2
	var hi := 7.5 if not mounted else 10.0
	dist_target = clampf(dist_target * pow(1.12, steps), lo, hi)


func swap_shoulder() -> void:
	side = -side


func shake(amount: float) -> void:
	_trauma = minf(1.0, _trauma + amount)


func punch(amount: float) -> void:
	_punch = minf(1.5, _punch + amount)


func _pivot_h() -> float:
	return 2.75 if mounted else 1.62


## focus = body ground position (with jump), real_dt = unscaled delta (smooth in slow-mo)
func update(real_dt: float, focus: Vector3) -> void:
	if not _initialized:
		return
	_t += real_dt
	var target_pivot := focus + Vector3.UP * (0.8 if death_mode else _pivot_h())
	var k := 1.0 - exp(-real_dt * (6.0 if death_mode else 16.0))
	_pivot = _pivot.lerp(target_pivot, k)
	# keep vertical lag small so jumps/bob read but don't wobble
	_pivot.y = lerpf(_pivot.y, target_pivot.y, 1.0 - exp(-real_dt * 10.0))
	if death_mode:
		yaw = wrapf(yaw + real_dt * 0.22, -PI, PI)
		pitch = lerpf(pitch, -0.42, 1.0 - exp(-real_dt * 1.5))
		dist_target = lerpf(dist_target, 5.0, 1.0 - exp(-real_dt * 1.0))
	_side_s = lerpf(_side_s, side, 1.0 - exp(-real_dt * 8.0))
	var want := dist_target * lerpf(1.0, 0.8, aim)
	_dist_s = lerpf(_dist_s, want, 1.0 - exp(-real_dt * 7.0))
	var basis := Basis(Vector3.UP, yaw + PI) * Basis(Vector3.RIGHT, pitch)
	var shoulder := 0.0 if death_mode else (0.52 if not mounted else 0.7) * _side_s * lerpf(1.0, 1.6, aim)
	var local := Vector3(shoulder, 0.08, _dist_s)
	var desired := _pivot + basis * local
	var d := _collide(_pivot + basis * Vector3(shoulder, 0.08, 0.0), desired)
	# shake (own, only with the stub fx) and punch (always: a small FOV/roll kick)
	_trauma = maxf(0.0, _trauma - real_dt * 1.6)
	_punch = maxf(0.0, _punch - real_dt * 4.5)
	var sh := _trauma * _trauma
	var off := Vector3(sin(_t * 37.0), sin(_t * 41.0 + 1.3), 0.0) * sh * 0.12
	var roll := sin(_t * 29.0) * sh * 0.05 + sin(_t * 23.0) * _punch * 0.012
	camera.global_transform = Transform3D(basis * Basis(Vector3.FORWARD, roll), d + basis * off)
	var fov := lerpf(fov_base, 38.0, aim) + _punch * 2.2
	camera.fov = lerpf(camera.fov, fov, 1.0 - exp(-real_dt * 12.0))


func _collide(from: Vector3, to: Vector3) -> Vector3:
	var out := to
	# buildings
	var w := get_world_3d()
	if w and w.direct_space_state:
		_ray.from = from
		_ray.to = to
		var hit := w.direct_space_state.intersect_ray(_ray)
		if not hit.is_empty():
			var p: Vector3 = hit.position
			out = p + (from - p).normalized() * 0.25
	# terrain: walk the segment and stop above the ground
	var seg := out - from
	var n := 8
	for i in range(1, n + 1):
		var q := from + seg * (float(i) / n)
		var h: float = Game.terrain.height(q.x, q.z) + 0.35
		if q.y < h:
			if i == 1:
				out = Vector3(q.x, h, q.z)
			else:
				out = from + seg * (float(i - 1) / n)
				out.y = maxf(out.y, Game.terrain.height(out.x, out.z) + 0.35)
			break
	return out
