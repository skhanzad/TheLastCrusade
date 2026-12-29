extends Control
## Main menu (res://ui/menu.tscn). Works as a child of Main.tscn and as a scene root.
## Background: generated key art with a slow Ken Burns move, or a cinematic 3D backdrop
## (keep, town, camps at golden hour) built from the staged assets.
## Test hooks: --ui-shot <abs.png> [--ui-page main|newbattle|settings|loading|end|pause|roster [--ui-unit U]] [--ui-tab N] [--ui-shot-at 2.5]
##             [--ui-side crusader|sultanate] (the player's side for newbattle/loading/end/pause pages)
##             [--ui-result victory|defeat] (end page)  [--ui-biome levant|desert|river|coast|marsh] (loading page)
##             --ui-autostart (presses Quick Battle after 1 s); --ui-autostart conquest|field|siege starts
##             that mode through the New Battle setup, with --ui-side choosing the player's culture
##             (then use the usual --shot/--shot-at game-time screenshot hook).

const Style = preload("res://ui/style.gd")
const Settings = preload("res://ui/settings.gd")
const Flow = preload("res://ui/flow.gd")
const Loading = preload("res://ui/loading.gd")
const SettingsPanel = preload("res://ui/settings_panel.gd")
const EndScreen = preload("res://ui/end_screen.gd")

const MODES := [
	[&"conquest", "Conquest", "Start from a single keep. Gather, build, raise regiments and raze the enemy keep."],
	[&"field", "Field Battle", "Two great hosts drawn up for a pitched battle. Pure tactics, no economy."],
	[&"siege", "Siege", "Bring trebuchets, rams and towers against a walled stronghold."],
]
const SIDES := [
	[&"crusader", "Templar knights, spear walls and Frankish archers. The heaviest charge in the world."],
	[&"sultanate", "Mamluks, Turkoman horse archers and camel corps. Speed, arrows and numbers."],
]
const BIOMES := [[&"levant", "Levant hills"], [&"desert", "Desert"], [&"river", "Jordan river"], [&"coast", "Coast"],
	[&"marsh", "Marshes"]]
const SIZES := [[1024.0, "Small  ·  1 km"], [1536.0, "Medium  ·  1.5 km"], [2048.0, "Large  ·  2 km"]]
const DIFFS := ["Easy", "Normal", "Hard", "Brutal"]
const TIMES := [[0.27, "Dawn"], [0.36, "Morning"], [0.5, "Noon"], [0.72, "Dusk"]]
const WEATHERS := [[&"clear", "Brooding skies"], [&"overcast", "Overcast"], [&"haze", "Haze"], [&"storm", "Storm"], [&"sandstorm", "Sandstorm"]]
const NAMES := {
	&"conquest": {&"levant": "The Galilee Marches", &"desert": "The Oultrejordain Frontier", &"river": "The Fords of the Jordan", &"coast": "The Coast of Tyre",
		&"marsh": "The Marshes of the Hula"},
	&"field": {&"levant": "The Horns of Hattin", &"desert": "The Springs of Cresson", &"river": "Jacob's Ford", &"coast": "The Plain of Arsuf",
		&"marsh": "The Battle of Marj Ayyun"},
	&"siege": {&"levant": "The Siege of Jerusalem", &"desert": "The Siege of Kerak", &"river": "The Siege of Tiberias", &"coast": "The Siege of Tyre",
		&"marsh": "The Siege of Chastellet"},
}
## Siege armies by culture (unit keys from Defs.UNITS; filtered by existence).
const SIEGE_ATTACK := {
	&"crusader": [[&"KingsRetinue", 1], [&"Spearmen", 2], [&"Pilgrims", 1], [&"MenAtArms", 2], [&"DismountedKnights", 1],
		[&"Axemen", 1], [&"Archers", 3], [&"Crossbowmen", 1], [&"Knights", 1], [&"FrankishKnights", 1], [&"Sergeants", 1],
		[&"Trebuchet", 2], [&"Mangonel", 2], [&"BatteringRam", 1], [&"SiegeTower", 1]],
	&"sultanate": [[&"SultansHalqa", 1], [&"Ahdath", 2], [&"Mutatawwia", 1], [&"Ghilman", 2], [&"Jandariya", 1], [&"Bowmen", 3],
		[&"GhulamArchers", 1], [&"Naffatun", 1], [&"Mamluks", 1], [&"KurdishCavalry", 1], [&"HorseArchers", 1], [&"CamelArchers", 1],
		[&"Trebuchet", 2], [&"Mangonel", 2], [&"BatteringRam", 1], [&"SiegeTower", 1]],
}
## Optional campaign front end (another module); its statics are called only if present.
const CAMPAIGN_ENTRY := "res://campaign/ui/campaign_entry.gd"
const SIEGE_DEFEND := {
	&"crusader": [[&"KingsRetinue", 1], [&"Spearmen", 3], [&"HospitallerSergeants", 1], [&"MenAtArms", 2], [&"Archers", 4],
		[&"Crossbowmen", 1], [&"Knights", 1], [&"Ballista", 1]],
	&"sultanate": [[&"SultansHalqa", 1], [&"Ahdath", 3], [&"Daylami", 1], [&"Ghilman", 2], [&"Bowmen", 4],
		[&"SyrianCrossbowmen", 1], [&"Naffatun", 1], [&"Mamluks", 1], [&"Ballista", 1]],
}

var _cover: ColorRect
var _bg: TextureRect
var _world: Node3D
var _cam: Camera3D
var _t := 0.0
var _loads: Array = []          ## [path, [[pos, yaw, scale], ...]]
var _world_ready := false
var _left: Control
var _page: Control
var _page_name := ""
var _clock := 0.0
var _shot_done := false
var _auto_done := false

# new battle state
var _mode: StringName = &"conquest"
var _side: StringName = &"crusader"
var _biome := 0
var _size := 1
var _diff := 1
var _tod := 1
var _weather := 0
var _scale := 1.0
var _seed := 1187
var _gore := true
var _name_lbl: Label
var _summary: Label
var _seed_edit: LineEdit


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	Style.use_culture(&"")
	theme = Style.theme(&"")
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	Settings.apply_all(get_viewport())
	_gore = bool(Settings.get_value("game", "gore"))
	_seed = randi_range(1, 99999)
	_build_background()
	_build_overlays()
	_build_left()
	_cover = ColorRect.new()
	_cover.color = Color(0, 0, 0, 1)
	_cover.set_anchors_preset(Control.PRESET_FULL_RECT)
	_cover.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_cover)
	if _world == null:
		_reveal()
	if is_instance_valid(Game.audio):
		Game.audio.music(&"menu")


