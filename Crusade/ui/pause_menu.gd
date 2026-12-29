extends Control
## In-battle pause menu (Esc). Sets Game.paused while open and restores the previous
## value on close. Emits `closed` and frees itself.
## Usage: var m = preload("res://ui/pause_menu.gd").new(); hud_layer.add_child(m); m.closed.connect(...)

signal closed

const Style = preload("res://ui/style.gd")
const Flow = preload("res://ui/flow.gd")
const SettingsPanel = preload("res://ui/settings_panel.gd")

const BLUR_SHADER := """
shader_type canvas_item;
uniform sampler2D screen_tex : hint_screen_texture, filter_linear_mipmap;
uniform float lod = 2.2;
uniform vec4 tint : source_color = vec4(0.04, 0.025, 0.02, 0.55);
uniform float vignette = 0.9;
void fragment() {
	vec3 c = textureLod(screen_tex, SCREEN_UV, lod).rgb;
	c = mix(c, tint.rgb, tint.a);
	vec2 q = SCREEN_UV - 0.5;
	float v = 1.0 - smoothstep(0.25, 0.85, length(q * vec2(1.2, 1.0))) * vignette;
	COLOR = vec4(c * v, 1.0);
}
"""

var _prev_paused := false
var _main: PanelContainer
var _settings: Control
var _confirm: Control
var _closing := false


## Full-screen blurred, darkened copy of the screen (shared with the end screen).
static func make_backdrop(tint := Color(0.04, 0.025, 0.02, 0.55), lod := 2.2) -> ColorRect:
	var r := ColorRect.new()
	r.set_anchors_preset(Control.PRESET_FULL_RECT)
	r.mouse_filter = Control.MOUSE_FILTER_STOP
	var sh := Shader.new()
	sh.code = BLUR_SHADER
	var m := ShaderMaterial.new()
	m.shader = sh
	m.set_shader_parameter("tint", tint)
	m.set_shader_parameter("lod", lod)
	r.material = m
	return r


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	process_mode = Node.PROCESS_MODE_ALWAYS
	Style.use_culture(Style.player_culture())
	theme = Style.theme()
	mouse_filter = Control.MOUSE_FILTER_STOP
	_prev_paused = Game.paused
	Game.paused = true
	add_child(make_backdrop())
	_build()
	modulate.a = 0.0
	var tw := create_tween()
	tw.tween_property(self, "modulate:a", 1.0, 0.18)
	_sound(&"ui_click")


func _build() -> void:
	var center := CenterContainer.new()
	center.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(center)
	_main = PanelContainer.new()
	_main.add_theme_stylebox_override("panel", Style.wood_box(36))
	_main.custom_minimum_size = Vector2(460, 0)
	center.add_child(_main)
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 12)
	_main.add_child(v)

	var me := Game.player()
	var crest := Style.icon_rect(Style.crest(me.culture if me else &"crusader"), 104)
	crest.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	v.add_child(crest)
	var fl := Style.flavour_label("pause", 30 if Style.culture == &"sultanate" else 28)
	if fl is Label:
		(fl as Label).horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		v.add_child(fl)
	var t := Style.title("Paused", 44)
	t.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	v.add_child(t)
	var sub := ""
	if Game.setup:
		sub = Game.setup.name
	sub += ("  ·  " if sub != "" else "") + Style.fmt_time(Game.time)
	var sl := Style.label(sub, 19, Style.TEXT_DIM, &"italic")
	sl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	v.add_child(sl)
	v.add_child(_orn())
	var items := [
		["Resume", close],
		["Unit Roster", _open_roster],
		["Settings", _open_settings],
		["Restart Battle", _ask.bind("Restart the battle?", "All progress in this battle will be lost.", Flow.restart)],
		["Quit to Main Menu", _ask.bind("Abandon the battle?", "Return to the main menu. This battle will be lost.", Flow.to_menu)],
		["Quit to Desktop", _ask.bind("Quit the game?", "Close The Last Crusade.", Flow.quit)],
	]
	for it: Array in items:
		var b := Style.button(it[0], it[1], 21)
		b.custom_minimum_size = Vector2(380, 54)
		b.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
		b.mouse_entered.connect(_sound.bind(&"ui_select"))
		v.add_child(b)
	var hint := Style.label("Esc to resume", 17, Style.TEXT_DIM, &"italic")
	hint.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	v.add_child(hint)


