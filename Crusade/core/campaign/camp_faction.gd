class_name CampFaction
extends RefCounted
## A realm on the campaign map (Kingdom of Jerusalem, County of Tripoli, Ayyubid Sultanate,
## Emirate of Aleppo, ...). Contract: campaign/CAMPAIGN.md.

var id := 0
var key: StringName = &""            ## data key, e.g. &"jerusalem"
var name := ""
var culture: StringName = &"crusader" ## Defs.CULTURES key: units, buildings and UI theme
var color := Color.WHITE
var banner: StringName = &""          ## emblem id for banners/UI (e.g. &"jerusalem_cross")
var ruler := -1                       ## Lord id
var treasury := 0.0                   ## gold (lords keep their own purses too)
var is_player := false                ## the player's realm (the player may also be a vassal)
var at_war: Array[int] = []           ## faction ids
var truce_until := {}                 ## faction id -> campaign day
var eliminated := false
var user := {}


func is_enemy(other: int) -> bool:
	return other != id and other in at_war
