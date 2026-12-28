extends SceneTree
## Load GLB scenes and print AnimationPlayer clips. Args after --: res paths (or a directory).
func _init() -> void:
	var paths: Array = []
	for a in OS.get_cmdline_user_args():
		if a.ends_with(".glb"):
			paths.append(a)
		elif DirAccess.dir_exists_absolute(a):
			for f in DirAccess.get_files_at(a):
				if f.ends_with(".glb"):
					paths.append(a.path_join(f))
	for p in paths:
		var ps = load(p)
		if ps == null:
			print("CHECK ", p, " LOAD_FAILED")
			continue
		var root = ps.instantiate()
		var ap: AnimationPlayer = _find(root, "AnimationPlayer")
		var sk: Skeleton3D = _find(root, "Skeleton3D")
		var tris := 0
		var meshes := 0
		for mi in _all(root, "MeshInstance3D"):
			meshes += 1
			var m: Mesh = mi.mesh
			for s in m.get_surface_count():
				var arr = m.surface_get_arrays(s)
				var idx = arr[Mesh.ARRAY_INDEX]
				tris += (idx.size() / 3) if idx != null else 0
		var line := "CHECK %s bones=%d meshes=%d tris=%d" % [p.get_file(), sk.get_bone_count() if sk else -1, meshes, tris]
		if ap:
			var names := ap.get_animation_list()
			line += " anims=%d" % names.size()
			for n in names:
				var an: Animation = ap.get_animation(n)
				line += " | %s %.3f loop=%d tracks=%d" % [n, an.length, an.loop_mode, an.get_track_count()]
		else:
			line += " NO_ANIMATIONPLAYER"
		print(line)
		root.free()
	quit()

func _find(n: Node, cls: String) -> Node:
	if n.get_class() == cls:
		return n
	for c in n.get_children():
		var r = _find(c, cls)
		if r:
			return r
	return null

func _all(n: Node, cls: String, out: Array = []) -> Array:
	if n.get_class() == cls:
		out.append(n)
	for c in n.get_children():
		_all(c, cls, out)
	return out
