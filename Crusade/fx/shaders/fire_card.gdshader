// Burning-fuel flame cards (MultiMesh): wildfire fronts (fx/wildfire.gd), spot flames (stuck fire
// arrows, burning debris, burning ruins) and the flames anchored in burning buildings (fx/fire.gd).
// Upright camera-facing (cylindrical) cards that loop a simulated flipbook (Mantaflow + Cycles,
// fx/textures/flipbooks): kind 0 = low grass-fire strip, 1 = big timber fire, 2 = small flame.
// The burn envelope is computed here from game_time, so the CPU writes a card only when it starts
// or ends. Playback speed follows Froude scaling (bigger flames lick slower).
// Instance transform: basis x = card width, basis y = frame height (m), origin = flame root.
// Pitch-dependent billboarding: as the camera looks down (RTS camera 57-62 deg) the cards turn
// to face it fully (screen-aligned above ~45 deg), so from above they still show a flame
// silhouette and never an edge-on line. From above a grass strip also narrows to a clump (a
// window of its flipbook strip, not squashed), is jittered off the 4 m grid and varies in size,
// so the front reads as scattered tongues over the glowing ground band (wildfire_ground).
// Far away cards grow and brighten so a burning town still reads from across the map.
// Wildfire cards carry a basis z of length 2 (flag). Wildfire fuel flames out fast: full flames
// for the first third (grass) or half (brush) of the cell's burn, then a few smouldering
// flickers, so the flaming zone is a band at the front and not the whole burning area.
// INSTANCE_CUSTOM = (t_ignite, duration, kind + seed * 0.99, peak intensity).
shader_type spatial;
render_mode blend_premul_alpha, unshaded, depth_draw_never, cull_disabled, skip_vertex_transform, fog_disabled, shadows_disabled;

#include "res://fx/shaders/flipbook.gdshaderinc"

global uniform float game_time;
global uniform vec4 wind;

uniform sampler2D grass_tex : source_color, filter_linear_mipmap, repeat_disable;
uniform sampler2D big_tex : source_color, filter_linear_mipmap, repeat_disable;
uniform sampler2D small_tex : source_color, filter_linear_mipmap, repeat_disable;
uniform sampler2D depth_tex : hint_depth_texture, filter_linear_mipmap;
// per kind: frame size in texels, emission scale (hdr), simulated width (m), flame root height
uniform vec4 grass_px_hdr = vec4(512.0, 128.0, 6.0, 5.6);
uniform vec4 big_px_hdr = vec4(256.0, 512.0, 7.0, 2.6);
uniform vec4 small_px_hdr = vec4(128.0, 256.0, 5.0, 0.5);
uniform vec3 root_v = vec3(0.07, 0.04, 0.1);
uniform float intensity = 0.75;
uniform float occlusion = 0.5;
uniform float body_alpha = 0.45;      // the luminous core hides what is behind it a little
uniform float far_fade = 1500.0;
uniform float lean = 0.6;

varying vec4 v_c;
varying float v_env;
varying float v_h;
varying float v_kind;
varying float v_frame;
varying float v_rv;
varying float v_steep;
varying float v_decay;
varying vec2 v_uwin;       // flipbook u window (offset, span): grass strips narrow from above
varying float v_far;

void vertex() {
	vec3 base = MODEL_MATRIX[3].xyz;
	float w = length(MODEL_MATRIX[0].xyz);
	float hmax = length(MODEL_MATRIX[1].xyz);
	v_c = INSTANCE_CUSTOM;
	float kind = floor(INSTANCE_CUSTOM.z);
	float seed = fract(INSTANCE_CUSTOM.z);
	v_kind = kind;
	float a = game_time - INSTANCE_CUSTOM.x;
	float dur = max(INSTANCE_CUSTOM.y, 0.5);
	float env = smoothstep(0.0, 2.2, a) * (1.0 - smoothstep(dur * 0.55, dur, a));
	bool wf = length(MODEL_MATRIX[2].xyz) > 1.5;
	v_decay = 0.0;
	if (wf) {
		v_decay = kind < 0.5 ? smoothstep(dur * 0.3, dur * 0.55, a) : smoothstep(dur * 0.45, dur * 0.75, a);
		env = smoothstep(0.0, kind < 0.5 ? 1.5 : 2.2, a) * mix(1.0, kind < 0.5 ? 0.3 : 0.4, v_decay)
				* (1.0 - smoothstep(dur * 0.75, dur, a));
	}
	// gusts and flare-ups
	env *= 0.82 + 0.18 * sin(game_time * (0.9 + seed * 0.8) + seed * 37.0) + 0.1 * wind.w;
	env *= INSTANCE_CUSTOM.w;
	v_env = clamp(env, 0.0, 1.4);
	float dist = length(base - CAMERA_POSITION_WORLD);
	float h = hmax * (0.4 + 0.6 * clamp(v_env, 0.0, 1.0)) * mix(1.0, 0.5, v_decay);
	// far away the card grows (and brightens, fragment) so fires still read across the map
	v_far = smoothstep(220.0, 1200.0, dist);
	float grow = 1.0 + v_far * 1.6;
	h *= grow;
	w *= grow;
	float rv = kind < 0.5 ? root_v.x : (kind < 1.5 ? root_v.y : root_v.z);
	v_rv = rv;
	// camera pitch: 0 looking level .. 1 looking down at 45 deg and more
	float vf = smoothstep(0.42, 0.72, INV_VIEW_MATRIX[2].y);
	v_steep = vf;
	vec3 right = vec3(INV_VIEW_MATRIX[0].x, 0.0, INV_VIEW_MATRIX[0].z);
	right = length(right) > 1e-4 ? normalize(right) : vec3(1.0, 0.0, 0.0);
	vec3 up = normalize(mix(vec3(0.0, 1.0, 0.0), INV_VIEW_MATRIX[1].xyz, vf));
	v_uwin = vec2(0.0, 1.0);
	if (wf) {
		// off the grid: jitter along and across the front, vary the size (per card, from above)
		float j1 = fract(seed * 91.7 + 0.31);
		float j2 = fract(seed * 47.3 + 0.67);
		float j3 = fract(seed * 23.9 + 0.13);
		base.xz += (vec2(j1, j2) - 0.5) * 2.4 * vf;
		float sz = mix(1.0, 0.7 + 0.6 * j3, vf);
		h *= sz;
		w *= sz;
		if (kind < 0.5) {
			// a strip seen from above becomes a clump of tongues: a window of the strip
			float span = mix(1.0, 0.42, vf);
			v_uwin = vec2(j2 * (1.0 - span), span);
			w *= span;
			h *= 1.0 + 0.5 * vf;
		}
	}
	v_h = h;
	float qy = VERTEX.y + 0.5;                  // 0 frame bottom .. 1 top
	float above = max(qy - rv, 0.0);
	vec2 wd = wind.xy * (wind.z + 0.25 * wind.w);
	vec3 bend = vec3(wd.x, 0.0, wd.y) * lean * h * above * above;
	vec3 wp = base + right * VERTEX.x * w + up * ((qy - rv) * h) + bend;
	if (v_env < 0.02 || dist > far_fade) {
		wp = base;
	}
	VERTEX = (VIEW_MATRIX * vec4(wp, 1.0)).xyz;
	// Froude: flames of size L flicker at ~1/sqrt(L); the sim was rendered at 24 fps
	vec4 kp = kind < 0.5 ? grass_px_hdr : (kind < 1.5 ? big_px_hdr : small_px_hdr);
	float fps = clamp(24.0 * sqrt(kp.w / max(w, 0.05)), 10.0, 36.0);
	v_frame = game_time * fps + seed * 64.0;
}