# =============================================================================
# Background
# =============================================================================
func _build_background() -> void:
	var art := Style.ui_tex("key_art")
	if art:
		_bg = TextureRect.new()
		_bg.texture = art
		_bg.set_anchors_preset(Control.PRESET_FULL_RECT)
		_bg.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		_bg.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
		_bg.mouse_filter = Control.MOUSE_FILTER_IGNORE
		add_child(_bg)
		_bg.resized.connect(func() -> void: _bg.pivot_offset = _bg.size * Vector2(0.62, 0.45))
		var tw := create_tween().set_loops()
		tw.tween_property(_bg, "scale", Vector2.ONE * 1.07, 28.0).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)
		tw.tween_property(_bg, "scale", Vector2.ONE, 28.0).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)
		return
	if DisplayServer.get_name() == "headless":
		var plain := ColorRect.new()
		plain.set_anchors_preset(Control.PRESET_FULL_RECT)
		plain.color = Color(0.09, 0.06, 0.045)
		plain.mouse_filter = Control.MOUSE_FILTER_IGNORE
		add_child(plain)
		return
	_build_world()


func _build_world() -> void:
	_world = Node3D.new()
	_world.name = "Backdrop"
	add_child(_world)

	var env := Environment.new()
	env.background_mode = Environment.BG_SKY
	var sm := ProceduralSkyMaterial.new()
	sm.sky_top_color = Color(0.13, 0.24, 0.48)
	sm.sky_horizon_color = Color(0.95, 0.58, 0.36)
	sm.ground_horizon_color = Color(0.72, 0.48, 0.32)
	sm.ground_bottom_color = Color(0.16, 0.11, 0.08)
	sm.sun_angle_max = 18.0
	sm.sun_curve = 0.08
	env.sky = Sky.new()
	env.sky.sky_material = sm
	env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	env.ambient_light_energy = 0.7
	env.tonemap_mode = Environment.TONE_MAPPER_ACES
	env.tonemap_exposure = 0.9
	env.fog_enabled = true
	env.fog_light_color = Color(0.86, 0.60, 0.42)
	env.fog_density = 0.0016
	env.fog_sun_scatter = 0.35
	env.fog_aerial_perspective = 0.4
	env.glow_enabled = true
	env.glow_intensity = 0.7
	env.glow_bloom = 0.08
	env.ssao_enabled = true
	env.adjustment_enabled = true
	env.adjustment_saturation = 1.08
	env.adjustment_contrast = 1.06
	var we := WorldEnvironment.new()
	we.environment = env
	_world.add_child(we)

	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-11.0, 205.0, 0.0)
	sun.light_color = Color(1.0, 0.74, 0.50)
	sun.light_energy = 1.45
	sun.shadow_enabled = true
	sun.directional_shadow_max_distance = 260.0
	_world.add_child(sun)

	var ground_mat := StandardMaterial3D.new()
	var tex_path := "res://assets/ground/Scrub.png"
	if ResourceLoader.exists(tex_path):
		ground_mat.albedo_texture = load(tex_path)
	ground_mat.albedo_color = Color(0.74, 0.64, 0.52)
	ground_mat.roughness = 0.95
	ground_mat.uv1_triplanar = true
	ground_mat.uv1_world_triplanar = true
	ground_mat.uv1_scale = Vector3(0.12, 0.12, 0.12)
	ground_mat.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC
	var plane := PlaneMesh.new()
	plane.size = Vector2(4000, 4000)
	var g := MeshInstance3D.new()
	g.mesh = plane
	g.material_override = ground_mat
	_world.add_child(g)
	var rng := RandomNumberGenerator.new()
	rng.seed = 1187
	for i in 14:
		var a := rng.randf() * TAU
		var d := rng.randf_range(520.0, 1100.0)
		var hill := MeshInstance3D.new()
		var sp := SphereMesh.new()
		sp.radial_segments = 24
		sp.rings = 12
		hill.mesh = sp
		hill.material_override = ground_mat
		hill.scale = Vector3(rng.randf_range(160, 320), rng.randf_range(30, 85), rng.randf_range(120, 260))
		hill.position = Vector3(cos(a) * d, -10.0, sin(a) * d)
		hill.rotation.y = rng.randf() * TAU
		_world.add_child(hill)

	_cam = Camera3D.new()
	_cam.fov = 48.0
	_cam.far = 4000.0
	var attr := CameraAttributesPractical.new()
	attr.dof_blur_far_enabled = true
	attr.dof_blur_far_distance = 170.0
	attr.dof_blur_far_transition = 260.0
	attr.dof_blur_amount = 0.06
	_cam.attributes = attr
	_world.add_child(_cam)
	_cam.current = true
	_update_cam(0.0)

	# placements: [path, [[pos, yaw, scale]...]]
	var b := func(t: StringName) -> String: return Defs.building_path(t)
	var p := func(t: StringName) -> String: return Defs.prop_path(t)
	var trees: Array = []
	var palms: Array = []
	for i in 34:
		var a := rng.randf() * TAU
		var d := rng.randf_range(48.0, 170.0)
		var pos := Vector3(cos(a) * d, 0.0, sin(a) * d)
		(trees if i % 2 == 0 else palms).append([pos, rng.randf() * TAU, rng.randf_range(0.85, 1.25)])
	var tents: Array = []
	for i in 9:
		tents.append([Vector3(-260.0 + rng.randf_range(-40, 40), 0, 330.0 + rng.randf_range(-40, 40)), rng.randf() * TAU, 1.0])
	_loads = [
		[b.call(&"RoyalKeep"), [[Vector3(0, 0, 0), 0.35, 1.0]]],
		[b.call(&"DucalManor"), [[Vector3(-34, 0, 20), 1.25, 1.0]]],
		[b.call(&"Monastery"), [[Vector3(31, 0, 26), -0.55, 1.0]]],
		[b.call(&"VillageBakehouse"), [[Vector3(-24, 0, -31), 2.2, 1.0]]],
		[p.call(&"KingdomTower"), [[Vector3(44, 0, -22), 0.2, 1.0]]],
		[p.call(&"Trebuchet"), [[Vector3(16, 0, -44), 2.6, 1.0]]],
		[p.call(&"Wagon"), [[Vector3(-8, 0, -27), 0.9, 1.0]]],
		[p.call(&"Hay"), [[Vector3(-31, 0, -21), 0.2, 1.0], [Vector3(-35, 0, -25), 1.4, 1.0]]],
		[p.call(&"Camp"), [[Vector3(62, 0, -58), 0.4, 1.0], [Vector3(74, 0, -46), 1.9, 1.0], [Vector3(55, 0, -73), 2.8, 1.0]]],
		[p.call(&"CaravanTent"), tents],
		[p.call(&"Cypress"), trees],
		[p.call(&"Palm"), palms],
	]
	var keep_ok := false
	for l: Array in _loads:
		if ResourceLoader.exists(l[0]):
			ResourceLoader.load_threaded_request(l[0])
			keep_ok = true
	if not keep_ok:
		_world_ready = true


