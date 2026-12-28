// Overlay (material_overlay) for damaged / burning buildings: soot that climbs from the
// openings and roof as char_amount rises, and jagged cracks as crack_amount rises.
// World-space triplanar noise, so it needs no UVs. Per-building values: instance uniforms.
shader_type spatial;
render_mode blend_mix, depth_draw_never, cull_back, diffuse_lambert, specular_disabled;

uniform sampler2D noise_tex : hint_default_white, filter_linear_mipmap, repeat_enable;
instance uniform float char_amount = 0.0;
instance uniform float crack_amount = 0.0;

varying vec3 wp;
varying vec3 wn;
varying float hy;

void vertex() {
	wp = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	wn = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
	hy = VERTEX.y;
}

vec4 tri(vec3 p, vec3 n, float s) {
	vec3 b = pow(abs(n), vec3(4.0));
	b /= (b.x + b.y + b.z);
	return texture(noise_tex, p.zy * s) * b.x + texture(noise_tex, p.xz * s) * b.y + texture(noise_tex, p.xy * s) * b.z;
}

void fragment() {
	vec4 n = tri(wp, wn, 0.09);
	vec4 m = tri(wp, wn, 0.31);
	float soot_field = n.r * 0.65 + m.a * 0.35 + clamp(hy * 0.04, 0.0, 0.3);
	float soot = smoothstep(1.0 - char_amount * 1.15, 1.15 - char_amount * 1.15, soot_field);
	float c1 = abs(m.b - 0.5);
	float cmask = smoothstep(1.0 - crack_amount, 1.0 - crack_amount + 0.2, n.b);
	float crack = (1.0 - smoothstep(0.0, 0.025, c1)) * cmask;
	float a = max(soot * 0.94, crack * 0.9);
	if (a < 0.01) {
		discard;
	}
	ALBEDO = mix(vec3(0.02, 0.018, 0.016), vec3(0.06, 0.05, 0.045), m.r);
	ROUGHNESS = 1.0;
	ALPHA = a;
}
