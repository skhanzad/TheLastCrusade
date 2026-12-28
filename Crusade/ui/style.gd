extends RefCounted
## Shared look of every UI screen: palette, fonts, generated textures and the Theme.
## Usage:  const Style = preload("res://ui/style.gd");  root.theme = Style.theme()
##
## Faction themes. The UI wears the PLAYER's culture:
##   &"crusader"  Latin Gothic: illuminated-manuscript frames (gold leaf, lapis, vermilion), diaper
##                ground, Jerusalem cross and Templar cross pattee, uncial headings, Latin flavour.
##   &"sultanate" Islamic: inlaid brass frames (silver wire, turquoise tile), star-and-cross girih,
##                khatam stars, the eagle of Saladin, Kufic/Naskh Arabic flavour lines.
##   &""          the shared base (dark walnut + gold) used by the main menu.
## Call Style.use_culture(c) before building a screen (HUD, loading, pause and end screens do it from
## Game.player() / the BattleSetup); Style.GOLD, Style.TEXT ... and Style.theme() then follow it.
## Palette entries are static vars, so `Style.GOLD` keeps working everywhere.
## Everything is generated or loaded once and cached per culture; nothing per frame.

const FONT_DIR := "res://ui/fonts/"
const ART_DIR := "res://assets/generated/ui/"
const OrnateBox = preload("res://ui/ornate_box.gd")

# --- palette ----------------------------------------------------------------
## Culture-dependent entries (switched by use_culture).
static var GOLD := Color(0.80, 0.64, 0.33)
static var GOLD_BRIGHT := Color(0.99, 0.86, 0.52)
static var GOLD_DIM := Color(0.48, 0.37, 0.19)
static var TEXT := Color(0.95, 0.90, 0.79)
static var TEXT_DIM := Color(0.70, 0.63, 0.52)
static var ACCENT := Color(0.55, 0.10, 0.07)        ## crusader vermilion, sultanate turquoise
static var ACCENT_BRIGHT := Color(0.78, 0.18, 0.11)
static var ACCENT2 := Color(0.30, 0.22, 0.12)       ## lapis on both faction sides
static var PANEL := Color(0.115, 0.080, 0.058)      ## panel ground
static var INK := Color(0.045, 0.032, 0.025)
## Fixed entries.
const WOOD := Color(0.115, 0.080, 0.058)
const WOOD_LIGHT := Color(0.215, 0.150, 0.098)
const IRON := Color(0.20, 0.19, 0.19)
const PARCHMENT := Color(0.90, 0.84, 0.70)
const PARCH_INK := Color(0.21, 0.13, 0.07)
const GOOD := Color(0.47, 0.80, 0.36)
const BAD := Color(0.90, 0.26, 0.20)
const WARN := Color(0.97, 0.72, 0.26)
const BLOOD := Color(0.55, 0.05, 0.04)
const RES_COLORS := {&"food": Color(0.95, 0.74, 0.36), &"wood": Color(0.70, 0.48, 0.28),
	&"stone": Color(0.74, 0.74, 0.72), &"gold": Color(1.0, 0.83, 0.33)}
const NO_COLOR := Color(-1, -1, -1, -1)

const PALETTES := {
	&"": {"gold": Color(0.80, 0.64, 0.33), "gold_bright": Color(0.99, 0.86, 0.52), "gold_dim": Color(0.48, 0.37, 0.19),
		"text": Color(0.95, 0.90, 0.79), "text_dim": Color(0.70, 0.63, 0.52), "accent": Color(0.55, 0.10, 0.07),
		"accent_bright": Color(0.78, 0.18, 0.11), "accent2": Color(0.30, 0.22, 0.12), "panel": Color(0.115, 0.080, 0.058),
		"ink": Color(0.045, 0.032, 0.025)},
	&"crusader": {"gold": Color(0.87, 0.68, 0.32), "gold_bright": Color(1.0, 0.87, 0.52), "gold_dim": Color(0.53, 0.38, 0.17),
		"text": Color(0.96, 0.92, 0.83), "text_dim": Color(0.76, 0.68, 0.58), "accent": Color(0.66, 0.12, 0.08),
		"accent_bright": Color(0.90, 0.26, 0.16), "accent2": Color(0.22, 0.34, 0.74), "panel": Color(0.072, 0.050, 0.048),
		"ink": Color(0.035, 0.022, 0.020)},
	&"sultanate": {"gold": Color(0.83, 0.70, 0.40), "gold_bright": Color(1.0, 0.85, 0.38), "gold_dim": Color(0.47, 0.39, 0.21),
		"text": Color(0.95, 0.93, 0.86), "text_dim": Color(0.69, 0.70, 0.65), "accent": Color(0.12, 0.54, 0.56),
		"accent_bright": Color(0.38, 0.84, 0.80), "accent2": Color(0.18, 0.30, 0.68), "panel": Color(0.030, 0.047, 0.090),
		"ink": Color(0.016, 0.024, 0.045)},
}

## Short, well-known words only. Latin: the realm and the royal style of its kings, victory /
## disaster. Arabic: the dynasty, Saladin's regnal title al-Malik al-Nasir, victory / defeat, the
## hijri year 583. No scripture, no names of God, nothing sacred on anything that is destroyed.
const FLAVOUR := {
	&"crusader": {"realm": "Regnum Hierosolymitanum", "title": "Rex Latinorum Hierusalem", "victory": "Victoria",
		"defeat": "Clades", "pause": "Pausa", "manual": "De Re Militari", "chronicle": "Ex Chronicis",
		"year": "Anno Domini MCLXXXVII", "army": "Exercitus", "settings": "Ordinatio"},
	&"sultanate": {"realm": "الدولة الأيوبية", "title": "الملك الناصر", "victory": "النصر", "defeat": "الهزيمة",
		"pause": "استراحة", "manual": "فن الحرب", "chronicle": "من التاريخ", "year": "٥٨٣ هـ", "army": "الجيش",
		"sultan": "السلطان", "settings": "الإعدادات"},
}

## Unit-role glyphs (NotoSansSymbols2 is a fallback of every font).
const GLYPHS := {&"infantry": "⚔", &"ranged": "➶", &"cavalry": "♞", &"siege": "♜",
	&"hero": "♚", &"support": "✚", &"worker": "⚒", &"general": "♛", &"camel": "♞",
	&"routing": "⚑", &"engaged": "⚔", &"running": "»", &"guard": "⛨", &"fire": "➹", &"loose": "❖",
	&"building": "⌂", &"pop": "☗"}

static var culture: StringName = &""
static var _themes := {}
static var _fonts := {}
static var _tex := {}


# =============================================================================
# Culture
# =============================================================================
## Switch the palette, fonts and theme to a culture (&"" = shared base).
static func use_culture(c: StringName) -> void:
	if not PALETTES.has(c):
		c = &""
	culture = c
	var p: Dictionary = PALETTES[c]
	GOLD = p.gold
	GOLD_BRIGHT = p.gold_bright
	GOLD_DIM = p.gold_dim
	TEXT = p.text
	TEXT_DIM = p.text_dim
	ACCENT = p.accent
	ACCENT_BRIGHT = p.accent_bright
	ACCENT2 = p.accent2
	PANEL = p.panel
	INK = p.ink


static func pal(c: StringName = &"?") -> Dictionary:
	if c == &"?":
		c = culture
	return PALETTES.get(c, PALETTES[&""])


