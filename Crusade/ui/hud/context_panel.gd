extends PanelContainer
## Bottom-right context panel. Shows, depending on the selection:
##  - nothing selected: army summary + quick buttons (idle worker, whole army, keep)
##  - regiments: portrait, stats, order chips (run, fire at will, guard, loose, halt,
##    take the field, follow, disband)
##  - workers: the build menu (every building of the culture, cost/limit aware)
##  - a building: health, status, train buttons with costs, the production queue
##    (click to cancel), upgrades, rally-point hint
## Rebuilt on selection change; live values refresh at ~5 Hz.

const UiProf = preload("res://ui/ui_prof.gd")
const Style = preload("res://ui/style.gd")

const W := 470.0
const H := 318.0

var hud: Node
var _body: VBoxContainer
var _mode := &""
var _t := 0.0
var _live := {}                 ## name -> Control for live refresh
var _train_btns: Array = []     ## [{"btn": Button, "unit": StringName}]
var _build_btns: Array = []     ## [{"btn": Button, "type": StringName}]
var _queue_box: HBoxContainer
var _queue_sig := ""


class TipButton extends Button:
	var tip: Callable
	func _make_custom_tooltip(_for_text: String) -> Object:
		if tip.is_valid():
			return tip.call()
		return null


func _ready() -> void:
	custom_minimum_size = Vector2(W, H)
	size = Vector2(W, H)
	mouse_filter = Control.MOUSE_FILTER_STOP
	var m := MarginContainer.new()
	m.add_theme_constant_override("margin_left", 2)
	m.add_theme_constant_override("margin_right", 2)
	add_child(m)
	_body = VBoxContainer.new()
	_body.add_theme_constant_override("separation", 6)
	m.add_child(_body)


func _clear() -> void:
	for c in _body.get_children():
		_body.remove_child(c)
		c.queue_free()
	_live.clear()
	_train_btns.clear()
	_build_btns.clear()
	_queue_box = null
	_queue_sig = ""


func refresh() -> void:
	if hud == null or hud.cmd == null:
		return
	var cmd: Node = hud.cmd
	_clear()
	if not cmd.alive_selected().is_empty():
		_mode = &"regiments"
		_build_regiments(cmd.alive_selected())
	elif not cmd.alive_workers().is_empty():
		_mode = &"workers"
		_build_workers(cmd.alive_workers())
	elif cmd.selected_building and cmd.selected_building.alive:
		_mode = &"building"
		_build_building(cmd.selected_building)
	else:
		_mode = &"none"
		_build_none()
	_t = 0.0
	_shrink.call_deferred()


func _shrink() -> void:
	# containers grow but never shrink by themselves
	size = Vector2(W, 0)
	reset_size()


# =============================================================================
# helpers
# =============================================================================
func _header(tex: Texture2D, title: String, sub: String, glyph := "") -> HBoxContainer:
	var h := HBoxContainer.new()
	h.add_theme_constant_override("separation", 10)
	var frame := PanelContainer.new()
	frame.theme_type_variation = &"InsetPanel"
	frame.custom_minimum_size = Vector2(74, 74)
	var sb := Style.inset_box()
	sb.set_content_margin_all(1)
	frame.add_theme_stylebox_override("panel", sb)
	if tex:
		frame.add_child(Style.icon_rect(tex, 72))
	else:
		var g := Style.label(glyph if glyph != "" else "⚔", 40, Style.GOLD, &"symbols")
		g.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		g.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		frame.add_child(g)
	_live["portrait"] = frame
	h.add_child(frame)
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 0)
	v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var t := Style.title(title, 22)
	t.clip_text = true
	t.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	v.add_child(t)
	if sub.begins_with("@"):
		# a flavour line: Latin in blackletter / Arabic in Kufic
		v.add_child(Style.flavour_label(sub.substr(1), 22 if Style.culture == &"sultanate" else 20, Style.GOLD))
	else:
		var s := Style.label(sub, 16, Style.TEXT_DIM, &"italic")
		s.clip_text = true
		v.add_child(s)
	_live["header_v"] = v
	h.add_child(v)
	return h


