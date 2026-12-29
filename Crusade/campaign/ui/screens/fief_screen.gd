extends "res://campaign/ui/screens/screen.gd"
## Settlement screen (entering a fief, or inspecting one from afar).
## Left: Bannerlord-style menu over the town painting (name, owner, situation, actions:
## construction, recruitment, garrison, buy food, wait, besiege / assault / raid, leave).
## Right: Age-of-Empires panel: the fief's stock and production, the build queue with progress,
## building cards (level, cost, days, effect, why not), the recruit pool (1 / 5 / all) and
## garrison transfers. Hostile places show an intelligence report instead.

var settlement: Settlement
var remote := false                     ## opened from the kingdom screen / order menu
var tab := -1
var _tabs: Array = []                   ## [[name, builder Callable]]
var _right: VBoxContainer
var _content: VBoxContainer
var _tabstrip: HBoxContainer
var _left_actions: VBoxContainer
var _rel: StringName = &"neutral"
## Daily refreshes rebuild the open tab only when what it shows changed (rebuilding the
## construction grid costs ~20 ms): _sig is the structure the tab was built from; numbers
## that tick every day (purse, stores, build progress) are refreshed in place or at most
## every SOFT_MS of real time.
const SOFT_MS := 4000
var _sig := ""
var _soft_sig := ""
var _built_ms := 0
var _live_meter: ProgressBar = null
var _live_left: Label = null
var _live_reason := {}                  ## building type -> its "Needs 40 more wood" label
static var _digits: RegEx


const WIN := Rect2(566, 34, 1320, 296)     ## the framed view of the town painting (own / allied)
const WIN_TALL := Rect2(566, 34, 1320, 560)  ## foreign places: a bigger view, a short report below
var _win := WIN


func _build() -> void:
	var s := settlement
	if s == null or state == null:
		return
	_rel = Kit.relation(state, s.faction, s.owner)
	_win = WIN if _friendly() else WIN_TALL
	var art := Kit.town_art(s)
	if art:
		add_child(Kit.painting(art, Color(0.62, 0.60, 0.58)))
		var crisp := TextureRect.new()
		crisp.texture = _crop(art, _win.size, 0.3)
		crisp.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		crisp.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
		crisp.position = _win.position
		crisp.size = _win.size
		crisp.mouse_filter = Control.MOUSE_FILTER_IGNORE
		add_child(crisp)
	else:
		add_backdrop()
	# caption over the painting
	var strip := Kit.shade(0.0, 0.85)
	strip.set_anchors_and_offsets_preset(Control.PRESET_TOP_LEFT)
	strip.position = _win.position + Vector2(0, _win.size.y - 150)
	strip.size = Vector2(_win.size.x, 150)
	add_child(strip)
	var cap := Kit.vbox(-6)
	cap.position = _win.position + Vector2(34, _win.size.y - 128)
	add_child(cap)
	var t := Style.title(s.name, 54)
	cap.add_child(t)
	var sub := Kit.hbox(14)
	cap.add_child(sub)
	sub.add_child(Style.label("%s of the %s" % [Kit.kind_name(s), Kit.faction_name(state, s.faction)], 20, Style.TEXT, &"italic"))
	var fl := Kit.realm_flavour(state.faction(s.faction).key if state.faction(s.faction) else &"", Kit.faction_culture(state, s.faction), 22)
	sub.add_child(fl)
	# sit the caption on the bottom edge of the view whatever the title font's line height
	cap.position.y = _win.end.y - cap.get_combined_minimum_size().y - 16
	var frame := Panel.new()
	var fb: StyleBox = Style.panel_box(0).duplicate()
	fb.set("frame_center", false)
	frame.add_theme_stylebox_override("panel", fb)
	frame.position = _win.position - Vector2(6, 6)
	frame.size = _win.size + Vector2(12, 12)
	frame.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(frame)
	_build_left()
	_build_right()


## Region of a painting with the target aspect, biased towards the top by `bias` (0 top .. 0.5 centre).
func _crop(tex: Texture2D, target: Vector2, bias: float) -> Texture2D:
	var ts := tex.get_size()
	var ar := target.x / maxf(1.0, target.y)
	var region := Rect2(Vector2.ZERO, ts)
	if ts.x / ts.y < ar:
		var h := ts.x / ar
		region = Rect2(0, (ts.y - h) * bias * 2.0, ts.x, h)
	else:
		var w := ts.y * ar
		region = Rect2((ts.x - w) * 0.5, 0, w, ts.y)
	var at := AtlasTexture.new()
	at.atlas = tex
	at.region = region
	return at


func refresh() -> void:
	if not is_inside_tree() or settlement == null:
		return
	if _sig != "" and _signature() == _sig:
		_update_live()
		if _soft_signature() == _soft_sig or Time.get_ticks_msec() - _built_ms < SOFT_MS:
			return
	_fill_actions()
	_show_tab(tab)


## What the actions and the open tab are built from, without the numbers that change daily.
func _signature() -> String:
	var s := settlement
	var p := me()
	var parts: Array = [tab, _rel, _present(), p.state if p else &"", s.faction, s.owner, s.siege.is_empty(),
		s.raided_until <= state.day, bool(s.user.get("auto", false))]
	for q: Dictionary in s.build_queue:
		parts.append([q.get("type", &""), q.get("level", 1), q.get("days", 0.0)])
	var name_: String = String(_tabs[tab][0]) if tab >= 0 and tab < _tabs.size() else ""
	if name_ == "Construction" and sim:
		var have := _have()
		for o: Dictionary in sim.buildings_for(s):
			var afford := []
			var cost: Dictionary = o.get("cost", {})
			for k in cost:
				afford.append(float(have.get(k, have.get(String(k), 0.0))) >= float(cost[k]))
			parts.append([o.get("type", &""), o.get("level", 0), o.get("ok", false), o.get("queued", false),
				_no_digits(String(o.get("reason", ""))), afford])
	elif name_ == "Recruitment":
		for o: Dictionary in _recruit_opts():
			parts.append([o.get("unit", &""), o.get("count", 0), o.get("ok", false), _no_digits(String(o.get("reason", "")))])
		parts.append(p.size() if p else 0)
	elif name_ == "Garrison":
		parts.append(str(p.troops) if p else "")
		parts.append(str(s.garrison))
		parts.append(s.militia)
	return str(parts)


