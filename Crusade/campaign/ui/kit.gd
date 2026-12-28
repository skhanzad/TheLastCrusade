extends RefCounted
## Campaign UI kit: small builders and lookups shared by the HUD and the screens, on top of
## res://ui/style.gd (which wears the PLAYER's culture: Style.use_culture() in campaign_ui.build()).
## Static only; nothing here keeps gameplay state.

const Style = preload("res://ui/style.gd")
const ART := "res://assets/generated/ui/campaign/"

const KIND_NAMES := {&"crusader": {&"city": "City", &"castle": "Castle", &"village": "Village"},
	&"sultanate": {&"city": "City", &"castle": "Citadel", &"village": "Village"}}
const ROLE_NAMES := {&"infantry": "Infantry", &"ranged": "Archers", &"cavalry": "Cavalry"}
const ROLE_COLORS := {&"infantry": Color(0.78, 0.30, 0.24), &"ranged": Color(0.36, 0.66, 0.36), &"cavalry": Color(0.34, 0.52, 0.86),
	&"other": Color(0.62, 0.58, 0.50)}
const ALLY := Color(0.48, 0.72, 1.0)
const NEUTRAL := Color(0.78, 0.75, 0.68)
const BANDIT := Color(0.92, 0.52, 0.22)

static var _tex := {}


# =============================================================================
# Art
# =============================================================================
## res://assets/generated/ui/campaign/<name>.jpg|png (imported or raw), or null.
static func art(name: String) -> Texture2D:
	if _tex.has(name):
		return _tex[name]
	var t: Texture2D = null
	for ext in [".jpg", ".png"]:
		var p: String = ART + name + ext
		if ResourceLoader.exists(p):
			t = load(p) as Texture2D
		elif FileAccess.file_exists(p):
			var img := Image.new()
			var buf := FileAccess.get_file_as_bytes(p)
			var err := img.load_jpg_from_buffer(buf) if ext == ".jpg" else img.load_png_from_buffer(buf)
			if err == OK:
				img.generate_mipmaps()
				t = ImageTexture.create_from_image(img)
		if t:
			break
	_tex[name] = t
	return t


## Painting for a settlement screen (town_<culture>_<kind>), with sensible fallbacks.
static func town_art(s: Settlement) -> Texture2D:
	if s == null:
		return null
	var cul := String(s.culture if s.culture != &"" else &"crusader")
	for n in ["town_%s_%s" % [cul, String(s.kind)], "town_%s_castle" % cul, "town_crusader_castle"]:
		var t := art(n)
		if t:
			return t
	return null


## Backdrop for an encounter (field / siege / raid / bandits).
static func encounter_art(kind: StringName, bandits := false) -> Texture2D:
	var n := "enc_field"
	if bandits:
		n = "enc_bandits"
	elif kind == &"siege":
		n = "enc_siege"
	elif kind == &"raid":
		n = "enc_raid"
	var t := art(n)
	if t == null:
		t = art("enc_field")
	if t == null:
		var l := Style.loading_art(Style.culture)
		if not l.is_empty():
			t = l[0]
	return t


# =============================================================================
# Lookups
# =============================================================================
static func player_faction(st: CampaignState) -> CampFaction:
	return st.faction(st.player_faction) if st else null


## &"self" (the player's own party/fief), &"ally" (same realm), &"enemy" (at war), &"truce",
## &"bandit" (no realm, always hostile) or &"neutral".
static func relation(st: CampaignState, fid: int, owner_lord := -1) -> StringName:
	if st == null:
		return &"neutral"
	if owner_lord >= 0 and owner_lord == st.player_lord:
		return &"self"
	if fid < 0:
		return &"bandit"
	if fid == st.player_faction:
		return &"ally"
	var pf := player_faction(st)
	if pf == null:
		return &"neutral"
	if pf.is_enemy(fid):
		return &"enemy"
	if float(pf.truce_until.get(fid, -1.0)) > st.day:
		return &"truce"
	return &"neutral"


static func relation_color(rel: StringName) -> Color:
	match rel:
		&"self": return Style.GOLD_BRIGHT
		&"ally": return ALLY
		&"enemy": return Style.BAD
		&"bandit": return BANDIT
		&"truce": return Style.WARN
	return NEUTRAL


