// Procedural fallback of arrow_flame.gdshader (used without the flipbooks or with --fx-procedural):
// a camera-facing flame that streams back along the flight path from the pitch-soaked head,
// bright white-yellow at the head, orange and ragged toward the tail. Seen head-on it is a round
// blaze. It keeps a minimum size on screen so a volley reads as a shower of sparks from far away.
// Instance: basis z = unit flight direction, origin = burning head. INSTANCE_CUSTOM unused.
shader_type spatial;
render_mode blend_premul_alpha, unshaded, depth_draw_never, cull_disabled, skip_vertex_transform, fog_disabled, shadows_disabled;

global uniform float game_time;

uniform sampler2D noise_tex : hint_default_white, filter_linear_mipmap, repeat_enable;
uniform float length_m = 0.95;
uniform float width_m = 0.2;
uniform float min_px_scale = 0.0035;   // grows with distance to keep ~3 px

varying float v_seed;
varying float v_far;

void vertex() {
	vec3 c = MODEL_MATRIX[3].xyz;
	vec3 dir = normalize(MODEL_MATRIX[2].xyz);
	vec3 vc = (VIEW_MATRIX * vec4(c, 1.0)).xyz;
	vec3 vd = (VIEW_MATRIX * vec4(dir, 0.0)).xyz;
	float sl = length(vd.xy);
	vec2 along = sl > 1e-3 ? vd.xy / sl : vec2(0.0, 1.0);
	vec2 perp = vec2(-along.y, along.x);
	float len = mix(width_m * 1.6, length_m, clamp(sl, 0.0, 1.0));
	float u = VERTEX.y + 0.5;                     // 0 tail .. 1 head
	float dist = length(vc);
	float k = max(1.0, dist * min_px_scale / width_m);
	v_far = clamp((k - 1.0) * 0.5, 0.0, 1.0);
	vec2 off = (-along * (1.0 - u) * len + along * 0.07 + perp * VERTEX.x * width_m * 2.0) * k;
	VERTEX = vc + vec3(off, 0.0);
	v_seed = fract(float(INSTANCE_ID) * 0.6180339);
}

void fragment() {
	float u = 1.0 - UV.y;                         // 1 head .. 0 tail end
	float x = UV.x * 2.0 - 1.0;
	float t = game_time;
	float n = texture(noise_tex, vec2(UV.x * 0.7 + v_seed * 5.0, u * 1.3 + t * 3.4)).r;
	float n2 = texture(noise_tex, vec2(UV.x * 1.9 + v_seed * 3.0, u * 2.8 + t * 7.5)).a;
	float width = mix(0.12, 0.95, pow(u, 0.6)) * (0.7 + 0.55 * n);
	float body = 1.0 - smoothstep(width * 0.3, width, abs(x + (n2 - 0.5) * 0.35 * (1.0 - u)));
	body *= smoothstep(0.0, 0.55, u + (n2 - 0.5) * 0.45);
	float heat = body * (0.3 + 0.8 * u) * (0.75 + 0.45 * n2);
	heat = max(heat, v_far * body * 0.8);
	vec3 col = mix(vec3(0.55, 0.05, 0.004), vec3(2.6, 0.85, 0.16), smoothstep(0.08, 0.45, heat));
	col = mix(col, vec3(4.2, 2.8, 1.2), smoothstep(0.6, 0.95, heat));
	float a = smoothstep(0.05, 0.3, body * (0.45 + 0.8 * n));
	ALBEDO = col * a;
	ALPHA = a * 0.12;
}
