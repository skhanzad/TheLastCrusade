// Wildfire flame cards (fx/wildfire.gd): one MultiMesh instance per card, 3 per burning 4 m
// cell. Upright camera-facing (cylindrical) sheets of flame: several licking tongues driven
// by upward-scrolling noise, leaning with the wind, black-body HDR colour, sooty tips.
// The burn envelope is computed here from game_time, so the CPU writes a card only when its
// cell ignites or burns out.
// Instance transform: basis x = card width, basis y = max flame height, origin = base.
// INSTANCE_CUSTOM = (t_ignite, duration, seed, peak intensity).
shader_type spatial;
render_mode blend_premul_alpha, unshaded, depth_draw_never, cull_disabled, skip_vertex_transform, fog_disabled, shadows_disabled;

global uniform float game_time;
global uniform vec4 wind;

uniform sampler2D noise_tex : hint_default_white, filter_linear_mipmap, repeat_enable;
uniform sampler2D depth_tex : hint_depth_texture, filter_linear_mipmap;
uniform float intensity = 1.0;
uniform float occlusion = 0.22;
uniform float far_fade = 1500.0;

varying vec4 v_c;
varying float v_env;
varying float v_h;

void vertex() {
	vec3 base = MODEL_MATRIX[3].xyz;
	float w = length(MODEL_MATRIX[0].xyz);
	float hmax = length(MODEL_MATRIX[1].xyz);
	v_c = INSTANCE_CUSTOM;
	float a = game_time - INSTANCE_CUSTOM.x;
	float dur = max(INSTANCE_CUSTOM.y, 0.5);
	float env = smoothstep(0.0, 2.2, a) * (1.0 - smoothstep(dur * 0.55, dur, a));
	// gusts and flare-ups along the front
	float seed = INSTANCE_CUSTOM.z;
	env *= 0.78 + 0.22 * sin(game_time * (1.1 + seed * 0.9) + seed * 37.0) + 0.12 * wind.w;
	env *= INSTANCE_CUSTOM.w;
	v_env = clamp(env, 0.0, 1.4);
	float dist = length(base - CAMERA_POSITION_WORLD);
	float h = hmax * (0.3 + 0.7 * v_env);
	// far away the sheet grows a little so the front still reads as a line of fire
	float grow = 1.0 + smoothstep(250.0, 900.0, dist) * 0.8;
	h *= grow;
	w *= grow;
	v_h = h;
	vec3 right = vec3(INV_VIEW_MATRIX[0].x, 0.0, INV_VIEW_MATRIX[0].z);
	right = length(right) > 1e-4 ? normalize(right) : vec3(1.0, 0.0, 0.0);
	float qy = VERTEX.y + 0.5;                  // 0 base .. 1 top
	vec2 wd = wind.xy * (wind.z + 0.25 * wind.w);
	vec3 lean = vec3(wd.x, 0.0, wd.y) * 0.75 * h * qy * qy;
	// the sheet starts a little under the ground: on slopes its foot never floats in the air
	float sink = min(0.4, h * 0.12);
	vec3 wp = base + right * VERTEX.x * w + vec3(0.0, qy * (h + sink) - sink, 0.0) + lean;
	if (v_env < 0.02 || dist > far_fade) {
		wp = base;
	}
	VERTEX = (VIEW_MATRIX * vec4(wp, 1.0)).xyz;
}

void fragment() {
	float seed = v_c.z;
	float t = game_time;
	float y = 1.0 - UV.y;                        // 0 base .. 1 top
	float x = UV.x * 2.0 - 1.0;
	// slow swirl bends the column, faster turbulence licks the edges (all scrolling upward)
	float n0 = texture(noise_tex, vec2(UV.x * 0.4 + seed * 3.3, y * 0.3 - t * 0.45)).b;
	float xx = x + (n0 - 0.5) * 0.9 * y;
	float n1 = texture(noise_tex, vec2(xx * 0.6 + seed * 7.1, y * 0.7 - t * 1.4)).r;
	float n2 = texture(noise_tex, vec2(xx * 1.4 + seed * 2.9, y * 1.4 - t * 2.6)).a;
	float n3 = texture(noise_tex, vec2(xx * 3.1 + seed * 5.3, y * 2.9 - t * 4.6)).r;
	float turb = n1 * 0.5 + n2 * 0.33 + n3 * 0.17;
	// 2-4 tongues across the card, each with its own pulsing height
	float k = 2.0 + seed * 2.2;
	float u = xx * k * 0.5 + seed * 23.0;
	float hp = texture(noise_tex, vec2(floor(u + 0.5) * 0.37 + seed, t * 0.33)).g;
	float tongue = pow(0.5 + 0.5 * cos(u * 6.28318), 1.3);
	float tip = mix(0.16, 1.0, tongue * (0.3 + 0.7 * hp));
	// the sheet's sides: a ragged, narrowing outline (never the card's straight edge)
	float edge = 1.0 - smoothstep(0.42, 1.0, abs(xx) + (n1 - 0.5) * 0.35 + y * 0.3);
	// distance to the flame edge, torn by turbulence (more so toward the tips)
	float d = (1.0 - y / max(tip, 0.05)) * edge + (turb - 0.5) * (0.3 + 0.8 * y) * edge;
	// the burning bed along the whole width, broken up
	float bed = edge * (1.0 - smoothstep(0.03, 0.2, y)) * (0.55 + 0.7 * n2) - 0.22;
	d = max(d, bed) - (1.0 - edge) * 0.4;
	float flame = smoothstep(0.0, 0.09, d);
	float heat = clamp(d * 1.5, 0.0, 1.0) * (0.6 + 0.45 * v_env) * (1.05 - 0.5 * y);
	vec3 col = mix(vec3(0.4, 0.04, 0.006), vec3(1.5, 0.34, 0.035), smoothstep(0.0, 0.35, heat));
	col = mix(col, vec3(2.1, 0.8, 0.14), smoothstep(0.35, 0.75, heat));
	col = mix(col, vec3(2.5, 1.45, 0.5), smoothstep(0.85, 1.05, heat));
	// no hard bottom edge: dissolve into the grass, soft where the sheet meets the ground
	float bottom = smoothstep(0.02, 0.16, y + (n2 - 0.5) * 0.1);
	float depth = texture(depth_tex, SCREEN_UV).r;
	vec4 vp = INV_PROJECTION_MATRIX * vec4(SCREEN_UV * 2.0 - 1.0, depth, 1.0);
	vp.xyz /= vp.w;
	float soft = clamp((VERTEX.z - vp.z) / 0.6, 0.0, 1.0);
	// cooling tips: dark sooty licks above the bright core
	float soot = smoothstep(0.5, 0.95, y) * (1.0 - smoothstep(0.0, 0.3, heat));
	// a sheet right at the lens would show its flat plane: fade it
	float nearf = smoothstep(0.25 * v_h, 1.2 * v_h + 1.0, -VERTEX.z);
	float a = flame * soft * bottom * nearf * clamp(v_env * 1.6, 0.0, 1.0);
	ALBEDO = col * intensity * a * (1.0 - soot * 0.85);
	ALPHA = a * mix(occlusion, 0.75, soot);
}