func _orn() -> Control:
	if Style.culture != &"":
		return Style.divider()
	var h := HBoxContainer.new()
	h.add_theme_constant_override("separation", 10)
	for i in 3:
		if i == 1:
			h.add_child(Style.label("✠", 16, Style.GOLD, &"symbols"))
			continue
		var l := ColorRect.new()
		l.color = Color(Style.GOLD, 0.55)
		l.custom_minimum_size = Vector2(0, 2)
		l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		l.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		h.add_child(l)
	return h


func _sound(n: StringName) -> void:
	if is_instance_valid(Game.audio):
		Game.audio.play_ui(n)


func _open_settings() -> void:
	if _settings:
		return
	_main.visible = false
	_settings = SettingsPanel.new()
	var c := CenterContainer.new()
	c.set_anchors_preset(Control.PRESET_FULL_RECT)
	c.add_child(_settings)
	add_child(c)
	_settings.closed.connect(func() -> void:
		c.queue_free()
		_settings = null
		_main.visible = true)


## Unit Roster (ui/roster.gd) over the pause menu; the battle stays paused underneath.
func _open_roster() -> void:
	if _settings:
		return
	_main.visible = false
	var r: Control = load("res://ui/roster.gd").new()
	r.pause_game = false
	_settings = r
	add_child(r)
	r.closed.connect(func() -> void:
		_settings = null
		_main.visible = true)


## Styled confirmation overlay; on_yes runs when confirmed.
func _ask(title: String, body: String, on_yes: Callable) -> void:
	if _confirm:
		return
	_confirm = Control.new()
	_confirm.set_anchors_preset(Control.PRESET_FULL_RECT)
	_confirm.mouse_filter = Control.MOUSE_FILTER_STOP
	var dim := ColorRect.new()
	dim.color = Color(0, 0, 0, 0.55)
	dim.set_anchors_preset(Control.PRESET_FULL_RECT)
	_confirm.add_child(dim)
	var c := CenterContainer.new()
	c.set_anchors_preset(Control.PRESET_FULL_RECT)
	_confirm.add_child(c)
	var p := PanelContainer.new()
	p.add_theme_stylebox_override("panel", Style.wood_box(32))
	p.custom_minimum_size = Vector2(560, 0)
	c.add_child(p)
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 14)
	p.add_child(v)
	var t := Style.title(title, 30)
	t.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	v.add_child(t)
	var l := Style.label(body, 19, Style.TEXT, &"body")
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	v.add_child(l)
	var h := HBoxContainer.new()
	h.alignment = BoxContainer.ALIGNMENT_CENTER
	h.add_theme_constant_override("separation", 16)
	var no := Style.button("Cancel", _close_confirm, 19)
	no.custom_minimum_size = Vector2(170, 48)
	var yes := Style.button("Confirm", func() -> void:
		_close_confirm()
		Game.paused = false
		on_yes.call(), 19)
	yes.custom_minimum_size = Vector2(170, 48)
	yes.add_theme_color_override("font_color", Style.GOLD_BRIGHT)
	if Style.culture != &"":
		Style.make_primary(yes)
	h.add_child(no)
	h.add_child(yes)
	v.add_child(h)
	add_child(_confirm)


func _close_confirm() -> void:
	if _confirm:
		_confirm.queue_free()
		_confirm = null


func close() -> void:
	if _closing:
		return
	_closing = true
	Game.paused = _prev_paused
	closed.emit()
	var tw := create_tween()
	tw.tween_property(self, "modulate:a", 0.0, 0.12)
	tw.tween_callback(queue_free)


func _input(e: InputEvent) -> void:
	if _closing:
		return
	if e is InputEventKey and e.pressed and not e.echo and e.keycode == KEY_ESCAPE:
		get_viewport().set_input_as_handled()
		if _confirm:
			_close_confirm()
		elif _settings:
			_settings.close()
		else:
			close()
