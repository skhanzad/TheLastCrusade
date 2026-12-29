extends Node3D
## Destruction: building collapse sequences (fx owns b.node from collapse()), physical debris
## (pooled RigidBody3D chunks, layer 4), procedural rubble piles / culture ruin props, dust
## clouds, burning rubble, damage overlays (soot + cracks) and per-hit chips.
##
## Collapse: the building mesh is drawn as N clipped sections (shaders/section.gdshader):
## a base below a jagged cut and 2-3 upper wedges. 0-0.8 s shudder, then the wedges topple
## outward like falling trees while the base sinks, debris flies, dust rolls out, the rubble
## pile rises under the dust, everything is freed after ~7 s; smoke smoulders for minutes.

const P := preload("res://fx/particles.gd")
const SECTION := preload("res://fx/shaders/section.gdshader")
const SECTION_LOOK := preload("res://fx/shaders/section_look.gdshader")
const OVERLAY := preload("res://fx/shaders/building_damage.gdshader")

var fx: Node3D
var rng := RandomNumberGenerator.new()
var max_debris := 300
var debris_frozen_life := 60.0
var max_overlays := 16

## texture keyword -> [material class, colour]
const TEXKEYS := {
	"Boards": [&"wood", Color(0.45, 0.33, 0.2)], "Oak": [&"wood", Color(0.4, 0.28, 0.17)],
	"Thatch": [&"wood", Color(0.58, 0.48, 0.3)], "Timber": [&"wood", Color(0.42, 0.3, 0.18)],
	"Canvas": [&"wood", Color(0.75, 0.7, 0.6)], "Wood": [&"wood", Color(0.45, 0.32, 0.2)],
	"Sandstone": [&"stone", Color(0.72, 0.6, 0.43)], "GreyKeep": [&"stone", Color(0.5, 0.5, 0.5)],
	"Fieldstone": [&"stone", Color(0.55, 0.52, 0.47)], "Marble": [&"stone", Color(0.8, 0.78, 0.74)],
	"Cobbles": [&"stone", Color(0.5, 0.47, 0.42)], "Ashlar": [&"stone", Color(0.82, 0.76, 0.62)],
	"Slate": [&"stone", Color(0.3, 0.32, 0.35)], "Tile": [&"stone", Color(0.6, 0.32, 0.22)],
	"Brick": [&"stone", Color(0.55, 0.3, 0.22)], "Adobe": [&"plaster", Color(0.7, 0.55, 0.4)],
	"Plaster": [&"plaster", Color(0.8, 0.76, 0.68)], "Glass": [&"stone", Color(0.4, 0.45, 0.5)],
}
const HINT_COL := {&"stone": Color(0.55, 0.52, 0.47), &"wood": Color(0.42, 0.3, 0.18),
	&"plaster": Color(0.78, 0.72, 0.62), &"mud": Color(0.5, 0.4, 0.28), &"rock": Color(0.5, 0.48, 0.44)}

var _chunk_meshes: Array[ArrayMesh] = []
var _chunk_points: Array[PackedVector3Array] = []
var _hint_mats := {}
var _free: Array[RigidBody3D] = []
var _active: Array[Dictionary] = []
var _check_i := 0
var _collapses: Array[Dictionary] = []
var _overlays := {}            ## node instance id -> {node, char, crack, meshes, applied}
var _overlay_mat: ShaderMaterial
var _overlay_t := 0.0
var _info_cache := {}          ## building type -> {kind, cols, tex}
var _doomed: Array = []        ## [node, seconds left]: hidden building roots freed later


func setup(f: Node3D) -> void:
	fx = f
	rng.seed = 1291
	_overlay_mat = ShaderMaterial.new()
	_overlay_mat.shader = OVERLAY
	_overlay_mat.set_shader_parameter("noise_tex", fx.textures.get("noise"))
	_overlay_mat.render_priority = 1
	for i in 8:
		_make_chunk_mesh(i)


func active_debris() -> int:
	return _active.size()


func collapsing() -> int:
	return _collapses.size()


# ---------------------------------------------------------------------------
# chunk meshes (irregular convex rocks with box-projected UVs, unit size)
# ---------------------------------------------------------------------------
func _make_chunk_mesh(seed: int) -> void:
	var r := RandomNumberGenerator.new()
	r.seed = 300 + seed
	var pts := PackedVector3Array()
	var sx := r.randf_range(0.6, 1.0)
	var sy := r.randf_range(0.35, 0.8)
	var sz := r.randf_range(0.5, 1.0)
	# jittered box corners + mid points: a convex-ish chunk
	for cx in [-1, 1]:
		for cy in [-1, 1]:
			for cz in [-1, 1]:
				pts.append(Vector3(cx * sx, cy * sy, cz * sz) * 0.5 * r.randf_range(0.6, 1.0))
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	# hull faces of the 8 corner "box": 6 quads (corners indexed by bits)
	var quads := [[0, 1, 3, 2], [4, 6, 7, 5], [0, 4, 5, 1], [2, 3, 7, 6], [0, 2, 6, 4], [1, 5, 7, 3]]
	for q in quads:
		var a: Vector3 = pts[q[0]]
		var b: Vector3 = pts[q[1]]
		var c: Vector3 = pts[q[2]]
		var d: Vector3 = pts[q[3]]
		for tri in [[a, b, c], [a, c, d]]:
			var n: Vector3 = (tri[1] - tri[0]).cross(tri[2] - tri[0]).normalized()
			var t0: Vector3 = tri[0]
			var t1: Vector3 = tri[1]
			var t2: Vector3 = tri[2]
			if n.dot(t0 + t1 + t2) > 0.0:
				var tmp := t1
				t1 = t2
				t2 = tmp
			else:
				n = -n
			var an := n.abs()
			for v in [t0, t1, t2]:
				var uv: Vector2
				if an.x >= an.y and an.x >= an.z:
					uv = Vector2(v.z, v.y)
				elif an.y >= an.z:
					uv = Vector2(v.x, v.z)
				else:
					uv = Vector2(v.x, v.y)
				st.set_normal(n)
				st.set_uv(uv * 0.35 + Vector2(r.randf(), r.randf()) * 0.0 + Vector2(seed * 0.13, seed * 0.29))
				st.add_vertex(v)
	_chunk_meshes.append(st.commit())
	_chunk_points.append(pts)


