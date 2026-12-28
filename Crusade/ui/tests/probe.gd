extends SceneTree
## Dev probe: glyph coverage. Run: tools/godot.sh --headless -s res://ui/tests/probe.gd

func _initialize() -> void:
	var ff := FontFile.new()
	ff.data = FileAccess.get_file_as_bytes("res://ui/fonts/NotoSansSymbols.ttf")
	var f2: FontFile = load("res://ui/fonts/NotoSansSymbols2.ttf")
	for g in ["⚔", "⚒", "⚑", "⛨", "⁘", "⌂", "☠", "⚐", "♜", "⛭", "⏸", "▶", "⏩", "✠", "☪", "⛺", "⚙", "⌖", "✦", "❖", "⛊", "⚜", "☩", "♟", "⏱", "⌛", "⚖", "➶", "»", "⊕", "⛉", "⛯"]:
		print(g, " U+%04X" % g.unicode_at(0), " sym1=", ff.has_char(g.unicode_at(0)), " sym2=", f2.has_char(g.unicode_at(0)))
	quit(0)
