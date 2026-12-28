extends "res://campaign/ui/screens/screen.gd"
## Encounter menu: where (place, terrain, battle biome), who (both sides' lords, men,
## composition, strength; a besieged town's walls and garrison), the odds, then the choices:
##   1 Fight from your camp (&"conquest": RTS from one castle)   2 Pitched battle (&"field")
##   Storm / defend the walls (&"siege")   Send in your captains (&"auto")   Retreat (&"retreat")
## -> CampaignBridge.choose(enc, mode). Keys 1..5 pick a choice. Esc does nothing (choose!).

var enc: Dictionary
var _choices: Array = []                ## [mode, title]
var _chosen := false


func _build() -> void:
	if state == null or enc.is_empty():
		return
	var sides := CampaignBridge.sides_of(enc)
	var kind: StringName = enc.get("kind", &"field")
	var town := state.settlement(int(enc.get("settlement", -1)))
	var bandits := false
	for pid in sides[1]:
		var bp := state.party(int(pid))
		if bp and (bp.kind == &"bandit" or bp.faction < 0):
			bandits = true
	var art := Kit.encounter_art(kind, bandits)
	if art:
		add_child(Kit.painting(art, Color(0.85, 0.82, 0.80)))
	else:
		add_backdrop()
	var dim := ColorRect.new()
	dim.color = Color(0, 0, 0, 0.30)
	dim.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	dim.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(dim)
	var pos: Vector2 = enc.get("pos", Vector2.ZERO)
	var pside := int(enc.get("player_side", 0))
	var title := ""
	if kind == &"siege" and town:
		title = ("Siege of %s" % town.name) if pside == 0 else ("%s is assaulted!" % town.name)
	elif kind == &"raid" and town:
		title = ("Raid on %s" % town.name) if pside == 0 else ("%s is raided!" % town.name)
	else:
		var near := Kit.nearest_settlement(state, pos)
		title = ("Battle near %s" % near.name) if near else "Battle in the Holy Land"
	var terrain := Game.cmap.terrain_at(pos) if Game.cmap else &"plain"
	var biome := Game.cmap.biome_at(pos) if Game.cmap else &"levant"
	var hour := fposmod(state.day, 1.0) * 24.0
	var tod := "dawn" if hour < 7.0 else ("morning" if hour < 11.0 else ("midday" if hour < 15.0 else ("afternoon" if hour < 18.0 else ("dusk" if hour < 20.0 else "night"))))
	var sub := "%s  ·  %s  ·  %s, %s" % [Kit.terrain_text(terrain), Kit.biome_text(biome), state.date_text(), tod]
	var c := CenterContainer.new()
	c.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	c.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(c)
	var p := Kit.panel(26)
	p.custom_minimum_size = Vector2(1500, 0)
	c.add_child(p)
	var v := Kit.vbox(12)
	p.add_child(v)
	var tt := Style.title(title, 44)
	tt.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	v.add_child(tt)
	var sl := Style.label(sub, 18, Style.TEXT_DIM, &"italic")
	sl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	v.add_child(sl)
	if bool(enc.get("join", false)):
		# an AI battle the player rode into: name the friends already fighting
		var friends := []
		for pid: Variant in enc.get("attackers" if pside == 0 else "defenders", []):
			var fp := state.party(int(pid))
			if fp and fp != me():
				friends.append(Kit.party_label(state, fp))
		var jl := Style.label("You ride to the aid of %s." % (", ".join(friends) if not friends.is_empty() else "your allies"),
			19, Style.GOOD.lerp(Style.TEXT, 0.4), &"body_bold")
		jl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		v.add_child(jl)
	v.add_child(Style.divider(0.85))
	# sides
	var pw := [0.0, 0.0]
	var men := [0, 0]
	var row := Kit.hbox(20)
	v.add_child(row)
	var cols := []
	for i in 2:
		var info := _side_info(sides[i], town, i)
		pw[i] = float(info.power)
		men[i] = int(info.men)
		cols.append(_side_panel(info, i == 0, (pside if i == 0 else 1 - pside) == 0))
	row.add_child(cols[0])
	row.add_child(_odds(pw[0], pw[1], men[0], men[1]))
	row.add_child(cols[1])
	v.add_child(Style.divider(0.6))
	# choices
	var defending_siege := kind == &"siege" and pside == 1
	_choices.clear()
	if kind == &"siege":
		if pside == 0:
			_choices.append([&"siege", "Storm the walls", "♜", "Lead the assault with ladders, rams and siege towers. Real-time siege battle."])
		else:
			_choices.append([&"siege", "Defend the walls", "♜", "Man the walls of %s and throw them back. Real-time siege battle." % (town.name if town else "the town")])
			_choices.append([&"field", "Sally forth", "⚔", "Ride out and meet them on open ground before the gates."])
	else:
		_choices.append([&"conquest", "Fight from your camp", "⚒",
			"A real-time war of castles: both sides start from one stronghold with their warband, workers and a war chest. Build, recruit, then crush them."])
		_choices.append([&"field", "Pitched battle", "⚔", "Draw up your warband on open ground and command it in person."])
	_choices.append([&"auto", "Send in your captains", "⚑", "Resolve it at once. Quick, but expect heavier losses than under your own command."])
	_choices.append([&"retreat", "Withdraw" if pside == 0 and not defending_siege else "Retreat", "➜",
		"Break away. The enemy may cut down part of your rearguard." if pside == 1 else "Leave them be and ride on."])
	var list := Kit.vbox(6)
	v.add_child(list)
	for i in _choices.size():
		list.add_child(_choice_button(i))
	var hint := Style.label("Press 1–%d to choose" % _choices.size(), 15, Style.TEXT_DIM, &"italic")
	hint.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	v.add_child(hint)


