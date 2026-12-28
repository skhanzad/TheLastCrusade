// Embers: tiny flickering HDR points (billboards), additive.
shader_type spatial;
render_mode blend_add, unshaded, depth_draw_never, cull_disabled, skip_vertex_transform, fog_disabled;

global uniform float game_time;
uniform float brightness = 3.5;

varying vec4 v_custom;
varying float v_dist;

void vertex() {
	vec3 c = MODEL_MATRIX[3].xyz;
	vec3 vc = (VIEW_MATRIX * vec4(c, 1.0)).xyz;
	// keep at least ~1.5 px wide at distance
	float size = max(INSTANCE_CUSTOM.y, -vc.z * 0.0005);
	v_dist = -vc.z;
	VERTEX = vc + vec3(VERTEX.xy * size, 0.0);
	v_custom = INSTANCE_CUSTOM;
}

void fragment() {
	vec2 uv = UV * 2.0 - 1.0;
	float core = 1.0 - smoothstep(0.0, 1.0, length(uv));
	float flick = 0.55 + 0.45 * sin(game_time * (11.0 + v_custom.z * 17.0) + v_custom.z * 40.0);
	float life = 1.0 - smoothstep(0.6, 1.0, v_custom.x);
	vec3 col = mix(vec3(1.0, 0.25, 0.03), vec3(1.0, 0.7, 0.3), v_custom.w) * COLOR.rgb;
	ALBEDO = col * core * core * brightness * flick * life * COLOR.a * (1.0 - smoothstep(60.0, 260.0, v_dist) * 0.8);
}
