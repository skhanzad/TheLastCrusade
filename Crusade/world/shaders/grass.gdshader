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
uniform bool perf_cull = true;          // early-out for instances that end up invisible (dev A/B: --wab grasscull)
// wildfire burn mask (fx/wildfire.gd via vegetation.set_fire_mask): R ash, G flames, per
// 4 m cell over [fire_origin, fire_origin + fire_extent]; fire_extent 0 = no mask bound
uniform sampler2D fire_mask : hint_default_black, filter_linear, repeat_disable;
uniform vec2 fire_origin = vec2(-768.0);
uniform float fire_extent = 0.0;

varying vec3 v_col;
varying float v_tip;
varying float v_kind;
varying float v_glow;       // wildfire: blades in the flames glow (fire mask G, not yet ash)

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

// macro patch noise and ground slope at a cover instance (shared by the forb pre-pass below)
vec4 macro2(vec2 wp) {
	return textureLod(macro_noise, wp / 410.0 + vec2(0.31, 0.17), 0.0);
}

vec4 macro1(vec2 wp) {
	return textureLod(macro_noise, wp / 2300.0, 0.0);
}

float slope_at(vec2 wp, float hy) {
	return clamp(length(vec2(hmap(wp + vec2(2.0, 0.0)) - hy, hmap(wp + vec2(0.0, 2.0)) - hy)) * 0.5, 0.0, 1.0);
}

// lush vs dry ground (same weights as terrain.gdshader)
float greenness(float wet, float slope, vec4 m1, vec4 m2) {
	float gar = smoothstep(0.5, 0.64, m2.r * 0.55 + m1.b * 0.45 + slope * 0.7);
	float gw = wet + (m1.r - 0.5) * 0.3 + (m2.b - 0.5) * 0.22;
	float hill_dry = clamp(smoothstep(0.14, 0.34, slope) + smoothstep(0.66, 0.84, m1.g * 0.6 + m2.r * 0.4) * 0.6, 0.0, 1.0);
	float green = biome == 1 ? smoothstep(0.5, 0.85, wet) : max(smoothstep(0.04, 0.3, gw) * (1.0 - hill_dry * 0.8) * (1.0 - gar * 0.4), smoothstep(0.45, 0.75, gw));
	if (biome == 4) {
		green = max(green, smoothstep(0.3, 0.55, wet) * (1.0 - hill_dry * 0.5));   // marsh: lush wet meadow
	}
	return green;
}

// mode 1: which plant of the forb mesh grows here
float forb_variant(float green, float wet, float h1, float h4) {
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
	return r < w0 ? 0.0 : (r < w1 ? 1.0 : (r < w2 ? 2.0 : (r < w3 ? 3.0 : (r < w4 ? 4.0 : (r < w5 ? 5.0 : (r < w6 ? 6.0 : 7.0))))));
}

// perf: false when a world-space sphere is surely outside the view frustum's side planes
// (works for perspective and orthographic views)
bool in_view(vec3 p, float r, mat4 vp) {
	vec4 r0 = vec4(vp[0][0], vp[1][0], vp[2][0], vp[3][0]);
	vec4 r1 = vec4(vp[0][1], vp[1][1], vp[2][1], vp[3][1]);
	vec4 r3 = vec4(vp[0][3], vp[1][3], vp[2][3], vp[3][3]);
	vec4 pl[4] = vec4[4](r3 + r0, r3 - r0, r3 + r1, r3 - r1);
	for (int i = 0; i < 4; i++) {
		if (dot(pl[i].xyz, p) + pl[i].w < -r * length(pl[i].xyz)) {
			return false;
		}
	}
	return true;
}