func _hint_material(hint: StringName) -> Material:
	if _hint_mats.has(hint):
		return _hint_mats[hint]
	var m := StandardMaterial3D.new()
	m.albedo_color = HINT_COL.get(hint, HINT_COL[&"stone"])
	m.roughness = 0.92
	m.albedo_texture = fx.textures.get("noise")
	m.uv1_triplanar = true
	m.uv1_scale = Vector3(1.7, 1.7, 1.7)
	_hint_mats[hint] = m
	return m


# ---------------------------------------------------------------------------
# debris pool
# ---------------------------------------------------------------------------
func _get_body() -> RigidBody3D:
	var body: RigidBody3D
	if _free.size() > 0:
		body = _free.pop_back()
	elif _active.size() < max_debris:
		body = RigidBody3D.new()
		body.collision_layer = 1 << 3
		body.collision_mask = 1 | 2 | (1 << 3) | (1 << 7)   # + frac rubble (layer 8)
		body.can_sleep = true
		body.angular_damp = 0.6
		var pm := PhysicsMaterial.new()
		pm.friction = 0.95
		pm.bounce = 0.08
		body.physics_material_override = pm
		var cs := CollisionShape3D.new()
		cs.name = "Shape"
		body.add_child(cs)
		var mi := MeshInstance3D.new()
		mi.name = "Mesh"
		body.add_child(mi)
	else:
		var old: Dictionary = _active.pop_front()
		body = old.body
		remove_child(body)
	return body


## material: optional Material for the chunk surface (building textures); else from hint.
func debris(pos: Vector3, count: int, size: float, material_hint: StringName, force: float, material: Material = null,
		spread := 0.6, base_vel := Vector3.ZERO) -> void:
	if fx.cam_dist(pos) > 900.0:
		return
	for i in count:
		var body := _get_body()
		var k := rng.randi() % _chunk_meshes.size()
		var s := size * rng.randf_range(0.6, 1.4)
		var cs: CollisionShape3D = body.get_node("Shape")
		var shape := ConvexPolygonShape3D.new()
		var pts := _chunk_points[k]
		var scaled := PackedVector3Array()
		scaled.resize(pts.size())
		for j in pts.size():
			scaled[j] = pts[j] * s
		shape.points = scaled
		cs.shape = shape
		var mi: MeshInstance3D = body.get_node("Mesh")
		mi.mesh = _chunk_meshes[k]
		mi.scale = Vector3.ONE * s
		mi.material_override = material if material is BaseMaterial3D else _hint_material(material_hint)
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if s > 0.25 else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		body.mass = clampf(1800.0 * s * s * s * (0.4 if material_hint == &"wood" else 1.0), 0.5, 900.0)
		body.freeze = false
		body.sleeping = false
		add_child(body)
		body.global_position = pos + fx.rand_dir() * size * spread * 2.0
		body.rotation = Vector3(rng.randf() * TAU, rng.randf() * TAU, rng.randf() * TAU)
		var dir: Vector3 = (fx.rand_dir() + Vector3.UP * 0.6).normalized()
		body.linear_velocity = base_vel + dir * force * rng.randf_range(0.4, 1.0)
		body.angular_velocity = fx.rand_dir() * rng.randf_range(2.0, 9.0)
		_active.append({"body": body, "t": 0.0, "still": 0.0, "frozen": false, "y0": 0.0})


## Frozen debris lying above the ground near p (its support collapsed): let it fall again.
func wake_debris(p: Vector3, r: float) -> void:
	for d: Dictionary in _active:
		var body: RigidBody3D = d.body
		if not d.frozen and not body.sleeping:
			continue
		var q := body.global_position
		if Vector2(q.x - p.x, q.z - p.z).length() > r or q.y - float(fx.ground_y(q)) < 0.6:
			continue
		d.frozen = false
		d.still = 0.0
		d.t = 0.0
		body.freeze = false
		body.sleeping = false
		body.linear_velocity = Vector3.DOWN * 0.5


func _update_debris(dt: float) -> void:
	var n := _active.size()
	if n == 0:
		return
	# check a quarter of the bodies per frame
	var per := maxi(8, n / 4)
	var i := 0
	while i < per and n > 0:
		_check_i = _check_i % n
		var d: Dictionary = _active[_check_i]
		var body: RigidBody3D = d.body
		d.t += dt * float(n) / float(per)
		if not d.frozen:
			if body.sleeping or (body.linear_velocity.length_squared() < 0.01 and body.angular_velocity.length_squared() < 0.04):
				d.still += dt * float(n) / float(per)
			else:
				d.still = 0.0
			if d.still > 0.5 or d.t > 20.0 or body.global_position.y < -500.0:
				body.freeze = true
				d.frozen = true
				d.t = 0.0
				d.y0 = body.global_position.y
			_check_i += 1
		elif d.t > debris_frozen_life:
			var sink: float = (d.t - debris_frozen_life) * 0.12
			var p := body.global_position
			p.y = d.y0 - sink
			body.global_position = p
			if sink > 0.7:
				_active.remove_at(_check_i)
				remove_child(body)
				_free.append(body)
				n -= 1
			else:
				_check_i += 1
		else:
			_check_i += 1
		i += 1


