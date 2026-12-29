extends Node3D
## Particle "channels": one GPUParticles3D per effect family (blood droplets, mist, sparks,
## dust, chunks, splinters, smoke, flames, embers). Particles are spawned from the CPU with
## emit_particle(), so every blood spray / impact / fire on the map shares ONE draw call per
## family and nothing is instanced per effect. Process shader: shaders/particles_process.gdshader.

enum { DROPS, MIST, SPARKS, DUST, CHUNKS, SPLINTERS, SMOKE, FLAMES, EMBERS, COUNT }

const PROCESS := preload("res://fx/shaders/particles_process.gdshader")
const SH_DROP := preload("res://fx/shaders/drop.gdshader")
const SH_PUFF := preload("res://fx/shaders/puff.gdshader")
const SH_SPARK := preload("res://fx/shaders/spark.gdshader")
const SH_FLAME := preload("res://fx/shaders/flame.gdshader")
const SH_FIRE_SPRITE := preload("res://fx/shaders/fire_sprite.gdshader")
const SH_SMOKE_FLIP := preload("res://fx/shaders/smoke_flip.gdshader")
const SH_EMBER := preload("res://fx/shaders/ember.gdshader")
const SH_CHUNK := preload("res://fx/shaders/chunk.gdshader")

const FLAGS := GPUParticles3D.EMIT_FLAG_POSITION | GPUParticles3D.EMIT_FLAG_VELOCITY \
		| GPUParticles3D.EMIT_FLAG_COLOR | GPUParticles3D.EMIT_FLAG_CUSTOM

## Per-frame emission cap per channel (spike protection).
var frame_cap := PackedInt32Array([900, 160, 400, 400, 300, 160, 260, 400, 200])
var amounts := PackedInt32Array([8192, 2048, 2048, 4096, 3072, 1024, 10240, 4096, 2048])
var quality := 1.0                  ## global multiplier (settings), 0.25 .. 1.5

var channels: Array[GPUParticles3D] = []
var materials: Array[ShaderMaterial] = []      ## draw materials (for light/tuning uniforms)
var _left := PackedInt32Array()
var _xf := Transform3D.IDENTITY
var emitted_total := 0
var emitted_by := PackedInt32Array()     ## per channel since start (debug / bench)
var dropped_by := PackedInt32Array()     ## per channel: refused by the frame cap


