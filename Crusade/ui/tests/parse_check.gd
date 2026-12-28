extends SceneTree
## Loads every script under res://ui so parse errors surface in one run.
## tools/godot.sh --headless -s res://ui/tests/parse_check.gd

func _initialize() -> void:
	var bad := 0
	for p in _scan("res://ui"):
		var s: Script = load(p)
		if s == null or not s.can_instantiate():
			print("PARSE_FAIL ", p)
			bad += 1
	print("PARSE_CHECK done, failures=", bad)
	quit(0)


func _scan(dir: String) -> Array:
	var out := []
	var d := DirAccess.open(dir)
	if d == null:
		return out
	for f in d.get_files():
		if f.ends_with(".gd") and not f.begins_with("parse_check"):
			out.append(dir + "/" + f)
	for sub in d.get_directories():
		out.append_array(_scan(dir + "/" + sub))
	return out