## The player's culture in a running battle (or &"" when there is none).
static func player_culture() -> StringName:
	if Game.factions.is_empty():
		return &""
	var f := Game.player()
	return f.culture if f else &""


static func culture_of_setup(s: BattleSetup) -> StringName:
	if s:
		for side: Dictionary in s.sides:
			if side.get("player", false):
				return side.get("culture", &"crusader")
	return &"crusader"


static func flavour(key: String, c: StringName = &"?") -> String:
	if c == &"?":
		c = culture
	return String((FLAVOUR.get(c, {}) as Dictionary).get(key, ""))


# =============================================================================
# Fonts
# =============================================================================
static func _font_file(file: String) -> FontFile:
	var p := FONT_DIR + file
	if ResourceLoader.exists(p):
		var f: Variant = load(p)
		if f is FontFile:
			return f
	if FileAccess.file_exists(p):  # not imported yet: read the raw file
		var ff := FontFile.new()
		ff.data = FileAccess.get_file_as_bytes(p)
		return ff
	return null


## kind: &"title" (Cinzel semibold) &"title_bold" &"title_black" (the culture's display face:
## Uncial Antiqua for the crusaders, Cinzel otherwise) &"body" (EB Garamond medium) &"body_bold"
## &"italic" &"symbols"; always-Latin &"roman" &"roman_bold" &"roman_black" (Cinzel), &"uncial",
## &"blackletter" (UnifrakturMaguntia); Arabic &"kufi" &"kufi_bold" (Reem Kufi), &"naskh"
## &"naskh_bold" (Amiri).
static func font(kind: StringName = &"body") -> Font:
	return font_for(kind, culture)


static func font_for(kind: StringName, c: StringName) -> Font:
	var crus := c == &"crusader"
	var key := StringName(("c:" if crus else "") + String(kind))
	if _fonts.has(key):
		return _fonts[key]
	var sym: Font = _fonts.get(&"symbols")
	if sym == null:
		sym = _font_file("NotoSansSymbols2.ttf")
		var sym1 := _font_file("NotoSansSymbols.ttf")
		if sym and sym1 and sym.fallbacks.is_empty():
			sym.fallbacks = [sym1]
		_fonts[&"symbols"] = sym
	var f: Font = null
	match kind:
		&"symbols": f = sym
		&"title", &"roman": f = _variant(_font_file("Cinzel.ttf"), 600, sym)
		&"title_bold":
			f = _uncial(0.0, sym) if crus else _variant(_font_file("Cinzel.ttf"), 700, sym)
		&"title_black":
			f = _uncial(0.35, sym) if crus else _variant(_font_file("Cinzel.ttf"), 900, sym)
		&"roman_bold": f = _variant(_font_file("Cinzel.ttf"), 700, sym)
		&"roman_black": f = _variant(_font_file("Cinzel.ttf"), 900, sym)
		&"uncial": f = _uncial(0.0, sym)
		&"blackletter": f = _plain(_font_file("UnifrakturMaguntia-Book.ttf"), [_font_file("EBGaramond.ttf"), sym])
		&"kufi": f = _variant(_font_file("ReemKufi.ttf"), 600, sym)
		&"kufi_bold": f = _variant(_font_file("ReemKufi.ttf"), 700, sym)
		&"naskh": f = _plain(_font_file("Amiri-Regular.ttf"), [sym])
		&"naskh_bold": f = _plain(_font_file("Amiri-Bold.ttf"), [sym])
		&"body": f = _variant(_font_file("EBGaramond.ttf"), 500, sym)
		&"body_bold": f = _variant(_font_file("EBGaramond.ttf"), 700, sym)
		&"italic": f = _variant(_font_file("EBGaramond-Italic.ttf"), 500, sym)
	if f == null:
		f = ThemeDB.fallback_font
	_fonts[key] = f
	return f


static func _variant(base: FontFile, weight: int, sym: Font) -> Font:
	if base == null:
		return null
	var v := FontVariation.new()
	v.base_font = base
	v.variation_opentype = {TextServerManager.get_primary_interface().name_to_tag("weight"): weight}
	if sym:
		v.fallbacks = [sym]
	return v


static func _plain(base: FontFile, fallbacks: Array) -> Font:
	if base == null:
		return null
	var v := FontVariation.new()
	v.base_font = base
	var fb: Array[Font] = []
	for x in fallbacks:
		if x:
			fb.append(x)
	v.fallbacks = fb
	return v


static func _uncial(embolden: float, sym: Font) -> Font:
	var base := _font_file("UncialAntiqua-Regular.ttf")
	if base == null:
		return _variant(_font_file("Cinzel.ttf"), 700, sym)
	var v := FontVariation.new()
	v.base_font = base
	v.variation_embolden = embolden
	v.fallbacks = [_variant(_font_file("EBGaramond.ttf"), 600, sym)]
	return v


# =============================================================================
# Art: generated UI art when present, procedural fallbacks otherwise
# =============================================================================
## Texture from res://assets/generated/ui/<name>.png (imported or raw), or null.
static func ui_tex(name: String) -> Texture2D:
	var key := "art:" + name
	if _tex.has(key):
		return _tex[key]
	var p := ART_DIR + name + ".png"
	var t: Texture2D = null
	if ResourceLoader.exists(p):
		t = load(p) as Texture2D
	elif FileAccess.file_exists(p):
		var img := Image.new()
		if img.load_png_from_buffer(FileAccess.get_file_as_bytes(p)) == OK:
			img.generate_mipmaps()
			t = ImageTexture.create_from_image(img)
	_tex[key] = t
	return t


static func res_icon(kind: StringName) -> Texture2D:
	var t := ui_tex("icon_" + String(kind))
	return t if t else _gen_icon(kind)


## Faction crest: crest_crusader.png (the arms of Jerusalem) / crest_sultanate.png (the eagle of
## Saladin on a round shield) or a generated heater shield.
static func crest(c: StringName) -> Texture2D:
	var t := ui_tex("crest_" + String(c))
	return t if t else _gen_icon(StringName("crest_" + String(c)))


static func parchment() -> Texture2D:
	var t := ui_tex("parchment")
	return t if t else _gen_parchment()


## Small culture emblem: Jerusalem cross / khatam star (bullets, dividers, corners).
static func mark(c: StringName = &"?") -> Texture2D:
	if c == &"?":
		c = culture
	match c:
		&"crusader": return ui_tex("cross_jerusalem")
		&"sultanate": return ui_tex("star8")
	return null


static func pattern(c: StringName = &"?") -> Texture2D:
	if c == &"?":
		c = culture
	match c:
		&"crusader": return ui_tex("pattern_diaper")
		&"sultanate": return ui_tex("pattern_girih")
	return null


static func loading_art(c: StringName) -> Array[Texture2D]:
	var out: Array[Texture2D] = []
	for n in (["loading_crusader_1", "loading_crusader_2"] if c == &"crusader" else
			(["loading_sultanate_1", "loading_sultanate_2"] if c == &"sultanate" else ["loading_crusader_1", "loading_sultanate_1"])):
		var t := ui_tex(n)
		if t:
			out.append(t)
	if out.is_empty():
		for i in range(1, 4):
			var t2 := ui_tex("loading_%d" % i)
			if t2:
				out.append(t2)
	return out


