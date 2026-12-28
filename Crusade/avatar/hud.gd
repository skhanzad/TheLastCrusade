extends CanvasLayer
## Minimal embodied HUD: health / stamina, ammo, gait, attack-direction indicator, bow
## crosshair, compass with regiment markers, regiment order hint, kill feed, damage
## vignette, hit marker and the death prompt. All drawn in one Control (_draw).

const Weapons = preload("res://avatar/weapons.gd")
const Style = preload("res://ui/style.gd")
const OrnateBox = preload("res://ui/ornate_box.gd")

## Palette, set in _ready from the player's side (gold leaf and vermilion / brass and turquoise).
var GOLD := Color(0.86, 0.74, 0.48)
var GOLD_DIM := Color(0.86, 0.74, 0.48, 0.72)
var INK := Color(0.05, 0.04, 0.035, 0.62)
var ACCENT := Color(0.66, 0.12, 0.08)
const BLOOD := Color(0.72, 0.06, 0.05)
const STAM := Color(0.85, 0.7, 0.3)
const FRIEND := Color(0.55, 0.75, 1.0)
const FOE := Color(0.95, 0.22, 0.18)

var av: Node
var canvas: Control
var vignette: TextureRect
var font: Font
var font_caps: Font
var font_title: Font
var _culture: StringName = &""
var _compass_cache: Array = []
var _compass_t := 0.0
var _panel: StyleBox


func _ready() -> void:
	layer = 6
	canvas = Control.new()
	canvas.name = "AvatarHudCanvas"
	canvas.set_anchors_preset(Control.PRESET_FULL_RECT)
	canvas.mouse_filter = Control.MOUSE_FILTER_IGNORE
	canvas.draw.connect(_draw_all)
	add_child(canvas)
	_culture = Style.player_culture()
	var pal := Style.pal(_culture)
	GOLD = pal.gold
	GOLD_DIM = Color(pal.gold, 0.72)
	INK = Color(pal.ink, 0.62)
	ACCENT = pal.accent
	font = Style.font_for(&"body_bold", _culture)
	font_caps = Style.font_for(&"roman_bold", _culture)
	font_title = Style.font_for(&"title_bold", _culture)
	# soft dark backing so gold text stays readable over bright sand and sky: a thin gilt
	# rule with cross / star corner points (no texture, the action view stays clear)
	var b := OrnateBox.new()
	b.bg = Color(pal.ink, 0.55)
	b.border = Color(pal.gold, 0.34)
	b.border_width = 1.0
	b.inner = Color(pal.gold, 0.13)
	b.inner_inset = 3.0
	if _culture != &"":
		b.corner = OrnateBox.Orn.CROSS if _culture == &"crusader" else OrnateBox.Orn.STAR
		b.corner_color = Color(pal.gold, 0.75)
		b.corner_size = 3.0
		b.corner_inset = 3.0
	b.shadow = Color(0, 0, 0, 0.18)
	b.shadow_size = 5.0
	_panel = b
	# radial blood vignette (hit flash + low health pulse), drawn under the HUD
	var g := Gradient.new()
	g.offsets = PackedFloat32Array([0.0, 0.55, 0.82, 1.0])
	g.colors = PackedColorArray([Color(0.3, 0, 0, 0), Color(0.3, 0, 0, 0), Color(0.42, 0.01, 0.0, 0.55), Color(0.2, 0.0, 0.0, 0.92)])
	var tex := GradientTexture2D.new()
	tex.gradient = g
	tex.fill = GradientTexture2D.FILL_RADIAL
	tex.fill_from = Vector2(0.5, 0.5)
	tex.fill_to = Vector2(1.05, 0.5)
	tex.width = 256
	tex.height = 256
	vignette = TextureRect.new()
	vignette.texture = tex
	vignette.stretch_mode = TextureRect.STRETCH_SCALE
	vignette.set_anchors_preset(Control.PRESET_FULL_RECT)
	vignette.mouse_filter = Control.MOUSE_FILTER_IGNORE
	vignette.modulate = Color(1, 1, 1, 0)
	add_child(vignette)
	move_child(vignette, 0)


