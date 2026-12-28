extends Node3D
## Ambient wildlife (visual only, no sim effect):
##  - wading herons and egrets in marsh shallows and on wet banks; they take off when soldiers
##    come close (or now and then), fly low to another pool and land again
##  - duck flocks skimming low over marsh and river
##  - insects near a low camera: midge swarms over wet ground (bright specks in the low sun)
##    and butterflies over the green, flowering meadows (GPU particles that follow the camera)

const BIRD_SHADER = preload("res://world/shaders/bird.gdshader")
const PM = preload("res://world/veg/plant_meshes.gd")

var world
var gen
var quality := 2
var rng := RandomNumberGenerator.new()
var spots := PackedVector3Array()      ## wading spots: shallow water edges and wet mud
var waders: Array = []                 ## {pos, yaw, fly, t, from, to, dur, next}
var stand_mm: MultiMesh
var fly_mm: MultiMesh
var ducks: Array = []                  ## {mm, lead, goal, vel, offs}
var midges: GPUParticles3D
var _speck_mat: ShaderMaterial
var butterflies: GPUParticles3D
var _check := 0
var _check_t := 0.0


func build(p_world) -> void:
	world = p_world
	gen = world.gen
	quality = world.quality
	rng.seed = gen.seed + 3131
	var t0 := Time.get_ticks_msec()
	_find_spots()
	var nw: int = [6, 2, 16, 10, 46][gen.bid]
	nw = mini(nw, spots.size() / 3)
	if quality == 0:
		nw /= 2
	if nw > 0:
		_build_waders(nw)
	if gen.bid == 4 or gen.bid == 2:
		for f in (3 if gen.bid == 4 else 2):
			_duck_flock(rng.randi_range(6, 10))
	if quality > 0:
		_build_insects()
	print("WORLD wildlife: %d wading birds, %d duck flocks, spots %d, %d ms" % [waders.size(), ducks.size(), spots.size(), Time.get_ticks_msec() - t0])


# -----------------------------------------------------------------------------
# wading birds
# -----------------------------------------------------------------------------
func _find_spots() -> void:
	## Random control cells: shallow water next to land, or saturated mud; away from roads.
	var tries := 9000
	for t in tries:
		if spots.size() >= 400:
			break
		var x := rng.randf_range(-gen.half + 30.0, gen.half - 30.0)
		var z := rng.randf_range(-gen.half + 30.0, gen.half - 30.0)
		var k: int = gen.ctl_index(x, z)
		var wm: int = gen.wmask[k]
		if gen.ctl_a[k * 4] > 40:
			continue
		var ok := false
		if wm == 1:
			# shallow: within a few metres of dry ground and less than ~0.4 m deep
			var d: float = world.water_depth(x, z)
			if d < 0.4:
				for o in [Vector2(5, 0), Vector2(-5, 0), Vector2(0, 5), Vector2(0, -5)]:
					if gen.wmask[gen.ctl_index(x + o.x, z + o.y)] == 0:
						ok = true
						break
		elif wm == 0 and gen.ctl_a[k * 4 + 2] > 235 and gen.bid != 1:
			ok = rng.randf() < 0.35
		if ok:
			spots.append(Vector3(x, world.height(x, z), z))


func _wader_mesh() -> ArrayMesh:
	## Standing heron / egret (~1 m): body, S-neck, head, dagger bill, long legs. Vertex
	## colours: plumage white (tinted per instance), bill yellow, legs dark.
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var r := RandomNumberGenerator.new()
	r.seed = 7
	PM._set_var(st, 0)   # every vertex carries UV2 (the stalks set it)
	var plume := Color(1, 1, 1)
	PM._blob(st, Vector3(0, 0.66, -0.02), Vector3(0.1, 0.11, 0.24), plume, r, 3, 6, 0.05, 0.8)
	PM._blob(st, Vector3(0, 0.62, -0.26), Vector3(0.06, 0.04, 0.12), plume * 0.95, r, 2, 5, 0.1, 0.8)
	PM._stalk(st, Vector3(0, 0.72, 0.17), Vector3(0, 0.86, 0.12), 0.05, plume)
	PM._stalk(st, Vector3(0, 0.86, 0.12), Vector3(0, 1.0, 0.2), 0.04, plume)
	PM._blob(st, Vector3(0, 1.01, 0.22), Vector3(0.035, 0.04, 0.055), plume, r, 2, 5, 0.0, 0.9)
	PM._stalk(st, Vector3(0, 1.0, 0.26), Vector3(0, 0.975, 0.4), 0.014, Color(0.85, 0.7, 0.2))
	var leg := Color(0.12, 0.11, 0.1)
	PM._stalk(st, Vector3(-0.04, 0.6, 0.0), Vector3(-0.05, 0.0, 0.03), 0.012, leg)
	PM._stalk(st, Vector3(0.04, 0.6, 0.0), Vector3(0.05, 0.0, -0.04), 0.012, leg)
	var m := st.commit()
	var mat := StandardMaterial3D.new()
	mat.vertex_color_use_as_albedo = true
	mat.roughness = 0.85
	m.surface_set_material(0, mat)
	return m


