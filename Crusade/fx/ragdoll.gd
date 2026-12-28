extends Node3D
## Physical ragdolls for deaths near the camera. Instances Game.crowd.make_skinned(s.model),
## copies the soldier's current clip pose, builds a PhysicalBoneSimulator3D with 11 capsule
## bodies on the shared 23-joint rig (cone joints for spine/neck/shoulders/hips, hinges for
## elbows/knees), applies the death impulse and hides the crowd corpse (s.visible = false).
## Settled ragdolls are frozen: the final pose is baked into the skeleton and the physics
## bodies are freed. Over the caps, or when the camera is far, the crowd takes the corpse
## back (s.visible = true, s.pos moved to where the body came to rest).

var fx: Node3D
var max_active := 12
var max_frozen := 80
var near_dist := 35.0
var release_dist := 130.0
var max_sim_time := 8.0

## [bone, end bone ("" = special), radius, mass kg, joint kind]
const BODIES := [
	[&"Hips", &"", 0.13, 11.0, &"root"],
	[&"Chest", &"Neck", 0.15, 16.0, &"spine"],
	[&"Head", &"", 0.105, 5.0, &"neck"],
	[&"UpperArm.R", &"LowerArm.R", 0.055, 2.6, &"shoulder"],
	[&"LowerArm.R", &"Hand.R", 0.045, 1.9, &"elbow"],
	[&"UpperArm.L", &"LowerArm.L", 0.055, 2.6, &"shoulder"],
	[&"LowerArm.L", &"Hand.L", 0.045, 1.9, &"elbow"],
	[&"UpperLeg.R", &"LowerLeg.R", 0.075, 8.0, &"hip"],
	[&"LowerLeg.R", &"Foot.R", 0.058, 4.2, &"knee"],
	[&"UpperLeg.L", &"LowerLeg.L", 0.075, 8.0, &"hip"],
	[&"LowerLeg.L", &"Foot.L", 0.058, 4.2, &"knee"],
]
const IMPULSE := {&"arrow": 45.0, &"bolt": 110.0, &"blade": 70.0, &"chop": 120.0, &"pierce": 95.0,
	&"blunt": 140.0, &"crush": 650.0, &"trample": 420.0, &"fire": 25.0}

var _active: Array[Dictionary] = []
var _frozen: Array[Dictionary] = []
var _by_uid := {}
var _check_t := 0.0
var _far_t := 0.0
var rng := RandomNumberGenerator.new()


func setup(f: Node3D) -> void:
	fx = f
	rng.seed = 1191


func active_count() -> int:
	return _active.size()


func frozen_count() -> int:
	return _frozen.size()


func death_impulse(s: Soldier, dir: Vector3, kind: StringName) -> Vector3:
	var d := Vector3(dir.x, 0.0, dir.z)
	d = d.normalized() if d.length_squared() > 0.01 else -s.forward()
	var m: float = IMPULSE.get(kind, 70.0) * rng.randf_range(0.75, 1.25)
	return d * m + Vector3.UP * m * (0.25 if kind in [&"crush", &"trample"] else 0.08) + s.knock * 40.0


