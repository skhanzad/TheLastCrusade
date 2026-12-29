extends SceneTree
## Dev probe: cost of reading chunk mesh arrays back from the GPU (fx/frac.gd planning).
## tools/godot.sh -s res://fx/tools/probe_readback.gd -- RoyalKeep_frac
var _f := 0


func _process(_d: float) -> bool:
	_f += 1
	if _f < 5:
		return false
	var nm: String = OS.get_cmdline_user_args()[0] if OS.get_cmdline_user_args().size() > 0 else "RoyalKeep_frac"
	var t0 := Time.get_ticks_usec()
	var n: Node3D = (load("res://assets/buildings/%s.glb" % nm) as PackedScene).instantiate()
	root.add_child(n)
	var t1 := Time.get_ticks_usec()
	var worst := 0
	var cnt := 0
	for c in n.get_children():
		if c is MeshInstance3D:
			var m := (c as MeshInstance3D).mesh
			for si in m.get_surface_count():
				var ts := Time.get_ticks_usec()
				var arr := m.surface_get_arrays(si)
				worst = maxi(worst, Time.get_ticks_usec() - ts)
				cnt += 1
				if arr.is_empty():
					print("empty")
	var t2 := Time.get_ticks_usec()
	print("READBACK load+inst %.1f ms, %d surfaces %.1f ms (worst %.2f ms)" % [(t1 - t0) / 1000.0, cnt, (t2 - t1) / 1000.0, worst / 1000.0])
	return true
