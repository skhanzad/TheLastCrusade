extends Node3D
## World-space command feedback, all instanced, terrain-conforming and cheap:
##  - rings on the ground under selected / hovered / targeted men (no body tint). One
##    MultiMesh per ring set; the vertex shader drapes each ring over the terrain height
##    texture and extrapolates the man's position from his velocity (game_time), so the CPU
##    only refreshes a slice of the men each frame (≈0.2 ms at 1,500 selected).
##  - formation ghosts (slot dots + regiment blocks) while ordering, fading after the order
##  - ribbons: move paths, attack arrows, painted paths, queue links, the battle-line brush
##    (instanced segments draped over the terrain; dashes flow towards the destination)
##  - selected/hovered building footprint outline, placement ring, rally flag
## Markers are pulled towards the camera in view space so they sit on uneven ground
## without z-fighting, yet are still hidden behind bodies and walls.

const UiProf = preload("res://ui/ui_prof.gd")
const STRIDE := 20          # floats per instance: 12 transform + 4 colour + 4 custom
const RSTRIDE := 16         # ring instances: 12 transform + 4 custom (no colour)

## ring styles (INSTANCE_CUSTOM.w)
const R_SEL := 0
const R_HOVER := 1
const R_ENEMY := 2
const R_PICK := 3
const R_HOVER_ENEMY := 4

## ribbon styles
const L_MOVE := 0           ## flowing dashes: the route a regiment will march
const L_ATTACK := 1         ## broad arrow body with chevrons
const L_HEAD := 2           ## arrow head (triangle)
const L_PATH := 3           ## painted path: footprint dots
const L_QUEUE := 4          ## thin dashed link between queued waypoints
const L_BRUSH := 5          ## battle-line brush stroke
const L_CHARGE := 6         ## faint contact preview arrow

const HM_GLSL := """
uniform sampler2D heightmap : filter_linear, repeat_disable;
uniform bool use_hm = false;
uniform float map_half = 768.0;
uniform float hm_size = 1537.0;
float hm(vec2 xz) { return textureLod(heightmap, (xz + vec2(map_half + 0.5)) / hm_size, 0.0).r; }
vec3 pull(vec3 v, float k) { return v - normalize(v) * (k + length(v) * 0.0045); }
"""

## Ground markers skip the hardware depth test and do their own: seen whole on open
## ground, faint through grass and over boots, hidden behind bodies, walls and hills.
const SEE_GLSL := """
uniform sampler2D scene_depth : hint_depth_texture, filter_nearest, repeat_disable;
float see(vec2 suv, vec3 vpos, mat4 inv_proj, float elev) {
	float z = textureLod(scene_depth, suv, 0.0).r;
	vec4 v = inv_proj * vec4(suv * 2.0 - 1.0, z, 1.0);
	float occ = max(-vpos.z + v.z / v.w, 0.0);   // metres of scene in front of the marker
	float h = occ * max(elev, 0.05);              // about how high above the ground it is hit
	return mix(1.0, 0.42, smoothstep(0.04, 0.16, h)) * (1.0 - smoothstep(0.36, 0.55, h));
}
float elev_of(vec3 wp, vec3 cam) { return (cam.y - wp.y) / max(length(cam - wp), 0.01); }
"""

