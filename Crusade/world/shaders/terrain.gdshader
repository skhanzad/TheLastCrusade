shader_type spatial;
render_mode cull_back, diffuse_burley, specular_schlick_ggx;
// Terrain splat shader (world module). Heights come from `heightmap` (1 m R32F) in the
// vertex shader; per-pixel normals from the same map. Control maps (2 m RGBA8):
//   ctl_a: R road, G field, B wetness, A burn
//   ctl_b: R field angle (0..pi), G rock, B sand, A fertility
// Layer ids must match world/render/ground_textures.gd LAYERS.

#define L_GRASS 0
#define L_DRY 1
#define L_SOIL 2
#define L_SAND 3
#define L_CLIFF 4
#define L_SCREE 5
#define L_ROAD 6
#define L_FARM 7
#define L_MUD 8
#define L_PEBBLES 9
#define L_CRACKED 10
#define L_SCRUB 11
#define L_COBBLE 12
#define NL 13

uniform sampler2D heightmap : filter_linear, repeat_disable;
uniform sampler2D ctl_a : filter_linear_mipmap, repeat_disable;
uniform sampler2D ctl_b : filter_linear_mipmap, repeat_disable;
uniform sampler2DArray albedo_arr : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2DArray normal_arr : filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2DArray rough_arr : filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D macro_noise : filter_linear_mipmap, repeat_enable;
uniform float layer_scale[NL];
uniform vec3 layer_tint[NL];
uniform float map_half = 768.0;
uniform float hm_size = 1537.0;
uniform bool outer = false;
uniform int biome = 0;
uniform float water_level = -1000.0;
uniform float normal_strength = 0.9;
uniform vec3 dry_tint : source_color = vec3(1.0, 1.0, 1.0);
uniform vec3 green_tint : source_color = vec3(1.0, 1.0, 1.0);
uniform float saturation = 1.0;

varying vec3 wpos;

void vertex() {
	vec3 wp = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	if (!outer) {
		ivec2 lim = ivec2(int(hm_size) - 1);
		ivec2 tc = clamp(ivec2(round(wp.xz + vec2(map_half))), ivec2(0), lim);
		float h = texelFetch(heightmap, tc, 0).r;
		VERTEX.y = h + VERTEX.y;
		wp.y = VERTEX.y;
		// vertex normal (used by shadow normal bias and as the base normal far away)
		int e = max(1, int(UV.x + 0.5));
		float hl = texelFetch(heightmap, clamp(tc - ivec2(e, 0), ivec2(0), lim), 0).r;
		float hr = texelFetch(heightmap, clamp(tc + ivec2(e, 0), ivec2(0), lim), 0).r;
		float hd = texelFetch(heightmap, clamp(tc - ivec2(0, e), ivec2(0), lim), 0).r;
		float hu = texelFetch(heightmap, clamp(tc + ivec2(0, e), ivec2(0), lim), 0).r;
		NORMAL = normalize(vec3(hl - hr, 2.0 * float(e), hd - hu));
	}
	wpos = wp;
}

vec3 height_normal(vec2 xz, float e) {
	vec2 uv = (xz + vec2(map_half + 0.5)) / hm_size;
	float t = e / hm_size;
	float hl = textureLod(heightmap, uv - vec2(t, 0.0), 0.0).r;
	float hr = textureLod(heightmap, uv + vec2(t, 0.0), 0.0).r;
	float hd = textureLod(heightmap, uv - vec2(0.0, t), 0.0).r;
	float hu = textureLod(heightmap, uv + vec2(0.0, t), 0.0).r;
	return normalize(vec3(hl - hr, 2.0 * e, hd - hu));
}

// Macro landscape patches. vegetation.gd replicates these two functions on the CPU
// (`_garrigue` / `_rossa`) so shrubs crowd the dark scrub patches and stay off red soil.
float t_hash(vec2 p) {
	vec3 p3 = fract(vec3(p.xyx) * 0.1031);
	p3 += dot(p3, p3.yzx + 33.33);
	return fract((p3.x + p3.y) * p3.z);
}

