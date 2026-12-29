#pragma once
// Project adapter for the unmodified Jolt SDK. Workers may process an
// arbitrary pair first. Only consult support from the last completed step.
#include <Jolt/Jolt.h>
#include <Jolt/Physics/Body/Body.h>
#include <Jolt/Physics/PhysicsSystem.h>
#include <Jolt/Physics/Collision/ContactListener.h>
#include <atomic>
#include <algorithm>
#include <memory>
#include <cmath>
#include <mutex>
#include <unordered_map>
#include "bearing_policy.hpp"

namespace office {
class JoltBearing : public JPH::ContactListener {
    using Body = JPH::Body;
    using Settings = JPH::ContactSettings;
    using Manifold = JPH::ContactManifold;
    struct Support {
        std::atomic<uint64_t> next{UINT64_MAX};
        // Number of *conditioned* manifolds whose first body uses this
        // slot. A zero count lets ordinary pairs bypass the metric mutex.
        // A reused slot may conservatively include an older generation;
        // the full SubShapeIDPair still decides whether to reuse anything.
        std::atomic<uint32_t> cached{0};
        uint64_t previous = UINT64_MAX;
        uint32_t revision = 0;
    };
    // A cached normal impulse is in the mass metric of the previous step.
    // Reusing it after dropping a 1000:1 scale can inject a large velocity.
    // Give the conditioned manifold one metric until Jolt retires it. Key
    // by both full body IDs and child IDs, never by a pooled scene index.
    using Key = JPH::SubShapeIDPair;
    struct Hash { size_t operator()(const Key &key) const { return key.GetHash(); } };
    struct Metric {
        const JPH::Shape *a, *b;
        uint32_t rev_a, rev_b;
        float scale;
        bool first;
    };
    struct Bucket {
        std::mutex lock;
        std::unordered_map<Key,Metric,Hash> values;
    };
    Bucket metrics[128];
    Bucket &bucket(const Key &key) { return metrics[key.GetHash() & 127]; }
    static void apply(Settings &s, bool first, float scale) {
        (first?s.mInvMassScale1:s.mInvMassScale2) *= scale;
        (first?s.mInvInertiaScale1:s.mInvInertiaScale2) *= scale;
    }
    static constexpr uint32_t capacity = 65536;
    std::unique_ptr<Support[]> supports{new Support[capacity]};
    uint32_t high_water = 0;
    std::atomic<uint32_t> touched{0};
    static float response(const Body &b, JPH::RVec3Arg point, JPH::Vec3Arg n) {
        const auto arm = JPH::Vec3(point - b.GetCenterOfMassPosition()).Cross(n);
        return b.GetMotionProperties()->GetInverseMass() +
               arm.Dot(b.GetInverseInertia().Multiply3x3(arm));
    }
protected:
    // Standalone fixtures own user data. The Godot module overrides this
    // lookup because the engine stores its own JoltObject3D pointer there.
    virtual unsigned body_kind(const JPH::Body &body) const {
        return unsigned(body.GetUserData() & 3);
    }
    virtual float step_seconds() const { return dt; }
private:
    void contact(const Body &a, const Body &b, const Manifold &m, Settings &s, bool persisted) {
        if (!enabled || s.mIsSensor) return;
        const Key key(a.GetID(),m.mSubShapeID1,b.GetID(),m.mSubShapeID2);
        const auto ia = a.GetID().GetIndex(), ib = b.GetID().GetIndex();
        const bool pair = stable && a.IsDynamic() && b.IsDynamic() && ia < capacity && ib < capacity;
        bool reuse = false;
        if (pair && persisted && supports[ia].cached.load(std::memory_order_relaxed)) {
            auto &bank = bucket(key);
            std::lock_guard<std::mutex> guard(bank.lock);
            auto it = bank.values.find(key);
            if (it != bank.values.end()) {
                const auto &entry = it->second;
                if (entry.a == a.GetShape() && entry.b == b.GetShape() &&
                        entry.rev_a == supports[ia].revision && entry.rev_b == supports[ib].revision) {
                    apply(s,entry.first,entry.scale);
                    modified.fetch_add(1,std::memory_order_relaxed);
                    reuse = true;
                } else {
                    bank.values.erase(it);
                    supports[ia].cached.fetch_sub(1,std::memory_order_relaxed);
                }
            }
        }
        const auto n = m.mWorldSpaceNormal;
        if (std::abs(n.GetY()) < .55f) return;
        const bool first = n.GetY() > 0;
        const Body &lo = first? a : b, &hi = first? b : a;
        if (!hi.IsDynamic()) return;
        const unsigned load_kind = body_kind(hi);
        if (load_kind == 0) return;
        if (load_kind == 1 && m.mPenetrationDepth >= -.005f) {
            const auto i = hi.GetID().GetIndex();
            if (i < capacity) {
                // A static foundation can stop reporting after sleep.
                // Keep both generations, prefer a real foundation to a
                // moving support and break worker ties by ID.
                const uint64_t base = lo.IsStatic()?lo.GetID().GetIndexAndSequenceNumber():UINT32_MAX;
                const uint64_t pair = (base << 32) | hi.GetID().GetIndexAndSequenceNumber();
                auto &dst = supports[i].next;
                auto old = dst.load(std::memory_order_relaxed);
                while (old>pair && !dst.compare_exchange_weak(old,pair,std::memory_order_relaxed)) {}
                uint32_t last = touched.load(std::memory_order_relaxed);
                while (last <= i && !touched.compare_exchange_weak(last, i+1, std::memory_order_relaxed)) {}
            }
        }
        if (reuse || !lo.IsDynamic() || body_kind(lo) != 1) return;
        const auto index = lo.GetID().GetIndex();
        if (index >= capacity || uint32_t(supports[index].previous) != lo.GetID().GetIndexAndSequenceNumber()) return;
        // Two moving fragments cannot provide a rigid reaction path.
        // Their material masses already describe their free collision.
        if (uint32_t(supports[index].previous >> 32) == UINT32_MAX) return;
        const float inv_lo = lo.GetMotionProperties()->GetInverseMass();
        const float inv_hi = hi.GetMotionProperties()->GetInverseMass();
        if (!(inv_hi > 0 && inv_hi < inv_lo)) return;
        // Use the most eccentric point of this manifold. Scale only
        // the loaded side. The floor, other pairs and stored body
        // mass are untouched. No velocity or pose access on return.
        float scale = 1.f;
        float impact_scale = 1.f;
        const bool grounded = shock && uint32_t(supports[index].previous >> 32) != UINT32_MAX;
        for (JPH::uint i = 0; i < m.mRelativeContactPointsOn1.size(); ++i) {
            auto r1 = m.GetWorldSpaceContactPointOn1(i);
            auto r2 = m.GetWorldSpaceContactPointOn2(i);
            float lower = response(lo,first?r1:r2,n);
            float upper = response(hi,first?r2:r1,n);
            scale = std::min(scale,upper/(fraction*lower));
            if (grounded) {
                // A CCD pair can arrive after the ordinary support solve.
                // Bound the lower point's share of normal approach at the
                // constraint, using the step and the actual contact slop.
                // This is finite shock propagation, not a static body swap.
                float approach = (a.GetPointVelocity(r1)-b.GetPointVelocity(r2)).Dot(n)*step_seconds();
                impact_scale = std::min(impact_scale,bearing_shock_scale(lower,upper,approach,slop,predictive_distance));
            }
        }
        scale = std::min(impact_scale,std::max(inv_hi/inv_lo,scale));
        if (scale >= 1.f) return;
        if (pair) {
            auto &bank = bucket(key);
            std::lock_guard<std::mutex> guard(bank.lock);
            const Metric entry{a.GetShape(),b.GetShape(),supports[ia].revision,supports[ib].revision,scale,first};
            if (bank.values.insert_or_assign(key,entry).second)
                supports[ia].cached.fetch_add(1,std::memory_order_relaxed);
        }
        apply(s,first,scale);
        modified.fetch_add(1,std::memory_order_relaxed);
    }
public:
    bool enabled = true;
    bool stable = true;
    bool shock = true;
    float dt = 1.f/90.f, slop = .005f, predictive_distance = .05f;
    float fraction = std::exp2(1.f/10.f)-1.f;
    std::atomic<uint64_t> modified{0};
    // Call only between updates. Pooled nodes may reuse a live BodyID.
    void forget(JPH::BodyID id) {
        if (id.GetIndex() >= capacity) return;
        auto &record = supports[id.GetIndex()];
        ++record.revision;
        const auto token = id.GetIndexAndSequenceNumber();
        if (uint32_t(record.previous) == token) record.previous = UINT64_MAX;
        if (uint32_t(record.next.load(std::memory_order_relaxed)) == token)
            record.next.store(UINT64_MAX,std::memory_order_relaxed);
    }
    void reset_supports() {
        for (auto &bank:metrics) bank.values.clear();
        for (uint32_t i=0;i<capacity;++i) supports[i].cached.store(0,std::memory_order_relaxed);
        const auto end = std::max(high_water, touched.exchange(0, std::memory_order_relaxed));
        for (uint32_t i = 0; i < end; ++i) {
            supports[i].previous = UINT64_MAX;
            supports[i].next.store(UINT64_MAX, std::memory_order_relaxed);
        }
        high_water = 0;
    }
    void finish_step(const JPH::PhysicsSystem &system) {
        if (!enabled) return;
        const auto end = touched.exchange(0,std::memory_order_relaxed);
        auto next_limit = end;
        const auto &access = system.GetBodyLockInterfaceNoLock();
        for (uint32_t i = 0; i < std::max(end,high_water); ++i) {
            auto &record = supports[i];
            const uint64_t pair = record.next.load(std::memory_order_relaxed);
            const uint32_t floor = uint32_t(record.previous>>32);
            if (pair==UINT64_MAX && floor!=UINT32_MAX) {
                const auto *body = access.TryGetBody(JPH::BodyID(uint32_t(record.previous)));
                const auto *base = access.TryGetBody(JPH::BodyID(floor));
                if (body && body->IsInBroadPhase() && !body->IsActive() && base && base->IsInBroadPhase() && base->IsStatic()) {
                    next_limit = std::max(next_limit,i+1);
                    continue;
                }
            }
            record.previous = pair;
            if (pair != UINT64_MAX) record.next.store(UINT64_MAX,std::memory_order_relaxed);
        }
        high_water = next_limit;
    }
    void OnContactAdded(const Body &a, const Body &b, const Manifold &m, Settings &s) override { contact(a,b,m,s,false); }
    void OnContactPersisted(const Body &a, const Body &b, const Manifold &m, Settings &s) override { contact(a,b,m,s,true); }
    void OnContactRemoved(const Key &key) override {
        if (!stable || !enabled) return;
        const auto index=key.GetBody1ID().GetIndex();
        if (index>=capacity || !supports[index].cached.load(std::memory_order_relaxed)) return;
        auto &bank = bucket(key);
        std::lock_guard<std::mutex> guard(bank.lock);
        if (bank.values.erase(key)) supports[index].cached.fetch_sub(1,std::memory_order_relaxed);
    }
};
}