## Numbers the tab shows that tick every day (rebuilt at most every SOFT_MS).
func _soft_signature() -> String:
	var l := state.player()
	var name_: String = String(_tabs[tab][0]) if tab >= 0 and tab < _tabs.size() else ""
	if name_ == "Construction":
		return ""                      # its only daily number (progress) is updated in place
	return str([int(l.gold) if l else 0, settlement.stock, settlement.production])


static func _no_digits(t: String) -> String:
	if _digits == null:
		_digits = RegEx.create_from_string("[0-9]+")
	return _digits.sub(t, "#", true)


## Daily numbers of the construction tab (first project's progress, the "needs ... more"
## lines), set in place instead of rebuilding the tab.
func _update_live() -> void:
	if not _live_reason.is_empty() and sim:
		for o: Dictionary in sim.buildings_for(settlement):
			var lb: Label = _live_reason.get(StringName(o.get("type", &"")))
			if is_instance_valid(lb):
				lb.text = String(o.get("reason", ""))
	if not is_instance_valid(_live_meter) or settlement.build_queue.is_empty():
		return
	var q: Dictionary = settlement.build_queue[0]
	var days := float(q.get("days", 0.0))
	var prog := float(q.get("progress", 0.0))
	var frac := clampf(prog / days if days > 0.0 else prog, 0.0, 1.0)
	_live_meter.value = frac
	_live_meter.tooltip_text = "%s done" % Kit.pct(frac)
	if is_instance_valid(_live_left):
		_live_left.text = "%s left" % Kit.days_text(maxf(0.0, days * (1.0 - frac)))


func on_settlement_changed(s: Settlement) -> void:
	if s == settlement:
		refresh()


func _present() -> bool:
	var p := me()
	if p == null or settlement == null:
		return false
	return p.settlement == settlement.id or p.pos.distance_to(settlement.pos) < 3.0


func _mine() -> bool:
	return _rel == &"self"


func _friendly() -> bool:
	return _rel == &"self" or _rel == &"ally"


# =============================================================================
# Left: the menu
# =============================================================================
func _build_left() -> void:
	var s := settlement
	var p := Kit.panel(22)
	p.position = Vector2(34, 34)
	p.size = Vector2(504, 1012)
	p.custom_minimum_size = Vector2(504, 1012)
	add_child(p)
	var v := Kit.vbox(10)
	p.add_child(v)
	var head := Kit.hbox(14)
	v.add_child(head)
	head.add_child(Style.icon_rect(Kit.crest_of(state, s.faction), 74))
	var tv := Kit.vbox(0)
	tv.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	tv.alignment = BoxContainer.ALIGNMENT_CENTER
	head.add_child(tv)
	var kind := "Your %s" % Kit.kind_name(s).to_lower() if _mine() else Kit.kind_name(s)
	tv.add_child(Style.title(kind, 30))
	var own := Style.label(("Held by %s" % Kit.owner_name(state, s)) if not _mine() else "Held by you", 17, Style.TEXT, &"body_bold")
	tv.add_child(own)
	if not _mine():
		tv.add_child(Style.label(Kit.relation_text(_rel), 16, Kit.relation_color(_rel), &"italic"))
	v.add_child(Style.divider(0.85))
	var desc := Kit.wrap(_describe(), 18, Style.TEXT, &"body", 450)
	v.add_child(desc)
	v.add_child(_status_grid())
	v.add_child(Kit.gap(0, 4))
	v.add_child(Kit.heading("What will you do?", 17))
	_left_actions = Kit.vbox(6)
	v.add_child(_left_actions)
	_fill_actions()


func _describe() -> String:
	var s := settlement
	var lines := []
	var what := Kit.kind_name(s).to_lower()
	var pr := "thriving" if s.prosperity > 0.75 else ("prosperous" if s.prosperity > 0.5 else ("struggling" if s.prosperity > 0.25 else "impoverished"))
	if s.is_fief():
		var walls: String = ["no walls to speak of", "a palisade and towers", "strong stone walls", "great concentric walls"][clampi(s.walls, 0, 3)]
		lines.append("%s is a %s with %s. Its lands are %s." % [s.name, what, walls, pr])
	else:
		var b := state.settlement(s.bound_to)
		lines.append("%s is a %s village%s." % [s.name, pr, (" that pays its dues to %s" % b.name) if b else ""])
	if not s.siege.is_empty():
		lines.append("Enemy tents ring the walls: the place is under siege.")
	if s.raided_until > state.day:
		lines.append("Burnt fields and empty barns: it was raided and will recover in %s." % Kit.days_text(s.raided_until - state.day))
	if _mine():
		lines.append("This is your fief. Your steward awaits orders." if _present() else "Your steward sends word from afar; recruiting needs your presence.")
	elif _rel == &"ally":
		lines.append("The banners of your realm fly here. You are welcome.")
	elif _rel == &"enemy":
		lines.append("It belongs to your enemies. The gates are shut against you.")
	elif _rel == &"truce":
		lines.append("A truce holds with its masters, for now.")
	return " ".join(lines)


