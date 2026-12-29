extends CanvasLayer
## In-battle HUD root (authored at 1920x1080; the project's canvas_items stretch scales it
## to any resolution). Owns the panels and exposes a small API to ui/command.gd.
##   top bar (resources, income, population, clock, speed), balance-of-power bar,
##   minimap (bottom-left), regiment cards (bottom-centre), context panel (bottom-right:
##   regiment orders / worker build menu / building production), floating regiment
##   banners, message log (top-right), toasts, pause banner, F1 help, box-select rect.

const Style = preload("res://ui/style.gd")
const Portraits = preload("res://ui/portraits.gd")
const TopBar = preload("res://ui/hud/topbar.gd")
const Minimap = preload("res://ui/hud/minimap.gd")
const Cards = preload("res://ui/hud/cards.gd")
const ContextPanel = preload("res://ui/hud/context_panel.gd")
const Banners = preload("res://ui/hud/banners.gd")
const MessageLog = preload("res://ui/hud/message_log.gd")
const Help = preload("res://ui/hud/help.gd")
const OrderOverlay = preload("res://ui/hud/order_overlay.gd")
const CommandWheel = preload("res://ui/hud/command_wheel.gd")

var cmd: Node                       ## ui/command.gd
var root: Control
var portraits: Portraits
var topbar: TopBar
var minimap: Minimap
var cards: Cards
var context: ContextPanel
var banners: Banners
var log_box: MessageLog
var help: Help
var overlay: OrderOverlay           ## waypoint pennants, contact markers, gesture hints
var wheel: CommandWheel             ## radial orders (hold Tab)

var _box: Control
var _box_rect := Rect2()
var _box_count := -1
var _toast: Label
var _toast_bg: PanelContainer
var _toast_t := 0.0
var _paused: Control
var _hint: Label
var _status: Label
var _cursor := Input.CURSOR_ARROW


func _ready() -> void:
	layer = 10
	# the HUD wears the player's culture (Latin Gothic / Islamic); the theme follows Style.culture
	Style.use_culture(Style.player_culture())
	portraits = Portraits.new()
	portraits.name = "Portraits"
	add_child(portraits)

	root = Control.new()
	root.name = "HudRoot"
	root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.theme = Style.theme()
	add_child(root)

	banners = Banners.new()
	banners.hud = self
	root.add_child(banners)

	overlay = OrderOverlay.new()
	overlay.hud = self
	root.add_child(overlay)

	_box = Control.new()
	_box.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_box.draw.connect(_draw_box)
	root.add_child(_box)

	topbar = TopBar.new()
	topbar.hud = self
	root.add_child(topbar)

	minimap = Minimap.new()
	minimap.hud = self
	root.add_child(minimap)

	cards = Cards.new()
	cards.hud = self
	root.add_child(cards)

	context = ContextPanel.new()
	context.hud = self
	root.add_child(context)

	log_box = MessageLog.new()
	log_box.hud = self
	root.add_child(log_box)

	# toast (centre, under the balance bar)
	_toast_bg = PanelContainer.new()
	_toast_bg.theme_type_variation = &"BarPanel"
	var tb := Style.bar_box()
	if tb is StyleBoxFlat:
		(tb as StyleBoxFlat).corner_radius_top_left = 6
		(tb as StyleBoxFlat).corner_radius_top_right = 6
		(tb as StyleBoxFlat).border_width_top = 2
	tb.content_margin_left = 30
	tb.content_margin_right = 30
	_toast_bg.add_theme_stylebox_override("panel", tb)
	_toast_bg.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_toast = Style.label("", 22, Style.GOLD_BRIGHT, &"title")
	_toast.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_toast_bg.add_child(_toast)
	_toast_bg.modulate.a = 0.0
	root.add_child(_toast_bg)

	# placement hint (above the cards)
	_hint = Style.label("", 17, Style.TEXT, &"body_bold")
	_hint.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_hint.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.85))
	_hint.add_theme_constant_override("outline_size", 5)
	root.add_child(_hint)
	_status = Style.label("", 17, Style.BAD, &"body_bold")
	_status.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_status.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.85))
	_status.add_theme_constant_override("outline_size", 5)
	root.add_child(_status)

	_paused = _make_paused()
	root.add_child(_paused)

	help = Help.new()
	help.visible = false
	root.add_child(help)

	wheel = CommandWheel.new()
	wheel.hud = self
	root.add_child(wheel)

	root.resized.connect(_layout)
	context.resized.connect(_layout)
	cards.resized.connect(_layout)
	topbar.resized.connect(_layout)
	_layout()


func _make_paused() -> Control:
	var c := VBoxContainer.new()
	c.mouse_filter = Control.MOUSE_FILTER_IGNORE
	c.alignment = BoxContainer.ALIGNMENT_CENTER
	var fl := Style.flavour_label("pause", 30)
	if fl is Label:
		(fl as Label).horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		c.add_child(fl)
	var t := Style.title("PAUSED", 46)
	t.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	c.add_child(t)
	var s := Style.label("Space to resume  ·  orders can still be given", 18, Style.TEXT, &"italic")
	s.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	s.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.8))
	s.add_theme_constant_override("outline_size", 4)
	c.add_child(s)
	c.visible = false
	return c