func _poll_loads() -> void:
	if _world_ready or _world == null:
		return
	var pending := 0
	for l: Array in _loads:
		var path: String = l[0]
		if l.size() > 2 or not ResourceLoader.exists(path):
			continue
		var st := ResourceLoader.load_threaded_get_status(path)
		if st == ResourceLoader.THREAD_LOAD_IN_PROGRESS:
			pending += 1
			continue
		l.append(true)
		if st != ResourceLoader.THREAD_LOAD_LOADED:
			continue
		var ps := ResourceLoader.load_threaded_get(path) as PackedScene
		if ps == null:
			continue
		for pl: Array in l[1]:
			var n := ps.instantiate() as Node3D
			if n == null:
				continue
			n.position = pl[0]
			n.rotation.y = pl[1]
			n.scale = Vector3.ONE * float(pl[2])
			_world.add_child(n)
	if pending == 0 or _clock > 6.0:
		_world_ready = true
		_reveal()


func _reveal() -> void:
	if _cover == null:
		return
	var tw := create_tween()
	tw.tween_property(_cover, "color:a", 0.0, 1.4).set_trans(Tween.TRANS_SINE)
	tw.tween_callback(func() -> void: _cover.visible = false)
	if _left:
		_left.modulate.a = 0.0
		_left.position.x = -30.0
		var t2 := create_tween()
		t2.tween_interval(0.5)
		t2.tween_property(_left, "modulate:a", 1.0, 0.8)
		t2.parallel().tween_property(_left, "position:x", 0.0, 0.8).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)


func _update_cam(dt: float) -> void:
	_t += dt
	if _cam == null:
		return
	var a := 2.2 + _t * 0.016
	var r := 80.0 + sin(_t * 0.05) * 6.0
	_cam.position = Vector3(cos(a) * r, 9.0 + sin(_t * 0.07) * 1.5, sin(a) * r)
	_cam.look_at(Vector3(0, 11.0, 0) + Vector3(cos(a + 1.5) * 16.0, 0, sin(a + 1.5) * 16.0))


# =============================================================================
# Overlays + left column
# =============================================================================
func _build_overlays() -> void:
	# left darkening for the menu column
	var g := Gradient.new()
	g.set_color(0, Color(0.03, 0.02, 0.015, 0.92))
	g.set_color(1, Color(0.03, 0.02, 0.015, 0.0))
	g.add_point(0.32, Color(0.03, 0.02, 0.015, 0.7))
	var gt := GradientTexture2D.new()
	gt.gradient = g
	gt.fill_from = Vector2(0, 0.5)
	gt.fill_to = Vector2(0.62, 0.5)
	gt.width = 256
	gt.height = 4
	var r := TextureRect.new()
	r.texture = gt
	r.set_anchors_preset(Control.PRESET_FULL_RECT)
	r.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	r.stretch_mode = TextureRect.STRETCH_SCALE
	r.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(r)
	# vignette
	var v := Gradient.new()
	v.set_color(0, Color(0, 0, 0, 0.0))
	v.set_color(1, Color(0, 0, 0, 0.75))
	v.add_point(0.55, Color(0, 0, 0, 0.0))
	var vt := GradientTexture2D.new()
	vt.gradient = v
	vt.fill = GradientTexture2D.FILL_RADIAL
	vt.fill_from = Vector2(0.5, 0.5)
	vt.fill_to = Vector2(1.1, 1.1)
	vt.width = 256
	vt.height = 256
	var vr := TextureRect.new()
	vr.texture = vt
	vr.set_anchors_preset(Control.PRESET_FULL_RECT)
	vr.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	vr.stretch_mode = TextureRect.STRETCH_SCALE
	vr.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(vr)