# =============================================================================
# Theme
# =============================================================================
static func theme(c: StringName = &"?") -> Theme:
	if c == &"?":
		c = culture
	if _themes.has(c):
		return _themes[c]
	var keep := culture
	use_culture(c)
	var th := _build_theme(c)
	use_culture(keep)
	_themes[c] = th
	return th


static func _build_theme(c: StringName) -> Theme:
	var th := Theme.new()
	th.default_font = font(&"body")
	th.default_font_size = 19

	# Panels -------------------------------------------------------------------
	var wood := panel_box()
	th.set_stylebox("panel", "PanelContainer", wood)
	th.set_stylebox("panel", "Panel", wood)
	th.set_type_variation("ParchmentPanel", "PanelContainer")
	th.set_stylebox("panel", "ParchmentPanel", parchment_box())
	th.set_type_variation("InsetPanel", "PanelContainer")
	th.set_stylebox("panel", "InsetPanel", inset_box())
	th.set_type_variation("ClearPanel", "PanelContainer")
	th.set_stylebox("panel", "ClearPanel", StyleBoxEmpty.new())
	th.set_type_variation("BarPanel", "PanelContainer")
	th.set_stylebox("panel", "BarPanel", bar_box())

	# Labels -------------------------------------------------------------------
	th.set_color("font_color", "Label", TEXT)
	th.set_color("font_shadow_color", "Label", Color(0, 0, 0, 0.55))
	th.set_constant("shadow_offset_x", "Label", 1)
	th.set_constant("shadow_offset_y", "Label", 1)
	for v in [["TitleLabel", &"title", 30, GOLD_BRIGHT], ["HeaderLabel", &"title", 21, GOLD_BRIGHT],
			["DimLabel", &"body", 16, TEXT_DIM], ["SmallLabel", &"body", 15, TEXT],
			["InkLabel", &"body", 18, PARCH_INK], ["InkTitle", &"title_bold", 26, PARCH_INK]]:
		th.set_type_variation(v[0], "Label")
		th.set_font("font", v[0], font(v[1]))
		th.set_font_size("font_size", v[0], v[2])
		th.set_color("font_color", v[0], v[3])
	th.set_color("font_shadow_color", "InkLabel", Color(0, 0, 0, 0))
	th.set_color("font_shadow_color", "InkTitle", Color(1, 1, 1, 0.15))
	th.set_color("default_color", "RichTextLabel", TEXT)
	th.set_font("normal_font", "RichTextLabel", font(&"body"))
	th.set_font("bold_font", "RichTextLabel", font(&"body_bold"))
	th.set_font("italics_font", "RichTextLabel", font(&"italic"))
	th.set_font_size("normal_font_size", "RichTextLabel", 18)
	th.set_font_size("bold_font_size", "RichTextLabel", 18)
	th.set_font_size("italics_font_size", "RichTextLabel", 18)
	th.set_color("font_shadow_color", "RichTextLabel", Color(0, 0, 0, 0.5))
	th.set_constant("shadow_offset_x", "RichTextLabel", 1)
	th.set_constant("shadow_offset_y", "RichTextLabel", 1)

	# Buttons ------------------------------------------------------------------
	_button_styles(th, "Button")
	th.set_font("font", "Button", font(&"title"))
	th.set_font_size("font_size", "Button", 17)
	th.set_color("font_color", "Button", TEXT)
	th.set_color("font_hover_color", "Button", GOLD_BRIGHT)
	th.set_color("font_pressed_color", "Button", GOLD_BRIGHT)
	th.set_color("font_hover_pressed_color", "Button", GOLD_BRIGHT)
	th.set_color("font_focus_color", "Button", TEXT)
	th.set_color("font_disabled_color", "Button", Color(TEXT_DIM, 0.6))
	th.set_color("font_outline_color", "Button", Color(0, 0, 0, 0.6))
	th.set_constant("outline_size", "Button", 2)
	th.set_constant("h_separation", "Button", 6)
	# Big menu buttons: no box, glowing text.
	th.set_type_variation("MenuButtonBig", "Button")
	var clear := StyleBoxEmpty.new()
	clear.content_margin_left = 18
	clear.content_margin_right = 18
	clear.content_margin_top = 4
	clear.content_margin_bottom = 4
	var hov := StyleBoxFlat.new()
	hov.bg_color = Color(GOLD.darkened(0.3), 0.22)
	hov.set_border_width_all(0)
	hov.border_width_bottom = 2
	hov.border_color = GOLD
	hov.content_margin_left = 18
	hov.content_margin_right = 18
	hov.content_margin_top = 4
	hov.content_margin_bottom = 4
	for st in ["normal", "focus", "disabled"]:
		th.set_stylebox(st, "MenuButtonBig", clear)
	th.set_stylebox("hover", "MenuButtonBig", hov)
	th.set_stylebox("pressed", "MenuButtonBig", hov)
	th.set_stylebox("hover_pressed", "MenuButtonBig", hov)
	th.set_font("font", "MenuButtonBig", font(&"roman_bold"))
	th.set_font_size("font_size", "MenuButtonBig", 30)
	th.set_color("font_color", "MenuButtonBig", TEXT.darkened(0.03))
	th.set_color("font_hover_color", "MenuButtonBig", GOLD_BRIGHT)
	th.set_color("font_outline_color", "MenuButtonBig", Color(0, 0, 0, 0.8))
	th.set_constant("outline_size", "MenuButtonBig", 6)
	# Square icon buttons (cards, train, build grids)
	th.set_type_variation("IconButton", "Button")
	th.set_font_size("font_size", "IconButton", 15)
	# Toggle chip buttons (stances)
	th.set_type_variation("ChipButton", "Button")
	th.set_font("font", "ChipButton", font(&"body_bold"))
	th.set_font_size("font_size", "ChipButton", 16)

	# Check boxes / option buttons / sliders / line edits ------------------------
	for t in ["CheckBox", "CheckButton", "OptionButton"]:
		th.set_font("font", t, font(&"body_bold"))
		th.set_font_size("font_size", t, 18)
		th.set_color("font_color", t, TEXT)
		th.set_color("font_hover_color", t, GOLD_BRIGHT)
		th.set_color("font_pressed_color", t, TEXT)
		th.set_color("font_hover_pressed_color", t, GOLD_BRIGHT)
	_button_styles(th, "OptionButton")
	var e := StyleBoxEmpty.new()
	for st in ["normal", "hover", "pressed", "hover_pressed", "focus", "disabled"]:
		th.set_stylebox(st, "CheckBox", e)
		th.set_stylebox(st, "CheckButton", e)
	th.set_icon("checked", "CheckBox", _gen_check(true))
	th.set_icon("unchecked", "CheckBox", _gen_check(false))
	th.set_icon("checked", "CheckButton", _gen_toggle(true))
	th.set_icon("unchecked", "CheckButton", _gen_toggle(false))
	th.set_icon("arrow", "OptionButton", _gen_arrow())

	var groove := StyleBoxFlat.new()
	groove.bg_color = Color(INK, 0.95)
	groove.set_border_width_all(1)
	groove.border_color = GOLD_DIM
	groove.set_corner_radius_all(3)
	groove.content_margin_top = 3
	groove.content_margin_bottom = 3
	var fill := StyleBoxFlat.new()
	fill.bg_color = GOLD
	fill.set_corner_radius_all(3)
	fill.content_margin_top = 3
	fill.content_margin_bottom = 3
	th.set_stylebox("slider", "HSlider", groove)
	th.set_stylebox("grabber_area", "HSlider", fill)
	var fillh := fill.duplicate()
	fillh.bg_color = GOLD_BRIGHT
	th.set_stylebox("grabber_area_highlight", "HSlider", fillh)
	th.set_icon("grabber", "HSlider", _gen_knob(false))
	th.set_icon("grabber_highlight", "HSlider", _gen_knob(true))

	var le := inset_box()
	le.content_margin_left = 10
	le.content_margin_right = 10
	le.content_margin_top = 5
	le.content_margin_bottom = 5
	th.set_stylebox("normal", "LineEdit", le)
	var lef := le.duplicate()
	if lef is StyleBoxFlat:
		(lef as StyleBoxFlat).border_color = GOLD
	else:
		lef.set("border", GOLD)
	th.set_stylebox("focus", "LineEdit", lef)
	th.set_color("font_color", "LineEdit", TEXT)
	th.set_color("caret_color", "LineEdit", GOLD_BRIGHT)
	th.set_color("selection_color", "LineEdit", Color(GOLD, 0.35))
	th.set_font("font", "LineEdit", font(&"body_bold"))
	th.set_font_size("font_size", "LineEdit", 18)

	# Progress bars ----------------------------------------------------------------
	var pb_bg := StyleBoxFlat.new()
	pb_bg.bg_color = Color(INK, 0.92)
	pb_bg.set_border_width_all(1)
	pb_bg.border_color = Color(GOLD_DIM, 0.9)
	pb_bg.set_corner_radius_all(2)
	var pb_fg := StyleBoxFlat.new()
	pb_fg.bg_color = GOLD
	pb_fg.set_corner_radius_all(2)
	pb_fg.border_width_bottom = 2
	pb_fg.border_color = Color(GOLD_DIM, 0.8)
	th.set_stylebox("background", "ProgressBar", pb_bg)
	th.set_stylebox("fill", "ProgressBar", pb_fg)
	th.set_font_size("font_size", "ProgressBar", 14)
	th.set_color("font_color", "ProgressBar", TEXT)

	# Popups / tooltips / scrollbars -------------------------------------------------
	var pop := panel_box(14.0)
	th.set_stylebox("panel", "PopupMenu", pop)
	th.set_stylebox("panel", "PopupPanel", pop)
	var hl := StyleBoxFlat.new()
	hl.bg_color = Color(ACCENT if c != &"" else GOLD, 0.30)
	th.set_stylebox("hover", "PopupMenu", hl)
	th.set_font("font", "PopupMenu", font(&"body_bold"))
	th.set_font_size("font_size", "PopupMenu", 18)
	th.set_color("font_color", "PopupMenu", TEXT)
	th.set_color("font_hover_color", "PopupMenu", GOLD_BRIGHT)
	var tip := tooltip_box()
	th.set_stylebox("panel", "TooltipPanel", tip)
	th.set_font("font", "TooltipLabel", font(&"body"))
	th.set_font_size("font_size", "TooltipLabel", 17)
	th.set_color("font_color", "TooltipLabel", TEXT)
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0, 0, 0, 0.25)
	sb.content_margin_left = 4
	sb.content_margin_right = 4
	var gr := StyleBoxFlat.new()
	gr.bg_color = Color(GOLD_DIM, 0.9)
	gr.set_corner_radius_all(3)
	gr.content_margin_left = 4
	gr.content_margin_right = 4
	var grh := gr.duplicate()
	grh.bg_color = GOLD
	for t in ["VScrollBar", "HScrollBar"]:
		th.set_stylebox("scroll", t, sb)
		th.set_stylebox("grabber", t, gr)
		th.set_stylebox("grabber_highlight", t, grh)
		th.set_stylebox("grabber_pressed", t, grh)
	th.set_constant("separation", "HSeparator", 10)
	var sep := StyleBoxLine.new()
	sep.color = Color(GOLD, 0.45)
	sep.thickness = 1
	th.set_stylebox("separator", "HSeparator", sep)
	return th


