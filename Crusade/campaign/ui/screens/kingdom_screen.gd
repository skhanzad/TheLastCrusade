extends "res://campaign/ui/screens/screen.gd"
## Kingdom screen. Tabs:
##   Realms        every realm: heraldry, ruler, fiefs, lords, men under arms, war / truce / peace
##   Your realm    the lords of the player's realm: fiefs, warbands, what they are doing
##   Fiefs         the player's castles, towns and villages: prosperity, garrison, production,
##                 construction; Manage (remote construction) and Show on map
##   Encyclopedia  searchable lords and settlements with a detail page

const TABS := ["Realms", "Your Realm", "Fiefs", "Encyclopedia"]

var tab := 0
var focus_lord := -1
var focus_settlement := -1
var _body: VBoxContainer
var _strip: HBoxContainer
var _query := ""
var _filter := 0                        ## encyclopedia: 0 lords, 1 settlements
var _detail: VBoxContainer
var _list: VBoxContainer


func _build() -> void:
	if state == null:
		return
	add_backdrop()
	var f := state.faction(state.player_faction)
	var body := window(f.name if f else "The Realms", "%s  ·  %s" % [state.date_text(), _war_line()], Vector2(1700, 960),
		Kit.crest_of(state, f.id) if f else Style.crest(&"crusader"), "realm")
	_strip = Kit.tabs(TABS, _show, tab, 18)
	body.add_child(_strip)
	_body = Kit.vbox(10)
	_body.size_flags_vertical = Control.SIZE_EXPAND_FILL
	body.add_child(_body)
	if focus_lord >= 0 or focus_settlement >= 0:
		tab = 3
		_filter = 0 if focus_lord >= 0 else 1
		(_strip.get_child(3) as Button).button_pressed = true
	_show(tab)


func refresh() -> void:
	if _body:
		_show(tab)


func _war_line() -> String:
	var f := state.faction(state.player_faction)
	if f == null:
		return ""
	var foes := []
	for fid in f.at_war:
		foes.append(Kit.faction_name(state, fid))
	return ("At war with " + ", ".join(foes)) if not foes.is_empty() else "At peace"


func _show(i: int) -> void:
	tab = i
	Kit.clear(_body)
	match i:
		0: _realms()
		1: _realm_lords()
		2: _fiefs()
		_: _encyclopedia()


# =============================================================================
# Realms
# =============================================================================
func _realms() -> void:
	var grid := GridContainer.new()
	grid.columns = 2
	grid.add_theme_constant_override("h_separation", 14)
	grid.add_theme_constant_override("v_separation", 14)
	for f in state.factions:
		if f.eliminated:
			continue
		grid.add_child(_realm_card(f))
	_body.add_child(Kit.scroll(grid))


