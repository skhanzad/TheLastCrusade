extends Control
## Unit Roster (units round 4): every soldier of both hosts. A live 3D preview (idle and drill
## clips, drag to turn), weight class, role, stat bars against the class average, regiment, cost,
## where it is trained, the campaign levy, a historical note, strengths and weaknesses.
## Filters: culture (tabs), weight (light / medium / heavy) and role.
##
## Usage: var r = preload("res://ui/roster.gd").new(); r.culture = &"sultanate"; layer.add_child(r)
## Emits `closed` and frees itself. Esc (or F2) closes. In battle the game pauses while it is open.
## Opened from the main menu, the New Battle page, the pause menu and in battle with F2
## (ui/command.gd toggle_roster calls toggle()).
## Test hook: menu --ui-shot X.png --ui-page roster --ui-side crusader|sultanate [--ui-unit Knights]

signal closed

const Style = preload("res://ui/style.gd")
const Portraits = preload("res://ui/portraits.gd")
const FiefRules = preload("res://campaign/data/fief_rules.gd")

const PANEL_SIZE := Vector2(1800, 1036)
const PREVIEW_SIZE := Vector2(352, 488)
const CARD_SIZE := Vector2(352, 108)

const CLASS_ORDER := [&"hero", &"spear", &"infantry", &"missile", &"skirmisher", &"cavalry", &"horse_archer",
	&"camel", &"support", &"worker", &"siege"]
const CLASS_NAMES := {&"hero": "Leader", &"spear": "Spear", &"infantry": "Infantry", &"missile": "Missile",
	&"skirmisher": "Skirmisher", &"cavalry": "Cavalry", &"horse_archer": "Horse archer", &"camel": "Camel corps",
	&"support": "Support", &"worker": "Worker", &"siege": "Siege engine"}
const CLASS_GLYPHS := {&"hero": "♚", &"spear": "⛨", &"infantry": "⚔", &"missile": "➶", &"skirmisher": "➹",
	&"cavalry": "♞", &"horse_archer": "➶", &"camel": "♞", &"support": "✚", &"worker": "⚒", &"siege": "♜"}
const FILTER_CLASSES := [[&"", "All"], [&"infantry", "Foot"], [&"spear", "Spears"], [&"missile", "Missile"],
	[&"skirmisher", "Skirmish"], [&"cavalry", "Cavalry"], [&"horse_archer", "Horse archers"], [&"camel", "Camels"],
	[&"hero", "Leaders"], [&"support", "Support"], [&"siege", "Siege"]]
const WEIGHTS := [&"light", &"medium", &"heavy"]
const WEIGHT_NAMES := {&"light": "Light", &"medium": "Medium", &"heavy": "Heavy"}
const WEIGHT_COL := {&"light": Color(0.58, 0.80, 0.50), &"medium": Color(0.96, 0.72, 0.30), &"heavy": Color(0.90, 0.33, 0.24)}
const WEIGHT_PIPS := {&"light": "◆◇◇", &"medium": "◆◆◇", &"heavy": "◆◆◆"}

## [label, key, bar max, value format]. Bars clamp at max (siege engines and heroes overflow).
const STATS := [
	["Hit points", &"hp", 160.0, "%d"],
	["Armour", &"armor", 10.0, "%.1f"],
	["Melee attack", &"attack", 14.0, "%.0f"],
	["Melee defence", &"defense", 14.0, "%.0f"],
	["Charge", &"charge", 40.0, "%.0f"],
	["Speed (run)", &"speed", 12.0, "%.1f m/s"],
	["Discipline", &"morale", 1.6, "%d"],
	["Stamina", &"stamina", 1.5, "%d"],
]
const MISSILE_STATS := [
	["Range", &"m_range", 160.0, "%d m"],
	["Missile damage", &"m_damage", 20.0, "%.1f"],
	["Rate of fire", &"m_rate", 20.0, "%.1f /min"],
	["Accuracy", &"m_acc", 1.5, "%d"],
	["Ammunition", &"m_ammo", 40.0, "%d"],
]
const ACTION_CLIPS := {
	&"worker": [&"Work"], &"missile": [&"Shoot"], &"skirmisher": [&"Shoot"], &"spear": [&"Thrust", &"Brace", &"Thrust"],
	&"infantry": [&"Attack1", &"Attack2", &"Attack3", &"Block"], &"hero": [&"Attack1", &"Cheer", &"Attack3"],
	&"support": [&"Cheer"], &"cavalry": [&"RideAttack"], &"horse_archer": [&"RideShoot"], &"camel": [&"RideShoot"],
}
const LOOP_CLIPS := [&"Idle", &"Walk", &"Run", &"Ride", &"Guard", &"Brace", &"Work", &"Cheer", &"Push", &"Trot", &"Gallop"]

## Culture shown first (set before adding to the tree).
var culture: StringName = &""
## Select this unit first (when it belongs to the culture).
var start_unit: StringName = &""
## Pause the battle while open.
var pause_game := true
## The command node (ui/command.gd sets it before adding the roster on F2).
var cmd: Node

var _prev_culture: StringName = &""
var _prev_paused := false
var _weight: StringName = &""
var _class: StringName = &""
var _sel: StringName = &""
var _variant := 0
var _closing := false
var _open := false
var _born := 0                  ## ticks at _ready: the key press that opened the roster must not close it
var _headless := false

var _portraits: Node
var _thumbs := {}               ## portrait key -> [TextureRect]
var _panel: PanelContainer
var _grid: GridContainer
var _count: Label
var _scroll: ScrollContainer
var _info: VBoxContainer
var _lower: VBoxContainer
var _cards := {}                ## unit -> Button
var _avg := {}                  ## class -> {stat key -> average}

# --- live preview ------------------------------------------------------------
var _pv_box: Control
var _pv_vp: SubViewport
var _pv_svc: SubViewportContainer
var _pv_turn: Node3D
var _pv_node: Node3D
var _pv_cam: Camera3D
var _pv_label: Label
var _pv_var_row: HBoxContainer
var _pv_want := {}              ## pending load: {unit, model, mount, prop, paths}
var _pv_fit := 0                ## frames until the camera is fitted
var _pv_human_ap: AnimationPlayer
var _pv_mount_ap: AnimationPlayer
var _pv_idle: StringName = &"Idle"
var _pv_actions: Array = []
var _pv_next := 3.0
var _pv_act := 0
var _pv_t := 0.0
var _pv_yaw := 0.0
var _pv_drag := false
var _pv_manual := 0.0
var _pv_base := -0.5            ## turntable centre (riders show more flank)


func _ready() -> void:
	_headless = DisplayServer.get_name() == "headless"
	_born = Time.get_ticks_msec()
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	process_mode = Node.PROCESS_MODE_ALWAYS
	mouse_filter = Control.MOUSE_FILTER_STOP
	_prev_culture = Style.culture
	if culture == &"":
		culture = Style.player_culture()
	if culture != &"sultanate":
		culture = &"crusader"
	if pause_game and not Game.factions.is_empty():
		_prev_paused = Game.paused
		Game.paused = true
	_compute_averages()
	_portraits = Portraits.new()
	_portraits.name = "RosterPortraits"
	add_child(_portraits)
	_portraits.portrait_ready.connect(_on_portrait)
	var bd: ColorRect = load("res://ui/pause_menu.gd").make_backdrop(Color(0.03, 0.02, 0.015, 0.72), 2.6)
	add_child(bd)
	_build()
	modulate.a = 0.0
	create_tween().tween_property(self, "modulate:a", 1.0, 0.2)
	_sound(&"ui_click")


