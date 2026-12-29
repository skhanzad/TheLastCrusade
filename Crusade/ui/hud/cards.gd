extends Control
## Total War style regiment cards along the bottom: one custom-drawn card per player
## regiment (portrait, role glyph, men alive/initial, health, morale, ammo, fatigue,
## state badges: routing / engaged / running / guard / control group). Cards update at
## ~10 Hz (health averaged in a staggered pass). Click selects (Shift adds, Ctrl toggles),
## double-click follows the regiment with the camera, B embodies. A regiment hovered in
## the world lights its card.

const UiProf = preload("res://ui/ui_prof.gd")
const Style = preload("res://ui/style.gd")

const CARD := Vector2(76, 108)
const GAP := 5.0
const ROLE_ORDER := {&"hero": 0, &"infantry": 1, &"ranged": 2, &"cavalry": 3, &"siege": 4, &"support": 5}

var hud: Node
var dirty := true
var _cards: Array = []          ## Card nodes
var _width := 900.0
var _t := 0.0
var _hp_i := 0
var _compact := false
var _arches := {}               ## "w|h|culture" -> [left corner poly, right corner poly, outline]


class Card extends Control:
	var strip: Node
	var r: Regiment
	var tex: Texture2D
	var glyph := ""
	var men := 0
	var hp := 1.0
	var morale := 1.0
	var ammo := -1.0
	var fatigue := 0.0
	var hovered := false
	var compact := false

	func _ready() -> void:
		mouse_filter = Control.MOUSE_FILTER_STOP
		mouse_entered.connect(func() -> void:
			hovered = true
			queue_redraw())
		mouse_exited.connect(func() -> void:
			hovered = false
			queue_redraw())

	func _get_tooltip(_at: Vector2) -> String:
		if r == null:
			return ""
		var d := r.def()
		var lines := ["%s" % r.name, "%s · %d/%d men · %d kills" % [String(d.get("role", "")).capitalize(), r.alive_count(), r.initial_size, r.kills]]
		lines.append("Morale %d%%  ·  Fatigue %d%%" % [int(r.morale * 100.0), int(r.fatigue * 100.0)])
		if d.has("desc"):
			lines.append(d.desc)
		lines.append("Click: select  ·  Double-click: follow with the camera  ·  B: take the field")
		lines.append("Double-click one of his men on the field to fight as him")
		return "\n".join(lines)

	func _gui_input(e: InputEvent) -> void:
		if e is InputEventMouseButton and e.pressed:
			var mb := e as InputEventMouseButton
			var cmd: Node = strip.hud.cmd
			if mb.button_index == MOUSE_BUTTON_LEFT:
				if mb.double_click:
					cmd.follow_regiment(r)
				elif mb.ctrl_pressed and r in cmd.selected:
					cmd.deselect(r)
				else:
					cmd.set_selection([r], [], null, mb.shift_pressed or mb.ctrl_pressed)
				Game.audio.play_ui(&"ui_select")
				accept_event()
			elif mb.button_index == MOUSE_BUTTON_RIGHT:
				cmd.focus_regiment(r)
				accept_event()

	func _draw() -> void:
		if r == null:
			return
		var sz := size
		var f := Game.faction(r.faction)
		var fc := f.color if f else Color.GRAY
		var sel := r.selected
		var lift := -5.0 if sel else 0.0
		var rect := Rect2(Vector2(0, lift + 5.0), sz - Vector2(0, 5.0))
		# body
		var body := Color(0.075, 0.055, 0.04, 0.96) if Style.culture == &"" else Color(Style.PANEL, 0.97)
		draw_rect(rect.grow(1.0), Color(0, 0, 0, 0.6))
		draw_rect(rect, body)
		# portrait backdrop: faction tint gradient
		var pr := Rect2(rect.position + Vector2(3, 3), Vector2(rect.size.x - 6, rect.size.y * 0.58))
		draw_rect(pr, fc.darkened(0.55))
		draw_rect(Rect2(pr.position, Vector2(pr.size.x, pr.size.y * 0.5)), Color(fc.lightened(0.2), 0.18))
		if tex:
			draw_texture_rect(tex, pr, false)
		else:
			var gf := Style.font(&"symbols")
			var gs := 34 if not compact else 26
			draw_string(gf, pr.position + Vector2(0, pr.size.y * 0.5 + gs * 0.36), glyph, HORIZONTAL_ALIGNMENT_CENTER, pr.size.x, gs, Color(Style.PARCHMENT, 0.85))
		# arch head over the portrait: Gothic lancet (Latin) / Fatimid-Ayyubid keel arch (Islamic)
		if Style.culture != &"":
			var arch: Array = strip.arch_for(pr)
			draw_colored_polygon(arch[0], body)
			draw_colored_polygon(arch[1], body)
			draw_polyline(arch[2], Color(Style.GOLD, 0.85), 1.2, true)
		# faction band
		draw_rect(Rect2(rect.position, Vector2(rect.size.x, 3)), fc.lightened(0.15))
		# role glyph chip
		var sf := Style.font(&"symbols")
		draw_circle(rect.position + Vector2(12, 14), 9.0, Color(0, 0, 0, 0.65))
		draw_string(sf, rect.position + Vector2(3, 19), glyph, HORIZONTAL_ALIGNMENT_CENTER, 18, 13, Style.GOLD_BRIGHT)
		# control group number
		var g: int = r.user.get("ui.group", -1)
		if g >= 0:
			var bf := Style.font(&"body_bold")
			draw_rect(Rect2(rect.end.x - 17, rect.position.y + 4, 14, 16), Color(0, 0, 0, 0.7))
			draw_string(bf, Vector2(rect.end.x - 17, rect.position.y + 17), str(g), HORIZONTAL_ALIGNMENT_CENTER, 14, 14, Style.GOLD_BRIGHT)
		# state badges along the portrait bottom
		var bx := rect.position.x + 4.0
		var by := pr.end.y - 4.0
		if r.engaged:
			bx = _badge(sf, bx, by, "⚔", Style.BAD)
		if r.run or r.user.get("ui.run", false):
			bx = _badge(sf, bx, by, "»", Style.GOLD_BRIGHT)
		if r.stance == Regiment.Stance.HOLD_GROUND:
			bx = _badge(sf, bx, by, "⛨", Style.PARCHMENT)
		if r.loose:
			bx = _badge(sf, bx, by, "❖", Style.PARCHMENT)
		if ammo >= 0.0 and not r.fire_at_will:
			bx = _badge(sf, bx, by, "✖", Style.WARN)
		if r.fire_arrows and r.fire_ammo > 0:
			bx = _badge(sf, bx, by, "☄", Color(1.0, 0.55, 0.2))
		var fm: StringName = r.user.get("ui.formation", &"")
		if fm == &"wedge":
			bx = _badge(sf, bx, by, "▲", Style.PARCHMENT)
		# men count
		var nf := Style.font(&"body_bold")
		var ty := pr.end.y + 17.0
		var men_s := str(men)
		draw_string_outline(nf, Vector2(rect.position.x + 5, ty), men_s, HORIZONTAL_ALIGNMENT_LEFT, -1, 17, 3, Color(0, 0, 0, 0.8))
		draw_string(nf, Vector2(rect.position.x + 5, ty), men_s, HORIZONTAL_ALIGNMENT_LEFT, -1, 17, Style.TEXT)
		var tw := nf.get_string_size(men_s, HORIZONTAL_ALIGNMENT_LEFT, -1, 17).x
		draw_string(Style.font(&"body"), Vector2(rect.position.x + 6 + tw, ty), "/%d" % r.initial_size, HORIZONTAL_ALIGNMENT_LEFT, -1, 13, Style.TEXT_DIM)
		# bars: health, morale, ammo/fatigue
		var bw := rect.size.x - 8.0
		var yb := ty + 5.0
		_bar(Vector2(rect.position.x + 4, yb), bw, hp, Style.BAD.lerp(Style.GOOD, clampf(hp * 1.3 - 0.2, 0, 1)))
		_bar(Vector2(rect.position.x + 4, yb + 6), bw, clampf(morale, 0.0, 1.0), Color(0.95, 0.80, 0.35) if morale > 0.35 else Style.WARN)
		if ammo >= 0.0:
			_bar(Vector2(rect.position.x + 4, yb + 12), bw, ammo, Color(0.75, 0.80, 0.88))
		else:
			_bar(Vector2(rect.position.x + 4, yb + 12), bw, 1.0 - fatigue, Color(0.55, 0.65, 0.75))
		# routing overlay
		if r.routing:
			var blink := fmod(Game.time * 2.5, 1.0) < 0.55
			draw_rect(rect, Color(1, 1, 1, 0.16 if blink else 0.06))
			draw_string(sf, Vector2(rect.position.x, pr.position.y + pr.size.y * 0.5 + 12), "⚑", HORIZONTAL_ALIGNMENT_CENTER, rect.size.x, 30, Color(1, 1, 1, 0.9 if blink else 0.5))
		# border
		var world_hover: bool = strip.hud.cmd.hover_regiment == r
		if world_hover and not sel:
			draw_rect(rect, Color(1, 1, 1, 0.07))
		var bc := Style.GOLD_BRIGHT if sel else (Style.GOLD if (hovered or world_hover) else Color(Style.GOLD_DIM, 0.9))
		draw_rect(rect, bc, false, 2.0 if sel else 1.0)
		if sel:
			draw_rect(rect.grow(2.0), Color(Style.GOLD_BRIGHT, 0.35), false, 2.0)

	func _badge(f: Font, x: float, y: float, g: String, c: Color) -> float:
		draw_circle(Vector2(x + 8, y - 6), 8.0, Color(0, 0, 0, 0.7))
		draw_string(f, Vector2(x, y - 1), g, HORIZONTAL_ALIGNMENT_CENTER, 16, 12, c)
		return x + 17.0

	func _bar(p: Vector2, w: float, v: float, c: Color) -> void:
		draw_rect(Rect2(p, Vector2(w, 4)), Color(0, 0, 0, 0.8))
		draw_rect(Rect2(p, Vector2(w * clampf(v, 0.0, 1.0), 4)), c)
		draw_rect(Rect2(p, Vector2(w * clampf(v, 0.0, 1.0), 1)), Color(1, 1, 1, 0.25))


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	size = Vector2(_width, CARD.y)


