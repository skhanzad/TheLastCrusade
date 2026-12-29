shader_type canvas_item;
// Cinema grade over the finished frame: exposure, lift/gamma/gain, split toning, saturation,
// contrast, vignette, edge chromatic aberration, film grain, fade and a 2.39:1 letterbox.

uniform sampler2D screen_tex : hint_screen_texture, filter_linear_mipmap;
uniform float exposure = 1.0;
uniform float contrast = 1.06;
uniform float saturation = 0.95;
uniform vec3 lift = vec3(0.0);
uniform vec3 gamma = vec3(1.0);
uniform vec3 gain = vec3(1.0);
uniform vec3 shadow_tint = vec3(-0.008, 0.0, 0.02);
uniform vec3 high_tint = vec3(0.02, 0.008, -0.015);
uniform float vignette = 0.28;
uniform float grain = 0.025;
uniform float ca = 0.0012;
uniform float aspect_box = 2.39;
uniform float fade = 0.0;
uniform vec4 fade_color : source_color = vec4(0.0, 0.0, 0.0, 1.0);
uniform float frame = 0.0;
uniform float flash = 0.0;

float hash12(vec2 p) {
	vec3 p3 = fract(vec3(p.xyx) * 0.1031);
	p3 += dot(p3, p3.yzx + 33.33);
	return fract((p3.x + p3.y) * p3.z);
}

void fragment() {
	vec2 uv = SCREEN_UV;
	vec2 d = uv - 0.5;
	float ar = SCREEN_PIXEL_SIZE.y / SCREEN_PIXEL_SIZE.x;   // width / height
	vec2 off = d * ca * dot(d, d) * 4.0;
	vec3 c;
	c.r = texture(screen_tex, uv - off).r;
	c.g = texture(screen_tex, uv).g;
	c.b = texture(screen_tex, uv + off).b;
	c *= exposure;
	c = gain * (c + lift * (1.0 - c));
	c = pow(max(c, vec3(0.0)), 1.0 / max(gamma, vec3(0.05)));
	float l = dot(c, vec3(0.2126, 0.7152, 0.0722));
	c += shadow_tint * (1.0 - smoothstep(0.0, 0.55, l)) + high_tint * smoothstep(0.45, 1.0, l);
	l = dot(c, vec3(0.2126, 0.7152, 0.0722));
	c = mix(vec3(l), c, saturation);
	c = (c - 0.45) * contrast + 0.45;
	vec2 dv = d;
	dv.x *= ar / 1.6;
	c *= 1.0 - vignette * smoothstep(0.3, 0.95, length(dv) * 1.25);
	float n = hash12(FRAGCOORD.xy + vec2(frame * 37.0, frame * 91.0)) + hash12(FRAGCOORD.xy * 1.7 + frame * 13.0) - 1.0;
	c += n * grain * (0.6 + 0.4 * (1.0 - l));
	c = mix(c, fade_color.rgb, clamp(fade, 0.0, 1.0));
	if (aspect_box > 0.0) {
		float h = ar / aspect_box;
		if (abs(uv.y - 0.5) > h * 0.5) {
			c = vec3(0.0);
		}
	}
	c = mix(c, vec3(1.0, 0.0, 1.0), flash);
	COLOR = vec4(clamp(c, 0.0, 1.0), 1.0);
}
