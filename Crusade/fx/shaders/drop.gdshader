// Liquid droplets / streaks (blood, water). Velocity-aligned camera-facing quads, lit, glossy.
// Particle data: COLOR = albedo + opacity, INSTANCE_CUSTOM = (age, size, seed, param).
shader_type spatial;
render_mode blend_mix, depth_draw_never, cull_disabled, skip_vertex_transform, shadows_disabled;

uniform float roughness_val = 0.18;
uniform float emission_boost = 0.0;

varying float v_age;

void vertex() {
	vec3 c = MODEL_MATRIX[3].xyz;
	vec3 axis = MODEL_MATRIX[1].xyz;
	float w = length(MODEL_MATRIX[0].xyz);
	vec3 cam = INV_VIEW_MATRIX[3].xyz;
	vec3 tc = normalize(cam - c);
	vec3 side = cross(axis, tc);
	float sl = length(side);
	side = sl > 1e-6 ? side / sl : vec3(1.0, 0.0, 0.0);
	vec3 wp = c + side * VERTEX.x * w + axis * VERTEX.y;
	VERTEX = (VIEW_MATRIX * vec4(wp, 1.0)).xyz;
	NORMAL = normalize((VIEW_MATRIX * vec4(tc, 0.0)).xyz);
	v_age = INSTANCE_CUSTOM.x;
}

void fragment() {
	vec2 uv = UV * 2.0 - 1.0;
	float d = length(vec2(uv.x, uv.y * 0.9));
	float a = 1.0 - smoothstep(0.45, 1.0, d);
	ALBEDO = COLOR.rgb;
	ROUGHNESS = roughness_val;
	SPECULAR = 0.6;
	NORMAL = normalize(NORMAL + vec3(uv.x * 0.7, -uv.y * 0.3, 0.0));
	EMISSION = COLOR.rgb * emission_boost;
	ALPHA = a * COLOR.a * (1.0 - smoothstep(0.75, 1.0, v_age));
}
