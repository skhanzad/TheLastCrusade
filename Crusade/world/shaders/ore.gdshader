shader_type spatial;
render_mode cull_back, diffuse_burley, specular_schlick_ggx;
// Gold in the gold-vein deposits (MultiMesh, vegetation.gd): polished metal facets that
// twinkle (per-facet hash flashing over time and with the view), plus a faint warm
// emission that grows with distance so a vein still reads from the RTS camera.

global uniform float game_time;
global uniform vec3 sun_dir;
uniform vec3 gold : source_color = vec3(1.0, 0.78, 0.32);
uniform float glint = 1.0;
// per-instance LOD switch (same contract as foliage.gdshader)
instance uniform vec2 lod_range = vec2(0.0, 1.0e9);

varying vec3 v_wp;
varying float v_seed;

void vertex() {
	vec3 ip = MODEL_MATRIX[3].xyz;
	float cam_d = distance(ip, MAIN_CAM_INV_VIEW_MATRIX[3].xyz);
	if (cam_d < lod_range.x || cam_d >= lod_range.y) {
		VERTEX = vec3(0.0);
	}
	v_wp = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	v_seed = dot(floor(VERTEX * 9.0), vec3(12.9898, 78.233, 37.719)) + dot(ip.xz, vec2(3.1, 7.7));
}

void fragment() {
	float day = smoothstep(-0.05, 0.2, sun_dir.y);
	vec3 V = normalize(CAMERA_POSITION_WORLD - v_wp);
	float facet = fract(sin(v_seed + floor(game_time * 1.7 + v_seed * 0.13) + dot(V, vec3(23.0, 31.0, 17.0))) * 43758.5453);
	float dist = length(VERTEX);
	float far_boost = smoothstep(25.0, 160.0, dist);
	ALBEDO = gold * clamp(COLOR.rgb, 0.0, 1.0);
	METALLIC = 1.0;
	ROUGHNESS = 0.24;
	EMISSION = gold * (0.12 + far_boost * 0.55 + pow(facet, 14.0) * 4.0 * glint) * mix(0.25, 1.0, day);
}
