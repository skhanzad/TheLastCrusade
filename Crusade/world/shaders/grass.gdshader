shader_type spatial;
render_mode cull_disabled, diffuse_burley, specular_schlick_ggx;
// GPU-placed ground cover: one MultiMesh of N*N identity instances; each instance picks a
// jittered cell around the camera, reads height + control maps and scales itself to zero
// where nothing grows (roads, rock, water, fields, burns, cleared building sites).
//   mode 0  grass tussocks (PM.grass_clump): clumped by value noise so bare soil shows
//           between swards; straw / bleached / sage / olive, greener towards water
//   mode 1  summer forbs (PM.forbs): thistle, wild fennel, fleabane, seed heads
//   mode 2  pebbles and small stones (PM.pebbles): more on stony, rocky and red ground
// Meshes with several variants carry the variant id in UV2.x; the instance hash picks one
// and collapses the others.

global uniform float game_time;
global uniform vec4 wind;

uniform sampler2D heightmap : filter_linear, repeat_disable;
uniform sampler2D ctl_a : filter_linear, repeat_disable;
uniform sampler2D ctl_b : filter_linear, repeat_disable;
uniform sampler2D clear_mask : filter_linear, repeat_disable;
uniform sampler2D macro_noise : filter_linear_mipmap, repeat_enable;
uniform float map_half = 768.0;
uniform float hm_size = 1537.0;
uniform int grid = 200;
uniform float spacing = 0.7;
uniform float radius = 70.0;
uniform int biome = 0;
uniform int mode = 0;
uniform int variants = 1;
uniform float density_scale = 1.0;
uniform float size_scale = 1.0;
uniform float seed_offset = 0.0;

varying vec3 v_col;
varying float v_tip;
varying float v_kind;

float hash12(vec2 p) {
	vec3 p3 = fract(vec3(p.xyx) * 0.1031);
	p3 += dot(p3, p3.yzx + 33.33);
	return fract((p3.x + p3.y) * p3.z);
}

float vnoise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	return mix(mix(hash12(i), hash12(i + vec2(1.0, 0.0)), f.x), mix(hash12(i + vec2(0.0, 1.0)), hash12(i + vec2(1.0, 1.0)), f.x), f.y);
}

float hmap(vec2 xz) {
	return textureLod(heightmap, (xz + vec2(map_half + 0.5)) / hm_size, 0.0).r;
}

vec3 lin(vec3 c) {
	return c * c * (c * 0.3 + 0.7);   // cheap sRGB -> linear
}