func close() -> void:
	if _closing:
		return
	_closing = true
	if pause_game and not Game.factions.is_empty():
		Game.paused = _prev_paused
	Style.use_culture(_prev_culture)
	closed.emit()
	var tw := create_tween()
	tw.tween_property(self, "modulate:a", 0.0, 0.14)
	tw.tween_callback(queue_free)


## ui/command.gd (F2) hooks: open() after it is added, toggle() on the next F2 (closes it).
func open() -> void:
	_open = true


func toggle() -> void:
	if _open:
		close()
	else:
		open()


func _input(e: InputEvent) -> void:
	if _closing or not is_visible_in_tree():
		return
	if e is InputEventKey:
		var k := e as InputEventKey
		if k.pressed and not k.echo:
			match k.keycode:
				KEY_ESCAPE, KEY_F2:
					if Time.get_ticks_msec() - _born > 150:
						close()
				KEY_UP, KEY_LEFT, KEY_W, KEY_A:
					_step(-1 if k.keycode in [KEY_LEFT, KEY_A] else -_grid.columns)
				KEY_DOWN, KEY_RIGHT, KEY_S, KEY_D:
					_step(1 if k.keycode in [KEY_RIGHT, KEY_D] else _grid.columns)
				KEY_TAB:
					_set_culture(&"sultanate" if culture == &"crusader" else &"crusader")
		get_viewport().set_input_as_handled()   # the battle camera stays put while the roster is open


# =============================================================================
# Data
# =============================================================================
func _units() -> Array:
	var out: Array = []
	for u: StringName in Defs.UNITS:
		var d: Dictionary = Defs.UNITS[u]
		var c: StringName = d.get("culture", &"")
		if c != culture and c != &"any":
			continue
		if _weight != &"" and d.get("weight", &"medium") != _weight:
			continue
		var cl: StringName = d.get("class", &"infantry")
		if _class != &"" and cl != _class and not (_class == &"infantry" and cl == &"worker"):
			continue
		out.append(u)
	out.sort_custom(func(a: StringName, b: StringName) -> bool:
		var da := Defs.unit(a)
		var db := Defs.unit(b)
		var ca := CLASS_ORDER.find(da.get("class", &"infantry"))
		var cb := CLASS_ORDER.find(db.get("class", &"infantry"))
		if ca != cb:
			return ca < cb
		var wa := WEIGHTS.find(da.get("weight", &"medium"))
		var wb := WEIGHTS.find(db.get("weight", &"medium"))
		if wa != wb:
			return wa > wb
		return String(da.get("name", a)) < String(db.get("name", b)))
	return out


func _stat(d: Dictionary, key: StringName) -> float:
	var m: Dictionary = d.get("missile", {})
	match key:
		&"speed":
			var run := float(d.get("run", d.get("speed", 1.3) * 2.4))
			if d.has("mount"):
				run = minf(run, float(Defs.MOUNTS.get(d.mount, {}).get("gallop", run)))
			return run
		&"morale":
			return float(d.get("morale", 1.0))
		&"stamina":
			return float(d.get("stamina", 1.0))
		&"m_range":
			return float(m.get("range", 0.0))
		&"m_damage":
			return float(m.get("damage", 0.0))
		&"m_rate":
			return 60.0 / maxf(float(m.get("reload", 1.0)), 0.1) if not m.is_empty() else 0.0
		&"m_acc":
			return 1.0 / maxf(float(m.get("accuracy", 1.0)), 0.2) if not m.is_empty() else 0.0
		&"m_ammo":
			return float(m.get("ammo", 0.0))
	return float(d.get(key, 0.0))


func _fmt(fmt: String, key: StringName, v: float) -> String:
	if key in [&"morale", &"stamina", &"m_acc"]:
		return fmt % roundi(v * 100.0)
	if fmt.begins_with("%d"):
		return fmt % roundi(v)
	return fmt % v


func _compute_averages() -> void:
	var sums := {}
	var counts := {}
	for u: StringName in Defs.UNITS:
		var d: Dictionary = Defs.UNITS[u]
		var cl: StringName = d.get("class", &"infantry")
		if not sums.has(cl):
			sums[cl] = {}
			counts[cl] = 0
		counts[cl] += 1
		for row: Array in STATS + MISSILE_STATS:
			sums[cl][row[1]] = float(sums[cl].get(row[1], 0.0)) + _stat(d, row[1])
	for cl: StringName in sums:
		_avg[cl] = {}
		for k: StringName in sums[cl]:
			_avg[cl][k] = float(sums[cl][k]) / maxf(float(counts[cl]), 1.0)


func _variants(d: Dictionary) -> Array:
	var out: Array = []
	if d.has("prop"):
		return out
	out.append(d.get("model", &"Spearman"))
	for m: StringName in d.get("models", []):
		if not out.has(m):
			out.append(m)
	return out


func _trained_at(u: StringName) -> String:
	var names: Array = []
	for b: StringName in Defs.unit(u).get("from", []):
		names.append(String(Defs.building(b).get("name", b)))
	return ", ".join(names)


func _campaign_line(u: StringName) -> String:
	var t: Dictionary = FiefRules.TROOPS.get(u, {})
	if t.is_empty():
		return ""
	var src: StringName = t.get("src", &"")
	var lvl := int(t.get("req", 0))
	var where := String(src).capitalize()
	var bd: Dictionary = FiefRules.BUILDINGS.get(src, {})
	if not bd.is_empty():
		var ns: Array = (bd.get("names", {}) as Dictionary).get(culture, [])
		if not ns.is_empty():
			where = String(ns[clampi(lvl - 1, 0, ns.size() - 1)])
	var s := "Tier %d levy" % int(t.get("tier", 1))
	if lvl > 0:
		s += "  ·  needs %s" % where
	else:
		s += "  ·  raised by any %s" % where.to_lower()
	var up: Array = t.get("up", [])
	if not up.is_empty():
		s += "  ·  veterans become %s" % String(Defs.unit(up[0]).get("name", up[0]))
	return s


# =============================================================================
# Build
# =============================================================================
func _build() -> void:
	Style.use_culture(culture)
	theme = Style.theme(culture)
	for c in get_children():
		if c != _portraits and not (c is ColorRect):
			c.queue_free()
	_cards.clear()
	_thumbs.clear()
	_pv_node = null
	_pv_want = {}
	var center := CenterContainer.new()
	center.set_anchors_preset(Control.PRESET_FULL_RECT)
	center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(center)
	_panel = PanelContainer.new()
	_panel.add_theme_stylebox_override("panel", Style.panel_box(28, culture))
	_panel.custom_minimum_size = PANEL_SIZE
	center.add_child(_panel)
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 10)
	_panel.add_child(v)
	v.add_child(_header())
	v.add_child(Style.divider(0.85, culture))
	v.add_child(_filters())

	var body := HBoxContainer.new()
	body.add_theme_constant_override("separation", 22)
	body.size_flags_vertical = Control.SIZE_EXPAND_FILL
	v.add_child(body)

	var list_box := PanelContainer.new()
	list_box.add_theme_stylebox_override("panel", Style.inset_box())
	list_box.custom_minimum_size = Vector2(CARD_SIZE.x * 2 + 40, 0)
	body.add_child(list_box)
	_scroll = ScrollContainer.new()
	_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	list_box.add_child(_scroll)
	_grid = GridContainer.new()
	_grid.columns = 2
	_grid.add_theme_constant_override("h_separation", 8)
	_grid.add_theme_constant_override("v_separation", 8)
	_scroll.add_child(_grid)

	var detail := VBoxContainer.new()
	detail.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	detail.add_theme_constant_override("separation", 12)
	body.add_child(detail)
	var top := HBoxContainer.new()
	top.add_theme_constant_override("separation", 22)
	detail.add_child(top)
	top.add_child(_build_preview())
	_info = VBoxContainer.new()
	_info.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_info.add_theme_constant_override("separation", 6)
	top.add_child(_info)
	_lower = VBoxContainer.new()
	_lower.add_theme_constant_override("separation", 10)
	detail.add_child(_lower)
	_fill_list()


