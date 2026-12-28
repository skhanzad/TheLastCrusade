extends SkeletonModifier3D
## Procedural pose layer for the embodied human body (shared 23-joint rig).
## Runs after the AnimationTree. Two jobs:
##  1. Always: torso twist/bend (attack direction, bow pitch), lower-body yaw (strafing),
##     head look, gore (hide severed parts).
##  2. Fallback while the GLB has no clips: walk/run legs, riding legs, arm poses for
##     guard / wind-up / strike / block / bow draw (absolute bone directions in the body
##     frame, so every model of the rig reads the same).
## Body frame: +X = character's left, +Y up, +Z forward (the rig faces +Z).

# --- inputs (written by rig.gd every frame) ---------------------------------
var base_rest := true        ## no AnimationTree: rebuild from the rest pose each frame
var legs_w := 0.0            ## 0..1 procedural walk cycle weight (clips missing)
var walk_phase := 0.0
var stride := 0.5            ## 0 shuffle .. 1 sprint
var backwards := false
var ride_w := 0.0            ## procedural riding legs (Ride clip missing)
var twist := 0.0             ## torso yaw, rad, + = left
var bend := 0.0              ## torso pitch, rad, + = forward
var lean := 0.0              ## torso roll, rad, + = lean left
var hips_yaw := 0.0          ## lower body yaw vs torso (legs face the move direction)
var head_yaw := 0.0
var head_pitch := 0.0
var arm_w := 0.0             ## procedural arm pose weight (clips missing)
var pose := {}               ## {"ru","rl","lu","ll": arm dirs, "rw","lw": weapon dirs, "rh","lh": euler deg}
var gore := 0

# --- bone cache ---------------------------------------------------------------
var _b := {}                 ## name -> idx
var _rest_rot := {}          ## idx -> Quaternion (local rest)
var _grest := {}             ## idx -> Basis (global rest, orthonormal)
var _rdir := {}              ## idx -> Vector3 rest direction to child (body frame)
var _waxis := {}             ## hand idx -> fused weapon axis (body frame, rest pose)
var _ready_ok := false
static var _axis_cache := {} ## "model:bone" -> Vector3 (mesh scan is done once per model)

## Mirrors Soldier.GORE_* (kept literal so this script also runs in tools without autoloads).
const GORE_HEAD := 1
const GORE_ARM_R := 2
const GORE_ARM_L := 4
const SPINE := [&"Spine", &"Chest", &"UpperChest"]
const SPINE_W := [0.35, 0.35, 0.30]
const DRIVEN := [&"Hips", &"Spine", &"Chest", &"UpperChest", &"Neck", &"Head",
	&"UpperArm.R", &"LowerArm.R", &"Hand.R", &"UpperArm.L", &"LowerArm.L", &"Hand.L",
	&"UpperLeg.R", &"LowerLeg.R", &"Foot.R", &"UpperLeg.L", &"LowerLeg.L", &"Foot.L"]
const CHILD := {&"UpperArm.R": &"LowerArm.R", &"LowerArm.R": &"Hand.R", &"UpperArm.L": &"LowerArm.L",
	&"LowerArm.L": &"Hand.L", &"UpperLeg.R": &"LowerLeg.R", &"LowerLeg.R": &"Foot.R",
	&"UpperLeg.L": &"LowerLeg.L", &"LowerLeg.L": &"Foot.L"}


func setup(sk: Skeleton3D) -> void:
	_b.clear()
	for n in DRIVEN:
		var i := sk.find_bone(String(n))
		if i < 0:
			continue
		_b[n] = i
		_rest_rot[i] = sk.get_bone_rest(i).basis.get_rotation_quaternion()
		_grest[i] = sk.get_bone_global_rest(i).basis.orthonormalized()
	for n in CHILD:
		if _b.has(n) and _b.has(CHILD[n]):
			var a := sk.get_bone_global_rest(_b[n]).origin
			var c := sk.get_bone_global_rest(_b[CHILD[n]]).origin
			_rdir[_b[n]] = (c - a).normalized() if a.distance_to(c) > 0.001 else Vector3.DOWN
	_ready_ok = _b.has(&"Hips") and _b.has(&"Spine")