func _bird_mesh(span: float) -> ArrayMesh:
	## Flying bird for bird.gdshader: body + two wing triangles, UV.x = 0 body .. 1 tip.
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var hs := span * 0.5
	var tris := [
		[Vector3(0, 0, 0.14 * span), Vector3(-hs, 0, -0.05 * span), Vector3(0, 0, -0.18 * span)],
		[Vector3(0, 0, 0.14 * span), Vector3(0, 0, -0.18 * span), Vector3(hs, 0, -0.05 * span)],
		[Vector3(0, 0.02, 0.45 * span), Vector3(-0.04 * span, 0, -0.3 * span), Vector3(0.04 * span, 0, -0.3 * span)],
	]
	for t in tris:
		for v in t:
			var pv: Vector3 = v
			st.set_color(Color.WHITE)
			st.set_uv(Vector2(absf(pv.x) / hs, 0))
			st.set_normal(Vector3.UP)
			st.add_vertex(pv)
	return st.commit()


func _build_waders(n: int) -> void:
	stand_mm = MultiMesh.new()
	stand_mm.transform_format = MultiMesh.TRANSFORM_3D
	stand_mm.use_colors = true
	stand_mm.mesh = _wader_mesh()
	stand_mm.instance_count = n
	fly_mm = MultiMesh.new()
	fly_mm.transform_format = MultiMesh.TRANSFORM_3D
	fly_mm.use_colors = true
	fly_mm.use_custom_data = true
	var fm := _bird_mesh(1.7)
	var mat := ShaderMaterial.new()
	mat.shader = BIRD_SHADER
	mat.set_shader_parameter("flap_speed", 3.4)
	mat.set_shader_parameter("flap_amount", 0.35)
	fm.surface_set_material(0, mat)
	fly_mm.mesh = fm
	fly_mm.instance_count = n
	for mm in [stand_mm, fly_mm]:
		var mi := MultiMeshInstance3D.new()
		mi.multimesh = mm
		mi.custom_aabb = AABB(Vector3(-3000, -200, -3000), Vector3(6000, 800, 6000))
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
		mi.visibility_range_end = 900.0
		add_child(mi)
	# small groups: egrets gather, herons stand alone
	var k := 0
	while k < n:
		var c := spots[rng.randi() % spots.size()]
		var egret := rng.randf() < 0.6
		var grp := rng.randi_range(2, 4) if egret else 1
		for g in grp:
			if k >= n:
				break
			var p := c + Vector3(rng.randf_range(-6, 6), 0, rng.randf_range(-6, 6))
			p.y = world.height(p.x, p.z)
			var col := Color(0.96, 0.96, 0.93) if egret else Color(0.52, 0.55, 0.6)
			stand_mm.set_instance_color(k, col)
			fly_mm.set_instance_color(k, col)
			fly_mm.set_instance_custom_data(k, Color(rng.randf(), 0, 0, 0))
			fly_mm.set_instance_transform(k, Transform3D(Basis().scaled(Vector3.ZERO), p))
			var w := {"pos": p, "yaw": rng.randf() * TAU, "fly": false, "t": 0.0, "from": p, "to": p, "dur": 1.0,
				"next": rng.randf_range(30.0, 160.0), "s": rng.randf_range(0.85, 1.1) * (0.9 if egret else 1.1)}
			waders.append(w)
			_place_stand(k)
			k += 1


func _place_stand(k: int) -> void:
	var w: Dictionary = waders[k]
	var s: float = w.s
	stand_mm.set_instance_transform(k, Transform3D(Basis(Vector3.UP, w.yaw).scaled(Vector3(s, s, s)), w.pos))


