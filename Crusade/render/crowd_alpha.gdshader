// Crowd portrait/face overlays (alpha-blended surfaces of the unit GLBs), near LOD only.
shader_type spatial;
render_mode skip_vertex_transform, cull_back, depth_prepass_alpha, diffuse_burley, specular_schlick_ggx;

#define CROWD_ALPHA
#include "res://render/crowd_common.gdshaderinc"
