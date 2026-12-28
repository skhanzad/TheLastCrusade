// Shared helpers for the campaign map shaders.

float cm_hash12(vec2 p) {
	vec3 p3 = fract(vec3(p.xyx) * 0.1031);
	p3 += dot(p3, p3.yzx + 33.33);
	return fract((p3.x + p3.y) * p3.z);
}

vec2 cm_hash22(vec2 p) {
	vec3 p3 = fract(vec3(p.xyx) * vec3(0.1031, 0.1030, 0.0973));
	p3 += dot(p3, p3.yzx + 33.33);
	return fract((p3.xx + p3.yz) * p3.zy);
}

float cm_noise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	float a = cm_hash12(i);
	float b = cm_hash12(i + vec2(1.0, 0.0));
	float c = cm_hash12(i + vec2(0.0, 1.0));
	float d = cm_hash12(i + vec2(1.0, 1.0));
	return mix(mix(a, b, f.x), mix(c, d, f.x), f.y);
}

float cm_fbm(vec2 p, int oct) {
	float s = 0.0;
	float a = 0.5;
	float t = 0.0;
	for (int i = 0; i < oct; i++) {
		s += a * cm_noise(p);
		t += a;
		p = mat2(vec2(1.6, 1.2), vec2(-1.2, 1.6)) * p + vec2(17.1, 9.3);
		a *= 0.5;
	}
	return s / t;
}

// Cloud field shared by the cloud layer and the cloud shadows on the ground (map km).
float cm_clouds(vec2 p, vec2 offset, float cover) {
	vec2 q = p * 0.0105 + offset;
	float n = cm_fbm(q, 5);
	float d = cm_fbm(q * 3.1 + vec2(4.1, 2.7), 3);
	float v = n * 0.78 + d * 0.32;
	return smoothstep(1.0 - cover - 0.06, 1.0 - cover + 0.22, v);
}

float cm_luma(vec3 c) {
	return dot(c, vec3(0.299, 0.587, 0.114));
}
