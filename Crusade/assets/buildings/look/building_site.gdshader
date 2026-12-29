// Construction variant: the same look, cut off course by course at build_h (structure, scaffold,
// frames) and roof_h (roof coverings and timber works). Decor, cloth and foliage stay hidden until
// the building is finished (the game then swaps back to building.tres). Back faces show the fresh
// masonry of the wall core where it is cut.
shader_type spatial;
render_mode cull_disabled, depth_draw_opaque;
#include "res://assets/buildings/look/building.gdshaderinc"

instance uniform float build_h = 100000.0;
instance uniform float roof_h = 100000.0;
uniform float course = 0.55;
uniform float block_len = 1.25;

varying vec3 lnrm;

void vertex() {
	lpos = VERTEX;
	layer = floor(UV2.x + 0.5);
	cls = floor(UV2.y + 0.5);
	sway_vertex(VERTEX, NORMAL, COLOR.a, MODEL_MATRIX);
	wpos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	lnrm = NORMAL;
}

void fragment() {
	if (cls > 3.5 || (cls > 1.5 && cls < 2.5)) {
		discard;
	}
	float lim = (cls > 0.5 && cls < 1.5) || (cls > 2.5 && cls < 3.5) ? roof_h : build_h;
	float y = lpos.y;
	float c = floor(lim / course);
	float yc = floor(y / course);
	if (yc > c) {
		discard;
	}
	if (yc == c) {
		float along = abs(lnrm.x) > abs(lnrm.z) ? lpos.z : lpos.x;
		float id = hash12(vec2(floor(along / block_len + yc * 0.5), yc));
		if (id > fract(lim / course)) {
			discard;
		}
	}
	vec3 alb;
	float rough;
	vec3 nm;
	float ao;
	float metal;
	shade(UV, COLOR, alb, rough, nm, ao, metal);
	if (!FRONT_FACING) {
		// the cut top of a rising wall: fresh rubble core lit as an upward face
		vec4 t = texture(albedo_tex, vec3(lpos.xz / 2.4, 20.0));
		alb = t.rgb * 0.9;
		rough = 0.95;
		NORMAL = normalize((VIEW_MATRIX * vec4(0.0, 1.0, 0.0, 0.0)).xyz);
		ALBEDO = alb;
		ROUGHNESS = rough;
	} else {
		ALBEDO = alb;
		ROUGHNESS = rough;
		METALLIC = metal;
		NORMAL_MAP = nm;
		NORMAL_MAP_DEPTH = normal_depth;
		AO = ao;
		AO_LIGHT_AFFECT = 0.25;
	}
}