## Corner masks and outline of the culture's arch over a portrait rect (cached per size).
func arch_for(pr: Rect2) -> Array:
	var key := "%d|%d|%s" % [int(pr.size.x), int(pr.size.y), Style.culture]
	var base: Array = _arches.get(key, [])
	if base.is_empty():
		var w := pr.size.x
		var a := w * 0.5
		var half := PackedVector2Array()  # left springing -> apex, relative to the portrait's top-left
		if Style.culture == &"sultanate":
			# keel arch: a quarter circle rising from the springing, then straight to the point
			var h := minf(a * 1.0, pr.size.y * 0.62)
			var sy := h
			var rr := a * 0.62
			for i in 7:
				var t := deg_to_rad(180.0 - i * 10.0)
				half.append(Vector2(rr + cos(t) * rr, sy - sin(t) * rr))
			half.append(Vector2(a, 0.0))
		else:
			# two-centred pointed (lancet) arch
			var h2 := maxf(a * 1.04, minf(a * 1.15, pr.size.y * 0.66))
			var r := (a * a + h2 * h2) / (2.0 * a)
			var cx := r
			var top := acos(clampf((a - cx) / r, -1.0, 1.0))
			for i in 9:
				var t := PI - (PI - top) * i / 8.0
				half.append(Vector2(cx + cos(t) * r, h2 - sin(t) * r))
		var left := PackedVector2Array([Vector2.ZERO])
		left.append_array(half)
		var right := PackedVector2Array([Vector2(w, 0)])
		var outline := PackedVector2Array()
		outline.append_array(half)
		for i in range(half.size() - 1, -1, -1):
			var p := half[i]
			right.append(Vector2(w - p.x, p.y))
			if i < half.size() - 1:
				outline.append(Vector2(w - p.x, p.y))
		base = [left, right, outline]
		_arches[key] = base
	var out: Array = []
	for poly: PackedVector2Array in base:
		var q := PackedVector2Array()
		q.resize(poly.size())
		for i in poly.size():
			q[i] = poly[i] + pr.position
		out.append(q)
	return out


