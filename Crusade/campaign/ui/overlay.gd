extends Control
## Screen-space map overlay drawn over the 3D campaign map: Bannerlord-style nameplates for
## settlements and warbands, the player's route (dotted) with its destination flag, the hover
## path preview with an ETA, and a ring around whatever the mouse is over.
## Projects map km -> world (map.map_to_world) -> screen (camera.unproject_position) every frame.

const Style = preload("res://ui/style.gd")
const Kit = preload("res://campaign/ui/kit.gd")

var ui                                  ## campaign_ui.gd
var show_plates := true
var preview := PackedVector2Array()     ## hover route preview (map km), set by campaign_ui
var preview_text := ""
var preview_at := Vector2.ZERO          ## screen position for the ETA label
var _font_title: Font
var _font_body: Font
var _font_sym: Font
var _ppk := 1.0                         ## screen pixels per map km near the screen centre
var _taken: Array[Rect2] = []           ## plate rects drawn this frame (declutter)


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	_font_title = Style.font(&"roman_bold")
	_font_body = Style.font(&"body_bold")
	_font_sym = Style.font(&"symbols")


func _process(_dt: float) -> void:
	queue_redraw()


func _cam() -> Camera3D:
	if Game.cmap == null:
		return null
	return Game.cmap.camera()


## Screen position of a map point, or Vector2.INF when behind the camera.
func to_screen(p: Vector2, lift := 0.0) -> Vector2:
	var cam := _cam()
	if cam == null or Game.cmap == null:
		return Vector2.INF
	var w: Vector3 = Game.cmap.map_to_world(p) + Vector3(0, lift, 0)
	if cam.is_position_behind(w):
		return Vector2.INF
	return cam.unproject_position(w)


func _on_screen(sp: Vector2, margin := 80.0) -> bool:
	if sp == Vector2.INF:
		return false
	var r := get_rect().grow(margin)
	return r.has_point(sp)


func _draw() -> void:
	if ui == null or ui.state == null or _cam() == null:
		return
	var st: CampaignState = ui.state
	var me := st.player_party()
	_measure_scale(st, me)
	_taken.clear()
	_draw_routes(st, me)
	if show_plates:
		_draw_battles(st)
		_draw_settlements(st)
		_draw_parties(st, me)
	_draw_hover(st)


## Battles between AI warbands still being fought on the map (state.user.battles): crossed
## swords with the men engaged, pulsing; ride close to be offered a place in the line.
func _draw_battles(st: CampaignState) -> void:
	var bl: Variant = st.user.get("battles", [])
	if not bl is Array:
		return
	var pulse := 0.75 + 0.25 * sin(Time.get_ticks_msec() * 0.006)
	for b: Variant in bl:
		if not b is Dictionary:
			continue
		var bp: Variant = (b as Dictionary).get("pos", null)
		if not bp is Vector2:
			continue
		var sp := to_screen(bp)
		if sp == Vector2.INF:
			continue
		var men := 0
		for side: String in ["attackers", "defenders"]:
			for pid: Variant in (b as Dictionary).get(side, []):
				var p := st.party(int(pid))
				if p:
					men += p.size()
		var r := Rect2(sp - Vector2(17, 17), Vector2(34, 34))
		_claim(r, true)
		draw_circle(sp, 17.0, Color(Style.INK, 0.82))
		draw_arc(sp, 17.0, 0.0, TAU, 32, Color(Style.BAD, pulse), 2.0, true)
		var g := "⚔"
		var gs := _font_sym.get_string_size(g, HORIZONTAL_ALIGNMENT_LEFT, -1, 22)
		draw_string(_font_sym, sp + Vector2(-gs.x * 0.5, 8), g, HORIZONTAL_ALIGNMENT_LEFT, -1, 22, Color(1.0, 0.82, 0.7))
		if men > 0:
			var t := "%d men" % men
			var ts := _font_body.get_string_size(t, HORIZONTAL_ALIGNMENT_LEFT, -1, 14)
			var tp := sp + Vector2(-ts.x * 0.5, 34)
			draw_string_outline(_font_body, tp, t, HORIZONTAL_ALIGNMENT_LEFT, -1, 14, 3, Color(0, 0, 0, 0.8))
			draw_string(_font_body, tp, t, HORIZONTAL_ALIGNMENT_LEFT, -1, 14, Style.TEXT)


