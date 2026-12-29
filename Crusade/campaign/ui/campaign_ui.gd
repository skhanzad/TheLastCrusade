extends CampaignUiApi
## Grand-campaign UI (Bannerlord overworld + Age-of-Empires fief management), themed by the
## player's culture through res://ui/style.gd.
##   HUD (hud.gd): lord plaque, purse/supplies/fief stock bar, calendar + time controls, order
##     status, quick buttons, notification feed and proclamations.
##   Map (overlay.gd, map_tip.gd): nameplates, route + hover path preview with ETA, hover cards;
##     left click travels / enters / attacks, right click opens the order menu, double click
##     focuses the camera.
##   Screens (screens/*.gd): settlement (construction, recruitment, garrison, raid/besiege),
##     party, encounter + battle result, kingdom / fiefs / encyclopedia, escape menu, save/load.
## Keys: Space pause, 1/2/3 speed, P party, F fiefs, K kingdom, L lords, C centre, H halt,
##   N nameplates, F5 quick save, F9 quick load, Esc menu / close.
## Dev: --cui-page hud|fief|fief_enemy|village|party|encounter|siege|result|kingdom|fiefs|lords|
##   new|menu|save|load|tip|orders   --cui-culture crusader|sultanate (theme override)

const Style = preload("res://ui/style.gd")
const Kit = preload("res://campaign/ui/kit.gd")
const Saves = preload("res://campaign/ui/saves.gd")
const Hud = preload("res://campaign/ui/hud.gd")
const Overlay = preload("res://campaign/ui/overlay.gd")
const MapTip = preload("res://campaign/ui/map_tip.gd")
const Portraits = preload("res://ui/portraits.gd")
const FiefScreen = preload("res://campaign/ui/screens/fief_screen.gd")
const PartyScreen = preload("res://campaign/ui/screens/party_screen.gd")
const EncounterScreen = preload("res://campaign/ui/screens/encounter_screen.gd")
const ResultScreen = preload("res://campaign/ui/screens/result_screen.gd")
const KingdomScreen = preload("res://campaign/ui/screens/kingdom_screen.gd")
const MenuScreen = preload("res://campaign/ui/screens/menu_screen.gd")
const SaveLoadScreen = preload("res://campaign/ui/screens/saveload_screen.gd")
const NewCampaign = preload("res://campaign/ui/screens/new_campaign.gd")

const HOVER_EVERY := 0.06
const PREVIEW_EVERY := 0.22
const CLICK_SLOP := 8.0

var sim: CampaignSimApi
var root: Control
var hud: Control
var overlay: Control
var tip: Control
var portraits: Node
var culture: StringName = &"crusader"
var _screens: Control
var _stack: Array[Control] = []
var _ctx: Control
var _press := {}                        ## mouse button -> press position
var _hover := {}
var _hover_t := 0.0
var _last_mouse := Vector2(-1, -1)
var _preview_t := 0.0
var _preview_from := Vector2.INF
var _preview_to := Vector2.INF
var _last_speed := 1.0                  ## last running speed (for Space)
var _pause_depth := 0
var _speed_saved := 1.0
var _snap := {}                         ## party id -> [{unit, count, wounded}] before a battle
var _snap_meta := {}                    ## party id -> {name, faction, leader}
var _shown_enc := {}
var _arrived_at := -1
var _in_settlement := -1
var _owners := {}                       ## settlement id -> faction id (to announce captures)


# =============================================================================
# Lifecycle
# =============================================================================
func build(s: CampaignState) -> void:
	state = s
	sim = Game.csim
	layer = 5
	var pf := s.faction(s.player_faction) if s else null
	culture = pf.culture if pf else &"crusader"
	if Game.args.has("cui-culture"):
		culture = StringName(Game.arg("cui-culture"))
	Style.use_culture(culture)
	root = Control.new()
	root.name = "CampaignUIRoot"
	root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.theme = Style.theme()
	add_child(root)
	portraits = Portraits.new()
	portraits.name = "Portraits"
	add_child(portraits)
	portraits.portrait_ready.connect(_on_portrait)
	overlay = Overlay.new()
	overlay.ui = self
	root.add_child(overlay)
	hud = Hud.new()
	hud.ui = self
	root.add_child(hud)
	_screens = Control.new()
	_screens.name = "Screens"
	_screens.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_screens.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(_screens)
	tip = MapTip.new()
	tip.ui = self
	root.add_child(tip)
	if sim:
		sim.encounter_started.connect(show_encounter)
		sim.encounter_resolved.connect(_on_resolved)
		sim.settlement_changed.connect(_on_settlement_changed)
		sim.war_declared.connect(_on_war)
		sim.peace_made.connect(_on_peace)
		sim.party_destroyed.connect(_on_party_destroyed)
		sim.message.connect(_on_message)
		sim.day_passed.connect(_on_day)
		_last_speed = sim.speed if sim.speed > 0.0 else 1.0
	for st in s.settlements:
		_owners[st.id] = st.faction
	# a battle result about to be applied (campaign_root applies it right after build)
	var pending: Dictionary = s.user.get("pending_result", {})
	if not pending.is_empty():
		_snapshot_result(pending)
	Game.args.erase("campaign-load")     # consumed by campaign_root; a later new campaign must not reload it
	_after_build.call_deferred()