func _bar_row(name: String, label: String, color: Color) -> HBoxContainer:
	var h := HBoxContainer.new()
	h.add_theme_constant_override("separation", 6)
	var l := Style.label(label, 15, Style.TEXT_DIM, &"body_bold")
	l.custom_minimum_size.x = 58
	h.add_child(l)
	var pb := ProgressBar.new()
	pb.show_percentage = false
	pb.custom_minimum_size = Vector2(0, 9)
	pb.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	pb.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	pb.max_value = 1.0
	pb.step = 0.001
	var fill := StyleBoxFlat.new()
	fill.bg_color = color
	fill.set_corner_radius_all(2)
	pb.add_theme_stylebox_override("fill", fill)
	pb.mouse_filter = Control.MOUSE_FILTER_IGNORE
	h.add_child(pb)
	_live[name] = pb
	return h


func _chip(text: String, key: String, tip: String, cb: Callable, on := false, toggle := true) -> Button:
	var b := Button.new()
	b.theme_type_variation = &"ChipButton"
	b.text = "%s  %s" % [text, key] if key != "" else text
	b.tooltip_text = tip
	b.focus_mode = Control.FOCUS_NONE
	b.toggle_mode = toggle
	b.button_pressed = on
	b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	b.custom_minimum_size = Vector2(0, 30)
	b.add_theme_font_size_override("font_size", 15)
	for st in ["normal", "hover", "pressed", "hover_pressed", "disabled"]:
		var sb: StyleBox = Style.theme().get_stylebox(st, "Button").duplicate()
		sb.content_margin_left = 4
		sb.content_margin_right = 4
		b.add_theme_stylebox_override(st, sb)
	b.pressed.connect(func() -> void:
		cb.call()
		Game.audio.play_ui(&"ui_click"))
	return b


func _tooltip_box(title: String, cost: Dictionary, desc: String, extra := "") -> Control:
	var p := PanelContainer.new()
	p.theme = Style.theme()
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 4)
	p.add_child(v)
	v.add_child(Style.title(title, 20))
	if not cost.is_empty():
		var f := Game.player()
		v.add_child(Style.cost_row(cost, f.resources if f else {}))
	if desc != "":
		var d := Style.label(desc, 17, Style.TEXT, &"body")
		d.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		d.custom_minimum_size.x = 300
		v.add_child(d)
	if extra != "":
		var e := Style.label(extra, 15, Style.TEXT_DIM, &"italic")
		e.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		e.custom_minimum_size.x = 300
		v.add_child(e)
	return p


func _icon_button(tex: Texture2D, glyph: String, size_px: float, tip: Callable, cb: Callable) -> TipButton:
	var b := TipButton.new()
	b.theme_type_variation = &"IconButton"
	b.custom_minimum_size = Vector2(size_px, size_px)
	b.focus_mode = Control.FOCUS_NONE
	b.tooltip_text = " "
	b.tip = tip
	b.expand_icon = true
	b.icon_alignment = HORIZONTAL_ALIGNMENT_CENTER
	for st in ["normal", "hover", "pressed", "hover_pressed", "disabled"]:
		var sb: StyleBox = Style.theme().get_stylebox(st, "Button").duplicate()
		sb.set_content_margin_all(3)
		b.add_theme_stylebox_override(st, sb)
	if tex:
		b.icon = tex
	else:
		b.text = glyph
		b.add_theme_font_override("font", Style.font(&"symbols"))
		b.add_theme_font_size_override("font_size", int(size_px * 0.45))
	b.pressed.connect(cb)
	return b


