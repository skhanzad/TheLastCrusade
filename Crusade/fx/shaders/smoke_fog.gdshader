// Volumetric smoke column for the few biggest nearby fires (FogVolume, needs volumetric fog).
// Kept thin: the froxel fog integrates along every view ray through the column, so a dense
// column would black out everything behind it. The particle smoke carries the detail; this
// adds depth, light shafts and the fire's glow inside the base of the column.
shader_type fog;

global uniform float game_time;
global uniform vec4 wind;

uniform sampler3D noise_tex;
uniform float density_scale = 1.0;
uniform float max_density = 0.05;      // extinction per metre in the core
uniform vec3 albedo_col : source_color = vec3(0.16, 0.15, 0.14);

void fog() {
	vec3 drift = vec3(wind.x, 0.0, wind.y) * wind.z * game_time * 0.06;
	vec3 p = WORLD_POSITION * 0.035 - drift + vec3(0.0, -game_time * 0.07, 0.0);
	float n = texture(noise_tex, p).r * 0.65 + texture(noise_tex, p * 2.3).r * 0.35;
	vec3 c = UVW * 2.0 - 1.0;
	float h = UVW.y;
	// column widens with height
	float rad = length(c.xz) / mix(0.4, 1.0, h);
	float shape = (1.0 - smoothstep(0.25, 1.0, rad)) * smoothstep(0.0, 0.12, h) * (1.0 - smoothstep(0.6, 1.0, h));
	DENSITY = clamp((n - 0.3) * 2.0, 0.0, 1.0) * shape * density_scale * max_density;
	ALBEDO = albedo_col;
	EMISSION = vec3(0.9, 0.3, 0.06) * (1.0 - smoothstep(0.0, 0.2, h)) * DENSITY * 6.0;
}
