extends RefCounted
## One renderable rig for the crowd: a human body model or a mount.
## Loads the GLB, bakes every animation clip into a bone-matrix float texture
## (3 RGBA16F texels per skin bind per frame, one row per frame; loops at 30 fps, one-shots at
## 60 fps; the shader interpolates between rows with the texture filter), builds the
## near/far instancing meshes (surfaces merged, bone indices/weights kept for the
## vertex shader, per-vertex material slot in CUSTOM0) and the ShaderMaterials that
## reproduce the GLB's PBR look. CPU copy of the baked matrices serves bone_world().
##
## Works with clip-less GLBs (bind pose + procedural fallbacks) and picks up
## <Model>_far.glb, real clips and assets/units/manifest.json when they exist.

const FPS := 30.0
const FPS_FAST := 60.0            ## one-shots (strikes, parries, hits, deaths): fast arcs need finer rows
const MAX_CLIPS := 32
const REST_CLIP := 31             ## clip id of the 1-frame rest pose (row 0)
const MAX_SLOTS := 8
const BAKE_VERSION := 4
## Clips the crowd knows beyond Defs.HUMAN_CLIPS (ids exist even when a GLB lacks them, so the
## fallbacks resolve): directional parries that meet a blow, an idle variant.
const EXTRA_HUMAN: Array[StringName] = [&"ParryL", &"ParryR", &"Idle2"]
## Locomotion loops whose foot phase is matched when one cross-fades into another.
const SYNC_CLIPS: Array[StringName] = [&"Walk", &"Run"]

## Clip table flags (shader `clips[].z`)
const CF_LOOP := 1
const CF_PROC_DEATH := 2          ## clip missing: shader topples the rest pose
const CF_MISSING := 4

const SHADER_OPAQUE := preload("res://render/crowd_opaque.gdshader")
const SHADER_ALPHA := preload("res://render/crowd_alpha.gdshader")
## Dev A/B only (`--crowd-ab legacy`): the pre-Round-5 skinning shader and RGBA32F rows, to bench GPU cost.
static var legacy_ab := false

## Fallbacks used while a clip is missing from the GLB: [clip, time scale].
const HUMAN_FALLBACK := {
	&"Run": [&"Walk", 1.8], &"Attack2": [&"Attack1", 1.0], &"Death2": [&"Death1", 1.0],
	&"RideAttack": [&"Attack1", 1.0], &"RideShoot": [&"Shoot", 1.0], &"Brace": [&"Block", 1.0],
	&"Push": [&"Attack2", 1.0], &"Work": [&"Attack1", 0.8], &"Cheer": [&"Idle", 1.6],
	&"Block": [&"Idle", 1.0], &"Hit": [&"Idle", 1.0],
	&"Guard": [&"Idle", 1.0], &"Attack3": [&"Attack1", 1.0], &"Thrust": [&"Attack2", 1.0],
	&"ParryL": [&"Block", 1.0], &"ParryR": [&"Block", 1.0], &"Idle2": [&"Idle", 1.0],
}
const MOUNT_FALLBACK := {
	&"Gallop": [&"Trot", 1.6], &"Trot": [&"Walk", 1.8], &"Rear": [&"Idle", 1.0], &"Graze": [&"Idle", 0.6],
}

var key: StringName
var is_mount := false
var ok := false
var path := ""
var far_path := ""
var load_ms := 0
var bake_ms := 0
var cached := false

# --- skin ---------------------------------------------------------------------
var bind_names := PackedStringArray()
var bind_of := {}                       ## bone name -> bind index
var joint_rest := PackedVector3Array()  ## per bind: rest position of the bone's joint (model space)
var hips_rest := Vector3(0, 0.95, 0.0)
var height := 1.8

# --- clips --------------------------------------------------------------------
var clip_names: Array[StringName] = []  ## clip id -> name (ids follow Defs.HUMAN_CLIPS / MOUNT_CLIPS, extras appended)
var clip_ids := {}                      ## StringName -> clip id
var present := {}                       ## StringName -> true for clips really in the GLB
var table := PackedVector4Array()       ## MAX_CLIPS entries: x start row, y frames, z flags, w frames per second
var lengths := PackedFloat32Array()     ## per clip id: seconds (fallback clips report the base length)
var sync := PackedFloat32Array()        ## per clip id: normalised phase of the left heel strike (-1: none)
var width := 0                          ## texels per row = binds * 3
var rows := 0
var data := PackedFloat32Array()        ## rows * width * 4 floats
var row_base := 0                       ## first row of this rig inside its texture (mount atlas)
var tex: Texture2D

# --- mount seat ----------------------------------------------------------------
var seat_bind := -1                     ## bind whose delta drives the rider (RiderSocket or Back)
var seat_rest := Vector3.ZERO           ## seat point in rest pose (model space)

# --- meshes / materials --------------------------------------------------------
var mesh_near: ArrayMesh                ## near band: main GLB (<= NEAR_MAX_TRIS via auto-LOD), faces included
var mesh_far: ArrayMesh                 ## mid band: <Model>_far.glb, else Godot's coarsest auto-LOD
var mesh_low: ArrayMesh                 ## far band + shadow proxy: vertex-clustered (~1k tris), cached
var near_tris := 0
var far_tris := 0
var low_tris := 0
var materials: Array[ShaderMaterial] = []
var gore_masks := Vector4i.ZERO         ## x head, y arm R, z arm L (bind bit masks)
var gore_joint: Array[Vector4] = [Vector4(0, 0, 0, -1), Vector4(0, 0, 0, -1), Vector4(0, 0, 0, -1)]
var hand_joint: Array[Vector4] = [Vector4(0, 0, 0, -1), Vector4(0, 0, 0, -1)]


