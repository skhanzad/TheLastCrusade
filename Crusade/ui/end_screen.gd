extends Control
## Victory / defeat screen. Usage (on Game.battle_ended):
##   var e = preload("res://ui/end_screen.gd").new(); hud_layer.add_child(e); e.setup(winner)
## `dismissed` fires when the player chooses to keep watching the field.

signal dismissed

const Style = preload("res://ui/style.gd")
const Flow = preload("res://ui/flow.gd")
const PauseMenu = preload("res://ui/pause_menu.gd")

var winner := -1
## Test/preview only: regiments to list instead of the live ones.
var regiments_override: Array = []
var _title: Label
var _panel: Control


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	process_mode = Node.PROCESS_MODE_ALWAYS
	Style.use_culture(Style.player_culture())
	theme = Style.theme()
	mouse_filter = Control.MOUSE_FILTER_STOP


func setup(win: int) -> void:
	winner = win
	for c in get_children():
		c.queue_free()
	var me := Game.player_id()
	var victory := win == me
	var draw := win < 0
	var islamic := Style.culture == &"sultanate"
	var win_tint := Color(0.02, 0.05, 0.10, 0.5) if islamic else Color(0.08, 0.05, 0.03, 0.48)
	add_child(PauseMenu.make_backdrop(Color(0.10, 0.02, 0.015, 0.55) if not victory else win_tint, 2.6))
	add_child(_vignette(Color(0.35, 0.03, 0.02, 0.88) if not victory else (Color(0.03, 0.10, 0.20, 0.8) if islamic else Color(0.25, 0.14, 0.04, 0.75))))
	var pat := Style.pattern()
	if pat:
		var pr := TextureRect.new()
		pr.texture = pat
		pr.set_anchors_preset(Control.PRESET_FULL_RECT)
		pr.stretch_mode = TextureRect.STRETCH_TILE
		pr.texture_repeat = CanvasItem.TEXTURE_REPEAT_ENABLED
		pr.modulate = Color(Style.GOLD, 0.035)
		pr.mouse_filter = Control.MOUSE_FILTER_IGNORE
		add_child(pr)

	var root := VBoxContainer.new()
	root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	root.offset_top = 14
	root.offset_bottom = -24
	root.add_theme_constant_override("separation", 6)
	root.alignment = BoxContainer.ALIGNMENT_BEGIN
	add_child(root)

	# --- title row: crest · VICTORY · crest ------------------------------------
	var trow := HBoxContainer.new()
	trow.alignment = BoxContainer.ALIGNMENT_CENTER
	trow.add_theme_constant_override("separation", 48)
	var f0 := Game.faction(me)
	var foe := _enemy_of(me)
	trow.add_child(Style.icon_rect(Style.crest(f0.culture if f0 else &"crusader"), 136))
	var word := "Stalemate" if draw else ("Victory" if victory else "Defeat")
	var tcol := Style.GOLD_BRIGHT if victory else Color(0.86, 0.16, 0.12)
	_title = Style.label(word.to_upper() if Style.culture != &"crusader" else word, 108, tcol, &"title_black")
	_title.add_theme_color_override("font_outline_color", Color(0.05, 0.02, 0.01, 0.95))
	_title.add_theme_constant_override("outline_size", 14)
	_title.add_theme_color_override("font_shadow_color", Color(0, 0, 0, 0.7))
	_title.add_theme_constant_override("shadow_offset_y", 6)
	_title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	var tv := VBoxContainer.new()
	tv.add_theme_constant_override("separation", -30)
	tv.alignment = BoxContainer.ALIGNMENT_CENTER
	if not draw:
		# Latin "Victoria" / "Clades" in blackletter, or Arabic al-nasr / al-hazima in Kufic
		var fl := Style.flavour_label("victory" if victory else "defeat", 54 if islamic else 46,
			Style.GOLD if victory else Color(0.80, 0.30, 0.22))
		if fl is Label:
			(fl as Label).horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
			tv.add_child(fl)
	tv.add_child(_title)
	trow.add_child(tv)
	var foe_cul: StringName = foe.culture if foe else &"sultanate"
	var fc := Style.icon_rect(Style.crest(foe_cul), 136)
	fc.modulate = Color(1, 1, 1, 0.85) if victory else Color(1, 1, 1, 1)
	trow.add_child(fc)
	root.add_child(trow)

	var line := ""
	if draw:
		line = "Neither host could claim the field."
	elif victory:
		line = "%s is triumphant. Their banners fly over the field." % (f0.name if f0 else "Your host")
	else:
		var wf := Game.faction(win)
		line = "%s has carried the day. Your keep is lost." % (wf.name if wf else "The enemy")
	var sub := Style.label(line, 25, Style.TEXT, &"italic")
	sub.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	root.add_child(sub)
	var meta := "%s  ·  %s" % [Game.setup.name if Game.setup else "Battle", Style.fmt_time(Game.time)]
	var ml := Style.label(meta.to_upper(), 18, Style.GOLD, &"title")
	ml.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	root.add_child(ml)
	if Style.culture != &"":
		var dv := Style.divider(0.9)
		var dh := HBoxContainer.new()
		dh.alignment = BoxContainer.ALIGNMENT_CENTER
		dv.custom_minimum_size = Vector2(760, 24)
		dh.add_child(dv)
		root.add_child(dh)

	var gap := Control.new()
	gap.custom_minimum_size = Vector2(0, 2)
	root.add_child(gap)

	# --- panels ----------------------------------------------------------------
	var prow := HBoxContainer.new()
	prow.alignment = BoxContainer.ALIGNMENT_CENTER
	prow.add_theme_constant_override("separation", 28)
	prow.add_child(_stats_panel())
	prow.add_child(_regiments_panel())
	root.add_child(prow)
	_panel = prow

	var brow := HBoxContainer.new()
	brow.alignment = BoxContainer.ALIGNMENT_CENTER
	brow.add_theme_constant_override("separation", 18)
	var b1 := Style.button("Continue Watching", _dismiss, 20)
	var b2 := Style.button("Restart", Flow.restart, 20)
	var b3 := Style.button("Main Menu", Flow.to_menu, 20)
	for b in [b1, b2, b3]:
		b.custom_minimum_size = Vector2(250, 56)
		brow.add_child(b)
	if Style.culture != &"":
		Style.make_primary(b3 if victory else b2)
	var gap2 := Control.new()
	gap2.custom_minimum_size = Vector2(0, 6)
	root.add_child(gap2)
	root.add_child(brow)

	# --- animate in -------------------------------------------------------------
	modulate.a = 0.0
	_title.pivot_offset = Vector2(300, 70)
	_title.scale = Vector2(1.35, 1.35)
	prow.modulate.a = 0.0
	brow.modulate.a = 0.0
	var tw := create_tween()
	tw.tween_property(self, "modulate:a", 1.0, 0.6)
	tw.parallel().tween_property(_title, "scale", Vector2.ONE, 1.1).set_trans(Tween.TRANS_EXPO).set_ease(Tween.EASE_OUT)
	tw.tween_property(prow, "modulate:a", 1.0, 0.45)
	tw.tween_property(brow, "modulate:a", 1.0, 0.35)
	_title.resized.connect(func() -> void: _title.pivot_offset = _title.size * 0.5)