func _status_grid() -> GridContainer:
	var s := settlement
	var g := GridContainer.new()
	g.columns = 2
	g.add_theme_constant_override("h_separation", 18)
	g.add_theme_constant_override("v_separation", 4)
	g.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_grid_meter(g, "Prosperity", s.prosperity, Style.GOOD.lerp(Style.GOLD, 0.4))
	_grid_meter(g, "Loyalty", s.loyalty, Style.ACCENT_BRIGHT.lerp(Style.GOLD, 0.3))
	if s.is_fief():
		_grid_text(g, "Garrison", "%d men" % s.troops_total() if _friendly() or _present() else "~%d men" % (int(round(s.troops_total() / 10.0)) * 10))
		_grid_text(g, "Walls", "%s%s" % [["None", "Palisade", "Stone", "Great walls"][clampi(s.walls, 0, 3)], "  (breached)" if s.wall_hp < 0.5 else ""])
	_grid_text(g, "Population", Kit.fmt(s.population))
	return g


func _grid_meter(g: GridContainer, name_: String, v: float, col: Color) -> void:
	g.add_child(Style.label(name_, 16, Style.TEXT_DIM, &"body"))
	var h := Kit.hbox(8)
	h.add_child(Kit.meter(v, col, 200, 8))
	h.add_child(Style.label(Kit.pct(v), 15, Style.TEXT, &"body_bold"))
	g.add_child(h)


func _grid_text(g: GridContainer, name_: String, v: String) -> void:
	g.add_child(Style.label(name_, 16, Style.TEXT_DIM, &"body"))
	g.add_child(Style.label(v, 16, Style.TEXT, &"body_bold"))


func _fill_actions() -> void:
	if _left_actions == null:
		return
	Kit.clear(_left_actions)
	var s := settlement
	var p := me()
	var present := _present()
	var besieging: bool = p != null and (p.state == &"besiege" or (not s.siege.is_empty() and p.id in s.siege.get("parties", [])))
	if _friendly():
		if s.is_fief() and _mine():
			_action("⚒", "Manage construction", _pick_tab.bind("Construction"), true)
		if not _recruit_opts().is_empty() or s.is_fief():
			_action("⚔", "Recruit troops", _pick_tab.bind("Recruitment"), true, "" if present else "Ride there to recruit")
		if s.is_fief() and _mine():
			_action("♜", "Manage the garrison", _pick_tab.bind("Garrison"), true, "" if present else "Ride there to move troops")
		if not s.is_fief() and present:
			if sim != null and sim.has_method("buy_food"):
				_action("⚘", "Buy food for the warband", _buy_food, true, "Five days of bread and fodder for your men")
		if present:
			_action("⌛", "Wait here a while", _wait, true, "Rest your men; time passes (the screen closes)")
	elif _rel == &"enemy" and p:
		if s.is_fief():
			if besieging:
				var can := sim != null and sim.has_method("assault")
				_action("⚔", "Assault the walls", _assault, true, "" if can else "")
				_action("⚑", "Lift the siege", _leave, true)
			else:
				_action("♜", "Besiege %s" % s.name, _besiege, true, "Surround the walls and starve or storm it")
		else:
			_action("♨", "Raid the village", _raid, s.raided_until <= state.day,
				"Burn and loot it: food and gold for you, hatred from its lord" if s.raided_until <= state.day else "There is nothing left to take")
	if s.is_fief() and _mine() and sim and sim.has_method("set_fief_auto"):
		var on := bool(s.user.get("auto", false))
		_action("⚙", "Steward: %s" % ("runs the fief" if on else "awaits your orders"), _toggle_steward, true,
			"Let your steward build and keep the garrison himself while you campaign" if not on else "Take back the running of the fief")
	_action("☰", "Overview" if _friendly() else "Scouts' report", _pick_tab.bind("Overview" if _friendly() else "Scouts' report"), true)
	if present and not remote and not (_rel == &"enemy" and besieging):
		_action("➜", "Leave", _leave, true)
	else:
		_action("✕", "Close", close, true)


func _action(glyph: String, text: String, cb: Callable, enabled := true, tip := "") -> void:
	var b := Kit.button("", cb, 19, tip)
	b.custom_minimum_size = Vector2(0, 50)
	b.alignment = HORIZONTAL_ALIGNMENT_LEFT
	b.disabled = not enabled
	b.text = "        " + text
	var g := Style.label(glyph, 21, Style.GOLD_BRIGHT if enabled else Style.TEXT_DIM, &"symbols")
	g.position = Vector2(16, 10)
	b.add_child(g)
	_left_actions.add_child(b)


# =============================================================================
# Right: Age-of-Empires management
# =============================================================================
func _build_right() -> void:
	var s := settlement
	_tabs.clear()
	if _friendly():
		if s.is_fief() and _mine():
			_tabs.append(["Construction", _tab_construction])
		if s.is_fief() or not _recruit_opts().is_empty():
			_tabs.append(["Recruitment", _tab_recruit])
		if s.is_fief() and _mine():
			_tabs.append(["Garrison", _tab_garrison])
	_tabs.append(["Overview" if _friendly() else "Scouts' report", _tab_overview])
	var p := Kit.panel(22)
	p.position = Vector2(_win.position.x, _win.end.y + 18)
	p.custom_minimum_size = Vector2(_win.size.x, 1046 - _win.end.y - 18)
	p.size = p.custom_minimum_size
	add_child(p)
	_right = Kit.vbox(10)
	p.add_child(_right)
	var top := Kit.hbox(10)
	_right.add_child(top)
	var names := []
	for t: Array in _tabs:
		names.append(t[0])
	_tabstrip = Kit.tabs(names, _show_tab, 0, 18)
	_tabstrip.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	top.add_child(_tabstrip)
	top.add_child(Kit.close_button(close))
	if _mine() and s.is_fief():
		_right.add_child(_stock_bar())
	_right.add_child(Style.divider(0.7))
	_content = Kit.vbox(10)
	_content.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_right.add_child(_content)
	_show_tab(0)


func _pick_tab(name_: String) -> void:
	for i in _tabs.size():
		if String(_tabs[i][0]) == name_:
			(_tabstrip.get_child(i) as Button).button_pressed = true
			_show_tab(i)
			return


