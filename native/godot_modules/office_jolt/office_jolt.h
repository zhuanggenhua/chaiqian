#pragma once

#include "core/object/object.h"
#include "core/templates/rid.h"
#include "core/variant/dictionary.h"

class OfficeJolt final : public Object {
    GDCLASS(OfficeJolt, Object)
    struct State;
    State *state = nullptr;
protected:
    static void _bind_methods();
public:
    OfficeJolt();
    ~OfficeJolt() override;
    bool connect_space(RID p_space);
    void disconnect_space(RID p_space);
    bool set_options(RID p_space, bool p_enabled, bool p_merge);
    bool tag(RID p_body, int p_kind);
    void finish_step(RID p_space);
    Dictionary counters(RID p_space) const;
};
