extends Node3D
## Sky, sun/moon, fog, tone mapping, and the cloud layer. The sun follows the campaign hour
## (Levant in May, 33 N), with the noon sun held lower than reality for more dramatic shadows.

const SKY := preload("res://campaign/map/shaders/cmap_sky.gdshader")
const CLOUDS := preload("res://campaign/map/shaders/cmap_clouds.gdshader")
const LAT := 33.0
const DECL := 16.0
const CLOUD_H := 30.0

var env: Environment
var sun: DirectionalLight3D
var fill: DirectionalLight3D
var sky_mat: ShaderMaterial
var cloud_mat: ShaderMaterial
var cloud_mi: MeshInstance3D
var sun_dir := Vector3(0.3, 0.8, 0.2)
var day := 1.0
var dusk := 0.0
var cloud_offset := Vector2.ZERO
var cloud_cover := 0.36


func build(size_km: Vector2) -> void:
	sky_mat = ShaderMaterial.new()
	sky_mat.shader = SKY
	var sky := Sky.new()
	sky.sky_material = sky_mat
	sky.radiance_size = Sky.RADIANCE_SIZE_256
	sky.process_mode = Sky.PROCESS_MODE_REALTIME
	env = Environment.new()
	env.background_mode = Environment.BG_SKY
	env.sky = sky
	env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	env.ambient_light_sky_contribution = 0.85
	env.ambient_light_energy = 0.75
	env.reflected_light_source = Environment.REFLECTION_SOURCE_SKY
	env.tonemap_mode = Environment.TONE_MAPPER_ACES
	env.tonemap_exposure = 1.0
	env.tonemap_white = 6.0
	env.glow_enabled = true
	env.glow_intensity = 0.35
	env.glow_bloom = 0.04
	env.glow_hdr_threshold = 1.1
	env.fog_enabled = true
	env.fog_mode = Environment.FOG_MODE_EXPONENTIAL
	env.fog_light_color = Color(0.62, 0.70, 0.80)
	env.fog_sun_scatter = 0.35
	env.fog_aerial_perspective = 0.55
	env.fog_sky_affect = 0.0
	env.adjustment_enabled = true
	env.adjustment_saturation = 1.0
	env.adjustment_contrast = 1.1
	var we := WorldEnvironment.new()
	we.environment = env
	add_child(we)
	sun = DirectionalLight3D.new()
	sun.shadow_enabled = true
	sun.directional_shadow_mode = DirectionalLight3D.SHADOW_PARALLEL_4_SPLITS
	sun.directional_shadow_blend_splits = true
	sun.shadow_bias = 0.04
	sun.shadow_normal_bias = 1.2
	sun.light_angular_distance = 0.5
	add_child(sun)
	# sky bounce from the side away from the sun: keeps exaggerated relief readable in shadow
	fill = DirectionalLight3D.new()
	fill.shadow_enabled = false
	fill.light_specular = 0.0
	add_child(fill)
	cloud_mat = ShaderMaterial.new()
	cloud_mat.shader = CLOUDS
	cloud_mi = MeshInstance3D.new()
	var pm := PlaneMesh.new()
	pm.size = size_km + Vector2(6000, 6000)
	cloud_mi.mesh = pm
	cloud_mi.material_override = cloud_mat
	cloud_mat.set_shader_parameter("map_size", size_km)
	cloud_mi.position = Vector3(size_km.x * 0.5, CLOUD_H, size_km.y * 0.5)
	cloud_mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(cloud_mi)


static func sun_vector(hour: float, lat_deg: float, decl_deg: float) -> Vector3:
	var phi := deg_to_rad(lat_deg)
	var dl := deg_to_rad(decl_deg)
	var ha := deg_to_rad((hour - 12.0) * 15.0)
	var el := asin(sin(phi) * sin(dl) + cos(phi) * cos(dl) * cos(ha))
	var az := atan2(-sin(ha), tan(dl) * cos(phi) - sin(phi) * cos(ha))   # from north, clockwise
	return Vector3(sin(az) * cos(el), sin(el), -cos(az) * cos(el))


