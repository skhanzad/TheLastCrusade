extends Node3D
## Gore (only with Game.setup.gore): dismemberment on killing blows, severed heads/arms as
## physics gibs (<Model>_head.glb when the animation pass provides it, else a procedural head
## per culture), pulsing neck/stump fountains, blood trails where gibs roll, mangled bodies.

const P := preload("res://fx/particles.gd")

var fx: Node3D
var rng := RandomNumberGenerator.new()
var max_gibs := 48
var gib_life := 240.0           ## seconds a settled gib stays before sinking away
var max_fountains := 10

var _gibs: Array[Dictionary] = []
var _fountains: Array[Dictionary] = []
var _head_scenes := {}          ## model -> PackedScene or null
var _proc_heads := {}           ## culture -> Mesh
var _arm_meshes := {}           ## culture -> Mesh
var _gib_mat: StandardMaterial3D
var _check_t := 0.0


func setup(f: Node3D) -> void:
	fx = f
	rng.seed = 666
	_gib_mat = StandardMaterial3D.new()
	_gib_mat.vertex_color_use_as_albedo = true
	_gib_mat.vertex_color_is_srgb = true
	_gib_mat.roughness = 0.55
	# severed-head models (content: assets/units/<Model>_head.glb) load in the background so
	# the first decapitation of each model does not hitch
	if fx.gore_enabled:
		for m in Defs.MODELS:
			var path := _head_path(m)
			if ResourceLoader.exists(path):
				ResourceLoader.load_threaded_request(path, "PackedScene")


func on_kill(s: Soldier, _killer: Soldier, dir: Vector3, kind: StringName) -> void:
	var dmg: float = s.user.get("fx.last_dmg", 10.0)
	var heavy := clampf(dmg / 10.0, 0.5, 1.4)
	var r := rng.randf()
	match kind:
		&"chop":
			if r < 0.15 * heavy:
				dismember(s, Soldier.GORE_HEAD, dir)
			elif r < 0.23 * heavy:
				dismember(s, Soldier.GORE_ARM_R if rng.randf() < 0.6 else Soldier.GORE_ARM_L, dir)
		&"blade":
			if r < 0.11 * heavy:
				dismember(s, Soldier.GORE_HEAD, dir)
			elif r < 0.18 * heavy:
				dismember(s, Soldier.GORE_ARM_R if rng.randf() < 0.5 else Soldier.GORE_ARM_L, dir)
		&"crush":
			mangle(s, dir)
			if r < 0.25:
				dismember(s, Soldier.GORE_HEAD if rng.randf() < 0.4 else Soldier.GORE_ARM_L, dir)
		&"trample":
			fx.blood.spray(s.pos + Vector3.UP * 0.4, dir, 2.0, &"trample")
			fx.decals.blood(s.pos, 1.6, &"smear", atan2(dir.x, dir.z), 0.3, 0.2)
		&"pierce":
			if dmg > 18.0:
				fx.blood.spray(s.pos + Vector3.UP * 1.25, dir, 2.0, &"pierce")


## Smashed by a boulder / collapse: massive burst, flesh bits, big smear.
func mangle(s: Soldier, dir: Vector3) -> void:
	var p := s.pos + Vector3.UP * 0.8
	fx.blood.spray(p, dir + Vector3.UP * 0.5, 2.6, &"crush")
	fx.blood.spray(p, -dir + Vector3.UP * 0.5, 1.6, &"crush")
	var gy: float = fx.ground_y(p)
	var lodf: float = fx.lod(p, 40.0, 200.0)
	for k in int(14 * lodf):
		var v: Vector3 = fx.rand_dir() * rng.randf_range(2.0, 6.0) + Vector3.UP * rng.randf_range(1.5, 4.0)
		var red := rng.randf() < 0.75
		fx.parts.emit(P.CHUNKS, p, v, Color(0.3, 0.035, 0.03) if red else Color(0.75, 0.68, 0.6),
				rng.randf_range(15.0, 30.0), rng.randf_range(0.03, 0.09), gy + 0.01, 0.9 if red else 0.3)
	fx.decals.blood(Vector3(s.pos.x, gy, s.pos.z), 2.4, &"spatter", atan2(dir.x, dir.z), 0.2, 0.15)
	s.blood = 1.0
	_near_player_splash(p, 0.6)


