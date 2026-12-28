// One section of a collapsing building. The original mesh is drawn several times with this
// material; each copy keeps only its part (base below a jagged cut, or one upper wedge) so the
// sections fit together perfectly until they break apart. Interior faces are shown darkened.
shader_type spatial;
render_mode cull_disabled;

uniform sampler2D albedo_tex : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D noise_tex : hint_default_white, filter_linear_mipmap, repeat_enable;
uniform vec4 albedo_col : source_color = vec4(1.0);
uniform bool has_tex = false;
uniform float roughness_val = 0.9;
uniform float metallic_val = 0.0;
uniform vec3 uv_scale = vec3(1.0, 1.0, 0.0);
uniform vec3 uv_offset = vec3(0.0);
uniform int section = 0;          // 0 = base, 1..wedges = upper pieces
uniform int wedges = 3;
uniform int split_x = 0;          // walls: split the upper part along local X instead of by angle
uniform float cut_h = 3.0;
uniform vec2 center = vec2(0.0);
uniform float wedge_rot = 0.0;
uniform float jag = 0.8;
uniform float dust_amount = 0.0;
uniform vec3 dust_col : source_color = vec3(0.5, 0.46, 0.4);

varying vec3 lp;

void vertex() {
	lp = VERTEX;
}

void fragment() {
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
	vec4 a = has_tex ? texture(albedo_tex, UV * uv_scale.xy + uv_offset.xy) : vec4(1.0);
	if (a.a < 0.35) {
		discard;
	}
	vec3 col = a.rgb * albedo_col.rgb;
	if (!FRONT_FACING) {
		col *= 0.3;
		NORMAL = -NORMAL;
	}
	float edge = 1.0 - smoothstep(0.0, 0.45, abs(lp.y - h));
	col *= 1.0 - edge * 0.45;
	col = mix(col, dust_col, clamp(dust_amount * (0.6 + 0.4 * n1), 0.0, 0.85));
	ALBEDO = col;
	ROUGHNESS = roughness_val;
	METALLIC = metallic_val;
}
