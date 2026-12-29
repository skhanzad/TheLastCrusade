// Crowd skinning + look. Included by crowd_opaque.gdshader / crowd_alpha.gdshader.
//
// Per-instance data (MultiMesh TRANSFORM_3D + color + custom = 20 floats, written by
// render/crowd.gd). The 12 "transform" floats are NOT a transform: they are raw data read
// through MODEL_MATRIX[col][row] (buffer float k = row k/4, col k%4) and the shader builds the
// world transform itself (render_mode skip_vertex_transform). Batches use a custom AABB.
//   0 pos.x   1 pos.y   2 pos.z   3 yaw + 8 * round(yaw rate * 24)   (display yaw and its rate, rad/s)
//   4 vel.x   5 vel.z   6 write time (game_time)   7 packed A
//   8 clip t0 9 clip speed 10 prev clip local time at t0 11 packed B
//   COLOR  = tint (multiplied with vertex colour by Godot)
//   CUSTOM = riders: mount clip t0, mount speed, mount prev local time at t0, packed C
//            foot soldiers: x = current clip local time at t0 (phase offset), yzw unused
// packed A: gore 0-2 | highlight 3-6 | blood 7-13 | rider 14 | dead 15 | hidden 16 |
//           mount type 17-18 | fall side 19 | seed 20-23
// packed B / C: clip 0-4 | prev clip 5-9 | no-blend 10 | blend time index 11-13 | prev speed*256 14-23
// Cross-fades: the previous clip keeps playing (at its own speed) under the new one, which fades in
// over BLEND_DUR[index] with an ease curve. t0 may lie in the future (a scheduled start, e.g. a
// parry timed to meet a blow): the old clip simply runs on until then.

global uniform float game_time;

uniform sampler2D anim_tex : filter_linear, repeat_disable;   // RGBA16F; rows = frames, filtered along y
uniform vec4 clips[32];                 // x start row, y frames, z flags (1 loop, 2 proc death), w frames/s
uniform sampler2D mount_tex : filter_linear, repeat_disable;
uniform vec4 mount_clips[32];           // [mount type * 8 + clip]
uniform vec4 mount_seat[4];             // xyz rider offset (hips -> seat), w seat bind in mount rig
uniform ivec4 gore_masks;               // bind bit masks: x head, y right arm, z left arm
uniform vec4 gore_joint[3];             // rest joint each part collapses to (xyz), w its bind
uniform vec4 hand_joint[2];             // rest hand joints (weapon blood), w bind
uniform vec4 hl_palette[16];
uniform float blend_time = 0.15;       // legacy (the per-transition BLEND_DUR table is used)
uniform float lean_gain = 0.045;        // body roll into turns: rad per (rad/s * m/s)
uniform float is_mount = 0.0;
uniform float body_height = 1.8;
uniform float blood_strength = 1.0;
uniform float frame_interp = 1.0;      // 0: nearest baked frame (far LOD)

uniform vec4 mat_albedo[8];             // linear rgb, alpha
uniform vec4 mat_params[8];             // x roughness, y metallic, z albedo texture (0 none, 1, 2), w flags (1 maps, 2 vertex colour, 4 ao, 8 baked per vertex)
uniform sampler2D tex_albedo0 : source_color, filter_linear_mipmap_anisotropic, hint_default_white;
uniform sampler2D tex_albedo1 : source_color, filter_linear_mipmap_anisotropic, hint_default_white;
uniform sampler2D tex_orm : filter_linear_mipmap_anisotropic, hint_default_white;
uniform sampler2D tex_normal : hint_normal, filter_linear_mipmap_anisotropic;

varying flat int v_mat;
varying flat vec4 v_fx;                 // x blood, y highlight, z seed, w unused
varying vec3 v_rest;
varying float v_stump;
varying float v_weapon;

const float BLEND_DUR[8] = float[8](0.08, 0.12, 0.16, 0.2, 0.25, 0.3, 0.4, 0.5);

// Texture row coordinate (fractional: the sampler interpolates between baked frames).
float clip_row(vec4 ci, float lt) {
	float n = ci.y;
	float fr = lt * ci.w;
	if (n < 1.5) {
		fr = 0.0;
	} else if ((int(ci.z) & 1) != 0) {
		fr = mod(fr, n - 1.0);
	} else {
		fr = clamp(fr, 0.0, n - 1.0);
	}
	if (frame_interp < 0.5) {
		fr = floor(fr + 0.5);
	}
	return ci.x + fr;
}

