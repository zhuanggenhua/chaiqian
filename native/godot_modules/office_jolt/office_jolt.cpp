#include "office_jolt.h"

#include "core/config/engine.h"
#include "core/object/class_db.h"
#include "core/os/thread.h"
#include "modules/jolt_physics/jolt_physics_server_3d.h"
#include "modules/jolt_physics/objects/jolt_body_3d.h"
#include "modules/jolt_physics/misc/jolt_math_funcs.h"
#include "modules/jolt_physics/objects/jolt_physics_direct_body_state_3d.h"
#include "modules/jolt_physics/shapes/jolt_shape_3d.h"
#include "modules/jolt_physics/spaces/jolt_space_3d.h"
#include "modules/jolt_physics/spaces/jolt_contact_listener_3d.h"
#include "scene/3d/physics/rigid_body_3d.h"
#include "../../jolt_bearing.hpp"
#include "../../jolt_contact_view.hpp"
#include "report_lane.hpp"

#include <unordered_map>

namespace {
// The project runs the physics server on the main thread. Jolt still
// parallelizes its internal jobs. Never mutate these tables during Update
// or while a separately scheduled physics server can be processing commands.
JoltPhysicsServer3D *sync_server() {
    if (!Thread::is_main_thread()) return nullptr;
    auto *server = JoltPhysicsServer3D::get_singleton();
    return server && !server->is_on_separate_thread() ? server : nullptr;
}

struct Tag {
    unsigned kind = 0;
    RID space;
    JPH::BodyID changed;
};
using Tags = std::unordered_map<uint64_t, Tag>;

// Godot retains ownership of its listener, areas and pre/post notifications.
// Only ordinary bilateral rigid reports have a direct delivery path.
class Bridge final : public office::JoltBearing {
    const Tags &tags;
    const JoltSpace3D *space;

    unsigned body_kind(const JPH::Body &body) const override {
        const auto *object = reinterpret_cast<const JoltObject3D *>(body.GetUserData());
        if (!object || !object->is_body()) return 0;
        const auto it = tags.find(object->get_rid().get_id());
        if (it == tags.end()) return 0;
        if (!it->second.space.is_null() && it->second.space != space->get_rid()) return 0;
        return it->second.kind == 3 ? 1 : it->second.kind;
    }
    float step_seconds() const override { return space->get_last_step(); }

    bool direct_report(const JPH::Body &a, const JPH::Body &b, const JPH::ContactManifold &m, const JPH::ContactSettings &s) {
        // Stay out of ordinary engine pairs, other games' listeners, and
        // builds that also need Godot's debug-contact visualizer.
        if (!route_reports || a.IsSensor() || b.IsSensor()) return false;
        if (!(a.IsDynamic() && body_kind(a)) && !(b.IsDynamic() && body_kind(b))) return false;
        return reports.write(a,b,m,s);
    }