const RING_SHADER := """
shader_type spatial;
render_mode unshaded, blend_mix, cull_disabled, depth_draw_never, depth_test_disabled, shadows_disabled, skip_vertex_transform, fog_disabled;
global uniform float game_time;
%s
%s
uniform vec4 col_sel : source_color = vec4(1.0, 0.85, 0.45, 1.0);
uniform vec4 col_hover : source_color = vec4(1.0, 1.0, 1.0, 1.0);
uniform vec4 col_enemy : source_color = vec4(1.0, 0.22, 0.12, 1.0);
uniform vec4 col_pick : source_color = vec4(1.0, 0.92, 0.55, 1.0);
uniform float intensity = 1.25;
uniform float ui_time = 0.0;
varying flat float style;
varying float boost;
varying float elev;
void vertex() {
	vec3 o = MODEL_MATRIX[3].xyz;
	float sc = length(MODEL_MATRIX[0].xyz);
	float dt = clamp(game_time - INSTANCE_CUSTOM.z, 0.0, 0.5);
	o.xz += INSTANCE_CUSTOM.xy * dt;
	float d = length(INV_VIEW_MATRIX[3].xyz - o);
	sc *= clamp(d / 120.0, 1.0, 2.1);
	// close up the rings stay saturated (AgX whitens hot colours); far away they glow more
	boost = mix(0.72, 1.18, smoothstep(12.0, 160.0, d));
	vec3 wp = vec3(o.x + VERTEX.x * sc, o.y, o.z + VERTEX.z * sc);
	if (use_hm) {
		wp.y = hm(wp.xz);
	}
	wp.y += 0.05;
	elev = elev_of(wp, INV_VIEW_MATRIX[3].xyz);
	VERTEX = pull((VIEW_MATRIX * vec4(wp, 1.0)).xyz, 0.06);
	NORMAL = vec3(0.0, 0.0, 1.0);
	style = INSTANCE_CUSTOM.w;
}
float band(float r, float a, float b, float aa) {
	return smoothstep(a - aa, a + aa, r) * (1.0 - smoothstep(b - aa, b + aa, r));
}
void fragment() {
	vec2 q = UV * 2.0 - 1.0;
	float r = length(q);
	float aa = max(fwidth(r), 0.003) * 1.2;
	int st = int(style + 0.5);
	vec4 c = col_sel;
	float ring = 0.0;
	float fill = 0.0;
	float rim = 0.0;
	if (st == 0) {
		ring = band(r, 0.69, 0.85, aa);
		rim = band(r, 0.85, 0.97, aa) * 0.45 + band(r, 0.58, 0.69, aa) * 0.2;
		fill = (1.0 - smoothstep(0.0, 0.69, r)) * 0.12;
	} else if (st == 1) {
		c = col_hover;
		ring = band(r, 0.72, 0.84, aa) * 0.6;
		rim = band(r, 0.84, 0.94, aa) * 0.18;
	} else if (st == 2 || st == 4) {
		c = col_enemy;
		float ang = atan(q.y, q.x) / 6.28318 + 0.5;
		float dash = fract(ang * 6.0 + ui_time * 0.25);
		float on = smoothstep(0.0, 0.06, dash) * (1.0 - smoothstep(0.62, 0.68, dash));
		float k = st == 2 ? 1.0 : 0.55;
		ring = band(r, 0.68, 0.86, aa) * mix(0.45, 1.0, on) * k;
		rim = band(r, 0.86, 0.97, aa) * 0.35 * k;
		fill = (1.0 - smoothstep(0.0, 0.68, r)) * 0.10 * k;
	} else {
		c = col_pick;
		float p = 0.5 + 0.5 * sin(ui_time * 7.0);
		ring = band(r, 0.52, 0.80, aa);
		rim = band(r, 0.80, 0.98, aa) * 0.5;
		fill = (1.0 - smoothstep(0.0, 0.55, r)) * (0.25 + 0.2 * p);
	}
	float lit = ring + fill;
	float a = clamp(lit + rim, 0.0, 1.0);
	ALBEDO = mix(vec3(0.015, 0.012, 0.01), c.rgb * intensity * boost, clamp(lit / max(lit + rim, 0.001), 0.0, 1.0));
	ALPHA = a * c.a * see(SCREEN_UV, VERTEX, INV_PROJECTION_MATRIX, elev);
}
""" % [HM_GLSL, SEE_GLSL]