void fragment() {
	float seed = fract(v_c.z);
	float ux = v_uwin.x + UV.x * v_uwin.y;
	vec2 uv = vec2(fract(seed * 13.37) > 0.5 ? 1.0 - ux : ux, UV.y);
	vec2 dx = dFdx(uv);
	vec2 dy = dFdy(uv);
	vec4 s;
	float hdr;
	// the simulated smoke above the flames runs to the frame's top and sides: window the soot
	// so the frame never shows as a dark square (seen from above, the cards face the camera)
	float win = smoothstep(0.0, 0.14, min(UV.x, 1.0 - UV.x)) * smoothstep(0.0, 0.3, UV.y);
	if (v_kind < 0.5) {
		s = fb_sample(grass_tex, uv, v_frame, true, grass_px_hdr.xy, dx, dy);
		hdr = grass_px_hdr.z;
	} else if (v_kind < 1.5) {
		s = fb_sample(big_tex, uv, v_frame, true, big_px_hdr.xy, dx, dy);
		hdr = big_px_hdr.z;
	} else {
		s = fb_sample(small_tex, uv, v_frame, true, small_px_hdr.xy, dx, dy);
		hdr = small_px_hdr.z;
	}
	float soft = fb_soft(depth_tex, SCREEN_UV, VERTEX.z, INV_PROJECTION_MATRIX, 0.12 * v_h + 0.05);
	// a card right at the lens would show its flat plane: fade it
	float nearf = smoothstep(0.2 * v_h, 1.0 * v_h + 0.8, -VERTEX.z);
	float e = clamp(v_env * 1.4, 0.0, 1.0);
	// the grass strip runs edge to edge: feather its ends (neighbouring cards overlap), ragged
	// so the seam never reads as a straight line
	if (v_kind < 0.5) {
		float ex = min(UV.x, 1.0 - UV.x) + (s.a - 0.5) * 0.04 + (1.0 - UV.y) * 0.05;
		e *= smoothstep(0.0, 0.16, ex);
	}
	if (v_decay > 0.0) {
		// burnt over: the strip breaks up into a few smouldering flickers
		float pn = 0.5 + 0.5 * sin(UV.x * 13.0 + seed * 40.0) * sin(UV.x * 5.1 + seed * 13.0 + game_time * 0.3);
		e *= mix(1.0, smoothstep(0.42, 0.64, pn), v_decay);
	}
	// no flat bottom edge: the flame root dissolves raggedly into the fuel (roof / grass)
	float yb = (1.0 - UV.y - v_rv) / max(1.0 - v_rv, 0.01);
	e *= smoothstep(-0.03, v_kind < 0.5 ? 0.12 : mix(0.06, 0.2, v_steep), yb - (s.a - 0.3) * mix(0.05, 0.12, v_steep));
	float k = soft * nearf * e;
	ALBEDO = s.rgb * hdr * intensity * mix(0.6, 1.1, clamp(v_env, 0.0, 1.0)) * k * (1.0 + 1.5 * v_far);
	float body = smoothstep(0.02, 0.5, max(s.r, max(s.g, s.b)));
	// from high above the soot is a thin veil (the smoke particles do the darkening); at the
	// small mips of a distant card it would only print dark blocks between the flame tongues
	float soot = s.a * occlusion * mix(1.0, win, 0.5 + 0.5 * v_steep) * (1.0 - 0.85 * v_steep);
	ALPHA = clamp((soot + body * body_alpha) * k, 0.0, 1.0);
}