func _show_tab(i: int) -> void:
	if _content == null or _tabs.is_empty():
		return
	tab = clampi(i, 0, _tabs.size() - 1)
	Kit.clear(_content)
	_live_meter = null
	_live_left = null
	_live_reason.clear()
	var cb: Callable = _tabs[tab][1]
	cb.call()
	_sig = _signature()
	_soft_sig = _soft_signature()
	_built_ms = Time.get_ticks_msec()


func _stock_bar() -> Control:
	var s := settlement
	var c := Kit.inset(10)
	var h := Kit.hbox(26)
	c.add_child(h)
	h.add_child(Style.label("Stores", 17, Style.TEXT_DIM, &"roman_bold"))
	var inc: Dictionary = sim.call("fief_income", s) if sim and sim.has_method("fief_income") and s.is_fief() else {}
	for k: StringName in Defs.RESOURCES:
		var amt := float(s.stock.get(k, s.stock.get(String(k), 0.0)))
		var rate := float(s.production.get(k, s.production.get(String(k), 0.0)))
		if not inc.is_empty():
			var key := &"coffers" if k == &"gold" else k
			rate = float(inc.get(key, rate))
		h.add_child(Kit.res_stat(k, amt, rate, 19))
	h.add_child(Kit.expand())
	if inc.has(&"gold"):
		var g := float(inc[&"gold"])
		h.add_child(Kit.stat("⚖", Kit.signed(g, 0) + " / day", "Taxes and rents to you, less the garrison's wages:\n" + _ledger(inc), 17,
			Style.GOOD if g >= 0.0 else Style.BAD))
	var l := state.player()
	if l:
		h.add_child(Kit.stat(Style.res_icon(&"gold"), Kit.fmt(l.gold), "Your purse", 19, Style.GOLD_BRIGHT))
	return c


func _ledger(inc: Dictionary) -> String:
	var out := []
	for ln: Variant in inc.get("lines", []):
		if ln is Array and (ln as Array).size() >= 2:
			out.append("%s  %s" % [String(ln[0]), Kit.signed(float(ln[1]), 1)])
	return "\n".join(out)


# --- construction --------------------------------------------------------------------
func _tab_construction() -> void:
	var s := settlement
	var opts: Array = sim.buildings_for(s) if sim else []
	# queue
	_content.add_child(Kit.heading("Under construction", 17))
	if s.build_queue.is_empty():
		_content.add_child(Style.label("Nothing is being built. The masons await your orders.", 17, Style.TEXT_DIM, &"italic"))
	else:
		var qh := Kit.hbox(10)
		_content.add_child(qh)
		for i in s.build_queue.size():
			qh.add_child(_queue_item(s.build_queue[i], opts, i))
	_content.add_child(Kit.gap(0, 4))
	_content.add_child(Kit.heading("Buildings", 17))
	if opts.is_empty():
		_content.add_child(Kit.wrap("Your steward has drawn up no plans for %s yet. (The campaign simulation offers no buildings here.)" % s.name,
			17, Style.TEXT_DIM, &"italic"))
		return
	var grid := GridContainer.new()
	grid.columns = 3
	grid.add_theme_constant_override("h_separation", 10)
	grid.add_theme_constant_override("v_separation", 10)
	for o: Dictionary in opts:
		grid.add_child(_building_card(o))
	_content.add_child(Kit.scroll(grid))


func _bname(type: StringName, opts: Array) -> String:
	for o: Dictionary in opts:
		if StringName(o.get("type", &"")) == type:
			return String(o.get("name", type))
	var d := Defs.building(type)
	return String(d.get("name", String(type).capitalize()))


## One project of the build queue. `progress` is in days of work done out of `days` (only the
## first project is worked on); a bare 0..1 fraction is accepted too.
func _queue_item(q: Dictionary, opts: Array, index: int) -> Control:
	var c := Kit.card(index == 0, index == 0)
	c.custom_minimum_size = Vector2(340, 0)
	var row := Kit.hbox(10)
	c.add_child(row)
	var type := StringName(q.get("type", &""))
	row.add_child(_building_thumb(type, 52))
	var v := Kit.vbox(4)
	v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(v)
	var lvl := int(q.get("level", 1))
	var nm := _level_name(type, lvl, opts)
	v.add_child(Style.label(nm, 17, Style.GOLD_BRIGHT, &"body_bold"))
	var days := float(q.get("days", 0.0))
	var prog := float(q.get("progress", 0.0))
	var frac := prog / days if days > 0.0 else clampf(prog, 0.0, 1.0)
	frac = clampf(frac, 0.0, 1.0)
	var h := Kit.hbox(8)
	v.add_child(h)
	if index == 0:
		_live_meter = Kit.meter(frac, Style.GOLD, 150, 10, "%s done" % Kit.pct(frac))
		h.add_child(_live_meter)
		_live_left = Style.label("%s left" % Kit.days_text(maxf(0.0, days * (1.0 - frac))), 15, Style.TEXT, &"body")
		h.add_child(_live_left)
	else:
		h.add_child(Style.label("Waiting for the masons  ·  %s" % Kit.days_text(days), 15, Style.TEXT_DIM, &"italic"))
	if _mine() and sim and sim.has_method("cancel_build"):
		var x := Kit.glyph_button("✕", _cancel_build.bind(index), "Cancel (three quarters of the materials come back)", 15, 34)
		x.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
		row.add_child(x)
	return c


## Name of a building at a level: from the fief rules' per-culture names when they exist.
func _level_name(type: StringName, lvl: int, opts: Array) -> String:
	var names := Kit.building_names(type, settlement.culture)
	if lvl >= 1 and lvl <= names.size():
		return String(names[lvl - 1])
	return "%s, level %d" % [_bname(type, opts), lvl]


func _cancel_build(index: int) -> void:
	if sim and sim.has_method("cancel_build") and bool(sim.call("cancel_build", settlement, index)):
		toast("Work stopped. The masons return most of the materials.", &"info")
	else:
		toast("Cancel the higher level first.", &"bad")
	refresh()


