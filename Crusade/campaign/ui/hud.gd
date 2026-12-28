extends Control
## Campaign HUD: the lord's plaque (portrait, name, title, renown), the purse and supply bar,
## the calendar with time controls, the order status, quick buttons and the notification feed.
## Owned by campaign_ui.gd (`ui`), which it calls back for actions. Reads CampaignState only.

const Style = preload("res://ui/style.gd")
const Kit = preload("res://campaign/ui/kit.gd")

const FEED_MAX := 7
const FEED_LIFE := 16.0
const SPEEDS := [[0.0, "❚❚", "Pause (Space)"], [1.0, "▶", "Normal speed (1)"], [3.0, "▶▶", "Fast (2)"], [6.0, "▶▶▶", "Fastest (3)"]]

var ui                                  ## campaign_ui.gd
var _portrait: TextureRect
var _name: Label
var _name_w := -1.0
var _title: Label
var _renown: Label
var _fiefs: Label
var _realm_crest: TextureRect
var _realm: Label
var _date: Label
var _season: Label
var _day_meter: ProgressBar
var _speed_btns := {}
var _paused_lbl: Label
var _stats := {}                        ## key -> Label (value) / Label (sub)
var _status: Label
var _status_sub: Label
var _status_panel: PanelContainer
var _feed: VBoxContainer
var _banner: Control
var _t := 0.0
var _portrait_model: StringName = &""


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	_build_plaque()
	_build_bar()
	_build_clock()
	_build_quick()
	_build_status()
	_feed = Kit.vbox(6)
	_feed.position = Vector2(18, 196)
	_feed.custom_minimum_size = Vector2(430, 0)
	add_child(_feed)
	refresh()


# =============================================================================
# Build
# =============================================================================
func _build_plaque() -> void:
	var p := Kit.panel(12)
	p.position = Vector2(14, 12)
	p.custom_minimum_size = Vector2(440, 0)
	p.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	p.tooltip_text = "Your character and warband (P)"
	p.gui_input.connect(func(e: InputEvent) -> void:
		if e is InputEventMouseButton and e.pressed and e.button_index == MOUSE_BUTTON_LEFT:
			ui.open_party())
	add_child(p)
	var h := Kit.hbox(14)
	p.add_child(h)
	var well := Kit.inset(3)
	well.mouse_filter = Control.MOUSE_FILTER_IGNORE
	h.add_child(well)
	_portrait = Style.icon_rect(null, 104)
	_portrait.custom_minimum_size = Vector2(96, 106)
	_portrait.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
	well.add_child(_portrait)
	var v := Kit.vbox(2)
	v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	v.alignment = BoxContainer.ALIGNMENT_CENTER
	h.add_child(v)
	_name = Style.title("", 25)
	_name.clip_text = true
	v.add_child(_name)
	_title = Style.label("", 16, Style.TEXT_DIM, &"italic")
	_title.clip_text = true
	v.add_child(_title)
	v.add_child(Kit.gap(0, 4))
	var chips := Kit.hbox(14)
	v.add_child(chips)
	var rn := Kit.stat("✦", "0", "Renown: fame earned in battle. It raises your party size limit and standing with the realm.", 17)
	_renown = rn.get_node("Value")
	chips.add_child(rn)
	var ff := Kit.stat("♜", "0", "Fiefs you hold (F)", 17)
	_fiefs = ff.get_node("Value")
	chips.add_child(ff)
	var rh := Kit.hbox(6)
	rh.mouse_filter = Control.MOUSE_FILTER_PASS
	rh.tooltip_text = "Your realm (K)"
	_realm_crest = Style.icon_rect(null, 26)
	rh.add_child(_realm_crest)
	_realm = Style.label("", 15, Style.TEXT_DIM, &"body_bold")
	_realm.clip_text = true
	_realm.custom_minimum_size.x = 150
	rh.add_child(_realm)
	chips.add_child(rh)


