// section.gdshader for buildings in the shared look (assets/buildings/look/): one section of a
// collapsing building, the original mesh clipped to a base below a jagged cut or one upper
// wedge. Interior faces are shown dark; a band of crushed, dusty stone along the cut.
shader_type spatial;
render_mode cull_disabled, depth_draw_opaque;
#include "res://assets/buildings/look/building.gdshaderinc"

uniform sampler2D noise_tex : hint_default_white, filter_linear_mipmap, repeat_enable;
uniform int section = 0;          // 0 = base, 1..wedges = upper pieces
uniform int wedges = 3;
uniform int split_x = 0;          // walls: split the upper part along local X instead of by angle
uniform float cut_h = 3.0;
uniform vec2 center = vec2(0.0);
uniform float wedge_rot = 0.0;
uniform float jag = 0.8;
uniform float dust_amount = 0.0;
uniform vec3 dust_col : source_color = vec3(0.5, 0.46, 0.4);

void vertex() {
	lpos = VERTEX;
	layer = floor(UV2.x + 0.5);
	cls = floor(UV2.y + 0.5);
	wpos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	vec3 lp = lpos;
	float n1 = texture(noise_tex, lp.xz * 0.11 + vec2(0.37, 0.11)).r;
	float h = cut_h + (n1 - 0.5) * jag * 2.0;
	bool above = lp.y > h;
	int w = 0;
	if (split_x == 1) {
		float n2 = texture(noise_tex, vec2(lp.y * 0.13, lp.z * 0.2)).b;
		w = (lp.x - center.x + (n2 - 0.5) * 1.6) > 0.0 ? 1 : 0;
	} else {
		float a0 = atan(lp.z - center.y, lp.x - center.x);
		float n2 = texture(noise_tex, vec2(lp.y * 0.09, a0 * 0.35)).b;
		float ang = a0 + wedge_rot + (n2 - 0.5) * 0.9;
		w = int(floor(fract(ang / 6.2831853 + 2.0) * float(wedges)));
		w = clamp(w, 0, wedges - 1);
	}
	bool mine = section == 0 ? !above : (above && w == section - 1);
	if (!mine) {
		discard;
	}
	vec3 alb;
	float rough;
	vec3 nm;
	float ao;
	float metal;
	shade(UV, COLOR, alb, rough, nm, ao, metal);
	if (!FRONT_FACING) {
		alb *= 0.3;
		NORMAL = -NORMAL;
	}
	float edge = 1.0 - smoothstep(0.0, 0.45, abs(lp.y - h));
	alb = mix(alb, dust_col * 0.8, edge * 0.55);
	alb = mix(alb, dust_col, clamp(dust_amount * (0.6 + 0.4 * n1), 0.0, 0.85));
	ALBEDO = alb;
	ROUGHNESS = mix(rough, 1.0, edge);
	METALLIC = metal;
	NORMAL_MAP = nm;
	NORMAL_MAP_DEPTH = normal_depth;
	AO = ao;
	AO_LIGHT_AFFECT = 0.25;
}
