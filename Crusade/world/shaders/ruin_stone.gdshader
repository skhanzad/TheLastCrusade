shader_type spatial;
// Weathered masonry of the landmark ruins (life/landmarks.gd).
//  - ashlar: level courses of varying height and staggered blocks of varying length, drawn
//    from the world position (courses run level round the whole building), with chipped,
//    rounded arrises (normal tilt into the joints, an eroded joint line) and per-block tone
//  - limestone detail texture (triplanar), rain streaks, a damp foot
//  - moss on ledges, tops and at the base; ivy climbing the walls in patches
// COLOR.rgb: stone tone (damp foot / soot baked per vertex). COLOR.a: 1 ashlar face,
// 0.5 a single dressed stone (no joints), 0 rubble core and heaps.
render_mode diffuse_burley, specular_schlick_ggx;

uniform sampler2D detail_tex : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform float detail_scale = 0.45;
uniform float moss_amount = 1.0;   // biome: green and damp (marsh) .. dry (desert)
instance uniform float ground_y = 0.0;   // site ground level: courses and moss start here

varying vec3 wpos;
varying vec3 wnrm;

float h21(vec2 p) {
	p = fract(p * vec2(123.34, 456.21));
	p += dot(p, p + 45.32);
	return fract(p.x * p.y);
}

float vn(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	return mix(mix(h21(i), h21(i + vec2(1.0, 0.0)), f.x), mix(h21(i + vec2(0.0, 1.0)), h21(i + vec2(1.0, 1.0)), f.x), f.y);
}

void vertex() {
	wpos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	wnrm = normalize(mat3(MODEL_MATRIX) * NORMAL);
}

