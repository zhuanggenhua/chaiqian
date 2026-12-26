#pragma once
#include "CoreMinimal.h"

struct FBipedRig;

// One reversible exchange path. The rack and the forearm never drive the
// same item concurrently. All distances in chest space are in centimetres.
namespace CantonWrist
{
    struct FPose
    {
        FQuat Chest,Upper,Fore,Palm;
        FVector Pin;
    };
    struct FExchange
    {
        FPose Pose;
        float Transfer, Reach, Fingers, Unlock, Jet, Sweep, Turn, Release;
        bool Dock;
        float Fold;
        bool Held;
        explicit FExchange(const FBipedRig& Rig);
        void Apply(FQuat& Hinge,FQuat& Wrist,const FQuat& Torso,const FBipedRig& Rig) const;
        FTransform Gun(FVector Shoulder,const FBipedRig& Rig,const FTransform& Back) const;
    };
    // Rear skirt receiver, independent of the diagonal hammer latch.
    inline const FVector Seat(-1080,0,-1030);
    inline const FVector Pivot(-920,650,3450);
    inline const FVector Stem(-100,100,-1450);
    inline const FVector Socket(-2900,-1400,-1100);
    inline const FQuat Rest=FRotator(6,0,28).Quaternion()*FRotator(0,90,0).Quaternion();
}