void fetch_rows(sampler2D tex, float row, int b, out vec4 r0, out vec4 r1, out vec4 r2) {
	vec2 inv = 1.0 / vec2(textureSize(tex, 0));
	float v = (row + 0.5) * inv.y;
	float u = (float(b * 3) + 0.5) * inv.x;
	r0 = textureLod(tex, vec2(u, v), 0.0);
	r1 = textureLod(tex, vec2(u + inv.x, v), 0.0);
	r2 = textureLod(tex, vec2(u + 2.0 * inv.x, v), 0.0);
}

// Current pose rows of bind b: the current clip cross-faded over the still-running previous one.
void pose_rows(int b, float row, float prow, float bw, out vec4 r0, out vec4 r1, out vec4 r2) {
	fetch_rows(anim_tex, row, b, r0, r1, r2);
	if (bw < 1.0) {
		vec4 q0; vec4 q1; vec4 q2;
		fetch_rows(anim_tex, prow, b, q0, q1, q2);
		r0 = mix(q0, r0, bw);
		r1 = mix(q1, r1, bw);
		r2 = mix(q2, r2, bw);
	}
}

// Blend weight of the current clip and the previous clip's row, from a packed clip word.
float blend_weight(uint pk, float rel) {
	if ((pk & 1024u) != 0u) {
		return 1.0;
	}
	return smoothstep(0.0, 1.0, rel / BLEND_DUR[int((pk >> 11u) & 7u)]);
}

float prev_speed(uint pk) {
	return float((pk >> 14u) & 1023u) / 256.0;
}

vec3 xf(vec4 r0, vec4 r1, vec4 r2, vec3 p) {
	vec4 p4 = vec4(p, 1.0);
	return vec3(dot(r0, p4), dot(r1, p4), dot(r2, p4));
}

vec3 xv(vec4 r0, vec4 r1, vec4 r2, vec3 v) {
	return vec3(dot(r0.xyz, v), dot(r1.xyz, v), dot(r2.xyz, v));
}

