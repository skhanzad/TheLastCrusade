// Pre-fractured building (fx/frac.gd, <Model>_frac.glb): every chunk merged into one mesh per
// material (outer look + Inner), CUSTOM0.x = chunk id, vertices in the chunk's own frame.
// A small per-site pose texture (RGBAF, one column per chunk) moves the chunks:
//   rows 0-2  the chunk's rigid transform in site space (3x4, basis rows + origin)
//   row 3     look: x soot, y dust, z smouldering glow, w visible (0 = collapsed away)
//   row 4     rest position (site space), so textures and grime stay glued to the stone
// Intact chunks sit at rest, broken-off ones follow their rigid bodies, settled rubble stays
// where it landed: a whole falling citadel is two draw calls.
// Shading is the shared building look (assets/buildings/look/building.gdshaderinc) plus soot,
// cracks, settled dust and glowing embers in burnt timber.
shader_type spatial;
render_mode cull_back, depth_draw_opaque;
#include "res://assets/buildings/look/building.gdshaderinc"

uniform sampler2D pose_tex : filter_nearest, repeat_disable;
uniform sampler2D noise_tex : hint_default_white, filter_linear_mipmap, repeat_enable;
uniform vec3 site_scale = vec3(1.0);
uniform float char_amount = 0.0;    // plain uniforms: every site owns its two materials
uniform float crack_amount = 0.0;
uniform vec3 dust_col : source_color = vec3(0.52, 0.48, 0.42);
uniform bool inner_surface = false; // the Inner surface: freshly broken core

varying vec4 v_look;
varying vec3 v_rn;

void vertex() {
	int cid = int(CUSTOM0.x + 0.5);
	vec4 r0 = texelFetch(pose_tex, ivec2(cid, 0), 0);
	vec4 r1 = texelFetch(pose_tex, ivec2(cid, 1), 0);
	vec4 r2 = texelFetch(pose_tex, ivec2(cid, 2), 0);
	v_look = texelFetch(pose_tex, ivec2(cid, 3), 0);
	vec3 rest = texelFetch(pose_tex, ivec2(cid, 4), 0).xyz;
	vec3 v = VERTEX * site_scale;
	lpos = v + rest;
	layer = floor(UV2.x + 0.5);
	cls = floor(UV2.y + 0.5);
	wpos = (MODEL_MATRIX * vec4(lpos, 1.0)).xyz;
	v_rn = NORMAL;
	mat3 R = mat3(vec3(r0.x, r1.x, r2.x), vec3(r0.y, r1.y, r2.y), vec3(r0.z, r1.z, r2.z));
	VERTEX = v_look.w < 0.5 ? vec3(0.0) : R * v + vec3(r0.w, r1.w, r2.w);
	NORMAL = normalize(R * (NORMAL / site_scale));
	TANGENT = normalize(R * (TANGENT * site_scale));
	BINORMAL = normalize(R * (BINORMAL * site_scale));
}

vec4 tri(vec3 p, vec3 n, float s) {
	vec3 b = pow(abs(n), vec3(4.0));
	b /= (b.x + b.y + b.z + 1e-5);
	return texture(noise_tex, p.zy * s) * b.x + texture(noise_tex, p.xz * s) * b.y + texture(noise_tex, p.xy * s) * b.z;
}

void fragment() {
	vec3 alb;
	float rough;
	vec3 nm;
	float ao;
	float metal;
	shade(UV, COLOR, alb, rough, nm, ao, metal);
	vec4 nz = tri(lpos, v_rn, 0.09);
	vec4 nf = tri(lpos, v_rn, 0.31);
	if (inner_surface) {
		// freshly broken core: blotchy, rougher and darker than the dressed faces, bumpy
		vec4 nb = tri(lpos, v_rn, 1.35);
		float m = nz.r * 0.5 + nf.g * 0.3 + nb.b * 0.2;
		alb *= (0.78 + 0.42 * m) * vec3(0.97, 0.94, 0.9);
		nm = vec3(0.5 + (nb.r - 0.5) * 0.9, 0.5 + (nb.a - 0.5) * 0.9, 1.0);
		rough = 1.0;
		ao *= 0.7 + 0.3 * smoothstep(0.3, 0.7, nb.g);
	}
	// soot climbing from the openings and roof, jagged cracks (building_damage.gdshader look)
	float ch = clamp(char_amount + v_look.x, 0.0, 1.0);
	float soot_field = nz.r * 0.65 + nf.a * 0.35 + clamp(lpos.y * 0.04, 0.0, 0.3);
	float soot = smoothstep(1.0 - ch * 1.15, 1.15 - ch * 1.15, soot_field);
	float cmask = smoothstep(1.0 - crack_amount, 1.0 - crack_amount + 0.2, nz.b);
	float crack = (1.0 - smoothstep(0.0, 0.025, abs(nf.b - 0.5))) * cmask;
	// dust settling on broken stone, most on the faces that ended up facing the sky
	float up = clamp(dot(NORMAL, (VIEW_MATRIX * vec4(0.0, 1.0, 0.0, 0.0)).xyz), 0.0, 1.0);
	float dust = clamp(v_look.y * (0.35 + 0.65 * up) * (0.55 + 0.7 * nf.g), 0.0, 0.6);
	alb = mix(alb, dust_col * (0.82 + 0.3 * nz.g), dust);
	vec3 sootc = mix(vec3(0.02, 0.018, 0.016), vec3(0.06, 0.05, 0.045), nf.r);
	alb = mix(alb, sootc, max(soot * 0.94, crack * 0.9));
	rough = mix(rough, 1.0, max(soot, dust));
	// embers in charred timber
	if (v_look.z > 0.01) {
		// alligator-charred timber: black, glowing only in its fissures and a few hot hollows
		vec4 ne = tri(lpos, v_rn, 1.15);
		float fis = 1.0 - smoothstep(0.0, 0.045, abs(ne.b - 0.5));
		float hot = smoothstep(0.62, 0.9, nf.a * 0.6 + nz.g * 0.5);
		float pulse = 0.6 + 0.4 * sin(game_time * 2.3 + lpos.x * 1.9 + lpos.z * 1.3 + nf.r * 6.0);
		float patch = smoothstep(0.32, 0.72, nz.g * 0.6 + nf.a * 0.4);
		float g = (fis * patch * (0.3 + 0.7 * hot) + hot * hot * 0.35 * ne.g) * pulse;
		vec3 charc = mix(vec3(0.022, 0.018, 0.016), vec3(0.065, 0.05, 0.04), ne.r);
		alb = mix(alb, charc, clamp(v_look.z * 1.3, 0.0, 0.96));
		rough = 1.0;
		EMISSION = vec3(3.0, 0.7, 0.1) * g * v_look.z;
	}
	ALBEDO = alb;
	ROUGHNESS = rough;
	METALLIC = metal;
	NORMAL_MAP = nm;
	NORMAL_MAP_DEPTH = normal_depth * (1.0 - dust * 0.6);
	AO = ao;
	AO_LIGHT_AFFECT = 0.25;
}