func _after_build() -> void:
	if state == null:
		return
	if not state.encounter.is_empty() and _stack.is_empty():
		show_encounter(state.encounter)
	if Game.args.has("cui-bake-thumbs"):
		_bake_thumbs()
	elif Game.args.has("cui-page"):
		_dev_page(Game.arg("cui-page"))
	elif state.day < 0.05 and not state.user.has("cui_welcomed"):
		state.user["cui_welcomed"] = true
		var l := state.player()
		var home := state.settlement(l.fiefs[0]) if l and not l.fiefs.is_empty() else null
		hud.proclaim(Style.flavour("year") if Style.flavour("year") != "" else "Anno Domini 1187",
			("You hold %s. Grow it, raise an army, and ride." % home.name) if home else "Raise an army and ride.", &"good")


## Dev: render every building thumbnail the settlement screen uses (both cultures) through
## ui/portraits.gd one at a time, with time stopped, into assets/generated/ui/campaign/bld_<Type>.png,
## then quit. Prints CUI_THUMB lines. Import the PNGs with tools/import.sh afterwards.
func _bake_thumbs() -> void:
	if sim:
		sim.speed = 0.0
	var keys := {}
	for cul: StringName in FiefScreen.THUMBS:
		var t: Dictionary = FiefScreen.THUMBS[cul]
		for k: StringName in t:
			keys[t[k]] = true
	var dir := ProjectSettings.globalize_path(Kit.ART)
	for key: StringName in keys:
		var tex: Texture2D = portraits.building_tex(key)
		var frames := 0
		while tex == null and frames < 900:
			await get_tree().process_frame
			tex = portraits.building_tex(key)
			frames += 1
		if tex:
			var img := tex.get_image()
			img.save_png(dir + "bld_%s.png" % key)
			print("CUI_THUMB %s %dx%d" % [key, img.get_width(), img.get_height()])
		else:
			print("CUI_THUMB %s failed" % key)
	get_tree().quit(0)


func refresh() -> void:
	if hud:
		hud.refresh()
	var top := _top()
	if top and top.has_method("refresh"):
		top.call("refresh")


# =============================================================================
# Time
# =============================================================================
func current_speed() -> float:
	return sim.speed if sim else 0.0


func set_speed(v: float) -> void:
	if sim == null:
		return
	if _pause_depth > 0:
		_speed_saved = v
		return
	sim.speed = v
	if v > 0.0:
		_last_speed = v
	Kit.sound(&"ui_click")


func toggle_pause() -> void:
	set_speed(_last_speed if current_speed() <= 0.0 else 0.0)


func _pause_push() -> void:
	if sim == null:
		return
	if _pause_depth == 0:
		_speed_saved = sim.speed
		sim.speed = 0.0
	_pause_depth += 1


func _pause_pop() -> void:
	if sim == null or _pause_depth <= 0:
		return
	_pause_depth -= 1
	if _pause_depth == 0:
		sim.speed = _speed_saved


# =============================================================================
# Screens
# =============================================================================
func _top() -> Control:
	while not _stack.is_empty() and not is_instance_valid(_stack[_stack.size() - 1]):
		_stack.pop_back()
	return _stack[_stack.size() - 1] if not _stack.is_empty() else null


func screen_open() -> bool:
	return _top() != null


