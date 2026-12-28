extends Node3D
## Sun, moon, sky, fog, post-processing, day/night cycle and weather.
## Pushes the `sun_dir` and `wind` global shader uniforms every frame.
##
## Gothic look: brooding broken overcast with towering storm banks and crepuscular rays
## (sky.gdshader), drifting cloud shadows, valley/river mist and sun shafts plus a slight
## vignette (atmo_post.gdshader, a full-screen pass built by build_post()), depth fog that
## keeps the RTS range crisp while distant ridges recede, a contrasty grade with cool
## shadows and warm highlights that keeps greens rich, blood-orange low sun and moonlit-blue
## nights. Weather: &"clear" (the brooding default), &"haze", &"overcast", &"storm"
## (lightning), &"sandstorm".

const SKY_SHADER = preload("res://world/shaders/sky.gdshader")
const POST_SHADER = preload("res://world/shaders/atmo_post.gdshader")
const DAY_SECONDS := 2400.0     ## one full day in game seconds (40 min)
const LAT := deg_to_rad(32.0)   ## Galilee
const DEC := deg_to_rad(21.0)   ## early July (Hattin, 4 July 1187)

var sun: DirectionalLight3D
var moon: DirectionalLight3D
var world_env: WorldEnvironment
var env: Environment
var sky_mat: ShaderMaterial
var post_mat: ShaderMaterial
var biome_id := 0
var weather: StringName = &"clear"
var time_of_day := 0.36
var day_cycle := true
var tod := 0.36
var sun_dir := Vector3.UP
var wind := Vector4(1, 0, 0.4, 0)
var quality := 2
var flash := 0.0
var _wind_angle := 0.6
var _gust := 0.0
var _shadow_dist := 500.0
var _flash_t := 6.0
var _flash_rng := RandomNumberGenerator.new()
var _w := {}                    ## current weather parameters (see _apply_weather)
var rain: GPUParticles3D        ## storm rain streaks around the camera (built on first storm)


