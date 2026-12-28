// Generic particle process for every FX channel. Particles are only ever created from the CPU
// with GPUParticles3D.emit_particle(xform, velocity, color, custom, flags):
//   custom.x = lifetime (s), custom.y = start size (m), custom.z = ground height (m, analytic
//   collision), custom.w = free per-channel parameter (glow, roughness, heat ...).
// Output to the draw pass: CUSTOM = (age 0..1, current size, random seed, parameter),
// TRANSFORM basis encodes size / streak axis / tumble rotation (see align_mode).
shader_type particles;
render_mode disable_force;

global uniform vec4 wind;
global uniform float game_time;

uniform float gravity = 9.81;
uniform float drag = 0.0;            // 1/s, relaxes velocity toward the moving air
uniform float buoyancy = 0.0;        // m/s^2 upward, fades with age (hot gas cools)
uniform float wind_factor = 0.0;     // 0 = ignores wind (droplets), 1 = moves with the air (smoke)
uniform float turbulence = 0.0;      // m/s^2 swirl strength
uniform float grow = 1.0;            // size multiplier reached at the end of life
uniform float grow_power = 0.5;      // size curve exponent
uniform int align_mode = 0;          // 0 billboard (draw pass orients), 1 velocity streak, 2 tumbling mesh
uniform float stretch = 0.04;        // streak: extra length per m/s
uniform int ground_mode = 0;         // 0 ignore, 1 die on contact, 2 settle, 3 bounce twice then settle
uniform float spin = 0.0;            // rad/s random spin for tumbling meshes
uniform vec3 mesh_scale = vec3(1.0); // tumbling mesh non-uniform scale (splinters)

float hash11(float n) {
	return fract(sin(n * 12.9898) * 43758.5453);
}

mat3 axis_angle(vec3 a, float ang) {
	float s = sin(ang);
	float c = cos(ang);
	float oc = 1.0 - c;
	return mat3(
		vec3(oc * a.x * a.x + c, oc * a.x * a.y + a.z * s, oc * a.z * a.x - a.y * s),
		vec3(oc * a.x * a.y - a.z * s, oc * a.y * a.y + c, oc * a.y * a.z + a.x * s),
		vec3(oc * a.z * a.x + a.y * s, oc * a.y * a.z - a.x * s, oc * a.z * a.z + c));
}

void start() {
	if (RESTART_CUSTOM) {
		// Automatically emitted particle (no CPU data): never wanted.
		ACTIVE = false;
	}
	float seed = hash11(float(RANDOM_SEED % 65536u) * 0.0137 + float(INDEX) * 0.731);
	USERDATA1 = vec4(max(CUSTOM.x, 0.02), CUSTOM.y, CUSTOM.z, seed);
	vec3 ax = vec3(hash11(seed * 3.1 + 0.1), hash11(seed * 5.7 + 0.2), hash11(seed * 7.3 + 0.3)) - 0.5;
	USERDATA2 = vec4(normalize(ax + vec3(0.001, 0.002, 0.0)), (hash11(seed * 9.1) - 0.5) * 2.0 * spin);
	USERDATA3 = vec4(0.0, seed * 6.2831, 0.0, 0.0);   // x bounces, y tumble angle, z settled
	CUSTOM = vec4(0.0, CUSTOM.y, seed, CUSTOM.w);
	TRANSFORM = mat4(vec4(CUSTOM.y, 0.0, 0.0, 0.0), vec4(0.0, CUSTOM.y, 0.0, 0.0),
		vec4(0.0, 0.0, CUSTOM.y, 0.0), vec4(TRANSFORM[3].xyz, 1.0));
}

void process() {
	float life = USERDATA1.x;
	float age = CUSTOM.x + DELTA / life;
	CUSTOM.x = age;
	if (age >= 1.0) {
		ACTIVE = false;
	}
	vec3 v = VELOCITY;
	vec3 pos = TRANSFORM[3].xyz;
	bool settled = USERDATA3.z > 0.5;
	if (!settled) {
		vec3 air = vec3(wind.x, 0.0, wind.y) * wind.z * 9.0 * (1.0 + 0.35 * sin(game_time * 0.7 + pos.x * 0.01) * wind.w) * wind_factor;
		// air rises a little above fires (buoyant plume) -> handled through buoyancy
		v.y -= gravity * DELTA;
		v.y += buoyancy * DELTA * (1.0 - age);
		v += (air - v) * (1.0 - exp(-drag * DELTA));
		if (turbulence > 0.0) {
			vec3 q = pos * 0.21 + vec3(game_time * 0.37, -game_time * 0.29, game_time * 0.23) + USERDATA1.w * 9.0;
			vec3 sw = vec3(sin(q.y * 1.7 + q.z), sin(q.z * 1.3 + q.x) * 0.6, cos(q.x * 1.5 + q.y));
			v += sw * turbulence * DELTA;
		}
		float gy = USERDATA1.z;
		if (ground_mode > 0 && v.y < 0.0 && pos.y + v.y * DELTA < gy) {
			if (ground_mode == 1) {
				ACTIVE = false;
			} else if (ground_mode == 2 || USERDATA3.x > 1.5) {
				v = vec3(0.0);
				TRANSFORM[3].y = gy;
				USERDATA3.z = 1.0;
			} else {
				v.y = -v.y * 0.32;
				v.xz *= 0.55;
				USERDATA3.x += 1.0;
				USERDATA2.w *= 0.6;
			}
		}
	} else {
		v = vec3(0.0);
	}
	VELOCITY = v;

	float size = USERDATA1.y * mix(1.0, grow, pow(clamp(age, 0.0, 1.0), grow_power));
	CUSTOM.y = size;
	if (align_mode == 1) {
		float sp = length(v);
		vec3 dir = sp > 0.01 ? v / sp : vec3(0.0, 1.0, 0.0);
		TRANSFORM[0].xyz = vec3(size, 0.0, 0.0);
		TRANSFORM[1].xyz = dir * (size + sp * stretch);
		TRANSFORM[2].xyz = vec3(0.0, 0.0, size);
	} else if (align_mode == 2) {
		if (USERDATA3.z < 0.5) {
			USERDATA3.y += USERDATA2.w * DELTA;
		}
		mat3 r = axis_angle(USERDATA2.xyz, USERDATA3.y);
		float shrink = size * (1.0 - smoothstep(0.88, 1.0, age));
		TRANSFORM[0].xyz = r[0] * shrink * mesh_scale.x;
		TRANSFORM[1].xyz = r[1] * shrink * mesh_scale.y;
		TRANSFORM[2].xyz = r[2] * shrink * mesh_scale.z;
	} else {
		TRANSFORM[0].xyz = vec3(size, 0.0, 0.0);
		TRANSFORM[1].xyz = vec3(0.0, size, 0.0);
		TRANSFORM[2].xyz = vec3(0.0, 0.0, size);
	}
}