# ---------------------------------------------------------------------------
# building info (material class, colours, main textures) from the GLB materials
# ---------------------------------------------------------------------------
func _info(node: Node3D, type: StringName) -> Dictionary:
	if _info_cache.has(type):
		return _info_cache[type]
	var counts := {&"stone": 0, &"wood": 0, &"plaster": 0}
	var cols: Array[Color] = []
	var mats: Array[Material] = []
	var tex: Texture2D = null
	for mi in _meshes(node):
		var m := mi.mesh
		for si in m.get_surface_count():
			var mat := mi.get_active_material(si)
			if mat == null:
				continue
			if mat is BaseMaterial3D:
				mats.append(mat)
			if mat is BaseMaterial3D and (mat as BaseMaterial3D).albedo_texture:
				var tp := (mat as BaseMaterial3D).albedo_texture.resource_path.get_file()
				for key in TEXKEYS:
					if tp.contains(key):
						var e: Array = TEXKEYS[key]
						counts[e[0]] += 1
						cols.append(e[1])
						if tex == null and e[0] == &"stone":
							tex = (mat as BaseMaterial3D).albedo_texture
						break
	var kind := &"stone"
	if counts[&"wood"] > counts[&"stone"] + 1:
		kind = &"wood"
	elif counts[&"plaster"] > counts[&"stone"]:
		kind = &"plaster"
	if counts[&"wood"] + counts[&"stone"] + counts[&"plaster"] == 0:
		# shared building look (one ShaderMaterial): judge by the building's role
		var role: StringName = Defs.building(type).get("role", &"misc")
		if role in [&"camp", &"farm"]:
			kind = &"wood"
		if role in [&"camp", &"farm", &"house", &"barracks", &"range", &"stable", &"workshop", &"gate"]:
			counts[&"wood"] = 1
	if cols.is_empty():
		cols.append(HINT_COL[kind])
	var info := {"kind": kind, "cols": cols, "mats": mats, "tex": tex,
		"wood": counts[&"wood"] > 0, "dust": _dust_col(cols)}
	_info_cache[type] = info
	return info


func _dust_col(cols: Array[Color]) -> Color:
	var c := Color(0, 0, 0)
	for x in cols:
		c += x
	c /= maxf(1.0, cols.size())
	return Color(lerpf(c.r, 0.62, 0.5), lerpf(c.g, 0.56, 0.5), lerpf(c.b, 0.46, 0.5), 0.75)


func _meshes(node: Node) -> Array[MeshInstance3D]:
	var out: Array[MeshInstance3D] = []
	var stack: Array[Node] = [node]
	while stack:
		var c: Node = stack.pop_back()
		if c is MeshInstance3D and (c as MeshInstance3D).mesh and (c as MeshInstance3D).visible and not c.has_meta("fx_frac"):
			out.append(c)
		for ch in c.get_children():
			stack.append(ch)
	return out


func _local_aabb(node: Node3D) -> AABB:
	var out := AABB()
	var first := true
	var inv := node.global_transform.affine_inverse()
	for mi in _meshes(node):
		var a := (inv * mi.global_transform) * mi.mesh.get_aabb()
		out = a if first else out.merge(a)
		first = false
	return out


# ---------------------------------------------------------------------------
# damage events
# ---------------------------------------------------------------------------
func on_damaged(b: Building, amount: float, hit_pos: Vector3, kind: StringName) -> void:
	if kind == &"fire" or b.node == null or not is_instance_valid(b.node):
		return
	var last: float = b.user.get("fx.hit_t", -10.0)
	if Game.time - last < (0.05 if kind == &"crush" else 0.2):
		return
	b.user["fx.hit_t"] = Game.time
	var t0 := Time.get_ticks_usec()
	var info := _info(b.node, b.type)
	var surf := &"wood" if info.kind == &"wood" else &"stone"
	var p := hit_pos
	if p == Vector3.ZERO or p.distance_to(b.pos) > b.radius() * 2.0 + 10.0:
		p = b.closest_point(fx.cam_pos) + Vector3.UP * b.height * 0.5
	match kind:
		&"crush":
			var power := clampf(amount / 120.0, 0.6, 2.5)
			fx.frac.hit(b, p, power)
			fx.impacts.impact(p, (p - b.pos).normalized(), surf, &"bolt", power)
			debris(p, 2 + int(power * 2.0), 0.25 * power, info.kind, 4.0 + power * 2.0, _pick_mat(info))
			fx.impacts.dust(p, 1.5 + power, 0.6, &"stone" if surf == &"stone" else &"dirt")
			fx.shake(p, 0.25 * power)
		&"chop", &"blade", &"blunt":
			fx.impacts.impact(p, (p - b.pos).normalized(), surf, &"blade", 0.5)
		_:
			fx.impacts.impact(p, (p - b.pos).normalized(), surf, &"arrow", 0.3)
	_slow("hit", t0)


func _slow(what: String, t0: int) -> void:
	var ms := (Time.get_ticks_usec() - t0) / 1000.0
	if ms > 3.0 and Game.flag("bench"):
		print("FXSLOW destruction.%s %.1f ms" % [what, ms])


