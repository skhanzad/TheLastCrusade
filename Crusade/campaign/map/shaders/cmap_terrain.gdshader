shader_type spatial;
render_mode blend_mix, depth_draw_opaque, cull_back, diffuse_burley, specular_schlick_ggx;
// Campaign terrain: GPU-displaced chunk grids sampling the shipped height field, painted from
// rainfall / forest / geology / marsh / dune / irrigation / salt masks plus the runtime settlement
// map (fields, town ground, burnt land). Vertex y == -1 marks skirt vertices.
// The same shader draws the backdrop around the window (beyond_mesh): real 2 km heights of the
// lands beyond, blended into the window's edge, and at strategic zoom a parchment margin with a
// graduated neatline (old-map frame) instead of an end of the world.

#include "res://campaign/map/shaders/cmap_common.gdshaderinc"

uniform sampler2D height_tex : filter_linear, repeat_disable;
uniform sampler2D climate_tex : filter_linear, repeat_disable;
uniform sampler2D cover_tex : filter_linear, repeat_disable;
uniform sampler2D marsh_mip : filter_linear_mipmap, repeat_disable;   // cover R alone, mipmapped
uniform sampler2D settle_tex : filter_linear, repeat_disable;
uniform sampler2D water_tex : filter_nearest, repeat_disable;
uniform sampler2D water_lin : filter_linear, repeat_disable;
uniform vec2 tex_size = vec2(1457.0, 1727.0);
uniform float cell_km = 0.5;
uniform float vscale = 0.004;
uniform vec2 map_size = vec2(727.7, 862.7);
uniform float skirt = 1.2;
uniform float settle_cell = 1.0;
uniform vec2 settle_size = vec2(728.0, 863.0);

uniform sampler2D tex_grass : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D tex_dry : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D tex_sand : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D tex_rock : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D tex_farm : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D tex_mud : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D tex_soil : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D nrm_rock : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D nrm_grass : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform float detail_km = 0.32;

uniform vec2 cloud_offset = vec2(0.0);
uniform float cloud_cover = 0.45;
uniform float cloud_height = 30.0;
uniform vec3 sun_dir = vec3(0.3, 0.8, 0.2);
uniform float parchment = 0.0;
uniform float lushness = 1.0;
uniform float time_s = 0.0;

uniform bool beyond_mesh = false;
uniform sampler2D bey_h : filter_linear_mipmap, repeat_disable;
uniform sampler2D bey_cov : filter_linear_mipmap, repeat_disable;
uniform vec2 bey_origin = vec2(-149.3, -564.1);
uniform vec2 bey_size = vec2(1398.0, 1934.0);
const float FRAME_IN = 2.0;      // km outside the window: inner neatline, graduated band, outer line
const float FRAME_MID = 4.5;
const float FRAME_OUT = 20.0;
const float FRAME_END = 25.0;

varying vec3 v_world;

float hgt(vec2 uv) {
	return textureLod(height_tex, uv, 0.0).r;
}

float out_dist(vec2 wp) {
	vec2 o = max(-wp, wp - map_size);
	return max(max(o.x, o.y), 0.0);
}

// distance (km) outside the backdrop data; beyond it the relief melts away
float bey_out(vec2 wp) {
	vec2 bu = (wp - bey_origin) / bey_size;
	vec2 bo = max(-bu, bu - 1.0) * bey_size;
	return max(max(bo.x, bo.y), 0.0);
}

float edge_height(vec2 wp) {
	vec2 cw = clamp(wp, vec2(0.0), map_size);
	return textureLod(height_tex, (cw / cell_km + 0.5) / tex_size, 0.0).r;
}

// Backdrop height (m): the window's edge heights blend into the 2 km lands beyond over 24 km.
float bey_height(vec2 wp) {
	float od = out_dist(wp);
	float he = edge_height(wp);
	float bd = bey_out(wp);
	float hb = textureLod(bey_h, (wp - bey_origin) / bey_size, clamp(bd / 40.0, 0.0, 5.0)).r;
	hb = mix(hb, clamp(hb, -60.0, 40.0), smoothstep(0.0, 250.0, bd));
	return mix(he, hb, smoothstep(0.0, 24.0, od));
}

