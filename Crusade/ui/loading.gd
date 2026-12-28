extends CanvasLayer
## Loading screen shown while Battle.tscn builds the world. Lives under the root window
## (survives change_scene), follows Game.loading_progress, fades out once the battle is
## ready and frees itself. Usage: preload("res://ui/loading.gd").show_for(setup)

const Style = preload("res://ui/style.gd")
const Settings = preload("res://ui/settings.gd")

const TIPS := [
	"On 4 July 1187 Saladin destroyed the field army of the Kingdom of Jerusalem at the Horns of Hattin, above the Sea of Galilee.",
	"The Frankish host left the springs of Sephoria to march across a waterless plateau in high summer. By Hattin, thirst had broken men and horses alike.",
	"Saladin's men fired the dry scrub upwind of the crusader camp. Smoke and thirst tormented the Franks through the night before the battle.",
	"King Guy of Lusignan was taken at Hattin. Saladin handed him a cup of iced water, a sign that the king's life was safe.",
	"Raynald of Châtillon, lord of Kerak, had raided caravans in time of truce. After Hattin, Saladin killed him with his own hand.",
	"The Bishop of Acre carried the relic of the True Cross into battle at Hattin. It was captured and never recovered by the Franks.",
	"After Hattin, Saladin ordered the captured Templars and Hospitallers put to death: he judged the military orders the kingdom's most dangerous men.",
	"Mamluks were slave-soldiers, bought as boys and trained for years in horsemanship, archery and the lance, bound to their master by loyalty.",
	"Turkic horse archers shot from the saddle at the gallop and wheeled away before heavy cavalry could close. A feigned flight could draw knights into a trap.",
	"Balian of Ibelin defended Jerusalem in September 1187, knighting burghers' sons to man the walls. The city surrendered to Saladin on 2 October.",
	"Conrad of Montferrat reached Tyre days after Hattin and held it against Saladin, giving the Third Crusade its foothold on the coast.",
	"At the Springs of Cresson on 1 May 1187, some 140 knights charged an Ayyubid force many times their number. The Master of the Hospital fell; the Templar master Gerard de Ridefort escaped.",
	"Count Raymond III of Tripoli broke out of the encirclement at Hattin. Many in the kingdom blamed him for the disaster.",
	"Frankish infantry marched in close order around the knights, shielding their precious horses from Turkish arrows until the moment of the charge.",
	"A military manual written for Saladin around 1187 by al-Tarsusi describes trebuchets, incendiaries and the craft of siege warfare.",
	"An Ayyubid army was a coalition: each emir brought his own askar of cavalry, with the sultan's halqa guard at its heart.",
]
const MODE_NAMES := {&"conquest": "Conquest", &"field": "Field Battle", &"siege": "Siege"}
const BIOME_NAMES := {&"levant": "Levant Hills", &"desert": "Desert", &"river": "Jordan River", &"coast": "Coast"}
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
	_tip_i = randi() % TIPS.size()
	_show_tip(false)


func _player_culture() -> StringName:
	if setup:
		for side: Dictionary in setup.sides:
			if side.get("player", false):
				return side.get("culture", &"crusader")
	return &"crusader"


