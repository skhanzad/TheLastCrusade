extends "res://campaign/ui/screens/screen.gd"
## New grand campaign: choose a realm (the dialog takes on that realm's look), name your
## character, difficulty, battle size and seed, then ride:
##   Game.start_campaign(null, {faction, player_name, difficulty, army_scale, seed, start})
## Realms come from campaign/data/world_1187.gd REALMS (minor realms are not playable), else the
## simulation script's REALMS constant, else Jerusalem and the Ayyubids. start: &"lord" (one
## castle, the default) or &"ruler" (play the realm's ruler).

const Saves = preload("res://campaign/ui/saves.gd")
const SIM_PATH := "res://campaign/sim/campaign_sim.gd"
const WORLD_PATH := "res://campaign/data/world_1187.gd"
const DESCS := {
	&"jerusalem": "The Latin kingdom of the Franks. Its frontier castles are stretched thin while Saladin gathers his host beyond the Jordan.",
	&"tripoli": "Count Raymond's county between the mountains and the sea: sugar, silk and Krak des Chevaliers, wary of the court at Jerusalem.",
	&"antioch": "The northern principality on the Orontes, guarding the Iron Bridge and the roads to Aleppo and Byzantium.",
	&"ayyubids": "Saladin's realm from Cairo to Damascus and Aleppo, united at last and poised to take back Jerusalem.",
}
const RULERS := {&"jerusalem": "ruled by King Guy", &"tripoli": "ruled by Count Raymond", &"antioch": "ruled by Prince Bohemond",
	&"ayyubids": "ruled by Sultan Saladin"}
const DEFAULT_REALMS := [
	{"key": &"jerusalem", "name": "Kingdom of Jerusalem", "culture": &"crusader", "id": 0,
		"desc": "The Latin kingdom of the Franks, its frontier castles stretched thin while Saladin gathers his host beyond the Jordan.",
		"hard": "Normal"},
	{"key": &"ayyubids", "name": "Ayyubid Sultanate", "culture": &"sultanate", "id": 1,
		"desc": "Saladin's realm from Cairo to Damascus, united at last and poised to take back Jerusalem.",
		"hard": "Normal"},
]
const NAMES := {&"crusader": ["Sir Godfrey of Ramla", "Sir Raoul of Nablus", "Sir Odo of Mirabel", "Sir Gerard of Caymont",
		"Sir Baldric of Arsuf", "Sir Hugh of Blanchegarde"],
	&"sultanate": ["Emir Husam al-Din", "Emir Sharaf al-Din", "Emir Izz al-Din Usama", "Emir Sayf al-Din", "Emir Nasir al-Din",
		"Emir Badr al-Din"]}
const DIFFS := [["Squire", "Generous purses, forgiving lords and timid enemies."], ["Knight", "The intended balance."],
	["Baron", "Sharper enemies, thinner purses."], ["Warlord", "The Holy Land as it was: merciless."]]
const SIZES := [[0.5, "Small battles"], [1.0, "Full battles"], [1.5, "Epic battles"]]

var _realms: Array = []
var _sel := 0
var _name := ""
var _diff := 1
var _size := 1
var _seed := 0
var _ruler := false
var _prev_culture: StringName = &""
var _root: Control
var _name_edit: LineEdit


func _ready() -> void:
	_prev_culture = Style.culture
	_realms = _load_realms()
	_seed = randi() % 100000
	var pf := Game.campaign.faction(Game.campaign.player_faction) if Game.campaign else null
	for i in _realms.size():
		if pf and StringName(_realms[i].key) == pf.key:
			_sel = i
	super._ready()


func _exit_tree() -> void:
	Style.use_culture(_prev_culture)


func _load_realms() -> Array:
	var out := []
	if ResourceLoader.exists(WORLD_PATH):
		var ws := load(WORLD_PATH) as Script
		var wr: Variant = ws.get_script_constant_map().get("REALMS", null) if ws else null
		if wr is Array:
			for e: Variant in wr:
				if e is Dictionary and not bool((e as Dictionary).get("minor", false)):
					var d := (e as Dictionary).duplicate()
					d["playable"] = true
					out.append(d)
	if out.is_empty() and ResourceLoader.exists(SIM_PATH):
		var scr := load(SIM_PATH) as GDScript
		if scr:
			var consts := scr.get_script_constant_map()
			var r: Variant = consts.get("REALMS", null)
			if r is Dictionary:
				for k in r:
					var e: Dictionary = (r[k] as Dictionary).duplicate()
					e["key"] = StringName(k)
					out.append(e)
			elif r is Array:
				for e in r:
					if e is Dictionary:
						out.append((e as Dictionary).duplicate())
	if out.is_empty():
		out = DEFAULT_REALMS.duplicate(true)
	for i in out.size():
		var e: Dictionary = out[i]
		e["key"] = StringName(e.get("key", &""))
		e["culture"] = StringName(e.get("culture", &"crusader"))
		if not e.has("desc") or String(e.desc) == "":
			e["desc"] = DESCS.get(e.key, "")
		if not e.has("playable"):
			e["playable"] = true
	return out.filter(func(e: Dictionary) -> bool: return bool(e.get("playable", true)))