func _realm_card(f: CampFaction) -> Control:
	var rel := Kit.relation(state, f.id)
	var c := Kit.card(f.id == state.player_faction, rel == &"enemy")
	c.custom_minimum_size = Vector2(810, 0)
	var h := Kit.hbox(18)
	c.add_child(h)
	h.add_child(Style.icon_rect(Kit.crest_of(state, f.id), 110))
	var v := Kit.vbox(4)
	v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	h.add_child(v)
	var th := Kit.hbox(10)
	v.add_child(th)
	var nm := Style.title(f.name, 26)
	nm.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	nm.clip_text = true
	th.add_child(nm)
	th.add_child(_pill(f))
	var ruler := state.lord(f.ruler)
	var sub := Kit.hbox(14)
	v.add_child(sub)
	sub.add_child(Style.label("%s realm  ·  ruled by %s" % [Kit.realm_adjective(f),
		Kit.lord_name(ruler) if ruler else "no one"], 16, Style.TEXT_DIM, &"italic"))
	sub.add_child(Kit.realm_flavour(f.key, f.culture, 18))
	var counts := {&"city": 0, &"castle": 0, &"village": 0}
	var garrisons := 0
	for s in state.settlements:
		if s.faction == f.id:
			counts[s.kind] = int(counts.get(s.kind, 0)) + 1
			garrisons += s.troops_total()
	var lords := 0
	var field := 0
	var power := 0.0
	for l in state.lords:
		if l.faction == f.id and l.alive:
			lords += 1
	for p in state.parties:
		if p.faction == f.id:
			field += p.size()
			if sim:
				power += sim.power_of(p)
	var sh := Kit.hbox(22)
	v.add_child(sh)
	sh.add_child(Kit.stat("♛", "%d cities" % int(counts[&"city"]), "Cities", 17))
	sh.add_child(Kit.stat("♜", "%d castles" % int(counts[&"castle"]), "Castles", 17))
	sh.add_child(Kit.stat("⌂", "%d villages" % int(counts[&"village"]), "Villages", 17))
	sh.add_child(Kit.stat("♚", "%d lords" % lords, "Lords", 17))
	var sh2 := Kit.hbox(22)
	v.add_child(sh2)
	sh2.add_child(Kit.stat("⚔", "%s in the field" % Kit.fmt(field), "Men in warbands", 17))
	sh2.add_child(Kit.stat("⛨", "%s in garrisons" % Kit.fmt(garrisons), "Men in garrisons", 17))
	if f.id == state.player_faction or rel == &"ally":
		sh2.add_child(Kit.stat(Style.res_icon(&"gold"), "%s in the treasury" % Kit.fmt(f.treasury), "The realm's treasury", 17))
	var wars := []
	for o in f.at_war:
		wars.append(Kit.faction_name(state, o))
	if not wars.is_empty():
		v.add_child(Style.label("At war with " + ", ".join(wars), 15, Color(1.0, 0.65, 0.55), &"body_bold"))
	# diplomacy, for the player who rules his realm
	var pf := state.faction(state.player_faction)
	var pl := state.player()
	if pf and pl and pf.ruler == pl.id and f.id != pf.id and sim:
		var dh := Kit.hbox(10)
		v.add_child(dh)
		if f.id in pf.at_war and sim.has_method("make_peace"):
			dh.add_child(Kit.button("Sue for peace", func() -> void:
				sim.call("make_peace", pf.id, f.id)
				refresh(), 16, "Send envoys to %s and end the war" % f.name))
		elif not f.id in pf.at_war and sim.has_method("declare_war"):
			var truce := float(pf.truce_until.get(f.id, -1.0)) > state.day
			var b := Kit.button("Declare war", func() -> void:
				sim.call("declare_war", pf.id, f.id)
				refresh(), 16, "Break with %s and call your vassals to arms" % f.name)
			if truce:
				b.disabled = true
				b.tooltip_text = "A truce binds you for %s more" % Kit.days_text(float(pf.truce_until[f.id]) - state.day)
			dh.add_child(b)
	return c


func _pill(f: CampFaction) -> Control:
	var rel := Kit.relation(state, f.id)
	var txt := Kit.relation_text(rel)
	if f.id == state.player_faction:
		txt = "Your realm"
	elif rel == &"truce":
		var pf := Kit.player_faction(state)
		txt = "Truce, %s left" % Kit.days_text(float(pf.truce_until.get(f.id, state.day)) - state.day)
	var p := PanelContainer.new()
	var sb := StyleBoxFlat.new()
	var col := Kit.relation_color(rel) if f.id != state.player_faction else Style.GOLD
	sb.bg_color = Color(col, 0.18)
	sb.border_color = col
	sb.set_border_width_all(1)
	sb.set_corner_radius_all(10)
	sb.content_margin_left = 12
	sb.content_margin_right = 12
	sb.content_margin_top = 2
	sb.content_margin_bottom = 2
	p.add_theme_stylebox_override("panel", sb)
	p.mouse_filter = Control.MOUSE_FILTER_IGNORE
	p.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	p.add_child(Style.label(txt, 15, col.lightened(0.2), &"body_bold"))
	return p