func tick(real_dt: float) -> void:
	_compass_t -= real_dt
	if av and av.soldier:
		var s: Soldier = av.soldier
		var low := clampf(1.0 - (s.hp / maxf(1.0, s.max_hp)) / 0.35, 0.0, 1.0)
		var pulse := low * (0.35 + 0.2 * sin(Time.get_ticks_msec() * 0.006))
		vignette.modulate.a = clampf(maxf(float(av.dmg_flash) * 0.85, pulse), 0.0, 1.0)
	if _compass_t <= 0.0:
		_compass_t = 0.15
		_rebuild_compass()
	canvas.queue_redraw()


func _rebuild_compass() -> void:
	_compass_cache.clear()
	if av == null or av.soldier == null or Game.sim == null:
		return
	var me: Soldier = av.soldier
	for r: Regiment in Game.sim.regiments:
		if r.alive_count() == 0:
			continue
		var d := r.center.distance_to(me.pos)
		if d > 700.0:
			continue
		_compass_cache.append({"pos": r.center, "dist": d, "foe": Game.enemies(r.faction, me.faction),
			"own": r == me.regiment, "routing": r.routing})


func _text(pos: Vector2, s: String, size: int, col: Color, align := HORIZONTAL_ALIGNMENT_LEFT, width := -1.0, f: Font = null) -> void:
	var ff := f if f else font
	canvas.draw_string_outline(ff, pos, s, align, width, size, 4, Color(0, 0, 0, 0.85 * col.a))
	canvas.draw_string(ff, pos, s, align, width, size, col)


func _box(r: Rect2) -> void:
	canvas.draw_style_box(_panel, r)


func _bar(r: Rect2, frac: float, col: Color, label: String) -> void:
	canvas.draw_rect(r.grow(2.0), INK)
	canvas.draw_rect(Rect2(r.position, Vector2(r.size.x * clampf(frac, 0.0, 1.0), r.size.y)), col)
	canvas.draw_rect(r.grow(2.0), GOLD_DIM, false, 1.0)
	if label != "":
		_text(r.position + Vector2(0, -6), label, 13, GOLD)


func _draw_all() -> void:
	if av == null or av.soldier == null:
		return
	var vs := canvas.size
	var s: Soldier = av.soldier
	var c := vs * 0.5
	if av.dead:
		_draw_death(vs)
		_draw_feed(vs)
		return
	_draw_compass(vs)
	_draw_status(vs, s)
	_draw_orders(vs, s)
	_draw_feed(vs)
	if av.ranged:
		_draw_crosshair(c)
	else:
		_draw_direction(c)
	if av.hit_marker_t > 0.0:
		var k: float = av.hit_marker_t / 0.35
		var col := (FOE if av.hit_marker_kill else Color(1, 1, 1)) * Color(1, 1, 1, k)
		var r := 9.0 + (1.0 - k) * 6.0
		for sgn in [Vector2(1, 1), Vector2(-1, 1), Vector2(1, -1), Vector2(-1, -1)]:
			canvas.draw_line(c + sgn * r * 0.5, c + sgn * r * 1.3, col, 2.0, true)
	if av.flash_msg_t > 0.0:
		_text(Vector2(0, vs.y * 0.62), av.flash_msg, 20, Color(GOLD, minf(1.0, av.flash_msg_t)), HORIZONTAL_ALIGNMENT_CENTER, vs.x)