## Open a modal screen. exclusive: close every other screen first (main screens replace
## each other; dialogs such as save/load stack on top).
func open_screen(scr: Control, exclusive := true) -> Control:
	if exclusive:
		close_all()
	_close_ctx()
	tip.hide_tip()
	overlay.preview = PackedVector2Array()
	scr.set("ui", self)
	_stack.append(scr)
	_pause_push()
	scr.tree_exiting.connect(_on_screen_gone.bind(scr), CONNECT_ONE_SHOT)
	_screens.add_child(scr)
	return scr


func _on_screen_gone(scr: Control) -> void:
	if scr in _stack:
		_stack.erase(scr)
		_pause_pop()
		if hud:
			hud.refresh()


func close_all() -> void:
	for scr in _stack.duplicate():
		if is_instance_valid(scr):
			_screens.remove_child(scr)
			scr.queue_free()
	# tree_exiting already popped them
	_stack.clear()
	if _pause_depth > 0:
		_pause_depth = 1
		if sim != null:
			_pause_pop()
		_pause_depth = 0


func open_party() -> void:
	if state and state.player_party():
		open_screen(PartyScreen.new())


func open_kingdom(tab := 0) -> void:
	var k := KingdomScreen.new()
	k.tab = tab
	open_screen(k)


func open_fief(s: Settlement, remote := false) -> void:
	if s == null:
		return
	var f := FiefScreen.new()
	f.settlement = s
	f.remote = remote
	open_screen(f)


func open_menu() -> void:
	open_screen(MenuScreen.new(), false)


func open_saveload(save_mode: bool) -> void:
	var d := SaveLoadScreen.new()
	d.save_mode = save_mode
	open_screen(d, false)


func open_new_campaign() -> void:
	var d := NewCampaign.new()
	open_screen(d, false)


## The player's party met hostiles: the encounter menu.
func show_encounter(enc: Dictionary) -> void:
	if enc.is_empty() or state == null:
		return
	_shown_enc = enc
	_snapshot_encounter(enc)
	var e := EncounterScreen.new()
	e.enc = enc
	open_screen(e)
	Kit.sound(&"alert")


func _on_resolved(res: Dictionary) -> void:
	var involved := false
	var me := state.player_party() if state else null
	if not _shown_enc.is_empty() and int(res.get("encounter", -2)) == int(_shown_enc.get("id", -3)):
		involved = true
	for side: Dictionary in res.get("sides", []):
		for t: Dictionary in side.get("troops_left", []):
			if me and int(t.get("party", -1)) == me.id:
				involved = true
	if not involved and not _snap.is_empty() and int(res.get("encounter", -2)) == int(_snap_meta.get("enc", -3)):
		involved = true
	# close the encounter menu whoever answered it
	for scr in _stack.duplicate():
		if is_instance_valid(scr) and scr.get_script() == EncounterScreen:
			scr.queue_free()
	if not involved:
		return
	var r := ResultScreen.new()
	r.result = res
	r.before = _snap.duplicate(true)
	r.before_meta = _snap_meta.duplicate(true)
	r.enc = _shown_enc.duplicate()
	_shown_enc = {}
	open_screen(r)


func _snapshot_encounter(enc: Dictionary) -> void:
	_snap.clear()
	_snap_meta = {"enc": int(enc.get("id", -1))}
	for pid in enc.get("attackers", []) + enc.get("defenders", []):
		_snap_party(int(pid))


func _snapshot_result(res: Dictionary) -> void:
	_snap.clear()
	_snap_meta = {"enc": int(res.get("encounter", -1))}
	for side: Dictionary in res.get("sides", []):
		for t: Dictionary in side.get("troops_left", []):
			var pid := int(t.get("party", -1))
			if not _snap.has(pid):
				_snap_party(pid)
	var enc: Dictionary = state.encounter
	if not enc.is_empty():
		_shown_enc = enc.duplicate()
		for pid in enc.get("attackers", []) + enc.get("defenders", []):
			if not _snap.has(int(pid)):
				_snap_party(int(pid))


func _snap_party(pid: int) -> void:
	var p := state.party(pid)
	if p == null:
		return
	var list := []
	for t: Dictionary in p.troops:
		list.append({"unit": t.get("unit", &""), "count": int(t.get("count", 0)), "wounded": int(t.get("wounded", 0))})
	_snap[pid] = list
	_snap_meta[pid] = {"name": Kit.party_label(state, p), "faction": p.faction, "leader": p.leader}


