extends PanelContainer
## Settings window shared by the main menu and the pause menu.
## Pages: Graphics, Audio, Gameplay, Controls. Values are written to user://settings.cfg
## (ui/settings.gd) and applied live; Back saves and emits `closed`.

signal closed

const Style = preload("res://ui/style.gd")
const Settings = preload("res://ui/settings.gd")

const PRESET_DESC := {
	"low": "For older machines: no screen-space effects, short shadows, FXAA.",
	"medium": "Balanced: ambient occlusion and glow kept, costly GI and fog off.",
	"high": "The world as the artists authored it. MSAA 4×, full shadows.",
	"ultra": "Everything on: high quality AO and indirect light, SMAA, long shadows.",
}
const AUDIO_LABELS := {"master": "Master", "music": "Music", "sfx": "Battle effects", "ambience": "Ambience",
	"voice": "Voices & war cries", "ui": "Interface"}
const KEYS_COMMAND := [
	["W A S D  /  Arrows", "Pan the camera"], ["Q  /  E", "Rotate the camera"], ["Mouse wheel", "Zoom from the grass to the clouds"],
	["Middle drag", "Orbit the camera"], ["Left click / drag", "Select, box select"], ["Double-click", "Select all of that type on screen"],
	["Shift + click", "Add to selection"], ["Ctrl + A", "Select all military"], ["Right click", "Move, attack, gather, garrison, repair"],
	["Right drag", "Draw the formation line (width and facing)"], ["Shift + right click", "Queue the order"],
	["Ctrl + 0–9", "Assign control group"], ["0–9", "Recall group (twice: fly to it)"], ["R", "Toggle run"], ["H", "Halt"],
	["F", "Fire at will"], ["G", "Guard stance"], ["L", "Loose formation"], ["Delete", "Disband regiment"],
	["B", "Embody the selected unit"], ["Home", "Focus your keep"], ["Period", "Next idle worker"],
	[",  /  .", "Rotate a building while placing"], ["Shift + place", "Keep placing the same building"],
	["=  /  −", "Game speed"], ["Space  /  P", "Pause"], ["F1", "Help"], ["F2", "Toggle regiment banners"], ["Esc", "Menu"],
]
const KEYS_EMBODIED := [
	["W A S D", "Move (mounted: W/S gait, A/D steer)"], ["Mouse", "Look"], ["Left mouse", "Attack (direction from mouse motion)"],
	["Right mouse", "Block  ·  with a bow: aim"], ["Shift", "Sprint"], ["Space", "Jump"], ["Tab", "Next soldier in the regiment"],
	["1  2  3  4", "Follow me · Hold here · Charge · Form line"], ["Mouse wheel", "Camera distance"], ["V", "Swap shoulder"],
	["B  /  Esc", "Return to command"],
]

var _pages: Array[Control] = []
var _tabs: Array[Button] = []
var _content: VBoxContainer
var _preset_desc: Label


func _ready() -> void:
	theme = Style.theme()
	if custom_minimum_size == Vector2.ZERO:
		custom_minimum_size = Vector2(1000, 760)
	add_theme_stylebox_override("panel", Style.wood_box(30))
	_build()


