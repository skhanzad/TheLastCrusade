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


## Default field hosts (~750 men a side at scale 1): every weight class and most of the roster.
const FIELD_ARMIES := {
	&"crusader": [
		{"unit": &"KingsRetinue", "count": 1}, {"unit": &"Spearmen", "count": 4}, {"unit": &"HospitallerSergeants", "count": 1},
		{"unit": &"Pilgrims", "count": 2}, {"unit": &"MenAtArms", "count": 2}, {"unit": &"DismountedKnights", "count": 1},
		{"unit": &"Axemen", "count": 2}, {"unit": &"Archers", "count": 3}, {"unit": &"Crossbowmen", "count": 2},
		{"unit": &"MaroniteArchers", "count": 1}, {"unit": &"ArmenianJavelins", "count": 1}, {"unit": &"Knights", "count": 2},
		{"unit": &"Hospitallers", "count": 1}, {"unit": &"FrankishKnights", "count": 1}, {"unit": &"Sergeants", "count": 1},
		{"unit": &"Turcopoles", "count": 1}, {"unit": &"Trebuchet", "count": 1}],
	&"sultanate": [
		{"unit": &"SultansHalqa", "count": 1}, {"unit": &"Ahdath", "count": 4}, {"unit": &"Mutatawwia", "count": 2},
		{"unit": &"Daylami", "count": 1}, {"unit": &"Ghilman", "count": 2}, {"unit": &"Jandariya", "count": 2},
		{"unit": &"Bowmen", "count": 3}, {"unit": &"ArabArchers", "count": 1}, {"unit": &"GhulamArchers", "count": 1},
		{"unit": &"SyrianCrossbowmen", "count": 1}, {"unit": &"Naffatun", "count": 1}, {"unit": &"Mamluks", "count": 2},
		{"unit": &"KurdishCavalry", "count": 1}, {"unit": &"TawashiLancers", "count": 1}, {"unit": &"HorseArchers", "count": 2},
		{"unit": &"BedouinLancers", "count": 1}, {"unit": &"CamelArchers", "count": 1}, {"unit": &"CamelRiders", "count": 1},
		{"unit": &"Mangonel", "count": 1}],
}


static func quick_field(scale := 1.0) -> BattleSetup:
	var s := BattleSetup.new()
	s.mode = &"field"
	s.name = "Field of Blood"
	s.army_scale = scale
	s.sides = [
		{"culture": &"crusader", "player": true, "ai": false, "army": FIELD_ARMIES[&"crusader"].duplicate(true)},
		{"culture": &"sultanate", "player": false, "ai": true, "army": FIELD_ARMIES[&"sultanate"].duplicate(true)},
	]
	return s


static func conquest() -> BattleSetup:
	return BattleSetup.new()