func dismember(s: Soldier, part: int, dir: Vector3) -> bool:
	if s.gore & part:
		return false
	s.gore |= part
	var bone := &"Head"
	var stump := &"Neck"
	if part == Soldier.GORE_ARM_R:
		bone = &"LowerArm.R"
		stump = &"UpperArm.R"
	elif part == Soldier.GORE_ARM_L:
		bone = &"LowerArm.L"
		stump = &"UpperArm.L"
	var p: Vector3 = _bone_pos(s, bone)
	var d := dir.normalized() if dir.length_squared() > 0.01 else -s.forward()
	fx.ragdolls.hide_part(s, part)
	_spawn_gib(s, part, p, d)
	fx.blood.spray(p, d + Vector3.UP * 0.4, 2.2, &"chop")
	fx.blood.spray(p, Vector3.UP + d * 0.3, 1.4, &"pierce")
	if _fountains.size() >= max_fountains:
		_fountains.pop_front()
	_fountains.append({"s": s, "bone": stump, "t": 0.0, "dur": rng.randf_range(1.6, 3.2), "dir": d,
			"phase": rng.randf(), "head": part == Soldier.GORE_HEAD})
	s.blood = 1.0
	_near_player_splash(p, 0.8)
	return true


func _near_player_splash(p: Vector3, amount: float) -> void:
	var e: Soldier = fx.embodied
	if e and e.alive and e.pos.distance_squared_to(p) < 6.25:
		fx.screen.add_blood(amount)
	elif fx.cam and fx.cam_pos.distance_squared_to(p) < 4.0:
		fx.screen.add_blood(amount * 0.5)


func _bone_pos(s: Soldier, bone: StringName) -> Vector3:
	var rp: Variant = fx.ragdolls.bone_world(s, bone)
	if rp != null:
		return rp
	if Game.crowd:
		return Game.crowd.bone_world(s, bone)
	return s.pos + Vector3.UP * 1.6


func update(dt: float) -> void:
	if dt <= 0.0:
		return
	# neck / stump fountains: heartbeat pulses that weaken
	var i := _fountains.size() - 1
	while i >= 0:
		var f: Dictionary = _fountains[i]
		f.t += dt
		var s: Soldier = f.s
		if f.t > f.dur:
			_fountains.remove_at(i)
			i -= 1
			continue
		var beat := fmod(f.t * 1.7 + f.phase, 1.0)
		var strength: float = (1.0 - f.t / f.dur) * (1.0 if beat < 0.28 else 0.25)
		var p := _bone_pos(s, f.bone)
		var lodf: float = fx.lod(p, 30.0, 160.0)
		if lodf > 0.0:
			var k := clampf((Game.time - s.death_time) / 1.1, 0.0, 1.0) if s.death_time >= 0.0 else 0.0
			var fall: Vector3 = s.user.get("fx.fall", f.dir)
			var axis := (Vector3.UP * (1.0 - k) + fall * k * 0.8 + Vector3.UP * 0.35).normalized()
			if not f.head:
				axis = (fall * 0.6 + Vector3.UP * 0.4 + fx.rand_dir() * 0.3).normalized()
			var gy: float = fx.ground_y(p)
			var n: int = int(ceil(9.0 * strength * lodf * fx.particle_quality))
			for j in n:
				var v: Vector3 = (axis + fx.rand_dir() * 0.18) * rng.randf_range(1.5, 4.2) * (0.5 + strength)
				fx.parts.emit(P.DROPS, p, v, Color(0.3, 0.012, 0.01, 1.0), 2.0, rng.randf_range(0.014, 0.032), gy)
			if beat < 0.05 and rng.randf() < 0.6:
				var land := p + Vector3(axis.x, 0.0, axis.z) * rng.randf_range(0.4, 1.2)
				land.y = fx.ground_y(land)
				fx.decals.blood(land, rng.randf_range(0.4, 0.8), &"spatter", atan2(axis.x, axis.z), 0.35, 0.1)
		i -= 1
	# gibs: trails, settle, sink away
	_check_t += dt
	if _check_t < 0.12:
		return
	var step := _check_t
	_check_t = 0.0
	i = _gibs.size() - 1
	while i >= 0:
		var g: Dictionary = _gibs[i]
		var body: RigidBody3D = g.body
		if not is_instance_valid(body):
			_gibs.remove_at(i)
			i -= 1
			continue
		g.age += step
		if not g.settled:
			var v := body.linear_velocity
			var gp := body.global_position
			var gy: float = fx.ground_y(gp)
			if v.length_squared() > 0.4 and gp.y - gy < 0.35:
				fx.decals.blood(Vector3(gp.x, gy, gp.z), rng.randf_range(0.22, 0.42), &"smear" if v.length_squared() > 4.0 else &"drip",
						atan2(v.x, v.z), 0.0, 0.1, 0.8)
			if (body.sleeping or v.length_squared() < 0.02) and g.age > 1.0:
				g.still += step
			else:
				g.still = 0.0
			if g.still > 0.6 or g.age > 12.0:
				g.settled = true
				body.freeze = true
				fx.decals.blood(Vector3(gp.x, gy, gp.z), rng.randf_range(0.5, 0.8), &"pool", 0.0, 0.0, 7.0)
		elif g.age > gib_life:
			body.position.y -= step * 0.08
			if g.age > gib_life + 4.0:
				body.queue_free()
				_gibs.remove_at(i)
		i -= 1


