extends Node3D
## The embodied soldier's full-detail body: skinned human (+ mount), AnimationTrees and
## the procedural layer. Real clips are used automatically when the GLB has them;
## anything missing is drawn procedurally (proc_pose.gd) so it works with bind-pose GLBs.
##
## Human tree:   loco(Transition Idle/Walk/Run) -> TimeScale ─┐
##               ride(Ride) ──────────────────────────────────┴ Blend2 "base" (mounted)
##               upper one-shots (TimeSeek each, Transition) ── Blend2 "upper" (upper-body filter)
##               full one-shots (Death1/Death2, TimeSeek)    ── Blend2 "full"
## Mount tree:   gait(Transition Idle/Walk/Trot/Gallop) -> TimeScale ── Blend2 one-shot(Death/Rear)
## Both trees are advanced manually with the avatar's scaled delta (hit-stop, slow-mo).

const ProcPose = preload("res://avatar/proc_pose.gd")
const BLOOD_SHADER := """
shader_type spatial;
render_mode blend_mix, depth_draw_never, cull_back, specular_schlick_ggx;
uniform float blood : hint_range(0.0, 1.0) = 0.0;
varying vec3 mp;
float h3(vec3 p) { p = fract(p * 0.3183099 + 0.1); p *= 17.0; return fract(p.x * p.y * p.z * (p.x + p.y + p.z)); }
float vn(vec3 x) {
	vec3 i = floor(x); vec3 f = fract(x); f = f * f * (3.0 - 2.0 * f);
	return mix(mix(mix(h3(i), h3(i + vec3(1,0,0)), f.x), mix(h3(i + vec3(0,1,0)), h3(i + vec3(1,1,0)), f.x), f.y),
		mix(mix(h3(i + vec3(0,0,1)), h3(i + vec3(1,0,1)), f.x), mix(h3(i + vec3(0,1,1)), h3(i + vec3(1,1,1)), f.x), f.y), f.z);
}
void vertex() { mp = VERTEX; }
void fragment() {
	float n = vn(mp * 7.0) * 0.6 + vn(mp * 19.0) * 0.4;
	float drip = clamp(1.25 - mp.y * 0.45, 0.0, 1.0);
	float m = smoothstep(1.0 - blood * 0.9 * drip, 1.06 - blood * 0.9 * drip, n);
	ALBEDO = vec3(0.16, 0.005, 0.004);
	ROUGHNESS = 0.22;
	SPECULAR = 0.6;
	ALPHA = m * 0.9;
}
"""

const UPPER_BONES := ["Spine", "Chest", "UpperChest", "Neck", "Head", "Shoulder.R", "UpperArm.R",
	"LowerArm.R", "Hand.R", "Shoulder.L", "UpperArm.L", "LowerArm.L", "Hand.L"]
const UPPER_CLIPS := [&"Attack1", &"Attack2", &"Attack3", &"Thrust", &"Guard", &"Block", &"Hit", &"Shoot", &"RideAttack", &"RideShoot",
	&"Brace", &"Cheer", &"Push"]
const FULL_CLIPS := [&"Death1", &"Death2"]

static var _manifest := {}
static var _animal_manifest := {}
static var _manifest_loaded := false

var soldier: Soldier
var human: Node3D
var skel: Skeleton3D
var player: AnimationPlayer
var tree: AnimationTree
var proc: ProcPose
var clips := {}                 ## available human clip -> length (s)
var mount_node: Node3D
var mount_skel: Skeleton3D
var mount_player: AnimationPlayer
var mount_tree: AnimationTree
var mount_clips := {}
var mounted := false
var hips_h := 0.95
var seat := 1.69
var _blood_mat: ShaderMaterial
var _meshes: Array[MeshInstance3D] = []

