extends SceneTree
## Dev probe: node tree of a scene (names, mesh surfaces, aabb).
func _init() -> void:
	for p in OS.get_cmdline_user_args():
		var n: Node = (load(p) as PackedScene).instantiate()
		print("== ", p)
		_dump(n, 1)
		n.free()
	quit()


func _dump(n: Node, d: int) -> void:
	var s := "  ".repeat(d) + n.name + " (" + n.get_class() + ")"
	if n is MeshInstance3D:
		var m := (n as MeshInstance3D).mesh
		s += " surf=%d aabb=%s" % [m.get_surface_count(), m.get_aabb()]
	print(s)
	for c in n.get_children():
		_dump(c, d + 1)