void vertex() {
	int id = INSTANCE_ID;
	vec2 g = vec2(float(id % grid), float(id / grid)) - float(grid) * 0.5;
	vec2 cam = CAMERA_POSITION_WORLD.xz;
	vec2 cell = floor(cam / spacing) + g;
	vec2 sc = cell + seed_offset;
	float h1 = hash12(sc);
	float h2 = hash12(sc + 17.31);
	float h3 = hash12(sc + 41.7);
	float h4 = hash12(sc + 73.13);
	vec2 wp = (cell + vec2(h1, h2)) * spacing;
	float d = length(wp - cam);
	vec2 cuv = (wp + vec2(map_half + 1.0)) / (map_half * 2.0 + 2.0);
	vec4 ca = textureLod(ctl_a, cuv, 0.0);
	vec4 cb = textureLod(ctl_b, cuv, 0.0);
	float clr = textureLod(clear_mask, cuv, 0.0).r;
	vec4 m2 = textureLod(macro_noise, wp / 410.0 + vec2(0.31, 0.17), 0.0);
	vec4 m1 = textureLod(macro_noise, wp / 2300.0, 0.0);
	float fert = cb.a;
	float wet = clamp(ca.b, 0.0, 1.0);
	float road = ca.r;
	float rock = cb.g;
	// shared exclusions: water/burn/cleared/outside
	float inside = step(abs(wp.x), map_half - 1.0) * step(abs(wp.y), map_half - 1.0);
	float base_ok = inside * (1.0 - clr) * (1.0 - smoothstep(0.1, 0.4, ca.a));
	// patchiness: tussock swards with bare soil between (coherent at 2-12 m)
	float patchy = vnoise(wp / 2.6) * 0.55 + vnoise(wp / 9.0 + 7.3) * 0.45;
	// garrigue / terra rossa patches (same macro noise as the terrain shader)
	float gar = smoothstep(0.5, 0.64, m2.r * 0.55 + m1.b * 0.45);
	float rossa = smoothstep(0.54, 0.72, m2.g * 0.6 + m1.g * 0.4);

	float dens;
	float s;
	if (mode == 0) {
		dens = smoothstep(0.06, 0.45, fert) * (1.0 - smoothstep(0.2, 0.5, road)) * (1.0 - smoothstep(0.15, 0.45, rock));
		dens *= 1.0 - smoothstep(0.2, 0.6, ca.g) * 0.85;
		dens *= smoothstep(0.16, 0.5, patchy + wet * 0.35 + fert * 0.15 - rossa * 0.1 - gar * 0.1);
		if (biome == 1) {
			dens *= smoothstep(0.25, 0.6, wet);
		}
		s = mix(0.6, 1.25, h1 * h2) * (0.65 + 0.55 * smoothstep(0.0, 0.8, dens)) * (1.0 + smoothstep(0.55, 0.95, wet) * 0.7);
	} else if (mode == 1) {
		dens = smoothstep(0.05, 0.3, fert) * (1.0 - smoothstep(0.1, 0.4, road)) * (1.0 - smoothstep(0.3, 0.6, rock));
		dens *= (1.0 - smoothstep(0.2, 0.6, ca.g)) * smoothstep(0.35, 0.7, vnoise(wp / 14.0 + 3.1));
		dens *= biome == 1 ? 0.1 : (0.35 + gar * 0.25);
		s = mix(0.7, 1.2, h1);
	} else {
		// stones: limestone ground is stony nearly everywhere except lush grass and fields
		dens = 0.35 + rock * 1.2 + gar * 0.35 + rossa * 0.3 + smoothstep(0.3, 0.9, road) * 0.25;
		dens *= (1.0 - smoothstep(0.55, 0.9, wet) * 0.7) * (1.0 - smoothstep(0.3, 0.7, ca.g) * 0.8);
		dens *= 1.0 - smoothstep(0.7, 1.0, road) * 0.9;
		dens *= smoothstep(0.25, 0.6, vnoise(wp / 4.0 + 11.0) + rock * 0.4);
		s = mix(0.45, 1.25, h1 * h1) * (1.0 + rock * 0.8) * (1.0 - smoothstep(0.6, 0.95, wet) * 0.4);
	}
	dens *= density_scale * base_ok;
	float fade = 1.0 - smoothstep(radius * 0.55, radius, d);
	float keep = step(h3, dens);
	s *= keep * fade * size_scale;
	if (variants > 1) {
		float vsel = floor(h4 * float(variants));
		if (mode == 1) {
			// thistle 30 %, fennel 14 %, fleabane 28 %, seed heads 28 %
			vsel = h4 < 0.3 ? 0.0 : (h4 < 0.44 ? 1.0 : (h4 < 0.72 ? 2.0 : 3.0));
		}
		s *= step(abs(UV2.x - vsel), 0.5);
	}
	// distance thinning: short grass blades drop out first (tall culms carry the silhouette)
	if (mode == 0) {
		float thin = smoothstep(radius * 0.35, radius * 0.95, d);
		s *= step(thin * 0.85, COLOR.a);
	}
	float ang = h3 * 61.0 + h4 * 6.2831;
	mat2 rot = mat2(vec2(cos(ang), sin(ang)), vec2(-sin(ang), cos(ang)));
	vec3 v = VERTEX * s;
	v.xz = rot * v.xz;
	vec3 nrm = NORMAL;
	nrm.xz = rot * nrm.xz;
	// wind weight: blade tips (UV.y) for grass, height above the root for forbs
	float tip = mode == 0 ? 1.0 - UV.y : clamp(VERTEX.y / 1.2, 0.0, 1.0);
	if (mode != 2) {
		// wind: rolling gust waves travel across the sward, plus per-clump flutter
		vec2 wd = wind.xy;
		float wave = sin(dot(wp, wd) * 0.32 - game_time * 1.7 + vnoise(wp / 13.0) * 3.0) * 0.5 + 0.5;
		float fl = sin(game_time * (3.2 + h1 * 2.0) + h2 * 30.0);
		float bend = (0.05 + wind.z * 0.22) * (0.35 + 0.65 * wave) + wind.w * 0.18 * wave + fl * 0.035;
		float hgt = max(v.y, 0.0);
		v.xz += wd * bend * tip * tip * hgt * 1.4;
		v.y -= bend * bend * tip * tip * hgt * 0.5;
	}
	float hy = hmap(wp);
	VERTEX = vec3(wp.x, hy - (mode == 2 ? 0.03 : 0.0), wp.y) + v;

	vec3 c;
	if (mode == 0) {
		// spatially coherent hue: golden straw, bleached, grey-sage; olive to fresh green by water
		float hue = vnoise(wp / 7.0 + 3.1);
		vec3 straw = lin(vec3(0.71, 0.58, 0.34));
		vec3 bleach = lin(vec3(0.79, 0.72, 0.55));
		vec3 sage = lin(vec3(0.53, 0.55, 0.42));
		vec3 olive = lin(vec3(0.42, 0.46, 0.25));
		vec3 fresh = lin(vec3(0.27, 0.42, 0.13));
		vec3 dry = mix(mix(straw, bleach, smoothstep(0.35, 0.85, h4)), sage, smoothstep(0.5, 0.75, hue) * 0.85);
		dry = mix(dry, olive, smoothstep(0.7, 0.95, hue * 0.6 + fert * 0.5) * 0.5);
		float gm = biome == 1 ? smoothstep(0.5, 0.85, wet) : smoothstep(0.45, 0.85, wet + (h2 - 0.5) * 0.2);
		c = mix(dry, mix(olive, fresh, smoothstep(0.75, 0.95, wet)), gm);
		// blade: shade, bleached dry tips on some blades
		c *= mix(0.82, 1.1, COLOR.r);
		c = mix(c, bleach * 1.05, tip * tip * COLOR.g * 0.6 * (1.0 - gm * 0.7));
	} else if (mode == 1) {
		c = lin(COLOR.rgb) * mix(0.85, 1.1, h1);
	} else {
		// pale limestone, grey, flint and rust-stained stones
		vec3 lime = lin(vec3(0.74, 0.71, 0.64));
		vec3 grey = lin(vec3(0.52, 0.51, 0.48));
		vec3 rust = lin(vec3(0.56, 0.4, 0.3));
		c = h1 < 0.6 ? lime : (h1 < 0.9 ? grey : rust);
		c *= COLOR.r * mix(0.85, 1.08, h2);
	}
	v_col = c;
	v_tip = tip;
	v_kind = float(mode);
	// soften towards up so swards are lit like a canopy (no black blade backs)
	NORMAL = normalize(mix(nrm, vec3(0.0, 1.0, 0.0), mode == 2 ? 0.15 : 0.55));
}

void fragment() {
	if (!FRONT_FACING) {
		NORMAL = -NORMAL;
	}
	if (v_kind < 0.5) {
		ALBEDO = v_col * mix(0.62, 1.0, smoothstep(0.0, 0.6, v_tip));
		BACKLIGHT = v_col * 0.45;
		ROUGHNESS = 0.72;
		SPECULAR = 0.28;
		AO = mix(0.6, 1.0, smoothstep(0.0, 0.5, v_tip));
		AO_LIGHT_AFFECT = 0.35;
	} else if (v_kind < 1.5) {
		ALBEDO = v_col;
		BACKLIGHT = v_col * 0.3;
		ROUGHNESS = 0.8;
		SPECULAR = 0.2;
	} else {
		ALBEDO = v_col;
		ROUGHNESS = 0.9;
		SPECULAR = 0.3;
	}
}