func _process_modification_with_delta(_delta: float) -> void:
	var sk := get_skeleton()
	if sk == null or not _ready_ok:
		return
	if base_rest:
		for i: int in _rest_rot:
			sk.set_bone_pose_rotation(i, _rest_rot[i])
	# lower body faces the move direction; the torso is counter-rotated to stay on aim
	if absf(hips_yaw) > 0.001:
		_rot_model(sk, &"Hips", Quaternion(Vector3.UP, hips_yaw))
	_legs(sk)
	var tw := twist - hips_yaw
	for k in SPINE.size():
		var w: float = SPINE_W[k]
		var q := Quaternion(Vector3.UP, tw * w) * Quaternion(Vector3.RIGHT, bend * w) * Quaternion(Vector3.FORWARD, -lean * w)
		_rot_model(sk, SPINE[k], q)
	if absf(head_yaw) + absf(head_pitch) > 0.001:
		var hq := Quaternion(Vector3.UP, head_yaw * 0.5) * Quaternion(Vector3.RIGHT, head_pitch * 0.5)
		_rot_model(sk, &"Neck", hq)
		_rot_model(sk, &"Head", hq)
	if arm_w > 0.001 and not pose.is_empty():
		_arm(sk, &"UpperArm.R", &"LowerArm.R", &"Hand.R", pose.get("ru"), pose.get("rl"), pose.get("rh"), pose.get("rw"))
		_arm(sk, &"UpperArm.L", &"LowerArm.L", &"Hand.L", pose.get("lu"), pose.get("ll"), pose.get("lh"), pose.get("lw"))
	if gore != 0:
		_hide(sk, &"Head", gore & GORE_HEAD)
		_hide(sk, &"LowerArm.R", gore & GORE_ARM_R)
		_hide(sk, &"LowerArm.L", gore & GORE_ARM_L)


## Apply a rotation expressed in the body frame at rest; it rides along with the parents.
func _rot_model(sk: Skeleton3D, bone: StringName, q: Quaternion, w := 1.0) -> void:
	if not _b.has(bone):
		return
	var i: int = _b[bone]
	var g: Basis = _grest[i]
	var d := (g.inverse() * Basis(q) * g).get_rotation_quaternion()
	if w < 0.999:
		d = Quaternion.IDENTITY.slerp(d, w)
	sk.set_bone_pose_rotation(i, sk.get_bone_pose_rotation(i) * d)


func _legs(sk: Skeleton3D) -> void:
	if ride_w > 0.001:
		var thigh := deg_to_rad(-72.0)
		var spread := 0.42
		_rot_model(sk, &"UpperLeg.L", Quaternion(Vector3.UP, spread) * Quaternion(Vector3.RIGHT, thigh), ride_w)
		_rot_model(sk, &"UpperLeg.R", Quaternion(Vector3.UP, -spread) * Quaternion(Vector3.RIGHT, thigh), ride_w)
		_rot_model(sk, &"LowerLeg.L", Quaternion(Vector3.RIGHT, deg_to_rad(88.0)), ride_w)
		_rot_model(sk, &"LowerLeg.R", Quaternion(Vector3.RIGHT, deg_to_rad(88.0)), ride_w)
		_rot_model(sk, &"Foot.L", Quaternion(Vector3.RIGHT, deg_to_rad(-15.0)), ride_w)
		_rot_model(sk, &"Foot.R", Quaternion(Vector3.RIGHT, deg_to_rad(-15.0)), ride_w)
	if legs_w <= 0.001:
		return
	var amp := lerpf(0.32, 0.72, stride) * legs_w
	var dirn := -1.0 if backwards else 1.0
	for side in 2:
		var ph := walk_phase + (PI if side == 1 else 0.0)
		var sw := sin(ph) * amp * dirn
		var knee := (maxf(0.0, sin(ph + 1.3 * dirn)) * 1.25 + 0.08) * amp
		var up := &"UpperLeg.R" if side == 0 else &"UpperLeg.L"
		var lo := &"LowerLeg.R" if side == 0 else &"LowerLeg.L"
		var ft := &"Foot.R" if side == 0 else &"Foot.L"
		_rot_model(sk, up, Quaternion(Vector3.RIGHT, -sw))
		_rot_model(sk, lo, Quaternion(Vector3.RIGHT, knee))
		_rot_model(sk, ft, Quaternion(Vector3.RIGHT, -knee * 0.4 + sw * 0.3))
		if arm_w < 0.5:
			# counter-swing of the free arms
			var arm := &"UpperArm.R" if side == 1 else &"UpperArm.L"
			_rot_model(sk, arm, Quaternion(Vector3.RIGHT, -sw * 0.55), 1.0 - arm_w)