const QUAD_SHADER := """
shader_type spatial;
render_mode unshaded, blend_mix, cull_disabled, depth_draw_never, depth_test_disabled, shadows_disabled, skip_vertex_transform, fog_disabled;
%s
%s
uniform int mode = 0;            // 0 ring, 1 soft dot, 2 rectangle outline, 3 filled glow disc
uniform float alpha = 1.0;
uniform vec4 tint : source_color = vec4(1.0);
uniform float lift = 0.08;
uniform float bias = 0.12;
uniform float pulse = 0.0;
uniform float intensity = 1.35;
uniform vec2 custom_size = vec2(0.0);
uniform bool conform = true;
varying vec4 custom;
varying vec4 icol;
varying float elev;
void vertex() {
	custom = INSTANCE_CUSTOM;
	icol = COLOR;
	vec3 wp = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	if (use_hm && conform) {
		wp.y = hm(wp.xz) + lift;
	}
	elev = elev_of(wp, INV_VIEW_MATRIX[3].xyz);
	VERTEX = pull((VIEW_MATRIX * vec4(wp, 1.0)).xyz, bias);
	NORMAL = vec3(0.0, 0.0, 1.0);
}
void fragment() {
	vec2 q = UV * 2.0 - 1.0;
	float a = 0.0;
	float r = length(q);
	if (mode == 0) {
		a = smoothstep(0.60, 0.72, r) * (1.0 - smoothstep(0.88, 1.0, r));
		a += (1.0 - smoothstep(0.0, 0.72, r)) * 0.16;
	} else if (mode == 1) {
		float aa = max(fwidth(r), 0.01);
		a = (1.0 - smoothstep(0.30, 0.62, r)) * 0.55;
		a = max(a, smoothstep(0.62 - aa, 0.62 + aa, r) * (1.0 - smoothstep(0.82 - aa, 0.82 + aa, r)) * 0.95);
	} else if (mode == 2) {
		vec2 sz = max(custom.x > 0.0 ? custom.xy : custom_size, vec2(0.2));
		vec2 d = (1.0 - abs(q)) * sz * 0.5;           // metres to the nearest edge per axis
		float e = min(d.x, d.y);
		float aa = max(fwidth(e), 0.02);
		a = (1.0 - smoothstep(0.10, 0.22 + aa, e)) * 0.9;      // crisp outline
		a = max(a, (1.0 - smoothstep(0.0, 1.6, e)) * 0.22);    // inner glow along the edge
		// corner brackets
		vec2 cd = min(d, vec2(3.0));
		float corner = step(cd.x, 2.4) * step(cd.y, 2.4) * (1.0 - smoothstep(0.30, 0.45 + aa, e));
		a = max(a, corner);
		a = max(a, 0.07);
		// front edge (+Z local) brighter, with a facing chevron
		float fe = d.y + (q.y < 0.0 ? 100.0 : 0.0);
		a = max(a, (1.0 - smoothstep(0.25, 0.55, fe)));
		float chx = abs(q.x * sz.x * 0.5);
		float chy = (1.0 - q.y) * sz.y * 0.5;
		float chev = abs(chy - 1.4 - chx * 0.7);
		a = max(a, (1.0 - smoothstep(0.12, 0.3, chev)) * step(chx, 1.6) * 0.9);
	} else {
		a = (1.0 - smoothstep(0.0, 1.0, r));
		a = a * a * 0.6;
		a += smoothstep(0.80, 0.9, r) * (1.0 - smoothstep(0.92, 1.0, r)) * (0.6 + 0.4 * pulse);
	}
	vec4 c = icol * tint;
	ALBEDO = c.rgb * intensity;
	ALPHA = clamp(a * c.a * alpha, 0.0, 1.0) * see(SCREEN_UV, VERTEX, INV_PROJECTION_MATRIX, elev);
}
""" % [HM_GLSL, SEE_GLSL]