func build(setup: BattleSetup, p_biome_id: int, p_quality := 2) -> void:
	name = "Atmosphere"
	biome_id = p_biome_id
	quality = p_quality
	time_of_day = setup.time_of_day
	day_cycle = setup.day_cycle
	weather = setup.weather
	var wa := Game.arg("weather", "")
	if wa != "":
		weather = StringName(wa)
	if Game.args.has("time"):
		time_of_day = float(Game.arg("time"))
	if Game.flag("noday"):
		day_cycle = false
	var rng := RandomNumberGenerator.new()
	rng.seed = setup.seed * 31 + 7
	_wind_angle = rng.randf_range(0.0, TAU)
	_flash_rng.seed = setup.seed * 13 + 5
	tod = time_of_day

	sun = DirectionalLight3D.new()
	sun.name = "Sun"
	sun.shadow_enabled = true
	sun.directional_shadow_mode = DirectionalLight3D.SHADOW_PARALLEL_4_SPLITS
	sun.directional_shadow_split_1 = 0.06
	sun.directional_shadow_split_2 = 0.18
	sun.directional_shadow_split_3 = 0.45
	sun.directional_shadow_blend_splits = quality >= 2
	sun.directional_shadow_fade_start = 0.8
	sun.directional_shadow_max_distance = _shadow_dist
	sun.shadow_bias = 0.04
	sun.shadow_normal_bias = 1.4
	sun.shadow_blur = 1.0
	sun.light_angular_distance = 0.53
	sun.light_cull_mask = 0xFFFFF
	add_child(sun)

	moon = DirectionalLight3D.new()
	moon.name = "Moon"
	moon.shadow_enabled = true
	moon.directional_shadow_mode = DirectionalLight3D.SHADOW_PARALLEL_2_SPLITS
	moon.directional_shadow_max_distance = 300.0
	moon.light_color = Color(0.55, 0.68, 1.0)
	moon.light_energy = 0.0
	moon.visible = false
	add_child(moon)

	sky_mat = ShaderMaterial.new()
	sky_mat.shader = SKY_SHADER
	var sky := Sky.new()
	sky.sky_material = sky_mat
	sky.radiance_size = Sky.RADIANCE_SIZE_128
	sky.process_mode = Sky.PROCESS_MODE_INCREMENTAL

	env = Environment.new()
	env.background_mode = Environment.BG_SKY
	env.sky = sky
	env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	env.ambient_light_sky_contribution = 1.0
	env.ambient_light_energy = 1.0
	env.ambient_light_color = Color(0.24, 0.32, 0.5)
	env.reflected_light_source = Environment.REFLECTION_SOURCE_SKY
	env.tonemap_mode = Environment.TONE_MAPPER_AGX
	env.tonemap_exposure = 1.0
	env.tonemap_white = 12.0
	env.ssao_enabled = true
	env.ssao_radius = 1.6
	env.ssao_intensity = 1.6
	env.ssao_power = 1.35
	env.ssao_detail = 0.5
	env.ssao_horizon = 0.06
	env.ssao_light_affect = 0.18
	env.ssil_enabled = quality >= 2
	env.ssil_radius = 6.0
	env.ssil_intensity = 0.8
	env.glow_enabled = true
	env.glow_intensity = 0.4
	env.glow_strength = 0.95
	env.glow_bloom = 0.05
	env.glow_hdr_threshold = 1.15
	env.glow_blend_mode = Environment.GLOW_BLEND_MODE_SOFTLIGHT
	# depth fog: the RTS range stays crisp, distant ridges recede in layers of haze
	env.fog_enabled = true
	env.fog_mode = Environment.FOG_MODE_DEPTH
	env.fog_depth_curve = 1.25
	env.fog_sky_affect = 0.12
	env.fog_aerial_perspective = 0.35
	env.fog_sun_scatter = 0.25
	env.fog_height = 30.0
	env.fog_height_density = 0.0
	env.volumetric_fog_enabled = quality >= 2
	env.volumetric_fog_density = 0.0
	env.volumetric_fog_length = 220.0
	env.volumetric_fog_detail_spread = 2.0
	env.volumetric_fog_gi_inject = 0.6
	env.volumetric_fog_anisotropy = 0.6
	env.volumetric_fog_sky_affect = 0.0
	env.volumetric_fog_ambient_inject = 0.35
	# grade: deeper contrast, rich (not drained) colour, cool shadows / warm highlights
	env.adjustment_enabled = true
	env.adjustment_brightness = 1.0
	env.adjustment_contrast = 1.12
	env.adjustment_saturation = 0.98
	env.adjustment_color_correction = _split_tone()
	world_env = WorldEnvironment.new()
	world_env.name = "WorldEnvironment"
	world_env.environment = env
	add_child(world_env)
	_apply_weather()
	_update(0.0)


static func _split_tone() -> GradientTexture1D:
	## Per-channel curves: blue lifted / red lowered in the shadows, warm highlights.
	var g := Gradient.new()
	g.set_color(0, Color(0.0, 0.006, 0.028))
	g.set_color(1, Color(1.0, 0.975, 0.93))
	g.add_point(0.18, Color(0.15, 0.175, 0.215))
	g.add_point(0.5, Color(0.5, 0.5, 0.49))
	g.add_point(0.8, Color(0.815, 0.795, 0.755))
	var t := GradientTexture1D.new()
	t.gradient = g
	t.width = 256
	return t


func _b(arr: Array) -> float:
	## Per-biome value: levant, desert, river, coast, marsh.
	return float(arr[biome_id] if biome_id < arr.size() else arr[0])


## &"clear" (brooding broken overcast), &"haze", &"overcast", &"storm", &"sandstorm"
func set_weather(w: StringName) -> void:
	weather = w
	_apply_weather()