void vertex() {
	uint pa = uint(MODEL_MATRIX[3][1]);
	uint pb = uint(MODEL_MATRIX[3][2]);
	v_mat = int(CUSTOM0.r * 255.0 + 0.5);
	v_rest = VERTEX;
	v_stump = 0.0;
	v_weapon = 0.0;
	v_fx = vec4(float((pa >> 7u) & 127u) / 127.0 * blood_strength, float((pa >> 3u) & 15u), float((pa >> 20u) & 15u), 0.0);

	// --- current / previous clip rows -----------------------------------------
	float t0 = MODEL_MATRIX[0][2];
	float spd = MODEL_MATRIX[1][2];
	float rel = game_time - t0;
	float since = max(rel, 0.0);
	int clip = int(pb & 31u);
	vec4 ci = clips[clip];
	// foot soldiers: CUSTOM.x = the clip's local time at t0 (foot-phase sync, speed rebases)
	float ofs = ((pa & 16384u) == 0u) ? INSTANCE_CUSTOM.x : 0.0;
	float row = clip_row(ci, ofs + since * spd);
	float bw = blend_weight(pb, rel);
	float prow = row;
	if (bw < 1.0) {
		prow = clip_row(clips[int((pb >> 5u) & 31u)], MODEL_MATRIX[2][2] + rel * prev_speed(pb));
	}

	// --- linear blend skinning --------------------------------------------------
	vec4 R0 = vec4(0.0); vec4 R1 = vec4(0.0); vec4 R2 = vec4(0.0);
	uint gore = pa & 7u;
	float sev[3] = float[3](0.0, 0.0, 0.0);
	for (int i = 0; i < 4; i++) {
		float w = BONE_WEIGHTS[i];
		if (w <= 0.0) {
			continue;
		}
		int b = int(BONE_INDICES[i]);
		vec4 r0; vec4 r1; vec4 r2;
		pose_rows(b, row, prow, bw, r0, r1, r2);
		R0 += r0 * w;
		R1 += r1 * w;
		R2 += r2 * w;
		if (gore != 0u && b < 31) {
			uint bit = 1u << uint(b);
			if ((uint(gore_masks.x) & bit) != 0u) { sev[0] += w; }
			if ((uint(gore_masks.y) & bit) != 0u) { sev[1] += w; }
			if ((uint(gore_masks.z) & bit) != 0u) { sev[2] += w; }
		}
		if (b == int(hand_joint[0].w) || b == int(hand_joint[1].w)) {
			vec3 hj = (b == int(hand_joint[0].w)) ? hand_joint[0].xyz : hand_joint[1].xyz;
			v_weapon = max(v_weapon, w * smoothstep(0.12, 0.3, distance(VERTEX, hj)));
		}
	}
	vec3 pos = xf(R0, R1, R2, VERTEX);
	// long hems and deep crouches: cloth that would pass below the soles piles on the ground instead (foot soldiers)
	if (is_mount < 0.5 && (pa & 16384u) == 0u) {
		pos.y = max(pos.y, 0.0);
	}
	vec3 nrm = xv(R0, R1, R2, NORMAL);
	vec3 tan = xv(R0, R1, R2, TANGENT);
	vec3 bin = xv(R0, R1, R2, BINORMAL);

	// --- gore: collapse severed parts onto their joint, stump turns to raw flesh --
	if (gore != 0u) {
		int g = -1;
		float best = 0.0;
		for (int k = 0; k < 3; k++) {
			if (((gore >> uint(k)) & 1u) != 0u && sev[k] > best) {
				best = sev[k];
				g = k;
			}
		}
		if (g >= 0 && gore_joint[g].w >= 0.0) {
			vec4 j0; vec4 j1; vec4 j2;
			pose_rows(int(gore_joint[g].w), row, prow, bw, j0, j1, j2);
			vec3 jp = xf(j0, j1, j2, gore_joint[g].xyz);
			float c = smoothstep(0.3, 0.62, best);
			pos = mix(pos, jp, c);
			v_stump = smoothstep(0.04, 0.35, best);
		}
	}

	// --- procedural topple while a death clip is missing -------------------------
	if ((int(ci.z) & 2) != 0) {
		float k = smoothstep(0.0, 1.0, since * spd / 0.9);
		k = k * k * (2.0 - k);
		if (is_mount > 0.5) {
			float a = 1.45 * k;          // roll onto the side
			float ca = cos(a); float sa = sin(a);
			pos = vec3(ca * pos.x - sa * pos.y, sa * pos.x + ca * pos.y, pos.z);
			nrm = vec3(ca * nrm.x - sa * nrm.y, sa * nrm.x + ca * nrm.y, nrm.z);
			tan = vec3(ca * tan.x - sa * tan.y, sa * tan.x + ca * tan.y, tan.z);
			bin = vec3(ca * bin.x - sa * bin.y, sa * bin.x + ca * bin.y, bin.z);
			pos.y += 0.38 * k;
		} else {
			float a = -1.48 * k;         // fall on the back
			float ca = cos(a); float sa = sin(a);
			pos = vec3(pos.x, ca * pos.y - sa * pos.z, sa * pos.y + ca * pos.z);
			nrm = vec3(nrm.x, ca * nrm.y - sa * nrm.z, sa * nrm.y + ca * nrm.z);
			tan = vec3(tan.x, ca * tan.y - sa * tan.z, sa * tan.y + ca * tan.z);
			bin = vec3(bin.x, ca * bin.y - sa * bin.z, sa * bin.y + ca * bin.z);
			pos.y += 0.14 * k;
		}
	}

	// --- riders: follow the mount's animated saddle; dead riders drop off -------------
	if ((pa & 16384u) != 0u) {
		int mt = int((pa >> 17u) & 3u);
		vec4 seat = mount_seat[mt];
		if ((pa & 32768u) == 0u) {
			uint pc = uint(INSTANCE_CUSTOM.w);
			float mrel = game_time - INSTANCE_CUSTOM.x;
			vec4 s0; vec4 s1; vec4 s2;
			fetch_rows(mount_tex, clip_row(mount_clips[mt * 8 + int(pc & 31u)], max(mrel, 0.0) * INSTANCE_CUSTOM.y), int(seat.w), s0, s1, s2);
			float mbw = blend_weight(pc, mrel);
			if (mbw < 1.0) {
				vec4 p0; vec4 p1; vec4 p2;
				fetch_rows(mount_tex, clip_row(mount_clips[mt * 8 + int((pc >> 5u) & 31u)], INSTANCE_CUSTOM.z + mrel * prev_speed(pc)), int(seat.w), p0, p1, p2);
				s0 = mix(p0, s0, mbw); s1 = mix(p1, s1, mbw); s2 = mix(p2, s2, mbw);
			}
			pos = xf(s0, s1, s2, pos + seat.xyz);
			nrm = xv(s0, s1, s2, nrm);
			tan = xv(s0, s1, s2, tan);
			bin = xv(s0, s1, s2, bin);
		} else {
			float k = clamp(since / 0.55, 0.0, 1.0);
			float side = (((pa >> 19u) & 1u) != 0u) ? 1.0 : -1.0;
			pos += vec3(side * 1.05 * smoothstep(0.0, 1.0, k), seat.y * (1.0 - k * k), seat.z * (1.0 - k));
		}
	}

	// --- world transform: position and yaw extrapolated between staggered updates; the body
	// leans into turns (same for a rider and his mount: both get identical yaw/velocity data) ---
	float dt = clamp(game_time - MODEL_MATRIX[2][1], 0.0, 0.75);   // covers FAR stagger x4 at low fps / high timescale
	float yv = MODEL_MATRIX[3][0];
	float yq = round(yv * 0.125);
	float yrate = yq / 24.0;
	float yaw = yv - 8.0 * yq + yrate * min(dt, 0.35);
	vec2 vel = vec2(MODEL_MATRIX[0][1], MODEL_MATRIX[1][1]);
	float lean = clamp(-yrate * length(vel) * lean_gain, -0.21, 0.21);
	if (abs(lean) > 0.002) {
		float cl = cos(lean); float sl = sin(lean);
		pos = vec3(cl * pos.x - sl * pos.y, sl * pos.x + cl * pos.y, pos.z);
		nrm = vec3(cl * nrm.x - sl * nrm.y, sl * nrm.x + cl * nrm.y, nrm.z);
		tan = vec3(cl * tan.x - sl * tan.y, sl * tan.x + cl * tan.y, tan.z);
		bin = vec3(cl * bin.x - sl * bin.y, sl * bin.x + cl * bin.y, bin.z);
	}
	float cy = cos(yaw);
	float sy = sin(yaw);
	mat3 rot = mat3(vec3(cy, 0.0, -sy), vec3(0.0, 1.0, 0.0), vec3(sy, 0.0, cy));
	vec3 origin = vec3(MODEL_MATRIX[0][0], MODEL_MATRIX[1][0], MODEL_MATRIX[2][0]);
	origin.xz += vel * dt;
	vec3 world = rot * pos + origin;
	if ((pa & 65536u) != 0u) {
		world = vec3(0.0, -10000.0, 0.0);
	}
	VERTEX = (VIEW_MATRIX * vec4(world, 1.0)).xyz;
	mat3 vr = mat3(VIEW_MATRIX) * rot;
	NORMAL = normalize(vr * nrm);
	TANGENT = normalize(vr * tan);
	BINORMAL = normalize(vr * bin);
}