static func relation_text(rel: StringName) -> String:
	match rel:
		&"self": return "Yours"
		&"ally": return "Your realm"
		&"enemy": return "At war"
		&"bandit": return "Outlaws"
		&"truce": return "Truce"
	return "At peace"


static func is_hostile(st: CampaignState, fid: int) -> bool:
	var r := relation(st, fid)
	return r == &"enemy" or r == &"bandit"


## Per-level names of a campaign building type for a culture, from campaign/data/fief_rules.gd
## when it has them ([] otherwise).
static func building_names(type: StringName, culture: StringName) -> Array:
	const RULES := "res://campaign/data/fief_rules.gd"
	if not ResourceLoader.exists(RULES):
		return []
	var scr := load(RULES) as Script
	var b: Variant = scr.get_script_constant_map().get("BUILDINGS", {}) if scr else {}
	if not b is Dictionary or not (b as Dictionary).has(type):
		return []
	var names: Variant = ((b as Dictionary)[type] as Dictionary).get("names", {})
	if names is Dictionary:
		var arr: Variant = (names as Dictionary).get(culture, (names as Dictionary).get(&"crusader", []))
		return arr if arr is Array else []
	return []


static func faction_name(st: CampaignState, fid: int) -> String:
	var f := st.faction(fid) if st else null
	if f:
		return f.name
	return "Outlaws" if fid < 0 else "Unknown"


static func faction_culture(st: CampaignState, fid: int) -> StringName:
	var f := st.faction(fid) if st else null
	return f.culture if f else &""


## Crest texture of a realm: its own arms (campaign/crest_<key>) when drawn, else its culture's.
static func crest_of(st: CampaignState, fid: int) -> Texture2D:
	var f := st.faction(fid) if st else null
	if f:
		return realm_crest(f.key, f.culture)
	return Style.crest(&"crusader")


static func realm_crest(key: StringName, culture: StringName) -> Texture2D:
	var t: Texture2D = art("crest_%s" % key) if key != &"" else null
	return t if t else Style.crest(culture if culture != &"" else &"crusader")


## A lord's arms: those of his realm.
static func lord_crest(st: CampaignState, l: Lord) -> Texture2D:
	if l == null:
		return Style.crest(&"crusader")
	return crest_of(st, l.faction) if l.faction >= 0 else Style.crest(l.culture)


## Adjective for a realm's people, by realm key (falls back to the culture's).
const REALM_ADJ := {&"jerusalem": "Frankish", &"tripoli": "Frankish", &"antioch": "Frankish", &"ayyubids": "Ayyubid",
	&"nizari": "Isma'ili"}


static func realm_adjective(f: CampFaction) -> String:
	if f == null:
		return ""
	if REALM_ADJ.has(f.key):
		return String(REALM_ADJ[f.key])
	return String((Defs.CULTURES.get(f.culture, {}) as Dictionary).get("adjective", String(f.culture).capitalize()))


## The realm's name in its own tongue (Latin for the Franks, Arabic for the Muslim realms).
const REALM_NATIVE := {&"jerusalem": "Regnum Hierosolymitanum", &"tripoli": "Comitatus Tripolitanus",
	&"antioch": "Principatus Antiochenus", &"ayyubids": "الدولة الأيوبية", &"nizari": "الدعوة النزارية"}


## Flavour line for a realm (blackletter Latin / Kufic Arabic); empty Control if none.
static func realm_flavour(key: StringName, culture: StringName, size := 22) -> Control:
	var txt := String(REALM_NATIVE.get(key, Style.flavour("realm", culture)))
	if txt == "":
		var e := Control.new()
		e.mouse_filter = Control.MOUSE_FILTER_IGNORE
		return e
	var arabic := culture == &"sultanate"
	var l := Style.label(txt, size, Style.pal(culture).gold, &"kufi" if arabic else &"blackletter")
	l.add_theme_font_override("font", Style.font_for(&"kufi" if arabic else &"blackletter", culture))
	l.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.7))
	l.add_theme_constant_override("outline_size", maxi(2, size / 8))
	return l