func _side_info(pids: Array, town: Settlement, i: int) -> Dictionary:
	var troops := []
	var parties := []
	var power := 0.0
	var fid := -99
	for pid in pids:
		var p := state.party(int(pid))
		if p == null:
			continue
		parties.append(p)
		troops.append_array(p.troops)
		if sim:
			power += sim.power_of(p)
		if fid == -99:
			fid = p.faction
	var garrison := 0
	var walls := -1
	if town and town.is_fief():
		var town_side := false
		for p: Party in parties:
			if p.faction == town.faction:
				town_side = true
		if parties.is_empty() and i == 1:
			town_side = true
		if town_side:
			walls = town.walls
			garrison = town.troops_total()
			troops.append_array(town.garrison)
			if sim and not town.garrison.is_empty():
				var tmp := Party.new()
				tmp.troops = town.garrison
				power += sim.power_of(tmp)
			if fid == -99:
				fid = town.faction
	if fid == -99:
		fid = -1
	var n := 0
	for t: Dictionary in troops:
		n += int(t.get("count", 0))
	return {"parties": parties, "troops": troops, "power": power, "men": n, "faction": fid, "garrison": garrison, "walls": walls}


func _side_panel(info: Dictionary, mine: bool, attacking: bool) -> Control:
	var c := Kit.inset(16)
	c.custom_minimum_size = Vector2(520, 330)
	var v := Kit.vbox(8)
	c.add_child(v)
	var fid := int(info.faction)
	var h := Kit.hbox(14)
	v.add_child(h)
	var crest := Kit.crest_of(state, fid) if fid >= 0 else null
	if crest:
		h.add_child(Style.icon_rect(crest, 78))
	var tv := Kit.vbox(0)
	tv.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	h.add_child(tv)
	tv.add_child(Style.label("YOUR SIDE" if mine else "THE ENEMY", 15, Style.GOLD if mine else Style.BAD, &"roman_bold"))
	var fn := Style.title(Kit.faction_name(state, fid), 26)
	fn.clip_text = true
	tv.add_child(fn)
	tv.add_child(Style.label("Attacking" if attacking else "Defending", 16, Style.TEXT_DIM, &"italic"))
	var big := Kit.hbox(10)
	v.add_child(big)
	big.add_child(Style.label(Kit.fmt(int(info.men)), 40, Style.TEXT, &"title_bold"))
	big.add_child(Style.label("men", 20, Style.TEXT_DIM, &"italic"))
	big.add_child(Kit.expand())
	big.add_child(Kit.comp_line(info.troops, 17))
	v.add_child(Kit.comp_bar(info.troops, 480, 9))
	var plist := Kit.vbox(3)
	for p: Party in info.parties:
		var l := state.lord(p.leader) if p.leader >= 0 else null
		var r := Kit.hbox(8)
		r.add_child(Style.label("⚑", 15, Kit.faction_color(state, p.faction).lightened(0.3), &"symbols"))
		var nm := Style.label(("%s, %s" % [Kit.lord_name(l), Kit.lord_title(state, l)]) if l else Kit.party_label(state, p), 17, Style.TEXT, &"body_bold")
		nm.clip_text = true
		nm.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		r.add_child(nm)
		r.add_child(Style.label("%d" % p.size(), 17, Style.TEXT_DIM, &"body"))
		plist.add_child(r)
	if int(info.walls) >= 0:
		var r2 := Kit.hbox(8)
		r2.add_child(Style.label("♜", 15, Style.GOLD, &"symbols"))
		r2.add_child(Style.label("Walls %d / 3  ·  garrison %d" % [int(info.walls), int(info.garrison)], 17, Style.TEXT, &"body_bold"))
		plist.add_child(r2)
	if plist.get_child_count() == 0:
		plist.add_child(Style.label("No one.", 16, Style.TEXT_DIM, &"italic"))
	v.add_child(plist)
	return c


