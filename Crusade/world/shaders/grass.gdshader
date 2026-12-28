shader_type spatial;
render_mode cull_disabled, diffuse_burley, specular_disabled;
// GPU-placed grass: one MultiMesh of N*N identity instances; each instance picks a jittered
// cell around the camera, reads height + control maps and scales itself to zero where no
// grass grows (roads, rock, water, fields, burns, cleared building sites).

global uniform float game_time;
global uniform vec4 wind;

uniform sampler2D heightmap : filter_linear, repeat_disable;
uniform sampler2D ctl_a : filter_linear, repeat_disable;
uniform sampler2D ctl_b : filter_linear, repeat_disable;
uniform sampler2D clear_mask : filter_linear, repeat_disable;
uniform float map_half = 768.0;
uniform float hm_size = 1537.0;
uniform int grid = 200;
uniform float spacing = 0.7;
uniform float radius = 70.0;
uniform int biome = 0;
uniform float density_scale = 1.0;
uniform vec3 dry_col : source_color = vec3(0.62, 0.52, 0.32);
uniform vec3 green_col : source_color = vec3(0.32, 0.42, 0.17);

varying vec3 v_col;

float hash12(vec2 p) {
	vec3 p3 = fract(vec3(p.xyx) * 0.1031);
	p3 += dot(p3, p3.yzx + 33.33);
	return fract((p3.x + p3.y) * p3.z);
}

float hmap(vec2 xz) {
	return textureLod(heightmap, (xz + vec2(map_half + 0.5)) / hm_size, 0.0).r;
}

void vertex() {
	int id = INSTANCE_ID;
	vec2 g = vec2(float(id % grid), float(id / grid)) - float(grid) * 0.5;
	vec2 cam = CAMERA_POSITION_WORLD.xz;
	vec2 cell = floor(cam / spacing) + g;
	float h1 = hash12(cell);
	float h2 = hash12(cell + 17.31);
	float h3 = hash12(cell + 41.7);
	vec2 wp = (cell + vec2(h1, h2)) * spacing;
	float d = length(wp - cam);
	vec2 cuv = (wp + vec2(map_half + 1.0)) / (map_half * 2.0 + 2.0);
	vec4 ca = textureLod(ctl_a, cuv, 0.0);
	vec4 cb = textureLod(ctl_b, cuv, 0.0);
	float clr = textureLod(clear_mask, cuv, 0.0).r;
	float fert = cb.a;
	float dens = smoothstep(0.08, 0.5, fert) * (1.0 - smoothstep(0.2, 0.5, ca.r)) * (1.0 - smoothstep(0.15, 0.45, cb.g));
	dens *= 1.0 - smoothstep(0.2, 0.6, ca.g) * 0.8;
	dens *= 1.0 - smoothstep(0.1, 0.4, ca.a);
	dens *= 1.0 - clr;
	if (biome == 1) {
		dens *= smoothstep(0.25, 0.6, ca.b);
	}
	dens *= density_scale;
	float inside = step(abs(wp.x), map_half - 1.0) * step(abs(wp.y), map_half - 1.0);
	float fade = 1.0 - smoothstep(radius * 0.55, radius, d);
	float keep = step(h3, dens) * inside;
	float s = keep * fade * mix(0.65, 1.25, h1 * h2) * (0.6 + 0.6 * dens);
	float ang = h3 * 6.2831;
	mat2 rot = mat2(vec2(cos(ang), sin(ang)), vec2(-sin(ang), cos(ang)));
	vec3 v = VERTEX * s;
	v.xz = rot * v.xz;
	float tip = 1.0 - UV.y;
	float ph = dot(wp, vec2(0.21, 0.37));
	float sway = (sin(game_time * 2.2 + ph) * 0.5 + 0.5 * sin(game_time * 3.7 + ph * 1.3)) * (0.08 + wind.z * 0.18) + wind.w * 0.15;
	v.xz += wind.xy * sway * tip * tip * s;
	float hy = hmap(wp);
	VERTEX = vec3(wp.x, hy, wp.y) + v;
	float wet = clamp(ca.b, 0.0, 1.0);
	float g_mix = biome == 1 ? smoothstep(0.5, 0.85, wet) : smoothstep(0.42, 0.75, wet + (h2 - 0.5) * 0.15);
	vec3 c = mix(dry_col, green_col, g_mix) * mix(0.8, 1.15, h1);
	// a few flowers / thistle heads
	if (h2 > 0.985 && biome != 1) {
		c = mix(c, h1 > 0.5 ? vec3(0.85, 0.72, 0.18) : vec3(0.55, 0.32, 0.6), tip);
	}
	v_col = c;
	NORMAL = normalize(vec3(0.0, 1.0, 0.0) + vec3(v.x, 0.0, v.z) * 0.3);
}

void fragment() {
	float tip = 1.0 - UV.y;
	ALBEDO = v_col * COLOR.rgb * mix(0.72, 1.05, tip);
	ROUGHNESS = 0.9;
	BACKLIGHT = v_col * 0.4;
	AO = mix(0.75, 1.0, tip);
	AO_LIGHT_AFFECT = 0.5;
}
