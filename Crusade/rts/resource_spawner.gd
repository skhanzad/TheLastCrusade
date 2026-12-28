extends RefCounted
## Fallback resources. The world module owns resource nodes; when it provides too little
## around a start (e.g. world stubbed), this adds a fair start kit per side (forest, stone,
## gold, berry bushes, a sheep herd) plus a few contested forests and mines across the map,
## and draws them itself (MultiMesh per kind, sheep as animated herd models). Nodes it owns
## carry user["rts.fallback"] = true; depleted ones are hidden here.

const START_NEED := {&"wood": 2500.0, &"stone": 1200.0, &"gold": 1200.0, &"food": 500.0}
const CHECK_RADIUS := 170.0

var eco
var _id := 800000
var _mm := {}            ## key -> MultiMeshInstance3D
var _mm_items := {}      ## key -> Array[Transform3D]
var _root: Node3D
var _rng := RandomNumberGenerator.new()


func _init(e) -> void:
	eco = e


func ensure_starts() -> void:
	_rng.seed = int(Game.setup.seed if Game.setup else 1187) * 13 + 7
	var added := 0
	var before := Game.resource_nodes.size()
	eco._rebuild_rgrid()
	for f in Game.factions:
		var have: Dictionary = eco.resources_near(f.start_pos, CHECK_RADIUS)
		var away := _enemy_dir(f)
		if float(have[&"wood"]) < START_NEED[&"wood"]:
			added += _forest(f.start_pos, away, 3, 68.0, 28)
			# reserve woods further out behind / beside the base for expansion camps
			added += _forest(f.start_pos, away, 4, 190.0, 32)
		if float(have[&"stone"]) < START_NEED[&"stone"]:
			added += _cluster(&"stone", &"rock", f.start_pos, away, 58.0, 5, 400.0)
			added += _cluster(&"stone", &"rock", f.start_pos, away, 125.0, 4, 400.0)
		if float(have[&"gold"]) < START_NEED[&"gold"]:
			added += _cluster(&"gold", &"gold", f.start_pos, away, 62.0, 5, 400.0)
			added += _cluster(&"gold", &"gold", f.start_pos, away, 130.0, 4, 400.0)
			added += _cluster(&"gold", &"gold", f.start_pos, away, 230.0, 5, 400.0)
		if float(have[&"food"]) < START_NEED[&"food"]:
			added += _cluster(&"food", &"berries", f.start_pos, away, 36.0, 6, 125.0)
			added += _herd(f.start_pos, away, 40.0, 7)
	if added > 0:
		_contested()
		_flush()
		eco._rebuild_rgrid()
		print("RTS fallback resources: %d nodes added (world provided %d)" % [Game.resource_nodes.size() - before, before])


func _enemy_dir(f: Faction) -> Vector3:
	var c := Vector3.ZERO
	var n := 0
	for o in Game.factions:
		if o.id != f.id:
			c += o.start_pos
			n += 1
	var d := (c / maxf(1.0, n)) - f.start_pos if n > 0 else -f.start_pos
	d.y = 0.0
	return d.normalized() if d.length() > 1.0 else Vector3(0, 0, 1)


## A spot around `center` at `dist`, avoiding the side facing the enemy.
func _spot(center: Vector3, away: Vector3, dist: float, spread := 1.0) -> Vector3:
	for attempt in 40:
		var base := atan2(-away.x, -away.z)          # behind the keep
		var a := base + _rng.randf_range(-2.2, 2.2) * spread
		var d := dist * _rng.randf_range(0.85, 1.2)
		var p := center + Vector3(sin(a), 0, cos(a)) * d
		if _ok(p, 6.0):
			return Game.terrain.ground(p)
	return Vector3.INF


func _ok(p: Vector3, clear: float) -> bool:
	if not Game.terrain.in_bounds(p, 30.0) or Game.terrain.is_water(p.x, p.z) or Game.terrain.slope(p.x, p.z) > 0.38:
		return false
	for b: Building in eco.buildings:
		if b.alive and b.contains(p, clear + 4.0):
			return false
	for f in Game.factions:
		if eco.flat(f.start_pos, p) < 26.0:
			return false
	return true