    static bool eligible(const JPH::Body &a, const JPH::Body &b, const JPH::ContactSettings &s) {
        // Godot gives a floor with mask 1 zero inverse-mass scale when a
        // layer-4 fragment sees it but it does not see the fragment. That
        // is still a loaded ground contact. Require response on all dynamic
        // participants and never re-enable a suppressed dynamic response.
        return !s.mIsSensor && !a.IsSensor() && !b.IsSensor() &&
               (!a.IsDynamic() || s.mInvMassScale1 > 0) &&
               (!b.IsDynamic() || s.mInvMassScale2 > 0);
    }

public:
    JPH::ContactListener *const original;
    office::ReportLanes reports;
    bool prior_splitter = true;
    bool route_reports = false;
    const bool audit_rows = office::ReportLanes::option("CQ_AUDIT_ROWS",false);
    uint64_t point_count=0, saturated=0, bodies_reporting=0, row_sum=0, row_xor=0;
    uint64_t complete_sum=0, complete_xor=0;
    std::unordered_map<int,int> limits_hit;
    // Only used on a separate correctness run. Reduce unordered contact
    // rows with their owner, step, shape identities, velocities and forces.
    void measure(JoltPhysicsServer3D *server) {
        if (!audit_rows) return;
        for (const auto &slot : tags) {
            auto *body=server->get_body(RID::from_uint64(slot.first));
            if (!body || body->get_space()!=space || !body->in_space()) continue;
            const int n=body->get_contact_count();
            if (!n) continue;
            ++bodies_reporting;
            const bool full=n==body->get_max_contacts_reported();
            if (full) { ++saturated; ++limits_hit[n]; }
            point_count+=n;
            for (int i=0;i<n;++i) {
                const auto &c=body->get_contact(i);
                uint64_t h=14695981039346656037ULL;
                auto add=[&](uint32_t v){h=(h^v)*1099511628211ULL;};
                auto vec=[&](const Vector3 &v) {
                    for (int k=0;k<3;++k) {
                        float f=v[k]; uint32_t u;
                        std::memcpy(&u,&f,4);
                        add(f==0.f?0:u);
                    }
                };
                add(uint32_t(steps));
                add(body->get_jolt_id().GetIndexAndSequenceNumber());
                add(c.collider_rid.get_local_index());
                add(c.shape_index);add(c.collider_shape_index);
                vec(c.position);vec(c.collider_position);vec(c.normal);
                vec(c.velocity);vec(c.collider_velocity);vec(c.impulse);
                row_sum+=h;row_xor^=h;
                if (!full) {complete_sum+=h;complete_xor^=h;}
            }
        }
    }
    int owners = 1;
    bool merge = false;
    JPH::BodyIDVector bodies;
    std::unordered_map<uint32_t, uint64_t> guarded;
    // Jolt combines a manifold only if BOTH bodies permit it. An unreported
    // static compound permits it by default, which can alias two wall IDs
    // even when its opponent is a single box. Protect the other side too.
    void guard_slots(JoltSpace3D *world, bool active) {
        auto &system = world->get_physics_system();
        const auto &access = system.GetBodyLockInterfaceNoLock();
        for (auto it = guarded.begin(); it != guarded.end();) {
            const JPH::BodyID id(it->first);
            auto *body = access.TryGetBody(id);
            if (!body || body->GetUserData() != it->second) {
                it = guarded.erase(it);
                continue;
            }
            const auto *obj = reinterpret_cast<const JoltObject3D *>(body->GetUserData());
            if (!active || obj->reports_contacts()) {
                if (!obj->reports_contacts()) world->get_body_iface().SetUseManifoldReduction(id, true);
                it = guarded.erase(it);
            } else ++it;
        }
        if (!active) return;
        system.GetBodies(bodies);
        for (const auto &id : bodies) {
            auto *body = access.TryGetBody(id);
            if (!body || body->IsSensor() || !body->GetUseManifoldReduction()) continue;
            auto *obj = reinterpret_cast<const JoltObject3D *>(body->GetUserData());
            if (!obj || !obj->is_body()) continue;
            auto *rigid = static_cast<const JoltBody3D *>(obj);
            if (rigid->get_shape_count() <= 1) continue;
            auto tag = tags.find(rigid->get_rid().get_id());
            if (tag != tags.end() && tag->second.kind == 3) continue;
            guarded[id.GetIndexAndSequenceNumber()] = body->GetUserData();
            world->get_body_iface().SetUseManifoldReduction(id, false);
        }
    }
    uint64_t last_frame = UINT64_MAX;
    uint64_t steps = 0;
    std::atomic<uint64_t> added{0}, persisted{0}, removed{0};
    explicit Bridge(JoltSpace3D *p_space, const Tags &p_tags) :
            tags(p_tags), space(p_space), original(p_space->get_physics_system().GetContactListener()) {
        const auto &settings = p_space->get_physics_system().GetPhysicsSettings();
        slop = settings.mPenetrationSlop;
        predictive_distance = settings.mSpeculativeContactDistance;
        fraction = std::exp2(1.f / float(std::max(1u, settings.mNumVelocitySteps))) - 1.f;
    }
    JPH::ValidateResult OnContactValidate(const JPH::Body &a, const JPH::Body &b,
            JPH::RVec3Arg offset, const JPH::CollideShapeResult &result) override {
        return original->OnContactValidate(a, b, offset, result);
    }
    void OnContactAdded(const JPH::Body &a, const JPH::Body &b,
            const JPH::ContactManifold &m, JPH::ContactSettings &s) override {
        if (!direct_report(a,b,m,s)) original->OnContactAdded(a, b, m, s);
        added.fetch_add(1, std::memory_order_relaxed);
        if (eligible(a, b, s)) office::JoltBearing::OnContactAdded(a, b, m, s);
    }
    void OnContactPersisted(const JPH::Body &a, const JPH::Body &b,
            const JPH::ContactManifold &m, JPH::ContactSettings &s) override {
        if (!direct_report(a,b,m,s)) original->OnContactPersisted(a, b, m, s);
        persisted.fetch_add(1, std::memory_order_relaxed);
        if (eligible(a, b, s)) office::JoltBearing::OnContactPersisted(a, b, m, s);
    }
    void OnContactRemoved(const JPH::SubShapeIDPair &pair) override {
        original->OnContactRemoved(pair);
        office::JoltBearing::OnContactRemoved(pair);
        removed.fetch_add(1, std::memory_order_relaxed);
    }
};

// Role 3 is one detached rubble piece. Its boxes all map to exactly the
// same fracture grid. Never use it for structural carriers or seats.
void sync_merge(JoltBody3D *body, Tag &tag, bool merge) {
    if (!body || !body->in_space()) {
        tag.changed = JPH::BodyID();
        return;
    }
    JPH::Body *jb = body->get_jolt_body();
    const bool own = tag.changed == jb->GetID();
    const bool safe = merge && jb->IsDynamic() && body->reports_contacts() &&
            (tag.kind == 3 || (tag.kind == 1 && body->get_shape_count() == 1 && body->get_shape(0) &&
            body->get_shape(0)->get_type() == PhysicsServer3D::SHAPE_BOX));
    const bool standard = !body->reports_contacts();
    if (safe || own) {
        bool desired = safe || standard;
        if (desired != jb->GetUseManifoldReduction()) {
            body->get_space()->get_body_iface().SetUseManifoldReduction(jb->GetID(), desired);
        }
    }
    tag.changed = safe ? jb->GetID() : JPH::BodyID();
}
} // namespace

