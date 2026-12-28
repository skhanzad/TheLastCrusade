extends Node3D
## World-space command feedback, all instanced and cheap:
##  - faction-coloured rings under selected men (MultiMesh, bulk buffer writes, round-robin
##    budget for big selections)
##  - formation ghosts while right-dragging (slot dots + regiment rectangles), which fade
##    out after the order is given (move markers)
##  - attack-target ring, selected/hovered building outline, rally flag
## Markers are pulled towards the camera in the vertex shader (depth bias) so they sit on
## uneven ground without being swallowed by it, yet are still hidden behind bodies.

const UiProf = preload("res://ui/ui_prof.gd")
const STRIDE := 20          # floats per instance: 12 transform + 4 colour + 4 custom
const RING_BUDGET := 700    # max ring transforms written per frame

const SHADER := """
shader_type spatial;
render_mode unshaded, blend_mix, cull_disabled, depth_draw_never, shadows_disabled, skip_vertex_transform, fog_disabled;
uniform int mode = 0;            // 0 ring, 1 soft dot, 2 rectangle outline, 3 filled glow disc
uniform float alpha = 1.0;
uniform vec4 tint : source_color = vec4(1.0);
uniform float depth_bias = 0.7;
uniform float pulse = 0.0;
uniform vec2 custom_size = vec2(0.0);
varying vec4 custom;
varying vec4 icol;
void vertex() {
	custom = INSTANCE_CUSTOM;
	icol = COLOR;
	vec3 v = (MODELVIEW_MATRIX * vec4(VERTEX, 1.0)).xyz;
	v -= normalize(v) * depth_bias;
	VERTEX = v;
	NORMAL = normalize((MODELVIEW_MATRIX * vec4(NORMAL, 0.0)).xyz);
}
void fragment() {
	vec2 q = UV * 2.0 - 1.0;
	float a = 0.0;
	float r = length(q);
	if (mode == 0) {
		a = smoothstep(0.60, 0.72, r) * (1.0 - smoothstep(0.88, 1.0, r));
		a += (1.0 - smoothstep(0.0, 0.72, r)) * 0.16;
	} else if (mode == 1) {
		a = (1.0 - smoothstep(0.35, 1.0, r)) * 0.85;
		a = max(a, smoothstep(0.55, 0.7, r) * (1.0 - smoothstep(0.8, 0.95, r)) * 0.9);
	} else if (mode == 2) {
		vec2 sz = max(custom.x > 0.0 ? custom.xy : custom_size, vec2(0.2));
		vec2 d = (1.0 - abs(q)) * sz * 0.5;
		float e = min(d.x, d.y);
		a = 1.0 - smoothstep(0.16, 0.36, e);
		a = max(a, 0.10);
		// front edge (+Z local) thicker and brighter
		float fe = d.y + (q.y < 0.0 ? 100.0 : 0.0);
		a = max(a, (1.0 - smoothstep(0.35, 0.75, fe)));
		// facing chevron in the middle of the front
		float cx = abs(q.x * sz.x * 0.5);
		float cy = (1.0 - q.y) * sz.y * 0.5;
		float chev = abs(cy - 1.2 - cx * 0.7);
		a = max(a, (1.0 - smoothstep(0.12, 0.3, chev)) * step(cx, 1.4) * 0.9);
	} else {
		a = (1.0 - smoothstep(0.0, 1.0, r));
		a = a * a * 0.6;
		a += smoothstep(0.80, 0.9, r) * (1.0 - smoothstep(0.92, 1.0, r)) * (0.6 + 0.4 * pulse);
	}
	vec4 c = icol * tint;
	ALBEDO = c.rgb;
	ALPHA = clamp(a * c.a * alpha, 0.0, 1.0);
}
"""

var _shader: Shader
# selection rings
var _ring_mm: MultiMesh
var _ring_buf := PackedFloat32Array()
var _ring_list: Array[Soldier] = []
var _ring_rr := 0
# formation ghosts
var _dot_mm: MultiMesh
var _dot_mat: ShaderMaterial
var _rect_mm: MultiMesh
var _rect_mat: ShaderMaterial
var _ghost_fade := -1.0     ## >= 0 while fading after an order
# single quads
var _target_ring: MeshInstance3D
var _target_reg: Regiment
var _target_t := 0.0
var _bsel: MeshInstance3D
var _bhover: MeshInstance3D
var _rally: Node3D
var _place_ring: MeshInstance3D


