extends PanelContainer
## F1 overlay: the field manual (key map as implemented).

const Style = preload("res://ui/style.gd")

const COMMAND := [
	["Pan the camera", "W A S D / arrows / screen edge"],
	["Rotate", "Q / E"],
	["Zoom (towards the cursor)", "Mouse wheel"],
	["Orbit and tilt", "Middle-drag"],
	["Faster pan", "Hold Shift"],
	["Select / box select", "Left click / left-drag"],
	["Add to selection", "Shift + click"],
	["All of this type on screen", "Double-click"],
	["Whole army", "Ctrl + A"],
	["Control groups", "Ctrl + 0-9 set · 0-9 recall · twice: go to"],
	["Move / attack / gather / build", "Right click"],
	["Run there", "Double right-click"],
	["Draw a battle line", "Right-drag"],
	["Queue the order", "Shift + right click"],
	["Fly to your keep", "Home"],
	["Follow the selection", "T"],
]
const ORDERS := [
	["Run / walk", "R"],
	["Halt", "H"],
	["Fire at will", "F"],
	["Guard (hold ground)", "G"],
	["Loose formation", "L"],
	["Disband", "Delete (twice)"],
	["Take the field (embody)", "B"],
	["Next idle worker", ". (period)"],
	["Rotate a building", "Wheel / , ."],
	["Keep placing", "Shift + click"],
	["Pause", "Space / P"],
	["Game speed", "- / ="],
	["Floating banners", "F2"],
	["Menu", "Esc"],
	["Embodied: return to command", "B / Esc"],
]


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_STOP
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 10)
	add_child(v)
	var head := HBoxContainer.new()
	head.add_theme_constant_override("separation", 18)
	var mk := Style.mark()
	if mk:
		head.add_child(Style.icon_rect(mk, 40))
	var t := Style.title("Field Manual", 34)
	head.add_child(t)
	var fl := Style.flavour_label("manual", 30 if Style.culture == &"sultanate" else 26)
	fl.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	head.add_child(fl)
	var sp := Control.new()
	sp.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	head.add_child(sp)
	var close := Style.button("Close  F1", func() -> void: visible = false, 16)
	close.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	head.add_child(close)
	v.add_child(head)
	v.add_child(Style.divider())
	var cols := HBoxContainer.new()
	cols.add_theme_constant_override("separation", 40)
	cols.size_flags_vertical = Control.SIZE_EXPAND_FILL
	cols.add_child(_column("The General's Eye", COMMAND))
	cols.add_child(_column("Orders & Realm", ORDERS))
	v.add_child(cols)
	var foot := Style.label("Right-click an enemy banner to attack it · click a message to fly to it · click the minimap to look, right-click it to march.", 16, Style.TEXT_DIM, &"italic")
	foot.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	foot.custom_minimum_size.x = 1000
	v.add_child(foot)


func _column(title: String, rows: Array) -> Control:
	var v := VBoxContainer.new()
	v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	v.add_theme_constant_override("separation", 3)
	v.add_child(Style.label(title.to_upper(), 18, Style.GOLD, &"title"))
	var g := GridContainer.new()
	g.columns = 2
	g.add_theme_constant_override("h_separation", 18)
	g.add_theme_constant_override("v_separation", 3)
	for r in rows:
		g.add_child(Style.label(r[0], 18, Style.TEXT, &"body"))
		var k := Style.label(r[1], 17, Style.GOLD_BRIGHT, &"body_bold")
		g.add_child(k)
	v.add_child(g)
	return v


func _gui_input(e: InputEvent) -> void:
	if e is InputEventMouseButton and e.pressed:
		accept_event()
