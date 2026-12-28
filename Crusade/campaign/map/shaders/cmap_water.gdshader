shader_type spatial;
render_mode blend_mix, depth_draw_opaque, cull_back, diffuse_burley, specular_schlick_ggx;
// Sea and lake surfaces. A flat plane per water body at its level; fragments outside that body
// (water-level texture, nearest) are discarded. Depth below the surface comes from the height
// texture: shallow turquoise shelves, deep blue, shore foam, wind waves, cloud shadows.
// Beyond the window the sea plane follows the backdrop heights (terrain_view.build_beyond); marsh
// lakes (marsh_lake) are calm and dark with catspaw ripples, sky sheen and reed fringes.

#include "res://campaign/map/shaders/cmap_common.gdshaderinc"

uniform sampler2D height_tex : filter_linear, repeat_disable;
uniform sampler2D water_tex : filter_nearest, repeat_disable;
uniform sampler2D water_lin : filter_linear, repeat_disable;
uniform vec2 tex_size = vec2(1457.0, 1727.0);
uniform float cell_km = 0.5;
uniform float level_m = 0.0;
uniform vec3 deep_col : source_color = vec3(0.012, 0.055, 0.15);
uniform vec3 mid_col : source_color = vec3(0.02, 0.16, 0.28);
uniform vec3 shallow_col : source_color = vec3(0.07, 0.38, 0.42);
uniform vec3 shore_col : source_color = vec3(0.45, 0.52, 0.42);
uniform float depth_scale = 80.0;
uniform float foam_amount = 1.0;
uniform float wave_amount = 1.0;
uniform float time_s = 0.0;
uniform vec2 cloud_offset = vec2(0.0);
uniform float cloud_cover = 0.45;
uniform float cloud_height = 30.0;
uniform vec3 sun_dir = vec3(0.3, 0.8, 0.2);
uniform float parchment = 0.0;
uniform float marsh_lake = 0.0;
uniform vec3 sky_tint : source_color = vec3(0.62, 0.70, 0.80);
uniform vec2 map_size = vec2(727.7, 862.7);
uniform sampler2D bey_h : filter_linear, repeat_disable;
uniform vec2 bey_origin = vec2(-149.3, -564.1);
uniform vec2 bey_size = vec2(1398.0, 1934.0);
uniform bool has_beyond = false;

varying vec3 v_world;

// same as cmap_terrain.bey_height (without mip blur): window edge blending into the backdrop
float bey_height(vec2 wp, float od) {
	vec2 cw = clamp(wp, vec2(0.0), map_size);
	float he = texture(height_tex, (cw / cell_km + 0.5) / tex_size).r;
	float hb = has_beyond ? texture(bey_h, (wp - bey_origin) / bey_size).r : he;
	return mix(he, hb, smoothstep(0.0, 24.0, od));
}

