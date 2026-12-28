extends Control
## Base of every campaign modal screen (extend by path; no class_name). Full-rect, blocks the
## map, fades in. campaign_ui.open_screen() sets `ui`, pauses time while it is open and
## resumes when the screen leaves the tree. Esc calls on_escape() (default: close).
## Screens may define refresh() (day passed / portraits ready), handle_key(e) -> bool and
## on_settlement_changed(s).

const Style = preload("res://ui/style.gd")
const Kit = preload("res://campaign/ui/kit.gd")
const PauseMenu = preload("res://ui/pause_menu.gd")

var ui                                  ## campaign_ui.gd (null when opened from the main menu)
var state: CampaignState
var sim: CampaignSimApi
var _closing := false


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_STOP
	state = ui.state if ui and ui.state else Game.campaign
	sim = Game.csim
	_build()
	modulate.a = 0.0
	var tw := create_tween()
	tw.tween_property(self, "modulate:a", 1.0, 0.16)


func _build() -> void:
	pass


func close() -> void:
	if _closing:
		return
	_closing = true
	Kit.sound(&"ui_click")
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	var tw := create_tween()
	tw.tween_property(self, "modulate:a", 0.0, 0.10)
	tw.tween_callback(queue_free)


func on_escape() -> void:
	close()


## Blurred, darkened copy of the map behind the screen.
func add_backdrop(tint := Color(0.03, 0.02, 0.015, 0.6)) -> ColorRect:
	var b := PauseMenu.make_backdrop(tint, 2.4)
	add_child(b)
	return b


## A centred ornamented window: header (crest, title, subtitle, flavour line, close button),
## divider, and a body VBox that is returned.
func window(title: String, subtitle := "", size := Vector2(1560, 900), crest: Texture2D = null,
		flavour_key := "", closable := true) -> VBoxContainer:
	var c := CenterContainer.new()
	c.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	c.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(c)
	var p := Kit.panel(26)
	p.custom_minimum_size = size
	c.add_child(p)
	var v := Kit.vbox(10)
	p.add_child(v)
	var head := Kit.hbox(16)
	v.add_child(head)
	if crest:
		head.add_child(Style.icon_rect(crest, 64))
	var tv := Kit.vbox(0)
	tv.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	tv.alignment = BoxContainer.ALIGNMENT_CENTER
	head.add_child(tv)
	tv.add_child(Style.title(title, 36))
	if subtitle != "":
		tv.add_child(Style.label(subtitle, 18, Style.TEXT_DIM, &"italic"))
	if flavour_key != "":
		var fl := Style.flavour_label(flavour_key, 26)
		if flavour_key == "realm" and state:
			var f := state.faction(state.player_faction)    # the player's own realm, in its own tongue
			if f:
				fl.free()
				fl = Kit.realm_flavour(f.key, f.culture, 26)
		fl.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		head.add_child(fl)
	if closable:
		var x := Kit.close_button(close)
		x.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
		head.add_child(x)
	v.add_child(Style.divider(0.85))
	var body := Kit.vbox(12)
	body.size_flags_vertical = Control.SIZE_EXPAND_FILL
	v.add_child(body)
	return body


func toast(text: String, kind: StringName = &"info") -> void:
	if ui and ui.hud:
		ui.hud.notify(text, kind)


func me() -> Party:
	return state.player_party() if state else null