# =============================================================================
# Your realm
# =============================================================================
func _realm_lords() -> void:
	var f := state.faction(state.player_faction)
	if f == null:
		return
	var hdr := Kit.hbox(14)
	hdr.add_child(Kit.gap(44))
	for c: Array in [["Lord", 420], ["Fiefs", 300], ["Warband", 130], ["Doing", 420], ["Relation", 120]]:
		var l := Style.label(String(c[0]).to_upper(), 14, Style.GOLD, &"roman_bold")
		l.custom_minimum_size.x = float(c[1])
		hdr.add_child(l)
	_body.add_child(hdr)
	var list := Kit.vbox(4)
	var lords := state.lords.filter(func(l: Lord) -> bool: return l.faction == f.id and l.alive)
	lords.sort_custom(func(a: Lord, b: Lord) -> bool:
		if (a.id == f.ruler) != (b.id == f.ruler):
			return a.id == f.ruler
		return a.renown > b.renown)
	for l: Lord in lords:
		list.add_child(_lord_row(l, f))
	if lords.is_empty():
		list.add_child(Style.label("Your realm has no other lords.", 17, Style.TEXT_DIM, &"italic"))
	_body.add_child(Kit.scroll(list))


func _lord_row(l: Lord, f: CampFaction) -> Control:
	var c := Kit.card(l.is_player, l.id == f.ruler)
	var h := Kit.hbox(14)
	c.add_child(h)
	h.add_child(Style.icon_rect(Kit.lord_crest(state, l), 34))
	var nv := Kit.vbox(-2)
	nv.custom_minimum_size.x = 420
	h.add_child(nv)
	nv.add_child(Style.label(Kit.lord_name(l) + ("  (you)" if l.is_player else ""), 18, Style.GOLD_BRIGHT if l.is_player else Style.TEXT, &"title_bold"))
	nv.add_child(Style.label(Kit.lord_title(state, l), 14, Style.TEXT_DIM, &"italic"))
	var fiefs := []
	for sid in l.fiefs:
		var s := state.settlement(sid)
		if s:
			fiefs.append(s.name)
	var fl := Style.label(", ".join(fiefs) if not fiefs.is_empty() else "—", 16, Style.TEXT, &"body")
	fl.custom_minimum_size.x = 300
	fl.clip_text = true
	h.add_child(fl)
	var p := state.party(l.party)
	var wl := Style.label(("%d men" % p.size()) if p else "—", 16, Style.TEXT, &"body_bold")
	wl.custom_minimum_size.x = 130
	h.add_child(wl)
	var doing := "Captive" if l.captive_of >= 0 else (Kit.party_state_text(state, p) if p else "Resting at home")
	var dl := Style.label(doing, 16, Style.TEXT_DIM, &"body")
	dl.custom_minimum_size.x = 420
	dl.clip_text = true
	h.add_child(dl)
	if not l.is_player:
		var r := int(l.relation.get(state.player_lord, 0))
		h.add_child(Style.label(("%+d" % r), 16, Style.GOOD if r > 10 else (Style.BAD if r < -10 else Style.TEXT_DIM), &"body_bold"))
	h.add_child(Kit.expand())
	h.add_child(Kit.button("Profile", func() -> void:
		focus_lord = l.id
		_filter = 0
		(_strip.get_child(3) as Button).button_pressed = true
		_show(3), 15))
	if p:
		h.add_child(Kit.glyph_button("◎", func() -> void:
			if ui:
				ui.look_at_map(p.pos)
			close(), "Show on the map", 16, 40))
	return c


