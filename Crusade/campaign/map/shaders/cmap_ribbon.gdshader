shader_type spatial;
render_mode blend_mix, depth_draw_never, cull_disabled, diffuse_burley, specular_schlick_ggx;
// Rivers and roads draped over the terrain as ribbons. UV.x runs across (0..1), UV.y along (km).
// A view-ray depth bias keeps them on top of coarser terrain LODs without moving them on screen.

#include "res://campaign/map/shaders/cmap_common.gdshaderinc"

uniform int kind = 0;                   // 0 river, 1 road, 2 track, 3 path preview
uniform vec4 tint : source_color = vec4(0.12, 0.30, 0.30, 1.0);
uniform vec4 edge_tint : source_color = vec4(0.20, 0.22, 0.12, 1.0);
uniform float time_s = 0.0;
uniform float depth_bias = 0.006;
uniform float parchment = 0.0;
uniform float fade_far = 400.0;

varying float v_dist;

void vertex() {
	vec4 v = MODELVIEW_MATRIX * vec4(VERTEX, 1.0);
	float d = length(v.xyz);
	v.xyz *= 1.0 - (depth_bias + clamp(d / 1000.0, 0.0, 1.0) * 0.012);
	v_dist = d;
	POSITION = PROJECTION_MATRIX * v;
}

void fragment() {
	float across = min(UV.x, 1.0 - UV.x) * 2.0;    // 0 at the edges, 1 in the middle
	float a = smoothstep(0.0, 0.45, across);
	vec3 col = tint.rgb;
	float rough = 0.9;
	float spec = 0.3;
	if (kind == 0) {
		float flow = cm_noise(vec2(UV.x * 6.0, UV.y * 3.0 - time_s * 0.9));
		float flow2 = cm_noise(vec2(UV.x * 14.0, UV.y * 9.0 - time_s * 1.7));
		col = mix(edge_tint.rgb, tint.rgb, smoothstep(0.0, 0.6, across));
		col *= 0.9 + 0.2 * (flow * 0.6 + flow2 * 0.4);
		rough = mix(0.5, 0.08, smoothstep(0.1, 0.5, across));
		spec = 0.55;
		a = smoothstep(0.0, 0.35, across) * 0.97;
		NORMAL = normalize((VIEW_MATRIX * vec4((flow - 0.5) * 0.25, 1.0, (flow2 - 0.5) * 0.25, 0.0)).xyz);
	} else if (kind == 1 || kind == 2) {
		float grain = cm_noise(vec2(UV.x * 8.0, UV.y * 6.0)) * 0.5 + cm_noise(vec2(UV.x * 30.0, UV.y * 25.0)) * 0.5;
		float rut = 1.0 - abs(sin(UV.x * 3.1416 * 2.0)) * 0.12;
		col = mix(edge_tint.rgb, tint.rgb, smoothstep(0.0, 0.5, across)) * (0.86 + 0.24 * grain) * rut;
		a = smoothstep(0.0, 0.6, across) * tint.a;
	} else {
		float dash = step(0.45, fract(UV.y * 1.2 - time_s * 1.5));
		col = tint.rgb;
		a = smoothstep(0.0, 0.5, across) * mix(0.35, 1.0, dash) * tint.a;
	}
	if (parchment > 0.001) {
		vec3 ink = kind == 0 ? vec3(0.25, 0.38, 0.48) : vec3(0.42, 0.24, 0.14);
		col = mix(col, ink, parchment);
	}
	a *= 1.0 - smoothstep(fade_far * 0.6, fade_far, v_dist);
	ALBEDO = col;
	ALPHA = a;
	ROUGHNESS = rough;
	SPECULAR = spec;
}
