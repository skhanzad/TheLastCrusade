extends Control
## Screen-space order feedback drawn over the battlefield (projected every frame):
##  - numbered waypoint pennants at move destinations and queued waypoints
##  - contact markers (crossed swords) where an attack will land, with the side and ETA
##  - a gesture hint beside the cursor (battle-line layout, path length, attack side)
## ui/command.gd fills the lists; this node only projects and draws them.

const UiProf = preload("res://ui/ui_prof.gd")
const Style = preload("res://ui/style.gd")

var hud: Node
## [{"pos": Vector3, "n": int, "color": Color, "attack": bool}]
var flags: Array = []
## [{"pos": Vector3, "text": String, "sub": String}]
var contacts: Array = []
var hint := ""
var hint_sub := ""
var hint_color := Color.WHITE
var _had := false


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE


func clear() -> void:
	flags.clear()
	contacts.clear()
	hint = ""
	hint_sub = ""


func _process(_delta: float) -> void:
	var has := not flags.is_empty() or not contacts.is_empty() or hint != ""
	if has or _had:
		queue_redraw()
	_had = has


func _draw() -> void:
	var t0 := Time.get_ticks_usec()
	if hud == null or hud.cmd == null or hud.cmd.camera == null:
		return
	var cam: Camera3D = hud.cmd.camera
	var vr := Rect2(Vector2(-40, -40), size + Vector2(80, 80))
	var nf := Style.font(&"body_bold")
	var sf := Style.font(&"symbols")
	for f: Dictionary in flags:
		var p: Vector3 = f.pos
		if cam.is_position_behind(p):
			continue
		var sp := cam.unproject_position(p)
		if not vr.has_point(sp):
			continue
		_pennant(sp, f.color, int(f.n), bool(f.get("attack", false)), nf)
	for c: Dictionary in contacts:
		var p: Vector3 = c.pos
		if cam.is_position_behind(p):
			continue
		var sp := cam.unproject_position(p + Vector3.UP * 1.5)
		if not vr.has_point(sp):
			continue
		_contact(sp, String(c.get("text", "")), String(c.get("sub", "")), nf, sf)
	if hint != "":
		var mp: Vector2 = hud.cmd.mouse_pos()
		_hint_box(mp + Vector2(22, 18), nf)
	UiProf.add(&"overlay", t0)


func _pennant(sp: Vector2, c: Color, n: int, attack: bool, nf: Font) -> void:
	# a short pole on the waypoint with a swallow-tailed pennant carrying the order number;
	# two cached 2D meshes per flag (pole + shadow + rim, then the tinted cloth)
	if _pole_mesh == null:
		_build_pennant()
	var xf := Transform2D(0.0, sp)
	draw_mesh(_pole_mesh, null, xf)
	draw_mesh(_flag_mesh, null, xf, (Color(0.86, 0.22, 0.12) if attack else c).darkened(0.05))
	if n > 0:
		var top := sp - Vector2(0, 30)
		var s := str(n)
		draw_string_outline(nf, top + Vector2(1, 12), s, HORIZONTAL_ALIGNMENT_CENTER, 14, 12, 3, Color(0, 0, 0, 0.8))
		draw_string(nf, top + Vector2(1, 12), s, HORIZONTAL_ALIGNMENT_CENTER, 14, 12, Color(1, 0.96, 0.85))


var _pole_mesh: ArrayMesh
var _flag_mesh: ArrayMesh


func _build_pennant() -> void:
	var top := Vector2(0, -30)
	var cloth := PackedVector2Array([top, top + Vector2(19, 0), top + Vector2(14, 7), top + Vector2(19, 14), top + Vector2(0, 14)])
	var rim := PackedVector2Array([top + Vector2(-1, -1), top + Vector2(21, -1), top + Vector2(15.6, 7), top + Vector2(21, 15), top + Vector2(-1, 15)])
	var v := PackedVector2Array()
	var col := PackedColorArray()
	var shadow := PackedVector2Array()
	for q in rim:
		shadow.append(q + Vector2(1.5, 1.5))
	_poly(v, col, shadow, Color(0, 0, 0, 0.45))
	_poly(v, col, rim, Color(1, 0.92, 0.7, 0.9))
	_disc(v, col, Vector2.ZERO, 3.2, Color(0, 0, 0, 0.55))
	_disc(v, col, Vector2.ZERO, 2.0, Color(0.98, 0.9, 0.75))
	_bar(v, col, Vector2(1, 0), top + Vector2(1, 0), 2.0, Color(0, 0, 0, 0.6))
	_bar(v, col, Vector2.ZERO, top, 1.4, Color(0.95, 0.88, 0.7))
	_pole_mesh = _mesh(v, col)
	var v2 := PackedVector2Array()
	var c2 := PackedColorArray()
	_poly(v2, c2, cloth, Color.WHITE)
	_flag_mesh = _mesh(v2, c2)


