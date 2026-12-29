extends RefCounted
## Player settings: user://settings.cfg. All static; no autoload needed.
##   [graphics] preset low|medium|high|ultra, window_mode windowed|fullscreen|borderless, vsync, render_scale
##   [audio]    master music sfx ambience voice ui   (linear 0..1; the audio module reads them)
##   [game]     gore edge_scroll camera_speed banners tips zoom_speed zoom_to_cursor invert_zoom
## Usage: const Settings = preload("res://ui/settings.gd"); Settings.get_value("game", "gore")

const PATH := "user://settings.cfg"
const PRESETS := ["low", "medium", "high", "ultra"]
const WINDOW_MODES := ["windowed", "borderless", "fullscreen"]
const AUDIO_KEYS := ["master", "music", "sfx", "ambience", "voice", "ui"]
const AUDIO_BUSES := {"master": "Master", "music": "Music", "sfx": "SFX", "ambience": "Ambience", "voice": "Voice", "ui": "UI"}

const DEFAULTS := {
	"graphics": {"preset": "high", "window_mode": "windowed", "vsync": true, "render_scale": 1.0},
	"audio": {"master": 0.8, "music": 0.6, "sfx": 0.9, "ambience": 0.7, "voice": 0.9, "ui": 0.7},
	"game": {"gore": true, "edge_scroll": true, "camera_speed": 1.0, "banners": true, "tips": true,
		"zoom_speed": 1.0, "zoom_to_cursor": true, "invert_zoom": false},
}

## Environment properties a preset may change; the authored values are kept in env meta.
const ENV_PROPS := ["ssao_enabled", "ssil_enabled", "sdfgi_enabled", "glow_enabled",
	"volumetric_fog_enabled", "ssr_enabled"]

static var _cfg: ConfigFile


static func cfg() -> ConfigFile:
	if _cfg == null:
		_cfg = ConfigFile.new()
		if FileAccess.file_exists(PATH):
			_cfg.load(PATH)
	return _cfg


static func get_value(section: String, key: String, default: Variant = null) -> Variant:
	var d: Variant = default
	if d == null:
		d = (DEFAULTS.get(section, {}) as Dictionary).get(key, null)
	var v: Variant = cfg().get_value(section, key, d)
	# keep types sane if the file was edited by hand
	if d != null and typeof(v) != typeof(d):
		if typeof(d) == TYPE_FLOAT and (typeof(v) == TYPE_INT):
			return float(v)
		if typeof(d) == TYPE_BOOL and typeof(v) == TYPE_INT:
			return v != 0
		return d
	return v


static func set_value(section: String, key: String, value: Variant) -> void:
	cfg().set_value(section, key, value)


static func save() -> void:
	var err := cfg().save(PATH)
	if err != OK:
		push_warning("settings: could not save %s (%d)" % [PATH, err])


static func preset_index() -> int:
	return maxi(0, PRESETS.find(String(get_value("graphics", "preset"))))


# -----------------------------------------------------------------------------
# Apply
# -----------------------------------------------------------------------------
static func apply_all(vp: Viewport) -> void:
	apply_window()
	apply_graphics(vp)
	apply_audio()


static func _headless() -> bool:
	return DisplayServer.get_name() == "headless"


static func apply_window() -> void:
	if _headless():
		return
	var want := String(get_value("graphics", "window_mode"))
	var mode := DisplayServer.WINDOW_MODE_WINDOWED
	match want:
		"borderless": mode = DisplayServer.WINDOW_MODE_FULLSCREEN
		"fullscreen": mode = DisplayServer.WINDOW_MODE_EXCLUSIVE_FULLSCREEN
	var cur := DisplayServer.window_get_mode()
	var cur_windowed := cur == DisplayServer.WINDOW_MODE_WINDOWED or cur == DisplayServer.WINDOW_MODE_MAXIMIZED or cur == DisplayServer.WINDOW_MODE_MINIMIZED
	if mode == DisplayServer.WINDOW_MODE_WINDOWED:
		if not cur_windowed:
			DisplayServer.window_set_mode(mode)
	elif cur != mode:
		DisplayServer.window_set_mode(mode)
	var vs := DisplayServer.VSYNC_ENABLED if bool(get_value("graphics", "vsync")) else DisplayServer.VSYNC_DISABLED
	if DisplayServer.window_get_vsync_mode() != vs:
		DisplayServer.window_set_vsync_mode(vs)


