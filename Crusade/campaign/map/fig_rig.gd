extends RefCounted
## Campaign-map figure rig: a unit or mount _far.glb turned into one vertex-coloured mesh that
## keeps its bone indices/weights, plus a small bone-matrix texture with a few clips baked at
## 12 fps (Idle, Walk, Ride / Idle, Walk). cmap_figure.gdshader skins it on the GPU, so every
## party figure of a model is one MultiMesh instance (one draw call per model). Cached in
## user://campaign_cache/ after the first bake.

const VERSION := 2
const FPS := 12.0
const CACHE := "user://campaign_cache/"

var key: StringName
var ok := false
var mesh: ArrayMesh
var anim: ImageTexture
var clips: Array[Vector4] = []          ## per clip: x first row, y frames, z fps, w loop
var clip_ids := {}                      ## name -> clip index
var height := 1.8                       ## standing height (m)
var hips := Vector3(0, 0.93, 0)         ## hips in the Ride clip (riders)
var seat := Vector3(0, 1.65, 0)         ## saddle point (mounts)


func build(p_key: StringName, path: String, wanted: Array, seat_h: float) -> bool:
	key = p_key
	var cp := CACHE + "fig_%s_v%d.res" % [String(key), VERSION]
	if ResourceLoader.exists(cp):
		var m: ArrayMesh = ResourceLoader.load(cp, "", ResourceLoader.CACHE_MODE_IGNORE)
		if m and m.has_meta("anim"):
			_from_meta(m)
			return ok
	if not ResourceLoader.exists(path):
		return false
	var sc: PackedScene = load(path)
	if sc == null:
		return false
	var root: Node = sc.instantiate()
	var skel: Skeleton3D = _find(root, "Skeleton3D")
	var mi: MeshInstance3D = null
	for n: MeshInstance3D in root.find_children("*", "MeshInstance3D", true, false):
		if n.mesh and n.skin:
			mi = n
			break
	var ap: AnimationPlayer = _find(root, "AnimationPlayer")
	if skel == null or mi == null or ap == null:
		root.free()
		return false
	var img := _bake(root, skel, mi.skin, ap, wanted, seat_h)
	mesh = _merge(mi.mesh)
	root.free()
	if mesh == null:
		return false
	anim = ImageTexture.create_from_image(img)
	mesh.set_meta("anim", img)
	mesh.set_meta("clips", clips)
	mesh.set_meta("clip_ids", clip_ids)
	mesh.set_meta("dims", [height, hips, seat])
	DirAccess.make_dir_recursive_absolute(CACHE)
	ResourceSaver.save(mesh, cp, ResourceSaver.FLAG_COMPRESS)
	ok = true
	return ok


func _from_meta(m: ArrayMesh) -> void:
	mesh = m
	anim = ImageTexture.create_from_image(m.get_meta("anim"))
	clips.assign(m.get_meta("clips"))
	clip_ids = m.get_meta("clip_ids")
	var d: Array = m.get_meta("dims")
	height = d[0]
	hips = d[1]
	seat = d[2]
	ok = true


static func _find(n: Node, cls: String) -> Node:
	if n.is_class(cls):
		return n
	for c in n.get_children():
		var r := _find(c, cls)
		if r:
			return r
	return null


static func _rel(root: Node, n: Node) -> Transform3D:
	var t := Transform3D.IDENTITY
	var c := n
	while c and c != root:
		if c is Node3D:
			t = (c as Node3D).transform * t
		c = c.get_parent()
	return t


