shader_type spatial;
render_mode cull_disabled, diffuse_burley, specular_schlick_ggx;
// Trees, shrubs and props drawn through MultiMesh. Wind sway grows with height above the
// instance origin; COLOR (instance colour * vertex colour) tints (burnt trees go dark).
// `canopy_center` (local) gives soft outward normals for blob canopies.

global uniform float game_time;
global uniform vec4 wind;

uniform sampler2D albedo_tex : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform bool use_tex = false;
uniform vec4 albedo : source_color = vec4(1.0);
uniform float alpha_cut = 0.0;
uniform float sway = 0.04;          // metres of sway per metre of height
uniform float sway_height = 6.0;
uniform float flutter = 0.03;
uniform float roughness = 0.85;
uniform float translucency = 0.35;
uniform bool soft_normals = false;
uniform vec3 canopy_center = vec3(0.0, 4.0, 0.0);
uniform float soft_amount = 0.7;
uniform float use_vertex_color = 1.0;
// leaf cards carry outward "crown" normals: light both faces with them (no back-face flip)
uniform bool two_sided_normal = false;
uniform float specular = 0.3;
// per-instance LOD: [begin, end) metres from the main camera (the node's own visibility
// range only culls whole 256 m blocks, so the exact switch happens here per instance)
instance uniform vec2 lod_range = vec2(0.0, 1.0e9);

varying float v_ao;

void vertex() {
	vec3 ip = MODEL_MATRIX[3].xyz;
	float cam_d = distance(ip, MAIN_CAM_INV_VIEW_MATRIX[3].xyz);
	if (cam_d < lod_range.x || cam_d >= lod_range.y) {
		VERTEX = vec3(0.0);   // collapse: degenerate triangles are never rasterized
	}
	float phase = dot(ip.xz, vec2(0.37, 0.71));
	float hgt = max(VERTEX.y, 0.0) / sway_height;
	float bend = hgt * hgt;
	float gust = wind.w * (0.6 + 0.4 * sin(game_time * 0.7 + phase * 0.13));
	float s = sin(game_time * 1.3 + phase) * 0.6 + sin(game_time * 2.1 + phase * 1.7) * 0.4;
	vec2 dir = wind.xy;
	vec3 off = vec3(dir.x, 0.0, dir.y) * (wind.z * 0.5 + gust * 0.6 + s * (0.25 + wind.z * 0.35)) * sway * sway_height * bend;
	off += vec3(sin(game_time * 6.0 + VERTEX.x * 3.0 + phase), 0.0, cos(game_time * 5.3 + VERTEX.z * 3.0 + phase)) * flutter * hgt * (0.3 + wind.z);
	// world-space offset -> local (instances may be scaled/rotated)
	mat3 inv = inverse(mat3(MODEL_MATRIX));
	VERTEX += inv * off;
	if (soft_normals) {
		vec3 out_n = normalize(VERTEX - canopy_center * vec3(1.0, 1.0, 1.0));
		NORMAL = normalize(mix(NORMAL, out_n, soft_amount));
	}
	v_ao = clamp(0.45 + VERTEX.y / max(sway_height, 0.1) * 0.7, 0.45, 1.0);
}

void fragment() {
	vec4 c = albedo;
	if (use_tex) {
		c *= texture(albedo_tex, UV);
	}
	c.rgb *= mix(vec3(1.0), COLOR.rgb, use_vertex_color);
	if (alpha_cut > 0.0 && c.a < alpha_cut) {
		discard;
	}
	if (two_sided_normal && !FRONT_FACING) {
		NORMAL = -NORMAL;
	}
	ALBEDO = c.rgb;
	ROUGHNESS = roughness;
	SPECULAR = specular;
	AO = soft_normals ? v_ao : 1.0;
	AO_LIGHT_AFFECT = 0.4;
	BACKLIGHT = c.rgb * translucency;
}