func _measure_scale(st: CampaignState, me: Party) -> void:
	var c: Vector2 = me.pos if me else Vector2.ZERO
	if me == null and not st.settlements.is_empty():
		c = st.settlements[0].pos
	var a := to_screen(c)
	var b := to_screen(c + Vector2(10.0, 0.0))
	if a != Vector2.INF and b != Vector2.INF:
		_ppk = maxf(0.01, a.distance_to(b) / 10.0)


# =============================================================================
# Routes
# =============================================================================
func _draw_routes(st: CampaignState, me: Party) -> void:
	if me == null:
		return
	# the player's current route
	if me.state == &"move" or me.state == &"follow":
		var pts := Kit.route_points(me)
		var tgt_party: Party = null
		if me.target.get("kind", &"") == &"party":
			tgt_party = st.party(int(me.target.get("id", -1)))
			if tgt_party:
				pts = PackedVector2Array([me.pos, tgt_party.pos])
		var hostile := tgt_party != null and Kit.is_hostile(st, tgt_party.faction)
		var col := Style.BAD if hostile else Style.GOLD_BRIGHT
		_dotted(pts, Color(col, 0.95), 3.0)
		if pts.size() >= 2:
			var end := to_screen(pts[pts.size() - 1])
			if end != Vector2.INF:
				_flag(end, col)
	# hover preview
	if preview.size() >= 2:
		_dotted(preview, Color(Style.TEXT, 0.55), 2.0)
		if preview_text != "":
			var sz := _font_body.get_string_size(preview_text, HORIZONTAL_ALIGNMENT_LEFT, -1, 16)
			var at := preview_at + Vector2(18, 30)
			var vr := get_viewport_rect().size
			at.x = clampf(at.x, 10.0, vr.x - sz.x - 16.0)       # keep the ETA on screen
			at.y = clampf(at.y, sz.y + 6.0, vr.y - 10.0)
			draw_rect(Rect2(at - Vector2(6, sz.y - 2), sz + Vector2(12, 6)), Color(Style.INK, 0.78))
			draw_string(_font_body, at, preview_text, HORIZONTAL_ALIGNMENT_LEFT, -1, 16, Style.TEXT)


func _dotted(pts: PackedVector2Array, col: Color, w: float) -> void:
	var prev := Vector2.INF
	for p in pts:
		var s := to_screen(p)
		if s != Vector2.INF and prev != Vector2.INF:
			draw_dashed_line(prev, s, Color(0, 0, 0, col.a * 0.55), w + 2.5, 9.0, true, true)
			draw_dashed_line(prev, s, col, w, 9.0, true, true)
		prev = s


func _flag(at: Vector2, col: Color) -> void:
	draw_circle(at, 6.0, Color(0, 0, 0, 0.5))
	draw_circle(at, 4.0, col)
	draw_line(at, at + Vector2(0, -26), Color(0.1, 0.08, 0.06), 2.0, true)
	var pole := at + Vector2(1, -26)
	draw_colored_polygon(PackedVector2Array([pole, pole + Vector2(16, 5), pole + Vector2(0, 10)]), col)


# =============================================================================
# Nameplates
# =============================================================================
## Reserve a screen rect for a plate; false when it would overlap one already drawn.
func _claim(r: Rect2, force := false) -> bool:
	if not force:
		for t in _taken:
			if t.intersects(r):
				return false
	_taken.append(r.grow(2.0))
	return true


func _draw_settlements(st: CampaignState) -> void:
	var show_villages := _ppk > 1.1
	# cities first, then castles, then villages: the bigger place wins a crowded spot
	var order := st.settlements.duplicate()
	order.sort_custom(func(a: Settlement, b: Settlement) -> bool:
		return _rank(a) > _rank(b))
	for s: Settlement in order:
		if not s.visible:
			continue
		if not s.is_fief() and not show_villages and s.id != ui.hover_settlement():
			continue
		var sp := to_screen(s.pos)
		if not _on_screen(sp):
			continue
		var rel := Kit.relation(st, s.faction, s.owner)
		if s.is_fief():
			_fief_plate(st, s, sp + Vector2(0, -clampf(14.0 * _ppk, 18.0, 46.0)), rel)
		else:
			_village_plate(st, s, sp + Vector2(0, -clampf(8.0 * _ppk, 12.0, 30.0)), rel)