static func _button_styles(th: Theme, type: String) -> void:
	for st in ["normal", "hover", "pressed", "hover_pressed", "disabled"]:
		th.set_stylebox(st, type, button_box(st))
	th.set_stylebox("focus", type, StyleBoxEmpty.new())


## The culture's button box for a state: normal hover pressed hover_pressed disabled.
static func button_box(state: String, c: StringName = &"?") -> StyleBox:
	if c == &"?":
		c = culture
	var p := pal(c)
	if c == &"":
		match state:
			"hover": return _btn(Color(0.27, 0.19, 0.11), p.gold_bright)
			"pressed", "hover_pressed": return _btn(Color(0.09, 0.065, 0.045), p.gold)
			"disabled": return _btn(Color(0.12, 0.11, 0.10, 0.9), Color(0.30, 0.27, 0.23))
		return _btn(Color(0.17, 0.12, 0.085), Color(0.56, 0.44, 0.23))
	var crus := c == &"crusader"
	var b := OrnateBox.new()
	b.border_width = 1.0
	b.border_bottom = 1.0
	b.inner_inset = 3.0
	b.inner_width = 1.0
	b.bevel = 0.05
	b.shadow = Color(0, 0, 0, 0.45)
	b.shadow_size = 3.0
	match state:
		"hover":
			b.bg = Color(0.25, 0.08, 0.06, 0.97) if crus else Color(0.04, 0.17, 0.21, 0.97)
			b.border = p.gold_bright
			b.inner = Color(p.accent_bright, 0.75)
		"pressed", "hover_pressed":
			b.bg = Color(0.36, 0.07, 0.05, 0.98) if crus else Color(0.03, 0.26, 0.29, 0.98)
			b.border = p.gold
			b.inner = Color(p.gold_bright, 0.55)
			b.bevel = 0.0
		"disabled":
			b.bg = Color(0.08, 0.07, 0.07, 0.85) if crus else Color(0.05, 0.06, 0.08, 0.85)
			b.border = Color(p.gold_dim, 0.5)
			b.inner = Color(0, 0, 0, 0)
			b.bevel = 0.0
		_:
			b.bg = Color(0.115, 0.065, 0.058, 0.96) if crus else Color(0.035, 0.075, 0.13, 0.96)
			b.border = p.gold_dim.lightened(0.15)
			b.inner = Color(p.accent2 if crus else p.accent, 0.55)
	b.content_margin_left = 12
	b.content_margin_right = 12
	b.content_margin_top = 6
	b.content_margin_bottom = 6
	return b


static func _btn(bg: Color, border: Color) -> StyleBoxFlat:
	var s := StyleBoxFlat.new()
	s.bg_color = bg
	s.border_color = border
	s.set_border_width_all(1)
	s.border_width_bottom = 2
	s.set_corner_radius_all(3)
	s.content_margin_left = 12
	s.content_margin_right = 12
	s.content_margin_top = 6
	s.content_margin_bottom = 6
	s.shadow_color = Color(0, 0, 0, 0.45)
	s.shadow_size = 2
	s.shadow_offset = Vector2(0, 1)
	return s