func on_stage(b: Building, stage: int) -> void:
	if b.node == null or not is_instance_valid(b.node) or stage >= 3:
		return
	var t0 := Time.get_ticks_usec()
	fx.frac.stage(b, stage)
	var info := _info(b.node, b.type)
	var bb := _local_aabb(b.node)
	var top := b.node.global_transform * (bb.position + bb.size * Vector3(rng.randf_range(0.3, 0.7), 0.95, rng.randf_range(0.3, 0.7)))
	_set_overlay(b.node, -1.0, 0.45 if stage == 1 else 0.85)
	fx.impacts.dust(b.pos, b.radius() * 0.7, 0.8, &"stone")
	debris(top, 3 + stage * 2, 0.3, info.kind, 3.0, _pick_mat(info))
	fx.fire.smoke_source(top, 1.2 + stage, 120.0 if stage == 1 else 200.0, &"smoulder")
	if stage == 2:
		var fp := b.node.global_transform * (bb.position + bb.size * Vector3(rng.randf_range(0.2, 0.8), rng.randf_range(0.6, 0.95), rng.randf_range(0.2, 0.8)))
		if info.wood:
			fx.fire.start_fire(fp, 1.4, 0.45, 50.0, b.node, &"object")
		else:
			fx.fire.smoke_source(fp, 2.0, 160.0, &"smoke")
	fx.shake(b.pos, 0.2)
	_slow("stage", t0)


func _pick_mat(info: Dictionary) -> Material:
	var mats: Array = info.mats
	if mats.is_empty():
		return null
	return mats[rng.randi() % mats.size()]


# ---------------------------------------------------------------------------
# damage overlay (soot + cracks), nearest buildings only
# ---------------------------------------------------------------------------
func add_char(node: Node3D, amount: float) -> void:
	if node == null or not is_instance_valid(node):
		return
	var id := node.get_instance_id()
	var cur: float = _overlays[id].char if _overlays.has(id) else 0.0
	_set_overlay(node, minf(1.0, cur + amount), -1.0)


func _set_overlay(node: Node3D, char_v: float, crack_v: float) -> void:
	var id := node.get_instance_id()
	if not _overlays.has(id):
		_overlays[id] = {"node": node, "char": 0.0, "crack": 0.0, "meshes": _meshes(node), "applied": false}
	var o: Dictionary = _overlays[id]
	if char_v >= 0.0:
		o.char = char_v
	if crack_v >= 0.0:
		o.crack = maxf(o.crack, crack_v)
	fx.frac.set_char(node, o.char, o.crack)
	if o.applied:
		_push_overlay(o)


func _push_overlay(o: Dictionary) -> void:
	for mi: MeshInstance3D in o.meshes:
		if is_instance_valid(mi):
			mi.set_instance_shader_parameter(&"char_amount", o.char)
			mi.set_instance_shader_parameter(&"crack_amount", o.crack)


func _update_overlays(dt: float) -> void:
	_overlay_t -= dt
	if _overlay_t > 0.0:
		return
	_overlay_t = 1.0
	var list: Array = []
	for id in _overlays.keys():
		var o: Dictionary = _overlays[id]
		if not is_instance_valid(o.node):
			_overlays.erase(id)
			continue
		list.append([fx.cam_dist((o.node as Node3D).global_position), id])
	list.sort_custom(func(a: Array, b: Array) -> bool: return a[0] < b[0])
	for i in list.size():
		var o: Dictionary = _overlays[list[i][1]]
		var want: bool = i < max_overlays and list[i][0] < 500.0
		if want != o.applied:
			o.applied = want
			for mi: MeshInstance3D in o.meshes:
				if is_instance_valid(mi):
					mi.material_overlay = _overlay_mat if want else null
			if want:
				_push_overlay(o)