# --- drive state (avatar writes, update() applies) ---------------------------
var speed := 0.0                ## ground speed m/s (signed: < 0 walking backwards)
var upper_clip: StringName = &""
var upper_t := 0.0              ## seconds into the upper clip
var upper_w := 0.0              ## target weight of the upper layer
var full_clip: StringName = &""
var full_t := 0.0
var full_w := 0.0
var mount_speed := 0.0
var mount_one: StringName = &""
var mount_one_t := 0.0
var jump_h := 0.0               ## vertical offset of the body (jumps, airborne)
var death := 0.0                ## 0..1 procedural fall progress (no death clip)
var death_dir := Vector3.FORWARD
var gallop_rock := 0.0          ## procedural gallop pitch (no Gallop clip)

var _upper_cur_w := 0.0
var _full_cur_w := 0.0
var _loco_state: StringName = &""
var _gait_state: StringName = &""
var _upper_state: StringName = &""
var _full_state: StringName = &""
var _mount_one_w := 0.0
var _mount_one_state: StringName = &""
var _walk_phase := 0.0
var _bob := 0.0
var _rock_phase := 0.0
var _rider_root: Node3D
var _mount_base := Transform3D.IDENTITY

# --- pose inertialization: any pop (clip switch, seek jump, layer change, hit) is captured as an
# offset from the last shown pose and released smoothly over a few tenths of a second ------------
var _in_n := 0
var _in_tgt: Array[Quaternion] = []      ## last frame's animation output (target)
var _in_out: Array[Quaternion] = []      ## last frame's shown pose
var _in_off: Array[Quaternion] = []      ## active offset (shown = slerp(I, off, f) * target)
var _in_hips := -1
var _in_hp_out := Vector3.ZERO
var _in_hp_off := Vector3.ZERO
var _in_t := 1.0
var _in_dur := 0.2
var _in_req := 0.0
var _in_last_upper_t := -1.0


static func load_manifests() -> void:
	if _manifest_loaded:
		return
	_manifest_loaded = true
	for pair in [["res://assets/units/manifest.json", "u"], ["res://assets/animals/manifest.json", "a"]]:
		if not FileAccess.file_exists(pair[0]):
			continue
		var txt := FileAccess.get_file_as_string(pair[0])
		var d: Variant = JSON.parse_string(txt)
		if d is Dictionary:
			if pair[1] == "u":
				_manifest = d
			else:
				_animal_manifest = d


# ---------------------------------------------------------------------------
# Build
# ---------------------------------------------------------------------------
func build(s: Soldier) -> void:
	load_manifests()
	soldier = s
	mounted = s.is_mounted()
	var mm: Dictionary = (_manifest.get("models", {}) as Dictionary).get(String(s.model), {})
	human = Game.crowd.make_skinned(s.model)
	human.name = "Human"
	skel = _find(human, "Skeleton3D") as Skeleton3D
	player = _find(human, "AnimationPlayer") as AnimationPlayer
	if skel:
		var hi := skel.find_bone("Hips")
		if hi >= 0:
			hips_h = skel.get_bone_global_rest(hi).origin.y
	hips_h = float(mm.get("hips_rest_height", hips_h))
	if mounted:
		_build_mount(s.mount)
	else:
		_rider_root = self
		add_child(human)
	_collect_meshes(human)
	_build_human_tree()
	if skel:
		proc = ProcPose.new()
		proc.name = "AvatarProcPose"
		skel.add_child(proc)
		proc.setup(skel)
		var body_mesh: MeshInstance3D = null
		for c in human.find_children("*", "MeshInstance3D", true, false):
			if (c as MeshInstance3D).skin != null:
				body_mesh = c
				break
		proc.detect_weapon(body_mesh, skel, &"Hand.R", String(s.model))
		proc.detect_weapon(body_mesh, skel, &"Hand.L", String(s.model))
		proc.base_rest = tree == null
		proc.ride_w = 1.0 if mounted and not clips.has(&"Ride") else 0.0