#if defined(_WIN64) && !defined(REAL_T_IS_DOUBLE)
// JoltShapedObject3D::set_shape_transform commits the whole compound
// immediately. Use the protected slot interface of this pinned module
// and call its normal public commit once, after validating the full edit.
// This yields a pointer to a member of JoltObject3D; no object downcast
// or private memory offsets are involved.
struct OfficeShapeSlots : JoltObject3D {
    static auto member() { return &OfficeShapeSlots::shapes; }
};
namespace {
struct SlotEdit {
    Transform3D transform;
    Vector3 scale;
    int index;
};
uint64_t submitted_slots = 0, shape_commits = 0;
}
extern "C" __declspec(dllexport) bool cq_jolt_refit_v1(uint64_t rid,
        const void *origin, const void *rows, int count) {
    auto *server = sync_server();
    if (!server || !rows || !origin || count < 2 || count > 65536) return false;
    auto *body = server->get_body(RID::from_uint64(rid));
    if (!body || !body->in_space() || body->get_space()->is_stepping()) return false;
    auto &slots = body->*OfficeShapeSlots::member();
    static thread_local std::vector<SlotEdit> edits;
    edits.resize(count);
    float center[3];
    std::memcpy(center,origin,sizeof(center));
    for (int i = 0; i < count; ++i) {
        float v[15];
        std::memcpy(v,static_cast<const unsigned char *>(rows)+i*sizeof(v),sizeof(v));
        if (!(v[12] >= 0 && v[12] < slots.size() && v[12] == int(v[12]))) return false;
        auto &edit = edits[i];
        edit.index = int(v[12]);
        auto &pose = edit.transform;
        pose.origin = Vector3(v[0]-center[0],v[1]-center[1],v[2]-center[2]);
        pose.basis.set_columns(Vector3(v[3],v[4],v[5]),Vector3(v[6],v[7],v[8]),Vector3(v[9],v[10],v[11]));
        if (!pose.is_finite() || pose.basis.determinant() == 0.f) return false;
        JoltMath::decompose(pose,edit.scale);
        if (!pose.is_finite() || !edit.scale.is_finite()) return false;
    }
    bool dirty = false;
    for (const auto &edit : edits) {
        auto &slot = slots[edit.index];
        if (slot.get_transform_unscaled() == edit.transform && slot.get_scale() == edit.scale) continue;
        slot.set_transform(edit.transform);
        slot.set_scale(edit.scale);
        ++submitted_slots;
        dirty = true;
    }
    if (dirty) {
        // The edit contains the full set of final transforms. A mutable
        // commit would queue another rebuild in JoltSpace3D::_pre_step.
        static const bool final_form=office::ReportLanes::option("CQ_FINAL_COMPOUND",true);
        body->commit_shapes(final_form);
        ++shape_commits;
    }
    return true;
}
// Native clients may borrow the already published direct-state rows until
// the integration callback returns. Never expose this entry to ClassDB.
// The rows are always the engine's contact storage, regardless of producer.
extern "C" __declspec(dllexport) const unsigned char *cq_jolt_contact_view_v1(
        const void *direct, uint64_t owner, int64_t count) {
    using Row = JoltBody3D::Contact;
    using Layout = office::ContactLayoutV1;
    static_assert(sizeof(Row) == sizeof(Layout) && sizeof(Vector3) == 12 &&
            sizeof(ObjectID) == 8 && sizeof(int) == 4);
#define CQ_CONTACT_OFFSET(field) static_assert(offsetof(Row, field) == offsetof(Layout, field))
    CQ_CONTACT_OFFSET(normal);
    CQ_CONTACT_OFFSET(position);
    CQ_CONTACT_OFFSET(collider_position);
    CQ_CONTACT_OFFSET(velocity);
    CQ_CONTACT_OFFSET(collider_velocity);
    CQ_CONTACT_OFFSET(impulse);
    CQ_CONTACT_OFFSET(collider_id);
    CQ_CONTACT_OFFSET(shape_index);
    CQ_CONTACT_OFFSET(collider_shape_index);
#undef CQ_CONTACT_OFFSET
    auto *server = sync_server();
    if (!server || !direct || !owner || count <= 0) return nullptr;
    auto *rigid = ObjectDB::get_instance<RigidBody3D>(ObjectID(owner));
    auto *body = rigid ? server->get_body(rigid->get_rid()) : nullptr;
    if (!body || !body->in_space() || body->get_space()->is_stepping() ||
            body->get_instance_id() != ObjectID(owner) || body->get_contact_count() != count ||
            static_cast<PhysicsDirectBodyState3D *>(body->get_direct_state()) != direct) return nullptr;
    return reinterpret_cast<const unsigned char *>(&body->get_contact(0));
}
#endif