func _apply_weather() -> void:
	var dust_col := Color(0.66, 0.6, 0.52)
	if biome_id == 1:
		dust_col = Color(0.86, 0.68, 0.45)
	var w := {
		"cover": _b([0.52, 0.34, 0.55, 0.5, 0.62]), "dark": 0.28, "towers": 0.7, "rays": 0.75,
		"turb": _b([8.0, 10.0, 8.0, 6.0, 9.0]), "dust": _b([0.03, 0.14, 0.03, 0.02, 0.03]),
		"sun": 0.95, "shadow": 0.42, "shafts": 1.0, "mist": 1.0, "wind": _b([0.4, 0.45, 0.35, 0.55, 0.35]),
		"fog": [_b([260.0, 180.0, 240.0, 300.0, 200.0]), _b([4800.0, 4000.0, 4400.0, 5200.0, 3800.0]), 0.8],
		"desat": 0.3, "vfog": 0.003, "lightning": false,
		"haze": Color(0.5, 0.56, 0.64) if biome_id != 1 else Color(0.66, 0.6, 0.52),
	}
	if biome_id == 4:
		w.haze = Color(0.48, 0.55, 0.53)
	match weather:
		&"haze":
			w.cover = 0.25
			w.dark = 0.1
			w.towers = 0.35
			w.rays = 0.45
			w.turb += 6.0
			w.dust += 0.3
			w.shadow = 0.18
			w.mist = 0.8
			w.fog = [110.0, 2400.0, 0.9]
			w.vfog = 0.008
			w.haze = Color(0.64, 0.6, 0.54)
		&"overcast":
			w.cover = 0.93
			w.dark = 0.6
			w.towers = 0.25
			w.rays = 0.15
			w.sun = 0.35
			w.shadow = 0.0
			w.shafts = 0.25
			w.mist = 1.3
			w.wind += 0.15
			w.fog = [180.0, 3400.0, 0.85]
			w.desat = 0.5
			w.haze = Color(0.45, 0.48, 0.52)
		&"storm":
			# moody, not murky: the drama is in the sky, the grade and the rain; the ground
			# keeps a soft, bright overcast fill so terrain, roads and armies read from the RTS view
			w.cover = 0.97
			w.dark = 0.85
			w.towers = 0.9
			w.rays = 0.25
			w.sun = 0.3
			w.shadow = 0.0
			w.shafts = 0.15
			w.mist = 1.1
			w.wind = 1.0
			w.fog = [260.0, 3800.0, 0.8]
			w.desat = 0.6
			w.vfog = 0.003
			w.lightning = true
			w.rain = true
			w.haze = Color(0.43, 0.46, 0.5)
			w.amb = 1.45                      # ambient lift ...
			w.amb_sky = 0.55                  # ... partly from a neutral overcast fill
			w.amb_col = Color(0.5, 0.53, 0.58)
			w.expo = 1.2
		&"sandstorm":
			w.cover = 0.1
			w.dark = 0.0
			w.towers = 0.0
			w.rays = 0.0
			w.turb = 24.0
			w.dust = 0.85
			w.sun = 0.45
			w.shadow = 0.0
			w.shafts = 0.0
			w.mist = 0.0
			w.wind = 1.0
			w.fog = [0.0, 380.0, 0.97]
			w.vfog = 0.03
			dust_col = Color(0.8, 0.6, 0.38)
			w.haze = Color(0.8, 0.62, 0.42)
	_w = w
	sky_mat.set_shader_parameter("dust_color", dust_col)
	sky_mat.set_shader_parameter("turbidity", w.turb)
	sky_mat.set_shader_parameter("cloud_cover", w.cover)
	sky_mat.set_shader_parameter("cloud_dark", w.dark)
	sky_mat.set_shader_parameter("dust", w.dust)
	sky_mat.set_shader_parameter("towers", w.towers)
	sky_mat.set_shader_parameter("rays", w.rays)
	sky_mat.set_shader_parameter("sky_gain", 0.82 * lerpf(1.0, 0.7, w.dark) / float(w.get("expo", 1.0)))
	sky_mat.set_shader_parameter("sky_desat", w.desat)
	set_meta("wind_str", w.wind)
	set_meta("overcast", clampf(float(w.dark) * 0.75, 0.0, 1.0) if weather != &"clear" else 0.15)
	env.fog_sky_affect = 0.8 if weather == &"sandstorm" else 0.12
	env.volumetric_fog_albedo = dust_col.lerp(Color.WHITE, 0.4)
	if post_mat:
		post_mat.set_shader_parameter("cloud_shadow", w.shadow)
	if w.get("rain", false) and rain == null and quality > 0:
		_build_rain()
	if rain:
		rain.emitting = w.get("rain", false)
		rain.visible = rain.emitting


