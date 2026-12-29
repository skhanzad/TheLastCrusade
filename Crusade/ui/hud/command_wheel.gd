extends Control
## Radial command wheel (hold Tab): the orders for the selection arranged around the
## cursor. Move the mouse towards a sector and release Tab (or click) to give it; Esc or a
## right-click closes it. Commands that act on a place (attack-move, guard area) use the
## ground under the wheel's centre.
## Items: [{"id": StringName, "label": String, "glyph": String, "key": String,
##          "enabled": bool, "active": bool}]

const Style = preload("res://ui/style.gd")

const R_IN := 46.0
const R_OUT := 150.0
const R_GLYPH := 104.0

var hud: Node
var items: Array = []
var center := Vector2.ZERO
var hot := -1
var _t := 0.0
var _mouse := Vector2.ZERO


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	visible = false


func open(at: Vector2, list: Array) -> void:
	items = list
	var sz := size if size.x > 0.0 else get_viewport_rect().size
	center = Vector2(clampf(at.x, R_OUT + 20.0, sz.x - R_OUT - 20.0), clampf(at.y, R_OUT + 20.0, sz.y - R_OUT - 20.0))
	hot = -1
	_t = 0.0
	_mouse = at
	visible = true
	queue_redraw()


func close() -> void:
	visible = false
	hot = -1


func is_open() -> bool:
	return visible


func point(at: Vector2) -> void:
	_mouse = at
	var d := at - center
	var h := -1
	if d.length() > R_IN * 0.7 and not items.is_empty():
		var n := items.size()
		var ang := fposmod(atan2(d.x, -d.y) + PI / n, TAU)
		h = int(ang / (TAU / n)) % n
		if not bool(items[h].get("enabled", true)):
			h = -1
	if h != hot:
		hot = h
		if h >= 0 and Game.audio:
			Game.audio.play_ui(&"ui_click", -14.0)
	queue_redraw()


func chosen() -> StringName:
	if hot < 0 or hot >= items.size():
		return &""
	return items[hot].id


func _process(delta: float) -> void:
	if visible and _t < 1.0:
		_t = minf(1.0, _t + delta / 0.12)
		queue_redraw()


func _draw() -> void:
	if items.is_empty():
		return
	var n := items.size()
	var k := ease(_t, 0.4)
	var r_out := lerpf(R_OUT * 0.75, R_OUT, k)
	var r_in := R_IN
	var a0 := modulate.a
	var step := TAU / n
	var gold := Style.GOLD
	var accent := Style.ACCENT
	# backdrop
	draw_circle(center, r_out + 6.0, Color(0, 0, 0, 0.35 * k))
	for i in n:
		var it: Dictionary = items[i]
		var start := -PI * 0.5 + (i - 0.5) * step
		var end := start + step
		var poly := PackedVector2Array()
		var segs := 10
		for j in segs + 1:
			var a := lerpf(start, end, float(j) / segs)
			poly.append(center + Vector2(cos(a), sin(a)) * r_out)
		for j in range(segs, -1, -1):
			var a := lerpf(start, end, float(j) / segs)
			poly.append(center + Vector2(cos(a), sin(a)) * r_in)
		var en := bool(it.get("enabled", true))
		var bg := Color(Style.PANEL, 0.9 * k)
		if i == hot:
			bg = Color(accent.lightened(0.1), 0.95 * k)
		elif bool(it.get("active", false)):
			bg = Color(Style.PANEL.lerp(accent, 0.35), 0.92 * k)
		draw_colored_polygon(poly, bg)
		var ol := poly.duplicate()
		ol.append(poly[0])
		draw_polyline(ol, Color(gold, (0.95 if i == hot else 0.55) * k), 1.6 if i == hot else 1.0, true)
		# glyph and key
		var mid := -PI * 0.5 + i * step
		var gp := center + Vector2(cos(mid), sin(mid)) * lerpf(r_in, r_out, 0.52)
		var gcol := Style.GOLD_BRIGHT if en else Color(Style.TEXT_DIM, 0.45)
		if i == hot:
			gcol = Color(1, 0.97, 0.88)
		var sf := Style.font(&"symbols")
		draw_string(sf, gp + Vector2(-20, 4), String(it.get("glyph", "•")), HORIZONTAL_ALIGNMENT_CENTER, 40, 24, Color(gcol, k))
		var key := String(it.get("key", ""))
		if key != "":
			var bf := Style.font(&"body_bold")
			draw_string(bf, gp + Vector2(-30, 22), key, HORIZONTAL_ALIGNMENT_CENTER, 60, 12, Color(Style.TEXT_DIM if i != hot else Style.TEXT, 0.9 * k))
	# hub: the hovered command's name
	draw_circle(center, r_in - 3.0, Color(Style.INK, 0.94 * k))
	draw_arc(center, r_in - 3.0, 0.0, TAU, 48, Color(gold, 0.85 * k), 1.6, true)
	var label := "Orders"
	var sub := "release Tab"
	if hot >= 0:
		label = String(items[hot].get("label", ""))
		sub = String(items[hot].get("key", ""))
	var tf := Style.font(&"title")
	var lw := tf.get_string_size(label, HORIZONTAL_ALIGNMENT_LEFT, -1, 15).x
	var fs := 15 if lw < (r_in - 8.0) * 2.0 else 12
	draw_string_outline(tf, center + Vector2(-r_in, 2), label, HORIZONTAL_ALIGNMENT_CENTER, r_in * 2.0, fs, 3, Color(0, 0, 0, 0.8 * k))
	draw_string(tf, center + Vector2(-r_in, 2), label, HORIZONTAL_ALIGNMENT_CENTER, r_in * 2.0, fs, Color(Style.GOLD_BRIGHT, k))
	var bf2 := Style.font(&"body")
	draw_string(bf2, center + Vector2(-r_in, 18), sub, HORIZONTAL_ALIGNMENT_CENTER, r_in * 2.0, 11, Color(Style.TEXT_DIM, k))
	# pointer
	var d := _mouse - center
	if d.length() > 8.0:
		var dirv := d.normalized()
		var tip := center + dirv * (r_in - 6.0)
		var side := Vector2(-dirv.y, dirv.x) * 5.0
		draw_colored_polygon(PackedVector2Array([tip, tip - dirv * 9.0 + side, tip - dirv * 9.0 - side]), Color(Style.GOLD_BRIGHT, k))
	if a0 < 1.0:
		pass
