shader_type spatial;
render_mode cull_disabled, diffuse_burley, specular_schlick_ggx;
// GPU-placed ground cover: one MultiMesh of N*N identity instances; each instance picks a
// jittered cell of a grid centred on the camera's ground focus (the point it looks at,
// so RTS views get grass where they look), reads height + control maps and scales
// itself to zero where nothing grows (roads, rock, water, burns, cleared building sites).
// Green season: lush, dense knee-high grass in the valleys, flats and along water, thinner
// straw-and-sage tussocks on the dry hill slopes (same weights as terrain.gdshader), and
// crop rows (young wheat / ripening barley) in the fields.
//   mode 0  grass clumps (PM.grass_clump): near layer (dense, fine blades) or mid layer
//           (`inner` > 0: coarser clumps, faded in outside the near layer)
//   mode 1  weeds and flowers (PM.forbs): thistle, fennel, crown daisy, dock, plantain,
//           anemone, mallow, chamomile, picked by habitat
//   mode 2  pebbles and small stones (PM.pebbles): more on stony, dry and red ground
//   mode 3  reed beds (PM.reeds): common reed, bulrush, papyrus (marsh), sedge tussocks on
//           wet banks, mud fringes and in standing marsh water up to ~0.75 m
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
uniform float inner = 0.0;        // mid layer: radius of the near layer it surrounds
uniform vec2 thin_range = vec2(14.0, 60.0);   // distance thinning of short blades
uniform vec2 above_fade = vec2(100000.0, 100001.0);   // camera height (m above ground) where the layer shrinks away
uniform int biome = 0;
uniform int mode = 0;
uniform int variants = 1;
uniform float density_scale = 1.0;
uniform float size_scale = 1.0;
uniform float seed_offset = 0.0;
uniform float water_level = -1000.0;   // standing water (marsh / sea)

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
	// grid centre: where the camera looks at the ground (limited shift)
	vec3 cam3 = CAMERA_POSITION_WORLD;
	vec3 fwd = -INV_VIEW_MATRIX[2].xyz;
	float above = max(cam3.y - hmap(cam3.xz), 0.0);
	vec2 shift = fwd.xz * (above / max(-fwd.y, 0.25));
	float sl = length(shift);
	shift *= sl > radius * 0.85 ? radius * 0.85 / sl : 1.0;
	vec2 focus = cam3.xz + shift;
	vec2 cell = floor(focus / spacing) + g;
	vec2 sc = cell + seed_offset;
	float h1 = hash12(sc);
	float h2 = hash12(sc + 17.31);
	float h3 = hash12(sc + 41.7);
	float h4 = hash12(sc + 73.13);
	vec2 wp = (cell + vec2(h1, h2)) * spacing;
	vec2 cuv = (wp + vec2(map_half + 1.0)) / (map_half * 2.0 + 2.0);
	vec4 ca = textureLod(ctl_a, cuv, 0.0);
	// reeds only grow on wet ground: skip the rest for the (many) dry cells
	if (mode == 3 && ca.b < 0.74) {
		VERTEX = vec3(0.0);
	} else {
		vec4 cb = textureLod(ctl_b, cuv, 0.0);
		float clr = textureLod(clear_mask, cuv, 0.0).r;
		vec4 m2 = textureLod(macro_noise, wp / 410.0 + vec2(0.31, 0.17), 0.0);
		vec4 m1 = textureLod(macro_noise, wp / 2300.0, 0.0);
		float hy = hmap(wp);
		float slope = clamp(length(vec2(hmap(wp + vec2(2.0, 0.0)) - hy, hmap(wp + vec2(0.0, 2.0)) - hy)) * 0.5, 0.0, 1.0);
		float fert = cb.a;
		float wet = clamp(ca.b, 0.0, 1.0);
		float road = ca.r;
		float rock = cb.g;
		float field = ca.g;
		// shared exclusions: water/burn/cleared/outside
		float inside = step(abs(wp.x), map_half - 1.0) * step(abs(wp.y), map_half - 1.0);
		float base_ok = inside * (1.0 - clr) * (1.0 - smoothstep(0.1, 0.4, ca.a));
		// patchiness (coherent at 2-12 m)
		float patchy = vnoise(wp / 2.6) * 0.55 + vnoise(wp / 9.0 + 7.3) * 0.45;
		// macro patches shared with terrain.gdshader: garrigue, terra rossa, lush vs dry hills
		float gar = smoothstep(0.5, 0.64, m2.r * 0.55 + m1.b * 0.45 + slope * 0.7);
		float rossa = smoothstep(0.54, 0.72, m2.g * 0.6 + m1.g * 0.4);
		float gw = wet + (m1.r - 0.5) * 0.3 + (m2.b - 0.5) * 0.22;
		float hill_dry = clamp(smoothstep(0.14, 0.34, slope) + smoothstep(0.66, 0.84, m1.g * 0.6 + m2.r * 0.4) * 0.6, 0.0, 1.0);
		float green = biome == 1 ? smoothstep(0.5, 0.85, wet) : max(smoothstep(0.04, 0.3, gw) * (1.0 - hill_dry * 0.8) * (1.0 - gar * 0.4), smoothstep(0.45, 0.75, gw));
		if (biome == 4) {
			green = max(green, smoothstep(0.3, 0.55, wet) * (1.0 - hill_dry * 0.5));   // marsh: lush wet meadow
		}
		// fields: same per-field type hash as the terrain mosaic
		float fsel = fract(sin(floor(cb.r * 255.0 + 0.5) * 12.9898) * 43758.5453);
		float crop = smoothstep(0.55, 0.8, field) * ((fsel >= 0.3 && fsel < 0.55) ? 0.0 : 1.0);

		float dens;
		float s;
		bool rows = false;
		if (mode == 0) {
			dens = smoothstep(0.04, 0.3, fert + green * 0.3) * (1.0 - smoothstep(0.2, 0.5, road)) * (1.0 - smoothstep(0.15, 0.45, rock));
			// lush ground is a closed sward; dry slopes are patchy tussocks with bare soil
			float cov = mix(smoothstep(0.16, 0.5, patchy + wet * 0.35 + fert * 0.15 - rossa * 0.1 - gar * 0.1), smoothstep(-0.25, 0.3, patchy), green);
			dens *= cov;
			if (biome == 1) {
				dens *= smoothstep(0.25, 0.6, wet);
			}
			// fields: crop rows instead of the wild sward (ploughed strips stay bare)
			dens = mix(dens, crop, smoothstep(0.4, 0.7, field));
			rows = crop > 0.5 && fsel < 0.75;
			s = mix(0.65, 1.2, h1 * h2) * mix(0.75, 1.25, green) * (0.7 + 0.45 * smoothstep(0.0, 0.8, dens)) * (1.0 + smoothstep(0.6, 0.95, wet) * 0.35);
		} else if (mode == 1) {
			dens = smoothstep(0.05, 0.3, fert + green * 0.2) * (1.0 - smoothstep(0.1, 0.4, road)) * (1.0 - smoothstep(0.3, 0.6, rock));
			dens *= (1.0 - smoothstep(0.2, 0.6, field)) * smoothstep(0.3, 0.65, vnoise(wp / 14.0 + 3.1) + green * 0.15);
			dens *= biome == 1 ? 0.1 : (0.45 + gar * 0.2 + green * 0.3);
			s = mix(0.7, 1.2, h1);
		} else if (mode == 3) {
			float depth = water_level - hy;
			float marsh = biome == 4 ? 1.0 : 0.0;
			float hab = smoothstep(0.76, 0.92, wet) * (1.0 - smoothstep(0.15, 0.4, road)) * (1.0 - smoothstep(0.3, 0.6, cb.b)) * (1.0 - smoothstep(0.3, 0.6, field));
			// in standing marsh water up to ~0.75 m; elsewhere only on land (rivers keep open water)
			float wat = depth > 0.02 ? marsh * (1.0 - smoothstep(0.55, 0.8, depth)) : step(0.004, fert + marsh);
			float beds = smoothstep(0.38, 0.62, vnoise(wp / 26.0 + 5.3) * 0.65 + vnoise(wp / 6.0) * 0.35);
			dens = hab * wat * beds * (biome == 1 ? 0.25 : 1.0);
			s = mix(0.75, 1.2, h1) * (0.75 + 0.35 * beds);
		} else {
			// stones: dry limestone ground is stony nearly everywhere except lush sward and fields
			dens = 0.3 + rock * 1.2 + gar * 0.35 + rossa * 0.3 + smoothstep(0.3, 0.9, road) * 0.25;
			dens *= (1.0 - smoothstep(0.55, 0.9, wet) * 0.7) * (1.0 - smoothstep(0.3, 0.7, field) * 0.8) * (1.0 - green * 0.75);
			dens *= 1.0 - smoothstep(0.7, 1.0, road) * 0.9;
			dens *= smoothstep(0.25, 0.6, vnoise(wp / 4.0 + 11.0) + rock * 0.4);
			s = mix(0.45, 1.25, h1 * h1) * (1.0 + rock * 0.8) * (1.0 - smoothstep(0.6, 0.95, wet) * 0.4);
		}
		dens *= density_scale * base_ok;
		float de = length(wp - focus);
		float fade = 1.0 - smoothstep(radius * 0.6, radius, de);
		if (inner > 0.0) {
			fade *= smoothstep(inner * 0.55, inner * 0.85, de);   // mid layer: outside the near one
		}
		float keep = step(h3, dens);
		s *= keep * fade * size_scale * (1.0 - smoothstep(above_fade.x, above_fade.y, above));
		if (variants > 1) {
			float vsel = floor(h4 * float(variants));
			if (mode == 1) {
				// habitat: dock and mallow by water, thistle and fennel on dry ground,
				// anemones, crown daisies and chamomile in the green meadows
				float dryw = 1.0 - green;
				float r = fract(h4 * 7.13 + h1 * 0.37);
				float wd = smoothstep(0.45, 0.8, wet);
				// cumulative weights: 0 thistle 1 fennel 2 daisy 3 dock 4 plantain 5 anemone 6 mallow 7 chamomile
				float w0 = 0.06 + 0.22 * dryw;
				float w1 = w0 + 0.04 + 0.12 * dryw;
				float w2 = w1 + 0.08 + 0.16 * green;
				float w3 = w2 + 0.06 + 0.22 * wd + 0.06 * green;
				float w4 = w3 + 0.08 + 0.1 * green;
				float w5 = w4 + 0.04 + 0.14 * green * (1.0 - wd);
				float w6 = w5 + 0.04 + 0.12 * wd;
				float w7 = w6 + 0.05 + 0.1 * green;
				r *= w7;
				vsel = r < w0 ? 0.0 : (r < w1 ? 1.0 : (r < w2 ? 2.0 : (r < w3 ? 3.0 : (r < w4 ? 4.0 : (r < w5 ? 5.0 : (r < w6 ? 6.0 : 7.0))))));
			}
			if (mode == 3) {
				// deeper water: bulrush, papyrus (marsh); shallows and mud: common reed; wet meadow: sedge
				float depth = water_level - hy;
				vsel = depth > 0.25 ? (biome == 4 && h4 < 0.45 ? 2.0 : 1.0) : (wet < 0.88 && depth < -0.05 ? 3.0 : (h4 < 0.8 ? 0.0 : 1.0));
			}
			s *= step(abs(UV2.x - vsel), 0.5);
		}
		float dc = length(vec3(wp.x, hy, wp.y) - cam3);
		// distance thinning: short blades drop out first (tall blades carry the silhouette)
		if (mode == 0) {
			float thin = smoothstep(thin_range.x, thin_range.y, dc);
			s *= step(thin * 0.8, COLOR.a);
		}
		float ang = h3 * 61.0 + h4 * 6.2831;
		vec2 pos = wp;
		vec3 v = VERTEX * s;
		if (rows) {
			// crop rows along the field direction: upright, snapped to 0.45 m drills
			float fa = cb.r * PI;
			vec2 ax = vec2(cos(fa), sin(fa));
			vec2 ay = vec2(-ax.y, ax.x);
			float across = dot(wp, ay);
			pos = wp + ay * (floor(across / 0.45 + 0.5) * 0.45 - across);
			v.xz *= 0.45;
			v.y *= fsel < 0.3 ? 1.25 : 1.1;
			ang = fa + (h3 - 0.5) * 0.6;
		}
		mat2 rot = mat2(vec2(cos(ang), sin(ang)), vec2(-sin(ang), cos(ang)));
		v.xz = rot * v.xz;
		vec3 nrm = NORMAL;
		nrm.xz = rot * nrm.xz;
		// wind weight: blade tips (UV.y) for grass, height above the root for forbs
		float tip = mode == 0 ? 1.0 - UV.y : clamp(VERTEX.y / (mode == 3 ? 2.6 : 1.2), 0.0, 1.0);
		if (mode != 2) {
			// wind: rolling gust waves sweep across the sward, plus per-clump flutter
			vec2 wd = wind.xy;
			float wave = sin(dot(pos, wd) * 0.3 - game_time * 1.9 + vnoise(pos / 13.0) * 3.0) * 0.5 + 0.5;
			float gust = smoothstep(0.35, 1.0, vnoise(pos / 40.0 - wd * game_time * 0.35));
			float fl = sin(game_time * (3.4 + h1 * 2.4) + h2 * 30.0 + VERTEX.x * 9.0);
			float bend = (0.08 + wind.z * 0.3) * (0.3 + 0.7 * wave) + (wind.w * 0.25 + gust * 0.22) * wave + fl * 0.045;
			float hgt = max(v.y, 0.0);
			float k = mode == 3 ? 0.55 : 1.5;
			v.xz += wd * bend * tip * tip * hgt * k + vec2(-wd.y, wd.x) * fl * 0.02 * tip * hgt;
			v.y -= bend * bend * tip * tip * hgt * 0.55 * k / 1.5;
		}
		VERTEX = vec3(pos.x, (rows ? hmap(pos) : hy) - (mode == 2 ? 0.03 : 0.02), pos.y) + v;

		vec3 c;
		if (mode == 0) {
			float hue = vnoise(wp / 7.0 + 3.1);
			float hue2 = vnoise(wp / 23.0 + 9.7);
			// lush sward: deep green, grass green, yellow-green flushes, blue-green near water
			vec3 deep = lin(vec3(0.13, 0.29, 0.05));
			vec3 mid = lin(vec3(0.26, 0.45, 0.09));
			vec3 yel = lin(vec3(0.47, 0.56, 0.15));
			vec3 blue = lin(vec3(0.2, 0.36, 0.17));
			vec3 lush = mix(mix(deep, mid, smoothstep(0.2, 0.75, hue)), yel, smoothstep(0.62, 0.92, hue2) * 0.55);
			lush = mix(lush, blue, smoothstep(0.65, 0.95, wet) * 0.4);
			// dry hill tussocks: straw, bleached and grey-sage
			vec3 straw = lin(vec3(0.69, 0.58, 0.35));
			vec3 bleach = lin(vec3(0.77, 0.71, 0.55));
			vec3 sage = lin(vec3(0.5, 0.54, 0.38));
			vec3 dry = mix(mix(straw, bleach, smoothstep(0.35, 0.85, h4)), sage, smoothstep(0.45, 0.75, hue) * 0.85);
			c = mix(dry, lush, green);
			if (rows) {
				// young wheat (bright green) or ripening barley (green-gold)
				c = fsel < 0.3 ? lin(vec3(0.62, 0.6, 0.26)) : lin(vec3(0.3, 0.5, 0.12));
			}
			// blade: shade; lighter tips; some blades yellow or dry at the tip
			c *= mix(0.78, 1.12, COLOR.r);
			c = mix(c, mix(yel * 1.1, bleach, 1.0 - green * 0.8), tip * tip * COLOR.g * 0.35);
		} else if (mode == 1 || mode == 3) {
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
		NORMAL = normalize(mix(nrm, vec3(0.0, 1.0, 0.0), mode == 2 ? 0.15 : 0.5));
	}
}

void fragment() {
	if (!FRONT_FACING) {
		NORMAL = -NORMAL;
	}
	if (v_kind < 0.5) {
		// darker roots, lighter translucent tips
		ALBEDO = v_col * mix(0.45, 1.05, smoothstep(0.0, 0.75, v_tip));
		BACKLIGHT = v_col * 0.6;
		ROUGHNESS = 0.66;
		SPECULAR = 0.3;
		AO = mix(0.45, 1.0, smoothstep(0.0, 0.6, v_tip));
		AO_LIGHT_AFFECT = 0.4;
	} else if (v_kind < 1.5 || v_kind > 2.5) {
		ALBEDO = v_col * (v_kind > 2.5 ? mix(0.6, 1.0, smoothstep(0.0, 0.3, v_tip)) : 1.0);
		BACKLIGHT = v_col * 0.4;
		ROUGHNESS = 0.75;
		SPECULAR = 0.25;
	} else {
		ALBEDO = v_col;
		ROUGHNESS = 0.9;
		SPECULAR = 0.3;
	}
}
