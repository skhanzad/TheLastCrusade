extends RefCounted
## Builds the terrain material's Texture2DArrays (albedo, normal, roughness) from the
## generated ground set (assets/generated/ground/manifest.json) with fallbacks to the
## staged library textures in assets/ground. Layers are converted to one size with
## mipmaps, colour-graded (saturation/brightness), VRAM-compressed (BC1 / BC5) and cached
## in user://world_cache so later loads take a few ms.

const SIZE := 1024
const GEN_DIR := "res://assets/generated/ground/"
const LIB_DIR := "res://assets/ground/"
const CACHE_DIRS := ["res://world/cache/", "user://world_cache/"]   ## shipped cache first
const VERSION := 3

## Layer order is the contract with terrain.gdshader (L_* constants there).
## [name, generated key, library fallback, shader tint, tiling metres, roughness, saturation, brightness]
const LAYERS := [
	["grass", "GreenMeadow", "Grass", Color(0.92, 0.95, 0.8), 4.0, 0.92, 0.72, 0.95],
	["dry", "DryGrass", "Scrub", Color(0.95, 0.9, 0.8), 6.0, 0.95, 0.62, 0.95],
	["soil", "OliveSoil", "Track", Color(0.92, 0.88, 0.85), 5.0, 0.93, 0.62, 0.92],
	["sand", "DesertSand", "Sand", Color(1, 1, 1), 7.0, 0.9, 0.85, 1.0],
	["cliff", "", "Cliff", Color(1.0, 0.98, 0.95), 9.0, 0.85, 0.45, 1.06],
	["scree", "RockyScree", "Gravel", Color(1.0, 0.97, 0.92), 4.0, 0.88, 0.9, 1.0],
	["road", "", "Track", Color(0.95, 0.9, 0.82), 5.0, 0.95, 0.62, 1.0],
	["farm", "Farmland", "Track", Color(1.0, 0.95, 0.9), 6.0, 0.96, 0.8, 1.0],
	["mud", "Mud", "Track", Color(1, 1, 1), 4.0, 0.55, 0.85, 1.0],
	["pebbles", "RiverPebbles", "Gravel", Color(1, 1, 1), 3.0, 0.7, 0.8, 1.0],
	["cracked", "CrackedEarth", "Sand", Color(1, 0.97, 0.93), 4.0, 0.9, 0.8, 1.0],
	["scrub", "", "Scrub", Color(0.9, 0.84, 0.74), 4.5, 0.95, 0.75, 0.95],
	["cobble", "CobbleRoad", "Gravel", Color(1, 1, 1), 3.0, 0.8, 0.8, 1.0],
]

var albedo: Texture2DArray
var normal: Texture2DArray
var rough: Texture2DArray
var scales := PackedFloat32Array()
var tints := PackedVector3Array()
var macro: ImageTexture
var notes := []


func build(seed: int) -> void:
	var t0 := Time.get_ticks_msec()
	var manifest := _read_manifest()
	for L in LAYERS:
		var key: String = L[1]
		var entry: Dictionary = manifest.get(key, {}) if key != "" else {}
		var scale: float = L[4]
		if not entry.is_empty():
			scale = float(entry.get("scale_m", scale)) * 1.25
		scales.append(scale)
		var c: Color = L[3]
		tints.append(Vector3(c.r, c.g, c.b))
	macro = _macro_noise(seed)
	var ck := str(hash([VERSION, SIZE, LAYERS, manifest]))
	if _load_cache(ck):
		notes.append("ground arrays from cache %d ms" % (Time.get_ticks_msec() - t0))
		return
	var alb: Array[Image] = []
	var nrm: Array[Image] = []
	var rgh: Array[Image] = []
	for L in LAYERS:
		var key: String = L[1]
		var entry: Dictionary = manifest.get(key, {}) if key != "" else {}
		var a: Image = null
		var nm: Image = null
		var r: Image = null
		if not entry.is_empty():
			a = _load(GEN_DIR + String(entry.get("albedo", "")))
			nm = _load(GEN_DIR + String(entry.get("normal", "")))
			r = _load(GEN_DIR + String(entry.get("rough", "")))
		if a == null:
			a = _load(LIB_DIR + String(L[2]) + ".png")
			nm = null
			r = null
			notes.append("%s<-lib:%s" % [L[0], L[2]])
		else:
			notes.append("%s<-gen:%s" % [L[0], key])
		if a == null:
			a = Image.create_empty(SIZE, SIZE, false, Image.FORMAT_RGBA8)
			a.fill(Color(0.5, 0.45, 0.35))
		_fit(a, Image.FORMAT_RGBA8)
		a.adjust_bcs(float(L[7]), 1.0, float(L[6]))
		if nm == null:
			nm = _derive_normal(a)
		_fit(nm, Image.FORMAT_RGBA8)
		if r == null:
			r = Image.create_empty(SIZE, SIZE, false, Image.FORMAT_L8)
			r.fill(Color(L[5], L[5], L[5]))
		_fit(r, Image.FORMAT_L8)
		a.generate_mipmaps()
		nm.generate_mipmaps()
		r.generate_mipmaps()
		a.compress(Image.COMPRESS_S3TC, Image.COMPRESS_SOURCE_SRGB)
		nm.compress(Image.COMPRESS_S3TC, Image.COMPRESS_SOURCE_NORMAL)
		alb.append(a)
		nrm.append(nm)
		rgh.append(r)
	albedo = Texture2DArray.new()
	albedo.create_from_images(alb)
	normal = Texture2DArray.new()
	normal.create_from_images(nrm)
	rough = Texture2DArray.new()
	rough.create_from_images(rgh)
	_save_cache(ck)
	notes.append("ground arrays built %d ms" % (Time.get_ticks_msec() - t0))