func _header() -> Control:
	var h := HBoxContainer.new()
	h.add_theme_constant_override("separation", 14)
	var mk := Style.mark(culture)
	if mk:
		h.add_child(Style.icon_rect(mk, 40))
	var tt := Style.title("Unit Roster", 40)
	tt.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	h.add_child(tt)
	var fl := Style.flavour_label("army", 30 if culture == &"sultanate" else 28)
	fl.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	h.add_child(fl)
	var fill := Control.new()
	fill.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	h.add_child(fill)
	var group := ButtonGroup.new()
	for c: StringName in [&"crusader", &"sultanate"]:
		h.add_child(_culture_tab(c, group))
	var x := Style.button("✕", close, 22)
	x.add_theme_font_override("font", Style.font(&"symbols"))
	x.tooltip_text = "Close (Esc)"
	x.custom_minimum_size = Vector2(52, 52)
	x.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	h.add_child(x)
	return h


func _culture_tab(c: StringName, group: ButtonGroup) -> Button:
	var pc := Style.pal(c)
	var b := Button.new()
	b.toggle_mode = true
	b.button_group = group
	b.focus_mode = Control.FOCUS_NONE
	b.button_pressed = c == culture
	b.custom_minimum_size = Vector2(318, 60)
	b.tooltip_text = "Tab: switch host"
	for st in ["normal", "hover", "pressed", "hover_pressed"]:
		var bx := Style.OrnateBox.new()
		var on: bool = st in ["pressed", "hover_pressed"]
		bx.bg = Color(pc.panel.lightened(0.04), 0.95) if on else Color(pc.ink, 0.7)
		bx.border = pc.gold if on else Color(pc.gold_dim, 0.7)
		bx.border_width = 2.0 if on else 1.0
		bx.border_bottom = 2.0 if on else 0.0
		if on:
			bx.inner = Color(pc.accent, 0.5)
			bx.inner_inset = 3.0
			bx.glow = Color(pc.gold, 0.25)
			bx.glow_size = 4.0
		elif st == "hover":
			bx.bg = Color(pc.panel, 0.9)
			bx.border = pc.gold
		b.add_theme_stylebox_override(st, bx)
	b.add_theme_stylebox_override("focus", StyleBoxEmpty.new())
	var h := HBoxContainer.new()
	h.set_anchors_preset(Control.PRESET_FULL_RECT)
	h.offset_left = 12
	h.offset_right = -10
	h.add_theme_constant_override("separation", 10)
	h.mouse_filter = Control.MOUSE_FILTER_IGNORE
	if c != culture:
		h.modulate = Color(0.75, 0.75, 0.75)
	var cr := Style.icon_rect(Style.crest(c), 42)
	cr.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	h.add_child(cr)
	var nm := Style.label(String(Defs.CULTURES[c].name), 19, pc.gold_bright, &"title_bold")
	nm.add_theme_font_override("font", Style.font_for(&"title_bold", c))
	nm.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	h.add_child(nm)
	b.add_child(h)
	b.pressed.connect(_set_culture.bind(c))
	return b


func _filters() -> Control:
	var h := HBoxContainer.new()
	h.add_theme_constant_override("separation", 6)
	h.add_child(_section("Weight"))
	var wg := ButtonGroup.new()
	h.add_child(_chip("All", _weight == &"", wg, func() -> void: _set_filter(&"", _class)))
	for w: StringName in WEIGHTS:
		var chip := _chip(WEIGHT_PIPS[w] + "  " + WEIGHT_NAMES[w], _weight == w, wg, func() -> void: _set_filter(w, _class))
		chip.add_theme_color_override("font_color", WEIGHT_COL[w].lerp(Style.TEXT, 0.35))
		chip.add_theme_color_override("font_pressed_color", WEIGHT_COL[w].lightened(0.25))
		h.add_child(chip)
	var gap := Control.new()
	gap.custom_minimum_size = Vector2(18, 0)
	h.add_child(gap)
	h.add_child(_section("Role"))
	var cg := ButtonGroup.new()
	for fc: Array in FILTER_CLASSES:
		var cl: StringName = fc[0]
		var txt: String = fc[1] if cl == &"" else CLASS_GLYPHS[cl] + " " + fc[1]
		h.add_child(_chip(txt, _class == cl, cg, func() -> void: _set_filter(_weight, cl)))
	var fill := Control.new()
	fill.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	h.add_child(fill)
	_count = Style.label("", 17, Style.TEXT_DIM, &"italic")
	_count.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	h.add_child(_count)
	return h


func _section(t: String) -> Control:
	var l := Style.label(t.to_upper(), 15, Style.GOLD, &"roman_bold")
	l.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	var m := MarginContainer.new()
	m.add_theme_constant_override("margin_right", 4)
	m.add_child(l)
	return m


func _chip(text: String, on: bool, group: ButtonGroup, cb: Callable) -> Button:
	var b := Button.new()
	b.text = text
	b.toggle_mode = true
	b.button_group = group
	b.button_pressed = on
	b.focus_mode = Control.FOCUS_NONE
	b.add_theme_font_override("font", Style.font(&"body_bold"))
	b.add_theme_font_size_override("font_size", 16)
	b.custom_minimum_size = Vector2(0, 38)
	var n := Style.OrnateBox.new()
	n.bg = Color(Style.INK, 0.75)
	n.border = Color(Style.GOLD_DIM, 0.6)
	n.border_width = 1.0
	n.set_content_margin_all(8)
	n.content_margin_left = 12
	n.content_margin_right = 12
	var hv := n.duplicate() as StyleBox
	hv.set("border", Style.GOLD)
	hv.set("bg", Color(Style.PANEL.lightened(0.07), 0.9))
	var p := n.duplicate() as StyleBox
	p.set("bg", Color(Style.ACCENT.darkened(0.45), 0.95))
	p.set("border", Style.GOLD_BRIGHT)
	p.set("border_width", 1.5)
	p.set("glow", Color(Style.GOLD, 0.22))
	p.set("glow_size", 3.0)
	b.add_theme_stylebox_override("normal", n)
	b.add_theme_stylebox_override("hover", hv)
	b.add_theme_stylebox_override("pressed", p)
	b.add_theme_stylebox_override("hover_pressed", p)
	b.add_theme_stylebox_override("focus", StyleBoxEmpty.new())
	b.add_theme_color_override("font_color", Style.TEXT_DIM)
	b.add_theme_color_override("font_hover_color", Style.TEXT)
	b.add_theme_color_override("font_pressed_color", Style.GOLD_BRIGHT)
	b.add_theme_color_override("font_hover_pressed_color", Style.GOLD_BRIGHT)
	b.pressed.connect(cb)
	b.mouse_entered.connect(_sound.bind(&"ui_select"))
	return b


