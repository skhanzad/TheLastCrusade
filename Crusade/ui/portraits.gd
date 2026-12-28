extends Node
## Portrait and thumbnail renderer. Each unit body model (Game.crowd.make_skinned) is
## rendered once into a texture in an isolated SubViewport (own World3D, studio lights);
## siege engines and buildings get 3/4 thumbnails. Results are cached for the session
## (static) and announced with `ready(key)`. GLBs are loaded on a thread first so the
## battle never hitches. Headless: nothing is rendered, getters return null.

signal portrait_ready(key: StringName)

const SIZE_UNIT := Vector2i(160, 176)
const SIZE_THUMB := Vector2i(160, 160)

static var _cache := {}         ## key -> Texture2D
var _queue: Array = []          ## [{key, kind, path, ...}]
var _busy := false
var _headless := false


func _ready() -> void:
	_headless = DisplayServer.get_name() == "headless"


## Portrait for a unit type (Defs.UNITS key): the body model's head and shoulders, or the
## engine prop for siege units. null until rendered (then `ready` fires).
func unit_tex(unit: StringName) -> Texture2D:
	var d := Defs.unit(unit)
	if d.is_empty():
		return null
	if d.has("prop"):
		return _request(StringName("prop:" + String(d.prop)), &"prop", Defs.prop_path(d.prop))
	var model: StringName = d.get("model", &"Spearman")
	var t := _request(StringName("model:" + String(model)), &"model", Defs.model_path(model))
	return t


func model_tex(model: StringName) -> Texture2D:
	return _request(StringName("model:" + String(model)), &"model", Defs.model_path(model))


func building_tex(type: StringName) -> Texture2D:
	var p := Defs.building_path(type)
	if p == "":
		var parts: Array = Defs.building(type).get("parts", [])
		if parts.is_empty():
			return null
		return _request(StringName("bld:" + String(type)), &"parts", "", type)
	return _request(StringName("bld:" + String(type)), &"building", p, type)


func _request(key: StringName, kind: StringName, path: String, type: StringName = &"") -> Texture2D:
	if _cache.has(key):
		return _cache[key]
	if _headless:
		return null
	for j in _queue:
		if j.key == key:
			return null
	if path != "" and not ResourceLoader.exists(path):
		_cache[key] = null
		return null
	if path != "":
		ResourceLoader.load_threaded_request(path, "PackedScene")
	# multi-part buildings: load every part on a thread too. A blocking load() on the main
	# thread can deadlock against a threaded load of the same prop elsewhere (campaign map).
	var deps := PackedStringArray()
	if kind == &"parts":
		for part in Defs.building(type).get("parts", []):
			var pp := Defs.prop_path(part[0])
			if ResourceLoader.exists(pp) and not deps.has(pp):
				deps.append(pp)
				ResourceLoader.load_threaded_request(pp, "PackedScene")
	_queue.append({"key": key, "kind": kind, "path": path, "type": type, "deps": deps})
	return null


func _process(_delta: float) -> void:
	if _busy or _queue.is_empty():
		return
	# take the first job whose resource has finished loading
	for i in _queue.size():
		var j: Dictionary = _queue[i]
		var ready_ := true
		for dp: String in j.get("deps", PackedStringArray()):
			if ResourceLoader.load_threaded_get_status(dp) == ResourceLoader.THREAD_LOAD_IN_PROGRESS:
				ready_ = false
				break
		if ready_ and j.path != "":
			var st := ResourceLoader.load_threaded_get_status(j.path)
			if st == ResourceLoader.THREAD_LOAD_IN_PROGRESS:
				ready_ = false
			elif st == ResourceLoader.THREAD_LOAD_FAILED or st == ResourceLoader.THREAD_LOAD_INVALID_RESOURCE:
				if not ResourceLoader.exists(j.path):
					_cache[j.key] = null
					_queue.remove_at(i)
					return
		if ready_:
			_queue.remove_at(i)
			_render(j)
			return