func _spawn_gib(s: Soldier, part: int, p: Vector3, d: Vector3) -> void:
	if _gibs.size() >= max_gibs:
		var old: Dictionary = _gibs.pop_front()
		if is_instance_valid(old.body):
			old.body.queue_free()
	var body := RigidBody3D.new()
	body.collision_layer = 1 << 3
	body.collision_mask = 1 | 2 | (1 << 3)
	body.can_sleep = true
	body.angular_damp = 1.2
	body.linear_damp = 0.15
	var pm := PhysicsMaterial.new()
	pm.friction = 0.9
	pm.bounce = 0.12
	body.physics_material_override = pm
	var cs := CollisionShape3D.new()
	var visual: Node3D
	if part == Soldier.GORE_HEAD:
		body.mass = 4.5
		var sh := SphereShape3D.new()
		sh.radius = 0.11
		cs.shape = sh
		visual = _head_visual(s)
	else:
		body.mass = 3.0
		var cap := CapsuleShape3D.new()
		cap.radius = 0.05
		cap.height = 0.5
		cs.shape = cap
		var mi := MeshInstance3D.new()
		mi.mesh = _arm_mesh(_culture(s))
		mi.material_override = _gib_mat
		visual = mi
	body.add_child(cs)
	body.add_child(visual)
	add_child(body)
	body.global_position = p
	body.rotation = Vector3(rng.randf() * TAU, rng.randf() * TAU, 0.0)
	body.linear_velocity = s.vel * 0.5 + d * rng.randf_range(2.0, 4.5) + Vector3.UP * rng.randf_range(2.0, 4.0)
	body.angular_velocity = fx.rand_dir() * rng.randf_range(6.0, 14.0)
	_gibs.append({"body": body, "age": 0.0, "still": 0.0, "settled": false})


func _head_path(model: StringName) -> String:
	return "res://assets/units/%s_head.glb" % String(model)


func _culture(s: Soldier) -> StringName:
	return Defs.MODELS.get(s.model, {}).get("culture", &"crusader")


func _head_visual(s: Soldier) -> Node3D:
	var path := _head_path(s.model)
	if not _head_scenes.has(s.model):
		if not ResourceLoader.exists(path):
			_head_scenes[s.model] = null
		else:
			var st := ResourceLoader.load_threaded_get_status(path)
			if st == ResourceLoader.THREAD_LOAD_LOADED:
				_head_scenes[s.model] = ResourceLoader.load_threaded_get(path)
			elif st == ResourceLoader.THREAD_LOAD_INVALID_RESOURCE:
				ResourceLoader.load_threaded_request(path, "PackedScene")
	var ps: PackedScene = _head_scenes.get(s.model)
	if ps:
		var n: Node3D = ps.instantiate()
		# centre the head on the body: the gib GLB is authored around the neck
		var holder := Node3D.new()
		holder.add_child(n)
		n.position = Vector3(0, -0.08, 0)
		return holder
	var mi := MeshInstance3D.new()
	var cul := _culture(s)
	mi.mesh = _proc_head(cul, s.model)
	mi.material_override = _gib_mat
	return mi


