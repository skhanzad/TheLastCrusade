class_name ResourceNode
extends RefCounted
## A gatherable thing on the map: tree, stone outcrop, gold vein, berry bush, fish, herd animal.
## World creates and draws them, economy harvests them. Contract: ARCHITECTURE.md §ResourceNode.

var id := -1
var kind: StringName = &"wood"  ## &"wood" &"stone" &"gold" &"food"
var source: StringName = &"tree"  ## &"tree" &"rock" &"gold" &"berries" &"fish" &"sheep" &"farm"
var pos := Vector3.ZERO
var radius := 1.0               ## workers stand at radius + 0.6
var amount := 100.0
var max_amount := 100.0
var alive := true
var infinite := false           ## farms
var gatherers := 0
var owner_faction := -1         ## farms belong to a faction
var visual_id := -1             ## world-private handle (multimesh index etc.)
var user := {}


func take(want: float) -> float:
	if not alive:
		return 0.0
	if infinite:
		return want
	var got := minf(want, amount)
	amount -= got
	if amount <= 0.001:
		alive = false
		Game.resource_depleted.emit(self)
	return got