func _ready() -> void:
	_shader = Shader.new()
	_shader.code = SHADER
	_ring_mm = _make_mm(0, 1.0, 0.75)
	_dot_mm = _make_mm(1, 1.0, 0.75)
	_dot_mat = _dot_mm.get_meta("mat")
	_rect_mm = _make_mm(2, 1.0, 1.0)
	_rect_mat = _rect_mm.get_meta("mat")
	_target_ring = _make_quad(0, Color(1.0, 0.18, 0.12))
	_bsel = _make_quad(2, Color(1, 1, 1))
	_bhover = _make_quad(2, Color(1, 1, 1, 0.45))
	_place_ring = _make_quad(3, Color(1, 1, 1))
	_rally = _make_flag()


func _mat(mode: int, color := Color.WHITE, bias := 0.7) -> ShaderMaterial:
	var m := ShaderMaterial.new()
	m.shader = _shader
	m.set_shader_parameter("mode", mode)
	m.set_shader_parameter("tint", color)
	m.set_shader_parameter("depth_bias", bias)
	m.render_priority = 2
	return m


func _make_mm(mode: int, alpha: float, bias: float) -> MultiMesh:
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_colors = true
	mm.use_custom_data = true
	var pm := PlaneMesh.new()
	pm.size = Vector2(1, 1)
	mm.mesh = pm
	mm.instance_count = 0
	var mi := MultiMeshInstance3D.new()
	mi.multimesh = mm
	var mat := _mat(mode, Color.WHITE, bias)
	mat.set_shader_parameter("alpha", alpha)
	mi.material_override = mat
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mi.extra_cull_margin = 16384.0
	mi.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
	add_child(mi)
	mm.set_meta("mat", mat)
	mm.set_meta("mi", mi)
	return mm


func _make_quad(mode: int, color: Color) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var pm := PlaneMesh.new()
	pm.size = Vector2(1, 1)
	mi.mesh = pm
	mi.material_override = _mat(mode, color, 1.2)
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mi.visible = false
	add_child(mi)
	return mi


func _make_flag() -> Node3D:
	var root := Node3D.new()
	var pole := MeshInstance3D.new()
	var cm := CylinderMesh.new()
	cm.top_radius = 0.06
	cm.bottom_radius = 0.08
	cm.height = 5.0
	pole.mesh = cm
	pole.position.y = 2.5
	var pm := StandardMaterial3D.new()
	pm.albedo_color = Color(0.35, 0.25, 0.15)
	pole.material_override = pm
	root.add_child(pole)
	var cloth := MeshInstance3D.new()
	var qm := QuadMesh.new()
	qm.size = Vector2(1.8, 1.1)
	cloth.mesh = qm
	cloth.position = Vector3(0.92, 4.35, 0)
	# the player's colours: Frankish red, or the yellow banner of the Ayyubids
	var pf := Game.player()
	var ayyubid := pf != null and pf.culture == &"sultanate"
	var clm := StandardMaterial3D.new()
	clm.albedo_color = Color(0.86, 0.62, 0.12) if ayyubid else Color(0.7, 0.1, 0.1)
	clm.cull_mode = BaseMaterial3D.CULL_DISABLED
	clm.emission_enabled = true
	clm.emission = Color(0.28, 0.18, 0.02) if ayyubid else Color(0.25, 0.03, 0.03)
	cloth.material_override = clm
	cloth.name = "Cloth"
	root.add_child(cloth)
	var ring := _make_quad(0, Color(1, 1, 1))
	remove_child(ring)
	ring.scale = Vector3(3.0, 1, 3.0)
	ring.visible = true
	root.add_child(ring)
	root.visible = false
	add_child(root)
	return root


# =============================================================================
# Selection rings
# =============================================================================
## Rebuild the list of men to mark. colour per faction.
func set_selection(list: Array[Soldier], color: Color) -> void:
	_ring_list = list
	var n := list.size()
	if _ring_mm.instance_count < n or _ring_mm.instance_count > n * 2 + 64:
		_ring_mm.instance_count = n + 32
		_ring_buf.resize(_ring_mm.instance_count * STRIDE)
	_ring_buf.fill(0.0)
	for i in n:
		var s := list[i]
		var b := i * STRIDE
		var sc := 2.6 if s.is_mounted() else 1.25
		_ring_buf[b] = sc
		_ring_buf[b + 5] = 1.0
		_ring_buf[b + 10] = sc
		_ring_buf[b + 3] = s.pos.x
		_ring_buf[b + 7] = s.pos.y + 0.06
		_ring_buf[b + 11] = s.pos.z
		_ring_buf[b + 12] = color.r
		_ring_buf[b + 13] = color.g
		_ring_buf[b + 14] = color.b
		_ring_buf[b + 15] = 0.95 if not s.is_leader else 1.0
	_ring_mm.visible_instance_count = n
	if _ring_mm.instance_count > 0:
		_ring_mm.buffer = _ring_buf
	_ring_rr = 0