func _build_mount(mount: StringName) -> void:
	var md: Dictionary = Defs.MOUNTS.get(mount, {})
	var am: Dictionary = _animal_manifest.get(String(mount), {})
	seat = float(am.get("seat", md.get("seat", 1.69)))
	mount_node = Game.crowd.make_mount(mount)
	mount_node.name = "Mount"
	add_child(mount_node)
	_mount_base = mount_node.transform
	mount_skel = _find(mount_node, "Skeleton3D") as Skeleton3D
	mount_player = _find(mount_node, "AnimationPlayer") as AnimationPlayer
	_collect_meshes(mount_node)
	var socket_bone := ""
	var off := Vector3(0, seat - hips_h, 0)
	if mount_skel:
		if mount_skel.find_bone("RiderSocket") >= 0:
			socket_bone = "RiderSocket"
			off = Vector3(0, -hips_h + (seat - mount_skel.get_bone_global_rest(mount_skel.find_bone("RiderSocket")).origin.y), 0)
		elif mount_skel.find_bone("Back") >= 0:
			socket_bone = "Back"
			var back := mount_skel.get_bone_global_rest(mount_skel.find_bone("Back")).origin
			off = Vector3(0, seat - back.y - hips_h, -back.z)
	if socket_bone != "":
		var att := BoneAttachment3D.new()
		att.name = "Saddle"
		mount_skel.add_child(att)
		att.bone_name = socket_bone
		_rider_root = Node3D.new()
		_rider_root.name = "Rider"
		att.add_child(_rider_root)
		_rider_root.position = off
	else:
		_rider_root = Node3D.new()
		_rider_root.name = "Rider"
		mount_node.add_child(_rider_root)
		_rider_root.position = off
	_rider_root.add_child(human)
	_build_mount_tree(mount)


func _collect_meshes(n: Node) -> void:
	for c in n.find_children("*", "MeshInstance3D", true, false):
		var mi := c as MeshInstance3D
		mi.layers = 2
		_meshes.append(mi)
		if n == human:
			if _blood_mat == null:
				_blood_mat = ShaderMaterial.new()
				var sh := Shader.new()
				sh.code = BLOOD_SHADER
				_blood_mat.shader = sh
			mi.material_overlay = _blood_mat


func _find(n: Node, cls: String) -> Node:
	if n.get_class() == cls:
		return n
	var found := n.find_children("*", cls, true, false)
	return found[0] if found.size() > 0 else null


func has(clip: StringName) -> bool:
	return clips.has(clip)


func mount_has(clip: StringName) -> bool:
	return mount_clips.has(clip)


## Seconds of a human clip (manifest > GLB > crowd default).
func length(clip: StringName) -> float:
	var mm: Dictionary = (_manifest.get("models", {}) as Dictionary).get(String(soldier.model), {})
	var c: Dictionary = (mm.get("clips", {}) as Dictionary).get(String(clip), {})
	if c.has("length"):
		return float(c.length)
	if clips.has(clip):
		return clips[clip]
	return Game.crowd.clip_length(soldier.model, clip)


## Normalised event time inside a clip: "impact" (strike lands), "release" (arrow), "ground".
func event_time(clip: StringName, key: String, default: float) -> float:
	var mm: Dictionary = (_manifest.get("models", {}) as Dictionary).get(String(soldier.model), {})
	var c: Dictionary = (mm.get("clips", {}) as Dictionary).get(String(clip), {})
	return float(c.get(key, default))


## Reference ground speed of a locomotion clip at anim_speed 1 (manifest "speed").
func clip_speed(clip: StringName, default: float) -> float:
	var c: Dictionary = (_manifest.get("clips", {}) as Dictionary).get(String(clip), {})
	return float(c.get("speed", default))


func _anim_node(clip: StringName, loop: bool, len_s: float) -> AnimationNodeAnimation:
	var a := AnimationNodeAnimation.new()
	a.animation = clip
	a.use_custom_timeline = true
	a.timeline_length = maxf(0.05, len_s)
	a.stretch_time_scale = false
	a.loop_mode = Animation.LOOP_LINEAR if loop else Animation.LOOP_NONE
	return a


