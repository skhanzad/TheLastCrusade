class_name CampaignState
extends RefCounted
## The whole grand-strategy game. Lives in Game.campaign and survives scene changes
## (campaign map <-> battles). Serialised by CampaignSimApi.save()/load().

const START_YEAR := 1187

var seed := 1187
var day := 0.0                        ## campaign days since the start (1 May 1187)
var factions: Array[CampFaction] = []
var settlements: Array[Settlement] = []
var lords: Array[Lord] = []
var parties: Array[Party] = []
var player_lord := -1
var player_faction := -1
var encounter := {}                   ## pending encounter (see CAMPAIGN.md), {} when none
var last_result := {}                 ## last applied battle result
var log: Array = []                   ## [{day, text, kind, pos}]
var options := {}                     ## new-campaign options (difficulty, army_scale, start, ...)
var user := {}
var _next_id := 1000


func next_id() -> int:
	_next_id += 1
	return _next_id


func faction(i: int) -> CampFaction:
	for f in factions:
		if f.id == i:
			return f
	return null


func settlement(i: int) -> Settlement:
	for s in settlements:
		if s.id == i:
			return s
	return null


func lord(i: int) -> Lord:
	for l in lords:
		if l.id == i:
			return l
	return null


func party(i: int) -> Party:
	for p in parties:
		if p.id == i:
			return p
	return null


func player() -> Lord:
	return lord(player_lord)


func player_party() -> Party:
	var l := player()
	return party(l.party) if l else null


func date_text() -> String:
	## "14 May 1187" (30-day months are close enough for a campaign calendar)
	const MONTHS := ["January", "February", "March", "April", "May", "June", "July", "August",
		"September", "October", "November", "December"]
	var d := int(day) + 120     # day 0 = 1 May
	var y := START_YEAR + d / 360
	d %= 360
	return "%d %s %d" % [d % 30 + 1, MONTHS[d / 30], y]
