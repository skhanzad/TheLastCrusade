extends "res://campaign/ui/screens/screen.gd"
## Party screen: the warband's roster (portrait, men, wounded, experience, upgrade and dismiss
## when the simulation offers them), its composition and strength, supplies, and prisoners
## (common soldiers and captive lords).

var _roster: VBoxContainer
var _side: VBoxContainer
var _summary: HBoxContainer


func _build() -> void:
	var p := me()
	var l := state.player()
	if p == null:
		return
	add_backdrop()
	var f := state.faction(p.faction)
	var body := window(Kit.party_label(state, p), "Led by %s, %s" % [Kit.lord_name(l), Kit.lord_title(state, l)],
		Vector2(1680, 940), Kit.crest_of(state, f.id) if f else Style.crest(&"crusader"), "army")
	_summary = Kit.hbox(30)
	body.add_child(_summary)
	var cols := Kit.hbox(20)
	cols.size_flags_vertical = Control.SIZE_EXPAND_FILL
	body.add_child(cols)
	var left := Kit.inset(12)
	left.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	cols.add_child(left)
	var lv := Kit.vbox(6)
	left.add_child(lv)
	lv.add_child(_header_row())
	_roster = Kit.vbox(5)
	lv.add_child(Kit.scroll(_roster))
	_side = Kit.vbox(10)
	_side.custom_minimum_size.x = 430
	cols.add_child(_side)
	var foot := Kit.hbox(10)
	body.add_child(foot)
	foot.add_child(Style.label("Wounded men heal over time, faster in a town. Upkeep is paid every day from your purse.", 15, Style.TEXT_DIM, &"italic"))
	foot.add_child(Kit.expand())
	var b := Kit.primary("Done", close, 19)
	b.custom_minimum_size = Vector2(160, 46)
	foot.add_child(b)
	refresh()


func refresh() -> void:
	if _roster == null:
		return
	var p := me()
	if p == null:
		return
	_fill_summary(p)
	Kit.clear(_roster)
	var troops := p.troops.duplicate()
	troops.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		var ra := Kit.unit_role(StringName(a.get("unit", &"")))
		var rb := Kit.unit_role(StringName(b.get("unit", &"")))
		if ra != rb:
			return [&"cavalry", &"infantry", &"ranged", &"other"].find(ra) < [&"cavalry", &"infantry", &"ranged", &"other"].find(rb)
		return int(a.get("count", 0)) > int(b.get("count", 0)))
	var lord := state.lord(p.leader)
	if lord:
		_roster.add_child(_hero_row(lord))
	for t: Dictionary in troops:
		if int(t.get("count", 0)) > 0:
			_roster.add_child(_row(p, t))
	if _roster.get_child_count() <= 1:
		_roster.add_child(Style.label("Your warband is empty. Recruit men in your fiefs and in friendly towns.", 17, Style.TEXT_DIM, &"italic"))
	_fill_side(p)


func _fill_summary(p: Party) -> void:
	Kit.clear(_summary)
	var lim: int = ui.party_limit(p) if ui else 0
	_summary.add_child(Kit.stat(Style.res_icon(&"pop"), ("%d / %d men" % [p.size(), lim]) if lim > 0 else "%d men" % p.size(), "Men in the warband (limit)", 20))
	var wd := p.size() - p.healthy()
	_summary.add_child(Kit.stat("✚", "%d wounded" % wd, "Wounded men cannot fight until they heal", 20, Style.WARN if wd > 0 else Style.TEXT))
	_summary.add_child(Kit.stat(Style.res_icon(&"food"), "%d days of food" % int(floor(p.food)), "Food carried", 20,
		Style.BAD if p.food < 2.0 else Style.TEXT))
	_summary.add_child(Kit.stat("☺", "Morale " + Kit.pct(p.morale), "Morale", 20,
		Style.GOOD if p.morale >= 0.65 else (Style.WARN if p.morale >= 0.35 else Style.BAD)))
	_summary.add_child(Kit.stat("➜", "%d km a day" % int(round(Kit.party_speed(p))), "Travel speed on open ground", 20))
	if sim:
		_summary.add_child(Kit.stat("⚔", "Strength %s" % Kit.fmt(sim.power_of(p)), "Estimated fighting strength (auto-resolve)", 20))
	var l := state.player()
	if l and sim:
		var inc := sim.income_of(l)
		var wk: Variant = _key(inc, ["upkeep", "wages"])
		if wk != null:
			_summary.add_child(Kit.stat(Style.res_icon(&"gold"), "%s wages / day" % Kit.fmt(absf(float(inc[wk]))), "What your warband costs in wages each day", 20))