static func faction_color(st: CampaignState, fid: int) -> Color:
	var f := st.faction(fid) if st else null
	return f.color if f else BANDIT


static func kind_name(s: Settlement) -> String:
	var d: Dictionary = KIND_NAMES.get(s.culture, KIND_NAMES[&"crusader"])
	return String(d.get(s.kind, String(s.kind).capitalize()))


static func unit_name(u: StringName) -> String:
	var d := Defs.unit(u)
	return String(d.get("name", String(u).capitalize()))


static func unit_role(u: StringName) -> StringName:
	var r: StringName = Defs.unit(u).get("role", &"infantry")
	if r in [&"infantry", &"ranged", &"cavalry"]:
		return r
	return &"other"


## {infantry, ranged, cavalry, other, total, wounded} from a troop list.
static func composition(troops: Array) -> Dictionary:
	var c := {&"infantry": 0, &"ranged": 0, &"cavalry": 0, &"other": 0, &"total": 0, &"wounded": 0}
	for t: Dictionary in troops:
		var n := int(t.get("count", 0))
		var r := unit_role(StringName(t.get("unit", &"")))
		c[r] = int(c[r]) + n
		c[&"total"] = int(c[&"total"]) + n
		c[&"wounded"] = int(c[&"wounded"]) + int(t.get("wounded", 0))
	return c


static func party_label(st: CampaignState, p: Party) -> String:
	if p == null:
		return ""
	var l := st.lord(p.leader) if p.leader >= 0 else null
	if p.name != "" and not p.name.begins_with("'s"):
		return p.name
	if l:
		return "%s's warband" % lord_name(l)
	return String(p.kind).capitalize()


## A lord's name, never empty.
static func lord_name(l: Lord) -> String:
	if l == null:
		return ""
	if l.name.strip_edges() != "":
		return l.name
	return "Nameless lord" if l.culture != &"sultanate" else "Nameless emir"


static func lord_title(st: CampaignState, l: Lord) -> String:
	if l == null:
		return ""
	if l.title != "":
		return l.title
	var f := st.faction(l.faction)
	if f and f.ruler == l.id:
		return "Ruler of %s" % f.name
	if not l.fiefs.is_empty():
		var s := st.settlement(l.fiefs[0])
		if s:
			return ("Lord of %s" if l.culture != &"sultanate" else "Emir of %s") % s.name
	return "Knight of %s" % (f.name if f else "no realm") if l.culture != &"sultanate" else "Commander of %s" % (f.name if f else "no realm")


static func owner_name(st: CampaignState, s: Settlement) -> String:
	var l := st.lord(s.owner) if s.owner >= 0 else null
	if l:
		return "you" if l.is_player else lord_name(l)
	var f := st.faction(s.faction)
	if f and f.ruler >= 0:
		var r := st.lord(f.ruler)
		if r:
			return "you" if r.is_player else lord_name(r)
	return ("the crown of %s" % f.name) if f else "nobody"


static func nearest_settlement(st: CampaignState, pos: Vector2, fiefs_only := false) -> Settlement:
	var best: Settlement = null
	var bd := INF
	if st == null:
		return null
	for s in st.settlements:
		if fiefs_only and not s.is_fief():
			continue
		var d := s.pos.distance_to(pos)
		if d < bd:
			bd = d
			best = s
	return best


static func place_name(st: CampaignState, pos: Vector2) -> String:
	var s := nearest_settlement(st, pos)
	if s == null:
		return "the Holy Land"
	var d := s.pos.distance_to(pos)
	if d < 4.0:
		return s.name
	return "%d km from %s" % [int(round(d)), s.name]


## "near Acre" / "12 km from Acre".
static func where(st: CampaignState, pos: Vector2) -> String:
	var s := nearest_settlement(st, pos)
	if s == null:
		return "in the Holy Land"
	var d := s.pos.distance_to(pos)
	if d < 8.0:
		return ("at %s" % s.name) if d < 2.0 else ("near %s" % s.name)
	return "%d km from %s" % [int(round(d)), s.name]