struct OfficeJolt::State {
    Tags tags;
    std::unordered_map<uint64_t, std::unique_ptr<Bridge>> spaces;

    Bridge *find(RID rid) const {
        const auto it = spaces.find(rid.get_id());
        return it == spaces.end() ? nullptr : it->second.get();
    }
    void detach(RID rid, JoltPhysicsServer3D *server) {
        auto *bridge = find(rid);
        if (!bridge) return;
        // A World3D may already have freed its space. Resolve the RID again
        // instead of using the old pointer, even during engine shutdown.
        JoltSpace3D *space = server ? server->get_space(rid) : nullptr;
        if (space) {
            bridge->guard_slots(space, false);
            auto &system = space->get_physics_system();
            bridge->reports.detach(system);
            auto settings = system.GetPhysicsSettings();
            settings.mUseLargeIslandSplitter = bridge->prior_splitter;
            system.SetPhysicsSettings(settings);
            if (system.GetContactListener() == bridge) system.SetContactListener(bridge->original);
        }
        for (auto it = tags.begin(); it != tags.end();) {
            auto &tag = it->second;
            auto *body = server ? server->get_body(RID::from_uint64(it->first)) : nullptr;
            if (!body || tag.space == rid || (tag.space.is_null() && space && body->get_space() == space)) {
                if (space && body && body->get_space() == space) sync_merge(body, tag, false);
                it = tags.erase(it);
            } else ++it;
        }
        spaces.erase(rid.get_id());
        if (spaces.empty()) tags.clear();
    }
    void refresh(JoltPhysicsServer3D *server, RID rid, bool merge) {
        if (auto *bridge = find(rid); bridge && (merge || !bridge->guarded.empty())) {
            bridge->guard_slots(server->get_space(rid), merge);
        }
        for (auto it = tags.begin(); it != tags.end();) {
            auto *body = server->get_body(RID::from_uint64(it->first));
            if (!body) {
                it = tags.erase(it);
                continue;
            }
            auto &tag = it->second;
            if (body->get_space() && body->get_space()->get_rid() == rid &&
                    (tag.space.is_null() || tag.space == rid)) {
                tag.space = rid;
                if (merge || !tag.changed.IsInvalid()) sync_merge(body, tag, merge);
            }
            ++it;
        }
    }
};

