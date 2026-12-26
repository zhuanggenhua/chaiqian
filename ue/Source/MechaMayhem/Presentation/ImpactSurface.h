#pragma once

#include "../CantonBattle.h"
#include "CollapseFX.h"
#include "Components/PrimitiveComponent.h"

namespace CantonPlumes
{
    // Reserve the delayed soot independently of footfalls, secondary
    // fractures and the three concurrent, metre-spaced rocket wakes.
    constexpr int32 ImpactSlots=56;
    constexpr int32 BlastSlots=128;
    constexpr int32 WakeSlots=320;
    constexpr int32 WakeStart=ImpactSlots+BlastSlots;

    inline ECantonImpact Surface(const FHitResult& Hit)
    {
        auto* Mesh=Hit.GetComponent();
        if(Cast<AMechPawn>(Hit.GetActor()))return ECantonImpact::Steel;
        if(!Mesh||Mesh->ComponentHasTag(TEXT("CantonSoil")))return ECantonImpact::Ground;
        if(Mesh->ComponentHasTag(TEXT("CantonSteel")))return ECantonImpact::Steel;
        if(Mesh->ComponentHasTag(TEXT("CantonGlass")))return ECantonImpact::Glass;
        if(Hit.FaceIndex>=0&&Mesh->ComponentHasTag(TEXT("CantonServiceFacade")))
        {
            int32 Section=INDEX_NONE;
            if(Mesh->GetMaterialFromCollisionFaceIndex(Hit.FaceIndex,Section))
            {
                // ServiceBuildings.cpp registers stone, glass, office, steel.
                if(Section==1||Section==2)return ECantonImpact::Glass;
                if(Section==3)return ECantonImpact::Steel;
            }
        }
        return ECantonImpact::Concrete;
    }
}
