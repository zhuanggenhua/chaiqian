#pragma once
#include "BayLayout.h"

namespace CantonBay
{
    struct FPlanLayout
    {
        float W,H,S;
        FRect Target(FVector2D Position)const
        {
            return {FMath::Clamp(float(Position.X)-82*S,4*S,W-168*S),
                FMath::Clamp(float(Position.Y)-64*S,84*S,H-175*S),164*S,38*S};
        }
        FRect Summary()const{return {W*.5f-195*S,19*S,390*S,63*S};}
        FRect Bar()const{return {W*.5f-225*S,H-86*S,450*S,50*S};}
        FRect Key(int32 Index)const
        {
            const auto B=Bar();
            return {B.X+(9+108*Index)*S,B.Y+6*S,108*S,38*S};
        }
    };
}
