// Hot sparks: velocity-aligned additive HDR streaks that cool from white-yellow to red.
shader_type spatial;
render_mode blend_add, unshaded, depth_draw_never, cull_disabled, skip_vertex_transform, fog_disabled;

uniform float brightness = 6.0;

varying float v_age;
varying float v_heat;

void vertex() {
	vec3 c = MODEL_MATRIX[3].xyz;
	vec3 axis = MODEL_MATRIX[1].xyz;
	float w = length(MODEL_MATRIX[0].xyz);
	vec3 tc = normalize(INV_VIEW_MATRIX[3].xyz - c);
	vec3 side = cross(axis, tc);
	float sl = length(side);
	side = sl > 1e-6 ? side / sl : vec3(1.0, 0.0, 0.0);
	vec3 wp = c + side * VERTEX.x * w + axis * VERTEX.y;
	VERTEX = (VIEW_MATRIX * vec4(wp, 1.0)).xyz;
	v_age = INSTANCE_CUSTOM.x;
	v_heat = INSTANCE_CUSTOM.w;
}

void fragment() {
	vec2 uv = UV * 2.0 - 1.0;
	float core = 1.0 - smoothstep(0.0, 1.0, length(vec2(uv.x * 1.0, uv.y * 0.8)));
	float t = clamp(1.0 - v_age * (1.2 - v_heat * 0.4), 0.0, 1.0);
	vec3 hot = vec3(1.0, 0.85, 0.55);
	vec3 warm = vec3(1.0, 0.35, 0.06);
	vec3 col = mix(warm, hot, t * t) * COLOR.rgb;
	ALBEDO = col * core * brightness * (0.25 + t) * COLOR.a;
}
