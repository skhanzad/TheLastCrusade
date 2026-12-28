extends Node3D
## Building placement for selected workers: a translucent ghost of the real GLB that
## glows green/red with validity (EconomyApi.can_place, placement_reason when offered),
## wheel or , . rotates 15 degrees, walls are dragged (press = start, release = end; or
## click, move, click), Shift keeps placing. On confirm: Faction.spend, economy.place
## (or place_wall), economy.assign_build for the selected workers.

const Style = preload("res://ui/style.gd")

const GHOST_SHADER := """
shader_type spatial;
render_mode unshaded, blend_add, cull_back, depth_draw_never, shadows_disabled, fog_disabled;
uniform vec4 tint : source_color = vec4(0.3, 1.0, 0.4, 1.0);
void fragment() {
	float f = pow(1.0 - clamp(dot(normalize(NORMAL), normalize(VIEW)), 0.0, 1.0), 2.0);
	float scan = 0.5 + 0.5 * sin(VERTEX.y * 0.0 + FRAGCOORD.y * 0.35);
	ALBEDO = tint.rgb * (0.16 + f * 0.75 + scan * 0.04);
}
"""

var cmd: Node                       ## ui/command.gd
var active := false
var type: StringName
var yaw := 0.0
var is_wall := false
var valid := false
var reason := ""

var _ghost: Node3D
var _ghost_scene: PackedScene
var _mat: ShaderMaterial
var _pos := Vector3.INF
var _check_t := 0.0
var _wall_start := Vector3.INF
var _wall_pressed := false
var _wall_ghosts: Array[Node3D] = []
var _wall_valid: Array[bool] = []
var _snap := 1.0


func _ready() -> void:
	_mat = ShaderMaterial.new()
	var sh := Shader.new()
	sh.code = GHOST_SHADER
	_mat.shader = sh
	_mat.render_priority = 3


func begin(t: StringName) -> void:
	cancel()
	var d := Defs.building(t)
	if d.is_empty():
		return
	type = t
	active = true
	is_wall = d.has("segment")
	yaw = cmd.rig.yaw if cmd and cmd.rig else 0.0
	yaw = snappedf(yaw, PI / 12.0)
	_ghost_scene = _scene_for(t)
	if not is_wall:
		_ghost = _instance_ghost()
		add_child(_ghost)
	_wall_start = Vector3.INF
	_wall_pressed = false
	_check_t = 0.0
	cmd.hud.set_placement_hint(_hint())
	Game.audio.play_ui(&"ui_click")


func _hint() -> String:
	var d := Defs.building(type)
	if is_wall:
		return "Placing %s: drag or click two points  ·  Shift keeps building  ·  Right-click cancels" % d.get("name", type)
	return "Placing %s  ·  Wheel or , . rotates  ·  Shift keeps building  ·  Right-click cancels" % d.get("name", type)


func cancel() -> void:
	active = false
	if _ghost:
		_ghost.queue_free()
		_ghost = null
	for g in _wall_ghosts:
		g.queue_free()
	_wall_ghosts.clear()
	_wall_valid.clear()
	_wall_start = Vector3.INF
	_wall_pressed = false
	if cmd and cmd.markers:
		cmd.markers.set_place_ring(Vector3.ZERO, 1.0, false, false)
	if cmd and cmd.hud:
		cmd.hud.set_placement_hint("")


func rotate_step(dir: float) -> void:
	yaw = wrapf(yaw + dir * PI / 12.0, -PI, PI)
	_check_t = 0.0


func _scene_for(t: StringName) -> PackedScene:
	var p := Defs.building_path(t)
	if p != "" and ResourceLoader.exists(p):
		return load(p) as PackedScene
	return null


func _instance_ghost() -> Node3D:
	var root := Node3D.new()
	var d := Defs.building(type)
	if _ghost_scene:
		root.add_child(_ghost_scene.instantiate())
	else:
		for part in d.get("parts", []):
			var pp := Defs.prop_path(part[0])
			if ResourceLoader.exists(pp):
				var n: Node3D = (load(pp) as PackedScene).instantiate()
				n.position = part[1]
				n.rotation.y = part[2]
				root.add_child(n)
		if root.get_child_count() == 0:
			var box := MeshInstance3D.new()
			var bm := BoxMesh.new()
			var sz: Vector2 = d.get("size", Vector2(8, 8))
			bm.size = Vector3(sz.x, d.get("height", 4.0), sz.y)
			box.mesh = bm
			box.position.y = bm.size.y * 0.5
			root.add_child(box)
	_apply_ghost_material(root)
	return root


