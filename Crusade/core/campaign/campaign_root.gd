extends Node3D
## Root of Campaign.tscn. Builds the campaign modules in a fixed order, falling back to the
## API base class when a module script is missing or stubbed (`--stub cmap,csim,cui`):
##   map.prepare() -> (new campaign | loaded | Game.campaign) -> map.build() -> sim.start() -> ui.build()
## then applies a pending battle result (CampaignBridge.finish()).
## Dev flags: --campaign (from Main), --campaign-faction jerusalem|ayyubids, --campaign-load <path>,
##   --campaign-days N (headless: simulate N days fast, print a summary, quit),
##   --campaign-battle conquest|field|auto|retreat (answer encounters automatically),
##   --cshot <abs.png> --cshot-at S (screenshot after S real seconds, then quit).

const PATHS := {"cmap": "res://campaign/map/campaign_map.gd", "csim": "res://campaign/sim/campaign_sim.gd",
	"cui": "res://campaign/ui/campaign_ui.gd"}

var _clock := 0.0
var _shot_done := false
var _ready_done := false


func _ready() -> void:
	var t0 := Time.get_ticks_msec()
	var map: CampaignMapApi = _make("cmap")
	map.name = "CampaignMap"
	add_child(map)
	Game.cmap = map
	map.prepare()
	var sim: CampaignSimApi = _make("csim")
	sim.name = "CampaignSim"
	sim.map = map
	add_child(sim)
	Game.csim = sim
	var st := Game.campaign
	var lp: String = Game.campaign_load
	if lp == "" and Game.args.has("campaign-load"):
		lp = String(Game.arg("campaign-load"))
	Game.campaign_load = ""
	if st == null and lp != "":
		st = sim.load_state(lp)
	if st == null:
		var opts := Game.campaign_options.duplicate()
		if opts.is_empty():
			opts = {"faction": StringName(Game.arg("campaign-faction", "jerusalem")),
				"player_name": Game.arg("campaign-name", ""), "seed": int(Game.arg("seed", "1187")),
				"difficulty": int(Game.arg("difficulty", "1"))}
		st = sim.new_campaign(opts)
	Game.campaign = st
	await map.build(st)
	sim.start(st)
	var ui: CampaignUiApi = _make("cui")
	ui.name = "CampaignUI"
	add_child(ui)
	Game.cui = ui
	ui.build(st)
	print("CAMPAIGN_READY day=%.2f factions=%d settlements=%d lords=%d parties=%d setup=%d ms" % [
		st.day, st.factions.size(), st.settlements.size(), st.lords.size(), st.parties.size(),
		Time.get_ticks_msec() - t0])
	var pending: Dictionary = st.user.get("pending_result", {})
	if not pending.is_empty():
		st.user.erase("pending_result")
		sim.apply_result(pending)
		print("CAMPAIGN_RESULT applied winner=%d mode=%s" % [int(pending.get("winner", -1)), str(pending.get("mode", ""))])
	if Game.args.has("campaign-battle"):
		sim.encounter_started.connect(_auto_answer)
		if not st.encounter.is_empty():
			_auto_answer.call_deferred(st.encounter)
	_ready_done = true
	if Game.args.has("campaign-days"):
		_run_headless(float(Game.arg("campaign-days", "30")))


func _make(key: String) -> Node:
	var path: String = PATHS[key]
	if not Game.stubbed(key) and ResourceLoader.exists(path):
		var scr := load(path) as GDScript
		if scr:
			print("MODULE %s: %s" % [key, path])
			return scr.new()
	print("MODULE %s: fallback" % key)
	match key:
		"cmap":
			return CampaignMapApi.new()
		"csim":
			return CampaignSimApi.new()
	return CampaignUiApi.new()


func _auto_answer(enc: Dictionary) -> void:
	var mode := StringName(Game.arg("campaign-battle", "auto"))
	print("CAMPAIGN_ENCOUNTER kind=%s -> %s" % [str(enc.get("kind", "")), mode])
	CampaignBridge.choose(enc, mode)


func _run_headless(days: float) -> void:
	## Simulate quickly without rendering (one step per campaign hour).
	var st := Game.campaign
	var end := st.day + days
	var wall := Time.get_ticks_msec()
	var waited := 0
	while st.day < end:
		if st.user.get("battle_pending", false):
			return     # an encounter became a battle: the scene is changing
		if not st.encounter.is_empty():
			# give a deferred auto-answer (--campaign-battle) a few frames before giving up
			if Game.args.has("campaign-battle") and waited < 6:
				waited += 1
				await get_tree().process_frame
				if not is_inside_tree() or Game.campaign != st:
					return
				continue
			break      # unanswered encounter (no --campaign-battle)
		waited = 0
		Game.csim.tick(1.0 / 24.0)
		if Time.get_ticks_msec() - wall > 120000:
			break
	var owners := {}
	for s in st.settlements:
		if s.is_fief():
			var f := st.faction(s.faction)
			var k := f.name if f else "none"
			owners[k] = int(owners.get(k, 0)) + 1
	print("CAMPAIGN_DAYS day=%.1f date=%s parties=%d fiefs=%s encounter=%s wall=%d ms" % [
		st.day, st.date_text(), st.parties.size(), owners, str(not st.encounter.is_empty()),
		Time.get_ticks_msec() - wall])
	get_tree().quit(0)


func _process(dt: float) -> void:
	_clock += dt
	if Game.args.has("cshot") and _ready_done and not _shot_done and _clock >= float(Game.arg("cshot-at", "4")):
		_shot_done = true
		var img := get_viewport().get_texture().get_image()
		img.save_png(Game.arg("cshot"))
		print("CSHOT %s" % Game.arg("cshot"))
		get_tree().quit(0)