func _build_left() -> void:
	_left = Control.new()
	_left.set_anchors_preset(Control.PRESET_FULL_RECT)
	_left.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_left)

	var tb := VBoxContainer.new()
	tb.position = Vector2(112, 92)
	tb.add_theme_constant_override("separation", 0)
	tb.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_left.add_child(tb)
	# both calendars: Anno Domini 1187 and 583 of the Hijra, between the two sides' emblems
	var over := HBoxContainer.new()
	over.add_theme_constant_override("separation", 12)
	over.mouse_filter = Control.MOUSE_FILTER_IGNORE
	over.add_child(Style.icon_rect(Style.ui_tex("cross_jerusalem"), 24))
	over.add_child(Style.label("ANNO DOMINI MCLXXXVII", 19, Color(Style.GOLD, 0.92), &"title_bold"))
	over.add_child(Style.label("·", 19, Color(Style.GOLD, 0.7), &"title_bold"))
	var hij := Style.arabic("٥٨٣ هـ", 22, Color(Style.GOLD, 0.92), &"naskh_bold")
	hij.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	over.add_child(hij)
	over.add_child(Style.icon_rect(Style.ui_tex("star8"), 24))
	tb.add_child(_tight(over, 36, 0, 6))
	var t1 := Style.title("THE LAST", 66, Style.GOLD_BRIGHT)
	t1.add_theme_font_override("font", Style.font(&"title_black"))
	tb.add_child(_tight(t1, 70, -10, 0))
	var t2 := Style.title("CRUSADE", 128, Style.GOLD_BRIGHT)
	t2.add_theme_font_override("font", Style.font(&"title_black"))
	t2.add_theme_constant_override("outline_size", 16)
	t2.add_theme_color_override("font_shadow_color", Color(0, 0, 0, 0.6))
	t2.add_theme_constant_override("shadow_offset_y", 5)
	tb.add_child(_tight(t2, 162, -26, -8))
	var orn := HBoxContainer.new()
	orn.add_theme_constant_override("separation", 14)
	var l1 := ColorRect.new()
	l1.color = Color(Style.GOLD, 0.75)
	l1.custom_minimum_size = Vector2(70, 2)
	l1.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	orn.add_child(l1)
	orn.add_child(Style.label("HOLY WAR  ·  1187", 25, Style.TEXT, &"title_bold"))
	var l2 := ColorRect.new()
	l2.color = Color(Style.GOLD, 0.75)
	l2.custom_minimum_size = Vector2(70, 2)
	l2.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	orn.add_child(l2)
	tb.add_child(orn)
	var gap := Control.new()
	gap.custom_minimum_size = Vector2(0, 34)
	tb.add_child(gap)

	var col := VBoxContainer.new()
	col.add_theme_constant_override("separation", 4)
	col.mouse_filter = Control.MOUSE_FILTER_IGNORE
	tb.add_child(col)
	col.add_child(_campaign_block())
	var gap2 := Control.new()
	gap2.custom_minimum_size = Vector2(0, 10)
	col.add_child(gap2)
	var items := [
		["New Battle", _open_new_battle, ""],
		["Quick Battle", _quick_battle, ""],
		["Unit Roster", _open_roster, "Every regiment of both hosts: weight, role, stats and history"],
		["Settings", _open_settings, ""],
		["Quit", Flow.quit, ""],
	]
	for it: Array in items:
		col.add_child(_menu_button(it[0], it[1], it[2]))

	var ver := HBoxContainer.new()
	ver.add_theme_constant_override("separation", 10)
	ver.mouse_filter = Control.MOUSE_FILTER_IGNORE
	ver.set_anchors_preset(Control.PRESET_BOTTOM_LEFT)
	ver.offset_left = 118
	ver.offset_right = 1000
	ver.offset_top = -66
	ver.offset_bottom = -34
	ver.add_child(Style.label("Early build 0.1   ·  ", 17, Style.TEXT_DIM, &"italic"))
	ver.add_child(Style.icon_rect(Style.crest(&"crusader"), 28))
	ver.add_child(Style.label("Kingdom of Jerusalem   ·   Ayyubid Sultanate", 17, Style.TEXT_DIM, &"italic"))
	ver.add_child(Style.icon_rect(Style.crest(&"sultanate"), 28))
	_left.add_child(ver)


## Wrap a label in a fixed-height box, shifted by dy (tightens big display type).
func _tight(l: Control, h: float, dy: float, dx: float) -> Control:
	var c := Control.new()
	c.custom_minimum_size = Vector2(l.get_minimum_size().x + 40, h)
	c.mouse_filter = Control.MOUSE_FILTER_IGNORE
	l.position = Vector2(dx, dy)
	c.add_child(l)
	return c


# --- Grand Campaign ------------------------------------------------------------
func _campaign_entry() -> Script:
	if ResourceLoader.exists(CAMPAIGN_ENTRY):
		return load(CAMPAIGN_ENTRY) as Script
	return null


func _entry_has(entry: Script, m: String) -> bool:
	if entry == null:
		return false
	for d: Dictionary in entry.get_script_method_list():
		if d.get("name", "") == m:
			return true
	return false


func _campaign_new() -> void:
	var e := _campaign_entry()
	if _entry_has(e, "open_new_campaign"):
		e.call("open_new_campaign", self)
	else:
		Game.start_campaign(null, {})


func _campaign_continue() -> void:
	var e := _campaign_entry()
	if _entry_has(e, "continue_latest"):
		e.call("continue_latest")


func _campaign_load() -> void:
	var e := _campaign_entry()
	if _entry_has(e, "open_load"):
		e.call("open_load", self)


## The featured Grand Campaign entry: a framed block above the battle list.
func _campaign_block() -> Control:
	var e := _campaign_entry()
	var saves := _entry_has(e, "has_saves") and bool(e.call("has_saves"))
	var p := PanelContainer.new()
	p.custom_minimum_size = Vector2(540, 0)
	p.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	p.mouse_filter = Control.MOUSE_FILTER_PASS
	var b := Style.OrnateBox.new()
	b.bg = Color(0.03, 0.02, 0.016, 0.74)
	b.border = Color(Style.GOLD, 0.62)
	b.border_width = 1.0
	b.border_bottom = 1.0
	b.inner = Color(Style.GOLD, 0.24)
	b.inner_inset = 5.0
	b.corner = Style.OrnateBox.Orn.DIAMOND
	b.corner_color = Style.GOLD
	b.corner_size = 4.0
	b.corner_inset = 5.0
	b.shadow = Color(0, 0, 0, 0.35)
	b.shadow_size = 6.0
	b.content_margin_left = 24
	b.content_margin_right = 24
	b.content_margin_top = 14
	b.content_margin_bottom = 18
	p.add_theme_stylebox_override("panel", b)
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 6)
	v.mouse_filter = Control.MOUSE_FILTER_IGNORE
	p.add_child(v)
	var head := HBoxContainer.new()
	head.add_theme_constant_override("separation", 14)
	head.mouse_filter = Control.MOUSE_FILTER_IGNORE
	head.add_child(Style.icon_rect(Style.ui_tex("cross_jerusalem"), 28))
	var t := Style.title("GRAND CAMPAIGN", 34, Style.GOLD_BRIGHT)
	t.add_theme_font_override("font", Style.font_for(&"title_black", &""))
	head.add_child(t)
	head.add_child(Style.icon_rect(Style.ui_tex("star8"), 28))
	v.add_child(head)
	var d := Style.label("March across the Levant in 1187: hold castles and cities, raise hosts and fight every battle on the field.", 17, Style.TEXT_DIM, &"italic")
	d.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	d.add_theme_constant_override("line_spacing", -5)
	d.custom_minimum_size = Vector2(480, 0)
	v.add_child(d)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 10)
	if saves:
		var cont := Style.button("Continue", _campaign_continue, 20)
		Style.make_primary(cont, &"")
		cont.custom_minimum_size = Vector2(170, 48)
		row.add_child(cont)
	var nw := Style.button("New Campaign", _campaign_new, 20)
	nw.custom_minimum_size = Vector2(190 if saves else 240, 48)
	if not saves:
		Style.make_primary(nw, &"")
	row.add_child(nw)
	if saves:
		var ld := Style.button("Load", _campaign_load, 20)
		ld.custom_minimum_size = Vector2(110, 48)
		row.add_child(ld)
	v.add_child(row)
	return p


