extends RefCounted
## Campaign-scale smoke columns, fires, hearth smoke and marsh mist (GPU particles, km units).

static var _smoke_mat: StandardMaterial3D
static var _fire_mat: StandardMaterial3D
static var _mist_mat: StandardMaterial3D


static func _soft_tex(inner: Color, outer: Color) -> GradientTexture2D:
	var g := Gradient.new()
	g.set_color(0, inner)
	g.set_color(1, outer)
	var t := GradientTexture2D.new()
	t.gradient = g
	t.fill = GradientTexture2D.FILL_RADIAL
	t.fill_from = Vector2(0.5, 0.5)
	t.fill_to = Vector2(1.0, 0.5)
	t.width = 64
	t.height = 64
	return t


static func _mat(kind: int) -> StandardMaterial3D:
	if kind == 0 and _smoke_mat:
		return _smoke_mat
	if kind == 1 and _fire_mat:
		return _fire_mat
	if kind == 2 and _mist_mat:
		return _mist_mat
	var m := StandardMaterial3D.new()
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	# mist lies flat as ground-hugging sheets; smoke and fire face the camera
	m.billboard_mode = BaseMaterial3D.BILLBOARD_DISABLED if kind == 2 else BaseMaterial3D.BILLBOARD_PARTICLES
	if kind == 2:
		m.cull_mode = BaseMaterial3D.CULL_DISABLED
	m.vertex_color_use_as_albedo = true
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED if kind == 1 else BaseMaterial3D.SHADING_MODE_PER_PIXEL
	m.albedo_texture = _soft_tex(Color(1, 1, 1, 1), Color(1, 1, 1, 0))
	if kind == 2:
		# long feathered falloff so overlapping mist sheets have no visible rims
		var t: GradientTexture2D = m.albedo_texture
		t.gradient.add_point(0.35, Color(1, 1, 1, 0.55))
		t.gradient.add_point(0.7, Color(1, 1, 1, 0.14))
	m.proximity_fade_enabled = kind != 1
	m.proximity_fade_distance = 0.9 if kind == 2 else 0.3     # mist melts into rising ground
	m.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_DISABLED
	if kind == 1:
		m.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	m.disable_receive_shadows = true
	if kind == 0:
		_smoke_mat = m
	elif kind == 1:
		_fire_mat = m
	else:
		_mist_mat = m
	return m


## Rising smoke column. size: puff size (km); height: column height (km).
static func smoke(size: float, height: float, dark := 0.25, amount := 24) -> GPUParticles3D:
	var p := GPUParticles3D.new()
	var pm := ParticleProcessMaterial.new()
	pm.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_SPHERE
	pm.emission_sphere_radius = size * 0.35
	pm.direction = Vector3(0.25, 1, 0.1)
	pm.spread = 12.0
	var life := 7.0
	pm.initial_velocity_min = height / life * 0.8
	pm.initial_velocity_max = height / life * 1.1
	pm.gravity = Vector3(size * 0.05, 0, 0)
	pm.damping_min = 0.0
	pm.scale_min = 0.8
	pm.scale_max = 1.3
	var sc := Curve.new()
	sc.add_point(Vector2(0, 0.35))
	sc.add_point(Vector2(1, 1.6))
	var st := CurveTexture.new()
	st.curve = sc
	pm.scale_curve = st
	var gr := Gradient.new()
	gr.set_color(0, Color(dark, dark * 0.95, dark * 0.9, 0.0))
	gr.add_point(0.12, Color(dark, dark * 0.95, dark * 0.9, 0.75))
	gr.set_color(gr.get_point_count() - 1, Color(dark + 0.35, dark + 0.35, dark + 0.36, 0.0))
	var gt := GradientTexture1D.new()
	gt.gradient = gr
	pm.color_ramp = gt
	p.process_material = pm
	var q := QuadMesh.new()
	q.size = Vector2(size, size)
	q.material = _mat(0)
	p.draw_pass_1 = q
	p.amount = amount
	p.lifetime = life
	p.preprocess = life
	p.visibility_aabb = AABB(Vector3(-size * 4, -size, -size * 4), Vector3(size * 8, height + size * 3, size * 8))
	p.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	return p


static func fire(size: float, amount := 18) -> GPUParticles3D:
	var p := GPUParticles3D.new()
	var pm := ParticleProcessMaterial.new()
	pm.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_SPHERE
	pm.emission_sphere_radius = size * 1.2
	pm.direction = Vector3(0, 1, 0)
	pm.spread = 20.0
	pm.initial_velocity_min = size * 0.8
	pm.initial_velocity_max = size * 1.6
	pm.gravity = Vector3.ZERO
	pm.scale_min = 0.6
	pm.scale_max = 1.2
	var gr := Gradient.new()
	gr.set_color(0, Color(1.0, 0.85, 0.4, 0.0))
	gr.add_point(0.15, Color(1.0, 0.6, 0.15, 0.95))
	gr.set_color(gr.get_point_count() - 1, Color(0.6, 0.12, 0.02, 0.0))
	var gt := GradientTexture1D.new()
	gt.gradient = gr
	pm.color_ramp = gt
	p.process_material = pm
	var q := QuadMesh.new()
	q.size = Vector2(size, size * 1.4)
	q.material = _mat(1)
	p.draw_pass_1 = q
	p.amount = amount
	p.lifetime = 1.2
	p.preprocess = 1.2
	p.visibility_aabb = AABB(Vector3(-size * 3, -size, -size * 3), Vector3(size * 6, size * 5, size * 6))
	p.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	return p


## Low drifting mist sheet over a marsh (radius km).
static func mist(radius: float, amount := 40) -> GPUParticles3D:
	## Low marsh mist: wide, flat, faint sheets drifting just above the reeds; overlapping
	## sheets read as one layer from any zoom (billboards looked like cotton balls from above).
	var p := GPUParticles3D.new()
	var pm := ParticleProcessMaterial.new()
	# a flat disc, not a box: neighbouring emitters merge into a scalloped veil with no straight
	# block edges
	pm.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_RING
	pm.emission_ring_axis = Vector3.UP
	pm.emission_ring_radius = radius
	pm.emission_ring_inner_radius = 0.0
	pm.emission_ring_height = 0.04
	pm.direction = Vector3(1, 0, 0.3)
	pm.spread = 30.0
	pm.initial_velocity_min = 0.03
	pm.initial_velocity_max = 0.09
	pm.gravity = Vector3.ZERO
	pm.particle_flag_rotate_y = true
	pm.angle_min = 0.0
	pm.angle_max = 360.0
	pm.scale_min = 0.8
	pm.scale_max = 1.5
	var gr := Gradient.new()
	gr.set_color(0, Color(0.80, 0.84, 0.86, 0.0))
	gr.add_point(0.35, Color(0.80, 0.84, 0.86, 0.15))
	gr.add_point(0.65, Color(0.80, 0.84, 0.86, 0.15))
	gr.set_color(gr.get_point_count() - 1, Color(0.80, 0.84, 0.86, 0.0))
	var gt := GradientTexture1D.new()
	gt.gradient = gr
	pm.color_ramp = gt
	p.process_material = pm
	var q := PlaneMesh.new()
	q.size = Vector2(radius * 1.3, radius * 0.9)
	q.material = _mat(2)
	p.draw_pass_1 = q
	p.amount = amount
	p.lifetime = 18.0
	p.preprocess = 18.0
	p.visibility_aabb = AABB(Vector3(-radius * 2.0, -0.5, -radius * 2.0), Vector3(radius * 4, 1.0, radius * 4))
	p.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	return p