func _rank(s: Settlement) -> int:
	var r := 0
	if s.kind == &"city":
		r = 3
	elif s.kind == &"castle":
		r = 2
	if s.owner >= 0 and ui.state and s.owner == ui.state.player_lord:
		r += 4
	if s.id == ui.hover_settlement():
		r += 10
	return r


func _fief_plate(st: CampaignState, s: Settlement, at: Vector2, rel: StringName) -> void:
	var size := 19 if s.kind == &"city" else 17
	var name_w := _font_title.get_string_size(s.name, HORIZONTAL_ALIGNMENT_LEFT, -1, size).x
	var crest := 22.0
	var w := name_w + crest + 22.0
	var h := 28.0 if s.kind == &"city" else 26.0
	var r := Rect2(at - Vector2(w * 0.5, h), Vector2(w, h))
	if not _claim(r, s.id == ui.hover_settlement()):
		# crowded: try just above, else show only a marker
		r.position.y -= h + 4.0
		if not _claim(r):
			draw_circle(at + Vector2(0, 4), 4.0, Kit.faction_color(st, s.faction))
			return
	var fc := Kit.faction_color(st, s.faction)
	draw_rect(Rect2(r.position + Vector2(2, 3), r.size), Color(0, 0, 0, 0.35))
	draw_rect(r, Color(Style.INK, 0.80))
	draw_rect(Rect2(r.position, Vector2(4, r.size.y)), fc)
	var bc := Kit.relation_color(rel)
	draw_rect(r, Color(bc, 0.9 if rel == &"self" else 0.55), false, 1.5 if rel == &"self" else 1.0)
	var tex := Kit.crest_of(st, s.faction)
	if tex:
		draw_texture_rect(tex, Rect2(r.position + Vector2(8, (h - crest) * 0.5), Vector2(crest, crest)), false)
	var tp := Vector2(r.position.x + crest + 13, r.end.y - (h - size * 0.72) * 0.5 - 1)
	draw_string_outline(_font_title, tp, s.name, HORIZONTAL_ALIGNMENT_LEFT, -1, size, 3, Color(0, 0, 0, 0.6))
	draw_string(_font_title, tp, s.name, HORIZONTAL_ALIGNMENT_LEFT, -1, size, Style.GOLD_BRIGHT if rel == &"self" else Style.TEXT)
	# status marks under the plate: siege, walls
	var marks := ""
	if not s.siege.is_empty():
		marks += "⚔ under siege  "
	if marks != "":
		var mp := Vector2(at.x - _font_body.get_string_size(marks, HORIZONTAL_ALIGNMENT_LEFT, -1, 14).x * 0.5, r.end.y + 15)
		draw_string_outline(_font_sym, mp, marks, HORIZONTAL_ALIGNMENT_LEFT, -1, 14, 3, Color(0, 0, 0, 0.8))
		draw_string(_font_sym, mp, marks, HORIZONTAL_ALIGNMENT_LEFT, -1, 14, Style.BAD)
	# kind glyph stem down to the place
	draw_line(Vector2(at.x, r.end.y), Vector2(at.x, r.end.y + 6), Color(bc, 0.6), 1.5)