# ---------------------------------------------------------------------------
# collapse
# ---------------------------------------------------------------------------
func collapse(b: Building) -> void:
	var node := b.node
	var is_wall := b.is_wall() and Defs.building(b.type).has("prop")
	if node == null or not is_instance_valid(node):
		_finish_rubble({"b": b, "info": {"kind": &"stone", "cols": [HINT_COL[&"stone"]], "mats": [], "tex": null, "wood": false,
				"dust": Color(0.6, 0.55, 0.47, 0.7)}, "aabb": AABB(Vector3(-b.size.x * 0.5, 0, -b.size.y * 0.5),
				Vector3(b.size.x, b.height, b.size.y)), "xf": Transform3D(b.basis(), b.pos), "wall": is_wall})
		return
	fx.arrows.clear_area(node.global_position, maxf(b.size.x, b.size.y) * 0.75 + 2.0)
	if b.role() == &"gate":
		fx.frac.doors(b)
	if fx.frac.collapse(b):
		# the fracture takes over (frac.gd); keep a low rubble bed rising under the dust
		fx.fire.stop_attached(node)
		var finfo := _info(node, b.type)
		var faabb := _local_aabb(node)
		if faabb.size == Vector3.ZERO:
			faabb = AABB(Vector3(-b.size.x * 0.5, 0, -b.size.y * 0.5), Vector3(b.size.x, b.height, b.size.y))
		var frec := {"b": b, "info": finfo, "aabb": faabb, "xf": node.global_transform, "frac": true}
		_finish_rubble(frec)
		fx.frac.set_mound(b, frec.get("rubble"), float(frec.get("rubble_y", 0.0)))
		node.visible = false
		# the standing hull no longer holds anything up; debris lying on it comes down too
		for sb in node.find_children("*", "StaticBody3D", true, false):
			(sb as StaticBody3D).collision_layer = 0
		wake_debris(node.global_position, maxf(faabb.size.x, faabb.size.z) * 0.8 + 4.0)
		_doomed.append([node, 12.0, b])
		return
	if not node.is_inside_tree():
		add_child(node)
	elif node.get_parent() != self:
		node.reparent(self, true)
	# flames on the standing building die down fast; the collapse lights the ground fire
	fx.fire.stop_attached(node)
	var info := _info(node, b.type)
	var aabb := _local_aabb(node)
	if aabb.size == Vector3.ZERO:
		aabb = AABB(Vector3(-b.size.x * 0.5, 0, -b.size.y * 0.5), Vector3(b.size.x, b.height, b.size.y))
	var h := aabb.size.y
	var xf := node.global_transform
	var root := Node3D.new()
	root.name = "Collapse_%d" % b.id
	add_child(root)
	root.global_transform = xf
	var wedges := 2 if is_wall or h < 8.0 else 3
	var cut_h := aabb.position.y + h * (rng.randf_range(0.3, 0.42) if not is_wall else 0.3)
	var center := Vector2(aabb.get_center().x, aabb.get_center().z)
	var wrot := rng.randf() * TAU
	var noise: Texture2D = fx.textures.get("noise")
	var sections: Array[Dictionary] = []
	var wall_side := 1.0 if rng.randf() < 0.5 else -1.0
	for k in wedges + 1:
		var pivot := Node3D.new()
		root.add_child(pivot)
		var pv := Vector3(center.x, cut_h, center.y)
		var out := Vector3.ZERO
		if k > 0:
			if is_wall:
				out = Vector3(0.0, 0.0, wall_side)
				var xoff := (aabb.size.x * 0.25) * (-1.0 if k == 1 else 1.0)
				pv = Vector3(center.x + xoff, cut_h, center.y + aabb.size.z * 0.5 * wall_side)
			else:
				var a := (float(k) - 0.5) / wedges * TAU - wrot
				out = Vector3(cos(a), 0.0, sin(a))
				var ext := Vector2(aabb.size.x, aabb.size.z) * 0.5
				var reach := minf(ext.x / maxf(absf(out.x), 0.01), ext.y / maxf(absf(out.z), 0.01))
				pv = Vector3(center.x, cut_h, center.y) + out * reach * 0.9
		else:
			pv = Vector3(center.x, aabb.position.y, center.y)
		pivot.position = pv
		var holder := Node3D.new()
		pivot.add_child(holder)
		holder.position = -pv
		for mi in _meshes(node):
			var dup := MeshInstance3D.new()
			dup.mesh = mi.mesh
			dup.transform = xf.affine_inverse() * mi.global_transform
			dup.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
			for si in mi.mesh.get_surface_count():
				dup.set_surface_override_material(si, _section_mat(mi.get_active_material(si), k, wedges, is_wall, cut_h, center, wrot, noise, info))
			holder.add_child(dup)
		var axis := Vector3.UP.cross(out).normalized() if k > 0 else Vector3(rng.randf_range(-1, 1), 0, rng.randf_range(-1, 1)).normalized()
		sections.append({"pivot": pivot, "base_pos": pv, "out": out, "axis": axis, "theta": 0.0, "omega": 0.0,
				"len": maxf(1.0, aabb.end.y - cut_h), "impact": false, "sink": 0.0, "sink_v": 0.0,
				"delay": rng.randf_range(0.0, 0.45) if k > 0 else 0.0, "done": false})
	node.visible = false
	b.node = node
	var rec := {"b": b, "node": node, "root": root, "t": 0.0, "sections": sections, "info": info, "aabb": aabb,
		"xf": xf, "h": h, "cut_h": cut_h, "wall": is_wall, "fell": false, "rubble": null, "rubble_y": 0.0,
		"fire": b.fire, "dust_acc": 0.0}
	_collapses.append(rec)
	fx.shake(b.pos, clampf(0.4 + h * 0.03, 0.4, 1.0))
	# rubble pile starts below ground and rises under the dust
	_finish_rubble(rec)


func _section_mat(src: Material, k: int, wedges: int, is_wall: bool, cut_h: float, center: Vector2, wrot: float,
		noise: Texture2D, info: Dictionary) -> ShaderMaterial:
	var m := ShaderMaterial.new()
	m.shader = SECTION
	if src is ShaderMaterial and (src as ShaderMaterial).shader:
		# shared building look: same shading, clipped to this section
		m.shader = SECTION_LOOK
		var sm := src as ShaderMaterial
		for u: Dictionary in sm.shader.get_shader_uniform_list():
			var v: Variant = sm.get_shader_parameter(u.name)
			if v != null:
				m.set_shader_parameter(u.name, v)
	m.set_shader_parameter("noise_tex", noise)
	m.set_shader_parameter("section", k)
	m.set_shader_parameter("wedges", wedges)
	m.set_shader_parameter("split_x", 1 if is_wall else 0)
	m.set_shader_parameter("cut_h", cut_h)
	m.set_shader_parameter("center", center)
	m.set_shader_parameter("wedge_rot", wrot)
	m.set_shader_parameter("jag", 0.6 if is_wall else 1.0)
	m.set_shader_parameter("dust_col", Color(info.dust.r, info.dust.g, info.dust.b))
	if src is BaseMaterial3D:
		var bm := src as BaseMaterial3D
		m.set_shader_parameter("albedo_col", bm.albedo_color)
		m.set_shader_parameter("roughness_val", bm.roughness)
		m.set_shader_parameter("metallic_val", bm.metallic)
		m.set_shader_parameter("uv_scale", bm.uv1_scale)
		m.set_shader_parameter("uv_offset", bm.uv1_offset)
		if bm.albedo_texture:
			m.set_shader_parameter("albedo_tex", bm.albedo_texture)
			m.set_shader_parameter("has_tex", true)
	return m