func _update_rings() -> void:
	var n := _ring_list.size()
	if n == 0:
		return
	var count := mini(n, RING_BUDGET)
	var buf := _ring_buf
	var list := _ring_list
	for k in count:
		var i := (_ring_rr + k) % n
		var s: Soldier = list[i]
		var b := i * STRIDE
		if s.alive and s.visible:
			var p := s.pos
			buf[b + 3] = p.x
			buf[b + 7] = p.y + 0.06
			buf[b + 11] = p.z
			if buf[b + 5] == 0.0:
				var sc := 2.6 if s.is_mounted() else 1.25
				buf[b] = sc
				buf[b + 5] = 1.0
				buf[b + 10] = sc
		else:
			buf[b] = 0.0
			buf[b + 5] = 0.0
			buf[b + 10] = 0.0
	_ring_rr = (_ring_rr + count) % n
	_ring_mm.buffer = buf


# =============================================================================
# Formation ghosts
# =============================================================================
## plans: [{"pos": Vector3, "yaw": float, "files": int, "count": int, "spacing": float,
##          "rank_spacing": float, "color": Color, "dots": bool}]
func show_ghosts(plans: Array, max_dots := 1600) -> void:
	_ghost_fade = -1.0
	_dot_mat.set_shader_parameter("alpha", 1.0)
	_rect_mat.set_shader_parameter("alpha", 1.0)
	var total := 0
	for p in plans:
		total += int(p.count)
	var dots := total <= max_dots
	var t := Game.terrain
	# rectangles
	var nr := plans.size()
	if _rect_mm.instance_count < nr:
		_rect_mm.instance_count = nr + 8
	_rect_mm.visible_instance_count = nr
	var rb := PackedFloat32Array()
	rb.resize(_rect_mm.instance_count * STRIDE)
	# dots
	var nd := total if dots else 0
	if _dot_mm.instance_count < nd:
		_dot_mm.instance_count = nd + 64
	var db := PackedFloat32Array()
	db.resize(_dot_mm.instance_count * STRIDE)
	var di := 0
	for ri in nr:
		var p: Dictionary = plans[ri]
		var count: int = p.count
		var files: int = maxi(1, mini(int(p.files), count))
		var sp: float = p.spacing
		var rsp: float = p.rank_spacing
		var ranks := int(ceil(float(count) / files))
		var basis := Basis(Vector3.UP, p.yaw)
		var w := files * sp
		var dpt := maxf(ranks * rsp, rsp)
		var c: Color = p.color
		# centre of the block: front rank on pos, ranks extend backwards (-Z local)
		var cen: Vector3 = p.pos + basis * Vector3(0, 0, -(ranks - 1) * rsp * 0.5)
		# 3x3 height samples for cheap ground following
		var hs := PackedFloat32Array()
		hs.resize(9)
		for gz in 3:
			for gx in 3:
				var gp: Vector3 = cen + basis * Vector3((gx - 1) * w * 0.5, 0, (gz - 1) * dpt * 0.5)
				hs[gz * 3 + gx] = t.height(gp.x, gp.z) if t else 0.0
		var b := ri * STRIDE
		var bx := basis.x * (w + 1.0)
		var bz := basis.z * (dpt + 1.0)
		rb[b] = bx.x; rb[b + 1] = 0.0; rb[b + 2] = bz.x; rb[b + 3] = cen.x
		rb[b + 4] = 0.0; rb[b + 5] = 1.0; rb[b + 6] = 0.0; rb[b + 7] = hs[4] + 0.1
		rb[b + 8] = bx.z; rb[b + 9] = 0.0; rb[b + 10] = bz.z; rb[b + 11] = cen.z
		rb[b + 12] = c.r; rb[b + 13] = c.g; rb[b + 14] = c.b; rb[b + 15] = 0.95
		rb[b + 16] = w + 1.0; rb[b + 17] = dpt + 1.0
		if not dots:
			continue
		var used := mini(count, files)
		for i in count:
			var file := i % files
			var rank := i / files
			var row_n := files if rank < ranks - 1 else count - rank * files
			var x := (file - (used - 1) * 0.5) * sp
			if rank == ranks - 1 and row_n < files:
				x = (file - (row_n - 1) * 0.5) * sp
			var z := -rank * rsp
			var lp := Vector3(x, 0, z)
			var wp: Vector3 = p.pos + basis * lp
			# bilinear height from the 3x3 grid
			var u := clampf((x / maxf(w, 0.1)) + 0.5, 0.0, 1.0) * 2.0
			var v := clampf(((z + (ranks - 1) * rsp * 0.5) / maxf(dpt, 0.1)) + 0.5, 0.0, 1.0) * 2.0
			var iu := mini(int(u), 1)
			var iv := mini(int(v), 1)
			var fu := u - iu
			var fv := v - iv
			var h := lerpf(lerpf(hs[iv * 3 + iu], hs[iv * 3 + iu + 1], fu), lerpf(hs[(iv + 1) * 3 + iu], hs[(iv + 1) * 3 + iu + 1], fu), fv)
			var o := di * STRIDE
			var sc := 0.9 if sp < 2.0 else 1.8
			db[o] = sc; db[o + 5] = 1.0; db[o + 10] = sc
			db[o + 3] = wp.x; db[o + 7] = h + 0.08; db[o + 11] = wp.z
			db[o + 12] = c.r; db[o + 13] = c.g; db[o + 14] = c.b; db[o + 15] = 0.95
			di += 1
	_rect_mm.buffer = rb
	_dot_mm.visible_instance_count = di
	if _dot_mm.instance_count > 0:
		_dot_mm.buffer = db