func _build_human_tree() -> void:
	if player == null:
		return
	for n in player.get_animation_list():
		clips[StringName(n)] = player.get_animation(n).length
	if not clips.has(&"Idle"):
		clips.clear()
		return
	var bt := AnimationNodeBlendTree.new()
	# locomotion
	var loco := AnimationNodeTransition.new()
	loco.xfade_time = 0.22
	var names: Array[StringName] = []
	for c in [&"Idle", &"Walk", &"Run"]:
		if clips.has(c):
			loco.add_input(String(c))
			bt.add_node(StringName("l_" + c), _anim_node(c, true, clips[c]))
			names.append(c)
	bt.add_node(&"loco", loco)
	for i in names.size():
		bt.connect_node(&"loco", i, StringName("l_" + names[i]))
	bt.add_node(&"loco_ts", AnimationNodeTimeScale.new())
	bt.connect_node(&"loco_ts", 0, &"loco")
	var base_out := &"loco_ts"
	if clips.has(&"Ride"):
		bt.add_node(&"ride", _anim_node(&"Ride", true, clips[&"Ride"]))
		bt.add_node(&"base", AnimationNodeBlend2.new())
		bt.connect_node(&"base", 0, &"loco_ts")
		bt.connect_node(&"base", 1, &"ride")
		base_out = &"base"
	# upper body one-shots, time driven by the avatar through TimeSeek
	var ups: Array[StringName] = []
	for c in UPPER_CLIPS:
		if clips.has(c):
			ups.append(c)
	var out := base_out
	if not ups.is_empty():
		var sel := AnimationNodeTransition.new()
		sel.xfade_time = 0.08
		for i in ups.size():
			var c: StringName = ups[i]
			sel.add_input(String(c))
			bt.add_node(StringName("a_" + c), _anim_node(c, false, clips[c]))
			var sk := AnimationNodeTimeSeek.new()
			sk.explicit_elapse = false
			bt.add_node(StringName("s_" + c), sk)
			bt.connect_node(StringName("s_" + c), 0, StringName("a_" + c))
		bt.add_node(&"upper_sel", sel)
		for i in ups.size():
			bt.connect_node(&"upper_sel", i, StringName("s_" + ups[i]))
		var b2 := AnimationNodeBlend2.new()
		b2.filter_enabled = true
		var anim := player.get_animation(String(ups[0]))
		for t in anim.get_track_count():
			var p := anim.track_get_path(t)
			if String(p.get_concatenated_subnames()) in UPPER_BONES:
				b2.set_filter_path(p, true)
		bt.add_node(&"upper", b2)
		bt.connect_node(&"upper", 0, out)
		bt.connect_node(&"upper", 1, &"upper_sel")
		out = &"upper"
	var fulls: Array[StringName] = []
	for c in FULL_CLIPS:
		if clips.has(c):
			fulls.append(c)
	if not fulls.is_empty():
		var fsel := AnimationNodeTransition.new()
		fsel.xfade_time = 0.05
		for c in fulls:
			fsel.add_input(String(c))
			bt.add_node(StringName("a_" + c), _anim_node(c, false, clips[c]))
			var sk := AnimationNodeTimeSeek.new()
			sk.explicit_elapse = false
			bt.add_node(StringName("s_" + c), sk)
			bt.connect_node(StringName("s_" + c), 0, StringName("a_" + c))
		bt.add_node(&"full_sel", fsel)
		for i in fulls.size():
			bt.connect_node(&"full_sel", i, StringName("s_" + fulls[i]))
		bt.add_node(&"full", AnimationNodeBlend2.new())
		bt.connect_node(&"full", 0, out)
		bt.connect_node(&"full", 1, &"full_sel")
		out = &"full"
	bt.connect_node(&"output", 0, out)
	tree = AnimationTree.new()
	tree.name = "AvatarTree"
	player.get_parent().add_child(tree)
	tree.tree_root = bt
	tree.anim_player = tree.get_path_to(player)
	tree.callback_mode_process = AnimationMixer.ANIMATION_CALLBACK_MODE_PROCESS_MANUAL
	tree.active = true
	player.active = false