func _build() -> void:
	_select(_sel, false)


func _culture() -> StringName:
	return StringName(_realms[_sel].culture) if not _realms.is_empty() else &"crusader"


func _select(i: int, keep_name := true) -> void:
	_sel = clampi(i, 0, maxi(0, _realms.size() - 1))
	var cul := _culture()
	if not keep_name or _name == "" or _is_default_name(_name):
		var pool: Array = NAMES.get(cul, NAMES[&"crusader"])
		_name = String(pool[(_seed + _sel) % pool.size()])
	Style.use_culture(cul)
	theme = Style.theme(cul)
	if _root:
		_root.queue_free()
	_root = Control.new()
	_root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_root)
	_compose()


func _is_default_name(n: String) -> bool:
	for k in NAMES:
		if n in NAMES[k]:
			return true
	return false


func _compose() -> void:
	var cul := _culture()
	var arts := Style.loading_art(cul)
	var bg: Texture2D = Style.ui_tex("key_art")
	if not arts.is_empty():
		bg = arts[0]
	if bg:
		_root.add_child(Kit.painting(bg, Color(0.55, 0.52, 0.50)))
	else:
		var b := ColorRect.new()
		b.color = Style.INK
		b.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		_root.add_child(b)
	_root.add_child(Kit.shade(0.15, 0.75))
	var c := CenterContainer.new()
	c.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	c.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_root.add_child(c)
	var p := Kit.panel(30)
	p.custom_minimum_size = Vector2(1500, 0)
	c.add_child(p)
	var v := Kit.vbox(14)
	p.add_child(v)
	var head := Kit.hbox(16)
	v.add_child(head)
	var tv := Kit.vbox(0)
	tv.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	head.add_child(tv)
	tv.add_child(Style.title("The Grand Campaign", 44))
	tv.add_child(Style.label("The Levant, May 1187. Begin as the lord of a single castle; build, raise an army, and ride.", 18, Style.TEXT_DIM, &"italic"))
	var fl := Style.flavour_label("year", 28)
	fl.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	head.add_child(fl)
	var x := Kit.close_button(close)
	x.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	head.add_child(x)
	v.add_child(Style.divider(0.85))
	v.add_child(Kit.heading("Choose your realm", 18))
	var cards := Kit.hbox(14)
	cards.alignment = BoxContainer.ALIGNMENT_CENTER
	v.add_child(cards)
	for i in _realms.size():
		cards.add_child(_realm_card(i))
	v.add_child(Kit.gap(0, 2))
	var opts := Kit.hbox(28)
	v.add_child(opts)
	var left := Kit.vbox(8)
	left.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	opts.add_child(left)
	left.add_child(Kit.heading("Your character", 18))
	var nh := Kit.hbox(8)
	left.add_child(nh)
	_name_edit = LineEdit.new()
	_name_edit.text = _name
	_name_edit.max_length = 40
	_name_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_name_edit.custom_minimum_size.y = 44
	_name_edit.text_changed.connect(func(t: String) -> void: _name = t)
	nh.add_child(_name_edit)
	nh.add_child(Kit.glyph_button("⚄", func() -> void:
		var pool: Array = NAMES.get(_culture(), NAMES[&"crusader"])
		_name = String(pool[randi() % pool.size()])
		_name_edit.text = _name, "Another name", 20, 46))
	var rk := StringName(_realms[_sel].key)
	var start := Kit.tabs(["A lesser lord", "The ruler"], func(i: int) -> void:
		_ruler = i == 1
		_select(_sel), 1 if _ruler else 0, 17)
	left.add_child(start)
	var start_txt := "You start as a lesser lord of the %s with one castle, a small warband and a modest purse." % String(_realms[_sel].name)
	if _ruler:
		start_txt = "You play the ruler himself (%s): his host, his fiefs and the whole weight of the realm." % String(RULERS.get(rk, "")).trim_prefix("ruled by ")
	left.add_child(Kit.wrap(start_txt, 16, Style.TEXT_DIM, &"italic"))
	var mid := Kit.vbox(8)
	mid.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	opts.add_child(mid)
	mid.add_child(Kit.heading("Difficulty", 18))
	var dh := Kit.tabs(DIFFS.map(func(d: Array) -> String: return String(d[0])), func(i: int) -> void:
		_diff = i
		_select(_sel), _diff, 17)
	mid.add_child(dh)
	mid.add_child(Style.label(String(DIFFS[_diff][1]), 16, Style.TEXT_DIM, &"italic"))
	var right := Kit.vbox(8)
	right.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	opts.add_child(right)
	right.add_child(Kit.heading("Battles", 18))
	var sh := Kit.tabs(SIZES.map(func(s: Array) -> String: return String(s[1])), func(i: int) -> void: _size = i, _size, 17)
	right.add_child(sh)
	var seed_h := Kit.hbox(8)
	right.add_child(seed_h)
	seed_h.add_child(Style.label("World seed", 16, Style.TEXT_DIM, &"body"))
	var se := LineEdit.new()
	se.text = str(_seed)
	se.custom_minimum_size = Vector2(140, 38)
	se.text_changed.connect(func(t: String) -> void: _seed = int(t) if t.is_valid_int() else _seed)
	seed_h.add_child(se)
	v.add_child(Style.divider(0.6))
	var foot := Kit.hbox(12)
	v.add_child(foot)
	if Game.campaign and ui:
		foot.add_child(Style.label("Your current campaign will end. Save it first if you want to return to it.", 16, Style.WARN, &"italic"))
	foot.add_child(Kit.expand())
	var back := Kit.button("Back", close, 19)
	back.custom_minimum_size = Vector2(160, 52)
	foot.add_child(back)
	var go := Kit.primary("Begin the Campaign", _start, 22)
	go.custom_minimum_size = Vector2(320, 56)
	foot.add_child(go)