# ==============================================================================
# Build
# ==============================================================================
func build(p_key: StringName, p_mount: bool, scene: PackedScene, manifest: Dictionary, p_path: String) -> bool:
	key = p_key
	is_mount = p_mount
	path = p_path
	if scene == null:
		return false
	var t0 := Time.get_ticks_msec()
	var root: Node = scene.instantiate()
	var skel: Skeleton3D = _find(root, "Skeleton3D")
	var mis: Array = root.find_children("*", "MeshInstance3D", true, false)
	var skinned: Array = []
	for mi: MeshInstance3D in mis:
		if mi.mesh and mi.skin:
			skinned.append(mi)
	if skel == null or skinned.is_empty():
		push_warning("crowd: %s has no skinned mesh" % path)
		root.free()
		return false
	var main_mi: MeshInstance3D = skinned[0]
	_read_skin(skel, main_mi.skin)
	_read_rig(skel, manifest)
	var ap: AnimationPlayer = _find(root, "AnimationPlayer")
	_make_clip_ids(ap)
	if not _load_cache():
		_bake(root, skel, ap, manifest)
		_save_cache()
	_compute_sync()
	bake_ms = Time.get_ticks_msec() - t0
	# meshes
	mesh_near = _build_mesh(_gather(root, skinned, skel, "near"), 0)
	far_path = String(path).get_basename() + "_far.glb"
	if not is_mount and ResourceLoader.exists(far_path):
		var fs: PackedScene = load(far_path)
		var froot: Node = fs.instantiate() if fs else null
		if froot:
			var fsk: Skeleton3D = _find(froot, "Skeleton3D")
			var fmis: Array = []
			for mi: MeshInstance3D in froot.find_children("*", "MeshInstance3D", true, false):
				if mi.mesh and mi.skin:
					fmis.append(mi)
			if fsk and fmis:
				mesh_far = _build_mesh(_gather(froot, fmis, fsk, "file"), 1)
			froot.free()
	else:
		far_path = ""
	if mesh_far == null:
		mesh_far = _build_mesh(_gather(root, skinned, skel, "mid"), 1)
	mesh_low = _build_low(root, skinned, skel)
	if mesh_low == null:
		mesh_low = mesh_far
	root.free()
	ok = mesh_near != null and mesh_near.get_surface_count() > 0
	return ok


static func _find(n: Node, cls: String) -> Node:
	if n.is_class(cls):
		return n
	var r := n.find_children("*", cls, true, false)
	return r[0] if r else null


func _read_skin(skel: Skeleton3D, skin: Skin) -> void:
	bind_names.clear()
	bind_of.clear()
	joint_rest.clear()
	for i in skin.get_bind_count():
		var nm := String(skin.get_bind_name(i))
		if nm == "" and skin.get_bind_bone(i) >= 0:
			nm = skel.get_bone_name(skin.get_bind_bone(i))
		bind_names.append(nm)
		bind_of[StringName(nm)] = i
		var b := skel.find_bone(nm)
		joint_rest.append(skel.get_bone_global_rest(b).origin if b >= 0 else Vector3.ZERO)
	width = bind_names.size() * 3


func _read_rig(skel: Skeleton3D, manifest: Dictionary) -> void:
	var hb := skel.find_bone("Hips")
	if hb >= 0:
		hips_rest = skel.get_bone_global_rest(hb).origin
	var md: Dictionary = manifest.get("models", {}).get(String(key), {}) if not is_mount else manifest.get(String(key), {})
	if md.has("hips_rest_height"):
		hips_rest.y = float(md.hips_rest_height)
	if is_mount:
		var sb := skel.find_bone("RiderSocket")
		var seat_h: float = Defs.MOUNTS.get(key, {}).get("seat", 1.7)
		seat_h = float(md.get("seat", seat_h))
		if sb >= 0 and bind_of.has(&"RiderSocket"):
			seat_bind = bind_of[&"RiderSocket"]
			seat_rest = skel.get_bone_global_rest(sb).origin
		else:
			var back := skel.find_bone("Back")
			seat_bind = bind_of.get(&"Back", 0)
			seat_rest = Vector3(0.0, seat_h, (skel.get_bone_global_rest(back).origin.z if back >= 0 else 0.0) + 0.05)
	else:
		var hd := skel.find_bone("Head")
		height = (skel.get_bone_global_rest(hd).origin.y + 0.2) if hd >= 0 else 1.8
		# gore: bind bit masks of severed parts and the joint they collapse to
		gore_masks = Vector4i(_mask([&"Head"]), _mask([&"UpperArm.R", &"LowerArm.R", &"Hand.R"]),
				_mask([&"UpperArm.L", &"LowerArm.L", &"Hand.L"]), 0)
		var cut := [&"Head", &"UpperArm.R", &"UpperArm.L"]
		for g in 3:
			var bi: int = bind_of.get(cut[g], -1)
			if bi >= 0:
				gore_joint[g] = Vector4(joint_rest[bi].x, joint_rest[bi].y, joint_rest[bi].z, bi)
		var hands := [&"Hand.R", &"Hand.L"]
		for g in 2:
			var bi: int = bind_of.get(hands[g], -1)
			if bi >= 0:
				hand_joint[g] = Vector4(joint_rest[bi].x, joint_rest[bi].y, joint_rest[bi].z, bi)


func _mask(names: Array) -> int:
	var m := 0
	for n in names:
		var bi: int = bind_of.get(n, -1)
		if bi >= 0 and bi < 31:
			m |= 1 << bi
	return m


func _make_clip_ids(ap: AnimationPlayer) -> void:
	clip_names.clear()
	clip_ids.clear()
	present.clear()
	var base: Array = Defs.MOUNT_CLIPS + [&"Graze"] if is_mount else Defs.HUMAN_CLIPS + EXTRA_HUMAN
	for c in base:
		if clip_ids.has(c):
			continue
		clip_ids[c] = clip_names.size()
		clip_names.append(c)
	if ap:
		for a in ap.get_animation_list():
			var n := StringName(a)
			if n == &"RESET":
				continue
			present[n] = true
			if not clip_ids.has(n) and clip_names.size() < REST_CLIP:
				clip_ids[n] = clip_names.size()
				clip_names.append(n)


## Clip id for a name; unknown names fall back to Idle (0).
func clip_id(n: StringName) -> int:
	return clip_ids.get(n, 0)