# =============================================================================
# Orders and helpers used by the screens
# =============================================================================
func me() -> Party:
	return state.player_party() if state else null


func halt() -> void:
	var p := me()
	if p and sim:
		sim.move_to(p, p.pos)
		Kit.sound(&"ui_click")


func center_on_party() -> void:
	var p := me()
	if p and Game.cmap:
		Game.cmap.focus(p.pos)
		Game.cmap.follow(p.id)


func look_at_map(pos: Vector2) -> void:
	if Game.cmap:
		Game.cmap.follow(-1)
		Game.cmap.focus(pos)


## Most men the party's lord may lead (0 = unknown). The simulation's party_limit takes the Lord.
func party_limit(p: Party) -> int:
	if p == null or sim == null or not sim.has_method("party_limit"):
		return 0
	var l := state.lord(p.leader) if state else null
	return int(sim.call("party_limit", l)) if l else 0


## Ride to / enter / attack whatever is at a map hit.
func travel(hit: Dictionary) -> void:
	var p := me()
	if p == null or sim == null or hit.is_empty():
		return
	match hit.get("kind", &""):
		&"party":
			var o := state.party(int(hit.id))
			if o and o != p:
				sim.engage(p, o)
		&"settlement":
			var s := state.settlement(int(hit.id))
			if s:
				if p.pos.distance_to(s.pos) < 3.0:
					open_fief(s)
				else:
					sim.enter(p, s)
		_:
			sim.move_to(p, hit.get("pos", p.pos))
	Kit.sound(&"ui_click")


func besiege(s: Settlement) -> void:
	if me() and sim:
		sim.besiege(me(), s)


func raid(s: Settlement) -> void:
	if me() and sim:
		sim.raid(me(), s)


## Follow a party: an army leader of your realm is joined (join_army), anyone else is shadowed;
## hostile parties are pursued.
func follow(o: Party) -> void:
	var p := me()
	if p == null or sim == null or o == null or o == p:
		return
	if Kit.is_hostile(state, o.faction):
		sim.engage(p, o)
	elif o.faction == p.faction and o.kind == &"lord" and sim.has_method("join_army"):
		if not bool(sim.call("join_army", p, o)):
			hud.notify("%s will not have you in his army." % o.name, &"warn")
	elif sim.has_method("follow"):
		sim.call("follow", p, o)
	elif sim.has_method("chase"):
		sim.call("chase", p, o)    # shadowing a friendly party never starts a fight
	else:
		sim.move_to(p, o.pos)


func save_to(path: String, label := "") -> bool:
	if sim == null:
		return false
	Saves.ensure_dir()
	var ok := sim.save(path)
	if ok:
		Saves.write_meta(path, state, label)
		hud.notify("Campaign saved: %s" % (label if label != "" else path.get_file().get_basename()), &"good")
	else:
		hud.notify("Could not save: the campaign simulation does not support saving yet.", &"bad")
	return ok


func load_from(path: String) -> void:
	if sim == null or not FileAccess.file_exists(path):
		hud.notify("That save no longer exists.", &"bad")
		return
	var st := sim.load_state(path)
	if st == null:
		hud.notify("Could not load %s." % path.get_file(), &"bad")
		return
	close_all()
	Game.start_campaign(st)


func quick_save() -> void:
	save_to(Saves.QUICKSAVE, "Quick save")


func quick_load() -> void:
	if FileAccess.file_exists(Saves.QUICKSAVE):
		load_from(Saves.QUICKSAVE)
	else:
		hud.notify("No quick save yet (F5 saves).", &"info")


func hover_settlement() -> int:
	return int(_hover.get("id", -1)) if _hover.get("kind", &"") == &"settlement" else -1


func hover_party() -> int:
	return int(_hover.get("id", -1)) if _hover.get("kind", &"") == &"party" else -1


# =============================================================================
# Signals
# =============================================================================
func _on_message(text: String, kind: StringName, pos: Vector2) -> void:
	if hud:
		hud.notify(text, kind, pos if pos != Vector2.ZERO else Vector2.INF)


func _on_war(a: int, b: int) -> void:
	var pf := state.player_faction
	var an := Kit.faction_name(state, a)
	var bn := Kit.faction_name(state, b)
	if a == pf or b == pf:
		hud.proclaim("War!", "%s has declared war on %s." % [an, bn], &"war")
	hud.notify("%s declares war on %s." % [an, bn], &"war")