func _village_plate(st: CampaignState, s: Settlement, at: Vector2, rel: StringName) -> void:
	var size := 15
	var raided := s.raided_until > st.day
	var txt := s.name
	var tw := _font_body.get_string_size(txt, HORIZONTAL_ALIGNMENT_LEFT, -1, size).x
	var p := Vector2(at.x - tw * 0.5, at.y)
	if not _claim(Rect2(p - Vector2(2, size), Vector2(tw + 4, size + 4)), s.id == ui.hover_settlement()):
		draw_circle(Vector2(at.x, at.y + 6), 2.5, Kit.faction_color(st, s.faction))
		return
	draw_string_outline(_font_body, p, txt, HORIZONTAL_ALIGNMENT_LEFT, -1, size, 3, Color(0, 0, 0, 0.8))
	var col := Kit.relation_color(rel).lerp(Style.TEXT, 0.55)
	draw_string(_font_body, p, txt, HORIZONTAL_ALIGNMENT_LEFT, -1, size, Color(col, 0.95))
	draw_circle(Vector2(at.x, at.y + 6), 2.5, Kit.faction_color(st, s.faction))
	if raided:
		draw_string(_font_sym, p + Vector2(tw + 4, 0), "♨", HORIZONTAL_ALIGNMENT_LEFT, -1, size, Style.WARN)


func _draw_parties(st: CampaignState, me: Party) -> void:
	if _ppk < 0.35:
		return
	var show_names := _ppk > 1.6
	for p in st.parties:
		if not p.visible or p.state == &"in_settlement" or p.size() <= 0:
			continue
		var sp := to_screen(p.pos)
		if not _on_screen(sp, 20.0):
			continue
		var rel := Kit.relation(st, p.faction, p.leader)
		if p == me:
			rel = &"self"
		var at := sp + Vector2(0, -clampf(6.0 * _ppk, 14.0, 34.0))
		var n := str(p.size())
		var tw := _font_body.get_string_size(n, HORIZONTAL_ALIGNMENT_LEFT, -1, 15).x
		var r := Rect2(at - Vector2(tw * 0.5 + 9, 17), Vector2(tw + 18, 19))
		if not _claim(r, p == me or p.id == ui.hover_party()):
			r.position.x += r.size.x * 0.5 + 4.0
			if not _claim(r):
				continue
		var col := Kit.relation_color(rel)
		draw_rect(r, Color(Style.INK, 0.82))
		draw_rect(Rect2(r.position, Vector2(r.size.x, 3)), col)
		draw_rect(r, Color(col, 0.7), false, 1.0)
		draw_string(_font_body, Vector2(r.position.x + 9, r.end.y - 3), n, HORIZONTAL_ALIGNMENT_LEFT, -1, 15, Style.TEXT)
		if (show_names or p == me or p.id == ui.hover_party()) and p.leader >= 0:
			var l := st.lord(p.leader)
			var nm := l.name if l else Kit.party_label(st, p)
			var nw := _font_body.get_string_size(nm, HORIZONTAL_ALIGNMENT_LEFT, -1, 14).x
			var np := Vector2(at.x - nw * 0.5, r.position.y - 4)
			draw_string_outline(_font_body, np, nm, HORIZONTAL_ALIGNMENT_LEFT, -1, 14, 4, Color(0, 0, 0, 0.75))
			draw_string(_font_body, np, nm, HORIZONTAL_ALIGNMENT_LEFT, -1, 14, col.lerp(Style.TEXT, 0.4))


func _draw_hover(st: CampaignState) -> void:
	var hs: int = ui.hover_settlement()
	var hp: int = ui.hover_party()
	var pos := Vector2.INF
	var rad := 0.0
	var col := Style.GOLD_BRIGHT
	if hp >= 0:
		var p := st.party(hp)
		if p:
			pos = p.pos
			rad = clampf(3.0 * _ppk, 12.0, 30.0)
			col = Kit.relation_color(Kit.relation(st, p.faction, p.leader))
	elif hs >= 0:
		var s := st.settlement(hs)
		if s:
			pos = s.pos
			rad = clampf((6.0 if s.is_fief() else 3.5) * _ppk, 16.0, 60.0)
			col = Kit.relation_color(Kit.relation(st, s.faction, s.owner))
	if pos == Vector2.INF:
		return
	var sp := to_screen(pos)
	if sp == Vector2.INF:
		return
	var t := float(Time.get_ticks_msec()) / 1000.0
	var pulse := 0.75 + 0.25 * sin(t * 5.0)
	draw_arc(sp, rad + 2.0, 0.0, TAU, 48, Color(0, 0, 0, 0.45), 4.0, true)
	draw_arc(sp, rad, 0.0, TAU, 48, Color(col, pulse), 2.0, true)