func _process(delta: float) -> void:
	_update(delta)


static func solar_time(t: float) -> float:
	## Clock -> solar time: lingers at dawn and dusk so the menu's Dawn (0.27) and Dusk
	## (0.72) put the sun ~2-5 degrees above the horizon (blood-orange light), noon unchanged.
	return t - 0.051 * sin(TAU * t)


func _update(delta: float) -> void:
	if day_cycle:
		tod = fposmod(time_of_day + Game.time / DAY_SECONDS, 1.0)
	else:
		tod = time_of_day
	var st := solar_time(tod)
	# --- sun path (north = -Z, east = +X) ---
	var ha := (st - 0.5) * TAU
	var east := -cos(DEC) * sin(ha)
	var north := sin(DEC) * cos(LAT) - cos(DEC) * sin(LAT) * cos(ha)
	var up := sin(DEC) * sin(LAT) + cos(DEC) * cos(LAT) * cos(ha)
	sun_dir = Vector3(east, up, -north).normalized()
	# moon roughly opposite, a little offset and higher declination
	var mha := ha + PI + 0.5
	var mdec := deg_to_rad(-12.0)
	var moon_dir := Vector3(-cos(mdec) * sin(mha), sin(mdec) * sin(LAT) + cos(mdec) * cos(LAT) * cos(mha),
		-(sin(mdec) * cos(LAT) - cos(mdec) * sin(LAT) * cos(mha))).normalized()
	var el := sun_dir.y
	var day := smoothstep(-0.08, 0.1, el)
	var golden := 1.0 - smoothstep(0.03, 0.42, el)
	var w := _w
	# lightning (storm): a flicker, then a decaying flash every 5-18 s
	if w.get("lightning", false) and delta > 0.0:
		_flash_t -= delta
		if _flash_t <= 0.0:
			flash = 1.0
			_flash_t = _flash_rng.randf_range(5.0, 18.0)
		flash = maxf(flash - delta * 4.5, 0.0)
	else:
		flash = 0.0
	var fl := flash * (0.6 + 0.4 * sin(Game.time * 60.0)) if flash > 0.0 else 0.0
	# sun colour: blood-orange at a low sun, warm-white at noon
	var low := Color(1.0, 0.42, 0.22)
	var warm := low.lerp(Color(1.0, 0.66, 0.42), smoothstep(0.0, 0.22, el))
	var col := Color(1.0, 0.95, 0.88).lerp(warm, golden)
	sun.light_color = col
	var energy := smoothstep(-0.03, 0.1, el) * float(w.get("sun", 1.0)) * (1.45 + 0.3 * smoothstep(0.2, 0.8, el))
	sun.light_energy = energy
	sun.visible = energy > 0.001
	_orient(sun, sun_dir)
	# moonlit-blue nights, readable; lightning borrows the moon light
	var mvis := 1.0 - day
	moon.light_energy = 0.42 * mvis * smoothstep(-0.05, 0.15, moon_dir.y) * lerpf(1.0, 0.35, float(w.get("dark", 0.0)))
	moon.light_color = Color(0.55, 0.68, 1.0)
	var mdir := moon_dir
	if fl > 0.01:
		moon.light_energy += fl * 2.2
		moon.light_color = Color(0.75, 0.82, 1.0)
		mdir = Vector3(0.3, 1.0, 0.2).normalized()
	moon.visible = moon.light_energy > 0.01
	moon.shadow_enabled = moon.visible and not sun.visible
	_orient(moon, mdir)
	# sky
	sky_mat.set_shader_parameter("sun_vec", sun_dir)
	sky_mat.set_shader_parameter("moon_vec", moon_dir)
	sky_mat.set_shader_parameter("sun_tint", Vector3(col.r, col.g, col.b))
	sky_mat.set_shader_parameter("time_s", Game.time)
	sky_mat.set_shader_parameter("star_strength", 1.0 - float(w.get("cover", 0.5)) * 0.8)
	sky_mat.set_shader_parameter("wind_dir", Vector2(cos(_wind_angle), sin(_wind_angle)))
	sky_mat.set_shader_parameter("flash", fl)
	# ambient: dimmer at night and moonlit blue; storms darker
	var dark: float = w.get("dark", 0.0)
	env.ambient_light_energy = lerpf(0.62, 1.35, day) * lerpf(1.0, 0.86, dark) * float(w.get("amb", 1.0)) + fl * 1.5
	env.ambient_light_sky_contribution = lerpf(0.7, 1.0, day) * float(w.get("amb_sky", 1.0))
	env.ambient_light_color = w.get("amb_col", Color(0.24, 0.32, 0.5))
	env.background_energy_multiplier = 1.0
	# fog: depth range shrinks at night and in bad weather
	var fr: Array = w.get("fog", [260.0, 4800.0, 0.8])
	env.fog_depth_begin = float(fr[0]) * lerpf(0.55, 1.0, day)
	env.fog_depth_end = float(fr[1]) * lerpf(0.6, 1.0, day)
	env.fog_density = float(fr[2])
	var haze: Color = w.get("haze", Color(0.5, 0.56, 0.64))
	var dusk_c := Color(0.8, 0.4, 0.24).lerp(haze, 0.25 + dark * 0.6)
	env.fog_light_color = haze.lerp(dusk_c, golden * day).lerp(Color(0.03, 0.05, 0.1), 1.0 - day)
	env.fog_sun_scatter = (0.15 + 0.55 * golden) * (1.0 - dark * 0.7)
	var mist := _mist_level(el)
	env.volumetric_fog_density = float(w.get("vfog", 0.003)) * (1.0 + mist * 1.5)
	env.tonemap_exposure = lerpf(1.5, 0.95, day) * float(w.get("expo", 1.0))
	_update_post(el, day, golden, col, energy, mist)
	# shadow distance follows the camera height (RTS zoom vs. close views)
	var cam := get_viewport().get_camera_3d() if is_inside_tree() else null
	if cam:
		var h := cam.global_position.y - (Game.terrain.height(cam.global_position.x, cam.global_position.z) if Game.terrain else 0.0)
		var want := clampf(140.0 + h * 2.6, 160.0, 900.0)
		_shadow_dist = lerpf(_shadow_dist, want, clampf(delta * 2.0, 0.0, 1.0)) if delta > 0.0 else want
		sun.directional_shadow_max_distance = _shadow_dist
		if rain and rain.emitting:
			# the rain falls around (and just ahead of) the camera
			var f := -cam.global_basis.z
			rain.global_position = cam.global_position + Vector3(f.x, 0.0, f.z).normalized() * 18.0 + Vector3(0, 14.0, 0)
			var pm := rain.process_material as ParticleProcessMaterial
			pm.direction = Vector3(wind.x * 0.22, -1.0, wind.y * 0.22)
	# wind: slowly veering, with gusts
	_gust += delta
	_wind_angle += sin(Game.time * 0.01) * delta * 0.002
	var strength: float = get_meta("wind_str", 0.4)
	var g := 0.5 + 0.5 * sin(Game.time * 0.37) * sin(Game.time * 0.11 + 1.3)
	wind = Vector4(cos(_wind_angle), sin(_wind_angle), strength, g * strength)
	RenderingServer.global_shader_parameter_set(&"wind", wind)
	RenderingServer.global_shader_parameter_set(&"sun_dir", sun_dir)


