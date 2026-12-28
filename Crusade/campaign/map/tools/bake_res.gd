extends SceneTree
## Converts the raw arrays written by build_campaign_data.py into shipped Godot resources
## under res://assets/campaign/ (compressed Images + geo.json).
##   tools/godot.sh --headless --script res://campaign/map/tools/bake_res.gd -- <raw dir>

const OUT := "res://assets/campaign/"


func _init() -> void:
	var args := OS.get_cmdline_user_args()
	if args.is_empty():
		push_error("usage: -- <raw dir>")
		quit(1)
		return
	var dir: String = args[0]
	var meta: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(dir.path_join("geo.json")))
	var w := int(meta.w)
	var h := int(meta.h)
	var cw := int(meta.cw)
	var ch := int(meta.ch)
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(OUT))
	_save(_img(dir, "height.f32", w, h, Image.FORMAT_RF, Image.FORMAT_RH), "height.res")
	_save(_img(dir, "water.f32", w, h, Image.FORMAT_RGF, Image.FORMAT_RGH), "water.res")
	_save(_img(dir, "class.u8", w, h, Image.FORMAT_R8, -1), "class.res")
	_save(_img(dir, "climate.u8", w, h, Image.FORMAT_RGBA8, -1), "climate.res")
	_save(_img(dir, "cover.u8", w, h, Image.FORMAT_RGBA8, -1), "cover.res")
	_save(_img(dir, "travel.u8", cw, ch, Image.FORMAT_R8, -1), "travel.res")
	_save(_img(dir, "reach.u8", cw, ch, Image.FORMAT_R8, -1), "reach.res")
	_save(_img(dir, "anchor.f32", cw, ch, Image.FORMAT_RGF, -1), "anchor.res")
	# flora: one RGBAF texel per instance (x, y, species + seed, scale), 2048 per row
	var fb := FileAccess.get_file_as_bytes(dir.path_join("flora.f32"))
	var n := fb.size() / 16
	var rows := int(ceil(n / 2048.0))
	fb.resize(rows * 2048 * 16)
	var fl := Image.create_from_data(2048, rows, false, Image.FORMAT_RGBAF, fb)
	_save(fl, "flora.res")
	meta["flora_count"] = n
	# the world beyond the window (backdrop, 2 km): heights + cover, rect in beyond.json
	if FileAccess.file_exists(dir.path_join("beyond.json")):
		var bm: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(dir.path_join("beyond.json")))
		_save(_img(dir, "beyond.f32", int(bm.w), int(bm.h), Image.FORMAT_RF, Image.FORMAT_RH), "beyond.res")
		_save(_img(dir, "beyond_cov.u8", int(bm.w), int(bm.h), Image.FORMAT_RGBA8, -1), "beyond_cov.res")
		var bf := FileAccess.open(OUT + "beyond.json", FileAccess.WRITE)
		bf.store_string(JSON.stringify(bm))
		bf.close()
	var f := FileAccess.open(OUT + "geo.json", FileAccess.WRITE)
	f.store_string(JSON.stringify(meta))
	f.close()
	print("BAKE_RES done flora=%d" % n)
	quit(0)


func _img(dir: String, file: String, w: int, h: int, fmt: int, conv: int) -> Image:
	var b := FileAccess.get_file_as_bytes(dir.path_join(file))
	var img := Image.create_from_data(w, h, false, fmt, b)
	if conv >= 0:
		img.convert(conv)
	return img


func _save(img: Image, file: String) -> void:
	var err := ResourceSaver.save(img, OUT + file, ResourceSaver.FLAG_COMPRESS)
	print("saved %s %dx%d err=%d" % [file, img.get_width(), img.get_height(), err])