# =============================================================================
# Fiefs
# =============================================================================
func _fiefs() -> void:
	var l := state.player()
	if l == null:
		return
	var top := Kit.hbox(28)
	_body.add_child(top)
	if sim:
		var inc := sim.income_of(l)
		for k: StringName in Defs.RESOURCES:
			if inc.has(k) or inc.has(String(k)):
				var v := float(inc.get(k, inc.get(String(k), 0.0)))
				top.add_child(Kit.stat(Style.res_icon(k), Kit.signed(v, 1 if absf(v) < 10.0 else 0) + " / day",
					"Your daily %s income" % Defs.RESOURCE_NAMES[k], 19, Style.GOOD if v >= 0.0 else Style.BAD))
	if top.get_child_count() == 0:
		top.add_child(Style.label("Income reports will come from your stewards.", 16, Style.TEXT_DIM, &"italic"))
	elif sim:
		var inc2 := sim.income_of(l)
		var lines: Array = inc2.get("lines", [])
		if not lines.is_empty():
			top.add_child(Kit.expand())
			var led := Kit.hbox(18)
			for ln: Variant in lines:
				if ln is Array and (ln as Array).size() >= 2:
					var val := float(ln[1])
					var it := Kit.vbox(0)
					it.add_child(Style.label(String(ln[0]), 14, Style.TEXT_DIM, &"body"))
					it.add_child(Style.label(Kit.signed(val, 1), 17, Style.GOOD if val >= 0.0 else Style.BAD, &"body_bold"))
					led.add_child(it)
			top.add_child(led)
	var hdr := Kit.hbox(14)
	for c: Array in [["Fief", 330], ["Prosperity", 170], ["Garrison", 120], ["Walls", 90], ["Stores", 380], ["Construction", 260]]:
		var lb := Style.label(String(c[0]).to_upper(), 14, Style.GOLD, &"roman_bold")
		lb.custom_minimum_size.x = float(c[1])
		hdr.add_child(lb)
	_body.add_child(hdr)
	var list := Kit.vbox(4)
	var mine := []
	for sid in l.fiefs:
		var s := state.settlement(sid)
		if s:
			mine.append(s)
			for v in state.settlements:
				if v.bound_to == s.id and not v.id in l.fiefs:
					mine.append(v)
	for s: Settlement in mine:
		list.add_child(_fief_row(s))
	if mine.is_empty():
		list.add_child(Kit.wrap("You hold no fiefs. Win the favour of your liege, or take one by the sword.", 18, Style.TEXT_DIM, &"italic"))
	_body.add_child(Kit.scroll(list))