func _build_mount_tree(mount: StringName) -> void:
	if mount_player == null:
		return
	for n in mount_player.get_animation_list():
		mount_clips[StringName(n)] = mount_player.get_animation(n).length
	if not mount_clips.has(&"Idle"):
		mount_clips.clear()
		return
	var bt := AnimationNodeBlendTree.new()
	var gait := AnimationNodeTransition.new()
	gait.xfade_time = 0.3
	var names: Array[StringName] = []
	for c in [&"Idle", &"Walk", &"Trot", &"Gallop"]:
		if mount_clips.has(c):
			gait.add_input(String(c))
			bt.add_node(StringName("g_" + c), _anim_node(c, true, mount_clips[c]))
			names.append(c)
	bt.add_node(&"gait", gait)
	for i in names.size():
		bt.connect_node(&"gait", i, StringName("g_" + names[i]))
	bt.add_node(&"gait_ts", AnimationNodeTimeScale.new())
	bt.connect_node(&"gait_ts", 0, &"gait")
	var out := &"gait_ts"
	var ones: Array[StringName] = []
	for c in [&"Death", &"Rear"]:
		if mount_clips.has(c):
			ones.append(c)
	if not ones.is_empty():
		var sel := AnimationNodeTransition.new()
		sel.xfade_time = 0.1
		for c in ones:
			sel.add_input(String(c))
			bt.add_node(StringName("a_" + c), _anim_node(c, false, mount_clips[c]))
			var sk := AnimationNodeTimeSeek.new()
			sk.explicit_elapse = false
			bt.add_node(StringName("s_" + c), sk)
			bt.connect_node(StringName("s_" + c), 0, StringName("a_" + c))
		bt.add_node(&"one_sel", sel)
		for i in ones.size():
			bt.connect_node(&"one_sel", i, StringName("s_" + ones[i]))
		bt.add_node(&"one", AnimationNodeBlend2.new())
		bt.connect_node(&"one", 0, out)
		bt.connect_node(&"one", 1, &"one_sel")
		out = &"one"
	bt.connect_node(&"output", 0, out)
	mount_tree = AnimationTree.new()
	mount_tree.name = "AvatarMountTree"
	mount_player.get_parent().add_child(mount_tree)
	mount_tree.tree_root = bt
	mount_tree.anim_player = mount_tree.get_path_to(mount_player)
	mount_tree.callback_mode_process = AnimationMixer.ANIMATION_CALLBACK_MODE_PROCESS_MANUAL
	mount_tree.active = true
	mount_player.active = false


# ---------------------------------------------------------------------------
# Per-frame
# ---------------------------------------------------------------------------
func update(dt: float) -> void:
	if soldier == null:
		return
	var md: Dictionary = Defs.MOUNTS.get(soldier.mount, {})
	if _blood_mat:
		_blood_mat.set_shader_parameter(&"blood", soldier.blood)
	_update_human(dt)
	if mount_node:
		_update_mount(dt, md)
	if proc:
		proc.gore = soldier.gore
	# procedural death fall when there is no death clip; unseated riders drop off the side
	if human == null:
		return
	if death > 0.0:
		var e := clampf(death, 0.0, 1.0)
		var base_pos := Vector3.ZERO
		if mounted and human.get_parent() == self:
			base_pos = Vector3(-1.15 * minf(1.0, e * 1.6), (seat - hips_h) * (1.0 - e * e), 0.0)
		if not (full_clip != &"" and has(full_clip)):
			var side := death_dir
			side.y = 0.0
			if side.length() < 0.1:
				side = -global_transform.basis.z
			var local_dir := (global_transform.basis.inverse() * side).normalized()
			var axis := Vector3.UP.cross(local_dir).normalized()
			if axis.length() < 0.5:
				axis = Vector3.RIGHT
			human.transform = Transform3D(Basis(axis, e * e * PI * 0.5), base_pos + Vector3.UP * (0.05 * sin(e * PI)))
		else:
			human.transform = Transform3D(Basis.IDENTITY, base_pos)
	elif human.get_parent() == self:
		human.transform = Transform3D(Basis.IDENTITY, Vector3(0, jump_h + _bob, 0))
	else:
		human.position = Vector3(0, _bob * 0.3, 0)