func _build_rain() -> void:
	## Thin, pale streaks falling around the camera (world-space particles, so panning leaves
	## the falling drops behind); no collision, no shadows.
	rain = GPUParticles3D.new()
	rain.name = "Rain"
	rain.amount = [0, 2500, 5000, 7000][quality]
	rain.lifetime = 1.5
	rain.preprocess = 1.5
	rain.local_coords = false
	rain.visibility_aabb = AABB(Vector3(-80, -80, -80), Vector3(160, 160, 160))
	rain.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var pm := ParticleProcessMaterial.new()
	pm.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_BOX
	pm.emission_box_extents = Vector3(42, 16, 42)
	pm.direction = Vector3(0.1, -1, 0.05)
	pm.spread = 2.0
	pm.initial_velocity_min = 24.0
	pm.initial_velocity_max = 30.0
	pm.gravity = Vector3.ZERO
	pm.scale_min = 0.7
	pm.scale_max = 1.2
	rain.process_material = pm
	var q := QuadMesh.new()
	q.size = Vector2(0.018, 0.9)
	var m := StandardMaterial3D.new()
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	m.billboard_mode = BaseMaterial3D.BILLBOARD_FIXED_Y
	m.billboard_keep_scale = true
	m.albedo_color = Color(0.7, 0.74, 0.8, 0.15)
	m.disable_receive_shadows = true
	m.cull_mode = BaseMaterial3D.CULL_DISABLED
	q.material = m
	rain.draw_pass_1 = q
	add_child(rain)