func is_loop_clip(n: StringName, manifest_clips: Dictionary) -> bool:
	if manifest_clips.has(String(n)) and (manifest_clips[String(n)] as Dictionary).has("loop"):
		return bool(manifest_clips[String(n)].loop)
	if is_mount:
		return n != &"Death" and n != &"Rear"
	return not (n in Defs.ONE_SHOT_CLIPS)


# ==============================================================================
# Animation baking
# ==============================================================================
func _bake(root: Node, skel: Skeleton3D, ap: AnimationPlayer, manifest: Dictionary) -> void:
	var nb := skel.get_bone_count()
	var parent := PackedInt32Array()
	var rest: Array[Transform3D] = []
	var order := PackedInt32Array()
	for b in nb:
		parent.append(skel.get_bone_parent(b))
		rest.append(skel.get_bone_rest(b))
	# parents before children
	var done := {}
	while order.size() < nb:
		var progressed := false
		for b in nb:
			if done.has(b):
				continue
			if parent[b] < 0 or done.has(parent[b]):
				order.append(b)
				done[b] = true
				progressed = true
		if not progressed:
			break
	var skel_rel := _rel_xform(root, skel)
	var nbind := bind_names.size()
	var bind_bone := PackedInt32Array()
	var bind_pose: Array[Transform3D] = []
	var skin: Skin = (root.find_children("*", "MeshInstance3D", true, false).filter(func(m): return m.skin != null)[0] as MeshInstance3D).skin
	for i in nbind:
		bind_bone.append(skel.find_bone(bind_names[i]))
		bind_pose.append(skin.get_bind_pose(i))
	var mclips: Dictionary = manifest.get("clips", {})
	# collect the clips to bake
	var jobs: Array = []   # [id, Animation]
	if ap:
		for n in clip_names:
			if present.has(n):
				jobs.append([clip_ids[n], ap.get_animation(String(n))])
	var total := 1
	var frames_of := {}
	for j in jobs:
		var an: Animation = j[1]
		var fps := FPS if is_loop_clip(clip_names[j[0]], mclips) else FPS_FAST
		var n := 1 if an.length <= 0.001 else maxi(2, int(round(an.length * fps)) + 1)
		frames_of[j[0]] = n
		total += n
	rows = total
	data = PackedFloat32Array()
	data.resize(rows * width * 4)
	table = PackedVector4Array()
	table.resize(MAX_CLIPS)
	lengths = PackedFloat32Array()
	lengths.resize(MAX_CLIPS)
	# row 0: rest pose
	var glob: Array[Transform3D] = []
	glob.resize(nb)
	for b in order:
		glob[b] = (glob[parent[b]] if parent[b] >= 0 else skel_rel) * rest[b]
	_write_row(0, glob, bind_bone, bind_pose)
	table[REST_CLIP] = Vector4(0, 1, 0, FPS)
	var row := 1
	var rest_q: Array[Quaternion] = []
	var rest_s: Array[Vector3] = []
	for b in nb:
		rest_q.append(rest[b].basis.get_rotation_quaternion())
		rest_s.append(rest[b].basis.get_scale())
	for j in jobs:
		var id: int = j[0]
		var an: Animation = j[1]
		var n: int = frames_of[id]
		var name: StringName = clip_names[id]
		var loop := is_loop_clip(name, mclips)
		var pt := PackedInt32Array()
		var rt := PackedInt32Array()
		var st := PackedInt32Array()
		pt.resize(nb); rt.resize(nb); st.resize(nb)
		pt.fill(-1); rt.fill(-1); st.fill(-1)
		for t in an.get_track_count():
			var np := an.track_get_path(t)
			var bn := np.get_concatenated_subnames()
			if bn == "":
				continue
			var b := skel.find_bone(bn)
			if b < 0:
				continue
			match an.track_get_type(t):
				Animation.TYPE_POSITION_3D: pt[b] = t
				Animation.TYPE_ROTATION_3D: rt[b] = t
				Animation.TYPE_SCALE_3D: st[b] = t
		for f in n:
			var tt := an.length * f / maxf(1.0, n - 1.0)
			for b in order:
				var pos := rest[b].origin
				var q := rest_q[b]
				var sc := rest_s[b]
				if pt[b] >= 0:
					pos = an.position_track_interpolate(pt[b], tt)
					if parent[b] < 0 and loop:
						pos = Vector3(0.0, pos.y, 0.0)   # strip root motion on loops
				if rt[b] >= 0:
					q = an.rotation_track_interpolate(rt[b], tt)
				if st[b] >= 0:
					sc = an.scale_track_interpolate(st[b], tt)
				var local := Transform3D(Basis(q) * Basis.from_scale(sc), pos)
				glob[b] = (glob[parent[b]] if parent[b] >= 0 else skel_rel) * local
			_write_row(row + f, glob, bind_bone, bind_pose)
		table[id] = Vector4(row, n, CF_LOOP if loop else 0, (n - 1) / maxf(an.length, 0.001) if n > 1 else FPS)
		lengths[id] = an.length
		row += n
	_resolve_missing(mclips)
	tex = _make_tex(data, width, rows) if not is_mount else null


func _write_row(r: int, glob: Array[Transform3D], bind_bone: PackedInt32Array, bind_pose: Array[Transform3D]) -> void:
	var o := r * width * 4
	for i in bind_bone.size():
		var m: Transform3D = (glob[bind_bone[i]] * bind_pose[i]) if bind_bone[i] >= 0 else Transform3D.IDENTITY
		var bx := m.basis.x
		var by := m.basis.y
		var bz := m.basis.z
		var og := m.origin
		data[o] = bx.x; data[o + 1] = by.x; data[o + 2] = bz.x; data[o + 3] = og.x
		data[o + 4] = bx.y; data[o + 5] = by.y; data[o + 6] = bz.y; data[o + 7] = og.y
		data[o + 8] = bx.z; data[o + 9] = by.z; data[o + 10] = bz.z; data[o + 11] = og.z
		o += 12