float hash13(vec3 p) {
	p = fract(p * 0.1031);
	p += dot(p, p.zyx + 31.32);
	return fract((p.x + p.y) * p.z);
}

float vnoise(vec3 p) {
	vec3 i = floor(p);
	vec3 f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	return mix(mix(mix(hash13(i), hash13(i + vec3(1, 0, 0)), f.x),
			mix(hash13(i + vec3(0, 1, 0)), hash13(i + vec3(1, 1, 0)), f.x), f.y),
			mix(mix(hash13(i + vec3(0, 0, 1)), hash13(i + vec3(1, 0, 1)), f.x),
			mix(hash13(i + vec3(0, 1, 1)), hash13(i + vec3(1, 1, 1)), f.x), f.y), f.z);
}

void fragment() {
	vec4 ac = mat_albedo[v_mat];
	vec4 mp = mat_params[v_mat];
	int fl = int(mp.w);
	vec3 alb = ac.rgb;
	float alpha = ac.a;
	int ti = int(mp.z);
	if (ti == 1) {
		vec4 t = texture(tex_albedo0, UV);
		alb *= t.rgb;
		alpha *= t.a;
	} else if (ti == 2) {
		vec4 t = texture(tex_albedo1, UV);
		alb *= t.rgb;
		alpha *= t.a;
	}
	alb *= COLOR.rgb;
	if ((fl & 2) != 0) {
		alpha *= COLOR.a;
	}
	float rough = mp.x;
	float metal = mp.y;
	float ao = 1.0;
	if ((fl & 8) != 0) {          // low LOD: material baked per vertex
		alb = COLOR.rgb;
		ao = COLOR.a;
		rough = UV.x;
		metal = UV.y;
	}
	vec3 nm = vec3(0.5, 0.5, 1.0);
	if ((fl & 1) != 0) {
		vec3 orm = texture(tex_orm, UV).rgb;
		ao = ((fl & 4) != 0) ? orm.r : 1.0;
		rough *= orm.g;
		metal *= orm.b;
		nm = texture(tex_normal, UV).rgb;
	}

	// --- blood: wet, dark arterial red; legs, chest and blade first ---------------
	float blood = v_fx.x;
	if (blood > 0.004) {
		vec3 q = v_rest * vec3(6.5, 3.2, 6.5) + v_fx.z * 7.31;
		// soaked regions (low frequency, stretched downwards like runs) + splatter (high frequency)
		float soak = vnoise(q) * 0.62 + vnoise(q * 2.2 + 11.0) * 0.38;
		float splat = vnoise(v_rest * 34.0 + v_fx.z * 3.1) * 0.6 + vnoise(v_rest * 71.0 + 5.0) * 0.4;
		float h = clamp(v_rest.y / max(body_height, 0.5), 0.0, 1.0);
		float region = 0.5 * (1.0 - smoothstep(0.02, 0.5, h))                          // legs, hem
				+ 0.3 * smoothstep(0.42, 0.55, h) * (1.0 - smoothstep(0.72, 0.84, h))      // belly, chest
				+ 0.85 * v_weapon;                                                       // blade
		if (is_mount > 0.5) {
			region = 0.35 * smoothstep(0.6, 1.3, v_rest.y) * smoothstep(-0.3, 0.6, v_rest.z) + 0.2 * (1.0 - smoothstep(0.2, 0.9, v_rest.y));
		}
		// target coverage fraction; threshold follows the noise distribution (mean .5, sd ~.15)
		float c = clamp(blood * (0.22 + region), 0.0, 0.92);
		float thr = 0.7 - 0.42 * c;
		float m = smoothstep(thr, thr + 0.05, soak * 0.8 + splat * 0.2);
		float dots = smoothstep(0.8 - 0.12 * blood, 0.84 - 0.12 * blood, splat) * smoothstep(0.05, 0.35, blood) * (0.4 + region);
		m = clamp(max(m, dots), 0.0, 1.0);
		float fresh = vnoise(q * 1.9 + 41.0);
		vec3 bc = mix(vec3(0.032, 0.0035, 0.0025), vec3(0.115, 0.004, 0.003), fresh);
		alb = mix(alb, bc, m * 0.94);
		rough = mix(rough, mix(0.5, 0.22, fresh), m * 0.9);
		metal = mix(metal, 0.0, m);
	}
	if (v_stump > 0.001) {
		float sn = vnoise(v_rest * 60.0);
		alb = mix(alb, mix(vec3(0.16, 0.012, 0.01), vec3(0.42, 0.06, 0.05), sn), v_stump);
		rough = mix(rough, 0.28, v_stump);
		metal = mix(metal, 0.0, v_stump);
	}
	// distance: specular anti-aliasing. A soldier a few pixels tall must not mirror the dark
	// sky/environment (mail and plate read as black silhouettes from the high RTS camera).
	float fd = smoothstep(45.0, 190.0, length(VERTEX));
	rough = mix(rough, max(rough, 0.72), fd);
	metal = mix(metal, metal * 0.35, fd);
	ALBEDO = alb;
	ROUGHNESS = clamp(rough, 0.04, 1.0);
	METALLIC = clamp(metal, 0.0, 1.0);
	AO = ao;
	NORMAL_MAP = nm;
#ifdef CROWD_ALPHA
	ALPHA = alpha;
#endif
	int hl = int(v_fx.y + 0.5);
	if (hl > 0) {
		vec4 hc = hl_palette[hl];
		// crisp rim up close; a flat tint fades in with distance so tiny far soldiers stay readable
		float rim = pow(1.0 - clamp(dot(NORMAL, VIEW), 0.0, 1.0), 3.0);
		float flat_tint = mix(0.03, 0.3, smoothstep(25.0, 160.0, length(VERTEX)));
		EMISSION = hc.rgb * hc.a * (flat_tint + 1.5 * rim);
	}
}