func _mist_level(el: float) -> float:
	## 0 at a high sun .. 1 at dawn (mist pools at night, thickest at sunrise, burns off).
	var low := 1.0 - smoothstep(0.04, 0.5, el)
	var morning := 1.0 if solar_time(tod) < 0.5 else 0.75
	return clampf(low * morning * float(_w.get("mist", 1.0)), 0.0, 1.5)


# =============================================================================
# full-screen pass: cloud shadows, valley mist, sun shafts, vignette
# =============================================================================
var _post: MeshInstance3D
var _ceil_max := 0.0


func build_post(world) -> void:
	## Needs the generated terrain (mist ceiling map); called by world.gd after the water.
	var t0 := Time.get_ticks_msec()
	post_mat = ShaderMaterial.new()
	post_mat.shader = POST_SHADER
	post_mat.render_priority = -10   # after the water (-20), before particles and markers
	var gen = world.gen
	post_mat.set_shader_parameter("ceil_tex", _mist_ceiling(world))
	post_mat.set_shader_parameter("cloud_tex", _cloud_texture(gen.seed))
	post_mat.set_shader_parameter("map_half", gen.half)
	post_mat.set_shader_parameter("ground_ref", (world._hmin + world._hmax) * 0.5 if world._hmax > world._hmin else 0.0)
	post_mat.set_shader_parameter("steps", [0, 10, 18, 22][quality])
	post_mat.set_shader_parameter("shaft_steps", [0, 0, 8, 10][quality])
	post_mat.set_shader_parameter("cloud_shadow", _w.get("shadow", 0.4))
	var q := QuadMesh.new()
	q.size = Vector2(2, 2)
	q.material = post_mat
	_post = MeshInstance3D.new()
	_post.name = "AtmospherePost"
	_post.mesh = q
	_post.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_post.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
	_post.custom_aabb = AABB(Vector3(-1e5, -1e5, -1e5), Vector3(2e5, 2e5, 2e5))
	_post.ignore_occlusion_culling = true
	add_child(_post)
	set_meta("post_ms", Time.get_ticks_msec() - t0)


func _update_post(el: float, day: float, golden: float, col: Color, energy: float, mist: float) -> void:
	if post_mat == null:
		return
	var w := _w
	var wd := Vector2(cos(_wind_angle), sin(_wind_angle))
	post_mat.set_shader_parameter("cloud_offset", wd * Game.time * 7.0)
	post_mat.set_shader_parameter("cloud_cover", clampf(float(w.cover) * 0.9, 0.0, 0.9))
	post_mat.set_shader_parameter("cloud_shadow", float(w.shadow) * smoothstep(0.02, 0.2, el))
	var sc := col * energy
	post_mat.set_shader_parameter("sun_color", Vector3(sc.r, sc.g, sc.b))
	post_mat.set_shader_parameter("shaft_density", 0.0011 * float(w.shafts) * (0.35 + golden) * day)
	var rise := lerpf(-1.5, 4.5, clampf(mist, 0.0, 1.0)) + maxf(mist - 1.0, 0.0) * 4.0
	# marsh: the whole basin is low and flat, so keep the mist a thin, see-through layer
	var flat := 0.4 if biome_id == 4 else 1.0
	rise = minf(rise, rise * flat)
	post_mat.set_shader_parameter("mist_rise", rise)
	post_mat.set_shader_parameter("ceil_max", _ceil_max + rise)
	post_mat.set_shader_parameter("mist_max", lerpf(0.28, 0.8, clampf(mist, 0.0, 1.0)) * lerpf(1.0, flat, 0.6) if mist > 0.0 else 0.0)
	post_mat.set_shader_parameter("mist_density", lerpf(0.03, 0.075, clampf(mist, 0.0, 1.0)))
	var haze: Color = env.fog_light_color
	var mc := haze.lerp(Color(0.6, 0.63, 0.66), 0.25 * day) * lerpf(0.05, 0.85, day) * (1.0 + flash * 2.0)
	post_mat.set_shader_parameter("mist_color", Vector3(mc.r, mc.g, mc.b))
	post_mat.set_shader_parameter("time_s", Game.time)
	post_mat.set_shader_parameter("vignette", 0.24 if quality > 0 else 0.0)