func _draw_status(vs: Vector2, s: Soldier) -> void:
	var x := 36.0
	var y := vs.y - 118.0
	_box(Rect2(x - 14, y - 46, 372, (132.0 if s.is_mounted() else 108.0)))
	var d := s.def()
	var title := "%s" % d.get("name", String(s.type))
	if s.is_leader:
		title += "  (banner)"
	_text(Vector2(x, y - 22), title, 19, GOLD, HORIZONTAL_ALIGNMENT_LEFT, -1.0, font_caps)
	var sub := "%s  |  %s" % [String(s.model), av.weapon_label()]
	_text(Vector2(x, y - 2), sub, 13, GOLD_DIM)
	var frac := s.hp / maxf(1.0, s.max_hp)
	_bar(Rect2(x, y + 22, 300, 10), frac, BLOOD, "")
	_text(Vector2(x + 308, y + 32), "%d" % int(ceil(frac * float(s.user.get("test.max_hp", s.max_hp)))), 14, GOLD)
	_bar(Rect2(x, y + 46, 300, 6), s.stamina, STAM, "")
	if s.is_mounted():
		var g: int = av.gait
		var names := ["Back", "Halt", "Walk", "Trot", "Canter", "Gallop"]
		var gx := x
		var gy := y + 76
		for i in range(1, 6):
			var on := g + 1 >= i
			var col := GOLD if on else GOLD_DIM
			var pt := Vector2(gx + (i - 1) * 18, gy)
			canvas.draw_colored_polygon(PackedVector2Array([pt + Vector2(0, -6), pt + Vector2(6, 0), pt + Vector2(0, 6), pt + Vector2(-6, 0)]),
				col if on else Color(0, 0, 0, 0.4))
			canvas.draw_polyline(PackedVector2Array([pt + Vector2(0, -6), pt + Vector2(6, 0), pt + Vector2(0, 6), pt + Vector2(-6, 0), pt + Vector2(0, -6)]), GOLD_DIM, 1.0)
		_text(Vector2(gx + 100, gy + 5), "%s  %d km/h" % [names[clampi(g + 1, 0, 5)], int(absf(av.speed) * 3.6)], 14, GOLD)
		if av.couched:
			_text(Vector2(gx + 230, gy + 5), "LANCE COUCHED", 14, FOE)
	# ammo / weapon on the right
	if av.has_bow:
		var ax := vs.x - 220.0
		var ay := vs.y - 70.0
		_box(Rect2(ax - 14, ay - 46, 190, 92))
		_text(Vector2(ax, ay - 26), av.bow.get("name", "Bow"), 15, GOLD_DIM)
		_text(Vector2(ax, ay + 8), "%d" % s.ammo, 34, GOLD if s.ammo > 0 else FOE)
		_text(Vector2(ax + 64, ay + 4), "arrows", 14, GOLD_DIM)
		if av.can_switch_weapon():
			_text(Vector2(ax, ay + 30), "X: %s" % ("melee" if av.ranged else "bow"), 12, GOLD_DIM)


func _draw_orders(vs: Vector2, s: Soldier) -> void:
	if s.regiment == null:
		return
	var x := 36.0
	var y := vs.y * 0.42
	var r := s.regiment
	_box(Rect2(x - 14, y - 24, 250, 146))
	_text(Vector2(x, y), "%s  %d / %d" % [r.name, r.alive_count(), r.initial_size], 15, GOLD, HORIZONTAL_ALIGNMENT_LEFT, -1.0, font_caps)
	var items := [["1", "Follow me"], ["2", "Hold here"], ["3", "Charge"], ["4", "Form line"]]
	for i in items.size():
		var it: Array = items[i]
		var on: bool = av.last_order == it[1]
		var yy := y + 24 + i * 20
		canvas.draw_rect(Rect2(x, yy - 13, 16, 16), GOLD if on else INK)
		canvas.draw_rect(Rect2(x, yy - 13, 16, 16), GOLD_DIM, false, 1.0)
		_text(Vector2(x + 4, yy), it[0], 13, INK if on else GOLD)
		_text(Vector2(x + 24, yy), it[1], 14, GOLD if on else GOLD_DIM)
	_text(Vector2(x, y + 112), "Tab next man  |  B command view", 12, GOLD_DIM)