# =============================================================================
# nothing selected
# =============================================================================
func _build_none() -> void:
	var f := Game.player()
	var cmd: Node = hud.cmd
	var regs: Array = cmd.my_regiments()
	var men := 0
	for r: Regiment in regs:
		men += r.alive_count()
	var ws: Array = cmd.my_workers()
	_body.add_child(_header(Style.crest(f.culture) if f else null, f.name if f else "", "@realm" if Style.culture != &"" else "Your host in the field"))
	var g := GridContainer.new()
	g.columns = 2
	g.add_theme_constant_override("h_separation", 18)
	g.add_theme_constant_override("v_separation", 2)
	for pair in [["Regiments", str(regs.size())], ["Soldiers", str(men)], ["Workers", str(ws.size())],
			["Buildings", str(Game.economy.buildings_of(f.id).size() if Game.economy and f else 0)]]:
		g.add_child(Style.label(pair[0], 17, Style.TEXT_DIM, &"body"))
		var v := Style.label(pair[1], 17, Style.TEXT, &"body_bold")
		g.add_child(v)
		_live["none_" + pair[0]] = v
	_body.add_child(g)
	_body.add_child(Style.separator())
	var grid := GridContainer.new()
	grid.columns = 2
	grid.add_theme_constant_override("h_separation", 6)
	grid.add_theme_constant_override("v_separation", 6)
	grid.add_child(_chip("Whole army", "Ctrl+A", "Select every regiment", func() -> void: cmd.select_all_military(), false, false))
	grid.add_child(_chip("Idle worker", ".", "Cycle idle workers", func() -> void: cmd.next_idle_worker(), false, false))
	grid.add_child(_chip("Recentre", "Home", "Fly to your keep (or your army in a field battle)", func() -> void: cmd.focus_home(), false, false))
	grid.add_child(_chip("Key map", "F1", "Show all controls", func() -> void: hud.show_help(true), false, false))
	_body.add_child(grid)
	var tip := Style.label("Right-drag: battle line · Alt+right-drag: direction of attack · Ctrl+right-drag: march path · hold Tab: orders", 15, Style.TEXT_DIM, &"italic")
	tip.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	tip.custom_minimum_size.x = W - 40
	_body.add_child(tip)