func _build_bar() -> void:
	var holder := CenterContainer.new()
	holder.set_anchors_and_offsets_preset(Control.PRESET_CENTER_TOP)
	holder.offset_left = -500
	holder.offset_right = 500
	holder.offset_top = 10
	holder.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(holder)
	var bar := PanelContainer.new()
	bar.theme_type_variation = &"BarPanel"
	bar.add_theme_stylebox_override("panel", Style.bar_box())
	bar.mouse_filter = Control.MOUSE_FILTER_STOP
	holder.add_child(bar)
	var h := Kit.hbox(16)
	bar.add_child(h)
	_add_stat(h, &"purse", Style.res_icon(&"gold"), "Purse: your own gold. Pays wages and recruits.\nBelow: expected change per day (taxes and rents minus wages).")
	h.add_child(_vsep())
	_add_stat(h, &"men", Style.res_icon(&"pop"), "Men in your warband (healthy / limit). Below: wounded.")
	_add_stat(h, &"food", Style.res_icon(&"food"), "Food carried by your warband, in days. Buy food in towns and villages.")
	_add_stat(h, &"morale", "☺", "Morale of your warband. Low morale makes men desert and break in battle.")
	h.add_child(_vsep())
	for k: StringName in [&"wood", &"stone"]:
		_add_stat(h, StringName("fief_" + String(k)), Style.res_icon(k),
			"%s stored in your fiefs (all together). Below: production per day.\nUsed for construction." % Defs.RESOURCE_NAMES[k])
	_add_stat(h, &"fief_food", Style.res_icon(&"food"), "Food stored in your fiefs. Below: surplus per day.\nFeeds garrisons and recruits.")


func _add_stat(h: HBoxContainer, key: StringName, icon: Variant, tip: String) -> void:
	var box := Kit.hbox(6)
	box.mouse_filter = Control.MOUSE_FILTER_PASS
	box.tooltip_text = tip
	if icon is Texture2D:
		box.add_child(Style.icon_rect(icon, 32))
	else:
		var g := Style.label(String(icon), 24, Style.GOLD, &"symbols")
		box.add_child(g)
	var v := Kit.vbox(-6)
	var a := Style.label("0", 21, Style.TEXT, &"body_bold")
	a.custom_minimum_size.x = 58
	var r := Style.label("", 14, Style.TEXT_DIM, &"body")
	v.add_child(a)
	v.add_child(r)
	box.add_child(v)
	h.add_child(box)
	_stats[key] = [a, r, box]


func _vsep() -> Control:
	var c := ColorRect.new()
	c.color = Color(Style.GOLD, 0.35)
	c.custom_minimum_size = Vector2(1, 36)
	c.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	c.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return c


func _build_clock() -> void:
	var p := Kit.panel(12)
	p.set_anchors_and_offsets_preset(Control.PRESET_TOP_RIGHT)
	p.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	p.offset_right = -14
	p.offset_top = 12
	p.custom_minimum_size = Vector2(300, 0)
	add_child(p)
	var v := Kit.vbox(4)
	p.add_child(v)
	_date = Style.title("", 24)
	_date.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	v.add_child(_date)
	_season = Style.label("", 15, Style.TEXT_DIM, &"italic")
	_season.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	v.add_child(_season)
	_day_meter = Kit.meter(0.0, Style.GOLD, 260, 5, "Time of day")
	_day_meter.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	v.add_child(_day_meter)
	var h := Kit.hbox(4)
	h.alignment = BoxContainer.ALIGNMENT_CENTER
	v.add_child(h)
	for s: Array in SPEEDS:
		var spd: float = s[0]
		var b := Kit.glyph_button(String(s[1]), func() -> void: ui.set_speed(spd), String(s[2]), 15, 60)
		b.toggle_mode = true
		h.add_child(b)
		_speed_btns[spd] = b
	_paused_lbl = Style.label("Paused  ·  Space to resume", 14, Style.WARN, &"italic")
	_paused_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	v.add_child(_paused_lbl)


