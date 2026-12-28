// Projected box decals drawn by one MultiMesh (thousands of decals, one draw call).
// Each instance is a unit box (-0.5..0.5) scaled/rotated onto the ground: local Y is the
// projection axis. The fragment reconstructs the opaque surface from the depth buffer,
// projects it into the box and samples the blood atlas. Lighting runs at the surface
// (LIGHT_VERTEX) so blood is shaded, shadowed and glossy like a real wet film.
// INSTANCE_CUSTOM = (t_spawn, grow_seconds, atlas_cell, seed)
// COLOR           = (opacity, oxidise_seconds, t_fade_start (<0 none), fade_seconds)
shader_type spatial;
render_mode blend_mix, depth_draw_never, depth_test_disabled, cull_front, specular_schlick_ggx;

global uniform float game_time;

uniform sampler2D atlas : hint_default_black, filter_linear_mipmap_anisotropic, repeat_disable;
uniform sampler2D depth_tex : hint_depth_texture, filter_nearest;
uniform sampler2D nr_tex : hint_normal_roughness_texture, filter_nearest;
uniform vec3 fresh_thin : source_color = vec3(0.34, 0.02, 0.016);
uniform vec3 fresh_thick : source_color = vec3(0.19, 0.01, 0.008);
uniform vec3 old_thin : source_color = vec3(0.22, 0.09, 0.07);
uniform vec3 old_thick : source_color = vec3(0.09, 0.035, 0.025);
uniform float slope_min = 0.35;   // fade on surfaces steeper than this (cos)
// generated decal set (fx/decals.gd content mode): albedo+alpha / normal map arrays, layer = cell
uniform bool content = false;
uniform sampler2DArray c_albedo : source_color, filter_linear_mipmap_anisotropic, repeat_disable;
uniform sampler2DArray c_normal : filter_linear_mipmap_anisotropic, repeat_disable;
uniform float c_rough[16];

varying flat vec4 v_custom;
varying flat vec4 v_color;
varying flat vec4 v_r0;
varying flat vec4 v_r1;
varying flat vec4 v_r2;
varying flat vec3 v_up;
varying flat vec3 v_ax;
varying flat vec3 v_az;
varying flat float v_h;

void vertex() {
	mat4 inv = inverse(MODEL_MATRIX);
	v_r0 = vec4(inv[0][0], inv[1][0], inv[2][0], inv[3][0]);
	v_r1 = vec4(inv[0][1], inv[1][1], inv[2][1], inv[3][1]);
	v_r2 = vec4(inv[0][2], inv[1][2], inv[2][2], inv[3][2]);
	v_up = normalize(MODEL_MATRIX[1].xyz);
	v_ax = normalize(MODEL_MATRIX[0].xyz);
	v_az = normalize(MODEL_MATRIX[2].xyz);
	v_h = length(MODEL_MATRIX[1].xyz);
	v_custom = INSTANCE_CUSTOM;
	v_color = COLOR;
}

