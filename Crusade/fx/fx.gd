extends FxApi
## Visual effects module: blood, gore, fire, smoke, dust, sparks, debris, destruction,
## ragdolls, stuck arrows, decals, camera shake and screen blood.
## Reacts to Game signals on its own (see start()); other modules call the FxApi methods
## only for effects without a signal. Every effect is pooled and capped:
##   particles: 9 GPU channels fed by emit_particle()          (particles.gd)
##   decals:    2 MultiMesh projected-box layers                (decals.gd)
##   fires:     shared channels + 8 pooled lights + 3 fog vols   (fire.gd)
##   debris:    <= 300 pooled RigidBody3D chunks                (destruction.gd)
##   ragdolls:  <= 12 simulating, <= 80 frozen                  (ragdoll.gd)
##   arrows:    2 MultiMeshes (static ring + dynamic attached)  (arrows.gd)
##   gibs:      <= 48 pooled RigidBody3D heads/arms             (gore.gd)
## README.md documents tuning knobs and caps.

const Particles := preload("res://fx/particles.gd")
const Decals := preload("res://fx/decals.gd")
const Blood := preload("res://fx/blood.gd")
const Gore := preload("res://fx/gore.gd")
const Fire := preload("res://fx/fire.gd")
const Impacts := preload("res://fx/impacts.gd")
const Destruction := preload("res://fx/destruction.gd")
const Arrows := preload("res://fx/arrows.gd")
const Ragdolls := preload("res://fx/ragdoll.gd")
const Screen := preload("res://fx/screen.gd")

const TEX := {
	"blood": "res://fx/textures/blood_atlas.png",
	"scorch": "res://fx/textures/scorch_atlas.png",
	"smoke": "res://fx/textures/smoke_atlas.png",
	"noise": "res://fx/textures/noise.png",
	"screen_blood": "res://fx/textures/screen_blood.png",
}

## Quality knobs (a settings menu may change them at runtime).
var particle_quality := 1.0     ## 0.25 .. 1.5, scales particle counts
var auto_ragdolls := true       ## physical ragdolls for deaths near the camera
var gore_enabled := true        ## dismemberment and gibs (Game.setup.gore)

var parts: Node3D
var decals: Node3D
var blood: Node
var gore: Node3D
var fire: Node3D
var impacts: Node
var destruction: Node3D
var arrows: Node3D
var ragdolls: Node3D
var screen: Node

var cam: Camera3D
var cam_pos := Vector3.ZERO
var embodied: Soldier
var rng := RandomNumberGenerator.new()
var textures := {}

var _cpu_ms := 0.0
var _cpu_peak := 0.0
var _bench_t := 0.0
var _started := false


func start() -> void:
	super.start()
	_started = true
	rng.seed = (Game.setup.seed if Game.setup else 1187) * 31 + 7
	gore_enabled = Game.setup.gore if Game.setup else true
	_load_textures()
	parts = Particles.new()
	add_child(parts)
	parts.setup(textures)
	decals = Decals.new()
	add_child(decals)
	decals.setup(textures)
	blood = Blood.new()
	blood.name = "Blood"
	add_child(blood)
	blood.setup(self)
	gore = Gore.new()
	gore.name = "Gore"
	add_child(gore)
	gore.setup(self)
	fire = Fire.new()
	fire.name = "Fire"
	add_child(fire)
	fire.setup(self)
	impacts = Impacts.new()
	impacts.name = "Impacts"
	add_child(impacts)
	impacts.setup(self)
	destruction = Destruction.new()
	destruction.name = "Destruction"
	add_child(destruction)
	destruction.setup(self)
	arrows = Arrows.new()
	arrows.name = "Arrows"
	add_child(arrows)
	arrows.setup(self)
	ragdolls = Ragdolls.new()
	ragdolls.name = "Ragdolls"
	add_child(ragdolls)
	ragdolls.setup(self)
	screen = Screen.new()
	screen.name = "Screen"
	add_child(screen)
	screen.setup(self)

	Game.soldier_hit.connect(_on_soldier_hit)
	Game.soldier_died.connect(_on_soldier_died)
	Game.soldier_removed.connect(_on_soldier_removed)
	Game.blocked.connect(_on_blocked)
	Game.charge_impact.connect(_on_charge_impact)
	Game.projectile_impact.connect(_on_projectile_impact)
	Game.engine_fired.connect(_on_engine_fired)
	Game.engine_destroyed.connect(_on_engine_destroyed)
	Game.building_damaged.connect(_on_building_damaged)
	Game.building_stage_changed.connect(_on_building_stage_changed)
	Game.embodied_changed.connect(_on_embodied_changed)
	# debugging aid: --fxhide Decals,Particles,Dust,Smoke,Destruction,... (node names, any depth)
	for n in Game.arg("fxhide").split(",", false):
		var node := find_child(n, true, false)
		if node and "visible" in node:
			node.set("visible", false)
			print("FX hidden: ", node.name)
	print("FX ready: particles=%d channels, decals pools=%d splats=%d scorch=%d, gore=%s" % [
		parts.channels.size(), decals.pool_cap, decals.blood_cap, decals.scorch_cap, gore_enabled])