func _build_quick() -> void:
	var h := Kit.hbox(6)
	h.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_RIGHT)
	h.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	h.grow_vertical = Control.GROW_DIRECTION_BEGIN
	h.offset_right = -16
	h.offset_bottom = -14
	add_child(h)
	var items := [["⚔", "Party", "P", "Your warband: troops, wounded, prisoners", func() -> void: ui.open_party()],
		["♜", "Fiefs", "F", "Your castles, towns and villages: construction and income", func() -> void: ui.open_kingdom(2)],
		["⚜" if Style.culture != &"sultanate" else "✵", "Kingdom", "K", "Realms, wars and truces; the lords of your realm", func() -> void: ui.open_kingdom(0)],
		["☰", "Lords", "L", "Encyclopedia of lords and settlements", func() -> void: ui.open_kingdom(3)],
		["⛁", "Save", "F5", "Quick save", func() -> void: ui.quick_save()],
		["⚙", "Menu", "Esc", "Save, load, settings and quit", func() -> void: ui.open_menu()]]
	for it: Array in items:
		h.add_child(_quick_btn(String(it[0]), String(it[1]), String(it[2]), String(it[3]), it[4]))


func _quick_btn(glyph: String, text: String, key: String, tip: String, cb: Callable) -> Button:
	var b := Kit.button("", cb, 16, "%s  (%s)" % [tip, key])
	b.custom_minimum_size = Vector2(96, 88)
	var v := Kit.vbox(-4)
	v.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	v.alignment = BoxContainer.ALIGNMENT_CENTER
	b.add_child(v)
	var g := Style.label(glyph, 24, Style.GOLD_BRIGHT, &"symbols")
	g.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	v.add_child(g)
	var l := Style.label(text, 14, Style.TEXT, &"roman_bold")
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	v.add_child(l)
	var k := Style.label(key, 12, Style.TEXT_DIM, &"body_bold")
	k.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	v.add_child(k)
	return b


func _build_status() -> void:
	_status_panel = Kit.panel(12)
	_status_panel.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_LEFT)
	_status_panel.grow_vertical = Control.GROW_DIRECTION_BEGIN
	_status_panel.offset_left = 14
	_status_panel.offset_bottom = -14
	_status_panel.custom_minimum_size = Vector2(470, 0)
	add_child(_status_panel)
	var h := Kit.hbox(12)
	_status_panel.add_child(h)
	var v := Kit.vbox(0)
	v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	h.add_child(v)
	_status = Style.label("", 19, Style.TEXT, &"body_bold")
	_status.clip_text = true
	v.add_child(_status)
	_status_sub = Style.label("", 15, Style.TEXT_DIM, &"italic")
	_status_sub.clip_text = true
	v.add_child(_status_sub)
	h.add_child(Kit.glyph_button("■", func() -> void: ui.halt(), "Halt: stop and wait here (H)", 14, 40))
	h.add_child(Kit.glyph_button("◎", func() -> void: ui.center_on_party(), "Centre the map on your warband (C)", 18, 40))


# =============================================================================
# Refresh
# =============================================================================
func _process(dt: float) -> void:
	if ui == null or ui.state == null:
		return
	var st: CampaignState = ui.state
	_date.text = st.date_text()
	_day_meter.value = fposmod(st.day, 1.0)
	var spd: float = ui.current_speed()
	for k: float in _speed_btns:
		(_speed_btns[k] as Button).set_pressed_no_signal(is_equal_approx(k, spd))
	_paused_lbl.visible = spd <= 0.0 and st.encounter.is_empty()
	_t += dt
	if _t >= 0.25:
		_t = 0.0
		refresh()
	_age_feed(dt)