## The culture's call-to-action box (Begin Battle, Take the Field, Confirm).
static func primary_box(state: String, c: StringName = &"?") -> StyleBox:
	if c == &"?":
		c = culture
	var p := pal(c)
	if c == &"":
		var gs := flat(Color(0.42, 0.10, 0.07) if state != "hover" else Color(0.58, 0.14, 0.09), p.gold_bright, 2, 3)
		gs.content_margin_left = 16
		gs.content_margin_right = 16
		gs.shadow_size = 6
		gs.shadow_color = Color(0, 0, 0, 0.5)
		return gs
	var crus := c == &"crusader"
	var b := OrnateBox.new()
	b.bg = (Color(0.47, 0.07, 0.05) if crus else Color(0.03, 0.30, 0.33))
	if state == "hover":
		b.bg = b.bg.lightened(0.16)
		b.glow = Color(p.gold_bright, 0.35)
		b.glow_size = 4.0
	elif state in ["pressed", "hover_pressed"]:
		b.bg = b.bg.darkened(0.2)
	elif state == "disabled":
		b.bg = b.bg.darkened(0.5)
	b.border = p.gold_bright if state != "disabled" else p.gold_dim
	b.border_width = 2.0
	b.inner = Color(p.gold, 0.65)
	b.inner_inset = 4.0
	b.bevel = 0.07
	b.corner = OrnateBox.Orn.CROSS if crus else OrnateBox.Orn.STAR
	b.corner_color = p.gold_bright
	b.corner_size = 4.0 if crus else 4.5
	b.corner_inset = 4.0
	b.shadow = Color(0, 0, 0, 0.5)
	b.shadow_size = 5.0
	b.content_margin_left = 18
	b.content_margin_right = 18
	b.content_margin_top = 6
	b.content_margin_bottom = 6
	return b


## Restyle a button as the culture's call to action.
static func make_primary(b: Button, c: StringName = &"?") -> Button:
	for st in ["normal", "hover", "pressed", "hover_pressed", "disabled"]:
		b.add_theme_stylebox_override(st, primary_box(st, c))
	b.add_theme_color_override("font_color", pal(c).gold_bright)
	b.add_theme_color_override("font_hover_color", Color(1, 0.97, 0.86))
	b.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.7))
	b.add_theme_constant_override("outline_size", 4)
	return b


# =============================================================================
# Style boxes
# =============================================================================
## The culture's panel: illuminated Gothic frame / inlaid brass frame / dark walnut (shared base).
static func panel_box(margin := 14.0, c: StringName = &"?") -> StyleBox:
	if c == &"?":
		c = culture
	var fr: Texture2D = null
	if c == &"crusader":
		fr = ui_tex("frame_crusader")
	elif c == &"sultanate":
		fr = ui_tex("frame_sultanate")
	if fr == null:
		return _wood_box(margin)
	var b := OrnateBox.new()
	b.frame = fr
	b.frame_margin = 48.0
	b.frame_scale = 0.5
	b.shadow = Color(0, 0, 0, 0.5)
	b.shadow_size = 7.0
	b.set_content_margin_all(maxf(margin, 16.0))
	return b


## Back-compat name: every screen's main panel (now the culture's panel).
static func wood_box(margin := 14.0) -> StyleBox:
	return panel_box(margin)


static func _wood_box(margin := 14.0) -> StyleBoxTexture:
	var s := StyleBoxTexture.new()
	s.texture = _gen_wood_frame()
	s.set_texture_margin_all(12)
	s.axis_stretch_horizontal = StyleBoxTexture.AXIS_STRETCH_MODE_TILE_FIT
	s.axis_stretch_vertical = StyleBoxTexture.AXIS_STRETCH_MODE_TILE_FIT
	s.set_content_margin_all(margin)
	return s


static func tooltip_box() -> StyleBox:
	var b := panel_box(12.0)
	b.content_margin_left = 18
	b.content_margin_right = 18
	b.content_margin_top = 14
	b.content_margin_bottom = 14
	return b


static func parchment_box(margin := 22.0) -> StyleBoxTexture:
	var s := StyleBoxTexture.new()
	s.texture = parchment()
	var art := ui_tex("parchment") != null
	if art:
		s.set_texture_margin_all(0)
	else:
		s.set_texture_margin_all(14)
		s.axis_stretch_horizontal = StyleBoxTexture.AXIS_STRETCH_MODE_TILE_FIT
		s.axis_stretch_vertical = StyleBoxTexture.AXIS_STRETCH_MODE_TILE_FIT
	s.set_content_margin_all(margin)
	return s


## Recessed well: portrait frames, line edits, the settings pages.
static func inset_box() -> StyleBox:
	if culture == &"":
		var s := StyleBoxFlat.new()
		s.bg_color = Color(0.035, 0.025, 0.02, 0.88)
		s.set_border_width_all(1)
		s.border_color = Color(GOLD_DIM, 0.85)
		s.set_corner_radius_all(2)
		s.set_content_margin_all(6)
		return s
	var b := OrnateBox.new()
	b.bg = Color(INK, 0.9)
	b.border = Color(GOLD_DIM, 0.95)
	b.border_width = 1.0
	b.inner = Color(ACCENT2 if culture == &"crusader" else ACCENT, 0.35)
	b.inner_inset = 2.0
	b.set_content_margin_all(6)
	return b


## Slim bar (top bar, toasts): the culture frame, a little translucent.
static func bar_box() -> StyleBox:
	if culture == &"":
		var s := StyleBoxFlat.new()
		s.bg_color = Color(0.07, 0.05, 0.035, 0.86)
		s.border_color = Color(GOLD, 0.75)
		s.border_width_bottom = 2
		s.border_width_top = 0
		s.set_corner_radius_all(0)
		s.corner_radius_bottom_left = 6
		s.corner_radius_bottom_right = 6
		s.shadow_color = Color(0, 0, 0, 0.5)
		s.shadow_size = 8
		s.content_margin_left = 18
		s.content_margin_right = 18
		s.content_margin_top = 4
		s.content_margin_bottom = 6
		return s
	var b := panel_box(10.0)
	b.set("frame_modulate", Color(1, 1, 1, 0.97))
	b.content_margin_left = 20
	b.content_margin_right = 20
	b.content_margin_top = 13
	b.content_margin_bottom = 13
	return b


static func flat(bg: Color, border := Color(0, 0, 0, 0), bw := 0, radius := 0) -> StyleBoxFlat:
	var s := StyleBoxFlat.new()
	s.bg_color = bg
	s.border_color = border
	s.set_border_width_all(bw)
	s.set_corner_radius_all(radius)
	return s


# =============================================================================
# Control helpers
# =============================================================================
static func label(text: String, size := 19, color := NO_COLOR, kind: StringName = &"body") -> Label:
	var l := Label.new()
	l.text = text
	l.add_theme_font_override("font", font(kind))
	l.add_theme_font_size_override("font_size", size)
	l.add_theme_color_override("font_color", TEXT if color == NO_COLOR else color)
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return l


static func title(text: String, size := 30, color := NO_COLOR) -> Label:
	var l := label(text, size, GOLD_BRIGHT if color == NO_COLOR else color, &"title_bold")
	l.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.75))
	l.add_theme_constant_override("outline_size", maxi(2, size / 6))
	return l


## Arabic display line (Kufic or Naskh). The advanced text server shapes and orders it.
static func arabic(text: String, size := 26, color := NO_COLOR, kind: StringName = &"kufi") -> Label:
	var l := label(text, size, GOLD if color == NO_COLOR else color, kind)
	l.text_direction = Control.TEXT_DIRECTION_RTL
	l.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.7))
	l.add_theme_constant_override("outline_size", maxi(2, size / 8))
	return l