func _on_peace(a: int, b: int) -> void:
	var pf := state.player_faction
	var an := Kit.faction_name(state, a)
	var bn := Kit.faction_name(state, b)
	if a == pf or b == pf:
		hud.proclaim("Peace", "%s and %s have made peace." % [an, bn], &"good")
	hud.notify("%s and %s make peace." % [an, bn], &"good")


func _on_settlement_changed(s: Settlement) -> void:
	if s == null:
		return
	var was: int = _owners.get(s.id, s.faction)
	if was != s.faction:
		_owners[s.id] = s.faction
		var pf := state.player_faction
		var who := Kit.faction_name(state, s.faction)
		if s.faction == pf:
			hud.proclaim("%s is ours!" % s.name, "%s now flies the banner of %s." % [s.name, who], &"good")
		elif was == pf:
			hud.proclaim("%s has fallen" % s.name, "%s has been taken by %s." % [s.name, who], &"bad")
		else:
			hud.notify("%s has been taken by %s." % [s.name, who], &"war", s.pos)
	var top := _top()
	if top and top.has_method("on_settlement_changed"):
		top.call("on_settlement_changed", s)


func _on_party_destroyed(p: Party) -> void:
	if p == null or p.leader < 0 or state == null:
		return
	var l := state.lord(p.leader)
	if l and not l.is_player:
		hud.notify("%s's warband has been destroyed." % Kit.lord_name(l), &"war" if Kit.is_hostile(state, p.faction) else &"bad", p.pos)


func _on_day(_d: int) -> void:
	var t0 := Time.get_ticks_usec()
	refresh()
	if Game.args.has("cbench"):
		print("CBENCH ui day refresh %.2f ms" % ((Time.get_ticks_usec() - t0) / 1000.0))


func _on_portrait(_key: StringName) -> void:
	refresh()


# =============================================================================
# Map input
# =============================================================================
var _dev_hold := false          ## dev pages (tip/orders): keep the staged hover card / menu


var _trace_t := 0.0
var _trace_n := 0


func _process(dt: float) -> void:
	if Game.args.has("cui-trace"):
		_trace_t += dt
		_trace_n += 1
		if _trace_t >= 1.0:
			print("CUI_TRACE frames=%d day=%.3f speed=%.1f enc=%s screens=%d" % [_trace_n, state.day if state else -1.0,
				sim.speed if sim else -1.0, str(not state.encounter.is_empty()) if state else "-", _stack.size()])
			_trace_t = 0.0
			_trace_n = 0
	if state == null:
		return
	_watch_settlement()
	if screen_open() or _dev_hold:
		return
	var mouse := get_viewport().get_mouse_position()
	var over_ui := get_viewport().gui_get_hovered_control() != null
	var inside := root.get_viewport_rect().grow(-2.0).has_point(mouse)
	if over_ui or _ctx != null or not inside:
		if not _hover.is_empty() or tip.visible:
			_hover = {}
			tip.hide_tip()
			overlay.preview = PackedVector2Array()
		return
	_hover_t += dt
	_preview_t += dt
	if _hover_t >= HOVER_EVERY and (mouse.distance_to(_last_mouse) > 1.5 or _hover_t > 0.4):
		_hover_t = 0.0
		_last_mouse = mouse
		_hover = Game.cmap.pick(mouse) if Game.cmap else {}
		tip.show_for(_hover, mouse)
	_update_preview(mouse)


func _update_preview(mouse: Vector2) -> void:
	var p := me()
	if p == null or Game.cmap == null or _hover.is_empty() or (_hover.get("kind") == &"party" and int(_hover.id) == p.id):
		overlay.preview = PackedVector2Array()
		return
	var to: Vector2 = _hover.get("pos", p.pos)
	if _hover.get("kind") == &"settlement":
		var s := state.settlement(int(_hover.id))
		if s:
			to = s.pos
	elif _hover.get("kind") == &"party":
		var o := state.party(int(_hover.id))
		if o:
			to = o.pos
	overlay.preview_at = mouse
	if _preview_t < PREVIEW_EVERY and to.distance_to(_preview_to) < 1.0:
		return
	_preview_t = 0.0
	_preview_to = to
	_preview_from = p.pos
	var path := Game.cmap.find_path(p.pos, to)
	if path.size() < 2:
		overlay.preview = PackedVector2Array()
		overlay.preview_text = "No route"
		return
	var km := 0.0
	for i in range(1, path.size()):
		km += path[i - 1].distance_to(path[i])
	overlay.preview = path
	overlay.preview_text = "%d km  ·  %s" % [int(round(km)), Kit.days_text(km / Kit.party_speed(p))]


