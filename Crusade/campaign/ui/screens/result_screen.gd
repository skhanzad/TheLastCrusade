extends "res://campaign/ui/screens/screen.gd"
## After a battle (fought or auto-resolved): victory / defeat, both sides' fallen and wounded by
## unit (from a snapshot taken before the result was applied), and the spoils the simulation
## reports (renown, loot, prisoners, captured lords, a captured town).

var result: Dictionary
var before := {}                        ## party id -> [{unit, count, wounded}]
var before_meta := {}                   ## party id -> {name, faction, leader}
var enc := {}
var preview_only := false               ## dev page: the result was not applied


func _build() -> void:
	if state == null or result.is_empty():
		return
	var ps := _player_side()
	var art := Kit.encounter_art(StringName(enc.get("kind", &"field")), _bandits())
	if art:
		add_child(Kit.painting(art, Color(0.42, 0.40, 0.38)))
		add_child(Kit.shade(0.25, 0.7))
	else:
		add_backdrop(Color(0.03, 0.02, 0.015, 0.7))
	var winner := int(result.get("winner", -1))
	var won := winner == ps
	var f := state.faction(state.player_faction)
	var c := CenterContainer.new()
	c.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	c.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(c)
	var p := Kit.panel(30)
	p.custom_minimum_size = Vector2(1300, 0)
	c.add_child(p)
	var v := Kit.vbox(12)
	p.add_child(v)
	var head := Kit.hbox(20)
	head.alignment = BoxContainer.ALIGNMENT_CENTER
	v.add_child(head)
	head.add_child(Style.icon_rect(Kit.crest_of(state, f.id) if f else Style.crest(&"crusader"), 96))
	var tv := Kit.vbox(0)
	tv.alignment = BoxContainer.ALIGNMENT_CENTER
	head.add_child(tv)
	var t := Style.title("Victory" if won else "Defeat", 60, Style.GOLD_BRIGHT if won else Color(0.95, 0.45, 0.38))
	t.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	tv.add_child(t)
	var fl := Style.flavour_label("victory" if won else "defeat", 30)
	fl.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	tv.add_child(fl)
	var enemy_name := _side_name(1 - ps)
	var place := ""
	var town := state.settlement(int(result.get("town", enc.get("settlement", -1))))
	if town:
		place = "at %s" % town.name
	elif enc.has("pos"):
		place = Kit.where(state, enc.pos)
		if not place.begins_with("at ") and not place.begins_with("near ") and not place.begins_with("in "):
			place = ", " + place
	var how := "Your captains carried the day" if result.get("auto", false) else "Your warband carried the field"
	var at := ("" if place.begins_with(",") else " ") + place if place != "" else ""
	var sub := ("%s against %s%s." % [how, enemy_name, at]) if won else \
		("%s beat you%s. Your men scatter and regroup." % [enemy_name, at])
	if bool(result.get("captured_town", false)) and town:
		sub = ("%s has fallen to you!" % town.name) if won else ("%s held." % town.name)
	var sl := Kit.wrap(sub, 20, Style.TEXT, &"italic")
	sl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	v.add_child(sl)
	if preview_only:
		v.add_child(Style.label("(preview: nothing was applied)", 14, Style.TEXT_DIM, &"italic"))
	v.add_child(Style.divider(0.85))
	var cols := Kit.hbox(20)
	v.add_child(cols)
	cols.add_child(_losses(ps, "Your losses"))
	cols.add_child(_losses(1 - ps, "Enemy losses"))
	var spoils := _spoils(won)
	if spoils:
		v.add_child(spoils)
	v.add_child(Kit.gap(0, 4))
	var foot := Kit.hbox(10)
	foot.alignment = BoxContainer.ALIGNMENT_CENTER
	v.add_child(foot)
	var b := Kit.primary("Continue", close, 21)
	b.custom_minimum_size = Vector2(260, 54)
	foot.add_child(b)


func handle_key(k: InputEventKey) -> bool:
	if k.keycode in [KEY_ENTER, KEY_KP_ENTER, KEY_SPACE]:
		close()
		return true
	return false


func _player_side() -> int:
	if enc.has("player_side"):
		return int(enc.player_side)
	var me_p := me()
	var sides: Array = result.get("sides", [])
	for i in sides.size():
		for t: Dictionary in sides[i].get("troops_left", []):
			if me_p and int(t.get("party", -1)) == me_p.id:
				return i
	return 0


func _side_pids(i: int) -> Array:
	var out := []
	var sides: Array = result.get("sides", [])
	if i < sides.size():
		for t: Dictionary in sides[i].get("troops_left", []):
			var pid := int(t.get("party", -1))
			if pid >= 0 and not pid in out:
				out.append(pid)
	if not enc.is_empty():
		for pid in enc.get("attackers" if i == 0 else "defenders", []):
			if not int(pid) in out:
				out.append(int(pid))
	return out


func _side_name(i: int) -> String:
	for pid in _side_pids(i):
		var m: Dictionary = before_meta.get(pid, {})
		if not m.is_empty():
			var l := state.lord(int(m.get("leader", -1)))
			if l:
				return Kit.lord_name(l)
			return String(m.get("name", "the enemy"))
		var p := state.party(pid)
		if p:
			return Kit.party_label(state, p)
	return "the enemy"