func _update_human(dt: float) -> void:
	var walk_ref := clip_speed(&"Walk", 1.4)
	var run_ref := clip_speed(&"Run", 3.5)
	var spd := absf(speed)
	if tree:
		var st: StringName = &"Idle"
		if spd > 0.2 and has(&"Walk"):
			st = &"Walk"
		if spd > (walk_ref + run_ref) * 0.5 and has(&"Run"):
			st = &"Run"
		if st != _loco_state:
			tree.set(&"parameters/loco/transition_request", String(st))
			_loco_state = st
		var ts := 1.0
		if st == &"Walk":
			ts = clampf(spd / walk_ref, 0.5, 1.8)
		elif st == &"Run":
			ts = clampf(spd / run_ref, 0.6, 1.7)
		if speed < -0.1:
			ts = -ts
		tree.set(&"parameters/loco_ts/scale", ts)
		if has(&"Ride"):
			tree.set(&"parameters/base/blend_amount", 1.0 if mounted else 0.0)
		# upper layer
		var want_u := upper_w if (upper_clip != &"" and has(upper_clip)) else 0.0
		_upper_cur_w = move_toward(_upper_cur_w, want_u, dt * 9.0)
		if want_u > 0.0:
			if upper_clip != _upper_state:
				tree.set(&"parameters/upper_sel/transition_request", String(upper_clip))
				if _upper_state != &"":
					inertialize(0.2)
				_upper_state = upper_clip
			elif _in_last_upper_t >= 0.0 and absf(upper_t - _in_last_upper_t) > maxf(0.08, dt * 3.0):
				inertialize(0.16)      # seek jump inside the same clip (wind-up released early, restart)
			_in_last_upper_t = upper_t
			tree.set(StringName("parameters/s_%s/seek_request" % upper_clip), maxf(0.0, upper_t))
		else:
			_in_last_upper_t = -1.0
		if _has_param(&"parameters/upper/blend_amount"):
			tree.set(&"parameters/upper/blend_amount", _upper_cur_w)
		var want_f := full_w if (full_clip != &"" and has(full_clip)) else 0.0
		_full_cur_w = move_toward(_full_cur_w, want_f, dt * 10.0)
		if want_f > 0.0:
			if full_clip != _full_state:
				tree.set(&"parameters/full_sel/transition_request", String(full_clip))
				inertialize(0.12)
				_full_state = full_clip
			tree.set(StringName("parameters/s_%s/seek_request" % full_clip), maxf(0.0, full_t))
		if _has_param(&"parameters/full/blend_amount"):
			tree.set(&"parameters/full/blend_amount", _full_cur_w)
		tree.advance(dt)
		_inertia_apply(dt)
	if proc:
		var loco_clips := has(&"Walk") and has(&"Run")
		var moving := spd > 0.15 and not mounted and death <= 0.0
		var target_legs := 1.0 if (moving and not loco_clips) else 0.0
		proc.legs_w = move_toward(proc.legs_w, target_legs, dt * 6.0)
		var cadence := lerpf(1.7, 2.9, clampf((spd - 1.0) / 3.5, 0.0, 1.0))
		_walk_phase = fmod(_walk_phase + dt * TAU * cadence * (0.65 if spd < 2.0 else 0.75) * (spd / maxf(0.5, spd)), TAU * 64.0)
		proc.walk_phase = _walk_phase
		proc.stride = clampf((spd - 1.0) / 4.0, 0.0, 1.0)
		proc.backwards = speed < -0.1
		var want_bob := -absf(sin(_walk_phase)) * lerpf(0.025, 0.06, proc.stride) * proc.legs_w
		_bob = lerpf(_bob, want_bob, minf(1.0, dt * 20.0))


