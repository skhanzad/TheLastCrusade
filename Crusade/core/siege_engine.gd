class_name SiegeEngine
extends RefCounted
## A ballista, mangonel, trebuchet, ram or siege tower. It is crewed by a Regiment
## (regiment.siege_engine points here). The sim moves and fires it; economy may
## build it; fx animates hits. Contract: ARCHITECTURE.md §SiegeEngine.

var id := -1
var type: StringName            ## Defs.UNITS key with role &"siege" (e.g. &"Trebuchet")
var prop: StringName            ## Defs.PROPS key of the mesh
var faction := 0
var crew: Regiment
var pos := Vector3.ZERO
var yaw := 0.0
var vel := Vector3.ZERO
var max_hp := 400.0
var hp := 400.0
var alive := true
var deployed := false           ## trebuchets must deploy before firing
var reload_left := 0.0
var target_pos := Vector3.ZERO
var has_target := false
var target_building: Building
var target_regiment: Regiment
var ammo_kind: StringName = &"stone"    ## &"stone" &"fire" &"bolt" &"carcass"
var docked := false             ## siege tower against a wall
var node: Node3D                ## visual (sim creates from Defs.PROPS)
var parts := {}                 ## moving parts by role: {"arm": Node3D, "wheels": [Node3D], "log": Node3D, "bridge": Node3D}
var fire := 0.0
var user := {}


func def() -> Dictionary:
	return Defs.UNITS.get(type, {})