func _realm_card(i: int) -> Control:
	var r: Dictionary = _realms[i]
	var cul := StringName(r.culture)
	var key := StringName(r.key)
	var sel := i == _sel
	var b := Kit.button("", _select.bind(i), 16)
	b.toggle_mode = true
	b.button_pressed = sel
	var many := _realms.size() > 2
	var w := (1436.0 / float(maxi(2, _realms.size()))) - 14.0
	b.custom_minimum_size = Vector2(clampf(w, 300.0, 700.0), 330 if many else 250)
	if sel:
		for st in ["normal", "hover", "pressed", "hover_pressed"]:
			b.add_theme_stylebox_override(st, Style.primary_box("hover" if st == "hover" else "normal", cul))
	var m := MarginContainer.new()
	m.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	for side in ["left", "right", "top", "bottom"]:
		m.add_theme_constant_override("margin_" + side, 16 if many else 18)
	m.mouse_filter = Control.MOUSE_FILTER_IGNORE
	b.add_child(m)
	var pal := Style.pal(cul)
	var cd: Dictionary = Defs.CULTURES.get(cul, {})
	var crest := Style.icon_rect(Kit.realm_crest(key, cul), 104 if many else 150)
	var v := Kit.vbox(4)
	v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	if many:
		var top := Kit.hbox(12)
		top.add_child(crest)
		var tv := Kit.vbox(2)
		tv.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		tv.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		top.add_child(tv)
		v.add_child(top)
		m.add_child(v)
		var t := Style.label(String(r.get("name", "")), 23, pal.gold_bright, &"roman_bold")
		t.add_theme_constant_override("outline_size", 4)
		t.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.7))
		t.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		tv.add_child(t)
		tv.add_child(Kit.realm_flavour(key, cul, 17))
		v.add_child(Style.label("%s  ·  %s" % [String(cd.get("short", String(cul).capitalize())), String(RULERS.get(key, "a lord of the realm"))], 15, pal.text_dim, &"italic"))
		v.add_child(Kit.wrap(String(r.get("desc", "")), 15, pal.text, &"body"))
		return b
	var h := Kit.hbox(18)
	m.add_child(h)
	h.add_child(crest)
	h.add_child(v)
	var t2 := Style.label(String(r.get("name", "")), 27, pal.gold_bright, &"roman_bold")
	t2.add_theme_constant_override("outline_size", 4)
	t2.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.7))
	t2.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	v.add_child(t2)
	v.add_child(Style.label("%s  ·  %s" % [String(cd.get("short", String(cul).capitalize())), String(RULERS.get(key, "a lord of the realm"))], 16, pal.text_dim, &"italic"))
	v.add_child(Kit.wrap(String(r.get("desc", "")), 16, pal.text, &"body"))
	v.add_child(Kit.realm_flavour(key, cul, 20))
	return b


func _start() -> void:
	if _realms.is_empty():
		return
	var r: Dictionary = _realms[_sel]
	var pn := _name.strip_edges()
	if _ruler and _is_default_name(pn):
		pn = ""      # the ruler keeps his own name unless you typed one
	var opts := {"faction": StringName(r.key), "player_name": pn,
		"difficulty": _diff, "army_scale": float(SIZES[_size][0]), "seed": _seed, "start": &"ruler" if _ruler else &"lord"}
	Kit.sound(&"ui_confirm")
	if ui:
		ui.close_all()
	var Entry = load("res://campaign/ui/campaign_entry.gd")
	Entry.start_new(opts)


func _unhandled_input(e: InputEvent) -> void:
	if ui == null and e is InputEventKey and e.pressed and not e.echo and (e as InputEventKey).keycode == KEY_ESCAPE:
		get_viewport().set_input_as_handled()
		close()