func _update_mount(dt: float, md: Dictionary) -> void:
	var walk: float = md.get("walk", 1.7)
	var trot: float = md.get("trot", 4.0)
	var gallop: float = md.get("gallop", 10.0)
	var v := absf(mount_speed)
	var has_gallop := mount_has(&"Gallop")
	if mount_tree:
		var st: StringName = &"Idle"
		var ref := 1.0
		if v > 0.25 and mount_has(&"Walk"):
			st = &"Walk"
			ref = clip_speed_animal(&"Walk", walk)
		if v > (walk + trot) * 0.5 and mount_has(&"Trot"):
			st = &"Trot"
			ref = clip_speed_animal(&"Trot", trot)
		if v > (trot + gallop) * 0.5 and has_gallop:
			st = &"Gallop"
			ref = clip_speed_animal(&"Gallop", gallop * 0.9)
		if st != _gait_state:
			mount_tree.set(&"parameters/gait/transition_request", String(st))
			_gait_state = st
		var ts := 1.0 if st == &"Idle" else clampf(v / ref, 0.45, 2.3 if st == &"Trot" and not has_gallop else 1.6)
		if mount_speed < -0.1:
			ts = -ts
		mount_tree.set(&"parameters/gait_ts/scale", ts)
		var want := 1.0 if (mount_one != &"" and mount_has(mount_one)) else 0.0
		_mount_one_w = move_toward(_mount_one_w, want, dt * 8.0)
		if want > 0.0:
			if mount_one != _mount_one_state:
				mount_tree.set(&"parameters/one_sel/transition_request", String(mount_one))
				_mount_one_state = mount_one
			mount_tree.set(StringName("parameters/s_%s/seek_request" % mount_one), maxf(0.0, mount_one_t))
		if mount_tree.tree_root and (mount_tree.tree_root as AnimationNodeBlendTree).has_node(&"one"):
			mount_tree.set(&"parameters/one/blend_amount", _mount_one_w)
		mount_tree.advance(dt)
	# procedural gallop rocking when no Gallop clip (or no tree at all)
	var rock_w := 0.0
	if not has_gallop:
		rock_w = clampf((v - trot) / maxf(1.0, gallop - trot), 0.0, 1.0)
	if mount_tree == null:
		rock_w = clampf(v / maxf(1.0, gallop), 0.0, 1.0)
	gallop_rock = move_toward(gallop_rock, rock_w, dt * 2.0)
	var freq := lerpf(1.6, 2.4, gallop_rock)
	_rock_phase = fmod(_rock_phase + dt * TAU * freq, TAU * 64.0)
	var pitch := sin(_rock_phase) * 0.07 * gallop_rock
	var heave := (sin(_rock_phase * 2.0 + 0.6) * 0.5 + 0.5) * 0.09 * gallop_rock
	var dead_roll := 0.0
	var sink := 0.0
	if mount_one == &"Death" and not mount_has(&"Death"):
		var e := clampf(mount_one_t / 1.2, 0.0, 1.0)
		dead_roll = e * e * 1.45
		sink = e * 0.25
	mount_node.transform = _mount_base * Transform3D(Basis(Vector3.FORWARD, dead_roll) * Basis(Vector3.RIGHT, pitch),
		Vector3(0, heave - sink, 0))


