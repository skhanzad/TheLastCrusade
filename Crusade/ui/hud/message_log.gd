extends VBoxContainer
## Top-right message log: Game.message / notify entries with a kind colour, fading after a
## few seconds. Entries with a world position are clickable (camera flies there).

const UiProf = preload("res://ui/ui_prof.gd")
const Style = preload("res://ui/style.gd")

const MAX := 7
const LIFE := 11.0
const KIND_COLORS := {&"info": Color(0.95, 0.90, 0.79), &"good": Color(0.55, 0.85, 0.42),
	&"bad": Color(0.95, 0.38, 0.30), &"attack": Color(1.0, 0.35, 0.25), &"warn": Color(0.97, 0.72, 0.26),
	&"alert": Color(0.97, 0.72, 0.26), &"victory": Color(0.99, 0.86, 0.52), &"defeat": Color(0.95, 0.38, 0.30)}

var hud: Node
var _entries: Array = []        ## [{"node": Control, "t": float}]
var _last_text := ""
var _last_t := -10.0
var _shrink_pending := false


func _ready() -> void:
	custom_minimum_size = Vector2(430, 0)
	size = Vector2(430, 10)
	add_theme_constant_override("separation", 4)
	mouse_filter = Control.MOUSE_FILTER_IGNORE


func add(text: String, _faction: int, pos: Vector3, kind: StringName) -> void:
	var now := Time.get_ticks_msec() / 1000.0
	if text == _last_text and now - _last_t < 3.0:
		return
	_last_text = text
	_last_t = now
	var p := PanelContainer.new()
	var sb := StyleBoxFlat.new()
	var kc: Color = KIND_COLORS.get(kind, Style.TEXT)
	sb.bg_color = Color(Style.PANEL.darkened(0.15), 0.86)
	sb.border_color = kc
	sb.border_width_left = 3
	sb.set_corner_radius_all(1)
	sb.content_margin_left = 12
	sb.content_margin_right = 12
	sb.content_margin_top = 4
	sb.content_margin_bottom = 5
	sb.shadow_color = Color(0, 0, 0, 0.35)
	sb.shadow_size = 4
	p.add_theme_stylebox_override("panel", sb)
	p.mouse_filter = Control.MOUSE_FILTER_STOP if pos != Vector3.INF else Control.MOUSE_FILTER_IGNORE
	var h := HBoxContainer.new()
	h.add_theme_constant_override("separation", 8)
	h.mouse_filter = Control.MOUSE_FILTER_IGNORE
	p.add_child(h)
	var mk := Style.mark()
	if mk:
		var mi := Style.icon_rect(mk, 14)
		mi.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		if kind != &"info":
			mi.modulate = kc.lightened(0.2)
		h.add_child(mi)
	var l := Style.label(text, 17, KIND_COLORS.get(kind, Style.TEXT), &"body_bold")
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	l.custom_minimum_size.x = 350
	l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	h.add_child(l)
	if pos != Vector3.INF:
		var go := Style.label("◎", 14, Style.GOLD, &"symbols")
		go.tooltip_text = "Go there"
		h.add_child(go)
		p.tooltip_text = "Click to go there"
		p.gui_input.connect(func(e: InputEvent) -> void:
			if e is InputEventMouseButton and e.pressed and e.button_index == MOUSE_BUTTON_LEFT:
				hud.cmd.focus(pos, 45.0)
				p.accept_event())
	add_child(p)
	_entries.append({"node": p, "t": LIFE})
	p.modulate.a = 0.0
	var tw := p.create_tween()
	tw.tween_property(p, "modulate:a", 1.0, 0.25)
	while _entries.size() > MAX:
		var e: Dictionary = _entries.pop_front()
		remove_child(e.node)
		(e.node as Control).queue_free()
		_shrink_pending = true


func _process(delta: float) -> void:
	var t0 := Time.get_ticks_usec()
	_tick(delta)
	UiProf.add(&"log", t0)


func _tick(delta: float) -> void:
	for i in range(_entries.size() - 1, -1, -1):
		var e: Dictionary = _entries[i]
		e.t -= delta
		var n: Control = e.node
		if e.t < 1.2:
			n.modulate.a = clampf(e.t / 1.2, 0.0, 1.0)
		if e.t <= 0.0:
			remove_child(n)
			n.queue_free()
			_entries.remove_at(i)
			_shrink_pending = true
	if _shrink_pending:
		_shrink_pending = false
		size = Vector2(size.x, 0)
		reset_size()
