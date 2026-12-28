class_name Building
extends RefCounted
## A placed structure: keep, house, barracks, wall segment, tower, gate, camp.
## Economy owns the lifecycle; sim/fx/ui read it. Contract: ARCHITECTURE.md §Building.

var id: int = -1
var type: StringName            ## Defs.BUILDINGS key
var faction: int = 0            ## -1 neutral (villages)
var pos := Vector3.ZERO
var yaw := 0.0
var size := Vector2(10, 10)     ## footprint in metres (local x, local z)
var height := 8.0
var max_hp := 1000.0
var hp := 1000.0
var progress := 0.0             ## construction 0..1
var complete := false
var alive := true
var node: Node3D                ## visual root (economy creates it)
var body: StaticBody3D          ## collision (economy creates it, layer 2)
var queue: Array = []           ## production queue: [{"unit": StringName, "t": float, "total": float}]
var rally := Vector3.ZERO
var has_rally := false
var garrison: Array[Soldier] = []
var builders: Array[Soldier] = []
var fire := 0.0                 ## 0..1 burning intensity (fx renders, economy applies dot)
var damage_stage := 0           ## 0 intact, 1 damaged, 2 heavily damaged, 3 ruined
var gate_open := false          ## gates only
var attack_cooldown := 0.0      ## towers/keeps that shoot
var user := {}


func def() -> Dictionary:
	return Defs.BUILDINGS.get(type, {})


func role() -> StringName:
	return def().get("role", &"misc")


func is_wall() -> bool:
	return role() in [&"wall", &"tower", &"gate"]


func basis() -> Basis:
	return Basis(Vector3.UP, yaw)


func to_local(p: Vector3) -> Vector3:
	return basis().inverse() * (p - pos)


func contains(p: Vector3, margin := 0.0) -> bool:
	var l := to_local(p)
	return absf(l.x) <= size.x * 0.5 + margin and absf(l.z) <= size.y * 0.5 + margin


func closest_point(p: Vector3) -> Vector3:
	## Closest point on the footprint rectangle (world space, y = pos.y).
	var l := to_local(p)
	l.x = clampf(l.x, -size.x * 0.5, size.x * 0.5)
	l.z = clampf(l.z, -size.y * 0.5, size.y * 0.5)
	l.y = 0.0
	return pos + basis() * l


func radius() -> float:
	return size.length() * 0.5