## Request a smooth hand-over from the pose shown now to whatever the animation does next.
func inertialize(duration := 0.2) -> void:
	_in_req = maxf(_in_req, duration)


## Runs right after the AnimationTree wrote the skeleton (before the procedural layer).
func _inertia_apply(dt: float) -> void:
	if skel == null:
		return
	if _in_n == 0:
		_in_n = skel.get_bone_count()
		_in_hips = skel.find_bone("Hips")
		for i in _in_n:
			var q := skel.get_bone_pose_rotation(i)
			_in_tgt.append(q)
			_in_out.append(q)
			_in_off.append(Quaternion.IDENTITY)
		_in_hp_out = skel.get_bone_pose_position(_in_hips) if _in_hips >= 0 else Vector3.ZERO
		return
	# safety net: a bone that jumps more than ~25 deg in one frame is a discontinuity, not motion
	if _in_req <= 0.0 and dt > 0.0:
		var jump := maxf(0.45, 20.0 * dt)
		for i in _in_n:
			if skel.get_bone_pose_rotation(i).angle_to(_in_tgt[i]) > jump:
				_in_req = 0.16
				break
	var hp := skel.get_bone_pose_position(_in_hips) if _in_hips >= 0 else Vector3.ZERO
	if _in_req > 0.0:
		for i in _in_n:
			var q := skel.get_bone_pose_rotation(i)
			_in_off[i] = (_in_out[i] * q.inverse()).normalized()
		_in_hp_off = _in_hp_out - hp
		_in_dur = _in_req
		_in_req = 0.0
		_in_t = 0.0
	var active := _in_t < _in_dur
	var f := 0.0
	if active:
		var x := clampf(_in_t / _in_dur, 0.0, 1.0)
		f = 1.0 - x * x * (3.0 - 2.0 * x)
		_in_t += dt
	for i in _in_n:
		var q := skel.get_bone_pose_rotation(i)
		_in_tgt[i] = q
		if active:
			q = (Quaternion.IDENTITY.slerp(_in_off[i], f) * q).normalized()
			skel.set_bone_pose_rotation(i, q)
		_in_out[i] = q
	if _in_hips >= 0:
		if active:
			hp += _in_hp_off * f
			skel.set_bone_pose_position(_in_hips, hp)
		_in_hp_out = hp


func clip_speed_animal(clip: StringName, default: float) -> float:
	var am: Dictionary = _animal_manifest.get(String(soldier.mount), {})
	var c: Dictionary = (am.get("clips", {}) as Dictionary).get(String(clip), {})
	return float(c.get("speed", default))


func _has_param(p: StringName) -> bool:
	return tree != null and tree.get(p) != null


## Unseat the rider visually (death): keep the world transform, re-parent under the rig.
func dismount_visual() -> void:
	if human == null or human.get_parent() == self:
		return
	var g := human.global_transform
	human.get_parent().remove_child(human)
	add_child(human)
	human.global_transform = g


func clear() -> void:
	for c in get_children():
		c.queue_free()
	human = null
	skel = null
	player = null
	tree = null
	proc = null
	mount_node = null
	mount_skel = null
	mount_player = null
	mount_tree = null
	clips.clear()
	mount_clips.clear()
	_meshes.clear()
	soldier = null
	_blood_mat = null
	speed = 0.0
	upper_clip = &""
	upper_t = 0.0
	upper_w = 0.0
	full_clip = &""
	full_t = 0.0
	full_w = 0.0
	mount_speed = 0.0
	mount_one = &""
	mount_one_t = 0.0
	jump_h = 0.0
	death = 0.0
	gallop_rock = 0.0
	_upper_cur_w = 0.0
	_full_cur_w = 0.0
	_mount_one_w = 0.0
	_loco_state = &""
	_gait_state = &""
	_upper_state = &""
	_full_state = &""
	_mount_one_state = &""
	_bob = 0.0
	_rider_root = null
	_mount_base = Transform3D.IDENTITY
