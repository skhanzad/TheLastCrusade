extends PanelContainer
## Hover card for the campaign map: a warband (name, realm, leader, troops, strength against
## yours, what it is doing) or a settlement (owner, prosperity, garrison, walls, siege, raids,
## production). Follows the mouse, clamped to the screen. Rebuilt when the target changes and
## refreshed twice a second.

const Style = preload("res://ui/style.gd")
const Kit = preload("res://campaign/ui/kit.gd")

var ui                                  ## campaign_ui.gd
var _key := ""
var _body: VBoxContainer
var _t := 0.0
var _at := Vector2.ZERO                ## where show_for placed the card (kept while ui._dev_hold)


func _ready() -> void:
	add_theme_stylebox_override("panel", Style.tooltip_box())
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	custom_minimum_size = Vector2(330, 0)
	visible = false
	_body = Kit.vbox(4)
	add_child(_body)


## Show for {kind, id} (from map.pick) or hide with {}.
func show_for(hit: Dictionary, mouse: Vector2) -> void:
	var kind: StringName = hit.get("kind", &"")
	if kind != &"party" and kind != &"settlement":
		visible = false
		_key = ""
		return
	var key := "%s:%d" % [String(kind), int(hit.get("id", -1))]
	if key != _key:
		_key = key
		_rebuild(kind, int(hit.get("id", -1)))
	visible = _body.get_child_count() > 0
	_at = mouse
	_place(mouse)


func hide_tip() -> void:
	visible = false
	_key = ""


func _process(dt: float) -> void:
	if not visible:
		return
	_t += dt
	if _t > 0.5 and _key != "":
		_t = 0.0
		var parts := _key.split(":")
		_rebuild(StringName(parts[0]), int(parts[1]))
	_place(_at if ui and ui.get("_dev_hold") else get_viewport().get_mouse_position())


func _place(mouse: Vector2) -> void:
	reset_size()
	var vp := get_viewport_rect().size
	var p := mouse + Vector2(22, 24)
	if p.x + size.x > vp.x - 8:
		p.x = mouse.x - size.x - 18
	if p.y + size.y > vp.y - 8:
		p.y = vp.y - size.y - 8
	position = Vector2(maxf(8.0, p.x), maxf(8.0, p.y))


func _rebuild(kind: StringName, id: int) -> void:
	Kit.clear(_body)
	var st: CampaignState = ui.state
	if st == null:
		return
	if kind == &"party":
		var p := st.party(id)
		if p:
			_party(st, p)
	else:
		var s := st.settlement(id)
		if s:
			_settlement(st, s)


func _head(tex: Texture2D, name_: String, sub: String, col: Color) -> void:
	var h := Kit.hbox(10)
	if tex:
		h.add_child(Style.icon_rect(tex, 40))
	var v := Kit.vbox(-2)
	var t := Style.label(name_, 21, col, &"title_bold")
	t.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.7))
	t.add_theme_constant_override("outline_size", 3)
	v.add_child(t)
	v.add_child(Style.label(sub, 15, Style.TEXT_DIM, &"italic"))
	h.add_child(v)
	_body.add_child(h)
	_body.add_child(Style.divider(0.6))


func _row(label: String, value: String, col := Style.NO_COLOR) -> void:
	var h := Kit.hbox(8)
	var a := Style.label(label, 16, Style.TEXT_DIM, &"body")
	a.custom_minimum_size.x = 104
	h.add_child(a)
	var b := Style.label(value, 16, Style.TEXT if col == Style.NO_COLOR else col, &"body_bold")
	b.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	b.custom_minimum_size.x = 200
	b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	h.add_child(b)
	_body.add_child(h)


func _hint(text: String) -> void:
	_body.add_child(Kit.gap(0, 2))
	var l := Style.label(text, 14, Color(Style.TEXT_DIM, 0.85), &"italic")
	_body.add_child(l)