## The culture's flavour line for a key: blackletter Latin or Kufic Arabic (empty Control if none).
static func flavour_label(key: String, size := 24, color := NO_COLOR, c: StringName = &"?") -> Control:
	if c == &"?":
		c = culture
	var txt := flavour(key, c)
	if txt == "":
		var e := Control.new()
		e.mouse_filter = Control.MOUSE_FILTER_IGNORE
		return e
	var col: Color = (pal(c).gold if color == NO_COLOR else color)
	if c == &"sultanate":
		var a := label(txt, size, col, &"kufi")
		a.add_theme_font_override("font", font_for(&"kufi", c))
		a.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.7))
		a.add_theme_constant_override("outline_size", maxi(2, size / 8))
		return a
	var l := label(txt, size, col, &"blackletter")
	l.add_theme_font_override("font", font_for(&"blackletter", c))
	l.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.7))
	l.add_theme_constant_override("outline_size", maxi(2, size / 8))
	return l


static func button(text: String, cb: Callable = Callable(), size := 17) -> Button:
	var b := Button.new()
	b.text = text
	b.add_theme_font_size_override("font_size", size)
	b.focus_mode = Control.FOCUS_NONE
	if cb.is_valid():
		b.pressed.connect(cb)
	return b


static func separator() -> HSeparator:
	return HSeparator.new()


## Ornamental rule: gold lines either side of the culture's centre piece
## (quatrefoil + Jerusalem cross / khatam + arabesque scrolls / a cross pattee glyph).
static func divider(alpha := 0.8, c: StringName = &"?") -> Control:
	if c == &"?":
		c = culture
	var p := pal(c)
	var h := HBoxContainer.new()
	h.add_theme_constant_override("separation", 6)
	h.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var orn: Texture2D = ui_tex("orn_" + String(c)) if c != &"" else null
	for i in 3:
		if i == 1:
			if orn:
				var r := icon_rect(orn, 24)
				r.custom_minimum_size = Vector2(100, 24)
				r.modulate.a = alpha
				h.add_child(r)
			else:
				var g := label("✠", 16, Color(p.gold, alpha), &"symbols")
				h.add_child(g)
			continue
		var v := VBoxContainer.new()
		v.add_theme_constant_override("separation", 2)
		v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		v.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		v.mouse_filter = Control.MOUSE_FILTER_IGNORE
		var l := ColorRect.new()
		l.color = Color(p.gold, alpha * 0.75)
		l.custom_minimum_size = Vector2(0, 2)
		l.mouse_filter = Control.MOUSE_FILTER_IGNORE
		v.add_child(l)
		if c != &"":
			var l2 := ColorRect.new()
			l2.color = Color(p.accent if c == &"crusader" else p.accent, alpha * 0.6)
			l2.custom_minimum_size = Vector2(0, 1)
			l2.mouse_filter = Control.MOUSE_FILTER_IGNORE
			v.add_child(l2)
		h.add_child(v)
	return h


static func icon_rect(tex: Texture2D, size := 24.0) -> TextureRect:
	var r := TextureRect.new()
	r.texture = tex
	r.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	r.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	r.custom_minimum_size = Vector2(size, size)
	r.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return r


## "120 food  80 gold" as an HBox of icons + numbers; red where unaffordable.
static func cost_row(cost: Dictionary, have: Dictionary = {}, size := 17) -> HBoxContainer:
	var h := HBoxContainer.new()
	h.add_theme_constant_override("separation", 4)
	h.mouse_filter = Control.MOUSE_FILTER_IGNORE
	for k in Defs.RESOURCES:
		if not cost.has(k):
			continue
		h.add_child(icon_rect(res_icon(k), size + 2))
		var ok: bool = have.is_empty() or float(have.get(k, 0.0)) >= float(cost[k])
		var l := label(str(int(cost[k])), size, TEXT if ok else BAD, &"body_bold")
		h.add_child(l)
		var sp := Control.new()
		sp.custom_minimum_size = Vector2(6, 0)
		h.add_child(sp)
	return h


static func fmt_time(t: float) -> String:
	var s := int(t)
	if s >= 3600:
		return "%d:%02d:%02d" % [s / 3600, (s / 60) % 60, s % 60]
	return "%d:%02d" % [s / 60, s % 60]


static func role_glyph(unit: StringName) -> String:
	var d := Defs.unit(unit)
	if d.get("general", false):
		return GLYPHS.general
	if d.get("hero", false) and d.get("role", &"") != &"cavalry":
		return GLYPHS.hero
	return GLYPHS.get(d.get("role", &"infantry"), "⚔")


# =============================================================================
# Procedural textures (fallbacks; generated once per session)
# =============================================================================
static func _gen_wood_frame() -> Texture2D:
	if _tex.has("wood_frame"):
		return _tex.wood_frame
	var n := 128
	var m := 12
	var tile := n - m * 2
	var img := Image.create(n, n, false, Image.FORMAT_RGBA8)
	var noise := FastNoiseLite.new()
	noise.seed = 11
	noise.frequency = 0.09
	var fib: Image = noise.get_seamless_image(tile, tile)
	for y in n:
		for x in n:
			var u := posmod(x - m, tile)
			var v := posmod(y - m, tile)
			var g := fib.get_pixel(u, v).r
			var a := TAU * float(v) / tile
			var b := TAU * float(u) / tile
			# long straight grain: several row frequencies, barely warped along x
			var warp := sin(b + 1.3) * 0.35 + sin(b * 2.0 + 0.4) * 0.12
			var grain := 0.5 + 0.22 * sin(a * 5.0 + warp) + 0.16 * sin(a * 13.0 + warp * 1.7 + 2.1) + 0.10 * sin(a * 29.0 + warp * 2.3 + 0.7)
			grain = clampf(grain, 0.0, 1.0)
			var c := WOOD.lerp(WOOD_LIGHT, grain * 0.42 + (g - 0.5) * 0.10)
			img.set_pixel(x, y, Color(c, 0.96))
	# frame lines (distance from the outer edge)
	for y in n:
		for x in n:
			var d := mini(mini(x, y), mini(n - 1 - x, n - 1 - y))
			var c := img.get_pixel(x, y)
			match d:
				0: c = Color(INK, 1.0)
				1: c = Color(GOLD_DIM.lerp(GOLD, 0.3), 1.0)
				2: c = Color(GOLD_BRIGHT.lerp(GOLD, 0.35), 1.0)
				3: c = Color(GOLD, 1.0)
				4: c = Color(INK, 1.0)
				5: c = Color(c.darkened(0.55), 1.0)
				6: c = Color(c.darkened(0.35), 0.97)
				7: c = Color(c.darkened(0.18), 0.96)
			img.set_pixel(x, y, c)
	# corner studs
	for cxy in [Vector2(8, 8), Vector2(n - 9, 8), Vector2(8, n - 9), Vector2(n - 9, n - 9)]:
		for y in range(int(cxy.y) - 4, int(cxy.y) + 5):
			for x in range(int(cxy.x) - 4, int(cxy.x) + 5):
				var r := Vector2(x, y).distance_to(cxy)
				if r <= 3.4:
					var hi := clampf(1.0 - Vector2(x - cxy.x + 1.2, y - cxy.y + 1.2).length() / 3.0, 0.0, 1.0)
					var col := GOLD_DIM.lerp(GOLD_BRIGHT, hi)
					var al := clampf(3.4 - r, 0.0, 1.0)
					img.set_pixel(x, y, img.get_pixel(x, y).lerp(Color(col, 1.0), al))
	var t := ImageTexture.create_from_image(img)
	_tex["wood_frame"] = t
	return t


