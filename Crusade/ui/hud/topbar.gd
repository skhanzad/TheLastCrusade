extends Control
## Top bar: crest, food/wood/stone/gold with income trend, population/cap, game clock,
## speed controls, help and menu buttons; the balance-of-power bar hangs beneath it.

const UiProf = preload("res://ui/ui_prof.gd")
const Style = preload("res://ui/style.gd")

var hud: Node
var _bar: PanelContainer
var _crest: TextureRect
var _res := {}          ## kind -> {"amount": Label, "rate": Label}
var _pop: Label
var _clock: Label
var _speed_btns := {}
var _pause_btn: Button
var _balance: Control
var _bal_ratio := 0.5
var _bal_shown := 0.5
var _bal_mine := 0
var _bal_foe := 0
var _bal_names := ["", ""]
var _hist := {}         ## kind -> Array of [time, cumulative income]
var _last := {}
var _income := {}
const WINDFALL := 400.0  ## single-update gains above this are not counted as income
var _t := 0.0
var _bal_t := 0.0


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 2)
	v.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(v)
	_bar = PanelContainer.new()
	_bar.theme_type_variation = &"BarPanel"
	_bar.mouse_filter = Control.MOUSE_FILTER_STOP
	v.add_child(_bar)
	var h := HBoxContainer.new()
	h.add_theme_constant_override("separation", 10)
	_bar.add_child(h)

	_crest = Style.icon_rect(null, 46)
	_crest.custom_minimum_size = Vector2(46, 42)
	h.add_child(_crest)
	h.add_child(_vsep())
	for k in Defs.RESOURCES:
		var box := HBoxContainer.new()
		box.add_theme_constant_override("separation", 5)
		box.tooltip_text = Defs.RESOURCE_NAMES[k]
		box.mouse_filter = Control.MOUSE_FILTER_PASS
		box.add_child(Style.icon_rect(Style.res_icon(k), 30))
		var col := VBoxContainer.new()
		col.add_theme_constant_override("separation", -6)
		col.mouse_filter = Control.MOUSE_FILTER_IGNORE
		var a := Style.label("0", 21, Style.TEXT, &"body_bold")
		a.custom_minimum_size.x = 62
		var r := Style.label("", 13, Style.TEXT_DIM, &"body")
		col.add_child(a)
		col.add_child(r)
		box.add_child(col)
		h.add_child(box)
		_res[k] = {"amount": a, "rate": r}
	h.add_child(_vsep())
	var pbox := HBoxContainer.new()
	pbox.add_theme_constant_override("separation", 5)
	pbox.tooltip_text = "Population / housing"
	pbox.mouse_filter = Control.MOUSE_FILTER_PASS
	pbox.add_child(Style.icon_rect(Style.res_icon(&"pop"), 28))
	_pop = Style.label("0/0", 21, Style.TEXT, &"body_bold")
	_pop.custom_minimum_size.x = 74
	pbox.add_child(_pop)
	h.add_child(pbox)
	h.add_child(_vsep())
	_clock = Style.label("0:00", 22, Style.GOLD_BRIGHT, &"title")
	_clock.custom_minimum_size.x = 70
	_clock.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_clock.tooltip_text = "Battle time"
	_clock.mouse_filter = Control.MOUSE_FILTER_PASS
	h.add_child(_clock)
	var sp := HBoxContainer.new()
	sp.add_theme_constant_override("separation", 2)
	_pause_btn = _small_btn("⏸", "Pause (Space)", func() -> void: hud.cmd.toggle_pause())
	sp.add_child(_pause_btn)
	for s in [0.5, 1.0, 2.0, 4.0]:
		var b := _small_btn("½" if s == 0.5 else "×%d" % int(s), "Game speed ×%s  (- / =)" % str(s), func() -> void: hud.cmd.set_speed(s))
		b.toggle_mode = true
		sp.add_child(b)
		_speed_btns[s] = b
	h.add_child(sp)
	h.add_child(_vsep())
	h.add_child(_small_btn("?", "Help (F1)", func() -> void: hud.show_help(not hud.help_visible())))
	h.add_child(_small_btn("☰", "Menu (Esc)", func() -> void: hud.cmd.open_pause_menu()))

	_balance = Control.new()
	_balance.custom_minimum_size = Vector2(560, 26)
	_balance.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	_balance.mouse_filter = Control.MOUSE_FILTER_PASS
	_balance.draw.connect(_draw_balance)
	v.add_child(_balance)
	v.resized.connect(func() -> void: size = v.size)
	refresh_speed()