## Bone matrices (3 RGBA texels per skin bind) for each wanted clip, one row per frame.
func _bake(root: Node, skel: Skeleton3D, skin: Skin, ap: AnimationPlayer, wanted: Array, seat_h: float) -> Image:
	var nb := skel.get_bone_count()
	var parent := PackedInt32Array()
	var rest: Array[Transform3D] = []
	for b in nb:
		parent.append(skel.get_bone_parent(b))
		rest.append(skel.get_bone_rest(b))
	var order := PackedInt32Array()
	var done := {}
	while order.size() < nb:
		var prog := false
		for b in nb:
			if not done.has(b) and (parent[b] < 0 or done.has(parent[b])):
				order.append(b)
				done[b] = true
				prog = true
		if not prog:
			break
	var srel := _rel(root, skel)
	var nbind := skin.get_bind_count()
	var bind_bone := PackedInt32Array()
	var bind_pose: Array[Transform3D] = []
	for i in nbind:
		var bn := skin.get_bind_name(i)
		bind_bone.append(skel.find_bone(bn) if bn != "" else skin.get_bind_bone(i))
		bind_pose.append(skin.get_bind_pose(i))
	var hip_b := -1
	var seat_b := -1
	for b in nb:
		var n := skel.get_bone_name(b).to_lower()
		if hip_b < 0 and (n.contains("hips") or n.contains("pelvis")):
			hip_b = b
		if n.contains("ridersocket") or n.contains("saddle"):
			seat_b = b
	var jobs: Array = []
	for w in wanted:
		var nm := String(w)
		if ap.has_animation(nm):
			jobs.append([StringName(nm), ap.get_animation(nm)])
	var total := 1
	for j in jobs:
		total += maxi(2, int(round((j[1] as Animation).length * FPS)))
	var width := nbind * 3
	var data := PackedFloat32Array()
	data.resize(width * 4 * total)
	var glob: Array[Transform3D] = []
	glob.resize(nb)
	for b in order:
		glob[b] = (glob[parent[b]] if parent[b] >= 0 else srel) * rest[b]
	_row(data, 0, width, glob, bind_bone, bind_pose)
	var lo := 1e9
	var hi := -1e9
	for b in nb:
		lo = minf(lo, glob[b].origin.y)
		hi = maxf(hi, glob[b].origin.y)
	height = maxf(hi - minf(lo, 0.0) + 0.12, 0.8)
	if seat_b >= 0:
		seat = glob[seat_b].origin
	else:
		seat = Vector3(0, seat_h, 0)
	var row := 1
	clips.clear()
	clip_ids.clear()
	for j in jobs:
		var an: Animation = j[1]
		var n := maxi(2, int(round(an.length * FPS)))
		var pt := PackedInt32Array()
		var rt := PackedInt32Array()
		var st := PackedInt32Array()
		pt.resize(nb)
		rt.resize(nb)
		st.resize(nb)
		pt.fill(-1)
		rt.fill(-1)
		st.fill(-1)
		for t in an.get_track_count():
			var bn := an.track_get_path(t).get_concatenated_subnames()
			var b := skel.find_bone(bn) if bn != "" else -1
			if b < 0:
				continue
			match an.track_get_type(t):
				Animation.TYPE_POSITION_3D:
					pt[b] = t
				Animation.TYPE_ROTATION_3D:
					rt[b] = t
				Animation.TYPE_SCALE_3D:
					st[b] = t
		for f in n:
			var tt := an.length * f / float(n)          # loop: last frame wraps to first
			for b in order:
				var pos := rest[b].origin
				var q := rest[b].basis.get_rotation_quaternion()
				var s := rest[b].basis.get_scale()
				if pt[b] >= 0:
					pos = an.position_track_interpolate(pt[b], tt)
					if parent[b] < 0:
						pos = Vector3(0.0, pos.y, 0.0)    # strip root motion
				if rt[b] >= 0:
					q = an.rotation_track_interpolate(rt[b], tt)
				if st[b] >= 0:
					s = an.scale_track_interpolate(st[b], tt)
				glob[b] = (glob[parent[b]] if parent[b] >= 0 else srel) * Transform3D(Basis(q) * Basis.from_scale(s), pos)
			if hip_b >= 0 and j[0] == &"Ride" and f == 0:
				hips = glob[hip_b].origin
			_row(data, row + f, width, glob, bind_bone, bind_pose)
		clip_ids[j[0]] = clips.size()
		clips.append(Vector4(row, n, n / maxf(an.length, 0.05), 1.0))
		row += n
	return Image.create_from_data(width, total, false, Image.FORMAT_RGBAF, data.to_byte_array())


