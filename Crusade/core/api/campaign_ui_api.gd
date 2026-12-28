class_name CampaignUiApi
extends CanvasLayer
## Campaign HUD and screens (date, purse, resources, speed, party and fief screens,
## Age-of-Empires style construction, recruitment, encounter menu, kingdom/diplomacy, save/load).
## Real module: res://campaign/ui/campaign_ui.gd. This base is a bare working fallback.

var state: CampaignState
var _label: Label
var _enc: VBoxContainer


func build(s: CampaignState) -> void:
	state = s
	_label = Label.new()
	_label.position = Vector2(16, 12)
	add_child(_label)
	if Game.csim:
		Game.csim.encounter_started.connect(show_encounter)


func _process(_dt: float) -> void:
	if state and _label:
		var p := state.player_party()
		var l := state.player()
		_label.text = "%s   purse %d   men %d   (fallback UI)" % [state.date_text(), int(l.gold) if l else 0, p.size() if p else 0]


func _unhandled_input(e: InputEvent) -> void:
	if e is InputEventMouseButton and e.pressed and e.button_index == MOUSE_BUTTON_RIGHT and Game.cmap and Game.csim and state:
		var hit := Game.cmap.pick(e.position)
		var me := state.player_party()
		if me and not hit.is_empty():
			if hit.kind == &"party" and state.party(hit.id):
				Game.csim.engage(me, state.party(hit.id))
			elif hit.kind == &"settlement" and state.settlement(hit.id):
				Game.csim.enter(me, state.settlement(hit.id))
			else:
				Game.csim.move_to(me, hit.pos)


## The player's party met hostiles: offer Fight (RTS), Pitched battle, Auto-resolve, Retreat.
func show_encounter(enc: Dictionary) -> void:
	if _enc:
		_enc.queue_free()
	_enc = VBoxContainer.new()
	_enc.position = Vector2(40, 80)
	add_child(_enc)
	var t := Label.new()
	t.text = "Encounter: %s" % String(enc.get("kind", &"field"))
	_enc.add_child(t)
	for o in [["Fight (build and command)", &"conquest"], ["Pitched battle", &"field"], ["Auto-resolve", &"auto"], ["Retreat", &"retreat"]]:
		var b := Button.new()
		b.text = o[0]
		var mode: StringName = o[1]
		b.pressed.connect(func() -> void:
			_enc.queue_free()
			_enc = null
			CampaignBridge.choose(enc, mode))
		_enc.add_child(b)


func refresh() -> void:
	pass