static func _gen_parchment() -> Texture2D:
	if _tex.has("parchment_gen"):
		return _tex.parchment_gen
	var n := 128
	var m := 14
	var tile := n - m * 2
	var img := Image.create(n, n, false, Image.FORMAT_RGBA8)
	var noise := FastNoiseLite.new()
	noise.seed = 3
	noise.frequency = 0.05
	noise.fractal_octaves = 5
	var nz: Image = noise.get_seamless_image(tile, tile)
	for y in n:
		for x in n:
			var g := nz.get_pixel(posmod(x - m, tile), posmod(y - m, tile)).r
			var c := PARCHMENT.lerp(Color(0.72, 0.62, 0.45), clampf(g * 1.1 - 0.15, 0.0, 1.0) * 0.6)
			var d := mini(mini(x, y), mini(n - 1 - x, n - 1 - y))
			if d < m:
				var e := 1.0 - float(d) / m
				c = c.lerp(Color(0.45, 0.32, 0.18), e * e * 0.8)
				if d == 0:
					c = Color(0.2, 0.13, 0.07)
			img.set_pixel(x, y, c)
	var t := ImageTexture.create_from_image(img)
	_tex["parchment_gen"] = t
	return t


## Anti-aliased procedural icons: food (loaf), wood (log), stone, gold (coin), pop,
## crest_crusader, crest_sultanate.
static func _gen_icon(kind: StringName) -> Texture2D:
	var key := "icon:" + String(kind)
	if _tex.has(key):
		return _tex[key]
	var n := 64 if not String(kind).begins_with("crest") else 128
	var img := Image.create(n, n, false, Image.FORMAT_RGBA8)
	var s := float(n)
	for y in n:
		for x in n:
			var p := Vector2((x + 0.5) / s, (y + 0.5) / s)  # 0..1
			img.set_pixel(x, y, _icon_px(kind, p, s))
	img.generate_mipmaps()
	var t := ImageTexture.create_from_image(img)
	_tex[key] = t
	return t


static func _cov(sd: float, px: float) -> float:
	## signed distance (in uv) -> coverage
	return clampf(0.5 - sd * px, 0.0, 1.0)


static func _over(dst: Color, src: Color, a: float) -> Color:
	var aa := src.a * a
	var out_a := aa + dst.a * (1.0 - aa)
	if out_a <= 0.0001:
		return Color(0, 0, 0, 0)
	var rgb := (Color(src.r, src.g, src.b) * aa + Color(dst.r, dst.g, dst.b) * dst.a * (1.0 - aa)) / out_a
	return Color(rgb.r, rgb.g, rgb.b, out_a)


static func _icon_px(kind: StringName, p: Vector2, s: float) -> Color:
	var c := Color(0, 0, 0, 0)
	var q := p - Vector2(0.5, 0.5)
	match kind:
		&"gold":
			var r := q.length()
			c = _over(c, Color(0.35, 0.22, 0.05), _cov(r - 0.43, s))
			c = _over(c, Color(0.98, 0.78, 0.25).lerp(Color(1, 0.95, 0.6), clampf(-q.y - q.x, 0, 1)), _cov(r - 0.39, s))
			c = _over(c, Color(0.70, 0.48, 0.10), _cov(absf(r - 0.28) - 0.025, s))
			c = _over(c, Color(0.80, 0.56, 0.12), _cov(maxf(absf(q.x) - 0.04, absf(q.y) - 0.16), s))
		&"food":
			var e := Vector2(q.x / 0.44, (q.y - 0.05) / 0.30)
			var sd := (e.length() - 1.0) * 0.3
			c = _over(c, Color(0.38, 0.20, 0.07), _cov(sd + 0.0, s))
			e = Vector2(q.x / 0.40, (q.y - 0.03) / 0.26)
			var top := clampf(-q.y * 2.5 + 0.3, 0.0, 1.0)
			c = _over(c, Color(0.80, 0.52, 0.22).lerp(Color(0.98, 0.80, 0.45), top), _cov((e.length() - 1.0) * 0.26, s))
			for k in 3:
				var cx := -0.17 + k * 0.17
				var d := absf((q.x - cx) + (q.y + 0.02) * 0.6) - 0.018
				d = maxf(d, absf(q.y + 0.02) - 0.13)
				c = _over(c, Color(0.55, 0.30, 0.10), _cov(d, s))
		&"wood":
			# log seen end-on with bark and rings, plus a second log behind
			var o2 := q - Vector2(0.14, -0.13)
			c = _over(c, Color(0.25, 0.15, 0.07), _cov(o2.length() - 0.27, s))
			c = _over(c, Color(0.62, 0.43, 0.22), _cov(o2.length() - 0.22, s))
			var o := q - Vector2(-0.1, 0.1)
			var r := o.length()
			c = _over(c, Color(0.22, 0.13, 0.06), _cov(r - 0.33, s))
			c = _over(c, Color(0.80, 0.60, 0.34), _cov(r - 0.27, s))
			for k in 3:
				c = _over(c, Color(0.55, 0.36, 0.17), _cov(absf(r - 0.07 - k * 0.07) - 0.012, s))
		&"stone":
			var pts := [Vector2(-0.36, 0.22), Vector2(-0.30, -0.12), Vector2(-0.05, -0.32), Vector2(0.28, -0.22),
				Vector2(0.38, 0.12), Vector2(0.18, 0.32), Vector2(-0.2, 0.34)]
			var sd := _poly_sd(q, pts)
			c = _over(c, Color(0.18, 0.18, 0.19), _cov(sd - 0.03, s))
			c = _over(c, Color(0.62, 0.62, 0.60), _cov(sd, s))
			var facet := _poly_sd(q, [Vector2(-0.30, -0.12), Vector2(-0.05, -0.32), Vector2(0.28, -0.22), Vector2(0.02, -0.04)])
			c = _over(c, Color(0.85, 0.85, 0.82), _cov(facet + 0.01, s))
			var facet2 := _poly_sd(q, [Vector2(0.02, -0.04), Vector2(0.28, -0.22), Vector2(0.38, 0.12), Vector2(0.18, 0.32)])
			c = _over(c, Color(0.45, 0.45, 0.45), _cov(facet2 + 0.01, s))
		&"pop":
			var hd := (q - Vector2(0, -0.2)).length() - 0.14
			var body := Vector2(q.x / 0.30, (q.y - 0.3) / 0.28)
			var bd := (body.length() - 1.0) * 0.28
			bd = maxf(bd, -(q.y - 0.05))
			var col := Color(0.92, 0.86, 0.72)
			c = _over(c, Color(0, 0, 0, 0.8), _cov(minf(hd, bd) - 0.03, s))
			c = _over(c, col, _cov(minf(hd, bd), s))
		&"crest_crusader", &"crest_sultanate":
			var crus := kind == &"crest_crusader"
			var sd := _shield_sd(q)
			var field := Color(0.94, 0.91, 0.84) if crus else Color(0.07, 0.12, 0.32)
			var trim := Color(0.78, 0.62, 0.30)
			c = _over(c, Color(0, 0, 0, 0.6), _cov(_shield_sd(q - Vector2(0.0, 0.015)) - 0.03, s))
			c = _over(c, trim.darkened(0.3), _cov(sd - 0.004, s))
			c = _over(c, trim, _cov(sd + 0.012, s))
			var shade := clampf(0.5 + q.x * 0.6 - q.y * 0.3, 0.0, 1.0)
			c = _over(c, field.darkened(0.25 - shade * 0.25), _cov(sd + 0.035, s))
			if crus:
				var cr := minf(maxf(absf(q.x) - 0.06, absf(q.y + 0.02) - 0.30), maxf(absf(q.x) - 0.25, absf(q.y + 0.08) - 0.06))
				cr = maxf(cr, sd + 0.05)
				c = _over(c, Color(0.70, 0.08, 0.10), _cov(cr, s))
			else:
				var st := q - Vector2(0.0, -0.02)
				var sq1 := maxf(absf(st.x), absf(st.y)) - 0.15
				var sq2 := (absf(st.x) + absf(st.y)) * 0.7071 - 0.15
				c = _over(c, Color(0.88, 0.72, 0.32), _cov(minf(sq1, sq2), s))
	return c