func _party(st: CampaignState, p: Party) -> void:
	var me := st.player_party()
	var rel := Kit.relation(st, p.faction, p.leader)
	if p == me:
		rel = &"self"
	var l := st.lord(p.leader) if p.leader >= 0 else null
	var kind_txt := String(p.kind).capitalize()
	if p.kind == &"lord":
		kind_txt = "Warband"
	elif p.kind == &"bandit":
		kind_txt = "Brigands"
	elif p.kind == &"caravan":
		kind_txt = "Caravan"
	elif p.kind == &"villagers":
		kind_txt = "Villagers"
	_head(Kit.crest_of(st, p.faction) if p.faction >= 0 else null, Kit.party_label(st, p),
		"%s  ·  %s" % [kind_txt, Kit.faction_name(st, p.faction)], Kit.relation_color(rel))
	if l:
		_row("Led by", "%s, %s" % [Kit.lord_name(l), Kit.lord_title(st, l)])
	_row("Stance", Kit.relation_text(rel), Kit.relation_color(rel))
	var wd := p.size() - p.healthy()
	_row("Troops", "%d men%s" % [p.size(), ("  (%d wounded)" % wd) if wd > 0 else ""])
	var cl := Kit.comp_line(p.troops, 15)
	cl.add_child(Kit.gap(6))
	_body.add_child(cl)
	_body.add_child(Kit.comp_bar(p.troops, 300, 6))
	if me and p != me and ui.sim:
		var mine: float = ui.sim.power_of(me)
		var theirs: float = ui.sim.power_of(p)
		var o: Array = Kit.odds(theirs / maxf(1.0, mine))
		_row("Strength", String(o[0]), o[1])
	if p.army >= 0 and p.army != p.id:
		var a := st.party(p.army)
		if a:
			_row("Army", "Marching with %s" % Kit.party_label(st, a))
	_row("Doing", Kit.party_state_text(st, p))
	if p == me:
		_hint("Your warband  ·  P for details")
	elif rel == &"enemy" or rel == &"bandit":
		_hint("Left-click: attack  ·  Right-click: more orders")
	else:
		_hint("Left-click: ride to them  ·  Right-click: more orders")


func _settlement(st: CampaignState, s: Settlement) -> void:
	var rel := Kit.relation(st, s.faction, s.owner)
	_head(Kit.crest_of(st, s.faction), s.name, "%s  ·  %s" % [Kit.kind_name(s), Kit.faction_name(st, s.faction)],
		Kit.relation_color(rel))
	_row("Held by", Kit.owner_name(st, s))
	_row("Stance", Kit.relation_text(rel), Kit.relation_color(rel))
	var ph := Kit.hbox(8)
	var pl := Style.label("Prosperity", 16, Style.TEXT_DIM, &"body")
	pl.custom_minimum_size.x = 104
	ph.add_child(pl)
	ph.add_child(Kit.meter(s.prosperity, Style.GOOD.lerp(Style.GOLD, 0.4), 140, 8))
	ph.add_child(Style.label(Kit.pct(s.prosperity), 15, Style.TEXT, &"body_bold"))
	_body.add_child(ph)
	if s.is_fief():
		var g := s.troops_total()
		_row("Garrison", "%d men%s" % [g, ("  (%d militia)" % s.militia) if s.militia > 0 else ""])
		_row("Walls", ["None", "Palisade and towers", "Stone walls", "Great walls"][clampi(s.walls, 0, 3)]
			+ ("  (breached)" if s.wall_hp < 0.5 else ""))
	else:
		var b := st.settlement(s.bound_to)
		if b:
			_row("Bound to", b.name)
	if not s.siege.is_empty():
		var by := ""
		for pid in s.siege.get("parties", []):
			var bp := st.party(int(pid))
			if bp:
				by = Kit.party_label(st, bp)
				break
		_row("Siege", ("Besieged by %s" % by) if by != "" else "Under siege", Style.BAD)
	if s.raided_until > st.day:
		_row("Raided", "Recovering for %s" % Kit.days_text(s.raided_until - st.day), Style.WARN)
	if not s.production.is_empty():
		var h := Kit.hbox(10)
		var a := Style.label("Produces", 16, Style.TEXT_DIM, &"body")
		a.custom_minimum_size.x = 104
		h.add_child(a)
		for k: StringName in Defs.RESOURCES:
			var v := float(s.production.get(k, s.production.get(String(k), 0.0)))
			if absf(v) < 0.05:
				continue
			h.add_child(Style.icon_rect(Style.res_icon(k), 20))
			h.add_child(Style.label(Kit.signed(v, 1 if absf(v) < 10.0 else 0), 15, Style.GOOD if v > 0.0 else Style.BAD, &"body_bold"))
		_body.add_child(h)
	var me := st.player_party()
	if me:
		var km := me.pos.distance_to(s.pos)
		_row("Distance", "%d km  ·  %s" % [int(round(km)), Kit.days_text(km / Kit.party_speed(me))])
	if rel == &"enemy":
		_hint("Left-click: march on it  ·  Right-click: besiege or raid")
	else:
		_hint("Left-click: travel and enter  ·  Right-click: more")
