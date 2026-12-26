#pragma once

// 由 Tools/Pearl/Arena.py 从 SourceArt/Pearl/canton-arena.json 生成，单位厘米。
namespace CantonArena
{
    constexpr int32 West = -25600;
    constexpr int32 East = 25600;
    constexpr int32 North = -13200;
    constexpr int32 South = 38000;
    constexpr int32 Lava = -19200;
    inline double Margin(const FVector& P)
    {
        return FMath::Min(FMath::Min(P.X-West,East-P.X), FMath::Min(P.Y-North,South-P.Y));
    }
    inline bool Inside(const FVector& P) { return Margin(P)>=0 && P.Z>Lava; }
}