func _load_textures() -> void:
	for k in TEX:
		var p: String = TEX[k]
		var t: Texture2D = null
		if ResourceLoader.exists(p):
			t = load(p)
		else:
			# not imported yet: load the PNG directly (editor/test only)
			var img := Image.load_from_file(ProjectSettings.globalize_path(p))
			if img:
				img.generate_mipmaps()
				t = ImageTexture.create_from_image(img)
		if t == null:
			push_warning("fx: missing texture %s" % p)
			var img2 := Image.create(4, 4, false, Image.FORMAT_RGBA8)
			img2.fill(Color(0, 0, 0, 1))
			t = ImageTexture.create_from_image(img2)
		textures[k] = t


# ---------------------------------------------------------------------------
# frame
# ---------------------------------------------------------------------------
func _process(delta: float) -> void:
	# Game.to_menu() / start_battle() drop module references before the scene is freed
	if not _started or Game.fx != self or Game.terrain == null:
		return
	var t0 := Time.get_ticks_usec()
	var dt := Game.step(delta)
	cam = Game.active_camera()
	if cam:
		cam_pos = cam.global_position
	parts.quality = particle_quality
	parts.begin_frame(Game.paused or not Game.running, Game.time_scale)
	blood.update(dt)
	gore.update(dt)
	fire.update(dt, delta)
	impacts.update(dt)
	destruction.update(dt)
	ragdolls.update(dt)
	arrows.update()
	screen.update(delta)
	var ms := (Time.get_ticks_usec() - t0) / 1000.0
	_cpu_ms = lerpf(_cpu_ms, ms, 0.05)
	_cpu_peak = maxf(_cpu_peak * 0.995, ms)
	if Game.flag("bench"):
		_bench_t += delta
		if _bench_t >= 2.0:
			_bench_t = 0.0
			var st := stats()
			print("FXBENCH cpu_ms=%.3f peak=%.2f emitted=%d blood_decals=%d fires=%d debris=%d rag=%d/%d arrows=%d gibs=%d" % [
				_cpu_ms, _cpu_peak, st.emitted, st.decals_blood, st.fires, st.debris, st.ragdolls_active,
				st.ragdolls_frozen, st.arrows, st.gibs])
			if Game.flag("fxdebug"):
				print("FXBENCH channels emitted=%s dropped=%s" % [parts.emitted_by, parts.dropped_by])


# ---------------------------------------------------------------------------
# helpers shared by the subsystems
# ---------------------------------------------------------------------------
## 1 near the camera -> 0 at `far` or off screen (with a small margin near the camera).
func lod(pos: Vector3, near := 40.0, far := 260.0) -> float:
	if cam == null:
		return 1.0
	var d := cam_pos.distance_to(pos)
	if d > far:
		return 0.0
	if d > 8.0 and not cam.is_position_in_frustum(pos):
		return 0.0
	if d <= near:
		return 1.0
	return clampf(1.0 - (d - near) / (far - near), 0.0, 1.0)


func cam_dist(pos: Vector3) -> float:
	return cam_pos.distance_to(pos) if cam else 0.0


func ground_y(pos: Vector3) -> float:
	return Game.terrain.height(pos.x, pos.z) if Game.terrain else 0.0


func surface_at(pos: Vector3) -> StringName:
	return Game.terrain.surface(pos.x, pos.z) if Game.terrain else &"dirt"


func rand_dir() -> Vector3:
	var v := Vector3(rng.randf_range(-1, 1), rng.randf_range(-1, 1), rng.randf_range(-1, 1))
	return v.normalized() if v.length_squared() > 1e-4 else Vector3.UP


# ---------------------------------------------------------------------------
# signal handlers
# ---------------------------------------------------------------------------
func _on_soldier_hit(s: Soldier, attacker: Soldier, damage: float, hit_pos: Vector3, dir: Vector3, kind: StringName) -> void:
	blood.on_hit(s, attacker, damage, hit_pos, dir, kind)


func _on_soldier_died(s: Soldier, killer: Soldier, dir: Vector3, kind: StringName) -> void:
	blood.on_died(s, killer, dir, kind)
	if gore_enabled:
		gore.on_kill(s, killer, dir, kind)
	if auto_ragdolls and not s.is_mounted() and cam and cam_pos.distance_to(s.pos) < ragdolls.near_dist:
		ragdoll(s, ragdolls.death_impulse(s, dir, kind))
	arrows.on_died(s)


