shader_type spatial;
// Campaign-map party figures: GPU skinning from a baked bone-matrix texture (fig_rig.gd).
// INSTANCE_CUSTOM: r clip index, g phase 0..1, b playback speed, a highlight.

uniform sampler2D anim_tex : filter_nearest;
uniform vec4 clips[4];
uniform float time_s = 0.0;
uniform float parchment = 0.0;

varying float v_hl;

void bone_rows(int b, int ra, int rb, float f, out vec4 r0, out vec4 r1, out vec4 r2) {
	int x = b * 3;
	r0 = mix(texelFetch(anim_tex, ivec2(x, ra), 0), texelFetch(anim_tex, ivec2(x, rb), 0), f);
	r1 = mix(texelFetch(anim_tex, ivec2(x + 1, ra), 0), texelFetch(anim_tex, ivec2(x + 1, rb), 0), f);
	r2 = mix(texelFetch(anim_tex, ivec2(x + 2, ra), 0), texelFetch(anim_tex, ivec2(x + 2, rb), 0), f);
}

void vertex() {
	int ci = clamp(int(INSTANCE_CUSTOM.r + 0.5), 0, 3);
	vec4 c = clips[ci];
	float n = max(c.y, 1.0);
	float fr = fract(time_s * c.z / n * INSTANCE_CUSTOM.b + INSTANCE_CUSTOM.g) * n;
	int fa = int(floor(fr));
	int fb = (fa + 1) % int(n);
	float f = fr - floor(fr);
	int ra = int(c.x) + fa;
	int rb = int(c.x) + fb;
	vec4 R0 = vec4(0.0);
	vec4 R1 = vec4(0.0);
	vec4 R2 = vec4(0.0);
	for (int i = 0; i < 4; i++) {
		float w = BONE_WEIGHTS[i];
		if (w <= 0.0) {
			continue;
		}
		vec4 r0; vec4 r1; vec4 r2;
		bone_rows(int(BONE_INDICES[i]), ra, rb, f, r0, r1, r2);
		R0 += r0 * w;
		R1 += r1 * w;
		R2 += r2 * w;
	}
	vec4 v = vec4(VERTEX, 1.0);
	VERTEX = vec3(dot(R0, v), dot(R1, v), dot(R2, v));
	NORMAL = normalize(vec3(dot(R0.xyz, NORMAL), dot(R1.xyz, NORMAL), dot(R2.xyz, NORMAL)));
	v_hl = INSTANCE_CUSTOM.a;
}

void fragment() {
	vec3 col = COLOR.rgb;
	col = mix(col, vec3(0.38, 0.27, 0.16) * (0.5 + 0.5 * dot(col, vec3(0.33))), parchment * 0.8);
	ALBEDO = col;
	EMISSION = vec3(1.0, 0.85, 0.5) * v_hl * 0.35;
	ROUGHNESS = 0.78;
	SPECULAR = 0.35;
	RIM = 0.35;
	RIM_TINT = 0.4;
}