func _header_row() -> Control:
	var h := Kit.hbox(14)
	h.add_child(Kit.gap(66))
	for c: Array in [["Unit", 300], ["Men", 70], ["Wounded", 160], ["Experience", 170], ["", 0]]:
		var l := Style.label(String(c[0]).to_upper(), 14, Style.GOLD, &"roman_bold")
		l.custom_minimum_size.x = float(c[1])
		h.add_child(l)
	return h


func _row(p: Party, t: Dictionary) -> Control:
	var u := StringName(t.get("unit", &""))
	var d := Defs.unit(u)
	var n := int(t.get("count", 0))
	var wd := int(t.get("wounded", 0))
	var xp := float(t.get("xp", 0.0))
	var c := Kit.card()
	var h := Kit.hbox(14)
	c.add_child(h)
	h.add_child(_portrait(u))
	var nv := Kit.vbox(0)
	nv.custom_minimum_size.x = 300
	nv.mouse_filter = Control.MOUSE_FILTER_PASS
	nv.tooltip_text = String(d.get("desc", ""))
	h.add_child(nv)
	nv.add_child(Style.label(Kit.unit_name(u), 19, Style.GOLD_BRIGHT, &"title_bold"))
	var role := Kit.unit_role(u)
	nv.add_child(Style.label("%s  %s   ·   ⚔ %d  ⛨ %d  ♥ %d" % [Style.role_glyph(u), String(Kit.ROLE_NAMES.get(role, "Support")),
		int(d.get("attack", 0)), int(d.get("defense", 0)), int(d.get("hp", 0))], 15, Kit.ROLE_COLORS[role].lightened(0.35), &"body_bold"))
	var nl := Style.label(str(n), 22, Style.TEXT, &"body_bold")
	nl.custom_minimum_size.x = 70
	h.add_child(nl)
	var wv := Kit.hbox(8)
	wv.custom_minimum_size.x = 160
	wv.add_child(Kit.meter(float(wd) / maxf(1.0, float(n)), Style.BAD, 100, 8, "%d of %d wounded" % [wd, n]))
	wv.add_child(Style.label(str(wd) if wd > 0 else "—", 16, Style.WARN if wd > 0 else Style.TEXT_DIM, &"body_bold"))
	h.add_child(wv)
	var ups := _upgrades_for(p, u)
	var healthy := maxi(0, n - wd)
	var xv := Kit.hbox(8)
	xv.custom_minimum_size.x = 170
	if not ups.is_empty():
		var need := float((ups[0] as Dictionary).get("xp_need", 100.0))
		var ready := int((ups[0] as Dictionary).get("ready", 0))
		var frac := clampf(xp / maxf(1.0, need * float(maxi(1, healthy))), 0.0, 1.0)
		xv.add_child(Kit.meter(frac, Style.GOLD, 80, 8,
			"Experience %d. Each man needs %d to be trained up." % [int(xp), int(need)]))
		xv.add_child(Style.label(("%d ready" % ready) if ready > 0 else "training", 15,
			Style.GOOD if ready > 0 else Style.TEXT_DIM, &"body_bold" if ready > 0 else &"italic"))
	elif xp > 0.0:
		xv.add_child(Style.label("veterans", 15, Style.TEXT_DIM, &"italic"))
	else:
		xv.add_child(Style.label("green recruits", 15, Style.TEXT_DIM, &"italic"))
	h.add_child(xv)
	h.add_child(Kit.expand())
	var l := state.lord(p.leader)
	var gold := l.gold if l else 0.0
	var upv := Kit.vbox(4)
	upv.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	if not ups.is_empty():
		h.add_child(upv)
	for o: Dictionary in ups:
		var to := StringName(o.get("to", o.get("unit", &"")))
		var ready := int(o.get("ready", o.get("count", 0)))
		var cost: Dictionary = o.get("cost", {})
		var per := float(cost.get(&"gold", cost.get("gold", 0.0)))
		var can := ready if per <= 0.0 else mini(ready, int(maxf(0.0, gold) / per))
		var label := "⇧ %s" % String(o.get("name", Kit.unit_name(to)))
		if can > 0:
			label += "  ×%d" % can
		var tip := "Train up to %d men into %s for %d gold each." % [ready, String(o.get("name", Kit.unit_name(to))), int(per)]
		if ready <= 0:
			tip = "No one is experienced enough yet to become %s." % String(o.get("name", Kit.unit_name(to)))
		elif can <= 0:
			tip = "Training costs %d gold a man; your purse is too light." % int(per)
		var b := Kit.button(label, _upgrade.bind(u, to, can), 14, tip)
		b.disabled = can <= 0
		b.custom_minimum_size = Vector2(210, 30 if ups.size() > 1 else 36)
		b.clip_text = true
		Kit.fit_text(b, label, 184.0, 14, 10)
		if can > 0:
			Style.make_primary(b)
		upv.add_child(b)
	if _can_dismiss() and not d.get("hero", false):
		var b1 := Kit.button("−1", _dismiss.bind(u, 1), 15, "Send one man home")
		b1.custom_minimum_size = Vector2(48, 36)
		h.add_child(b1)
		var b2 := Kit.button("Dismiss", _dismiss.bind(u, n), 15, "Send them all home")
		b2.custom_minimum_size = Vector2(96, 36)
		h.add_child(b2)
	return c