func _apply_ghost_material(n: Node) -> void:
	if n is GeometryInstance3D:
		var g := n as GeometryInstance3D
		g.material_override = _mat
		g.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	if n is CollisionObject3D:
		(n as CollisionObject3D).collision_layer = 0
		(n as CollisionObject3D).collision_mask = 0
	if n is AnimationPlayer:
		(n as AnimationPlayer).stop()
	for c in n.get_children():
		_apply_ghost_material(c)


func _ground(screen: Vector2) -> Vector3:
	var cam: Camera3D = cmd.camera
	return Game.terrain.pick(cam.project_ray_origin(screen), cam.project_ray_normal(screen))


func on_mouse(screen: Vector2) -> void:
	if not active:
		return
	if cmd.alive_workers().is_empty():
		cancel()
		cmd.hud.toast("No workers selected", &"warn")
		return
	var p := _ground(screen)
	if p == Vector3.INF:
		return
	p.x = snappedf(p.x, _snap)
	p.z = snappedf(p.z, _snap)
	p = Game.terrain.ground(p)
	_pos = p
	if is_wall:
		_update_wall(p)
		return
	_ghost.global_position = p
	_ghost.rotation.y = yaw
	_check_t -= get_process_delta_time()
	if _check_t <= 0.0:
		_check_t = 0.06
		_validate(p)
	var d := Defs.building(type)
	var sz: Vector2 = d.get("size", Vector2(8, 8))
	cmd.markers.set_place_ring(p, sz.length() * 0.55, valid)


func _validate(p: Vector3) -> void:
	var f := Game.player()
	var d := Defs.building(type)
	valid = true
	reason = ""
	var lim: int = d.get("limit", 0)
	if lim > 0 and cmd.building_count(type) >= lim:
		valid = false
		reason = "Limit reached (%d)" % lim
	elif f and not f.can_afford(d.get("cost", {})):
		valid = false
		reason = "Not enough resources"
	elif Game.economy and not Game.economy.can_place(type, Game.player_id(), p, yaw):
		valid = false
		reason = "Cannot build here"
		if Game.economy.has_method("placement_reason"):
			var r: Variant = Game.economy.call("placement_reason", type, Game.player_id(), p, yaw)
			if r is String and r != "":
				reason = r
	_mat.set_shader_parameter("tint", Color(0.25, 1.0, 0.4) if valid else Color(1.0, 0.18, 0.12))
	cmd.hud.set_placement_status(reason)


func on_lmb_press(screen: Vector2, shift: bool) -> void:
	if not active:
		return
	on_mouse(screen)
	if is_wall:
		if _wall_start == Vector3.INF:
			_wall_start = _pos
			_wall_pressed = true
		else:
			_confirm_wall(shift)
		return
	_validate(_pos)
	if not valid:
		cmd.hud.toast(reason if reason != "" else "Cannot build here", &"warn")
		Game.audio.play_ui(&"ui_error")
		return
	_confirm_single(shift)


func on_lmb_release(screen: Vector2, shift: bool) -> void:
	if not active or not is_wall or not _wall_pressed:
		return
	_wall_pressed = false
	on_mouse(screen)
	if _wall_start != Vector3.INF and _pos != Vector3.INF and _wall_start.distance_to(_pos) > 4.0:
		_confirm_wall(shift)


func _confirm_single(shift: bool) -> void:
	var f := Game.player()
	var d := Defs.building(type)
	var cost: Dictionary = d.get("cost", {})
	if f == null or not f.spend(cost):
		cmd.hud.toast("Not enough resources", &"warn")
		Game.audio.play_ui(&"ui_error")
		return
	var b: Building = Game.economy.place(type, f.id, _pos, yaw)
	if b:
		Game.economy.assign_build(cmd.alive_workers(), b)
		Game.audio.play_ui(&"ui_build")
		cmd.hud.log_message("Construction begun: %s" % d.get("name", type), f.id, b.pos, &"info")
	if not shift:
		cancel()
	else:
		_check_t = 0.0