func _vsep() -> Control:
	## thin double rule (gold + the culture's accent) with a small lozenge at its middle
	var c := Control.new()
	c.custom_minimum_size = Vector2(5, 36)
	c.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	c.mouse_filter = Control.MOUSE_FILTER_IGNORE
	c.draw.connect(func() -> void:
		var hgt := c.size.y
		c.draw_rect(Rect2(1, 0, 1, hgt), Color(Style.GOLD, 0.45))
		if Style.culture != &"":
			c.draw_rect(Rect2(3, 4, 1, hgt - 8), Color(Style.ACCENT, 0.55))
		var m := Vector2(2.5, hgt * 0.5)
		c.draw_colored_polygon(PackedVector2Array([m + Vector2(0, -3.5), m + Vector2(2.5, 0), m + Vector2(0, 3.5), m + Vector2(-2.5, 0)]), Style.GOLD))
	return c


func _small_btn(text: String, tip: String, cb: Callable) -> Button:
	var b := Style.button(text, cb, 16)
	b.tooltip_text = tip
	b.custom_minimum_size = Vector2(34, 32)
	b.add_theme_font_override("font", Style.font(&"body_bold"))
	b.add_theme_constant_override("h_separation", 0)
	for st in ["normal", "hover", "pressed", "hover_pressed", "disabled"]:
		var sb: StyleBox = Style.theme().get_stylebox(st, "Button").duplicate()
		sb.content_margin_left = 6
		sb.content_margin_right = 6
		sb.content_margin_top = 2
		sb.content_margin_bottom = 2
		b.add_theme_stylebox_override(st, sb)
	return b


func on_battle_started() -> void:
	var f := Game.player()
	if f:
		_crest.texture = Style.crest(f.culture)
		_crest.tooltip_text = f.name
		for k in Defs.RESOURCES:
			_last[k] = float(f.resources.get(k, 0.0))
			_hist[k] = [[Game.time, 0.0]]
			_income[k] = 0.0
	var foe := _enemy()
	_bal_names = [f.cdef().get("short", "") if f else "", foe.cdef().get("short", "") if foe else ""]
	_t = 0.0
	_update_values()


func _enemy() -> Faction:
	var me := Game.player_id()
	for f in Game.factions:
		if Game.enemies(f.id, me):
			return f
	return null


func refresh_speed() -> void:
	for s in _speed_btns:
		(_speed_btns[s] as Button).set_pressed_no_signal(is_equal_approx(Game.time_scale, s) and not Game.paused)
	if _pause_btn:
		_pause_btn.text = "▶" if Game.paused else "⏸"
		_pause_btn.tooltip_text = "Resume (Space)" if Game.paused else "Pause (Space)"


func _process(delta: float) -> void:
	var t0 := Time.get_ticks_usec()
	_tick(delta)
	UiProf.add(&"topbar", t0)


func _tick(delta: float) -> void:
	_t -= delta
	if _t <= 0.0:
		_t = 0.25
		_update_values()
	_bal_t -= delta
	if _bal_t <= 0.0:
		_bal_t = 1.0
		_update_balance()
	if absf(_bal_shown - _bal_ratio) > 0.001:
		_bal_shown = lerpf(_bal_shown, _bal_ratio, minf(1.0, delta * 3.0))
		_balance.queue_redraw()