func _build() -> void:
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 14)
	add_child(v)

	var head := HBoxContainer.new()
	head.add_theme_constant_override("separation", 14)
	var mk := Style.mark()
	if mk:
		head.add_child(Style.icon_rect(mk, 40))
	head.add_child(Style.title("Settings", 38))
	var sp := Control.new()
	sp.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	head.add_child(sp)
	var tabs := HBoxContainer.new()
	tabs.add_theme_constant_override("separation", 6)
	tabs.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	var group := ButtonGroup.new()
	for i in 4:
		var b := Style.button(["Graphics", "Audio", "Gameplay", "Controls"][i], Callable(), 17)
		b.toggle_mode = true
		b.button_group = group
		b.custom_minimum_size = Vector2(128, 40)
		b.pressed.connect(_show_page.bind(i))
		tabs.add_child(b)
		_tabs.append(b)
	head.add_child(tabs)
	v.add_child(head)
	v.add_child(_ornament())

	var inset := PanelContainer.new()
	inset.theme_type_variation = "InsetPanel"
	inset.size_flags_vertical = Control.SIZE_EXPAND_FILL
	var ib := Style.inset_box()
	ib.set_content_margin_all(22)
	inset.add_theme_stylebox_override("panel", ib)
	v.add_child(inset)
	var scroll := ScrollContainer.new()
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	inset.add_child(scroll)
	_content = VBoxContainer.new()
	_content.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(_content)

	_pages = [_page_graphics(), _page_audio(), _page_game(), _page_controls()]
	for p in _pages:
		_content.add_child(p)

	var foot := HBoxContainer.new()
	foot.add_theme_constant_override("separation", 12)
	var reset := Style.button("Restore Defaults", _restore_defaults, 16)
	foot.add_child(reset)
	var sp2 := Control.new()
	sp2.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	foot.add_child(sp2)
	var apply := Style.button("Apply", _apply, 19)
	apply.custom_minimum_size = Vector2(150, 46)
	foot.add_child(apply)
	var back := Style.button("Back", close, 19)
	back.custom_minimum_size = Vector2(150, 46)
	foot.add_child(back)
	v.add_child(foot)
	_tabs[0].button_pressed = true
	_show_page(0)


func _ornament() -> Control:
	if Style.culture != &"":
		return Style.divider()
	var h := HBoxContainer.new()
	h.add_theme_constant_override("separation", 10)
	h.mouse_filter = Control.MOUSE_FILTER_IGNORE
	for i in 3:
		if i == 1:
			h.add_child(Style.label("✠", 16, Style.GOLD, &"symbols"))
			continue
		var l := ColorRect.new()
		l.color = Color(Style.GOLD, 0.55)
		l.custom_minimum_size = Vector2(0, 2)
		l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		l.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		l.mouse_filter = Control.MOUSE_FILTER_IGNORE
		h.add_child(l)
	return h


func _show_page(i: int) -> void:
	for k in _pages.size():
		_pages[k].visible = k == i
	_ui_sound()


func _ui_sound() -> void:
	if Game.running and is_instance_valid(Game.audio):
		Game.audio.play_ui(&"ui_click")


# --- rows --------------------------------------------------------------------
func _page() -> VBoxContainer:
	var p := VBoxContainer.new()
	p.add_theme_constant_override("separation", 16)
	p.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	return p


func _section(p: VBoxContainer, text: String) -> void:
	var l := Style.label(text.to_upper(), 16, Style.GOLD, &"roman_bold")
	p.add_child(l)


func _row(p: VBoxContainer, text: String, ctrl: Control, hint := "") -> void:
	var h := HBoxContainer.new()
	h.add_theme_constant_override("separation", 18)
	var lv := VBoxContainer.new()
	lv.add_theme_constant_override("separation", 0)
	lv.custom_minimum_size = Vector2(360, 0)
	lv.add_child(Style.label(text, 21, Style.TEXT, &"body_bold"))
	if hint != "":
		var hl := Style.label(hint, 17, Style.TEXT_DIM, &"italic")
		hl.add_theme_constant_override("line_spacing", -5)
		hl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		hl.custom_minimum_size = Vector2(340, 0)
		lv.add_child(hl)
	h.add_child(lv)
	ctrl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	ctrl.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	h.add_child(ctrl)
	p.add_child(h)


func _option(items: Array, selected: int, cb: Callable) -> OptionButton:
	var o := OptionButton.new()
	o.focus_mode = Control.FOCUS_NONE
	o.custom_minimum_size = Vector2(0, 42)
	for it in items:
		o.add_item(String(it))
	o.select(selected)
	o.item_selected.connect(cb)
	return o


func _toggle(on: bool, cb: Callable, text := "") -> CheckButton:
	var c := CheckButton.new()
	c.text = text
	c.focus_mode = Control.FOCUS_NONE
	c.button_pressed = on
	c.toggled.connect(cb)
	c.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	return c


