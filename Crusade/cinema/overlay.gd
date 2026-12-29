extends Node
## Cinema overlay: the grade (cinema/grade.gdshader over the finished frame) with the 2.39:1
## letterbox and fades, title cards in the game's lettering (ui/style.gd fonts and emblems), and
## the one-frame sync flash the assembler uses to line up frames and the cut list.
##
## Title spec: {"at": s, "dur": s, "where": "center|lower|upper", "card": bool (black behind),
##   "lines": [[text, font kind, size, colour key ("gold", "gold_bright", "text", "text_dim"), "ar"?]],
##   "marks": bool (Jerusalem cross and eight-pointed star either side of the first line),
##   "divider": bool, "fade": s, "drift": scale gain over the card, "spacing": px}

const Style = preload("res://ui/style.gd")
const GRADE = preload("res://cinema/grade.gdshader")

const DEFAULT_GRADE := {"exposure": 1.0, "contrast": 1.06, "saturation": 0.95, "lift": Vector3.ZERO,
	"gamma": Vector3.ONE, "gain": Vector3.ONE, "shadow_tint": Vector3(-0.008, 0.0, 0.02),
	"high_tint": Vector3(0.02, 0.008, -0.015), "vignette": 0.28, "grain": 0.025, "ca": 0.0012,
	"aspect_box": 2.39}

var mat: ShaderMaterial
var titles_root: Control
var _cards: Array = []       ## {node, t, dur, fade, drift}
var _frame := 0


func _init() -> void:
	name = "CinemaOverlay"


func setup() -> void:
	Style.use_culture(&"")
	var gl := CanvasLayer.new()
	gl.layer = 120
	gl.name = "Grade"
	add_child(gl)
	var rect := ColorRect.new()
	rect.set_anchors_preset(Control.PRESET_FULL_RECT)
	rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	mat = ShaderMaterial.new()
	mat.shader = GRADE
	rect.material = mat
	gl.add_child(rect)
	var tl := CanvasLayer.new()
	tl.layer = 121
	tl.name = "Titles"
	add_child(tl)
	titles_root = Control.new()
	titles_root.set_anchors_preset(Control.PRESET_FULL_RECT)
	titles_root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	tl.add_child(titles_root)
	set_grade({})
	set_fade(1.0)


func set_grade(g: Dictionary) -> void:
	for k in DEFAULT_GRADE:
		mat.set_shader_parameter(k, g.get(k, DEFAULT_GRADE[k]))


func set_fade(v: float, col := Color.BLACK) -> void:
	mat.set_shader_parameter("fade", v)
	mat.set_shader_parameter("fade_color", col)


func set_flash(on: bool) -> void:
	mat.set_shader_parameter("flash", 1.0 if on else 0.0)


func advance(dt: float) -> void:
	_frame += 1
	mat.set_shader_parameter("frame", float(_frame % 997))
	var keep: Array = []
	for c in _cards:
		c.t += dt
		var node: Control = c.node
		var fade: float = c.fade
		var a: float = clampf(float(c.t) / fade, 0.0, 1.0) * clampf((float(c.dur) - float(c.t)) / fade, 0.0, 1.0)
		a = smoothstep(0.0, 1.0, a)
		node.modulate.a = a
		var s: float = 1.0 + float(c.drift) * (float(c.t) / float(c.dur))
		node.scale = Vector2(s, s)
		node.pivot_offset = node.size * 0.5
		if c.t >= c.dur:
			node.queue_free()
		else:
			keep.append(c)
	_cards = keep


func clear_titles() -> void:
	for c in _cards:
		(c.node as Control).queue_free()
	_cards.clear()


func _col(key: String) -> Color:
	var p := Style.pal(&"")
	match key:
		"gold_bright":
			return p.gold_bright
		"text":
			return p.text
		"text_dim":
			return p.text_dim
		"white":
			return Color(0.96, 0.94, 0.9)
	return p.gold


func show_title(spec: Dictionary) -> void:
	var root := Control.new()
	root.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	titles_root.add_child(root)
	if bool(spec.get("card", false)):
		var bg := ColorRect.new()
		bg.color = Color(0.0, 0.0, 0.0, 1.0)
		bg.set_anchors_preset(Control.PRESET_FULL_RECT)
		bg.mouse_filter = Control.MOUSE_FILTER_IGNORE
		root.add_child(bg)
	var box := VBoxContainer.new()
	box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	box.alignment = BoxContainer.ALIGNMENT_CENTER
	box.add_theme_constant_override("separation", int(spec.get("spacing", 6)))
	box.set_anchors_preset(Control.PRESET_FULL_RECT)
	var where := String(spec.get("where", "center"))
	match where:
		"lower":
			box.offset_top = 640
			box.offset_bottom = -150
		"upper":
			box.offset_top = 150
			box.offset_bottom = -640
	root.add_child(box)
	var first := true
	for ln in spec.get("lines", []):
		var text := String(ln[0])
		var kind := StringName(ln[1]) if ln.size() > 1 else &"title_bold"
		var size := int(ln[2]) if ln.size() > 2 else 40
		var col := _col(String(ln[3]) if ln.size() > 3 else "gold")
		if ln.size() > 4 and String(ln[4]) == "rule":
			box.add_child(_rule(size, col))
			continue
		var l: Label
		if ln.size() > 4 and String(ln[4]) == "ar":
			l = Style.arabic(text, size, col, kind)
		else:
			l = Style.label(text, size, col, kind)
			l.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.55))
			l.add_theme_constant_override("outline_size", maxi(2, size / 10))
			l.add_theme_color_override("font_shadow_color", Color(0, 0, 0, 0.55))
			l.add_theme_constant_override("shadow_offset_y", maxi(1, size / 24))
			l.add_theme_constant_override("shadow_outline_size", maxi(2, size / 8))
		l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		if first and bool(spec.get("marks", false)):
			var row := HBoxContainer.new()
			row.alignment = BoxContainer.ALIGNMENT_CENTER
			row.add_theme_constant_override("separation", int(size * 0.6))
			row.mouse_filter = Control.MOUSE_FILTER_IGNORE
			row.add_child(_mark("cross_jerusalem", size))
			row.add_child(l)
			row.add_child(_mark("star8", size))
			box.add_child(row)
		else:
			box.add_child(l)
		first = false
	_cards.append({"node": root, "t": 0.0, "dur": float(spec.get("dur", 3.0)), "fade": float(spec.get("fade", 0.7)),
		"drift": float(spec.get("drift", 0.025))})
	root.modulate.a = 0.0


func _mark(tex_name: String, size: int) -> Control:
	var t := Style.ui_tex(tex_name)
	var r := TextureRect.new()
	r.texture = t
	r.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	r.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	r.custom_minimum_size = Vector2(size, size) * 0.9
	r.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	r.modulate = Color(1, 1, 1, 0.92)
	r.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return r


func _rule(width: int, col: Color) -> Control:
	var h := HBoxContainer.new()
	h.alignment = BoxContainer.ALIGNMENT_CENTER
	h.mouse_filter = Control.MOUSE_FILTER_IGNORE
	h.add_theme_constant_override("separation", 14)
	var l1 := ColorRect.new()
	l1.color = Color(col, 0.75)
	l1.custom_minimum_size = Vector2(width, 2)
	l1.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	h.add_child(l1)
	var dot := Style.label("◆", 14, Color(col, 0.85), &"symbols")
	h.add_child(dot)
	var l2 := ColorRect.new()
	l2.color = Color(col, 0.75)
	l2.custom_minimum_size = Vector2(width, 2)
	l2.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	h.add_child(l2)
	return h