func ragdoll(s: Soldier, impulse: Vector3) -> bool:
	if _by_uid.has(s.uid):
		var rec0: Dictionary = _by_uid[s.uid]
		if not rec0.frozen:
			_impulse(rec0, impulse)
		return true
	if s.is_mounted() or Game.crowd == null:
		return false
	if _active.size() >= max_active:
		_freeze(_active[0])
	var node: Node3D = Game.crowd.make_skinned(s.model)
	if node == null:
		return false
	var skel := _find(node, "Skeleton3D") as Skeleton3D
	if skel == null or skel.find_bone("Hips") < 0:
		node.queue_free()
		return false
	add_child(node)
	node.global_transform = Transform3D(Basis(Vector3.UP, s.yaw), s.pos)
	var ap := _find(node, "AnimationPlayer") as AnimationPlayer
	if ap:
		var clip := String(s.anim)
		if ap.has_animation(clip):
			var length := ap.get_animation(clip).length
			ap.play(clip)
			ap.seek(clampf(s.anim_time(), 0.0, length * 0.3), true)
			ap.pause()
		ap.active = false
	# hidden gore parts: scale the bone away and do not simulate it
	var skip := {}
	if s.gore & Soldier.GORE_HEAD:
		_hide_bone(skel, &"Head")
		skip[&"Head"] = true
	if s.gore & Soldier.GORE_ARM_R:
		_hide_bone(skel, &"LowerArm.R")
		skip[&"LowerArm.R"] = true
	if s.gore & Soldier.GORE_ARM_L:
		_hide_bone(skel, &"LowerArm.L")
		skip[&"LowerArm.L"] = true
	var sim := PhysicalBoneSimulator3D.new()
	sim.name = "Ragdoll"
	skel.add_child(sim)
	var bones := {}
	var by_index := {}
	for def in BODIES:
		if skip.has(def[0]):
			continue
		var pb := _make_body(skel, def)
		if pb:
			sim.add_child(pb)
			bones[def[0]] = pb
			by_index[skel.find_bone(def[0])] = pb
	if not bones.has(&"Hips"):
		node.queue_free()
		return false
	sim.physical_bones_start_simulation()
	var rec := {"s": s, "node": node, "skel": skel, "sim": sim, "bones": bones, "by_index": by_index,
		"t": 0.0, "still": 0.0, "frozen": false, "last": node.global_position, "pending": impulse, "frames": 0}
	_active.append(rec)
	_by_uid[s.uid] = rec
	s.user["fx.rag"] = true
	s.visible = false
	return true


func _impulse(rec: Dictionary, impulse: Vector3) -> void:
	var bones: Dictionary = rec.bones
	if bones.has(&"Chest"):
		(bones[&"Chest"] as PhysicalBone3D).apply_central_impulse(impulse * 0.55)
	if bones.has(&"Hips"):
		(bones[&"Hips"] as PhysicalBone3D).apply_central_impulse(impulse * 0.3)
	if bones.has(&"Head"):
		(bones[&"Head"] as PhysicalBone3D).apply_central_impulse(impulse * 0.08)


func _hide_bone(skel: Skeleton3D, bone: StringName) -> void:
	var i := skel.find_bone(bone)
	if i >= 0:
		skel.set_bone_pose_scale(i, Vector3(0.001, 0.001, 0.001))


func _make_body(skel: Skeleton3D, def: Array) -> PhysicalBone3D:
	var bone: StringName = def[0]
	var bi := skel.find_bone(bone)
	if bi < 0:
		return null
	var g := skel.get_bone_global_pose(bi)
	var a := g.origin
	var b: Vector3
	var r: float = def[2]
	match bone:
		&"Hips":
			var ir := skel.find_bone("UpperLeg.R")
			var il := skel.find_bone("UpperLeg.L")
			if ir >= 0 and il >= 0:
				var pr := skel.get_bone_global_pose(ir).origin
				var pl := skel.get_bone_global_pose(il).origin
				a = pr + Vector3.UP * 0.06
				b = pl + Vector3.UP * 0.06
			else:
				a = g.origin + Vector3.LEFT * 0.1
				b = g.origin + Vector3.RIGHT * 0.1
		&"Head":
			var ni := skel.find_bone("Neck")
			var up := Vector3.UP
			if ni >= 0:
				up = (a - skel.get_bone_global_pose(ni).origin).normalized()
			b = a + up * 0.2
		_:
			var ei := skel.find_bone(def[1])
			b = skel.get_bone_global_pose(ei).origin if ei >= 0 else a + Vector3.DOWN * 0.3
	var seg := b - a
	var L := maxf(seg.length(), 0.05)
	var y := seg / L
	var lateral := Vector3.RIGHT if absf(y.x) < 0.9 else Vector3.FORWARD
	var z := y.cross(lateral).normalized()
	var x := y.cross(z).normalized()
	var body_skel := Transform3D(Basis(x, y, z), (a + b) * 0.5)
	var pb := PhysicalBone3D.new()
	pb.name = "PB_" + String(bone)
	pb.bone_name = bone
	pb.body_offset = g.affine_inverse() * body_skel
	pb.mass = def[3]
	pb.friction = 0.85
	pb.bounce = 0.0
	pb.linear_damp = 0.08
	pb.angular_damp = 1.8
	pb.collision_layer = 1 << 2
	pb.collision_mask = 1 | 2 | (1 << 3)
	var cs := CollisionShape3D.new()
	if bone == &"Head":
		var sp := SphereShape3D.new()
		sp.radius = r
		cs.shape = sp
	else:
		var cap := CapsuleShape3D.new()
		cap.radius = r
		cap.height = maxf(L + r * 2.0 - 0.04, r * 2.0 + 0.01)
		cs.shape = cap
	pb.add_child(cs)
	# joint at the bone origin, expressed in the body frame
	var kind: StringName = def[4]
	var jx: Basis
	if kind in [&"elbow", &"knee"]:
		var lat := Vector3.RIGHT - y * y.dot(Vector3.RIGHT)
		lat = lat.normalized() if lat.length_squared() > 1e-4 else z
		jx = Basis(y.cross(lat).normalized(), y, lat)
	else:
		var p := y.cross(Vector3.FORWARD if absf(y.z) < 0.9 else Vector3.RIGHT).normalized()
		jx = Basis(y, p, y.cross(p).normalized())
	var joint_skel := Transform3D(jx, g.origin if bone != &"Hips" else (a + b) * 0.5)
	pb.joint_offset = body_skel.affine_inverse() * joint_skel
	match kind:
		&"root":
			pb.joint_type = PhysicalBone3D.JOINT_TYPE_NONE
		&"spine":
			_cone(pb, 28.0, 22.0)
		&"neck":
			_cone(pb, 40.0, 35.0)
		&"shoulder":
			_cone(pb, 80.0, 40.0)
		&"hip":
			_cone(pb, 55.0, 20.0)
		&"elbow":
			_hinge(pb, -140.0, 5.0)
		&"knee":
			_hinge(pb, -5.0, 140.0)
	return pb