## Procedural severed head: skull, face, neck stump and helmet / turban / hood by culture.
func _proc_head(cul: StringName, model: StringName) -> Mesh:
	var key := String(cul) + ("_civ" if model in [&"Farmer", &"Villager", &"Grower", &"Weaver", &"Monk", &"Scribe"] else "")
	if _proc_heads.has(key):
		return _proc_heads[key]
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var skin := Color(0.55, 0.38, 0.29) if cul == &"crusader" else Color(0.45, 0.3, 0.21)
	_sphere(st, Vector3(0, 0, 0.0), Vector3(0.095, 0.115, 0.105), skin, 10, 8)
	# nose / face bulge
	_sphere(st, Vector3(0, -0.01, 0.085), Vector3(0.025, 0.035, 0.03), skin.darkened(0.1), 6, 4)
	# neck stump: torn flesh + bone
	_cylinder(st, Vector3(0, -0.11, -0.01), 0.055, 0.07, Color(0.34, 0.03, 0.025), 10)
	_disc(st, Vector3(0, -0.147, -0.01), 0.055, Color(0.42, 0.02, 0.02), 10)
	_disc(st, Vector3(0, -0.149, -0.02), 0.015, Color(0.85, 0.8, 0.7), 6)
	if key.ends_with("_civ"):
		_sphere(st, Vector3(0, 0.035, -0.01), Vector3(0.1, 0.09, 0.11), Color(0.25, 0.17, 0.1), 10, 6)
	elif cul == &"crusader":
		# steel nasal helm + mail coif
		_sphere(st, Vector3(0, 0.035, 0.0), Vector3(0.108, 0.105, 0.115), Color(0.42, 0.42, 0.44), 12, 8)
		_cylinder(st, Vector3(0, -0.04, -0.005), 0.104, 0.09, Color(0.3, 0.3, 0.32), 12)
		_sphere(st, Vector3(0, 0.0, 0.112), Vector3(0.012, 0.05, 0.01), Color(0.45, 0.45, 0.47), 4, 4)
	else:
		# turban over a spiked cap, dark beard
		_sphere(st, Vector3(0, 0.06, -0.005), Vector3(0.125, 0.085, 0.13), Color(0.86, 0.82, 0.72), 12, 8)
		_sphere(st, Vector3(0, 0.11, -0.005), Vector3(0.05, 0.07, 0.05), Color(0.4, 0.4, 0.42), 6, 5)
		_sphere(st, Vector3(0, -0.07, 0.06), Vector3(0.07, 0.06, 0.05), Color(0.08, 0.06, 0.05), 8, 6)
	st.generate_normals()
	var m := st.commit()
	_proc_heads[key] = m
	return m


## Severed arm: torn stump (flesh, bone, blood-soaked sleeve) at the top, upper arm, bent
## forearm, hand / glove. Sleeve by culture (mail for crusaders, cloth for the sultanate).
func _arm_mesh(cul: StringName) -> Mesh:
	if _arm_meshes.has(cul):
		return _arm_meshes[cul]
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var crus := cul == &"crusader"
	var sleeve := Color(0.33, 0.33, 0.35) if crus else Color(0.52, 0.46, 0.36)
	var cuff := Color(0.3, 0.22, 0.15) if crus else Color(0.45, 0.4, 0.31)
	var hand := Color(0.27, 0.19, 0.13) if crus else Color(0.52, 0.36, 0.26)
	var soaked := Color(0.22, 0.02, 0.015)
	var elbow := Vector3(0.0, 0.0, 0.0)
	var wrist := Vector3(0.0, -0.23, 0.09)
	_tube(st, Vector3(0, 0.25, 0), Vector3(0, 0.17, 0), 0.056, 0.055, soaked, 9)
	_tube(st, Vector3(0, 0.17, 0), elbow, 0.055, 0.05, sleeve, 9)
	_sphere(st, elbow, Vector3(0.05, 0.05, 0.05), sleeve, 9, 5)
	_tube(st, elbow, wrist, 0.049, 0.04, sleeve, 9)
	_tube(st, wrist, wrist + (wrist - elbow).normalized() * 0.035, 0.044, 0.044, cuff, 9)
	_sphere(st, wrist + (wrist - elbow).normalized() * 0.09, Vector3(0.042, 0.065, 0.028), hand, 7, 5)
	# torn stump: flesh, a ring of fat and the bone
	_disc(st, Vector3(0, 0.251, 0), 0.05, Color(0.45, 0.03, 0.03), 9)
	_disc(st, Vector3(0, 0.252, 0), 0.028, Color(0.62, 0.12, 0.1), 7)
	_disc(st, Vector3(0, 0.253, 0), 0.013, Color(0.86, 0.8, 0.68), 6)
	st.generate_normals()
	var m := st.commit()
	_arm_meshes[cul] = m
	return m


