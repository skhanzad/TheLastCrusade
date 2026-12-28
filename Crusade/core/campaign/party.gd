class_name Party
extends RefCounted
## Anything that moves on the campaign map: a lord's warband, an army (several warbands
## following a marshal), a caravan, bandits, villagers carrying produce.

var id := 0
var kind: StringName = &"lord"        ## &"lord" &"caravan" &"bandit" &"villagers"
var name := ""
var faction := -1                     ## CampFaction id (-1 bandits / neutral)
var leader := -1                      ## Lord id (-1 for caravans, bandits, villagers)
var pos := Vector2.ZERO               ## campaign map km
var dest := Vector2.ZERO
var path := PackedVector2Array()
var path_i := 0
var target := {}                      ## {} or {"kind": &"party"|&"settlement", "id": int}
var state: StringName = &"idle"       ## &"idle" &"move" &"follow" &"besiege" &"raid" &"engaged" &"in_settlement" &"retreat"
var settlement := -1                  ## inside this settlement (state in_settlement)
var army := -1                        ## party id of the army leader this party follows (-1 none)
var troops: Array = []                ## [{unit: StringName (Defs.UNITS key), count, wounded, xp}]
var prisoners: Array = []             ## same format, plus lords in "lords": [...] via user
var food := 10.0                      ## days of food
var morale := 0.7                     ## 0..1
var gold := 0.0                       ## caravans/bandits; lords use Lord.gold
var speed := 0.0                      ## km per day, recomputed by the sim
var visible := true                   ## fog of war (map hides parties the player can't see)
var user := {}


func size() -> int:
	var n := 0
	for t in troops:
		n += int(t.count)
	return n


func healthy() -> int:
	var n := 0
	for t in troops:
		n += int(t.count) - int(t.get("wounded", 0))
	return n
