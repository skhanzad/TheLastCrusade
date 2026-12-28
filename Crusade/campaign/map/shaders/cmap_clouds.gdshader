shader_type spatial;
render_mode blend_mix, depth_draw_never, cull_disabled, unshaded, shadows_disabled;
// Cloud layer floating over the map: seen from above at strategic zoom. Same field as the
// cloud shadows painted on the ground.

#include "res://campaign/map/shaders/cmap_common.gdshaderinc"

uniform vec2 cloud_offset = vec2(0.0);
uniform float cloud_cover = 0.45;
uniform vec3 sun_dir = vec3(0.3, 0.8, 0.2);
uniform vec3 lit_col : source_color = vec3(1.0, 0.98, 0.94);
uniform vec3 shade_col : source_color = vec3(0.45, 0.48, 0.56);
uniform float opacity = 0.0;
uniform float day = 1.0;
uniform float parchment = 0.0;
uniform vec2 map_size = vec2(727.7, 862.7);

varying vec3 v_world;

void vertex() {
	v_world = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	vec2 wp = v_world.xz;
	float c = cm_clouds(wp, cloud_offset, cloud_cover);
	float c2 = cm_clouds(wp + normalize(sun_dir).xz * 6.0, cloud_offset, cloud_cover);
	float shade = clamp((c2 - c) * 2.5 + 0.35, 0.0, 1.0);
	vec3 col = mix(lit_col, shade_col, shade) * mix(0.08, 1.0, day);
	float edge = cm_noise(wp * 0.15 + cloud_offset * 20.0);
	ALBEDO = col;
	// at strategic zoom the sky clears over the parchment margin around the map
	vec2 o = max(-wp, wp - map_size);
	float od = max(max(o.x, o.y), 0.0);
	float clear_m = smoothstep(0.02, 0.4, parchment) * smoothstep(0.0, 40.0, od);
	ALPHA = clamp(c * (0.75 + 0.25 * edge), 0.0, 1.0) * opacity * (1.0 - clear_m);
}