func _menu_button(text: String, cb: Callable, tip: String) -> Control:
	var holder := Control.new()
	holder.custom_minimum_size = Vector2(520, 62)
	holder.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var mark := Style.label("✠", 22, Style.GOLD, &"symbols")
	mark.position = Vector2(0, 16)
	mark.modulate.a = 0.0
	holder.add_child(mark)
	var b := Button.new()
	b.theme_type_variation = "MenuButtonBig"
	b.text = text.to_upper()
	b.alignment = HORIZONTAL_ALIGNMENT_LEFT
	b.focus_mode = Control.FOCUS_NONE
	b.position = Vector2(14, 0)
	b.size = Vector2(480, 62)
	if cb.is_valid():
		b.pressed.connect(cb)
	else:
		b.disabled = true
		b.add_theme_color_override("font_disabled_color", Color(0.62, 0.56, 0.46, 0.55))
		var soon := Style.label("SOON", 13, Style.GOLD, &"title_bold")
		soon.position = Vector2(420, 22)
		holder.add_child(soon)
	if tip != "":
		b.tooltip_text = tip
	holder.add_child(b)
	b.mouse_entered.connect(func() -> void:
		if b.disabled:
			return
		var tw := b.create_tween().set_parallel()
		tw.tween_property(b, "position:x", 34.0, 0.16).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
		tw.tween_property(mark, "modulate:a", 1.0, 0.16))
	b.mouse_exited.connect(func() -> void:
		var tw := b.create_tween().set_parallel()
		tw.tween_property(b, "position:x", 14.0, 0.2).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
		tw.tween_property(mark, "modulate:a", 0.0, 0.2))
	return holder


# =============================================================================
# Pages (right side)
# =============================================================================
func _show_page(c: Control, name_: String, animate := true) -> void:
	_close_page(false, false)
	_page = c
	_page_name = name_
	var holder := Control.new()
	holder.set_anchors_preset(Control.PRESET_FULL_RECT)
	holder.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(holder)
	if _cover:
		move_child(_cover, -1)
	holder.add_child(c)
	c.set_anchors_preset(Control.PRESET_CENTER_RIGHT)
	c.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	c.grow_vertical = Control.GROW_DIRECTION_BOTH
	c.offset_right = -80
	c.offset_left = -80 - c.custom_minimum_size.x
	c.offset_top = -c.custom_minimum_size.y * 0.5
	c.offset_bottom = c.custom_minimum_size.y * 0.5
	if not animate:
		return
	holder.modulate.a = 0.0
	holder.position.x = 60.0
	var tw := create_tween().set_parallel()
	tw.tween_property(holder, "modulate:a", 1.0, 0.25)
	tw.tween_property(holder, "position:x", 0.0, 0.3).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)


func _close_page(animate := true, reset_culture := true) -> void:
	if reset_culture:
		Style.use_culture(&"")
	if _page == null:
		return
	var holder := _page.get_parent() as Control
	_page = null
	_page_name = ""
	if not animate:
		holder.queue_free()
		return
	var tw := create_tween().set_parallel()
	tw.tween_property(holder, "modulate:a", 0.0, 0.18)
	tw.tween_property(holder, "position:x", 40.0, 0.18)
	tw.chain().tween_callback(holder.queue_free)


func _open_settings() -> void:
	_close_page(false)
	var p := SettingsPanel.new()
	p.custom_minimum_size = Vector2(1000, 860)
	p.closed.connect(func() -> void: _close_page())
	_show_page(p, "settings")


## Unit Roster overlay (ui/roster.gd, units module); restores the page's culture on close.
func _open_roster(cul: StringName = &"crusader") -> void:
	var r: Control = load("res://ui/roster.gd").new()
	r.culture = cul
	r.start_unit = StringName(Game.arg("ui-unit", ""))
	add_child(r)


func _quick_battle() -> void:
	var s := BattleSetup.quick_field(1.0)
	s.gore = bool(Settings.get_value("game", "gore"))
	s.seed = randi_range(1, 99999)
	Flow.start_battle(s)