func _update_values() -> void:
	var f := Game.player()
	if f == null:
		return
	for k in Defs.RESOURCES:
		var v := float(f.resources.get(k, 0.0))
		var d: Dictionary = _res[k]
		(d.amount as Label).text = _fmt(v)
		# income: only positive deltas count (spending is not "income")
		if _last.has(k):
			var dv := v - float(_last[k])
			# windfalls (loot, grants, scripted gifts) are not a gathering trend
			if dv > 0.0 and dv < WINDFALL:
				_income[k] = float(_income.get(k, 0.0)) + dv
		_last[k] = v
		var hist: Array = _hist.get(k, [])
		hist.append([Game.time, float(_income.get(k, 0.0))])
		while hist.size() > 2 and Game.time - float(hist[0][0]) > 60.0:
			hist.pop_front()
		_hist[k] = hist
		var span := Game.time - float(hist[0][0])
		var rate := 0.0
		if span > 4.0:
			rate = (float(hist[-1][1]) - float(hist[0][1])) / maxf(span, 30.0) * 60.0
		var rl := d.rate as Label
		rl.text = "+%d/min" % int(round(rate)) if rate >= 1.0 else ""
		rl.add_theme_color_override("font_color", Style.GOOD.lerp(Style.TEXT_DIM, 0.35))
	_pop.text = "%d/%d" % [f.pop, f.pop_cap] if f.pop_cap < 9999 else "%d" % f.pop
	_pop.add_theme_color_override("font_color", Style.BAD if f.pop >= f.pop_cap and f.pop_cap < 9999 else Style.TEXT)
	_clock.text = Style.fmt_time(Game.time)


static func _fmt(v: float) -> String:
	var n := int(v)
	if n >= 100000:
		return "%dk" % (n / 1000)
	if n >= 10000:
		return "%.1fk" % (n / 1000.0)
	return str(n)


func _update_balance() -> void:
	if Game.sim == null:
		return
	var me := Game.player_id()
	var mine := 0.0
	var foe := 0.0
	var nm := 0
	var nf := 0
	for r: Regiment in Game.sim.regiments:
		var n := r.alive_count()
		if n == 0:
			continue
		var d := r.def()
		var val := 0.0
		for k in d.get("cost", {}):
			val += float(d.cost[k])
		val = val / maxf(1.0, float(r.initial_size)) * n * (0.35 if r.routing else 1.0)
		if r.faction == me:
			mine += val
			nm += n
		elif Game.enemies(r.faction, me):
			foe += val
			nf += n
	_bal_mine = nm
	_bal_foe = nf
	_bal_ratio = 0.5 if mine + foe <= 0.0 else mine / (mine + foe)
	_balance.tooltip_text = "Balance of power\n%s: %d men\n%s: %d men" % [_bal_names[0], nm, _bal_names[1], nf]
	_balance.queue_redraw()


func _draw_balance() -> void:
	var w := _balance.size.x
	var h := 10.0
	var y := 6.0
	var f := Game.player()
	var foe := _enemy()
	var cm := f.color if f else Color.RED
	var cf := foe.color if foe else Color.GREEN
	var x := w * clampf(_bal_shown, 0.0, 1.0)
	_balance.draw_rect(Rect2(-1, y - 1, w + 2, h + 2), Color(0, 0, 0, 0.7))
	_balance.draw_rect(Rect2(0, y, x, h), cm.lightened(0.1))
	_balance.draw_rect(Rect2(x, y, w - x, h), cf.lightened(0.1))
	_balance.draw_rect(Rect2(0, y, w, h * 0.4), Color(1, 1, 1, 0.12))
	_balance.draw_rect(Rect2(-1, y - 1, w + 2, h + 2), Color(Style.GOLD, 0.8), false, 1.0)
	# centre tick and the gold marker
	_balance.draw_line(Vector2(w * 0.5, y - 2), Vector2(w * 0.5, y + h + 2), Color(1, 1, 1, 0.35), 1.0)
	var pts := PackedVector2Array([Vector2(x - 6, y - 4), Vector2(x + 6, y - 4), Vector2(x, y + 3)])
	_balance.draw_colored_polygon(pts, Style.GOLD_BRIGHT)
	# the two sides' emblems at the ends of the bar
	var mk := Style.mark(f.culture if f else &"")
	var mf := Style.mark(foe.culture if foe else &"")
	if mk:
		_balance.draw_texture_rect(mk, Rect2(-24, y - 6, 22, 22), false)
	if mf:
		_balance.draw_texture_rect(mf, Rect2(w + 2, y - 6, 22, 22), false)
