extends CanvasLayer
## Loading screen shown while Battle.tscn builds the world. Lives under the root window
## (survives change_scene), follows Game.loading_progress, fades out once the battle is
## ready and frees itself. Usage: preload("res://ui/loading.gd").show_for(setup)

const Style = preload("res://ui/style.gd")
const Settings = preload("res://ui/settings.gd")

## Chronicle lines, tagged by whose story they tell: c (Frankish), s (Ayyubid), b (both).
## The player's own side is told first.
const TIPS := [
	["On 4 July 1187 Saladin destroyed the field army of the Kingdom of Jerusalem at the Horns of Hattin, above the Sea of Galilee.", "b"],
	["The Frankish host left the springs of Sephoria to march across a waterless plateau in high summer. By Hattin, thirst had broken men and horses alike.", "c"],
	["Saladin's men fired the dry scrub upwind of the crusader camp. Smoke and thirst tormented the Franks through the night before the battle.", "s"],
	["King Guy of Lusignan was taken at Hattin. Saladin handed him a cup of iced water, a sign that the king's life was safe.", "b"],
	["Raynald of Châtillon, lord of Kerak, had raided caravans in time of truce. After Hattin, Saladin killed him with his own hand.", "b"],
	["The Bishop of Acre carried the relic of the True Cross into battle at Hattin. It was captured and never recovered by the Franks.", "c"],
	["After Hattin, Saladin ordered the captured Templars and Hospitallers put to death: he judged the military orders the kingdom's most dangerous men.", "c"],
	["Mamluks were slave-soldiers, bought as boys and trained for years in horsemanship, archery and the lance, bound to their master by loyalty.", "s"],
	["Turkic horse archers shot from the saddle at the gallop and wheeled away before heavy cavalry could close. A feigned flight could draw knights into a trap.", "s"],
	["Balian of Ibelin defended Jerusalem in September 1187, knighting burghers' sons to man the walls. The city surrendered to Saladin on 2 October.", "c"],
	["Conrad of Montferrat reached Tyre days after Hattin and held it against Saladin, giving the Third Crusade its foothold on the coast.", "c"],
	["At the Springs of Cresson on 1 May 1187, some 140 knights charged an Ayyubid force many times their number. The Master of the Hospital fell; the Templar master Gerard de Ridefort escaped.", "c"],
	["Count Raymond III of Tripoli broke out of the encirclement at Hattin. Many in the kingdom blamed him for the disaster.", "c"],
	["Frankish infantry marched in close order around the knights, shielding their precious horses from Turkish arrows until the moment of the charge.", "c"],
	["A military manual written for Saladin around 1187 by al-Tarsusi describes trebuchets, incendiaries and the craft of siege warfare.", "s"],
	["An Ayyubid army was a coalition: each emir brought his own askar of cavalry, with the sultan's halqa guard at its heart.", "s"],
	["Saladin, al-Malik al-Nasir, had joined Egypt and Syria under the house of Ayyub before he turned his whole strength on the Frankish kingdom.", "s"],
	["Days before Hattin, Saladin's army took the town of Tiberias on the Sea of Galilee, to draw the Frankish host out to relieve its citadel.", "s"],
	["Saladin entered Jerusalem on 2 October 1187. Many of its Frankish inhabitants were allowed to ransom themselves and go.", "s"],
]
## Biome-specific field notes, shown first when the battle is fought there.
const BIOME_TIPS := {
	&"marsh": "Mud and standing water slow men, exhaust them faster, and drag down horses and siege engines. Fight on the causeways.",
}
const MODE_NAMES := {&"conquest": "Conquest", &"field": "Field Battle", &"siege": "Siege"}
const BIOME_NAMES := {&"levant": "Levant Hills", &"desert": "Desert", &"river": "Jordan River", &"coast": "Coast",
	&"marsh": "Hula Marshes"}
const DIFF_NAMES := ["Easy", "Normal", "Hard", "Brutal"]

var setup: BattleSetup
var _root: Control
var _bg: TextureRect
var _bar: ProgressBar
var _shine: ColorRect
var _stage: Label
var _pct: Label
var _tip: Label
var _tip_box: Control
var _target := 0.0
var _shown := 0.0
var _tip_i := 0
var _tips: Array[String] = []
var _tip_t := 0.0
var _age := 0.0
var _done := false
var _closing := false