float t_vnoise(vec2 p) {
	// same value noise as grass.gdshader (reed-bed pattern)
	vec2 i = floor(p);
	vec2 f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	return mix(mix(t_hash(i), t_hash(i + vec2(1.0, 0.0)), f.x), mix(t_hash(i + vec2(0.0, 1.0)), t_hash(i + vec2(1.0, 1.0)), f.x), f.y);
}

float garrigue_w(vec4 m1, vec4 m2, vec4 m3, float slope) {
	return smoothstep(0.5, 0.64, m2.r * 0.55 + m1.b * 0.45 + (m3.r - 0.5) * 0.14 + slope * 0.7);
}

float rossa_w(vec4 m1, vec4 m2, vec4 m3) {
	return smoothstep(0.54, 0.72, m2.g * 0.6 + m1.g * 0.4 + (m3.g - 0.5) * 0.18);
}

vec3 unpack_n(vec4 t) {
	vec2 xy = (t.rg * 2.0 - 1.0) * normal_strength;
	return vec3(xy, sqrt(max(0.0, 1.0 - dot(xy, xy))));
}

// Planar (top-down) sample of one layer, with near/far re-tiling.
// Returns albedo.rgb + height in .a; world-space normal via n_out; roughness via r_out.
vec4 sample_planar(int id, vec2 uv, vec2 dx, vec2 dy, float far_mix, vec3 n, out vec3 n_out, out float r_out) {
	vec4 a = vec4(0.0);
	vec4 tn = vec4(0.5, 0.5, 1.0, 1.0);
	float r = 0.0;
	if (far_mix < 0.999) {
		vec3 c = vec3(uv, float(id));
		a = textureGrad(albedo_arr, c, dx, dy);
		tn = textureGrad(normal_arr, c, dx, dy);
		r = textureGrad(rough_arr, c, dx, dy).r;
	}
	if (far_mix > 0.001) {
		vec3 c2 = vec3(uv * 0.23 + vec2(0.37, 0.71), float(id));
		vec4 a2 = textureGrad(albedo_arr, c2, dx * 0.23, dy * 0.23);
		vec4 tn2 = textureGrad(normal_arr, c2, dx * 0.23, dy * 0.23);
		float r2 = textureGrad(rough_arr, c2, dx * 0.23, dy * 0.23).r;
		a = mix(a, a2, far_mix);
		tn = mix(tn, tn2, far_mix);
		r = mix(r, r2, far_mix);
	}
	vec3 t = unpack_n(tn);
	// whiteout blend onto the surface normal (Y projection)
	n_out = normalize(vec3(t.x + n.x, abs(t.z) * n.y, -t.y + n.z));
	r_out = r;
	return vec4(a.rgb, dot(a.rgb, vec3(0.3, 0.5, 0.2)));
}

// Triplanar sample (cliffs).
vec4 sample_tri(int id, vec3 p, vec3 n, float s, out vec3 n_out, out float r_out) {
	vec3 bw = pow(abs(n), vec3(4.0));
	bw /= (bw.x + bw.y + bw.z);
	vec3 cx = vec3(p.zy * s, float(id));
	vec3 cy = vec3(p.xz * s, float(id));
	vec3 cz = vec3(p.xy * s, float(id));
	vec4 ax = texture(albedo_arr, cx);
	vec4 ay = texture(albedo_arr, cy);
	vec4 az = texture(albedo_arr, cz);
	vec3 tx = unpack_n(texture(normal_arr, cx));
	vec3 ty = unpack_n(texture(normal_arr, cy));
	vec3 tz = unpack_n(texture(normal_arr, cz));
	tx = vec3(tx.xy + n.zy, abs(tx.z) * n.x);
	ty = vec3(ty.xy + n.xz, abs(ty.z) * n.y);
	tz = vec3(tz.xy + n.xy, abs(tz.z) * n.z);
	n_out = normalize(tx.zyx * bw.x + ty.xzy * bw.y + tz.xyz * bw.z);
	r_out = texture(rough_arr, cx).r * bw.x + texture(rough_arr, cy).r * bw.y + texture(rough_arr, cz).r * bw.z;
	vec3 a = ax.rgb * bw.x + ay.rgb * bw.y + az.rgb * bw.z;
	return vec4(a, dot(a, vec3(0.3, 0.5, 0.2)));
}