void vertex() {
	v_glow = 0.0;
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
	// perf: instances that would end up scaled to zero anyway (outside the layer's circle or
	// inside the mid layer's hole, camera too high) or that lie outside the view skip all
	// the work below (they are most of the grid in RTS views)
	float de0 = length(wp - focus);
	float hy0 = hmap(wp);
	// blades thinned out by distance (mode 0) and the pebble variants not picked are known
	// before the habitat maths (same tests as below, which still apply)
	float dc0 = length(vec3(wp.x, hy0, wp.y) - cam3);
	bool early = (mode == 0 && COLOR.a < smoothstep(thin_range.x, thin_range.y, dc0) * 0.8)
		|| (mode == 2 && variants > 1 && abs(UV2.x - floor(h4 * float(variants))) > 0.5);
	bool skip = perf_cull && (early || de0 >= radius || (inner > 0.0 && de0 <= inner * 0.55) || above >= above_fade.y
		|| !in_view(vec3(wp.x, hy0 + 0.8, wp.y), (mode == 3 ? 4.0 : 2.5) * size_scale, PROJECTION_MATRIX * VIEW_MATRIX));
	vec2 cuv = (wp + vec2(map_half + 1.0)) / (map_half * 2.0 + 2.0);
	vec4 ca = textureLod(ctl_a, cuv, 0.0);
	if (perf_cull && mode == 1 && !skip) {
		// perf: the forb mesh packs 8 plants (~2,700 vertices) and one grows per instance:
		// the other plants' vertices skip the habitat maths below
		float fwet = clamp(ca.b, 0.0, 1.0);
		skip = abs(UV2.x - forb_variant(greenness(fwet, slope_at(wp, hy0), macro1(wp), macro2(wp)), fwet, h1, h4)) > 0.5;
	}
	// reeds only grow on wet ground: skip the rest for the (many) dry cells
	if (skip || (mode == 3 && ca.b < 0.74)) {
		VERTEX = vec3(0.0);
	} else {
		vec4 cb = textureLod(ctl_b, cuv, 0.0);
		float clr = textureLod(clear_mask, cuv, 0.0).r;
		vec4 m2 = macro2(wp);
		vec4 m1 = macro1(wp);
		float hy = hy0;
		float slope = slope_at(wp, hy);
		float fert = cb.a;
		float wet = clamp(ca.b, 0.0, 1.0);
		float road = ca.r;
		float rock = cb.g;
		float field = ca.g;
		// shared exclusions: water/burn/cleared/outside
		float inside = step(abs(wp.x), map_half - 1.0) * step(abs(wp.y), map_half - 1.0);
		float base_ok = inside * (1.0 - clr) * (1.0 - smoothstep(0.1, 0.4, ca.a));
		// wildfire: flames wilt and blacken the blades; ash leaves a few charred stubs
		vec2 fire = fire_extent > 0.0 ? textureLod(fire_mask, (wp - fire_origin) / fire_extent, 0.0).rg : vec2(0.0);
		float ash = smoothstep(0.2, 0.7, fire.r + (h3 - 0.5) * 0.35);
		float charv = max(ash, fire.g * 0.85);
		// patchiness (coherent at 2-12 m)
		float patchy = vnoise(wp / 2.6) * 0.55 + vnoise(wp / 9.0 + 7.3) * 0.45;
		// macro patches shared with terrain.gdshader: garrigue, terra rossa, lush vs dry hills
		float gar = smoothstep(0.5, 0.64, m2.r * 0.55 + m1.b * 0.45 + slope * 0.7);
		float rossa = smoothstep(0.54, 0.72, m2.g * 0.6 + m1.g * 0.4);
		float green = greenness(wet, slope, m1, m2);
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
		s *= mode == 2 ? 1.0 : (1.0 - ash * 0.88) * (1.0 - fire.g * 0.4);
		if (variants > 1) {
			float vsel = floor(h4 * float(variants));
			if (mode == 1) {
				vsel = forb_variant(green, wet, h1, h4);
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
		// perf: collapsed instances and blades (not grown here, thinned out, other variants)
		// skip wind and colour: same degenerate result, much less vertex work
		if (perf_cull && s <= 0.0) {
			VERTEX = vec3(wp.x, hy, wp.y);
		} else {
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
			c = mix(c, vec3(0.022, 0.019, 0.017), mode == 2 ? charv * 0.6 : charv);
			// burning blades glow and flicker (seen from above they sit over the flame roots;
			// black blades there would print dark holes in the fire)
			v_glow = mode == 2 ? 0.0 : fire.g * (1.0 - ash) * (0.55 + 0.45 * sin(game_time * (5.0 + h2 * 4.0) + h1 * 40.0));
			v_col = c;
			v_tip = tip;
			v_kind = float(mode);
			// soften towards up so swards are lit like a canopy (no black blade backs)
			NORMAL = normalize(mix(nrm, vec3(0.0, 1.0, 0.0), mode == 2 ? 0.15 : 0.5));
		}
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
	}
	if (v_glow > 0.001) {
		EMISSION = vec3(1.0, 0.3, 0.05) * v_glow * 1.6 * smoothstep(0.05, 0.9, v_tip + 0.2);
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