const LINE_SHADER := """
shader_type spatial;
render_mode unshaded, blend_mix, cull_disabled, depth_draw_never, shadows_disabled, skip_vertex_transform, fog_disabled;
%s
uniform float ui_time = 0.0;
uniform float alpha = 1.0;
uniform float intensity = 1.55;
varying vec4 cd;
varying vec4 icol;
varying float along;
varying float across;
varying float wid;
void vertex() {
	vec3 wp = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	if (use_hm) {
		wp.y = hm(wp.xz);
	}
	wp.y += 0.09;
	cd = INSTANCE_CUSTOM;
	icol = COLOR;
	along = cd.x + (VERTEX.z + 0.5) * cd.y;
	across = VERTEX.x * 2.0;
	wid = length(MODEL_MATRIX[0].xyz);
	VERTEX = pull((VIEW_MATRIX * vec4(wp, 1.0)).xyz, 0.12);
	NORMAL = vec3(0.0, 0.0, 1.0);
}
void fragment() {
	int st = int(cd.w + 0.5);
	float ac = abs(across);
	float aa = max(fwidth(ac), 0.01) * 1.5;
	float edge = 1.0 - smoothstep(1.0 - aa * 2.0, 1.0, ac);
	float a = 0.0;
	vec3 rgb = icol.rgb;
	float total = max(cd.z, 0.01);
	float fade_in = smoothstep(0.0, 3.0, along);
	if (st == 0) {
		float d = fract((along - ui_time * 3.2) / 3.6);
		float on = smoothstep(0.0, 0.07, d) * (1.0 - smoothstep(0.52, 0.6, d));
		float core = 1.0 - smoothstep(0.35, 0.75, ac);
		a = edge * (0.22 + 0.78 * on) * mix(0.55, 1.0, core) * fade_in;
	} else if (st == 1) {
		float c = fract((along - ac * wid * 0.45 - ui_time * 5.0) / 2.6);
		float chev = smoothstep(0.0, 0.08, c) * (1.0 - smoothstep(0.42, 0.5, c));
		float core = 1.0 - smoothstep(0.55, 0.95, ac);
		a = edge * (0.38 + 0.5 * chev) * mix(0.75, 1.0, core) * smoothstep(0.0, 6.0, along);
		rgb = mix(rgb, vec3(1.0, 0.85, 0.6), chev * 0.25);
	} else if (st == 2) {
		float v = clamp((along - cd.x) / max(cd.y, 0.01), 0.0, 1.0);
		float w = 1.0 - v;
		float aw = max(fwidth(ac - w), 0.01) * 1.5;
		a = 1.0 - smoothstep(w - aw, w + aw, ac);
		float inner = 1.0 - smoothstep(w * 0.55 - aw, w * 0.55 + aw, ac);
		rgb = mix(rgb * 0.75, rgb, inner);
		a *= 0.92;
	} else if (st == 3) {
		float d = fract(along / 2.0) - 0.5;
		float rr = length(vec2(d * 2.0, ac * wid * 0.5));
		float raa = max(fwidth(rr), 0.01);
		a = (1.0 - smoothstep(0.42 - raa, 0.42 + raa, rr)) * 0.95 + edge * 0.18;
		a *= fade_in;
	} else if (st == 4) {
		float d = fract(along / 2.4);
		a = edge * (1.0 - smoothstep(0.45, 0.55, d)) * 0.75;
	} else if (st == 5) {
		float core = 1.0 - smoothstep(0.3, 0.9, ac);
		float tick = 1.0 - smoothstep(0.05, 0.12, abs(fract(along / 6.0) - 0.5) * 2.0 - 0.9);
		a = edge * (0.45 + 0.4 * core) + tick * edge * 0.0;
		a *= smoothstep(0.0, 1.0, along) * smoothstep(0.0, 1.0, total - along);
	} else {
		float d = fract((along - ui_time * 4.0) / 3.0);
		a = edge * (0.18 + 0.3 * (1.0 - smoothstep(0.4, 0.6, d))) * fade_in;
	}
	ALBEDO = rgb * intensity;
	ALPHA = clamp(a * icol.a * alpha, 0.0, 1.0);
}
""" % HM_GLSL


## One set of instanced ground rings (selection, hover, targets ...).
class RingSet:
	var mm: MultiMesh
	var buf := PackedFloat32Array()
	var list: Array[Soldier] = []
	var style := 0
	var rr := 0

	func set_list(l: Array[Soldier], st: int, now: float) -> void:
		list = l
		style = st
		var n := l.size()
		if mm.instance_count < n or mm.instance_count > n * 2 + 64:
			mm.instance_count = n + 32
		buf.resize(mm.instance_count * RSTRIDE)
		buf.fill(0.0)
		for i in n:
			var s := l[i]
			var b := i * RSTRIDE
			if s.alive and s.visible:
				var sc := _scale(s)
				buf[b] = sc
				buf[b + 5] = 1.0
				buf[b + 10] = sc
			var p := s.pos
			var v := s.vel
			buf[b + 3] = p.x
			buf[b + 7] = p.y
			buf[b + 11] = p.z
			buf[b + 12] = v.x
			buf[b + 13] = v.z
			buf[b + 14] = now
			buf[b + 15] = st
		mm.visible_instance_count = n
		if mm.instance_count > 0:
			mm.buffer = buf
		rr = 0

	static func _scale(s: Soldier) -> float:
		return 2.2 if s.is_mounted() else (1.25 if s.is_leader else 1.0)

	## Refresh `budget` men (round-robin); the shader extrapolates the rest.
	func update(now: float, budget: int) -> void:
		var n := list.size()
		if n == 0:
			return
		var count := mini(n, budget)
		var i := rr
		var b2 := buf
		for _k in count:
			if i >= n:
				i = 0
			var s: Soldier = list[i]
			var b := i * RSTRIDE
			if s.alive and s.visible:
				var p := s.pos
				var v := s.vel
				b2[b + 3] = p.x
				b2[b + 7] = p.y
				b2[b + 11] = p.z
				b2[b + 12] = v.x
				b2[b + 13] = v.z
				b2[b + 14] = now
				if b2[b + 5] == 0.0:
					var sc := _scale(s)
					b2[b] = sc
					b2[b + 5] = 1.0
					b2[b + 10] = sc
			elif b2[b + 5] != 0.0:
				b2[b] = 0.0
				b2[b + 5] = 0.0
				b2[b + 10] = 0.0
			i += 1
		rr = i
		mm.buffer = b2

	func clear() -> void:
		list = []
		mm.visible_instance_count = 0