// strategic zoom: beyond the window the backdrop flattens into the paper margin (the map sheet's
// cut edge), so the neatline frame lies flat
float paper_flat(vec2 wp) {
	return smoothstep(0.02, 0.5, parchment) * smoothstep(0.0, FRAME_IN, out_dist(wp));
}

void vertex() {
	vec3 w = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	float hm;
	if (beyond_mesh) {
		hm = bey_height(w.xz);
		// the frame lies level with the map's edge, then the sheet eases down onto the table
		float od = out_dist(w.xz);
		float eh = 0.0;
		for (int k = -2; k <= 2; k++) {        // smoothed along the edge (offsets across it clamp away)
			eh += edge_height(w.xz + vec2(float(k) * 24.0, 0.0)) + edge_height(w.xz + vec2(0.0, float(k) * 24.0));
		}
		float sheet = mix(eh * 0.1, 15.0, smoothstep(FRAME_END, FRAME_END + 25.0, od));
		hm = mix(hm, sheet, paper_flat(w.xz));
	} else {
		// window chunks stop exactly at the map edge (the backdrop continues from there)
		vec2 c = clamp(w.xz, vec2(0.0), map_size);
		VERTEX.xz += c - w.xz;
		w.xz = c;
		hm = hgt((w.xz / cell_km + 0.5) / tex_size);
	}
	// (shore beds are carved offline: build_campaign_data.carve_shores)
	float y = max(hm, -600.0) * vscale;
	VERTEX.y = y + VERTEX.y * skirt;
	v_world = vec3(w.x, y, w.z);
}

vec3 tex2(sampler2D t, vec2 wp) {
	vec3 a = texture(t, wp / detail_km).rgb;
	vec3 b = texture(t, wp / (detail_km * 4.7) + vec2(0.37, 0.71)).rgb;
	return mix(a, b, 0.45);
}

// Detail texture as a brightness/colour modulation around its own average.
vec3 detail(vec3 base, sampler2D t, vec2 wp, float amount) {
	vec3 tc = tex2(t, wp);
	float l = cm_luma(tc);
	vec3 chroma = tc / max(l, 0.02);
	return base * mix(vec3(1.0), chroma * l / 0.42, amount);
}

