shader_type spatial;
render_mode cull_back, diffuse_lambert_wrap;
// Strategic-zoom settlement icons: vertex colour stone, parts with vertex alpha < 0.5 take the
// owner's colour (INSTANCE_CUSTOM.rgb). INSTANCE_CUSTOM.a: highlight (hover/selected).

varying vec4 v_custom;

void vertex() {
	v_custom = INSTANCE_CUSTOM;
}

void fragment() {
	vec3 col = COLOR.rgb;
	if (COLOR.a < 0.5) {
		col = v_custom.rgb;
	}
	col = mix(col, col * 1.5 + vec3(0.15), v_custom.a);
	ALBEDO = col;
	ROUGHNESS = 0.75;
	EMISSION = col * 0.12;
}