# --- New Battle --------------------------------------------------------------
## The page wears the colours of the chosen cause; changing side rebuilds it in place.
func _open_new_battle(animate := true) -> void:
	_close_page(false)
	Style.use_culture(_side)
	var p := PanelContainer.new()
	p.theme = Style.theme(_side)
	p.add_theme_stylebox_override("panel", Style.panel_box(30, _side))
	p.custom_minimum_size = Vector2(1000, 940)
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 12)
	p.add_child(v)

	var head := HBoxContainer.new()
	head.add_theme_constant_override("separation", 14)
	var mk := Style.mark(_side)
	if mk:
		head.add_child(Style.icon_rect(mk, 40))
	head.add_child(Style.title("New Battle", 38))
	var fl := Style.flavour_label("army", 28 if _side == &"sultanate" else 26, Color(Style.GOLD, 0.8), _side)
	fl.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	head.add_child(fl)
	var sp := Control.new()
	sp.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	head.add_child(sp)
	_name_lbl = Style.label("", 24, Style.GOLD_BRIGHT, &"italic")
	_name_lbl.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	head.add_child(_name_lbl)
	v.add_child(head)
	v.add_child(_ornament())

	v.add_child(_section("Your cause"))
	var srow := HBoxContainer.new()
	srow.add_theme_constant_override("separation", 12)
	var sg := ButtonGroup.new()
	for sd: Array in SIDES:
		srow.add_child(_side_card(sd[0], sd[1], sg))
	v.add_child(srow)

	v.add_child(_section("Mode of war"))
	var mrow := HBoxContainer.new()
	mrow.add_theme_constant_override("separation", 12)
	var mg := ButtonGroup.new()
	for m: Array in MODES:
		var card := _card(Vector2(305, 148), mg, m[0] == _mode)
		var cv := _card_box(card)
		cv.add_child(Style.label(m[1], 23, Style.GOLD_BRIGHT, &"title_bold"))
		var d := Style.label(m[2], 17, Style.TEXT_DIM, &"italic")
		d.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		d.add_theme_constant_override("line_spacing", -5)
		cv.add_child(d)
		card.pressed.connect(func() -> void:
			_mode = m[0]
			_refresh_summary())
		mrow.add_child(card)
	v.add_child(mrow)

	v.add_child(_section("The field"))
	var grid := GridContainer.new()
	grid.columns = 4
	grid.add_theme_constant_override("h_separation", 16)
	grid.add_theme_constant_override("v_separation", 12)
	grid.add_child(_field("Land", _opt(BIOMES.map(func(x: Array) -> String: return x[1]), _biome, func(i: int) -> void:
		_biome = i
		_refresh_summary())))
	grid.add_child(_field("Map size", _opt(SIZES.map(func(x: Array) -> String: return x[1]), _size, func(i: int) -> void:
		_size = i
		_refresh_summary())))
	grid.add_child(_field("Difficulty", _opt(DIFFS, _diff, func(i: int) -> void:
		_diff = i
		_refresh_summary())))
	grid.add_child(_field("Time of day", _opt(TIMES.map(func(x: Array) -> String: return x[1]), _tod, func(i: int) -> void:
		_tod = i)))
	# army scale
	var sh := HBoxContainer.new()
	sh.add_theme_constant_override("separation", 10)
	var sl := HSlider.new()
	sl.min_value = 0.5
	sl.max_value = 2.0
	sl.step = 0.1
	sl.value = _scale
	sl.focus_mode = Control.FOCUS_NONE
	sl.custom_minimum_size = Vector2(150, 26)
	sl.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	var slv := Style.label("%.1f×" % _scale, 19, Style.GOLD_BRIGHT, &"roman_bold")
	sl.value_changed.connect(func(x: float) -> void:
		_scale = x
		slv.text = "%.1f×" % x
		_refresh_summary())
	sh.add_child(sl)
	sh.add_child(slv)
	grid.add_child(_field("Army scale", sh))
	# seed
	var seh := HBoxContainer.new()
	seh.add_theme_constant_override("separation", 6)
	_seed_edit = LineEdit.new()
	_seed_edit.text = str(_seed)
	_seed_edit.custom_minimum_size = Vector2(150, 40)
	_seed_edit.text_changed.connect(func(t: String) -> void:
		if t.is_valid_int():
			_seed = int(t))
	seh.add_child(_seed_edit)
	var dice := Style.button("⚄", func() -> void:
		_seed = randi_range(1, 99999)
		_seed_edit.text = str(_seed), 22)
	dice.add_theme_font_override("font", Style.font(&"symbols"))
	dice.tooltip_text = "Roll a new map"
	dice.custom_minimum_size = Vector2(48, 40)
	seh.add_child(dice)
	grid.add_child(_field("Map seed", seh))
	var gore := CheckButton.new()
	gore.text = "Blood & gore"
	gore.focus_mode = Control.FOCUS_NONE
	gore.button_pressed = _gore
	gore.toggled.connect(func(on: bool) -> void: _gore = on)
	grid.add_child(_field("Brutality", gore))
	grid.add_child(_field("Weather", _opt(WEATHERS.map(func(x: Array) -> String: return x[1]), _weather, func(i: int) -> void:
		_weather = i)))
	v.add_child(grid)

	var fill := Control.new()
	fill.size_flags_vertical = Control.SIZE_EXPAND_FILL
	v.add_child(fill)
	v.add_child(_ornament())
	var foot := HBoxContainer.new()
	foot.add_theme_constant_override("separation", 14)
	_summary = Style.label("", 19, Style.TEXT_DIM, &"italic")
	_summary.add_theme_constant_override("line_spacing", -5)
	_summary.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_summary.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	foot.add_child(_summary)
	var ros := Style.button("Roster", func() -> void: _open_roster(_side), 19)
	ros.tooltip_text = "Unit Roster: the regiments of both hosts"
	ros.custom_minimum_size = Vector2(130, 56)
	foot.add_child(ros)
	var back := Style.button("Back", func() -> void: _close_page(), 19)
	back.custom_minimum_size = Vector2(140, 56)
	foot.add_child(back)
	var go := Style.button("Begin Battle", _begin, 23)
	go.custom_minimum_size = Vector2(270, 56)
	Style.make_primary(go, _side)
	foot.add_child(go)
	v.add_child(foot)
	_refresh_summary()
	_show_page(p, "newbattle", animate)


## A side's card always wears its own culture: illuminated Gothic frame with a lancet niche,
## or inlaid brass and tile with a horseshoe arch, whatever side the page is themed for.
func _side_card(cul: StringName, desc: String, group: ButtonGroup) -> Button:
	var on := cul == _side
	var pc := Style.pal(cul)
	var b := Button.new()
	b.toggle_mode = true
	b.button_group = group
	b.focus_mode = Control.FOCUS_NONE
	b.custom_minimum_size = Vector2(464, 196)
	var fr := Style.ui_tex("frame_" + String(cul))
	for st in ["normal", "hover", "pressed", "hover_pressed"]:
		var bx := Style.OrnateBox.new()
		bx.frame = fr
		bx.frame_margin = 48.0
		bx.frame_scale = 0.5
		if fr == null:
			bx.bg = Color(pc.panel, 0.92)
			bx.border = pc.gold_dim
			bx.border_width = 1.0
		var sel: bool = st in ["pressed", "hover_pressed"]
		if not sel and st == "normal":
			bx.frame_modulate = Color(0.55, 0.55, 0.55)
		if sel:
			bx.glow = Color(pc.gold_bright, 0.55)
			bx.glow_size = 6.0
		elif st == "hover":
			bx.glow = Color(pc.gold, 0.3)
			bx.glow_size = 4.0
		bx.shadow = Color(0, 0, 0, 0.45)
		bx.shadow_size = 5.0
		b.add_theme_stylebox_override(st, bx)
	b.add_theme_stylebox_override("focus", StyleBoxEmpty.new())
	b.button_pressed = on
	var h := HBoxContainer.new()
	h.set_anchors_preset(Control.PRESET_FULL_RECT)
	h.offset_left = 30
	h.offset_right = -28
	h.offset_top = 24
	h.offset_bottom = -22
	h.add_theme_constant_override("separation", 14)
	h.mouse_filter = Control.MOUSE_FILTER_IGNORE
	if not on:
		h.modulate = Color(0.72, 0.72, 0.72)
	# niche (lancet window / horseshoe arch) holding the arms
	var niche := Control.new()
	niche.custom_minimum_size = Vector2(99, 132)
	niche.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	niche.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var nt := Style.ui_tex("niche_" + String(cul))
	if nt:
		var nr := TextureRect.new()
		nr.texture = nt
		nr.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		nr.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		nr.size = Vector2(99, 132)
		nr.mouse_filter = Control.MOUSE_FILTER_IGNORE
		niche.add_child(nr)
	var cr := Style.icon_rect(Style.crest(cul), 64)
	cr.size = Vector2(64, 64)
	cr.position = Vector2(17.5, 52)
	niche.add_child(cr)
	h.add_child(niche)
	var tv := VBoxContainer.new()
	tv.add_theme_constant_override("separation", 1)
	tv.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	tv.alignment = BoxContainer.ALIGNMENT_CENTER
	tv.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var crus := cul == &"crusader"
	var nm := Style.label(String(Defs.CULTURES[cul].name), 23 if crus else 22, pc.gold_bright, &"title_bold")
	nm.add_theme_font_override("font", Style.font_for(&"title_bold", cul))
	nm.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.8))
	nm.add_theme_constant_override("outline_size", 4)
	tv.add_child(nm)
	var fl := Style.flavour_label("realm", 22 if not crus else 19, Color(pc.gold, 0.9), cul)
	if fl is Label:
		(fl as Label).horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
		if not crus:
			(fl as Label).text_direction = Control.TEXT_DIRECTION_RTL
	tv.add_child(fl)
	var d := Style.label(desc, 16, pc.text_dim, &"italic")
	d.custom_minimum_size = Vector2(280, 0)
	d.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	d.add_theme_constant_override("line_spacing", -5)
	tv.add_child(d)
	h.add_child(tv)
	b.add_child(h)
	b.pressed.connect(func() -> void:
		if _side == cul:
			return
		_side = cul
		_open_new_battle.call_deferred(false))
	return b


