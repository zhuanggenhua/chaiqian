#pragma once

#include "CoreMinimal.h"

class AActor;
class UProceduralMeshComponent;

// Left wrist cassette. The forearm and the equipment solver own the two
// endpoints. No part of the hand ever reparents or moves the hammer.
struct FSupportHand
{
    static FVector Socket() { return FVector(180,250,-1550); }
    void Build(AActor* Owner);
    void Pose(const FTransform& Fore,const FTransform& Grip,float Reveal,
              float Clench,bool Visible,bool Interior);
    void Fold(const FTransform& Fore,const FTransform& Drill,float Amount,
              bool Visible,bool Interior);

private:
    enum EPart : int32
    {
        Sleeve, Rod, Palm, ThumbBase, ThumbTip,
        FirstDigit, FoldMount=FirstDigit+4*3, FoldSleeve, FoldRod, BearingCap, Count
    };
    TWeakObjectPtr<UProceduralMeshComponent> Parts[Count];
};