func _update_collapses(dt: float) -> void:
	var i := _collapses.size() - 1
	while i >= 0:
		var rec: Dictionary = _collapses[i]
		rec.t += dt
		if _step_collapse(rec, dt):
			_collapses.remove_at(i)
		i -= 1


func _step_collapse(rec: Dictionary, dt: float) -> bool:
	var t: float = rec.t
	var xf: Transform3D = rec.xf
	var aabb: AABB = rec.aabb
	var info: Dictionary = rec.info
	var b: Building = rec.b
	var dust_col: Color = info.dust
	var lodf: float = fx.lod(xf.origin, 120.0, 1200.0)
	var foot := maxf(aabb.size.x, aabb.size.z)
	# continuous dust from the base while it comes down
	if t < 6.0:
		rec.dust_acc += dt * (14.0 if t < 0.8 else 46.0) * maxf(lodf, 0.3) * clampf(foot / 10.0, 0.6, 2.0) * fx.particle_quality
		var n := mini(int(rec.dust_acc), 20)
		rec.dust_acc -= n
		for k in n:
			var a := rng.randf() * TAU
			var o := Vector3(cos(a), 0.0, sin(a))
			var lp := Vector3(aabb.get_center().x + o.x * aabb.size.x * 0.55, aabb.position.y + rng.randf_range(0.2, 2.5),
					aabb.get_center().z + o.z * aabb.size.z * 0.55)
			var wp := xf * lp
			var v := (xf.basis * o).normalized() * rng.randf_range(1.5, 6.0) * (0.4 if t < 0.8 else 1.0) + Vector3.UP * rng.randf_range(0.3, 2.0)
			var c := dust_col
			c.a = rng.randf_range(0.55, 0.85)
			fx.parts.emit(P.DUST, wp, v, c, rng.randf_range(8.0, 15.0), rng.randf_range(1.5, 3.5) * clampf(foot / 12.0, 0.7, 1.6), wp.y - 3.0)
	# shudder
	if t < 0.8:
		for s: Dictionary in rec.sections:
			var pv: Node3D = s.pivot
			pv.position = s.base_pos + Vector3(rng.randf_range(-1, 1), rng.randf_range(-0.5, 0.2), rng.randf_range(-1, 1)) * 0.05 * t
		if rng.randf() < dt * 6.0:
			var top := xf * (aabb.position + aabb.size * Vector3(rng.randf(), 1.0, rng.randf()))
			fx.parts.emit(P.CHUNKS, top, fx.rand_dir() * 1.5, (info.cols[0] as Color).darkened(0.2), 8.0, rng.randf_range(0.08, 0.2), fx.ground_y(top) + 0.02, 0.0)
		return false
	if not rec.fell:
		rec.fell = true
		# the break: heavy debris from the cut line, a burst of chunks
		var cnt := clampi(int(foot * 2.2), 10, 40)
		for k in cnt:
			var lp := Vector3(aabb.position.x + rng.randf() * aabb.size.x, rec.cut_h + rng.randf_range(0.0, rec.h * 0.5),
					aabb.position.z + rng.randf() * aabb.size.z)
			var wp := xf * lp
			var out := (wp - xf.origin)
			out.y = 0.0
			out = out.normalized() if out.length_squared() > 0.01 else fx.rand_dir()
			debris(wp, 1, rng.randf_range(0.25, 0.7), info.kind, rng.randf_range(2.0, 5.0), _pick_mat(info), 0.2, out * rng.randf_range(1.0, 4.0))
		for k in int(60 * lodf * fx.particle_quality):
			var wp := xf * Vector3(aabb.position.x + rng.randf() * aabb.size.x, rec.cut_h, aabb.position.z + rng.randf() * aabb.size.z)
			fx.parts.emit(P.CHUNKS, wp, fx.rand_dir() * rng.randf_range(2.0, 7.0) + Vector3.UP * 2.0, (info.cols[rng.randi() % info.cols.size()] as Color).darkened(rng.randf() * 0.3),
					rng.randf_range(10.0, 20.0), rng.randf_range(0.08, 0.25), fx.ground_y(wp) + 0.02, 0.0)
		fx.shake(xf.origin, clampf(0.5 + rec.h * 0.03, 0.5, 1.0))
	var tf := t - 0.8
	var all_done := true
	for s: Dictionary in rec.sections:
		if s.done:
			continue
		all_done = false
		var pv: Node3D = s.pivot
		var st: float = tf - s.delay
		if st < 0.0:
			continue
		if s.out == Vector3.ZERO:
			# base: crumble down into the ground with a slight lean
			s.sink_v += 2.2 * dt
			s.sink += s.sink_v * dt
			pv.position = s.base_pos - Vector3.UP * s.sink
			pv.rotation = s.axis * minf(st * 0.04, 0.07)
			if s.sink > rec.cut_h - aabb.position.y + 1.5:
				s.done = true
				pv.visible = false
		else:
			# wedge: topples outward like a falling tree, then smashes and sinks
			var L: float = s.len
			if not s.impact:
				s.omega += 1.5 * 9.81 / L * sin(s.theta + 0.06) * dt
				s.theta += s.omega * dt
				if s.theta > 1.15:
					s.impact = true
					var tip := pv.global_transform * (Vector3.UP * L * 0.6)
					fx.impacts.dust(tip, foot * 0.5, 1.6, &"stone")
					debris(tip, clampi(int(L * 1.5), 4, 14), rng.randf_range(0.3, 0.6), info.kind, 5.0, _pick_mat(info))
					fx.shake(tip, 0.6)
			else:
				s.theta = minf(s.theta + s.omega * 0.15 * dt, 1.5)
				s.sink_v += 4.0 * dt
				s.sink += s.sink_v * dt
			pv.position = s.base_pos - Vector3.UP * s.sink
			pv.basis = Basis(s.axis, s.theta)
			if s.sink > L + 2.5:
				s.done = true
				pv.visible = false
	# rubble rises from below
	var rub: Node3D = rec.rubble
	if rub and is_instance_valid(rub):
		var k2 := clampf((t - 1.0) / 3.5, 0.0, 1.0)
		k2 = 1.0 - (1.0 - k2) * (1.0 - k2)
		rub.position.y = lerpf(rec.rubble_y, 0.0, k2)
	if all_done or t > 9.0:
		var root: Node3D = rec.root
		if is_instance_valid(root):
			root.queue_free()
		var node: Node3D = rec.node
		if is_instance_valid(node):
			node.queue_free()
		if b.node == node:
			b.node = null
		# final billow and lasting smoke
		var c := xf * aabb.get_center()
		c.y = fx.ground_y(c)
		fx.impacts.dust(c, foot * 0.7, 1.4, &"stone")
		fx.fire.smoke_source(c + Vector3.UP * 0.5, foot * 0.35, 240.0, &"smoulder")
		if rec.fire > 0.05 or (info.wood and rng.randf() < 0.6):
			fx.fire.start_fire(c, foot * 0.35, clampf(maxf(rec.fire, 0.5), 0.4, 1.2), rng.randf_range(60.0, 140.0), null, &"ground")
			if not b.role() in [&"temple", &"wonder"]:
				fx.wildfire.ignite_area(c, foot * 0.6, 0.6)
		return true
	return false