func _mist_ceiling(world) -> ImageTexture:
	## Height map of where mist pools (8 m cells): below the blurred landform in valleys,
	## a few metres above rivers, marsh water and the sea; never over the start areas.
	var gen = world.gen
	var res := 8.0
	var n := int(gen.size / res) + 1
	var data := PackedFloat32Array()
	data.resize(n * n)
	var slots: Array = []
	for s in gen.slots:
		slots.append(Vector2(s.pos.x, s.pos.z))
	var marsh: PackedByteArray = gen.get("marsh") if gen.get("marsh") != null else PackedByteArray()
	_ceil_max = -INF
	var k := 0
	for j in n:
		var z: float = -gen.half + j * res
		var cj := clampi(int(roundf((z - gen.c0) / gen.COARSE)), 0, gen.cn - 1)
		for i in n:
			var x: float = -gen.half + i * res
			var ci := clampi(int(roundf((x - gen.c0) / gen.COARSE)), 0, gen.cn - 1)
			var c: int = cj * gen.cn + ci
			var hc: float = gen.ch[c]
			var cl: float = minf(gen.c_blur[c] - 2.5, hc + 14.0)
			var rk: int = gen.c_rk[c]
			if rk == 1 or rk == 2:
				var rd: float = gen.c_rd[c]
				var rw: float = gen.c_rw[c]
				if rd < rw + 80.0:
					cl = maxf(cl, gen.c_rs[c] + 5.0 - 6.0 * smoothstep(rw + 5.0, rw + 80.0, rd))
			if gen.c_coast[c] < 0.0:
				cl = maxf(cl, gen.water_level + 6.0)
			if not marsh.is_empty():
				var mk: int = gen.ctl_index(x, z)
				if mk < marsh.size() and marsh[mk] > 40:
					cl = maxf(cl, gen.height_at(x, z) + 2.4 * marsh[mk] / 255.0)
			for s in slots:
				var d: float = (s as Vector2).distance_to(Vector2(x, z))
				if d < 190.0:
					cl = lerpf(hc - 25.0, cl, smoothstep(110.0, 190.0, d))
			data[k] = cl
			_ceil_max = maxf(_ceil_max, cl)
			k += 1
	var img := Image.create_from_data(n, n, false, Image.FORMAT_RF, data.to_byte_array())
	return ImageTexture.create_from_image(img)


static func _cloud_texture(seed: int) -> ImageTexture:
	var nz := FastNoiseLite.new()
	nz.seed = seed + 911
	nz.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	nz.frequency = 0.012
	nz.fractal_octaves = 4
	nz.fractal_gain = 0.55
	var img := nz.get_seamless_image(256, 256, false, false, 0.15, true)
	img.convert(Image.FORMAT_L8)
	img.generate_mipmaps()
	return ImageTexture.create_from_image(img)


static func _orient(light: DirectionalLight3D, to_light: Vector3) -> void:
	## Light shines along -Z of its basis; point -Z away from the light source.
	var fwd := -to_light.normalized()
	var upv := Vector3.UP if absf(fwd.y) < 0.99 else Vector3.FORWARD
	light.basis = Basis.looking_at(fwd, upv)


func time_of_day_now() -> float:
	return tod


func is_night() -> bool:
	return sun_dir.y < -0.03