func _cone(pb: PhysicalBone3D, swing: float, twist: float) -> void:
	pb.joint_type = PhysicalBone3D.JOINT_TYPE_CONE
	pb.set("joint_constraints/swing_span", swing)
	pb.set("joint_constraints/twist_span", twist)
	pb.set("joint_constraints/bias", 0.3)
	pb.set("joint_constraints/softness", 0.8)
	pb.set("joint_constraints/relaxation", 1.0)


func _hinge(pb: PhysicalBone3D, lower: float, upper: float) -> void:
	pb.joint_type = PhysicalBone3D.JOINT_TYPE_HINGE
	pb.set("joint_constraints/angular_limit_enabled", true)
	pb.set("joint_constraints/angular_limit_lower", lower)
	pb.set("joint_constraints/angular_limit_upper", upper)
	pb.set("joint_constraints/angular_limit_bias", 0.3)
	pb.set("joint_constraints/angular_limit_softness", 0.9)
	pb.set("joint_constraints/angular_limit_relaxation", 1.0)


func _find(n: Node, cls: String) -> Node:
	if n.get_class() == cls:
		return n
	for c in n.get_children():
		var r := _find(c, cls)
		if r:
			return r
	return null


func update(dt: float) -> void:
	# deferred impulses (bodies need to be in the physics space first)
	for rec: Dictionary in _active:
		rec.frames += 1
		if rec.pending != Vector3.ZERO and rec.frames >= 2:
			_impulse(rec, rec.pending)
			rec.pending = Vector3.ZERO
	if dt <= 0.0:
		return
	_check_t += dt
	if _check_t >= 0.2:
		var step := _check_t
		_check_t = 0.0
		for i in range(_active.size() - 1, -1, -1):
			var rec: Dictionary = _active[i]
			rec.t += step
			var hips: PhysicalBone3D = rec.bones[&"Hips"]
			var p := hips.global_position
			if p.distance_to(rec.last) < 0.03:
				rec.still += step
			else:
				rec.still = 0.0
			rec.last = p
			if (rec.still > 0.8 and rec.t > 1.2) or rec.t > max_sim_time or p.y < -500.0:
				_freeze(rec)
	_far_t += dt
	if _far_t >= 1.0:
		_far_t = 0.0
		for i in range(_frozen.size() - 1, -1, -1):
			var rec: Dictionary = _frozen[i]
			if fx.cam_dist((rec.node as Node3D).global_position) > release_dist:
				_release(rec)


