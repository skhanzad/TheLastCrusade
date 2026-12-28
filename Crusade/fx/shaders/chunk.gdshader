// Small tumbling chunks drawn by a particle channel: dirt clods, stone chips, splinters, gore bits.
// COLOR = albedo, INSTANCE_CUSTOM.w = wetness (0 dry .. 1 wet flesh).
shader_type spatial;
render_mode cull_back;

varying float v_wet;

void vertex() {
	v_wet = INSTANCE_CUSTOM.w;
}

void fragment() {
	ALBEDO = COLOR.rgb;
	ROUGHNESS = mix(0.92, 0.22, v_wet);
	SPECULAR = mix(0.3, 0.6, v_wet);
}
