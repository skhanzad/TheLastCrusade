// LEGACY crowd shader for A/B benches (--crowd-ab legacy).
shader_type spatial;
render_mode skip_vertex_transform, cull_back, depth_prepass_alpha, diffuse_burley, specular_schlick_ggx;

#define CROWD_ALPHA
#include "res://render/tests/legacy/crowd_legacy.gdshaderinc"