func _freeze(rec: Dictionary) -> void:
	if rec.frozen:
		return
	rec.frozen = true
	_active.erase(rec)
	var skel: Skeleton3D = rec.skel
	var n := skel.get_bone_count()
	var globals: Array[Transform3D] = []
	globals.resize(n)
	var inv := skel.global_transform.affine_inverse()
	var by_index: Dictionary = rec.by_index
	for i in n:
		var p := skel.get_bone_parent(i)
		if by_index.has(i):
			var pb: PhysicalBone3D = by_index[i]
			globals[i] = inv * pb.global_transform * pb.body_offset.affine_inverse()
		else:
			globals[i] = (globals[p] if p >= 0 else Transform3D.IDENTITY) * skel.get_bone_pose(i)
	var hips: PhysicalBone3D = rec.bones[&"Hips"]
	rec.rest_pos = hips.global_position
	(rec.sim as PhysicalBoneSimulator3D).physical_bones_stop_simulation()
	(rec.sim as Node).queue_free()
	for i in n:
		var p := skel.get_bone_parent(i)
		var local := (globals[p].affine_inverse() if p >= 0 else Transform3D.IDENTITY) * globals[i]
		skel.set_bone_pose_position(i, local.origin)
		skel.set_bone_pose_rotation(i, local.basis.get_rotation_quaternion())
		var sc := local.basis.get_scale()
		if sc.x < 0.01:
			skel.set_bone_pose_scale(i, sc)
	rec.bones = {}
	rec.by_index = {}
	rec.skel_xf = skel.global_transform
	rec.frozen_globals = globals
	_frozen.append(rec)
	while _frozen.size() > max_frozen:
		_release(_frozen[0])


func _release(rec: Dictionary) -> void:
	var s: Soldier = rec.s
	_frozen.erase(rec)
	_active.erase(rec)
	_by_uid.erase(s.uid)
	s.user.erase("fx.rag")
	if rec.has("rest_pos"):
		var rp: Vector3 = rec.rest_pos
		s.pos = Vector3(rp.x, fx.ground_y(rp), rp.z)
	s.visible = true
	var node: Node3D = rec.node
	if is_instance_valid(node):
		node.queue_free()


func on_removed(s: Soldier) -> void:
	if _by_uid.has(s.uid):
		var rec: Dictionary = _by_uid[s.uid]
		_frozen.erase(rec)
		_active.erase(rec)
		_by_uid.erase(s.uid)
		s.user.erase("fx.rag")
		if is_instance_valid(rec.node):
			(rec.node as Node3D).queue_free()


func is_frozen(s: Soldier) -> bool:
	return _by_uid.has(s.uid) and _by_uid[s.uid].frozen


## Transform of a ragdoll body (Chest, Hips, Head, limbs) or null when not ragdolled.
func bone_xform(s: Soldier, bone: StringName) -> Variant:
	if not _by_uid.has(s.uid):
		return null
	var rec: Dictionary = _by_uid[s.uid]
	if rec.frozen:
		var skel: Skeleton3D = rec.skel
		var i := skel.find_bone(bone)
		if i < 0 or not rec.has("frozen_globals"):
			return null
		return (rec.skel_xf as Transform3D) * (rec.frozen_globals[i] as Transform3D)
	var bones: Dictionary = rec.bones
	if not bones.has(bone):
		return null
	return (bones[bone] as PhysicalBone3D).global_transform


## World position of a bone of a ragdolled soldier (Neck = top of the chest body), else null.
func bone_world(s: Soldier, bone: StringName) -> Variant:
	if not _by_uid.has(s.uid):
		return null
	var key := bone
	if bone == &"Neck":
		key = &"Chest"
	elif bone == &"UpperArm.R" or bone == &"UpperArm.L":
		key = bone
	var xf: Variant = bone_xform(s, key)
	if xf == null:
		xf = bone_xform(s, &"Chest")
		if xf == null:
			return null
	var t := xf as Transform3D
	if bone == &"Neck":
		return t * Vector3(0, 0.2, 0)
	return t.origin


## Gore applied to an existing ragdoll: hide the bone (it stays in the frozen pose).
func hide_part(s: Soldier, part: int) -> void:
	if not _by_uid.has(s.uid):
		return
	var rec: Dictionary = _by_uid[s.uid]
	var bone := &"Head" if part == Soldier.GORE_HEAD else (&"LowerArm.R" if part == Soldier.GORE_ARM_R else &"LowerArm.L")
	var bones: Dictionary = rec.bones
	if bones.has(bone):
		var pb: PhysicalBone3D = bones[bone]
		for c in pb.get_children():
			if c is CollisionShape3D:
				(c as CollisionShape3D).disabled = true
	_hide_bone(rec.skel, bone)