# =============================================================================
# regiments
# =============================================================================
func _build_regiments(regs: Array) -> void:
	var cmd: Node = hud.cmd
	var r: Regiment = regs[0]
	var d := r.def()
	if regs.size() == 1:
		var f := Game.faction(r.faction)
		var sub := "%s %s" % [f.cdef().get("adjective", "") if f else "", String(d.get("role", "infantry"))]
		if d.get("general", false):
			sub = "General's bodyguard"
		elif d.get("hero", false):
			sub = "Hero · " + sub
		if d.has("mount"):
			sub += " · " + String(d.mount).to_lower()
		_body.add_child(_header(hud.portraits.unit_tex(r.type), r.name, sub, Style.role_glyph(r.type)))
		_live["men"] = Style.label("", 17, Style.TEXT, &"body_bold")
		var row := HBoxContainer.new()
		row.add_child(_live["men"])
		_body.add_child(row)
		_body.add_child(_bar_row("hp", "Health", Style.GOOD))
		_body.add_child(_bar_row("morale", "Morale", Color(0.95, 0.80, 0.35)))
		if d.has("missile"):
			_body.add_child(_bar_row("ammo", "Ammo", Color(0.75, 0.80, 0.88)))
		else:
			_body.add_child(_bar_row("fatigue", "Vigour", Color(0.55, 0.68, 0.80)))
		var stats := HBoxContainer.new()
		stats.add_theme_constant_override("separation", 12)
		for pair in [["Atk", d.get("attack", 0)], ["Def", d.get("defense", 0)], ["Arm", d.get("armor", 0)], ["Chg", d.get("charge", 0)]]:
			var l := Style.label("%s %d" % [pair[0], int(pair[1])], 15, Style.TEXT_DIM, &"body_bold")
			stats.add_child(l)
		if d.has("missile"):
			stats.add_child(Style.label("Range %dm" % int(d.missile.range), 15, Style.TEXT_DIM, &"body_bold"))
		_body.add_child(stats)
	else:
		var men := 0
		var counts := {}
		for x: Regiment in regs:
			men += x.alive_count()
			counts[x.type] = int(counts.get(x.type, 0)) + 1
		var parts := []
		for t in counts:
			parts.append("%d %s" % [counts[t], Defs.unit(t).get("name", t)])
		_body.add_child(_header(null, "%d regiments" % regs.size(), "%d men under your banner" % men, "⚔"))
		var l := Style.label(", ".join(parts), 16, Style.TEXT, &"body")
		l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		l.custom_minimum_size.x = W - 40
		l.max_lines_visible = 3
		_body.add_child(l)
		_body.add_child(_bar_row("morale", "Morale", Color(0.95, 0.80, 0.35)))
	_body.add_child(Style.separator())
	var any_ranged := false
	var run := true
	var fire := true
	var guard := true
	var loose := true
	var wedge := true
	var line := true
	var column := true
	for x: Regiment in regs:
		if x.def().has("missile") and x.role() != &"siege":
			any_ranged = true
		run = run and x.user.get("ui.run", false)
		fire = fire and x.fire_at_will
		guard = guard and x.stance == Regiment.Stance.HOLD_GROUND
		loose = loose and x.loose
		var fm: StringName = cmd.formation_of(x)
		wedge = wedge and fm == &"wedge"
		line = line and fm == &"line" and not x.loose
		column = column and fm == &"column" and not x.loose
	var g := GridContainer.new()
	g.columns = 4
	g.add_theme_constant_override("h_separation", 4)
	g.add_theme_constant_override("v_separation", 4)
	g.add_child(_chip("» Run", "R", "Run to orders (double right-click also runs)", func() -> void: cmd.toggle_run(), run))
	if any_ranged:
		g.add_child(_chip("✖ Hold", "F", "Hold fire / fire at will (F)", func() -> void: cmd.toggle_fire(), not fire))
	g.add_child(_chip("⛨ Guard", "G", "Hold ground: never chase", func() -> void: cmd.toggle_guard(), guard))
	g.add_child(_chip("■ Halt", "H", "Stop where you stand", func() -> void: cmd.halt(), false, false))
	if not any_ranged:
		g.add_child(_chip("⌖ Follow", "T", "Camera follows the selection (O: cinematic orbit)", func() -> void: cmd.toggle_follow(), cmd.follow_selected))
	# formation presets
	g.add_child(_chip("▬ Line", "Z", "Line: a broad front, 3 ranks (2 for horse and archers)", func() -> void: cmd.set_formation(&"line"), line))
	g.add_child(_chip("▮ Column", "X", "Column: a narrow, deep block for roads, gaps and fords", func() -> void: cmd.set_formation(&"column"), column))
	g.add_child(_chip("▲ Wedge", "V", "Wedge: the point leads; cavalry punch through a line", func() -> void: cmd.set_formation(&"wedge"), wedge))
	g.add_child(_chip("❖ Loose", "L", "Loose order: fewer arrow casualties, weaker in melee", func() -> void: cmd.set_formation(&"loose"), loose))
	# ability, stance, camera, disband
	if any_ranged:
		var fa: Dictionary = cmd.fire_arrow_state()
		var fb := _chip("☄ Fire %d" % int(fa.ammo), "", "Fire arrows (Ctrl+F): set thatch, brush and siege works alight. %d volleys left." % int(fa.ammo),
			func() -> void: cmd.toggle_fire_arrows(), int(fa.on) > 0)
		fb.disabled = int(fa.ammo) <= 0
		if int(fa.ammo) > 0:
			fb.add_theme_color_override("font_color", Color(1.0, 0.68, 0.32))
		_live["fire_arrows"] = fb
		g.add_child(fb)
	var st_name: String = cmd.stance_name(r)
	g.add_child(_chip("⛉ " + st_name, "K", "Stance (K): Aggressive charges foes that come near · Defensive holds and fights back · Skirmish keeps missile troops at range", func() -> void: cmd.cycle_stance(), false, false))
	if any_ranged:
		g.add_child(_chip("⌖ Follow", "T", "Camera follows the selection (O: cinematic orbit)", func() -> void: cmd.toggle_follow(), cmd.follow_selected))
	g.add_child(_chip("✖ Disband", "", "Disband (press Delete twice)", func() -> void: cmd.disband(), false, false))
	_body.add_child(g)
	var emb := Button.new()
	emb.text = "⚔  Take the Field  ·  B"
	emb.tooltip_text = "Embody a soldier of this regiment and fight in person.\nOr double-click any of your men on the field to fight as him."
	emb.focus_mode = Control.FOCUS_NONE
	emb.custom_minimum_size = Vector2(0, 40)
	emb.add_theme_font_override("font", Style.font(&"title_bold"))
	emb.add_theme_font_size_override("font_size", 18)
	Style.make_primary(emb)
	emb.pressed.connect(func() -> void: cmd.embody_selected())
	_body.add_child(emb)