static func _rel_xform(root: Node, n: Node) -> Transform3D:
	var t := Transform3D.IDENTITY
	var c := n
	while c and c != root:
		if c is Node3D:
			t = (c as Node3D).transform * t
		c = c.get_parent()
	return t


## Fill table entries of clips the GLB lacks: fallback clip (time-scaled), rest pose,
## or a procedural topple for deaths.
func _resolve_missing(mclips: Dictionary) -> void:
	var fb: Dictionary = MOUNT_FALLBACK if is_mount else HUMAN_FALLBACK
	for id in clip_names.size():
		var n: StringName = clip_names[id]
		if present.has(n):
			continue
		var entry := Vector4(0, 1, CF_MISSING, FPS)
		var length := 1.0
		var cur := n
		var scale := 1.0
		for _i in 4:
			if not fb.has(cur):
				break
			scale *= float(fb[cur][1])
			cur = fb[cur][0]
			if present.has(cur):
				var src := table[clip_ids[cur]]
				entry = Vector4(src.x, src.y, (int(src.z) & CF_LOOP) | CF_MISSING, src.w * scale)
				if not is_loop_clip(n, mclips):
					entry.z = float(CF_MISSING)
				length = lengths[clip_ids[cur]] / scale
				break
		if n in Defs.DEATH_CLIPS or n == &"Death":
			if not present.has(cur) or not (cur in Defs.DEATH_CLIPS or cur == &"Death"):
				entry = Vector4(0, 1, CF_PROC_DEATH | CF_MISSING, FPS)
				length = 1.2
		elif entry.y <= 1.0 and not is_loop_clip(n, mclips):
			length = {&"Attack1": 1.0, &"Attack2": 0.9, &"Block": 0.8, &"Hit": 0.5, &"Shoot": 1.6,
				&"RideAttack": 1.0, &"RideShoot": 1.6, &"Rear": 1.6}.get(n, 1.0)
		table[id] = entry
		lengths[id] = length
	for id in range(clip_names.size(), MAX_CLIPS):
		if id != REST_CLIP:
			table[id] = table[0]


## Half-float bone texture: half the memory and bandwidth of RGBA32F, and filterable, so the
## shader gets the frame interpolation from the sampler (one fetch per texel instead of two).
## Precision: ~1e-3 relative (a millimetre or two at the extremities).
static func _make_tex(d: PackedFloat32Array, w: int, h: int) -> ImageTexture:
	var img := Image.create_from_data(w, h, false, Image.FORMAT_RGBAF, d.to_byte_array())
	if not legacy_ab:
		img.convert(Image.FORMAT_RGBAH)
	return ImageTexture.create_from_image(img)


## Normalised phase of the left heel strike (left ankle farthest forward) of each locomotion loop,
## so Walk <-> Run cross-fades keep the feet in step.
func _compute_sync() -> void:
	sync = PackedFloat32Array()
	sync.resize(MAX_CLIPS)
	sync.fill(-1.0)
	var fb: int = bind_of.get(&"Foot.L", -1)
	if is_mount or fb < 0:
		return
	for c in SYNC_CLIPS:
		if not present.has(c):
			continue
		var id: int = clip_ids[c]
		var ci := table[id]
		var n := int(ci.y)
		if n < 3:
			continue
		var best := -INF
		var bf := 0
		for f in n - 1:
			var z: float = (_mat_at(int(ci.x) + f, fb) * joint_rest[fb]).z
			if z > best:
				best = z
				bf = f
		sync[id] = float(bf) / float(n - 1)


func sync_phase(id: int) -> float:
	return sync[id] if id >= 0 and id < sync.size() else -1.0


# ==============================================================================
# Bake cache (user://crowd_cache) keyed by GLB modification time
# ==============================================================================
func _cache_path() -> String:
	var mt := FileAccess.get_modified_time(path)
	if mt == 0:
		# exported build: source GLBs are not in the pack (only their imports), so key the
		# cache by the game version instead (assets only change with a new release)
		if not OS.has_feature("template"):
			return ""
		mt = absi(hash(str(ProjectSettings.get_setting("application/config/version", "0")) + path))
	return "user://crowd_cache/%s_%d_v%d" % [String(key), mt, BAKE_VERSION]


func _load_cache() -> bool:
	var cp := _cache_path()
	if cp == "" or not FileAccess.file_exists(cp + ".bin"):
		return false
	var f := FileAccess.open(cp + ".bin", FileAccess.READ)
	if f == null:
		return false
	var meta: Variant = f.get_var()
	if typeof(meta) != TYPE_DICTIONARY or meta.get("width", 0) != width:
		return false
	rows = meta.rows
	var bytes := f.get_buffer(rows * width * 16)
	if bytes.size() != rows * width * 16:
		return false
	data = bytes.to_float32_array()
	table = meta.table
	lengths = meta.lengths
	var names: Array = meta.names
	if names.size() != clip_names.size():
		return false
	cached = true
	tex = _make_tex(data, width, rows) if not is_mount else null
	return true


func _save_cache() -> void:
	var cp := _cache_path()
	if cp == "":
		return
	DirAccess.make_dir_recursive_absolute("user://crowd_cache")
	var f := FileAccess.open(cp + ".bin", FileAccess.WRITE)
	if f == null:
		return
	f.store_var({"width": width, "rows": rows, "table": table, "lengths": lengths, "names": clip_names})
	f.store_buffer(data.to_byte_array())