func _on_soldier_removed(s: Soldier) -> void:
	ragdolls.on_removed(s)
	arrows.on_removed(s)
	blood.on_removed(s)


func _on_blocked(s: Soldier, attacker: Soldier, pos: Vector3) -> void:
	impacts.on_blocked(s, attacker, pos)


func _on_charge_impact(r: Regiment, pos: Vector3, strength: float) -> void:
	impacts.on_charge(r, pos, strength)


func _on_projectile_impact(kind: StringName, pos: Vector3, radius: float, faction: int, surface: StringName) -> void:
	impacts.on_projectile(kind, pos, radius, faction, surface)


func _on_engine_fired(e: SiegeEngine) -> void:
	impacts.on_engine_fired(e)


func _on_engine_destroyed(e: SiegeEngine) -> void:
	impacts.on_engine_destroyed(e)


func _on_building_damaged(b: Building, amount: float, hit_pos: Vector3, kind: StringName) -> void:
	destruction.on_damaged(b, amount, hit_pos, kind)


func _on_building_stage_changed(b: Building, stage: int) -> void:
	destruction.on_stage(b, stage)


func _on_embodied_changed(s: Soldier) -> void:
	embodied = s
	screen.on_embodied(s)


# ---------------------------------------------------------------------------
# FxApi
# ---------------------------------------------------------------------------
func blood_hit(pos: Vector3, dir: Vector3, amount := 1.0, kind: StringName = &"blade") -> void:
	if _started:
		blood.spray(pos, dir, amount, kind)


func blood_pool(pos: Vector3, size := 1.0) -> void:
	if _started:
		decals.blood(Game.terrain.ground(pos) if Game.terrain else pos, 1.4 * size, &"pool", 0.0, 0.5, 18.0 * size)


func dismember(s: Soldier, part: int, dir: Vector3) -> bool:
	if not _started or s == null:
		return false
	return gore.dismember(s, part, dir)


func impact(pos: Vector3, normal: Vector3, surface: StringName, kind: StringName, power := 1.0) -> void:
	if _started:
		impacts.impact(pos, normal, surface, kind, power)


func spark(pos: Vector3, dir: Vector3) -> void:
	if _started:
		impacts.spark(pos, dir, 1.0)


func dust(pos: Vector3, radius: float, amount := 1.0) -> void:
	if _started:
		impacts.dust(pos, radius, amount, surface_at(pos))


func explosion(pos: Vector3, radius: float, fire_ := false) -> void:
	if _started:
		impacts.explosion(pos, radius, fire_)


func start_fire(pos: Vector3, radius: float, intensity := 1.0, duration := -1.0, attach: Node3D = null) -> int:
	if not _started:
		return -1
	return fire.start_fire(pos, radius, intensity, duration, attach)


func set_fire(id: int, intensity: float) -> void:
	if _started:
		fire.set_fire(id, intensity)


func stop_fire(id: int) -> void:
	if _started:
		fire.stop_fire(id)


func smoke(pos: Vector3, size: float, duration: float) -> void:
	if _started:
		fire.smoke_source(pos, size, duration, &"smoke")


func collapse(b: Building) -> void:
	if not _started:
		super.collapse(b)
		return
	destruction.collapse(b)


func debris(pos: Vector3, count: int, size: float, material_hint: StringName, force: float) -> void:
	if _started:
		destruction.debris(pos, count, size, material_hint, force)


func stick_arrow(pos: Vector3, dir: Vector3, attach: Soldier = null) -> void:
	if _started:
		arrows.stick(pos, dir, attach)


func shake(pos: Vector3, strength: float) -> void:
	if _started:
		screen.shake(pos, strength)


func ragdoll(s: Soldier, impulse: Vector3) -> bool:
	if not _started or s == null:
		return false
	return ragdolls.ragdoll(s, impulse)


func screen_blood(amount: float) -> void:
	if _started:
		screen.add_blood(amount)


func stats() -> Dictionary:
	if not _started:
		return {}
	return {
		"cpu_ms": _cpu_ms,
		"cpu_peak_ms": _cpu_peak,
		"emitted": parts.emitted_total,
		"decals_blood": decals.count("blood"),
		"decals_scorch": decals.count("scorch"),
		"fires": fire.count(),
		"lights": fire.lights_used(),
		"debris": destruction.active_debris(),
		"collapsing": destruction.collapsing(),
		"ragdolls_active": ragdolls.active_count(),
		"ragdolls_frozen": ragdolls.frozen_count(),
		"arrows": arrows.count(),
		"gibs": gore.gib_count(),
	}
