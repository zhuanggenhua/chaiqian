#pragma once
#include "CoreMinimal.h"
class ACantonPlaza;

namespace CantonCave
{
    // Exact hit against current excavations, even during a Chaos mesh cook.
    bool SweepSoil(const ACantonPlaza& City,const FVector& From,const FVector& To,
                   FVector& Point,FVector& Normal);
}
