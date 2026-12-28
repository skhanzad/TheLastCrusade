// Crowd bodies and mounts: GPU skinning from baked bone-matrix textures (see crowd_common.gdshaderinc).
shader_type spatial;
render_mode skip_vertex_transform, cull_disabled, depth_draw_opaque, diffuse_burley, specular_schlick_ggx;

#include "res://render/crowd_common.gdshaderinc"