static func show_for(s: BattleSetup) -> void:
	var tree := Engine.get_main_loop() as SceneTree
	if tree == null:
		return
	var script: GDScript = load("res://ui/loading.gd")
	var l: CanvasLayer = script.new()
	l.set("setup", s)
	l.name = "LoadingScreen"
	tree.root.add_child(l)


func _ready() -> void:
	layer = 100
	process_mode = Node.PROCESS_MODE_ALWAYS
	_build()
	Game.loading_progress.connect(_on_progress)
	Game.battle_started.connect(_on_started)
	_tips = _ordered_tips()
	_tip_i = 0
	_show_tip(false)


func _ordered_tips() -> Array[String]:
	var cul := _player_culture()
	var own: Array[String] = []
	var other: Array[String] = []
	var tag := "s" if cul == &"sultanate" else "c"
	for t: Array in TIPS:
		if t[1] == tag or t[1] == "b":
			own.append(t[0])
		else:
			other.append(t[0])
	own.shuffle()
	other.shuffle()
	var out: Array[String] = []
	if setup and BIOME_TIPS.has(setup.biome):
		out.append(BIOME_TIPS[setup.biome])
	out.append_array(own)
	out.append_array(other)
	return out


func _player_culture() -> StringName:
	if setup:
		for side: Dictionary in setup.sides:
			if side.get("player", false):
				return side.get("culture", &"crusader")
	return &"crusader"


