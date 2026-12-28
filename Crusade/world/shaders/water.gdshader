shader_type spatial;
render_mode blend_mix, depth_draw_always, cull_back, diffuse_burley, specular_schlick_ggx;
// Rivers (ribbon meshes: UV.x across -1..1, UV.y metres downstream) and the sea (plane, sea=true).
// Refraction + depth absorption from the screen/depth textures, two scrolling normal maps
// along the flow, shoreline foam from the depth difference, Fresnel sky reflection.

global uniform float game_time;
global uniform vec4 wind;

uniform sampler2D screen_tex : hint_screen_texture, filter_linear_mipmap;
uniform sampler2D depth_tex : hint_depth_texture, filter_nearest;
uniform sampler2D wave_normal : hint_normal, filter_linear_mipmap, repeat_enable;
uniform sampler2D foam_tex : filter_linear_mipmap, repeat_enable;
uniform bool sea = false;
uniform float flow_speed = 0.8;
uniform vec3 shallow_color : source_color = vec3(0.32, 0.42, 0.33);
uniform vec3 deep_color : source_color = vec3(0.05, 0.13, 0.14);
uniform vec3 murk_color : source_color = vec3(0.32, 0.3, 0.2);
uniform float clarity = 1.6;     // metres of visibility
uniform float foam_amount = 1.0;
uniform float wave_height = 0.0;

varying vec3 wpos;
varying float flow_v;

void vertex() {
	vec3 wp = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	if (sea) {
		float t = game_time;
		vec2 d1 = normalize(vec2(0.8, 0.6));
		vec2 d2 = normalize(vec2(-0.3, 0.95));
		float w1 = sin(dot(wp.xz, d1) * 0.09 + t * 0.9);
		float w2 = sin(dot(wp.xz, d2) * 0.17 + t * 1.3);
		float fade = 1.0 - smoothstep(600.0, 2500.0, length(wp.xz - CAMERA_POSITION_WORLD.xz));
		VERTEX.y += (w1 * 0.6 + w2 * 0.4) * wave_height * fade;
	}
	wpos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	float t = game_time;
	vec2 uv0;
	vec2 uv1;
	float edge = 0.0;
	if (sea) {
		vec2 wd = normalize(wind.xy + vec2(0.001));
		uv0 = wpos.xz / 23.0 + wd * t * 0.012;
		uv1 = wpos.xz / 9.0 - wd.yx * t * 0.02;
	} else {
		// along-flow coordinates: x across (metres-ish), y downstream
		vec2 fl = vec2(UV.x * 6.0, UV.y);
		float sp = flow_speed * (1.0 - UV.x * UV.x * 0.6);
		uv0 = fl / 14.0 + vec2(0.0, -t * sp / 14.0);
		uv1 = fl / 5.5 + vec2(0.37, -t * sp * 1.3 / 5.5);
		edge = abs(UV.x);
	}
	vec3 n0 = texture(wave_normal, uv0).xyz * 2.0 - 1.0;
	vec3 n1 = texture(wave_normal, uv1).xyz * 2.0 - 1.0;
	vec2 nxz = (n0.xy + n1.xy) * 0.5;
	float dist = length(VERTEX);
	float calm = mix(1.0, 0.35, smoothstep(80.0, 700.0, dist));
	float strength = (sea ? 0.55 : 0.35) * calm * (0.6 + wind.z);
	vec3 nw = normalize(vec3(nxz.x * strength, 1.0, nxz.y * strength));
	NORMAL = normalize((VIEW_MATRIX * vec4(nw, 0.0)).xyz);

	// scene depth behind the water
	float d_raw = textureLod(depth_tex, SCREEN_UV, 0.0).r;
	vec4 sv = INV_PROJECTION_MATRIX * vec4(SCREEN_UV * 2.0 - 1.0, d_raw, 1.0);
	sv.xyz /= sv.w;
	float scene_z = -sv.z;
	float water_z = -VERTEX.z;
	float thick = max(scene_z - water_z, 0.0);
	// convert view thickness to approximate vertical depth
	vec3 vdir = normalize(-VERTEX);
	float vert_depth = thick * clamp(abs(dot(vdir, (VIEW_MATRIX * vec4(0.0, 1.0, 0.0, 0.0)).xyz)), 0.15, 1.0);

	// refraction
	vec2 off = nxz * 0.03 * clamp(vert_depth, 0.0, 1.0) / max(1.0, dist * 0.02);
	vec2 ruv = SCREEN_UV + off;
	float d2 = textureLod(depth_tex, ruv, 0.0).r;
	vec4 sv2 = INV_PROJECTION_MATRIX * vec4(ruv * 2.0 - 1.0, d2, 1.0);
	sv2.xyz /= sv2.w;
	if (-sv2.z < water_z) {
		ruv = SCREEN_UV;
	}
	vec3 refr = textureLod(screen_tex, ruv, 0.0).rgb;
	float absorb = 1.0 - exp(-vert_depth / clarity);
	vec3 body = mix(shallow_color, deep_color, smoothstep(0.0, 4.0, vert_depth));
	body = mix(body, murk_color, sea ? 0.0 : 0.25);
	vec3 trans = refr * mix(vec3(1.0), shallow_color * 1.8, 0.4) * (1.0 - absorb);

	// foam: shoreline + river edges/shallows
	float foam_n = texture(foam_tex, uv1 * 1.7).r * 0.6 + texture(foam_tex, uv0 * 2.3 + vec2(0.5)).r * 0.6;
	float shore = 1.0 - smoothstep(0.0, sea ? 0.9 : 0.35, vert_depth);
	if (sea) {
		float band = sin(vert_depth * 7.0 - t * 1.6) * 0.5 + 0.5;
		shore = max(shore, (1.0 - smoothstep(0.0, 2.2, vert_depth)) * band * 0.7);
	} else {
		shore = max(shore, smoothstep(0.75, 1.0, edge) * 0.4);
	}
	float foam = smoothstep(0.45, 0.9, shore * foam_n * 1.4) * foam_amount;
	foam *= 0.85;

	// let the depth fade the near-shore edge so the intersection with the bank is soft
	float soft = smoothstep(0.0, 0.06, vert_depth);
	ALBEDO = mix(body * absorb, vec3(0.9, 0.91, 0.88), foam);
	EMISSION = trans * (1.0 - foam);
	ROUGHNESS = mix(0.04, 0.5, foam);
	SPECULAR = 0.5;
	METALLIC = 0.0;
	ALPHA = soft;
}
