shader_type sky;
render_mode use_quarter_res_pass;
// Campaign sky: scattering gradient, sun and moon, towering storm-lit cumulus banks along the
// horizon (dark bellies, silver rims), high cirrus, sun shafts through cloud gaps, stars.

#include "res://campaign/map/shaders/cmap_common.gdshaderinc"

uniform vec3 sun_vec = vec3(0.3, 0.7, 0.2);
uniform vec3 moon_vec = vec3(-0.3, -0.5, 0.2);
uniform float day = 1.0;                 // 1 day .. 0 night
uniform float dusk = 0.0;                // 1 at sunrise/sunset
uniform float time_s = 0.0;
uniform float cloud_cover = 0.45;
uniform vec2 cloud_offset = vec2(0.0);
uniform vec3 zenith_day : source_color = vec3(0.13, 0.30, 0.62);
uniform vec3 horizon_day : source_color = vec3(0.62, 0.72, 0.80);
uniform vec3 zenith_night : source_color = vec3(0.010, 0.016, 0.040);
uniform vec3 horizon_night : source_color = vec3(0.035, 0.050, 0.085);
uniform vec3 dusk_col : source_color = vec3(1.0, 0.42, 0.18);
uniform float exposure = 1.0;

vec3 sky_grad(vec3 d, vec3 s) {
	float up = clamp(d.y, -0.1, 1.0);
	float hz = pow(1.0 - max(up, 0.0), 3.2);
	vec3 zd = mix(zenith_night, zenith_day, day);
	vec3 hd = mix(horizon_night, horizon_day, day);
	vec3 c = mix(zd, hd, hz);
	float toward = max(dot(normalize(vec3(d.x, 0.0, d.z) + 1e-4), normalize(vec3(s.x, 0.0, s.z) + 1e-4)), 0.0);
	vec3 dc = mix(dusk_col, vec3(0.75, 0.25, 0.30), 1.0 - toward);
	c = mix(c, dc * (0.35 + 0.65 * toward), dusk * hz * (0.45 + 0.55 * toward));
	return c;
}

void sky() {
	vec3 d = EYEDIR;
	vec3 s = normalize(sun_vec);
	vec3 col = sky_grad(d, s);
	float cs = dot(d, s);
	// sun glow (mie) and disk
	col += vec3(1.0, 0.82, 0.6) * pow(max(cs, 0.0), 48.0) * 0.9 * max(day, dusk);
	col += vec3(1.0, 0.7, 0.45) * pow(max(cs, 0.0), 6.0) * 0.18 * max(day, dusk);
	if (!AT_QUARTER_RES_PASS) {
		col += vec3(12.0, 10.5, 8.5) * smoothstep(0.99985, 0.99993, cs) * step(-0.02, s.y);
		// stars
		if (day < 0.8) {
			vec3 sp = d * 300.0;
			vec3 cell = floor(sp);
			float hh = fract(sin(dot(cell, vec3(12.9898, 78.233, 37.719))) * 43758.5453);
			if (hh > 0.997) {
				float b = smoothstep(0.35, 0.0, length(fract(sp) - 0.5));
				col += vec3(0.9, 0.92, 1.0) * b * (1.0 - day) * 1.6 * smoothstep(0.0, 0.1, d.y);
			}
		}
		// moon
		vec3 m = normalize(moon_vec);
		float mc = dot(d, m);
		col += vec3(0.9, 0.92, 1.0) * smoothstep(0.99955, 0.9997, mc) * 2.2 * (1.0 - day * 0.85);
		col += vec3(0.35, 0.45, 0.7) * pow(max(mc, 0.0), 200.0) * 0.25 * (1.0 - day);
	}
	// clouds: projected onto a dome; horizon banks are taller and denser (brooding)
	if (d.y > -0.02) {
		vec2 uv = d.xz / (d.y + 0.12);
		float n = cm_fbm(uv * 1.1 + cloud_offset * 6.0, 6);
		float n2 = cm_fbm(uv * 3.3 - cloud_offset * 9.0 + vec2(3.7, 1.1), 4);
		float bank = smoothstep(0.42, 0.05, d.y);
		float cov = smoothstep(1.0 - cloud_cover - 0.05 - bank * 0.25, 1.0 - cloud_cover + 0.28, n * 0.8 + n2 * 0.3);
		cov *= smoothstep(-0.02, 0.05, d.y);
		float thick = smoothstep(0.35, 0.95, n2 + bank * 0.3);
		float rim = pow(max(cs, 0.0), 5.0);
		vec3 lit = mix(vec3(1.0, 0.97, 0.92), dusk_col * 1.3, dusk * 0.8);
		vec3 shade = mix(vec3(0.20, 0.22, 0.27), vec3(0.32, 0.20, 0.22), dusk);
		vec3 cc = mix(lit, shade, thick * 0.85) * (0.4 + 0.6 * max(day, dusk * 0.8));
		cc += lit * rim * (1.0 - thick) * 1.4 * max(day, dusk);
		cc = mix(cc, horizon_night * 2.0, 1.0 - max(day, 0.08));
		col = mix(col, cc, cov * 0.94);
		// sun shafts through gaps in the banks
		float ang = atan(d.x - s.x, d.z - s.z);
		float rays = cm_noise(vec2(ang * 9.0, time_s * 0.05)) * (1.0 - cov);
		col += vec3(1.0, 0.85, 0.6) * rays * pow(max(cs, 0.0), 10.0) * 0.35 * max(day, dusk);
		// high cirrus
		float ci = cm_fbm(vec2(uv.x * 0.6, uv.y * 2.4) + cloud_offset * 3.0, 4);
		col = mix(col, lit * (0.6 + 0.4 * day), smoothstep(0.62, 0.85, ci) * 0.25 * smoothstep(0.02, 0.3, d.y));
	}
	if (d.y < 0.0) {
		col = mix(col, mix(horizon_night, horizon_day * 0.7, day), smoothstep(0.0, -0.15, d.y));
	}
	COLOR = col * exposure;
}