static func terrain_text(t: StringName) -> String:
	match t:
		&"plain": return "Open plain"
		&"hills": return "Rolling hills"
		&"mountain": return "Mountains"
		&"desert": return "Desert"
		&"forest": return "Woodland"
		&"marsh": return "Marshland"
		&"river": return "River ford"
		&"coast": return "Coast"
		&"road": return "Road"
		&"sea": return "Sea"
	return String(t).capitalize()


static func biome_text(b: StringName) -> String:
	match b:
		&"levant": return "Levant hills"
		&"desert": return "Desert"
		&"river": return "Jordan valley"
		&"coast": return "Coastal plain"
		&"marsh": return "Marsh"
	return String(b).capitalize()


static func party_state_text(st: CampaignState, p: Party) -> String:
	if p == null:
		return ""
	var tgt := ""
	var kind: StringName = p.target.get("kind", &"")
	if kind == &"settlement":
		var s := st.settlement(int(p.target.get("id", -1)))
		tgt = s.name if s else ""
	elif kind == &"party":
		var o := st.party(int(p.target.get("id", -1)))
		tgt = party_label(st, o) if o else ""
	match p.state:
		&"move":
			if tgt != "":
				return ("Pursuing %s" if kind == &"party" else "Travelling to %s") % tgt
			var ns := nearest_settlement(st, p.dest)
			return ("Travelling towards %s" % ns.name) if ns else "Travelling"
		&"follow":
			var al := st.party(p.army) if p.army >= 0 and p.army != p.id else null
			if al:
				return "Marching with the army of %s" % party_label(st, al)
			return "Following %s" % tgt if tgt != "" else "Following"
		&"captive":
			var l := st.lord(p.leader)
			var by := st.party(l.captive_of) if l and l.captive_of >= 0 else null
			return "Held captive by %s" % party_label(st, by) if by else "Held captive"
		&"besiege": return "Besieging %s" % tgt if tgt != "" else "Laying siege"
		&"raid": return "Raiding %s" % tgt if tgt != "" else "Raiding"
		&"engaged": return "In battle"
		&"in_settlement":
			var s2 := st.settlement(p.settlement)
			return "Resting in %s" % s2.name if s2 else "In a settlement"
		&"retreat": return "Retreating"
	return "Waiting %s" % where(st, p.pos)


## Remaining route length (km) of a party along its path, or straight to dest.
static func route_km(p: Party) -> float:
	var pts := route_points(p)
	var d := 0.0
	for i in range(1, pts.size()):
		d += pts[i - 1].distance_to(pts[i])
	return d


static func route_points(p: Party) -> PackedVector2Array:
	var out := PackedVector2Array([p.pos])
	if p.path.size() > 1:
		for i in range(clampi(p.path_i, 0, p.path.size()), p.path.size()):
			if i == p.path_i and p.path[i].distance_to(p.pos) < 0.05:
				continue
			out.append(p.path[i])
	if out[out.size() - 1].distance_to(p.dest) > 0.5:
		out.append(p.dest)
	return out


static func party_speed(p: Party) -> float:
	return p.speed if p and p.speed > 0.1 else 30.0


# =============================================================================
# Formatting
# =============================================================================
static func fmt(n: float) -> String:
	var a := absf(n)
	var s := ""
	if a >= 100000.0:
		s = "%dk" % int(round(a / 1000.0))
	elif a >= 10000.0:
		s = "%.1fk" % (a / 1000.0)
	else:
		var i := int(round(a))
		s = str(i)
		if i >= 1000:
			s = "%d,%03d" % [i / 1000, i % 1000]
	return ("-" if n < -0.0001 and s != "0" else "") + s


static func signed(n: float, decimals := 0) -> String:
	var v := snappedf(n, pow(10.0, -decimals))
	var s := (("%." + str(decimals) + "f") % absf(v)) if decimals > 0 else fmt(absf(v))
	return ("+" if v >= 0.0 else "−") + s


static func pct(x: float) -> String:
	return "%d%%" % int(round(x * 100.0))


static func days_text(d: float) -> String:
	if d < 0.1:
		return "a few hours"
	if d < 0.95:
		return "%d hours" % maxi(1, int(round(d * 24.0)))
	return ("%.1f days" % d) if d < 10.0 else ("%d days" % int(round(d)))