func _draw_compass(vs: Vector2) -> void:
	var w := 520.0
	var cx := vs.x * 0.5
	var y := 34.0
	canvas.draw_rect(Rect2(cx - w * 0.5, y - 14, w, 28), INK)
	# gilt rules top and bottom, a coloured hairline (vermilion / turquoise), lozenge end caps
	canvas.draw_line(Vector2(cx - w * 0.5, y - 14), Vector2(cx + w * 0.5, y - 14), Color(GOLD, 0.45), 1.0)
	canvas.draw_line(Vector2(cx - w * 0.5, y + 14), Vector2(cx + w * 0.5, y + 14), GOLD_DIM, 1.0)
	canvas.draw_line(Vector2(cx - w * 0.5, y + 16), Vector2(cx + w * 0.5, y + 16), Color(ACCENT, 0.7), 1.0)
	for sx in [-1.0, 1.0]:
		var e := Vector2(cx + sx * (w * 0.5 + 7.0), y)
		canvas.draw_colored_polygon(PackedVector2Array([e + Vector2(0, -6), e + Vector2(5, 0), e + Vector2(0, 6), e + Vector2(-5, 0)]), GOLD)
	var yaw: float = av.cam.yaw
	var fov := deg_to_rad(150.0)
	var px_per := w / fov
	# cardinal ticks: yaw 0 faces +Z ("S" on a north-up map where -Z is north)
	var marks := {"N": PI, "E": -PI * 0.5, "S": 0.0, "W": PI * 0.5}
	for k in 24:
		var a := k * TAU / 24.0
		var da := angle_difference(yaw, a)
		if absf(da) > fov * 0.5:
			continue
		var x := cx - da * px_per
		canvas.draw_line(Vector2(x, y + 8), Vector2(x, y + 13), GOLD_DIM, 1.0)
	for m in marks:
		var da := angle_difference(yaw, marks[m])
		if absf(da) > fov * 0.5:
			continue
		var x := cx - da * px_per
		_text(Vector2(x - 6, y + 5), m, 15, GOLD, HORIZONTAL_ALIGNMENT_LEFT, -1.0, font_caps)
	var me: Soldier = av.soldier
	for e: Dictionary in _compass_cache:
		var p: Vector3 = e.pos
		var a := atan2(p.x - me.pos.x, p.z - me.pos.z)
		var da := angle_difference(yaw, a)
		if absf(da) > fov * 0.5:
			continue
		var x := cx - da * px_per
		var size := clampf(7.0 - float(e.dist) / 120.0, 3.0, 7.0)
		var col: Color = FOE if e.foe else FRIEND
		if e.own:
			col = GOLD
		if e.routing:
			col = col.darkened(0.5)
		var pt := Vector2(x, y - 2)
		canvas.draw_colored_polygon(PackedVector2Array([pt + Vector2(0, -size), pt + Vector2(size, 0), pt + Vector2(0, size), pt + Vector2(-size, 0)]), col)
	canvas.draw_colored_polygon(PackedVector2Array([Vector2(cx - 6, y - 15), Vector2(cx + 6, y - 15), Vector2(cx, y - 7)]), GOLD)