func _build() -> void:
	_root = Control.new()
	_root.set_anchors_preset(Control.PRESET_FULL_RECT)
	_root.theme = Style.theme()
	_root.mouse_filter = Control.MOUSE_FILTER_STOP
	add_child(_root)

	var black := ColorRect.new()
	black.color = Color(0.02, 0.015, 0.012)
	black.set_anchors_preset(Control.PRESET_FULL_RECT)
	_root.add_child(black)

	var art: Texture2D = null
	var choices: Array[Texture2D] = []
	for i in range(1, 4):
		var t := Style.ui_tex("loading_%d" % i)
		if t:
			choices.append(t)
	if not choices.is_empty():
		art = choices[randi() % choices.size()]
	_bg = TextureRect.new()
	_bg.set_anchors_preset(Control.PRESET_FULL_RECT)
	_bg.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_bg.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
	_bg.mouse_filter = Control.MOUSE_FILTER_IGNORE
	if art:
		_bg.texture = art
	else:
		_bg.texture = _radial(Color(0.24, 0.12, 0.06), Color(0.03, 0.02, 0.015), Vector2(0.62, 0.38))
	_root.add_child(_bg)
	_bg.pivot_offset = Vector2(960, 540)

	if art == null:
		var crest := Style.icon_rect(Style.crest(_player_culture()), 460)
		crest.position = Vector2(1920 - 720, 150)
		crest.size = Vector2(460, 460)
		crest.modulate = Color(1, 1, 1, 0.10)
		_root.add_child(crest)

	# bottom shade so text reads over any art
	var shade := TextureRect.new()
	shade.set_anchors_preset(Control.PRESET_FULL_RECT)
	shade.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	shade.stretch_mode = TextureRect.STRETCH_SCALE
	shade.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var g := Gradient.new()
	g.set_color(0, Color(0, 0, 0, 0.0))
	g.set_color(1, Color(0, 0, 0, 0.92))
	g.add_point(0.55, Color(0, 0, 0, 0.15))
	var gt := GradientTexture2D.new()
	gt.gradient = g
	gt.fill_from = Vector2(0.5, 0.0)
	gt.fill_to = Vector2(0.5, 1.0)
	gt.width = 8
	gt.height = 256
	shade.texture = gt
	_root.add_child(shade)

	var frame := Panel.new()
	frame.set_anchors_preset(Control.PRESET_FULL_RECT)
	frame.offset_left = 26
	frame.offset_top = 26
	frame.offset_right = -26
	frame.offset_bottom = -26
	frame.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var fs := Style.flat(Color(0, 0, 0, 0), Color(Style.GOLD, 0.30), 2, 0)
	fs.draw_center = false
	frame.add_theme_stylebox_override("panel", fs)
	_root.add_child(frame)

	var box := VBoxContainer.new()
	box.set_anchors_preset(Control.PRESET_BOTTOM_WIDE)
	box.offset_left = 120
	box.offset_right = -120
	box.offset_bottom = -70
	box.offset_top = -420
	box.grow_vertical = Control.GROW_DIRECTION_BEGIN
	box.alignment = BoxContainer.ALIGNMENT_END
	box.add_theme_constant_override("separation", 10)
	_root.add_child(box)

	var name_txt := setup.name if setup else "The Last Crusade"
	var title := Style.title(name_txt.to_upper(), 58)
	box.add_child(title)
	box.add_child(Style.label(_subtitle(), 21, Style.TEXT_DIM, &"title"))

	var orn := HBoxContainer.new()
	orn.add_theme_constant_override("separation", 10)
	var l1 := ColorRect.new()
	l1.color = Color(Style.GOLD, 0.7)
	l1.custom_minimum_size = Vector2(160, 2)
	l1.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	orn.add_child(l1)
	orn.add_child(Style.label("✠", 18, Style.GOLD, &"symbols"))
	var l2 := l1.duplicate()
	orn.add_child(l2)
	box.add_child(orn)

	_tip_box = VBoxContainer.new()
	_tip_box.add_theme_constant_override("separation", 4)
	_tip_box.add_child(Style.label("FROM THE CHRONICLES", 15, Style.GOLD, &"title_bold"))
	_tip = Style.label("", 23, Style.TEXT, &"italic")
	_tip.add_theme_constant_override("line_spacing", -6)
	_tip.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_tip.custom_minimum_size = Vector2(1000, 0)
	_tip.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	_tip_box.add_child(_tip)
	_tip_box.visible = bool(Settings.get_value("game", "tips"))
	box.add_child(_tip_box)

	var sp := Control.new()
	sp.custom_minimum_size = Vector2(0, 18)
	box.add_child(sp)

	var row := HBoxContainer.new()
	_stage = Style.label("Preparing the march", 19, Style.TEXT_DIM, &"title")
	_stage.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(_stage)
	_pct = Style.label("0%", 19, Style.GOLD_BRIGHT, &"title_bold")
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
	var txt: String = TIPS[_tip_i % TIPS.size()]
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