func _building_card(o: Dictionary) -> Control:
	var s := settlement
	var type := StringName(o.get("type", &""))
	var lvl := int(o.get("level", 0))
	var mx := int(o.get("max_level", 1))
	var ok := bool(o.get("ok", false))
	var queued := bool(o.get("queued", false))
	for q: Dictionary in s.build_queue:
		if StringName(q.get("type", &"")) == type:
			queued = true
	var c := Kit.card(lvl > 0, queued)
	c.custom_minimum_size = Vector2(398, 0)
	var v := Kit.vbox(6)
	c.add_child(v)
	var h := Kit.hbox(10)
	v.add_child(h)
	h.add_child(_building_thumb(type, 84))
	var tv := Kit.vbox(2)
	tv.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	h.add_child(tv)
	var cur_name := String(o.get("current_name", ""))
	var next_name := String(o.get("name", String(type).capitalize()))
	var nm := Style.label(cur_name if lvl > 0 and cur_name != "" else next_name, 19, Style.GOLD_BRIGHT, &"title_bold")
	nm.clip_text = true
	nm.tooltip_text = String(o.get("desc", ""))
	nm.mouse_filter = Control.MOUSE_FILTER_PASS
	tv.add_child(nm)
	var pips := Kit.hbox(3)
	for i in mx:
		var pip := ColorRect.new()
		pip.custom_minimum_size = Vector2(16, 6)
		pip.color = Style.GOLD if i < lvl else Color(Style.GOLD_DIM, 0.35)
		pip.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		pips.add_child(pip)
	pips.add_child(Style.label("  level %d / %d" % [lvl, mx], 14, Style.TEXT_DIM, &"body"))
	tv.add_child(pips)
	if lvl < mx:
		tv.add_child(Kit.stat("⌛", Kit.days_text(float(o.get("days", 1.0))), "Construction time", 15, Style.TEXT))
	var eff := String(o.get("effect", ""))
	if lvl < mx and eff != "":
		var nx := ("Next: %s  ·  %s" % [next_name, eff]) if lvl > 0 else eff
		var d := Kit.wrap(nx, 15, Style.TEXT, &"body", 370)
		d.custom_minimum_size.y = 40
		d.tooltip_text = String(o.get("desc", ""))
		d.mouse_filter = Control.MOUSE_FILTER_PASS
		v.add_child(d)
	else:
		var d := Kit.wrap(String(o.get("desc", "")), 15, Style.TEXT if lvl < mx else Style.TEXT_DIM, &"body", 370)
		d.custom_minimum_size.y = 40
		v.add_child(d)
	var foot := Kit.hbox(8)
	v.add_child(foot)
	if lvl < mx:
		foot.add_child(Style.cost_row(o.get("cost", {}), _have(), 16))
	foot.add_child(Kit.expand())
	if queued:
		foot.add_child(Style.label("Under way", 16, Style.ACCENT_BRIGHT, &"body_bold"))
	elif lvl >= mx:
		foot.add_child(Style.label("Complete", 16, Style.GOOD, &"body_bold"))
	else:
		var b := Kit.primary("Build" if lvl == 0 else "Upgrade", _build_it.bind(type), 17) if ok else Kit.button("Build" if lvl == 0 else "Upgrade", Callable(), 17)
		b.disabled = not ok
		b.custom_minimum_size = Vector2(124, 38)
		b.tooltip_text = String(o.get("reason", "")) if not ok else "Start building (%s)" % Kit.days_text(float(o.get("days", 1.0)))
		foot.add_child(b)
	if not ok and lvl < mx and not queued and String(o.get("reason", "")) != "":
		var why := Style.label(String(o.get("reason", "")), 14, Style.BAD.lerp(Style.TEXT, 0.3), &"italic")
		_live_reason[type] = why
		v.add_child(why)
	return c


## What the player can pay with: the fief's stores, and the purse for gold.
func _have() -> Dictionary:
	if not _mine():
		return {}
	var h := settlement.stock.duplicate()
	var l := state.player()
	if l:
		h[&"gold"] = float(h.get(&"gold", 0.0)) + maxf(0.0, l.gold)
	return h


## Battle-game buildings that stand for a campaign building type in thumbnails.
const THUMBS := {
	&"crusader": {&"keep": &"RoyalKeep", &"walls": &"KingdomWall", &"towers": &"KingdomTower", &"barracks": &"PikeBarracks",
		&"range": &"FletchersRange", &"stables": &"ChapterHouse", &"workshop": &"AxeSmithy", &"market": &"DucalManor",
		&"granary": &"VillageBakehouse", &"farms": &"HarvestFarm", &"lumber": &"LumberCamp", &"quarry": &"MiningCamp",
		&"mine": &"MiningCamp", &"temple": &"Cathedral", &"hospital": &"Monastery", &"militia": &"BaronsTower"},
	&"sultanate": {&"keep": &"EmirsFort", &"walls": &"SultanateWall", &"towers": &"SultanateTower", &"barracks": &"CitadelBarracks",
		&"range": &"BowyersYard", &"stables": &"FarisStables", &"workshop": &"PalaceArsenal", &"market": &"GovernorsDiwan",
		&"granary": &"FountainHouse", &"farms": &"WaterwheelFarm", &"lumber": &"LumberCamp", &"quarry": &"MiningCamp",
		&"mine": &"MiningCamp", &"temple": &"MosqueCourt", &"hospital": &"ManuscriptLibrary", &"militia": &"SignalTower"},
}


