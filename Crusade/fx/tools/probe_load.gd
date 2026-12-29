extends SceneTree
## Dev probe: load resources with the real renderer and report failures.
func _process(_d: float) -> bool:
	for p in OS.get_cmdline_user_args():
		var r := load(p)
		print("LOAD %s -> %s" % [p, r])
	return true