## Rubble pile (procedural) and, for walls, the culture's ruin prop.
func _finish_rubble(rec: Dictionary) -> void:
	var b: Building = rec.b
	var info: Dictionary = rec.info
	var aabb: AABB = rec.aabb
	var xf: Transform3D = rec.xf
	var root := Node3D.new()
	root.name = "Rubble_%d" % b.id
	add_child(root)
	var gpos := xf.origin
	gpos.y = fx.ground_y(gpos)
	root.global_transform = Transform3D(xf.basis.orthonormalized(), gpos)
	var holder := Node3D.new()
	root.add_child(holder)
	var pile_h := clampf(aabb.size.y * 0.22, 0.8, 3.6)
	if rec.get("frac", false):
		pile_h = clampf(aabb.size.y * 0.1, 0.6, 2.6)
	elif rec.get("wall", false):
		pile_h = 1.0
		var cul: StringName = Defs.building(b.type).get("culture", &"crusader")
		if cul == &"any":
			var f := Game.faction(b.faction)
			cul = f.culture if f else &"crusader"
		var ruin: StringName = Defs.CULTURES.get(cul, Defs.CULTURES[&"crusader"]).get("ruin", &"KingdomRuin")
		var rp := Defs.prop_path(ruin)
		if ResourceLoader.exists(rp):
			var rn: Node3D = (load(rp) as PackedScene).instantiate()
			holder.add_child(rn)
			rn.position = Vector3(aabb.get_center().x, 0.0, aabb.get_center().z)
			rn.scale = Vector3(clampf(aabb.size.x / 6.0, 0.6, 2.5), 1.0, 1.0)
	var mi := MeshInstance3D.new()
	mi.mesh = _rubble_mesh(aabb, pile_h, info, b.id)
	var m := StandardMaterial3D.new()
	m.vertex_color_use_as_albedo = true
	m.roughness = 0.95
	if info.tex:
		m.albedo_texture = info.tex
		m.uv1_triplanar = true
		m.uv1_scale = Vector3(0.35, 0.35, 0.35)
	else:
		m.albedo_texture = fx.textures.get("noise")
		m.uv1_triplanar = true
		m.uv1_scale = Vector3(1.2, 1.2, 1.2)
	mi.material_override = m
	holder.add_child(mi)
	if rec.has("sections") or rec.get("frac", false):
		rec.rubble = holder
		rec.rubble_y = -pile_h - 0.6
		holder.position.y = rec.rubble_y
	elif not rec.get("frac", false):
		fx.impacts.dust(gpos, maxf(aabb.size.x, aabb.size.z) * 0.6, 1.2, &"stone")
		fx.fire.smoke_source(gpos + Vector3.UP * 0.5, maxf(aabb.size.x, aabb.size.z) * 0.3, 200.0, &"smoulder")
	# scorched, dusty ground under the pile
	fx.decals.scorch(gpos, maxf(aabb.size.x, aabb.size.z) * 1.35, &"scorch", 0.0, 0.55)