void fragment() {
	vec3 p = wpos;
	float dist = length(VERTEX);
	float e = clamp(dist * 0.0022, 1.0, 6.0);
	vec3 nb = outer ? normalize((INV_VIEW_MATRIX * vec4(NORMAL, 0.0)).xyz) : height_normal(p.xz, e);
	vec2 cuv = (p.xz + vec2(map_half + 1.0)) / (map_half * 2.0 + 2.0);
	vec4 ca = outer ? vec4(0.0, 0.0, biome == 1 ? 0.02 : 0.25, 0.0) : texture(ctl_a, cuv);
	vec4 cb = outer ? vec4(0.0, 0.0, biome == 1 ? 0.75 : 0.0, 0.5) : texture(ctl_b, cuv);
	vec4 m1 = texture(macro_noise, p.xz / 2300.0);
	vec4 m2 = texture(macro_noise, p.xz / 410.0 + vec2(0.31, 0.17));
	vec4 m3 = texture(macro_noise, p.xz / 63.0 + vec2(0.71, 0.53));

	float slope = 1.0 - nb.y;
	float rock = max(cb.g, smoothstep(0.36, 0.6, slope + (m3.r - 0.5) * 0.14));
	float sand = cb.b;
	float wet = ca.b;
	float road = ca.r;
	float field = ca.g;

	float w[NL];
	for (int i = 0; i < NL; i++) {
		w[i] = 0.0;
	}
	if (biome == 1) {
		float flats = smoothstep(0.45, 0.7, m1.b * 0.6 + m2.g * 0.4 + (m3.r - 0.5) * 0.15);
		float cracked = flats * (1.0 - sand);
		float gravel = (1.0 - sand) * (1.0 - cracked);
		w[L_SAND] = sand;
		w[L_CRACKED] = cracked;
		w[L_SCREE] = gravel * 0.55;
		w[L_SOIL] = gravel * smoothstep(0.5, 0.7, m2.r * 0.7 + m3.g * 0.3) * 0.5;
		w[L_DRY] = gravel * 0.25 + smoothstep(0.3, 0.6, wet) * 0.6;
		w[L_GRASS] = smoothstep(0.62, 0.92, wet);
	} else {
		// green season: a lush sward on the flats, in the valleys and along water; drier,
		// stonier hill slopes and garrigue patches for contrast (grass.gdshader matches this)
		float gw = wet + (m1.r - 0.5) * 0.3 + (m2.b - 0.5) * 0.22 + (m3.g - 0.5) * 0.16;
		float gar = garrigue_w(m1, m2, m3, slope);
		float hill_dry = clamp(smoothstep(0.14, 0.34, slope) + smoothstep(0.66, 0.84, m1.g * 0.6 + m2.r * 0.4) * 0.6, 0.0, 1.0);
		float green = max(smoothstep(0.04, 0.3, gw) * (1.0 - hill_dry * 0.8) * (1.0 - gar * 0.4), smoothstep(0.45, 0.75, gw));
		if (biome == 4) {
			green = max(green, smoothstep(0.3, 0.55, wet) * (1.0 - hill_dry * 0.5));   // marsh: lush wet meadow
		}
		float soil = rossa_w(m1, m2, m3);
		soil = max(soil, smoothstep(0.18, 0.3, slope) * 0.5 * (1.0 - rock));
		// stony limestone ground: scree speckle on slopes, in garrigue and around outcrops
		float stony = smoothstep(0.5, 0.75, m2.a * 0.45 + m3.b * 0.35 + gar * 0.25 + rock * 0.6 + slope * 0.6) * 0.55;
		w[L_GRASS] = green;
		// red soil shows through a thinned sward rather than as bare paint
		w[L_SOIL] = soil * 0.8 * (1.0 - green);
		w[L_SCRUB] = gar * (1.0 - green) * (1.0 - soil * 0.6);
		w[L_DRY] = (1.0 - gar) * (1.0 - green) * (1.0 - soil * 0.55);
		w[L_SCREE] = stony * (1.0 - green);
		if (biome == 3) {
			w[L_SAND] = sand;
		} else {
			w[L_PEBBLES] = sand;
		}
	}
	// overrides: mud at the water's edge, scree, rock, fields, roads
	float ov[6];
	int oi[6];
	// banks: a gravel/pebble strand, then a narrow band of dark mud at the waterline
	float bank_n = (m3.g - 0.5) * 0.08 + (m3.a - 0.5) * 0.05;
	ov[5] = smoothstep(0.9, 0.95, wet + bank_n) * (1.0 - sand * 0.7) * (biome == 1 ? 0.0 : 0.6);
	oi[5] = L_PEBBLES;
	ov[0] = smoothstep(0.95, 0.995, wet + bank_n) * (1.0 - sand * 0.7) * (biome == 1 ? 0.0 : 0.85);
	if (biome == 4) {
		// marsh: broad mud flats and peaty fringes around the open water
		ov[0] = max(ov[0], smoothstep(0.84, 0.95, wet + bank_n * 2.5) * 0.9);
	}
	oi[0] = L_MUD;
	float scree = smoothstep(0.1, 0.38, rock) * (1.0 - smoothstep(0.5, 0.8, rock)) * smoothstep(0.3, 0.6, m3.b + 0.15);
	ov[1] = scree * 0.85;
	oi[1] = L_SCREE;
	ov[2] = smoothstep(0.42, 0.68, rock);
	oi[2] = L_CLIFF;
	ov[3] = field;
	oi[3] = L_FARM;
	ov[4] = smoothstep(0.15, 0.85, road + (m3.a - 0.5) * 0.5 * road);
	oi[4] = L_ROAD;
	for (int q = 0; q < 6; q++) {
		int k = q == 0 ? 5 : q - 1;   // pebble strand first, mud over it
		float x = clamp(ov[k], 0.0, 1.0);
		if (x > 0.0) {
			for (int i = 0; i < NL; i++) {
				w[i] *= (1.0 - x);
			}
			w[oi[k]] += x;
		}
	}

	// top 4 layers
	int id[4] = int[4](0, 0, 0, 0);
	float wt[4] = float[4](0.0, 0.0, 0.0, 0.0);
	for (int i = 0; i < NL; i++) {
		float v = w[i];
		if (v > wt[3]) {
			if (v > wt[0]) {
				wt[3] = wt[2]; id[3] = id[2]; wt[2] = wt[1]; id[2] = id[1]; wt[1] = wt[0]; id[1] = id[0]; wt[0] = v; id[0] = i;
			} else if (v > wt[1]) {
				wt[3] = wt[2]; id[3] = id[2]; wt[2] = wt[1]; id[2] = id[1]; wt[1] = v; id[1] = i;
			} else if (v > wt[2]) {
				wt[3] = wt[2]; id[3] = id[2]; wt[2] = v; id[2] = i;
			} else {
				wt[3] = v; id[3] = i;
			}
		}
	}

	vec2 dpx = dFdx(p.xz);
	vec2 dpy = dFdy(p.xz);
	float far_mix = smoothstep(40.0, 160.0, dist);
	float fang = cb.r * PI;
	mat2 frot = mat2(vec2(cos(fang), sin(fang)), vec2(-sin(fang), cos(fang)));

	vec4 smp[4];
	vec3 nrm[4];
	float rg[4];
	float hmax = -10.0;
	for (int k = 0; k < 4; k++) {
		smp[k] = vec4(0.0);
		nrm[k] = nb;
		rg[k] = 0.9;
		if (wt[k] > 0.02) {
			int l = id[k];
			float s = 1.0 / layer_scale[l];
			if (l == L_CLIFF && slope > 0.22) {
				smp[k] = sample_tri(l, p, nb, s, nrm[k], rg[k]);
			} else {
				vec2 uv = p.xz * s;
				vec2 gx = dpx * s;
				vec2 gy = dpy * s;
				if (l == L_FARM) {
					uv = frot * uv;
					gx = frot * gx;
					gy = frot * gy;
				}
				smp[k] = sample_planar(l, uv, gx, gy, far_mix, nb, nrm[k], rg[k]);
			}
			smp[k].rgb *= layer_tint[l];
			if (biome != 1) {
				float sl = dot(smp[k].rgb, vec3(0.299, 0.587, 0.114));
				if (l == L_SOIL) {
					// terra rossa: the cached layer is desaturated for the desert; re-redden it
					smp[k].rgb = mix(vec3(sl), smp[k].rgb, 1.18) * vec3(0.95, 0.86, 0.8);
				} else if (l == L_CLIFF || l == L_SCREE) {
					// pale grey Levantine limestone instead of tan sandstone
					smp[k].rgb = mix(smp[k].rgb, vec3(sl) * vec3(1.06, 1.05, 1.0) * 1.12, l == L_CLIFF ? 0.72 : 0.45);
				} else if (l == L_GRASS) {
					// lush spring sward
					smp[k].rgb = mix(vec3(sl), smp[k].rgb, 1.08) * vec3(0.97, 1.02, 0.88);
				}
			}
			hmax = max(hmax, smp[k].a + wt[k]);
		}
	}
	// height-based blend
	vec3 alb = vec3(0.0);
	vec3 n = vec3(0.0);
	float rough = 0.0;
	float tot = 0.0;
	for (int k = 0; k < 4; k++) {
		if (wt[k] > 0.02) {
			float b = max(smp[k].a + wt[k] - hmax + 0.3, 0.0) * wt[k];
			alb += smp[k].rgb * b;
			n += nrm[k] * b;
			rough += rg[k] * b;
			tot += b;
		}
	}
	tot = max(tot, 1e-4);
	alb /= tot;
	rough /= tot;
	n = normalize(n);

	// large-scale breakup (sun-bleached vs. darker patches)
	alb *= mix(vec3(0.93, 0.95, 0.98), vec3(1.05, 1.02, 0.96), m1.a);
	alb *= 0.86 + 0.16 * m2.a + 0.12 * m1.b;
	float lum = dot(alb, vec3(0.299, 0.587, 0.114));
	alb = mix(vec3(lum), alb, saturation);
	alb *= mix(vec3(1.0), dry_tint, clamp(w[L_DRY] + w[L_SCRUB], 0.0, 1.0));
	alb *= mix(vec3(1.0), green_tint, w[L_GRASS]);
	if (biome != 1 && !outer) {
		// straw hue drifts between golden, bleached and grey-sage swards
		float hue = smoothstep(0.3, 0.7, m2.b * 0.6 + m1.r * 0.4);
		alb *= mix(vec3(1.0), mix(vec3(1.05, 1.0, 0.86), vec3(0.93, 0.96, 0.95), hue), clamp(w[L_DRY] * 1.2, 0.0, 1.0));
		// green sward hue: yellow-green flushes and deep / blue-green swales
		float ghue = smoothstep(0.35, 0.75, m2.a * 0.5 + m1.g * 0.3 + m3.r * 0.2);
		float wg = clamp(w[L_GRASS], 0.0, 1.0);
		alb *= mix(vec3(1.0), mix(vec3(1.08, 1.05, 0.8), vec3(0.86, 0.98, 0.96), ghue), wg);
		// sward texture from afar: darker tussocky swales and lighter grazed flats
		alb *= mix(1.0, 0.8 + 0.32 * m3.b, wg);
		// flower meadows read from the RTS camera: crown-daisy gold and anemone-red drifts
		float flw = smoothstep(0.6, 0.8, m2.b * 0.45 + m3.a * 0.55) * wg;
		alb = mix(alb, alb * (m1.a > 0.5 ? vec3(1.45, 1.2, 0.45) : vec3(1.5, 0.78, 0.6)), flw * 0.4);
		// garrigue ground reads darker and greyer (shade and litter under the shrubs)
		alb *= mix(vec3(1.0), vec3(0.8, 0.8, 0.74), clamp(w[L_SCRUB], 0.0, 1.0));
		// field mosaic: stubble, ploughed, green (irrigated) and fallow strips
		float fsel = fract(sin(floor(cb.r * 255.0 + 0.5) * 12.9898) * 43758.5453);
		vec3 ftint = fsel < 0.3 ? vec3(1.14, 1.05, 0.76) : (fsel < 0.55 ? vec3(0.74, 0.66, 0.58) : (fsel < 0.75 ? vec3(0.66, 0.82, 0.46) : vec3(1.0)));
		alb *= mix(vec3(1.0), ftint, smoothstep(0.6, 0.95, field));
	}
	// wet banks
	float wetb = smoothstep(0.9, 0.995, wet) * (biome == 1 ? 0.0 : 1.0);
	alb *= mix(1.0, 0.72, wetb);
	rough = mix(rough, 0.3, wetb * 0.8);
	if (biome == 4 && !outer) {
		// peat: darker, browner wet meadow
		alb *= mix(vec3(1.0), vec3(0.8, 0.78, 0.66), smoothstep(0.55, 0.85, wet));
		// reed beds read from afar as tan-olive stands (same pattern as grass.gdshader mode 3)
		float beds = smoothstep(0.38, 0.62, t_vnoise(p.xz / 26.0 + 5.3) * 0.65 + t_vnoise(p.xz / 6.0) * 0.35);
		beds *= smoothstep(0.76, 0.92, wet) * (1.0 - smoothstep(0.15, 0.4, road)) * (1.0 - smoothstep(0.8, 1.4, water_level - p.y));
		alb = mix(alb, vec3(0.2, 0.19, 0.09) * (0.75 + 0.5 * m3.b), beds * 0.6);
		// puddles and wet sheen on the mud, churned by hooves and feet
		float mud = smoothstep(0.84, 0.95, wet + bank_n * 2.5) * (1.0 - smoothstep(0.15, 0.4, road));
		float pud = smoothstep(0.62, 0.72, m3.r * 0.55 + t_vnoise(p.xz / 2.7) * 0.45) * mud;
		alb *= mix(1.0, 0.5, pud);
		rough = mix(rough, 0.35, mud * 0.6);
		rough = mix(rough, 0.05, pud);
	}
	// below the sea line: wet sand
	if (water_level > -500.0) {
		float under = 1.0 - smoothstep(water_level - 0.2, water_level + 0.7, p.y);
		alb *= mix(1.0, 0.68, under);
		rough = mix(rough, 0.25, under);
	}
	// burn marks / churned earth
	float burn = ca.a;
	float charcoal = smoothstep(0.55, 0.95, burn + (m3.a - 0.5) * 0.3);
	alb = mix(alb, alb * vec3(0.55, 0.48, 0.42), smoothstep(0.05, 0.5, burn));
	alb = mix(alb, vec3(0.035, 0.032, 0.03), charcoal * 0.85);
	rough = mix(rough, 1.0, burn);

	ALBEDO = alb;
	ROUGHNESS = clamp(rough, 0.05, 1.0);
	SPECULAR = 0.35;
	NORMAL = normalize((VIEW_MATRIX * vec4(n, 0.0)).xyz);
}