func _building_thumb(type: StringName, size: float) -> Control:
	var well := Kit.inset(2)
	well.custom_minimum_size = Vector2(size, size)
	var key: StringName = type
	if Defs.building(key).is_empty():
		key = (THUMBS.get(settlement.culture, THUMBS[&"crusader"]) as Dictionary).get(type, &"")
	# pre-rendered thumbnails (campaign_ui --cui-bake-thumbs); rendering a dozen building models
	# live through ui/portraits.gd once the map is running could stall the main thread
	var tex: Texture2D = Kit.art("bld_%s" % key) if key != &"" else null
	if tex:
		var r := Style.icon_rect(tex, size - 4.0)
		r.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
		well.add_child(r)
	else:
		var g := Style.label(_building_glyph(type), int(size * 0.48), Style.GOLD, &"symbols")
		g.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		g.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		g.custom_minimum_size = Vector2(size - 4.0, size - 4.0)
		well.add_child(g)
	return well


func _building_glyph(type: StringName) -> String:
	var k := String(type).to_lower()
	if type == &"temple":
		return "✠" if settlement.culture == &"crusader" else "✵"
	for pair: Array in [["wall", "♜"], ["tower", "♜"], ["gate", "♜"], ["keep", "♛"], ["castle", "♛"], ["citadel", "♛"], ["palace", "♛"],
			["farm", "⚘"], ["field", "⚘"], ["mill", "⚘"], ["granar", "⚘"], ["orchard", "⚘"], ["market", "⚖"], ["bazaar", "⚖"], ["souk", "⚖"],
			["barrack", "⚔"], ["stable", "♞"], ["range", "➶"], ["archer", "➶"], ["bowyer", "➶"], ["smith", "⚒"], ["work", "⚒"], ["forge", "⚒"],
			["quarry", "⛏"], ["mine", "⛏"], ["lumber", "♣"], ["wood", "♣"], ["saw", "♣"], ["house", "⌂"], ["manor", "⌂"],
			["port", "⚓"], ["harbo", "⚓"], ["dock", "⚓"], ["church", "✠"], ["cathedral", "✠"], ["monaster", "✠"], ["chapel", "✠"],
			["mosque", "✵"], ["madrasa", "✵"], ["library", "✵"], ["hospital", "✚"], ["bimaristan", "✚"], ["well", "⛲"], ["cistern", "⛲"]]:
		if k.contains(String(pair[0])):
			return String(pair[1])
	return "⌂"


func _build_it(type: StringName) -> void:
	if sim and sim.build(settlement, type):
		toast("Construction begun at %s." % settlement.name, &"good")
		Kit.sound(&"build")
	else:
		toast("The masons cannot start that now.", &"bad")
	refresh()


# --- recruitment ---------------------------------------------------------------------
func _recruit_opts() -> Array:
	if sim == null or settlement == null:
		return []
	return sim.recruit_options(settlement)


func _tab_recruit() -> void:
	var p := me()
	var l := state.player()
	var present := _present()
	var h := Kit.hbox(24)
	_content.add_child(h)
	if p:
		var lim: int = ui.party_limit(p) if ui else 0
		h.add_child(Kit.stat(Style.res_icon(&"pop"), ("%d / %d men" % [p.size(), lim]) if lim > 0 else "%d men" % p.size(),
			"Your warband (and its limit)", 19))
	if l:
		h.add_child(Kit.stat(Style.res_icon(&"gold"), Kit.fmt(l.gold), "Your purse", 19, Style.GOLD_BRIGHT))
	h.add_child(Kit.expand())
	if not present:
		h.add_child(Style.label("You must be in %s to recruit." % settlement.name, 17, Style.WARN, &"italic"))
	var opts := _recruit_opts()
	if opts.is_empty():
		_content.add_child(Style.label("No one here is willing to take up arms right now.", 17, Style.TEXT_DIM, &"italic"))
		return
	var list := Kit.vbox(6)
	for o: Dictionary in opts:
		list.add_child(_recruit_row(o, present))
	_content.add_child(Kit.scroll(list))
	_content.add_child(Style.label("Recruits refill over time; better buildings raise better men.", 15, Style.TEXT_DIM, &"italic"))


func _recruit_row(o: Dictionary, present: bool) -> Control:
	var u := StringName(o.get("unit", &""))
	var d := Defs.unit(u)
	var avail := int(o.get("count", 0))
	var cost: Dictionary = o.get("cost", {})
	var l := state.player()
	var each_gold := float(cost.get(&"gold", cost.get("gold", 0.0)))
	var afford := avail
	if each_gold > 0.0 and l:
		afford = mini(avail, int(floor(maxf(0.0, l.gold) / each_gold)))
	var p := me()
	var lim: int = ui.party_limit(p) if ui and p else 0
	if p and lim > 0:
		afford = mini(afford, maxi(0, lim - p.size()))
	var why := String(o.get("reason", ""))
	var locked := why != "" and why != "None waiting"
	var c := Kit.card()
	var h := Kit.hbox(14)
	c.add_child(h)
	h.add_child(_unit_portrait(u, 64))
	var tv := Kit.vbox(0)
	tv.custom_minimum_size.x = 330
	h.add_child(tv)
	tv.add_child(Style.label(Kit.unit_name(u), 19, Style.GOLD_BRIGHT, &"title_bold"))
	var role := Kit.unit_role(u)
	tv.add_child(Style.label("%s %s" % [Style.role_glyph(u), String(Kit.ROLE_NAMES.get(role, "Support"))], 15, Kit.ROLE_COLORS[role].lightened(0.3), &"body_bold"))
	tv.tooltip_text = String(d.get("desc", ""))
	tv.mouse_filter = Control.MOUSE_FILTER_PASS
	var stats := Kit.hbox(12)
	stats.custom_minimum_size.x = 210
	stats.add_child(Kit.stat("⚔", str(int(d.get("attack", 0))), "Attack", 15))
	stats.add_child(Kit.stat("⛨", str(int(d.get("defense", 0))), "Defence", 15))
	stats.add_child(Kit.stat("♥", str(int(d.get("hp", 0))), "Health", 15))
	h.add_child(stats)
	var av := Style.label(("%d waiting" % avail) if not locked else why, 17 if not locked else 15,
		Style.TEXT if avail > 0 and not locked else (Style.WARN if locked else Style.TEXT_DIM), &"body_bold" if not locked else &"italic")
	av.custom_minimum_size.x = 170
	av.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	h.add_child(av)
	var cv := Kit.vbox(0)
	cv.add_child(Style.cost_row({&"gold": each_gold}, {}, 16))
	var up := float(o.get("upkeep", 0.0))
	cv.add_child(Style.label(("per man  ·  %s a day wages" % ("%.1f" % up)) if up > 0.0 else "per man", 13, Style.TEXT_DIM, &"italic"))
	cv.custom_minimum_size.x = 170
	h.add_child(cv)
	h.add_child(Kit.expand())
	if locked:
		c.modulate = Color(1, 1, 1, 0.62)
	for n in [1, 5, -1]:
		var cnt: int = afford if n < 0 else n
		var b := Kit.button("All (%d)" % afford if n < 0 else "+%d" % n, _recruit.bind(u, cnt), 16)
		b.custom_minimum_size = Vector2(92 if n < 0 else 56, 38)
		b.disabled = locked or not present or cnt <= 0 or cnt > afford
		if locked:
			b.tooltip_text = why
		elif not present:
			b.tooltip_text = "Ride to %s to recruit" % settlement.name
		elif cnt > afford:
			b.tooltip_text = "Not enough gold, men waiting or room in your warband"
		h.add_child(b)
	return c