func _build() -> void:
	var cul := _player_culture()
	Style.use_culture(cul)
	var islamic := cul == &"sultanate"
	_root = Control.new()
	_root.set_anchors_preset(Control.PRESET_FULL_RECT)
	_root.theme = Style.theme()
	_root.mouse_filter = Control.MOUSE_FILTER_STOP
	add_child(_root)

	var black := ColorRect.new()
	black.color = Color(0.02, 0.015, 0.012) if not islamic else Color(0.01, 0.015, 0.03)
	black.set_anchors_preset(Control.PRESET_FULL_RECT)
	_root.add_child(black)

	var art: Texture2D = null
	var choices := Style.loading_art(cul)
	if not choices.is_empty():
		art = choices[randi() % choices.size()]
	# the art sits inside the page frame, on a dark mat (the slow push-in stays clipped)
	var mat := Control.new()
	mat.set_anchors_preset(Control.PRESET_FULL_RECT)
	mat.offset_left = 30
	mat.offset_top = 30
	mat.offset_right = -30
	mat.offset_bottom = -30
	mat.clip_contents = true
	mat.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_root.add_child(mat)
	_bg = TextureRect.new()
	_bg.set_anchors_preset(Control.PRESET_FULL_RECT)
	_bg.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_bg.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
	_bg.mouse_filter = Control.MOUSE_FILTER_IGNORE
	if art:
		_bg.texture = art
	else:
		_bg.texture = _radial(Color(0.24, 0.12, 0.06), Color(0.03, 0.02, 0.015), Vector2(0.62, 0.38))
	mat.add_child(_bg)
	_bg.resized.connect(func() -> void: _bg.pivot_offset = _bg.size * 0.5)

	if art == null:
		var crest := Style.icon_rect(Style.crest(cul), 460)
		crest.position = Vector2(1920 - 720, 150)
		crest.size = Vector2(460, 460)
		crest.modulate = Color(1, 1, 1, 0.10)
		_root.add_child(crest)

	# bottom shade so text reads over any art, and a darker left side under the text column
	var shade := TextureRect.new()
	shade.set_anchors_preset(Control.PRESET_FULL_RECT)
	shade.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	shade.stretch_mode = TextureRect.STRETCH_SCALE
	shade.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var g := Gradient.new()
	g.set_color(0, Color(0, 0, 0, 0.0))
	g.set_color(1, Color(0, 0, 0, 0.94))
	g.add_point(0.50, Color(0, 0, 0, 0.18))
	var gt := GradientTexture2D.new()
	gt.gradient = g
	gt.fill_from = Vector2(0.5, 0.0)
	gt.fill_to = Vector2(0.5, 1.0)
	gt.width = 8
	gt.height = 256
	shade.texture = gt
	_root.add_child(shade)

	# the page border: illuminated Gothic frame / inlaid brass frame (centre left open)
	var frame := Panel.new()
	frame.set_anchors_preset(Control.PRESET_FULL_RECT)
	frame.offset_left = 22
	frame.offset_top = 22
	frame.offset_right = -22
	frame.offset_bottom = -22
	frame.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var fb := Style.panel_box(0.0)
	if fb.get("frame") != null:
		fb.set("frame_center", false)
		fb.set("shadow_size", 0.0)
		frame.add_theme_stylebox_override("panel", fb)
	else:
		var fs := Style.flat(Color(0, 0, 0, 0), Color(Style.GOLD, 0.30), 2, 0)
		fs.draw_center = false
		frame.add_theme_stylebox_override("panel", fs)
	_root.add_child(frame)

	var box := VBoxContainer.new()
	box.set_anchors_preset(Control.PRESET_BOTTOM_WIDE)
	box.offset_left = 120
	box.offset_right = -120
	box.offset_bottom = -76
	box.offset_top = -460
	box.grow_vertical = Control.GROW_DIRECTION_BEGIN
	box.alignment = BoxContainer.ALIGNMENT_END
	box.add_theme_constant_override("separation", 8)
	_root.add_child(box)

	# realm line: crest, then the realm in blackletter Latin / Kufic Arabic and the year
	var realm := HBoxContainer.new()
	realm.add_theme_constant_override("separation", 16)
	realm.add_child(Style.icon_rect(Style.crest(cul), 64))
	var rv := VBoxContainer.new()
	rv.add_theme_constant_override("separation", -6)
	rv.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	rv.add_child(Style.flavour_label("realm", 34 if islamic else 30))
	var realm_name := String(Defs.CULTURES.get(cul, {}).get("name", "")).to_upper()
	var yr := Style.label(realm_name + "   ·   " + ("1187  ·  " if islamic else Style.flavour("year").to_upper()), 17, Style.TEXT_DIM, &"title")
	if islamic:
		var yh := HBoxContainer.new()
		yh.add_theme_constant_override("separation", 4)
		yh.add_child(yr)
		yh.add_child(Style.arabic(Style.flavour("year"), 20, Style.TEXT_DIM, &"naskh"))
		rv.add_child(yh)
	else:
		rv.add_child(yr)
	realm.add_child(rv)
	box.add_child(realm)

	var name_txt := setup.name if setup else "The Last Crusade"
	var title := Style.title(name_txt if cul == &"crusader" else name_txt.to_upper(), 62)
	box.add_child(title)
	box.add_child(Style.label(_subtitle(), 21, Style.TEXT_DIM, &"title"))

	var orn := Style.divider(0.9)
	orn.custom_minimum_size = Vector2(620, 24)
	orn.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	box.add_child(orn)

	_tip_box = VBoxContainer.new()
	_tip_box.add_theme_constant_override("separation", 2)
	var th := HBoxContainer.new()
	th.add_theme_constant_override("separation", 12)
	th.add_child(Style.label("FROM THE CHRONICLES", 15, Style.GOLD, &"roman_bold"))
	var ch := Style.flavour_label("chronicle", 20 if islamic else 19, Color(Style.GOLD, 0.85))
	ch.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	th.add_child(ch)
	_tip_box.add_child(th)
	_tip = Style.label("", 23, Style.TEXT, &"italic")
	_tip.add_theme_constant_override("line_spacing", -6)
	_tip.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.6))
	_tip.add_theme_constant_override("outline_size", 3)
	_tip.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_tip.custom_minimum_size = Vector2(1000, 0)
	_tip.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	_tip_box.add_child(_tip)
	_tip_box.visible = bool(Settings.get_value("game", "tips"))
	box.add_child(_tip_box)

	var sp := Control.new()
	sp.custom_minimum_size = Vector2(0, 14)
	box.add_child(sp)

	var row := HBoxContainer.new()
	_stage = Style.label("Preparing the march", 19, Style.TEXT_DIM, &"title")
	_stage.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(_stage)
	_pct = Style.label("0%", 19, Style.GOLD_BRIGHT, &"roman_bold")
	row.add_child(_pct)
	box.add_child(row)

	_bar = ProgressBar.new()
	_bar.show_percentage = false
	_bar.min_value = 0.0
	_bar.max_value = 1.0
	_bar.custom_minimum_size = Vector2(0, 10)
	_bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var fill := Style.flat(Style.GOLD, Style.GOLD_BRIGHT, 0, 2)
	fill.border_width_top = 1
	fill.border_color = Style.GOLD_BRIGHT
	_bar.add_theme_stylebox_override("fill", fill)
	var bgb := Style.flat(Color(Style.INK, 0.9), Color(Style.GOLD_DIM, 0.9), 1, 2)
	if cul != &"":
		bgb.border_width_bottom = 2
		bgb.border_color = Color(Style.ACCENT, 0.9)
	_bar.add_theme_stylebox_override("background", bgb)
	box.add_child(_bar)
	_bar.clip_contents = true
	_shine = ColorRect.new()
	_shine.color = Color(1, 0.95, 0.75, 0.0)
	_shine.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_shine.size = Vector2(90, 10)
	_bar.add_child(_shine)