func _set_culture(c: StringName) -> void:
	if c == culture:
		return
	culture = c
	_sel = &""
	_sound(&"ui_click")
	_build.call_deferred()


func _set_filter(w: StringName, cl: StringName) -> void:
	_weight = w
	_class = cl
	_sound(&"ui_click")
	_fill_list()


# =============================================================================
# List
# =============================================================================
func _fill_list() -> void:
	for c in _grid.get_children():
		c.queue_free()
	_cards.clear()
	_thumbs.clear()
	var units := _units()
	_count.text = "%d regiment%s" % [units.size(), "" if units.size() == 1 else "s"]
	var group := ButtonGroup.new()
	for u: StringName in units:
		var card := _unit_card(u, group)
		_grid.add_child(card)
		_cards[u] = card
	var pick := _sel
	if not units.has(pick):
		pick = start_unit if units.has(start_unit) else (units[0] if not units.is_empty() else &"")
	if pick != &"":
		_select(pick, false)
	else:
		for c in _info.get_children():
			c.queue_free()
		for c in _lower.get_children():
			c.queue_free()
		_info.add_child(Style.label("No regiment of this kind serves this host.", 20, Style.TEXT_DIM, &"italic"))


func _unit_card(u: StringName, group: ButtonGroup) -> Button:
	var d := Defs.unit(u)
	var b := Button.new()
	b.toggle_mode = true
	b.button_group = group
	b.focus_mode = Control.FOCUS_NONE
	b.custom_minimum_size = CARD_SIZE
	var crus := culture == &"crusader"
	var n := Style.OrnateBox.new()
	n.bg = Color(Style.INK, 0.82)
	n.border = Color(Style.GOLD_DIM, 0.7)
	n.border_width = 1.0
	var hv := n.duplicate() as StyleBox
	hv.set("bg", Color(Style.PANEL.lightened(0.06), 0.92))
	hv.set("border", Style.GOLD)
	var p := Style.OrnateBox.new()
	p.bg = Color(Style.ACCENT.darkened(0.55), 0.96)
	p.border = Style.GOLD_BRIGHT
	p.border_width = 2.0
	p.inner = Color(Style.GOLD, 0.4)
	p.inner_inset = 4.0
	p.bevel = 0.05
	p.corner = Style.OrnateBox.Orn.CROSS if crus else Style.OrnateBox.Orn.STAR
	p.corner_color = Style.GOLD_BRIGHT
	p.corner_size = 4.0
	p.corner_inset = 4.0
	p.glow = Color(Style.GOLD, 0.3)
	p.glow_size = 4.0
	b.add_theme_stylebox_override("normal", n)
	b.add_theme_stylebox_override("hover", hv)
	b.add_theme_stylebox_override("pressed", p)
	b.add_theme_stylebox_override("hover_pressed", p)
	b.add_theme_stylebox_override("focus", StyleBoxEmpty.new())

	var h := HBoxContainer.new()
	h.set_anchors_preset(Control.PRESET_FULL_RECT)
	h.offset_left = 8
	h.offset_right = -10
	h.offset_top = 8
	h.offset_bottom = -8
	h.add_theme_constant_override("separation", 12)
	h.mouse_filter = Control.MOUSE_FILTER_IGNORE
	b.add_child(h)
	# portrait in a recessed frame
	var pf := PanelContainer.new()
	pf.add_theme_stylebox_override("panel", Style.inset_box())
	pf.custom_minimum_size = Vector2(82, 92)
	pf.mouse_filter = Control.MOUSE_FILTER_IGNORE
	h.add_child(pf)
	var tr := TextureRect.new()
	tr.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	tr.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
	tr.mouse_filter = Control.MOUSE_FILTER_IGNORE
	pf.add_child(tr)
	var glyph := Style.label(CLASS_GLYPHS.get(d.get("class", &"infantry"), "⚔"), 34, Color(Style.GOLD, 0.5), &"symbols")
	glyph.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	glyph.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	pf.add_child(glyph)
	var tex: Texture2D = _portraits.unit_tex(u)
	if tex:
		tr.texture = tex
		glyph.visible = false
	else:
		var key := _portrait_key(d)
		if not _thumbs.has(key):
			_thumbs[key] = []
		_thumbs[key].append([tr, glyph])

	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 0)
	v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	v.alignment = BoxContainer.ALIGNMENT_CENTER
	v.mouse_filter = Control.MOUSE_FILTER_IGNORE
	h.add_child(v)
	var nm := Style.label(String(d.get("name", u)), 18, Style.GOLD_BRIGHT, &"title_bold")
	nm.clip_text = true
	nm.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	nm.custom_minimum_size = Vector2(220, 0)
	v.add_child(nm)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 8)
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_child(_weight_badge(d.get("weight", &"medium"), 13))
	var cl := Style.label(CLASS_NAMES.get(d.get("class", &"infantry"), "Infantry"), 16, Style.TEXT_DIM, &"italic")
	row.add_child(cl)
	v.add_child(row)
	var men := int(d.get("size", 1))
	var line := "%d %s" % [men, "man" if men == 1 else "men"]
	if d.has("mount"):
		line += "  ·  " + String(d.mount).to_lower()
	if int(d.get("fire_arrows", 0)) > 0:
		line += "  ·  fire arrows"
	var ml := Style.label(line, 15, Style.TEXT_DIM)
	v.add_child(ml)
	b.pressed.connect(func() -> void: _select(u))
	b.mouse_entered.connect(_sound.bind(&"ui_select"))
	return b


func _portrait_key(d: Dictionary) -> StringName:
	if d.has("prop"):
		return StringName("prop:" + String(d.prop))
	return StringName("model:" + String(d.get("model", &"Spearman")))


func _on_portrait(key: StringName) -> void:
	if not _thumbs.has(key):
		return
	var tex: Texture2D = Portraits._cache.get(key)
	for pair: Array in _thumbs[key]:
		if is_instance_valid(pair[0]) and tex:
			(pair[0] as TextureRect).texture = tex
			(pair[1] as Control).visible = false
	_thumbs.erase(key)


func _weight_badge(w: StringName, size := 14) -> Control:
	var col: Color = WEIGHT_COL.get(w, Style.TEXT)
	var pc := PanelContainer.new()
	var bx := Style.flat(Color(col.darkened(0.72), 0.95), Color(col, 0.85), 1, 2)
	bx.content_margin_left = 7
	bx.content_margin_right = 7
	bx.content_margin_top = 0
	bx.content_margin_bottom = 1
	pc.add_theme_stylebox_override("panel", bx)
	pc.mouse_filter = Control.MOUSE_FILTER_IGNORE
	pc.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	var l := Style.label(WEIGHT_PIPS.get(w, "") + " " + String(WEIGHT_NAMES.get(w, "")).to_upper(), size, col.lightened(0.2), &"roman_bold")
	pc.add_child(l)
	return pc