static func season(st: CampaignState) -> String:
	var d := (int(st.day) + 120) % 360
	var m := d / 30
	if m in [2, 3, 4]:
		return "Spring"
	if m in [5, 6, 7]:
		return "Summer"
	if m in [8, 9, 10]:
		return "Autumn"
	return "Winter"


# =============================================================================
# Controls
# =============================================================================
static func vbox(sep := 8) -> VBoxContainer:
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", sep)
	v.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return v


static func hbox(sep := 8) -> HBoxContainer:
	var h := HBoxContainer.new()
	h.add_theme_constant_override("separation", sep)
	h.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return h


static func expand() -> Control:
	var c := Control.new()
	c.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	c.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return c


static func gap(w := 0.0, h := 0.0) -> Control:
	var c := Control.new()
	c.custom_minimum_size = Vector2(w, h)
	c.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return c


## The culture's ornamented panel.
static func panel(margin := 18.0) -> PanelContainer:
	var p := PanelContainer.new()
	p.add_theme_stylebox_override("panel", Style.panel_box(margin))
	p.mouse_filter = Control.MOUSE_FILTER_STOP
	return p


static func inset(margin := 10.0) -> PanelContainer:
	var p := PanelContainer.new()
	var b := Style.inset_box()
	b.set_content_margin_all(margin)
	p.add_theme_stylebox_override("panel", b)
	p.mouse_filter = Control.MOUSE_FILTER_PASS
	return p


## A row/card background: translucent ink with a thin rule in the culture's colours.
static func card_box(hi := false, accent := false) -> StyleBoxFlat:
	var s := StyleBoxFlat.new()
	s.bg_color = Color(Style.INK, 0.78 if not hi else 0.92)
	if hi:
		s.bg_color = s.bg_color.lerp(Style.ACCENT, 0.22)
	s.border_color = Color(Style.GOLD if hi else Style.GOLD_DIM, 0.9 if hi else 0.55)
	if accent:
		s.border_color = Style.ACCENT_BRIGHT
	s.set_border_width_all(1)
	s.border_width_left = 3 if (hi or accent) else 1
	s.set_corner_radius_all(2)
	s.set_content_margin_all(8)
	return s


static func card(hi := false, accent := false) -> PanelContainer:
	var p := PanelContainer.new()
	p.add_theme_stylebox_override("panel", card_box(hi, accent))
	p.mouse_filter = Control.MOUSE_FILTER_PASS
	return p


static func label(text: String, size := 18, color := Style.NO_COLOR, kind: StringName = &"body") -> Label:
	return Style.label(text, size, color, kind)


static func wrap(text: String, size := 17, color := Style.NO_COLOR, kind: StringName = &"body", width := 0.0) -> Label:
	var l := Style.label(text, size, color, kind)
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	if width > 0.0:
		l.custom_minimum_size.x = width
	return l


static func title(text: String, size := 30) -> Label:
	return Style.title(text, size)


## Section heading: small-caps title over the culture's divider.
static func heading(text: String, size := 20) -> VBoxContainer:
	var v := vbox(2)
	var l := Style.label(text.to_upper(), size, Style.GOLD, &"roman_bold")
	l.add_theme_constant_override("outline_size", 3)
	l.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.6))
	v.add_child(l)
	var line := ColorRect.new()
	line.color = Color(Style.GOLD, 0.45)
	line.custom_minimum_size = Vector2(0, 1)
	line.mouse_filter = Control.MOUSE_FILTER_IGNORE
	v.add_child(line)
	return v


static func button(text: String, cb: Callable = Callable(), size := 18, tip := "") -> Button:
	var b := Style.button(text, cb, size)
	b.tooltip_text = tip
	b.mouse_entered.connect(sound.bind(&"ui_select"))
	b.pressed.connect(sound.bind(&"ui_click"))
	return b


static func primary(text: String, cb: Callable = Callable(), size := 20, tip := "") -> Button:
	var b := button(text, cb, size, tip)
	Style.make_primary(b)
	return b


