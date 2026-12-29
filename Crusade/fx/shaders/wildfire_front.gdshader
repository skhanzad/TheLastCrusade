// Wildfire front line (fx/wildfire.gd): one projected box over the burning area that draws the
// glowing line where burning ground meets unburnt fuel. From the RTS camera that ragged bright
// line, with the flame tongues and the smoke on top, is what reads as a grass fire; the glow of
// the burning ground behind it (wildfire_ground) is dimmer and patchy.
// The line is the contour of the burn mask (R ash, G burning, one texel per wildfire cell), read
// at the same noise-warped position as the ground tents, so it follows the burning field's edge
// and is never the cell grid. Where the fire meets ash (its back) there is no line.
shader_type spatial;
render_mode blend_add, unshaded, depth_draw_never, depth_test_disabled, cull_front, fog_disabled, shadows_disabled;

global uniform float game_time;

uniform sampler2D noise_tex : hint_default_white, filter_linear_mipmap, repeat_enable;
uniform sampler2D depth_tex : hint_depth_texture, filter_nearest;
uniform sampler2D fire_mask : hint_default_black, filter_linear, repeat_disable;
uniform vec2 fire_origin = vec2(0.0);
uniform float fire_extent = 1.0;
uniform float cell = 4.0;
uniform vec3 hot_color = vec3(1.0, 0.3, 0.045);
uniform float brightness = 0.42;   // AgX runs bright orange to cream fast: keep it low
uniform float strength = 1.0;

varying flat vec4 v_r0;
varying flat vec4 v_r1;
varying flat vec4 v_r2;

void vertex() {
	mat4 inv = inverse(MODEL_MATRIX);
	v_r0 = vec4(inv[0][0], inv[1][0], inv[2][0], inv[3][0]);
	v_r1 = vec4(inv[0][1], inv[1][1], inv[2][1], inv[3][1]);
	v_r2 = vec4(inv[0][2], inv[1][2], inv[2][2], inv[3][2]);
}

void fragment() {
	float depth = textureLod(depth_tex, SCREEN_UV, 0.0).r;
	vec4 vp = INV_PROJECTION_MATRIX * vec4(SCREEN_UV * 2.0 - 1.0, depth, 1.0);
	vp.xyz /= vp.w;
	vec3 wp = (INV_VIEW_MATRIX * vec4(vp.xyz, 1.0)).xyz;
	vec4 w4 = vec4(wp, 1.0);
	vec3 lp = vec3(dot(v_r0, w4), dot(v_r1, w4), dot(v_r2, w4));
	if (abs(lp.x) > 0.5 || abs(lp.z) > 0.5 || abs(lp.y) > 0.5) {
		discard;
	}
	// the same warp as wildfire_ground's tents
	vec4 nw = texture(noise_tex, wp.xz * 0.02);
	vec4 nf = texture(noise_tex, wp.xz * 0.11 + vec2(0.37, 0.61));
	vec2 warp = (vec2(nw.r, nw.b) - 0.5) * 1.1 + (vec2(nf.b, nf.r) - 0.5) * 0.45;
	vec2 m = texture(fire_mask, (wp.xz + warp * cell - fire_origin) / fire_extent).rg;
	float burning = m.g;
	float fuel = clamp(1.0 - m.r - m.g, 0.0, 1.0);
	// peaks where burning and unburnt meet (4 B U = 1 on the contour), none against ash
	float line = smoothstep(0.55, 0.98, 4.0 * burning * fuel);
	if (line <= 0.0) {
		discard;
	}
	// ragged, flickering breakup along the line: tongues of flame lean out and fall back
	float nl = texture(noise_tex, wp.xz * 0.45 + vec2(game_time * 0.03, 0.0)).r;
	float nb = texture(noise_tex, wp.xz * 1.3 + vec2(0.0, game_time * 0.07)).b;
	float flick = smoothstep(0.36, 0.6, nl + 0.12 * sin(game_time * 5.0 + nb * 18.0) + (nb - 0.5) * 0.45);
	float edge_y = 1.0 - smoothstep(0.35, 0.5, abs(lp.y));
	ALBEDO = hot_color * (line * flick * brightness) * edge_y * strength;
}