## Instanced ribbon segments (one MultiMesh); rebuilt with begin()/add_*()/commit().
class Lines:
	var mm: MultiMesh
	var mat: ShaderMaterial
	var buf := PackedFloat32Array()
	var cap := 0
	var n := 0
	var hm := false

	func begin() -> void:
		n = 0

	func _push(mid: Vector3, dir: Vector3, length: float, width: float, c: Color, d0: float, total: float, st: int) -> void:
		if n >= cap:
			cap = maxi(64, cap * 2)
			buf.resize(cap * STRIDE)
		var b := n * STRIDE
		var rx := dir.z * width
		var rz := -dir.x * width
		buf[b] = rx; buf[b + 1] = 0.0; buf[b + 2] = dir.x * length; buf[b + 3] = mid.x
		buf[b + 4] = 0.0; buf[b + 5] = 1.0; buf[b + 6] = 0.0; buf[b + 7] = mid.y
		buf[b + 8] = rz; buf[b + 9] = 0.0; buf[b + 10] = dir.z * length; buf[b + 11] = mid.z
		buf[b + 12] = c.r; buf[b + 13] = c.g; buf[b + 14] = c.b; buf[b + 15] = c.a
		buf[b + 16] = d0; buf[b + 17] = length; buf[b + 18] = total; buf[b + 19] = st
		n += 1

	## A polyline draped over the ground. head > 0: finish with an arrow head that long.
	func add(pts: PackedVector3Array, width: float, c: Color, st: int, head := 0.0, head_w := 0.0) -> void:
		var m := pts.size()
		if m < 2:
			return
		var total := 0.0
		for i in m - 1:
			total += Vector2(pts[i + 1].x - pts[i].x, pts[i + 1].z - pts[i].z).length()
		if total < 0.2:
			return
		head = minf(head, total * 0.6)
		var body_len := total - head
		var dist := 0.0
		var t := Game.terrain
		var last_dir := Vector3.FORWARD
		for i in m - 1:
			var a := pts[i]
			var bb := pts[i + 1]
			var dx := bb.x - a.x
			var dz := bb.z - a.z
			var seg := sqrt(dx * dx + dz * dz)
			if seg < 0.01:
				continue
			var dir := Vector3(dx / seg, 0.0, dz / seg)
			last_dir = dir
			var use := minf(seg, body_len - dist)
			if use <= 0.01:
				break
			var pieces := maxi(1, ceili(use / 8.0))
			var pl := use / pieces
			for k in pieces:
				var mid := a + dir * (pl * (k + 0.5))
				if not hm and t:
					mid.y = t.height(mid.x, mid.z)
				_push(mid, dir, pl + 0.05, width, c, dist + pl * k, total, st)
			dist += use
		if head > 0.0:
			var tip := pts[m - 1]
			var hd := last_dir
			var base := tip - hd * head
			var mid := (base + tip) * 0.5
			if not hm and t:
				mid.y = t.height(mid.x, mid.z)
			_push(mid, hd, head, head_w if head_w > 0.0 else width * 2.2, c, body_len, total, L_HEAD)

	func commit() -> void:
		if n == 0:
			mm.visible_instance_count = 0
			return
		if mm.instance_count != cap:
			mm.instance_count = cap
		mm.buffer = buf
		mm.visible_instance_count = n

	func clear() -> void:
		n = 0
		mm.visible_instance_count = 0


var _ring_shader: Shader
var _quad_shader: Shader
var _line_shader: Shader
var _ring_mat: ShaderMaterial
var _sel: RingSet
var _hover: RingSet
var _targets: RingSet
var _pick: RingSet
## ribbons: `paths` = standing orders of the selection (≈8 Hz), `drag` = live gesture
## previews (30 Hz), `hover` = contact previews while hovering an enemy
var paths: Lines
var drag: Lines
var hover_lines: Lines
# formation ghosts
var _dot_mm: MultiMesh
var _dot_mat: ShaderMaterial
var _rect_mm: MultiMesh
var _rect_mat: ShaderMaterial
var _ghost_fade := -1.0     ## >= 0 while fading after an order
# single quads
var _bsel: MeshInstance3D
var _bhover: MeshInstance3D
var _rally: Node3D
var _place_ring: MeshInstance3D
var _area: MeshInstance3D
var _area_t := 0.0
var _hm := false
var _mats: Array[ShaderMaterial] = []
var _ui_t := 0.0