# ==============================================================================
# Meshes
# ==============================================================================
## Collect surfaces into render groups: [opaque parts, alpha parts]. Each part:
## {arrays, indices, mat, slot}.
## mode: "near" (finest auto-LOD under NEAR_MAX_TRIS, with alpha surfaces), "mid" (coarsest
## auto-LOD), "full" (LOD0, opaque only), "file" (dedicated LOD file: LOD0, opaque only).
func _gather(root: Node, mis: Array, skel: Skeleton3D, mode: String) -> Array:
	var near := mode == "near"
	var is_far_file := mode == "file" or mode == "full"
	var opaque: Array = []
	var alpha: Array = []
	var main_edge := -1.0
	for mi: MeshInstance3D in mis:
		var mesh: Mesh = mi.mesh
		var remap := _bone_remap(mi.skin, skel)
		for s in mesh.get_surface_count():
			var mat := mi.get_active_material(s) as BaseMaterial3D
			var transparent := mat != null and mat.transparency != BaseMaterial3D.TRANSPARENCY_DISABLED \
					and mat.transparency != BaseMaterial3D.TRANSPARENCY_ALPHA_SCISSOR
			if transparent and not near:
				continue
			var arrays := mesh.surface_get_arrays(s)
			if arrays[Mesh.ARRAY_VERTEX] == null or (arrays[Mesh.ARRAY_VERTEX] as PackedVector3Array).is_empty():
				continue
			var idx: PackedInt32Array = arrays[Mesh.ARRAY_INDEX] if arrays[Mesh.ARRAY_INDEX] != null else PackedInt32Array()
			if not is_far_file and mesh is ArrayMesh:
				var pick := _pick_lod(mesh as ArrayMesh, s, idx.size() / 3, near, main_edge)
				if pick.size() == 2:
					if main_edge < 0.0:
						main_edge = pick[0]
					idx = pick[1]
				elif main_edge < 0.0:
					main_edge = 0.0
			if remap.size() > 0 and arrays[Mesh.ARRAY_BONES] != null:
				var bones: PackedInt32Array = arrays[Mesh.ARRAY_BONES]
				for k in bones.size():
					bones[k] = remap[bones[k]] if bones[k] < remap.size() else 0
				arrays[Mesh.ARRAY_BONES] = bones
			var part := {"arrays": arrays, "indices": idx, "mat": mat}
			if transparent:
				alpha.append(part)
			else:
				opaque.append(part)
	return [opaque, alpha]


## Bone-index remap from a mesh's skin binds to this asset's canonical bind order.
func _bone_remap(skin: Skin, skel: Skeleton3D) -> PackedInt32Array:
	var remap := PackedInt32Array()
	var same := skin.get_bind_count() == bind_names.size()
	for i in skin.get_bind_count():
		var nm := String(skin.get_bind_name(i))
		if nm == "" and skin.get_bind_bone(i) >= 0:
			nm = skel.get_bone_name(skin.get_bind_bone(i))
		var j: int = bind_of.get(StringName(nm), 0)
		remap.append(j)
		if j != i:
			same = false
	return PackedInt32Array() if same else remap


## Choose an index buffer from Godot's auto-generated LODs.
## near: the finest level with <= NEAR_MAX_TRIS (main surface), far: the coarsest level
## with >= FAR_MIN_TRIS. Secondary surfaces follow the main surface's edge length.
## Returns [edge_length, indices] or [] for "keep LOD0".
const NEAR_MAX_TRIS := 26000
const FAR_MIN_TRIS := 3000


func _pick_lod(mesh: ArrayMesh, s: int, tris0: int, near: bool, main_edge: float) -> Array:
	var sd := RenderingServer.mesh_get_surface(mesh.get_rid(), s)
	var lods: Array = sd.get("lods", [])
	if lods.is_empty():
		return []
	var vcount: int = sd.get("vertex_count", 0)
	var wide := vcount > 65535
	var choice := -1
	if main_edge >= 0.0:
		# secondary surface: largest edge <= main edge
		for i in lods.size():
			if float(lods[i].edge_length) <= main_edge + 1e-6:
				choice = i
	elif near:
		if tris0 <= NEAR_MAX_TRIS:
			return []
		for i in lods.size():
			var nt: int = (lods[i].index_data as PackedByteArray).size() / (4 if wide else 2) / 3
			if nt <= NEAR_MAX_TRIS:
				choice = i
				break
	else:
		for i in lods.size():
			var nt: int = (lods[i].index_data as PackedByteArray).size() / (4 if wide else 2) / 3
			if nt >= FAR_MIN_TRIS or i == 0:
				choice = i
	if choice < 0:
		return []
	var bytes: PackedByteArray = lods[choice].index_data
	var out := PackedInt32Array()
	if wide:
		out = bytes.to_int32_array()
	else:
		var n := bytes.size() / 2
		out.resize(n)
		for i in n:
			out[i] = bytes.decode_u16(i * 2)
	return [float(lods[choice].edge_length), out]


func _build_mesh(groups: Array, which: int) -> ArrayMesh:
	var mesh := ArrayMesh.new()
	var tris := 0
	for gi in 2:
		var parts: Array = groups[gi]
		if parts.is_empty():
			continue
		var slots := _make_slots(parts)
		var arr := _merge(parts, slots)
		if arr.is_empty():
			continue
		tris += _add_surface(mesh, arr, slots, gi == 1, which)
	if which == 0:
		near_tris = tris
	else:
		far_tris = tris
	return mesh


func _add_surface(mesh: ArrayMesh, arr: Array, slots: Dictionary, alpha: bool, which: int) -> int:
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr, [], {},
			Mesh.ARRAY_CUSTOM_RGBA8_UNORM << Mesh.ARRAY_FORMAT_CUSTOM0_SHIFT)
	var mat := _make_material(slots, alpha)
	if which == 2:
		mat.set_shader_parameter(&"frame_interp", 0.0)
	mesh.surface_set_material(mesh.get_surface_count() - 1, mat)
	return (arr[Mesh.ARRAY_INDEX] as PackedInt32Array).size() / 3


## Far LOD: vertex clustering of the full-resolution opaque surfaces (cached on disk).
const LOW_VERSION := 3