OfficeJolt::OfficeJolt() : state(memnew(State)) {}

OfficeJolt::~OfficeJolt() {
    while (!state->spaces.empty()) {
        state->detach(RID::from_uint64(state->spaces.begin()->first), sync_server());
    }
    memdelete(state);
}

bool OfficeJolt::connect_space(RID rid) {
    auto *server = sync_server();
    auto *space = server ? server->get_space(rid) : nullptr;
    if (!space || space->is_stepping()) return false;
    auto &system = space->get_physics_system();
    if (auto *bridge = state->find(rid)) {
        if (system.GetContactListener() != bridge) return false;
        ++bridge->owners;
        return true;
    }
    if (!system.GetContactListener()) return false;
    auto bridge = std::make_unique<Bridge>(space, state->tags);
    auto *installed = bridge.get();
    state->spaces.emplace(rid.get_id(), std::move(bridge));
    system.SetContactListener(installed);
    auto settings = system.GetPhysicsSettings();
    installed->prior_splitter = settings.mUseLargeIslandSplitter;
    settings.mUseLargeIslandSplitter = office::ReportLanes::option("CQ_SPLIT_ISLANDS", installed->prior_splitter);
    system.SetPhysicsSettings(settings);
#if !defined(DEBUG_ENABLED)
    // The release template is pinned to the built-in Jolt server. When
    // RTTI is available, also check the actual listener at runtime.
#if defined(__cpp_rtti)
    installed->route_reports=dynamic_cast<JoltContactListener3D *>(installed->original)!=nullptr;
#else
    installed->route_reports=true;
#endif
    if (installed->route_reports) installed->reports.install(system);
#endif
    return true;
}

void OfficeJolt::disconnect_space(RID rid) {
    auto *server = sync_server();
    if (!server) return;
    auto *bridge = state->find(rid);
    auto *space = server->get_space(rid);
    if (!bridge || (space && space->is_stepping())) return;
    if (--bridge->owners > 0 && space) return;
    state->detach(rid, server);
}

bool OfficeJolt::set_options(RID rid, bool enabled, bool merge) {
    auto *server = sync_server();
    auto *space = server ? server->get_space(rid) : nullptr;
    if (!space || space->is_stepping()) return false;
    auto *bridge = state->find(rid);
    if (!bridge || space->get_physics_system().GetContactListener() != bridge) return false;
    if (bridge->enabled != enabled) bridge->reset_supports();
    bridge->enabled = enabled;
    if (bridge->merge != merge) {
        bridge->merge = merge;
        state->refresh(server, rid, merge);
    }
    return true;
}

bool OfficeJolt::tag(RID rid, int kind) {
    auto *server = sync_server();
    if (!server || kind < 0 || kind > 3 || state->spaces.empty()) return false;
    auto *body = server->get_body(rid);
    if (!body) {
        state->tags.erase(rid.get_id());
        return kind == 0;
    }
    auto *space = body->get_space();
    if (space && space->is_stepping()) return false;
    auto *bridge = space ? state->find(space->get_rid()) : nullptr;
    if (space && !bridge && kind) return false;
    auto &record = state->tags[rid.get_id()];
    if (body->in_space() && bridge && record.kind != unsigned(kind)) bridge->forget(body->get_jolt_id());
    if (!kind) {
        if (!record.changed.IsInvalid()) sync_merge(body, record, false);
        state->tags.erase(rid.get_id());
        return true;
    }
    record.kind = unsigned(kind);
    record.space = space ? space->get_rid() : RID();
    if ((bridge && bridge->merge) || !record.changed.IsInvalid()) sync_merge(body, record, bridge && bridge->merge);
    return true;
}