func _step(delta: int) -> void:
	var units := _units()
	if units.is_empty():
		return
	var i := units.find(_sel)
	i = clampi(i + delta, 0, units.size() - 1)
	_select(units[i])


func _select(u: StringName, sound := true) -> void:
	var changed := u != _sel
	_sel = u
	if changed:
		_variant = 0
	if _cards.has(u):
		var card: Button = _cards[u]
		card.set_pressed_no_signal(true)
		_scroll.ensure_control_visible.call_deferred(card)
	if sound and changed:
		_sound(&"ui_click")
	_fill_detail(u)
	if changed or _pv_node == null:
		_preview(u)


# =============================================================================
# Detail
# =============================================================================
func _fill_detail(u: StringName) -> void:
	for c in _info.get_children():
		c.queue_free()
	for c in _lower.get_children():
		c.queue_free()
	var d := Defs.unit(u)
	var cl: StringName = d.get("class", &"infantry")
	var w: StringName = d.get("weight", &"medium")

	var nm := Style.title(String(d.get("name", u)), 36)
	nm.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	nm.clip_text = true
	_info.add_child(nm)
	var sub := HBoxContainer.new()
	sub.add_theme_constant_override("separation", 10)
	sub.add_child(_weight_badge(w, 15))
	var men := int(d.get("size", 1))
	var reg := "%s %s" % [WEIGHT_NAMES.get(w, ""), CLASS_NAMES.get(cl, "").to_lower()]
	if men > 1:
		reg += "  ·  regiment of %d" % men
		if d.has("files"):
			reg += " in %d files" % int(d.files)
	sub.add_child(Style.label(reg, 18, Style.TEXT, &"italic"))
	_info.add_child(sub)
	_info.add_child(_tags(d))
	var desc := Style.label(String(d.get("desc", "")), 18, Style.TEXT)
	desc.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	desc.add_theme_constant_override("line_spacing", -4)
	_info.add_child(desc)
	# logistics: cost, training time, where it is raised (battle) and levied (campaign)
	var cost := HBoxContainer.new()
	cost.add_theme_constant_override("separation", 10)
	cost.add_child(_section("Cost"))
	cost.add_child(Style.cost_row(d.get("cost", {}), {}, 17))
	cost.add_child(Style.label("⧗ " + Style.fmt_time(float(d.get("time", 0.0))), 17, Style.TEXT, &"body_bold"))
	var at := _trained_at(u)
	if at != "":
		cost.add_child(_section("  Trained at"))
		var al := Style.label(at, 17, Style.TEXT)
		al.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		al.clip_text = true
		al.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		cost.add_child(al)
	_info.add_child(cost)
	var camp := _campaign_line(u)
	if camp != "":
		var chh := HBoxContainer.new()
		chh.add_theme_constant_override("separation", 10)
		chh.add_child(_section("Campaign"))
		var cl2 := Style.label(camp, 16, Style.TEXT_DIM, &"italic")
		cl2.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		cl2.clip_text = true
		cl2.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		chh.add_child(cl2)
		_info.add_child(chh)
	var fill := Control.new()
	fill.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_info.add_child(fill)
	# the chronicle on parchment
	var hist := PanelContainer.new()
	var pb := Style.parchment_box(18)
	pb.content_margin_left = 24
	pb.content_margin_right = 24
	hist.add_theme_stylebox_override("panel", pb)
	_info.add_child(hist)
	var hv := VBoxContainer.new()
	hv.add_theme_constant_override("separation", 2)
	hist.add_child(hv)
	var ht := Style.label("From the chronicles".to_upper(), 14, Style.BLOOD, &"roman_bold")
	ht.add_theme_color_override("font_shadow_color", Color(0, 0, 0, 0))
	hv.add_child(ht)
	var hx := Style.label(String(d.get("history", "No chronicler recorded their deeds.")), 17, Style.PARCH_INK, &"italic")
	hx.add_theme_color_override("font_shadow_color", Color(0, 0, 0, 0))
	hx.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	hx.add_theme_constant_override("line_spacing", -5)
	hv.add_child(hx)

	# stats across the full width, then strengths and weaknesses side by side
	_lower.add_child(_stat_panel(d, cl))
	var sw := HBoxContainer.new()
	sw.add_theme_constant_override("separation", 24)
	_lower.add_child(sw)
	for side: Array in [["Strengths", d.get("strong", []), "▲", Style.GOOD], ["Weaknesses", d.get("weak", []), "▼", Style.BAD]]:
		var col := VBoxContainer.new()
		col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		col.add_theme_constant_override("separation", 0)
		col.add_child(_section(side[0]))
		col.add_child(_points(side[1], side[2], side[3]))
		sw.add_child(col)


## All stat bars in one drawn control: two columns (combat | field, or combat | missile), a gold
## fill growing in, a white tick at the class average, numbers on the right.
func _stat_panel(d: Dictionary, cl: StringName) -> Control:
	var cols: Array = []
	if d.has("missile"):
		cols = [["Combat", STATS], ["Missile", MISSILE_STATS]]
	else:
		cols = [["Combat", STATS.slice(0, 4)], ["Field", STATS.slice(4)]]
	var rows := 0
	for col: Array in cols:
		rows = maxi(rows, (col[1] as Array).size())
	const ROW_H := 24.0
	const HEAD_H := 24.0
	var c := Control.new()
	c.custom_minimum_size = Vector2(0, HEAD_H + rows * ROW_H + 4.0)
	c.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	c.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var avg: Dictionary = _avg.get(cl, {})
	var data: Array = []   # per column: [caption, [[label, frac, avg_frac, text, over], ...]]
	for col: Array in cols:
		var items: Array = []
		for row: Array in col[1]:
			var key: StringName = row[1]
			var val := _stat(d, key)
			items.append([row[0], val / float(row[2]), float(avg.get(key, 0.0)) / float(row[2]), _fmt(row[3], key, val), val > float(row[2])])
		data.append([String(col[0]).to_upper(), items])
	var st := {"k": 0.0}
	var f_lab := Style.font(&"body_bold")
	var f_cap := Style.font(&"roman_bold")
	var f_it := Style.font(&"italic")
	var gold := Style.GOLD
	var bright := Style.GOLD_BRIGHT
	var dim := Style.GOLD_DIM
	var ink := Style.INK
	var txt := Style.TEXT
	var txt_dim := Style.TEXT_DIM
	var acc := Style.ACCENT_BRIGHT
	var legend := "│ average %s" % String(CLASS_NAMES.get(cl, "")).to_lower()
	c.draw.connect(func() -> void:
		var gap := 34.0
		var cw := (c.size.x - gap) / float(data.size())
		var k: float = st.k
		for ci in data.size():
			var x0 := ci * (cw + gap)
			c.draw_string(f_cap, Vector2(x0, 16.0), data[ci][0], HORIZONTAL_ALIGNMENT_LEFT, -1, 14, gold)
			if ci == data.size() - 1:
				c.draw_string(f_it, Vector2(x0, 16.0), legend, HORIZONTAL_ALIGNMENT_RIGHT, cw, 13, Color(txt_dim, 0.8))
			c.draw_line(Vector2(x0, HEAD_H - 3.0), Vector2(x0 + cw, HEAD_H - 3.0), Color(dim, 0.6), 1.0)
			var lab_w := 128.0
			var val_w := 86.0
			var bx := x0 + lab_w
			var bw := cw - lab_w - val_w - 8.0
			var items: Array = data[ci][1]
			for ri in items.size():
				var it: Array = items[ri]
				var y := HEAD_H + ri * ROW_H
				var mid := y + ROW_H * 0.5
				c.draw_string(f_lab, Vector2(x0, mid + 5.5), it[0], HORIZONTAL_ALIGNMENT_LEFT, lab_w - 6.0, 15, txt_dim)
				var r := Rect2(bx, mid - 6.0, bw, 12.0)
				c.draw_rect(r, Color(ink, 0.92))
				var kk := clampf((k * 1.4) - ri * 0.06, 0.0, 1.0)
				kk = 1.0 - pow(1.0 - kk, 3.0)
				var wf: float = r.size.x * clampf(float(it[1]), 0.0, 1.0) * kk
				if wf > 1.0:
					var fr := Rect2(r.position + Vector2(1, 1), Vector2(wf - 2.0, r.size.y - 2.0))
					c.draw_rect(fr, gold.darkened(0.28))
					c.draw_rect(Rect2(fr.position, Vector2(fr.size.x, fr.size.y * 0.45)), Color(bright, 0.5))
					if it[4] and kk >= 1.0:
						c.draw_rect(Rect2(fr.end.x - 3.0, fr.position.y, 3.0, fr.size.y), acc)
				for t in range(1, 10):
					var tx := r.position.x + r.size.x * t / 10.0
					c.draw_line(Vector2(tx, r.end.y - 3.0), Vector2(tx, r.end.y), Color(0, 0, 0, 0.5), 1.0)
				if float(it[2]) > 0.0:
					var ax := r.position.x + clampf(float(it[2]), 0.0, 1.0) * r.size.x
					c.draw_line(Vector2(ax, r.position.y - 3.0), Vector2(ax, r.end.y + 3.0), Color(1, 1, 1, 0.85), 2.0)
				c.draw_rect(r, Color(dim, 0.9), false, 1.0)
				c.draw_string(f_lab, Vector2(r.end.x + 8.0, mid + 5.5), it[3], HORIZONTAL_ALIGNMENT_RIGHT, val_w, 15, txt))
	var tw := c.create_tween()
	tw.tween_method(func(k: float) -> void:
		st.k = k
		c.queue_redraw(), 0.0, 1.0, 0.7)
	return c