func _enemy_of(me: int) -> Faction:
	for f in Game.factions:
		if f.id != me:
			return f
	return null


func _vignette(col: Color) -> TextureRect:
	var g := Gradient.new()
	g.set_color(0, Color(col, 0.0))
	g.set_color(1, col)
	g.add_point(0.45, Color(col, 0.0))
	var t := GradientTexture2D.new()
	t.gradient = g
	t.fill = GradientTexture2D.FILL_RADIAL
	t.fill_from = Vector2(0.5, 0.42)
	t.fill_to = Vector2(1.05, 1.0)
	t.width = 256
	t.height = 256
	var r := TextureRect.new()
	r.texture = t
	r.set_anchors_preset(Control.PRESET_FULL_RECT)
	r.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	r.stretch_mode = TextureRect.STRETCH_SCALE
	r.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return r


func _stats_panel() -> Control:
	var p := PanelContainer.new()
	p.add_theme_stylebox_override("panel", Style.wood_box(24))
	p.custom_minimum_size = Vector2(620, 0)
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 10)
	p.add_child(v)
	v.add_child(_panel_head("The Reckoning"))
	var facs: Array = Game.factions
	var g := GridContainer.new()
	g.columns = 1 + facs.size()
	g.add_theme_constant_override("h_separation", 30)
	g.add_theme_constant_override("v_separation", 8)
	g.add_child(Control.new())
	for f: Faction in facs:
		var h := HBoxContainer.new()
		h.add_theme_constant_override("separation", 8)
		h.add_child(Style.icon_rect(Style.crest(f.culture), 30))
		var nm := Style.label(String(Defs.CULTURES.get(f.culture, {}).get("short", f.name)), 20, f.color.lightened(0.35), &"roman_bold")
		h.add_child(nm)
		g.add_child(h)
	var rows := [["Enemies slain", "kills"], ["Men lost", "losses"], ["Resources gathered", "gathered"],
		["Buildings lost", "buildings_lost"], ["Soldiers standing", "_alive"]]
	for r: Array in rows:
		g.add_child(Style.label(r[0], 20, Style.TEXT_DIM, &"body"))
		for f: Faction in facs:
			var val := 0
			if r[1] == "_alive":
				if is_instance_valid(Game.sim):
					val = Game.sim.soldiers_of(f.id).size()
				else:
					val = int(f.user.get("ui.dummy_alive", 0))
			else:
				val = int(float(f.stats.get(r[1], 0)))
			var l := Style.label(_thousands(val), 22, Style.TEXT, &"body_bold")
			l.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
			g.add_child(l)
	v.add_child(g)
	return p


