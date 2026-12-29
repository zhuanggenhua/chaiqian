shader_type spatial;
render_mode cull_back, diffuse_burley, specular_schlick_ggx;

// These slabs have a rigid pose and always belong to the structural
// view. Omitting vertex writes and discard permits shared depth passes.
#define DETACHED_SLAB
#include "facade_surface.gdshaderinc"
