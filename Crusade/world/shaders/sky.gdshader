shader_type sky;
render_mode use_quarter_res_pass;
// Physically-inspired sky (Preetham-style single scattering, as in Godot's PhysicalSky),
// moon and stars, plus a brooding cloud deck: billowing clouds with dark bases and sun-lit
// rims, towering storm banks on the horizon, crepuscular rays through the gaps, lightning.
// Clouds and rays are computed in the quarter-resolution pass (premultiplied colour +
// coverage) and composited at full resolution. The sun/moon directions are passed
// explicitly so the sky stays correct when the sun light is switched off at night.

uniform vec3 sun_vec = vec3(0.0, 1.0, 0.0);
uniform vec3 moon_vec = vec3(0.0, -1.0, 0.0);
uniform vec3 sun_tint : source_color = vec3(1.0);
uniform float rayleigh = 2.0;
uniform vec3 rayleigh_color : source_color = vec3(0.26, 0.41, 0.58);
uniform float mie = 0.005;
uniform float mie_eccentricity = 0.8;
uniform vec3 mie_color : source_color = vec3(0.69, 0.729, 0.812);
uniform float turbidity = 10.0;
uniform float sun_disk_scale = 1.0;
uniform float exposure = 0.1;
uniform vec3 ground_color : source_color = vec3(0.32, 0.26, 0.2);
uniform float cloud_cover = 0.25;
uniform float cloud_dark = 0.0;
uniform vec3 dust_color : source_color = vec3(0.75, 0.6, 0.42);
uniform float dust = 0.0;
uniform float star_strength = 1.0;
uniform float moon_phase = 0.7;
uniform float time_s = 0.0;
uniform vec2 wind_dir = vec2(1.0, 0.3);
uniform float towers = 0.5;      // storm banks on the horizon
uniform float rays = 0.6;        // crepuscular rays through cloud gaps
uniform float sky_gain = 0.85;   // clear-sky brightness
uniform float sky_desat = 0.3;   // clear-sky desaturation
uniform float flash = 0.0;       // lightning

const vec3 UP = vec3(0.0, 1.0, 0.0);
const float rayleigh_zenith_size = 8.4e3;
const float mie_zenith_size = 1.25e3;

float hg(float c, float g) {
	return 0.0795774715459 * (1.0 - g * g) / pow(1.0 + g * g - 2.0 * g * c, 1.5);
}

float hash13(vec3 p) {
	p = fract(p * 0.1031);
	p += dot(p, p.zyx + 31.32);
	return fract((p.x + p.y) * p.z);
}

float hash12(vec2 p) {
	vec3 p3 = fract(vec3(p.xyx) * 0.1031);
	p3 += dot(p3, p3.yzx + 33.33);
	return fract((p3.x + p3.y) * p3.z);
}

float vnoise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	float a = hash12(i);
	float b = hash12(i + vec2(1.0, 0.0));
	float c = hash12(i + vec2(0.0, 1.0));
	float d = hash12(i + vec2(1.0, 1.0));
	return mix(mix(a, b, f.x), mix(c, d, f.x), f.y);
}

float fbm(vec2 p) {
	float s = 0.0;
	float a = 0.5;
	for (int i = 0; i < 5; i++) {
		s += a * vnoise(p);
		p = p * 2.03 + vec2(17.1, 9.3);
		a *= 0.5;
	}
	return s;
}

float fbm3(vec2 p) {
	float s = 0.0;
	float a = 0.5;
	for (int i = 0; i < 3; i++) {
		s += a * vnoise(p);
		p = p * 2.03 + vec2(17.1, 9.3);
		a *= 0.5;
	}
	return s * 1.14;
}

vec3 scatter(vec3 dir, vec3 ldir, float energy, vec3 lcol) {
	float zen_cos = clamp(dot(UP, ldir), -1.0, 1.0);
	float sun_energy = max(0.0, 1.0 - exp(-((PI * 0.5) - acos(zen_cos)))) * energy;
	float sun_fade = 1.0 - clamp(1.0 - exp(ldir.y), 0.0, 1.0);
	float rc = rayleigh - (1.0 - sun_fade);
	vec3 rb = rc * rayleigh_color * 0.0001;
	vec3 mb = turbidity * mie * mie_color * 0.000434;
	float zenith = acos(max(0.0, dot(UP, dir)));
	float om = 1.0 / (cos(zenith) + 0.15 * pow(93.885 - degrees(zenith), -1.253));
	vec3 ext = exp(-(rb * rayleigh_zenith_size * om + mb * mie_zenith_size * om));
	float ct = dot(dir, ldir);
	float rp = (3.0 / (16.0 * PI)) * (1.0 + pow(ct * 0.5 + 0.5, 2.0));
	vec3 brt = rb * rp;
	vec3 bmt = mb * hg(ct, mie_eccentricity);
	vec3 lin = pow(sun_energy * ((brt + bmt) / (rb + mb)) * (1.0 - ext), vec3(1.5));
	lin *= mix(vec3(1.0), pow(sun_energy * ((brt + bmt) / (rb + mb)) * ext, vec3(0.5)), clamp(pow(1.0 - zen_cos, 5.0), 0.0, 1.0));
	lin *= mix(ground_color, vec3(1.0), smoothstep(-0.1, 0.1, dot(UP, dir)));
	float sd = smoothstep(cos(0.0093 * sun_disk_scale), cos(0.0093 * sun_disk_scale * 0.5), ct);
	vec3 l0 = (sun_energy * 1900.0 * ext) * sd * lcol;
	vec3 col = (lin + l0) * 0.04;
	return pow(max(col, vec3(0.0)), vec3(1.0 / (1.2 + 1.2 * sun_fade))) * exposure;
}