func _watch_settlement() -> void:
	var p := me()
	if p == null:
		return
	if p.state == &"in_settlement" and p.settlement >= 0:
		if p.settlement != _in_settlement:
			_in_settlement = p.settlement
			_arrived_at = p.settlement
			if state.encounter.is_empty():
				open_fief(state.settlement(p.settlement))
		return
	_in_settlement = -1
	if _arrived_at >= 0:
		var a := state.settlement(_arrived_at)
		if a == null or p.pos.distance_to(a.pos) > 4.0:
			_arrived_at = -1
	if p.target.get("kind", &"") == &"settlement" and not screen_open() and state.encounter.is_empty():
		var s := state.settlement(int(p.target.get("id", -1)))
		if s and s.id != _arrived_at and p.pos.distance_to(s.pos) < 1.5:
			_arrived_at = s.id
			open_fief(s)


func _input(e: InputEvent) -> void:
	# Esc and screen hotkeys go to the topmost screen first
	if not (e is InputEventKey) or not e.pressed or e.echo:
		return
	var k := e as InputEventKey
	if _ctx != null and k.keycode == KEY_ESCAPE:
		_close_ctx()
		get_viewport().set_input_as_handled()
		return
	var top := _top()
	if top == null:
		return
	if top.has_method("handle_key") and bool(top.call("handle_key", k)):
		get_viewport().set_input_as_handled()
		return
	if k.keycode == KEY_ESCAPE:
		if top.has_method("on_escape"):
			top.call("on_escape")
		else:
			top.queue_free()
		get_viewport().set_input_as_handled()


func _unhandled_input(e: InputEvent) -> void:
	if state == null or screen_open():
		return
	if e is InputEventMouseButton:
		var mb := e as InputEventMouseButton
		if mb.button_index != MOUSE_BUTTON_LEFT and mb.button_index != MOUSE_BUTTON_RIGHT:
			return
		if mb.pressed:
			_press[mb.button_index] = mb.position
			if mb.double_click and mb.button_index == MOUSE_BUTTON_LEFT and Game.cmap:
				var hit := Game.cmap.pick(mb.position)
				if not hit.is_empty():
					look_at_map(hit.get("pos", Vector2.ZERO))
		elif _press.has(mb.button_index):
			var from: Vector2 = _press[mb.button_index]
			_press.erase(mb.button_index)
			if from.distance_to(mb.position) <= CLICK_SLOP and Game.cmap:
				var hit := Game.cmap.pick(mb.position)
				if mb.button_index == MOUSE_BUTTON_LEFT:
					_close_ctx()
					_left_click(hit)
				else:
					_open_ctx(hit, mb.position)
				get_viewport().set_input_as_handled()
	elif e is InputEventKey and e.pressed and not e.echo:
		var k := (e as InputEventKey).keycode
		var handled := true
		match k:
			KEY_SPACE: toggle_pause()
			KEY_1: set_speed(1.0)
			KEY_2: set_speed(3.0)
			KEY_3: set_speed(6.0)
			KEY_P: open_party()
			KEY_F: open_kingdom(2)
			KEY_K: open_kingdom(0)
			KEY_L: open_kingdom(3)
			KEY_C, KEY_HOME: center_on_party()
			KEY_H: halt()
			KEY_N: overlay.show_plates = not overlay.show_plates
			KEY_F5: quick_save()
			KEY_F9: quick_load()
			KEY_ESCAPE: open_menu()
			_: handled = false
		if handled:
			get_viewport().set_input_as_handled()


func _left_click(hit: Dictionary) -> void:
	if hit.is_empty():
		return
	var p := me()
	if hit.get("kind") == &"party" and p and int(hit.id) == p.id:
		center_on_party()
		return
	travel(hit)