func _take_off(k: int) -> void:
	var w: Dictionary = waders[k]
	if w.fly or spots.is_empty():
		return
	var p: Vector3 = w.pos
	var to: Vector3 = p
	for t in 12:
		var q := spots[rng.randi() % spots.size()]
		var d := Vector2(q.x - p.x, q.z - p.z).length()
		if d > 70.0 and d < 420.0:
			to = q + Vector3(rng.randf_range(-4, 4), 0, rng.randf_range(-4, 4))
			break
	if to == p:
		return
	to.y = world.height(to.x, to.z)
	w.fly = true
	w.t = 0.0
	w.from = p
	w.to = to
	w.dur = Vector2(to.x - p.x, to.z - p.z).length() / 8.5
	stand_mm.set_instance_transform(k, Transform3D(Basis().scaled(Vector3.ZERO), p))


func _update_waders(dt: float) -> void:
	# soldiers nearby flush the birds (a few checked per tick)
	_check_t -= dt
	if _check_t <= 0.0 and Game.sim != null:
		_check_t = 0.25
		for c in 6:
			_check = (_check + 1) % waders.size()
			var w: Dictionary = waders[_check]
			if not w.fly and not Game.sim.query(w.pos, 24.0).is_empty():
				_take_off(_check)
	for k in waders.size():
		var w: Dictionary = waders[k]
		if not w.fly:
			w.next -= dt
			if w.next <= 0.0:
				w.next = rng.randf_range(60.0, 240.0)
				_take_off(k)
			continue
		w.t += dt
		var f := clampf(w.t / w.dur, 0.0, 1.0)
		var a: Vector3 = w.from
		var b: Vector3 = w.to
		var p := a.lerp(b, f)
		var ground := maxf(world.height(p.x, p.z), gen.water_level)
		p.y = maxf(lerpf(a.y, b.y, f) + sin(f * PI) * 14.0, ground + 1.0)
		var dir := Vector3(b.x - a.x, 0, b.z - a.z).normalized()
		if f >= 1.0:
			w.fly = false
			w.pos = b
			w.yaw = atan2(dir.x, dir.z)
			fly_mm.set_instance_transform(k, Transform3D(Basis().scaled(Vector3.ZERO), b))
			_place_stand(k)
			continue
		var climb := cos(f * PI) * 0.35
		var fwd := (dir + Vector3(0, climb, 0)).normalized()
		fly_mm.set_instance_transform(k, Transform3D(Basis.looking_at(-fwd, Vector3.UP), p))


# -----------------------------------------------------------------------------
# ducks
# -----------------------------------------------------------------------------
func _duck_flock(n: int) -> void:
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_colors = true
	mm.use_custom_data = true
	var m := _bird_mesh(0.85)
	var mat := ShaderMaterial.new()
	mat.shader = BIRD_SHADER
	mat.set_shader_parameter("flap_speed", 17.0)
	mat.set_shader_parameter("flap_amount", 0.55)
	m.surface_set_material(0, mat)
	mm.mesh = m
	mm.instance_count = n
	var offs := PackedVector3Array()
	for k in n:
		var side := 1.0 if k % 2 == 0 else -1.0
		var row := float((k + 1) / 2)
		offs.append(Vector3(side * row * 1.6, rng.randf_range(-0.4, 0.4), -row * 1.9) if k > 0 else Vector3.ZERO)
		mm.set_instance_color(k, Color(0.3, 0.27, 0.22).lerp(Color(0.2, 0.26, 0.2), rng.randf()))
		mm.set_instance_custom_data(k, Color(rng.randf(), 0, 0, 0))
	var mi := MultiMeshInstance3D.new()
	mi.multimesh = mm
	mi.custom_aabb = AABB(Vector3(-3000, -200, -3000), Vector3(6000, 800, 6000))
	mi.visibility_range_end = 900.0
	add_child(mi)
	var lead := spots[rng.randi() % spots.size()] if not spots.is_empty() else Vector3.ZERO
	lead.y += 10.0
	ducks.append({"mm": mm, "lead": lead, "goal": lead, "vel": Vector3(1, 0, 0) * 15.0, "offs": offs})