## The lord himself at the head of the roster, as in a muster roll.
func _hero_row(l: Lord) -> Control:
	var c := Kit.card(true)
	var h := Kit.hbox(14)
	c.add_child(h)
	var well := Kit.inset(2)
	well.custom_minimum_size = Vector2(62, 68)
	var tex: Texture2D = ui.portraits.model_tex(l.model) if ui and ui.portraits and ui.portraits.has_method("model_tex") else null
	var r := Style.icon_rect(tex if tex else Kit.lord_crest(state, l), 62)
	r.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED if tex else TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	r.custom_minimum_size = Vector2(62, 68)
	well.add_child(r)
	h.add_child(well)
	var nv := Kit.vbox(0)
	nv.custom_minimum_size.x = 300
	h.add_child(nv)
	nv.add_child(Style.label("%s  ♚" % Kit.lord_name(l), 19, Style.GOLD_BRIGHT, &"title_bold"))
	nv.add_child(Style.label(Kit.lord_title(state, l), 15, Style.TEXT_DIM, &"italic"))
	var hl := Style.label("1", 22, Style.TEXT, &"body_bold")
	hl.custom_minimum_size.x = 70
	h.add_child(hl)
	var info := Kit.hbox(18)
	h.add_child(info)
	info.add_child(Kit.stat("✦", "%s renown" % Kit.fmt(l.renown), "Renown raises your clan tier and the men you may lead", 16))
	info.add_child(Kit.stat(Style.res_icon(&"gold"), Kit.fmt(l.gold), "Your purse", 16, Style.GOLD_BRIGHT))
	if l.captive_of >= 0:
		info.add_child(Style.label("Held captive", 16, Style.BAD, &"body_bold"))
	return c


func _portrait(u: StringName) -> Control:
	var well := Kit.inset(2)
	well.custom_minimum_size = Vector2(62, 68)
	var tex: Texture2D = ui.portraits.unit_tex(u) if ui and ui.portraits else null
	if tex:
		var r := Style.icon_rect(tex, 62)
		r.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
		r.custom_minimum_size = Vector2(62, 68)
		well.add_child(r)
	else:
		var g := Style.label(Style.role_glyph(u), 30, Style.GOLD, &"symbols")
		g.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		g.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		well.add_child(g)
	return well


