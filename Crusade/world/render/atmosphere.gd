extends Node3D
## Sun, moon, sky, fog, post-processing, day/night cycle and weather.
## Pushes the `sun_dir` and `wind` global shader uniforms every frame.

const SKY_SHADER = preload("res://world/shaders/sky.gdshader")
const DAY_SECONDS := 2400.0     ## one full day in game seconds (40 min)
const LAT := deg_to_rad(32.0)   ## Galilee
const DEC := deg_to_rad(21.0)   ## early July (Hattin, 4 July 1187)

var sun: DirectionalLight3D
var moon: DirectionalLight3D
var world_env: WorldEnvironment
var env: Environment
var sky_mat: ShaderMaterial
var biome_id := 0
var weather: StringName = &"clear"
var time_of_day := 0.36
var day_cycle := true
var tod := 0.36
var sun_dir := Vector3.UP
var wind := Vector4(1, 0, 0.4, 0)
var quality := 2
var _wind_angle := 0.6
var _gust := 0.0
var _shadow_dist := 500.0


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
	moon.light_color = Color(0.62, 0.72, 1.0)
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
	env.reflected_light_source = Environment.REFLECTION_SOURCE_SKY
	env.tonemap_mode = Environment.TONE_MAPPER_AGX
	env.tonemap_exposure = 1.0
	env.tonemap_white = 12.0
	env.ssao_enabled = true
	env.ssao_radius = 1.6
	env.ssao_intensity = 1.5
	env.ssao_power = 1.3
	env.ssao_detail = 0.5
	env.ssao_horizon = 0.06
	env.ssao_light_affect = 0.15
	env.ssil_enabled = quality >= 2
	env.ssil_radius = 6.0
	env.ssil_intensity = 0.8
	env.glow_enabled = true
	env.glow_intensity = 0.35
	env.glow_strength = 0.9
	env.glow_bloom = 0.04
	env.glow_hdr_threshold = 1.2
	env.glow_blend_mode = Environment.GLOW_BLEND_MODE_SOFTLIGHT
	env.fog_enabled = true
	env.fog_mode = Environment.FOG_MODE_EXPONENTIAL
	env.fog_sky_affect = 0.25
	env.fog_aerial_perspective = 0.45
	env.fog_sun_scatter = 0.25
	env.fog_height = 30.0
	env.fog_height_density = 0.0
	env.volumetric_fog_enabled = quality >= 2
	env.volumetric_fog_density = 0.0
	env.volumetric_fog_length = 220.0
	env.volumetric_fog_detail_spread = 2.0
	env.volumetric_fog_gi_inject = 0.6
	env.volumetric_fog_anisotropy = 0.55
	env.volumetric_fog_sky_affect = 0.0
	env.volumetric_fog_ambient_inject = 0.4
	env.adjustment_enabled = true
	env.adjustment_contrast = 1.08
	env.adjustment_saturation = 1.04
	world_env = WorldEnvironment.new()
	world_env.name = "WorldEnvironment"
	world_env.environment = env
	add_child(world_env)
	_apply_weather()
	_update(0.0)


## &"clear" &"haze" &"sandstorm" &"overcast"
func set_weather(w: StringName) -> void:
	weather = w
	_apply_weather()


func _apply_weather() -> void:
	var dust_col := Color(0.78, 0.66, 0.5)
	if biome_id == 1:
		dust_col = Color(0.86, 0.68, 0.45)
	sky_mat.set_shader_parameter("dust_color", dust_col)
	# aerial perspective: enough haze that ridges recede in blue-grey layers (dust in the desert)
	var base_fog: float = [0.00024, 0.00032, 0.00022, 0.0002][biome_id]
	var turb: float = [6.0, 9.0, 7.0, 5.0][biome_id]
	var cover: float = [0.18, 0.04, 0.22, 0.32][biome_id]
	var dust: float = [0.05, 0.18, 0.06, 0.02][biome_id]
	var dark := 0.0
	var wind_str: float = [0.35, 0.45, 0.3, 0.55][biome_id]
	var vfog := 0.004
	match weather:
		&"haze":
			base_fog *= 4.0
			turb += 6.0
			dust += 0.25
			vfog = 0.012
		&"sandstorm":
			base_fog = 0.0028
			turb = 24.0
			dust = 0.85
			cover = 0.1
			wind_str = 1.0
			vfog = 0.03
			dust_col = Color(0.8, 0.6, 0.38)
		&"overcast":
			base_fog *= 2.0
			cover = 0.92
			dark = 0.65
			turb += 4.0
			wind_str += 0.2
	sky_mat.set_shader_parameter("turbidity", turb)
	sky_mat.set_shader_parameter("cloud_cover", cover)
	sky_mat.set_shader_parameter("cloud_dark", dark)
	sky_mat.set_shader_parameter("dust", dust)
	set_meta("fog", base_fog)
	set_meta("vfog", vfog)
	set_meta("wind_str", wind_str)
	set_meta("overcast", dark)
	env.fog_light_color = dust_col.lerp(Color(0.7, 0.78, 0.9), 0.5 if weather != &"sandstorm" else 0.0)
	env.volumetric_fog_albedo = dust_col.lerp(Color.WHITE, 0.4)