func _ready() -> void:
	_ring_shader = Shader.new()
	_ring_shader.code = RING_SHADER
	_quad_shader = Shader.new()
	_quad_shader.code = QUAD_SHADER
	_line_shader = Shader.new()
	_line_shader.code = LINE_SHADER
	_ring_mat = ShaderMaterial.new()
	_ring_mat.shader = _ring_shader
	_ring_mat.render_priority = 3
	_mats.append(_ring_mat)
	_sel = _make_rings()
	_hover = _make_rings()
	_targets = _make_rings()
	_pick = _make_rings()
	_dot_mm = _make_mm(1, 1.0, 0.1, 1)
	_dot_mat = _dot_mm.get_meta("mat")
	_rect_mm = _make_mm(2, 1.0, 0.12, 10)
	_rect_mat = _rect_mm.get_meta("mat")
	paths = _make_lines(2)
	drag = _make_lines(4)
	hover_lines = _make_lines(3)
	_bsel = _make_quad(2, Color(1, 1, 1), 24)
	_bhover = _make_quad(2, Color(1, 1, 1, 0.45), 24)
	_place_ring = _make_quad(3, Color(1, 1, 1), 16)
	_area = _make_quad(3, Color(1, 1, 1), 32)
	_rally = _make_flag()
	bind_terrain()


## Bind the terrain height texture (world module) so markers drape over the ground.
## Safe to call again after the terrain is rebuilt; without it markers stay flat.
func bind_terrain() -> void:
	var tex: Texture2D = null
	var half := 768.0
	var size := 1537.0
	var tr: Variant = Game.terrain.get("render") if Game.terrain else null
	if tr is Object and (tr as Object).get("hm_tex") is Texture2D:
		tex = (tr as Object).get("hm_tex")
		var gen: Variant = (tr as Object).get("gen")
		if gen is Object:
			half = float((gen as Object).get("half"))
			size = float((gen as Object).get("n"))
	_hm = tex != null and not Game.flag("ui-flat-markers")
	for m in _mats:
		m.set_shader_parameter("use_hm", _hm)
		if tex:
			m.set_shader_parameter("heightmap", tex)
			m.set_shader_parameter("map_half", half)
			m.set_shader_parameter("hm_size", size)
	for l in [paths, drag, hover_lines]:
		(l as Lines).hm = _hm


func _plane(subdiv: int) -> PlaneMesh:
	var pm := PlaneMesh.new()
	pm.size = Vector2(1, 1)
	pm.subdivide_width = subdiv
	pm.subdivide_depth = subdiv
	return pm


func _mmi(mm: MultiMesh, mat: Material) -> MultiMeshInstance3D:
	var mi := MultiMeshInstance3D.new()
	mi.multimesh = mm
	mi.material_override = mat
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mi.extra_cull_margin = 16384.0
	mi.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
	add_child(mi)
	return mi


func _make_rings() -> RingSet:
	var rs := RingSet.new()
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_colors = false
	mm.use_custom_data = true
	mm.mesh = _plane(4)
	mm.instance_count = 0
	rs.mm = mm
	_mmi(mm, _ring_mat)
	return rs


func _quad_mat(mode: int, color := Color.WHITE, bias := 0.12) -> ShaderMaterial:
	var m := ShaderMaterial.new()
	m.shader = _quad_shader
	m.set_shader_parameter("mode", mode)
	m.set_shader_parameter("tint", color)
	m.set_shader_parameter("bias", bias)
	m.render_priority = 2
	_mats.append(m)
	return m


func _make_mm(mode: int, alpha: float, bias: float, subdiv: int) -> MultiMesh:
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_colors = true
	mm.use_custom_data = true
	mm.mesh = _plane(subdiv)
	mm.instance_count = 0
	var mat := _quad_mat(mode, Color.WHITE, bias)
	mat.set_shader_parameter("alpha", alpha)
	_mmi(mm, mat)
	mm.set_meta("mat", mat)
	return mm


func _make_lines(priority: int) -> Lines:
	var l := Lines.new()
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_colors = true
	mm.use_custom_data = true
	var pm := PlaneMesh.new()
	pm.size = Vector2(1, 1)
	pm.subdivide_width = 1
	pm.subdivide_depth = 8
	mm.mesh = pm
	mm.instance_count = 0
	var mat := ShaderMaterial.new()
	mat.shader = _line_shader
	mat.render_priority = priority
	_mats.append(mat)
	l.mm = mm
	l.mat = mat
	_mmi(mm, mat)
	return l