func _new_node(kind: StringName, source: StringName, p: Vector3, amount: float, radius: float) -> ResourceNode:
	var r := ResourceNode.new()
	_id += 1
	r.id = _id
	r.kind = kind
	r.source = source
	r.pos = Game.terrain.ground(p)
	r.radius = radius
	r.amount = amount
	r.max_amount = amount
	r.user["rts.fallback"] = true
	Game.resource_nodes.append(r)
	return r


func _forest(center: Vector3, away: Vector3, patches: int, dist: float, trees: int) -> int:
	var n := 0
	for k in patches:
		var c := _spot(center, away, dist + k * 14.0)
		if c == Vector3.INF:
			continue
		n += _forest_at(c, trees)
	return n


func _forest_at(c: Vector3, trees: int) -> int:
	var n := 0
	var placed: Array[Vector3] = []
	for i in trees * 3:
		if n >= trees:
			break
		var a := _rng.randf() * TAU
		var d := sqrt(_rng.randf()) * 20.0
		var p := c + Vector3(sin(a) * d * 1.3, 0, cos(a) * d)
		if not _ok(p, 1.0):
			continue
		var bad := false
		for q in placed:
			if eco.flat(p, q) < 3.4:
				bad = true
				break
		if bad:
			continue
		placed.append(p)
		var biome: StringName = Game.setup.biome if Game.setup else &"levant"
		var palm := _rng.randf() < (0.75 if biome in [&"desert", &"coast"] else 0.25)
		var r := _new_node(&"wood", &"tree", p, 100.0, 0.9)
		var key := &"Palm" if palm else &"Cypress"
		var s := _rng.randf_range(0.8, 1.25)
		_add_item(key, r, Transform3D(Basis(Vector3.UP, _rng.randf() * TAU).scaled(Vector3(s, s * _rng.randf_range(0.9, 1.2), s)), r.pos))
		n += 1
	return n


func _cluster(kind: StringName, source: StringName, center: Vector3, away: Vector3, dist: float, count: int, amount: float) -> int:
	var c := _spot(center, away, dist)
	if c == Vector3.INF:
		return 0
	return _cluster_at(kind, source, c, count, amount)


func _cluster_at(kind: StringName, source: StringName, c: Vector3, count: int, amount: float) -> int:
	var n := 0
	for i in count * 4:
		if n >= count:
			break
		var a := float(i) * 2.399 + _rng.randf() * 0.5
		var d := 2.2 + sqrt(float(i)) * 2.4
		var p := c + Vector3(sin(a), 0, cos(a)) * d
		if not _ok(p, 1.0):
			continue
		var radius := 1.0 if source == &"berries" else 1.7
		var r := _new_node(kind, source, p, amount, radius)
		var key: StringName = {&"rock": &"Rock", &"gold": &"Ore", &"berries": &"Bush"}.get(source, &"Rock")
		var s := _rng.randf_range(0.8, 1.2) * (0.85 if source == &"berries" else 1.0)
		_add_item(key, r, Transform3D(Basis(Vector3.UP, _rng.randf() * TAU).scaled(Vector3(s, s, s)), r.pos))
		n += 1
	return n


func _herd(center: Vector3, away: Vector3, dist: float, count: int) -> int:
	var c := _spot(center, away, dist, 0.7)
	if c == Vector3.INF:
		return 0
	var n := 0
	var path := Defs.animal_path(&"Sheep")
	for i in count:
		var p := c + Vector3(_rng.randf_range(-6, 6), 0, _rng.randf_range(-6, 6))
		if not _ok(p, 0.5):
			continue
		var r := _new_node(&"food", &"sheep", p, 100.0, 0.7)
		var node: Node3D
		if ResourceLoader.exists(path):
			node = eco.scene(path).instantiate()
			var ap := node.find_child("AnimationPlayer", true, false) as AnimationPlayer
			if ap:
				for clip in [&"Graze", &"Idle"]:
					if ap.has_animation(clip):
						ap.play(clip)
						ap.seek(_rng.randf() * 2.0, true)
						break
		else:
			node = MeshInstance3D.new()
			var bm := BoxMesh.new()
			bm.size = Vector3(0.5, 0.6, 1.0)
			(node as MeshInstance3D).mesh = bm
			node.position.y = 0.4
		_root_node().add_child(node)
		node.global_position = r.pos
		node.rotation.y = _rng.randf() * TAU
		r.user["rts.node"] = node
		n += 1
	return n


