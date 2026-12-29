extends PanelContainer
## F1 overlay: the field manual (key map as implemented).

const Style = preload("res://ui/style.gd")

const COMMAND := [
	["Pan the camera", "WASD · arrows · edge"],
	["Faster pan", "hold Shift"],
	["Rotate", "Q / E"],
	["Orbit and tilt", "Middle-drag"],
	["Zoom (towards the cursor)", "Mouse wheel"],
	["Follow the selection", "T"],
	["Cinematic orbit", "O"],
	["Fly to your keep / army", "Home"],
	["Select / box select", "Click / left-drag"],
	["Add · remove", "Shift / Ctrl + click"],
	["All of this type on screen", "Alt + click"],
	["Fight as this man", "Double-click a soldier"],
	["Whole army", "Ctrl + A"],
	["Control groups", "Ctrl+1-9 · 1-9 (twice: go)"],
	["Follow a regiment", "Double-click its card"],
]
const ORDERS := [
	["Move / attack / gather / build", "Right-click"],
	["Run there", "Double right-click"],
	["Battle line (width + facing)", "Right-drag"],
	["Line layout while dragging", "Wheel: order · wings · screen · two lines"],
	["Direction of attack", "Alt + right-drag on an enemy"],
	["March along a path", "Ctrl + right-drag"],
	["Attack-move", "Ctrl + right-click"],
	["Queue (numbered pennants)", "Shift + any order"],
	["Command wheel", "hold Tab · release"],
	["Line · column · wedge", "Z · X · V"],
	["Loose order", "L"],
	["Fire arrows (volleys left)", "Ctrl + F"],
	["Hold fire / fire at will", "F"],
	["Stance · guard", "K · G"],
	["Run / walk · halt", "R · H"],
]
const REALM := [
	["Take the field (embody)", "B"],
	["Return to command", "B / Esc (embodied)"],
	["Disband", "Delete (twice)"],
	["Next idle worker", ". (period)"],
	["Rotate a building", "Wheel / , ."],
	["Keep placing", "Shift + click"],
	["Pause", "Space / P"],
	["Game speed", "- / ="],
	["Unit roster", "F2"],
	["Floating banners", "F3"],
	["Field manual", "F1"],
	["Menu", "Esc"],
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
	cols.add_theme_constant_override("separation", 30)
	cols.size_flags_vertical = Control.SIZE_EXPAND_FILL
	cols.add_child(_column("The General's Eye", COMMAND))
	cols.add_child(_column("Orders", ORDERS))
	cols.add_child(_column("Field & Realm", REALM))
	v.add_child(cols)
	var foot := Style.label("Alt-drag an arrow into the enemy from the side you want to strike (or pull it out of him towards that side): your regiments swing wide around him and charge his flank or rear. Right-click an enemy banner to attack it · click a message to fly to it · right-click the minimap to march.", 16, Style.TEXT_DIM, &"italic")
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
		g.add_child(Style.label(r[0], 16, Style.TEXT, &"body"))
		var k := Style.label(r[1], 15, Style.GOLD_BRIGHT, &"body_bold")
		k.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		k.custom_minimum_size.x = 165
		g.add_child(k)
	v.add_child(g)
	return v


func _gui_input(e: InputEvent) -> void:
	if e is InputEventMouseButton and e.pressed:
		accept_event()
