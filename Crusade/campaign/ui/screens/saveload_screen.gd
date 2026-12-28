extends "res://campaign/ui/screens/screen.gd"
## Save / load dialog for campaign slots in user://saves/ (see saves.gd). Works inside the
## campaign (ui set: CampaignSimApi.save / load_state) and from the main menu (ui null: loads
## through campaign_entry.gd, which reopens the campaign scene on the save).

const Saves = preload("res://campaign/ui/saves.gd")

var save_mode := false
var _name: LineEdit
var _list: VBoxContainer
var _sel := ""
var _go: Button
var _del: Button
var _confirm: Control


func _build() -> void:
	if ui == null:
		theme = Style.theme()
	add_backdrop()
	var body := window("Save the Campaign" if save_mode else "Load a Campaign",
		"Saves are kept in your user folder" if save_mode else "Choose a chronicle to continue", Vector2(1100, 820),
		Style.mark(), "chronicle")
	if save_mode:
		var h := Kit.hbox(10)
		body.add_child(h)
		h.add_child(Style.label("Name", 19, Style.TEXT_DIM, &"roman_bold"))
		_name = LineEdit.new()
		_name.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		_name.max_length = 48
		var l := state.player() if state else null
		_name.text = ("%s, %s" % [Kit.lord_name(l), state.date_text()]) if l else "My campaign"
		_name.text_submitted.connect(func(_t: String) -> void: _do())
		h.add_child(_name)
	var inset := Kit.inset(10)
	inset.size_flags_vertical = Control.SIZE_EXPAND_FILL
	body.add_child(inset)
	_list = Kit.vbox(4)
	inset.add_child(Kit.scroll(_list))
	var foot := Kit.hbox(12)
	body.add_child(foot)
	_del = Kit.button("Delete", _delete, 18, "Delete the selected save")
	_del.custom_minimum_size = Vector2(140, 46)
	foot.add_child(_del)
	foot.add_child(Kit.expand())
	var cancel := Kit.button("Cancel", close, 18)
	cancel.custom_minimum_size = Vector2(150, 46)
	foot.add_child(cancel)
	_go = Kit.primary("Save" if save_mode else "Load", _do, 19)
	_go.custom_minimum_size = Vector2(190, 46)
	foot.add_child(_go)
	_fill()
	if save_mode:
		_name.grab_focus.call_deferred()
		_name.select_all.call_deferred()


func _fill() -> void:
	Kit.clear(_list)
	var saves := Saves.list()
	if saves.is_empty():
		_list.add_child(Style.label("No saved campaigns yet.", 18, Style.TEXT_DIM, &"italic"))
	if not save_mode and _sel == "" and not saves.is_empty():
		_sel = String(saves[0].path)
	for s: Dictionary in saves:
		_list.add_child(_row(s))
	_go.disabled = not save_mode and _sel == ""
	_del.disabled = _sel == ""


func _row(s: Dictionary) -> Control:
	var path := String(s.path)
	var m: Dictionary = s.get("meta", {})
	var sel := path == _sel
	var b := Kit.button("", _pick.bind(path, String(s.name)), 15)
	b.custom_minimum_size = Vector2(0, 76)
	b.toggle_mode = true
	b.button_pressed = sel
	var h := Kit.hbox(14)
	h.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	h.offset_left = 12
	h.offset_right = -14
	b.add_child(h)
	var cul := StringName(m.get("culture", ""))
	h.add_child(Style.icon_rect(Style.crest(cul) if cul != &"" else Style.mark(), 52))
	var v := Kit.vbox(-2)
	v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	v.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	h.add_child(v)
	v.add_child(Style.label(String(s.name), 20, Style.GOLD_BRIGHT if sel else Style.TEXT, &"title_bold"))
	var sub := ""
	if not m.is_empty():
		sub = "%s of the %s  ·  %s  ·  %d men, %d fiefs" % [String(m.get("player", "?")), String(m.get("faction", "?")),
			String(m.get("date", "")), int(m.get("men", 0)), int(m.get("fiefs", 0))]
	else:
		sub = path.get_file()
	v.add_child(Style.label(sub, 15, Style.TEXT_DIM, &"body"))
	var w := Style.label(Saves.when_text(int(s.get("modified", 0))), 15, Style.TEXT_DIM, &"italic")
	w.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	h.add_child(w)
	b.gui_input.connect(func(e: InputEvent) -> void:
		if e is InputEventMouseButton and e.double_click and e.button_index == MOUSE_BUTTON_LEFT:
			_pick(path, String(s.name))
			_do())
	return b


func _pick(path: String, label: String) -> void:
	_sel = path
	if save_mode and _name and path != Saves.AUTOSAVE and path != Saves.QUICKSAVE:
		_name.text = label
	_fill()


func _do() -> void:
	if save_mode:
		var label := _name.text.strip_edges()
		if label == "":
			return
		var path := Saves.slot_path(label)
		if FileAccess.file_exists(path) and _confirm == null:
			_ask("Overwrite “%s”?" % label, _write.bind(path, label))
			return
		_write(path, label)
	else:
		if _sel == "":
			return
		if ui:
			ui.load_from(_sel)
		else:
			var Entry = load("res://campaign/ui/campaign_entry.gd")
			Entry.load_path(_sel)


func _write(path: String, label: String) -> void:
	if ui and ui.save_to(path, label):
		close()
	elif ui == null:
		close()


func _delete() -> void:
	if _sel == "":
		return
	var p := _sel
	_ask("Delete this save?", func() -> void:
		Saves.remove(p)
		_sel = ""
		_fill())


func _ask(text: String, on_yes: Callable) -> void:
	_confirm = Control.new()
	_confirm.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_confirm.mouse_filter = Control.MOUSE_FILTER_STOP
	var dim := ColorRect.new()
	dim.color = Color(0, 0, 0, 0.5)
	dim.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_confirm.add_child(dim)
	var c := CenterContainer.new()
	c.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_confirm.add_child(c)
	var p := Kit.panel(28)
	p.custom_minimum_size = Vector2(560, 0)
	c.add_child(p)
	var v := Kit.vbox(16)
	p.add_child(v)
	var t := Style.title(text, 28)
	t.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	v.add_child(t)
	var h := Kit.hbox(14)
	h.alignment = BoxContainer.ALIGNMENT_CENTER
	v.add_child(h)
	var no := Kit.button("Cancel", _close_confirm, 19)
	no.custom_minimum_size = Vector2(160, 46)
	h.add_child(no)
	var yes := Kit.primary("Confirm", func() -> void:
		_close_confirm()
		on_yes.call(), 19)
	yes.custom_minimum_size = Vector2(160, 46)
	h.add_child(yes)
	add_child(_confirm)


func _close_confirm() -> void:
	if _confirm:
		_confirm.queue_free()
		_confirm = null


func on_escape() -> void:
	if _confirm:
		_close_confirm()
	else:
		close()


func _unhandled_input(e: InputEvent) -> void:
	# opened from the main menu there is no campaign_ui to route Esc
	if ui == null and e is InputEventKey and e.pressed and not e.echo and (e as InputEventKey).keycode == KEY_ESCAPE:
		get_viewport().set_input_as_handled()
		on_escape()