func _process(delta: float) -> void:
	_update(delta)


func _update(delta: float) -> void:
	if day_cycle:
		tod = fposmod(time_of_day + Game.time / DAY_SECONDS, 1.0)
	else:
		tod = time_of_day
	# --- sun path (north = -Z, east = +X) ---
	var ha := (tod - 0.5) * TAU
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
	var golden := 1.0 - smoothstep(0.02, 0.4, el)
	var overcast: float = get_meta("overcast", 0.0)
	# sun colour: warm at low elevation
	var warm := Color(1.0, 0.55, 0.28).lerp(Color(1.0, 0.8, 0.6), smoothstep(0.0, 0.2, el))
	var col := Color(1.0, 0.97, 0.92).lerp(warm, golden)
	sun.light_color = col
	var energy := smoothstep(-0.03, 0.12, el) * lerpf(1.0, 0.35, overcast) * (1.55 + 0.35 * smoothstep(0.2, 0.8, el))
	if weather == &"sandstorm":
		energy *= 0.45
	sun.light_energy = energy
	sun.visible = energy > 0.001
	_orient(sun, sun_dir)
	var mvis := 1.0 - day
	moon.light_energy = 0.32 * mvis * smoothstep(-0.05, 0.15, moon_dir.y) * lerpf(1.0, 0.3, overcast)
	moon.visible = moon.light_energy > 0.01
	moon.shadow_enabled = moon.visible and not sun.visible
	_orient(moon, moon_dir)
	# sky
	sky_mat.set_shader_parameter("sun_vec", sun_dir)
	sky_mat.set_shader_parameter("moon_vec", moon_dir)
	sky_mat.set_shader_parameter("sun_tint", Vector3(col.r, col.g, col.b))
	sky_mat.set_shader_parameter("time_s", Game.time)
	sky_mat.set_shader_parameter("star_strength", 1.0 - overcast)
	sky_mat.set_shader_parameter("wind_dir", Vector2(cos(_wind_angle), sin(_wind_angle)))
	# ambient: dimmer at night, cooler
	env.ambient_light_energy = lerpf(0.5, 1.7, day)
	env.background_energy_multiplier = 1.0
	var fog: float = get_meta("fog", 0.0001)
	env.fog_density = fog * lerpf(1.6, 1.0, day)
	# morning valley mist
	var mist := 0.0
	if weather != &"sandstorm":
		mist = (1.0 - smoothstep(0.24, 0.34, tod)) * smoothstep(0.17, 0.22, tod) + 0.25 * (1.0 - day)
	env.fog_height_density = 0.04 * mist
	env.fog_height = 15.0 if biome_id != 2 else -5.0
	# day haze: dusty blue-grey (warmer in the desert), golden towards sunset, dark blue at night
	var haze := Color(0.6, 0.67, 0.78) if biome_id != 1 else Color(0.74, 0.7, 0.64)
	env.fog_light_color = haze.lerp(Color(0.95, 0.7, 0.48), golden * day).lerp(Color(0.05, 0.07, 0.12), 1.0 - day)
	env.fog_sun_scatter = 0.15 + 0.5 * golden
	env.volumetric_fog_density = float(get_meta("vfog", 0.004)) * (1.0 + mist * 2.0)
	env.tonemap_exposure = lerpf(1.6, 1.0, day)
	# shadow distance follows the camera height (RTS zoom vs. close views)
	var cam := get_viewport().get_camera_3d() if is_inside_tree() else null
	if cam:
		var h := cam.global_position.y - (Game.terrain.height(cam.global_position.x, cam.global_position.z) if Game.terrain else 0.0)
		var want := clampf(140.0 + h * 2.6, 160.0, 900.0)
		_shadow_dist = lerpf(_shadow_dist, want, clampf(delta * 2.0, 0.0, 1.0)) if delta > 0.0 else want
		sun.directional_shadow_max_distance = _shadow_dist
	# wind: slowly veering, with gusts
	_gust += delta
	_wind_angle += sin(Game.time * 0.01) * delta * 0.002
	var strength: float = get_meta("wind_str", 0.4)
	var g := 0.5 + 0.5 * sin(Game.time * 0.37) * sin(Game.time * 0.11 + 1.3)
	wind = Vector4(cos(_wind_angle), sin(_wind_angle), strength, g * strength)
	RenderingServer.global_shader_parameter_set(&"wind", wind)
	RenderingServer.global_shader_parameter_set(&"sun_dir", sun_dir)


static func _orient(light: DirectionalLight3D, to_light: Vector3) -> void:
	## Light shines along -Z of its basis; point -Z away from the light source.
	var fwd := -to_light.normalized()
	var upv := Vector3.UP if absf(fwd.y) < 0.99 else Vector3.FORWARD
	light.basis = Basis.looking_at(fwd, upv)


func time_of_day_now() -> float:
	return tod


func is_night() -> bool:
	return sun_dir.y < -0.03
