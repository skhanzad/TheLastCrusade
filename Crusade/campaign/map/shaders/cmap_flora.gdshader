shader_type spatial;
render_mode cull_back, diffuse_lambert_wrap, specular_schlick_ggx;
// Trees, palms, reeds, rocks of the campaign map. Each MultiMesh draws one species of one 32 km
// block; instance data comes from the flora texture (x, y, species + seed, scale) at
// INSTANCE_ID + offset, the ground height from the height texture. Near and far meshes split the
// instances by camera distance; trees inside towns and many forest trees in fields are cleared.

#include "res://campaign/map/shaders/cmap_common.gdshaderinc"

uniform sampler2D flora_tex : filter_nearest, repeat_disable;
uniform sampler2D height_tex : filter_linear, repeat_disable;
uniform sampler2D settle_tex : filter_linear, repeat_disable;
uniform sampler2D climate_tex : filter_linear, repeat_disable;
uniform vec2 tex_size = vec2(1457.0, 1727.0);
uniform float cell_km = 0.5;
uniform float vscale = 0.004;
uniform float settle_cell = 1.0;
uniform vec2 settle_size = vec2(728.0, 863.0);
uniform int lod = 0;
uniform float near_d = 45.0;
uniform float far_d = 320.0;
uniform float sway = 1.0;
uniform float clear_in_fields = 1.0;
uniform float is_rock = 0.0;
uniform float time_s = 0.0;
uniform float parchment = 0.0;
uniform float size_mul = 1.0;
instance uniform int offset = 0;

varying vec3 v_col;
varying float v_ao;

void vertex() {
	int id = INSTANCE_ID + offset;
	vec4 f = texelFetch(flora_tex, ivec2(id % 2048, id / 2048), 0);
	vec2 p = f.rg;
	float seed = fract(f.b);
	vec2 uv = (p / cell_km + 0.5) / tex_size;
	float h = max(textureLod(height_tex, uv, 0.0).r, -600.0) * vscale;
	vec3 cam = (INV_VIEW_MATRIX * vec4(0.0, 0.0, 0.0, 1.0)).xyz;
	float d = distance(cam, vec3(p.x, h, p.y));
	bool hide = lod == 0 ? d > near_d : (d < near_d || d > far_d);
	vec4 st = textureLod(settle_tex, p / (settle_cell * settle_size), 0.0);
	if (st.g > 0.3 + seed * 0.3 || st.b > 0.5) {
		hide = true;
	}
	if (clear_in_fields > 0.5 && st.r > 0.25 + fract(seed * 7.13) * 0.9) {
		hide = true;
	}
	if (hide) {
		VERTEX = vec3(0.0);
	} else {
		float a = seed * 6.2831853;
		float c = cos(a);
		float s = sin(a);
		float fade = lod == 1 ? 1.0 - smoothstep(far_d * 0.75, far_d, d) : 1.0;
		float sc = f.a * size_mul * fade * (lod == 1 ? 1.0 + smoothstep(near_d, far_d, d) * 0.35 : 1.0);
		vec3 v = VERTEX * sc;
		float bend = v.y * v.y * sway * 0.6 * sin(time_s * 1.4 + p.x * 0.9 + p.y * 0.4 + seed * 5.0);
		v.xz = vec2(c * v.x - s * v.z, s * v.x + c * v.z);
		v.x += bend;
		VERTEX = v + vec3(p.x, h, p.y);
		NORMAL = vec3(c * NORMAL.x - s * NORMAL.z, NORMAL.y, s * NORMAL.x + c * NORMAL.z);
	}
	vec3 tint = vec3(0.88 + 0.24 * fract(seed * 13.7), 0.9 + 0.2 * fract(seed * 5.3), 0.86 + 0.2 * fract(seed * 2.9));
	vec3 col = COLOR.rgb * tint;
	if (is_rock > 0.5) {
		vec4 cl = textureLod(climate_tex, uv, 0.0);
		col = mix(col, vec3(0.06, 0.055, 0.05), cl.b);
		col = mix(col, vec3(0.36, 0.16, 0.08), cl.a);
	}
	v_col = col;
	v_ao = COLOR.a;
}

void fragment() {
	vec3 col = v_col;
	if (parchment > 0.001) {
		col = mix(col, vec3(0.22, 0.27, 0.15), parchment);
	}
	ALBEDO = col;
	AO = v_ao;
	AO_LIGHT_AFFECT = 0.5;
	ROUGHNESS = 0.88;
	SPECULAR = 0.2;
	BACKLIGHT = vec3(0.05, 0.08, 0.02) * (1.0 - is_rock);
}
