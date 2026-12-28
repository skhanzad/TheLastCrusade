extends "res://campaign/ui/screens/screen.gd"
## Campaign escape menu: resume, save, load, new campaign, settings (ui/settings_panel.gd),
## quit to the main menu or the desktop (with a "save first?" confirmation).

const SettingsPanel = preload("res://ui/settings_panel.gd")
const Saves = preload("res://campaign/ui/saves.gd")

var _main: PanelContainer
var _settings: Control
var _confirm: Control


func _build() -> void:
	add_backdrop()
	var c := CenterContainer.new()
	c.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	c.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(c)
	_main = Kit.panel(34)
	_main.custom_minimum_size = Vector2(500, 0)
	c.add_child(_main)
	var v := Kit.vbox(12)
	_main.add_child(v)
	var f := state.faction(state.player_faction) if state else null
	var crest := Style.icon_rect(Kit.crest_of(state, f.id) if f else Style.crest(&"crusader"), 100)
	crest.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	v.add_child(crest)
	var t := Style.title("The Campaign", 42)
	t.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	v.add_child(t)
	var fl := Style.flavour_label("pause", 24)
	fl.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	v.add_child(fl)
	if state:
		var l := state.player()
		var sl := Style.label("%s  ·  %s" % [Kit.lord_name(l), state.date_text()], 18, Style.TEXT_DIM, &"italic")
		sl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		v.add_child(sl)
	v.add_child(Style.divider(0.8))
	var items := [["Resume", close], ["Save Game", func() -> void: ui.open_saveload(true)],
		["Load Game", func() -> void: ui.open_saveload(false)], ["New Campaign", func() -> void: ui.open_new_campaign()],
		["Settings", _open_settings],
		["Quit to Main Menu", _ask.bind("Leave the campaign?", "Progress since your last save will be lost.", _quit_menu)],
		["Quit to Desktop", _ask.bind("Quit the game?", "Progress since your last save will be lost.", _quit_desktop)]]
	for it: Array in items:
		var b := Kit.button(String(it[0]), it[1], 21)
		b.custom_minimum_size = Vector2(400, 52)
		b.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
		v.add_child(b)
		if it[0] == "Resume":
			Style.make_primary(b)
	var hint := Style.label("Esc to resume  ·  F5 quick save  ·  F9 quick load", 15, Style.TEXT_DIM, &"italic")
	hint.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	v.add_child(hint)


func on_escape() -> void:
	if _confirm:
		_close_confirm()
	elif _settings:
		(_settings as Object).call("close")
	else:
		close()


func _open_settings() -> void:
	if _settings:
		return
	_main.visible = false
	var c := CenterContainer.new()
	c.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(c)
	_settings = SettingsPanel.new()
	c.add_child(_settings)
	_settings.connect("closed", func() -> void:
		c.queue_free()
		_settings = null
		_main.visible = true)


func _ask(title: String, body: String, on_yes: Callable) -> void:
	if _confirm:
		return
	_confirm = Control.new()
	_confirm.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_confirm.mouse_filter = Control.MOUSE_FILTER_STOP
	var dim := ColorRect.new()
	dim.color = Color(0, 0, 0, 0.55)
	dim.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_confirm.add_child(dim)
	var c := CenterContainer.new()
	c.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_confirm.add_child(c)
	var p := Kit.panel(30)
	p.custom_minimum_size = Vector2(640, 0)
	c.add_child(p)
	var v := Kit.vbox(14)
	p.add_child(v)
	var t := Style.title(title, 30)
	t.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	v.add_child(t)
	var l := Kit.wrap(body, 19, Style.TEXT, &"body")
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	v.add_child(l)
	var h := Kit.hbox(14)
	h.alignment = BoxContainer.ALIGNMENT_CENTER
	v.add_child(h)
	var cancel := Kit.button("Cancel", _close_confirm, 19)
	cancel.custom_minimum_size = Vector2(160, 48)
	h.add_child(cancel)
	var save_quit := Kit.button("Save and quit", func() -> void:
		if ui:
			ui.save_to(Saves.AUTOSAVE, "Autosave")
		on_yes.call(), 19)
	save_quit.custom_minimum_size = Vector2(190, 48)
	h.add_child(save_quit)
	var yes := Kit.primary("Quit", on_yes, 19)
	yes.custom_minimum_size = Vector2(160, 48)
	h.add_child(yes)
	add_child(_confirm)


func _close_confirm() -> void:
	if _confirm:
		_confirm.queue_free()
		_confirm = null


func _quit_menu() -> void:
	if ui:
		ui.close_all()
	Game.to_menu()


func _quit_desktop() -> void:
	get_tree().quit(0)
