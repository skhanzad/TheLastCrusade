// Flame tongues: camera-facing (kept upright on screen) sprites with a procedural tongue shape,
// licked by two scrolling noise layers, eroded as they age, black-body colour ramp in HDR.
// Premultiplied blending: mostly additive light with a little occlusion of what is behind.
// INSTANCE_CUSTOM = (age, size, seed, heat 0..1).
shader_type spatial;
render_mode blend_premul_alpha, unshaded, depth_draw_never, cull_disabled, skip_vertex_transform, fog_disabled;

global uniform float game_time;

uniform sampler2D noise_tex : hint_default_white, filter_linear_mipmap, repeat_enable;
uniform sampler2D depth_tex : hint_depth_texture, filter_linear_mipmap;
uniform float intensity = 1.0;
uniform float occlusion = 0.4;
uniform float stretch_y = 1.7;

varying vec4 v_custom;

void vertex() {
	vec3 c = MODEL_MATRIX[3].xyz;
	float size = INSTANCE_CUSTOM.y;
	float seed = INSTANCE_CUSTOM.z;
	float ang = (seed - 0.5) * 0.35;
	// anchor near the bottom so the tongue grows upward from its source
	vec2 q = vec2(VERTEX.x, (VERTEX.y + 0.3) * stretch_y);
	float cs = cos(ang);
	float sn = sin(ang);
	q = vec2(q.x * cs - q.y * sn, q.x * sn + q.y * cs);
	vec3 up_v = (VIEW_MATRIX * vec4(0.0, 1.0, 0.0, 0.0)).xyz;
	vec3 right_v = cross(up_v, vec3(0.0, 0.0, 1.0));
	right_v = length(right_v) > 0.05 ? normalize(right_v) : vec3(1.0, 0.0, 0.0);
	vec3 upv = normalize(cross(vec3(0.0, 0.0, 1.0), right_v));
	vec3 vc = (VIEW_MATRIX * vec4(c, 1.0)).xyz;
	VERTEX = vc + (right_v * q.x + upv * q.y) * size;
	v_custom = INSTANCE_CUSTOM;
}

void fragment() {
	float age = v_custom.x;
	float seed = v_custom.z;
	float heat0 = v_custom.w;
	float t = game_time;
	vec2 p = UV * 2.0 - 1.0;
	float yy = 1.0 - UV.y;                       // 0 bottom .. 1 top
	float n1 = texture(noise_tex, UV * vec2(0.9, 0.6) + vec2(seed * 3.1, t * 1.1 + seed * 7.0)).r;
	float n2 = texture(noise_tex, UV * vec2(2.4, 1.5) + vec2(seed * 7.7, t * 2.6)).a;
	float n3 = texture(noise_tex, UV * vec2(0.5, 0.35) + vec2(seed * 1.9, t * 0.6)).b;
	float n4 = texture(noise_tex, UV * vec2(4.6, 3.0) + vec2(seed * 2.3, t * 4.1)).r;
	// tongue: wide at the base, narrowing, swaying more with height
	float sway = (n3 - 0.5) * 0.9 * yy + (n1 - 0.5) * 0.35 * yy;
	float width = mix(0.92, 0.2, pow(yy, 0.9));
	float dx = abs(p.x + sway);
	float body = 1.0 - smoothstep(width * 0.2, width, dx);
	body *= smoothstep(0.0, 0.2, yy) * (1.0 - smoothstep(0.75, 1.0, yy));
	// ragged licking edges: large, turbulent and fine noise layered
	float shape = body * (0.3 + 0.95 * (n1 * 0.5 + n2 * 0.3 + n4 * 0.2));
	float erosion = mix(0.15, 0.7, age) + yy * 0.2;
	float flame = smoothstep(erosion, erosion + 0.08, shape);
	float heat = clamp((shape - erosion) * 2.0, 0.0, 1.0);
	heat *= (1.25 - yy * 0.8) * (1.1 - age * 0.7) * (0.6 + heat0 * 0.5) * (0.7 + 0.6 * n4);
	// black-body ramp (kept moderate: the AgX tonemapper bleaches strong HDR to white)
	vec3 col = mix(vec3(0.32, 0.025, 0.003), vec3(1.45, 0.34, 0.03), smoothstep(0.0, 0.3, heat));
	col = mix(col, vec3(2.5, 1.05, 0.24), smoothstep(0.3, 0.65, heat));
	col = mix(col, vec3(3.2, 2.0, 0.8), smoothstep(0.75, 1.0, heat));
	float fade = smoothstep(0.0, 0.1, age) * (1.0 - smoothstep(0.75, 1.0, age));
	float depth = texture(depth_tex, SCREEN_UV).r;
	vec4 vp = INV_PROJECTION_MATRIX * vec4(SCREEN_UV * 2.0 - 1.0, depth, 1.0);
	vp.xyz /= vp.w;
	float soft = clamp((VERTEX.z - vp.z) / max(0.05, 0.25 * v_custom.y), 0.0, 1.0);
	// cooling tips turn into soot: light fades, occlusion stays -> dark smoky licks
	float soot = smoothstep(0.35, 0.95, age) * (1.0 - smoothstep(0.0, 0.45, heat)) * smoothstep(0.25, 0.8, yy);
	float a = flame * fade * soft;
	ALBEDO = col * intensity * a * (1.0 - soot * 0.85);
	ALPHA = a * mix(occlusion, 0.8, soot);
}