func _load_cache(key: String) -> bool:
	for dir in CACHE_DIRS:
		var kp: String = dir + "ground.key"
		if not FileAccess.file_exists(kp) or FileAccess.get_file_as_string(kp) != key:
			continue
		var a = ResourceLoader.load(dir + "ground_albedo.res", "", ResourceLoader.CACHE_MODE_IGNORE)
		var n = ResourceLoader.load(dir + "ground_normal.res", "", ResourceLoader.CACHE_MODE_IGNORE)
		var r = ResourceLoader.load(dir + "ground_rough.res", "", ResourceLoader.CACHE_MODE_IGNORE)
		if a is Texture2DArray and n is Texture2DArray and r is Texture2DArray and a.get_layers() == LAYERS.size():
			albedo = a
			normal = n
			rough = r
			return true
	return false


func _save_cache(key: String) -> void:
	## Development runs write into the project (shipped with the game); exported builds
	## (read-only res://) fall back to user://.
	for dir in CACHE_DIRS:
		DirAccess.make_dir_recursive_absolute(dir)
		var ok := ResourceSaver.save(albedo, dir + "ground_albedo.res") == OK
		ok = ok and ResourceSaver.save(normal, dir + "ground_normal.res") == OK
		ok = ok and ResourceSaver.save(rough, dir + "ground_rough.res") == OK
		if ok:
			var f := FileAccess.open(dir + "ground.key", FileAccess.WRITE)
			if f:
				f.store_string(key)
				return


func _read_manifest() -> Dictionary:
	var p := GEN_DIR + "manifest.json"
	if not FileAccess.file_exists(p):
		return {}
	var d = JSON.parse_string(FileAccess.get_file_as_string(p))
	return d if d is Dictionary else {}


func _load(path: String) -> Image:
	if path.ends_with("/") or not ResourceLoader.exists(path):
		return null
	var tex := load(path) as Texture2D
	if tex == null:
		return null
	var img := tex.get_image()
	if img == null:
		return null
	img = img.duplicate() as Image
	if img.is_compressed():
		img.decompress()
	return img


static func _fit(img: Image, fmt: int) -> void:
	if img.is_compressed():
		img.decompress()
	img.clear_mipmaps()
	if img.get_format() != fmt:
		img.convert(fmt)
	if img.get_width() != SIZE or img.get_height() != SIZE:
		img.resize(SIZE, SIZE, Image.INTERPOLATE_CUBIC)


static func _derive_normal(albedo_img: Image) -> Image:
	var bump := albedo_img.duplicate() as Image
	bump.clear_mipmaps()
	bump.convert(Image.FORMAT_RGBA8)
	bump.bump_map_to_normal_map(6.0)
	return bump


static func _macro_noise(seed: int) -> ImageTexture:
	## RGBA seamless noise for large-scale colour/layer breakup.
	var sz := 256
	var chans: Array[Image] = []
	for k in 4:
		var nz := FastNoiseLite.new()
		nz.seed = seed + 900 + k * 13
		nz.frequency = [0.012, 0.025, 0.05, 0.09][k]
		nz.fractal_octaves = [4, 4, 3, 3][k]
		var im := nz.get_seamless_image(sz, sz, false, false, 0.2, true)
		im.convert(Image.FORMAT_L8)
		chans.append(im)
	var out := Image.create_empty(sz, sz, false, Image.FORMAT_RGBA8)
	var r := chans[0].get_data()
	var g := chans[1].get_data()
	var b := chans[2].get_data()
	var a := chans[3].get_data()
	var data := PackedByteArray()
	data.resize(sz * sz * 4)
	for i in sz * sz:
		data[i * 4] = r[i]
		data[i * 4 + 1] = g[i]
		data[i * 4 + 2] = b[i]
		data[i * 4 + 3] = a[i]
	out.set_data(sz, sz, false, Image.FORMAT_RGBA8, data)
	out.generate_mipmaps()
	return ImageTexture.create_from_image(out)
