extends Node
## Parse-check every script and shader in fx/ (autoloads available). Usage:
##   tools/godot.sh --headless res://fx/tools/parse_check.tscn
func _ready() -> void:
	var bad := 0
	for dir in ["res://fx", "res://fx/test"]:
		for f in DirAccess.get_files_at(dir):
			if f.ends_with(".gd"):
				var s: Script = load(dir + "/" + f)
				if s == null or not s.can_instantiate():
					print("PARSE_FAIL ", f)
					bad += 1
	for f in DirAccess.get_files_at("res://fx/shaders"):
		if f.ends_with(".gdshader"):
			var sh: Shader = load("res://fx/shaders/" + f)
			if sh == null:
				print("SHADER_FAIL ", f)
				bad += 1
	print("PARSE_CHECK done, failures=%d" % bad)
	get_tree().quit(1 if bad else 0)