func _rubble_mesh(aabb: AABB, pile_h: float, info: Dictionary, seed: int) -> ArrayMesh:
	var r := RandomNumberGenerator.new()
	r.seed = seed * 7919 + 13
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var cx := aabb.get_center().x
	var cz := aabb.get_center().z
	var ex := aabb.size.x * 0.55
	var ez := aabb.size.z * 0.55
	var cols: Array = info.cols
	var n := clampi(int(aabb.size.x * aabb.size.z * 1.3), 40, 260)
	# low mound under the blocks
	_mound(st, cx, cz, ex * 1.05, ez * 1.05, pile_h * 0.75, (cols[0] as Color).darkened(0.25), r)
	for i in n:
		var a := r.randf() * TAU
		var d := sqrt(r.randf())
		var x := cx + cos(a) * d * ex
		var z := cz + sin(a) * d * ez
		var hh := pile_h * (1.0 - d * d) * r.randf_range(0.5, 1.05)
		var s := r.randf_range(0.25, 1.1) * clampf(pile_h / 2.0, 0.6, 1.3)
		var size := Vector3(s * r.randf_range(0.7, 1.4), s * r.randf_range(0.4, 0.8), s * r.randf_range(0.7, 1.3))
		var basis := Basis.from_euler(Vector3(r.randf_range(-0.5, 0.5), r.randf() * TAU, r.randf_range(-0.5, 0.5)))
		var col: Color = (cols[r.randi() % cols.size()] as Color).darkened(r.randf_range(0.0, 0.35))
		_box(st, Transform3D(basis, Vector3(x, hh, z)), size, col)
	if info.wood:
		for i in r.randi_range(5, 12):
			var a := r.randf() * TAU
			var d := sqrt(r.randf()) * 0.8
			var p := Vector3(cx + cos(a) * d * ex, pile_h * r.randf_range(0.2, 0.8), cz + sin(a) * d * ez)
			var basis := Basis.from_euler(Vector3(r.randf_range(-0.6, 0.6), r.randf() * TAU, r.randf_range(-0.4, 0.4)))
			var charred := Color(0.1, 0.07, 0.05) if r.randf() < 0.6 else Color(0.33, 0.23, 0.14)
			_box(st, Transform3D(basis, p), Vector3(0.22, 0.22, r.randf_range(2.5, 5.0)), charred)
	return st.commit()


func _box(st: SurfaceTool, xf: Transform3D, size: Vector3, col: Color) -> void:
	var h := size * 0.5
	var faces := [
		[Vector3(1, 0, 0), [Vector3(1, -1, -1), Vector3(1, 1, -1), Vector3(1, 1, 1), Vector3(1, -1, 1)]],
		[Vector3(-1, 0, 0), [Vector3(-1, -1, 1), Vector3(-1, 1, 1), Vector3(-1, 1, -1), Vector3(-1, -1, -1)]],
		[Vector3(0, 1, 0), [Vector3(-1, 1, -1), Vector3(-1, 1, 1), Vector3(1, 1, 1), Vector3(1, 1, -1)]],
		[Vector3(0, -1, 0), [Vector3(-1, -1, 1), Vector3(-1, -1, -1), Vector3(1, -1, -1), Vector3(1, -1, 1)]],
		[Vector3(0, 0, 1), [Vector3(1, -1, 1), Vector3(1, 1, 1), Vector3(-1, 1, 1), Vector3(-1, -1, 1)]],
		[Vector3(0, 0, -1), [Vector3(-1, -1, -1), Vector3(-1, 1, -1), Vector3(1, 1, -1), Vector3(1, -1, -1)]],
	]
	for f in faces:
		var n: Vector3 = xf.basis * (f[0] as Vector3)
		n = n.normalized()
		var q: Array = f[1]
		var v: Array[Vector3] = []
		for c in q:
			v.append(xf * ((c as Vector3) * h))
		# ensure clockwise winding seen from outside (Godot front faces)
		if (v[1] - v[0]).cross(v[2] - v[0]).dot(n) > 0.0:
			v.reverse()
		for idx in [0, 1, 2, 0, 2, 3]:
			st.set_color(col)
			st.set_normal(n)
			st.add_vertex(v[idx])


func _mound(st: SurfaceTool, cx: float, cz: float, ex: float, ez: float, h: float, col: Color, r: RandomNumberGenerator) -> void:
	var seg := 10
	var rings := 4
	var pts := []
	for j in rings + 1:
		var row := []
		var rr := 1.0 - float(j) / rings
		for i in seg:
			var a := TAU * i / seg
			var jit := r.randf_range(0.85, 1.15) if j < rings else 1.0
			var y := h * (1.0 - rr * rr) * r.randf_range(0.85, 1.1) - 0.15
			if j == 0:
				y = -0.3
			row.append(Vector3(cx + cos(a) * ex * rr * jit, y, cz + sin(a) * ez * rr * jit))
		pts.append(row)
	for j in rings:
		for i in seg:
			var a: Vector3 = pts[j][i]
			var b: Vector3 = pts[j][(i + 1) % seg]
			var c: Vector3 = pts[j + 1][(i + 1) % seg]
			var d: Vector3 = pts[j + 1][i]
			for tri in [[a, b, c], [a, c, d]]:
				var t0: Vector3 = tri[0]
				var t1: Vector3 = tri[1]
				var t2: Vector3 = tri[2]
				var nn := (t1 - t0).cross(t2 - t0)
				if nn.y > 0.0:
					var tmp := t1
					t1 = t2
					t2 = tmp
					nn = -nn
				nn = -nn.normalized()
				for v in [t0, t1, t2]:
					st.set_color(col)
					st.set_normal(nn)
					st.add_vertex(v)


func update(dt: float) -> void:
	if dt > 0.0:
		_update_collapses(dt)
		_update_debris(dt)
		var i := _doomed.size() - 1
		while i >= 0:
			var e: Array = _doomed[i]
			e[1] = float(e[1]) - dt
			if float(e[1]) <= 0.0:
				if is_instance_valid(e[0]):
					(e[0] as Node).queue_free()
				var db: Building = e[2]
				if db.node == e[0]:
					db.node = null
				_doomed.remove_at(i)
			i -= 1
	_update_overlays(maxf(dt, 0.016))