func refresh() -> void:
	if ui == null or ui.state == null:
		return
	var st: CampaignState = ui.state
	var l := st.player()
	var p := st.player_party()
	var f := st.faction(st.player_faction)
	_season.text = "%s  ·  %s" % [Kit.season(st), Style.flavour("year") if Style.flavour("year") != "" else "Year of the Lord 1187"]
	if l:
		var nm := Kit.lord_name(l)
		if _name.text != nm or _name.size.x != _name_w:
			_name_w = _name.size.x
			Kit.fit_text(_name, nm, _name_w - 4.0, 25, 15)
		_name.text = nm
		_title.text = Kit.lord_title(st, l)
		_renown.text = Kit.fmt(l.renown)
		_fiefs.text = str(l.fiefs.size())
		_set_stat(&"purse", Kit.fmt(l.gold), "", Style.TEXT)
		_update_portrait(l)
	if f:
		_realm.text = f.name
		_realm_crest.texture = Kit.crest_of(ui.state, f.id)
	# income
	var inc: Dictionary = {}
	if ui.sim and l:
		inc = ui.sim.income_of(l)
	if inc.has(&"gold") or inc.has("gold"):
		var g := float(inc.get(&"gold", inc.get("gold", 0.0)))
		_set_sub(&"purse", Kit.signed(g) + " / day", Style.GOOD if g >= 0.0 else Style.BAD)
	else:
		_set_sub(&"purse", "", Style.TEXT_DIM)
	if p:
		var lim: int = ui.party_limit(p)
		var healthy := p.healthy()
		_set_stat(&"men", ("%d / %d" % [healthy, lim]) if lim > 0 else str(healthy),
			"", Style.BAD if lim > 0 and p.size() > lim else Style.TEXT)
		var wd := p.size() - healthy
		_set_sub(&"men", ("%d wounded" % wd) if wd > 0 else "no wounded", Style.WARN if wd > 0 else Style.TEXT_DIM)
		_set_stat(&"food", "%d days" % int(floor(p.food)) if p.food < 100 else "plenty", "",
			Style.BAD if p.food < 2.0 else (Style.WARN if p.food < 5.0 else Style.TEXT))
		var fu := float(inc.get(&"party_food", inc.get("party_food", NAN))) if not inc.is_empty() else NAN
		_set_sub(&"food", ("%s / day" % Kit.signed(fu, 1)) if not is_nan(fu) else ("starving!" if p.food <= 0.0 else ""),
			Style.BAD if p.food <= 0.0 else Style.TEXT_DIM)
		_set_stat(&"morale", Kit.pct(p.morale), "", Style.GOOD if p.morale >= 0.65 else (Style.WARN if p.morale >= 0.35 else Style.BAD))
		_set_sub(&"morale", _morale_word(p.morale), Style.TEXT_DIM)
		_status.text = Kit.party_state_text(st, p)
		var sub := ""
		if p.state == &"move" or p.state == &"follow":
			var km := Kit.route_km(p)
			sub = "%d km  ·  about %s" % [int(round(km)), Kit.days_text(km / Kit.party_speed(p))]
		elif p.state == &"in_settlement":
			sub = "Click the settlement to manage it"
		else:
			sub = "Left-click the map to travel  ·  right-click for orders"
		_status_sub.text = sub
	# fiefs: stock and production summed over the player's fiefs
	var stock := {&"food": 0.0, &"wood": 0.0, &"stone": 0.0}
	var prod := {&"food": 0.0, &"wood": 0.0, &"stone": 0.0}
	var n := 0
	if l:
		for sid in l.fiefs:
			var s := st.settlement(sid)
			if s == null:
				continue
			n += 1
			for k: StringName in stock:
				stock[k] = float(stock[k]) + float(s.stock.get(k, s.stock.get(String(k), 0.0)))
				prod[k] = float(prod[k]) + float(s.production.get(k, s.production.get(String(k), 0.0)))
	for k: StringName in stock:
		var key := StringName("fief_" + String(k))
		_set_stat(key, Kit.fmt(float(stock[k])) if n > 0 else "—", "", Style.TEXT)
		var r := float(prod[k])
		_set_sub(key, (Kit.signed(r, 1 if absf(r) < 10.0 else 0) + " / day") if n > 0 else "no fiefs",
			Style.GOOD if r > 0.05 else (Style.BAD if r < -0.05 else Style.TEXT_DIM))


func _set_stat(key: StringName, v: String, _sub: String, col: Color) -> void:
	if not _stats.has(key):
		return
	var a: Label = _stats[key][0]
	a.text = v
	a.add_theme_color_override("font_color", col)


func _set_sub(key: StringName, v: String, col: Color) -> void:
	if not _stats.has(key):
		return
	var r: Label = _stats[key][1]
	r.text = v
	r.add_theme_color_override("font_color", col)


func _morale_word(m: float) -> String:
	if m >= 0.85:
		return "zealous"
	if m >= 0.65:
		return "steady"
	if m >= 0.45:
		return "weary"
	if m >= 0.25:
		return "grumbling"
	return "near mutiny"


func _update_portrait(l: Lord) -> void:
	var tex: Texture2D = null
	if ui.portraits and l.model != &"":
		tex = ui.portraits.model_tex(l.model)
		_portrait_model = l.model
	if tex == null:
		tex = Kit.lord_crest(ui.state, l)
		_portrait.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	else:
		_portrait.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
	if _portrait.texture != tex:
		_portrait.texture = tex