## Point upper arm and forearm along body-frame directions (shortest arc); then turn the
## wrist so the fused weapon points along `dw` (or apply a hand euler `he`).
func _arm(sk: Skeleton3D, upper: StringName, lower: StringName, hand: StringName, du: Variant, dl: Variant, he: Variant, dw: Variant) -> void:
	if not (_b.has(upper) and _b.has(lower)):
		return
	var iu: int = _b[upper]
	var il: int = _b[lower]
	var qu := Quaternion.IDENTITY
	var qf := Quaternion.IDENTITY
	if du is Vector3:
		qu = _arc(_rdir[iu], (du as Vector3).normalized())
		_set_model_rot(sk, iu, qu)
	if dl is Vector3:
		var cur: Vector3 = qu * (_rdir[il] as Vector3)
		qf = _arc(cur, (dl as Vector3).normalized())
		_set_model_rot(sk, il, qu.inverse() * qf * qu)
	if not _b.has(hand):
		return
	var ih: int = _b[hand]
	var net := qf * qu
	if dw is Vector3 and _waxis.has(ih):
		var now_dir: Vector3 = net * (_waxis[ih] as Vector3)
		var qw := _arc(now_dir.normalized(), (dw as Vector3).normalized())
		_set_model_rot(sk, ih, net.inverse() * qw * net)
	elif he is Vector3:
		var e: Vector3 = he
		_set_model_rot(sk, ih, Quaternion.from_euler(Vector3(deg_to_rad(e.x), deg_to_rad(e.y), deg_to_rad(e.z))))


static func _arc(a: Vector3, b: Vector3) -> Quaternion:
	if a.dot(b) < -0.9995:
		var ax := a.cross(Vector3.UP)
		if ax.length() < 0.01:
			ax = a.cross(Vector3.RIGHT)
		return Quaternion(ax.normalized(), PI)
	if a.dot(b) > 0.99999:
		return Quaternion.IDENTITY
	return Quaternion(a, b)


## Find the fused weapon's axis in a hand: the farthest vertex skinned to that hand.
## Two-ended items (spears, staves, bows) use the upper end. Cached per model.
func detect_weapon(mi: MeshInstance3D, sk: Skeleton3D, bone: StringName, model_key: String) -> void:
	if not _b.has(bone):
		return
	var bi: int = _b[bone]
	var key := model_key + ":" + String(bone)
	if _axis_cache.has(key):
		if _axis_cache[key] is Vector3:
			_waxis[bi] = _axis_cache[key]
		return
	_axis_cache[key] = null
	if mi == null or mi.mesh == null or mi.skin == null:
		return
	var binds := {}
	for k in mi.skin.get_bind_count():
		var nm := mi.skin.get_bind_name(k)
		var idx := sk.find_bone(String(nm)) if nm != &"" else mi.skin.get_bind_bone(k)
		if idx == bi:
			binds[k] = true
	if binds.is_empty():
		return
	var hand := sk.get_bone_global_rest(bi).origin
	var far := Vector3.ZERO
	var far_d := 0.0
	var pts := PackedVector3Array()
	for surf in mi.mesh.get_surface_count():
		var arr := mi.mesh.surface_get_arrays(surf)
		if arr.size() <= Mesh.ARRAY_WEIGHTS or arr[Mesh.ARRAY_BONES] == null or arr[Mesh.ARRAY_WEIGHTS] == null:
			continue
		var verts: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
		var bones: PackedInt32Array = arr[Mesh.ARRAY_BONES]
		var weights: PackedFloat32Array = arr[Mesh.ARRAY_WEIGHTS]
		if verts.is_empty():
			continue
		var per := bones.size() / verts.size()
		if per <= 0:
			continue
		for v in verts.size():
			var o := v * per
			var top_b := -1
			var top_w := 0.0
			for j in per:
				var w := weights[o + j]
				if w > top_w:
					top_w = w
					top_b = bones[o + j]
			if top_w < 0.6 or not binds.has(top_b):
				continue
			var d := verts[v] - hand
			pts.append(d)
			var l := d.length()
			if l > far_d:
				far_d = l
				far = d
	if far_d < 0.3:
		return
	var opp := Vector3.ZERO
	var opp_d := 0.0
	for d in pts:
		if d.dot(far) < 0.0 and d.length() > opp_d:
			opp_d = d.length()
			opp = d
	var axis := far.normalized()
	if opp_d > far_d * 0.35 and opp.y > far.y and opp_d > 0.45:
		axis = opp.normalized()
	_waxis[bi] = axis
	_axis_cache[key] = axis


func _set_model_rot(sk: Skeleton3D, i: int, q: Quaternion) -> void:
	var g: Basis = _grest[i]
	var d := (g.inverse() * Basis(q) * g).get_rotation_quaternion()
	var target: Quaternion = (_rest_rot[i] as Quaternion) * d
	if arm_w < 0.999:
		target = sk.get_bone_pose_rotation(i).slerp(target, arm_w)
	sk.set_bone_pose_rotation(i, target)


func _hide(sk: Skeleton3D, bone: StringName, on: int) -> void:
	if on == 0 or not _b.has(bone):
		return
	sk.set_bone_pose_scale(_b[bone], Vector3.ONE * 0.001)
