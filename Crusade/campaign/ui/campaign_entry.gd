extends RefCounted
## Grand-campaign entry points for the main menu (static; preload it, no class_name):
##   const CampaignEntry = preload("res://campaign/ui/campaign_entry.gd")
##   CampaignEntry.open_new_campaign(self)     # full-screen new-campaign dialog on top of `parent`
##   CampaignEntry.open_load(self)             # full-screen load dialog
##   CampaignEntry.has_saves() -> bool         # show / enable "Continue" and "Load"
##   CampaignEntry.continue_latest() -> bool   # load the newest save (false if none)
##   CampaignEntry.latest_summary() -> Dictionary  # {name, player, faction, culture, date, when} for a button caption
## Loading from the menu goes through the campaign scene: Game.args["campaign-load"] = path and
## Game.to_campaign(); campaign_root loads it with CampaignSimApi.load_state() (the campaign UI
## erases the arg once it is built, so a later new campaign does not reload it).

const Saves = preload("res://campaign/ui/saves.gd")
const NewCampaign = preload("res://campaign/ui/screens/new_campaign.gd")
const SaveLoadScreen = preload("res://campaign/ui/screens/saveload_screen.gd")


static func open_new_campaign(parent: Control) -> Control:
	var d := NewCampaign.new()
	d.z_index = 50
	parent.add_child(d)
	return d


static func open_load(parent: Control) -> Control:
	var d := SaveLoadScreen.new()
	d.save_mode = false
	d.z_index = 50
	parent.add_child(d)
	return d


static func has_saves() -> bool:
	return Saves.has_any()


static func continue_latest() -> bool:
	var p := Saves.latest()
	if p == "":
		return false
	load_path(p)
	return true


static func latest_summary() -> Dictionary:
	var l := Saves.list()
	if l.is_empty():
		return {}
	var s: Dictionary = l[0]
	var m: Dictionary = s.get("meta", {})
	return {"name": s.name, "path": s.path, "player": m.get("player", ""), "faction": m.get("faction", ""),
		"culture": StringName(m.get("culture", "")), "date": m.get("date", ""), "when": Saves.when_text(int(s.get("modified", 0)))}


## Open the campaign scene on a save file.
static func load_path(path: String) -> void:
	Game.args.erase("campaign-load")
	Game.load_campaign(path)


## Start a fresh campaign with new-campaign options.
static func start_new(opts: Dictionary) -> void:
	Game.args.erase("campaign-load")
	Game.start_campaign(null, opts)