func setup(textures: Dictionary) -> void:
	name = "Particles"
	_left.resize(COUNT)
	emitted_by.resize(COUNT)
	dropped_by.resize(COUNT)
	var smoke_tex: Texture2D = textures.get("smoke")
	var noise_tex: Texture2D = textures.get("noise")
	# simulated flipbooks (fx/textures/flipbooks); the procedural shaders remain as fallback
	var fb_flame: Texture2D = textures.get("fb_torch")
	var fb_smoke_l: Texture2D = textures.get("fb_smoke_light")
	var fb_smoke_d: Texture2D = textures.get("fb_smoke_density")
	var flip := fb_flame != null and not Game.flag("fx-procedural")
	var flip_smoke := fb_smoke_l != null and fb_smoke_d != null and not Game.flag("fx-procedural")
	for i in COUNT:
		var p := GPUParticles3D.new()
		p.name = ["Drops", "Mist", "Sparks", "Dust", "Chunks", "Splinters", "Smoke", "Flames", "Embers"][i]
		p.amount = amounts[i]
		p.local_coords = false
		p.fixed_fps = 0
		p.interpolate = false
		p.explosiveness = 0.0
		p.one_shot = false
		p.visibility_aabb = AABB(Vector3(-2500, -300, -2500), Vector3(5000, 1600, 5000))
		p.layers = 1 << 2
		p.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		var pm := ShaderMaterial.new()
		pm.shader = PROCESS
		var dm := ShaderMaterial.new()
		var quad := QuadMesh.new()
		var mesh: Mesh = quad
		match i:
			DROPS:
				_proc(pm, 9.81, 0.25, 0.0, 0.0, 0.0, 1.0, 1, 0.035, 1)
				p.lifetime = 3.0
				dm.shader = SH_DROP
			MIST:
				_proc(pm, 0.6, 2.6, 0.0, 0.35, 0.6, 3.2, 0, 0.0, 0)
				pm.set_shader_parameter("grow_power", 0.45)
				p.lifetime = 4.0
				p.draw_order = GPUParticles3D.DRAW_ORDER_VIEW_DEPTH
				dm.shader = SH_PUFF
				dm.set_shader_parameter("fade_in", 0.04)
				dm.set_shader_parameter("fade_out", 0.7)
				dm.set_shader_parameter("backlight", 0.6)
				dm.set_shader_parameter("soft_distance", 0.3)
			SPARKS:
				_proc(pm, 9.81, 0.6, 0.0, 0.0, 0.0, 0.6, 1, 0.012, 3)
				p.lifetime = 2.0
				dm.shader = SH_SPARK
			DUST:
				_proc(pm, -0.08, 1.1, 0.0, 0.55, 0.9, 3.8, 0, 0.0, 0)
				pm.set_shader_parameter("grow_power", 0.4)
				p.lifetime = 14.0
				p.draw_order = GPUParticles3D.DRAW_ORDER_VIEW_DEPTH
				dm.shader = SH_PUFF
				dm.set_shader_parameter("fade_in", 0.05)
				dm.set_shader_parameter("fade_out", 0.6)
				dm.set_shader_parameter("backlight", 0.5)
				dm.set_shader_parameter("spin_rate", 0.25)
			CHUNKS, SPLINTERS:
				_proc(pm, 9.81, 0.05, 0.0, 0.0, 0.0, 1.0, 2, 0.0, 3)
				pm.set_shader_parameter("spin", 14.0)
				p.lifetime = 30.0
				p.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
				dm.shader = SH_CHUNK
				if i == CHUNKS:
					mesh = _rock_mesh()
				else:
					var b := BoxMesh.new()
					b.size = Vector3(1, 1, 1)
					mesh = b
					pm.set_shader_parameter("mesh_scale", Vector3(0.22, 0.12, 1.0))
			SMOKE:
				_proc(pm, 0.0, 0.25, 1.1, 0.85, 1.4, 6.0 if not flip_smoke else 4.2, 0, 0.0, 0)
				pm.set_shader_parameter("grow_power", 0.55)
				p.lifetime = 90.0
				p.draw_order = GPUParticles3D.DRAW_ORDER_VIEW_DEPTH
				if flip_smoke:
					dm.shader = SH_SMOKE_FLIP
					dm.set_shader_parameter("light_tex", fb_smoke_l)
					dm.set_shader_parameter("dens_tex", fb_smoke_d)
					dm.set_shader_parameter("flip_px", Vector2(fb_smoke_d.get_width(), fb_smoke_d.get_height()) / 8.0)
				else:
					dm.shader = SH_PUFF
					dm.set_shader_parameter("backlight", 0.25)
				dm.set_shader_parameter("fade_in", 0.03)
				dm.set_shader_parameter("fade_out", 0.55)
				dm.set_shader_parameter("spin_rate", 0.12)
				dm.set_shader_parameter("soft_distance", 0.5)
				dm.render_priority = -2
			FLAMES:
				if flip:
					# the flipbook flame licks by itself: the sprite only drifts up a little
					_proc(pm, 0.0, 2.4, 1.4, 0.3, 1.2, 1.2, 0, 0.0, 0)
					dm.shader = SH_FIRE_SPRITE
					dm.set_shader_parameter("flip_tex", fb_flame)
					dm.set_shader_parameter("flip_px", Vector2(fb_flame.get_width(), fb_flame.get_height()) / 8.0)
				else:
					_proc(pm, 0.0, 1.2, 4.0, 0.2, 2.0, 0.7, 0, 0.0, 0)
					dm.shader = SH_FLAME
				pm.set_shader_parameter("grow_power", 0.8)
				p.lifetime = 3.0
				p.draw_order = GPUParticles3D.DRAW_ORDER_VIEW_DEPTH
				dm.render_priority = 2
			EMBERS:
				_proc(pm, 0.4, 0.5, 3.0, 0.9, 7.0, 0.6, 0, 0.0, 1)
				p.lifetime = 8.0
				dm.shader = SH_EMBER
				dm.render_priority = 3
		if dm.shader == SH_PUFF:
			dm.set_shader_parameter("atlas", smoke_tex)
		if dm.shader in [SH_PUFF, SH_FLAME]:
			dm.set_shader_parameter("noise_tex", noise_tex)
		if dm.shader == SH_FIRE_SPRITE:
			var hdr: Dictionary = textures.get("fb_hdr", {})
			dm.set_shader_parameter("flip_hdr", float(hdr.get("torch", 4.3)))
		p.process_material = pm
		p.draw_pass_1 = mesh
		p.material_override = dm
		p.emitting = true
		p.amount_ratio = 0.0      # no automatic emission; emit_particle() only
		add_child(p)
		channels.append(p)
		materials.append(dm)


