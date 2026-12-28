class_name BattleSetup
extends Resource
## Everything needed to start a battle. The future grand-strategy campaign builds
## one of these per battle and hands it to Game.start_battle(). Keep it serialisable.

## &"conquest": RTS: each side starts with one castle + workers and builds up.
## &"field": open-field battle with preset armies, no economy needed.
## &"siege": defender starts walled with a garrison, attacker with siege train.
@export var mode: StringName = &"conquest"
@export var name := "The Horns of Hattin"
@export var seed := 1187
## &"levant" (hills, olive groves, villages), &"desert", &"river" (Jordan valley), &"coast",
## &"marsh" (Hula / Kabbara / Orontes swamps: reed beds, standing water, mud that slows men and horses)
@export var biome: StringName = &"levant"
@export var map_size := 1536.0  ## metres, square, centred on the origin
@export var time_of_day := 0.36 ## 0 midnight, 0.25 dawn, 0.5 noon, 0.75 dusk
@export var day_cycle := true
@export var weather: StringName = &"clear"  ## &"clear" (brooding) &"haze" &"overcast" &"storm" &"sandstorm"
@export var difficulty := 1     ## 0 easy, 1 normal, 2 hard, 3 brutal
@export var army_scale := 1.0   ## multiplies regiment sizes (0.5 .. 2.0)
@export var gore := true
## One entry per faction. Index = faction id. Keys: culture, ai (bool), player (bool),
## resources (Dictionary), army (Array of {"unit": StringName, "count": int}) for field/siege.
@export var sides: Array = [
	{"culture": &"crusader", "player": true, "ai": false},
	{"culture": &"sultanate", "player": false, "ai": true},
]
@export var start_resources := {&"food": 400.0, &"wood": 400.0, &"stone": 200.0, &"gold": 150.0}
@export var victory: StringName = &"keep"   ## &"keep" destroy enemy keep, &"rout" destroy all units
@export var campaign_ref := {}  ## reserved for the grand-strategy layer


static func quick_field(scale := 1.0) -> BattleSetup:
	var s := BattleSetup.new()
	s.mode = &"field"
	s.name = "Field of Blood"
	s.army_scale = scale
	s.sides = [
		{"culture": &"crusader", "player": true, "ai": false, "army": [
			{"unit": &"KingsRetinue", "count": 1}, {"unit": &"Spearmen", "count": 6},
			{"unit": &"MenAtArms", "count": 4}, {"unit": &"Axemen", "count": 3},
			{"unit": &"Archers", "count": 5}, {"unit": &"Knights", "count": 4},
			{"unit": &"Sergeants", "count": 2}, {"unit": &"Trebuchet", "count": 1}]},
		{"culture": &"sultanate", "player": false, "ai": true, "army": [
			{"unit": &"SultansHalqa", "count": 1}, {"unit": &"Ahdath", "count": 6},
			{"unit": &"Jandariya", "count": 3}, {"unit": &"Ghilman", "count": 3},
			{"unit": &"Bowmen", "count": 5}, {"unit": &"Mamluks", "count": 3},
			{"unit": &"HorseArchers", "count": 3}, {"unit": &"CamelArchers", "count": 2},
			{"unit": &"Mangonel", "count": 1}]},
	]
	return s


static func conquest() -> BattleSetup:
	return BattleSetup.new()