func _fief_row(s: Settlement) -> Control:
	var c := Kit.card(s.is_fief())
	var h := Kit.hbox(14)
	c.add_child(h)
	var nv := Kit.vbox(-2)
	nv.custom_minimum_size.x = 330
	h.add_child(nv)
	nv.add_child(Style.label(("    " if not s.is_fief() else "") + s.name, 19 if s.is_fief() else 17, Style.GOLD_BRIGHT if s.is_fief() else Style.TEXT, &"title_bold"))
	var tags := Kit.kind_name(s)
	if not s.siege.is_empty():
		tags += "  ·  UNDER SIEGE"
	if s.raided_until > state.day:
		tags += "  ·  raided"
	nv.add_child(Style.label(("    " if not s.is_fief() else "") + tags, 14, Style.BAD if not s.siege.is_empty() else Style.TEXT_DIM, &"italic"))
	var ph := Kit.hbox(6)
	ph.custom_minimum_size.x = 170
	ph.add_child(Kit.meter(s.prosperity, Style.GOOD.lerp(Style.GOLD, 0.4), 100, 8))
	ph.add_child(Style.label(Kit.pct(s.prosperity), 15, Style.TEXT, &"body_bold"))
	h.add_child(ph)
	var gl := Style.label(str(s.troops_total()) if s.is_fief() else "—", 16, Style.TEXT, &"body_bold")
	gl.custom_minimum_size.x = 120
	h.add_child(gl)
	var wl := Style.label(("%d / 3" % s.walls) if s.is_fief() else "—", 16, Style.TEXT, &"body_bold")
	wl.custom_minimum_size.x = 90
	h.add_child(wl)
	var rs := Kit.hbox(12)
	rs.custom_minimum_size.x = 380
	for k: StringName in Defs.RESOURCES:
		var amt := float(s.stock.get(k, s.stock.get(String(k), 0.0)))
		var rate := float(s.production.get(k, s.production.get(String(k), 0.0)))
		var st := Kit.res_stat(k, amt, rate if not s.production.is_empty() else NAN, 15)
		rs.add_child(st)
	h.add_child(rs)
	var q := "—"
	if not s.build_queue.is_empty():
		var e: Dictionary = s.build_queue[0]
		q = "%s → %d" % [String(Defs.building(StringName(e.get("type", &""))).get("name", String(e.get("type", "")).capitalize())), int(e.get("level", 1))]
		if s.build_queue.size() > 1:
			q += "  (+%d)" % (s.build_queue.size() - 1)
	var ql := Style.label(q, 15, Style.TEXT_DIM, &"body")
	ql.custom_minimum_size.x = 260
	ql.clip_text = true
	h.add_child(ql)
	h.add_child(Kit.expand())
	h.add_child(Kit.button("Manage", func() -> void:
		if ui:
			ui.open_fief(s, true), 15, "Open the settlement screen"))
	h.add_child(Kit.glyph_button("◎", func() -> void:
		if ui:
			ui.look_at_map(s.pos)
		close(), "Show on the map", 16, 40))
	return c


# =============================================================================
# Encyclopedia
# =============================================================================
func _encyclopedia() -> void:
	var cols := Kit.hbox(16)
	cols.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_body.add_child(cols)
	var left := Kit.inset(10)
	left.custom_minimum_size.x = 520
	cols.add_child(left)
	var lv := Kit.vbox(8)
	left.add_child(lv)
	var fh := Kit.hbox(6)
	lv.add_child(fh)
	fh.add_child(Kit.tabs(["Lords", "Settlements"], func(i: int) -> void:
		_filter = i
		_fill_list(), _filter, 16))
	var search := LineEdit.new()
	search.placeholder_text = "Search…"
	search.text = _query
	search.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	search.text_changed.connect(func(t: String) -> void:
		_query = t
		_fill_list())
	fh.add_child(search)
	_list = Kit.vbox(3)
	lv.add_child(Kit.scroll(_list))
	var right := Kit.inset(18)
	right.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	cols.add_child(right)
	_detail = Kit.vbox(10)
	right.add_child(_detail)
	_fill_list()
	if focus_lord >= 0:
		_lord_page(state.lord(focus_lord))
	elif focus_settlement >= 0:
		_settlement_page(state.settlement(focus_settlement))
	elif _filter == 0 and state.player():
		_lord_page(state.player())          # open on your own entry rather than an empty page
	elif _filter == 1 and not state.settlements.is_empty():
		var home: Settlement = null
		var pl := state.player()
		if pl and not pl.fiefs.is_empty():
			home = state.settlement(pl.fiefs[0])
		_settlement_page(home if home else state.settlements[0])
	else:
		_detail.add_child(Kit.wrap("Choose a lord or a settlement to read what the chroniclers know of it.", 18, Style.TEXT_DIM, &"italic"))