func _proc(pm: ShaderMaterial, gravity: float, drag: float, buoy: float, wind: float, turb: float,
		grow: float, align: int, stretch: float, ground: int) -> void:
	pm.set_shader_parameter("gravity", gravity)
	pm.set_shader_parameter("drag", drag)
	pm.set_shader_parameter("buoyancy", buoy)
	pm.set_shader_parameter("wind_factor", wind)
	pm.set_shader_parameter("turbulence", turb)
	pm.set_shader_parameter("grow", grow)
	pm.set_shader_parameter("align_mode", align)
	pm.set_shader_parameter("stretch", stretch)
	pm.set_shader_parameter("ground_mode", ground)


func begin_frame(paused: bool, time_scale: float) -> void:
	for i in COUNT:
		_left[i] = int(frame_cap[i] * quality)
	var sp := 0.0 if paused else time_scale
	for p in channels:
		if p.speed_scale != sp:
			p.speed_scale = sp


## Spawn one particle. life (s), size (m), ground (m, collision height), param (channel specific).
func emit(ch: int, pos: Vector3, vel: Vector3, color: Color, life: float, size: float, ground: float, param := 0.0) -> bool:
	if _left[ch] <= 0:
		dropped_by[ch] += 1
		return false
	_left[ch] -= 1
	emitted_by[ch] += 1
	_xf.origin = pos
	channels[ch].emit_particle(_xf, vel, color, Color(life, size, ground, param), FLAGS)
	emitted_total += 1
	return true


func budget(ch: int) -> int:
	return _left[ch]


## Irregular low-poly rock (jittered octahedron-sphere), unit size, flat-ish shading.
func _rock_mesh() -> Mesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var rng := RandomNumberGenerator.new()
	rng.seed = 77
	var dirs := [Vector3.RIGHT, Vector3.LEFT, Vector3.UP, Vector3.DOWN, Vector3.FORWARD, Vector3.BACK]
	var pts := {}
	for d in dirs:
		pts[d] = d * rng.randf_range(0.35, 0.55)
	var faces := [[0, 2, 4], [2, 1, 4], [1, 3, 4], [3, 0, 4], [2, 0, 5], [1, 2, 5], [3, 1, 5], [0, 3, 5]]
	for f in faces:
		var a: Vector3 = pts[dirs[f[0]]] * Vector3(1.0, 0.7, 0.9)
		var b: Vector3 = pts[dirs[f[1]]] * Vector3(1.0, 0.7, 0.9)
		var c: Vector3 = pts[dirs[f[2]]] * Vector3(1.0, 0.7, 0.9)
		var n := (b - a).cross(c - a).normalized()
		if n.dot(a + b + c) > 0.0:
			# Godot front faces are clockwise seen from outside: emit a, c, b
			var tmp := b
			b = c
			c = tmp
		else:
			n = -n
		for v in [a, b, c]:
			st.set_normal(n)
			st.add_vertex(v)
	return st.commit()
