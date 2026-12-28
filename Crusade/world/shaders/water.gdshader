shader_type spatial;
render_mode blend_mix, depth_draw_always, cull_back, diffuse_burley, specular_schlick_ggx;
// Rivers (ribbon meshes: UV.x across -1..1, UV.y metres downstream) and the sea (plane, sea=true).
// Refraction + depth absorption from the screen/depth textures, three scrolling normal layers
// along the flow, flow streaks, shoreline foam from the depth difference, an explicit Fresnel
// sky reflection (sky colours pushed by water.gd from the atmosphere) and a sun glint, so the
// water reads as water from the RTS camera too.
// marsh=true (marsh plane): still, dark tannin water with mirror reflections, duckweed and
// algae scum drifting in the slack corners and lily pads with the odd flower.

global uniform float game_time;
global uniform vec4 wind;
global uniform vec3 sun_dir;

uniform sampler2D screen_tex : hint_screen_texture, filter_linear_mipmap;
uniform sampler2D depth_tex : hint_depth_texture, filter_nearest;
uniform sampler2D wave_normal : hint_normal, filter_linear_mipmap, repeat_enable;
uniform sampler2D foam_tex : filter_linear_mipmap, repeat_enable;
uniform bool sea = false;
uniform bool marsh = false;
uniform vec3 scum_color : source_color = vec3(0.3, 0.38, 0.1);
uniform sampler2D scum_tex : filter_linear_mipmap, repeat_enable;   // marsh: smooth fbm
uniform float flow_speed = 0.8;
uniform vec3 shallow_color : source_color = vec3(0.3, 0.42, 0.36);
uniform vec3 deep_color : source_color = vec3(0.05, 0.13, 0.14);
uniform vec3 murk_color : source_color = vec3(0.32, 0.33, 0.24);
uniform float clarity = 1.6;     // metres of visibility
uniform float foam_amount = 1.0;
uniform float wave_height = 0.0;
// sky reflection (linear HDR), set every frame by water.gd
uniform vec3 sky_zenith = vec3(0.16, 0.28, 0.5);
uniform vec3 sky_horizon = vec3(0.42, 0.48, 0.55);
uniform vec3 sun_color = vec3(1.0, 0.95, 0.85);
uniform float reflect_boost = 0.1;   // extra base reflectance for readability from above
uniform float glint = 1.0;

varying vec3 wpos;

float hash12(vec2 p) {
	vec3 p3 = fract(vec3(p.xyx) * 0.1031);
	p3 += dot(p3, p3.yzx + 33.33);
	return fract((p3.x + p3.y) * p3.z);
}

float vnoise(vec2 p) {
	// same value noise as grass.gdshader (reed-bed pattern)
	vec2 i = floor(p);
	vec2 f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	return mix(mix(hash12(i), hash12(i + vec2(1.0, 0.0)), f.x), mix(hash12(i + vec2(0.0, 1.0)), hash12(i + vec2(1.0, 1.0)), f.x), f.y);
}

