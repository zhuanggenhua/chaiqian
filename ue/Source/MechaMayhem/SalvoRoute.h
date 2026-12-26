#pragma once
#include "CoreMinimal.h"

// Limits apply to the complete salvo. Close neighbouring shots are legal,
// and a route that is too long can still be edited without spending ammo.
namespace CantonSalvo
{
    constexpr int32 MaxPoints=4;
    constexpr double MinStep=100.,MinLength=500.,MaxLength=15500.;
    inline double Length(FVector Start,const TArray<FVector>& Marks)
    {
        double Sum=0;
        for(const auto& Mark:Marks){Sum+=FVector::Dist2D(Start,Mark);Start=Mark;}
        return Sum;
    }
    inline bool Valid(double LengthCm){return LengthCm>=MinLength&&LengthCm<=MaxLength;}
}
