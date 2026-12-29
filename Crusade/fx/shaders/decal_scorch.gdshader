// Projected box decals for scorch marks and craters (same technique as decal_blood).
// INSTANCE_CUSTOM = (t_spawn, ember_seconds, atlas_cell 0..3, seed)
// COLOR           = (opacity, crater depth scale, t_fade_start (<0 none), fade_seconds)
shader_type spatial;
render_mode blend_mix, depth_draw_never, depth_test_disabled, cull_front;

global uniform float game_time;

uniform sampler2D atlas : hint_default_black, filter_linear_mipmap_anisotropic, repeat_disable;
uniform sampler2D noise_tex : hint_default_white, filter_linear_mipmap, repeat_enable;
uniform sampler2D depth_tex : hint_depth_texture, filter_nearest;
uniform sampler2D nr_tex : hint_normal_roughness_texture, filter_nearest;
uniform vec3 soot : source_color = vec3(0.025, 0.022, 0.02);
uniform vec3 earth : source_color = vec3(0.32, 0.25, 0.17);
// generated decal set (fx/decals.gd content mode): albedo+alpha / normal map arrays, layer = cell
uniform bool content = false;
uniform sampler2DArray c_albedo : source_color, filter_linear_mipmap_anisotropic, repeat_disable;
uniform sampler2DArray c_normal : filter_linear_mipmap_anisotropic, repeat_disable;
uniform float c_rough[8];
// 1 = wildfire ash (fx/decals.gd ash layer): fine sparse ember specks that fade fast
uniform float ember_fine = 0.0;

varying flat vec4 v_custom;
varying flat vec4 v_color;
varying flat vec4 v_r0;
varying flat vec4 v_r1;
varying flat vec4 v_r2;
varying flat vec3 v_up;
varying flat vec3 v_ax;
varying flat vec3 v_az;

void vertex() {
	mat4 inv = inverse(MODEL_MATRIX);
	v_r0 = vec4(inv[0][0], inv[1][0], inv[2][0], inv[3][0]);
	v_r1 = vec4(inv[0][1], inv[1][1], inv[2][1], inv[3][1]);
	v_r2 = vec4(inv[0][2], inv[1][2], inv[2][2], inv[3][2]);
	v_up = normalize(MODEL_MATRIX[1].xyz);
	v_ax = normalize(MODEL_MATRIX[0].xyz);
	v_az = normalize(MODEL_MATRIX[2].xyz);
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
	vec3 sn = normalize((INV_VIEW_MATRIX * vec4(textureLod(nr_tex, SCREEN_UV, 0.0).xyz * 2.0 - 1.0, 0.0)).xyz);
	float slope_fade = smoothstep(-0.2, 0.3, dot(sn, v_up));
	vec2 uv = lp.xz + 0.5;
	float cell = v_custom.z;
	vec2 cuv = (vec2(mod(cell, 2.0), floor(cell / 2.0)) + clamp(uv, vec2(0.002), vec2(0.998))) * 0.5;
	vec4 s;
	vec4 ca = vec4(0.0);
	vec2 cuv2 = clamp(uv, vec2(0.002), vec2(0.998));
	if (content) {
		ca = texture(c_albedo, vec3(cuv2, cell));
		// char proxy: dark parts of the authored burn glow while fresh
		float lum = dot(ca.rgb, vec3(0.3, 0.59, 0.11));
		s = vec4(ca.a, 0.5, clamp(1.0 - lum * 3.0, 0.0, 1.0), 1.0);
	} else {
		s = texture(atlas, cuv);
	}
	if (ember_fine > 0.5) {
		// wildfire ash: a soft, ragged, uniformly charred patch (the authored burn decals have
		// crater-like rims that print as dark rings across a burnt field in daylight)
		float rr = length(uv - 0.5) * 2.0;
		float nzz = texture(noise_tex, wp.xz * 0.21 + v_custom.w * 5.0).r;
		s = vec4((1.0 - smoothstep(0.3, 1.0, rr + (nzz - 0.5) * 0.6)) * 0.8, 0.5, 0.85, 1.0);
	}
	float mask = s.r;
	float h = s.g;
	float charv = s.b;
	float fade = 1.0;
	if (v_color.z >= 0.0) {
		fade = 1.0 - clamp((game_time - v_color.z) / max(0.1, v_color.w), 0.0, 1.0);
	}
	float edge_y = 1.0 - smoothstep(0.3, 0.5, abs(lp.y));
	float a = mask * v_color.x * fade * slope_fade * edge_y;
	if (a < 0.004) {
		discard;
	}
	vec2 px = vec2(1.0 / 1024.0, 0.0);
	float hx = texture(atlas, cuv + px.xy).g - texture(atlas, cuv - px.xy).g;
	float hz = texture(atlas, cuv + px.yx).g - texture(atlas, cuv - px.yx).g;
	vec3 wn = ember_fine > 0.5 ? sn : normalize(sn - (v_ax * hx + v_az * hz) * 10.0 * v_color.y);
	float nz = texture(noise_tex, wp.xz * 0.35).r;
	vec3 col = mix(earth * (0.7 + 0.5 * nz), soot * (0.8 + 0.6 * nz), clamp(charv * 1.4, 0.0, 1.0));
	float rough = 0.95;
	if (content && ember_fine < 0.5) {
		vec2 nxy = texture(c_normal, vec3(cuv2, cell)).rg * 2.0 - 1.0;
		vec3 tn = vec3(nxy, sqrt(max(0.0, 1.0 - dot(nxy, nxy))));
		wn = normalize(mix(sn, normalize(v_ax * tn.x - v_az * tn.y + sn * tn.z), mask));
		// fresh soot is blacker than the authored ash; craters (light) are untouched
		col = ca.rgb * mix(1.0, 0.5, charv * v_color.x);
		rough = c_rough[int(cell + 0.5)];
	}
	NORMAL = normalize((VIEW_MATRIX * vec4(wn, 0.0)).xyz);
	LIGHT_VERTEX = vp.xyz;
	ALBEDO = col;
	ROUGHNESS = rough;
	// glowing embers in fresh burns
	float ember_t = max(0.01, v_custom.y);
	float ember = (1.0 - clamp(t / ember_t, 0.0, 1.0)) * smoothstep(0.55, 0.9, charv * nz * 1.6);
	if (ember_fine > 0.5) {
		float life = 1.0 - clamp(t / ember_t, 0.0, 1.0);
		float fine = texture(noise_tex, wp.xz * 1.9 + v_custom.w * 7.0).r * texture(noise_tex, wp.xz * 0.6).r;
		ember = life * life * smoothstep(0.32, 0.56, fine * (0.6 + 0.6 * charv));
	}
	float flick = 0.7 + 0.3 * sin(game_time * 5.0 + wp.x * 3.0 + wp.z * 2.0);
	EMISSION = vec3(2.2, 0.45, 0.06) * ember * flick;
	ALPHA = clamp(a, 0.0, 1.0);
}