func _section(t: String) -> Control:
	var h := HBoxContainer.new()
	h.add_theme_constant_override("separation", 8)
	h.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var mk := Style.mark()
	if mk:
		var r := Style.icon_rect(mk, 16)
		r.modulate = Color(1, 1, 1, 0.85)
		h.add_child(r)
	h.add_child(Style.label(t.to_upper(), 16, Style.GOLD, &"roman_bold"))
	return h


func _ornament() -> Control:
	return Style.divider(0.85)


func _card(sz: Vector2, group: ButtonGroup, on: bool) -> Button:
	var b := Button.new()
	b.toggle_mode = true
	b.button_group = group
	b.focus_mode = Control.FOCUS_NONE
	b.custom_minimum_size = sz
	var crus := Style.culture == &"crusader"
	var n := Style.OrnateBox.new()
	n.bg = Color(Style.INK, 0.82)
	n.border = Color(Style.GOLD_DIM, 0.85)
	n.border_width = 1.0
	var h := n.duplicate() as StyleBox
	h.set("bg", Color(Style.PANEL.lightened(0.06), 0.9))
	h.set("border", Style.GOLD)
	var p := Style.OrnateBox.new()
	p.bg = Color(Style.ACCENT.darkened(0.55), 0.95)
	p.border = Style.GOLD_BRIGHT
	p.border_width = 2.0
	p.inner = Color(Style.GOLD, 0.45)
	p.inner_inset = 4.0
	p.bevel = 0.05
	if Style.culture != &"":
		p.corner = Style.OrnateBox.Orn.CROSS if crus else Style.OrnateBox.Orn.STAR
		p.corner_color = Style.GOLD_BRIGHT
		p.corner_size = 4.0
		p.corner_inset = 4.0
	p.glow = Color(Style.GOLD, 0.3)
	p.glow_size = 4.0
	b.add_theme_stylebox_override("normal", n)
	b.add_theme_stylebox_override("hover", h)
	b.add_theme_stylebox_override("pressed", p)
	b.add_theme_stylebox_override("hover_pressed", p)
	b.add_theme_stylebox_override("focus", StyleBoxEmpty.new())
	b.button_pressed = on
	return b


func _card_box(card: Button) -> VBoxContainer:
	var v := VBoxContainer.new()
	v.set_anchors_preset(Control.PRESET_FULL_RECT)
	v.offset_left = 16
	v.offset_right = -14
	v.offset_top = 10
	v.offset_bottom = -8
	v.add_theme_constant_override("separation", 2)
	v.mouse_filter = Control.MOUSE_FILTER_IGNORE
	card.add_child(v)
	return v


func _field(t: String, c: Control) -> VBoxContainer:
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 4)
	v.custom_minimum_size = Vector2(223, 0)
	v.add_child(Style.label(t, 18, Style.TEXT_DIM, &"body_bold"))
	v.add_child(c)
	return v


func _opt(items: Array, sel: int, cb: Callable) -> OptionButton:
	var o := OptionButton.new()
	o.focus_mode = Control.FOCUS_NONE
	o.custom_minimum_size = Vector2(0, 40)
	for it in items:
		o.add_item(String(it))
	o.select(sel)
	o.item_selected.connect(cb)
	return o


func _battle_name() -> String:
	var b: StringName = BIOMES[_biome][0]
	return String((NAMES.get(_mode, {}) as Dictionary).get(b, "The Holy War"))


func _army_men(army: Array, scale: float) -> int:
	var n := 0
	for e: Dictionary in army:
		n += Defs.regiment_size(e.unit, scale) * int(e.count)
	return n


func _refresh_summary() -> void:
	if _name_lbl:
		_name_lbl.text = _battle_name()
	if _summary == null:
		return
	var s := _build_setup()
	var me := 0
	for i in s.sides.size():
		if s.sides[i].get("player", false):
			me = i
	var txt := ""
	match _mode:
		&"conquest":
			txt = "You begin with one keep, six workers and your general. Build, recruit, conquer."
		&"field":
			txt = "≈ %s men a side. Your host deploys facing the enemy." % _fmt_n(_army_men(s.sides[me].get("army", []), _scale))
		&"siege":
			txt = "≈ %s attackers with a siege train against ≈ %s defenders behind walls." % [
				_fmt_n(_army_men(s.sides[me].get("army", []), _scale)), _fmt_n(_army_men(s.sides[1 - me].get("army", []), _scale))]
	_summary.text = txt


static func _fmt_n(n: int) -> String:
	if n >= 1000:
		return "%d,%03d" % [n / 1000, n % 1000]
	return str(n)


func _army(table: Dictionary, cul: StringName) -> Array:
	var out: Array = []
	for e: Array in table.get(cul, []):
		if Defs.UNITS.has(e[0]):
			out.append({"unit": e[0], "count": e[1]})
	return out