## Tapered tube from p0 (bottom) to p1 (top), radii r0 / r1 (clockwise front faces).
func _tube(st: SurfaceTool, p0: Vector3, p1: Vector3, r0: float, r1: float, col: Color, seg: int) -> void:
	var ax := (p0 - p1).normalized() if p0.y > p1.y else (p1 - p0).normalized()
	var lo := p1 if p0.y > p1.y else p0
	var hi := p0 if p0.y > p1.y else p1
	var rl := r1 if p0.y > p1.y else r0
	var rh := r0 if p0.y > p1.y else r1
	var u := ax.cross(Vector3.FORWARD)
	if u.length_squared() < 1e-4:
		u = ax.cross(Vector3.RIGHT)
	u = u.normalized()
	var v := u.cross(ax).normalized()   # (u, ax, v) right-handed like (X, Y, Z) in _cylinder
	for i in seg:
		var u0 := TAU * i / seg
		var u1 := TAU * (i + 1) / seg
		var a := hi + (u * cos(u0) + v * sin(u0)) * rh
		var b := hi + (u * cos(u1) + v * sin(u1)) * rh
		var cc := lo + (u * cos(u1) + v * sin(u1)) * rl
		var d := lo + (u * cos(u0) + v * sin(u0)) * rl
		for p in [a, cc, b, a, d, cc]:
			st.set_color(col)
			st.add_vertex(p)


func _sphere(st: SurfaceTool, c: Vector3, r: Vector3, col: Color, seg: int, rings: int) -> void:
	for j in rings:
		var v0 := PI * j / rings
		var v1 := PI * (j + 1) / rings
		for i in seg:
			var u0 := TAU * i / seg
			var u1 := TAU * (i + 1) / seg
			var a := c + Vector3(sin(v0) * cos(u0), cos(v0), sin(v0) * sin(u0)) * r
			var b := c + Vector3(sin(v0) * cos(u1), cos(v0), sin(v0) * sin(u1)) * r
			var cc := c + Vector3(sin(v1) * cos(u1), cos(v1), sin(v1) * sin(u1)) * r
			var d := c + Vector3(sin(v1) * cos(u0), cos(v1), sin(v1) * sin(u0)) * r
			for p in [a, cc, b, a, d, cc]:
				st.set_color(col)
				st.add_vertex(p)


func _cylinder(st: SurfaceTool, c: Vector3, r: float, h: float, col: Color, seg: int) -> void:
	for i in seg:
		var u0 := TAU * i / seg
		var u1 := TAU * (i + 1) / seg
		var a := c + Vector3(cos(u0) * r, h * 0.5, sin(u0) * r)
		var b := c + Vector3(cos(u1) * r, h * 0.5, sin(u1) * r)
		var cc := c + Vector3(cos(u1) * r, -h * 0.5, sin(u1) * r)
		var d := c + Vector3(cos(u0) * r, -h * 0.5, sin(u0) * r)
		for p in [a, cc, b, a, d, cc]:
			st.set_color(col)
			st.add_vertex(p)


func _disc(st: SurfaceTool, c: Vector3, r: float, col: Color, seg: int) -> void:
	var down := c.y < 0.0
	for i in seg:
		var u0 := TAU * i / seg
		var u1 := TAU * (i + 1) / seg
		var a := c + Vector3(cos(u0) * r, 0, sin(u0) * r)
		var b := c + Vector3(cos(u1) * r, 0, sin(u1) * r)
		var pts := [c, b, a] if down else [c, a, b]
		for p in pts:
			st.set_color(col)
			st.add_vertex(p)


func gib_count() -> int:
	return _gibs.size()
