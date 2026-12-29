// Burning arrow / bolt head in flight (sim/projectiles.gd MultiMesh): a camera-facing simulated
// flame (Mantaflow + Cycles flipbook, fx/textures/flipbooks/torch.png) whose "up" streams back
// along the flight path from the pitch-soaked head, so the air rushing past drags the flame out
// behind it. Seen head-on it is a round blaze. It keeps a minimum size on screen so a volley still
// reads as a shower of sparks from far away.
// Instance: basis z = unit flight direction, origin = burning head. INSTANCE_CUSTOM unused.
shader_type spatial;
render_mode blend_premul_alpha, unshaded, depth_draw_never, cull_disabled, skip_vertex_transform, fog_disabled, shadows_disabled;

#include "res://fx/shaders/flipbook.gdshaderinc"

global uniform float game_time;

uniform sampler2D flip_tex : source_color, filter_linear_mipmap, repeat_disable;
uniform sampler2D noise_tex : hint_default_white, filter_linear_mipmap, repeat_enable;
uniform vec2 flip_px = vec2(128.0, 256.0);
uniform float flip_hdr = 5.0;
uniform float root_v = 0.1;            // flame root height in the frame
uniform float length_m = 1.05;          // frame length along the flight path
uniform float width_m = 0.5;            // frame width
uniform float min_px_scale = 0.0035;    // grows with distance to keep ~3 px
uniform float intensity = 1.2;
uniform float occlusion = 0.25;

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
	// foreshortened seen head-on: the flame becomes a round blaze
	float len = mix(width_m * 0.9, length_m, clamp(sl, 0.0, 1.0));
	float u = VERTEX.y + 0.5;                     // 0 tail end of the quad .. 1 head end
	float dist = length(vc);
	float k = max(1.0, dist * min_px_scale / (width_m * 0.4));
	v_far = clamp((k - 1.0) * 0.5, 0.0, 1.0);
	// the root (root_v up from the frame bottom) sits on the head; the rest trails behind
	vec2 off = (along * (u - (1.0 - root_v)) * len + perp * VERTEX.x * width_m) * k;
	VERTEX = vc + vec3(off, 0.0);
	v_seed = fract(float(INSTANCE_ID) * 0.6180339);
}

void fragment() {
	// UV.y = 0 at the head end of the quad: the flipbook bottom (root) must be there
	vec2 uv = vec2(v_seed > 0.5 ? 1.0 - UV.x : UV.x, 1.0 - UV.y);
	vec2 dx = dFdx(uv);
	vec2 dy = dFdy(uv);
	float frame = game_time * 30.0 + v_seed * 64.0;
	vec4 s = fb_sample(flip_tex, uv, frame, true, flip_px, dx, dy);
	vec3 em = s.rgb * flip_hdr * intensity;
	// far away: a few pixels, keep it a bright dot
	em += v_far * vec3(2.2, 0.9, 0.2) * smoothstep(0.05, 0.4, dot(s.rgb, vec3(0.33))) ;
	ALBEDO = em;
	ALPHA = clamp(s.a * occlusion, 0.0, 1.0);
}