func _fill_list() -> void:
	if _list == null:
		return
	Kit.clear(_list)
	var q := _query.strip_edges().to_lower()
	if _filter == 0:
		var lords := state.lords.duplicate()
		lords.sort_custom(func(a: Lord, b: Lord) -> bool: return a.renown > b.renown)
		for l: Lord in lords:
			if q != "" and not l.name.to_lower().contains(q):
				continue
			_list.add_child(_list_item(Kit.lord_crest(state, l), Kit.lord_name(l), Kit.lord_title(state, l), Kit.relation(state, l.faction, l.id),
				func() -> void: _lord_page(l), not l.alive))
	else:
		var sets := state.settlements.duplicate()
		sets.sort_custom(func(a: Settlement, b: Settlement) -> bool:
			if a.is_fief() != b.is_fief():
				return a.is_fief()
			return a.name < b.name)
		for s: Settlement in sets:
			if q != "" and not s.name.to_lower().contains(q):
				continue
			_list.add_child(_list_item(Kit.crest_of(state, s.faction), s.name, "%s  ·  %s" % [Kit.kind_name(s), Kit.faction_name(state, s.faction)],
				Kit.relation(state, s.faction, s.owner), func() -> void: _settlement_page(s), false))


func _list_item(tex: Texture2D, name_: String, sub: String, rel: StringName, cb: Callable, dim: bool) -> Control:
	var b := Kit.button("", cb, 15)
	b.flat = true
	b.custom_minimum_size = Vector2(0, 50)
	var h := Kit.hbox(10)
	h.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	h.offset_left = 8
	b.add_child(h)
	h.add_child(Style.icon_rect(tex, 32))
	var v := Kit.vbox(-3)
	v.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	h.add_child(v)
	v.add_child(Style.label(name_ + (" †" if dim else ""), 17, Kit.relation_color(rel).lerp(Style.TEXT, 0.5) if not dim else Style.TEXT_DIM, &"body_bold"))
	v.add_child(Style.label(sub, 13, Style.TEXT_DIM, &"italic"))
	return b


func _lord_page(l: Lord) -> void:
	Kit.clear(_detail)
	if l == null:
		return
	var h := Kit.hbox(18)
	_detail.add_child(h)
	var well := Kit.inset(3)
	h.add_child(well)
	var tex: Texture2D = ui.portraits.model_tex(l.model) if ui and ui.portraits else null
	var pr := Style.icon_rect(tex if tex else Kit.lord_crest(state, l), 130)
	pr.custom_minimum_size = Vector2(120, 132)
	well.add_child(pr)
	var v := Kit.vbox(2)
	v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	h.add_child(v)
	v.add_child(Style.title(Kit.lord_name(l), 34))
	v.add_child(Style.label(Kit.lord_title(state, l), 18, Style.TEXT_DIM, &"italic"))
	var rel := Kit.relation(state, l.faction, l.id)
	var fh := Kit.hbox(8)
	fh.add_child(Style.icon_rect(Kit.crest_of(state, l.faction), 26))
	fh.add_child(Style.label("%s  ·  %s" % [Kit.faction_name(state, l.faction), Kit.relation_text(rel)], 17, Kit.relation_color(rel), &"body_bold"))
	v.add_child(fh)
	_detail.add_child(Style.divider(0.6))
	var g := GridContainer.new()
	g.columns = 2
	g.add_theme_constant_override("h_separation", 24)
	g.add_theme_constant_override("v_separation", 6)
	_detail.add_child(g)
	_kv(g, "Renown", Kit.fmt(l.renown))
	if l.is_player or l.faction == state.player_faction:
		_kv(g, "Purse", Kit.fmt(l.gold) + " gold")
	var fiefs := []
	for sid in l.fiefs:
		var s := state.settlement(sid)
		if s:
			fiefs.append(s.name)
	_kv(g, "Fiefs", ", ".join(fiefs) if not fiefs.is_empty() else "None")
	var p := state.party(l.party)
	_kv(g, "Warband", ("%d men" % p.size()) if p else "None")
	_kv(g, "Whereabouts", "Held captive" if l.captive_of >= 0 else (Kit.party_state_text(state, p) if p else "At home"))
	if not l.alive:
		_kv(g, "Fate", "Dead")
	if not l.is_player:
		var r := int(l.relation.get(state.player_lord, 0))
		_kv(g, "Opinion of you", "%+d  (%s)" % [r, "friend" if r > 30 else ("well disposed" if r > 10 else ("hostile" if r < -10 else "indifferent"))])
	if not l.traits.is_empty():
		var words := []
		for t in l.traits:
			var lv := int(l.traits[t])
			if lv != 0:
				words.append(_trait_word(StringName(t), lv))
		if not words.is_empty():
			_kv(g, "Known as", ", ".join(words))
	if p and ui:
		var b := Kit.button("Show on the map", func() -> void:
			ui.look_at_map(p.pos)
			close(), 16)
		b.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
		_detail.add_child(b)