func _recruit(u: StringName, n: int) -> void:
	var p := me()
	if p == null or sim == null or n <= 0:
		return
	if sim.recruit(settlement, p, u, n):
		toast("%d %s join your warband." % [n, Kit.unit_name(u)], &"good")
		Kit.sound(&"recruit")
	else:
		toast("They will not come: not enough gold or room, or they will not follow your banner.", &"bad")
	refresh()


func _unit_portrait(u: StringName, size := 64.0) -> Control:
	var well := Kit.inset(2)
	well.custom_minimum_size = Vector2(size, size * 1.1)
	var tex: Texture2D = ui.portraits.unit_tex(u) if ui and ui.portraits else null
	if tex:
		var r := Style.icon_rect(tex, size)
		r.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
		r.custom_minimum_size = Vector2(size, size * 1.1)
		well.add_child(r)
	else:
		var g := Style.label(Style.role_glyph(u), int(size * 0.5), Style.GOLD, &"symbols")
		g.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		g.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		well.add_child(g)
	return well


# --- garrison ------------------------------------------------------------------------
func _can_transfer() -> bool:
	return sim != null and (sim.has_method("to_garrison") or sim.has_method("transfer"))


func _tab_garrison() -> void:
	var s := settlement
	var p := me()
	var present := _present()
	var can := _can_transfer() and present
	var note := ""
	if not present:
		note = "Ride to %s to move troops in or out." % s.name
	elif not _can_transfer():
		note = "Garrison transfers are not available yet (the campaign simulation has no transfer order)."
	if note != "":
		_content.add_child(Style.label(note, 16, Style.WARN, &"italic"))
	var cols := Kit.hbox(16)
	cols.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_content.add_child(cols)
	cols.add_child(_troop_column("Your warband", p.troops if p else [], 1, can))
	cols.add_child(_troop_column("Garrison of %s" % s.name, s.garrison, -1, can, s.militia))


func _troop_column(title_: String, troops: Array, dir: int, can: bool, militia := 0) -> Control:
	var c := Kit.inset(12)
	c.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	c.size_flags_vertical = Control.SIZE_EXPAND_FILL
	var v := Kit.vbox(6)
	c.add_child(v)
	var n := 0
	for t: Dictionary in troops:
		n += int(t.get("count", 0))
	var hh := Kit.hbox(8)
	hh.add_child(Style.label(title_, 20, Style.GOLD_BRIGHT, &"title_bold"))
	hh.add_child(Kit.expand())
	hh.add_child(Style.label("%d men%s" % [n, ("  + %d militia" % militia) if militia > 0 else ""], 17, Style.TEXT, &"body_bold"))
	v.add_child(hh)
	v.add_child(Kit.comp_bar(troops, 560, 6))
	var list := Kit.vbox(4)
	for t: Dictionary in troops:
		var u := StringName(t.get("unit", &""))
		var cnt := int(t.get("count", 0))
		if cnt <= 0:
			continue
		var row := Kit.card()
		var h := Kit.hbox(10)
		row.add_child(h)
		h.add_child(Style.label(Style.role_glyph(u), 18, Kit.ROLE_COLORS[Kit.unit_role(u)].lightened(0.3), &"symbols"))
		var nl := Style.label(Kit.unit_name(u), 17, Style.TEXT, &"body_bold")
		nl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		h.add_child(nl)
		h.add_child(Style.label(str(cnt), 17, Style.TEXT, &"body_bold"))
		var arrow := "→" if dir > 0 else "←"
		var amounts := [1]
		if cnt > 10:
			amounts.append(10)
		if cnt > 1:
			amounts.append(cnt)
		for m: int in amounts:
			var amount: int = mini(m, cnt)
			var b := Kit.button("%s %s" % [arrow, "all" if m == cnt and cnt > 1 else str(amount)], _transfer.bind(u, amount * dir), 14,
				"Move to the garrison" if dir > 0 else "Take into your warband")
			b.custom_minimum_size = Vector2(58, 32)
			b.disabled = not can
			h.add_child(b)
		list.add_child(row)
	if list.get_child_count() == 0:
		list.add_child(Style.label("No troops.", 16, Style.TEXT_DIM, &"italic"))
	v.add_child(Kit.scroll(list))
	return c


func _transfer(u: StringName, n: int) -> void:
	if not _can_transfer() or me() == null:
		return
	var ok := false
	if sim.has_method("to_garrison"):
		ok = bool(sim.call("to_garrison" if n > 0 else "from_garrison", settlement, me(), u, absi(n)))
	else:
		ok = bool(sim.call("transfer", settlement, me(), u, n))
	if not ok:
		toast("They cannot be moved.", &"bad")
	refresh()