# =============================================================================
# workers: build menu
# =============================================================================
func _build_workers(ws: Array) -> void:
	var f := Game.player()
	var wd := Defs.unit(ws[0].type)
	var idle := 0
	for s: Soldier in ws:
		if s.job.is_empty() and not s.has_goal:
			idle += 1
	var sub := "%d idle · choose a building, then place it" % idle if idle > 0 else "Choose a building, then place it"
	var title: String = "%s ×%d" % [wd.get("name", "Worker"), ws.size()] if ws.size() > 1 else String(wd.get("name", "Worker"))
	_body.add_child(_header(hud.portraits.unit_tex(ws[0].type), title, sub, "⚒"))
	var grid := GridContainer.new()
	grid.columns = 7
	grid.add_theme_constant_override("h_separation", 4)
	grid.add_theme_constant_override("v_separation", 4)
	var culture: StringName = f.culture if f else &"crusader"
	for t in Defs.buildings_of(culture):
		var bd := Defs.building(t)
		var tt: StringName = t
		var tip := func() -> Control:
			var extra := ""
			if bd.has("pop"):
				extra = "+%d population. " % int(bd.pop)
			if bd.has("trains"):
				var names := []
				for u in bd.trains:
					names.append(Defs.unit(u).get("name", u))
				extra += "Trains: " + ", ".join(names)
			var lim: int = bd.get("limit", 0)
			if lim > 0:
				extra += ("  " if extra != "" else "") + "Limit %d." % lim
			return _tooltip_box(bd.get("name", tt), bd.get("cost", {}), bd.get("desc", ""), extra)
		var b := _icon_button(hud.portraits.building_tex(t), "⌂", 58.0, tip, func() -> void: hud.cmd.start_placement(tt))
		grid.add_child(b)
		_build_btns.append({"btn": b, "type": t})
	_body.add_child(grid)


# =============================================================================
# building
# =============================================================================
func _build_building(b: Building) -> void:
	var d := b.def()
	var f := Game.faction(b.faction)
	var mine := b.faction == Game.player_id()
	var sub := (f.name if f else "Neutral") if not mine else String(d.get("role", "")).capitalize()
	_body.add_child(_header(hud.portraits.building_tex(b.type), d.get("name", b.type), sub, "⌂"))
	_body.add_child(_bar_row("bhp", "Walls", Style.GOOD))
	_live["bstatus"] = Style.label("", 16, Style.TEXT, &"body_bold")
	_body.add_child(_live["bstatus"])
	if not mine:
		var l := Style.label("Right-click with soldiers selected to attack it.", 16, Style.TEXT_DIM, &"italic")
		_body.add_child(l)
		return
	var trains: Array = d.get("trains", [])
	if not trains.is_empty():
		var grid := GridContainer.new()
		grid.columns = 6
		grid.add_theme_constant_override("h_separation", 4)
		grid.add_theme_constant_override("v_separation", 4)
		for u in trains:
			var ud := Defs.unit(u)
			var uu: StringName = u
			var tip := func() -> Control:
				var extra := "%d men · %ds" % [Defs.regiment_size(uu, Game.setup.army_scale if Game.setup else 1.0), int(ud.get("time", 30))]
				var lim: int = ud.get("limit", 0)
				if lim > 0:
					extra += " · limit %d" % lim
				return _tooltip_box(ud.get("name", uu), ud.get("cost", {}), ud.get("desc", ""), extra)
			var btn := _icon_button(hud.portraits.unit_tex(u), Style.role_glyph(u), 62.0, tip, func() -> void: hud.cmd.train(b, uu))
			grid.add_child(btn)
			_train_btns.append({"btn": btn, "unit": u})
		_body.add_child(grid)
	var ups: Array = d.get("upgrades", [])
	if not ups.is_empty():
		var h := HBoxContainer.new()
		h.add_theme_constant_override("separation", 4)
		for up in ups:
			var udef: Dictionary = Defs.UPGRADES.get(up, {})
			var upn: StringName = up
			var done: bool = f and int(f.upgrades.get(up, 0)) > 0
			var c := _chip(("✓ " if done else "⚒ ") + String(udef.get("name", up)), "", "Research", func() -> void: hud.cmd.research(b, upn), false, false)
			c.disabled = done
			h.add_child(c)
		_body.add_child(h)
	if not trains.is_empty():
		_queue_box = HBoxContainer.new()
		_queue_box.add_theme_constant_override("separation", 3)
		_queue_box.custom_minimum_size.y = 46
		_body.add_child(_queue_box)
		var hint := Style.label("Right-click the ground to set the rally point", 14, Style.TEXT_DIM, &"italic")
		_body.add_child(hint)