func set_width(w: float) -> void:
	if absf(w - _width) > 0.5:
		_width = maxf(w, CARD.x + 8.0)
		_relayout()


func queue_update() -> void:
	_t = 0.0


func rebuild() -> void:
	dirty = false
	var regs: Array[Regiment] = hud.cmd.my_regiments()
	regs.sort_custom(func(a: Regiment, b: Regiment) -> bool:
		var ga: bool = a.def().get("general", false)
		var gb: bool = b.def().get("general", false)
		if ga != gb:
			return ga
		var oa: int = ROLE_ORDER.get(a.role(), 9)
		var ob: int = ROLE_ORDER.get(b.role(), 9)
		if oa != ob:
			return oa < ob
		if a.type != b.type:
			return String(a.type) < String(b.type)
		return a.id < b.id)
	# reuse nodes
	while _cards.size() < regs.size():
		var c := Card.new()
		c.strip = self
		add_child(c)
		_cards.append(c)
	while _cards.size() > regs.size():
		_cards.pop_back().queue_free()
	for i in regs.size():
		var c: Card = _cards[i]
		if c.r != regs[i]:
			c.r = regs[i]
			c.tex = null
			c.glyph = Style.role_glyph(regs[i].type)
		_refresh_card(c, true)
	_relayout()