void vertex() {
	vec3 wp = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	if (sea && !marsh) {
		float t = game_time;
		vec2 d1 = normalize(vec2(0.8, 0.6));
		vec2 d2 = normalize(vec2(-0.3, 0.95));
		float w1 = sin(dot(wp.xz, d1) * 0.09 + t * 0.9);
		float w2 = sin(dot(wp.xz, d2) * 0.17 + t * 1.3);
		float fade = 1.0 - smoothstep(600.0, 2500.0, length(wp.xz - CAMERA_POSITION_WORLD.xz));
		VERTEX.y += (w1 * 0.6 + w2 * 0.4) * wave_height * fade;
	}
	wpos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	float t = game_time;
	vec2 uv0;
	vec2 uv1;
	vec2 uv2;
	vec2 streak_uv;
	float edge = 0.0;
	if (marsh) {
		// still water: slow drift, faint catspaws
		vec2 wd = normalize(wind.xy + vec2(0.001));
		uv0 = wpos.xz / 31.0 + wd * t * 0.004;
		uv1 = wpos.xz / 12.0 - wd.yx * t * 0.006;
		uv2 = wpos.xz / 4.1 + vec2(wd.y, -wd.x) * t * 0.01;
		streak_uv = wpos.xz / 31.0 + wd * t * 0.002;
	} else if (sea) {
		vec2 wd = normalize(wind.xy + vec2(0.001));
		uv0 = wpos.xz / 23.0 + wd * t * 0.012;
		uv1 = wpos.xz / 9.0 - wd.yx * t * 0.02;
		uv2 = wpos.xz / 3.1 + vec2(wd.y, -wd.x) * t * 0.035;
		streak_uv = wpos.xz / 31.0 + wd * t * 0.01;
	} else {
		// along-flow coordinates: x across (metres-ish), y downstream
		vec2 fl = vec2(UV.x * 6.0, UV.y);
		float sp = flow_speed * (1.0 - UV.x * UV.x * 0.6);
		uv0 = fl / 14.0 + vec2(0.0, -t * sp / 14.0);
		uv1 = fl / 5.5 + vec2(0.37, -t * sp * 1.3 / 5.5);
		uv2 = fl / 2.2 + vec2(0.71, -t * sp * 1.6 / 2.2);
		streak_uv = vec2(fl.x / 9.0, fl.y / 38.0 - t * sp / 38.0);
		edge = abs(UV.x);
	}
	float dist = length(VERTEX);
	vec3 n0 = texture(wave_normal, uv0).xyz * 2.0 - 1.0;
	vec3 n1 = texture(wave_normal, uv1).xyz * 2.0 - 1.0;
	vec3 n2 = texture(wave_normal, uv2).xyz * 2.0 - 1.0;
	float near_detail = 1.0 - smoothstep(25.0, 120.0, dist);
	vec2 nxz = (n0.xy + n1.xy) * 0.5 + n2.xy * 0.35 * near_detail;
	float calm = mix(1.0, 0.45, smoothstep(80.0, 700.0, dist));
	float strength = (marsh ? 0.1 : (sea ? 0.55 : 0.42)) * calm * (0.6 + wind.z);
	vec3 nw = normalize(vec3(nxz.x * strength, 1.0, nxz.y * strength));
	NORMAL = normalize((VIEW_MATRIX * vec4(nw, 0.0)).xyz);

	// scene depth behind the water
	float d_raw = textureLod(depth_tex, SCREEN_UV, 0.0).r;
	vec4 sv = INV_PROJECTION_MATRIX * vec4(SCREEN_UV * 2.0 - 1.0, d_raw, 1.0);
	sv.xyz /= sv.w;
	float scene_z = -sv.z;
	float water_z = -VERTEX.z;
	float thick = max(scene_z - water_z, 0.0);
	// convert view thickness to approximate vertical depth
	vec3 vdir = normalize(-VERTEX);
	float vert_depth = thick * clamp(abs(dot(vdir, (VIEW_MATRIX * vec4(0.0, 1.0, 0.0, 0.0)).xyz)), 0.15, 1.0);

	// refraction
	vec2 off = nxz * 0.03 * clamp(vert_depth, 0.0, 1.0) / max(1.0, dist * 0.02);
	vec2 ruv = SCREEN_UV + off;
	float d2 = textureLod(depth_tex, ruv, 0.0).r;
	vec4 sv2 = INV_PROJECTION_MATRIX * vec4(ruv * 2.0 - 1.0, d2, 1.0);
	sv2.xyz /= sv2.w;
	if (-sv2.z < water_z) {
		ruv = SCREEN_UV;
	}
	vec3 refr = textureLod(screen_tex, ruv, 0.0).rgb;
	float absorb = 1.0 - exp(-vert_depth / clarity);
	vec3 body = mix(shallow_color, deep_color, smoothstep(0.0, 4.0, vert_depth));
	body = mix(body, murk_color, sea && !marsh ? 0.0 : 0.2);
	vec3 trans = refr * mix(vec3(1.0), shallow_color * 1.8, 0.45) * (1.0 - absorb);

	// foam: shoreline + river edges/shallows + flow streaks in the current
	float foam_n = texture(foam_tex, uv1 * 1.7).r * 0.6 + texture(foam_tex, uv0 * 2.3 + vec2(0.5)).r * 0.6;
	float shore = 1.0 - smoothstep(0.0, sea ? 0.9 : 0.4, vert_depth);
	float streak = 0.0;
	if (marsh) {
		shore *= 0.25;
	} else if (sea) {
		float band = sin(vert_depth * 7.0 - t * 1.6) * 0.5 + 0.5;
		shore = max(shore, (1.0 - smoothstep(0.0, 2.2, vert_depth)) * band * 0.7);
	} else {
		shore = max(shore, smoothstep(0.72, 1.0, edge) * 0.5);
		float st = texture(foam_tex, streak_uv).r * texture(foam_tex, streak_uv * vec2(2.7, 1.9) + vec2(0.3, 0.6)).r;
		streak = smoothstep(0.32, 0.6, st) * (0.25 + 0.5 * smoothstep(0.3, 0.9, edge)) * flow_speed;
	}
	float foam = smoothstep(0.45, 0.9, shore * foam_n * 1.4) * foam_amount;
	foam = max(foam * 0.85, streak * 0.35 * foam_amount);

	// Fresnel sky reflection + sun glint (explicit, so they survive the RTS view angle)
	vec3 V = normalize(CAMERA_POSITION_WORLD - wpos);
	float ndv = clamp(dot(nw, V), 0.0, 1.0);
	float fres = 0.02 + 0.98 * pow(1.0 - ndv, 5.0);
	fres = clamp(fres + reflect_boost * (1.0 - fres), 0.0, 1.0);
	vec3 R = reflect(-V, nw);
	vec3 sky = mix(sky_horizon, sky_zenith, smoothstep(0.0, 0.6, R.y));
	vec3 L = normalize(sun_dir);
	float sun_up = smoothstep(-0.02, 0.08, L.y);
	float g = pow(max(dot(R, L), 0.0), 900.0) * 60.0 + pow(max(dot(R, L), 0.0), 90.0) * 1.2;
	// glitter: only the steeper wave facets catch the sun far away
	float facet = smoothstep(0.08, 0.3, length(nxz)) * 0.7 + 0.3;
	vec3 refl = sky + sun_color * g * glint * sun_up * facet;

	// let the depth fade the near-shore edge so the intersection with the bank is soft
	float soft = smoothstep(0.0, 0.06, vert_depth);
	vec3 water = body * absorb;
	vec3 foam_col = vec3(0.88, 0.9, 0.88);
	if (marsh) {
		// duckweed / algae scum: patches drifting in the shallows and along the reeds
		vec2 dp = wpos.xz + wind.xy * t * 0.05;
		float sn = texture(scum_tex, dp / 160.0).r * 0.6 + texture(scum_tex, dp / 37.0 + vec2(0.4, 0.1)).r * 0.4;
		float scum = smoothstep(0.56, 0.63, sn + (1.0 - smoothstep(0.1, 0.6, vert_depth)) * 0.12);
		scum *= 0.6 + 0.4 * smoothstep(0.3, 0.6, texture(scum_tex, dp / 4.3).r);
		vec3 cover_col = scum_color * mix(0.7, 1.15, texture(scum_tex, dp / 9.0 + vec2(0.7)).r);
		float cover = scum * soft;
		// lily pads (1.7 m cells): round notched pads, the odd white or pink flower
		vec2 cell = floor(wpos.xz / 1.7);
		float h = hash12(cell);
		float lily = smoothstep(0.55, 0.68, texture(scum_tex, cell * 1.7 / 90.0 + vec2(0.13, 0.71)).r) * step(0.2, vert_depth) * (1.0 - smoothstep(1.4, 2.2, vert_depth));
		if (h < lily * 0.85 && dist < 260.0) {
			vec2 c = (cell + 0.25 + 0.5 * vec2(hash12(cell + 7.1), hash12(cell + 3.3))) * 1.7;
			float rad = mix(0.22, 0.48, hash12(cell + 11.0));
			vec2 o = wpos.xz - c;
			float ang = atan(o.y, o.x) - hash12(cell + 5.0) * 6.2831;
			float notch = step(0.18, abs(mod(ang + 3.14159, 6.2831) - 3.14159));
			float px = fwidth(wpos.x) * 1.5 + 0.01;
			float pad = (1.0 - smoothstep(rad - px, rad + px, length(o))) * notch;
			vec3 pc = mix(vec3(0.07, 0.15, 0.03), vec3(0.16, 0.25, 0.06), hash12(cell + 2.0)) * mix(0.8, 1.0, smoothstep(0.0, rad, length(o)));
			float fl = hash12(cell + 9.0) < 0.12 ? 1.0 - smoothstep(0.07, 0.07 + px, length(o - vec2(0.05, 0.03))) : 0.0;
			pc = mix(pc, hash12(cell + 4.0) < 0.6 ? vec3(0.82, 0.8, 0.72) : vec3(0.8, 0.45, 0.55), fl);
			cover_col = mix(cover_col, pc, pad);
			cover = max(cover, pad * (1.0 - smoothstep(160.0, 260.0, dist)));
		}
		// reed beds standing in the shallows (grass.gdshader mode 3 draws the stems near the
		// camera): a dense mat of green stems and pale dead litter, read from the RTS camera
		float beds = smoothstep(0.38, 0.62, vnoise(wpos.xz / 26.0 + 5.3) * 0.65 + vnoise(wpos.xz / 6.0) * 0.35);
		beds *= 1.0 - smoothstep(0.5, 0.8, vert_depth);
		float rn = vnoise(wpos.xz / 0.9) * 0.5 + vnoise(wpos.xz / 3.3 + 2.0) * 0.5;
		vec3 reed_col = mix(vec3(0.06, 0.095, 0.025), vec3(0.16, 0.15, 0.07), smoothstep(0.35, 0.75, rn));
		float rb = smoothstep(0.3, 0.6, beds + (rn - 0.5) * 0.3) * soft;
		cover_col = mix(cover_col, reed_col, rb);
		cover = max(cover, rb);
		ALBEDO = mix(water * (1.0 - fres), cover_col, cover);
		// peat-dark water: a dimmer mirror than open water
		EMISSION = (trans * (1.0 - fres) + refl * fres * 0.7) * (1.0 - cover);
		ROUGHNESS = mix(0.03, 0.55, cover);
		SPECULAR = 0.3 * (1.0 - cover * 0.5);
		METALLIC = 0.0;
		ALPHA = soft;
	} else {
		ALBEDO = mix(water * (1.0 - fres), foam_col, foam);
		EMISSION = (trans * (1.0 - fres) + refl * fres) * (1.0 - foam);
		ROUGHNESS = mix(0.08, 0.6, foam);
		SPECULAR = 0.25 * (1.0 - foam);
		METALLIC = 0.0;
		ALPHA = soft;
	}
}