func _rebuild_queue(b: Building) -> void:
	if _queue_box == null:
		return
	for c in _queue_box.get_children():
		_queue_box.remove_child(c)
		c.queue_free()
	if b.queue.is_empty():
		return
	var ql := Style.label("Queue", 14, Style.TEXT_DIM, &"italic")
	ql.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_queue_box.add_child(ql)
	for i in b.queue.size():
		var e: Dictionary = b.queue[i]
		var idx := i
		var box := VBoxContainer.new()
		box.add_theme_constant_override("separation", 1)
		var btn: Button
		if e.has("upgrade"):
			var up: StringName = e.upgrade
			var uname: String = Defs.UPGRADES.get(up, {}).get("name", String(up))
			btn = _icon_button(null, "⚒", 40.0,
				func() -> Control: return _tooltip_box(uname, {}, "Research · click to cancel and refund"),
				func() -> void: hud.cmd.cancel_train(b, idx))
		else:
			var u: StringName = e.get("unit", &"")
			btn = _icon_button(hud.portraits.unit_tex(u), Style.role_glyph(u), 40.0,
				func() -> Control: return _tooltip_box(Defs.unit(u).get("name", u), {}, "Click to cancel and refund"),
				func() -> void: hud.cmd.cancel_train(b, idx))
		box.add_child(btn)
		var pb := ProgressBar.new()
		pb.show_percentage = false
		pb.custom_minimum_size = Vector2(40, 5)
		pb.max_value = 1.0
		pb.step = 0.001
		pb.value = 0.0
		pb.mouse_filter = Control.MOUSE_FILTER_IGNORE
		box.add_child(pb)
		_queue_box.add_child(box)
		if i == 0:
			_live["qprog"] = pb
		if i >= 9:
			break


# =============================================================================
# live refresh
# =============================================================================
func _process(delta: float) -> void:
	var t0 := Time.get_ticks_usec()
	_tick(delta)
	UiProf.add(&"context", t0)