func _build_low(root: Node, skinned: Array, skel: Skeleton3D) -> ArrayMesh:
	var groups := _gather(root, skinned, skel, "full")
	var parts: Array = groups[0]
	if parts.is_empty():
		return null
	var slots := _make_slots(parts)
	var cp := _cache_path()
	var arr: Array = []
	if cp != "" and FileAccess.file_exists(cp + "_low%d.bin" % LOW_VERSION):
		var f := FileAccess.open(cp + "_low%d.bin" % LOW_VERSION, FileAccess.READ)
		var v: Variant = f.get_var() if f else null
		if v is Array and (v as Array).size() == Mesh.ARRAY_MAX:
			arr = v
	if arr.is_empty():
		arr = _merge(parts, slots)
		if arr.is_empty():
			return null
		var baked := _bake_vertex_material(arr, slots)
		arr = _cluster(arr, LOW_CELL_MOUNT if is_mount else LOW_CELL, baked)
		if cp != "":
			DirAccess.make_dir_recursive_absolute("user://crowd_cache")
			var f := FileAccess.open(cp + "_low%d.bin" % LOW_VERSION, FileAccess.WRITE)
			if f:
				f.store_var(arr)
	# the low LOD carries its material per vertex: COLOR = albedo (a = AO), UV = (roughness, metallic)
	var bslots := slots.duplicate()
	var bp := PackedVector4Array()
	for v: Vector4 in slots.params:
		bp.append(Vector4(v.x, v.y, 0.0, 8.0))
	bslots.params = bp
	bslots.tex = []
	bslots.orm = null
	bslots.normal = null
	var mesh := ArrayMesh.new()
	low_tris = _add_surface(mesh, arr, bslots, false, 2)
	return mesh


## Per-vertex albedo/AO/roughness/metallic sampled from small copies of the textures, so the
## clustered LOD (whose triangles straddle UV islands) can be shaded without textures.
func _bake_vertex_material(arr: Array, slots: Dictionary) -> Array:
	var uvs: PackedVector2Array = arr[Mesh.ARRAY_TEX_UV]
	var cols: PackedColorArray = arr[Mesh.ARRAY_COLOR]
	var custom: PackedByteArray = arr[Mesh.ARRAY_CUSTOM0]
	var imgs: Array = []
	for t: Texture2D in slots.tex:
		imgs.append(_small_image(t, true))
	var orm: Image = _small_image(slots.orm, false) if slots.orm else null
	var nv := uvs.size()
	var oc := PackedColorArray()
	oc.resize(nv)
	var orm_out := PackedVector2Array()
	orm_out.resize(nv)
	var albedo: PackedVector4Array = slots.albedo
	var params: PackedVector4Array = slots.params
	for i in nv:
		var si := custom[i * 4]
		var ac := albedo[si]
		var mp := params[si]
		var c := Color(ac.x, ac.y, ac.z, 1.0)
		var ti := int(mp.z)
		var uv := uvs[i]
		if ti > 0 and ti <= imgs.size() and imgs[ti - 1]:
			c *= _sample(imgs[ti - 1], uv)
		var fl := int(mp.w)
		if (fl & 2) != 0:
			c *= cols[i]
		var rough := mp.x
		var metal := mp.y
		var ao := 1.0
		if (fl & 1) != 0 and orm:
			var o := _sample(orm, uv)
			rough *= o.g
			metal *= o.b
			if (fl & 4) != 0:
				ao = o.r
		oc[i] = Color(c.r, c.g, c.b, ao)
		orm_out[i] = Vector2(rough, metal)
	return [oc, orm_out]


static func _small_image(t: Texture2D, srgb: bool) -> Image:
	if t == null:
		return null
	var img := t.get_image()
	if img == null:
		return null
	if img.is_compressed():
		img.decompress()
	img.clear_mipmaps()
	if img.get_format() != Image.FORMAT_RGBA8:
		img.convert(Image.FORMAT_RGBA8)
	while img.get_width() > 256 and img.get_height() > 256:
		img.shrink_x2()
	if srgb:
		img.srgb_to_linear()
	return img


static func _sample(img: Image, uv: Vector2) -> Color:
	var w := img.get_width()
	var h := img.get_height()
	return img.get_pixel(clampi(int(fposmod(uv.x, 1.0) * w), 0, w - 1), clampi(int(fposmod(uv.y, 1.0) * h), 0, h - 1))


const LOW_CELL := 0.10
const LOW_CELL_MOUNT := 0.14


