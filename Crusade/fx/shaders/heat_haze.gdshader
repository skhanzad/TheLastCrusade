// Heat shimmer above big fires near the camera (fx/fire.gd, a few pooled quads): refracts the
// opaque scene behind it with rising noise. Drawn before smoke and flames (render_priority -3),
// so those are composited over the shimmering background and are never smeared themselves.
// Transform: basis x = width, basis y = height, origin = bottom centre (upright, turns to face
// the camera). Instance uniform `haze` 0..1 fades it with the fire and the distance.
shader_type spatial;
render_mode blend_mix, unshaded, depth_draw_never, cull_disabled, skip_vertex_transform, fog_disabled, shadows_disabled;

global uniform float game_time;

uniform sampler2D screen_tex : hint_screen_texture, filter_linear, repeat_disable;
uniform sampler2D noise_tex : hint_default_white, filter_linear_mipmap, repeat_enable;
uniform float strength = 0.09;     // screen uv offset x metres of distance
instance uniform float haze = 0.0;

varying float v_dist;
varying float v_w;

void vertex() {
	vec3 base = MODEL_MATRIX[3].xyz;
	float w = length(MODEL_MATRIX[0].xyz);
	float h = length(MODEL_MATRIX[1].xyz);
	vec3 right = vec3(INV_VIEW_MATRIX[0].x, 0.0, INV_VIEW_MATRIX[0].z);
	right = length(right) > 1e-4 ? normalize(right) : vec3(1.0, 0.0, 0.0);
	vec3 wp = base + right * VERTEX.x * w + vec3(0.0, (VERTEX.y + 0.5) * h, 0.0);
	if (haze < 0.01) {
		wp = base;
	}
	VERTEX = (VIEW_MATRIX * vec4(wp, 1.0)).xyz;
	v_dist = max(-VERTEX.z, 2.0);
	v_w = w;
}

void fragment() {
	float y = 1.0 - UV.y;
	float x = UV.x * 2.0 - 1.0;
	float mask = (1.0 - smoothstep(0.35, 1.0, abs(x))) * smoothstep(0.0, 0.2, y) * (1.0 - smoothstep(0.55, 1.0, y));
	float t = game_time;
	vec2 sc = vec2(v_w * 0.35, v_w * 0.5);
	vec2 n1 = texture(noise_tex, UV * sc + vec2(0.0, t * 0.9)).rg - 0.5;
	vec2 n2 = texture(noise_tex, UV * sc * 2.3 + vec2(0.37, t * 1.7)).ba - 0.5;
	vec2 off = (n1 * 0.65 + n2 * 0.35) * strength / v_dist * haze * mask;
	vec2 suv = clamp(SCREEN_UV + off, vec2(0.001), vec2(0.999));
	ALBEDO = textureLod(screen_tex, suv, 0.0).rgb;
	ALPHA = clamp(mask * haze * 4.0, 0.0, 1.0);
}
