#pragma once

#include "CoreMinimal.h"

class AActor;
class UMaterialInterface;
class UProceduralMeshComponent;

struct FHammerCarrier
{
    void Build(AActor& Pilot,UMaterialInterface* Finish,UMaterialInterface* Bright);
    void SetSkin(bool Active,bool Rifle);
    void Pose(const FTransform& Chest,const FTransform& Socket,const FTransform& Hand,
              FVector Stem,float Fingers,float Unlock,const FTransform& Saddle,FVector Base,FVector Elbow,bool Exterior,bool Attached);

private:
    enum ELink : int32 { GunRest, BackPlate, LatchL, LatchR, Palm, Port, Starboard, Spindle, Guide, Hook, Count };
    TWeakObjectPtr<UProceduralMeshComponent> Links[Count];
};
