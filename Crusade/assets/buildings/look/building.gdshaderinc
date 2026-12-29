// Shared look of every building, wall piece and construction site (Buildings/Workflows/citadel).
// One material for all buildings: layers of two Texture2DArrays, chosen per vertex.
//   UV      world-scale texture coordinates (metres / tile size baked in)
//   UV2.x   texture layer (kit.LAYERS order), UV2.y construction class
//           0 structure, 1 roof covering, 2 decor, 3 timber works, 4 cloth (team colour), 5 foliage
//   COLOR   rgb = baked ambient occlusion x stone tint, a = wind sway weight
// Per-instance: team_color (banners), build_h / roof_h (construction, site variant only).
global uniform float game_time;
global uniform vec4 wind;

uniform sampler2DArray albedo_tex : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2DArray normal_tex : hint_default_white, filter_linear_mipmap_anisotropic, repeat_enable;
uniform float normal_depth = 1.15;
uniform vec3 grime_color : source_color = vec3(0.36, 0.31, 0.25);
uniform float grime_height = 1.9;
uniform float grime_amount = 0.45;
uniform float macro_amount = 0.22;
uniform float streak_amount = 0.16;
uniform float inner_dust = 0.0;
instance uniform vec4 team_color : source_color = vec4(0.55, 0.08, 0.06, 1.0);

varying vec3 lpos;
varying vec3 wpos;
varying flat float layer;
varying flat float cls;

float hash12(vec2 p) {
	vec3 p3 = fract(vec3(p.xyx) * 0.1031);
	p3 += dot(p3, p3.yzx + 33.33);
	return fract((p3.x + p3.y) * p3.z);
}

float vnoise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	vec2 u = f * f * (3.0 - 2.0 * f);
	return mix(mix(hash12(i), hash12(i + vec2(1.0, 0.0)), u.x), mix(hash12(i + vec2(0.0, 1.0)), hash12(i + vec2(1.0, 1.0)), u.x), u.y);
}

void sway_vertex(inout vec3 v, vec3 n, float w, mat4 model) {
	if (w > 0.002) {
		vec3 wp = (model * vec4(v, 1.0)).xyz;
		float ph = dot(wp.xz, vec2(0.37, 0.29));
		float flap = sin(game_time * 3.1 + ph + v.y * 1.7) * 0.6 + sin(game_time * 5.7 + ph * 1.9 + v.x * 2.3) * 0.3;
		vec3 dir = vec3(wind.x, 0.0, wind.y);
		float s = wind.z * (0.6 + 0.4 * wind.w);
		vec3 off = dir * s * w * (0.35 + 0.25 * flap) + n * w * 0.07 * flap;
		mat3 inv = inverse(mat3(model));
		v += inv * off;
	}
}

// vertex() of every variant must do (varyings can only be written there):
//	lpos = VERTEX; layer = floor(UV2.x + 0.5); cls = floor(UV2.y + 0.5);
//	sway_vertex(VERTEX, NORMAL, COLOR.a, MODEL_MATRIX); wpos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;

void shade(vec2 uv, vec4 vcol, out vec3 albedo, out float rough, out vec3 nmap, out float ao, out float metal) {
	vec3 uvw = vec3(uv, layer);
	vec4 a = texture(albedo_tex, uvw);
	vec3 n = texture(normal_tex, uvw).rgb;
	vec3 col = a.rgb * vcol.rgb;
	bool stone = cls < 0.5 && layer < 8.5;
	// large-scale variation that breaks the tiling (world space, cheap value noise)
	float m = vnoise(wpos.xz * 0.11 + wpos.y * 0.05) * 0.65 + vnoise(wpos.xz * 0.43 + wpos.y * 0.31) * 0.35;
	col *= 1.0 + (m - 0.5) * macro_amount;
	if (cls < 0.5 || cls > 1.5 && cls < 3.5) {
		// ground grime and rising damp
		float g = 1.0 - smoothstep(0.0, grime_height, lpos.y + (m - 0.5) * 0.9);
		col = mix(col, col * grime_color * 2.1, g * grime_amount);
		// rain streaks on walls
		if (stone) {
			float along = dot(wpos.xz, vec2(0.83, 0.56)) + dot(wpos.xz, vec2(-0.56, 0.83)) * 0.37;
			float s = vnoise(vec2(along * 2.3, wpos.y * 0.09)) * vnoise(vec2(along * 0.7, wpos.y * 0.21 + 3.1));
			col *= 1.0 - streak_amount * smoothstep(0.18, 0.55, s);
		}
	}
	if (cls > 3.5 && cls < 4.5) {
		col = mix(col, team_color.rgb * (0.55 + 0.6 * dot(a.rgb, vec3(0.33))), 0.88);
	}
	if (inner_dust > 0.0) {
		col = mix(col, vec3(0.62, 0.57, 0.5) * (0.8 + 0.4 * m), inner_dust * 0.35);
	}
	albedo = col;
	rough = a.a;
	nmap = vec3(n.rg, 1.0);
	ao = n.b;
	metal = (layer > 21.5 && layer < 23.5) ? 0.75 : 0.0;
}