## A tight bulleted list (one RichTextLabel: the symbol fallback font would pad separate rows).
func _points(items: Array, glyph: String, col: Color) -> Control:
	var rt := RichTextLabel.new()
	rt.bbcode_enabled = true
	rt.fit_content = true
	rt.scroll_active = false
	rt.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	rt.mouse_filter = Control.MOUSE_FILTER_IGNORE
	rt.add_theme_font_override("normal_font", Style.font(&"body"))
	rt.add_theme_font_size_override("normal_font_size", 17)
	rt.add_theme_color_override("default_color", Style.TEXT)
	rt.add_theme_constant_override("line_separation", -5)
	var lines: Array = []
	for it: String in items:
		lines.append("[font_size=12][color=#%s]%s[/color][/font_size]  %s" % [col.to_html(false), glyph, it])
	rt.text = "\n".join(lines)
	return rt


func _point(glyph: String, text: String, col: Color) -> Control:
	var h := HBoxContainer.new()
	h.add_theme_constant_override("separation", 8)
	var g := Style.label(glyph, 13, col, &"symbols")
	g.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	h.add_child(g)
	var l := Style.label(text, 17, Style.TEXT)
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	h.add_child(l)
	return h


## Keyword chips: what sets the regiment apart.
func _tags(d: Dictionary) -> Control:
	var f := HFlowContainer.new()
	f.add_theme_constant_override("h_separation", 6)
	f.add_theme_constant_override("v_separation", 4)
	var tags: Array = []
	if d.has("mount"):
		tags.append(["♞", "Mounted on %s" % String(d.mount).to_lower(), Style.TEXT])
	if int(d.get("fire_arrows", 0)) > 0:
		tags.append(["➹", "Fire arrows ×%d" % int(d.fire_arrows), Color(1.0, 0.62, 0.25)])
	var m: Dictionary = d.get("missile", {})
	match m.get("kind", &""):
		&"bolt":
			tags.append(["➶", "Crossbow bolts: pierce armour", Style.TEXT])
		&"javelin":
			tags.append(["➹", "Javelins", Style.TEXT])
		&"fire":
			tags.append(["➹", "Naphtha pots: set the field ablaze", Color(1.0, 0.55, 0.2)])
	if d.get("pierce", false) and m.get("kind", &"") != &"bolt":
		tags.append(["⚔", "Armour-piercing", Style.TEXT])
	if float(d.get("shield", 0.0)) > 0.0:
		tags.append(["⛨", "Shield", Style.TEXT])
	if float(d.get("bonus_cav", 0.0)) >= 10.0:
		tags.append(["⛨", "Anti-cavalry", Style.TEXT])
	if d.get("skirmish", false):
		tags.append(["»", "Skirmishes", Style.TEXT])
	if Defs.MOUNTS.get(d.get("mount", &""), {}).get("horse_fear", false):
		tags.append(["♞", "Horses shy from camels", Style.TEXT])
	if d.get("general", false) or d.get("hero", false):
		tags.append(["♚", "Commander", Style.GOLD_BRIGHT])
	var nv := _variants(d).size()
	if nv > 1:
		tags.append(["☗", "%d body variants" % nv, Style.TEXT_DIM])
	for t: Array in tags:
		var pc := PanelContainer.new()
		var bx := Style.flat(Color(Style.INK, 0.8), Color(Style.GOLD_DIM, 0.6), 1, 3)
		bx.content_margin_left = 8
		bx.content_margin_right = 9
		bx.content_margin_top = 1
		bx.content_margin_bottom = 2
		pc.add_theme_stylebox_override("panel", bx)
		var h := HBoxContainer.new()
		h.add_theme_constant_override("separation", 5)
		h.add_child(Style.label(t[0], 14, Style.GOLD, &"symbols"))
		h.add_child(Style.label(t[1], 15, t[2], &"body_bold"))
		pc.add_child(h)
		f.add_child(pc)
	return f


