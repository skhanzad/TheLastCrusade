// Soft volumetric-looking puffs (smoke, dust, blood mist, steam). Camera-facing, lit by the
// scene lights (sun, fire omni lights, ambient) with a pseudo normal from the puff atlas,
// translucency (backlight), soft depth intersection and an optional fire glow from below.
// Particle data: COLOR = albedo + opacity, INSTANCE_CUSTOM = (age, size, seed, glow).
shader_type spatial;
render_mode blend_mix, depth_draw_never, cull_disabled, skip_vertex_transform, shadows_disabled, diffuse_lambert_wrap, specular_disabled;

global uniform float game_time;

uniform sampler2D atlas : hint_default_white, filter_linear_mipmap, repeat_disable;
uniform sampler2D noise_tex : hint_default_white, filter_linear_mipmap, repeat_enable;
uniform sampler2D depth_tex : hint_depth_texture, filter_linear_mipmap;
uniform float alpha_scale = 1.0;
uniform float fade_in = 0.06;
uniform float fade_out = 0.45;      // starts fading at (1 - fade_out)
uniform float soft_distance = 0.6;  // metres (scaled by particle size)
uniform float backlight = 0.35;
uniform float spin_rate = 0.6;
uniform float distort = 0.035;
uniform vec3 glow_color = vec3(1.6, 0.55, 0.14);
uniform float glow_window = 0.035;   // fraction of life the fire glow lasts

varying vec4 v_custom;
varying float v_ang;

void vertex() {
	vec3 c = MODEL_MATRIX[3].xyz;
	float size = INSTANCE_CUSTOM.y;
	float seed = INSTANCE_CUSTOM.z;
	float ang = seed * 6.2831 + (seed - 0.5) * INSTANCE_CUSTOM.x * spin_rate * 6.0;
	vec2 q = vec2(VERTEX.x, VERTEX.y);
	float cs = cos(ang);
	float sn = sin(ang);
	q = vec2(q.x * cs - q.y * sn, q.x * sn + q.y * cs);
	vec3 vc = (VIEW_MATRIX * vec4(c, 1.0)).xyz;
	VERTEX = vc + vec3(q * size, 0.0);
	NORMAL = vec3(0.0, 0.0, 1.0);
	v_custom = INSTANCE_CUSTOM;
	v_ang = ang;
}

void fragment() {
	float seed = v_custom.z;
	float age = v_custom.x;
	int cell = int(floor(fract(seed * 7.13) * 16.0));
	vec2 n = texture(noise_tex, UV * 0.45 + vec2(seed * 3.7, seed * 1.3 - age * 0.35)).rg - 0.5;
	vec2 uv = clamp(UV + n * distort * (1.0 + age * 2.0), vec2(0.01), vec2(0.99));
	vec2 cuv = (vec2(float(cell % 4), float(cell / 4)) + uv) * 0.25;
	vec4 s = texture(atlas, cuv);
	float dens = s.r;
	// pseudo normal (sprite space) rotated with the sprite into view space
	vec2 pn = vec2((s.g - 0.5) * 2.0, (0.5 - s.b) * 2.0);
	float cs = cos(v_ang);
	float sn = sin(v_ang);
	pn = vec2(pn.x * cs - pn.y * sn, pn.x * sn + pn.y * cs);
	NORMAL = normalize(vec3(pn * 1.2, 0.55));

	float fade = smoothstep(0.0, fade_in, age) * (1.0 - smoothstep(1.0 - fade_out, 1.0, age));
	// soft intersection with opaque geometry
	float depth = texture(depth_tex, SCREEN_UV).r;
	vec4 vp = INV_PROJECTION_MATRIX * vec4(SCREEN_UV * 2.0 - 1.0, depth, 1.0);
	vp.xyz /= vp.w;
	float soft = clamp((VERTEX.z - vp.z) / max(0.05, soft_distance * v_custom.y), 0.0, 1.0);

	ALBEDO = COLOR.rgb;
	ROUGHNESS = 1.0;
	BACKLIGHT = COLOR.rgb * backlight;
	float glow = v_custom.w * (1.0 - smoothstep(0.0, glow_window, age));
	EMISSION = glow_color * glow * dens * dens * (0.5 + 0.5 * (1.0 - UV.y));
	ALPHA = clamp(dens * COLOR.a * fade * soft * alpha_scale, 0.0, 1.0);
}
