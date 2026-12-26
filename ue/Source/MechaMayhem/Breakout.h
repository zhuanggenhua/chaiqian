#pragma once
#include "CantonBattle.h"

// Shared by the rising plug and the current-pose HUD prediction.
namespace CantonBreakout
{
    constexpr double Radius=3020.;
    inline FVector Mouth(const ACantonPlaza& Plaza,const FCombatFrame& A)
    {
        FVector At=A.Base+FRotator(0,A.Yaw,0).Vector()*1000.;
        At.Z=Plaza.Grade(At);
        return At;
    }
    FName Contact(const ACantonPlaza& Plaza,const FCombatFrame& Target,FVector At,FVector& Point);
}
