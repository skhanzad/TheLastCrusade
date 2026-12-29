class_name Regiment
extends RefCounted
## A unit card: a group of soldiers that receive orders together (Total War style).
## Workers are not in regiments. Siege engines are regiments of their crew + engine.
## Contract: see ARCHITECTURE.md §Regiment.

enum Order { NONE, MOVE, ATTACK, CHARGE, HOLD, FIRE_AT, ASSAULT, FOLLOW, GARRISON }
enum Stance { AGGRESSIVE, DEFENSIVE, SKIRMISH, HOLD_GROUND }

var id: int = -1
var type: StringName            ## Defs.UNITS key
var faction: int = 0
var name := ""                  ## display name, e.g. "Templar Knights II"
var soldiers: Array[Soldier] = []
var leader: Soldier             ## banner carrier / hero, may die
var initial_size := 0

# --- orders (written by command/AI, executed by sim) -----------------------
var order: int = Order.NONE
var order_pos := Vector3.ZERO   ## destination centre
var order_yaw := 0.0            ## facing at destination
var order_regiment: Regiment    ## target regiment for ATTACK/CHARGE/FIRE_AT/FOLLOW
var order_building: Building    ## target building for ATTACK/ASSAULT/GARRISON
var queued_orders: Array = []   ## [{order, pos, yaw, regiment, building}]
var run := false
var stance: int = Stance.AGGRESSIVE
var fire_at_will := true
var loose := false              ## loose formation (wider spacing, fewer arrow casualties)
var fire_arrows := false        ## ranged: shoot fire arrows while fire_ammo lasts (SimApi.set_fire_arrows)
var fire_ammo := 0              ## fire volleys left (Defs unit "fire_arrows"; set at spawn)

# --- formation -------------------------------------------------------------
var files := 10                 ## soldiers per rank (formation width)
var spacing := 1.25             ## metres between files (cavalry ~2.6)
var rank_spacing := 1.4

# --- live state (sim writes) -----------------------------------------------
var center := Vector3.ZERO
var facing := 0.0
var path := PackedVector3Array()
var path_i := 0
var morale := 1.0               ## 0..1; < 0.15 routs
var fatigue := 0.0              ## 0..1
var engaged := false
var routing := false
var shattered := false          ## routed past recovery
var kills := 0
var selected := false           ## command module toggles; renderer may highlight
var siege_engine: SiegeEngine   ## the engine this crew mans (siege regiments only)
var user := {}


func alive_soldiers() -> Array[Soldier]:
	var out: Array[Soldier] = []
	for s in soldiers:
		if s.alive:
			out.append(s)
	return out


func alive_count() -> int:
	var n := 0
	for s in soldiers:
		if s.alive:
			n += 1
	return n


func is_dead() -> bool:
	return alive_count() == 0 and (siege_engine == null or not siege_engine.alive)


func def() -> Dictionary:
	return Defs.UNITS.get(type, {})


func role() -> StringName:
	return def().get("role", &"infantry")


func strength() -> float:
	return float(alive_count()) / maxf(1.0, float(initial_size))


func set_order(o: int, p := Vector3.ZERO, y := 0.0, reg: Regiment = null, b: Building = null, append := false) -> void:
	var entry := {"order": o, "pos": p, "yaw": y, "regiment": reg, "building": b}
	if append and order != Order.NONE:
		queued_orders.append(entry)
		return
	queued_orders.clear()
	_apply(entry)


func next_order() -> bool:
	## Called by the sim when the current order completes. Returns false if none left.
	if queued_orders.is_empty():
		order = Order.NONE
		return false
	_apply(queued_orders.pop_front())
	return true


func _apply(e: Dictionary) -> void:
	order = e.order
	order_pos = e.pos
	order_yaw = e.yaw
	order_regiment = e.regiment
	order_building = e.building
	path = PackedVector3Array()
	path_i = 0