static func _shield_sd(q: Vector2) -> float:
	## heater shield, uv space centred, ~0.8 tall
	var top := -0.36
	var w := 0.34
	if q.y < 0.02:
		return maxf(absf(q.x) - w, top - q.y)
	# lower half: circle arcs meeting at the point
	var c1 := Vector2(-0.30, 0.02)
	var c2 := Vector2(0.30, 0.02)
	var r := 0.64
	var d1 := (q - c1).length() - r
	var d2 := (q - c2).length() - r
	return maxf(maxf(d1, d2), absf(q.x) - w)


static func _poly_sd(p: Vector2, v: Array) -> float:
	var v0: Vector2 = v[0]
	var d := (p - v0).length_squared()
	var sgn := 1.0
	var n := v.size()
	var j := n - 1
	for i in n:
		var e: Vector2 = v[j] - v[i]
		var w: Vector2 = p - v[i]
		var b: Vector2 = w - e * clampf(w.dot(e) / e.dot(e), 0.0, 1.0)
		d = minf(d, b.length_squared())
		var c1: bool = p.y >= v[i].y
		var c2: bool = p.y < v[j].y
		var c3: bool = e.x * w.y > e.y * w.x
		if (c1 and c2 and c3) or (not c1 and not c2 and not c3):
			sgn = -sgn
		j = i
	return sgn * sqrt(d)


static func _gen_check(on: bool) -> Texture2D:
	var key := "check:%s:%s" % [on, culture]
	if _tex.has(key):
		return _tex[key]
	var n := 26
	var img := Image.create(n, n, false, Image.FORMAT_RGBA8)
	for y in n:
		for x in n:
			var d := mini(mini(x, y), mini(n - 1 - x, n - 1 - y))
			var c := Color(INK, 0.95)
			if d <= 1:
				c = GOLD if d == 1 else INK
			elif on:
				var q := Vector2(x, y) / n - Vector2(0.5, 0.5)
				if maxf(absf(q.x), absf(q.y)) < 0.22:
					c = GOLD_BRIGHT.lerp(GOLD, (q.x + q.y + 0.4))
			img.set_pixel(x, y, c)
	var t := ImageTexture.create_from_image(img)
	_tex[key] = t
	return t


static func _gen_toggle(on: bool) -> Texture2D:
	var key := "toggle:%s:%s" % [on, culture]
	if _tex.has(key):
		return _tex[key]
	var w := 46
	var h := 24
	var img := Image.create(w, h, false, Image.FORMAT_RGBA8)
	for y in h:
		for x in w:
			var p := Vector2(x + 0.5, y + 0.5)
			var cx := clampf(p.x, 12.0, w - 12.0)
			var dd := p.distance_to(Vector2(cx, h * 0.5)) - 10.5
			var c := Color(0, 0, 0, 0)
			c = _over(c, GOLD_DIM, clampf(0.5 - (dd - 1.2), 0, 1))
			c = _over(c, (ACCENT.darkened(0.25) if culture != &"" else Color(0.30, 0.22, 0.10)) if on else Color(INK, 1.0), clampf(0.5 - dd, 0, 1))
			var kc := Vector2(w - 12.0 if on else 12.0, h * 0.5)
			var kd := p.distance_to(kc) - 8.0
			c = _over(c, GOLD_BRIGHT if on else Color(0.55, 0.50, 0.42), clampf(0.5 - kd, 0, 1))
			img.set_pixel(x, y, c)
	var t := ImageTexture.create_from_image(img)
	_tex[key] = t
	return t


static func _gen_knob(hi: bool) -> Texture2D:
	var key := "knob:%s:%s" % [hi, culture]
	if _tex.has(key):
		return _tex[key]
	var n := 22
	var img := Image.create(n, n, false, Image.FORMAT_RGBA8)
	var cen := Vector2(n, n) * 0.5
	for y in n:
		for x in n:
			var p := Vector2(x + 0.5, y + 0.5)
			var d := p.distance_to(cen)
			var c := Color(0, 0, 0, 0)
			c = _over(c, INK, clampf(0.5 - (d - 9.5), 0, 1))
			var sh := clampf(1.0 - (p - cen + Vector2(3, 3)).length() / 10.0, 0, 1)
			c = _over(c, (GOLD_BRIGHT if hi else GOLD).lerp(Color(1, 0.96, 0.8), sh * 0.6), clampf(0.5 - (d - 8.0), 0, 1))
			img.set_pixel(x, y, c)
	var t := ImageTexture.create_from_image(img)
	_tex[key] = t
	return t


static func _gen_arrow() -> Texture2D:
	var akey := "arrow:" + String(culture)
	if _tex.has(akey):
		return _tex[akey]
	var n := 16
	var img := Image.create(n, n, false, Image.FORMAT_RGBA8)
	for y in n:
		for x in n:
			var q := Vector2(x + 0.5, y + 0.5) / n - Vector2(0.5, 0.42)
			var sd := _poly_sd(q, [Vector2(-0.32, -0.12), Vector2(0.32, -0.12), Vector2(0.0, 0.22)])
			img.set_pixel(x, y, Color(GOLD, clampf(0.5 - sd * n, 0, 1)))
	var t := ImageTexture.create_from_image(img)
	_tex[akey] = t
	return t


## Soft radial glow / ring textures used by markers and highlights.
static func ring_tex(n := 64, inner := 0.36, outer := 0.47) -> Texture2D:
	var key := "ring:%d:%.2f:%.2f" % [n, inner, outer]
	if _tex.has(key):
		return _tex[key]
	var img := Image.create(n, n, true, Image.FORMAT_RGBA8)
	for y in n:
		for x in n:
			var r := Vector2(x + 0.5, y + 0.5).distance_to(Vector2(n, n) * 0.5) / n
			var a := clampf((r - inner) * n * 0.5, 0, 1) * clampf((outer - r) * n * 0.5, 0, 1)
			a = maxf(a, clampf(1.0 - r / inner, 0.0, 1.0) * 0.18 * float(r < inner))
			img.set_pixel(x, y, Color(1, 1, 1, a))
	img.generate_mipmaps()
	var t := ImageTexture.create_from_image(img)
	_tex[key] = t
	return t
