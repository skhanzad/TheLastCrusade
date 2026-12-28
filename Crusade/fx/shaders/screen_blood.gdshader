// Full-screen blood overlay for the embodied player: splatter grows in from the edges with
// `amount`, thick drops run down, a red pain vignette pulses on hits.
shader_type canvas_item;

uniform sampler2D blood_tex : filter_linear, repeat_disable;
uniform float amount = 0.0;
uniform float run = 0.0;       // seconds since the last splash (drips slide down)
uniform float pain = 0.0;
uniform float seed = 0.0;

void fragment() {
	vec2 uv = UV;
	vec2 suv = uv;
	if (seed > 0.5) {
		suv.x = 1.0 - suv.x;
	}
	vec4 b = texture(blood_tex, suv);
	// drips: shift the drip channel down over time
	vec4 bd = texture(blood_tex, suv - vec2(0.0, run * 0.025 * (0.6 + b.b)));
	float mask = max(b.r, bd.r * step(0.05, bd.b));
	float thick = max(b.g, bd.g * step(0.05, bd.b));
	float edge = min(min(uv.x, 1.0 - uv.x) * 1.6, min(uv.y, 1.0 - uv.y));
	float reach = amount * 1.25;
	float vis = smoothstep(1.0 - reach, 1.0 - reach + 0.08, mask * (1.0 - edge * 0.6) + 0.35 * amount);
	vis *= mask;
	// blood stays in a border band that widens with `amount`; the centre of the view stays clear
	float band = 0.09 + 0.22 * amount;
	vis *= smoothstep(band, band * 0.55, edge);
	vec3 col = mix(vec3(0.32, 0.015, 0.012), vec3(0.12, 0.004, 0.004), thick);
	// fake gloss on thick drops
	col += vec3(0.25, 0.12, 0.1) * pow(clamp(thick * (1.0 - uv.y) - 0.5, 0.0, 1.0), 2.0);
	float vig = pain * (1.0 - smoothstep(0.0, 0.55, edge)) * 0.55;
	float a = clamp(vis * 0.92 + vig, 0.0, 0.95);
	vec3 outc = mix(vec3(0.35, 0.0, 0.0), col, vis / max(a, 0.001));
	COLOR = vec4(outc, a);
}
