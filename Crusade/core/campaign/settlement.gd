class_name Settlement
extends RefCounted
## A city, castle or village on the campaign map. Cities and castles are fiefs with walls,
## buildings (Age-of-Empires style construction), a garrison and a recruit pool; villages are
## bound to a castle or city, produce resources and can be raided.

var id := 0
var key: StringName = &""
var name := ""
var kind: StringName = &"village"     ## &"city" &"castle" &"village"
var culture: StringName = &"crusader"
var pos := Vector2.ZERO               ## campaign map km (x east, y south); see CampaignMapApi
var lat := 0.0                        ## historical location (degrees)
var lon := 0.0
var faction := -1                     ## CampFaction id
var owner := -1                       ## Lord id holding the fief (-1: the realm's ruler)
var bound_to := -1                    ## village -> its castle/city id
var prosperity := 0.5                 ## 0..1
var population := 1000
var loyalty := 0.7                    ## 0..1
var stock := {&"food": 0.0, &"wood": 0.0, &"stone": 0.0, &"gold": 0.0}
var production := {}                  ## per day, recomputed by the sim
var buildings := {}                   ## building key -> level (0 = not built)
var build_queue: Array = []           ## [{type, level, progress, days}]
var garrison: Array = []              ## [{unit, count, wounded, xp}] (same format as Party.troops)
var militia := 0
var walls := 0                        ## 0 none .. 3 great walls (siege battle map strength)
var wall_hp := 1.0                    ## 0..1 (breaches from siege bombardment)
var recruits: Array = []              ## pool: [{unit, count}]
var siege := {}                       ## {} or {parties: [ids], day_started, engines: {type: n}}
var raided_until := -1.0              ## village: day it recovers
var visible := true
var user := {}


func is_fief() -> bool:
	return kind != &"village"


func troops_total() -> int:
	var n := militia
	for t in garrison:
		n += int(t.count)
	return n