# --- walls ---------------------------------------------------------------------
func _segments(a: Vector3, b: Vector3) -> Array:
	var seg: float = Defs.building(type).get("segment", 6.0)
	var d := b - a
	d.y = 0.0
	var count := maxi(1, int(round(d.length() / seg)))
	var y := atan2(d.x, d.z) + PI * 0.5
	var out := []
	for i in count:
		var p := Game.terrain.ground(a + d * ((i + 0.5) / count))
		out.append([p, y])
	return out


func _update_wall(p: Vector3) -> void:
	var a := _wall_start if _wall_start != Vector3.INF else p
	var b := p
	if a.distance_to(b) < 1.0:
		b = a + Basis(Vector3.UP, yaw) * Vector3(Defs.building(type).get("segment", 6.0), 0, 0)
	var segs := _segments(a, b) if _wall_start != Vector3.INF else [[p, yaw]]
	while _wall_ghosts.size() < segs.size():
		var g := _instance_ghost()
		add_child(g)
		_wall_ghosts.append(g)
	while _wall_ghosts.size() > segs.size():
		_wall_ghosts.pop_back().queue_free()
	_wall_valid.resize(segs.size())
	var f := Game.player()
	var d := Defs.building(type)
	var cost: Dictionary = d.get("cost", {})
	var total := {}
	for k in cost:
		total[k] = float(cost[k]) * segs.size()
	var afford := f == null or f.can_afford(total)
	var n_ok := 0
	for i in segs.size():
		var g := _wall_ghosts[i]
		g.global_position = segs[i][0]
		g.rotation.y = segs[i][1]
		var ok: bool = Game.economy.can_place(type, Game.player_id(), segs[i][0], segs[i][1]) if Game.economy else true
		_wall_valid[i] = ok
		if ok:
			n_ok += 1
	valid = afford and n_ok > 0
	reason = "" if valid else ("Not enough resources" if not afford else "Cannot build here")
	_mat.set_shader_parameter("tint", Color(0.25, 1.0, 0.4) if valid else Color(1.0, 0.18, 0.12))
	var parts := []
	for k in Defs.RESOURCES:
		if total.has(k):
			parts.append("%d %s" % [int(total[k]), k])
	cmd.hud.set_placement_status("%d segments · %s%s" % [segs.size(), ", ".join(parts), "" if reason == "" else " · " + reason])
	cmd.markers.set_place_ring(Vector3.ZERO, 1.0, false, false)


func _confirm_wall(shift: bool) -> void:
	if _wall_start == Vector3.INF or _pos == Vector3.INF:
		return
	var segs := _segments(_wall_start, _pos)
	_update_wall(_pos)
	if not valid:
		cmd.hud.toast(reason, &"warn")
		Game.audio.play_ui(&"ui_error")
		return
	var f := Game.player()
	var d := Defs.building(type)
	var cost: Dictionary = d.get("cost", {})
	var placed: Array[Building] = []
	var all_ok := not _wall_valid.has(false)
	if all_ok:
		var total := {}
		for k in cost:
			total[k] = float(cost[k]) * segs.size()
		if f.spend(total):
			placed = Game.economy.place_wall(type, f.id, _wall_start, _pos)
	else:
		for i in segs.size():
			if _wall_valid[i] and f.spend(cost):
				var b: Building = Game.economy.place(type, f.id, segs[i][0], segs[i][1])
				if b:
					placed.append(b)
	if placed.is_empty():
		cmd.hud.toast("Not enough resources", &"warn")
		Game.audio.play_ui(&"ui_error")
		return
	# spread the workers over the segments (economy chains to the next site when done)
	var ws: Array[Soldier] = cmd.alive_workers()
	var n := placed.size()
	for i in ws.size():
		var k: int = i % n if ws.size() >= n else i * n / ws.size()
		Game.economy.assign_build([ws[i]], placed[k])
	Game.audio.play_ui(&"ui_build")
	cmd.hud.log_message("Wall laid out: %d segments" % placed.size(), f.id, placed[0].pos, &"info")
	if shift:
		_wall_start = _pos
		for g in _wall_ghosts:
			g.queue_free()
		_wall_ghosts.clear()
	else:
		cancel()