# =============================================================================
# Feed and banners
# =============================================================================
## Add a line to the notification feed. kind: &"info" &"war" &"good" &"bad".
func notify(text: String, kind: StringName = &"info", pos := Vector2.INF) -> void:
	if _feed == null:
		return
	var col := Style.TEXT
	var edge := Style.GOLD_DIM
	var glyph := "•"
	match kind:
		&"war":
			col = Color(1.0, 0.72, 0.62)
			edge = Style.BAD
			glyph = "⚔"
		&"good":
			col = Color(0.80, 0.95, 0.72)
			edge = Style.GOOD
			glyph = "✦"
		&"bad":
			col = Color(1.0, 0.80, 0.62)
			edge = Style.WARN
			glyph = "⚠"
	var p := PanelContainer.new()
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(Style.INK, 0.82)
	sb.border_color = edge
	sb.border_width_left = 3
	sb.content_margin_left = 10
	sb.content_margin_right = 10
	sb.content_margin_top = 5
	sb.content_margin_bottom = 5
	p.add_theme_stylebox_override("panel", sb)
	p.mouse_filter = Control.MOUSE_FILTER_STOP
	p.set_meta("life", FEED_LIFE)
	if pos != Vector2.INF:
		p.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
		p.tooltip_text = "Click to look"
		p.gui_input.connect(func(e: InputEvent) -> void:
			if e is InputEventMouseButton and e.pressed and e.button_index == MOUSE_BUTTON_LEFT:
				ui.look_at_map(pos))
	var h := Kit.hbox(8)
	p.add_child(h)
	var g := Style.label(glyph, 15, edge.lightened(0.25), &"symbols")
	g.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	h.add_child(g)
	var l := Kit.wrap(text, 16, col, &"body")
	l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	l.custom_minimum_size.x = 380
	h.add_child(l)
	_feed.add_child(p)
	_feed.move_child(p, 0)
	while _feed.get_child_count() > FEED_MAX:
		var last := _feed.get_child(_feed.get_child_count() - 1)
		_feed.remove_child(last)
		last.queue_free()
	p.modulate.a = 0.0
	var tw := p.create_tween()
	tw.tween_property(p, "modulate:a", 1.0, 0.25)


func _age_feed(dt: float) -> void:
	var hovered := get_viewport().gui_get_hovered_control()
	for c in _feed.get_children():
		var life := float(c.get_meta("life", FEED_LIFE)) - dt
		if hovered and (hovered == c or c.is_ancestor_of(hovered)):
			life = maxf(life, 4.0)
		c.set_meta("life", life)
		if life < 1.5:
			(c as Control).modulate.a = clampf(life / 1.5, 0.0, 1.0)
		if life <= 0.0:
			_feed.remove_child(c)
			c.queue_free()


## Big centred proclamation (war declared, a town taken, peace).
func proclaim(text: String, sub := "", kind: StringName = &"war") -> void:
	if _banner:
		_banner.queue_free()
	var c := CenterContainer.new()
	c.set_anchors_and_offsets_preset(Control.PRESET_CENTER_TOP)
	c.offset_left = -520
	c.offset_right = 520
	c.offset_top = 150
	c.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(c)
	_banner = c
	var p := Kit.panel(22)
	p.mouse_filter = Control.MOUSE_FILTER_IGNORE
	c.add_child(p)
	var v := Kit.vbox(4)
	p.add_child(v)
	var col := Style.GOLD_BRIGHT
	if kind == &"war":
		col = Color(1.0, 0.62, 0.50)
	elif kind == &"bad":
		col = Style.WARN
	var t := Style.title(text, 34, col)
	t.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	v.add_child(t)
	v.add_child(Style.divider(0.8))
	if sub != "":
		var s := Style.label(sub, 18, Style.TEXT, &"italic")
		s.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		v.add_child(s)
	c.modulate.a = 0.0
	var tw := c.create_tween()
	tw.tween_property(c, "modulate:a", 1.0, 0.35)
	tw.tween_interval(4.5)
	tw.tween_property(c, "modulate:a", 0.0, 0.8)
	tw.tween_callback(c.queue_free)