func _update_ducks(dt: float) -> void:
	for d in ducks:
		var lead: Vector3 = d.lead
		var goal: Vector3 = d.goal
		if Vector2(goal.x - lead.x, goal.z - lead.z).length() < 30.0:
			var q := spots[rng.randi() % spots.size()] if not spots.is_empty() else Vector3(rng.randf_range(-500, 500), 0, rng.randf_range(-500, 500))
			d.goal = q
			goal = q
		var want := Vector3(goal.x - lead.x, 0, goal.z - lead.z).normalized() * 15.0
		var vel: Vector3 = d.vel
		vel = vel.lerp(want, minf(1.0, dt * 0.6))
		lead += vel * dt
		var ground := maxf(world.height(lead.x, lead.z), gen.water_level)
		lead.y = lerpf(lead.y, ground + 9.0 + sin(Time.get_ticks_msec() * 0.0004) * 3.0, minf(1.0, dt * 0.8))
		d.lead = lead
		d.vel = vel
		var fwd := vel.normalized()
		var basis := Basis.looking_at(-fwd, Vector3.UP)
		var mm: MultiMesh = d.mm
		var offs: PackedVector3Array = d.offs
		for k in offs.size():
			mm.set_instance_transform(k, Transform3D(basis, lead + basis * offs[k]))


# -----------------------------------------------------------------------------
# insects
# -----------------------------------------------------------------------------
func _build_insects() -> void:
	## Midges: bright specks over wet ground, catching the low sun. Butterflies: little
	## fluttering wing pairs over the meadows. Both follow the camera when it is near the ground.
	midges = GPUParticles3D.new()
	midges.name = "Midges"
	midges.amount = [0, 160, 320, 420][quality]
	midges.lifetime = 7.0
	midges.preprocess = 7.0
	midges.local_coords = false
	midges.visibility_aabb = AABB(Vector3(-60, -20, -60), Vector3(120, 40, 120))
	var pm := ParticleProcessMaterial.new()
	pm.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_BOX
	pm.emission_box_extents = Vector3(22, 1.6, 22)
	pm.gravity = Vector3.ZERO
	pm.direction = Vector3(0, 1, 0)
	pm.spread = 180.0
	pm.initial_velocity_min = 0.05
	pm.initial_velocity_max = 0.3
	pm.turbulence_enabled = true
	pm.turbulence_noise_strength = 1.6
	pm.turbulence_noise_scale = 1.2
	pm.turbulence_noise_speed = Vector3(0.3, 0.2, 0.3)
	pm.turbulence_influence_min = 0.15
	pm.turbulence_influence_max = 0.3
	pm.scale_min = 0.6
	pm.scale_max = 1.4
	midges.process_material = pm
	var q := QuadMesh.new()
	q.size = Vector2(0.035, 0.035)
	_speck_mat = ShaderMaterial.new()
	_speck_mat.shader = _speck_shader()
	q.material = _speck_mat
	midges.draw_pass_1 = q
	midges.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(midges)

	butterflies = GPUParticles3D.new()
	butterflies.name = "Butterflies"
	butterflies.amount = [0, 18, 30, 40][quality]
	butterflies.lifetime = 14.0
	butterflies.preprocess = 14.0
	butterflies.local_coords = false
	butterflies.visibility_aabb = AABB(Vector3(-60, -20, -60), Vector3(120, 40, 120))
	var bp := ParticleProcessMaterial.new()
	bp.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_BOX
	bp.emission_box_extents = Vector3(28, 0.6, 28)
	bp.gravity = Vector3.ZERO
	bp.direction = Vector3(1, 0.1, 0)
	bp.spread = 180.0
	bp.initial_velocity_min = 0.6
	bp.initial_velocity_max = 1.5
	bp.turbulence_enabled = true
	bp.turbulence_noise_strength = 3.0
	bp.turbulence_noise_scale = 3.0
	bp.turbulence_influence_min = 0.25
	bp.turbulence_influence_max = 0.5
	bp.particle_flag_rotate_y = true
	bp.angle_min = 0.0
	bp.angle_max = 360.0
	var grad := Gradient.new()
	grad.offsets = PackedFloat32Array([0.0, 0.3, 0.55, 0.8, 1.0])
	grad.colors = PackedColorArray([Color(0.95, 0.95, 0.9), Color(0.98, 0.85, 0.25), Color(0.95, 0.55, 0.15),
		Color(0.45, 0.6, 0.95), Color(0.95, 0.95, 0.9)])
	var gt := GradientTexture1D.new()
	gt.gradient = grad
	bp.color_initial_ramp = gt
	butterflies.process_material = bp
	butterflies.draw_pass_1 = _butterfly_mesh()
	butterflies.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(butterflies)


