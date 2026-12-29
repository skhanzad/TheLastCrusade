extends SceneTree
## Dev tool: prints node transforms and mesh AABBs of model files.
## tools/godot.sh --headless -s res://cinema/tools/dump_model.gd -- res://assets/props/SultanateGate.glb ...
func _init() -> void:
	var args := OS.get_cmdline_user_args()
	for path in args:
		var ps: PackedScene = load(path)
		if ps == null:
			print("DUMP cannot load ", path)
			continue
		var root := ps.instantiate()
		print("DUMP ==== ", path)
		_walk(root, Transform3D.IDENTITY, 0)
		root.free()
	quit()


func _walk(n: Node, parent: Transform3D, depth: int) -> void:
	var t := parent
	if n is Node3D:
		t = parent * (n as Node3D).transform
	var info := ""
	if n is MeshInstance3D and (n as MeshInstance3D).mesh:
		var a: AABB = t * (n as MeshInstance3D).mesh.get_aabb()
		info = " aabb pos=%s end=%s" % [a.position.snapped(Vector3.ONE * 0.01), a.end.snapped(Vector3.ONE * 0.01)]
	print("DUMP %s%s [%s] origin=%s%s" % ["  ".repeat(depth), n.name, n.get_class(), t.origin.snapped(Vector3.ONE * 0.01), info])
	for c in n.get_children():
		_walk(c, t, depth + 1)