func _fill_side(p: Party) -> void:
	Kit.clear(_side)
	var comp := Kit.composition(p.troops)
	var box := Kit.inset(14)
	_side.add_child(box)
	var v := Kit.vbox(8)
	box.add_child(v)
	v.add_child(Kit.heading("Composition", 17))
	var total := maxf(1.0, float(comp[&"total"]))
	for r: StringName in [&"infantry", &"ranged", &"cavalry", &"other"]:
		var n := int(comp[r])
		if r == &"other" and n == 0:
			continue
		var h := Kit.hbox(8)
		var gl := Style.label(String(Style.GLYPHS.get(r, "✚")), 18, Kit.ROLE_COLORS[r].lightened(0.3), &"symbols")
		gl.custom_minimum_size.x = 24
		h.add_child(gl)
		var nm := Style.label(String(Kit.ROLE_NAMES.get(r, "Others")), 17, Style.TEXT, &"body_bold")
		nm.custom_minimum_size.x = 110
		h.add_child(nm)
		h.add_child(Kit.meter(float(n) / total, Kit.ROLE_COLORS[r], 190, 10))
		h.add_child(Style.label(str(n), 17, Style.TEXT, &"body_bold"))
		v.add_child(h)
	# prisoners
	var pb := Kit.inset(14)
	pb.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_side.add_child(pb)
	var pv := Kit.vbox(6)
	pb.add_child(pv)
	pv.add_child(Kit.heading("Prisoners", 17))
	var any := false
	for l in state.lords:
		if l.captive_of == p.id:
			any = true
			var h2 := Kit.hbox(8)
			h2.add_child(Style.icon_rect(Kit.lord_crest(state, l), 26))
			var lv := Kit.vbox(0)
			h2.add_child(lv)
			lv.add_child(Style.label("%s, %s" % [Kit.lord_name(l), Kit.lord_title(state, l)], 16, Style.GOLD_BRIGHT, &"body_bold"))
			if l.user.has("ransom_day"):
				var dd := float(l.user.ransom_day) - state.day
				lv.add_child(Style.label("His ransom is expected %s." % ("any day now" if dd <= 1.0 else "in about %d days" % int(ceil(dd))),
					14, Style.TEXT_DIM, &"italic"))
			pv.add_child(h2)
	var pc := 0
	for t: Dictionary in p.prisoners:
		var n2 := int(t.get("count", 0))
		if n2 <= 0:
			continue
		any = true
		pc += n2
		var h3 := Kit.hbox(8)
		h3.add_child(Style.label(Style.role_glyph(StringName(t.get("unit", &""))), 16, Style.TEXT_DIM, &"symbols"))
		var nl := Style.label(Kit.unit_name(StringName(t.get("unit", &""))), 16, Style.TEXT, &"body")
		nl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		h3.add_child(nl)
		h3.add_child(Style.label(str(n2), 16, Style.TEXT, &"body_bold"))
		pv.add_child(h3)
	if not any:
		pv.add_child(Style.label("You hold no prisoners.", 16, Style.TEXT_DIM, &"italic"))
	elif pc > 0 and sim and sim.has_method("ransom_prisoners"):
		pv.add_child(Kit.button("Sell prisoners (%d)" % pc, func() -> void:
			sim.call("ransom_prisoners", p)
			refresh(), 16, "Ransom common prisoners at the next town"))
	elif pc > 0:
		pv.add_child(Kit.wrap("Ransom brokers in any town or castle of your realm will buy common prisoners when you ride in.",
			14, Style.TEXT_DIM, &"italic"))


## Upgrade paths for one unit of the party: [{from, to, name, ready, cost: {gold}, xp_need}].
func _upgrades_for(p: Party, u: StringName) -> Array:
	if sim == null or not sim.has_method("upgrade_options"):
		return []
	var all: Array = sim.call("upgrade_options", p)
	return all.filter(func(o: Dictionary) -> bool: return StringName(o.get("from", &"")) == u)


func _can_dismiss() -> bool:
	return sim != null and (sim.has_method("dismiss") or sim.has_method("take_troops"))


func _dismiss(u: StringName, n: int) -> void:
	var p := me()
	if p == null or not _can_dismiss():
		return
	var gone := n
	if sim.has_method("dismiss"):
		sim.call("dismiss", p, u, n)
	else:
		gone = int(sim.call("take_troops", p.troops, u, n))
		if sim.has_method("party_speed"):
			p.speed = float(sim.call("party_speed", p))
	if gone > 0:
		toast("%d %s were sent home." % [gone, Kit.unit_name(u)], &"info")
	refresh()


func _upgrade(u: StringName, to: StringName, n: int) -> void:
	var p := me()
	if p and sim and sim.has_method("upgrade"):
		if n > 0 and bool(sim.call("upgrade", p, u, to, n)):
			toast("%d men trained as %s." % [n, Kit.unit_name(to)], &"good")
			Kit.sound(&"ui_confirm")
		else:
			toast("Training failed: not enough gold or experience.", &"bad")
	refresh()


## The first of `names` present in `d` as a StringName or String key (null if none).
func _key(d: Dictionary, names: Array) -> Variant:
	for n: String in names:
		if d.has(StringName(n)):
			return StringName(n)
		if d.has(n):
			return n
	return null