# --- overview / intelligence ---------------------------------------------------------
func _tab_overview() -> void:
	var s := settlement
	var cols := Kit.hbox(24)
	_content.add_child(Kit.scroll(cols))
	var a := Kit.vbox(8)
	a.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	cols.add_child(a)
	a.add_child(Kit.heading("The %s" % Kit.kind_name(s).to_lower(), 17))
	var g := GridContainer.new()
	g.columns = 2
	g.add_theme_constant_override("h_separation", 18)
	g.add_theme_constant_override("v_separation", 5)
	a.add_child(g)
	var known := _friendly() or _present()
	_grid_text(g, "Owner", Kit.owner_name(state, s))
	_grid_text(g, "Realm", Kit.faction_name(state, s.faction))
	_grid_text(g, "Population", Kit.fmt(s.population))
	_grid_meter(g, "Prosperity", s.prosperity, Style.GOOD.lerp(Style.GOLD, 0.4))
	_grid_meter(g, "Loyalty", s.loyalty, Style.ACCENT_BRIGHT.lerp(Style.GOLD, 0.3))
	if s.is_fief():
		_grid_text(g, "Walls", "%d / 3%s" % [s.walls, ("  ·  %s intact" % Kit.pct(s.wall_hp)) if s.wall_hp < 0.999 else ""])
		_grid_text(g, "Garrison", ("%d men" % s.troops_total()) if known else "about %d men (scouts' estimate)" % (int(round(s.troops_total() / 10.0)) * 10))
		_grid_text(g, "Militia", str(s.militia) if known else "unknown")
	if not s.siege.is_empty():
		_grid_text(g, "Siege", "since %s" % Kit.days_text(state.day - float(s.siege.get("day_started", state.day))) + " ago")
	if known and s.is_fief() and not s.garrison.is_empty():
		a.add_child(Kit.gap(0, 4))
		a.add_child(Kit.heading("Garrison", 17))
		a.add_child(Kit.comp_line(s.garrison, 16))
		a.add_child(Kit.comp_bar(s.garrison, 520, 8))
	if not s.production.is_empty() and known:
		a.add_child(Kit.gap(0, 4))
		a.add_child(Kit.heading("Production per day", 17))
		var ph := Kit.hbox(22)
		for k: StringName in Defs.RESOURCES:
			ph.add_child(Kit.res_stat(k, float(s.production.get(k, s.production.get(String(k), 0.0))), NAN, 17))
		a.add_child(ph)
	var b := Kit.vbox(8)
	b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	cols.add_child(b)
	if s.is_fief():
		b.add_child(Kit.heading("Buildings", 17))
		if s.buildings.is_empty():
			b.add_child(Style.label("None of note.", 16, Style.TEXT_DIM, &"italic"))
		var opts: Array = sim.buildings_for(s) if sim and _mine() else []
		for k in s.buildings:
			var lv := int(s.buildings[k])
			if lv <= 0:
				continue
			var row := Kit.hbox(8)
			row.add_child(Style.label(_building_glyph(StringName(k)), 16, Style.GOLD, &"symbols"))
			row.add_child(Style.label(_bname(StringName(k), opts), 17, Style.TEXT, &"body_bold"))
			row.add_child(Kit.expand())
			row.add_child(Style.label("level %d" % lv, 16, Style.TEXT_DIM, &"body"))
			b.add_child(row)
		b.add_child(Kit.gap(0, 4))
		b.add_child(Kit.heading("Villages", 17))
		var any := false
		for v in state.settlements:
			if v.bound_to == s.id:
				any = true
				var row := Kit.hbox(8)
				row.add_child(Style.label("•", 16, Style.GOLD, &"symbols"))
				row.add_child(Style.label(v.name, 17, Style.TEXT, &"body_bold"))
				row.add_child(Kit.expand())
				row.add_child(Style.label(("raided" if v.raided_until > state.day else Kit.pct(v.prosperity) + " prosperous"), 15,
					Style.WARN if v.raided_until > state.day else Style.TEXT_DIM, &"body"))
				b.add_child(row)
		if not any:
			b.add_child(Style.label("No villages pay dues here.", 16, Style.TEXT_DIM, &"italic"))
	else:
		var bound := state.settlement(s.bound_to)
		b.add_child(Kit.heading("Dues", 17))
		b.add_child(Style.label(("Pays its dues to %s." % bound.name) if bound else "Free of any lord's castle.", 17, Style.TEXT, &"body"))
	if known and not s.recruits.is_empty():
		b.add_child(Kit.gap(0, 4))
		b.add_child(Kit.heading("Volunteers", 17))
		b.add_child(Kit.comp_line(s.recruits, 16))


# =============================================================================
# Actions
# =============================================================================
func _leave() -> void:
	var p := me()
	if p and sim and _present():
		sim.leave(p)
	close()


func _wait() -> void:
	close()
	if ui and ui.current_speed() <= 0.0:
		ui.set_speed(1.0)


func _besiege() -> void:
	if ui:
		ui.besiege(settlement)
	close()


func _raid() -> void:
	if ui:
		ui.raid(settlement)
	close()


func _toggle_steward() -> void:
	var on := not bool(settlement.user.get("auto", false))
	sim.call("set_fief_auto", settlement, on)
	toast(("Your steward will run %s." if on else "You take back the running of %s.") % settlement.name, &"info")
	refresh()


func _assault() -> void:
	var p := me()
	if p and sim:
		if sim.has_method("assault"):
			sim.call("assault", p, settlement)
		else:
			sim.besiege(p, settlement)
	close()


func _buy_food() -> void:
	var p := me()
	if p and sim and sim.has_method("buy_food"):
		if bool(sim.call("buy_food", p, settlement, 5.0)):
			toast("You bought five days of food.", &"good")
		else:
			toast("You cannot afford it, or they have none to spare.", &"bad")
	refresh()