# =============================================================================
# Order menu (right click)
# =============================================================================
func _open_ctx(hit: Dictionary, at: Vector2) -> void:
	_close_ctx()
	var p := me()
	if p == null or hit.is_empty():
		return
	var items := []        # [label, glyph, callable, enabled, tip]
	var title := ""
	var sub := ""
	match hit.get("kind", &""):
		&"party":
			var o := state.party(int(hit.id))
			if o == null:
				return
			title = Kit.party_label(state, o)
			var rel := Kit.relation(state, o.faction, o.leader)
			sub = Kit.relation_text(rel)
			if o == p:
				items.append(["Halt here", "■", halt, true, ""])
				items.append(["Party screen", "⚔", open_party, true, ""])
			else:
				var hostile := rel == &"enemy" or rel == &"bandit"
				items.append(["Attack" if hostile else "Ride to them", "⚔" if hostile else "➜",
					func() -> void: sim.engage(p, o), true, ""])
				items.append(["Follow", "➶", follow.bind(o), true, "Shadow this party"])
				var l := state.lord(o.leader) if o.leader >= 0 else null
				if l:
					items.append(["About %s" % Kit.lord_name(l), "☰", func() -> void:
						var ks := KingdomScreen.new()
						ks.tab = 3
						ks.focus_lord = l.id
						open_screen(ks), true, ""])
		&"settlement":
			var s := state.settlement(int(hit.id))
			if s == null:
				return
			title = s.name
			var rel := Kit.relation(state, s.faction, s.owner)
			sub = "%s  ·  %s" % [Kit.kind_name(s), Kit.relation_text(rel)]
			var near := p.pos.distance_to(s.pos) < 3.0
			if rel == &"enemy":
				if s.is_fief():
					items.append(["Besiege", "♜", besiege.bind(s), true, "March there and lay siege"])
				else:
					items.append(["Raid", "♨", raid.bind(s), true, "Burn and loot the village (food and gold, but war crimes anger its lord)"])
				items.append(["March to", "➜", func() -> void: sim.move_to(p, s.pos), true, ""])
			else:
				items.append(["Enter" if near else "Travel and enter", "⌂", travel.bind({"kind": &"settlement", "id": s.id, "pos": s.pos}), true, ""])
			items.append(["Details", "☰", open_fief.bind(s, true), true, "Inspect this settlement"])
		_:
			title = "Open country"
			sub = Kit.terrain_text(Game.cmap.terrain_at(hit.get("pos", Vector2.ZERO))) if Game.cmap else ""
			items.append(["Travel here", "➜", func() -> void: sim.move_to(p, hit.get("pos", p.pos)), true, ""])
	items.append(["Look here", "◎", look_at_map.bind(hit.get("pos", Vector2.ZERO)), true, "Centre the camera"])
	_ctx = _build_ctx(title, sub, items)
	root.add_child(_ctx)
	_ctx.reset_size()
	var vp := root.get_viewport_rect().size
	var pos := at + Vector2(6, 6)
	var menu: Control = _ctx.get_child(1)
	menu.reset_size()
	if pos.x + menu.size.x > vp.x - 8:
		pos.x = at.x - menu.size.x - 6
	if pos.y + menu.size.y > vp.y - 8:
		pos.y = vp.y - menu.size.y - 8
	menu.position = pos
	tip.hide_tip()
	Kit.sound(&"ui_click")


func _build_ctx(title: String, sub: String, items: Array) -> Control:
	var holder := Control.new()
	holder.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	holder.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var catcher := Control.new()
	catcher.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	catcher.mouse_filter = Control.MOUSE_FILTER_STOP
	catcher.gui_input.connect(func(e: InputEvent) -> void:
		if e is InputEventMouseButton and e.pressed:
			_close_ctx())
	holder.add_child(catcher)
	var p := Kit.panel(12)
	p.custom_minimum_size = Vector2(250, 0)
	holder.add_child(p)
	var v := Kit.vbox(3)
	p.add_child(v)
	var t := Style.label(title, 19, Style.GOLD_BRIGHT, &"title_bold")
	v.add_child(t)
	if sub != "":
		v.add_child(Style.label(sub, 14, Style.TEXT_DIM, &"italic"))
	v.add_child(Style.divider(0.6))
	for it: Array in items:
		var cb: Callable = it[2]
		var b := Kit.button("", func() -> void:
			_close_ctx()
			cb.call(), 17, String(it[4]))
		b.alignment = HORIZONTAL_ALIGNMENT_LEFT
		b.disabled = not bool(it[3])
		b.custom_minimum_size = Vector2(0, 38)
		b.text = "  " + String(it[0])
		b.flat = true
		var g := Style.label(String(it[1]), 16, Style.GOLD, &"symbols")
		g.position = Vector2(8, 8)
		b.add_child(g)
		b.text = "      " + String(it[0])
		v.add_child(b)
	return holder