## Vertex clustering on a uniform grid (per material slot): averaged positions/normals,
## other attributes (UV, skin, colour) from the first vertex of each cell; degenerate and
## duplicate triangles removed.
func _cluster(arr: Array, cell: float, baked: Array) -> Array:
	var bc: PackedColorArray = baked[0]
	var brm: PackedVector2Array = baked[1]
	var csum := PackedColorArray()
	var rsum := PackedVector2Array()
	var verts: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
	var norms: PackedVector3Array = arr[Mesh.ARRAY_NORMAL]
	var custom: PackedByteArray = arr[Mesh.ARRAY_CUSTOM0]
	var idx: PackedInt32Array = arr[Mesh.ARRAY_INDEX]
	var nv := verts.size()
	var cmap := PackedInt32Array()
	cmap.resize(nv)
	var ids := {}
	var rep := PackedInt32Array()
	var psum := PackedVector3Array()
	var nsum := PackedVector3Array()
	var cnt := PackedInt32Array()
	var inv := 1.0 / cell
	for i in nv:
		var v := verts[i]
		var k := (((int(floorf(v.x * inv)) + 4096) * 8192 + (int(floorf(v.y * inv)) + 4096)) * 8192 + (int(floorf(v.z * inv)) + 4096)) * 8 + custom[i * 4]
		var c: int = ids.get(k, -1)
		if c < 0:
			c = rep.size()
			ids[k] = c
			rep.append(i)
			psum.append(v)
			nsum.append(norms[i])
			csum.append(bc[i])
			rsum.append(brm[i])
			cnt.append(1)
		else:
			psum[c] += v
			nsum[c] += norms[i]
			csum[c] += bc[i]
			rsum[c] += brm[i]
			cnt[c] += 1
		cmap[i] = c
	var tri := PackedInt32Array()
	var seen := {}
	for t in range(0, idx.size() - 2, 3):
		var a := cmap[idx[t]]
		var b := cmap[idx[t + 1]]
		var c := cmap[idx[t + 2]]
		if a == b or b == c or a == c:
			continue
		var lo := mini(a, mini(b, c))
		var hi := maxi(a, maxi(b, c))
		var key := (lo * 1048576 + (a + b + c - lo - hi)) * 1048576 + hi
		if seen.has(key):
			continue
		seen[key] = true
		tri.append(a)
		tri.append(b)
		tri.append(c)
	# compact used clusters
	var used := PackedInt32Array()
	used.resize(rep.size())
	used.fill(-1)
	var order := PackedInt32Array()
	for k in tri.size():
		var c := tri[k]
		if used[c] < 0:
			used[c] = order.size()
			order.append(c)
		tri[k] = used[c]
	var src_t: PackedFloat32Array = arr[Mesh.ARRAY_TANGENT]
	var src_b: PackedInt32Array = arr[Mesh.ARRAY_BONES]
	var src_w: PackedFloat32Array = arr[Mesh.ARRAY_WEIGHTS]
	var o_v := PackedVector3Array()
	var o_n := PackedVector3Array()
	var o_t := PackedFloat32Array()
	var o_uv := PackedVector2Array()
	var o_col := PackedColorArray()
	var o_b := PackedInt32Array()
	var o_w := PackedFloat32Array()
	var o_c := PackedByteArray()
	for c in order:
		var r := rep[c]
		o_v.append(psum[c] / cnt[c])
		var n := nsum[c]
		o_n.append(n.normalized() if n.length_squared() > 1e-8 else norms[r])
		for k in 4:
			o_t.append(src_t[r * 4 + k])
			o_b.append(src_b[r * 4 + k])
			o_w.append(src_w[r * 4 + k])
			o_c.append(custom[r * 4 + k])
		o_uv.append(rsum[c] / cnt[c])
		o_col.append(csum[c] / cnt[c])
	var out := []
	out.resize(Mesh.ARRAY_MAX)
	out[Mesh.ARRAY_VERTEX] = o_v
	out[Mesh.ARRAY_NORMAL] = o_n
	out[Mesh.ARRAY_TANGENT] = o_t
	out[Mesh.ARRAY_TEX_UV] = o_uv
	out[Mesh.ARRAY_COLOR] = o_col
	out[Mesh.ARRAY_CUSTOM0] = o_c
	out[Mesh.ARRAY_BONES] = o_b
	out[Mesh.ARRAY_WEIGHTS] = o_w
	out[Mesh.ARRAY_INDEX] = tri
	return out


## Material slots of a group: unique StandardMaterial3Ds (max 8) and their textures.
func _make_slots(parts: Array) -> Dictionary:
	var mats: Array = []
	var albedo_tex: Array = []
	var orm: Texture2D = null
	var nrm: Texture2D = null
	for p in parts:
		var m: BaseMaterial3D = p.mat
		var si := mats.find(m)
		if si < 0:
			if mats.size() >= MAX_SLOTS:
				si = 0
			else:
				si = mats.size()
				mats.append(m)
		p["slot"] = si
	var albedo := PackedVector4Array()
	var params := PackedVector4Array()
	for m: BaseMaterial3D in mats:
		var col := Color.WHITE
		var rough := 1.0
		var metal := 0.0
		var ti := 0
		var flags := 0
		if m:
			col = m.albedo_color.srgb_to_linear()
			col.a = m.albedo_color.a
			rough = m.roughness
			metal = m.metallic
			if m.albedo_texture:
				var k := albedo_tex.find(m.albedo_texture)
				if k < 0 and albedo_tex.size() < 2:
					albedo_tex.append(m.albedo_texture)
					k = albedo_tex.size() - 1
				ti = k + 1 if k >= 0 else 0
			var mt: Texture2D = m.roughness_texture
			if mt and m.normal_enabled and m.normal_texture and (orm == null or orm == mt):
				orm = mt
				nrm = m.normal_texture
				flags |= 1
			if m.vertex_color_use_as_albedo:
				flags |= 2
			if m.ao_enabled and m.ao_texture:
				flags |= 4
		albedo.append(Vector4(col.r, col.g, col.b, col.a))
		params.append(Vector4(rough, metal, ti, flags))
	while albedo.size() < MAX_SLOTS:
		albedo.append(Vector4(1, 1, 1, 1))
		params.append(Vector4(1, 0, 0, 0))
	return {"mats": mats, "albedo": albedo, "params": params, "tex": albedo_tex, "orm": orm, "normal": nrm}