static func _row(data: PackedFloat32Array, r: int, width: int, glob: Array[Transform3D], bind_bone: PackedInt32Array, bind_pose: Array[Transform3D]) -> void:
	var o := r * width * 4
	for i in bind_bone.size():
		var m: Transform3D = (glob[bind_bone[i]] * bind_pose[i]) if bind_bone[i] >= 0 else Transform3D.IDENTITY
		data[o] = m.basis.x.x
		data[o + 1] = m.basis.y.x
		data[o + 2] = m.basis.z.x
		data[o + 3] = m.origin.x
		data[o + 4] = m.basis.x.y
		data[o + 5] = m.basis.y.y
		data[o + 6] = m.basis.z.y
		data[o + 7] = m.origin.y
		data[o + 8] = m.basis.x.z
		data[o + 9] = m.basis.y.z
		data[o + 10] = m.basis.z.z
		data[o + 11] = m.origin.z
		o += 12


## All surfaces merged into one, albedo textures sampled into linear vertex colours,
## bone indices and weights kept (4 per vertex).
func _merge(src: Mesh) -> ArrayMesh:
	var v := PackedVector3Array()
	var nrm := PackedVector3Array()
	var col := PackedColorArray()
	var bones := PackedInt32Array()
	var weights := PackedFloat32Array()
	var idx := PackedInt32Array()
	for s in src.get_surface_count():
		var a := src.surface_get_arrays(s)
		var sv: PackedVector3Array = a[Mesh.ARRAY_VERTEX]
		if sv.is_empty():
			continue
		var sn: PackedVector3Array = a[Mesh.ARRAY_NORMAL] if a[Mesh.ARRAY_NORMAL] != null else PackedVector3Array()
		var suv: PackedVector2Array = a[Mesh.ARRAY_TEX_UV] if a[Mesh.ARRAY_TEX_UV] != null else PackedVector2Array()
		var sb: PackedInt32Array = a[Mesh.ARRAY_BONES] if a[Mesh.ARRAY_BONES] != null else PackedInt32Array()
		var sw: PackedFloat32Array = a[Mesh.ARRAY_WEIGHTS] if a[Mesh.ARRAY_WEIGHTS] != null else PackedFloat32Array()
		var si: PackedInt32Array = a[Mesh.ARRAY_INDEX] if a[Mesh.ARRAY_INDEX] != null else PackedInt32Array()
		var stride := sb.size() / maxi(sv.size(), 1)
		var mat := src.surface_get_material(s)
		var tint := Color(0.7, 0.7, 0.7)
		var img: Image = null
		if mat is BaseMaterial3D:
			var bm := mat as BaseMaterial3D
			tint = bm.albedo_color
			if bm.albedo_texture:
				img = bm.albedo_texture.get_image()
				if img:
					img = img.duplicate()
					if img.is_compressed():
						img.decompress()
					if img.get_width() > 128:
						img.resize(128, maxi(1, int(128.0 * img.get_height() / img.get_width())), Image.INTERPOLATE_BILINEAR)
		var base := v.size()
		for i in sv.size():
			v.append(sv[i])
			nrm.append(sn[i] if i < sn.size() else Vector3.UP)
			var c := tint
			if img and i < suv.size():
				var uv := suv[i]
				var px := clampi(int(fposmod(uv.x, 1.0) * img.get_width()), 0, img.get_width() - 1)
				var py := clampi(int(fposmod(uv.y, 1.0) * img.get_height()), 0, img.get_height() - 1)
				c = img.get_pixel(px, py) * tint
			c = c.srgb_to_linear()
			c.a = 1.0
			col.append(c)
			for k in 4:
				if stride >= 4 and k < stride:
					bones.append(sb[i * stride + k])
					weights.append(sw[i * stride + k])
				else:
					bones.append(0)
					weights.append(1.0 if k == 0 and stride == 0 else 0.0)
		if si.is_empty():
			for i in sv.size():
				idx.append(base + i)
		else:
			for i in si:
				idx.append(base + i)
	if v.is_empty():
		return null
	var arr := []
	arr.resize(Mesh.ARRAY_MAX)
	arr[Mesh.ARRAY_VERTEX] = v
	arr[Mesh.ARRAY_NORMAL] = nrm
	arr[Mesh.ARRAY_COLOR] = col
	arr[Mesh.ARRAY_BONES] = bones
	arr[Mesh.ARRAY_WEIGHTS] = weights
	arr[Mesh.ARRAY_INDEX] = idx
	var m := ArrayMesh.new()
	m.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)
	return m