float deck_base(vec2 uv) {
	return fbm(uv * 1.1) * 0.78;
}

vec3 night_sky(vec3 dir, vec3 mdir) {
	vec3 n = scatter(dir, mdir, 1000.0, vec3(0.8, 0.9, 1.0)) * 0.007 * smoothstep(-0.05, 0.2, mdir.y);
	return n + vec3(0.006, 0.0105, 0.024) * (1.0 - 0.5 * max(dir.y, 0.0));
}

void sky() {
	vec3 dir = EYEDIR;
	vec3 sdir = normalize(sun_vec);
	vec3 mdir = normalize(moon_vec);
	float day = smoothstep(-0.12, 0.08, sdir.y);
	vec3 night = night_sky(dir, mdir);

	if (AT_QUARTER_RES_PASS) {
		// ---- clouds, storm banks and rays (premultiplied colour, coverage) ----
		vec4 cl = vec4(0.0);
		float sun_lum = max(day, 0.0) * exposure * 9.0;
		float moon_lum = (1.0 - day) * smoothstep(-0.05, 0.25, mdir.y);
		vec3 lit = mix(vec3(1.0), sun_tint, 0.8) * sun_lum + vec3(0.05, 0.065, 0.1) * moon_lum * exposure * 9.0;
		vec3 amb = scatter(UP, sdir, 1000.0, sun_tint) * 0.5 + night * 2.2;
		vec3 base = amb * 0.5 + lit * 0.05;     // shadowed undersides
		base *= mix(1.0, 0.55, cloud_dark);
		lit *= mix(1.0, 0.5, cloud_dark);
		vec2 drift = wind_dir * time_s * 0.0016;
		vec2 sun_h = normalize(sdir.xz + vec2(1e-4, 0.0));
		float thr = 1.0 - cloud_cover;
		if (dir.y > 0.0 && cloud_cover > 0.01) {
			vec2 uv = dir.xz / (dir.y + 0.06) * 0.9 + drift;
			float b0 = deck_base(uv);
			float d = b0 + fbm3(uv * 3.4 + vec2(3.1, 1.7)) * 0.3;
			float cov = smoothstep(thr - 0.08, thr + 0.3, d) * smoothstep(0.0, 0.1, dir.y);
			// light reaching this cloud point through the cloud towards the sun
			float ds = deck_base(uv + sun_h * 0.11) + (d - b0);
			float shade = exp(-max(ds - thr, 0.0) * 4.0);
			float thick = smoothstep(thr, thr + 0.5, d);
			float sd = max(dot(dir, sdir), 0.0);
			float rim = pow(sd, 6.0) * (1.0 - thick) * 7.2 * max(sdir.y + 0.1, 0.0);
			float k = clamp(shade * (1.0 - 0.7 * thick), 0.0, 1.0);
			vec3 cc = mix(base, lit, k) + lit * clamp(rim, 0.0, 1.5) * 0.6;
			cc += flash * vec3(0.7, 0.76, 1.0) * (0.35 + thick) * 1.6;
			cl = vec4(cc, 1.0) * cov * 0.96;
		}
		if (towers > 0.01 && dir.y > -0.04 && dir.y < 0.5) {
			// towering cumulonimbus banks along the horizon
			vec2 hd = normalize(dir.xz + vec2(1e-5, 0.0));
			float prof = fbm3(hd * 2.2 + vec2(7.0, 3.0));
			float th = (0.02 + 0.3 * pow(clamp((prof - 0.32) * 1.7, 0.0, 1.0), 1.5)) * towers;
			float y = dir.y + 0.02;
			float billow = fbm(hd * 6.5 + vec2(y * 24.0, y * 12.0) + drift * 0.3);
			float tden = smoothstep(th + 0.012, th - 0.03, y + (billow - 0.5) * 0.07);
			tden *= smoothstep(0.18, 0.4, billow + 0.15) * step(-0.04, dir.y);
			float side = 0.5 + 0.5 * dot(hd, sun_h);
			float up_lit = smoothstep(0.0, max(th, 0.01), y) * (0.55 + 0.6 * billow);
			vec3 tc = mix(base * 0.75, lit * 0.85, clamp(up_lit * (0.3 + 0.7 * side), 0.0, 1.0));
			tc += flash * vec3(0.6, 0.65, 0.9) * billow * 1.2;
			// aerial perspective: distant banks melt into the horizon
			vec3 hz = scatter(normalize(vec3(dir.x, 0.04, dir.z)), sdir, 1000.0, sun_tint) * sky_gain + night;
			tc = mix(tc, hz, 0.28);
			cl += vec4(tc, 1.0) * tden * (1.0 - cl.a);
		}
		if (rays > 0.01 && sdir.y > -0.04 && cloud_cover > 0.05 && day > 0.01) {
			// crepuscular rays: is the path towards the sun open or clouded?
			float sd = max(dot(dir, sdir), 0.0);
			float wgt = pow(sd, 3.0);
			if (wgt > 0.02) {
				float open = 0.0;
				for (int i = 1; i <= 5; i++) {
					vec3 di = normalize(mix(dir, sdir, float(i) / 6.0));
					if (di.y > 0.0) {
						vec2 ui = di.xz / (di.y + 0.06) * 0.9 + drift;
						open += 1.0 - smoothstep(thr - 0.08, thr + 0.3, fbm3(ui * 1.1) * 0.78 + 0.15);
					} else {
						open += 1.0;
					}
				}
				open /= 5.0;
				cl.rgb += lit * 0.1 * rays * wgt * open * open * (1.0 - cl.a * 0.6);
			}
		}
		COLOR = cl.rgb;
		ALPHA = cl.a;
	} else {
		vec3 col = scatter(dir, sdir, 1000.0, sun_tint);
		// gothic: a darker, greyer clear sky
		float l = dot(col, vec3(0.3, 0.55, 0.15));
		col = mix(col, vec3(l) * vec3(0.95, 1.0, 1.08), sky_desat) * sky_gain;
		col = col + night * (1.0 - day);
		float above = smoothstep(-0.02, 0.06, dir.y);
		// stars
		if (star_strength > 0.0 && day < 0.99) {
			vec3 sp = dir * 260.0;
			vec3 cell = floor(sp);
			float h = hash13(cell);
			if (h > 0.9965) {
				vec3 c = cell + 0.5 + (vec3(hash13(cell + 7.1), hash13(cell + 3.3), hash13(cell + 1.7)) - 0.5) * 0.6;
				float d = length(sp - c);
				float tw = 0.7 + 0.3 * sin(time_s * (2.0 + h * 40.0) + h * 100.0);
				float b = smoothstep(0.32, 0.0, d) * (h - 0.9965) / 0.0035;
				vec3 sc = mix(vec3(0.75, 0.85, 1.0), vec3(1.0, 0.85, 0.7), hash13(cell + 11.0));
				col += sc * b * b * 3.0 * tw * (1.0 - day) * star_strength * above;
			}
			vec3 gal = normalize(vec3(0.3, 0.5, -0.8));
			float band = exp(-pow(dot(dir, gal) * 4.0, 2.0)) * fbm(dir.xz * 6.0 + dir.y * 3.0);
			col += vec3(0.02, 0.022, 0.03) * band * (1.0 - day) * star_strength * above;
		}
		// moon disk + glow
		float mc = dot(dir, mdir);
		if (mc > 0.9995) {
			float md = smoothstep(0.99992, 0.99996, mc);
			float mlit = mix(0.25, 1.0, moon_phase);
			float tex = 0.75 + 0.25 * fbm((dir - mdir).xy * 3000.0);
			col += vec3(1.0, 0.97, 0.9) * md * 3.5 * mlit * tex * (1.0 - day * 0.8) * above;
		}
		col += vec3(0.55, 0.68, 0.95) * pow(max(mc, 0.0), 300.0) * 0.1 * (1.0 - day) * above;
		// clouds from the quarter-res pass (premultiplied)
		vec4 q = QUARTER_RES_COLOR;
		col = col * (1.0 - q.a) + q.rgb;
		// dust/haze towards the horizon
		float hz = 1.0 - smoothstep(0.0, 0.35 + dust * 0.5, abs(dir.y));
		vec3 dc = dust_color * (scatter(normalize(vec3(dir.x, 0.05, dir.z)), sdir, 1000.0, sun_tint).g * 1.1 + 0.002);
		col = mix(col, dc, clamp(dust, 0.0, 1.0) * mix(0.35, 1.0, hz));
		if (dir.y < 0.0) {
			col = mix(col, ground_color * (0.02 + 0.5 * max(day, 0.0)) * exposure * 6.0, smoothstep(0.0, -0.2, dir.y));
		}
		COLOR = col;
	}
}