func _draw_direction(c: Vector2) -> void:
	# four chevrons around the reticle; the armed direction glows, the guard shows a bar
	var dir: int = av.indicated_dir
	var charging: float = av.windup_amount
	var blocking: bool = av.melee.is_blocking()
	var r := 34.0
	var dirs := [Vector2(0, -1), Vector2(-1, 0), Vector2(1, 0), Vector2(0, 1)]
	canvas.draw_circle(c, 2.0, Color(1, 1, 1, 0.65))
	for i in 4:
		var v: Vector2 = dirs[i]
		var on: bool = i == dir and (av.melee.state != 0 or av.mouse_dir_explicit)
		var col := GOLD_DIM
		if on:
			col = GOLD.lerp(FOE, charging)
		var tip := c + v * (r + 8.0 + (6.0 * charging if on else 0.0))
		var base := c + v * r
		var perp := Vector2(-v.y, v.x) * 7.0
		canvas.draw_colored_polygon(PackedVector2Array([tip, base + perp, base - perp]), col if on else Color(col, 0.35))
	if blocking:
		var arc := 1.2 if av.weapon.get("shield", false) else 0.7
		canvas.draw_arc(c + Vector2(0, 6), r + 4.0, -PI * 0.5 - arc, -PI * 0.5 + arc, 24, GOLD, 4.0, true)


func _draw_crosshair(c: Vector2) -> void:
	var arch = av.archery
	var cam: Camera3D = av.cam.camera
	var px_per_rad := canvas.size.y * 0.5 / tan(deg_to_rad(cam.fov) * 0.5)
	var gap := clampf(tan(deg_to_rad(arch.spread_deg)) * px_per_rad, 3.0, 60.0)
	var off := Vector2(-arch.sway.x, -arch.sway.y) * px_per_rad
	var p := c + off
	var col := Color(1, 1, 1, 0.8).lerp(GOLD, arch.draw)
	for v in [Vector2(1, 0), Vector2(-1, 0), Vector2(0, 1), Vector2(0, -1)]:
		canvas.draw_line(p + v * gap, p + v * (gap + 9.0), col, 2.0, true)
	canvas.draw_circle(p, 1.6, col)
	if arch.draw > 0.0:
		canvas.draw_arc(p, gap + 14.0, -PI * 0.5, -PI * 0.5 + TAU * arch.draw, 32, Color(GOLD, 0.8), 2.0, true)


func _draw_feed(vs: Vector2) -> void:
	var y := 86.0
	var now := Time.get_ticks_msec() / 1000.0
	for e: Dictionary in av.kill_feed:
		var age := now - float(e.t)
		if age > 7.0:
			continue
		var a := clampf(7.0 - age, 0.0, 1.0)
		_text(Vector2(vs.x - 560, y), e.text, 15, Color(GOLD, a), HORIZONTAL_ALIGNMENT_RIGHT, 520)
		y += 22.0
	if av.kills > 0:
		_text(Vector2(vs.x - 560, 62), "Slain by your hand: %d" % av.kills, 14, Color(FOE, 0.9), HORIZONTAL_ALIGNMENT_RIGHT, 520)


func _draw_death(vs: Vector2) -> void:
	var t: float = av.death_t
	var a := clampf(t / 1.2, 0.0, 1.0)
	canvas.draw_rect(Rect2(Vector2.ZERO, vs), Color(0.12, 0.0, 0.0, 0.28 * a))
	_text(Vector2(0, vs.y * 0.4), "You have fallen", 46, Color(BLOOD.lightened(0.25), a), HORIZONTAL_ALIGNMENT_CENTER, vs.x, font_title)
	if av.killer_name != "":
		_text(Vector2(0, vs.y * 0.4 + 36), "slain by %s" % av.killer_name, 17, Color(GOLD, a * 0.8), HORIZONTAL_ALIGNMENT_CENTER, vs.x)
	if t > 1.5:
		var b := clampf((t - 1.5) / 0.5, 0.0, 1.0)
		_text(Vector2(0, vs.y * 0.58), "SPACE  take the next man          B  return to command", 18, Color(GOLD, b), HORIZONTAL_ALIGNMENT_CENTER, vs.x, font_caps)
		var left := maxf(0.0, 5.0 - t)
		_text(Vector2(0, vs.y * 0.58 + 26), "returning to command in %d" % int(ceil(left)), 13, Color(GOLD_DIM, b), HORIZONTAL_ALIGNMENT_CENTER, vs.x)