func _build_setup() -> BattleSetup:
	var other: StringName = &"sultanate" if _side == &"crusader" else &"crusader"
	var s: BattleSetup
	match _mode:
		&"field":
			s = BattleSetup.quick_field(_scale)
			if _side == &"sultanate":
				s.sides[0]["player"] = false
				s.sides[0]["ai"] = true
				s.sides[1]["player"] = true
				s.sides[1]["ai"] = false
		&"siege":
			s = BattleSetup.new()
			s.mode = &"siege"
			s.victory = &"keep"
			s.sides = [
				{"culture": _side, "player": true, "ai": false, "siege_role": &"attacker", "army": _army(SIEGE_ATTACK, _side)},
				{"culture": other, "player": false, "ai": true, "siege_role": &"defender", "army": _army(SIEGE_DEFEND, other)},
			]
		_:
			s = BattleSetup.conquest()
			s.sides = [
				{"culture": _side, "player": true, "ai": false},
				{"culture": other, "player": false, "ai": true},
			]
	s.name = _battle_name()
	s.biome = BIOMES[_biome][0]
	s.map_size = SIZES[_size][0]
	s.difficulty = _diff
	s.army_scale = _scale
	s.time_of_day = TIMES[_tod][0]
	s.weather = WEATHERS[_weather][0]
	s.seed = _seed
	s.gore = _gore
	return s


func _begin() -> void:
	Settings.set_value("game", "gore", _gore)
	Settings.save()
	Flow.start_battle(_build_setup())


# =============================================================================
# Input, tick, test hooks
# =============================================================================
func _input(e: InputEvent) -> void:
	if e is InputEventKey and e.pressed and not e.echo and e.keycode == KEY_ESCAPE and _page:
		get_viewport().set_input_as_handled()
		if _page is PanelContainer and _page.has_signal("closed"):
			_page.call("close")
		else:
			_close_page()


func _process(delta: float) -> void:
	_clock += delta
	_update_cam(delta)
	_poll_loads()
	if Game.args.has("ui-autostart") and not _auto_done and _clock > 1.0:
		_auto_done = true
		var mode := Game.arg("ui-autostart")
		if mode in ["conquest", "field", "siege"]:
			_mode = StringName(mode)
			_side = StringName(Game.arg("ui-side", "crusader"))
			if Game.args.has("seed"):
				_seed = int(Game.arg("seed"))
			print("UI_AUTOSTART %s as %s" % [mode, _side])
			Flow.start_battle(_build_setup())
		else:
			print("UI_AUTOSTART quick battle")
			_quick_battle()
	if Game.args.has("ui-shot") and not _shot_done and _clock > float(Game.arg("ui-shot-at", "2.5")):
		_shot_done = true
		_run_shot()


func _run_shot() -> void:
	var page := Game.arg("ui-page", "main")
	var wait := 0.2
	match page:
		"newbattle":
			_side = StringName(Game.arg("ui-side", "crusader"))
			_open_new_battle()
			wait = 0.8
		"settings":
			_open_settings()
			var tab := int(Game.arg("ui-tab", "0"))
			if tab > 0 and _page:
				var tabs: Array = _page.get("_tabs")
				if tab < tabs.size():
					(tabs[tab] as Button).button_pressed = true
					_page.call("_show_page", tab)
			wait = 0.8
		"loading":
			_side = StringName(Game.arg("ui-side", "crusader"))
			_mode = &"field"
			var bi := Game.arg("ui-biome", "levant")
			for i in BIOMES.size():
				if String(BIOMES[i][0]) == bi:
					_biome = i
			var s := _build_setup()
			Loading.show_for(s)
			await get_tree().process_frame
			Game.loading_progress.emit("Mustering the hosts", 0.62)
			wait = 1.6
		"end":
			_dummy_end()
			wait = 2.4
		"roster":
			_open_roster(StringName(Game.arg("ui-side", "crusader")))
			wait = float(Game.arg("ui-wait", "3.5"))
		"pause":
			_dummy_factions()
			var pm: Control = load("res://ui/pause_menu.gd").new()
			add_child(pm)
			wait = 0.8
	await get_tree().create_timer(wait).timeout
	var path := Game.arg("ui-shot")
	if DisplayServer.get_name() == "headless":
		print("UI_SHOT skipped (headless) page=", page)
		get_tree().quit(0)
		return
	await RenderingServer.frame_post_draw
	var img := get_viewport().get_texture().get_image()
	if img:
		img.save_png(path)
		print("UI_SHOT ", path)
	else:
		print("UI_SHOT failed (no image) ", path)
	get_tree().quit(0)


## Stand-in factions for the page shots (the player's side from --ui-side).
func _dummy_factions() -> void:
	if not Game.factions.is_empty():
		return
	var me := 1 if Game.arg("ui-side", "crusader") == "sultanate" else 0
	var cul := [&"crusader", &"sultanate"]
	for i in 2:
		var f := Faction.new()
		f.id = i
		f.culture = cul[i]
		f.name = Defs.CULTURES[cul[i]].name
		f.color = Defs.culture_color(cul[i])
		f.is_player = i == me
		f.stats = {"kills": [1843, 1210][i], "losses": [1210, 1843][i], "gathered": [12450.0, 9800.0][i], "buildings_lost": [2, 9][i]}
		f.user["ui.dummy_alive"] = [1290, 357][i]
		Game.factions.append(f)


func _dummy_end() -> void:
	var regs: Array = []
	if Game.factions.is_empty():
		_dummy_factions()
		var names := [["Templar Knights", 0, 312, 16], ["Frankish Archers", 0, 254, 30], ["Mamluk Cavalry", 1, 201, 16],
			["Dane-Axe Men", 0, 188, 30], ["Turkoman Horse Archers", 1, 140, 20]]
		for n: Array in names:
			var r := Regiment.new()
			r.name = n[0]
			r.faction = n[1]
			r.kills = n[2]
			r.initial_size = n[3]
			for k in int(n[3] * 0.6):
				var s := Soldier.new()
				r.soldiers.append(s)
			regs.append(r)
	if Game.setup == null:
		Game.setup = BattleSetup.quick_field(1.0)
		Game.setup.name = "The Horns of Hattin"
	Game.time = 1934.0
	var me := Game.player_id()
	var win := me if Game.arg("ui-result", "victory") != "defeat" else 1 - me
	var e := EndScreen.new()
	e.regiments_override = regs
	add_child(e)
	e.setup(win)
