// LEGACY crowd shader for A/B benches (--crowd-ab legacy).
shader_type spatial;
render_mode skip_vertex_transform, cull_disabled, depth_draw_opaque, diffuse_burley, specular_schlick_ggx;

#include "res://render/tests/legacy/crowd_legacy.gdshaderinc"