void vertex() {
	v_world = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

// Wind waves: directional swells with noise-warped phase (no noise lattice, so no rows of
// glints); wave trains finer than ~4 pixels (fw: km per pixel) fade out to avoid moire.
float waves(vec2 p, float t, float fw) {
	float s = 0.0;
	float f = 0.8;            // cycles per km
	float a = 1.0;
	float ang = 0.35;
	for (int i = 0; i < 5; i++) {
		vec2 d = vec2(cos(ang), sin(ang));
		float k = 1.0 - smoothstep(0.05, 0.22, f * fw);
		float warp = cm_noise(p * f * 0.19 + float(i) * 7.3) * 7.0 + cm_noise(p * f * 0.53 - float(i) * 3.1) * 2.0;
		float gust = mix(0.25, 1.0, smoothstep(0.3, 0.7, cm_noise(p * 0.35 + float(i) * 2.1 + vec2(t * 0.03, 0.0))));
		s += a * k * gust * sin(dot(d, p) * f * 6.2831853 + warp - t * (0.5 + 0.35 * float(i)));
		f *= 1.83;
		a *= 0.55;
		ang += 1.7;
	}
	return s * 0.35;
}

void fragment() {
	vec2 wp = v_world.xz;
	vec2 uv = (wp / cell_km + 0.5) / tex_size;
	vec2 ov = max(-wp, wp - map_size);
	float od = max(max(ov.x, ov.y), 0.0);
	float wl;
	float th;
	if (od > 0.0) {
		// beyond the window: open sea wherever the backdrop lies below sea level (at strategic
		// zoom the parchment frame takes over past the inner neatline)
		if (abs(level_m) > 0.5 || (parchment > 0.02 && od > 2.0)) {
			discard;
		}
		th = bey_height(wp, od);
		if (th > -0.5) {
			discard;
		}
		wl = 0.0;
	} else {
		wl = texture(water_tex, uv).r;
		th = texture(height_tex, uv).r;
		// shoreline: the terrain (reshaped offline around a smoothed shoreline) hides the plane on
		// land; the plane is only cut where ground lower than the level lies clearly outside the
		// water (outlet valleys below a lake)
		vec2 o = 1.0 / tex_size;
		float wet = texture(water_lin, uv).g * 0.2;
		for (int k = 0; k < 8; k++) {
			float a = float(k) * 0.7853982 + 0.3;
			wet += texture(water_lin, uv + vec2(cos(a), sin(a)) * o * 1.35).g * 0.1;
		}
		if (abs(wl - level_m) > 3.0 || wet < 0.02) {
			discard;
		}
	}
	float mask = clamp((level_m - th) / 1.5, 0.0, 1.0);
	float depth = max(level_m - th, 0.0);
	if (marsh_lake > 0.5 && depth + (cm_fbm(wp * 2.2 + 3.0, 3) - 0.5) * 5.0 < 1.2) {
		discard;   // flooded margins end on an organic contour, not on the terrain's triangles
	}
	float d01 = 1.0 - exp(-depth / depth_scale);
	vec3 col = mix(shallow_col, mid_col, smoothstep(0.0, 0.45, d01));
	col = mix(col, deep_col, smoothstep(0.35, 1.0, d01));
	col = mix(shore_col, col, smoothstep(0.0, 4.0, depth) * smoothstep(0.5, 0.7, mask));

	float dist = length(VERTEX);
	float fw = max(fwidth(wp.x), fwidth(wp.y));
	float wa = wave_amount;
	float e = 0.01;
	float w0 = waves(wp, time_s, fw);
	float wx = waves(wp + vec2(e, 0.0), time_s, fw);
	float wz = waves(wp + vec2(0.0, e), time_s, fw);
	vec3 n = normalize(vec3((w0 - wx) * 0.035 * wa, e, (w0 - wz) * 0.035 * wa));
	// broad swell for the far view
	float sw = cm_noise(wp * 0.25 + vec2(time_s * 0.02, 0.0));
	col *= 0.94 + 0.12 * sw;

	// shore foam: broken bands that run up the beach
	float fn = cm_noise(wp * 9.0 + vec2(time_s * 0.3, 0.0));
	float band = sin(depth * 2.2 - time_s * 1.6 + fn * 3.0) * 0.5 + 0.5;
	float edge = 1.0 - smoothstep(0.2, 1.0, mask);
	float foam = max(1.0 - smoothstep(0.0, 3.5, depth + (fn - 0.5) * 1.5), edge) * mix(0.55, 1.0, band);
	foam *= foam_amount * (1.0 - smoothstep(20.0, 160.0, dist) * 0.7);
	col = mix(col, vec3(0.92, 0.94, 0.93), clamp(foam, 0.0, 1.0) * 0.85);

	float rough = 0.12;
	float spec = 0.45;
	if (marsh_lake > 0.5) {
		// calm marsh water: catspaw ripple patches, a sky sheen that grows towards grazing
		// angles, reed and papyrus fringes breaking the outline, reed islets, floating weed
		float gust = smoothstep(0.42, 0.75, cm_fbm(wp * 0.6 + vec2(time_s * 0.015, time_s * 0.006), 3));
		float rs = 9.0;
		float r0 = waves(wp * rs, time_s * 0.7, fw * rs);
		float rx = waves((wp + vec2(e, 0.0)) * rs, time_s * 0.7, fw * rs);
		float rz = waves((wp + vec2(0.0, e)) * rs, time_s * 0.7, fw * rs);
		n = normalize(n + vec3(r0 - rx, 0.0, r0 - rz) * 0.2 * mix(0.3, 1.0, gust));
		vec3 V = normalize(CAMERA_POSITION_WORLD - v_world);
		float ndv = clamp(dot(n, V), 0.0, 1.0);
		// sky sheen, stronger towards grazing angles, and the clouds mirrored in the water
		float sheen = 0.05 + 0.22 * (1.0 - smoothstep(0.25, 0.95, ndv)) + gust * 0.04;
		col = mix(col, sky_tint * 0.6, sheen);
		vec3 rd = reflect(-V, n);
		if (rd.y > 0.05) {
			vec2 cp2 = v_world.xz + rd.xz * ((cloud_height - v_world.y) / rd.y);
			float cr = cm_clouds(cp2, cloud_offset, cloud_cover);
			col = mix(col, sky_tint * 1.05, cr * (0.22 + 0.3 * (1.0 - ndv)));
		}
		rough = mix(0.035, 0.09, gust);
		spec = 0.55;
		// reed fringe: shallow margins (patchy width) and islets; dark water rims around them
		float fn2 = cm_fbm(wp * 1.6 + 4.0, 3);
		float fringe = depth + (fn2 - 0.5) * 7.0;
		float isl = cm_fbm(wp * 1.1 + 17.0, 3);
		float rv = max(1.0 - smoothstep(3.6, 4.6, fringe), smoothstep(0.72, 0.75, isl));
		float rim = max(1.0 - smoothstep(3.6, 6.5, fringe), smoothstep(0.65, 0.72, isl)) - rv;
		col *= 1.0 - 0.45 * clamp(rim, 0.0, 1.0);
		float tuft = cm_noise(wp * 30.0) * 0.6 + cm_noise(wp * 7.0) * 0.4;
		float stip = mix(1.0, 0.55 + 0.9 * cm_noise(wp * 90.0), 1.0 - smoothstep(0.004, 0.02, fw));
		vec3 papyrus = mix(vec3(0.045, 0.08, 0.02), vec3(0.09, 0.12, 0.035), tuft);
		vec3 dead = mix(vec3(0.15, 0.12, 0.05), vec3(0.23, 0.18, 0.08), tuft);
		vec3 reed = mix(papyrus, dead, smoothstep(0.45, 0.7, cm_noise(wp * 2.4 + 9.0))) * stip;
		col = mix(col, reed, rv);
		rough = mix(rough, 0.9, rv);
		spec = mix(spec, 0.2, rv);
		n = normalize(mix(n, normalize(vec3(tuft - 0.5, 1.0, cm_noise(wp * 30.0 + 5.0) - 0.5)), rv * 0.7));
		// floating weed and lily pads in the shallows
		float weed = smoothstep(0.66, 0.72, cm_noise(wp * 14.0)) * (1.0 - smoothstep(2.0, 6.0, depth)) * (1.0 - rv);
		col = mix(col, vec3(0.05, 0.08, 0.03), weed * 0.6);
	}

	vec3 sd = normalize(sun_dir);
	vec2 cp = wp + sd.xz / max(sd.y, 0.15) * (cloud_height - v_world.y);
	col *= 1.0 - 0.35 * cm_clouds(cp, cloud_offset, cloud_cover);

	if (parchment > 0.001) {
		vec3 pc = mix(vec3(0.30, 0.35, 0.34), vec3(0.20, 0.27, 0.31), smoothstep(0.0, 0.6, d01));
		float lines = smoothstep(0.85, 1.0, sin(depth * 0.25) * 0.5 + 0.5) * (1.0 - smoothstep(0.0, 0.3, d01));
		pc = mix(pc, vec3(0.17, 0.14, 0.10), lines * 0.4);
		col = mix(col, pc, parchment);
	}

	ALBEDO = col;
	ROUGHNESS = mix(rough, 0.9, parchment);
	SPECULAR = mix(spec, 0.1, parchment);
	METALLIC = 0.0;
	NORMAL = normalize((VIEW_MATRIX * vec4(n, 0.0)).xyz);
}