void fragment() {
	vec3 n = normalize(wnrm);
	float hy = wpos.y - ground_y;
	float kind = COLOR.a;
	float vert = 1.0 - smoothstep(0.55, 0.85, abs(n.y));
	// face frame: along the face (horizontal) and up
	vec3 T = normalize(vec3(-n.z, 0.0, n.x) + vec3(1e-4, 0.0, 0.0));
	vec3 B = vert > 0.5 ? vec3(0.0, 1.0, 0.0) : normalize(cross(n, T));
	float along = dot(wpos, T);
	vec2 fp = vec2(along, hy);
	// joints fade out once they get thinner than a pixel (no dark moire grid at range)
	float near_ = 1.0 - smoothstep(0.012, 0.045, length(fwidth(fp)));

	vec3 bw = pow(abs(n), vec3(4.0));
	bw /= bw.x + bw.y + bw.z;
	vec3 det = texture(detail_tex, wpos.zy * detail_scale).rgb * bw.x
		+ texture(detail_tex, wpos.xz * detail_scale).rgb * bw.y
		+ texture(detail_tex, wpos.xy * detail_scale).rgb * bw.z;

	vec3 alb = COLOR.rgb;
	float rough = 0.92;
	vec2 tilt = vec2(0.0);
	float joint = 0.0;
	if (kind > 0.75 && vert > 0.01) {
		// level courses from the ground; blocks of varying length, staggered per course
		float cy = hy + 0.6;
		float ch = 0.43;
		float row = floor(cy / ch);
		float fy = fract(cy / ch);
		float bl = mix(0.48, 1.1, h21(vec2(row, 3.1)));
		float x = along / bl + h21(vec2(row, 7.7));
		float bi = floor(x);
		vec2 f = vec2(fract(x) * bl, fy * ch);
		vec2 e2 = min(f, vec2(bl, ch) - f);
		// chipped arrises: the joint edge erodes unevenly, wider where corners broke off
		float chip = vn(fp * 6.0 + bi * 3.1) * 0.016 + vn(fp * 21.0) * 0.006;
		float ed = min(e2.x, e2.y) - chip;
		joint = (1.0 - smoothstep(0.002, 0.009, ed)) * near_;
		float bev = 1.0 - smoothstep(0.0, 0.055, ed);
		vec2 dir = e2.x < e2.y ? vec2(f.x < bl * 0.5 ? -1.0 : 1.0, 0.0) : vec2(0.0, f.y < ch * 0.5 ? -1.0 : 1.0);
		tilt = dir * bev * 0.45 * (1.0 - joint) * near_;
		float bh = h21(vec2(bi, row) + 0.37);
		alb *= mix(0.86, 1.12, bh);
		alb *= mix(vec3(1.0), vec3(1.05, 1.0, 0.9), step(0.72, h21(vec2(bi, row) + 9.1)));   // warmer stones
		alb = mix(alb, alb * 0.55, joint) * mix(0.95, 1.0, near_);
		rough = mix(0.9, 0.98, joint);
	} else if (kind < 0.25) {
		// rubble core and heaps: lumpy packed stones in dusty mortar
		vec2 q = (abs(n.y) > 0.6 ? wpos.xz : fp) * 3.4;
		float c = vn(q) * 0.6 + vn(q * 2.7 + 5.0) * 0.4;
		alb *= mix(0.5, 1.08, smoothstep(0.28, 0.72, c));
		tilt = (vec2(vn(q + 3.0), vn(q + 7.0)) - 0.5) * 0.9;
		rough = 0.97;
	} else {
		alb *= mix(0.9, 1.06, vn(fp * 1.3 + wpos.x));
		tilt = (vec2(vn(fp * 5.0), vn(fp * 5.0 + 9.0)) - 0.5) * 0.25;
	}
	alb *= det * 1.08;
	// rain-washed streaks down the faces, dark damp foot
	float streak = vn(vec2(along * 2.6, hy * 0.12 + 3.0));
	alb *= mix(1.0, 0.86, smoothstep(0.62, 0.9, streak) * vert);
	float foot = 1.0 - smoothstep(0.0, 1.1, hy);
	// moss: ledges, tops, joints and the foot of the wall
	float up = clamp(n.y, 0.0, 1.0);
	float mn = vn(wpos.xz * 0.9 + wpos.y * 0.6) * 0.6 + vn(fp * 4.3 + wpos.z) * 0.4;
	float moss = smoothstep(0.56, 0.8, mn * 0.62 + foot * 0.48 + up * 0.42 + joint * 0.15 - (1.0 - moss_amount) * 0.45);
	moss *= min(moss_amount, 1.0);
	alb = mix(alb, vec3(0.085, 0.12, 0.04) * (0.75 + 0.5 * mn), moss * 0.85);
	rough = mix(rough, 1.0, moss);
	// ivy: patches climbing from the foot, ragged top, leaf texture
	float ivh = 0.8 + 5.5 * vn(vec2(along * 0.16, 1.7));
	float ivp = smoothstep(0.6, 0.7, vn(vec2(along * 0.32 + 11.0, hy * 0.07)) + moss_amount * 0.08 - 0.08);
	float leaves = smoothstep(0.32, 0.58, vn(fp * 10.0));
	float ivy = ivp * (1.0 - smoothstep(ivh - 0.6, ivh, hy + vn(fp * 2.2) * 0.9)) * vert * step(0.25, kind) * leaves;
	ivy *= step(0.2, moss_amount);
	alb = mix(alb, vec3(0.04, 0.075, 0.025) * (0.65 + 0.7 * vn(fp * 17.0)), ivy);
	rough = mix(rough, 0.75, ivy);
	tilt += (vec2(vn(fp * 13.0), vn(fp * 13.0 + 5.0)) - 0.5) * ivy * 1.4;
	vec3 nw = normalize(n + T * tilt.x + B * tilt.y);
	NORMAL = normalize((VIEW_MATRIX * vec4(nw, 0.0)).xyz);
	ALBEDO = alb;
	ROUGHNESS = rough;
	SPECULAR = 0.3;
}
