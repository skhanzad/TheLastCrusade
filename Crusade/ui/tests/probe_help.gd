extends SceneTree
## Dev probe: render the help overlay alone and dump its layout.

func _initialize() -> void:
	var Style = load("res://ui/style.gd")
	var root := Control.new()
	root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	root.theme = Style.theme()
	get_root().add_child(root)
	var H = load("res://ui/hud/help.gd")
	var h: Control = H.new()
	root.add_child(h)
	h.size = Vector2(1240, 760)
	h.position = Vector2(340, 160)
	await process_frame
	await process_frame
	print("help size ", h.size, " min ", h.get_combined_minimum_size())
	_dump(h, 0)
	await RenderingServer.frame_post_draw
	get_root().get_texture().get_image().save_png("D:/myGame/TheLastCrusade/Crusade/tools/out/ui/probe_help.png")
	quit(0)


func _dump(n: Node, d: int) -> void:
	if n is Control and d < 4:
		var c := n as Control
		print("  ".repeat(d), n.get_class(), " pos=", c.position, " size=", c.size, " min=", c.get_combined_minimum_size(), " vis=", c.visible)
	for ch in n.get_children():
		_dump(ch, d + 1)