func _tick(delta: float) -> void:
	if hud == null or hud.cmd == null:
		return
	_t -= delta
	if _t > 0.0:
		return
	_t = 0.2
	var cmd: Node = hud.cmd
	var f := Game.player()
	match _mode:
		&"regiments":
			var regs: Array = cmd.alive_selected()
			if regs.is_empty():
				return
			var r: Regiment = regs[0]
			if regs.size() == 1:
				var n := 0
				var hp := 0.0
				var ammo := 0
				for s in r.soldiers:
					if s.alive:
						n += 1
						hp += s.hp / maxf(1.0, s.max_hp)
						ammo += s.ammo
				var st := ""
				if r.routing:
					st = "  ·  ROUTING"
				elif r.engaged:
					st = "  ·  Engaged"
				(_live["men"] as Label).text = "%d / %d men  ·  %d kills%s" % [n, r.initial_size, r.kills, st]
				(_live["men"] as Label).add_theme_color_override("font_color", Style.BAD if r.routing else Style.TEXT)
				(_live["hp"] as ProgressBar).value = hp / maxf(1.0, n) if r.siege_engine == null else r.siege_engine.hp / maxf(1.0, r.siege_engine.max_hp)
				(_live["morale"] as ProgressBar).value = clampf(r.morale, 0.0, 1.0)
				if _live.has("ammo"):
					var mx := float(r.def().missile.get("ammo", 1)) * maxi(1, n)
					(_live["ammo"] as ProgressBar).value = ammo / mx
				if _live.has("fatigue"):
					(_live["fatigue"] as ProgressBar).value = 1.0 - r.fatigue
				_refresh_fire_chip(cmd)
				_refresh_portrait(hud.portraits.unit_tex(r.type))
			else:
				var m := 0.0
				for x: Regiment in regs:
					m += x.morale
				(_live["morale"] as ProgressBar).value = clampf(m / regs.size(), 0.0, 1.0)
				_refresh_fire_chip(cmd)
		&"workers":
			for e in _build_btns:
				var t: StringName = e.type
				var bd := Defs.building(t)
				var btn: Button = e.btn
				var afford := f == null or f.can_afford(bd.get("cost", {}))
				var lim: int = bd.get("limit", 0)
				var capped: bool = lim > 0 and int(cmd.building_count(t)) >= lim
				btn.disabled = capped
				btn.modulate = Color(1, 1, 1) if afford else Color(1, 0.55, 0.5)
				if btn.icon == null:
					var tex: Texture2D = hud.portraits.building_tex(t)
					if tex:
						btn.icon = tex
						btn.text = ""
		&"building":
			var b: Building = cmd.selected_building
			if b == null or not b.alive:
				return
			(_live["bhp"] as ProgressBar).value = b.hp / maxf(1.0, b.max_hp)
			var st := ""
			if not b.complete:
				st = "Under construction · %d%%  (%d builders)" % [int(b.progress * 100.0), b.builders.size()]
			elif b.fire > 0.05:
				st = "Burning!"
			elif b.damage_stage >= 1:
				st = "Damaged · %d / %d" % [int(b.hp), int(b.max_hp)]
			else:
				st = "%d / %d" % [int(b.hp), int(b.max_hp)]
			if b.garrison.size() > 0:
				st += "  ·  Garrison %d" % b.garrison.size()
			(_live["bstatus"] as Label).text = st
			(_live["bstatus"] as Label).add_theme_color_override("font_color", Style.BAD if b.fire > 0.05 else Style.TEXT)
			for e in _train_btns:
				var u: StringName = e.unit
				var btn: Button = e.btn
				var ud := Defs.unit(u)
				var afford := f == null or f.can_afford(ud.get("cost", {}))
				var lim: int = ud.get("limit", 0)
				btn.disabled = not b.complete or (lim > 0 and cmd.unit_count(u) >= lim)
				btn.modulate = Color(1, 1, 1) if afford else Color(1, 0.55, 0.5)
				if btn.icon == null:
					var tex: Texture2D = hud.portraits.unit_tex(u)
					if tex:
						btn.icon = tex
						btn.text = ""
			var sig := ""
			for q in b.queue:
				sig += String(q.get("unit", q.get("upgrade", ""))) + ","
			if sig != _queue_sig:
				_queue_sig = sig
				_rebuild_queue(b)
			if _live.has("qprog") and is_instance_valid(_live["qprog"]) and not b.queue.is_empty():
				var q0: Dictionary = b.queue[0]
				(_live["qprog"] as ProgressBar).value = float(q0.get("t", 0.0)) / maxf(0.01, float(q0.get("total", 1.0)))
			_refresh_portrait(hud.portraits.building_tex(b.type))
		&"none":
			var regs: Array = cmd.my_regiments()
			var men := 0
			for r: Regiment in regs:
				men += r.alive_count()
			if _live.has("none_Regiments"):
				(_live["none_Regiments"] as Label).text = str(regs.size())
				(_live["none_Soldiers"] as Label).text = str(men)
				(_live["none_Workers"] as Label).text = str(cmd.my_workers().size())


func _refresh_fire_chip(cmd: Node) -> void:
	if not _live.has("fire_arrows") or not is_instance_valid(_live["fire_arrows"]):
		return
	var fb: Button = _live["fire_arrows"]
	var fa: Dictionary = cmd.fire_arrow_state()
	fb.text = "☄ Fire %d" % int(fa.ammo)
	fb.disabled = int(fa.ammo) <= 0
	fb.set_pressed_no_signal(int(fa.on) > 0)


func _refresh_portrait(tex: Texture2D) -> void:
	if tex == null or not _live.has("portrait"):
		return
	var frame: PanelContainer = _live["portrait"]
	if frame.get_child_count() > 0 and frame.get_child(0) is TextureRect:
		return
	for c in frame.get_children():
		c.queue_free()
	frame.add_child(Style.icon_rect(tex, 72))
