extends SceneTree
## Bakes the building/prop GLBs used on the campaign map into single-surface, vertex-coloured,
## LOD'd meshes (res://assets/campaign/meshes/<Name>.res): albedo textures are sampled per vertex,
## heavy meshes are reduced to their first LOD under MAX_TRIS. One draw call per mesh type.
##   tools/godot.sh --headless --script res://campaign/map/tools/bake_meshes.gd

const OUT := "res://assets/campaign/meshes/"
const MAX_TRIS := 16000
const SOURCES := {
	"LevantHouse_A": "res://assets/generated/props/LevantHouse_A.glb",
	"LevantHouse_B": "res://assets/generated/props/LevantHouse_B.glb",
	"MudBrickHouse": "res://assets/generated/props/MudBrickHouse.glb",
	"MarketStall": "res://assets/generated/props/MarketStall.glb",
	"VillageWell": "res://assets/generated/props/VillageWell.glb",
	"Watermill": "res://assets/generated/props/Watermill.glb",
	"Haystack": "res://assets/generated/props/Haystack.glb",
	"CrusaderPavilion": "res://assets/generated/props/CrusaderPavilion.glb",
	"AyyubidTent": "res://assets/generated/props/AyyubidTent.glb",
	"KingdomWall": "res://assets/props/KingdomWall.glb",
	"KingdomTower": "res://assets/props/KingdomTower.glb",
	"KingdomGate": "res://assets/props/KingdomGate.glb",
	"SultanateWall": "res://assets/props/SultanateWall.glb",
	"SultanateTower": "res://assets/props/SultanateTower.glb",
	"SultanateGate": "res://assets/props/SultanateGate.glb",
	"Trebuchet": "res://assets/props/Trebuchet.glb",
	"Mangonel": "res://assets/props/Mangonel.glb",
	"SiegeTower": "res://assets/props/SiegeTower.glb",
	"Cathedral": "res://assets/buildings/Cathedral.glb",
	"RoyalKeep": "res://assets/buildings/RoyalKeep.glb",
	"BaronsTower": "res://assets/buildings/BaronsTower.glb",
	"Monastery": "res://assets/buildings/Monastery.glb",
	"DucalManor": "res://assets/buildings/DucalManor.glb",
	"ChapterHouse": "res://assets/buildings/ChapterHouse.glb",
	"MosqueCourt": "res://assets/buildings/MosqueCourt.glb",
	"EmirsFort": "res://assets/buildings/EmirsFort.glb",
	"GovernorsDiwan": "res://assets/buildings/GovernorsDiwan.glb",
	"SignalTower": "res://assets/buildings/SignalTower.glb",
	"FountainHouse": "res://assets/buildings/FountainHouse.glb",
	"HarvestFarm": "res://assets/buildings/HarvestFarm.glb",
	"WaterwheelFarm": "res://assets/buildings/WaterwheelFarm.glb",
}

var _imgs := {}


func _init() -> void:
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(OUT))
	var only := OS.get_cmdline_user_args()
	for nm in SOURCES:
		if not only.is_empty() and not (nm in only):
			continue
		var t0 := Time.get_ticks_msec()
		var m := _bake(SOURCES[nm])
		if m == null:
			print("FAIL ", nm)
			continue
		var err := ResourceSaver.save(m, OUT + nm + ".res", ResourceSaver.FLAG_COMPRESS)
		print("baked %s tris=%d lods=%d aabb=%s err=%d %d ms" % [nm, _tris(m), m.surface_get_array_len(0), str(m.get_aabb().size), err, Time.get_ticks_msec() - t0])
	quit(0)


func _tris(m: ArrayMesh) -> int:
	return m.surface_get_array_index_len(0) / 3