func _regiments_panel() -> Control:
	var p := PanelContainer.new()
	p.add_theme_stylebox_override("panel", Style.wood_box(24))
	p.custom_minimum_size = Vector2(620, 0)
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 10)
	p.add_child(v)
	v.add_child(_panel_head("Hall of Valour"))
	var regs: Array = []
	var src: Variant = regiments_override if not regiments_override.is_empty() else null
	if src == null and is_instance_valid(Game.command):
		src = Game.command.get("all_regiments")
	if src == null and is_instance_valid(Game.sim):
		src = Game.sim.regiments
	if src == null:
		src = []
	for r in src:
		if r is Regiment:
			regs.append(r)
	regs.sort_custom(func(a: Regiment, b: Regiment) -> bool: return a.kills > b.kills)
	if regs.is_empty():
		v.add_child(Style.label("No regiment took the field.", 19, Style.TEXT_DIM, &"italic"))
	for i in mini(5, regs.size()):
		var r: Regiment = regs[i]
		var h := HBoxContainer.new()
		h.add_theme_constant_override("separation", 12)
		var rank := Style.label("%d." % (i + 1), 22, Style.GOLD, &"roman_bold")
		rank.custom_minimum_size = Vector2(30, 0)
		h.add_child(rank)
		var f := Game.faction(r.faction)
		var sw := ColorRect.new()
		sw.color = f.color if f else Color.GRAY
		sw.custom_minimum_size = Vector2(6, 34)
		h.add_child(sw)
		var nv := VBoxContainer.new()
		nv.add_theme_constant_override("separation", -4)
		nv.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		nv.add_child(Style.label(r.name if r.name != "" else String(r.type), 21, Style.TEXT, &"body_bold"))
		nv.add_child(Style.label(f.name if f else "", 15, Style.TEXT_DIM, &"italic"))
		h.add_child(nv)
		var k := Style.label("%d slain" % r.kills, 21, Style.GOLD_BRIGHT, &"body_bold")
		k.custom_minimum_size = Vector2(110, 0)
		k.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		h.add_child(k)
		var alive := r.alive_count()
		var s := Style.label("%d / %d" % [alive, r.initial_size], 19, Style.TEXT_DIM if alive > 0 else Style.BAD, &"body")
		s.custom_minimum_size = Vector2(80, 0)
		s.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		h.add_child(s)
		v.add_child(h)
	return p


## Panel heading with the culture's seal (wax seal / inlaid brass medallion) at its right.
func _panel_head(text: String) -> Control:
	var h := HBoxContainer.new()
	h.add_theme_constant_override("separation", 12)
	var t := Style.title(text, 28)
	t.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	t.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	h.add_child(t)
	if Style.culture != &"":
		var seal := Style.ui_tex("seal_" + String(Style.culture))
		if seal:
			h.add_child(Style.icon_rect(seal, 54))
	return h


static func _thousands(n: int) -> String:
	var s := str(absi(n))
	var out := ""
	while s.length() > 3:
		out = "," + s.substr(s.length() - 3) + out
		s = s.substr(0, s.length() - 3)
	return ("-" if n < 0 else "") + s + out


func _dismiss() -> void:
	var tw := create_tween()
	tw.tween_property(self, "modulate:a", 0.0, 0.3)
	tw.tween_callback(func() -> void:
		visible = false
		dismissed.emit())


func _input(e: InputEvent) -> void:
	if visible and e is InputEventKey and e.pressed and not e.echo and e.keycode == KEY_ESCAPE:
		get_viewport().set_input_as_handled()
		_dismiss()