func _odds(ours: float, theirs: float, m0: int, m1: int) -> Control:
	var v := Kit.vbox(8)
	v.custom_minimum_size = Vector2(330, 0)
	v.alignment = BoxContainer.ALIGNMENT_CENTER
	var vs := Style.title("VS", 54, Style.GOLD)
	vs.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	v.add_child(vs)
	var share := ours / maxf(0.001, ours + theirs)
	var bar := HBoxContainer.new()
	bar.add_theme_constant_override("separation", 0)
	bar.custom_minimum_size = Vector2(300, 16)
	bar.mouse_filter = Control.MOUSE_FILTER_PASS
	bar.tooltip_text = "Estimated strength: yours %s, theirs %s" % [Kit.fmt(ours), Kit.fmt(theirs)]
	var a := ColorRect.new()
	a.color = Style.GOLD
	a.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	a.size_flags_stretch_ratio = maxf(0.02, share)
	a.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var b := ColorRect.new()
	b.color = Style.BAD
	b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	b.size_flags_stretch_ratio = maxf(0.02, 1.0 - share)
	b.mouse_filter = Control.MOUSE_FILTER_IGNORE
	bar.add_child(a)
	bar.add_child(b)
	v.add_child(bar)
	var verdict := "Even odds"
	var col := Style.WARN
	if share >= 0.72:
		verdict = "Overwhelming advantage"
		col = Style.GOOD
	elif share >= 0.57:
		verdict = "The odds favour you"
		col = Style.GOOD.lerp(Style.WARN, 0.3)
	elif share <= 0.25:
		verdict = "Hopeless odds"
		col = Style.BAD
	elif share <= 0.43:
		verdict = "The odds are against you"
		col = Style.BAD.lerp(Style.WARN, 0.4)
	var vl := Style.label(verdict, 20, col, &"body_bold")
	vl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	v.add_child(vl)
	var ml := Style.label("%s men against %s" % [Kit.fmt(m0), Kit.fmt(m1)], 16, Style.TEXT_DIM, &"italic")
	ml.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	v.add_child(ml)
	return v


func _choice_button(i: int) -> Control:
	var ch: Array = _choices[i]
	var mode: StringName = ch[0]
	var b := Kit.button("", _choose.bind(mode), 18, "")
	if i == 0:
		Style.make_primary(b)
	b.custom_minimum_size = Vector2(0, 76)
	var m := MarginContainer.new()
	m.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	m.add_theme_constant_override("margin_left", 18)
	m.add_theme_constant_override("margin_right", 18)
	m.mouse_filter = Control.MOUSE_FILTER_IGNORE
	b.add_child(m)
	var h := Kit.hbox(16)
	m.add_child(h)
	var key := Style.label(str(i + 1), 22, Style.GOLD_BRIGHT, &"roman_bold")
	key.custom_minimum_size = Vector2(30, 0)
	key.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	key.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	h.add_child(key)
	var g := Style.label(String(ch[2]), 28, Style.GOLD, &"symbols")
	g.custom_minimum_size = Vector2(36, 0)
	g.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	h.add_child(g)
	var tv := Kit.vbox(0)
	tv.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	tv.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	h.add_child(tv)
	tv.add_child(Style.label(String(ch[1]), 21, Style.GOLD_BRIGHT if i == 0 else Style.TEXT, &"title_bold"))
	var d := Style.label(String(ch[3]), 15, Style.TEXT_DIM, &"body")
	d.clip_text = true
	tv.add_child(d)
	return b


func handle_key(k: InputEventKey) -> bool:
	var idx := -1
	match k.keycode:
		KEY_1, KEY_KP_1: idx = 0
		KEY_2, KEY_KP_2: idx = 1
		KEY_3, KEY_KP_3: idx = 2
		KEY_4, KEY_KP_4: idx = 3
		KEY_5, KEY_KP_5: idx = 4
	if idx >= 0 and idx < _choices.size():
		_choose(_choices[idx][0])
		return true
	return k.keycode == KEY_ESCAPE      # an encounter must be answered


func on_escape() -> void:
	pass


func _choose(mode: StringName) -> void:
	if _chosen:
		return
	_chosen = true
	Kit.sound(&"ui_confirm")
	var e := enc
	if state and not state.encounter.is_empty() and int(state.encounter.get("id", -1)) == int(enc.get("id", -2)):
		e = state.encounter
	CampaignBridge.choose(e, mode)
	if mode == &"retreat":
		toast("You break away from the enemy.", &"info")
	if is_inside_tree() and (state == null or state.encounter.is_empty() or mode == &"retreat"):
		close()
