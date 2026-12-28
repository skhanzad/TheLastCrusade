class_name Faction
extends RefCounted
## One side of the war. Contract: ARCHITECTURE.md §Faction.

var id := 0
var culture: StringName = &"crusader"   ## Defs.CULTURES key
var name := ""
var color := Color.WHITE
var is_player := false
var is_ai := false
var alive := true
var resources := {&"food": 0.0, &"wood": 0.0, &"stone": 0.0, &"gold": 0.0}
var pop := 0                    ## soldiers + workers alive or queued
var pop_cap := 0
var keep: Building
var upgrades := {}              ## {&"armor": 1, ...}
var stats := {"kills": 0, "losses": 0, "gathered": 0.0, "buildings_lost": 0}
var start_pos := Vector3.ZERO
var start_yaw := 0.0
var user := {}


func cdef() -> Dictionary:
	return Defs.CULTURES.get(culture, {})


func can_afford(cost: Dictionary) -> bool:
	for k in cost:
		if resources.get(k, 0.0) < cost[k]:
			return false
	return true


func spend(cost: Dictionary) -> bool:
	if not can_afford(cost):
		return false
	for k in cost:
		resources[k] -= cost[k]
	Game.resources_changed.emit(id)
	return true


func add(kind: StringName, amount: float) -> void:
	resources[kind] = resources.get(kind, 0.0) + amount
	Game.resources_changed.emit(id)