# =============================================================================
# Live preview: the body model (and its mount) in a niche, idling and drilling
# =============================================================================
func _build_preview() -> Control:
	_pv_box = Control.new()
	_pv_box.custom_minimum_size = PREVIEW_SIZE
	_pv_box.clip_contents = true
	_pv_box.mouse_filter = Control.MOUSE_FILTER_STOP
	_pv_box.gui_input.connect(_pv_input)
	var nt := Style.ui_tex("niche_" + String(culture))
	if nt:
		var nr := TextureRect.new()
		nr.texture = nt
		nr.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		nr.stretch_mode = TextureRect.STRETCH_SCALE
		nr.set_anchors_preset(Control.PRESET_FULL_RECT)
		nr.mouse_filter = Control.MOUSE_FILTER_IGNORE
		_pv_box.add_child(nr)
	else:
		var bg := Panel.new()
		bg.add_theme_stylebox_override("panel", Style.inset_box())
		bg.set_anchors_preset(Control.PRESET_FULL_RECT)
		bg.mouse_filter = Control.MOUSE_FILTER_IGNORE
		_pv_box.add_child(bg)
	_pv_label = Style.label("", 17, Style.TEXT_DIM, &"italic")
	_pv_label.set_anchors_preset(Control.PRESET_CENTER)
	_pv_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_pv_label.position = Vector2(PREVIEW_SIZE.x * 0.5 - 100, PREVIEW_SIZE.y * 0.55)
	_pv_label.size = Vector2(200, 30)
	_pv_box.add_child(_pv_label)
	if _headless:
		return _pv_box
	var svc := SubViewportContainer.new()
	_pv_svc = svc
	svc.stretch = true
	svc.set_anchors_preset(Control.PRESET_FULL_RECT)
	svc.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_pv_box.add_child(svc)
	_pv_vp = SubViewport.new()
	_pv_vp.own_world_3d = true
	_pv_vp.transparent_bg = true
	_pv_vp.msaa_3d = Viewport.MSAA_4X
	_pv_vp.size = Vector2i(PREVIEW_SIZE)
	_pv_vp.positional_shadow_atlas_size = 0
	svc.add_child(_pv_vp)
	var env := Environment.new()
	env.background_mode = Environment.BG_CLEAR_COLOR
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.52, 0.48, 0.46) if culture == &"crusader" else Color(0.46, 0.50, 0.54)
	env.ambient_light_energy = 0.5
	env.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	env.tonemap_exposure = 1.08
	var we := WorldEnvironment.new()
	we.environment = env
	_pv_vp.add_child(we)
	var key := DirectionalLight3D.new()
	key.light_color = Color(1.0, 0.88, 0.72)
	key.light_energy = 2.1
	key.rotation_degrees = Vector3(-34, 32, 0)
	key.shadow_enabled = true
	key.directional_shadow_mode = DirectionalLight3D.SHADOW_ORTHOGONAL
	key.directional_shadow_max_distance = 14.0
	_pv_vp.add_child(key)
	var rim := DirectionalLight3D.new()
	rim.light_color = Color(0.62, 0.74, 1.0) if culture == &"crusader" else Color(0.50, 0.92, 0.90)
	rim.light_energy = 1.6
	rim.rotation_degrees = Vector3(-12, 205, 0)
	_pv_vp.add_child(rim)
	var fill := DirectionalLight3D.new()
	fill.light_color = Color(1.0, 0.82, 0.62)
	fill.light_energy = 0.35
	fill.rotation_degrees = Vector3(-8, -70, 0)
	_pv_vp.add_child(fill)
	# soft floor: catches the key light's shadow and fades out at its rim
	var floor_ := MeshInstance3D.new()
	var pm := PlaneMesh.new()
	pm.size = Vector2(9, 9)
	floor_.mesh = pm
	var fm := ShaderMaterial.new()
	var sh := Shader.new()
	sh.code = """shader_type spatial;
render_mode blend_mix, depth_draw_never, cull_disabled, specular_disabled;
uniform vec3 tint = vec3(0.10, 0.08, 0.07);
varying vec3 lp;
void vertex() { lp = VERTEX; }
void fragment() {
	float r = length(lp.xz) / 4.5;
	ALBEDO = tint;
	ROUGHNESS = 1.0;
	ALPHA = smoothstep(0.75, 0.1, r) * 0.8;
}
"""
	fm.shader = sh
	fm.set_shader_parameter("tint", Vector3(0.11, 0.085, 0.07) if culture == &"crusader" else Vector3(0.07, 0.085, 0.10))
	floor_.material_override = fm
	floor_.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_pv_vp.add_child(floor_)
	_pv_turn = Node3D.new()
	_pv_vp.add_child(_pv_turn)
	_pv_cam = Camera3D.new()
	_pv_cam.fov = 24.0
	_pv_cam.near = 0.05
	_pv_cam.far = 60.0
	_pv_cam.position = Vector3(0, 1.0, 6.0)
	_pv_vp.add_child(_pv_cam)
	_pv_cam.current = true
	# body variant switcher (soldiers of one regiment differ)
	_pv_var_row = HBoxContainer.new()
	_pv_var_row.add_theme_constant_override("separation", 6)
	_pv_var_row.set_anchors_preset(Control.PRESET_CENTER_BOTTOM)
	_pv_var_row.position = Vector2(PREVIEW_SIZE.x * 0.5 - 90, PREVIEW_SIZE.y - 70)
	_pv_var_row.size = Vector2(180, 34)
	_pv_var_row.alignment = BoxContainer.ALIGNMENT_CENTER
	_pv_box.add_child(_pv_var_row)
	return _pv_box


func _preview(u: StringName) -> void:
	if _headless or _pv_vp == null:
		return
	var d := Defs.unit(u)
	var want := {"unit": u, "model": &"", "mount": &"", "prop": &"", "paths": []}
	if d.has("prop"):
		want.prop = d.prop
		want.paths = [Defs.prop_path(d.prop)]
	else:
		var vs := _variants(d)
		want.model = vs[_variant % vs.size()]
		want.paths = [Defs.model_path(want.model)]
		if d.has("mount"):
			want.mount = d.mount
			want.paths.append(Defs.animal_path(d.mount))
	for p: String in want.paths:
		if ResourceLoader.exists(p):
			ResourceLoader.load_threaded_request(p, "PackedScene")
	_pv_want = want
	_pv_label.text = "Mustering…"
	_pv_label.visible = true
	_refresh_variants(d)


func _refresh_variants(d: Dictionary) -> void:
	for c in _pv_var_row.get_children():
		c.queue_free()
	var vs := _variants(d)
	if vs.size() < 2:
		return
	var prev := Style.button("‹", func() -> void: _cycle_variant(-1), 20)
	prev.custom_minimum_size = Vector2(36, 32)
	prev.tooltip_text = "Previous body variant"
	_pv_var_row.add_child(prev)
	var l := Style.label("Soldier %d of %d" % [_variant % vs.size() + 1, vs.size()], 15, Style.TEXT, &"body_bold")
	l.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_pv_var_row.add_child(l)
	var nxt := Style.button("›", func() -> void: _cycle_variant(1), 20)
	nxt.custom_minimum_size = Vector2(36, 32)
	nxt.tooltip_text = "Next body variant"
	_pv_var_row.add_child(nxt)


func _cycle_variant(dv: int) -> void:
	var vs := _variants(Defs.unit(_sel))
	if vs.size() < 2:
		return
	_variant = (_variant + dv + vs.size()) % vs.size()
	_sound(&"ui_click")
	_preview(_sel)


func _scene(path: String) -> PackedScene:
	if not ResourceLoader.exists(path):
		return null
	var st := ResourceLoader.load_threaded_get_status(path)
	if st == ResourceLoader.THREAD_LOAD_LOADED:
		return ResourceLoader.load_threaded_get(path) as PackedScene
	return load(path) as PackedScene   # cached (another caller took the threaded result)