## Small square button with a glyph (time controls, close, +/-).
static func glyph_button(glyph: String, cb: Callable, tip := "", size := 18, w := 38.0) -> Button:
	var b := button(glyph, cb, size, tip)
	b.add_theme_font_override("font", Style.font(&"symbols"))
	b.custom_minimum_size = Vector2(w, 34)
	for st in ["normal", "hover", "pressed", "hover_pressed", "disabled"]:
		var sb: StyleBox = Style.button_box(st).duplicate()
		sb.content_margin_left = 4
		sb.content_margin_right = 4
		sb.content_margin_top = 2
		sb.content_margin_bottom = 2
		b.add_theme_stylebox_override(st, sb)
	return b


static func close_button(cb: Callable) -> Button:
	var b := glyph_button("✕", cb, "Close (Esc)", 18, 40)
	return b


## Icon (texture or glyph) + value, with a tooltip.
static func stat(icon: Variant, value: String, tip := "", size := 19, color := Style.NO_COLOR) -> HBoxContainer:
	var h := hbox(5)
	h.mouse_filter = Control.MOUSE_FILTER_PASS
	h.tooltip_text = tip
	if icon is Texture2D:
		h.add_child(Style.icon_rect(icon, size + 7))
	elif icon is String and String(icon) != "":
		var g := Style.label(String(icon), size, Style.GOLD, &"symbols")
		h.add_child(g)
	var l := Style.label(value, size, color, &"body_bold")
	l.name = "Value"
	h.add_child(l)
	return h


## Thin bar 0..1 (prosperity, morale, progress).
static func meter(frac: float, color: Color, w := 120.0, h := 8.0, tip := "") -> ProgressBar:
	var pb := ProgressBar.new()
	pb.min_value = 0.0
	pb.max_value = 1.0
	pb.step = 0.001
	pb.value = clampf(frac, 0.0, 1.0)
	pb.show_percentage = false
	pb.custom_minimum_size = Vector2(w, h)
	pb.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	pb.tooltip_text = tip
	pb.mouse_filter = Control.MOUSE_FILTER_PASS if tip != "" else Control.MOUSE_FILTER_IGNORE
	var fg := StyleBoxFlat.new()
	fg.bg_color = color
	fg.set_corner_radius_all(2)
	pb.add_theme_stylebox_override("fill", fg)
	var bg := StyleBoxFlat.new()
	bg.bg_color = Color(0, 0, 0, 0.55)
	bg.border_color = Color(Style.GOLD_DIM, 0.6)
	bg.set_border_width_all(1)
	bg.set_corner_radius_all(2)
	pb.add_theme_stylebox_override("background", bg)
	return pb


## Stacked infantry / archers / cavalry strip.
static func comp_bar(troops: Array, w := 220.0, h := 10.0) -> HBoxContainer:
	var c := composition(troops)
	var bar := HBoxContainer.new()
	bar.add_theme_constant_override("separation", 1)
	bar.custom_minimum_size = Vector2(w, h)
	bar.mouse_filter = Control.MOUSE_FILTER_PASS
	var tip := []
	for r: StringName in [&"infantry", &"ranged", &"cavalry", &"other"]:
		var n := int(c[r])
		if n <= 0:
			continue
		var cr := ColorRect.new()
		cr.color = ROLE_COLORS[r]
		cr.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		cr.size_flags_stretch_ratio = float(n)
		cr.mouse_filter = Control.MOUSE_FILTER_IGNORE
		bar.add_child(cr)
		tip.append("%s %d" % [String(ROLE_NAMES.get(r, "Other")), n])
	if bar.get_child_count() == 0:
		var e := ColorRect.new()
		e.color = Color(0, 0, 0, 0.4)
		e.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		bar.add_child(e)
	bar.tooltip_text = "  ·  ".join(tip)
	return bar


static func comp_line(troops: Array, size := 16) -> HBoxContainer:
	var c := composition(troops)
	var h := hbox(12)
	for r: StringName in [&"infantry", &"ranged", &"cavalry"]:
		var g: String = Style.GLYPHS.get(r, "⚔")
		var s := stat(g, str(int(c[r])), String(ROLE_NAMES[r]), size, Style.TEXT)
		(s.get_child(0) as Label).add_theme_color_override("font_color", ROLE_COLORS[r].lightened(0.25))
		h.add_child(s)
	return h


