// Flipbook sampling for the simulated fire / smoke atlases in fx/textures/flipbooks (made by
// Workflows/FX/fire_flipbooks.py + pack_flipbooks.py): 8 x 8 frames, left-to-right then
// top-to-bottom. Flames: RGB = premultiplied emission / hdr (sRGB-encoded), A = soot cover.
// Adjacent frames are cross-blended (no motion vectors). Derivatives come from the frame-local
// uv (computed by the caller, outside any branch) so the jump between atlas cells never picks a
// tiny mip level.

const float FB_COLS = 8.0;
const float FB_FRAMES = 64.0;

vec2 fb_cell_uv(vec2 uv, float f, vec2 inset) {
	uv = clamp(uv, inset, 1.0 - inset);
	return (vec2(mod(f, FB_COLS), floor(f / FB_COLS)) + uv) / FB_COLS;
}

// frame: any real number (looping wraps it, otherwise it is clamped to the last frame).
// px: one frame's size in texels (insets the sample so neighbours never bleed in).
vec4 fb_sample(sampler2D tex, vec2 uv, float frame, bool looping, vec2 px, vec2 dx, vec2 dy) {
	float f0 = floor(frame);
	float t = frame - f0;
	float a = looping ? mod(f0, FB_FRAMES) : clamp(f0, 0.0, FB_FRAMES - 1.0);
	float b = looping ? mod(f0 + 1.0, FB_FRAMES) : clamp(f0 + 1.0, 0.0, FB_FRAMES - 1.0);
	// inset by the filter footprint too: at the small mips of a distant card a one-texel inset
	// still pulls in the neighbouring frame (the flame root of the frame above printed a bright
	// dash over every card seen from the RTS camera)
	vec2 inset = min(1.0 / px + vec2(max(length(dx), length(dy)) * 1.25), vec2(0.25));
	vec2 gx = dx / FB_COLS;
	vec2 gy = dy / FB_COLS;
	vec4 c0 = textureGrad(tex, fb_cell_uv(uv, a, inset), gx, gy);
	vec4 c1 = textureGrad(tex, fb_cell_uv(uv, b, inset), gx, gy);
	return mix(c0, c1, t);
}

// 0..1: how far this fragment is in front of the opaque surface behind it (soft particles)
float fb_soft(sampler2D dtex, vec2 suv, float vz, mat4 inv_proj, float dist) {
	float depth = texture(dtex, suv).r;
	vec4 vp = inv_proj * vec4(suv * 2.0 - 1.0, depth, 1.0);
	vp.xyz /= vp.w;
	return clamp((vz - vp.z) / max(dist, 0.02), 0.0, 1.0);
}