static func _poly(v: PackedVector2Array, col: PackedColorArray, pts: PackedVector2Array, c: Color) -> void:
	var tri := Geometry2D.triangulate_polygon(pts)
	for i in tri:
		v.append(pts[i])
		col.append(c)


static func _disc(v: PackedVector2Array, col: PackedColorArray, o: Vector2, r: float, c: Color) -> void:
	for i in 10:
		var a0 := TAU * i / 10.0
		var a1 := TAU * (i + 1) / 10.0
		v.append_array([o, o + Vector2(cos(a0), sin(a0)) * r, o + Vector2(cos(a1), sin(a1)) * r])
		col.append_array([c, c, c])


static func _bar(v: PackedVector2Array, col: PackedColorArray, a: Vector2, b: Vector2, w: float, c: Color) -> void:
	var n := (b - a).orthogonal().normalized() * w * 0.5
	v.append_array([a - n, a + n, b + n, a - n, b + n, b - n])
	col.append_array([c, c, c, c, c, c])


static func _mesh(v: PackedVector2Array, col: PackedColorArray) -> ArrayMesh:
	var arr := []
	arr.resize(Mesh.ARRAY_MAX)
	arr[Mesh.ARRAY_VERTEX] = v
	arr[Mesh.ARRAY_COLOR] = col
	var m := ArrayMesh.new()
	m.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)
	return m


func _contact(sp: Vector2, text: String, sub: String, nf: Font, sf: Font) -> void:
	var red := Color(0.92, 0.25, 0.14)
	draw_circle(sp, 15.0, Color(0, 0, 0, 0.62))
	draw_arc(sp, 15.0, 0.0, TAU, 32, red, 2.0, true)
	draw_arc(sp, 18.5, 0.0, TAU, 32, Color(red, 0.35), 1.2, true)
	draw_string(sf, sp + Vector2(-12, 7), "⚔", HORIZONTAL_ALIGNMENT_CENTER, 24, 19, Color(1, 0.9, 0.75))
	if text != "":
		var w := nf.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, 15).x
		var p := sp + Vector2(-w * 0.5, 36)
		draw_string_outline(nf, p, text, HORIZONTAL_ALIGNMENT_LEFT, -1, 15, 4, Color(0, 0, 0, 0.85))
		draw_string(nf, p, text, HORIZONTAL_ALIGNMENT_LEFT, -1, 15, Color(1, 0.86, 0.7))
	if sub != "":
		var bf := Style.font(&"body")
		var w2 := bf.get_string_size(sub, HORIZONTAL_ALIGNMENT_LEFT, -1, 13).x
		var p2 := sp + Vector2(-w2 * 0.5, 52)
		draw_string_outline(bf, p2, sub, HORIZONTAL_ALIGNMENT_LEFT, -1, 13, 3, Color(0, 0, 0, 0.85))
		draw_string(bf, p2, sub, HORIZONTAL_ALIGNMENT_LEFT, -1, 13, Color(0.92, 0.88, 0.8))


func _hint_box(p: Vector2, nf: Font) -> void:
	var bf := Style.font(&"body")
	var w1 := nf.get_string_size(hint, HORIZONTAL_ALIGNMENT_LEFT, -1, 16).x
	var w2 := bf.get_string_size(hint_sub, HORIZONTAL_ALIGNMENT_LEFT, -1, 13).x if hint_sub != "" else 0.0
	var w := maxf(w1, w2) + 20.0
	var h := 26.0 if hint_sub == "" else 44.0
	if p.x + w > size.x - 8.0:
		p.x = size.x - 8.0 - w
	if p.y + h > size.y - 8.0:
		p.y -= h + 36.0
	var r := Rect2(p, Vector2(w, h))
	draw_rect(r.grow(1.0), Color(0, 0, 0, 0.5))
	draw_rect(r, Color(Style.PANEL, 0.88))
	draw_rect(Rect2(r.position, Vector2(3, r.size.y)), hint_color)
	draw_rect(r, Color(Style.GOLD_DIM, 0.9), false, 1.0)
	draw_string(nf, p + Vector2(11, 18), hint, HORIZONTAL_ALIGNMENT_LEFT, -1, 16, Style.GOLD_BRIGHT)
	if hint_sub != "":
		draw_string(bf, p + Vector2(11, 36), hint_sub, HORIZONTAL_ALIGNMENT_LEFT, -1, 13, Style.TEXT_DIM)
