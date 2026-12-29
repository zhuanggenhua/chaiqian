#pragma once

// Share the normal response calculation between the stock Godot adapter
// and Jolt ContactSettings. A CCD impact can occur after the floor solve.
// A share s of normal approach h moves the lower point s*h in the next
// step. With inverse effective masses A (lower) and B (upper), solve
// A'/(A'+B) <= slop/h for the largest admissible inverse mass scale.
// The caller must verify the foundation and the contacting faces first.
namespace office {
inline float bearing_shock_scale(float lower,float upper,float approach,float slop,float distance) {
    if (!(lower>0 && upper>0 && slop>0 && approach>distance && approach>slop))return 1.f;
    const float scale=(upper/lower)*(slop/(approach-slop));
    return scale>0.f && scale<1.f?scale:1.f;
}
}