func _pv_poll() -> void:
	if _pv_want.is_empty():
		return
	for p: String in _pv_want.paths:
		if ResourceLoader.exists(p) and ResourceLoader.load_threaded_get_status(p) == ResourceLoader.THREAD_LOAD_IN_PROGRESS:
			return
	var want := _pv_want
	_pv_want = {}
	if want.unit != _sel:
		return
	if _pv_node:
		_pv_node.queue_free()
		_pv_node = null
	_pv_human_ap = null
	_pv_mount_ap = null
	var root := Node3D.new()
	var d := Defs.unit(want.unit)
	if want.prop != &"":
		var ps := _scene(want.paths[0])
		if ps:
			root.add_child(ps.instantiate())
	else:
		var hs := _scene(want.paths[0])
		if hs == null:
			_pv_label.text = "No model"
			return
		var human: Node3D = hs.instantiate()
		_loops(human, false)
		_pv_human_ap = human.find_children("*", "AnimationPlayer", true, false).pop_front() as AnimationPlayer
		if want.mount != &"":
			var ms := _scene(want.paths[1])
			var mount: Node3D = ms.instantiate() if ms else Node3D.new()
			_loops(mount, true)
			root.add_child(mount)
			_pv_mount_ap = mount.find_children("*", "AnimationPlayer", true, false).pop_front() as AnimationPlayer
			_seat_rider(human, mount, want.mount)
		else:
			root.add_child(human)
	_pv_node = root
	_pv_svc.modulate.a = 0.0   # faded in once the camera is fitted (skeletons need a frame to pose)
	_pv_turn.add_child(root)
	_pv_idle = &"Ride" if want.mount != &"" else &"Idle"
	_pv_base = -0.95 if want.mount != &"" else (-0.8 if want.prop != &"" else -0.45)
	_pv_actions = ACTION_CLIPS.get(d.get("class", &"infantry"), [])
	if want.mount != &"" and not d.has("missile"):
		_pv_actions = [&"RideAttack"]
	_pv_play(_pv_human_ap, _pv_idle, 0.0)
	_pv_play(_pv_mount_ap, &"Idle", 0.0)
	_pv_next = 2.2
	_pv_fit = 4
	_pv_label.visible = false


func _seat_rider(human: Node3D, mount: Node3D, mname: StringName) -> void:
	var hips := 0.93
	var skel := human.find_children("*", "Skeleton3D", true, false).pop_front() as Skeleton3D
	if skel and skel.find_bone("Hips") >= 0:
		hips = skel.get_bone_global_rest(skel.find_bone("Hips")).origin.y
	var seat := float(Defs.MOUNTS.get(mname, {}).get("seat", 1.69))
	var ms := mount.find_children("*", "Skeleton3D", true, false).pop_front() as Skeleton3D
	var holder: Node3D = mount
	var off := Vector3(0, seat - hips, 0)
	if ms:
		var bone := ""
		if ms.find_bone("RiderSocket") >= 0:
			bone = "RiderSocket"
			off = Vector3(0, seat - ms.get_bone_global_rest(ms.find_bone(bone)).origin.y - hips, 0)
		elif ms.find_bone("Back") >= 0:
			bone = "Back"
			var back := ms.get_bone_global_rest(ms.find_bone(bone)).origin
			off = Vector3(0, seat - back.y - hips, -back.z)
		if bone != "":
			var att := BoneAttachment3D.new()
			ms.add_child(att)
			att.bone_name = bone
			holder = att
	var rr := Node3D.new()
	holder.add_child(rr)
	rr.position = off
	rr.add_child(human)


func _loops(n: Node, mount: bool) -> void:
	for ap: AnimationPlayer in n.find_children("*", "AnimationPlayer", true, false):
		ap.playback_default_blend_time = 0.25
		for a in ap.get_animation_list():
			var an := ap.get_animation(a)
			var loop := StringName(a) in LOOP_CLIPS
			if mount:
				loop = not (StringName(a) in [&"Death", &"Rear"])
			an.loop_mode = Animation.LOOP_LINEAR if loop else Animation.LOOP_NONE


func _pv_play(ap: AnimationPlayer, clip: StringName, blend := 0.25) -> float:
	if ap == null or not ap.has_animation(clip):
		return 0.0
	ap.play(clip, blend)
	return ap.get_animation(clip).length


## Fit the camera once the skeletons have posed: the whole figure (rider and horse) inside the
## niche's arch, feet low, head clear of the tracery.
func _pv_fit_camera() -> void:
	var box := AABB()
	var first := true
	for gi: GeometryInstance3D in _pv_node.find_children("*", "GeometryInstance3D", true, false):
		if not gi.is_visible_in_tree():
			continue
		var a: AABB = gi.global_transform * gi.get_aabb()
		box = a if first else box.merge(a)
		first = false
	if first:
		box = AABB(Vector3(-0.4, 0, -0.4), Vector3(0.8, 1.8, 0.8))
	var h := maxf(box.size.y, 1.0)
	var wide := Vector2(box.size.x, box.size.z).length() * 0.82
	var aspect := PREVIEW_SIZE.x / PREVIEW_SIZE.y
	var tv := tan(deg_to_rad(_pv_cam.fov * 0.5))
	var top_band := 0.27 if culture == &"crusader" else 0.17   # tracery / arch spring above the figure
	var bottom_band := 0.085
	var span := h / (1.0 - top_band - bottom_band)
	span = maxf(span, wide / aspect / 0.86)
	var dist := span * 0.5 / tv
	var cy := box.position.y - span * bottom_band + span * 0.5
	var cz := box.get_center().z
	_pv_cam.position = Vector3(box.get_center().x, cy + dist * 0.05, cz + dist)
	_pv_cam.look_at(Vector3(box.get_center().x, cy, cz), Vector3.UP)
	_pv_svc.create_tween().tween_property(_pv_svc, "modulate:a", 1.0, 0.3)


func _process(delta: float) -> void:
	if _closing:
		return
	_pv_poll()
	if _pv_node == null or _pv_turn == null:
		return
	if _pv_fit > 0:
		_pv_fit -= 1
		if _pv_fit == 0:
			_pv_fit_camera()
	_pv_t += delta
	_pv_manual = maxf(_pv_manual - delta, 0.0)
	if not _pv_drag and _pv_manual <= 0.0:
		var target := _pv_base + sin(_pv_t * 0.22) * 0.5
		_pv_yaw = lerpf(_pv_yaw, target, minf(delta * 0.8, 1.0))
	_pv_turn.rotation.y = _pv_yaw
	_pv_next -= delta
	if _pv_next <= 0.0:
		_pv_next = 4.5
		if not _pv_actions.is_empty() and _pv_human_ap:
			var clip: StringName = _pv_actions[_pv_act % _pv_actions.size()]
			_pv_act += 1
			var len_ := _pv_play(_pv_human_ap, clip, 0.2)
			if len_ > 0.0 and not (clip in LOOP_CLIPS):
				_pv_human_ap.queue(_pv_idle)
			elif len_ > 0.0:
				get_tree().create_timer(2.4, true).timeout.connect(func() -> void:
					if is_instance_valid(_pv_human_ap):
						_pv_play(_pv_human_ap, _pv_idle, 0.35))


func _pv_input(e: InputEvent) -> void:
	if e is InputEventMouseButton:
		var mb := e as InputEventMouseButton
		if mb.button_index == MOUSE_BUTTON_LEFT:
			_pv_drag = mb.pressed
			_pv_manual = 4.0
	elif e is InputEventMouseMotion and _pv_drag:
		_pv_yaw += (e as InputEventMouseMotion).relative.x * 0.012
		_pv_manual = 4.0


func _sound(n: StringName) -> void:
	if is_instance_valid(Game.audio):
		Game.audio.play_ui(n)