func _speck_shader() -> Shader:
	var s := Shader.new()
	s.code = """
shader_type spatial;
render_mode unshaded, blend_add, depth_draw_never, cull_disabled, shadows_disabled, fog_disabled;
uniform float strength = 0.0;
void vertex() {
	MODELVIEW_MATRIX = VIEW_MATRIX * mat4(INV_VIEW_MATRIX[0], INV_VIEW_MATRIX[1], INV_VIEW_MATRIX[2], MODEL_MATRIX[3]);
}
void fragment() {
	float r = length(UV - 0.5) * 2.0;
	float a = (1.0 - smoothstep(0.2, 1.0, r)) * strength;
	ALBEDO = vec3(1.0, 0.9, 0.7) * a;
}
"""
	return s


func _butterfly_mesh() -> ArrayMesh:
	## Two wing quads hinged on the body axis (z); the shader flaps them.
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for side in [-1.0, 1.0]:
		var q := [Vector3(0, 0, 0.03), Vector3(side * 0.05, 0, 0.045), Vector3(side * 0.055, 0, -0.03), Vector3(0, 0, -0.025)]
		for k in [0, 1, 2, 0, 2, 3]:
			st.set_normal(Vector3.UP)
			st.set_uv(Vector2(absf((q[k] as Vector3).x) / 0.055, 0))
			st.add_vertex(q[k])
	var m := st.commit()
	var sm := ShaderMaterial.new()
	var s := Shader.new()
	s.code = """
shader_type spatial;
render_mode cull_disabled, diffuse_burley, shadows_disabled;
varying vec3 v_col;
void vertex() {
	float f = sin(TIME * 17.0 + float(INSTANCE_ID) * 2.3) * 0.9 + 0.3;
	VERTEX.y += abs(VERTEX.x) * f * 1.2;
	VERTEX.x *= 1.0 - abs(f) * 0.25;
	v_col = COLOR.rgb;
}
void fragment() {
	ALBEDO = v_col;
	BACKLIGHT = v_col * 0.5;
	ROUGHNESS = 0.8;
}
"""
	sm.shader = s
	m.surface_set_material(0, sm)
	return m


func _update_insects() -> void:
	var cam := get_viewport().get_camera_3d()
	if cam == null or midges == null:
		return
	var p := cam.global_position
	var fwd := -cam.global_basis.z
	var gy: float = world.height(p.x, p.z)
	var above := p.y - gy
	var low := above < 45.0
	# a little ahead of the camera, on the ground
	var c := p + Vector3(fwd.x, 0, fwd.z).normalized() * clampf(above * 0.8 + 8.0, 8.0, 24.0)
	c.y = maxf(world.height(c.x, c.z), gen.water_level)
	var k: int = gen.ctl_index(clampf(c.x, -gen.half, gen.half - 1.0), clampf(c.z, -gen.half, gen.half - 1.0))
	var wet: float = gen.ctl_a[k * 4 + 2] / 255.0
	var atm = world.atmosphere
	var el: float = atm.sun_dir.y if atm else 0.5
	var day := smoothstep(-0.02, 0.1, el)
	var golden := (1.0 - smoothstep(0.05, 0.4, el)) * day
	var rain: bool = atm != null and (atm.weather == &"storm" or atm.weather == &"sandstorm")
	var mstr := smoothstep(0.55, 0.85, wet) * (0.25 + golden) * day * (0.0 if rain else 1.0)
	midges.visible = low and mstr > 0.02
	if midges.visible:
		midges.global_position = c + Vector3(0, 1.4, 0)
		_speck_mat.set_shader_parameter("strength", 0.55 * mstr)
	var meadow := smoothstep(0.25, 0.55, wet) * (1.0 - smoothstep(0.92, 1.0, wet)) * float(gen.bid != 1)
	butterflies.visible = low and day > 0.5 and not rain and meadow > 0.3 and float(atm.get_meta("wind_str", 0.3)) < 0.8
	if butterflies.visible:
		butterflies.global_position = c + Vector3(0, 0.9, 0)


func _process(delta: float) -> void:
	var dt := delta * Game.time_scale if not Game.paused else 0.0
	if dt > 0.0:
		if not waders.is_empty():
			_update_waders(dt)
		if not ducks.is_empty():
			_update_ducks(dt)
	_update_insects()
