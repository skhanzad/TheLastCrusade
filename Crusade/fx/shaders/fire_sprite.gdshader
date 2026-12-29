// Flame licks (FLAMES particle channel): a simulated flame tongue (Mantaflow + Cycles flipbook,
// fx/textures/flipbooks/torch.png, looping) that flares up and dies away over the particle's
// life. Upright camera-facing sprite anchored at its root, randomly mirrored and phased, leaning
// with the wind, soft where it meets geometry. It flickers at the rate a flame of its size does
// (Froude scaling). Premultiplied: HDR emission added, soot darkens what is behind.
// INSTANCE_CUSTOM = (age 0..1, size m, seed, heat 0..1).
shader_type spatial;
render_mode blend_premul_alpha, unshaded, depth_draw_never, cull_disabled, skip_vertex_transform, fog_disabled, shadows_disabled;

#include "res://fx/shaders/flipbook.gdshaderinc"

global uniform float game_time;
global uniform vec4 wind;

uniform sampler2D flip_tex : source_color, filter_linear_mipmap, repeat_disable;
uniform sampler2D depth_tex : hint_depth_texture, filter_linear_mipmap;
uniform vec2 flip_px = vec2(128.0, 256.0);
uniform float flip_hdr = 4.3;
uniform float sim_w = 0.5;           // width of the simulated frame (m)
uniform float intensity = 0.8;
uniform float occlusion = 0.5;
uniform float body_alpha = 0.4;       // the luminous core hides what is behind it a little
uniform float frame_scale = 1.3;     // sprite width / particle size
uniform float base_v = 0.1;          // flame root height in the frame (0 bottom .. 1 top)
uniform float lean = 0.35;

varying vec4 v_custom;
varying float v_flip;
varying float v_frame;

void vertex() {
	vec3 c = MODEL_MATRIX[3].xyz;
	float age = INSTANCE_CUSTOM.x;
	float w = INSTANCE_CUSTOM.y * frame_scale;
	float seed = INSTANCE_CUSTOM.z;
	float aspect = flip_px.y / flip_px.x;
	// flares up, then collapses as it dies
	float hs = mix(0.5, 1.0, smoothstep(0.0, 0.3, age)) * (1.0 - 0.35 * smoothstep(0.65, 1.0, age));
	float qy = (VERTEX.y + 0.5 - base_v) * aspect * hs;
	vec2 q = vec2(VERTEX.x, qy) * w;
	vec3 up_v = (VIEW_MATRIX * vec4(0.0, 1.0, 0.0, 0.0)).xyz;
	vec3 right_v = cross(up_v, vec3(0.0, 0.0, 1.0));
	right_v = length(right_v) > 0.05 ? normalize(right_v) : vec3(1.0, 0.0, 0.0);
	vec3 upv = normalize(cross(vec3(0.0, 0.0, 1.0), right_v));
	// the wind bends the upper flame (shear along the screen's horizontal)
	vec3 wv = (VIEW_MATRIX * vec4(wind.x, 0.0, wind.y, 0.0)).xyz * (wind.z + 0.3 * wind.w);
	float hy = max(qy, 0.0) / max(aspect, 0.1);
	q.x += dot(wv, right_v) * lean * hy * hy * w;
	vec3 vc = (VIEW_MATRIX * vec4(c, 1.0)).xyz;
	VERTEX = vc + right_v * q.x + upv * q.y;
	v_custom = INSTANCE_CUSTOM;
	v_flip = step(0.5, fract(seed * 13.37));
	float fps = clamp(24.0 * sqrt(sim_w / max(w, 0.05)), 8.0, 30.0);
	v_frame = game_time * fps + seed * 64.0;
}

void fragment() {
	float age = v_custom.x;
	float heat = v_custom.w;
	vec2 uv = vec2(mix(UV.x, 1.0 - UV.x, v_flip), UV.y);
	vec2 dx = dFdx(uv);
	vec2 dy = dFdy(uv);
	vec4 s = fb_sample(flip_tex, uv, v_frame, true, flip_px, dx, dy);
	float fade = smoothstep(0.0, 0.12, age) * (1.0 - smoothstep(0.6, 1.0, age));
	float soft = fb_soft(depth_tex, SCREEN_UV, VERTEX.z, INV_PROJECTION_MATRIX, 0.25 * v_custom.y);
	float bottom = smoothstep(0.0, base_v + 0.04, 1.0 - UV.y);
	float k = fade * soft * bottom;
	ALBEDO = s.rgb * flip_hdr * intensity * mix(0.55, 1.15, heat) * k;
	float body = smoothstep(0.02, 0.5, max(s.r, max(s.g, s.b)));
	ALPHA = clamp((s.a * occlusion + body * body_alpha) * k, 0.0, 1.0);
}