func _render(j: Dictionary) -> void:
	_busy = true
	var unit: bool = j.kind == &"model"
	var vp := SubViewport.new()
	vp.size = SIZE_UNIT if unit else SIZE_THUMB
	vp.own_world_3d = true
	vp.transparent_bg = true
	vp.msaa_3d = Viewport.MSAA_4X
	vp.render_target_update_mode = SubViewport.UPDATE_DISABLED
	vp.positional_shadow_atlas_size = 0
	add_child(vp)
	var env := Environment.new()
	env.background_mode = Environment.BG_CLEAR_COLOR
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.55, 0.50, 0.46)
	env.ambient_light_energy = 0.55
	env.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	env.tonemap_exposure = 1.05
	var we := WorldEnvironment.new()
	we.environment = env
	vp.add_child(we)
	var key := DirectionalLight3D.new()
	key.light_color = Color(1.0, 0.90, 0.76)
	key.light_energy = 1.9
	key.rotation_degrees = Vector3(-28, 38, 0)
	vp.add_child(key)
	var rim := DirectionalLight3D.new()
	rim.light_color = Color(0.70, 0.80, 1.0)
	rim.light_energy = 1.3
	rim.rotation_degrees = Vector3(-15, 200, 0)
	vp.add_child(rim)
	var node: Node3D = _instance(j)
	if node == null:
		_cache[j.key] = null
		vp.queue_free()
		_busy = false
		return
	vp.add_child(node)
	_pose(node)
	var cam := Camera3D.new()
	vp.add_child(cam)
	var aabb := _aabb(node)
	if unit:
		var h := aabb.end.y if aabb.size.y > 0.5 else 1.8
		var target := Vector3(0, h * 0.85, 0)
		cam.fov = 30.0
		cam.position = target + Vector3(0.42, 0.06, 1.25)
		cam.look_at(target, Vector3.UP)
	else:
		var c := aabb.get_center()
		var r := maxf(aabb.size.length() * 0.5, 1.0)
		cam.fov = 32.0
		var dir := Vector3(0.75, 0.55, 1.0).normalized()
		cam.position = c + dir * r / sin(deg_to_rad(cam.fov * 0.5)) * 0.92
		cam.far = r * 12.0
		cam.look_at(c, Vector3.UP)
	cam.current = true
	vp.render_target_update_mode = SubViewport.UPDATE_ONCE
	await RenderingServer.frame_post_draw
	await RenderingServer.frame_post_draw
	if not is_inside_tree():
		return
	var img := vp.get_texture().get_image()
	if img and not img.is_empty():
		img.generate_mipmaps()
		_cache[j.key] = ImageTexture.create_from_image(img)
	else:
		_cache[j.key] = null
	vp.queue_free()
	_busy = false
	portrait_ready.emit(j.key)


func _instance(j: Dictionary) -> Node3D:
	match j.kind:
		&"model":
			var model := StringName(String(j.key).substr(6))
			if Game.crowd and is_instance_valid(Game.crowd):
				return Game.crowd.make_skinned(model)
			var ps: PackedScene = ResourceLoader.load_threaded_get(j.path)
			return ps.instantiate() if ps else null
		&"parts":
			var root := Node3D.new()
			for part in Defs.building(j.type).get("parts", []):
				var pp := Defs.prop_path(part[0])
				if ResourceLoader.exists(pp):
					var ps: PackedScene = null
					if ResourceLoader.load_threaded_get_status(pp) == ResourceLoader.THREAD_LOAD_LOADED:
						ps = ResourceLoader.load_threaded_get(pp)
					else:
						ps = load(pp)   # already cached by an earlier thumbnail: no wait
					if ps == null:
						continue
					var n: Node3D = ps.instantiate()
					n.position = part[1]
					n.rotation.y = part[2]
					root.add_child(n)
			return root
		_:
			var ps: PackedScene = ResourceLoader.load_threaded_get(j.path)
			return ps.instantiate() if ps else null


func _pose(n: Node) -> void:
	## Idle frame when the model has clips; bind pose otherwise.
	var ap := _find(n, "AnimationPlayer") as AnimationPlayer
	if ap:
		for clip in [&"Idle", &"idle"]:
			if ap.has_animation(clip):
				ap.play(clip)
				ap.seek(0.4, true)
				ap.pause()
				return
		ap.stop()


func _find(n: Node, cls: String) -> Node:
	if n.is_class(cls):
		return n
	for c in n.get_children():
		var f := _find(c, cls)
		if f:
			return f
	return null


func _aabb(n: Node) -> AABB:
	var out := AABB()
	var first := true
	var list: Array[VisualInstance3D] = []
	_visuals(n, list)
	for vi in list:
		var a := vi.global_transform * vi.get_aabb()
		if first:
			out = a
			first = false
		else:
			out = out.merge(a)
	return out


func _visuals(n: Node, acc: Array[VisualInstance3D]) -> void:
	if n is GeometryInstance3D:
		acc.append(n as VisualInstance3D)
	for c in n.get_children():
		_visuals(c, acc)
