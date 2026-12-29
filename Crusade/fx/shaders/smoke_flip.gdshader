// Smoke puffs (SMOKE particle channel) from a simulated, path-traced smoke flipbook
// (Mantaflow + Cycles, fx/textures/flipbooks/smoke_*.png): the puff billows as it ages and is lit
// with 4-way light maps (how the real volume looked lit from the right, top, left and bottom), so
// the sun lights its sunward side, the fire lights below glow orange on its underside and the far
// side stays in its own shadow. Ambient light is shadowed in the dense core (AO).
// Particle data: COLOR = albedo + opacity, INSTANCE_CUSTOM = (age, size, seed, fire glow).
shader_type spatial;
render_mode blend_mix, depth_draw_never, cull_disabled, skip_vertex_transform, shadows_disabled, specular_disabled;

#include "res://fx/shaders/flipbook.gdshaderinc"

global uniform float game_time;

uniform sampler2D light_tex : hint_default_white, filter_linear_mipmap, repeat_disable;
uniform sampler2D dens_tex : hint_default_white, filter_linear_mipmap, repeat_disable;
uniform sampler2D depth_tex : hint_depth_texture, filter_linear_mipmap;
uniform vec2 flip_px = vec2(256.0, 256.0);
uniform float frame_first = 10.0;
uniform float frame_last = 63.0;
uniform float frame_pow = 0.55;       // billow fast when young, slowly later
uniform float frame_scale = 1.6;      // sprite size / particle size
uniform float alpha_scale = 1.0;
uniform float fade_in = 0.03;
uniform float fade_out = 0.5;
uniform float soft_distance = 0.5;
uniform float spin_rate = 0.12;
uniform float wrap = 0.25;            // light wrapping round the puff
uniform float transmit = 0.6;         // light from behind shining through thin smoke
uniform vec3 glow_color = vec3(1.6, 0.55, 0.14);
uniform float glow_window = 0.035;
uniform float under_glow = 0.18;      // warm underside of the lower plume (x fire glow param)
uniform float under_window = 0.2;     // share of the puff's life it keeps it

varying vec4 v_custom;
varying float v_ang;
varying vec4 v_lm;
varying float v_dens;

void vertex() {
	vec3 c = MODEL_MATRIX[3].xyz;
	float size = INSTANCE_CUSTOM.y * frame_scale;
	float seed = INSTANCE_CUSTOM.z;
	float ang = (seed - 0.5) * 0.6 + (seed - 0.5) * INSTANCE_CUSTOM.x * spin_rate * 6.0;
	vec2 q = VERTEX.xy;
	float cs = cos(ang);
	float sn = sin(ang);
	q = vec2(q.x * cs - q.y * sn, q.x * sn + q.y * cs);
	vec3 vc = (VIEW_MATRIX * vec4(c, 1.0)).xyz;
	VERTEX = vc + vec3(q * size, 0.0);
	NORMAL = vec3(0.0, 0.0, 1.0);
	v_custom = INSTANCE_CUSTOM;
	v_ang = ang;
}

void fragment() {
	float seed = v_custom.z;
	float age = v_custom.x;
	vec2 uv = vec2(fract(seed * 13.37) > 0.5 ? 1.0 - UV.x : UV.x, UV.y);
	vec2 dx = dFdx(uv);
	vec2 dy = dFdy(uv);
	float frame = mix(frame_first, frame_last, pow(clamp(age, 0.0, 1.0), frame_pow)) + fract(seed * 5.3) * 6.0;
	vec4 lm = fb_sample(light_tex, uv, frame, false, flip_px, dx, dy);
	float dens = fb_sample(dens_tex, uv, frame, false, flip_px, dx, dy).r;
	// a mirrored puff swaps its left and right light maps
	if (fract(seed * 13.37) > 0.5) {
		lm = lm.bgra;
	}
	v_lm = lm;
	v_dens = dens;
	float fade = smoothstep(0.0, fade_in, age) * (1.0 - smoothstep(1.0 - fade_out, 1.0, age));
	float soft = fb_soft(depth_tex, SCREEN_UV, VERTEX.z, INV_PROJECTION_MATRIX, soft_distance * v_custom.y);
	ALBEDO = COLOR.rgb;
	ROUGHNESS = 1.0;
	NORMAL = vec3(0.0, 0.0, 1.0);
	float avg = dot(lm, vec4(0.25));
	AO = mix(0.35, 1.0, clamp(avg * 1.4, 0.0, 1.0));
	AO_LIGHT_AFFECT = 0.0;
	// fire light from below: hot just above the flames, then a warm underside on the lower
	// plume (bottom light map), so a column over a fire glows at its foot from far away
	float glow = v_custom.w * ((1.0 - smoothstep(0.0, glow_window, age)) + under_glow * (1.0 - smoothstep(0.0, under_window, age)) * lm.a);
	EMISSION = glow_color * glow * dens * (0.3 + 0.7 * lm.a);
	ALPHA = clamp(dens * COLOR.a * fade * soft * alpha_scale, 0.0, 1.0);
}

void light() {
	// light direction in the sprite's own (rotated) frame
	float cs = cos(v_ang);
	float sn = sin(v_ang);
	float lx = dot(LIGHT.xy, vec2(cs, sn));
	float ly = dot(LIGHT.xy, vec2(-sn, cs));
	float lz = LIGHT.z;
	vec4 m = v_lm;
	float side = max(lx, 0.0) * m.r + max(ly, 0.0) * m.g + max(-lx, 0.0) * m.b + max(-ly, 0.0) * m.a;
	float avg = dot(m, vec4(0.25));
	float front = max(lz, 0.0) * mix(avg, max(max(m.r, m.g), max(m.b, m.a)), 0.5);
	float back = max(-lz, 0.0) * transmit * (1.0 - v_dens) * (0.4 + avg);
	float l = (side + front + back) * (1.0 - wrap) + wrap * avg;
	DIFFUSE_LIGHT += LIGHT_COLOR * ATTENUATION * l / PI;     // (times ALBEDO after light())
}