func _slider(v: float, lo: float, hi: float, step: float, fmt: Callable, cb: Callable) -> HBoxContainer:
	var h := HBoxContainer.new()
	h.add_theme_constant_override("separation", 14)
	var s := HSlider.new()
	s.min_value = lo
	s.max_value = hi
	s.step = step
	s.value = v
	s.focus_mode = Control.FOCUS_NONE
	s.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	s.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	s.custom_minimum_size = Vector2(0, 26)
	var l := Style.label(fmt.call(v), 19, Style.GOLD_BRIGHT, &"roman_bold")
	l.custom_minimum_size = Vector2(80, 0)
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	s.value_changed.connect(func(x: float) -> void:
		l.text = fmt.call(x)
		cb.call(x))
	h.add_child(s)
	h.add_child(l)
	return h


static func _pct(x: float) -> String:
	return "%d%%" % int(round(x * 100.0))


# --- pages -------------------------------------------------------------------
func _page_graphics() -> Control:
	var p := _page()
	_section(p, "Quality")
	var preset := String(Settings.get_value("graphics", "preset"))
	_row(p, "Graphics preset", _option(["Low", "Medium", "High", "Ultra"], Settings.preset_index(), func(i: int) -> void:
		var k: String = Settings.PRESETS[i]
		Settings.set_value("graphics", "preset", k)
		_preset_desc.text = PRESET_DESC.get(k, "")
		_live_graphics()))
	_preset_desc = Style.label(PRESET_DESC.get(preset, ""), 18, Style.TEXT_DIM, &"italic")
	p.add_child(_preset_desc)
	_row(p, "Render scale", _slider(float(Settings.get_value("graphics", "render_scale")), 0.5, 1.0, 0.05, _pct, func(x: float) -> void:
		Settings.set_value("graphics", "render_scale", x)
		_live_graphics()), "Below 100% uses FSR upscaling.")
	p.add_child(HSeparator.new())
	_section(p, "Display")
	var wm := maxi(0, Settings.WINDOW_MODES.find(String(Settings.get_value("graphics", "window_mode"))))
	_row(p, "Window mode", _option(["Windowed", "Borderless fullscreen", "Exclusive fullscreen"], wm, func(i: int) -> void:
		Settings.set_value("graphics", "window_mode", Settings.WINDOW_MODES[i])
		Settings.apply_window()))
	_row(p, "Vertical sync", _toggle(bool(Settings.get_value("graphics", "vsync")), func(on: bool) -> void:
		Settings.set_value("graphics", "vsync", on)
		Settings.apply_window()))
	return p


func _live_graphics() -> void:
	Settings.apply_graphics(get_viewport())


func _page_audio() -> Control:
	var p := _page()
	_section(p, "Volume")
	for k: String in Settings.AUDIO_KEYS:
		_row(p, AUDIO_LABELS[k], _slider(float(Settings.get_value("audio", k)), 0.0, 1.0, 0.01, _pct, func(x: float) -> void:
			Settings.set_value("audio", k, x)
			Settings.apply_audio()))
	return p