func _subtitle() -> String:
	if setup == null:
		return ""
	var parts: Array[String] = []
	parts.append(MODE_NAMES.get(setup.mode, String(setup.mode).capitalize()))
	parts.append(BIOME_NAMES.get(setup.biome, String(setup.biome).capitalize()))
	parts.append("%d m" % int(setup.map_size))
	parts.append(DIFF_NAMES[clampi(setup.difficulty, 0, 3)])
	return "  ·  ".join(parts)


func _radial(inner: Color, outer: Color, center: Vector2) -> GradientTexture2D:
	var g := Gradient.new()
	g.set_color(0, inner)
	g.set_color(1, outer)
	var t := GradientTexture2D.new()
	t.gradient = g
	t.fill = GradientTexture2D.FILL_RADIAL
	t.fill_from = center
	t.fill_to = center + Vector2(0.75, 0.55)
	t.width = 512
	t.height = 288
	return t


func _show_tip(fade: bool) -> void:
	if _tip == null:
		return
	if _tips.is_empty():
		return
	var txt: String = _tips[_tip_i % _tips.size()]
	if not fade:
		_tip.text = txt
		return
	var tw := create_tween()
	tw.tween_property(_tip, "modulate:a", 0.0, 0.35)
	tw.tween_callback(func() -> void: _tip.text = txt)
	tw.tween_property(_tip, "modulate:a", 1.0, 0.45)


func _on_progress(stage: String, fraction: float) -> void:
	_target = maxf(_target, clampf(fraction, 0.0, 1.0))
	if stage != "" and _stage:
		_stage.text = stage + "…"
	if fraction >= 1.0:
		_finish()


func _on_started(_s: BattleSetup) -> void:
	_target = 1.0
	_finish()


func _finish() -> void:
	if _done:
		return
	_done = true
	if _stage:
		_stage.text = "To arms!"
	var tw := create_tween()
	tw.tween_interval(0.35)
	tw.tween_callback(_close)


func _close() -> void:
	if _closing:
		return
	_closing = true
	var tw := create_tween()
	tw.tween_property(_root, "modulate:a", 0.0, 0.6)
	tw.tween_callback(queue_free)


func _process(delta: float) -> void:
	_age += delta
	_shown = move_toward(_shown, _target, delta * maxf(0.4, (_target - _shown) * 4.0))
	if _bar:
		_bar.value = _shown
		_pct.text = "%d%%" % int(round(_shown * 100.0))
		var w := _bar.size.x * _shown
		var ph := fmod(_age * 0.6, 1.0)
		_shine.position = Vector2(w * ph - 45.0, 0)
		_shine.size = Vector2(90, _bar.size.y)
		_shine.color.a = 0.28 * sin(ph * PI) if w > 60.0 else 0.0
	if _bg:
		_bg.scale = Vector2.ONE * (1.0 + minf(_age, 30.0) * 0.003)
	_tip_t += delta
	if _tip_t > 8.0:
		_tip_t = 0.0
		_tip_i += 1
		_show_tip(true)
	if _age > 180.0 and not _closing:
		_close()