func _contested() -> void:
	## A few forests and mines across the middle of the map, mirrored for fairness.
	if Game.factions.size() < 2:
		return
	var a := Game.factions[0].start_pos
	var b := Game.factions[1].start_pos
	var mid := (a + b) * 0.5
	var axis := b - a
	axis.y = 0.0
	var L := axis.length()
	axis = axis.normalized()
	var perp := Vector3(axis.z, 0, -axis.x)
	var offs := [[0.3, 130.0, &"wood"], [0.3, -150.0, &"wood"], [0.5, 200.0, &"wood"], [0.36, -110.0, &"gold"],
		[0.36, 90.0, &"stone"], [0.5, -230.0, &"gold"], [0.22, 260.0, &"wood"], [0.22, -280.0, &"wood"],
		[0.42, 320.0, &"wood"], [0.42, -340.0, &"wood"]]
	for o in offs:
		for sgn in [-1.0, 1.0]:
			var t: float = 0.5 + (float(o[0]) - 0.5) * sgn
			var p: Vector3 = a + axis * (L * t) + perp * float(o[1]) * sgn
			if not _ok(p, 6.0):
				continue
			match o[2]:
				&"wood":
					_forest_at(Game.terrain.ground(p), 22)
				&"gold":
					_cluster_at(&"gold", &"gold", Game.terrain.ground(p), 4, 400.0)
				&"stone":
					_cluster_at(&"stone", &"rock", Game.terrain.ground(p), 4, 400.0)
	var _unused := mid


# ---------------------------------------------------------------------------
# Visuals (MultiMesh per kind)
# ---------------------------------------------------------------------------
func _root_node() -> Node3D:
	if _root == null:
		_root = Node3D.new()
		_root.name = "FallbackResources"
		eco.add_child(_root)
	return _root


func _add_item(key: StringName, r: ResourceNode, t: Transform3D) -> void:
	var arr: Array = _mm_items.get(key, [])
	r.user["rts.mm"] = key
	r.user["rts.mm_i"] = arr.size()
	r.visual_id = arr.size()
	arr.append(t)
	_mm_items[key] = arr


func _flush() -> void:
	for key in _mm_items:
		var arr: Array = _mm_items[key]
		var mmi: MultiMeshInstance3D = _mm.get(key)
		if mmi == null:
			mmi = MultiMeshInstance3D.new()
			mmi.name = "MM_%s" % key
			var mm := MultiMesh.new()
			mm.transform_format = MultiMesh.TRANSFORM_3D
			mm.mesh = _mesh_for(key)
			mmi.multimesh = mm
			_root_node().add_child(mmi)
			_mm[key] = mmi
		mmi.multimesh.instance_count = arr.size()
		for i in arr.size():
			mmi.multimesh.set_instance_transform(i, arr[i])


func _mesh_for(key: StringName) -> Mesh:
	if key == &"Bush":
		var sm := SphereMesh.new()
		sm.radius = 0.9
		sm.height = 1.3
		var m := StandardMaterial3D.new()
		m.albedo_color = Color(0.22, 0.33, 0.14)
		m.roughness = 0.95
		sm.material = m
		return sm
	var path := Defs.prop_path(key)
	if ResourceLoader.exists(path):
		var inst: Node = eco.scene(path).instantiate()
		var mis := inst.find_children("*", "MeshInstance3D", true, false)
		var mesh: Mesh = null
		if not mis.is_empty():
			mesh = (mis[0] as MeshInstance3D).mesh
		inst.free()
		if mesh:
			return mesh
	var bm := BoxMesh.new()
	bm.size = Vector3(1.5, 1.2, 1.5)
	return bm


func on_depleted(node: ResourceNode) -> void:
	if not node.user.get("rts.fallback", false):
		return
	if node.user.has("rts.node"):
		var n: Node3D = node.user["rts.node"]
		if is_instance_valid(n):
			n.queue_free()
		node.user.erase("rts.node")
	if node.user.has("rts.mm"):
		var mmi: MultiMeshInstance3D = _mm.get(node.user["rts.mm"])
		var i: int = node.user.get("rts.mm_i", -1)
		if mmi and i >= 0 and i < mmi.multimesh.instance_count:
			mmi.multimesh.set_instance_transform(i, Transform3D(Basis().scaled(Vector3.ZERO), node.pos))
	Game.resource_nodes.erase(node)
