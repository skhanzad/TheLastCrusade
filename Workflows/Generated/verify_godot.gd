extends SceneTree
## Headless check that every generated asset listed in the manifests loads in Godot.
## tools/godot.sh --headless --script d:/myGame/TheLastCrusade/Workflows/Generated/verify_godot.gd

const ROOT := "res://assets/generated/"


func _init() -> void:
	var bad := 0
	bad += _check_decals()
	bad += _check_ground()
	bad += _check_props()
	bad += _check_ui()
	print("VERIFY done, problems=", bad)
	quit(1 if bad > 0 else 0)


func _manifest(sub: String) -> Dictionary:
	var p := ROOT + sub + "/manifest.json"
	if not FileAccess.file_exists(p):
		print("VERIFY ", sub, ": no manifest")
		return {}
	var d = JSON.parse_string(FileAccess.get_file_as_string(p))
	return d if d is Dictionary else {}


func _tex(path: String) -> Texture2D:
	if not ResourceLoader.exists(path):
		return null
	return load(path) as Texture2D


func _check_decals() -> int:
	var bad := 0
	var m := _manifest("decals")
	for k in m:
		var e: Dictionary = m[k]
		var t := _tex(ROOT + "decals/" + e.file)
		var n := _tex(ROOT + "decals/" + e.normal)
		if t == null or n == null:
			print("VERIFY decal FAIL ", k); bad += 1; continue
		var img := t.get_image()
		print("VERIFY decal ", k, " ", t.get_width(), "x", t.get_height(), " alpha=", img.detect_alpha() != Image.ALPHA_NONE, " kind=", e.kind)
	return bad


func _check_ground() -> int:
	var bad := 0
	var m := _manifest("ground")
	for k in m:
		var e: Dictionary = m[k]
		for key in ["albedo", "normal", "rough"]:
			var t := _tex(ROOT + "ground/" + e[key])
			if t == null:
				print("VERIFY ground FAIL ", k, " ", key); bad += 1
		print("VERIFY ground ", k, " scale_m=", e.scale_m)
	return bad


func _check_props() -> int:
	var bad := 0
	var m := _manifest("props")
	for k in m:
		var e: Dictionary = m[k]
		var p: String = ROOT + "props/" + e.file
		if not ResourceLoader.exists(p):
			print("VERIFY prop FAIL missing ", k); bad += 1; continue
		var ps := load(p) as PackedScene
		if ps == null:
			print("VERIFY prop FAIL load ", k); bad += 1; continue
		var n := ps.instantiate()
		var tris := 0
		var aabb := AABB()
		var first := true
		var mats := 0
		for mi in n.find_children("*", "MeshInstance3D", true, false):
			var mesh: Mesh = mi.mesh
			for s in mesh.get_surface_count():
				var sm = mesh.surface_get_material(s)
				if sm is BaseMaterial3D:
					print("VERIFY   mat ", sm.resource_name, " transp=", sm.transparency, " cull=", sm.cull_mode, " scissor=", sm.alpha_scissor_threshold, " albedo_tex=", sm.albedo_texture != null, " normal_tex=", sm.normal_texture != null)
				var arr := mesh.surface_get_arrays(s)
				var idx = arr[Mesh.ARRAY_INDEX]
				tris += (idx.size() / 3) if idx != null else (arr[Mesh.ARRAY_VERTEX].size() / 3)
				mats += 1
			var b: AABB = mi.transform * mesh.get_aabb()
			aabb = b if first else aabb.merge(b)
			first = false
		print("VERIFY prop ", k, " tris=", tris, " surfaces=", mats, " aabb_pos=", aabb.position, " size=", aabb.size)
		n.free()
	return bad


func _check_ui() -> int:
	var bad := 0
	for f in ["key_art", "loading_1", "loading_2", "loading_3", "crest_crusader", "crest_sultanate",
			"icon_food", "icon_wood", "icon_stone", "icon_gold", "parchment"]:
		var t := _tex(ROOT + "ui/" + f + ".png")
		if t == null:
			print("VERIFY ui missing ", f)
			continue
		print("VERIFY ui ", f, " ", t.get_width(), "x", t.get_height())
	return bad