func _merge(parts: Array, slots: Dictionary) -> Array:
	var verts := PackedVector3Array()
	var norms := PackedVector3Array()
	var tans := PackedFloat32Array()
	var uvs := PackedVector2Array()
	var cols := PackedColorArray()
	var bones := PackedInt32Array()
	var weights := PackedFloat32Array()
	var custom := PackedByteArray()
	var idx := PackedInt32Array()
	for p in parts:
		var a: Array = p.arrays
		var v: PackedVector3Array = a[Mesh.ARRAY_VERTEX]
		var nv := v.size()
		var base := verts.size()
		verts.append_array(v)
		if a[Mesh.ARRAY_NORMAL] != null:
			norms.append_array(a[Mesh.ARRAY_NORMAL])
		else:
			var t := PackedVector3Array()
			t.resize(nv)
			t.fill(Vector3.UP)
			norms.append_array(t)
		if a[Mesh.ARRAY_TANGENT] != null and (a[Mesh.ARRAY_TANGENT] as PackedFloat32Array).size() == nv * 4:
			tans.append_array(a[Mesh.ARRAY_TANGENT])
		else:
			var t := PackedFloat32Array()
			t.resize(nv * 4)
			for i in nv:
				t[i * 4] = 1.0
				t[i * 4 + 3] = 1.0
			tans.append_array(t)
		if a[Mesh.ARRAY_TEX_UV] != null:
			uvs.append_array(a[Mesh.ARRAY_TEX_UV])
		else:
			var t := PackedVector2Array()
			t.resize(nv)
			uvs.append_array(t)
		var slot: int = p.slot
		var vc := (int(slots.params[slot].w) & 2) != 0
		if vc and a[Mesh.ARRAY_COLOR] != null:
			cols.append_array(a[Mesh.ARRAY_COLOR])
		else:
			var t := PackedColorArray()
			t.resize(nv)
			t.fill(Color.WHITE)
			cols.append_array(t)
		var bsrc: Variant = a[Mesh.ARRAY_BONES]
		var wsrc: Variant = a[Mesh.ARRAY_WEIGHTS]
		if bsrc != null and (bsrc as PackedInt32Array).size() == nv * 4:
			bones.append_array(bsrc)
			weights.append_array(wsrc)
		elif bsrc != null and (bsrc as PackedInt32Array).size() == nv * 8:
			var bb: PackedInt32Array = bsrc
			var ww: PackedFloat32Array = wsrc
			for i in nv:
				var tot := 0.0
				for k in 4:
					tot += ww[i * 8 + k]
				for k in 4:
					bones.append(bb[i * 8 + k])
					weights.append(ww[i * 8 + k] / maxf(tot, 1e-5))
		else:
			var tb := PackedInt32Array()
			tb.resize(nv * 4)
			bones.append_array(tb)
			var tw := PackedFloat32Array()
			tw.resize(nv * 4)
			for i in nv:
				tw[i * 4] = 1.0
			weights.append_array(tw)
		var c := PackedByteArray()
		c.resize(nv * 4)
		c.fill(slot)
		custom.append_array(c)
		var pi: PackedInt32Array = p.indices
		if pi.is_empty():
			pi.resize(nv)
			for i in nv:
				pi[i] = i
		if base > 0:
			pi = pi.duplicate()
			for i in pi.size():
				pi[i] += base
		idx.append_array(pi)
	if verts.is_empty():
		return []
	var arr := []
	arr.resize(Mesh.ARRAY_MAX)
	arr[Mesh.ARRAY_VERTEX] = verts
	arr[Mesh.ARRAY_NORMAL] = norms
	arr[Mesh.ARRAY_TANGENT] = tans
	arr[Mesh.ARRAY_TEX_UV] = uvs
	arr[Mesh.ARRAY_COLOR] = cols
	arr[Mesh.ARRAY_CUSTOM0] = custom
	arr[Mesh.ARRAY_BONES] = bones
	arr[Mesh.ARRAY_WEIGHTS] = weights
	arr[Mesh.ARRAY_INDEX] = idx
	return arr


func _make_material(slots: Dictionary, alpha: bool) -> ShaderMaterial:
	var m := ShaderMaterial.new()
	m.shader = SHADER_ALPHA if alpha else SHADER_OPAQUE
	if legacy_ab:
		m.shader = load("res://render/tests/legacy/crowd_legacy_%s.gdshader" % ("alpha" if alpha else "opaque"))
	m.render_priority = 0
	m.set_shader_parameter(&"mat_albedo", slots.albedo)
	m.set_shader_parameter(&"mat_params", slots.params)
	var at: Array = slots.tex
	if at.size() > 0:
		m.set_shader_parameter(&"tex_albedo0", at[0])
	if at.size() > 1:
		m.set_shader_parameter(&"tex_albedo1", at[1])
	if slots.orm:
		m.set_shader_parameter(&"tex_orm", slots.orm)
	if slots.normal:
		m.set_shader_parameter(&"tex_normal", slots.normal)
	m.set_shader_parameter(&"is_mount", 1.0 if is_mount else 0.0)
	m.set_shader_parameter(&"gore_masks", gore_masks)
	m.set_shader_parameter(&"gore_joint", PackedVector4Array(gore_joint))
	m.set_shader_parameter(&"hand_joint", PackedVector4Array(hand_joint))
	m.set_shader_parameter(&"body_height", height if not is_mount else 2.0)
	materials.append(m)
	return m


## Bind this rig's animation data (texture + clip table) into its materials.
func apply_anim(anim_tex: Texture2D, base_row: int) -> void:
	row_base = base_row
	var t := PackedVector4Array()
	for e in table:
		t.append(Vector4(e.x + base_row, e.y, e.z, e.w))
	for m in materials:
		m.set_shader_parameter(&"anim_tex", anim_tex)
		m.set_shader_parameter(&"clips", t)


# ==============================================================================
# CPU sampling (bone_world, seat)
# ==============================================================================
## Row/next-row/fraction for a clip at local time lt (mirrors the shader).
func frame_of(id: int, lt: float) -> Vector3:
	var ci := table[clampi(id, 0, MAX_CLIPS - 1)]
	var n := ci.y
	var fr := lt * ci.w
	if n < 1.5:
		fr = 0.0
	elif (int(ci.z) & CF_LOOP) != 0:
		fr = fposmod(fr, n - 1.0)
	else:
		fr = clampf(fr, 0.0, n - 1.0)
	var fl := floorf(fr)
	return Vector3(ci.x + fl, ci.x + minf(fl + 1.0, n - 1.0), fr - fl)


## Blended 3x4 skin matrix of a bind at a frame triple (from frame_of), as Transform3D.
func bind_matrix(bind: int, fr: Vector3) -> Transform3D:
	var a := _mat_at(int(fr.x), bind)
	if fr.z <= 0.0001:
		return a
	var b := _mat_at(int(fr.y), bind)
	return Transform3D(Basis(a.basis.x.lerp(b.basis.x, fr.z), a.basis.y.lerp(b.basis.y, fr.z), a.basis.z.lerp(b.basis.z, fr.z)),
			a.origin.lerp(b.origin, fr.z))


func _mat_at(r: int, bind: int) -> Transform3D:
	var o := (r * width + bind * 3) * 4
	if o + 11 >= data.size() or o < 0:
		return Transform3D.IDENTITY
	return Transform3D(Vector3(data[o], data[o + 4], data[o + 8]), Vector3(data[o + 1], data[o + 5], data[o + 9]),
			Vector3(data[o + 2], data[o + 6], data[o + 10]), Vector3(data[o + 3], data[o + 7], data[o + 11]))


func clip_flags(id: int) -> int:
	return int(table[clampi(id, 0, MAX_CLIPS - 1)].z)