func _relayout() -> void:
	var n := _cards.size()
	var cw := CARD.x
	var ch := CARD.y
	var per_row := maxi(1, int((_width + GAP) / (cw + GAP)))
	var rows := ceili(float(n) / per_row)
	_compact = false
	if rows > 2:
		# shrink cards to keep at most two rows
		var k := clampf(_width / (ceilf(n / 2.0) * (cw + GAP)), 0.62, 1.0)
		cw = floorf(CARD.x * k)
		ch = floorf(CARD.y * maxf(k, 0.8))
		_compact = true
		per_row = maxi(1, int((_width + GAP) / (cw + GAP)))
		rows = ceili(float(n) / per_row)
	var h := rows * (ch + GAP)
	size = Vector2(_width, maxf(h, CARD.y))
	for i in n:
		var c: Card = _cards[i]
		var row := i / per_row
		var col := i % per_row
		var in_row := mini(per_row, n - row * per_row)
		var x0 := (_width - in_row * (cw + GAP) + GAP) * 0.5
		c.position = Vector2(x0 + col * (cw + GAP), size.y - (rows - row) * (ch + GAP))
		c.size = Vector2(cw, ch)
		c.compact = _compact


func _process(delta: float) -> void:
	var t0 := Time.get_ticks_usec()
	_tick(delta)
	UiProf.add(&"cards", t0)


func _tick(delta: float) -> void:
	if hud == null or hud.cmd == null or not (Game.running or Game.winner >= 0):
		return
	if dirty:
		rebuild()
	_t -= delta
	if _t > 0.0:
		return
	_t = 0.1
	var n := _cards.size()
	if n == 0:
		return
	# health is the expensive part: refresh a third of the cards per tick
	var step := maxi(1, ceili(n / 3.0))
	for i in n:
		var c: Card = _cards[i]
		var full := (i >= _hp_i and i < _hp_i + step)
		_refresh_card(c, full)
	_hp_i = (_hp_i + step) % maxi(1, n)


func _refresh_card(c: Card, full: bool) -> void:
	var r := c.r
	if r == null:
		return
	if c.tex == null and hud.portraits:
		c.tex = hud.portraits.unit_tex(r.type)
	c.morale = r.morale
	c.fatigue = r.fatigue
	if full:
		var n := 0
		var hp := 0.0
		var ammo := 0
		var ammo_max := 0
		var ranged: bool = r.def().has("missile")
		for s in r.soldiers:
			if s.alive:
				n += 1
				hp += s.hp / maxf(1.0, s.max_hp)
				if ranged:
					ammo += s.ammo
		c.men = n
		c.hp = hp / maxf(1.0, n)
		if ranged:
			ammo_max = int(r.def().missile.get("ammo", 1)) * maxi(1, n)
			c.ammo = clampf(float(ammo) / maxf(1.0, ammo_max), 0.0, 1.0)
		else:
			c.ammo = -1.0
		if r.siege_engine:
			c.hp = r.siege_engine.hp / maxf(1.0, r.siege_engine.max_hp)
	c.queue_redraw()