func _page_game() -> Control:
	var p := _page()
	_section(p, "Battle")
	_row(p, "Blood & gore", _toggle(bool(Settings.get_value("game", "gore")), func(on: bool) -> void:
		Settings.set_value("game", "gore", on)), "Blood spray, severed limbs and corpses. Applies to new battles.")
	_row(p, "Floating regiment banners", _toggle(bool(Settings.get_value("game", "banners")), func(on: bool) -> void:
		Settings.set_value("game", "banners", on)), "Also toggled in battle with F2.")
	_row(p, "Historical notes", _toggle(bool(Settings.get_value("game", "tips")), func(on: bool) -> void:
		Settings.set_value("game", "tips", on)), "Shown on loading screens.")
	p.add_child(HSeparator.new())
	_section(p, "Camera")
	_row(p, "Edge scrolling", _toggle(bool(Settings.get_value("game", "edge_scroll")), func(on: bool) -> void:
		Settings.set_value("game", "edge_scroll", on)), "Pan when the cursor touches the screen edge.")
	_row(p, "Camera speed", _slider(float(Settings.get_value("game", "camera_speed")), 0.5, 2.0, 0.05,
		func(x: float) -> String: return "%.2f×" % x,
		func(x: float) -> void: Settings.set_value("game", "camera_speed", x)))
	_row(p, "Zoom speed", _slider(float(Settings.get_value("game", "zoom_speed")), 0.5, 2.0, 0.05,
		func(x: float) -> String: return "%.2f×" % x,
		func(x: float) -> void: Settings.set_value("game", "zoom_speed", x)))
	_row(p, "Zoom to cursor", _toggle(bool(Settings.get_value("game", "zoom_to_cursor")), func(on: bool) -> void:
		Settings.set_value("game", "zoom_to_cursor", on)), "The ground under the cursor stays under it while zooming.")
	_row(p, "Invert zoom", _toggle(bool(Settings.get_value("game", "invert_zoom")), func(on: bool) -> void:
		Settings.set_value("game", "invert_zoom", on)), "Wheel up zooms out.")
	return p


func _page_controls() -> Control:
	var p := _page()
	_section(p, "Command view")
	p.add_child(_key_grid(KEYS_COMMAND))
	p.add_child(HSeparator.new())
	_section(p, "Embodied (third person)")
	p.add_child(_key_grid(KEYS_EMBODIED))
	return p


func _key_grid(rows: Array) -> GridContainer:
	var g := GridContainer.new()
	g.columns = 2
	g.add_theme_constant_override("h_separation", 22)
	g.add_theme_constant_override("v_separation", 7)
	for r: Array in rows:
		var cap := PanelContainer.new()
		var sb := Style.flat(Color(0.22, 0.16, 0.10, 0.95) if Style.culture == &"" else Color(Style.PANEL.lightened(0.10), 0.95), Color(Style.GOLD_DIM, 1.0), 1, 4)
		sb.border_width_bottom = 3
		sb.content_margin_left = 10
		sb.content_margin_right = 10
		sb.content_margin_top = 1
		sb.content_margin_bottom = 2
		cap.add_theme_stylebox_override("panel", sb)
		cap.size_flags_horizontal = Control.SIZE_SHRINK_END
		cap.add_child(Style.label(r[0], 16, Style.GOLD_BRIGHT, &"roman_bold"))
		var holder := HBoxContainer.new()
		holder.custom_minimum_size = Vector2(300, 0)
		holder.alignment = BoxContainer.ALIGNMENT_END
		holder.add_child(cap)
		g.add_child(holder)
		g.add_child(Style.label(r[1], 19, Style.TEXT, &"body"))
	return g


# --- actions -----------------------------------------------------------------
func _apply() -> void:
	Settings.save()
	Settings.apply_all(get_viewport())
	_ui_sound()


func close() -> void:
	Settings.save()
	Settings.apply_all(get_viewport())
	_ui_sound()
	closed.emit()


func _restore_defaults() -> void:
	for sec: String in Settings.DEFAULTS:
		for k: String in Settings.DEFAULTS[sec]:
			Settings.set_value(sec, k, Settings.DEFAULTS[sec][k])
	Settings.apply_all(get_viewport())
	# rebuild the pages with the default values
	var cur := 0
	for i in _tabs.size():
		if _tabs[i].button_pressed:
			cur = i
	for c in get_children():
		remove_child(c)
		c.queue_free()
	_pages.clear()
	_tabs.clear()
	_build()
	_tabs[cur].button_pressed = true
	_show_page(cur)


func _unhandled_input(e: InputEvent) -> void:
	if visible and e is InputEventKey and e.pressed and not e.echo and e.keycode == KEY_ESCAPE:
		get_viewport().set_input_as_handled()
		close()