static func apply_graphics(vp: Viewport) -> void:
	var preset := String(get_value("graphics", "preset"))
	var scale := clampf(float(get_value("graphics", "render_scale")), 0.5, 1.0)
	if vp:
		match preset:
			"low":
				vp.msaa_3d = Viewport.MSAA_DISABLED
				vp.screen_space_aa = Viewport.SCREEN_SPACE_AA_FXAA
			"medium":
				vp.msaa_3d = Viewport.MSAA_2X
				vp.screen_space_aa = Viewport.SCREEN_SPACE_AA_FXAA
			"ultra":
				vp.msaa_3d = Viewport.MSAA_4X
				vp.screen_space_aa = Viewport.SCREEN_SPACE_AA_SMAA
			_:
				vp.msaa_3d = Viewport.MSAA_4X
				vp.screen_space_aa = Viewport.SCREEN_SPACE_AA_FXAA
		if scale < 0.999:
			vp.scaling_3d_mode = Viewport.SCALING_3D_MODE_FSR
			vp.scaling_3d_scale = scale
			vp.fsr_sharpness = 0.3
		else:
			vp.scaling_3d_mode = Viewport.SCALING_3D_MODE_BILINEAR
			vp.scaling_3d_scale = 1.0
		vp.positional_shadow_atlas_size = {"low": 2048, "medium": 4096}.get(preset, 8192)
	var atlas: int = {"low": 2048, "medium": 4096}.get(preset, 8192)
	RenderingServer.directional_shadow_atlas_set_size(atlas, true)
	var soft: int = {"low": RenderingServer.SHADOW_QUALITY_SOFT_VERY_LOW, "medium": RenderingServer.SHADOW_QUALITY_SOFT_LOW,
		"high": RenderingServer.SHADOW_QUALITY_SOFT_MEDIUM, "ultra": RenderingServer.SHADOW_QUALITY_SOFT_HIGH}.get(preset, RenderingServer.SHADOW_QUALITY_SOFT_MEDIUM)
	RenderingServer.directional_soft_shadow_filter_set_quality(soft)
	RenderingServer.positional_soft_shadow_filter_set_quality(soft)
	_apply_world(preset)


static func _apply_world(preset: String) -> void:
	if not Game.running or not is_instance_valid(Game.terrain):
		return
	var we: WorldEnvironment = Game.terrain.environment
	if is_instance_valid(we) and we.environment:
		apply_environment(we.environment, preset)
	var sun: DirectionalLight3D = Game.terrain.sun
	if is_instance_valid(sun):
		if not sun.has_meta("ui_authored_shadow_dist"):
			sun.set_meta("ui_authored_shadow_dist", sun.directional_shadow_max_distance)
		var dist: float = sun.get_meta("ui_authored_shadow_dist")
		match preset:
			"low": sun.directional_shadow_max_distance = minf(dist, 160.0)
			"medium": sun.directional_shadow_max_distance = minf(dist, 280.0)
			"ultra": sun.directional_shadow_max_distance = maxf(dist, 400.0)
			_: sun.directional_shadow_max_distance = dist


## Preset on an Environment, remembering the authored values so "high" restores them.
static func apply_environment(env: Environment, preset: String) -> void:
	if env == null:
		return
	if not env.has_meta("ui_authored"):
		var a := {}
		for p in ENV_PROPS:
			a[p] = env.get(p)
		env.set_meta("ui_authored", a)
	var authored: Dictionary = env.get_meta("ui_authored")
	for p in ENV_PROPS:
		env.set(p, authored.get(p, false))
	match preset:
		"low":
			for p in ENV_PROPS:
				env.set(p, false)
		"medium":
			env.ssil_enabled = false
			env.sdfgi_enabled = false
			env.ssr_enabled = false
			env.volumetric_fog_enabled = false
		"ultra":
			env.ssao_enabled = true
			env.ssil_enabled = true
			env.glow_enabled = env.glow_enabled or bool(authored.get("glow_enabled", false))
			RenderingServer.environment_set_ssao_quality(RenderingServer.ENV_SSAO_QUALITY_HIGH, true, 0.5, 2, 50.0, 300.0)
			RenderingServer.environment_set_ssil_quality(RenderingServer.ENV_SSIL_QUALITY_HIGH, true, 0.5, 4, 50.0, 300.0)
		_:
			pass


static func apply_audio() -> void:
	for k in AUDIO_KEYS:
		var idx := AudioServer.get_bus_index(AUDIO_BUSES[k])
		if idx >= 0:
			var v := clampf(float(get_value("audio", k)), 0.0, 1.0)
			AudioServer.set_bus_volume_db(idx, linear_to_db(maxf(v, 0.0001)))
			AudioServer.set_bus_mute(idx, v <= 0.001)
	if Game.running and is_instance_valid(Game.audio):
		Game.audio.set_master_volume(clampf(float(get_value("audio", "master")), 0.0, 1.0))
		if Game.audio.has_method("reload_settings"):
			Game.audio.call("reload_settings")