func _make_quad(mode: int, color: Color, subdiv: int) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.mesh = _plane(subdiv)
	mi.material_override = _quad_mat(mode, color, 0.2)
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mi.extra_cull_margin = 64.0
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
	var ring := _make_quad(0, Color(1, 1, 1), 8)
	remove_child(ring)
	ring.scale = Vector3(3.0, 1, 3.0)
	ring.visible = true
	root.add_child(ring)
	root.visible = false
	add_child(root)
	return root


# =============================================================================
# Rings
# =============================================================================
## Men to mark as selected (faction colour).
func set_selection(list: Array[Soldier], color: Color) -> void:
	_ring_mat.set_shader_parameter("col_sel", color)
	_sel.set_list(list, R_SEL, Game.time)


## Fainter ring under a hovered regiment (enemy: red, dashed).
func set_hover(list: Array[Soldier], enemy: bool) -> void:
	if list.is_empty():
		_hover.clear()
	else:
		_hover.set_list(list, R_HOVER_ENEMY if enemy else R_HOVER, Game.time)


## Red dashed rings under the men just ordered to be attacked.
func set_targets(list: Array[Soldier]) -> void:
	if list.is_empty():
		_targets.clear()
	else:
		_targets.set_list(list, R_ENEMY, Game.time)


## A bright pulsing ring under one man (the soldier about to be embodied).
func set_pick(s: Soldier) -> void:
	if s == null:
		_pick.clear()
	else:
		var l: Array[Soldier] = [s]
		_pick.set_list(l, R_PICK, Game.time)


func set_ring_colors(own: Color, hover: Color, enemy: Color) -> void:
	_ring_mat.set_shader_parameter("col_sel", own)
	_ring_mat.set_shader_parameter("col_hover", hover)
	_ring_mat.set_shader_parameter("col_enemy", enemy)


func selection_ring_count() -> int:
	return _sel.list.size()


## Compatibility: the target flash now lives in the command module (red rings).
func mark_target(r: Regiment) -> void:
	if Game.command and Game.command.has_method("flash_target"):
		Game.command.call("flash_target", r)


# =============================================================================
# Formation ghosts
# =============================================================================
## plans: [{"pos": Vector3, "yaw": float, "files": int, "count": int, "spacing": float,
##          "rank_spacing": float, "color": Color, "formation": StringName (optional)}]
func show_ghosts(plans: Array, max_dots := 1600) -> void:
	_ghost_fade = -1.0
	_dot_mat.set_shader_parameter("alpha", 1.0)
	_rect_mat.set_shader_parameter("alpha", 1.0)
	var total := 0
	for p in plans:
		total += int(p.count)
	var dots := total <= max_dots
	var t := Game.terrain
	var nr := plans.size()
	if _rect_mm.instance_count < nr:
		_rect_mm.instance_count = nr + 8
	_rect_mm.visible_instance_count = nr
	var rb := PackedFloat32Array()
	rb.resize(_rect_mm.instance_count * STRIDE)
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
		var wedge: bool = p.get("formation", &"") == &"wedge"
		var ranks := int(ceil(float(count) / files))
		if wedge:
			ranks = int(ceil((sqrt(8.0 * count + 1.0) - 1.0) * 0.5))
			files = ranks
		var basis := Basis(Vector3.UP, p.yaw)
		var w := files * sp
		var dpt := maxf(ranks * rsp * (0.8 if wedge else 1.0), rsp)
		var c: Color = p.color
		var cen: Vector3 = p.pos + basis * Vector3(0, 0, -(dpt - rsp) * 0.5)
		if not _hm and t:
			cen.y = t.height(cen.x, cen.z)
		var b := ri * STRIDE
		var bx := basis.x * (w + 1.0)
		var bz := basis.z * (dpt + 1.0)
		rb[b] = bx.x; rb[b + 1] = 0.0; rb[b + 2] = bz.x; rb[b + 3] = cen.x
		rb[b + 4] = 0.0; rb[b + 5] = 1.0; rb[b + 6] = 0.0; rb[b + 7] = cen.y + 0.1
		rb[b + 8] = bx.z; rb[b + 9] = 0.0; rb[b + 10] = bz.z; rb[b + 11] = cen.z
		rb[b + 12] = c.r; rb[b + 13] = c.g; rb[b + 14] = c.b; rb[b + 15] = 0.85
		rb[b + 16] = w + 1.0; rb[b + 17] = dpt + 1.0
		if not dots:
			continue
		var sc := 0.85 if sp < 2.0 else 1.7
		var k := 0
		var rank := 0
		while k < count:
			var in_rank := mini(rank + 1 if wedge else files, count - k)
			for i in in_rank:
				var x := (i - (in_rank - 1) * 0.5) * sp
				var z := -rank * rsp * (0.8 if wedge else 1.0)
				var wp: Vector3 = p.pos + basis * Vector3(x, 0, z)
				var o := di * STRIDE
				db[o] = sc; db[o + 5] = 1.0; db[o + 10] = sc
				db[o + 3] = wp.x; db[o + 7] = (t.height(wp.x, wp.z) if (not _hm and t) else wp.y) + 0.08; db[o + 11] = wp.z
				db[o + 12] = c.r; db[o + 13] = c.g; db[o + 14] = c.b; db[o + 15] = 0.95
				di += 1
			k += in_rank
			rank += 1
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
# Buildings, placement, rally
# =============================================================================
func set_building(sel: Building, hover: Building, color: Color) -> void:
	_set_rect(_bsel, sel, color, 1.0)
	_set_rect(_bhover, hover if hover != sel else null, Color(1, 1, 1), 0.5)
	if sel and sel.alive and sel.has_rally and sel.faction == Game.player_id():
		_rally.visible = true
		_rally.global_position = sel.rally
	else:
		_rally.visible = false


