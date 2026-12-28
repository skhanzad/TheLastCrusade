shader_type spatial;
render_mode cull_disabled, diffuse_burley;
// Flapping birds (UV.x = 0 at the body .. 1 at the wing tip). INSTANCE_CUSTOM.r = phase.

global uniform float game_time;
uniform float flap_speed = 12.0;
uniform float flap_amount = 0.6;

void vertex() {
	float ph = INSTANCE_CUSTOM.r * 6.2831;
	float glide = smoothstep(0.3, 0.9, sin(game_time * 0.4 + ph * 3.0));
	float f = sin(game_time * flap_speed + ph) * flap_amount * (1.0 - glide * 0.85);
	VERTEX.y += abs(VERTEX.x) * UV.x * f * 1.5;
	VERTEX.y += abs(VERTEX.x) * 0.12;
}

void fragment() {
	ALBEDO = COLOR.rgb;
	ROUGHNESS = 0.9;
}
