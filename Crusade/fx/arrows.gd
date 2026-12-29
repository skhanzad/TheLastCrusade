extends Node3D
## Stuck arrows: one instanced mesh (shaft, iron head, fletching) in two MultiMeshes.
##   static  — ground, buildings, settled corpses: ring buffer, written once per arrow
##   dynamic — stuck in living / falling / ragdolling soldiers: rewritten every frame from the
##             soldier's pos+yaw (or the ragdoll chest bone) with one bulk buffer upload.
## When a soldier dies the arrow follows the fall, then becomes static on the corpse.

var fx: Node3D
var rng := RandomNumberGenerator.new()
var static_cap := 5000
var dyn_cap := 384
var draw_dist := 220.0

var _smm: MultiMesh
var _dmm: MultiMesh
var _snext := 0
var _scount := 0
var _dyn: Array[Dictionary] = []
var _buf := PackedFloat32Array()
var _spos := PackedVector3Array()           ## static arrow positions (to clear a fallen building)
var _hidden := Transform3D(Basis.from_scale(Vector3(0.0001, 0.0001, 0.0001)), Vector3(0, -1000, 0))


func setup(f: Node3D) -> void:
	fx = f
	rng.seed = 1396
	var mesh := _arrow_mesh()
	var mat := StandardMaterial3D.new()
	mat.vertex_color_use_as_albedo = true
	mat.roughness = 0.7
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	_smm = _make_mm(mesh, static_cap, "StuckArrows", mat)
	_dmm = _make_mm(mesh, dyn_cap, "StuckArrowsDyn", mat)
	_buf.resize(dyn_cap * 12)
	_spos.resize(static_cap)


func _make_mm(mesh: Mesh, cap: int, nm: String, mat: Material) -> MultiMesh:
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.mesh = mesh
	mm.instance_count = cap
	mm.visible_instance_count = 0
	mm.custom_aabb = AABB(Vector3(-3000, -500, -3000), Vector3(6000, 2000, 6000))
	var mmi := MultiMeshInstance3D.new()
	mmi.name = nm
	mmi.multimesh = mm
	mmi.material_override = mat
	mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	mmi.visibility_range_end = 0.0
	add_child(mmi)
	return mm


func count() -> int:
	return _scount + _dyn.size()


## Arrow mesh: tip at the origin, shaft along -Z (0.82 m), fletching near the nock.
func _arrow_mesh() -> Mesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var wood := Color(0.42, 0.31, 0.19)
	var iron := Color(0.16, 0.16, 0.17)
	var feather := Color(0.78, 0.74, 0.66)
	var r := 0.0055
	var L := 0.82
	# shaft: 4-sided prism
	var sides := 4
	for i in sides:
		var a0 := TAU * i / sides
		var a1 := TAU * (i + 1) / sides
		var p0 := Vector3(cos(a0) * r, sin(a0) * r, -0.06)
		var p1 := Vector3(cos(a1) * r, sin(a1) * r, -0.06)
		var p2 := Vector3(cos(a1) * r, sin(a1) * r, -L)
		var p3 := Vector3(cos(a0) * r, sin(a0) * r, -L)
		_quad(st, p0, p1, p2, p3, wood)
	# bodkin head: pyramid
	var hb := -0.065
	var hw := 0.011
	var base := [Vector3(hw, 0, hb), Vector3(0, hw, hb), Vector3(-hw, 0, hb), Vector3(0, -hw, hb)]
	for i in 4:
		_tri(st, Vector3.ZERO, base[i], base[(i + 1) % 4], iron)
	# fletching: two crossed quads
	var f0 := -L + 0.03
	var f1 := -L + 0.2
	_quad(st, Vector3(0, 0, f0), Vector3(0, 0, f1), Vector3(0.028, 0, f1 + 0.03), Vector3(0.024, 0, f0), feather)
	_quad(st, Vector3(0, 0, f0), Vector3(0, 0, f1), Vector3(-0.028, 0, f1 + 0.03), Vector3(-0.024, 0, f0), feather)
	_quad(st, Vector3(0, 0, f0), Vector3(0, 0, f1), Vector3(0, 0.028, f1 + 0.03), Vector3(0, 0.024, f0), feather.darkened(0.25))
	_quad(st, Vector3(0, 0, f0), Vector3(0, 0, f1), Vector3(0, -0.028, f1 + 0.03), Vector3(0, -0.024, f0), feather.darkened(0.25))
	st.generate_normals()
	return st.commit()


func _quad(st: SurfaceTool, a: Vector3, b: Vector3, c: Vector3, d: Vector3, col: Color) -> void:
	_tri(st, a, b, c, col)
	_tri(st, a, c, d, col)


func _tri(st: SurfaceTool, a: Vector3, b: Vector3, c: Vector3, col: Color) -> void:
	for v in [a, b, c]:
		st.set_color(col)
		st.add_vertex(v)


func _arrow_xf(pos: Vector3, dir: Vector3, depth: float) -> Transform3D:
	var d := dir.normalized() if dir.length_squared() > 1e-4 else Vector3.DOWN
	var up := Vector3.UP if absf(d.y) < 0.98 else Vector3.RIGHT
	var b := Basis.looking_at(-d, up)          # -Z looks along -d  ->  +Z (tip) along d
	b = b * Basis(Vector3.BACK, rng.randf() * TAU)
	return Transform3D(b, pos + d * depth)