func _layout() -> void:
	var sz := root.size
	if sz.x <= 0.0:
		return
	topbar.position = Vector2((sz.x - topbar.size.x) * 0.5, 0)
	minimap.position = Vector2(10, sz.y - minimap.size.y - 8)
	context.position = Vector2(sz.x - context.size.x - 10, sz.y - context.size.y - 8)
	var left := minimap.position.x + minimap.size.x + 12
	var right := context.position.x - 12
	cards.position = Vector2(left, sz.y - cards.size.y - 6)
	cards.set_width(right - left)
	log_box.position = Vector2(sz.x - log_box.size.x - 14, 96)
	_toast_bg.position = Vector2((sz.x - _toast_bg.size.x) * 0.5, 118)
	_paused.size = Vector2(sz.x, 180)
	_paused.position = Vector2(0, sz.y * 0.26)
	_hint.size = Vector2(right - left, 26)
	_hint.position = Vector2(left, sz.y - 190 - 56)
	_status.size = Vector2(right - left, 26)
	_status.position = Vector2(left, sz.y - 190 - 30)
	help.size = Vector2(minf(1240, sz.x - 80), minf(760, sz.y - 120))
	help.position = (sz - help.size) * 0.5


func _process(delta: float) -> void:
	if _toast_t > 0.0:
		_toast_t -= delta
		_toast_bg.modulate.a = clampf(_toast_t / 0.4, 0.0, 1.0)


# =============================================================================
# API used by ui/command.gd
# =============================================================================
func on_battle_started() -> void:
	topbar.on_battle_started()
	minimap.on_battle_started()
	cards.rebuild()
	context.refresh()
	_layout()


func on_selection_changed() -> void:
	context.refresh()
	cards.queue_update()


func mark_cards_dirty() -> void:
	cards.dirty = true


func on_speed_changed() -> void:
	topbar.refresh_speed()


func set_paused(on: bool) -> void:
	_paused.visible = on
	topbar.refresh_speed()


func toast(text: String, kind: StringName = &"info") -> void:
	_toast.text = text
	_toast.add_theme_color_override("font_color", Style.WARN if kind == &"warn" else Style.GOLD_BRIGHT)
	_toast_bg.reset_size()
	_toast_t = 2.2
	_toast_bg.modulate.a = 1.0
	_toast_bg.position = Vector2((root.size.x - _toast_bg.get_combined_minimum_size().x) * 0.5, 118)


func log_message(text: String, faction_id: int, pos: Vector3, kind: StringName) -> void:
	# Game.say can fire before the HUD has built its children (or after they are freed)
	if log_box == null or not is_instance_valid(log_box):
		return
	log_box.add(text, faction_id, pos, kind)


func ping(pos: Vector3, color: Color) -> void:
	if minimap == null or not is_instance_valid(minimap):
		return
	minimap.ping(pos, color)


func set_box(rect: Rect2, count: int) -> void:
	_box_rect = rect
	if count >= 0:
		_box_count = count
	if rect.size == Vector2.ZERO:
		_box_count = -1
	_box.queue_redraw()


func _draw_box() -> void:
	if _box_rect.size.x < 2.0 and _box_rect.size.y < 2.0:
		return
	var c := Style.GOLD_BRIGHT
	_box.draw_rect(_box_rect, Color(c, 0.10), true)
	_box.draw_rect(_box_rect, Color(c, 0.9), false, 1.5)
	var k := 10.0
	var r := _box_rect
	for corner in [r.position, Vector2(r.end.x, r.position.y), r.end, Vector2(r.position.x, r.end.y)]:
		var sx := 1.0 if corner.x == r.position.x else -1.0
		var sy := 1.0 if corner.y == r.position.y else -1.0
		_box.draw_line(corner, corner + Vector2(k * sx, 0), c, 3.0)
		_box.draw_line(corner, corner + Vector2(0, k * sy), c, 3.0)
	if _box_count > 0:
		var f := Style.font(&"body_bold")
		_box.draw_string_outline(f, r.end + Vector2(8, 18), "%d" % _box_count, HORIZONTAL_ALIGNMENT_LEFT, -1, 18, 4, Color(0, 0, 0, 0.8))
		_box.draw_string(f, r.end + Vector2(8, 18), "%d" % _box_count, HORIZONTAL_ALIGNMENT_LEFT, -1, 18, c)


func set_cursor(shape: int) -> void:
	if shape != _cursor:
		_cursor = shape
		Input.set_default_cursor_shape(shape as Input.CursorShape)


func set_placement_hint(text: String) -> void:
	_hint.text = text
	_status.text = ""


func set_placement_status(text: String) -> void:
	_status.text = text
	_status.add_theme_color_override("font_color", Style.BAD if (cmd.placement and not cmd.placement.valid) else Style.TEXT)


func help_visible() -> bool:
	return help.visible


func show_help(on: bool) -> void:
	help.visible = on


func set_banners_visible(on: bool) -> void:
	banners.visible = on
