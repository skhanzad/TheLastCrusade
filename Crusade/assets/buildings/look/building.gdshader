// Finished buildings, wall pieces and fracture chunks. See building.gdshaderinc.
shader_type spatial;
render_mode cull_back, depth_draw_opaque;
#include "res://assets/buildings/look/building.gdshaderinc"

void vertex() {
	lpos = VERTEX;
	layer = floor(UV2.x + 0.5);
	cls = floor(UV2.y + 0.5);
	sway_vertex(VERTEX, NORMAL, COLOR.a, MODEL_MATRIX);
	wpos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	vec3 alb;
	float rough;
	vec3 nm;
	float ao;
	float metal;
	shade(UV, COLOR, alb, rough, nm, ao, metal);
	ALBEDO = alb;
	ROUGHNESS = rough;
	METALLIC = metal;
	NORMAL_MAP = nm;
	NORMAL_MAP_DEPTH = normal_depth;
	AO = ao;
	AO_LIGHT_AFFECT = 0.25;
}