void OfficeJolt::finish_step(RID rid) {
    auto *server = sync_server();
    auto *space = server ? server->get_space(rid) : nullptr;
    if (!space || space->is_stepping()) return;
    auto *bridge = state->find(rid);
    if (!bridge || space->get_physics_system().GetContactListener() != bridge) return;
    const auto frame = Engine::get_singleton()->get_physics_frames();
    if (bridge->last_frame == frame) return;
    bridge->last_frame = frame;
    ++bridge->steps;
    bridge->measure(server);
    bridge->finish_step(space->get_physics_system());
    // No whole-pile table walk in the default path. Sweep dead RIDs once a
    // second. In the opt-in case Godot may reset flags on report changes.
    if (bridge->merge || bridge->steps % 90 == 1) state->refresh(server, rid, bridge->merge);
}

Dictionary OfficeJolt::counters(RID rid) const {
    Dictionary out;
    out["connected"] = false;
    auto *server = sync_server();
    auto *space = server ? server->get_space(rid) : nullptr;
    if (!space || space->is_stepping()) return out;
    auto *bridge = state->find(rid);
    if (!bridge || space->get_physics_system().GetContactListener() != bridge) return out;
    int tagged = 0, merged = 0;
    for (const auto &entry : state->tags) {
        auto *body = server->get_body(RID::from_uint64(entry.first));
        if (!body || body->get_space() != space) continue;
        ++tagged;
        if (body->in_space() && body->get_jolt_id() == entry.second.changed &&
                body->get_jolt_body()->GetUseManifoldReduction()) ++merged;
    }
    out["connected"] = true;
    out["enabled"] = bridge->enabled;
    out["merge"] = bridge->merge;
    out["owners"] = bridge->owners;
    bridge->reports.stats(out);
    if (bridge->audit_rows) {
        out["audit_points"]=int64_t(bridge->point_count);
        out["audit_bodies"]=int64_t(bridge->bodies_reporting);
        out["saturated"]=int64_t(bridge->saturated);
        out["row_sum"]=int64_t(bridge->row_sum);
        out["row_xor"]=int64_t(bridge->row_xor);
        out["complete_sum"]=int64_t(bridge->complete_sum);
        out["complete_xor"]=int64_t(bridge->complete_xor);
        Dictionary limits;
        for (auto &limit:bridge->limits_hit) limits[limit.first]=limit.second;
        out["limits"]=limits;
    }
    out["splitter"] = space->get_physics_system().GetPhysicsSettings().mUseLargeIslandSplitter;
    out["tags"] = tagged;
    out["merged"] = merged;
#if defined(_WIN64) && !defined(REAL_T_IS_DOUBLE)
    out["slots_total"] = int64_t(submitted_slots);
    out["commits_total"] = int64_t(shape_commits);
#endif
    out["steps"] = int64_t(bridge->steps);
    out["added"] = int64_t(bridge->added.load());
    out["persisted"] = int64_t(bridge->persisted.load());
    out["removed"] = int64_t(bridge->removed.load());
    out["modified"] = int64_t(bridge->modified.load());
    return out;
}

void OfficeJolt::_bind_methods() {
    ClassDB::bind_method(D_METHOD("connect_space", "space"), &OfficeJolt::connect_space);
    ClassDB::bind_method(D_METHOD("disconnect_space", "space"), &OfficeJolt::disconnect_space);
    ClassDB::bind_method(D_METHOD("set_options", "space", "enabled", "merge"), &OfficeJolt::set_options);
    ClassDB::bind_method(D_METHOD("tag", "body", "kind"), &OfficeJolt::tag);
    ClassDB::bind_method(D_METHOD("finish_step", "space"), &OfficeJolt::finish_step);
    ClassDB::bind_method(D_METHOD("counters", "space"), &OfficeJolt::counters);
}