## Crest in a fixed square.
static func crest_rect(tex: Texture2D, size := 40.0) -> TextureRect:
	return Style.icon_rect(tex, size)


## Strength comparison text and colour: ratio = them / us.
static func odds(ratio: float) -> Array:
	if ratio < 0.45:
		return ["Much weaker than you", Style.GOOD]
	if ratio < 0.8:
		return ["Weaker than you", Style.GOOD.lerp(Style.TEXT, 0.35)]
	if ratio <= 1.25:
		return ["Evenly matched", Style.WARN]
	if ratio <= 2.2:
		return ["Stronger than you", Style.BAD.lerp(Style.WARN, 0.35)]
	return ["Far stronger than you", Style.BAD]


static func sound(n: StringName) -> void:
	if is_instance_valid(Game.audio):
		Game.audio.play_ui(n)


## Fit a TextureRect over its parent, covering (crop) like a painting.
static func painting(tex: Texture2D, tint := Color(1, 1, 1, 1)) -> TextureRect:
	var r := TextureRect.new()
	r.texture = tex
	r.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	r.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
	r.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	r.modulate = tint
	r.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return r


## Vertical gradient shade (for text over paintings).
static func shade(top: float, bottom: float, color := Color(0, 0, 0)) -> TextureRect:
	var g := Gradient.new()
	g.set_color(0, Color(color, top))
	g.set_color(1, Color(color, bottom))
	var gt := GradientTexture2D.new()
	gt.gradient = g
	gt.fill_from = Vector2(0, 0)
	gt.fill_to = Vector2(0, 1)
	gt.width = 8
	gt.height = 128
	var r := TextureRect.new()
	r.texture = gt
	r.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	r.stretch_mode = TextureRect.STRETCH_SCALE
	r.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	r.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return r


## Tab strip: returns the HBox; `on_pick(i)` is called with the index.
static func tabs(names: Array, on_pick: Callable, selected := 0, size := 18) -> HBoxContainer:
	var h := hbox(4)
	var group := ButtonGroup.new()
	for i in names.size():
		var b := button(String(names[i]), Callable(), size)
		b.toggle_mode = true
		b.button_group = group
		b.custom_minimum_size = Vector2(0, 42)
		b.button_pressed = i == selected
		b.pressed.connect(on_pick.bind(i))
		h.add_child(b)
	return h


static func scroll(child: Control) -> ScrollContainer:
	var s := ScrollContainer.new()
	s.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	s.size_flags_vertical = Control.SIZE_EXPAND_FILL
	s.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	child.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	s.add_child(child)
	return s


static func clear(n: Node) -> void:
	for c in n.get_children():
		n.remove_child(c)
		c.queue_free()


## Shrinks a Label's or Button's font (from `max_size` down to `min_size`) until `text` fits `width`.
static func fit_text(c: Control, text: String, width: float, max_size: int, min_size := 12) -> void:
	if width <= 0.0:
		return
	var font: Font = c.get_theme_font(&"font")
	if font == null:
		return
	var sz := max_size
	while sz > min_size and font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, sz).x > width:
		sz -= 1
	c.add_theme_font_size_override(&"font_size", sz)


## Resource line: icon + amount (+ optional per-day rate) for food/wood/stone/gold.
static func res_stat(kind: StringName, amount: float, rate := NAN, size := 18) -> HBoxContainer:
	var h := hbox(4)
	h.mouse_filter = Control.MOUSE_FILTER_PASS
	h.add_child(Style.icon_rect(Style.res_icon(kind), size + 8))
	var v := vbox(-5)
	v.add_child(Style.label(fmt(amount), size, Style.TEXT, &"body_bold"))
	if not is_nan(rate):
		var rc := Style.GOOD if rate > 0.05 else (Style.BAD if rate < -0.05 else Style.TEXT_DIM)
		v.add_child(Style.label(signed(rate, 1 if absf(rate) < 10.0 else 0) + "/day", size - 5, rc, &"body"))
	h.add_child(v)
	var nm: String = Defs.RESOURCE_NAMES.get(kind, String(kind))
	h.tooltip_text = "%s: %s%s" % [nm, fmt(amount), "" if is_nan(rate) else "  (%s per day)" % signed(rate, 1)]
	return h