func fade_ghosts() -> void:
	_ghost_fade = 1.6


func hide_ghosts() -> void:
	_ghost_fade = -1.0
	_rect_mm.visible_instance_count = 0
	_dot_mm.visible_instance_count = 0


# =============================================================================
# Targets, buildings, rally
# =============================================================================
func mark_target(r: Regiment) -> void:
	_target_reg = r
	_target_t = 1.6


func set_building(sel: Building, hover: Building, color: Color) -> void:
	_set_rect(_bsel, sel, color, 1.0)
	_set_rect(_bhover, hover if hover != sel else null, Color(1, 1, 1), 0.5)
	if sel and sel.alive and sel.has_rally and sel.faction == Game.player_id():
		_rally.visible = true
		_rally.global_position = sel.rally
		# the cloth keeps the player's banner colours (set in _make_flag)
	else:
		_rally.visible = false


func _set_rect(mi: MeshInstance3D, b: Building, color: Color, alpha: float) -> void:
	if b == null or not b.alive:
		mi.visible = false
		return
	mi.visible = true
	var w := b.size.x + 3.0
	var d := b.size.y + 3.0
	mi.global_transform = Transform3D(Basis(Vector3.UP, b.yaw) * Basis.from_scale(Vector3(w, 1, d)), b.pos + Vector3.UP * 0.2)
	var m := mi.material_override as ShaderMaterial
	m.set_shader_parameter("tint", Color(color, alpha))
	m.set_shader_parameter("custom_size", Vector2(w, d))


## Placement validity glow under a building ghost.
func set_place_ring(pos: Vector3, radius: float, ok: bool, visible_ := true) -> void:
	_place_ring.visible = visible_
	if not visible_:
		return
	_place_ring.global_transform = Transform3D(Basis.from_scale(Vector3(radius * 2.0, 1, radius * 2.0)), pos + Vector3.UP * 0.2)
	(_place_ring.material_override as ShaderMaterial).set_shader_parameter("tint", Color(0.35, 1.0, 0.45, 0.8) if ok else Color(1.0, 0.25, 0.2, 0.85))


func _process(delta: float) -> void:
	var t0 := Time.get_ticks_usec()
	_tick(delta)
	UiProf.add(&"markers", t0)


func _tick(delta: float) -> void:
	_update_rings()
	if _ghost_fade >= 0.0:
		_ghost_fade -= delta
		var a := clampf(_ghost_fade / 0.8, 0.0, 1.0)
		_dot_mat.set_shader_parameter("alpha", a)
		_rect_mat.set_shader_parameter("alpha", a)
		if _ghost_fade < 0.0:
			hide_ghosts()
	if _target_t > 0.0 and _target_reg:
		_target_t -= delta
		var r := _target_reg
		if r.alive_count() == 0 or _target_t <= 0.0:
			_target_ring.visible = false
			_target_reg = null
		else:
			_target_ring.visible = true
			var rad := maxf(6.0, r.files * r.spacing * 0.65)
			var p := r.center
			if Game.terrain:
				p.y = Game.terrain.height(p.x, p.z)
			var k := 1.0 + 0.06 * sin(_target_t * 14.0)
			var up := Game.terrain.normal(p.x, p.z) if Game.terrain else Vector3.UP
			var bx := up.cross(Vector3.FORWARD).normalized()
			var bz := bx.cross(up).normalized()
			var basis := Basis(bx * -1.0, up, bz * -1.0) if bx.length() > 0.1 else Basis.IDENTITY
			_target_ring.global_transform = Transform3D(basis.scaled(Vector3(rad * 2.0 * k, 1, rad * 2.0 * k)), p + up * 0.6)
			(_target_ring.material_override as ShaderMaterial).set_shader_parameter("alpha", clampf(_target_t / 0.6, 0.0, 1.0))
	else:
		_target_ring.visible = false