func _trait_word(t: StringName, lv: int) -> String:
	var table := {&"valor": ["cautious", "a coward", "brave", "fearless"], &"mercy": ["cruel", "merciless", "merciful", "compassionate"],
		&"honor": ["deceitful", "treacherous", "honest", "honourable"], &"calculating": ["impulsive", "reckless", "shrewd", "cunning"],
		&"generosity": ["stingy", "miserly", "generous", "open-handed"]}
	var w: Array = table.get(t, [])
	if w.is_empty():
		return "%s %+d" % [String(t), lv]
	if lv < 0:
		return String(w[0 if lv == -1 else 1])
	return String(w[2 if lv == 1 else 3])


func _settlement_page(s: Settlement) -> void:
	Kit.clear(_detail)
	if s == null:
		return
	var h := Kit.hbox(18)
	_detail.add_child(h)
	h.add_child(Style.icon_rect(Kit.crest_of(state, s.faction), 110))
	var v := Kit.vbox(2)
	v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	h.add_child(v)
	v.add_child(Style.title(s.name, 34))
	v.add_child(Style.label("%s of the %s" % [Kit.kind_name(s), Kit.faction_name(state, s.faction)], 18, Style.TEXT_DIM, &"italic"))
	var rel := Kit.relation(state, s.faction, s.owner)
	v.add_child(Style.label("Held by %s  ·  %s" % [Kit.owner_name(state, s), Kit.relation_text(rel)], 17, Kit.relation_color(rel), &"body_bold"))
	var art := Kit.town_art(s)
	if art:
		var frame := Kit.inset(3)
		frame.custom_minimum_size = Vector2(0, 300)
		var r := TextureRect.new()
		r.texture = art
		r.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		r.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
		r.custom_minimum_size = Vector2(0, 294)
		r.mouse_filter = Control.MOUSE_FILTER_IGNORE
		frame.add_child(r)
		_detail.add_child(frame)
	var g := GridContainer.new()
	g.columns = 2
	g.add_theme_constant_override("h_separation", 24)
	g.add_theme_constant_override("v_separation", 6)
	_detail.add_child(g)
	_kv(g, "Prosperity", Kit.pct(s.prosperity))
	_kv(g, "Population", Kit.fmt(s.population))
	if s.is_fief():
		_kv(g, "Walls", "%d / 3" % s.walls)
		var known := rel == &"self" or rel == &"ally"
		_kv(g, "Garrison", ("%d men" % s.troops_total()) if known else "about %d men" % (int(round(s.troops_total() / 10.0)) * 10))
	else:
		var b := state.settlement(s.bound_to)
		_kv(g, "Bound to", b.name if b else "—")
	if not s.siege.is_empty():
		_kv(g, "Siege", "Under siege")
	var bh := Kit.hbox(10)
	_detail.add_child(bh)
	if ui:
		bh.add_child(Kit.button("Details", func() -> void: ui.open_fief(s, true), 16))
		bh.add_child(Kit.button("Show on the map", func() -> void:
			ui.look_at_map(s.pos)
			close(), 16))


func _kv(g: GridContainer, k: String, v: String) -> void:
	g.add_child(Style.label(k, 17, Style.TEXT_DIM, &"body"))
	var l := Style.label(v, 17, Style.TEXT, &"body_bold")
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	l.custom_minimum_size.x = 560
	g.add_child(l)
