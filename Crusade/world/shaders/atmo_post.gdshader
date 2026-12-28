shader_type spatial;
render_mode unshaded, blend_premul_alpha, depth_draw_never, depth_test_disabled, cull_disabled, fog_disabled, shadows_disabled;
// Full-screen atmosphere pass (a 2x2 quad drawn after the opaque scene and the water,
// before other transparents; see render/atmosphere.gd):
//  - drifting cloud shadows on the ground (the sun breaking through broken overcast)
//  - valley mist: ray-marched ground fog that pools below a ceiling height map (valleys,
//    rivers, marsh water, sea), thick at dawn/dusk, burnt off at noon
//  - sun shafts: in-scattering along the view ray, lit where the cloud gaps let sun through
//  - a slight vignette
// Everything is multiplicative/additive on the frame (premultiplied alpha), so it costs one
// depth read plus a few texture samples per step. Orthographic cameras skip the pass.

global uniform vec3 sun_dir;

uniform sampler2D depth_tex : hint_depth_texture, filter_nearest, repeat_disable;
uniform sampler2D ceil_tex : filter_linear, repeat_disable;     // R: mist ceiling height (m)
uniform sampler2D cloud_tex : filter_linear, repeat_enable;     // R: cloud density (seamless)
uniform float map_half = 768.0;
uniform float ceil_max = 0.0;          // highest ceiling incl. rise (march bound)
uniform float mist_rise = 0.0;         // m added to the ceiling (dawn/dusk ground fog)
uniform float mist_density = 0.05;     // extinction per m at full depth
uniform float mist_max = 0.6;
uniform vec3 mist_color = vec3(0.5);   // lit mist colour (linear HDR)
uniform vec3 sun_color = vec3(1.0);    // sun colour * energy (linear HDR)
uniform float shaft_density = 0.0;
uniform float cloud_scale = 2400.0;    // m per cloud texture tile
uniform vec2 cloud_offset = vec2(0.0);
uniform float cloud_cover = 0.5;
uniform float cloud_shadow = 0.35;
uniform float ground_ref = 0.0;
uniform float vignette = 0.22;
uniform float time_s = 0.0;
uniform int steps = 10;
uniform int shaft_steps = 8;

void vertex() {
	POSITION = vec4(VERTEX.xy, 1.0, 1.0);
	if (PROJECTION_MATRIX[3][3] != 0.0) {
		POSITION = vec4(2.0, 2.0, 2.0, 1.0);   // orthographic (minimap/portraits): skip
	}
}

float cloud_at(vec3 p, vec3 L) {
	// project along the sun onto the reference plane: 1 = under a cloud
	vec2 g = p.xz - L.xz / max(L.y, 0.12) * (p.y - ground_ref);
	float n = texture(cloud_tex, (g - cloud_offset) / cloud_scale).r;
	return smoothstep(1.0 - cloud_cover - 0.07, 1.0 - cloud_cover + 0.1, n);
}

float ign(vec2 fc) {
	return fract(52.9829189 * fract(dot(fc, vec2(0.06711056, 0.00583715))));
}

void fragment() {
	float depth = textureLod(depth_tex, SCREEN_UV, 0.0).r;
	vec3 ndc = vec3(SCREEN_UV * 2.0 - 1.0, depth);
	bool sky = depth <= 1e-7;
	vec4 vp = INV_PROJECTION_MATRIX * vec4(ndc.xy, sky ? 1.0 : depth, 1.0);
	vp.xyz /= vp.w;
	vec3 cam = INV_VIEW_MATRIX[3].xyz;
	vec3 rd = normalize((INV_VIEW_MATRIX * vec4(vp.xyz, 0.0)).xyz);
	float dist = sky ? 4000.0 : length(vp.xyz);
	vec3 wp = cam + rd * dist;
	vec3 L = normalize(sun_dir);
	float jit = ign(FRAGCOORD.xy);

	// cloud shadow on the surface (fades out with distance into the haze)
	float cs = 1.0;
	if (!sky && cloud_shadow > 0.001) {
		cs = 1.0 - cloud_shadow * cloud_at(wp, L) * (1.0 - smoothstep(700.0, 2400.0, dist));
	}

	// valley mist: march the part of the ray below the highest ceiling
	float od = 0.0;
	float mist_lit = 0.0;
	if (steps > 0 && mist_max > 0.001) {
		float top = ceil_max;
		float t0 = 0.0;
		float t1 = min(dist, 2800.0);   // beyond, the far fade has removed the mist
		if (cam.y > top) {
			t0 = rd.y < -1e-4 ? (cam.y - top) / -rd.y : t1;
		}
		if (rd.y > 1e-4) {
			t1 = min(t1, max((top - cam.y) / rd.y, 0.0));
		}
		if (t0 < t1) {
			// denser sampling near the camera (power-law spacing), jittered per pixel
			float span = t1 - t0;
			float prev = 0.0;
			for (int i = 0; i < steps; i++) {
				float u1 = pow(float(i + 1) / float(steps), 1.35);
				float uj = pow((float(i) + jit) / float(steps), 1.35);
				float dt = (u1 - prev) * span;
				prev = u1;
				float t = t0 + uj * span;
				vec3 p = cam + rd * t;
				vec2 uv = (p.xz + vec2(map_half)) / (2.0 * map_half);
				float wisp = texture(cloud_tex, p.xz / 260.0 + vec2(time_s * 0.004, time_s * 0.0023)).r;
				float c = textureLod(ceil_tex, uv, 0.0).r + mist_rise + (wisp - 0.5) * 2.4;
				float hb = c - p.y;
				if (hb > 0.0) {
					float edge = smoothstep(map_half, map_half - 120.0, max(abs(p.x), abs(p.z)));
					float far = 1.0 - smoothstep(1400.0, 2800.0, t);
					float d = mist_density * smoothstep(0.0, 8.0, hb) * (0.5 + wisp) * edge * far;
					// one long far step may not saturate a pixel on its own (grazing hillsides at
					// the mist line would turn into a dot pattern)
					od += min(d * dt, 0.6);
				}
			}
		}
	}
	float a = min(1.0 - exp(-od), mist_max);

	// sun shafts through the cloud gaps (in-scattering along the ray)
	vec3 ins = vec3(0.0);
	if (shaft_steps > 0 && shaft_density > 0.0) {
		float len = min(dist, 900.0);
		float dt = len / float(shaft_steps);
		float lit = 0.0;
		for (int i = 0; i < shaft_steps; i++) {
			vec3 p = cam + rd * ((float(i) + jit) * dt);
			lit += 1.0 - cloud_at(p, L);
		}
		float cosv = max(dot(rd, L), 0.0);
		float phase = 0.12 + 0.9 * pow(cosv, 6.0) + 0.5 * pow(cosv, 40.0);
		ins = sun_color * shaft_density * phase * lit * dt * (sky ? 0.5 : 1.0);
	}

	// vignette
	vec2 q = (SCREEN_UV - 0.5) * vec2(VIEWPORT_SIZE.x / VIEWPORT_SIZE.y, 1.0);
	float v = 1.0 - vignette * smoothstep(0.35, 1.05, length(q));

	float fwd = pow(max(dot(rd, L), 0.0), 4.0);
	vec3 mc = mist_color + sun_color * 0.08 * fwd;
	float keep = (1.0 - a) * v * cs;
	ALBEDO = v * (mc * a + ins * (1.0 - a));
	ALPHA = 1.0 - keep;
}