func _losses(i: int, title: String) -> Control:
	var c := Kit.inset(14)
	c.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	c.custom_minimum_size = Vector2(600, 0)
	var v := Kit.vbox(6)
	c.add_child(v)
	# before / after by unit
	var b := {}
	var bw := {}
	var a := {}
	var aw := {}
	var pids := _side_pids(i)
	for pid in pids:
		for t: Dictionary in before.get(pid, []):
			var u := StringName(t.get("unit", &""))
			b[u] = int(b.get(u, 0)) + int(t.get("count", 0))
			bw[u] = int(bw.get(u, 0)) + int(t.get("wounded", 0))
	var sides: Array = result.get("sides", [])
	if i < sides.size():
		for t: Dictionary in sides[i].get("troops_left", []):
			var u := StringName(t.get("unit", &""))
			a[u] = int(a.get(u, 0)) + int(t.get("count", 0))
			aw[u] = int(aw.get(u, 0)) + int(t.get("wounded", 0))
	var dead_total := 0
	var wounded_total := 0
	var rows := []
	for u in b:
		var dead := maxi(0, int(b[u]) - int(a.get(u, 0)))
		var wnd := maxi(0, int(aw.get(u, 0)) - int(bw.get(u, 0)))
		dead_total += dead
		wounded_total += wnd
		if dead > 0 or wnd > 0:
			rows.append([u, dead, wnd, int(b[u])])
	var h := Kit.hbox(10)
	h.add_child(Style.label(title, 22, Style.GOLD_BRIGHT, &"title_bold"))
	h.add_child(Kit.expand())
	h.add_child(Style.label("%d fallen  ·  %d wounded" % [dead_total, wounded_total], 18, Style.TEXT, &"body_bold"))
	v.add_child(h)
	v.add_child(Style.divider(0.5))
	if rows.is_empty():
		v.add_child(Style.label("No losses." if not before.is_empty() else "No count was kept.", 17, Style.TEXT_DIM, &"italic"))
	rows.sort_custom(func(x: Array, y: Array) -> bool: return int(x[1]) > int(y[1]))
	for r: Array in rows.slice(0, 9):
		var rh := Kit.hbox(8)
		rh.add_child(Style.label(Style.role_glyph(r[0]), 16, Kit.ROLE_COLORS[Kit.unit_role(r[0])].lightened(0.3), &"symbols"))
		var nm := Style.label(Kit.unit_name(r[0]), 17, Style.TEXT, &"body_bold")
		nm.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		rh.add_child(nm)
		rh.add_child(Style.label("☠ %d" % int(r[1]), 17, Style.BAD.lerp(Style.TEXT, 0.25), &"body_bold"))
		var wl := Style.label("✚ %d" % int(r[2]), 17, Style.WARN, &"body_bold")
		wl.custom_minimum_size.x = 70
		rh.add_child(wl)
		rh.add_child(Style.label("of %d" % int(r[3]), 15, Style.TEXT_DIM, &"body"))
		v.add_child(rh)
	if i < sides.size() and bool(sides[i].get("retinue_lost", false)):
		v.add_child(Style.label("Their lord's household was cut down.", 16, Style.BAD, &"italic"))
	return c


func _spoils(won: bool) -> Control:
	var items := []
	var rw: Dictionary = result.get("rewards", {})
	var renown := float(rw.get("renown", result.get("renown", 0.0)))
	var gold := float(rw.get("gold", rw.get("loot", result.get("loot", result.get("gold", 0.0)))))
	var pris: Variant = rw.get("prisoners", result.get("prisoners", 0))
	var np := 0
	if pris is Array:
		for t in pris:
			np += int(t.get("count", 1)) if t is Dictionary else 1
	else:
		np = int(pris)
	if absf(renown) > 0.01:
		items.append(["✦", "%s renown" % Kit.signed(renown), Style.GOLD_BRIGHT])
	if absf(gold) > 0.5:
		items.append([Style.res_icon(&"gold"), "%s gold%s" % [Kit.signed(gold), " looted" if gold > 0 else " lost"], Style.GOLD_BRIGHT if gold > 0 else Style.BAD])
	if np > 0:
		items.append(["⛓", "%d prisoners taken" % np, Style.TEXT])
	var caps: Array = rw.get("lords_captured", result.get("captured_lords", []))
	for lid in caps:
		var l := state.lord(int(lid))
		if l:
			items.append(["♚", "%s taken captive" % Kit.lord_name(l), Style.GOOD if won else Style.BAD])
	if bool(result.get("captured_town", false)):
		var town := state.settlement(int(result.get("town", -1)))
		if town:
			items.append(["♜", "%s captured" % town.name, Style.GOOD if won else Style.BAD])
	if items.is_empty():
		return null
	var c := Kit.inset(12)
	var h := Kit.hbox(36)
	h.alignment = BoxContainer.ALIGNMENT_CENTER
	c.add_child(h)
	for it: Array in items:
		h.add_child(Kit.stat(it[0], String(it[1]), "", 20, it[2]))
	return c


func _bandits() -> bool:
	for side: String in ["attackers", "defenders"]:
		for pid: Variant in enc.get(side, []):
			var p := state.party(int(pid))
			if p and (p.kind == &"bandit" or p.faction < 0):
				return true
	return false
