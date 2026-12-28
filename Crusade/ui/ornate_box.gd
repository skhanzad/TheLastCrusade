extends StyleBox
## Crisp ornamental box for the faction themes (preload it; no class_name).
## Draws, in order: a soft drop shadow, the background fill, an optional tiled pattern, a
## 2x-density nine-patch frame drawn at half scale (stays sharp at 1440p and with UI scale),
## a light top bevel, flat outer and inner rules, and small vector corner ornaments.
## Every field is exported so Resource.duplicate() keeps it (the HUD duplicates theme boxes).
## Only draw commands on the control's own canvas item; nothing is generated per frame.

enum Corner { NONE, CROSS, STAR, DIAMOND, NOTCH }

@export var bg := Color(0, 0, 0, 0)
@export var frame: Texture2D
@export var frame_margin := 48.0          ## nine-patch margin in frame texture pixels
@export var frame_scale := 0.5            ## texture pixels -> UI units
@export var frame_center := true
@export var frame_modulate := Color(1, 1, 1, 1)
@export var pattern: Texture2D
@export var pattern_color := Color(1, 1, 1, 0.05)
@export var pattern_scale := 0.5
@export var border := Color(0, 0, 0, 0)
@export var border_width := 0.0
@export var border_bottom := 0.0          ## extra bottom border (a heavier underline)
@export var inner := Color(0, 0, 0, 0)
@export var inner_inset := 3.0
@export var inner_width := 1.0
@export var bevel := 0.0                  ## top highlight / bottom shade strength
@export var corner: Corner = Corner.NONE
@export var corner_color := Color(1, 1, 1, 1)
@export var corner_size := 4.0
@export var corner_inset := 0.0
@export var shadow := Color(0, 0, 0, 0)
@export var shadow_size := 0.0
@export var glow := Color(0, 0, 0, 0)     ## outer halo (hover / selected)
@export var glow_size := 0.0


func _draw(ci: RID, rect: Rect2) -> void:
	var rs := RenderingServer
	if shadow.a > 0.0 and shadow_size > 0.0:
		for i in 3:
			var g := shadow_size * (3 - i) / 3.0
			rs.canvas_item_add_rect(ci, Rect2(rect.position + Vector2(-g * 0.6, g * 0.25), rect.size + Vector2(g * 1.2, g * 0.9)), Color(shadow, shadow.a * (0.22 + 0.2 * i)))
	if glow.a > 0.0 and glow_size > 0.0:
		for i in 3:
			var g2 := glow_size * (3 - i) / 3.0
			_outline(ci, rect.grow(g2), Color(glow, glow.a * (0.25 + 0.25 * i)), 1.5)
	if bg.a > 0.0:
		rs.canvas_item_add_rect(ci, rect, bg)
	if pattern and pattern_color.a > 0.0:
		var ps := pattern_scale
		rs.canvas_item_add_set_transform(ci, Transform2D(0.0, Vector2(ps, ps), 0.0, rect.position))
		rs.canvas_item_add_texture_rect(ci, Rect2(Vector2.ZERO, rect.size / ps), pattern.get_rid(), true, pattern_color)
		rs.canvas_item_add_set_transform(ci, Transform2D.IDENTITY)
	if frame:
		var m := frame_margin
		var s := minf(frame_scale, minf(rect.size.x, rect.size.y) / (2.0 * m + 2.0))
		if s > 0.01:
			rs.canvas_item_add_set_transform(ci, Transform2D(0.0, Vector2(s, s), 0.0, rect.position))
			rs.canvas_item_add_nine_patch(ci, Rect2(Vector2.ZERO, rect.size / s), Rect2(Vector2.ZERO, frame.get_size()),
				frame.get_rid(), Vector2(m, m), Vector2(m, m), RenderingServer.NINE_PATCH_TILE_FIT,
				RenderingServer.NINE_PATCH_TILE_FIT, frame_center, frame_modulate)
			rs.canvas_item_add_set_transform(ci, Transform2D.IDENTITY)
	if bevel > 0.0:
		var h := minf(rect.size.y * 0.5, 14.0)
		rs.canvas_item_add_rect(ci, Rect2(rect.position, Vector2(rect.size.x, h)), Color(1, 1, 1, bevel * 0.5))
		rs.canvas_item_add_rect(ci, Rect2(rect.position, Vector2(rect.size.x, h * 0.45)), Color(1, 1, 1, bevel * 0.5))
		rs.canvas_item_add_rect(ci, Rect2(rect.position + Vector2(0, rect.size.y - h), Vector2(rect.size.x, h)), Color(0, 0, 0, bevel))
	if border.a > 0.0 and border_width > 0.0:
		_outline(ci, rect, border, border_width)
		if border_bottom > 0.0:
			rs.canvas_item_add_rect(ci, Rect2(rect.position.x, rect.end.y - border_width - border_bottom, rect.size.x, border_bottom), border)
	if inner.a > 0.0 and inner_width > 0.0:
		var r2 := rect.grow(-inner_inset)
		if r2.size.x > 2.0 and r2.size.y > 2.0:
			_outline(ci, r2, inner, inner_width)
	if corner != Corner.NONE and corner_color.a > 0.0:
		var k := corner_inset if corner_inset > 0.0 else border_width + 1.0 + corner_size * 0.5
		for p in [rect.position + Vector2(k, k), Vector2(rect.end.x - k, rect.position.y + k),
				Vector2(rect.position.x + k, rect.end.y - k), rect.end - Vector2(k, k)]:
			_corner(ci, p)


func _outline(ci: RID, r: Rect2, c: Color, w: float) -> void:
	var rs := RenderingServer
	rs.canvas_item_add_rect(ci, Rect2(r.position, Vector2(r.size.x, w)), c)
	rs.canvas_item_add_rect(ci, Rect2(r.position.x, r.end.y - w, r.size.x, w), c)
	rs.canvas_item_add_rect(ci, Rect2(r.position.x, r.position.y + w, w, r.size.y - 2.0 * w), c)
	rs.canvas_item_add_rect(ci, Rect2(r.end.x - w, r.position.y + w, w, r.size.y - 2.0 * w), c)


func _corner(ci: RID, p: Vector2) -> void:
	var rs := RenderingServer
	var s := corner_size
	match corner:
		Corner.CROSS:
			var t := maxf(1.0, s * 0.36)
			rs.canvas_item_add_rect(ci, Rect2(p.x - t * 0.5, p.y - s, t, s * 2.0), corner_color)
			rs.canvas_item_add_rect(ci, Rect2(p.x - s, p.y - t * 0.5, s * 2.0, t), corner_color)
		Corner.STAR:
			var pts := PackedVector2Array()
			var ri := s * 0.765
			for i in 16:
				var a := i * PI / 8.0 - PI * 0.5
				pts.append(p + Vector2(cos(a), sin(a)) * (s if i % 2 == 0 else ri))
			rs.canvas_item_add_polygon(ci, pts, PackedColorArray([corner_color]))
		Corner.DIAMOND:
			rs.canvas_item_add_polygon(ci, PackedVector2Array([p + Vector2(0, -s), p + Vector2(s, 0), p + Vector2(0, s), p + Vector2(-s, 0)]),
				PackedColorArray([corner_color]))
		Corner.NOTCH:
			rs.canvas_item_add_rect(ci, Rect2(p - Vector2(s, s) * 0.5, Vector2(s, s)), corner_color)
