shader_type spatial;
render_mode cull_disabled, diffuse_lambert_wrap;
// Faction banners (settlements, parties, camps). Vertex colour alpha 1 marks cloth; the cloth
// waves along UV.x and takes INSTANCE_CUSTOM.rgb; INSTANCE_CUSTOM.a selects the emblem:
// 0 plain, 1 cross (Latin realms), 2 bordered field with a central roundel (Muslim realms),
// 3 ragged plain (bandits).

uniform float time_s = 0.0;
uniform float wave = 1.0;

varying vec4 v_custom;
varying float v_cloth;

void vertex() {
	v_custom = INSTANCE_CUSTOM;
	v_cloth = COLOR.a;
	if (COLOR.a > 0.5) {
		float ph = time_s * 4.0 + float(INSTANCE_ID) * 1.7 - UV.x * 6.0;
		float amp = UV.x * 0.22 * wave;
		VERTEX.z += sin(ph) * amp * 0.25;
		VERTEX.y += cos(ph * 0.7) * amp * 0.05;
	}
}

void fragment() {
	vec3 col = COLOR.rgb;
	if (v_cloth > 0.5) {
		vec3 fc = v_custom.rgb;
		vec3 trim = mix(vec3(0.95, 0.92, 0.82), vec3(0.88, 0.72, 0.30), step(1.5, v_custom.a));
		float e = v_custom.a;
		vec2 u = UV;
		if (e > 0.5 && e < 1.5) {
			float cross = max(step(abs(u.x - 0.36), 0.07), step(abs(u.y - 0.5), 0.11));
			fc = mix(fc, trim, cross);
		} else if (e > 1.5 && e < 2.5) {
			float border = 1.0 - step(0.08, u.x) * step(u.x, 0.92) * step(0.12, u.y) * step(u.y, 0.88);
			float roundel = step(length((u - vec2(0.42, 0.5)) * vec2(1.6, 1.0)), 0.17);
			fc = mix(fc, trim, max(border, roundel));
		} else if (e > 2.5) {
			if (u.x > 0.75 && fract(u.y * 4.0) > 0.5) {
				discard;
			}
			fc *= 0.6;
		}
		col = fc * (0.85 + 0.15 * sin(UV.x * 20.0 + time_s * 4.0));
	}
	ALBEDO = col;
	ROUGHNESS = 0.8;
	BACKLIGHT = v_cloth > 0.5 ? v_custom.rgb * 0.35 : vec3(0.0);
}