func _set_rect(mi: MeshInstance3D, b: Building, color: Color, alpha: float) -> void:
	if b == null or not b.alive:
		mi.visible = false
		return
	mi.visible = true
	var w := b.size.x + 2.5
	var d := b.size.y + 2.5
	mi.global_transform = Transform3D(Basis(Vector3.UP, b.yaw) * Basis.from_scale(Vector3(w, 1, d)), b.pos + Vector3.UP * 0.2)
	var m := mi.material_override as ShaderMaterial
	m.set_shader_parameter("tint", Color(color, alpha))
	m.set_shader_parameter("custom_size", Vector2(w, d))


## A ring on the ground that fades out (attack-move point, guarded area).
func flash_area(pos: Vector3, radius: float, color: Color) -> void:
	_area_t = 1.8
	_area.visible = true
	_area.global_transform = Transform3D(Basis.from_scale(Vector3(radius * 2.0, 1, radius * 2.0)), pos + Vector3.UP * 0.2)
	(_area.material_override as ShaderMaterial).set_shader_parameter("tint", color)


## Placement validity glow under a building ghost.
func set_place_ring(pos: Vector3, radius: float, ok: bool, visible_ := true) -> void:
	_place_ring.visible = visible_
	if not visible_:
		return
	_place_ring.global_transform = Transform3D(Basis.from_scale(Vector3(radius * 2.0, 1, radius * 2.0)), pos + Vector3.UP * 0.2)
	(_place_ring.material_override as ShaderMaterial).set_shader_parameter("tint", Color(0.35, 1.0, 0.45, 0.8) if ok else Color(1.0, 0.25, 0.2, 0.85))


# =============================================================================
# Frame
# =============================================================================
func _process(delta: float) -> void:
	var t0 := Time.get_ticks_usec()
	_tick(delta)
	UiProf.add(&"markers", t0)


func _tick(delta: float) -> void:
	_ui_t += delta
	var now := Game.time
	var n := _sel.list.size()
	if n > 0:
		# all men each frame up to 450, then a third per frame (each man every 3 frames)
		_sel.update(now, n if n <= 450 else maxi(450, ceili(n / 3.0)))
	_hover.update(now, 200)
	_targets.update(now, 200)
	_pick.update(now, 4)
	for m in _mats:
		m.set_shader_parameter("ui_time", _ui_t)
	if _area_t > 0.0:
		_area_t -= delta
		(_area.material_override as ShaderMaterial).set_shader_parameter("alpha", clampf(_area_t / 0.8, 0.0, 1.0))
		if _area_t <= 0.0:
			_area.visible = false
	if _ghost_fade >= 0.0:
		_ghost_fade -= delta
		var a := clampf(_ghost_fade / 0.8, 0.0, 1.0)
		_dot_mat.set_shader_parameter("alpha", a)
		_rect_mat.set_shader_parameter("alpha", a)
		if _ghost_fade < 0.0:
			hide_ghosts()
