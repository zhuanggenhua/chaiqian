#pragma once

#include "modules/jolt_physics/misc/jolt_type_conversions.h"
#include "modules/jolt_physics/objects/jolt_body_3d.h"
#include "Jolt/Physics/Collision/EstimateCollisionResponse.h"
#include "Jolt/Physics/PhysicsStepListener.h"
#include <cstdlib>
#include <cstring>
#include <memory>
#include <mutex>
#include <vector>

namespace office {
// The space is stepped synchronously. During Update the engine has finished
// resetting its report arrays and does not consume them until post_step.
// Jolt serializes a pair, NOT all contacts of either body. Serialize only
// the receiving Godot report buffer. Never write to JPH::Body or lock it.
class ReportLanes : public JPH::PhysicsStepListener {
    struct alignas(64) Lane {
        std::mutex mutex;
        uint64_t generation = 0;
        std::vector<JPH::SubShapeIDPair> seen;
        uint64_t delivered = 0;
        uint64_t duplicate = 0;
    };
    using Body = JPH::Body;
    using Patch = JPH::ContactManifold;
    struct Point {
        Vector3 a, b, va, vb, impulse;
    };
    uint64_t generation = 0;
    uint32_t count = 0;
    float threshold = 0;
    std::unique_ptr<Lane[]> lanes;
    void OnStep(const JPH::PhysicsStepListenerContext &) override { ++generation; }

    // Only CCD can report the same subshape pair twice in one collision
    // step. Keep the discrete report, including its pre-impact velocities.
    void deliver(uint32_t index, const JPH::SubShapeIDPair &pair, bool ccd,
                 JoltBody3D *dst, JoltBody3D *src, int self, int other,
                 const Point *points, unsigned size, Vector3 normal, float depth, bool first) {
        Lane &lane = lanes[index];
        std::lock_guard<std::mutex> guard(lane.mutex);
        if (ccd) {
            if (lane.generation != generation) {
                lane.generation = generation;
                lane.seen.clear();
            }
            for (const auto &k : lane.seen) {
                if (k == pair) { ++lane.duplicate; return; }
            }
            lane.seen.emplace_back(pair);
        }
        lane.delivered += size;
        for (unsigned i=0; i<size; ++i) {
            const auto &p=points[i];
            if (first) dst->add_contact(src, depth, self, other, -normal, p.a, p.b, p.va, p.vb, -p.impulse);
            else dst->add_contact(src, depth, self, other, normal, p.b, p.a, p.vb, p.va, p.impulse);
        }
    }
public:
    static bool option(const char *name, bool initial) {
        const auto *value=std::getenv(name);
        return value ? std::strcmp(value,"0")!=0 : initial;
    }
    void install(JPH::PhysicsSystem &world) {
        if (!option("CQ_PARALLEL_REPORTS",true)) return;
        count=std::min<uint32_t>(65536,world.GetMaxBodies());
        threshold=world.GetPhysicsSettings().mMinVelocityForRestitution;
        lanes.reset(new Lane[count]);
        world.AddStepListener(this);
    }
    void detach(JPH::PhysicsSystem &world) {
        if (lanes) world.RemoveStepListener(this);
    }
    void stats(Dictionary &out) const {
        uint64_t total=0,duplicates=0;
        for (uint32_t i=0;i<count;++i) {
            total+=lanes[i].delivered;
            duplicates+=lanes[i].duplicate;
        }
        out["parallel_points"]=int64_t(total);
        out["duplicate_reports"]=int64_t(duplicates);
    }
    bool write(const Body &a, const Body &b, const Patch &m, const JPH::ContactSettings &s) {
        if (!lanes || a.IsSensor() || b.IsSensor() || a.IsKinematic() || b.IsKinematic() ||
            !a.IsRigidBody() || !b.IsRigidBody() || s.mIsSensor ||
            a.GetID().GetIndex()>=count || b.GetID().GetIndex()>=count) return false;
        auto *left=reinterpret_cast<JoltBody3D *>(a.GetUserData());
        auto *right=reinterpret_cast<JoltBody3D *>(b.GetUserData());
        if (!left || !right || !left->is_body() || !right->is_body()) return false;
        // The original listener handles areas, conveyors, unilateral layers
        // and non-dynamic reporters. Never approximate their response.
        if (!left->can_collide_with(*right) || !right->can_collide_with(*left)) return false;
        if ((a.IsStatic() && (left->reports_contacts() || left->get_linear_surface_velocity()!=Vector3() ||
                              left->get_angular_surface_velocity()!=Vector3())) ||
            (b.IsStatic() && (right->reports_contacts() || right->get_linear_surface_velocity()!=Vector3() ||
                              right->get_angular_surface_velocity()!=Vector3()))) return false;
        const bool x=left->reports_contacts(), y=right->reports_contacts();
        const unsigned size=m.mRelativeContactPointsOn1.size();
        if (!size || (!x && !y)) return true;
        // CCD can report a full face after its discrete, four-point patch.
        // Route both through the same deduplication table. StaticArray only
        // constructs the live range and is sized like Jolt's impulse result.
        JPH::StaticArray<Point,JPH::ContactPoints::Capacity> buffer;
        buffer.resize(size);
        Point *points=&buffer[0];
        JPH::CollisionEstimationResult estimate;
        JPH::EstimateCollisionResponse(a,b,m,estimate,s.mCombinedFriction,s.mCombinedRestitution,threshold,5);
        for (unsigned i=0;i<size;++i) {
            const auto pa=m.GetWorldSpaceContactPointOn1(i), pb=m.GetWorldSpaceContactPointOn2(i);
            const auto &j=estimate.mImpulses[i];
            points[i]={to_godot(pa),to_godot(pb),to_godot(a.GetPointVelocity(pa)),to_godot(b.GetPointVelocity(pb)),
                to_godot(m.mWorldSpaceNormal*j.mContactImpulse + estimate.mTangent1*j.mFrictionImpulse1 +
                         estimate.mTangent2*j.mFrictionImpulse2)};
        }
        const JPH::SubShapeIDPair pair(a.GetID(),m.mSubShapeID1,b.GetID(),m.mSubShapeID2);
        const bool ccd=(a.IsDynamic() && a.GetMotionProperties()->GetMotionQuality()==JPH::EMotionQuality::LinearCast) ||
                       (b.IsDynamic() && b.GetMotionProperties()->GetMotionQuality()==JPH::EMotionQuality::LinearCast);
        const int l=left->find_shape_index(m.mSubShapeID1), r=right->find_shape_index(m.mSubShapeID2);
        const auto normal=to_godot(m.mWorldSpaceNormal);
        if (x) deliver(a.GetID().GetIndex(),pair,ccd,left,right,l,r,points,size,normal,m.mPenetrationDepth,true);
        if (y) deliver(b.GetID().GetIndex(),pair,ccd,right,left,r,l,points,size,normal,m.mPenetrationDepth,false);
        return true;
    }
};
}
