// Wildfire ground glow (fx/wildfire.gd): one projected box per burning cell, its glow timed here
// from (t_ignite, duration) like the flame cards: a warm patchy glow where the fuel has just
// caught, cooling behind the front through patchy dull red into scattered embers, leaving the
// black ash (decals, terrain char). The bright line at the front is wildfire_front. Additive
// light only; flames and smoke draw on top.
// The cells blend into one continuous field: each box weighs its cell with a tent of one cell's
// half-width that sums to 1 over the grid (so neighbours never double up into blobs), and the
// tent is evaluated at a noise-warped position, so the front edge is a ragged line and never the
// cell grid. All noise is in world space (the same pattern under every box).
// Instance: basis x / z = box size, basis y = terrain normal x box height, origin = cell centre.
// INSTANCE_CUSTOM = (t_ignite, duration, seed, peak intensity).
shader_type spatial;
render_mode blend_add, unshaded, depth_draw_never, depth_test_disabled, cull_front, fog_disabled, shadows_disabled;

global uniform float game_time;

uniform sampler2D noise_tex : hint_default_white, filter_linear_mipmap, repeat_enable;
uniform sampler2D depth_tex : hint_depth_texture, filter_nearest;
uniform vec3 hot_color = vec3(1.0, 0.36, 0.07);
uniform vec3 ember_color = vec3(0.55, 0.07, 0.012);
uniform float strength = 1.0;
uniform float cell = 4.0;          // wildfire grid cell (m)

varying flat vec4 v_custom;
varying flat vec4 v_r0;
varying flat vec4 v_r1;
varying flat vec4 v_r2;
varying flat vec3 v_centre;

void vertex() {
	v_custom = INSTANCE_CUSTOM;
	v_centre = MODEL_MATRIX[3].xyz;
	float a = game_time - INSTANCE_CUSTOM.x;
	if (a < -0.5 || a > INSTANCE_CUSTOM.y + 0.5) {
		VERTEX = vec3(0.0);   // idle: no fragments
	}
	mat4 inv = inverse(MODEL_MATRIX);
	v_r0 = vec4(inv[0][0], inv[1][0], inv[2][0], inv[3][0]);
	v_r1 = vec4(inv[0][1], inv[1][1], inv[2][1], inv[3][1]);
	v_r2 = vec4(inv[0][2], inv[1][2], inv[2][2], inv[3][2]);
}

// a partition of unity along one axis: g(1 - |x|) + g(1 - |1 - x|) = 1 between two cell centres
float tent(float x) {
	return smoothstep(0.25, 0.75, 1.0 - abs(x));
}

void fragment() {
	float depth = textureLod(depth_tex, SCREEN_UV, 0.0).r;
	vec4 vp = INV_PROJECTION_MATRIX * vec4(SCREEN_UV * 2.0 - 1.0, depth, 1.0);
	vp.xyz /= vp.w;
	vec3 wp = (INV_VIEW_MATRIX * vec4(vp.xyz, 1.0)).xyz;
	vec4 w4 = vec4(wp, 1.0);
	vec3 lp = vec3(dot(v_r0, w4), dot(v_r1, w4), dot(v_r2, w4));
	if (abs(lp.x) > 0.5 || abs(lp.z) > 0.5 || abs(lp.y) > 0.5) {
		discard;
	}
	// noise-warped tent weight (world space, so every box sees the same warp)
	vec4 nw = texture(noise_tex, wp.xz * 0.02);
	vec4 nf = texture(noise_tex, wp.xz * 0.11 + vec2(0.37, 0.61));
	vec2 warp = (vec2(nw.r, nw.b) - 0.5) * 1.1 + (vec2(nf.b, nf.r) - 0.5) * 0.45;
	vec2 d = (wp.xz - v_centre.xz) / cell + warp;
	float w = tent(d.x) * tent(d.y);
	if (w <= 0.0) {
		discard;
	}
	float a = game_time - v_custom.x;
	float dur = max(v_custom.y, 0.5);
	float fr = clamp(a / dur, 0.0, 1.0);
	// heat: the cell flares as the front arrives and cools fast (the flaming zone is a band)
	float arrive = smoothstep(0.0, 1.0, a);
	float h = arrive * (1.0 - smoothstep(0.0, 0.3, fr));
	vec4 nm = texture(noise_tex, wp.xz * 0.16);                       // ~6 m patches
	vec4 nd = texture(noise_tex, wp.xz * 0.62 + vec2(0.13, 0.29));   // ~1.5 m
	float ns = texture(noise_tex, wp.xz * 1.9 + vec2(0.71, 0.05)).g;  // ~0.5 m cells
	// normalised fbm (R / B are ~N(0.5, 0.13))
	float n = (nm.r - 0.49) * 4.6 + (nd.b - 0.53) * 3.1;
	// flaming ground: orange while hot, breaking up into patches as it cools
	float f1 = smoothstep(-0.25, 0.25, (h - 0.6) * 3.0 + n * 0.8);
	// glowing char behind it: patchy dull red that dies down
	float c = arrive * (1.0 - smoothstep(0.12, 0.6, fr));
	float n2 = (nd.r - 0.49) * 4.6 + (nm.b - 0.53) * 3.1;
	float f2 = c * smoothstep(-0.3, 0.5, n2 + (c - 0.6) * 1.5) * (1.0 - f1);
	// and a few embers to the end
	float sp = smoothstep(0.74, 0.86, ns) * smoothstep(0.08, 0.3, fr) * (1.0 - smoothstep(0.55, 0.95, fr));
	float flick = 0.8 + 0.2 * sin(game_time * (4.0 + nm.b * 3.0) + nd.r * 30.0);
	vec3 col = hot_color * f1 * 0.24 * flick + ember_color * f2 * 0.4 + mix(ember_color, hot_color, 0.3) * sp * 0.9;
	float edge_y = 1.0 - smoothstep(0.25, 0.5, abs(lp.y));
	ALBEDO = col * w * edge_y * clamp(v_custom.w, 0.4, 1.1) * strength;
}