void fragment() {
	vec2 wp = v_world.xz;
	vec2 uv = (wp / cell_km + 0.5) / tex_size;
	vec2 tx = 1.0 / tex_size;
	float hc, hl, hr, hu, hd, ek;
	vec4 cl;
	vec4 cv;
	vec4 st;
	float od = 0.0;
	float river_b = 0.0;
	if (beyond_mesh) {
		od = out_dist(wp);
		ek = 1.0;
		hc = bey_height(wp);
		hl = bey_height(wp - vec2(ek, 0.0));
		hr = bey_height(wp + vec2(ek, 0.0));
		hu = bey_height(wp - vec2(0.0, ek));
		hd = bey_height(wp + vec2(0.0, ek));
		float pf = paper_flat(wp);
		hl = mix(hl, hc, pf); hr = mix(hr, hc, pf); hu = mix(hu, hc, pf); hd = mix(hd, hc, pf);
		// climate: the window's edge for the first few km, then the backdrop's rainfall proxy
		vec2 ce = (clamp(wp, vec2(0.0), map_size) / cell_km + 0.5) / tex_size;
		vec4 bc = texture(bey_cov, (wp - bey_origin) / bey_size);
		float t = smoothstep(0.0, 8.0, od);
		cl = mix(texture(climate_tex, ce), vec4(bc.r * 0.6, 0.0, 0.0, 0.0), t);
		cv = mix(texture(cover_tex, ce), vec4(0.0, 0.0, bc.g * 0.9, 0.0), t);
		st = vec4(0.0);
		river_b = bc.b;
	} else {
		ek = cell_km;
		hc = texture(height_tex, uv).r;
		hl = texture(height_tex, uv - vec2(tx.x, 0.0)).r;
		hr = texture(height_tex, uv + vec2(tx.x, 0.0)).r;
		hu = texture(height_tex, uv - vec2(0.0, tx.y)).r;
		hd = texture(height_tex, uv + vec2(0.0, tx.y)).r;
		cl = texture(climate_tex, uv);
		cv = texture(cover_tex, uv);
		st = texture(settle_tex, wp / (settle_cell * settle_size));
	}
	vec3 n = normalize(vec3((hl - hr) * vscale, 2.0 * ek, (hu - hd) * vscale));
	float slope = length(vec2(hr - hl, hd - hu)) / (2000.0 * ek);   // real m per m
	float rain = cl.r * 1400.0;
	float forest = cl.g;
	float basalt = cl.b;
	float redrock = cl.a;
	float marsh = cv.r;
	float marsh_soft = 0.0;                                         // ~4 km blur of the marsh mask
	if (!beyond_mesh) {
		marsh_soft = textureLod(marsh_mip, uv, 3.0).r;
		if (marsh > 0.01) {
			// domain-warped re-read: marsh edges follow organic curves, not the 0.5 km cell diamonds
			vec2 mwarp = vec2(cm_fbm(wp * 0.9, 2), cm_fbm(wp * 0.9 + 5.3, 2)) - 0.5;
			marsh = texture(cover_tex, uv + mwarp * tx * 2.6).r;
			// km-scale bays of drier meadow eat into the reed margin, so a swamp that ends at the
			// foot of a straight fault scarp does not end on a ruled line
			float bay = smoothstep(0.42, 0.62, cm_fbm(wp * 0.32 + 4.0, 3));
			marsh -= bay * 0.75 * (1.0 - smoothstep(0.6, 0.95, marsh_soft));
		}
	}
	float dunes = cv.g;
	float irr = cv.b;
	float salt = cv.a;

	float n1 = cm_fbm(wp * 0.045, 3);
	float n2 = cm_noise(wp * 0.55);
	float n3 = cm_noise(wp * 2.7);

	// ---------------------------------------------------------------- vegetation gradient
	float veg = smoothstep(170.0, 720.0, rain + (n1 - 0.5) * 160.0);
	veg = max(veg, irr * 0.97);
	veg = clamp(veg * lushness, 0.0, 1.0);
	// May in the Levant: valleys and northern slopes still green, sun-facing slopes turning gold.
	vec3 c_lush = vec3(0.050, 0.095, 0.022);
	vec3 c_mead = vec3(0.115, 0.165, 0.045);
	vec3 c_dry = vec3(0.23, 0.185, 0.075);
	vec3 c_steppe = vec3(0.35, 0.26, 0.135);
	vec3 c_sand = vec3(0.52, 0.38, 0.20);
	float sunny = clamp(n.z / max(length(n.xz), 1e-3), -1.0, 1.0) * smoothstep(0.02, 0.12, slope);
	float parch = clamp(0.30 * sunny + (n1 - 0.5) * 0.9 + 0.12, 0.0, 1.0) * (1.0 - irr) * (1.0 - smoothstep(0.7, 1.0, veg) * 0.5);
	vec3 grassy = mix(c_mead, c_lush, smoothstep(0.55, 0.95, veg + (n2 - 0.5) * 0.2));
	grassy = mix(grassy, mix(c_dry, c_mead, 0.35), parch * 0.75);
	grassy = detail(grassy, tex_grass, wp, 0.4);
	grassy = mix(vec3(cm_luma(grassy)), grassy, 0.82);
	vec3 dry = detail(mix(c_steppe, c_dry, smoothstep(0.1, 0.35, veg)), tex_dry, wp, 0.6);
	vec3 sand = detail(c_sand, tex_sand, wp, 0.5);
	vec3 col = mix(sand, dry, smoothstep(0.02, 0.22, veg));
	col = mix(col, grassy, smoothstep(0.30, 0.58, veg + (n3 - 0.5) * 0.12));

	// ---------------------------------------------------------------- forest floor
	vec3 c_forest = detail(vec3(0.030, 0.060, 0.018), tex_grass, wp * 0.7, 0.35);
	col = mix(col, c_forest, smoothstep(0.15, 0.6, forest) * 0.88);

	// ---------------------------------------------------------------- geology / rock
	vec3 limestone = vec3(0.17, 0.152, 0.13);
	vec3 rock_c = mix(limestone, vec3(0.23, 0.21, 0.20), basalt);
	rock_c = mix(rock_c, vec3(0.42, 0.19, 0.10), redrock);
	rock_c = detail(rock_c, tex_rock, wp, 0.7);
	float rockiness = smoothstep(0.17, 0.36, slope + (n2 - 0.5) * 0.08);
	rockiness = max(rockiness, smoothstep(1900.0, 2500.0, hc) * 0.7);
	rockiness = max(rockiness, (1.0 - veg) * smoothstep(0.08, 0.2, slope) * 0.7);
	rockiness *= 1.0 - smoothstep(0.4, 0.8, forest) * 0.6;
	rockiness *= mix(0.45, 1.0, smoothstep(0.35, 0.65, n1 + (n3 - 0.5) * 0.3));   // maquis breaks up bare rock
	// desert colour by geology (basalt harra, red Edom sandstone)
	vec3 desert_geo = mix(col, detail(vec3(0.10, 0.09, 0.08), tex_soil, wp, 0.5), basalt * (1.0 - veg) * 0.85);
	desert_geo = mix(desert_geo, detail(vec3(0.50, 0.24, 0.12), tex_sand, wp, 0.5), redrock * (1.0 - veg) * 0.8);
	col = desert_geo;
	// basalt plains that are green (Hauran wheat land, Golan) get darker soil
	col = mix(col, col * vec3(0.78, 0.76, 0.74), basalt * veg * 0.6);
	col = mix(col, rock_c, rockiness);

	// ---------------------------------------------------------------- dunes / salt / snow
	float rip = sin((wp.x * 0.8 + wp.y * 0.35) * 9.0 + n2 * 6.0) * 0.5 + 0.5;
	vec3 dune_c = detail(vec3(0.70, 0.52, 0.29), tex_sand, wp, 0.45) * mix(0.88, 1.06, rip);
	col = mix(col, dune_c, smoothstep(0.2, 0.7, dunes));
	vec3 salt_c = mix(vec3(0.80, 0.78, 0.72), vec3(0.58, 0.54, 0.46), n3);
	col = mix(col, salt_c, smoothstep(0.25, 0.75, salt));
	float snow = smoothstep(2350.0, 2650.0, hc + (n2 - 0.5) * 300.0) * (1.0 - smoothstep(0.35, 0.65, slope));
	col = mix(col, vec3(0.82, 0.85, 0.90), snow);

	// ---------------------------------------------------------------- shore band (terrain under the water level)
	float wlv = beyond_mesh ? -9999.0 : texture(water_tex, uv).r;
	if (wlv > -9000.0) {
		// fade with the (linear) wet mask so the band never shows the 0.5 km cell blocks
		float under = smoothstep(wlv + 1.2, wlv - 0.6, v_world.y / vscale) * smoothstep(0.02, 0.4, texture(water_lin, uv).g);
		vec3 beach = mix(vec3(0.30, 0.24, 0.15), vec3(0.16, 0.13, 0.085), smoothstep(0.3, 0.7, n2));
		beach = mix(beach, vec3(0.07, 0.06, 0.045), smoothstep(wlv - 0.2, wlv - 3.0, v_world.y / vscale) * 0.6);
		col = mix(col, detail(beach, tex_sand, wp, 0.4), under);
	}

	// ---------------------------------------------------------------- marsh: reed beds, mud, pools
	float rough = 0.9;
	float spec = 0.3;
	float pool_n = 0.0;
	if (marsh_soft > 0.01) {
		// wet meadow: sedge and lush grass for a few km round the reed beds, so a swamp fades
		// into the fields and hills instead of ending on a line
		float wm = smoothstep(0.03, 0.4, marsh_soft + (n1 - 0.5) * 0.25 + (n2 - 0.5) * 0.1);
		wm *= 1.0 - smoothstep(0.03, 0.2, slope + (n1 - 0.5) * 0.12);
		vec3 sedge = mix(vec3(0.075, 0.115, 0.032), vec3(0.12, 0.14, 0.05), smoothstep(0.35, 0.7, n2));
		col = mix(col, detail(sedge, tex_grass, wp * 1.3, 0.45), wm * 0.75);
	}
	if (marsh > 0.05) {
		// reed and papyrus beds cut by dark open water (channels, pools), mud flats at the margins
		vec2 mw = wp + vec2(cm_noise(wp * 0.9), cm_noise(wp * 0.9 + 3.3)) * 0.9;
		float mp = cm_fbm(mw * 1.1, 4);
		float chan = abs(cm_noise(mw * 0.55 + 11.0) - 0.5);          // meandering channels
		float ragged = (cm_fbm(wp * 0.6 + 5.0, 3) - 0.5) * 0.9 + (n3 - 0.5) * 0.25;
		float mk = smoothstep(0.18, 0.5, marsh + ragged * smoothstep(0.0, 0.4, marsh) * (1.0 - smoothstep(0.75, 1.0, marsh)));
		float tuft = cm_noise(vec2(wp.x * 22.0, wp.y * 22.0));
		vec3 papyrus = mix(vec3(0.045, 0.075, 0.018), vec3(0.085, 0.11, 0.03), tuft);
		vec3 deadreed = mix(vec3(0.16, 0.13, 0.055), vec3(0.24, 0.20, 0.09), tuft);
		vec3 reed = mix(papyrus, deadreed, smoothstep(0.45, 0.7, cm_noise(mw * 2.3)));
		reed = detail(reed, tex_grass, wp * 1.7, 0.5);
		vec3 mud = detail(vec3(0.07, 0.055, 0.035), tex_mud, wp, 0.6);
		float edge = 1.0 - smoothstep(0.25, 0.6, marsh);
		vec3 mcol = mix(reed, mud, smoothstep(0.55, 0.75, mp + edge * 0.2) * 0.7);
		col = mix(col, mcol, mk);
		float pool = max(smoothstep(0.36, 0.30, mp), smoothstep(0.045, 0.02, chan) * smoothstep(0.35, 0.7, marsh));
		pool *= mk * (1.0 - smoothstep(0.015, 0.05, slope));      // standing water only on the flat
		col = mix(col, vec3(0.012, 0.022, 0.02), pool);
		// still water, but no mirror: a sharp sun lobe on 0.5 km flats read as a white glare
		rough = mix(rough, 0.48, pool);
		spec = mix(spec, 0.18, pool);
		pool_n = pool;
	}

	// ---------------------------------------------------------------- settlements: fields, town ground, burn
	float farm = st.r;
	if (farm > 0.02) {
		// irregular blocks of strip fields; the patchwork melts into its average colour once a
		// field is only a few pixels wide
		float fwk = max(fwidth(wp.x), fwidth(wp.y));
		vec2 warp = vec2(cm_noise(wp * 0.35), cm_noise(wp * 0.35 + 7.7)) * 2.4;
		vec2 blk = floor((wp + warp) / 5.0);
		float ang = cm_hash12(blk) * 3.1416;
		mat2 R = mat2(vec2(cos(ang), sin(ang)), vec2(-sin(ang), cos(ang)));
		vec2 fsz = vec2(0.62, 0.30) * mix(0.7, 1.35, cm_hash12(blk + 3.0));
		vec2 q = R * wp / fsz;
		vec2 cid = floor(q);
		vec2 f = fract(q);
		float r = cm_hash12(cid + blk * 17.0 + 13.0);
		vec3 fc;
		if (r < 0.30) fc = vec3(0.31, 0.24, 0.085);          // ripening wheat (May harvest)
		else if (r < 0.50) fc = vec3(0.13, 0.17, 0.045);    // green barley / vegetables
		else if (r < 0.64) fc = vec3(0.19, 0.135, 0.08);    // ploughed / fallow
		else if (r < 0.82) fc = vec3(0.08, 0.105, 0.035);   // orchards, vines
		else fc = vec3(0.30, 0.25, 0.11);                   // stubble
		vec3 favg = mix(col, vec3(0.20, 0.17, 0.07), 0.35);
		fc = detail(fc, tex_farm, R * wp, 0.5);
		float furrow = sin((r < 0.5 ? q.x : q.y) * 40.0) * 0.5 + 0.5;
		fc *= mix(0.92, 1.04, furrow);
		float hedge = 1.0 - smoothstep(0.0, 0.06, min(min(f.x, 1.0 - f.x), min(f.y, 1.0 - f.y)) * fsz.y * 3.0);
		fc = mix(fc, vec3(0.035, 0.05, 0.02), hedge * 0.4);
		float vis = 1.0 - smoothstep(0.12, 0.45, fwk / fsz.y);
		fc = mix(favg, fc, vis);
		float fmask = farm * step(0.1, cm_hash12(cid + 7.0)) * (1.0 - rockiness * 0.8) * (1.0 - marsh) * (1.0 - snow) * (1.0 - smoothstep(0.1, 0.22, slope));
		// no ploughland on the swamp's wet margin: pasture and sedge first, fields fading in
		fmask *= 1.0 - smoothstep(0.12, 0.5, marsh_soft + (n1 - 0.5) * 0.3 + (n2 - 0.5) * 0.12);
		// where fields are big enough to see, whole fields drop out towards the margin of the
		// farmland instead of all of them fading together into a translucent wash
		float fsoft = clamp(fmask * 1.25, 0.0, 1.0);
		float fr = cm_hash12(cid + blk * 5.0 + 29.0) * 0.9 + 0.05;
		float fhard = smoothstep(fr - 0.06, fr + 0.06, fsoft);
		col = mix(col, fc, mix(fsoft, fhard, vis) * 0.9);
	}
	vec3 town_c = detail(vec3(0.30, 0.25, 0.18), tex_soil, wp, 0.4);
	col = mix(col, town_c, smoothstep(0.2, 0.8, st.g) * 0.85);
	col = mix(col, vec3(0.06, 0.05, 0.045), smoothstep(0.1, 0.7, st.b) * (0.6 + 0.4 * n3));

	// backdrop rivers (the Nile, Euphrates, Tigris beyond the window)
	float rdist = (1.0 - river_b) * 8.0;                          // km to the river line
	float raa = max(fwidth(rdist), 0.02);
	float rvb = (1.0 - smoothstep(0.6 - raa, 0.6 + raa, rdist)) * step(0.001, river_b);
	col = mix(col, vec3(0.06, 0.16, 0.18), rvb);
	rough = mix(rough, 0.15, rvb);

	// ---------------------------------------------------------------- cloud shadows
	vec3 sd = normalize(sun_dir);
	vec2 cp = wp + sd.xz / max(sd.y, 0.15) * (cloud_height - v_world.y);
	float cs = cm_clouds(cp, cloud_offset, cloud_cover);
	col *= 1.0 - 0.42 * cs;

	// ---------------------------------------------------------------- parchment (strategic zoom)
	if (parchment > 0.001) {
		float l = cm_luma(col);
		vec3 ink = vec3(0.17, 0.12, 0.07);
		vec3 paper = vec3(0.50, 0.42, 0.28) * (0.92 + 0.08 * cm_noise(wp * 0.15));
		vec3 pc = mix(paper, paper * vec3(0.78, 0.88, 0.62), smoothstep(0.35, 0.8, veg) * 0.8);
		pc = mix(pc, paper * vec3(0.72, 0.84, 0.55), smoothstep(0.3, 0.6, forest));
		float hatch = smoothstep(0.55, 0.9, sin((wp.x - wp.y) * 1.4) * 0.5 + 0.5) * smoothstep(0.05, 0.2, slope);
		pc = mix(pc, ink, hatch * 0.35 + smoothstep(1500.0, 2600.0, hc) * 0.15);
		float mm = smoothstep(0.3, 0.6, marsh);
		pc = mix(pc, vec3(0.45, 0.52, 0.42), mm * 0.6);
		// old-map marsh symbol: short horizontal strokes with reed ticks
		vec2 sg = wp / 2.2;
		vec2 sf = fract(sg + vec2(0.5 * floor(mod(sg.y, 2.0)), 0.0)) - 0.5;
		float stroke = (1.0 - smoothstep(0.035, 0.07, abs(sf.y))) * (1.0 - smoothstep(0.28, 0.32, abs(sf.x)));
		float tick = (1.0 - smoothstep(0.02, 0.05, abs(sf.x))) * step(-0.25, sf.y) * step(sf.y, 0.0);
		pc = mix(pc, vec3(0.20, 0.27, 0.22), max(stroke, tick) * mm * 0.75);
		col = mix(col, pc, parchment);
		rough = mix(rough, 1.0, parchment);
	}

	// ---------------------------------------------------------------- beyond the window
	if (beyond_mesh) {
		// past the backdrop data: a hazy, featureless plain (the camera keeps it out of view)
		col = mix(col, vec3(0.50, 0.50, 0.47), smoothstep(0.0, 120.0, bey_out(wp)));
		// strategic zoom: graduated neatline and paper margin, like the frame of an old map
		float pf = smoothstep(0.02, 0.5, parchment);
		if (pf > 0.0) {
			vec3 ink = vec3(0.12, 0.08, 0.045);
			vec3 paper = vec3(0.40, 0.32, 0.20) * (0.9 + 0.1 * cm_fbm(wp * 0.03, 3));
			paper *= mix(1.0, 0.62, smoothstep(40.0, 700.0, od));               // aged sheet edges
			paper *= mix(0.80, 1.0, smoothstep(FRAME_END, FRAME_END + 10.0, od)); // frame shadow
			vec2 o = max(-wp, wp - map_size);
			float aa = max(fwidth(od), 0.05);
			float inner = smoothstep(FRAME_IN - aa, FRAME_IN + aa, od) * (1.0 - smoothstep(FRAME_MID - aa, FRAME_MID + aa, od));
			float outer = smoothstep(FRAME_OUT - aa, FRAME_OUT + aa, od) * (1.0 - smoothstep(FRAME_END - aa, FRAME_END + aa, od));
			float inband = smoothstep(FRAME_MID - aa, FRAME_MID + aa, od) * (1.0 - smoothstep(FRAME_OUT - aa, FRAME_OUT + aa, od));
			// graduations every half degree (lat on the sides, lon top and bottom), the two
			// halves of the band in opposite phase; corner squares carry a saltire
			float mid = 0.5 * (FRAME_MID + FRAME_OUT);
			bool side = o.x > o.y;
			float g = side ? wp.y / 55.3 : wp.x / 46.65;
			float ph = mod(floor(g), 2.0);
			float hf = step(mid, od);
			float chk = abs(ph - hf);
			float cl_line = 1.0 - smoothstep(0.35, 0.35 + aa * 2.0, abs(od - mid));
			float corner = step(0.0, min(o.x, o.y));
			vec2 cq = abs(o) - vec2(mid);
			float salt = 1.0 - smoothstep(0.6, 0.6 + aa * 2.0, abs(abs(cq.x) - abs(cq.y)));
			float bandv = mix(chk * 0.85, 0.9 - salt * 0.75, corner);
			float frame = max(max(inner, outer), max(inband * bandv, inband * cl_line));
			vec3 fc = mix(paper, ink, frame);
			float beyond_in = smoothstep(FRAME_IN - aa, FRAME_IN + aa, od);
			col = mix(col, fc, pf * beyond_in);
			rough = mix(rough, 1.0, pf * beyond_in);
			spec = mix(spec, 0.1, pf * beyond_in);
			float pff = paper_flat(wp);
			n = normalize(mix(n, vec3(0.0, 1.0, 0.0), pff));
		}
	}

	ALBEDO = col;
	ROUGHNESS = rough;
	SPECULAR = spec;
	// detail normal up close
	vec3 dn = texture(nrm_grass, wp / detail_km).xyz * 2.0 - 1.0;
	vec3 dnr = texture(nrm_rock, wp / detail_km).xyz * 2.0 - 1.0;
	dn = mix(dn, dnr, rockiness);
	float near_f = 1.0 - smoothstep(8.0, 40.0, length(VERTEX));
	vec3 nd = normalize(n + vec3(dn.x, 0.0, dn.y) * 0.35 * near_f * (1.0 - pool_n));   // pools stay flat
	NORMAL = normalize((VIEW_MATRIX * vec4(nd, 0.0)).xyz);
}
