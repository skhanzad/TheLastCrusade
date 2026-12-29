extends Node
## Parse check of every cinema script (autoloads present):
##   tools/godot.sh --headless res://cinema/tools/parse_check.tscn

func _ready() -> void:
	var fails := 0
	for p in ["res://cinema/stage.gd", "res://cinema/camera_rig.gd", "res://cinema/overlay.gd", "res://cinema/director.gd",
			"res://cinema/cinema.gd", "res://cinema/shotlists/test.gd", "res://cinema/shotlists/trailer.gd"]:
		if not ResourceLoader.exists(p):
			continue
		var s: GDScript = load(p)
		if s == null or not s.can_instantiate():
			print("PARSE_FAIL ", p)
			fails += 1
		elif p.contains("/shotlists/"):
			var seqs: Dictionary = s.new().sequences()
			print("SHOTLIST %s: %s" % [p, seqs.keys()])
	print("PARSE_CHECK done, failures=%d" % fails)
	get_tree().quit(0)