void fragment() {
	float depth = textureLod(depth_tex, SCREEN_UV, 0.0).r;
	vec4 vp = INV_PROJECTION_MATRIX * vec4(SCREEN_UV * 2.0 - 1.0, depth, 1.0);
	vp.xyz /= vp.w;
	vec3 wp = (INV_VIEW_MATRIX * vec4(vp.xyz, 1.0)).xyz;
	vec4 w4 = vec4(wp, 1.0);
	vec3 lp = vec3(dot(v_r0, w4), dot(v_r1, w4), dot(v_r2, w4));
	if (abs(lp.x) > 0.5 || abs(lp.y) > 0.5 || abs(lp.z) > 0.5) {
		discard;
	}
	float t = game_time - v_custom.x;
	if (t < 0.0) {
		discard;
	}
	vec4 nr = textureLod(nr_tex, SCREEN_UV, 0.0);
	vec3 sn_view = normalize(nr.xyz * 2.0 - 1.0);
	vec3 sn = normalize((INV_VIEW_MATRIX * vec4(sn_view, 0.0)).xyz);
	float facing = dot(sn, v_up);
	float slope_fade = smoothstep(slope_min, slope_min + 0.25, facing);
	// only a thin film over the ground: bodies lying in the pool and boots get the rim,
	// not the whole corpse
	slope_fade *= 1.0 - smoothstep(0.05, 0.16, lp.y * v_h);

	vec2 uv = lp.xz + 0.5;
	float cell = v_custom.z;
	vec2 cuv = (vec2(mod(cell, 4.0), floor(cell / 4.0)) + clamp(uv, vec2(0.002), vec2(0.998))) * 0.25;
	vec4 s;
	vec4 ca = vec4(0.0);
	if (content) {
		ca = texture(c_albedo, vec3(clamp(uv, vec2(0.002), vec2(0.998)), cell));
		// thickness proxy: opaque and central -> the pool grows outward from its middle
		float th = clamp(ca.a * (1.2 - length(uv - 0.5) * 1.5), 0.0, 1.0);
		s = vec4(ca.a, th, 0.5, 1.0);
	} else {
		s = texture(atlas, cuv);
	}
	float mask = s.r;
	float thick = s.g;

	// growth: the pool spreads outward from the thick centre
	float g = clamp(t / max(0.01, v_custom.y), 0.0, 1.0);
	g = 1.0 - (1.0 - g) * (1.0 - g);
	float reach = mix(1.02, -0.02, g);
	float grown = smoothstep(reach, reach - 0.08, 1.0 - thick * 0.98 - mask * 0.02);
	if (g >= 0.999) {
		grown = 1.0;
	}
	float cov = mask * grown;

	// oxidation: bright wet red -> dark brown-black, wet -> matte; thin edges dry first
	float ox_t = max(1.0, v_color.y);
	float ox = clamp(t / ox_t, 0.0, 1.0);
	float ox_edge = clamp(ox * (1.6 - thick), 0.0, 1.0);
	vec3 fresh = mix(fresh_thin, fresh_thick, smoothstep(0.0, 0.7, thick));
	vec3 old = mix(old_thin, old_thick, smoothstep(0.0, 0.7, thick));
	vec3 col = mix(fresh, old, ox_edge);
	col *= 0.85 + 0.3 * s.b;
	if (content) {
		// authored detail (clots, streaks) on the tuned blood palette: the generated albedo is
		// lit-looking crimson that reads as paint in full sun
		float detail = clamp(ca.r / 0.09, 0.45, 1.5);
		col *= detail * mix(vec3(1.0), ca.rgb / max(vec3(0.001), vec3(ca.r)), 0.25);
	}

	// fade-out (recycled slots)
	float fade = 1.0;
	if (v_color.z >= 0.0) {
		fade = 1.0 - clamp((game_time - v_color.z) / max(0.1, v_color.w), 0.0, 1.0);
	}
	float edge_y = 1.0 - smoothstep(0.32, 0.5, abs(lp.y));
	float a = cov * v_color.x * fade * slope_fade * edge_y;
	if (a < 0.004) {
		discard;
	}
	// normal: thick blood is a level film with a meniscus at the rim; thin blood follows the ground
	vec2 px = vec2(1.0 / 2048.0, 0.0);
	float tx = texture(atlas, cuv + px.xy).g - texture(atlas, cuv - px.xy).g;
	float tz = texture(atlas, cuv + px.yx).g - texture(atlas, cuv - px.yx).g;
	vec3 film = normalize(v_up - (v_ax * tx + v_az * tz) * 6.0);
	vec3 wn = normalize(mix(sn, film, smoothstep(0.05, 0.4, thick) * (1.0 - ox * 0.5)));
	float rough = mix(mix(0.22, 0.42, 1.0 - thick), 0.75, ox_edge);
	float alpha = clamp(a * mix(0.55, 1.0, smoothstep(0.0, 0.35, thick)), 0.0, 1.0);
	if (content) {
		// OpenGL normal map (+Y = image up = -v); BC5 keeps only RG
		vec2 nxy = texture(c_normal, vec3(clamp(uv, vec2(0.002), vec2(0.998)), cell)).rg * 2.0 - 1.0;
		vec3 tn = vec3(nxy, sqrt(max(0.0, 1.0 - dot(nxy, nxy))));
		wn = normalize(mix(sn, normalize(v_ax * tn.x - v_az * tn.y + sn * tn.z), mask * (1.0 - ox * 0.4)));
		rough = mix(c_rough[int(cell + 0.5)], 0.75, ox_edge);
		alpha = clamp(a, 0.0, 1.0);
	}
	NORMAL = normalize((VIEW_MATRIX * vec4(wn, 0.0)).xyz);
	LIGHT_VERTEX = vp.xyz;
	ALBEDO = col;
	ROUGHNESS = rough;
	SPECULAR = 0.35;
	ALPHA = alpha;
}
