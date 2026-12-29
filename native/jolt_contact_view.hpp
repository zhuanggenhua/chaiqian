#pragma once
#include <cstddef>
#include <cstdint>

// Private, versioned ABI between the project module and the extension. No
// class binding, no pointer through Variant, and no ownership transfer. The
// module validates this layout against its actual Godot build. Readers copy
// individual fields out of the byte view, never alias a Godot Contact.
namespace office {
struct alignas(8) ContactLayoutV1 {
    float normal[3], position[3], collider_position[3];
    float velocity[3], collider_velocity[3], impulse[3];
    uint64_t collider_id, collider_rid;
    float depth;
    int32_t shape_index, collider_shape_index;
};
static_assert(sizeof(ContactLayoutV1) == 104);
using ContactViewV1 = const unsigned char *(*)(const void *, uint64_t, int64_t);
}