## hour: 0..24; cam_dist: camera distance (km); dt: frame time.
func update(hour: float, cam_dist: float, cam_h: float, dt: float, time_s: float) -> void:
	var s := sun_vector(hour, LAT, DECL)
	# hold the noon sun lower (dramatic long shadows), keep the sign for night
	var el := asin(clampf(s.y, -1.0, 1.0))
	var el2 := el * 0.78 if el > 0.0 else el
	var hz := Vector2(s.x, s.z).normalized()
	s = Vector3(hz.x * cos(el2), sin(el2), hz.y * cos(el2))
	sun_dir = s
	day = smoothstep(-0.08, 0.12, s.y)
	dusk = clampf(1.0 - absf(s.y - 0.03) / 0.16, 0.0, 1.0)
	var moon := Vector3(-s.x * 0.8, maxf(-s.y, 0.25), -s.z * 0.8 + 0.3).normalized()
	var ldir := s if s.y > 0.02 else moon
	var night_mix := smoothstep(0.08, -0.04, s.y)
	if s.y > 0.02 or night_mix < 1.0:
		ldir = s.slerp(moon, night_mix) if s.y > -0.2 else moon
	sun.basis = Basis.looking_at(-ldir.normalized(), Vector3.UP if absf(ldir.y) < 0.99 else Vector3.FORWARD)
	var warm := Color(1.0, 0.62, 0.38).lerp(Color(1.0, 0.95, 0.86), smoothstep(0.05, 0.4, s.y))
	sun.light_color = warm.lerp(Color(0.55, 0.65, 1.0), night_mix)
	sun.light_energy = lerpf(2.1 * smoothstep(-0.02, 0.15, s.y) + 0.05, 0.32, night_mix)
	var away := Vector3(-ldir.x, 0.0, -ldir.z)
	away = (away.normalized() if away.length() > 0.01 else Vector3(0, 0, 1)) * 0.82 + Vector3(0, 0.57, 0)
	fill.basis = Basis.looking_at(-away.normalized(), Vector3.UP)
	fill.light_color = Color(0.62, 0.70, 0.88)
	fill.light_energy = 0.34 * day + 0.05
	sun.directional_shadow_max_distance = clampf(cam_dist * 3.5, 40.0, 3000.0)
	env.ambient_light_energy = lerpf(0.36, 0.72, day)
	env.ambient_light_color = Color(0.50, 0.56, 0.74)
	var fogc := Color(0.66, 0.74, 0.84).lerp(Color(0.95, 0.62, 0.42), dusk * 0.6).lerp(Color(0.05, 0.07, 0.12), 1.0 - maxf(day, 0.0))
	env.fog_light_color = fogc
	env.fog_density = clampf(0.09 / maxf(cam_dist, 5.0), 0.00012, 0.012)
	cloud_offset += Vector2(0.011, 0.004) * dt
	var d := {"sun_vec": s, "moon_vec": moon, "day": day, "dusk": dusk, "time_s": time_s, "cloud_cover": cloud_cover,
		"cloud_offset": cloud_offset}
	for k in d:
		sky_mat.set_shader_parameter(k, d[k])
	cloud_mat.set_shader_parameter("cloud_offset", cloud_offset)
	cloud_mat.set_shader_parameter("cloud_cover", cloud_cover)
	cloud_mat.set_shader_parameter("sun_dir", s)
	cloud_mat.set_shader_parameter("day", maxf(day, 0.1))
	cloud_mat.set_shader_parameter("opacity", smoothstep(CLOUD_H * 1.3, CLOUD_H * 3.0, cam_h) * 0.32)
	cloud_mi.visible = cam_h > CLOUD_H * 1.25