func _bake(path: String) -> ArrayMesh:
	var ps := load(path) as PackedScene
	if ps == null:
		return null
	var root := ps.instantiate()
	var pos := PackedVector3Array()
	var nrm := PackedVector3Array()
	var col := PackedColorArray()
	var idx := PackedInt32Array()
	for node in root.find_children("*", "MeshInstance3D", true, false):
		var mi := node as MeshInstance3D
		if mi.mesh == null:
			continue
		var xf := _gx(mi)
		var nb := xf.basis.inverse().transposed()
		for s in mi.mesh.get_surface_count():
			var arr := mi.mesh.surface_get_arrays(s)
			var v: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
			var n: PackedVector3Array = arr[Mesh.ARRAY_NORMAL] if arr[Mesh.ARRAY_NORMAL] != null else PackedVector3Array()
			var uv: PackedVector2Array = arr[Mesh.ARRAY_TEX_UV] if arr[Mesh.ARRAY_TEX_UV] != null else PackedVector2Array()
			var vc: PackedColorArray = arr[Mesh.ARRAY_COLOR] if arr[Mesh.ARRAY_COLOR] != null else PackedColorArray()
			var ix: PackedInt32Array = arr[Mesh.ARRAY_INDEX] if arr[Mesh.ARRAY_INDEX] != null else PackedInt32Array()
			var mat := mi.get_active_material(s)
			var base := Color.WHITE
			var img: Image = null
			if mat is BaseMaterial3D:
				var bm := mat as BaseMaterial3D
				base = bm.albedo_color
				if bm.albedo_texture:
					img = _image(bm.albedo_texture)
			var off := pos.size()
			for i in v.size():
				pos.append(xf * v[i])
				nrm.append((nb * (n[i] if i < n.size() else Vector3.UP)).normalized())
				var c := base
				if img and i < uv.size():
					var u := uv[i]
					var px := Vector2i(posmod(int(u.x * img.get_width()), img.get_width()), posmod(int(u.y * img.get_height()), img.get_height()))
					c = c * img.get_pixelv(px)
				if i < vc.size():
					c = c * vc[i]
				col.append(c)
			if ix.is_empty():
				for i in v.size():
					idx.append(off + i)
			else:
				for i in ix:
					idx.append(off + i)
	root.free()
	if pos.is_empty():
		return null
	# ground the model, fake AO towards the base
	var ab := AABB(pos[0], Vector3.ZERO)
	for p in pos:
		ab = ab.expand(p)
	for i in pos.size():
		var t := clampf((pos[i].y - ab.position.y) / maxf(ab.size.y, 0.01), 0.0, 1.0)
		var c := col[i]
		var k := lerpf(0.62, 1.0, smoothstep(0.0, 0.35, t))
		col[i] = Color(c.r * k, c.g * k, c.b * k, 1.0)
	var arr := []
	arr.resize(Mesh.ARRAY_MAX)
	arr[Mesh.ARRAY_VERTEX] = pos
	arr[Mesh.ARRAY_NORMAL] = nrm
	arr[Mesh.ARRAY_COLOR] = col
	arr[Mesh.ARRAY_INDEX] = idx
	var im := ImporterMesh.new()
	im.add_surface(Mesh.PRIMITIVE_TRIANGLES, arr)
	im.generate_lods(25.0, 60.0, [])
	if idx.size() / 3 > MAX_TRIS:
		var best := idx
		for l in im.get_surface_lod_count(0):
			var li := im.get_surface_lod_indices(0, l)
			if li.size() / 3 < MAX_TRIS / 3 and best != idx:
				break
			best = li
			if li.size() / 3 <= MAX_TRIS:
				break
		# keep only the vertices the chosen LOD uses
		var remap := {}
		var np := PackedVector3Array()
		var nn := PackedVector3Array()
		var nc := PackedColorArray()
		var ni := PackedInt32Array()
		for i in best:
			if not remap.has(i):
				remap[i] = np.size()
				np.append(pos[i])
				nn.append(nrm[i])
				nc.append(col[i])
			ni.append(remap[i])
		arr[Mesh.ARRAY_VERTEX] = np
		arr[Mesh.ARRAY_NORMAL] = nn
		arr[Mesh.ARRAY_COLOR] = nc
		arr[Mesh.ARRAY_INDEX] = ni
		im = ImporterMesh.new()
		im.add_surface(Mesh.PRIMITIVE_TRIANGLES, arr)
		im.generate_lods(25.0, 60.0, [])
	return im.get_mesh()


func _image(t: Texture2D) -> Image:
	var k := t.get_rid()
	if _imgs.has(k):
		return _imgs[k]
	var img := t.get_image()
	if img == null:
		return null
	if img.is_compressed():
		img.decompress()
	img.convert(Image.FORMAT_RGBA8)
	if img.get_width() > 256:
		img.resize(256, 256 * img.get_height() / img.get_width(), Image.INTERPOLATE_BILINEAR)
	img.srgb_to_linear()
	img.linear_to_srgb()
	_imgs[k] = img
	return img


func _gx(n: Node3D) -> Transform3D:
	var t := n.transform
	var p := n.get_parent()
	while p is Node3D:
		t = (p as Node3D).transform * t
		p = p.get_parent()
	return t