func _close_ctx() -> void:
	if _ctx:
		_ctx.queue_free()
		_ctx = null


# =============================================================================
# Dev pages for screenshots (--cui-page)
# =============================================================================
func _dev_page(page: String) -> void:
	var p := me()
	var l := state.player()
	var mine: Settlement = state.settlement(l.fiefs[0]) if l and not l.fiefs.is_empty() else null
	var foe_fief: Settlement = null
	var foe_village: Settlement = null
	var foe_party: Party = null
	for s in state.settlements:
		if Kit.is_hostile(state, s.faction):
			if s.is_fief() and (foe_fief == null or (p and s.pos.distance_to(p.pos) < foe_fief.pos.distance_to(p.pos))):
				foe_fief = s
			elif not s.is_fief() and foe_village == null:
				foe_village = s
	for o in state.parties:
		if o != p and Kit.is_hostile(state, o.faction) and o.size() > 0:
			foe_party = o
			break
	if p and p.state == &"in_settlement":
		_in_settlement = p.settlement             # dev pages decide what is open
	match page:
		"fief", "recruit", "garrison":
			if mine:
				look_at_map(mine.pos)
				if p and p.settlement == mine.id:
					_in_settlement = mine.id      # already shown: no second auto-open
				open_fief(mine)
				var fs := _top()
				if fs and page != "fief" and fs.has_method("_pick_tab"):
					fs.call("_pick_tab", "Recruitment" if page == "recruit" else "Garrison")
		"fief_enemy":
			if foe_fief:
				open_fief(foe_fief)
		"village":
			var v: Settlement = null
			for s in state.settlements:
				if not s.is_fief() and s.faction == state.player_faction:
					v = s
					break
			open_fief(v if v else foe_village)
		"party":
			open_party()
		"encounter", "siege", "result":
			if p == null:
				return
			var enc := {"id": state.next_id(), "kind": &"field", "pos": p.pos, "attackers": [foe_party.id] if foe_party else [],
				"defenders": [p.id], "settlement": -1, "player_side": 1}
			if page == "siege" and foe_fief:
				enc = {"id": state.next_id(), "kind": &"siege", "pos": foe_fief.pos, "attackers": [p.id], "defenders": [],
					"settlement": foe_fief.id, "player_side": 0}
			if page == "result" and sim:
				_shown_enc = enc
				_snapshot_encounter(enc)
				var res := sim.auto_resolve(enc)
				res["winner"] = int(enc.player_side)
				# fake the outcome on copies so the state is untouched
				var r := ResultScreen.new()
				r.result = res
				r.before = _snap.duplicate(true)
				r.before_meta = _snap_meta.duplicate(true)
				r.enc = enc
				r.preview_only = true
				open_screen(r)
			else:
				show_encounter(enc)
		"kingdom":
			open_kingdom(0)
		"realm":
			open_kingdom(1)
		"fiefs":
			open_kingdom(2)
		"lords":
			open_kingdom(3)
		"new":
			open_new_campaign()
		"menu":
			open_menu()
		"save":
			open_saveload(true)
		"load":
			open_saveload(false)
		"tip", "orders":
			var target: Settlement = foe_fief if foe_fief else mine
			if target and Game.cmap:
				_dev_hold = true
				Game.cmap.focus(target.pos)
				await get_tree().create_timer(1.2).timeout      # let the camera settle
				var sp: Vector2 = overlay.to_screen(target.pos)
				if sp == Vector2.INF:
					sp = root.get_viewport_rect().size * 0.5
				if page == "tip":
					_hover = {"kind": &"settlement", "id": target.id, "pos": target.pos}
					tip.show_for(_hover, sp + Vector2(12, 12))

				else:
					_open_ctx({"kind": &"settlement", "id": target.id, "pos": target.pos}, sp + Vector2(12, 12))
		"hud":
			pass
		"feed":
			hud.notify("Saladin's host has crossed the Jordan at Sinn al-Nabra.", &"war", Vector2.INF)
			hud.notify("Construction of the Barracks at your castle is complete.", &"good")
			hud.notify("A caravan from Damascus arrived at Acre.", &"info")
			hud.notify("Your men grumble: food runs short.", &"bad")