func stick(pos: Vector3, dir: Vector3, attach: Soldier) -> void:
	var d := dir
	if attach == null:
		# arrows that land on the ground dig in at their arrival angle (+ a little wobble)
		d = (dir.normalized() + fx.rand_dir() * 0.08)
		if d.y > -0.15:
			d.y = -0.15
		var xf := _arrow_xf(pos, d, rng.randf_range(0.12, 0.28))
		_add_static(xf)
		return
	var xf: Transform3D = _arrow_xf(pos, d + fx.rand_dir() * 0.12, rng.randf_range(0.08, 0.2))
	if not attach.alive and Game.time - attach.death_time > 1.6 and not attach.user.has("fx.rag"):
		# corpse already lying: pin it to the body on the ground
		var p := attach.pos + Vector3(rng.randf_range(-0.3, 0.3), 0.15, rng.randf_range(-0.3, 0.3))
		_add_static(_arrow_xf(p, d, 0.12))
		return
	var frame := Transform3D(Basis(Vector3.UP, attach.yaw), attach.pos)
	var local := frame.affine_inverse() * xf
	if _dyn.size() >= dyn_cap:
		# oldest arrow snaps off / falls
		_dyn.pop_front()
	_dyn.append({"s": attach, "local": local, "rag": null})


func _add_static(xf: Transform3D) -> void:
	_smm.set_instance_transform(_snext, xf)
	_spos[_snext] = xf.origin
	_snext = (_snext + 1) % static_cap
	if _scount < static_cap:
		_scount += 1
		_smm.visible_instance_count = _scount


## A building came down: arrows stuck in its walls (above the ground within r of p) go with it.
func clear_area(p: Vector3, r: float) -> int:
	var n := 0
	var r2 := r * r
	for i in _scount:
		var q := _spos[i]
		if q.y < -900.0 or Vector2(q.x - p.x, q.z - p.z).length_squared() > r2:
			continue
		if q.y > float(fx.ground_y(q)) + 0.5:
			_smm.set_instance_transform(i, _hidden)
			_spos[i] = _hidden.origin
			n += 1
	return n


## The soldier fell: arrows lie with him (approximate corpse pose: body rotated onto its back
## or front around the lateral axis, depending on the fall direction).
func _corpse_xf(s: Soldier, local: Transform3D) -> Transform3D:
	var fall: Vector3 = s.user.get("fx.fall", -s.forward())
	var back := fall.dot(s.forward()) < 0.0
	var tilt := Basis(Vector3.RIGHT, -PI * 0.5 if back else PI * 0.5)
	var o := s.pos + Vector3.UP * 0.12
	o.y = maxf(o.y, fx.ground_y(s.pos) + 0.1)
	return Transform3D(Basis(Vector3.UP, s.yaw) * tilt, o) * local


func on_died(_s: Soldier) -> void:
	pass


func on_removed(s: Soldier) -> void:
	for i in range(_dyn.size() - 1, -1, -1):
		if _dyn[i].s == s:
			_dyn.remove_at(i)


func update() -> void:
	var n := _dyn.size()
	if n == 0:
		if _dmm.visible_instance_count != 0:
			_dmm.visible_instance_count = 0
		return
	var cam_p: Vector3 = fx.cam_pos
	var dd := draw_dist * draw_dist
	var w := 0
	var i := 0
	var now := Game.time
	while i < n:
		var e: Dictionary = _dyn[i]
		var s: Soldier = e.s
		var xf: Transform3D
		var rag: Variant = s.user.get("fx.rag", null)
		if rag != null:
			var chest: Variant = fx.ragdolls.bone_xform(s, &"Chest")
			if chest != null:
				if e.rag == null:
					# re-anchor on the ragdoll chest at the moment it took over
					var frame := Transform3D(Basis(Vector3.UP, s.yaw), s.pos)
					e.rag = (chest as Transform3D).affine_inverse() * (frame * (e.local as Transform3D))
				xf = (chest as Transform3D) * (e.rag as Transform3D)
				if fx.ragdolls.is_frozen(s):
					_add_static(xf)
					_dyn.remove_at(i)
					n -= 1
					continue
			else:
				xf = Transform3D(Basis(Vector3.UP, s.yaw), s.pos) * (e.local as Transform3D)
		elif not s.alive:
			var k := now - s.death_time
			if k > 1.4:
				_add_static(_corpse_xf(s, e.local))
				_dyn.remove_at(i)
				n -= 1
				continue
			xf = Transform3D(Basis(Vector3.UP, s.yaw), s.pos) * (e.local as Transform3D)
		else:
			xf = Transform3D(Basis(Vector3.UP, s.yaw), s.pos) * (e.local as Transform3D)
			if not s.visible:
				xf = _hidden
		if xf.origin.distance_squared_to(cam_p) > dd:
			xf = _hidden
		var b := xf.basis
		var o := xf.origin
		var j := w * 12
		_buf[j] = b.x.x
		_buf[j + 1] = b.y.x
		_buf[j + 2] = b.z.x
		_buf[j + 3] = o.x
		_buf[j + 4] = b.x.y
		_buf[j + 5] = b.y.y
		_buf[j + 6] = b.z.y
		_buf[j + 7] = o.y
		_buf[j + 8] = b.x.z
		_buf[j + 9] = b.y.z
		_buf[j + 10] = b.z.z
		_buf[j + 11] = o.z
		w += 1
		i += 1
	# hide the tail
	for k in range(w, mini(w + 8, dyn_cap)):
		var j := k * 12
		_buf[j] = 0.0
		_buf[j + 5] = 0.0
		_buf[j + 10] = 0.0
		_buf[j + 7] = -1000.0
	_dmm.buffer = _buf
	_dmm.visible_instance_count = w
